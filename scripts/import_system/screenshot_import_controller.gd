class_name ScreenshotImportController
extends Node


signal session_started(session: ScreenshotImportSession)
signal session_closed(session_id: int)
signal bounds_ready_for_recognition(bounds: ScreenshotEffectiveBounds, session_id: int, attempt_id: int)
signal cell_visibility_ready(grid: ScreenshotCellGrid, session_id: int, attempt_id: int)
signal cell_occupancy_ready(grid: ScreenshotCellGrid, session_id: int, attempt_id: int)


#region HUD Recognition Configuration

# Supplement a confirmed HUD column only when partial original slash pixels remain.
const RECOVER_PARTIAL_HUD_SLASH_LOCATIONS: bool = true

#endregion


#region Diagnostic Configuration

# Write read-only occupancy and shared-edge reports after successful analysis.
const EXPORT_EDGE_DIAGNOSTICS: bool = false

# Export final cardinal classifications and their individual boundary samples.
const EXPORT_CARDINAL_CONNECTION_DIAGNOSTICS: bool = false

# Retain sample-level evidence and reports for directional barricade analysis.
const EXPORT_BARRICADE_DIAGNOSTICS: bool = false

# Write read-only visual candidate reports after a completed room-type evidence pass.
const EXPORT_ROOM_TYPE_CANDIDATE_DIAGNOSTICS: bool = false

# Write image and JSON location proposals only when manually requested.
const EXPORT_HUD_LOCATION_DIAGNOSTICS: bool = false

# Write source-pixel X/Y recognition evidence only when manually requested.
const EXPORT_HUD_NUMBER_DIAGNOSTICS: bool = false

# Write final HUD icon/type recognition evidence only when manually requested.
const EXPORT_HUD_KIND_DIAGNOSTICS: bool = false

# Print detached candidate statistics after HUD completion or saved review.
const LOG_IMPORT_STATE_PROPOSAL: bool = false

# Temporarily capture input buffers and prepared source images for clipboard/file comparisons.
const EXPORT_INPUT_PARITY_DIAGNOSTICS: bool = false

#endregion


# Owns the current workflow session, not image-analysis algorithms or map state.
# Session and attempt identities prevent stale calibration data from being reused.
var _session: ScreenshotImportSession = null
var _next_session_id: int = 0

# A single restorer guards one-time application of each completed screenshot attempt.
var _state_restorer := ScreenshotImportStateRestorer.new()

var _occupancy_detector: ScreenshotCellOccupancyDetector = null
var _shared_edge_analyzer: ScreenshotCellSharedEdgeAnalyzer = null
var _cardinal_connection_detector: ScreenshotCardinalConnectionDetector = null
var _diagonal_connection_detector: ScreenshotDiagonalConnectionDetector = null
var _barricade_detector: ScreenshotDirectionalBarricadeDetector = null

# Worker callbacks are accepted only for the session that started the analysis.
var _cardinal_task_session: ScreenshotImportSession = null
var _cardinal_task_attempt: int = -1
var _diagonal_task_session: ScreenshotImportSession = null
var _diagonal_task_attempt: int = -1
var _barricade_task_session: ScreenshotImportSession = null
var _barricade_task_attempt: int = -1

# Presentation cancellation is independent of the occupancy and edge workers.
var _final_reveal_running: bool = false
var _final_reveal_cancel_requested: bool = false

# The room-type visual pass yields between rooms and checks attempt ownership.
var _room_type_visual_running: bool = false
var _room_type_visual_cancel_requested: bool = false

# HUD location extraction yields between source-pixel image bands.
var _hud_location_running: bool = false
var _hud_location_cancel_requested: bool = false

# Numeric matching yields once per candidate and keeps the same attempt owner.
var _hud_numeric_running: bool = false
var _hud_numeric_cancel_requested: bool = false

# Icon matching yields per counter and rejects stale attempt callbacks.
var _hud_kind_running: bool = false
var _hud_kind_cancel_requested: bool = false


# Collaborators: platform input, import worker, main dialog and review modal.
@onready var screenshot_image_input: ScreenshotImageInput = $"../ScreenshotImageInput"
@onready var screenshot_importer: ScreenshotImporter = $"../ScreenshotImporter"
@onready var game_save_adapter: GameSaveAdapter = $"../GameSaveAdapter"
@onready var map_display: MapDisplay = $"../../World/MapRoot/MapDisplay"
@onready var screenshot_import_dialog: ScreenshotImportDialog = $"../../HudLayer/HudRoot/ScreenshotImportDialog"
@onready var bounds_review_dialog: ScreenshotBoundsReviewDialog = screenshot_import_dialog.get_node("ScreenshotBoundsReviewDialog") as ScreenshotBoundsReviewDialog
@onready var import_summary_dialog: ScreenshotImportSummaryDialog = screenshot_import_dialog.get_node("ScreenshotImportSummaryDialog") as ScreenshotImportSummaryDialog


#region Initialization

## Connects screenshot input, processing, and dialog events.
func _ready() -> void:
	# Forward screenshot selection and input errors to the import workflow.
	screenshot_image_input.image_file_selected.connect(_on_image_file_selected)
	screenshot_image_input.file_error.connect(_on_image_input_error)
	screenshot_image_input.drop_hover_changed.connect(_on_drop_hover_changed)
	
	# Forward real processing events through the session's structured progress contract.
	screenshot_importer.preview_available.connect(_on_preview_available)
	# Capture structured workflow events while preserving the existing progress UI.
	screenshot_importer.progress_changed.connect(_on_operation_progress)
	screenshot_importer.grid_analysis_started.connect(_on_grid_analysis_started)
	screenshot_importer.screenshot_prepared.connect(_on_screenshot_prepared)
	screenshot_importer.grid_diagnostics_ready.connect(_on_grid_diagnostics_ready)
	screenshot_importer.import_failed.connect(_on_import_failed)
	screenshot_importer.import_cancelled.connect(_on_import_cancelled)
	
	# Route dialog actions to their corresponding input or processing operations.
	screenshot_import_dialog.select_screenshot_requested.connect(_on_select_screenshot_requested)
	screenshot_import_dialog.paste_screenshot_requested.connect(_on_paste_screenshot_requested)
	screenshot_import_dialog.cancel_requested.connect(_on_cancel_requested)
	screenshot_import_dialog.close_requested.connect(_on_dialog_closed)
	screenshot_import_dialog.review_bounds_requested.connect(_on_review_bounds_requested)
	screenshot_import_dialog.review_secret_counts_requested.connect(_on_review_secret_counts_requested)
	screenshot_import_dialog.secret_counts_review_submitted.connect(_on_secret_counts_review_submitted)
	screenshot_import_dialog.continue_requested.connect(_on_continue_requested)
	# The summary emits only attempt IDs; authoritative data stays owned by the session.
	import_summary_dialog.import_requested.connect(_on_import_summary_requested)
	bounds_review_dialog.selection_accepted.connect(_on_bounds_selection_accepted)
	
	# Measure shared room-shadow geometry before per-cell occupancy classification.
	_shared_edge_analyzer = ScreenshotCellSharedEdgeAnalyzer.new()
	_shared_edge_analyzer.name = "ScreenshotCellSharedEdgeAnalyzer"
	add_child(_shared_edge_analyzer)
	_shared_edge_analyzer.progress_changed.connect(_on_shared_edge_progress)
	
	# The recognition worker has no dependency on the screenshot dialog or map state.
	_occupancy_detector = ScreenshotCellOccupancyDetector.new()
	_occupancy_detector.name = "ScreenshotCellOccupancyDetector"
	add_child(_occupancy_detector)
	_occupancy_detector.progress_changed.connect(_on_occupancy_progress)
	_occupancy_detector.cell_started.connect(_on_occupancy_cell_started)
	_occupancy_detector.cell_classified.connect(_on_occupancy_cell_classified)
	
	# Analyze neighboring occupied-room boundaries independently of occupancy.
	_cardinal_connection_detector = ScreenshotCardinalConnectionDetector.new()
	_cardinal_connection_detector.name = "ScreenshotCardinalConnectionDetector"
	add_child(_cardinal_connection_detector)
	_cardinal_connection_detector.progress_changed.connect(_on_cardinal_connection_progress)
	_cardinal_connection_detector.pair_started.connect(_on_cardinal_connection_started)
	
	# Derive diagonals from completed cardinal observations without sampling pixels.
	_diagonal_connection_detector = ScreenshotDiagonalConnectionDetector.new()
	_diagonal_connection_detector.name = "ScreenshotDiagonalConnectionDetector"
	add_child(_diagonal_connection_detector)
	_diagonal_connection_detector.progress_changed.connect(_on_diagonal_connection_progress)
	_diagonal_connection_detector.pair_started.connect(_on_diagonal_connection_started)
	
	# Analyze each room's interior cardinal sides after connection inference.
	_barricade_detector = ScreenshotDirectionalBarricadeDetector.new()
	_barricade_detector.name = "ScreenshotDirectionalBarricadeDetector"
	add_child(_barricade_detector)
	_barricade_detector.progress_changed.connect(_on_barricade_progress)
	_barricade_detector.room_started.connect(_on_barricade_room_started)

#endregion


#region Dialog Lifecycle

## Opens the screenshot selection dialog when the import workflow is idle.
func open_dialog() -> void:
	if screenshot_import_dialog.visible or screenshot_importer.is_import_in_progress():
		return
	
	# Start a fresh session before exposing the new input selection view.
	_next_session_id += 1
	_session = ScreenshotImportSession.new(_next_session_id)
	_session.stage_changed.connect(screenshot_import_dialog.set_workflow_stage)
	_session.operation_progress_changed.connect(_on_session_operation_progress)
	_session.effective_bounds_changed.connect(screenshot_import_dialog.set_effective_bounds)
	_session.room_properties_changed.connect(screenshot_import_dialog.set_room_property_grid)
	_session.room_property_result_changed.connect(_on_room_property_result_changed)
	# Publish type eligibility through the session without changing map state.
	_session.room_types_changed.connect(screenshot_import_dialog.set_room_type_grid)
	# Forward uncommitted HUD observations for later read-only review.
	_session.hud_counters_changed.connect(screenshot_import_dialog.set_hud_counter_set)
	_session.hud_count_review_changed.connect(screenshot_import_dialog.set_hud_count_review)
	session_started.emit(_session)
	screenshot_import_dialog.show_input()
	_set_input_active(true)


## Returns whether the screenshot import dialog is visible.
func is_dialog_open() -> bool:
	return screenshot_import_dialog.visible


## Updates drag-and-drop and clipboard availability for the selection view.
func _set_input_active(active: bool) -> void:
	screenshot_image_input.set_drop_enabled(active)
	screenshot_image_input.set_paste_enabled(active)


## Routes cancellation to the currently running operation, if any.
func _on_cancel_requested() -> void:
	# Stop the current frame-yielding operation without modifying map data.
	if _hud_kind_running:
		_hud_kind_cancel_requested = true
	elif _hud_numeric_running:
		_hud_numeric_cancel_requested = true
	elif _hud_location_running:
		_hud_location_cancel_requested = true
	elif _room_type_visual_running:
		_room_type_visual_cancel_requested = true
	elif _final_reveal_running:
		_final_reveal_cancel_requested = true
	
	elif _shared_edge_analyzer != null and _shared_edge_analyzer.is_analyzing():
		_shared_edge_analyzer.request_cancel()
	elif _occupancy_detector != null and _occupancy_detector.is_analyzing():
		_occupancy_detector.request_cancel()
	elif _cardinal_connection_detector != null and _cardinal_connection_detector.is_analyzing():
		_cardinal_connection_detector.request_cancel()
	elif _diagonal_connection_detector != null and _diagonal_connection_detector.is_analyzing():
		_diagonal_connection_detector.request_cancel()
	elif _barricade_detector != null and _barricade_detector.is_analyzing():
		_barricade_detector.request_cancel()
	elif _session != null and _session.stage == ScreenshotImportSession.Stage.ANALYZING_ROOM_PROPERTIES:
		# Discard active property results without modifying the existing map.
		_session.cancel()
		screenshot_import_dialog.show_room_properties_cancelled()
		_set_input_active(true)
	else:
		screenshot_importer.request_cancel()


## Disables screenshot input and releases session-specific bounds when the dialog closes.
func _on_dialog_closed() -> void:
	# Invalidate all frame-yielding recognizers before closing their session.
	_room_type_visual_cancel_requested = true
	_hud_location_cancel_requested = true
	_hud_numeric_cancel_requested = true
	_hud_kind_cancel_requested = true
	
	# Guard against an asynchronous analyzer publishing into a closed session.
	if _shared_edge_analyzer != null and _shared_edge_analyzer.is_analyzing():
		_shared_edge_analyzer.request_cancel()
	if _occupancy_detector != null and _occupancy_detector.is_analyzing():
		_occupancy_detector.request_cancel()
	if _cardinal_connection_detector != null and _cardinal_connection_detector.is_analyzing():
		_cardinal_connection_detector.request_cancel()
	if _diagonal_connection_detector != null and _diagonal_connection_detector.is_analyzing():
		_diagonal_connection_detector.request_cancel()
	if _barricade_detector != null and _barricade_detector.is_analyzing():
		_barricade_detector.request_cancel()
	if _session != null:
		var closed_id: int = _session.session_id
		_session.close()
		_session = null
		session_closed.emit(closed_id)
	_set_input_active(false)

#endregion


#region Screenshot Input

## Opens the platform-specific screenshot file picker from the selection view.
func _on_select_screenshot_requested() -> void:
	if not screenshot_import_dialog.is_waiting_for_input():
		return
	
	screenshot_image_input.request_image()


## Requests the image pixels currently available from the desktop clipboard.
func _on_paste_screenshot_requested() -> void:
	if not screenshot_import_dialog.is_waiting_for_input():
		return
	
	screenshot_image_input.request_clipboard_image()


## Starts screenshot preparation after input supplies image data.
func _on_image_file_selected(buffer: PackedByteArray, file_name: String) -> void:
	if not screenshot_import_dialog.is_waiting_for_input() or screenshot_importer.is_import_in_progress():
		return
	
	if _session == null:
		return
	
	# Each newly selected image creates a new attempt, even at identical dimensions.
	_session.begin_preparation(file_name)
	
	# Preserve the exact bytes supplied by either input path before preparation.
	# The exporter is diagnostic-only and never modifies the input buffer.
	if EXPORT_INPUT_PARITY_DIAGNOSTICS:
		ScreenshotInputParityDiagnostic.export_encoded_input(
			buffer, file_name, _session.session_id, _session.attempt_id
		)
	
	_set_input_active(false)
	screenshot_import_dialog.begin()
	await screenshot_importer.prepare_screenshot(buffer, file_name)


## Displays an input error and allows another screenshot selection.
func _on_image_input_error(message: String) -> void:
	if not screenshot_import_dialog.is_waiting_for_input():
		return
	
	screenshot_import_dialog.show_error(message)
	_set_input_active(true)


## Updates drop-target feedback while the selection dialog is active.
func _on_drop_hover_changed(is_hovering: bool) -> void:
	if screenshot_import_dialog.is_waiting_for_input():
		screenshot_import_dialog.set_drop_hovered(is_hovering)

#endregion


#region Workflow Reporting

## Copies measured operation progress into the current session.
func _on_operation_progress(label: String, completed: int, total: int, indeterminate: bool) -> void:
	if _session != null:
		_session.report_operation(label, completed, total, indeterminate)


## Moves the session into grid analysis when the importer starts that phase.
func _on_grid_analysis_started() -> void:
	if _session != null:
		_session.begin_grid_analysis()


## Forwards a measured operation count from the current session to the dialog.
func _on_session_operation_progress(
	_stage: int, label: String, completed: int, total: int, indeterminate: bool
) -> void:
	if screenshot_import_dialog.visible:
		screenshot_import_dialog.set_stage(label, completed, total, indeterminate)

#endregion


#region Preparation Results

## Presents the decoded preview before the grid detector has finished.
func _on_preview_available(preview: Image) -> void:
	if screenshot_import_dialog.visible and _session != null:
		screenshot_import_dialog.show_processing_preview(preview)


## Displays the decoded screenshot preview after successful preparation.
func _on_screenshot_prepared(image: Image, preview: Image, file_name: String) -> void:
	# Export the prepared source pixels, never the resized UI preview.
	# The input buffer was already recorded under the same session and attempt.
	if EXPORT_INPUT_PARITY_DIAGNOSTICS and _session != null:
		ScreenshotInputParityDiagnostic.export_prepared_image(
			image, file_name, _session.session_id, _session.attempt_id
		)
	
	if screenshot_import_dialog.visible:
		screenshot_import_dialog.show_prepared(image, preview, file_name)


## Displays grid diagnostics and enables boundary review when grid geometry is available.
func _on_grid_diagnostics_ready(result: ScreenshotGridResult) -> void:
	# Commit analysis data only when the current session is awaiting this result.
	if _session != null:
		if not _session.set_prepared_result(
			screenshot_importer.source_image, screenshot_importer.preview_image, result
		):
			push_warning("Screenshot grid result does not match the active import session.")
			return
	
	if screenshot_import_dialog.visible:
		screenshot_import_dialog.show_grid_diagnostics(result)
		# Show the same candidate used by the yellow overlay and bounds review.
		var proposal: Dictionary = (
			_session.get_preferred_bounds_proposal() if _session != null else {}
		)
		screenshot_import_dialog.set_bounds_proposal(proposal)
	
	# Enable manual calibration when the screenshot has sufficient grid geometry.
	var can_review: bool = (
		result != null and result.has_grid_geometry
		and result.evidence_vertical_lines_px.size() >= 6
		and result.evidence_horizontal_lines_px.size() >= 6
	)
	screenshot_import_dialog.set_bounds_review_available(can_review)


## Displays a screenshot preparation error and restores input availability.
func _on_import_failed(message: String) -> void:
	if _session != null:
		_session.fail(message)
	
	if not screenshot_import_dialog.visible:
		return
	
	screenshot_import_dialog.show_error(message)
	_set_input_active(true)


## Restores screenshot selection after preparation is cancelled.
func _on_import_cancelled() -> void:
	if _session != null:
		_session.cancel()
	
	if not screenshot_import_dialog.visible:
		return
	
	screenshot_import_dialog.show_cancelled()
	_set_input_active(true)

#endregion


#region Bounds Review and Continuation

## Opens a local calibration draft for the most recently prepared screenshot.
func _on_review_bounds_requested() -> void:
	if screenshot_importer.is_import_in_progress() or _session == null:
		return
	if _session.stage != ScreenshotImportSession.Stage.AWAITING_BOUNDS:
		return
	var result: ScreenshotGridResult = _session.grid_result
	var preview: Image = _session.preview_image
	
	if result == null or preview == null or not result.has_grid_geometry:
		return
	
	bounds_review_dialog.open_for_result(preview, result, _session.get_accepted_bounds_selection(), _session.session_id, _session.attempt_id)


## Stores user-accepted geometry for later import stages without changing the map.
func _on_bounds_selection_accepted(selection: ScreenshotBoundsSelection) -> void:
	if _session == null or not _session.accept_bounds(selection):
		push_warning("Screenshot bounds were not accepted for the current import attempt.")
		return
	
	# accept_bounds() emits effective_bounds_changed and updates the dialog
	# through its signal connection, so no additional UI refresh is needed.


## Opens secret-count correction only for this session's completed HUD results.
func _on_review_secret_counts_requested() -> void:
	if _session == null or _session.stage != ScreenshotImportSession.Stage.HUD_COUNTERS_READY \
			or not screenshot_import_dialog.visible or screenshot_import_dialog.is_secret_count_review_open():
		return
	var review: ScreenshotHudCountReview = _session.get_hud_count_review()
	if review == null or not review.matches_attempt(
			_session.session_id, _session.attempt_id, _session.get_hud_counter_set()
	):
		return
	screenshot_import_dialog.open_secret_counts_review(review, _session.source_image)


## Saves a complete local draft only when its originating screenshot attempt is still active.
## [param rows] is the detached set of user-entered counter types and Y maxima.
## [param session_id] is the session that originally opened the review dialog.
## [param attempt_id] is the screenshot attempt that owns the observations.
func _on_secret_counts_review_submitted(
	rows: Array[Dictionary], session_id: int, attempt_id: int
) -> void:
	if _session == null or _session.session_id != session_id \
			or _session.attempt_id != attempt_id \
			or _session.stage != ScreenshotImportSession.Stage.HUD_COUNTERS_READY \
			or not screenshot_import_dialog.is_secret_count_review_open():
		return
	if not _session.save_hud_count_review(rows):
		screenshot_import_dialog.report_secret_count_review_error(
			"Could not save this review. Check for duplicate room types or invalid maxima."
		)
		return
	
	# A saved review invalidates the previously prepared maxima and candidate snapshot.
	if not _session.prepare_state_proposal():
		push_warning(
			"Reviewed screenshot proposal was not prepared: %s" % _session.get_state_proposal_error()
		)
	elif LOG_IMPORT_STATE_PROPOSAL:
		var proposal: ScreenshotImportStateProposal = _session.get_state_proposal()
		print("Reviewed screenshot import proposal: ", proposal.get_summary())
	
	# Session emission refreshes the preview; acknowledgement closes the local draft.
	screenshot_import_dialog.acknowledge_secret_count_review_saved()
	screenshot_import_dialog.set_import_summary_available(
		_session.get_state_proposal() != null, _session.get_state_proposal_error()
	)


## Handles the final Import Map confirmation for the currently displayed attempt.
## [param session_id] identifies the screenshot session whose summary was confirmed.
## [param attempt_id] identifies the specific screenshot and review data being applied.
func _on_import_summary_requested(session_id: int, attempt_id: int) -> void:
	var summary_dialog: ScreenshotImportSummaryDialog = import_summary_dialog
	if _session == null or not screenshot_import_dialog.visible \
			or _session.stage != ScreenshotImportSession.Stage.HUD_COUNTERS_READY \
			or _session.session_id != session_id or _session.attempt_id != attempt_id \
			or not summary_dialog.matches_attempt(session_id, attempt_id) \
			or screenshot_import_dialog.is_secret_count_review_open():
		summary_dialog.show_import_error("The confirmed summary no longer belongs to the active screenshot attempt.")
		return
	
	# The summary itself is the explicit replacement confirmation.
	# The service performs fresh preflight, snapshot, provider restoration and verification.
	map_display.hide_map_room_editor_menu()
	if not _state_restorer.perform_restore(_session, game_save_adapter):
		var restore_error: String = _state_restorer.last_error
		push_warning("Screenshot import was not completed: %s" % restore_error)
		summary_dialog.show_import_error(restore_error)
		return
	
	# Successful restoration has already been verified against the candidate.
	# Clear the displayed summary before invalidating its source attempt.
	# The confirmed replacement has succeeded; close the import workflow.
	summary_dialog.close_summary()
	var closed_session_id: int = _session.session_id
	_session.close()
	_session = null
	session_closed.emit(closed_session_id)
	_set_input_active(false)
	# The session is already closed; this is presentation-only dismissal.
	await screenshot_import_dialog.close_with_fade()


## Continues bounds recognition or opens a validated final replacement summary.
## Both branches remain read-only with respect to the live map and game settings.
func _on_continue_requested() -> void:
	if _session == null:
		return
	if _session.stage == ScreenshotImportSession.Stage.HUD_COUNTERS_READY:
		if not screenshot_import_dialog.visible or screenshot_import_dialog.is_secret_count_review_open():
			return
		var proposal: ScreenshotImportStateProposal = _session.get_state_proposal()
		var review: ScreenshotHudCountReview = _session.get_hud_count_review()
		var summary_bounds: ScreenshotEffectiveBounds = _session.get_effective_bounds()
		if proposal == null or review == null or summary_bounds == null \
				or not proposal.matches_attempt(
					_session.session_id, _session.attempt_id, review, summary_bounds.grid_size
				):
			screenshot_import_dialog.set_import_summary_available(
				false, "The validated proposal is missing or belongs to another attempt."
			)
			return
		# Recheck the live adapter and every proposal source before displaying Apply eligibility.
		# This preflight is read-only; the Import Map button stays disabled in 6C.2.
		if not _state_restorer.preflight(_session, game_save_adapter):
			screenshot_import_dialog.set_import_summary_available(false, _state_restorer.last_error)
			push_warning("Screenshot replacement preflight failed: %s" % _state_restorer.last_error)
			return
		if not screenshot_import_dialog.open_import_summary(proposal, review):
			push_warning("The current screenshot replacement summary could not be displayed.")
		return
	if _session.stage != ScreenshotImportSession.Stage.AWAITING_BOUNDS:
		return
	# Only a real Continue action may accept a previously unconfirmed proposal.
	# Rebuild and revalidate the candidate from this exact session/attempt.
	var bounds: ScreenshotEffectiveBounds = _session.get_effective_bounds()
	if bounds == null:
		if not _session.accept_preferred_bounds_proposal():
			return
		bounds = _session.get_effective_bounds()
	if bounds == null or _occupancy_detector == null or _occupancy_detector.is_analyzing() \
			or _shared_edge_analyzer == null or _shared_edge_analyzer.is_analyzing():
		return
	
	# Construct a complete logical grid, including cells outside the screenshot.
	var grid: ScreenshotCellGrid = ScreenshotCellVisibilityAnalyzer.analyze(
		_session.grid_result, bounds
	)
	if grid == null or not _session.set_cell_grid(grid):
		push_warning("Could not build cell visibility for the current screenshot attempt.")
		return
	
	# Capture session identity across awaits, so an old worker can never
	# publish its result to a newly opened screenshot attempt.
	var active_session: ScreenshotImportSession = _session
	var current_attempt: int = active_session.attempt_id
	bounds_ready_for_recognition.emit(bounds, active_session.session_id, current_attempt)
	cell_visibility_ready.emit(grid, active_session.session_id, current_attempt)
	if not active_session.begin_occupancy_analysis():
		return
	
	screenshot_import_dialog.show_occupancy_processing(grid)
	# Gather shared-edge measurements before evaluating cell occupancy.
	# The edge analyzer only records source-image observations.
	var edge_succeeded: bool = await _shared_edge_analyzer.analyze(active_session.source_image, grid)
	if _session != active_session or active_session.attempt_id != current_attempt:
		return
	if not edge_succeeded:
		var edge_error: String = _shared_edge_analyzer.get_last_error()
		if edge_error == "cancelled":
			active_session.cancel()
			screenshot_import_dialog.show_occupancy_cancelled()
		else:
			active_session.fail(edge_error)
			screenshot_import_dialog.show_error(edge_error)
		_set_input_active(true)
		return
	
	var succeeded: bool = await _occupancy_detector.analyze(
		active_session.source_image, active_session.grid_result, grid
	)
	if _session != active_session or active_session.attempt_id != current_attempt:
		return
	if not succeeded:
		var error: String = _occupancy_detector.get_last_error()
		if error == "cancelled":
			active_session.cancel()
			screenshot_import_dialog.show_occupancy_cancelled()
		else:
			active_session.fail(error)
			screenshot_import_dialog.show_error(error)
		_set_input_active(true)
		return
	
	# Refine shadow widths beside unresolved dark foregrounds.
	var edge_refinement: Dictionary = ScreenshotSharedEdgeDarkForegroundRefiner.refine_grid(
		active_session.source_image, grid
	)
	if not bool(edge_refinement.get("ok", false)):
		active_session.fail("Dark-foreground edge measurements could not be completed.")
		screenshot_import_dialog.show_error("Dark-foreground edge measurements could not be completed.")
		_set_input_active(true)
		return
	
	# Detect external overlays that obscure perimeter cells without room-edge support.
	var occlusion: Dictionary = ScreenshotExternalOverlayOcclusionAnalyzer.analyze(
		active_session.source_image, grid
	)
	if not bool(occlusion.get("ok", false)):
		active_session.fail("External overlay analysis could not be completed.")
		screenshot_import_dialog.show_error("External overlay analysis could not be completed.")
		_set_input_active(true)
		return
	
	# Keep the classifications currently shown by the preview. The final
	# classifier still resolves the entire grid synchronously from its snapshot.
	var prior_occupancies: Dictionary = {}
	for cell in grid.get_cells():
		prior_occupancies[cell.map_cell] = cell.occupancy
	
	# Apply the shared-edge and interior evidence to the complete cell grid.
	# Classifications are resolved from a stable snapshot to avoid cascading edits.
	var refinement: Dictionary = ScreenshotBoundaryFirstOccupancyClassifier.refine_grid(grid)
	if not bool(refinement.get("ok", false)):
		active_session.fail("Boundary-first occupancy classification could not be completed.")
		screenshot_import_dialog.show_error("Boundary-first occupancy classification could not be completed.")
		_set_input_active(true)
		return
	
	# Refresh derived checked-edge relationships from the final classifications.
	if not ScreenshotSharedEdgeCheckedResolver.resolve(grid):
		active_session.fail("Shared-edge checked constraints could not be resolved.")
		screenshot_import_dialog.show_error("Shared-edge checked constraints could not be resolved.")
		_set_input_active(true)
		return
	
	# Results and edge relationships are final before any per-frame UI update.
	# Revealing cells never alters the authoritative classification or evidence.
	var fully_revealed: bool = await _reveal_final_occupancy(
		active_session, current_attempt, grid, prior_occupancies
	)
	if not fully_revealed:
		if _session == active_session and active_session.attempt_id == current_attempt \
				and active_session.stage == ScreenshotImportSession.Stage.ANALYZING_OCCUPANCY:
			active_session.cancel()
			screenshot_import_dialog.show_occupancy_cancelled()
			_set_input_active(true)
		return
	
	if not active_session.finish_occupancy_analysis():
		active_session.fail("Cell occupancy results could not be completed.")
		screenshot_import_dialog.show_error("Cell occupancy results could not be completed.")
		_set_input_active(true)
		return
	
	screenshot_import_dialog.show_occupancy_complete(grid)
	
	# Export the committed cell and shared-edge observations only when requested.
	if EXPORT_EDGE_DIAGNOSTICS and not OS.has_feature("web"):
		var exported: Dictionary = ScreenshotEdgeDiagnosticExporter.export_reports(
			grid, active_session.file_name
		)
		if exported.is_empty():
			push_warning("Shared-edge diagnostics could not be exported.")
	
	cell_occupancy_ready.emit(grid, active_session.session_id, current_attempt)
	
	# The directional worker evaluates only canonical occupied-room neighbors.
	await _analyze_cardinal_connections(active_session, current_attempt, grid)


## Presents completed whole-grid results one visible cell per rendered frame.
## Session identity and cancellation are rechecked after every await.
func _reveal_final_occupancy(
	active_session: ScreenshotImportSession, attempt_id: int,
	grid: ScreenshotCellGrid, initial_occupancies: Dictionary
) -> bool:
	_final_reveal_running = true
	_final_reveal_cancel_requested = false
	
	var visible_cells: Array[ScreenshotCellObservation] = []
	for cell in grid.get_cells():
		if cell.has_visible_pixels() \
				and cell.occupancy != ScreenshotCellObservation.Occupancy.NOT_ANALYZED:
			visible_cells.append(cell)
	
	var total: int = visible_cells.size()
	screenshot_import_dialog.begin_final_occupancy_reveal(initial_occupancies)
	active_session.report_operation("Revealing final cell classifications", 0, total, total <= 0)
	
	for index in range(total):
		# Resume before the draw phase and update exactly one cell per frame.
		await get_tree().process_frame
		if not _is_final_reveal_valid(active_session, attempt_id):
			_break_final_occupancy_reveal(active_session)
			return false
		var cell: ScreenshotCellObservation = visible_cells[index]
		screenshot_import_dialog.reveal_final_occupancy_cell(cell, index + 1, total)
		active_session.report_operation("Revealing final cell classifications", index + 1, total, false)
	
	# Allow the final highlighted result one draw before completing the stage.
	if total > 0:
		await get_tree().process_frame
	if not _is_final_reveal_valid(active_session, attempt_id):
		_break_final_occupancy_reveal(active_session)
		return false
	_final_reveal_running = false
	_final_reveal_cancel_requested = false
	screenshot_import_dialog.end_final_occupancy_reveal()
	return true


## Confirms that the pending repaint still belongs to the active import attempt.
func _is_final_reveal_valid(active_session: ScreenshotImportSession, attempt_id: int) -> bool:
	return not _final_reveal_cancel_requested \
		and _session == active_session and active_session.attempt_id == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.ANALYZING_OCCUPANCY


## Discards temporary preview overrides only for the session that created them.
func _break_final_occupancy_reveal(active_session: ScreenshotImportSession) -> void:
	_final_reveal_running = false
	_final_reveal_cancel_requested = false
	if _session == active_session and screenshot_import_dialog.visible:
		screenshot_import_dialog.end_final_occupancy_reveal()


func _on_shared_edge_progress(operation: String, completed: int, total: int) -> void:
	if _session != null and _session.stage == ScreenshotImportSession.Stage.ANALYZING_OCCUPANCY:
		_session.report_operation(operation, completed, total, total <= 0)


## Forwards measured occupancy progress to the existing current-stage indicator.
func _on_occupancy_progress(operation: String, completed: int, total: int) -> void:
	if _session != null and _session.stage == ScreenshotImportSession.Stage.ANALYZING_OCCUPANCY:
		_session.report_operation(operation, completed, total, total <= 0)


## Displays the coordinate currently being inspected; per-cell colors follow in 3A.3.
func _on_occupancy_cell_started(cell: ScreenshotCellObservation, _completed: int, _total: int) -> void:
	if _session != null and _session.stage == ScreenshotImportSession.Stage.ANALYZING_OCCUPANCY:
		screenshot_import_dialog.set_active_occupancy_cell(cell.map_cell)


## Repaints the completed cell using the result already stored in the shared grid.
func _on_occupancy_cell_classified(cell: ScreenshotCellObservation, _completed: int, _total: int) -> void:
	if _session != null and _session.stage == ScreenshotImportSession.Stage.ANALYZING_OCCUPANCY:
		screenshot_import_dialog.set_occupancy_cell_result(cell)

#endregion


#region Cardinal Connections

## Runs the cardinal analysis for one completed screenshot attempt.
func _analyze_cardinal_connections(
	active_session: ScreenshotImportSession, attempt_id: int,
	grid: ScreenshotCellGrid
) -> void:
	if not _is_cardinal_session_valid(active_session, attempt_id) \
			or _cardinal_connection_detector == null or _cardinal_connection_detector.is_analyzing():
		return
	var properties: ScreenshotRoomPropertyGrid = active_session.get_room_property_grid()
	if properties == null or not properties.matches_cell_grid(grid) \
			or not active_session.begin_room_properties_analysis():
		active_session.fail("Cardinal connection analysis could not be initialized.")
		screenshot_import_dialog.show_error("Cardinal connection analysis could not be initialized.")
		_set_input_active(true)
		return
	
	_cardinal_task_session = active_session
	_cardinal_task_attempt = attempt_id
	screenshot_import_dialog.show_cardinal_connections_processing(properties)
	var succeeded: bool = await _cardinal_connection_detector.analyze(
		active_session.source_image, properties
	)
	var valid: bool = _is_cardinal_task_valid(active_session, attempt_id)
	_cardinal_task_session = null
	_cardinal_task_attempt = -1
	if not valid:
		return
	if not succeeded:
		var error: String = _cardinal_connection_detector.get_last_error()
		if error == "cancelled":
			active_session.cancel()
			screenshot_import_dialog.show_room_properties_cancelled()
		else:
			active_session.fail(error)
			screenshot_import_dialog.show_error(error)
		_set_input_active(true)
		return
	if not active_session.finish_cardinal_connections_analysis():
		active_session.fail("Cardinal connection results could not be completed.")
		screenshot_import_dialog.show_error("Cardinal connection results could not be completed.")
		_set_input_active(true)
		return
	screenshot_import_dialog.show_cardinal_connections_complete(properties)
	
	# Write the completed pair decisions without modifying their stored evidence.
	if EXPORT_CARDINAL_CONNECTION_DIAGNOSTICS and not OS.has_feature("web"):
		var exported: Dictionary = ScreenshotCardinalConnectionDiagnosticExporter.export_reports(
			properties, active_session.file_name
		)
		if exported.is_empty():
			push_warning("Cardinal connection diagnostics could not be exported.")
	
	# Continue with topology-only diagonal inference from finalized cardinal results.
	await _analyze_diagonal_connections(active_session, attempt_id, grid)


## Checks that the requested work belongs to the completed occupancy attempt.
func _is_cardinal_session_valid(active_session: ScreenshotImportSession, attempt_id: int) -> bool:
	return _session == active_session and active_session.attempt_id == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.OCCUPANCY_READY


## Rejects worker callbacks after cancellation, closing or a new screenshot attempt.
func _is_cardinal_task_valid(active_session: ScreenshotImportSession, attempt_id: int) -> bool:
	return _session == active_session and active_session.attempt_id == attempt_id \
		and _cardinal_task_session == active_session and _cardinal_task_attempt == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.ANALYZING_ROOM_PROPERTIES


## Updates measured pair progress only for the active property-analysis attempt.
func _on_cardinal_connection_progress(operation: String, completed: int, total: int) -> void:
	if _cardinal_task_session != null \
			and _is_cardinal_task_valid(_cardinal_task_session, _cardinal_task_attempt):
		_cardinal_task_session.report_operation(operation, completed, total, total <= 0)


## Highlights the room whose shared boundary is currently being measured.
func _on_cardinal_connection_started(map_cell: Vector2i, _direction: int) -> void:
	if _cardinal_task_session != null \
			and _is_cardinal_task_valid(_cardinal_task_session, _cardinal_task_attempt):
		screenshot_import_dialog.set_active_room_property_cell(map_cell)

#endregion


#region Diagonal Connections

## Infers room diagonals from cardinal observations in the current screenshot attempt.
func _analyze_diagonal_connections(
	active_session: ScreenshotImportSession, attempt_id: int,
	grid: ScreenshotCellGrid
) -> void:
	if not _is_diagonal_session_valid(active_session, attempt_id) \
			or _diagonal_connection_detector == null or _diagonal_connection_detector.is_analyzing():
		return
	var properties: ScreenshotRoomPropertyGrid = active_session.get_room_property_grid()
	if properties == null or not properties.matches_cell_grid(grid) \
			or not active_session.begin_diagonal_connections_analysis():
		active_session.fail("Diagonal connection analysis could not be initialized.")
		screenshot_import_dialog.show_error("Diagonal connection analysis could not be initialized.")
		_set_input_active(true)
		return
	
	_diagonal_task_session = active_session
	_diagonal_task_attempt = attempt_id
	screenshot_import_dialog.show_diagonal_connections_processing(properties)
	var succeeded: bool = await _diagonal_connection_detector.analyze(properties)
	var valid: bool = _is_diagonal_task_valid(active_session, attempt_id)
	_diagonal_task_session = null
	_diagonal_task_attempt = -1
	if not valid:
		return
	if not succeeded:
		var error: String = _diagonal_connection_detector.get_last_error()
		if error == "cancelled":
			active_session.cancel()
			screenshot_import_dialog.show_room_properties_cancelled()
		else:
			active_session.fail(error)
			screenshot_import_dialog.show_error(error)
		_set_input_active(true)
		return
	if not active_session.finish_diagonal_connections_analysis():
		active_session.fail("Diagonal connection results could not be completed.")
		screenshot_import_dialog.show_error("Diagonal connection results could not be completed.")
		_set_input_active(true)
		return
	screenshot_import_dialog.show_diagonal_connections_complete(properties)
	
	# Continue with the room-side checks after both connection directions are finalized.
	await _analyze_barricades(active_session, attempt_id, grid)


## Checks that a completed cardinal pass belongs to the current import attempt.empt.
func _is_diagonal_session_valid(active_session: ScreenshotImportSession, attempt_id: int) -> bool:
	return _session == active_session and active_session.attempt_id == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.CARDINAL_CONNECTIONS_READY


## Rejects diagonal callbacks from cancelled, closed or replaced import attempts.
func _is_diagonal_task_valid(active_session: ScreenshotImportSession, attempt_id: int) -> bool:
	return _session == active_session and active_session.attempt_id == attempt_id \
		and _diagonal_task_session == active_session and _diagonal_task_attempt == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.ANALYZING_ROOM_PROPERTIES


## Publishes measured diagonal-pair progress through the active session.
func _on_diagonal_connection_progress(operation: String, completed: int, total: int) -> void:
	if _diagonal_task_session != null \
			and _is_diagonal_task_valid(_diagonal_task_session, _diagonal_task_attempt):
		_diagonal_task_session.report_operation(operation, completed, total, total <= 0)


## Highlights the room currently being evaluated for diagonal connectivity.
func _on_diagonal_connection_started(map_cell: Vector2i, _direction: int) -> void:
	if _diagonal_task_session != null \
			and _is_diagonal_task_valid(_diagonal_task_session, _diagonal_task_attempt):
		screenshot_import_dialog.set_active_room_property_cell(map_cell)

#endregion


#region Barricades

## Evaluates four independent interior edges per occupied room without changing map data.
func _analyze_barricades(
	active_session: ScreenshotImportSession, attempt_id: int,
	grid: ScreenshotCellGrid
) -> void:
	if not _is_barricade_session_valid(active_session, attempt_id) \
			or _barricade_detector == null or _barricade_detector.is_analyzing():
		return
	var properties: ScreenshotRoomPropertyGrid = active_session.get_room_property_grid()
	if properties == null or not properties.matches_cell_grid(grid) \
			or not active_session.begin_barricade_analysis():
		active_session.fail("Barricade analysis could not be initialized.")
		screenshot_import_dialog.show_error("Barricade analysis could not be initialized.")
		_set_input_active(true)
		return
	
	_barricade_task_session = active_session
	_barricade_task_attempt = attempt_id
	_barricade_detector.capture_sample_diagnostics = EXPORT_BARRICADE_DIAGNOSTICS
	screenshot_import_dialog.show_barricades_processing(properties)
	var succeeded: bool = await _barricade_detector.analyze(
		active_session.source_image, properties
	)
	var valid: bool = _is_barricade_task_valid(active_session, attempt_id)
	_barricade_task_session = null
	_barricade_task_attempt = -1
	if not valid:
		return
	if not succeeded:
		var error: String = _barricade_detector.get_last_error()
		if error == "cancelled":
			active_session.cancel()
			screenshot_import_dialog.show_room_properties_cancelled()
		else:
			active_session.fail(error)
			screenshot_import_dialog.show_error(error)
		_set_input_active(true)
		return
	if not active_session.finish_room_properties_analysis():
		active_session.fail("Directional room-property results could not be completed.")
		screenshot_import_dialog.show_error("Directional room-property results could not be completed.")
		_set_input_active(true)
		return
	
	# Export the committed observations without rereading pixels or changing decisions.
	if EXPORT_BARRICADE_DIAGNOSTICS:
		var exported: Dictionary = ScreenshotBarricadeDiagnosticExporter.export_reports(
			properties, active_session.file_name
		)
		if exported.is_empty():
			push_warning("Directional barricade diagnostics could not be exported.")
	screenshot_import_dialog.show_room_properties_complete(properties)
	
	# Compare room-type visual evidence only after structural results are complete.
	await _analyze_room_type_visual_evidence(active_session, attempt_id, grid)


## Validates the completed diagonal checkpoint
func _is_barricade_session_valid(active_session: ScreenshotImportSession, attempt_id: int) -> bool:
	return _session == active_session and active_session.attempt_id == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.DIAGONAL_CONNECTIONS_READY


## Rejects outdated callbacks after cancellation, closure or a new image attempt.
func _is_barricade_task_valid(active_session: ScreenshotImportSession, attempt_id: int) -> bool:
	return _session == active_session and active_session.attempt_id == attempt_id \
		and _barricade_task_session == active_session and _barricade_task_attempt == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.ANALYZING_ROOM_PROPERTIES


## Publishes the evaluated room-side count to the existing current-stage progress bar.
func _on_barricade_progress(operation: String, completed: int, total: int) -> void:
	if _barricade_task_session != null \
			and _is_barricade_task_valid(_barricade_task_session, _barricade_task_attempt):
		_barricade_task_session.report_operation(operation, completed, total, total <= 0)


## Highlights the room whose interior edge is currently being inspected.
func _on_barricade_room_started(map_cell: Vector2i, _direction: int) -> void:
	if _barricade_task_session != null \
			and _is_barricade_task_valid(_barricade_task_session, _barricade_task_attempt):
		screenshot_import_dialog.set_active_room_property_cell(map_cell)

#endregion


#region Room-Type Visual Evidence

## Collects secret-pattern and static resource comparisons without assigning types.
## [param active_session] is the session that completed directional recognition.
## [param attempt_id] identifies the unchanged screenshot import attempt.
## [param grid] supplies canonical source-pixel bounds for occupied cells.
func _analyze_room_type_visual_evidence(
	active_session: ScreenshotImportSession, attempt_id: int,
	grid: ScreenshotCellGrid
) -> void:
	# Start only from a completed and still-current structural checkpoint.
	if _session != active_session or active_session.attempt_id != attempt_id \
			or active_session.stage != ScreenshotImportSession.Stage.ROOM_PROPERTIES_READY:
		return
	var types: ScreenshotRoomTypeGrid = active_session.get_room_type_grid()
	if types == null or not types.matches_room_properties(active_session.get_room_property_grid()) \
			or active_session.source_image == null \
			or not active_session.begin_room_type_signature_analysis():
		active_session.fail("Room-type visual analysis could not be initialized.")
		screenshot_import_dialog.show_error("Room-type visual analysis could not be initialized.")
		_set_input_active(true)
		return
	
	# Store only attempt-scoped observations and keep the preview responsive.
	_room_type_visual_running = true
	_room_type_visual_cancel_requested = false
	screenshot_import_dialog.show_secret_signature_processing(types)
	var rooms: Array[ScreenshotRoomTypeResult] = types.get_results()
	var total: int = rooms.size()
	active_session.report_operation("Comparing room-type artwork", 0, total, total <= 0)
	for index in range(total):
		# A closed dialog or newer screenshot cannot accept the old result.
		if not _is_room_type_visual_task_valid(active_session, attempt_id):
			_room_type_visual_running = false
			return
		if _room_type_visual_cancel_requested:
			_room_type_visual_running = false
			active_session.cancel()
			screenshot_import_dialog.show_secret_signature_cancelled()
			_set_input_active(true)
			return
		
		# Compare only the canonical screenshot cell; restrictions are authoritative.
		# Measure the shared secret pattern before ranking individual static resources.
		var room: ScreenshotRoomTypeResult = rooms[index]
		var cell: ScreenshotCellObservation = grid.get_cell(room.map_cell)
		var restriction: int = types.get_secret_restriction(room.map_cell)
		var evidence: Dictionary = ScreenshotSecretSignatureAnalyzer.analyze_cell(
			active_session.source_image, cell, restriction
		)
		
		# Measure the common question-mark glyph independently of the layered background.
		var glyph_evidence: Dictionary = ScreenshotSecretGlyphAnalyzer.analyze_cell(
			active_session.source_image, cell, restriction
		)
		evidence.merge(glyph_evidence, true)
		
		# Store ranked secret candidates as evidence without assigning a room type.
		var candidate_evidence: Dictionary = ScreenshotSecretTypeCandidateAnalyzer.rank_cell(
			active_session.source_image, cell, evidence, restriction
		)
		evidence.merge(candidate_evidence, true)
		
		# Compare special-room icon candidates independently of secret eligibility.
		var special_evidence: Dictionary = ScreenshotSpecialTypeCandidateAnalyzer.rank_cell(
			active_session.source_image, cell
		)
		evidence.merge(special_evidence, true)
		
		# Observe Error-specific background colors and known frame shapes without assigning a type.
		var error_background_evidence: Dictionary = ScreenshotErrorBackgroundAnalyzer.analyze_cell(
			active_session.source_image, cell, restriction
		)
		evidence.merge(error_background_evidence, true)
		
		# Compare animated Error icon frames independently of the background frame selection.
		var error_icon_evidence: Dictionary = ScreenshotErrorIconAnalyzer.analyze_cell(
			active_session.source_image, cell, restriction, evidence
		)
		evidence.merge(error_icon_evidence, true)
		
		# Accept only type identities supported by independent completed observations.
		var decision: Dictionary = ScreenshotRoomTypeDecisionAnalyzer.classify_cell(
			cell, types, evidence
		)
		evidence.merge(decision.get("details", {}), true)
		if not types.set_type_result(
			room.map_cell, decision["state"],
			decision["special_kind"], decision["secret_kind"],
			float(decision["score"]), evidence
		):
			_room_type_visual_running = false
			active_session.fail("A secret-room pattern result could not be recorded.")
			screenshot_import_dialog.show_error("A secret-room pattern result could not be recorded.")
			_set_input_active(true)
			return
		
		# Refresh both read-only views from the newly stored classification result.
		screenshot_import_dialog.notify_room_type_result(room)
		
		# Advance progress by one room and yield to redraw/cancellation input.
		screenshot_import_dialog.set_active_room_property_cell(room.map_cell)
		active_session.report_operation("Comparing room-type artwork", index + 1, total, false)
		await get_tree().process_frame
	
	# Finalize only after the last yield has passed the same ownership checks.
	if not _is_room_type_visual_task_valid(active_session, attempt_id):
		_room_type_visual_running = false
		return
	if _room_type_visual_cancel_requested:
		_room_type_visual_running = false
		active_session.cancel()
		screenshot_import_dialog.show_secret_signature_cancelled()
		_set_input_active(true)
		return
	_room_type_visual_running = false
	if not active_session.finish_room_type_signature_analysis():
		active_session.fail("Room-type visual observations could not be completed.")
		screenshot_import_dialog.show_error("Room-type visual observations could not be completed.")
		_set_input_active(true)
		return
	
	# Export the committed visual evidence only after this attempt has completed.
	if EXPORT_ROOM_TYPE_CANDIDATE_DIAGNOSTICS:
		var exported: Dictionary = ScreenshotRoomTypeDiagnosticExporter.export_reports(
			types, active_session.get_room_property_grid(), active_session.file_name
		)
		if exported.is_empty():
			push_warning("Room-type candidate diagnostics could not be exported.")
	
	# Allocate a separate HUD result set without running or completing HUD detection.
	if _session != active_session or active_session.attempt_id != attempt_id \
			or not screenshot_import_dialog.visible:
		return
	if not active_session.prepare_hud_counter_results():
		active_session.fail("HUD counter observations could not be prepared.")
		screenshot_import_dialog.show_error("HUD counter observations could not be prepared.")
		_set_input_active(true)
		return
	
	# Preserve room-type results while locating HUD pixels in a separate pass.
	screenshot_import_dialog.show_secret_signature_complete(types)
	await _locate_hud_counter_candidates(active_session, attempt_id)


## Rejects room-type evidence after cancellation, closure or attempt changes.
## [param active_session] is the session that started the visual pass.
## [param attempt_id] is the screenshot attempt captured before analysis.
func _is_room_type_visual_task_valid(
	active_session: ScreenshotImportSession, attempt_id: int
) -> bool:
	return _room_type_visual_running and _session == active_session \
		and active_session.attempt_id == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.ANALYZING_ROOM_TYPES \
		and screenshot_import_dialog.visible

#endregion


#region HUD Counter Location

## Finds slash-delimited HUD geometry without interpreting either count or room kind.
## [param active_session] owns the retained original screenshot and HUD result set.
## [param attempt_id] is the attempt captured before any yielding begins.
func _locate_hud_counter_candidates(
	active_session: ScreenshotImportSession, attempt_id: int
) -> void:
	if _session != active_session or active_session.attempt_id != attempt_id \
			or not screenshot_import_dialog.visible:
		return
	var counters: ScreenshotHudCounterSet = active_session.get_hud_counter_set()
	var image: Image = active_session.source_image
	if counters == null or image == null or image.is_empty() \
			or not counters.matches_attempt(active_session.session_id, attempt_id, image) \
			or not active_session.begin_hud_counter_analysis():
		active_session.fail("HUD location analysis could not be initialized.")
		screenshot_import_dialog.show_error("HUD location analysis could not be initialized.")
		_set_input_active(true)
		return
	
	# Only the original screenshot is searched; map cell art is never consulted.
	var search: Rect2i = ScreenshotHudCounterLocator.get_search_region(image)
	var bands: Array[Rect2i] = ScreenshotHudCounterLocator.get_search_bands(search)
	if bands.is_empty():
		active_session.fail("No screenshot region could be inspected for HUD counters.")
		screenshot_import_dialog.show_error("No screenshot region could be inspected for HUD counters.")
		_set_input_active(true)
		return
	
	_hud_location_running = true
	_hud_location_cancel_requested = false
	screenshot_import_dialog.show_hud_locations_processing(counters)
	active_session.report_operation("Locating HUD counter glyphs", 0, bands.size(), false)
	for index in range(bands.size()):
		# Every yield can be followed by cancellation, closure, or a new attempt.
		if not _is_hud_location_task_valid(active_session, attempt_id):
			_hud_location_running = false
			return
		if _hud_location_cancel_requested:
			_hud_location_running = false
			active_session.cancel()
			screenshot_import_dialog.show_hud_locations_cancelled()
			_set_input_active(true)
			return
		
		# Keep geometric locations separate from the decoded X/Y result model.
		var located: Array[ScreenshotHudCounterLocation] = \
			ScreenshotHudCounterLocator.locate_in_band(image, bands[index])
		for location in located:
			if not counters.add_location(location):
				_hud_location_running = false
				active_session.fail("A HUD location candidate could not be retained.")
				screenshot_import_dialog.show_error("A HUD location candidate could not be retained.")
				_set_input_active(true)
				return
		active_session.report_operation("Locating HUD counter glyphs", index + 1, bands.size(), false)
		await get_tree().process_frame
	
	# A completed location search does not mean either X or Y has been decoded.
	if not _is_hud_location_task_valid(active_session, attempt_id):
		_hud_location_running = false
		return
	if _hud_location_cancel_requested:
		_hud_location_running = false
		active_session.cancel()
		screenshot_import_dialog.show_hud_locations_cancelled()
		_set_input_active(true)
		return
	# In the already-validated attempt, supplement rows whose slash was partly overlaid.
	# This bounded, source-pixel-only pass does not yield or decode counter values.
	if RECOVER_PARTIAL_HUD_SLASH_LOCATIONS:
		var recovered: Array[ScreenshotHudCounterLocation] = \
			ScreenshotHudPartialSlashRecovery.find_partial_rows(
				image, counters.get_locations(), search
			)
		for tentative_location in recovered:
			if not counters.add_location(tentative_location):
				_hud_location_running = false
				active_session.fail("An inferred HUD location could not be retained.")
				screenshot_import_dialog.show_error("An inferred HUD location could not be retained.")
				_set_input_active(true)
				return
	_hud_location_running = false
	if not counters.finish_location_pass(search) \
			or not active_session.finish_hud_counter_location_analysis():
		
		active_session.fail("HUD location observations could not be finalized.")
		screenshot_import_dialog.show_error("HUD location observations could not be finalized.")
		_set_input_active(true)
		return
	
	# Only an explicitly enabled exporter writes screenshot-based visual evidence.
	if EXPORT_HUD_LOCATION_DIAGNOSTICS:
		var exported: Dictionary = ScreenshotHudLocationDiagnosticExporter.export_report(
			counters, image, active_session.file_name
		)
		if exported.is_empty():
			push_warning("HUD location diagnostics could not be exported.")
	screenshot_import_dialog.show_hud_locations_complete(counters)
	await _read_hud_counter_numbers(active_session, attempt_id)


## Refuses to publish stale source pixels after a cancel, close, or new attempt.
## [param active_session] is the original owner of the source image.
## [param attempt_id] is the captured attempt identity.
func _is_hud_location_task_valid(
	active_session: ScreenshotImportSession, attempt_id: int
) -> bool:
	return _hud_location_running and _session == active_session \
		and active_session.attempt_id == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.ANALYZING_HUD_COUNTERS \
		and screenshot_import_dialog.visible

#endregion


#region HUD Counter Numbers

## Reads the proposed X/Y pixels for every retained location without assigning a type.
## [param active_session] owns the retained source image and counter observations.
## [param attempt_id] is captured before any frame yields in this pass.
func _read_hud_counter_numbers(
	active_session: ScreenshotImportSession, attempt_id: int
) -> void:
	if _session != active_session or active_session.attempt_id != attempt_id \
			or not screenshot_import_dialog.visible:
		return
	var counters: ScreenshotHudCounterSet = active_session.get_hud_counter_set()
	var image: Image = active_session.source_image
	if counters == null or image == null or image.is_empty() \
			or not counters.matches_attempt(active_session.session_id, attempt_id, image) \
			or not active_session.begin_hud_numeric_analysis():
		active_session.fail("HUD numeric recognition could not be initialized.")
		screenshot_import_dialog.show_error("HUD numeric recognition could not be initialized.")
		_set_input_active(true)
		return
	
	# Retain partial/ambiguous readings rather than converting missing maxima to zero.
	_hud_numeric_running = true
	_hud_numeric_cancel_requested = false
	screenshot_import_dialog.show_hud_numbers_processing(counters)
	var locations: Array[ScreenshotHudCounterLocation] = counters.get_locations()
	
	# Establish a source-image font height using this attempt's located slashes.
	# A single damaged slash may be shorter than its intact neighbors.
	var slash_heights: Array[int] = []
	for location in locations:
		if location != null and location.slash_rect.size.y > 0:
			slash_heights.append(location.slash_rect.size.y)
	slash_heights.sort()
	var nominal_slash_height: int = 0
	if slash_heights.size() >= 3:
		nominal_slash_height = slash_heights[floori(float(slash_heights.size()) * 0.5)]
	
	active_session.report_operation("Reading secret HUD numbers", 0, locations.size(), locations.is_empty())
	for index in range(locations.size()):
		if not _is_hud_numeric_task_valid(active_session, attempt_id):
			_hud_numeric_running = false
			return
		if _hud_numeric_cancel_requested:
			_hud_numeric_running = false
			active_session.cancel()
			screenshot_import_dialog.show_hud_numbers_cancelled()
			_set_input_active(true)
			return
		
		# Every reading uses the same original-image slash, never the preview image.
		var reading: ScreenshotHudNumericReading = ScreenshotHudNumberReader.read(
			image, locations[index], nominal_slash_height
		)
		if reading == null or not counters.add_numeric_reading(reading):
			_hud_numeric_running = false
			active_session.fail("A HUD number observation could not be retained.")
			screenshot_import_dialog.show_error("A HUD number observation could not be retained.")
			_set_input_active(true)
			return
		active_session.report_operation("Reading secret HUD numbers", index + 1, locations.size(), false)
		await get_tree().process_frame
	
	# Publication is guarded after the final yield, just like earlier image passes.
	if not _is_hud_numeric_task_valid(active_session, attempt_id):
		_hud_numeric_running = false
		return
	if _hud_numeric_cancel_requested:
		_hud_numeric_running = false
		active_session.cancel()
		screenshot_import_dialog.show_hud_numbers_cancelled()
		_set_input_active(true)
		return
	_hud_numeric_running = false
	if not counters.finish_numeric_pass() or not active_session.finish_hud_numeric_analysis():
		active_session.fail("HUD numeric observations could not be finalized.")
		screenshot_import_dialog.show_error("HUD numeric observations could not be finalized.")
		_set_input_active(true)
		return
	
	# Optional export uses detached image/JSON only; no settings or map writes.
	if EXPORT_HUD_NUMBER_DIAGNOSTICS:
		var exported: Dictionary = ScreenshotHudNumericDiagnosticExporter.export_report(
			counters, image, active_session.file_name
		)
		if exported.is_empty():
			push_warning("HUD number diagnostics could not be exported.")
	screenshot_import_dialog.show_hud_numbers_complete(counters)
	await _recognize_hud_counter_kinds(active_session, attempt_id)


## Rejects a stale numeric callback after cancellation, close, or another screenshot.
## [param active_session] is the original session owner.
## [param attempt_id] identifies its captured source-image attempt.
func _is_hud_numeric_task_valid(
	active_session: ScreenshotImportSession, attempt_id: int
) -> bool:
	return _hud_numeric_running and _session == active_session \
		and active_session.attempt_id == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.ANALYZING_HUD_NUMBERS \
		and screenshot_import_dialog.visible

#endregion


#region HUD Counter Kinds

## Associates each retained numeric reading with a catalog icon or explicit unknown.
## [param active_session] owns all original pixels and previous HUD observations.
## [param attempt_id] is the captured owner identity before frame yields.
func _recognize_hud_counter_kinds(
	active_session: ScreenshotImportSession, attempt_id: int
) -> void:
	if _session != active_session or active_session.attempt_id != attempt_id \
			or not screenshot_import_dialog.visible:
		return
	var counters: ScreenshotHudCounterSet = active_session.get_hud_counter_set()
	var source: Image = active_session.source_image
	if counters == null or source == null or source.is_empty() \
			or not counters.matches_attempt(active_session.session_id, attempt_id, source) \
			or not active_session.begin_hud_kind_analysis():
		active_session.fail("HUD kind recognition could not be initialized.")
		screenshot_import_dialog.show_error("HUD kind recognition could not be initialized.")
		_set_input_active(true)
		return
	
	# The catalog provides the project's existing static HUD icons, not guesses from order.
	_hud_kind_running = true
	_hud_kind_cancel_requested = false
	var catalog: Dictionary = ScreenshotHudIconMatcher.prepare_catalog()
	var readings: Array[ScreenshotHudNumericReading] = counters.get_numeric_readings()
	
	# Other counters from this same screenshot establish the normal font size
	# when a slash is partly hidden by foreground artwork.
	var slash_heights: Array[int] = []
	for reading in readings:
		if reading.location != null and reading.location.slash_rect.size.y > 0:
			slash_heights.append(reading.location.slash_rect.size.y)
	slash_heights.sort()
	var nominal_slash_height: int = 0
	if not slash_heights.is_empty():
		nominal_slash_height = slash_heights[floori(float(slash_heights.size()) * 0.5)]
	
	screenshot_import_dialog.show_hud_kinds_processing(counters)
	active_session.report_operation("Matching secret HUD icons", 0, readings.size(), readings.is_empty())
	for index in range(readings.size()):
		if not _is_hud_kind_task_valid(active_session, attempt_id):
			_hud_kind_running = false
			return
		if _hud_kind_cancel_requested:
			_hud_kind_running = false
			active_session.cancel()
			screenshot_import_dialog.show_hud_kinds_cancelled()
			_set_input_active(true)
			return
		
		# X/Y and source positions remain identical to their 5C numeric observations.
		var reading: ScreenshotHudNumericReading = readings[index]
		var match_result: Dictionary = ScreenshotHudIconMatcher.recognize(
			source, reading.location, catalog, nominal_slash_height
		)
		var matched_kind: RoomSecretType.Kind = match_result.get("kind", RoomSecretType.Kind.NONE)
		var y_maximum: int = reading.maximum_count
		var state: ScreenshotHudCounterResult.State = ScreenshotHudCounterResult.State.AMBIGUOUS
		if reading.has_readable_maximum():
			state = ScreenshotHudCounterResult.State.READABLE if matched_kind != RoomSecretType.Kind.NONE \
				else ScreenshotHudCounterResult.State.UNIDENTIFIED_KIND
		elif reading.state == ScreenshotHudNumericReading.State.CROPPED:
			state = ScreenshotHudCounterResult.State.CROPPED
		elif reading.state == ScreenshotHudNumericReading.State.OCCLUDED:
			state = ScreenshotHudCounterResult.State.OCCLUDED
		
		# The icon frame is measured independently of the 5B estimated counter box.
		var rectangles: Dictionary = {"separator": reading.location.slash_rect}
		var icon: Rect2i = match_result.get("icon_rect", Rect2i())
		if icon.has_area():
			rectangles["icon"] = icon
		if reading.current_rect.has_area():
			rectangles["current"] = reading.current_rect
		if reading.maximum_rect.has_area():
			rectangles["maximum"] = reading.maximum_rect
		var evidence: Dictionary = {
			"reason": match_result.get("reason", ""),
			"layout": match_result.get("layout", ""),
			"best_error": match_result.get("best_error", -1.0),
			"next_kind_margin": match_result.get("next_kind_margin", 0.0),
			"match_basis": match_result.get("match_basis", "FULL_CIRCULAR_ICON"),
			"same_region_margin": match_result.get("same_region_margin", -1.0),
			"upper_region_error": match_result.get("upper_region_error", -1.0),
			"upper_region_next_kind_margin": match_result.get("upper_region_next_kind_margin", -1.0),
			"nominal_slash_height": match_result.get("nominal_slash_height", 0),
			"positions_examined": match_result.get("positions_examined", 0),
			"ranked_candidates": match_result.get("ranked_candidates", []).duplicate(true),
			"numeric_state": reading.get_state_label(),
			"maximum_is_right_hand_Y": true,
			"settings_applied": false,
		}
		var observation := ScreenshotHudCounterResult.new()
		if not observation.set_observation(
			state, matched_kind, reading.current_count, y_maximum,
			rectangles, float(match_result.get("score", 0.0)), evidence
		) or not counters.add_result(observation):
			_hud_kind_running = false
			active_session.fail("A HUD icon observation could not be retained.")
			screenshot_import_dialog.show_error("A HUD icon observation could not be retained.")
			_set_input_active(true)
			return
		active_session.report_operation("Matching secret HUD icons", index + 1, readings.size(), false)
		await get_tree().process_frame
	
	# Never finalize a cancelled, closed or replaced import after yielding.
	if not _is_hud_kind_task_valid(active_session, attempt_id):
		_hud_kind_running = false
		return
	if _hud_kind_cancel_requested:
		_hud_kind_running = false
		active_session.cancel()
		screenshot_import_dialog.show_hud_kinds_cancelled()
		_set_input_active(true)
		return
	_hud_kind_running = false
	if not counters.finish_analysis() or not active_session.finish_hud_counter_analysis():
		active_session.fail("HUD icon observations could not be finalized.")
		screenshot_import_dialog.show_error("HUD icon observations could not be finalized.")
		_set_input_active(true)
		return
	
	# Prepare the detached replacement without changing authoritative map/settings.
	if not active_session.prepare_state_proposal():
		push_warning(
			"Screenshot replacement proposal was not prepared: %s" % active_session.get_state_proposal_error()
		)
	elif LOG_IMPORT_STATE_PROPOSAL:
		var proposal: ScreenshotImportStateProposal = active_session.get_state_proposal()
		print("Screenshot import proposal: ", proposal.get_summary())
	
	# The optional export reads from the finalized session; nothing is applied.
	if EXPORT_HUD_KIND_DIAGNOSTICS:
		var exported: Dictionary = ScreenshotHudKindDiagnosticExporter.export_report(
			counters, source, active_session.file_name
		)
		if exported.is_empty():
			push_warning("HUD kind diagnostics could not be exported.")
	screenshot_import_dialog.show_hud_kinds_complete(counters)
	screenshot_import_dialog.set_import_summary_available(
		active_session.get_state_proposal() != null, active_session.get_state_proposal_error()
	)


## Prevents stale icon matching from publishing into another screenshot attempt.
## [param active_session] is the original owner of the source image.
## [param attempt_id] is the captured attempt identity.
func _is_hud_kind_task_valid(
	active_session: ScreenshotImportSession, attempt_id: int
) -> bool:
	return _hud_kind_running and _session == active_session \
		and active_session.attempt_id == attempt_id \
		and active_session.stage == ScreenshotImportSession.Stage.ANALYZING_HUD_KINDS \
		and screenshot_import_dialog.visible

#endregion


#region Room-Property Presentation

## Forwards evaluated directional results to the active read-only previews.
func _on_room_property_result_changed(result: ScreenshotRoomPropertyResult) -> void:
	if _session != null and _session.stage == ScreenshotImportSession.Stage.ANALYZING_ROOM_PROPERTIES \
			and screenshot_import_dialog.visible:
		screenshot_import_dialog.notify_room_property_result(result)

#endregion


#region Session Accessors

## Returns the user's accepted geometry, if any, without replacing detector output.
func get_accepted_bounds_selection() -> ScreenshotBoundsSelection:
	return _session.get_accepted_bounds_selection() if _session != null else null


## Returns the validated effective square or null when manual review is required.
func get_effective_bounds() -> ScreenshotEffectiveBounds:
	return _session.get_effective_bounds() if _session != null else null


## Returns the active logical cell grid, including completed occupancy results.
func get_cell_grid() -> ScreenshotCellGrid:
	return _session.get_cell_grid() if _session != null else null


## Exposes the attempt-scoped room-property observations when occupancy is ready.
func get_room_property_grid() -> ScreenshotRoomPropertyGrid:
	return _session.get_room_property_grid() if _session != null else null


## Returns attempt-scoped room-type decisions without invoking the classifier.
func get_room_type_grid() -> ScreenshotRoomTypeGrid:
	return _session.get_room_type_grid() if _session != null else null


## Returns the attempt-scoped HUD candidates without performing recognition.
func get_hud_counter_set() -> ScreenshotHudCounterSet:
	return _session.get_hud_counter_set() if _session != null else null


## Exposes the current read-only-by-convention session to future workflow consumers.
func get_import_session() -> ScreenshotImportSession:
	return _session

#endregion
