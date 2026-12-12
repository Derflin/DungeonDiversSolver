class_name ScreenshotBoundsReviewDialog
extends Control


signal selection_accepted(selection: ScreenshotBoundsSelection)
signal review_cancelled()


const MIN_PLAYABLE_SIZE_CELLS: int = 5
const MAX_PLAYABLE_SIZE_CELLS: int = 99
const MAX_SCROLL_HEIGHT: float = 560.0
const MAX_SCROLL_VIEWPORT_RATIO: float = 0.50


# Immutable source analysis and the session/attempt identity for this review.
var _result: ScreenshotGridResult = null
var _source_session_id: int = -1
var _source_attempt_id: int = -1
# UI candidate list and editable draft state. A suggestion never directly
# modifies the analyzer result or becomes accepted until Confirm Bounds is pressed.
var _candidates: Array[Dictionary] = []
var _manual_option_index: int = -1
var _preferred_inferred_index: int = -1
var _updating_fields: bool = false
var _draft_source: String = "manual"
var _selected_candidate_provisional: bool = false
var _validated_bounds: Rect2 = Rect2()

var _preview_resize_queued: bool = false


# Review preview and controls; WarningLabel stays outside the scrolling area.
@onready var scroll_container: SmoothScrollContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer
@onready var preview_texture: TextureRect = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ReviewContent/PreviewTexture
@onready var bounds_overlay: ScreenshotBoundsReviewOverlay = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ReviewContent/PreviewTexture/BoundsOverlay
@onready var candidate_selector: OptionButton = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ReviewContent/CandidateSelector
@onready var origin_x_spin: SpinBox = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ReviewContent/BoundsFields/OriginXSpin
@onready var origin_y_spin: SpinBox = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ReviewContent/BoundsFields/OriginYSpin
@onready var size_spin: SpinBox = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ReviewContent/BoundsFields/SizeSpin
@onready var warning_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/WarningLabel
@onready var cancel_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/CancelButton
@onready var confirm_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/ConfirmButton


#region Initialization

## Connects calibration controls and limits the scrollable panel to the viewport.
func _ready() -> void:
	visible = false
	candidate_selector.item_selected.connect(_on_candidate_selected)
	origin_x_spin.value_changed.connect(_on_field_changed)
	origin_y_spin.value_changed.connect(_on_field_changed)
	size_spin.value_changed.connect(_on_field_changed)
	cancel_button.pressed.connect(cancel_review)
	confirm_button.pressed.connect(_on_confirm_pressed)
	get_viewport().size_changed.connect(_update_scroll_height)
	scroll_container.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll_container.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll_container.shift_wheel_scrolls_horizontally = false
	_update_scroll_height()
	preview_texture.resized.connect(_queue_preview_height_update)

#endregion


#region Review Layout

## Prevents the review panel from extending beyond the available window height.
func _update_scroll_height() -> void:
	if not is_node_ready():
		return
	var available_height: float = get_viewport_rect().size.y
	var height_limit: float = minf(MAX_SCROLL_HEIGHT, available_height * MAX_SCROLL_VIEWPORT_RATIO)
	var minimum_size: Vector2 = scroll_container.custom_minimum_size
	minimum_size.y = maxf(80.0, height_limit)
	scroll_container.custom_minimum_size = minimum_size


## Schedules a single update after containers have resolved the preview width.
func _queue_preview_height_update() -> void:
	if _preview_resize_queued:
		return
	_preview_resize_queued = true
	_apply_preview_height_update.call_deferred()


## Uses the source texture ratio to size the preview without vertical letterboxing.
func _apply_preview_height_update() -> void:
	_preview_resize_queued = false
	if not is_instance_valid(preview_texture) or preview_texture.texture == null:
		return
	var image_size: Vector2 = preview_texture.texture.get_size()
	var available_width: float = preview_texture.size.x
	if image_size.x <= 0.0 or image_size.y <= 0.0 or available_width <= 0.0:
		return
	var target_height: float = maxf(1.0, available_width * image_size.y / image_size.x)
	if absf(preview_texture.custom_minimum_size.y - target_height) < 0.5:
		return
	preview_texture.custom_minimum_size.y = target_height

#endregion


#region Review Lifecycle

## Opens a separate editable draft without modifying the screenshot-analysis result.
func open_for_result(
	preview_image: Image,
	result: ScreenshotGridResult,
	prior_selection: ScreenshotBoundsSelection = null,
	source_session_id: int = -1,
	source_attempt_id: int = -1,
) -> void:
	if preview_image == null or preview_image.is_empty() or result == null:
		return
	_result = result
	_source_session_id = source_session_id
	_source_attempt_id = source_attempt_id
	_candidates = result.square_fit_review_candidates.duplicate(true)
	_preferred_inferred_index = -1
	_add_inferred_review_candidates()
	_draft_source = "manual"
	_selected_candidate_provisional = false
	_validated_bounds = Rect2()
	preview_texture.texture = ImageTexture.create_from_image(preview_image)
	_queue_preview_height_update()
	bounds_overlay.set_result(result)
	_populate_candidates()
	_configure_field_limits()
	
	# Reopen the user's accepted draft when it belongs to the current screenshot.
	if prior_selection != null \
			and prior_selection.session_id == _source_session_id \
			and prior_selection.attempt_id == _source_attempt_id \
			and prior_selection.source_image_size == result.source_size:
		_select_matching_or_manual(prior_selection.grid_origin, prior_selection.grid_size.x)
		if prior_selection.selection_source == "manual":
			_select_manual_option()
			_draft_source = "manual"
	else:
		var selected_index: int = _preferred_inferred_index
		if selected_index < 0:
			selected_index = _find_selected_candidate()
		if selected_index >= 0:
			_select_candidate(selected_index)
		elif not _candidates.is_empty():
			_select_candidate(0)
		else:
			_select_manual_option()
			_set_fields(0, 0, maxi(MIN_PLAYABLE_SIZE_CELLS, int(size_spin.min_value)))
	
	visible = true
	scroll_container.scroll_vertical = 0
	_update_scroll_height()
	_refresh_draft()
	candidate_selector.grab_focus()


## Closes the review without accepting or changing any bounds.
func cancel_review() -> void:
	if not visible:
		return
	visible = false
	review_cancelled.emit()


## Returns whether the calibration interface is currently active.
func is_review_open() -> bool:
	return visible

#endregion


#region Candidate Controls

## Adds inferred logical squares without marking them as automatic detector selections.
func _add_inferred_review_candidates() -> void:
	# A confirmed complete square remains the default; tentative inference is optional.
	if _result.has_playable_bounds:
		return
	var three_edge: Dictionary = _result.three_edge_inference
	if bool(three_edge.get("available", false)) and not bool(three_edge.get("fully_measured", true)):
		_preferred_inferred_index = _append_inferred_candidate(three_edge, "three_edge_inference")
	var two_edge: Dictionary = _result.two_edge_inference
	if bool(two_edge.get("available", false)):
		var two_edge_index: int = _append_inferred_candidate(two_edge, "two_edge_inference")
		# Keep the inferred placement available, but don't give an unsupported
		# centered offset precedence over a measured, same-size review option.
		if _preferred_inferred_index < 0 \
				and not bool(two_edge.get("review_prefers_measured_offset", false)):
			_preferred_inferred_index = two_edge_index


## Adds one inferred proposal, merging descriptions if its geometry already exists.
func _append_inferred_candidate(inference: Dictionary, source_name: String) -> int:
	var left: int = int(inference["left"])
	var top: int = int(inference["top"])
	var count: int = int(inference["cell_count"])
	if not bool(ScreenshotGridBoundsGeometry.validate(_result, left, top, count).get("valid", false)):
		return -1
	for i in range(_candidates.size()):
		var candidate: Dictionary = _candidates[i]
		if int(candidate["left"]) != left or int(candidate["top"]) != top \
				or int(candidate["cell_count"]) != count:
			continue
		var existing_sources: PackedStringArray = candidate.get("sources", PackedStringArray())
		if not existing_sources.has(source_name):
			existing_sources.append(source_name)
		candidate["sources"] = existing_sources
		candidate["provisional"] = true
		candidate["requires_manual_alignment"] = bool(inference.get("requires_manual_alignment", false))
		_candidates[i] = candidate
		return i
	_candidates.append({
		"left": left,
		"top": top,
		"cell_count": count,
		"sources": PackedStringArray([source_name]),
		"selected": false,
		"provisional": true,
		"requires_manual_alignment": bool(inference.get("requires_manual_alignment", false)),
		"placement_source": str(inference.get("placement_source", "")),
	})
	return _candidates.size() - 1


## Creates one choice for each distinct candidate and a manual-entry option.
func _populate_candidates() -> void:
	candidate_selector.clear()
	for candidate in _candidates:
		var sources: PackedStringArray = candidate.get("sources", PackedStringArray())
		var label: String = "%dx%d at (%d,%d) — %s" % [
			int(candidate["cell_count"]), int(candidate["cell_count"]),
			int(candidate["left"]), int(candidate["top"]),
			", ".join(sources),
		]
		if bool(candidate.get("selected", false)):
			label += " (suggested)"
		if bool(candidate.get("requires_manual_alignment", false)):
			var placement: String = str(candidate.get("placement_source", "centered")).replace("_", " ")
			label += " (position unverified; %s)" % placement
		elif bool(candidate.get("provisional", false)):
			label += " (provisional)"
		candidate_selector.add_item(label)
	_manual_option_index = _candidates.size()
	candidate_selector.add_item("Custom grid-aligned bounds")


## Permits negative grid origins while bounding controls to squares with potential overlap.
func _configure_field_limits() -> void:
	var x_count: int = _result.evidence_vertical_lines_px.size()
	var y_count: int = _result.evidence_horizontal_lines_px.size()
	for spin in [origin_x_spin, origin_y_spin, size_spin]:
		spin.step = 1.0
		spin.rounded = true
	
	# With at most MAX_PLAYABLE_SIZE_CELLS, a more negative start cannot overlap.
	# A start past the last full measured cell cannot overlap regardless of size.
	origin_x_spin.min_value = float(1 - MAX_PLAYABLE_SIZE_CELLS)
	origin_y_spin.min_value = float(1 - MAX_PLAYABLE_SIZE_CELLS)
	origin_x_spin.max_value = float(maxi(0, x_count - 2))
	origin_y_spin.max_value = float(maxi(0, y_count - 2))
	size_spin.min_value = float(MIN_PLAYABLE_SIZE_CELLS)
	size_spin.max_value = float(MAX_PLAYABLE_SIZE_CELLS)


## Finds the alternative currently preferred by the image-analysis pipeline.
func _find_selected_candidate() -> int:
	for i in range(_candidates.size()):
		if bool(_candidates[i].get("selected", false)):
			return i
	return -1


## Restores a draft by matching its geometry or retaining it as a manual choice.
func _select_matching_or_manual(origin: Vector2i, cell_count: int) -> void:
	for i in range(_candidates.size()):
		var candidate: Dictionary = _candidates[i]
		if int(candidate["left"]) == origin.x and int(candidate["top"]) == origin.y and int(candidate["cell_count"]) == cell_count:
			_select_candidate(i)
			return
	_select_manual_option()
	_set_fields(origin.x, origin.y, cell_count)


## Loads a detected candidate into the editable draft.
func _select_candidate(index: int) -> void:
	if index < 0 or index >= _candidates.size():
		return
	var candidate: Dictionary = _candidates[index]
	candidate_selector.select(index)
	var sources: PackedStringArray = candidate.get("sources", PackedStringArray())
	_draft_source = "+".join(sources)
	_selected_candidate_provisional = bool(candidate.get("provisional", false))
	_set_fields(int(candidate["left"]), int(candidate["top"]), int(candidate["cell_count"]))


## Marks the current values as manually entered while preserving their coordinates.
func _select_manual_option() -> void:
	candidate_selector.select(_manual_option_index)
	_draft_source = "manual"
	_selected_candidate_provisional = false


## Assigns numerical fields without interpreting programmatic updates as user edits.
func _set_fields(left: int, top: int, cell_count: int) -> void:
	_updating_fields = true
	origin_x_spin.value = float(left)
	origin_y_spin.value = float(top)
	size_spin.value = float(cell_count)
	_updating_fields = false

#endregion


#region Validation and Acceptance

## Validates a complete logical square, including its visible measured-cell intersection.
func _validate_draft() -> Dictionary:
	var left: int = roundi(origin_x_spin.value)
	var top: int = roundi(origin_y_spin.value)
	var cell_count: int = roundi(size_spin.value)
	var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(_result, left, top, cell_count)
	if not bool(geometry.get("valid", false)):
		return geometry
	
	var geometry_provisional: bool = bool(geometry.get("provisional", false))
	var is_provisional: bool = (
		geometry_provisional
		or _selected_candidate_provisional or not _result.has_playable_bounds
	)
	geometry["provisional"] = is_provisional
	if _draft_source.contains("two_edge_inference"):
		geometry["message"] = (
			"Two observed opposite edges determine the map size, not its position. "
			+ "Adjust the suggested offset if needed; %d measured cells overlap. "
			+ "Confirm Bounds accepts the complete logical square."
		) % int(geometry["visible_cell_count"])
	elif _draft_source.contains("three_edge_inference"):
		geometry["message"] = (
			"Three observed edges imply an offscreen fourth boundary; "
			+ "verify the full square before confirming."
		)
	elif is_provisional and not geometry_provisional:
		geometry["message"] = (
			"The automatic analysis did not confirm these coordinates. "
			+ "Check the proposed square before accepting it."
		)
	return geometry


## Refreshes the draft outline and enables confirmation only for valid geometry.
## Confirm Bounds itself accepts a provisional selection; no separate acknowledgment is required.
func _refresh_draft() -> void:
	if _result == null:
		return
	var validation: Dictionary = _validate_draft()
	var is_valid: bool = bool(validation.get("valid", false))
	_validated_bounds = validation.get("bounds", Rect2()) if is_valid else Rect2()
	
	# Keep the explanation visible independently of the scrollable preview.
	var status_prefix: String = "Invalid — "
	if is_valid:
		status_prefix = "Provisional — " if bool(validation.get("provisional", false)) else "Valid — "
	warning_label.text = status_prefix + str(validation.get("message", ""))
	
	# Provisional bounds are accepted by the Confirm Bounds action itself.
	confirm_button.disabled = not is_valid
	
	# The dashed reference remains the original detector choice, not a user draft.
	var reference: Rect2 = Rect2()
	var show_reference: bool = false
	for candidate in _result.square_fit_review_candidates:
		if not bool(candidate.get("selected", false)):
			continue
		var reference_geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
			_result, int(candidate["left"]), int(candidate["top"]), int(candidate["cell_count"])
		)
		if bool(reference_geometry.get("valid", false)):
			reference = reference_geometry["bounds"]
			show_reference = true
		break
	bounds_overlay.set_bounds(_validated_bounds, reference, show_reference)


## Emits an accepted selection without promoting image-analysis bounds or changing the map.
func _on_confirm_pressed() -> void:
	var validation: Dictionary = _validate_draft()
	if not bool(validation.get("valid", false)):
		_refresh_draft()
		return
	
	var selection := ScreenshotBoundsSelection.new()
	selection.session_id = _source_session_id
	selection.attempt_id = _source_attempt_id
	selection.source_image_size = _result.source_size
	selection.grid_origin = Vector2i(roundi(origin_x_spin.value), roundi(origin_y_spin.value))
	selection.grid_size = Vector2i.ONE * roundi(size_spin.value)
	selection.source_bounds_px = validation["bounds"]
	selection.visible_bounds_px = validation["visible_bounds_px"]
	selection.visible_grid_cells = validation["visible_grid_cells"]
	selection.visible_cell_count = int(validation["visible_cell_count"])
	selection.extends_beyond_image = bool(validation["extends_beyond_image"])
	selection.extends_beyond_measured_grid = bool(validation["extends_beyond_measured_grid"])
	selection.selection_source = _draft_source
	selection.was_provisional = bool(validation.get("provisional", false))
	selection.confirmed_by_user = true
	visible = false
	selection_accepted.emit(selection)

#endregion


#region Input Events

## Loads the selected candidate or retains a manually editable draft.
func _on_candidate_selected(index: int) -> void:
	if index == _manual_option_index:
		_select_manual_option()
	else:
		_select_candidate(index)
	_refresh_draft()


## Treats edited grid coordinates as a custom draft, not an automatic detection.
func _on_field_changed(_value: float) -> void:
	if _updating_fields:
		return
	_select_manual_option()
	_refresh_draft()


## Cancels the active review without affecting other screenshot shortcuts.
func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event.is_action_pressed("ui_cancel") or event.is_echo():
		return
	get_viewport().set_input_as_handled()
	cancel_review()

#endregion
