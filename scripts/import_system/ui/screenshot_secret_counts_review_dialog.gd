class_name ScreenshotSecretCountsReviewDialog
extends Control


signal review_submitted(rows: Array[Dictionary], session_id: int, attempt_id: int)


# Drafts belong only to the currently opened review; Save is a controller-mediated request.
var _source_review: ScreenshotHudCountReview = null
var _image: Image = null
var _rows: Array[Dictionary] = []
var _selected_index: int = -1
var _editing_fields: bool = false

# All controls are part of the new review scene, independent of the import dialog's map preview.
@onready var entries_list: ItemList = $CenterContainer/PanelContainer/MarginContainer/Contents/Body/EntriesList
@onready var icon_preview: TextureRect = $CenterContainer/PanelContainer/MarginContainer/Contents/Body/Editor/IconPreview
@onready var source_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/Body/Editor/SourceLabel
@onready var kind_selector: OptionButton = $CenterContainer/PanelContainer/MarginContainer/Contents/Body/Editor/KindSelector
@onready var maximum_known: CheckButton = $CenterContainer/PanelContainer/MarginContainer/Contents/Body/Editor/MaximumKnown
@onready var maximum_spin: SpinBox = $CenterContainer/PanelContainer/MarginContainer/Contents/Body/Editor/MaximumSpin
@onready var evidence_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/Body/Editor/EvidenceLabel
@onready var warning_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/WarningLabel
@onready var discard_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/DiscardButton
@onready var save_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/SaveButton


#region Initialization

## Connects the review controls and initializes room-kind choices from the existing catalog.
func _ready() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	entries_list.item_selected.connect(_on_entry_selected)
	kind_selector.item_selected.connect(_on_kind_selected)
	maximum_known.toggled.connect(_on_maximum_known_toggled)
	maximum_spin.value_changed.connect(_on_maximum_changed)
	discard_button.pressed.connect(cancel_review)
	save_button.pressed.connect(_on_save_pressed)
	
	# Use the canonical catalog only for labels and allowed identities, not settings values.
	kind_selector.add_item("Unknown / not identified")
	kind_selector.set_item_metadata(0, RoomSecretType.Kind.NONE)
	for kind in RoomSecretType.ROOM_SECRET_TYPE_CREATE_ORDER:
		var room_type: RoomSecretType = GameData.room_secret_types.get_type(kind)
		if room_type == null:
			continue
		var item_index: int = kind_selector.item_count
		kind_selector.add_item(room_type.get_display_name())
		kind_selector.set_item_metadata(item_index, int(kind))
	maximum_spin.min_value = 0.0
	maximum_spin.max_value = float(ScreenshotHudCountReview.MAX_MANUAL_COUNT)
	maximum_spin.step = 1.0
	maximum_spin.rounded = true

#endregion


#region Review Lifecycle

## Opens a detached copy of the active attempt's HUD observations for editing.
## [param review] is the session's current review layer, not a mutable detector result.
## [param image] is the full-resolution original screenshot for counter inspection.
func open_review(review: ScreenshotHudCountReview, image: Image) -> void:
	if review == null or image == null or image.is_empty():
		return
	_source_review = review
	_image = image
	_rows = review.get_rows()
	_selected_index = -1
	visible = true
	_refresh_entries()
	if not _rows.is_empty():
		_select_entry(0)
	else:
		warning_label.text = "No HUD counters were located. Missing counters are not zero."
		_save_enabled(false)
	#entries_list.grab_focus()


## Discards local input without changing the attempt's saved review or recognition evidence.
func cancel_review() -> void:
	visible = false
	_source_review = null
	_image = null
	_rows.clear()
	_selected_index = -1
	icon_preview.texture = null


## Reports whether this review is currently blocking the parent import dialog.
func is_review_open() -> bool:
	return visible


## Closes the dialog only when the controller confirms the session accepted its draft.
func acknowledge_saved() -> void:
	cancel_review()


## Keeps a failed save visible so the user can correct any rejected values.
## [param message] describes why the controller rejected the submitted draft.
func show_save_error(message: String) -> void:
	warning_label.text = message

## Cancels this uncommitted draft when the user presses the standard cancel shortcut.
## [param event] is an unhandled input event from the current viewport.
func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or event.is_echo() or not event.is_action_pressed("ui_cancel"):
		return
	get_viewport().set_input_as_handled()
	cancel_review()

#endregion


#region Entry Presentation

## Rebuilds the review list, marking unknown kinds, unreadable maxima, and changed rows.
func _refresh_entries() -> void:
	entries_list.clear()
	var color_problem: Color = Color(1.0, 0.72, 0.35)
	for index in range(_rows.size()):
		var row: Dictionary = _rows[index]
		var kind_name: String = _kind_name(int(row["kind"]))
		var y_name: String = str(row["maximum"]) if int(row["maximum"]) >= 0 else "?"
		var incomplete: bool = int(row["kind"]) == RoomSecretType.Kind.NONE or int(row["maximum"]) < 0
		var prefix: String = "! " if incomplete else "  "
		var suffix: String = " (edited)" if bool(row["edited"]) else ""
		entries_list.add_item("%s#%d  %s  Y=%s%s" % [prefix, index + 1, kind_name, y_name, suffix])
		if incomplete:
			entries_list.set_item_custom_fg_color(index, color_problem)
	if _selected_index >= 0 and _selected_index < _rows.size():
		entries_list.select(_selected_index)
	_validate_draft()


## Displays one selected counter and its untouched source evidence.
## [param index] is a source-counter ordinal from the item list.
func _select_entry(index: int) -> void:
	if index < 0 or index >= _rows.size():
		return
	
	# Keep the visual list selection synchronized with the active editor row.
	_selected_index = index
	entries_list.select(index)
	var row: Dictionary = _rows[index]
	_editing_fields = true
	
	# Preserve unknown as a distinct state; a zero maximum stays a real zero.
	for choice in range(kind_selector.item_count):
		if int(kind_selector.get_item_metadata(choice)) == int(row["kind"]):
			kind_selector.select(choice)
			break
	maximum_known.button_pressed = int(row["maximum"]) >= 0
	maximum_spin.value = float(maxi(0, int(row["maximum"])))
	maximum_spin.editable = maximum_known.button_pressed
	_editing_fields = false
	
	var current_text: String = str(row["raw_current"]) if int(row["raw_current"]) >= 0 else "?"
	var maximum_text: String = str(row["raw_maximum"]) if int(row["raw_maximum"]) >= 0 else "?"
	source_label.text = "Source counter #%d: X/Y = %s/%s   |   Icon: %s" % [
		index + 1, current_text, maximum_text, _kind_name(int(row["raw_kind"]))
	]
	var rects: Dictionary = row["rectangles"]
	var crop_rect: Rect2i = Rect2i()
	for key in ["counter", "icon", "current", "separator", "maximum"]:
		var area: Rect2i = rects.get(key, Rect2i())
		if not area.has_area():
			continue
		crop_rect = crop_rect.merge(area) if crop_rect.has_area() else area
	if crop_rect.has_area():
		# Union all actual source regions before adding context around the HUD icon.
		crop_rect = crop_rect.grow(24).intersection(Rect2i(Vector2i.ZERO, _image.get_size()))
		icon_preview.texture = ImageTexture.create_from_image(_image.get_region(crop_rect))
	else:
		icon_preview.texture = null

	# Display the original recognition evidence for the selected counter.
	var evidence: Dictionary = row["evidence"]
	evidence_label.text = "Recognition: %s | heuristic score: %.3f\nDecision: %s" % [
		str(row["recognition_state"]), float(row["confidence"]),
		str(evidence.get("reason", evidence.get("match_basis", "See diagnostic export")))
	]


## Converts one known catalog kind to its UI label without inventing a default type.
## [param kind] is an observed or manually selected RoomSecretType.Kind value.
func _kind_name(kind: int) -> String:
	if kind == RoomSecretType.Kind.NONE:
		return "Unknown kind"
	# A catalog lookup by kind avoids assuming any particular source HUD order.
	for room_type: RoomSecretType in GameData.room_secret_types.get_all():
		if room_type != null and int(room_type.kind) == kind:
			return room_type.get_display_name()
	return "Unknown kind"

#endregion


#region Editing and Validation

## Selects one source observation without changing the user's existing draft.
## [param index] is the clicked ordinal in the review list.
func _on_entry_selected(index: int) -> void:
	_select_entry(index)


## Updates the selected draft's kind independently of its maximum value.
## [param choice] is the chosen catalog option, including unknown.
func _on_kind_selected(choice: int) -> void:
	if _editing_fields or _selected_index < 0:
		return
	var row: Dictionary = _rows[_selected_index]
	row["kind"] = int(kind_selector.get_item_metadata(choice))
	_update_changed_flag(row)
	_rows[_selected_index] = row
	_refresh_entries()


## Preserves the distinction between an unknown maximum and an observed zero.
## [param known] is true when the user explicitly asserts that Y is readable.
func _on_maximum_known_toggled(known: bool) -> void:
	if _editing_fields or _selected_index < 0:
		return
	maximum_spin.editable = known
	var row: Dictionary = _rows[_selected_index]
	row["maximum"] = int(maximum_spin.value) if known else -1
	_update_changed_flag(row)
	_rows[_selected_index] = row
	_refresh_entries()


## Stores a manually edited right-hand maximum without touching discovered X.
## [param value] is the user's proposed expected maximum Y.
func _on_maximum_changed(value: float) -> void:
	if _editing_fields or _selected_index < 0 or not maximum_known.button_pressed:
		return
	var row: Dictionary = _rows[_selected_index]
	row["maximum"] = int(value)
	_update_changed_flag(row)
	_rows[_selected_index] = row
	_refresh_entries()


## Marks a row as edited only if it differs from its original recognition values.
## [param row] is a detached draft row, updated in place.
func _update_changed_flag(row: Dictionary) -> void:
	row["edited"] = int(row["kind"]) != int(row["raw_kind"]) \
		or int(row["maximum"]) != int(row["raw_maximum"])


## Prevents duplicate identified kinds from being saved as competing maxima.
func _validate_draft() -> void:
	var seen: Dictionary = {}
	var duplicates: PackedStringArray = PackedStringArray()
	var missing: int = 0
	for row in _rows:
		var kind: int = int(row["kind"])
		if kind == RoomSecretType.Kind.NONE or int(row["maximum"]) < 0:
			missing += 1
		if kind == RoomSecretType.Kind.NONE:
			continue
		if seen.has(kind):
			duplicates.append(_kind_name(kind))
		seen[kind] = true
	if not duplicates.is_empty():
		warning_label.text = "Duplicate room types must be corrected: %s" % ", ".join(duplicates)
		_save_enabled(false)
	else:
		warning_label.text = "%d incomplete counter(s) will remain unknown; no game settings are changed." % missing
		_save_enabled(true)


## Enables Save only when the draft is a nonempty, nonconflicting counter set.
## [param enabled] is the current validation result.
func _save_enabled(enabled: bool) -> void:
	save_button.disabled = not enabled


## Requests a session-validated save; a rejected request leaves the dialog open.
func _on_save_pressed() -> void:
	_validate_draft()
	if save_button.disabled or _source_review == null:
		return
	review_submitted.emit(_rows.duplicate(true), _source_review.session_id, _source_review.attempt_id)

#endregion
