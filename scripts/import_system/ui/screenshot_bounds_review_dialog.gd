class_name ScreenshotBoundsReviewDialog
extends Control


signal selection_accepted(selection: ScreenshotBoundsSelection)
signal review_cancelled()


const MIN_PLAYABLE_SIZE_CELLS: int = 5
const MAX_SCROLL_HEIGHT: float = 560.0
const MAX_SCROLL_VIEWPORT_RATIO: float = 0.50


var _result: ScreenshotGridResult = null
var _candidates: Array[Dictionary] = []
var _manual_option_index: int = -1
var _updating_fields: bool = false
var _draft_source: String = "manual"
var _selected_candidate_provisional: bool = false
var _validated_bounds: Rect2 = Rect2()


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


## Prevents the review panel from extending beyond the available window height.
func _update_scroll_height() -> void:
	if not is_node_ready():
		return
	var available_height: float = get_viewport_rect().size.y
	var height_limit: float = minf(MAX_SCROLL_HEIGHT, available_height * MAX_SCROLL_VIEWPORT_RATIO)
	var minimum_size: Vector2 = scroll_container.custom_minimum_size
	minimum_size.y = maxf(80.0, height_limit)
	scroll_container.custom_minimum_size = minimum_size

#endregion


#region Review Lifecycle

## Opens a separate editable draft without modifying the screenshot-analysis result.
func open_for_result(
	preview_image: Image,
	result: ScreenshotGridResult,
	prior_selection: ScreenshotBoundsSelection = null
) -> void:
	if preview_image == null or preview_image.is_empty() or result == null:
		return
	_result = result
	_candidates = result.square_fit_review_candidates.duplicate(true)
	_draft_source = "manual"
	_selected_candidate_provisional = false
	_validated_bounds = Rect2()
	preview_texture.texture = ImageTexture.create_from_image(preview_image)
	bounds_overlay.set_result(result)
	_populate_candidates()
	_configure_field_limits()

	# Reopen the user's accepted draft when it belongs to the current screenshot.
	if prior_selection != null and prior_selection.source_image_size == result.source_size:
		_select_matching_or_manual(prior_selection.grid_origin, prior_selection.grid_size.x)
		if prior_selection.selection_source == "manual":
			_select_manual_option()
			_draft_source = "manual"
	else:
		var selected_index: int = _find_selected_candidate()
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
		if bool(candidate.get("provisional", false)):
			label += " (provisional)"
		candidate_selector.add_item(label)
	_manual_option_index = _candidates.size()
	candidate_selector.add_item("Custom grid-aligned bounds")


## Restricts integer fields to the measurable grid without assuming a map origin.
func _configure_field_limits() -> void:
	var x_count: int = _result.evidence_vertical_lines_px.size()
	var y_count: int = _result.evidence_horizontal_lines_px.size()
	for spin in [origin_x_spin, origin_y_spin, size_spin]:
		spin.step = 1.0
		spin.rounded = true
	origin_x_spin.min_value = 0.0
	origin_y_spin.min_value = 0.0
	origin_x_spin.max_value = float(maxi(0, x_count - 1))
	origin_y_spin.max_value = float(maxi(0, y_count - 1))
	size_spin.min_value = float(MIN_PLAYABLE_SIZE_CELLS)
	size_spin.max_value = float(maxi(MIN_PLAYABLE_SIZE_CELLS, mini(x_count, y_count) - 1))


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

#endregion


#region Validation and Acceptance

## Validates square geometry against measured grid lines and original image coordinates.
func _validate_draft() -> Dictionary:
	if _result == null or not _result.has_valid_source() or not _result.has_grid_geometry:
		return {"valid": false, "message": "Grid geometry is not available for calibration."}
	var x_lines: PackedFloat32Array = _result.evidence_vertical_lines_px
	var y_lines: PackedFloat32Array = _result.evidence_horizontal_lines_px
	var left: int = roundi(origin_x_spin.value)
	var top: int = roundi(origin_y_spin.value)
	var count: int = roundi(size_spin.value)
	if count < MIN_PLAYABLE_SIZE_CELLS or left < 0 or top < 0:
		return {"valid": false, "message": "Enter nonnegative grid coordinates and a valid square size."}
	if left + count >= x_lines.size() or top + count >= y_lines.size():
		return {"valid": false, "message": "The chosen square extends beyond the detected screenshot grid. Cropped or missing edges cannot be confirmed in this view."}

	var source_left: float = float(x_lines[left])
	var source_top: float = float(y_lines[top])
	var source_right: float = float(x_lines[left + count])
	var source_bottom: float = float(y_lines[top + count])
	var bounds := Rect2(
		Vector2(source_left, source_top),
		Vector2(source_right - source_left, source_bottom - source_top),
	)
	if bounds.size.x <= 0.0 or bounds.size.y <= 0.0:
		return {"valid": false, "message": "The measured grid lines do not form a valid rectangle."}
	if bounds.position.x < 0.0 or bounds.position.y < 0.0 or bounds.end.x > float(_result.source_size.x) + 1.0 or bounds.end.y > float(_result.source_size.y) + 1.0:
		return {"valid": false, "message": "The proposed bounds extend outside the source image."}

	var reaches_grid_limit: bool = (
		left == 0 or top == 0
		or left + count == x_lines.size() - 1
		or top + count == y_lines.size() - 1
	)
	var is_provisional: bool = reaches_grid_limit or _selected_candidate_provisional
	var status_message: String = "Grid-aligned bounds are valid. Confirm Bounds accepts these coordinates."
	if reaches_grid_limit:
		status_message = "This square touches the edge of the measured grid. Check that the yellow outline matches the playable map before confirming."
	elif _selected_candidate_provisional:
		status_message = "The detector could not confirm this candidate. Check that the yellow outline matches the playable map before confirming."
	return {
		"valid": true,
		"bounds": bounds,
		"provisional": is_provisional,
		"message": status_message,
	}


## Refreshes the live outline and prevents acceptance of invalid or unacknowledged bounds.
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

	# Retain the original selected candidate as a visual reference when edited bounds differ.
	var reference: Rect2 = Rect2()
	var show_reference: bool = false
	for candidate in _candidates:
		if not bool(candidate.get("selected", false)):
			continue
		var left: int = int(candidate["left"])
		var top: int = int(candidate["top"])
		var count: int = int(candidate["cell_count"])
		var x_lines: PackedFloat32Array = _result.evidence_vertical_lines_px
		var y_lines: PackedFloat32Array = _result.evidence_horizontal_lines_px
		if left >= 0 and top >= 0 and left + count < x_lines.size() and top + count < y_lines.size():
			reference = Rect2(
				Vector2(x_lines[left], y_lines[top]),
				Vector2(x_lines[left + count] - x_lines[left], y_lines[top + count] - y_lines[top]),
			)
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
	selection.source_image_size = _result.source_size
	selection.grid_origin = Vector2i(roundi(origin_x_spin.value), roundi(origin_y_spin.value))
	selection.grid_size = Vector2i.ONE * roundi(size_spin.value)
	selection.source_bounds_px = validation["bounds"]
	selection.selection_source = _draft_source
	selection.was_provisional = bool(validation.get("provisional", false))
	selection.confirmed_by_user = true
	visible = false
	selection_accepted.emit(selection)


## Cancels the active review without affecting other screenshot shortcuts.
func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event.is_action_pressed("ui_cancel") or event.is_echo():
		return
	get_viewport().set_input_as_handled()
	cancel_review()

#endregion
