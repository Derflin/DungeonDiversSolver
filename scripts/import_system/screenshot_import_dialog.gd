class_name ScreenshotImportDialog
extends Control


signal cancel_requested()
signal close_requested()
signal select_screenshot_requested()
signal paste_screenshot_requested()
signal review_bounds_requested()
signal review_secret_counts_requested()
signal secret_counts_review_submitted(rows: Array[Dictionary], session_id: int, attempt_id: int)
signal continue_requested()


const MAX_SCROLL_AREA_HEIGHT: float = 620.0
const MAX_SCROLL_VIEWPORT_RATIO: float = 0.65
const SCROLL_BOTTOM_TOLERANCE: float = 20.0


@export_group("Display Transitions", "transition_")
@export_range(0.0, 1.0, 0.01) var transition_open_duration: float = 0.30
@export_range(0.0, 1.0, 0.01) var transition_close_duration: float = 0.27


# Independent of screenshot processing and the progressive-scroll tween.
var _display_transition_tween: Tween = null
var _display_closing: bool = false

# UI-local lifecycle and drag/scroll state. The authoritative screenshot
# attempt and effective-bounds provenance remain in ScreenshotImportSession.
var _processing: bool = false
var _drop_hovered: bool = false
var _scroll_area_update_queued: bool = false

# Preview follow state is UI-local; no screenshot observations are modified.
var _scroll_follow_suspended: bool = false
var _scroll_bar_dragging: bool = false
var _preview_interacting: bool = false
var _last_scroll_value: float = 0.0
var _scroll_follow_update_queued: bool = false
var _scroll_layout_epoch: int = 0
var _processing_indicator_tween: Tween = null

# Cached results for presentation only; never used to modify game state.
var _analysis_result: ScreenshotGridResult = null
var _effective_bounds: ScreenshotEffectiveBounds = null
# Display-only leading proposal; it is never accepted by the dialog itself.
var _bounds_proposal: Dictionary = {}
var _ready_for_recognition: bool = false

# Presentation-only reference; the session remains the source of truth.
var _occupancy_grid: ScreenshotCellGrid = null
# Directional observations are a read-only presentation reference.
# The session remains responsible for result ownership and invalidation.
var _room_properties: ScreenshotRoomPropertyGrid = null
var _room_properties_processing: bool = false
# Type classifications are a presentation reference owned by the active session.
var _room_types: ScreenshotRoomTypeGrid = null
# Proposed HUD observations remain owned by the import session, never the UI.
var _hud_counter_set: ScreenshotHudCounterSet = null
# Editable corrections are separate from immutable recognition evidence.
var _hud_count_review: ScreenshotHudCountReview = null
# Only a validated current-attempt proposal enables the final read-only summary.
var _import_summary_ready: bool = false
# A user-facing validation failure, never a reconstructed detector result.
var _summary_validation_error: String = ""
# A source-geometry capability; the visible action is derived from the workflow stage.
var _bounds_review_available: bool = false

# Enables both preview modes during the presentation-only final result reveal.
var _final_reveal_active: bool = false

# Inspector state is local to presentation and never edits the cell grid.
var _inspected_cell: ScreenshotCellObservation = null


# Selection view and its input-status feedback.
@onready var input_container: VBoxContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/InputContainer
@onready var select_screenshot_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/InputContainer/SelectScreenshotButton
@onready var drop_target_title_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/InputContainer/DropTargetPanel/DropTargetMargin/DropTargetContents/DropTargetTitleLabel
@onready var selection_status_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/InputContainer/SelectionStatusLabel
# Processing view: overall/stage progress and scrollable result preview.
@onready var progress_container: VBoxContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer
@onready var overall_progress_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/OverallProgressLabel
@onready var overall_progress_bar: ProgressBar = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/OverallProgressBar
@onready var stage_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/StageLabel
@onready var current_progress_detail_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/CurrentProgressDetailLabel
@onready var cell_progress_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/CellProgressLabel
@onready var current_progress_bar: ProgressBar = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/CurrentProgressBar
@onready var smooth_scroll_container: SmoothScrollContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer
@onready var scroll_content: VBoxContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent
@onready var message_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/MessageLabel
@onready var processing_indicator: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/ProcessingIndicator
@onready var preview_margin_container: MarginContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer
@onready var preview_container: VBoxContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer
@onready var preview_texture: TextureRect = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/PreviewTexture
@onready var preview_status_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/PreviewStatusLabel
@onready var preview_separator_margin: MarginContainer = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/PreviewSeparatorMargin
@onready var secret_counts_summary_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/SecretCountsSummaryLabel
@onready var preview_mode_selector: OptionButton = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/PreviewModeSelector
@onready var reconstructed_preview: ScreenshotImportReconstructedPreview = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/ReconstructedPreview
@onready var occupancy_legend_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/OccupancyLegendLabel
@onready var cell_inspection_toggle: CheckButton = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/CellInspectionToggle
@onready var cell_inspection_details_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/CellInspectionDetailsLabel
@onready var user_preview_overlay: ScreenshotImportPreviewOverlay = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/PreviewTexture/UserPreviewOverlay
@onready var diagnostics_toggle: CheckButton = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/DiagnosticsToggle
@onready var diagnostic_details_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/DiagnosticDetailsLabel
@onready var grid_debug_overlay: ScreenshotGridDebugOverlay = $CenterContainer/PanelContainer/MarginContainer/Contents/ProgressContainer/SmoothScrollContainer/ScrollContent/PreviewMarginContainer/PreviewContainer/PreviewTexture/GridDebugOverlay
# Dialog actions stay outside ProgressContainer so Close works in both views.
@onready var close_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/CloseButton
@onready var continue_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/ContinueButton
@onready var review_bounds_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/ReviewBoundsButton
@onready var review_secret_counts_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/ReviewSecretCountsButton
# Independent review modals commit only through guarded controller signals.
@onready var bounds_review_dialog: ScreenshotBoundsReviewDialog = $ScreenshotBoundsReviewDialog
@onready var secret_counts_review_dialog: ScreenshotSecretCountsReviewDialog = $ScreenshotSecretCountsReviewDialog
@onready var import_summary_dialog: ScreenshotImportSummaryDialog = $ScreenshotImportSummaryDialog


#region Initialization

## Connects the dialog controls and initializes the progress display.
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	
	# Connect the screenshot selection and dialog dismissal controls.
	select_screenshot_button.pressed.connect(_on_select_screenshot_button_pressed)
	close_button.pressed.connect(_on_close_button_pressed)
	review_bounds_button.pressed.connect(_on_review_bounds_pressed)
	review_secret_counts_button.pressed.connect(_on_review_secret_counts_pressed)
	secret_counts_review_dialog.review_submitted.connect(_on_secret_counts_review_submitted)
	
	continue_button.pressed.connect(_on_continue_pressed)
	diagnostics_toggle.toggled.connect(_on_diagnostics_toggled)
	cell_inspection_toggle.toggled.connect(_on_cell_inspection_toggled)
	preview_texture.gui_input.connect(_on_screenshot_preview_gui_input)
	reconstructed_preview.gui_input.connect(_on_reconstructed_preview_gui_input)
	preview_mode_selector.clear()
	preview_mode_selector.add_item("Screenshot overlay")
	preview_mode_selector.add_item("Reconstructed occupancy map")
	preview_mode_selector.set_item_disabled(1, true)
	preview_mode_selector.select(0)
	preview_mode_selector.item_selected.connect(_on_preview_mode_selected)
	
	# Recompute after content, viewport, or available vertical scroll range changes.
	get_viewport().size_changed.connect(_queue_scroll_area_update)
	scroll_content.resized.connect(_queue_scroll_area_update)
	var vertical_bar: ScrollBar = smooth_scroll_container.get_v_scroll_bar()
	vertical_bar.changed.connect(_queue_scroll_area_update)
	vertical_bar.value_changed.connect(_on_scroll_value_changed)
	_last_scroll_value = vertical_bar.value
	
	# Initialize review-action visibility from the empty import presentation.
	_refresh_review_action_visibility()
	visible = false

#endregion


#region Display Transitions

## Stops a previous root-opacity transition before changing its direction.
func _stop_display_transition() -> void:
	if _display_transition_tween != null and _display_transition_tween.is_valid():
		_display_transition_tween.kill()
	_display_transition_tween = null


## Immediately sets the importer's root opacity.
## [param alpha] is the desired opacity from zero to one.
func _set_display_alpha(alpha: float) -> void:
	var display_modulate: Color = modulate
	display_modulate.a = clampf(alpha, 0.0, 1.0)
	modulate = display_modulate


## Shows the importer with a fade only when it was previously hidden.
## Switching from input to processing while visible must not restart the fade.
func _show_with_fade() -> void:
	if visible or _display_closing:
		return
	
	_stop_display_transition()
	_set_display_alpha(0.0)
	visible = true
	
	if transition_open_duration <= 0.0:
		_set_display_alpha(1.0)
		return
	
	_display_transition_tween = create_tween()
	_display_transition_tween.set_trans(Tween.TRANS_QUAD)
	_display_transition_tween.set_ease(Tween.EASE_OUT)
	_display_transition_tween.tween_property(self, "modulate:a", 1.0, transition_open_duration)


## Closes the importer visually without committing or cancelling its session.
## Caller decides whether to emit close_requested after the fade completes.
func close_with_fade() -> void:
	if not visible or _display_closing:
		return
	
	_display_closing = true
	close_button.disabled = true
	_stop_display_transition()
	
	if transition_close_duration > 0.0:
		var closing_tween: Tween = create_tween()
		_display_transition_tween = closing_tween
		closing_tween.set_trans(Tween.TRANS_QUAD)
		closing_tween.set_ease(Tween.EASE_OUT)
		closing_tween.tween_property(self, "modulate:a", 0.0, transition_close_duration)
		await closing_tween.finished
		if _display_transition_tween != closing_tween:
			return
	
	_display_transition_tween = null
	visible = false
	_set_display_alpha(1.0)
	_display_closing = false

#endregion


#region Workflow and Bounds

## Updates the overall stage-count indicator without estimating elapsed work time.
func set_workflow_stage(stage: int) -> void:
	match stage:
		ScreenshotImportSession.Stage.PREPARING_IMAGE:
			_set_completed_stages(0)
		ScreenshotImportSession.Stage.ANALYZING_GRID:
			_set_completed_stages(1)
		ScreenshotImportSession.Stage.ANALYZING_OCCUPANCY:
			_set_completed_stages(2)
		ScreenshotImportSession.Stage.OCCUPANCY_READY:
			_set_completed_stages(3)
		ScreenshotImportSession.Stage.ANALYZING_ROOM_PROPERTIES:
			_set_completed_stages(3)
		ScreenshotImportSession.Stage.CARDINAL_CONNECTIONS_READY:
			_set_completed_stages(3)
		ScreenshotImportSession.Stage.DIAGONAL_CONNECTIONS_READY:
			_set_completed_stages(3)
		ScreenshotImportSession.Stage.ROOM_PROPERTIES_READY:
			_set_completed_stages(4)
		ScreenshotImportSession.Stage.ROOM_TYPE_SIGNATURES_READY:
			_set_completed_stages(5)
		ScreenshotImportSession.Stage.ANALYZING_HUD_COUNTERS:
			_set_completed_stages(5)
		ScreenshotImportSession.Stage.HUD_COUNTER_LOCATIONS_READY:
			_set_completed_stages(5)
		ScreenshotImportSession.Stage.HUD_COUNTERS_READY:
			_set_completed_stages(6)
		ScreenshotImportSession.Stage.AWAITING_BOUNDS:
			_refresh_checkpoint()
		_:
			pass


## Updates the boundary checkpoint only from a validated session resolution.
func set_effective_bounds(bounds: ScreenshotEffectiveBounds) -> void:
	_effective_bounds = bounds
	_ready_for_recognition = false
	if bounds != null:
		_bounds_proposal.clear()
	user_preview_overlay.set_effective_bounds(bounds)
	_refresh_checkpoint()
	_queue_scroll_area_update()


## Displays an attempt-local proposal without accepting the candidate as map bounds.
## [param proposal] is the current leading square returned by the session.
func set_bounds_proposal(proposal: Dictionary) -> void:
	_bounds_proposal = proposal.duplicate(true)
	_refresh_checkpoint()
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

#endregion


#region Occupancy Presentation

## Starts occupancy recognition without displaying fabricated per-cell results.
func show_occupancy_processing(grid: ScreenshotCellGrid) -> void:
	if grid == null:
		return
	
	_final_reveal_active = false
	_processing = true
	_ready_for_recognition = true
	_occupancy_grid = grid
	# Once room analysis starts, changing bounds would invalidate the derived results.
	_refresh_review_action_visibility()
	_clear_cell_inspection()
	user_preview_overlay.set_cell_grid(grid)
	reconstructed_preview.set_cell_grid(grid)
	preview_mode_selector.set_item_disabled(1, true)
	preview_mode_selector.select(0)
	preview_texture.visible = true
	reconstructed_preview.visible = false
	# The occupancy color legend is available only through optional cell evidence.
	occupancy_legend_label.visible = false
	# Begin recognition in the normal user-facing overlay, even if diagnostics
	# were opened while reviewing the playable bounds.
	diagnostics_toggle.set_pressed_no_signal(false)
	diagnostics_toggle.disabled = true
	user_preview_overlay.visible = true
	grid_debug_overlay.visible = false
	diagnostic_details_label.visible = false
	_set_progress_view_active(true)
	_set_completed_stages(2)
	stage_label.text = "Analyzing room occupancy"
	message_label.text = "Examining visible cells. No changes are being made to the map."
	cell_progress_label.visible = true
	cell_progress_label.text = "Preparing cell observations..."
	continue_button.disabled = true
	review_bounds_button.disabled = true
	close_button.text = "Cancel"
	close_button.disabled = false
	current_progress_bar.indeterminate = true
	current_progress_detail_label.text = "Preparing cell analysis"
	_queue_scroll_area_update()


## Highlights the logical cell currently being inspected in the live preview.
func set_active_occupancy_cell(map_cell: Vector2i) -> void:
	if not _processing:
		return
	cell_progress_label.text = "Analyzing map cell (%d, %d)" % [map_cell.x, map_cell.y]
	user_preview_overlay.set_active_cell(map_cell)
	reconstructed_preview.set_active_cell(map_cell)


## Displays the completed classification without regenerating the screenshot.
func set_occupancy_cell_result(cell: ScreenshotCellObservation) -> void:
	if not _processing or _occupancy_grid == null:
		return
	if _occupancy_grid.get_cell(cell.map_cell) != cell:
		return
	user_preview_overlay.notify_cell_classified(cell)
	reconstructed_preview.notify_cell_classified(cell)


## Freezes both previews at the pre-refinement occupancy state while the
## completed authoritative results are revealed in a separate visual pass.
func begin_final_occupancy_reveal(initial_occupancies: Dictionary) -> void:
	if not _processing or _occupancy_grid == null:
		return
	_final_reveal_active = true
	user_preview_overlay.begin_final_reveal(initial_occupancies)
	reconstructed_preview.begin_final_reveal(initial_occupancies)
	preview_mode_selector.set_item_disabled(1, false)
	cell_progress_label.text = "Preparing final occupancy preview..."
	_queue_scroll_area_update()


## Reveals the authoritative result in both views without changing the grid.
func reveal_final_occupancy_cell(cell: ScreenshotCellObservation, completed: int, total: int) -> void:
	if not _final_reveal_active or _occupancy_grid.get_cell(cell.map_cell) != cell:
		return
	user_preview_overlay.reveal_final_cell(cell)
	reconstructed_preview.reveal_final_cell(cell)
	user_preview_overlay.set_active_cell(cell.map_cell)
	reconstructed_preview.set_active_cell(cell.map_cell)
	cell_progress_label.text = "Final cell preview: %d / %d (row %d, column %d)" % [
		completed, total, cell.map_cell.y + 1, cell.map_cell.x + 1
	]


## Removes temporary visual overrides when the reveal completes or is cancelled.
func end_final_occupancy_reveal() -> void:
	_final_reveal_active = false
	user_preview_overlay.end_final_reveal()
	reconstructed_preview.end_final_reveal()
	user_preview_overlay.clear_active_cell()
	reconstructed_preview.clear_active_cell()


## Finishes recognition with a summary and enables the reconstructed occupancy view.
func show_occupancy_complete(grid: ScreenshotCellGrid) -> void:
	if grid == null:
		return
	end_final_occupancy_reveal()
	_processing = false
	_ready_for_recognition = true
	_set_completed_stages(3)
	var counts: Dictionary = grid.get_occupancy_counts()
	stage_label.text = "Cell occupancy analysis finished"
	message_label.text = (
		"Tentative occupancy: %d room, %d empty, %d checked, %d uncertain, "
		+ "%d not analyzed (including offscreen). No map changes were made."
	) % [counts["room"], counts["empty"], counts["checked_empty"],
		counts["uncertain"], counts["not_analyzed"]]
	cell_progress_label.visible = true
	cell_progress_label.text = "Occupancy colors are provisional. Switch preview modes to inspect them."
	user_preview_overlay.clear_active_cell()
	reconstructed_preview.clear_active_cell()
	preview_mode_selector.set_item_disabled(1, false)
	_refresh_optional_diagnostics_ui()
	diagnostics_toggle.disabled = false
	current_progress_detail_label.text = "Current operation complete"
	current_progress_bar.indeterminate = false
	current_progress_bar.min_value = 0.0
	current_progress_bar.max_value = 1.0
	current_progress_bar.value = 1.0
	close_button.text = "Close"
	close_button.disabled = false
	continue_button.disabled = true
	review_bounds_button.disabled = true
	_queue_scroll_area_update()

#endregion


#region Room-Property Presentation

## Receives the canonical property data without changing occupancy results.
func set_room_property_grid(properties: ScreenshotRoomPropertyGrid) -> void:
	_room_properties = properties
	user_preview_overlay.set_room_property_grid(properties)
	reconstructed_preview.set_room_property_grid(properties)
	_queue_scroll_area_update()


## Accepts only the type grid derived from the current directional observations.
## [param types] is the attempt-scoped grid or null during result cleanup.
func set_room_type_grid(types: ScreenshotRoomTypeGrid) -> void:
	# Ignore an unrelated classification grid even when its dimensions match.
	if types != null and (_room_properties == null or not types.matches_room_properties(_room_properties)):
		return
	_room_types = types
	
	# Both preview modes consume the same attempt-scoped result objects.
	user_preview_overlay.set_room_type_grid(types)
	reconstructed_preview.set_room_type_grid(types)
	
	# Refresh an open inspection report when its source becomes available.
	if _inspected_cell != null and cell_inspection_toggle.button_pressed:
		_inspect_cell(_inspected_cell)


## Receives attempt-scoped HUD observations for later inspection without applying them.
## [param counters] is the current session's HUD set or null during cleanup.
func set_hud_counter_set(counters: ScreenshotHudCounterSet) -> void:
	# Ignore stale collections that cannot belong to the displayed room types.
	if counters != null and (_room_types == null \
			or counters.session_id != _room_types.session_id \
			or counters.attempt_id != _room_types.attempt_id):
		return
	_hud_counter_set = counters


## Refreshes only the proposal preview after an attempt-owned review is saved or invalidated.
## [param review] is the active session's review or null during cleanup.
func set_hud_count_review(review: ScreenshotHudCountReview) -> void:
	if review != null and (_hud_counter_set == null or not review.matches_attempt(
			_hud_counter_set.session_id, _hud_counter_set.attempt_id, _hud_counter_set
	)):
		return
	_hud_count_review = review
	_refresh_secret_count_preview()


## Refreshes both previews after one classification result changes.
## [param result] belongs to the currently presented room-type grid.
func notify_room_type_result(result: ScreenshotRoomTypeResult) -> void:
	# Reject outdated results from a cancelled or replaced screenshot attempt.
	if _room_types == null or result == null \
			or _room_types.get_result(result.map_cell) != result:
		return
	
	# Repaint labels and optional icon markers without regenerating textures.
	user_preview_overlay.notify_room_type_result(result)
	reconstructed_preview.notify_room_type_result(result)
	if _inspected_cell != null and _inspected_cell.map_cell == result.map_cell \
			and cell_inspection_toggle.button_pressed:
		_inspect_cell(_inspected_cell)


## Repaints both presentation modes after one evaluated property changes.
func notify_room_property_result(result: ScreenshotRoomPropertyResult) -> void:
	if _room_properties == null or not _room_properties.owns_result(result):
		return
	user_preview_overlay.notify_room_property_result(result)
	reconstructed_preview.notify_room_property_result(result)


## Displays directional analysis progress in the existing reconstructed map view.
func show_room_properties_processing(properties: ScreenshotRoomPropertyGrid) -> void:
	if properties == null or _occupancy_grid == null \
			or not properties.matches_cell_grid(_occupancy_grid):
		return
	set_room_property_grid(properties)
	_processing = true
	_room_properties_processing = true
	_final_reveal_active = false
	_clear_cell_inspection()
	_set_progress_view_active(true)
	_set_completed_stages(3)
	preview_mode_selector.set_item_disabled(1, false)
	preview_mode_selector.select(1)
	_on_preview_mode_selected(1)
	stage_label.text = "Analyzing room properties"
	message_label.text = "Room directions are being examined. The current map is unchanged."
	cell_progress_label.visible = true
	cell_progress_label.text = "Preparing room-property observations..."
	current_progress_detail_label.text = "Preparing room analysis"
	current_progress_bar.indeterminate = true
	diagnostics_toggle.disabled = true
	continue_button.disabled = true
	review_bounds_button.disabled = true
	close_button.text = "Cancel"
	_queue_scroll_area_update()


## Starts cardinal analysis in the reconstructed preview with measured pair progress.
func show_cardinal_connections_processing(properties: ScreenshotRoomPropertyGrid) -> void:
	show_room_properties_processing(properties)
	if not _room_properties_processing:
		return
	stage_label.text = "Analyzing cardinal connections"
	message_label.text = "Examining boundaries between occupied neighboring rooms. The current map is unchanged."
	cell_progress_label.text = "Preparing shared-boundary observations..."
	current_progress_detail_label.text = "Preparing cardinal connections"


## Finishes the cardinal-only pass without claiming all room properties are complete.
func show_cardinal_connections_complete(properties: ScreenshotRoomPropertyGrid) -> void:
	if properties == null or properties != _room_properties \
			or not properties.has_complete_cardinal_connections():
		return
	_processing = false
	_room_properties_processing = false
	_set_completed_stages(3)
	stage_label.text = "Cardinal connection analysis finished"
	var present: int = 0
	var absent: int = 0
	var uncertain: int = 0
	for connection in properties.get_cardinal_connections():
		match connection.state:
			ScreenshotRoomPropertyResult.State.PRESENT:
				present += 1
			ScreenshotRoomPropertyResult.State.ABSENT:
				absent += 1
			ScreenshotRoomPropertyResult.State.UNCERTAIN:
				uncertain += 1
	message_label.text = (
		"Cardinal boundaries: %d connected, %d separated, %d uncertain. "
		+ "Diagonal connections and barricades have not been analyzed. "
		+ "No changes were made to the map."
	) % [present, absent, uncertain]
	cell_progress_label.text = "%d occupied-room boundaries examined" % (present + absent + uncertain)
	user_preview_overlay.clear_active_cell()
	reconstructed_preview.clear_active_cell()
	_refresh_optional_diagnostics_ui()
	diagnostics_toggle.disabled = false
	current_progress_detail_label.text = "Cardinal connection pass complete"
	current_progress_bar.indeterminate = false
	current_progress_bar.min_value = 0.0
	current_progress_bar.max_value = 1.0
	current_progress_bar.value = 1.0
	close_button.text = "Close"
	close_button.disabled = false
	continue_button.disabled = true
	review_bounds_button.disabled = true
	_queue_scroll_area_update()


## Starts diagonal inference with the same synchronized screenshot and map previews.
func show_diagonal_connections_processing(properties: ScreenshotRoomPropertyGrid) -> void:
	show_room_properties_processing(properties)
	if not _room_properties_processing:
		return
	stage_label.text = "Inferring diagonal connections"
	message_label.text = "Evaluating indirect cardinal routes between diagonally adjacent rooms. The map is unchanged."
	cell_progress_label.text = "Preparing diagonal observations..."
	current_progress_detail_label.text = "Preparing diagonal connections"


## Reports diagonal-only results without presenting barricades as analyzed.
func show_diagonal_connections_complete(properties: ScreenshotRoomPropertyGrid) -> void:
	if properties == null or properties != _room_properties \
			or not properties.has_complete_cardinal_connections() \
			or not properties.has_complete_diagonal_connections():
		return
	_processing = false
	_room_properties_processing = false
	_set_completed_stages(3)
	stage_label.text = "Diagonal connection inference finished"
	var present: int = 0
	var absent: int = 0
	var uncertain: int = 0
	for connection in properties.get_diagonal_connections():
		match connection.state:
			ScreenshotRoomPropertyResult.State.PRESENT:
				present += 1
			ScreenshotRoomPropertyResult.State.ABSENT:
				absent += 1
			ScreenshotRoomPropertyResult.State.UNCERTAIN:
				uncertain += 1
	message_label.text = (
		"Diagonal pairs: %d connected, %d separated, %d uncertain. "
		+ "Cardinal results are preserved; barricades have not been analyzed. "
		+ "No changes were made to the map."
	) % [present, absent, uncertain]
	cell_progress_label.text = "%d diagonal room pairs examined" % (present + absent + uncertain)
	user_preview_overlay.clear_active_cell()
	reconstructed_preview.clear_active_cell()
	_refresh_optional_diagnostics_ui()
	diagnostics_toggle.disabled = false
	current_progress_detail_label.text = "Diagonal connection pass complete"
	current_progress_bar.indeterminate = false
	current_progress_bar.min_value = 0.0
	current_progress_bar.max_value = 1.0
	current_progress_bar.value = 1.0
	close_button.text = "Close"
	close_button.disabled = false
	continue_button.disabled = true
	review_bounds_button.disabled = true
	_queue_scroll_area_update()


## Starts directional barricade checks with the existing property-result previews.
func show_barricades_processing(properties: ScreenshotRoomPropertyGrid) -> void:
	show_room_properties_processing(properties)
	if not _room_properties_processing:
		return
	stage_label.text = "Analyzing barricades"
	message_label.text = "Checking interior room edges for directional barricades. The current map is unchanged."
	cell_progress_label.text = "Preparing directional edge observations..."
	current_progress_detail_label.text = "Preparing barricade recognition"


## Shows which room is being evaluated, without inventing property values.
func set_active_room_property_cell(map_cell: Vector2i) -> void:
	if not _processing or _room_properties == null:
		return
	cell_progress_label.text = "Analyzing room (%d, %d)" % [map_cell.x, map_cell.y]
	user_preview_overlay.set_active_cell(map_cell)
	reconstructed_preview.set_active_cell(map_cell)


## Displays completed directional observations without modifying the map state.
func show_room_properties_complete(properties: ScreenshotRoomPropertyGrid) -> void:
	if properties == null or properties != _room_properties or not properties.is_complete():
		return
	_processing = false
	_room_properties_processing = false
	_set_completed_stages(4)
	stage_label.text = "Room-property analysis finished"
	var present: int = 0
	var absent: int = 0
	var uncertain: int = 0
	for barricade in properties.get_barricades():
		match barricade.state:
			ScreenshotRoomPropertyResult.State.PRESENT:
				present += 1
			ScreenshotRoomPropertyResult.State.ABSENT:
				absent += 1
			ScreenshotRoomPropertyResult.State.UNCERTAIN:
				uncertain += 1
	message_label.text = (
		"Barricade sides: %d detected, %d absent, %d uncertain. "
		+ "Cardinal and diagonal connections are also ready. No map changes were made."
	) % [present, absent, uncertain]
	cell_progress_label.text = "%d directional observations evaluated" % properties.get_expected_result_count()
	user_preview_overlay.clear_active_cell()
	reconstructed_preview.clear_active_cell()
	_refresh_optional_diagnostics_ui()
	diagnostics_toggle.disabled = false
	current_progress_detail_label.text = "Current operation complete"
	current_progress_bar.indeterminate = false
	current_progress_bar.max_value = 1.0
	current_progress_bar.value = 1.0
	close_button.text = "Close"
	_queue_scroll_area_update()

## Displays the provisional secret-pattern pass without claiming type recognition.
## [param types] is the current session's room-type evidence grid.
func show_secret_signature_processing(types: ScreenshotRoomTypeGrid) -> void:
	# The presented grid must come from the completed directional snapshot.
	if types == null or types != _room_types or _room_properties == null \
			or not types.matches_room_properties(_room_properties):
		return
	_processing = true
	_room_properties_processing = false
	_clear_cell_inspection()
	_set_progress_view_active(true)
	_set_completed_stages(4)
	
	# Keep both existing preview modes available without drawing type guesses.
	stage_label.text = "Recognizing room types"
	message_label.text = "Comparing visual evidence and assigning supported room types. Uncertain identities remain unresolved."
	cell_progress_label.visible = true
	cell_progress_label.text = "Preparing room signatures..."
	current_progress_detail_label.text = "Preparing room-type visual measurements"
	current_progress_bar.indeterminate = true
	diagnostics_toggle.disabled = true
	continue_button.disabled = true
	review_bounds_button.disabled = true
	close_button.text = "Cancel"
	close_button.disabled = false
	_queue_scroll_area_update()


## Presents the accepted and uncertain room-type results for user review.
## [param types] is the session's completed room-type result grid.
func show_secret_signature_complete(types: ScreenshotRoomTypeGrid) -> void:
	if types == null or types != _room_types or _room_properties == null \
			or not types.matches_room_properties(_room_properties):
		return
	
	_processing = false
	_room_properties_processing = false
	
	# The recognition checkpoint is complete; later HUD/review stages remain pending.
	_set_completed_stages(5)
	stage_label.text = "Room-type recognition ready for review"
	
	# Summarize actual stored decisions without interpreting candidate rankings as accepted types.
	var type_counts: Dictionary = {}
	for result in types.get_results():
		var label: String = result.get_state_label()
		type_counts[label] = int(type_counts.get(label, 0)) + 1
	message_label.text = (
		"Recognized: %d special, %d secret, %d ordinary; %d uncertain. "
		+ "HUD secret maxima have not been analyzed yet. "
		+ "No map or settings changes were made."
	) % [
		int(type_counts.get("SPECIAL", 0)), int(type_counts.get("SECRET", 0)),
		int(type_counts.get("NONE (ordinary room)", 0)), int(type_counts.get("UNCERTAIN", 0))
	]
	cell_progress_label.text = "%d occupied rooms examined" % types.get_results().size()
	
	# Restore inspection and preserve directional preview results for calibration.
	user_preview_overlay.clear_active_cell()
	reconstructed_preview.clear_active_cell()
	_refresh_optional_diagnostics_ui()
	diagnostics_toggle.disabled = false
	current_progress_detail_label.text = "Room-type decisions ready for inspection"
	current_progress_bar.indeterminate = false
	current_progress_bar.min_value = 0.0
	current_progress_bar.max_value = 1.0
	current_progress_bar.value = 1.0
	close_button.text = "Close"
	close_button.disabled = false
	_queue_scroll_area_update()

#endregion


#region HUD Location Presentation

## Shows measured HUD-location progress without claiming that Y was recognized.
## [param counters] must be the current attempt's prepared HUD result set.
func show_hud_locations_processing(counters: ScreenshotHudCounterSet) -> void:
	if counters == null or counters != _hud_counter_set:
		return
	_processing = true
	_set_progress_view_active(true)
	_set_completed_stages(5)
	
	# Leave the completed map reconstruction intact throughout the HUD scan.
	stage_label.text = "Locating secret HUD counters"
	message_label.text = "Looking for slash-delimited counter positions in the source screenshot. Digits and secret kinds are not interpreted yet."
	cell_progress_label.visible = true
	cell_progress_label.text = "Scanning the upper-right game HUD..."
	current_progress_detail_label.text = "Preparing HUD location scan"
	current_progress_bar.indeterminate = true
	diagnostics_toggle.disabled = true
	continue_button.disabled = true
	review_bounds_button.disabled = true
	close_button.text = "Cancel"
	close_button.disabled = false
	_queue_scroll_area_update()


## Presents the measured locations while keeping all maximum counts unknown.
## [param counters] must be the session's completed location-only result set.
func show_hud_locations_complete(counters: ScreenshotHudCounterSet) -> void:
	if counters == null or counters != _hud_counter_set \
			or not counters.is_location_pass_complete():
		return
	_processing = false
	_set_completed_stages(5)
	var locations: Array[ScreenshotHudCounterLocation] = counters.get_locations()
	var incomplete: int = 0
	for location in locations:
		if not location.has_both_text_sides():
			incomplete += 1
	
	# Even fully visible X/Y text remains unparsed until a later checkpoint.
	stage_label.text = "HUD counter locations found"
	message_label.text = (
		"Located %d possible HUD counters (%d with a missing adjacent text glyph). "
		+ "No digits or secret types have been decoded; all Y maxima remain unknown. "
		+ "No map or settings changes were made."
	) % [locations.size(), incomplete]
	cell_progress_label.visible = true
	cell_progress_label.text = "%d candidate regions inspected" % locations.size()
	current_progress_detail_label.text = "HUD location scan complete; number recognition pending"
	current_progress_bar.indeterminate = false
	current_progress_bar.min_value = 0.0
	current_progress_bar.max_value = 1.0
	current_progress_bar.value = 1.0
	diagnostics_toggle.disabled = false
	close_button.text = "Close"
	close_button.disabled = false
	_queue_scroll_area_update()


## Abandons HUD geometry work without reusing partially collected candidates.
func show_hud_locations_cancelled() -> void:
	_show_selection_message("HUD counter location cancelled", "No map or settings changes were made.")


## Shows responsive numeric matching while keeping all room-type identity unknown.
## [param counters] must be the current session's location-complete HUD set.
func show_hud_numbers_processing(counters: ScreenshotHudCounterSet) -> void:
	if counters == null or counters != _hud_counter_set:
		return
	_processing = true
	_set_progress_view_active(true)
	_set_completed_stages(5)
	
	# Readable glyphs are still observations, not recognized secret-type settings.
	stage_label.text = "Reading secret HUD numbers"
	message_label.text = "Reading X and Y independently from original screenshot pixels. Missing Y values remain unknown; room-type icons are not analyzed yet."
	cell_progress_label.visible = true
	cell_progress_label.text = "Matching source-pixel digit shapes..."
	current_progress_detail_label.text = "Reading located X/Y rows"
	current_progress_bar.indeterminate = true
	diagnostics_toggle.disabled = true
	continue_button.disabled = true
	review_bounds_button.disabled = true
	close_button.text = "Cancel"
	close_button.disabled = false
	_queue_scroll_area_update()


## Displays ordinal X/Y observations without assigning a secret kind or applying Y.
## [param counters] must own the complete numeric-only pass for this dialog.
func show_hud_numbers_complete(counters: ScreenshotHudCounterSet) -> void:
	if counters == null or counters != _hud_counter_set \
			or not counters.is_numeric_pass_complete():
		return
	_processing = false
	_set_completed_stages(5)
	var readings: Array[ScreenshotHudNumericReading] = counters.get_numeric_readings()
	var recognized: int = 0
	var displayed: PackedStringArray = PackedStringArray()
	for index in range(readings.size()):
		var reading: ScreenshotHudNumericReading = readings[index]
		if reading.has_readable_maximum():
			recognized += 1
		var current_text: String = str(reading.current_count) if reading.current_count >= 0 else "?"
		var maximum_text: String = str(reading.maximum_count) if reading.has_readable_maximum() else "?"
		displayed.append("%d: %s/%s" % [index + 1, current_text, maximum_text])
	
	# Location order is for diagnostic review only, not a catalog/type order.
	stage_label.text = "HUD numbers inspected"
	message_label.text = (
		"Read Y in %d of %d located HUD rows; %d remain unknown. "
		+ "Values by location index (not room type): %s. "
		+ "No type assignments, proposed settings, or map changes were made."
	) % [recognized, readings.size(), readings.size() - recognized,
		", ".join(displayed) if not displayed.is_empty() else "none"]
	cell_progress_label.visible = true
	cell_progress_label.text = "%d Y values readable; room kinds not yet identified" % recognized
	current_progress_detail_label.text = "Numeric inspection complete; icon/type matching pending"
	current_progress_bar.indeterminate = false
	current_progress_bar.min_value = 0.0
	current_progress_bar.max_value = 1.0
	current_progress_bar.value = 1.0
	diagnostics_toggle.disabled = false
	close_button.text = "Close"
	close_button.disabled = false
	_queue_scroll_area_update()


## Abandons a cancelled numeric pass with no live map or settings changes.
func show_hud_numbers_cancelled() -> void:
	_show_selection_message("HUD number recognition cancelled", "No map or settings changes were made.")


## Shows pixel-accurate icon matching without promoting current X into a maximum.
## [param counters] must be the current numeric-complete HUD set.
func show_hud_kinds_processing(counters: ScreenshotHudCounterSet) -> void:
	if counters == null or counters != _hud_counter_set or not counters.is_numeric_pass_complete():
		return
	_processing = true
	_set_progress_view_active(true)
	_set_completed_stages(5)
	stage_label.text = "Matching secret HUD icons"
	message_label.text = "Comparing each icon with the existing secret-room catalog. Unknown and overlapping artwork will not be guessed. No settings are changed."
	cell_progress_label.visible = true
	cell_progress_label.text = "Identifying each counter's secret-room kind..."
	current_progress_detail_label.text = "Comparing original-image icon pixels"
	current_progress_bar.indeterminate = true
	diagnostics_toggle.disabled = true
	continue_button.disabled = true
	review_bounds_button.disabled = true
	close_button.text = "Cancel"
	close_button.disabled = false
	_queue_scroll_area_update()


## Presents compact HUD proposals and highlights entries requiring manual review.
## [param counters] is the finalized HUD set owned by the active session.
func show_hud_kinds_complete(counters: ScreenshotHudCounterSet) -> void:
	if counters == null or counters != _hud_counter_set or not counters.is_complete():
		return
	_processing = false
	_set_completed_stages(6)
	stage_label.text = "Secret HUD recognition complete"
	message_label.text = (
		"Secret-room maxima are provisional screenshot readings. "
		+ "Inspect them below, or use Review Secret Counts to correct any entry. "
		+ "No map or settings changes have been applied."
	)
	
	# Show distinct unknown values and editable proposals without hiding the map previews.
	_refresh_secret_count_preview()
	cell_progress_label.visible = true
	cell_progress_label.text = "Secret counters complete; inspect the final replacement summary before import."
	current_progress_detail_label.text = "HUD readings ready for optional review and import summary"
	current_progress_bar.indeterminate = false
	current_progress_bar.min_value = 0.0
	current_progress_bar.max_value = 1.0
	current_progress_bar.value = 1.0
	diagnostics_toggle.disabled = false
	continue_button.visible = true
	continue_button.text = "Continue"
	continue_button.disabled = true
	review_bounds_button.disabled = true
	close_button.text = "Close"
	close_button.disabled = false
	_queue_scroll_area_update()


## Enables the final Continue action only for a validated proposal of this HUD pass.
## [param available] indicates that the controller has a current accepted proposal.
## [param reason] describes a rejected proposal for visible feedback.
func set_import_summary_available(available: bool, reason: String = "") -> void:
	_import_summary_ready = available
	_summary_validation_error = "" if available else (
		reason if not reason.is_empty() else "the replacement proposal did not validate"
	)
	if _hud_counter_set == null or not _hud_counter_set.is_complete():
		return
	continue_button.visible = true
	continue_button.disabled = _processing or not available
	if available:
		cell_progress_label.text = "Validated replacement ready for final summary."
	else:
		cell_progress_label.text = "Replacement summary unavailable: %s" % (
			reason if not reason.is_empty() else "the proposal is not valid"
		)
		message_label.text = "Import summary unavailable: %s" % _summary_validation_error
	_queue_scroll_area_update()


## Renders current session proposals and retained unknowns without restarting detection.
func _refresh_secret_count_preview() -> void:
	if _hud_count_review == null or _hud_counter_set == null or not _hud_counter_set.is_complete():
		secret_counts_summary_label.visible = false
		preview_separator_margin.visible = false
		_refresh_review_action_visibility()
		return
	
	var rows: Array[Dictionary] = _hud_count_review.get_rows()
	var proposals: Dictionary = _hud_count_review.get_proposed_maxima()
	var unresolved: int = _hud_count_review.get_unresolved_count()
	var lines: PackedStringArray = PackedStringArray()
	lines.append("Secret counts: %d proposed maxima; %d incomplete counter(s)." % [
		proposals.size(), unresolved
	])
	for row in rows:
		var kind: int = int(row["kind"])
		var kind_name: String = "Unknown type"
		if kind != RoomSecretType.Kind.NONE:
			for catalog_type: RoomSecretType in GameData.room_secret_types.get_all():
				if catalog_type != null and int(catalog_type.kind) == kind:
					kind_name = catalog_type.get_display_name()
					break
		var maximum: int = int(row["maximum"])
		var maximum_name: String = str(maximum) if maximum >= 0 else "?"
		var warning: String = " [needs review]" if kind == RoomSecretType.Kind.NONE or maximum < 0 else ""
		var edited: String = " [edited]" if bool(row["edited"]) else ""
		lines.append("#%d  %s: Y=%s%s%s" % [
			int(row["index"]) + 1, kind_name, maximum_name, warning, edited
		])
	lines.append("Types without an accepted HUD maximum will default to zero when the import is confirmed.")
	secret_counts_summary_label.text = "\n".join(lines)
	secret_counts_summary_label.visible = true
	preview_separator_margin.visible = true
	_refresh_review_action_visibility()
	review_secret_counts_button.text = (
		"Review Secret Counts (%d incomplete)" % unresolved
		if unresolved > 0 else "Review Secret Counts"
	)
	_queue_scroll_area_update()


## Cancels icon recognition without preserving incomplete settings proposals.
func show_hud_kinds_cancelled() -> void:
	_show_selection_message("HUD icon recognition cancelled", "No map or settings changes were made.")

#endregion


#region Progress and Checkpoints

## Shows how many of the six screenshot analysis stages have completed.
## Final user confirmation and application are separate from analysis progress.
func _set_completed_stages(count: int) -> void:
	const PLANNED_STAGES: int = 6
	var done: int = clampi(count, 0, PLANNED_STAGES)
	overall_progress_bar.min_value = 0.0
	overall_progress_bar.max_value = float(PLANNED_STAGES)
	overall_progress_bar.value = float(done)
	overall_progress_label.text = "Overall: %d of %d analysis stages completed (%d%%)" % [
		done, PLANNED_STAGES, roundi(float(done) / float(PLANNED_STAGES) * 100.0)
	]


## Refreshes the bounds checkpoint without confusing a proposal with accepted bounds.
func _refresh_checkpoint() -> void:
	if _analysis_result == null:
		return
	_refresh_review_action_visibility()
	var has_bounds: bool = _effective_bounds != null
	var can_accept_proposal: bool = bool(_bounds_proposal.get("direct_acceptable", false))
	_set_completed_stages(2 if has_bounds else 1)
	continue_button.visible = true
	continue_button.disabled = _processing or _ready_for_recognition or (not has_bounds and not can_accept_proposal)
	if not has_bounds:
		if not _analysis_result.has_grid_geometry:
			preview_status_label.text = "Grid geometry unavailable; boundary confirmation is not possible."
			message_label.text = "No usable grid geometry was detected. The current map is unchanged."
			return
		if _bounds_proposal.is_empty():
			preview_status_label.text = "No valid playable square was proposed."
			message_label.text = "Use Review Bounds if grid-aligned manual calibration is possible."
			return
		
		# Describe exactly which yellow dashed square Continue would accept.
		var left: int = int(_bounds_proposal["left"])
		var top: int = int(_bounds_proposal["top"])
		var cell_count: int = int(_bounds_proposal["cell_count"])
		preview_status_label.text = "Proposed (not yet accepted): %dx%d at (%d,%d)" % [
			cell_count, cell_count, left, top
		]
		if can_accept_proposal:
			if bool(_bounds_proposal.get("review_recommended", false)):
				message_label.text = (
					"Provisional suggestion — check the yellow boundary carefully. "
					+ "Continue accepts these exact bounds; Review Bounds lets you adjust them. "
					+ _analysis_result.square_fit_review_reason
				)
			else:
				message_label.text = (
					"Continue accepts the displayed yellow boundary and starts room recognition. "
					+ "Review Bounds lets you inspect or change it."
				)
		else:
			message_label.text = "No valid proposed bounds are available; use Review Bounds."
		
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

#endregion


#region Preview and Diagnostics

## Displays an image as soon as its preview is decoded, before grid analysis ends.
func show_processing_preview(preview: Image) -> void:
	if not _processing or preview == null or preview.is_empty():
		return
	if preview_texture.texture == null:
		preview_texture.texture = ImageTexture.create_from_image(preview)
	preview_margin_container.visible = true
	preview_status_label.text = "Screenshot decoded; grid analysis in progress."
	_queue_scroll_area_update()


## Displays screenshot grid diagnostics over the prepared image preview.
func show_grid_diagnostics(result: ScreenshotGridResult) -> void:
	if result == null or _processing or not preview_margin_container.visible:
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
	_refresh_checkpoint()
	_queue_scroll_area_update()


## Makes the heavy diagnostic overlay and detailed text explicitly opt-in.
func _on_diagnostics_toggled(enabled: bool) -> void:
	if enabled and (not OS.is_debug_build() or _analysis_result == null or _processing):
		diagnostics_toggle.set_pressed_no_signal(false)
		return
	# Grid-analysis diagnostics and per-cell selection are independent modes;
	# the heavy grid debug overlay should not cover an inspected occupancy cell.
	if enabled and cell_inspection_toggle.button_pressed:
		cell_inspection_toggle.set_pressed_no_signal(false)
		_set_cell_inspection_active(false)
	
	# Detailed grid evidence is only meaningful over the source screenshot.
	if enabled and preview_mode_selector.selected == 1:
		preview_mode_selector.select(0)
		_on_preview_mode_selected(0)
	user_preview_overlay.visible = not enabled
	grid_debug_overlay.visible = enabled and _analysis_result != null
	diagnostic_details_label.visible = enabled and _analysis_result != null
	_queue_scroll_area_update()


## Switches between two read-only views of the same classified cell grid.
func _on_preview_mode_selected(index: int) -> void:
	var reconstructed: bool = index == 1 and _occupancy_grid != null and (not _processing or _final_reveal_active or _room_properties_processing)
	if reconstructed and diagnostics_toggle.button_pressed:
		diagnostics_toggle.set_pressed_no_signal(false)
		_on_diagnostics_toggled(false)
	preview_texture.visible = not reconstructed
	reconstructed_preview.visible = reconstructed
	# The selector identifies the active view; no duplicate caption is needed.
	_queue_scroll_area_update()


## Keeps optional evidence controls in editor and debug exports only.
## A completed grid report enables grid diagnostics; classified cells enable inspection.
## Processing temporarily disables both to avoid inspecting intermediate states.
func _refresh_optional_diagnostics_ui() -> void:
	var debug_ui: bool = OS.is_debug_build()
	var can_show_analysis: bool = debug_ui and _analysis_result != null and not _processing
	var can_inspect_cells: bool = debug_ui and _occupancy_grid != null and not _processing
	
	# If an import restarted or this is a release build, discard any stale UI mode.
	if not can_show_analysis and diagnostics_toggle.button_pressed:
		diagnostics_toggle.set_pressed_no_signal(false)
		user_preview_overlay.visible = true
		grid_debug_overlay.visible = false
	if not can_inspect_cells and cell_inspection_toggle.button_pressed:
		cell_inspection_toggle.set_pressed_no_signal(false)
		_set_cell_inspection_active(false)
	
	diagnostics_toggle.visible = debug_ui
	diagnostics_toggle.disabled = not can_show_analysis
	cell_inspection_toggle.visible = debug_ui
	cell_inspection_toggle.disabled = not can_inspect_cells
	
	# Evidence text is opt-in. The normal preview never shows the large reports.
	diagnostic_details_label.visible = can_show_analysis and diagnostics_toggle.button_pressed
	cell_inspection_details_label.visible = can_inspect_cells and cell_inspection_toggle.button_pressed
	occupancy_legend_label.visible = can_inspect_cells and cell_inspection_toggle.button_pressed


## Shows only notices requiring a user decision, not routine stage descriptions.
## Accepted/proposed bounds and HUD maxima retain their dedicated preview labels.
func _refresh_user_notice_visibility() -> void:
	var bounds_checkpoint: bool = _analysis_result != null and _occupancy_grid == null \
			and not _processing and not _ready_for_recognition
	var proposal_needs_attention: bool = _effective_bounds == null and (
		_bounds_proposal.is_empty() or bool(_bounds_proposal.get("review_recommended", false))
	)
	var accepted_bounds_cropped: bool = _effective_bounds != null \
			and _effective_bounds.extends_beyond_image
	var bounds_warning: bool = bounds_checkpoint and (
		proposal_needs_attention or accepted_bounds_cropped
	)
	var summary_warning: bool = _hud_counter_set != null \
			and _hud_counter_set.is_complete() and not _summary_validation_error.is_empty()
	
	message_label.visible = progress_container.visible and (bounds_warning or summary_warning)
	preview_status_label.visible = _analysis_result != null \
			and _occupancy_grid == null and progress_container.visible

#endregion


#region Cell Inspection

## Enables click-to-inspect after classification without changing the cell grid.
func _on_cell_inspection_toggled(enabled: bool) -> void:
	if enabled and (not OS.is_debug_build() or _occupancy_grid == null or _processing):
		cell_inspection_toggle.set_pressed_no_signal(false)
		return
	if enabled and diagnostics_toggle.button_pressed:
		diagnostics_toggle.set_pressed_no_signal(false)
		_on_diagnostics_toggled(false)
	_set_cell_inspection_active(enabled)


## Changes preview click handling and clears stale selections on deactivation.
func _set_cell_inspection_active(enabled: bool) -> void:
	var active: bool = enabled and OS.is_debug_build() \
			and _occupancy_grid != null and not _processing
	preview_texture.mouse_filter = Control.MOUSE_FILTER_PASS if active else Control.MOUSE_FILTER_IGNORE
	reconstructed_preview.mouse_filter = Control.MOUSE_FILTER_PASS if active else Control.MOUSE_FILTER_IGNORE
	if active:
		cell_inspection_details_label.visible = true
		if _inspected_cell == null:
			cell_inspection_details_label.text = "Click any visible screenshot cell or any reconstructed-map cell to inspect its evidence."
	else:
		_inspected_cell = null
		cell_inspection_details_label.visible = false
		user_preview_overlay.set_inspected_cell(Vector2i(-1, -1))
		reconstructed_preview.set_inspected_cell(Vector2i(-1, -1))
	_queue_scroll_area_update()


## Resets the optional inspector between screenshots and processing attempts.
func _clear_cell_inspection() -> void:
	cell_inspection_toggle.set_pressed_no_signal(false)
	cell_inspection_toggle.visible = false
	_set_cell_inspection_active(false)


## Selects a screenshot-visible cell using the exact overlay projection.
func _on_screenshot_preview_gui_input(event: InputEvent) -> void:
	if not _is_inspection_click(event):
		return
	var button_event: InputEventMouseButton = event as InputEventMouseButton
	_inspect_cell(user_preview_overlay.get_cell_at_local_position(button_event.position))


## Selects any logical cell, including offscreen cells, in the reconstructed view.
func _on_reconstructed_preview_gui_input(event: InputEvent) -> void:
	if not _is_inspection_click(event):
		return
	var button_event: InputEventMouseButton = event as InputEventMouseButton
	_inspect_cell(reconstructed_preview.get_cell_at_local_position(button_event.position))


## Accepts only an intentional left-click after the completed occupancy stage.
func _is_inspection_click(event: InputEvent) -> bool:
	if _processing or _occupancy_grid == null or not cell_inspection_toggle.button_pressed:
		return false
	if not (event is InputEventMouseButton):
		return false
	var button_event: InputEventMouseButton = event as InputEventMouseButton
	return button_event.pressed and button_event.button_index == MOUSE_BUTTON_LEFT


## Shows a read-only report for the exact shared observation instance.
## [param cell] is the selected occupancy record from the current screenshot.
func _inspect_cell(cell: ScreenshotCellObservation) -> void:
	if cell == null or _occupancy_grid == null:
		return
	if _occupancy_grid.get_cell(cell.map_cell) != cell:
		return
	_inspected_cell = cell
	cell_inspection_details_label.text = ScreenshotCellInspectionFormatter.format_cell(cell, _occupancy_grid, _room_types)
	cell_inspection_details_label.visible = true
	user_preview_overlay.set_inspected_cell(cell.map_cell)
	reconstructed_preview.set_inspected_cell(cell.map_cell)
	_queue_scroll_area_update()

#endregion


#region Dialog Views

## Switches the main dialog between image selection and processing feedback.
func _set_progress_view_active(active: bool) -> void:
	input_container.visible = not active
	progress_container.visible = active
	selection_status_label.visible = false


## Clears all preview-only state and controls from the previous screenshot attempt.
## Session identity and the authoritative accepted bounds remain in the controller.
func _clear_import_presentation() -> void:
	# Release any old analysis geometry before changing preview visibility.
	_analysis_result = null
	_effective_bounds = null
	_bounds_proposal.clear()
	_ready_for_recognition = false
	_occupancy_grid = null
	_room_properties = null
	_room_types = null
	_hud_counter_set = null
	_hud_count_review = null
	_import_summary_ready = false
	_summary_validation_error = ""
	secret_counts_review_dialog.cancel_review()
	import_summary_dialog.close_summary()
	secret_counts_summary_label.visible = false
	preview_separator_margin.visible = false
	_room_properties_processing = false
	_final_reveal_active = false
	_clear_cell_inspection()
	
	# Clear the displayed screenshot and reset bottom-follow for this attempt.
	preview_margin_container.visible = false
	preview_texture.texture = null
	_scroll_follow_suspended = false
	_scroll_bar_dragging = false
	_preview_interacting = false
	_scroll_follow_update_queued = false
	_scroll_layout_epoch += 1
	smooth_scroll_container.cancel_vertical_smooth_scroll()
	smooth_scroll_container.scroll_vertical = 0
	_last_scroll_value = smooth_scroll_container.get_v_scroll_bar().value
	user_preview_overlay.clear_preview()
	reconstructed_preview.clear_preview()
	preview_texture.visible = true
	reconstructed_preview.visible = false
	preview_mode_selector.select(0)
	preview_mode_selector.set_item_disabled(1, true)
	occupancy_legend_label.visible = false
	diagnostics_toggle.disabled = false
	grid_debug_overlay.clear_result()
	
	# Reset optional diagnostics, review actions and future cell-status controls.
	diagnostics_toggle.button_pressed = false
	diagnostics_toggle.visible = false
	diagnostic_details_label.visible = false
	# Continue keeps its fixed right-side position, but a fresh attempt cannot advance.
	continue_button.visible = true
	continue_button.disabled = true
	cell_progress_label.visible = false
	set_bounds_review_available(false)
	
	# Restore the drop target to its default non-hover appearance.
	_drop_hovered = false
	_update_drop_target_state()
	_refresh_optional_diagnostics_ui()
	_refresh_user_notice_visibility()
	_refresh_processing_indicator()


## Displays the screenshot selection controls and resets the previous result.
func show_input() -> void:
	_processing = false
	_show_with_fade()
	
	# Display input controls while keeping previous processing content hidden.
	_set_progress_view_active(false)
	_clear_import_presentation()
	
	# Restore the dialog dismissal control and focus the primary action.
	close_button.text = "Close"
	close_button.disabled = false
	select_screenshot_button.grab_focus()


## Returns whether the dialog is accepting new screenshot input.
func is_waiting_for_input() -> bool:
	return is_visible_in_tree() and input_container.visible and not _processing and not _display_closing


## Displays the progress dialog for a newly selected screenshot.
func begin() -> void:
	_processing = true
	_show_with_fade()
	
	# Replace screenshot selection controls with grouped processing feedback.
	_set_progress_view_active(true)
	_set_completed_stages(0)
	_clear_import_presentation()
	
	stage_label.text = "Preparing screenshot"
	message_label.text = "Reading the selected image."
	current_progress_bar.indeterminate = true
	current_progress_bar.min_value = 0.0
	current_progress_bar.max_value = 1.0
	current_progress_bar.value = 0.0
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
	current_progress_bar.indeterminate = indeterminate or total <= 0
	if not current_progress_bar.indeterminate:
		current_progress_bar.min_value = 0.0
		current_progress_bar.max_value = float(maxi(1, total))
		current_progress_bar.value = float(clampi(completed, 0, total))


## Displays the decoded screenshot preview without modifying the active map.
func show_prepared(image: Image, preview: Image, file_name: String) -> void:
	_processing = false
	
	# Keep the grouped result view visible after processing finishes.
	_set_progress_view_active(true)
	set_bounds_review_available(false)
	
	# Reset the drop-target feedback after processing finishes.
	_drop_hovered = false
	_update_drop_target_state()
	
	stage_label.text = "Grid analysis finished"
	message_label.text = "%s — %d × %d pixels. No changes were made to the map." % [
		file_name, image.get_width(), image.get_height()
	]
	current_progress_detail_label.text = "Current operation complete"
	current_progress_bar.indeterminate = false
	current_progress_bar.max_value = 1.0
	current_progress_bar.value = 1.0
	if preview_texture.texture == null:
		preview_texture.texture = ImageTexture.create_from_image(preview)
	preview_margin_container.visible = true
	close_button.text = "Close"
	close_button.disabled = false
	
	# Update scroll area after setting contents.
	_queue_scroll_area_update()


## Displays an error and keeps screenshot selection available for another attempt.
func show_error(message: String) -> void:
	_show_selection_message("Screenshot could not be prepared", message)
	set_bounds_review_available(false)


## Displays the result of a cancelled screenshot preparation task.
func show_cancelled() -> void:
	_show_selection_message("Screenshot preparation cancelled", "The current map was not changed.")
	set_bounds_review_available(false)


## Displays a cancellation message specific to the occupancy stage.
func show_occupancy_cancelled() -> void:
	_show_selection_message("Cell occupancy analysis cancelled", "The current map was not changed.")


## Displays a cancellation message after abandoning directional analysis.
func show_room_properties_cancelled() -> void:
	_show_selection_message("Room-property analysis cancelled", "The current map was not changed.")


## Reports cancellation of the provisional visual-pattern pass.
func show_secret_signature_cancelled() -> void:
	_show_selection_message("Secret-room pattern check cancelled", "The current map was not changed.")


## Displays an input-view error or cancellation message without stale results.
func _show_selection_message(title: String, message: String) -> void:
	show_input()
	selection_status_label.text = "%s\n%s" % [title, message]
	selection_status_label.visible = true


## Records whether the current screenshot has geometry that can be reviewed.
## [param available] identifies reviewable grid geometry, not automatically accepted bounds.
func set_bounds_review_available(available: bool) -> void:
	_bounds_review_available = available
	_refresh_review_action_visibility()


## Updates the two review buttons from the current attempt's read-only UI lifecycle.
## Bounds review is meaningful only before room analysis. HUD review remains
## available for completed counts even if all recognized maxima look certain.
func _refresh_review_action_visibility() -> void:
	# Bounds can be inspected or corrected only at the pre-occupancy checkpoint.
	var can_review_bounds: bool = _bounds_review_available \
			and _analysis_result != null and _occupancy_grid == null \
			and not _ready_for_recognition and not _processing
	review_bounds_button.visible = can_review_bounds
	review_bounds_button.disabled = not can_review_bounds
	
	# The reviewed HUD overlay, not the number of unknown entries, makes this action useful.
	var counters_complete: bool = _hud_counter_set != null and _hud_counter_set.is_complete()
	var can_review_counts: bool = counters_complete and _hud_count_review != null \
			and not _processing
	review_secret_counts_button.visible = can_review_counts
	review_secret_counts_button.disabled = not can_review_counts

#endregion


#region Input Events

## Handles the cancel shortcut while the progress dialog is visible.
func _unhandled_key_input(event: InputEvent) -> void:
	if _display_closing:
		return
	
	if bounds_review_dialog.is_review_open() or secret_counts_review_dialog.is_review_open() \
			or import_summary_dialog.is_summary_open():
		return
	
	if not is_visible_in_tree() or event.is_echo() or not event.is_action_pressed("ui_cancel"):
		return
	
	get_viewport().set_input_as_handled()
	_on_close_button_pressed()


## Requests clipboard image input when the selection view receives a paste shortcut.
func _input(event: InputEvent) -> void:
	if _display_closing:
		return
	
	_track_scroll_input(event)
	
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


## Cancels active processing or dismisses the dialog from any non-review view.
func _on_close_button_pressed() -> void:
	if _display_closing:
		return
	
	if bounds_review_dialog.is_review_open() or secret_counts_review_dialog.is_review_open() \
			or import_summary_dialog.is_summary_open():
		return
	
	if close_button.disabled:
		return
	
	if _processing:
		close_button.disabled = true
		close_button.text = "Cancelling..."
		cancel_requested.emit()
		return
	
	# Keep the blocker visible and the session intact until the fade finishes.
	await close_with_fade()
	close_requested.emit()


## Requests a screenshot file selection when the dialog is idle.
func _on_select_screenshot_button_pressed() -> void:
	# Accept selection only while the dialog is waiting for screenshot input.
	if not is_waiting_for_input():
		return
	
	select_screenshot_requested.emit()


## Requests calibration only after screenshot processing has finished.
func _on_review_bounds_pressed() -> void:
	if _display_closing:
		return
	
	if _processing or not review_bounds_button.visible or bounds_review_dialog.is_review_open():
		return
	review_bounds_requested.emit()


## Requests a review without modifying any stored screenshot result.
func _on_review_secret_counts_pressed() -> void:
	if _display_closing:
		return
	
	if _processing or _hud_count_review == null or not review_secret_counts_button.visible \
			or secret_counts_review_dialog.is_review_open() or import_summary_dialog.is_summary_open():
		return
	review_secret_counts_requested.emit()


## Opens a detached draft using the full-resolution image retained by the session.
## [param review] is the current attempt's result overlay.
## [param source_image] contains the original HUD pixels for magnified inspection.
func open_secret_counts_review(review: ScreenshotHudCountReview, source_image: Image) -> void:
	if _processing or _hud_counter_set == null or review == null \
			or not review.matches_attempt(_hud_counter_set.session_id, _hud_counter_set.attempt_id, _hud_counter_set):
		return
	secret_counts_review_dialog.open_review(review, source_image)


## Reports whether the correction dialog is open for the current attempt.
func is_secret_count_review_open() -> bool:
	return secret_counts_review_dialog.is_review_open()


## Proxies an uncommitted draft to the controller, which validates its attempt identity.
## [param rows] is the proposed complete list of editable counter rows.
## [param session_id] identifies the screenshot session that opened the review.
## [param attempt_id] identifies the attempt that supplied the source image.
func _on_secret_counts_review_submitted(
	rows: Array[Dictionary], session_id: int, attempt_id: int
) -> void:
	secret_counts_review_submitted.emit(rows, session_id, attempt_id)


## Closes the editor only after the session confirms the corrections were stored.
func acknowledge_secret_count_review_saved() -> void:
	secret_counts_review_dialog.acknowledge_saved()
	message_label.text = "Secret counts saved in this import session. No map or settings changes were applied."
	_refresh_secret_count_preview()


## Displays rejected draft errors without discarding user edits.
## [param message] is a validation failure message from the active controller.
func report_secret_count_review_error(message: String) -> void:
	secret_counts_review_dialog.show_save_error(message)


## Opens the read-only summary while leaving the detected map and settings untouched.
## [param proposal] is the validated candidate for the current screenshot attempt.
## [param review] is the same current effective HUD review used by that candidate.
## Returns true only if the matching proposal was displayed successfully.
func open_import_summary(
	proposal: ScreenshotImportStateProposal, review: ScreenshotHudCountReview
) -> bool:
	if _processing or not _import_summary_ready or import_summary_dialog.is_summary_open() \
			or _hud_counter_set == null or not _hud_counter_set.is_complete() \
			or review == null or _hud_count_review != review:
		return false
	return import_summary_dialog.open_summary(proposal, review)


## Requests either bounds recognition or the validated final import summary.
## The controller, not the dialog, accepts a current proposed square on Continue.
func _on_continue_pressed() -> void:
	if _display_closing:
		return
	
	if _processing or (_effective_bounds == null \
			and not bool(_bounds_proposal.get("direct_acceptable", false))):
		return
	
	# Final summary is a separate checkpoint from initial bounds recognition.
	if _hud_counter_set != null and _hud_counter_set.is_complete():
		if not _import_summary_ready or import_summary_dialog.is_summary_open():
			return
		continue_requested.emit()
		return
	
	# Do not restart occupancy recognition after the bounds checkpoint has passed.
	if _ready_for_recognition:
		return
	
	continue_requested.emit()

#endregion


#region Scroll Layout

## Refreshes presentation flags and defers sizing until controls have relaid out.
## Smooth bottom-follow is intentionally deferred to Milestone 7E.
func _queue_scroll_area_update() -> void:
	if not is_node_ready():
		return
	_refresh_optional_diagnostics_ui()
	_refresh_user_notice_visibility()
	_refresh_processing_indicator()
	if _scroll_area_update_queued:
		return
	_scroll_area_update_queued = true
	call_deferred("_update_scroll_area")


## Fits short content naturally and caps longer content to the current viewport.
func _update_scroll_area() -> void:
	_scroll_area_update_queued = false
	if not is_node_ready() or not smooth_scroll_container.is_visible_in_tree():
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
	
	# Read the resulting scrollbar range after containers finish arranging children.
	_queue_bottom_follow_after_layout()


## Returns the maximum usable vertical scroll position, accounting for page size.
func _get_scroll_bottom() -> float:
	var bar: ScrollBar = smooth_scroll_container.get_v_scroll_bar()
	return maxf(bar.min_value, bar.max_value - bar.page)


## Checks whether the user has deliberately returned near the bottom.
func _is_scroll_near_bottom() -> bool:
	var bar: ScrollBar = smooth_scroll_container.get_v_scroll_bar()
	return _get_scroll_bottom() - bar.value <= SCROLL_BOTTOM_TOLERANCE


## Observes manual scrolling and preview interaction without consuming GUI events.
## [param event] is an input event from the current viewport.
func _track_scroll_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not progress_container.visible \
			or not smooth_scroll_container.is_visible_in_tree() \
			or bounds_review_dialog.is_review_open() \
			or secret_counts_review_dialog.is_review_open() \
			or import_summary_dialog.is_summary_open():
		return
	
	# Mouse-wheel events are received by SmoothScrollContainer later in GUI input.
	# Cancel its current bottom-follow target before an upward wheel step.
	if event is InputEventMouseButton:
		var mouse: InputEventMouseButton = event as InputEventMouseButton
		var over_content: bool = smooth_scroll_container.get_global_rect().has_point(mouse.position)
		var bar: ScrollBar = smooth_scroll_container.get_v_scroll_bar()
		var over_bar: bool = bar.get_global_rect().has_point(mouse.position)
		if mouse.button_index == MOUSE_BUTTON_LEFT:
			if mouse.pressed and over_bar:
				_scroll_bar_dragging = true
				_scroll_follow_suspended = true
				smooth_scroll_container.cancel_vertical_smooth_scroll()
			elif not mouse.pressed and _scroll_bar_dragging:
				_scroll_bar_dragging = false
				if _is_scroll_near_bottom():
					_scroll_follow_suspended = false
			elif not mouse.pressed and _preview_interacting:
				_preview_interacting = false
				if not preview_mode_selector.get_popup().visible:
					_queue_bottom_follow_after_layout()
			elif mouse.pressed and over_content and (
					preview_mode_selector.get_global_rect().has_point(mouse.position)
					or diagnostics_toggle.get_global_rect().has_point(mouse.position)
					or cell_inspection_toggle.get_global_rect().has_point(mouse.position)
					or preview_texture.get_global_rect().has_point(mouse.position)
					or reconstructed_preview.get_global_rect().has_point(mouse.position)
			):
				# Pause only during the press, rather than permanently disabling follow
				# when the content cannot yet scroll.
				_preview_interacting = true
				smooth_scroll_container.cancel_vertical_smooth_scroll()
			return
		
		if not mouse.pressed or not (over_content or over_bar):
			return
		if mouse.button_index == MOUSE_BUTTON_WHEEL_UP:
			_scroll_follow_suspended = true
			smooth_scroll_container.cancel_vertical_smooth_scroll()
		return
	
	# Touchpad panning and touch drags also count as intentional user scrolling.
	if event is InputEventPanGesture:
		var pan: InputEventPanGesture = event as InputEventPanGesture
		if smooth_scroll_container.get_global_rect().has_point(pan.position):
			_scroll_follow_suspended = true
			smooth_scroll_container.cancel_vertical_smooth_scroll()
		return
	if event is InputEventScreenDrag:
		var drag: InputEventScreenDrag = event as InputEventScreenDrag
		if smooth_scroll_container.get_global_rect().has_point(drag.position):
			_scroll_follow_suspended = true
			smooth_scroll_container.cancel_vertical_smooth_scroll()
		return
	
	# Keyboard scrolling is relevant only when focus is inside the scroll area.
	if event is InputEventKey:
		var key: InputEventKey = event as InputEventKey
		if not key.pressed or key.echo:
			return
		var focused: Control = get_viewport().gui_get_focus_owner()
		if focused == null or (focused != smooth_scroll_container \
				and not smooth_scroll_container.is_ancestor_of(focused)):
			return
		if key.keycode in [KEY_UP, KEY_PAGEUP, KEY_HOME]:
			_scroll_follow_suspended = true
			smooth_scroll_container.cancel_vertical_smooth_scroll()


## Resumes following only after a deliberate downward movement reaches the bottom.
## [param new_value] is the current scrollbar position, not a content-height change.
func _on_scroll_value_changed(new_value: float) -> void:
	var moved_down: bool = new_value > _last_scroll_value + 0.01
	_last_scroll_value = new_value
	if _scroll_follow_suspended and not _scroll_bar_dragging and moved_down \
			and _is_scroll_near_bottom():
		_scroll_follow_suspended = false


## Coalesces bottom-follow requests after the existing size update.
func _queue_bottom_follow_after_layout() -> void:
	if _scroll_follow_update_queued or _scroll_follow_suspended or _scroll_bar_dragging \
			or _preview_interacting:
		return
	_scroll_follow_update_queued = true
	call_deferred("_follow_bottom_after_layout", _scroll_layout_epoch)


## Retargets the existing smooth scrollbar animation after the final layout pass.
## [param epoch] rejects a deferred update from an earlier import attempt.
func _follow_bottom_after_layout(epoch: int) -> void:
	if epoch != _scroll_layout_epoch:
		return
	_scroll_follow_update_queued = false
	if not is_node_ready() or not is_visible_in_tree() or not progress_container.visible \
			or _scroll_follow_suspended or _scroll_bar_dragging or _preview_interacting \
			or preview_mode_selector.get_popup().visible:
		return
	smooth_scroll_container.smooth_scroll_vertical_to(_get_scroll_bottom())


## Pulses a small activity label without delaying analysis or resizing its text.
func _refresh_processing_indicator() -> void:
	var active: bool = _processing and is_visible_in_tree() and progress_container.visible
	if processing_indicator.visible == active:
		return
	
	# A cancelled attempt must never leave a tween or stale visible indicator.
	if _processing_indicator_tween != null:
		_processing_indicator_tween.kill()
		_processing_indicator_tween = null
	processing_indicator.visible = active
	processing_indicator.modulate.a = 1.0
	if not active:
		return
	
	# A fixed string and alpha pulse avoid unnecessary text relayout.
	_processing_indicator_tween = create_tween().set_loops()
	_processing_indicator_tween.tween_property(processing_indicator, "modulate:a", 0.45, 0.65)
	_processing_indicator_tween.tween_property(processing_indicator, "modulate:a", 1.0, 0.65)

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
