class_name ScreenshotImportDialog
extends Control


signal cancel_requested()
signal close_requested()
signal select_screenshot_requested()
signal paste_screenshot_requested()
signal review_bounds_requested()
signal continue_requested()


const MAX_SCROLL_AREA_HEIGHT: float = 620.0
const MAX_SCROLL_VIEWPORT_RATIO: float = 0.65


var _processing: bool = false
var _drop_hovered: bool = false
var _scroll_area_update_queued: bool = false
var _analysis_result: ScreenshotGridResult = null
var _effective_bounds: ScreenshotEffectiveBounds = null
var _ready_for_recognition: bool = false


@onready var input_container: VBoxContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/InputContainer
@onready var select_screenshot_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/InputContainer/SelectScreenshotButton
@onready var drop_target_title_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/InputContainer/DropTargetPanel/DropTargetMargin/DropTargetContents/DropTargetTitleLabel
@onready var overall_progress_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/OverallProgressLabel
@onready var overall_progress_bar: ProgressBar = $CenterContainer/PanelContainer/MarginContainer/Contents/OverallProgressBar
@onready var stage_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/StageLabel
@onready var current_progress_detail_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/CurrentProgressDetailLabel
@onready var cell_progress_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/CellProgressLabel
@onready var progress_bar: ProgressBar = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressBar
@onready var smooth_scroll_container: SmoothScrollContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer
@onready var scroll_content: VBoxContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ScrollContent
@onready var message_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ScrollContent/MessageLabel
@onready var preview_container: VBoxContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ScrollContent/PreviewContainer
@onready var preview_texture: TextureRect = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ScrollContent/PreviewContainer/PreviewTexture
@onready var preview_status_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ScrollContent/PreviewContainer/PreviewStatusLabel
@onready var preview_mode_selector: OptionButton = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ScrollContent/PreviewContainer/PreviewModeSelector
@onready var user_preview_overlay: ScreenshotImportPreviewOverlay = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ScrollContent/PreviewContainer/PreviewTexture/UserPreviewOverlay
@onready var diagnostics_toggle: CheckButton = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ScrollContent/PreviewContainer/DiagnosticsToggle
@onready var diagnostic_details_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ScrollContent/DiagnosticDetailsLabel
@onready var grid_debug_overlay: ScreenshotGridDebugOverlay = $CenterContainer/PanelContainer/MarginContainer/Contents/SmoothScrollContainer/ScrollContent/PreviewContainer/PreviewTexture/GridDebugOverlay
@onready var close_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/CloseButton
@onready var continue_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/ContinueButton
@onready var review_bounds_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/ReviewBoundsButton
@onready var bounds_review_dialog: ScreenshotBoundsReviewDialog = $ScreenshotBoundsReviewDialog


#region Initialization

## Connects the dialog controls and initializes the progress display.
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	
	# Connect the screenshot selection and dialog dismissal controls.
	select_screenshot_button.pressed.connect(_on_select_screenshot_button_pressed)
	close_button.pressed.connect(_on_close_button_pressed)
	review_bounds_button.pressed.connect(_on_review_bounds_pressed)
	
	continue_button.pressed.connect(_on_continue_pressed)
	diagnostics_toggle.toggled.connect(_on_diagnostics_toggled)
	preview_mode_selector.clear()
	preview_mode_selector.add_item("Screenshot overlay")
	preview_mode_selector.add_item("Reconstructed map (available after occupancy)")
	preview_mode_selector.set_item_disabled(1, true)
	preview_mode_selector.select(0)
	
	# Recompute the scroll viewport after window resizing or content relayout.
	get_viewport().size_changed.connect(_queue_scroll_area_update)
	scroll_content.resized.connect(_queue_scroll_area_update)
	
	visible = false

#endregion


#region Workflow Presentation

## Updates the overall stage-count indicator without estimating elapsed work time.
func set_workflow_stage(stage: int) -> void:
	match stage:
		ScreenshotImportSession.Stage.PREPARING_IMAGE:
			_set_completed_stages(0)
		ScreenshotImportSession.Stage.ANALYZING_GRID:
			_set_completed_stages(1)
		ScreenshotImportSession.Stage.AWAITING_BOUNDS:
			_refresh_checkpoint()
		_:
			pass


## Updates the boundary checkpoint only from a validated session resolution.
func set_effective_bounds(bounds: ScreenshotEffectiveBounds) -> void:
	_effective_bounds = bounds
	_ready_for_recognition = false
	user_preview_overlay.set_effective_bounds(bounds)
	_refresh_checkpoint()


## Displays an image as soon as its preview is decoded, before grid analysis ends.
func show_processing_preview(preview: Image) -> void:
	if not _processing or preview == null or preview.is_empty():
		return
	if preview_texture.texture == null:
		preview_texture.texture = ImageTexture.create_from_image(preview)
	preview_container.visible = true
	preview_status_label.text = "Screenshot decoded; grid analysis in progress."
	_queue_scroll_area_update()


## Advances the UI to the next-workflow checkpoint without inventing room results.
func show_ready_for_recognition(bounds: ScreenshotEffectiveBounds) -> void:
	if bounds == null:
		return
	_ready_for_recognition = true
	stage_label.text = "Playable bounds accepted"
	message_label.text = (
		"Bounds are ready for room recognition. That processing stage is not implemented yet; "
		+ "no changes have been applied to the map."
	)
	continue_button.disabled = true
	_refresh_checkpoint()


## Shows how many of the seven planned workflow stages have actually completed.
func _set_completed_stages(count: int) -> void:
	const PLANNED_STAGES: int = 7
	var done: int = clampi(count, 0, PLANNED_STAGES)
	overall_progress_bar.min_value = 0.0
	overall_progress_bar.max_value = float(PLANNED_STAGES)
	overall_progress_bar.value = float(done)
	overall_progress_label.text = "Overall: %d of %d planned stages completed (%d%% of stages)" % [
		done, PLANNED_STAGES, roundi(float(done) / float(PLANNED_STAGES) * 100.0)
	]


## Refreshes controls and restrained status from the current effective bounds.
func _refresh_checkpoint() -> void:
	if _analysis_result == null:
		return
	var has_bounds: bool = _effective_bounds != null
	_set_completed_stages(2 if has_bounds else 1)
	continue_button.visible = true
	continue_button.disabled = not has_bounds or _processing or _ready_for_recognition
	if not has_bounds:
		if not _analysis_result.has_grid_geometry:
			preview_status_label.text = "Grid geometry unavailable; boundary confirmation is not possible."
			message_label.text = "No usable grid geometry was detected. The current map is unchanged."
		else:
			preview_status_label.text = "Yellow dashed: unconfirmed proposal. Review Bounds to continue."
			message_label.text = "Playable bounds require review. The current map is unchanged."
		return

	var origin: Vector2i = _effective_bounds.grid_origin
	var count: int = _effective_bounds.grid_size.x
	var origin_name: String = "Manually accepted" if _effective_bounds.source == ScreenshotEffectiveBounds.Source.USER_ACCEPTED else "Automatically confirmed"
	preview_status_label.text = "%s: %dx%d at (%d,%d)%s" % [
		origin_name, count, count, origin.x, origin.y,
		" — some cells extend outside the screenshot" if _effective_bounds.extends_beyond_image else ""
	]
	if not _ready_for_recognition:
		message_label.text = "Playable bounds resolved. Continue is available; no rooms have been analyzed yet."


## Makes the heavy diagnostic overlay and detailed text explicitly opt-in.
func _on_diagnostics_toggled(enabled: bool) -> void:
	user_preview_overlay.visible = not enabled
	grid_debug_overlay.visible = enabled and _analysis_result != null
	diagnostic_details_label.visible = enabled and _analysis_result != null
	_queue_scroll_area_update()

#endregion


#region Dialog Views

## Displays the screenshot selection controls and resets the previous result.
func show_input() -> void:
	_processing = false
	visible = true
	
	# Show selection controls without presenting processing or result details.
	input_container.visible = true
	stage_label.visible = false
	progress_bar.visible = false
	message_label.visible = false
	preview_container.visible = false
	preview_texture.texture = null
	smooth_scroll_container.visible = false
	smooth_scroll_container.scroll_vertical = 0
	set_bounds_review_available(false)
	
	# Remove presentation and session results belonging to an earlier screenshot.
	_analysis_result = null
	_effective_bounds = null
	_ready_for_recognition = false
	user_preview_overlay.clear_preview()
	grid_debug_overlay.clear_result()
	diagnostics_toggle.button_pressed = false
	diagnostics_toggle.visible = false
	diagnostic_details_label.visible = false
	continue_button.visible = false
	cell_progress_label.visible = false
	overall_progress_label.visible = false
	overall_progress_bar.visible = false
	current_progress_detail_label.visible = false
	
	# Reset the drop-target visuals whenever the selection view is shown.
	_drop_hovered = false
	_update_drop_target_state()
	
	# Restore the dialog dismissal control and focus the primary action.
	close_button.text = "Close"
	close_button.disabled = false
	select_screenshot_button.grab_focus()


## Returns whether the dialog is accepting new screenshot input.
func is_waiting_for_input() -> bool:
	return is_visible_in_tree() and input_container.visible and not _processing


## Displays the progress dialog for a newly selected screenshot.
func begin() -> void:
	_processing = true
	visible = true
	
	# Replace screenshot selection controls with processing feedback.
	input_container.visible = false
	overall_progress_label.visible = true
	overall_progress_bar.visible = true
	current_progress_detail_label.visible = true
	_set_completed_stages(0)
	_analysis_result = null
	_effective_bounds = null
	_ready_for_recognition = false
	user_preview_overlay.clear_preview()
	grid_debug_overlay.clear_result()
	diagnostics_toggle.button_pressed = false
	diagnostics_toggle.visible = false
	diagnostic_details_label.visible = false
	continue_button.visible = false
	cell_progress_label.visible = false
	stage_label.visible = true
	progress_bar.visible = true
	message_label.visible = true
	smooth_scroll_container.visible = true
	smooth_scroll_container.scroll_vertical = 0
	set_bounds_review_available(false)
	
	# Clear the drop-target feedback while processing is active.
	_drop_hovered = false
	_update_drop_target_state()
	
	stage_label.text = "Preparing screenshot"
	message_label.text = "Reading the selected image."
	progress_bar.indeterminate = true
	progress_bar.min_value = 0.0
	progress_bar.max_value = 1.0
	progress_bar.value = 0.0
	preview_container.visible = false
	preview_texture.texture = null
	# Keep the preview overlay hidden until new diagnostic data is ready.
	grid_debug_overlay.clear_result()
	close_button.text = "Cancel"
	close_button.disabled = false
	
	# Update scroll area after setting contents.
	_queue_scroll_area_update()


## Updates the current processing stage and its measured progress.
func set_stage(stage: String, completed: int, total: int, indeterminate: bool) -> void:
	if not _processing:
		return
	
	stage_label.text = stage
	current_progress_detail_label.text = (
		"Current operation: working (count unavailable)" if indeterminate or total <= 0
		else "%d / %d completed (%d%% of measured work)" % [
			clampi(completed, 0, total), total, roundi(float(clampi(completed, 0, total)) / float(total) * 100.0)
		]
	)
	progress_bar.indeterminate = indeterminate or total <= 0
	if not progress_bar.indeterminate:
		progress_bar.min_value = 0.0
		progress_bar.max_value = float(maxi(1, total))
		progress_bar.value = float(clampi(completed, 0, total))


## Displays the decoded screenshot preview without modifying the active map.
func show_prepared(image: Image, preview: Image, file_name: String) -> void:
	_processing = false
	
	# Display the completed result instead of the screenshot selection view.
	input_container.visible = false
	overall_progress_label.visible = true
	overall_progress_bar.visible = true
	current_progress_detail_label.visible = true
	stage_label.visible = true
	progress_bar.visible = true
	message_label.visible = true
	smooth_scroll_container.visible = true
	set_bounds_review_available(false)
	
	# Reset the drop-target feedback after processing finishes.
	_drop_hovered = false
	_update_drop_target_state()
	
	stage_label.text = "Grid analysis finished"
	message_label.text = "%s — %d × %d pixels. No changes were made to the map." % [
		file_name, image.get_width(), image.get_height()
	]
	current_progress_detail_label.text = "Current operation complete"
	progress_bar.indeterminate = false
	progress_bar.max_value = 1.0
	progress_bar.value = 1.0
	if preview_texture.texture == null:
		preview_texture.texture = ImageTexture.create_from_image(preview)
	preview_container.visible = true
	close_button.text = "Close"
	close_button.disabled = false
	
	# Update scroll area after setting contents.
	_queue_scroll_area_update()


## Displays screenshot grid diagnostics over the prepared image preview.
func show_grid_diagnostics(result: ScreenshotGridResult) -> void:
	if result == null or _processing or not preview_container.visible:
		return
	
	# Keep diagnostic evidence optional; the normal preview shows only grid/bounds.
	_analysis_result = result
	grid_debug_overlay.set_result(result)
	user_preview_overlay.set_analysis_result(result)
	user_preview_overlay.set_effective_bounds(_effective_bounds)
	# The debug component makes itself visible in set_result(); restore the
	# normal uncluttered mode unless diagnostics were explicitly requested.
	grid_debug_overlay.visible = diagnostics_toggle.button_pressed
	user_preview_overlay.visible = not diagnostics_toggle.button_pressed
	diagnostic_details_label.text = result.status_message
	if not result.warnings.is_empty():
		diagnostic_details_label.text += "\nWarnings:\n" + "\n".join(result.warnings)
	diagnostics_toggle.visible = true
	_refresh_checkpoint()


## Displays an error and keeps screenshot selection available for another attempt.
func show_error(message: String) -> void:
	_show_selection_message("Screenshot could not be prepared", message)
	set_bounds_review_available(false)


## Displays the result of a cancelled screenshot preparation task.
func show_cancelled() -> void:
	_show_selection_message("Screenshot preparation cancelled", "The current map was not changed.")
	set_bounds_review_available(false)


## Displays a message with the screenshot selection controls available.
func _show_selection_message(title: String, message: String) -> void:
	_processing = false
	visible = true
	
	# Restore the selection controls and hide any stale preview or progress bar.
	input_container.visible = true
	_analysis_result = null
	_effective_bounds = null
	_ready_for_recognition = false
	user_preview_overlay.clear_preview()
	grid_debug_overlay.clear_result()
	diagnostics_toggle.button_pressed = false
	diagnostics_toggle.visible = false
	diagnostic_details_label.visible = false
	continue_button.visible = false
	overall_progress_label.visible = false
	overall_progress_bar.visible = false
	current_progress_detail_label.visible = false
	cell_progress_label.visible = false
	stage_label.visible = true
	progress_bar.visible = false
	message_label.visible = true
	preview_container.visible = false
	preview_texture.texture = null
	smooth_scroll_container.visible = true
	smooth_scroll_container.scroll_vertical = 0
	
	# Remove measurements from the previous screenshot when returning to selection.
	grid_debug_overlay.clear_result()
	
	# Reset the drop target and present the result message.
	_drop_hovered = false
	_update_drop_target_state()
	stage_label.text = title
	message_label.text = message
	progress_bar.indeterminate = false
	progress_bar.value = 0.0
	close_button.text = "Close"
	close_button.disabled = false
	
	# Update scroll area after setting contents.
	_queue_scroll_area_update()


## Enables manual boundary review when reliable grid indices are available.
func set_bounds_review_available(available: bool) -> void:
	review_bounds_button.visible = available
	review_bounds_button.disabled = not available or _processing


## Displays the accepted user selection without marking image analysis as confirmed.
func show_bounds_selection_acknowledged(selection: ScreenshotBoundsSelection) -> void:
	# The controller updates the effective-bounds snapshot first; it is the
	# only trusted source for the main preview and Continue availability.
	if _effective_bounds != null:
		_refresh_checkpoint()

#endregion


#region Input Events

## Handles the cancel shortcut while the progress dialog is visible.
func _unhandled_key_input(event: InputEvent) -> void:
	if bounds_review_dialog.is_review_open():
		return
	
	if not is_visible_in_tree() or event.is_echo() or not event.is_action_pressed("ui_cancel"):
		return
	
	get_viewport().set_input_as_handled()
	_on_close_button_pressed()


## Requests clipboard image input when the selection view receives a paste shortcut.
func _input(event: InputEvent) -> void:
	# Browser clipboard input is handled through the page's paste event.
	if OS.has_feature("web"):
		return
	
	if not is_visible_in_tree() or not input_container.visible or _processing:
		return
	if not (event is InputEventKey):
		return
	
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return
	
	# Recognize the platform paste shortcut without affecting other key presses.
	var paste_modifier_pressed: bool = key_event.ctrl_pressed or key_event.meta_pressed
	var paste_key_pressed: bool = key_event.keycode == KEY_V or key_event.physical_keycode == KEY_V
	if not paste_modifier_pressed or not paste_key_pressed:
		return
	
	get_viewport().set_input_as_handled()
	paste_screenshot_requested.emit()


## Cancels active processing or closes the completed dialog.
func _on_close_button_pressed() -> void:
	if bounds_review_dialog.is_review_open():
		return
	
	if close_button.disabled:
		return
	
	if _processing:
		close_button.disabled = true
		close_button.text = "Cancelling..."
		cancel_requested.emit()
		return
	
	visible = false
	close_requested.emit()


## Requests a screenshot file selection when the dialog is idle.
func _on_select_screenshot_button_pressed() -> void:
	# Accept selection only while the dialog is waiting for screenshot input.
	if not is_waiting_for_input():
		return
	
	select_screenshot_requested.emit()


## Defers scroll sizing until the label and preview have completed their layout.
func _queue_scroll_area_update() -> void:
	if _scroll_area_update_queued:
		return
	_scroll_area_update_queued = true
	call_deferred("_update_scroll_area")


## Fits short content naturally and caps longer content to the current viewport.
func _update_scroll_area() -> void:
	_scroll_area_update_queued = false
	if not is_node_ready() or not smooth_scroll_container.visible:
		return

	var max_height: float = minf(
		MAX_SCROLL_AREA_HEIGHT, get_viewport_rect().size.y * MAX_SCROLL_VIEWPORT_RATIO
	)
	var content_height: float = scroll_content.get_combined_minimum_size().y
	var desired_height: float = minf(content_height, maxf(80.0, max_height))
	if not is_equal_approx(smooth_scroll_container.custom_minimum_size.y, desired_height):
		var minimum_size: Vector2 = smooth_scroll_container.custom_minimum_size
		minimum_size.y = desired_height
		smooth_scroll_container.custom_minimum_size = minimum_size


## Requests calibration only after screenshot processing has finished.
func _on_review_bounds_pressed() -> void:
	if _processing or not review_bounds_button.visible or bounds_review_dialog.is_review_open():
		return
	review_bounds_requested.emit()


## Requests progression only after the session has valid effective bounds.
func _on_continue_pressed() -> void:
	if _processing or _ready_for_recognition or _effective_bounds == null:
		return
	continue_requested.emit()

#endregion


#region Drop Target Feedback

## Updates the drop-target appearance while a file is dragged over the dialog.
func set_drop_hovered(is_hovered: bool) -> void:
	if _drop_hovered == is_hovered:
		return
	
	_drop_hovered = is_hovered
	_update_drop_target_state()


## Refreshes the drop-target text according to its current hover state.
func _update_drop_target_state() -> void:
	if _drop_hovered:
		drop_target_title_label.text = "Release to import the screenshot"
	else:
		drop_target_title_label.text = "Drag and drop a screenshot here"

#endregion
