class_name ScreenshotImportSession
extends RefCounted


signal stage_changed(stage: int)
signal operation_progress_changed(stage: int, operation: String, completed: int, total: int, indeterminate: bool)
signal effective_bounds_changed(bounds: ScreenshotEffectiveBounds)
signal cell_visibility_changed(grid: ScreenshotCellGrid)
signal occupancy_recognition_ready(grid: ScreenshotCellGrid)
signal room_properties_changed(properties: ScreenshotRoomPropertyGrid)
signal room_property_result_changed(result: ScreenshotRoomPropertyResult)
signal room_types_changed(types: ScreenshotRoomTypeGrid)
signal hud_counters_changed(counters: ScreenshotHudCounterSet)
signal hud_count_review_changed(review: ScreenshotHudCountReview)


enum Stage {
	AWAITING_INPUT,
	PREPARING_IMAGE,
	ANALYZING_GRID,
	AWAITING_BOUNDS,
	ANALYZING_OCCUPANCY,
	OCCUPANCY_READY,
	CANCELLED,
	FAILED,
	CLOSED,
	ANALYZING_ROOM_PROPERTIES,
	ROOM_PROPERTIES_READY,
	CARDINAL_CONNECTIONS_READY,
	DIAGONAL_CONNECTIONS_READY,
	ANALYZING_ROOM_TYPES,
	ROOM_TYPE_SIGNATURES_READY,
	ANALYZING_HUD_COUNTERS,
	HUD_COUNTERS_READY,
	HUD_COUNTER_LOCATIONS_READY,
	ANALYZING_HUD_NUMBERS,
	HUD_COUNTER_NUMBERS_READY,
	ANALYZING_HUD_KINDS,
}


# Session identity and lifecycle. One session can have multiple attempts; a new
# attempt invalidates results and accepted bounds even when image dimensions match.
var session_id: int = -1
var attempt_id: int = 0
var stage: Stage = Stage.AWAITING_INPUT

# Source data and analysis result retained only for the current screenshot attempt.
var file_name: String = ""
var source_image: Image = null
var preview_image: Image = null
var grid_result: ScreenshotGridResult = null
var failure_message: String = ""

# Operation progress is independent of the overall workflow stage. A zero total
# means its duration cannot be measured and the UI must display indeterminate progress.
var operation_label: String = ""
var operation_completed: int = 0
var operation_total: int = 0
var operation_indeterminate: bool = true

# Only an explicitly user-confirmed selection is cached here; automatic bounds
# remain part of the analyzer result and are resolved when requested.
var _accepted_selection: ScreenshotBoundsSelection = null

# Current accepted attempt's logical cell grid. Occupancy fields are filled only
# after the occupancy detector finishes successfully.
var _cell_grid: ScreenshotCellGrid = null
# A distinct attempt-scoped result set; none of its values are permanent map data.
var _room_properties: ScreenshotRoomPropertyGrid = null
# Room-type results retain the completed directional observations as their source.
var _room_types: ScreenshotRoomTypeGrid = null
# Original-image HUD readings are independent attempt-scoped observations.
var _hud_counters: ScreenshotHudCounterSet = null
# Review corrections are a separate attempt-owned overlay, not rewritten detector data.
var _hud_count_review: ScreenshotHudCountReview = null
# A prepared replacement belongs to this attempt and is invalidated by review changes.
var _state_proposal: ScreenshotImportStateProposal = null
var _state_proposal_error: String = ""


#region Lifecycle

## Creates a session with an identity assigned by the owning controller.
func _init(id: int = -1) -> void:
	session_id = id


## Starts a new screenshot attempt and clears all prior-source data.
func begin_preparation(next_file_name: String) -> void:
	attempt_id += 1
	file_name = next_file_name
	source_image = null
	preview_image = null
	grid_result = null
	failure_message = ""
	_accepted_selection = null
	_clear_cell_grid()
	operation_label = ""
	operation_completed = 0
	operation_total = 0
	operation_indeterminate = true
	_set_stage(Stage.PREPARING_IMAGE)
	effective_bounds_changed.emit(null)


## Marks the start of actual grid analysis, independently of display text.
func begin_grid_analysis() -> void:
	if stage == Stage.PREPARING_IMAGE:
		_set_stage(Stage.ANALYZING_GRID)


## Retains completed analysis for the current attempt and enables bounds resolution.
func set_prepared_result(source: Image, preview: Image, result: ScreenshotGridResult) -> bool:
	if stage != Stage.ANALYZING_GRID or source == null or preview == null or result == null:
		return false
	if source.is_empty() or preview.is_empty() or result.source_size != source.get_size():
		return false
	if not result.has_valid_source():
		return false
	
	source_image = source
	preview_image = preview
	grid_result = result
	_set_stage(Stage.AWAITING_BOUNDS)
	effective_bounds_changed.emit(get_effective_bounds())
	return true


## Preserves the failure state without storing partially decoded map data.
func fail(message: String) -> void:
	failure_message = message
	_clear_cell_grid()
	_set_stage(Stage.FAILED)


## Marks the interrupted attempt without altering the existing game state.
func cancel() -> void:
	_clear_cell_grid()
	_set_stage(Stage.CANCELLED)


## Ends this session so that its bounds cannot be reused by the next dialog.
func close() -> void:
	_accepted_selection = null
	_clear_cell_grid()
	_set_stage(Stage.CLOSED)
	effective_bounds_changed.emit(null)


## Stores operation counts separately from the workflow lifecycle stage.
func report_operation(label: String, completed: int, total: int, indeterminate: bool) -> void:
	# Analysis passes report measured progress without estimating elapsed time.
	if stage != Stage.PREPARING_IMAGE and stage != Stage.ANALYZING_GRID \
			and stage != Stage.ANALYZING_OCCUPANCY and stage != Stage.ANALYZING_ROOM_PROPERTIES \
			and stage != Stage.ANALYZING_ROOM_TYPES and stage != Stage.ANALYZING_HUD_COUNTERS \
			and stage != Stage.ANALYZING_HUD_NUMBERS \
			and stage != Stage.ANALYZING_HUD_KINDS:
		return
	operation_label = label
	operation_total = maxi(0, total)
	operation_completed = clampi(completed, 0, operation_total) if operation_total > 0 else 0
	operation_indeterminate = indeterminate or operation_total <= 0
	operation_progress_changed.emit(
		stage, operation_label, operation_completed, operation_total, operation_indeterminate
	)


## Changes the workflow stage only when a real transition occurs.
func _set_stage(next_stage: Stage) -> void:
	if stage == next_stage:
		return
	stage = next_stage
	stage_changed.emit(stage)

#endregion


#region Effective Bounds

## Validates and snapshots an explicitly confirmed selection for this attempt.
func accept_bounds(selection: ScreenshotBoundsSelection) -> bool:
	if stage != Stage.AWAITING_BOUNDS or grid_result == null or selection == null:
		return false
	if not selection.confirmed_by_user or selection.source_image_size != grid_result.source_size:
		return false
	if selection.session_id != session_id or selection.attempt_id != attempt_id:
		return false
	if selection.grid_size.x != selection.grid_size.y:
		return false
	
	var resolved := ScreenshotEffectiveBounds.create(
		grid_result, selection.grid_origin, selection.grid_size.x,
		ScreenshotEffectiveBounds.Source.USER_ACCEPTED, session_id, attempt_id
	)
	if resolved == null or not _rect_near(selection.source_bounds_px, resolved.source_bounds_px):
		return false
	
	# Store a canonical copy so stale pixel/intersection values cannot be retained.
	_accepted_selection = _copy_selection(selection)
	_accepted_selection.source_bounds_px = resolved.source_bounds_px
	_accepted_selection.visible_bounds_px = resolved.visible_bounds_px
	_accepted_selection.visible_grid_cells = resolved.visible_measured_grid_cells
	_accepted_selection.visible_cell_count = resolved.visible_cell_count
	_accepted_selection.extends_beyond_image = resolved.extends_beyond_image
	_accepted_selection.extends_beyond_measured_grid = resolved.extends_beyond_measured_grid
	resolved.was_provisional = selection.was_provisional or resolved.was_provisional
	
	# A new manual acceptance invalidates any earlier visibility snapshot.
	_clear_cell_grid()
	
	effective_bounds_changed.emit(resolved)
	return true


## Returns a copy of the explicitly accepted selection, when one exists.
func get_accepted_bounds_selection() -> ScreenshotBoundsSelection:
	return _copy_selection(_accepted_selection)


## Returns a read-only leading proposal only while this attempt awaits bounds.
## A proposal has no authority until a user action accepts it.
func get_preferred_bounds_proposal() -> Dictionary:
	if stage != Stage.AWAITING_BOUNDS or grid_result == null or _accepted_selection != null:
		return {}
	return grid_result.get_preferred_bounds_proposal()


## Accepts the current attempt's visible geometry only after Continue is pressed.
## Provisional, inferred, and alignment-uncertain proposals are allowed when
## their geometry validates; the user action does not change detector confidence.
## Returns false without changing the selection when no valid proposal exists.
func accept_preferred_bounds_proposal() -> bool:
	if stage != Stage.AWAITING_BOUNDS or grid_result == null or _accepted_selection != null:
		return false
	var proposal: Dictionary = get_preferred_bounds_proposal()
	if not bool(proposal.get("direct_acceptable", false)):
		return false
	
	# Revalidate source geometry immediately before recording user acceptance.
	var left: int = int(proposal["left"])
	var top: int = int(proposal["top"])
	var count: int = int(proposal["cell_count"])
	var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(grid_result, left, top, count)
	# Provisional geometry may be explicitly confirmed, just as in Review Bounds.
	# Validation itself remains mandatory for both routes.
	if not bool(geometry.get("valid", false)):
		return false
	
	var selection := ScreenshotBoundsSelection.new()
	selection.session_id = session_id
	selection.attempt_id = attempt_id
	selection.source_image_size = grid_result.source_size
	selection.grid_origin = Vector2i(left, top)
	selection.grid_size = Vector2i(count, count)
	selection.source_bounds_px = geometry["bounds"]
	selection.visible_bounds_px = geometry["visible_bounds_px"]
	selection.visible_grid_cells = geometry["visible_grid_cells"]
	selection.visible_cell_count = int(geometry["visible_cell_count"])
	selection.extends_beyond_image = bool(geometry["extends_beyond_image"])
	selection.extends_beyond_measured_grid = bool(geometry["extends_beyond_measured_grid"])
	selection.selection_source = str(proposal["source"])
	# Preserve detector uncertainty even though the user has accepted this square.
	selection.was_provisional = bool(proposal.get("review_recommended", false)) \
			or grid_result.square_fit_review_required
	selection.confirmed_by_user = true
	return accept_bounds(selection)


## Resolves the only square that downstream recognition is permitted to use.
## Two/three-edge proposals remain suggestions until the user accepts them.
func get_effective_bounds() -> ScreenshotEffectiveBounds:
	if (stage != Stage.AWAITING_BOUNDS and stage != Stage.ANALYZING_OCCUPANCY \
			and stage != Stage.OCCUPANCY_READY and stage != Stage.ANALYZING_ROOM_PROPERTIES \
			and stage != Stage.ROOM_PROPERTIES_READY and stage != Stage.CARDINAL_CONNECTIONS_READY \
			and stage != Stage.DIAGONAL_CONNECTIONS_READY \
			and stage != Stage.ANALYZING_ROOM_TYPES \
			and stage != Stage.ROOM_TYPE_SIGNATURES_READY \
			and stage != Stage.ANALYZING_HUD_COUNTERS \
			and stage != Stage.HUD_COUNTERS_READY \
			and stage != Stage.HUD_COUNTER_LOCATIONS_READY \
			and stage != Stage.ANALYZING_HUD_NUMBERS \
			and stage != Stage.HUD_COUNTER_NUMBERS_READY \
			and stage != Stage.ANALYZING_HUD_KINDS) \
			or grid_result == null:
		return null
	
	if _accepted_selection != null:
		var accepted: ScreenshotEffectiveBounds = ScreenshotEffectiveBounds.create(
			grid_result, _accepted_selection.grid_origin, _accepted_selection.grid_size.x,
			ScreenshotEffectiveBounds.Source.USER_ACCEPTED, session_id, attempt_id
		)
		if accepted != null:
			accepted.was_provisional = _accepted_selection.was_provisional or accepted.was_provisional
		return accepted
	
	if not grid_result.has_playable_bounds or not grid_result.playable_bounds_px.has_area():
		return null
	
	# Do not infer the origin from the occupied cells or a provisional suggestion.
	# Only the selected, pixel-matching automatically confirmed candidate is eligible.
	for candidate in grid_result.square_fit_review_candidates:
		if not bool(candidate.get("selected", false)):
			continue
		var count: int = int(candidate.get("cell_count", 0))
		if grid_result.playable_grid_size != Vector2i(count, count):
			continue
		var origin := Vector2i(int(candidate.get("left", 0)), int(candidate.get("top", 0)))
		var resolved := ScreenshotEffectiveBounds.create(
			grid_result, origin, count,
			ScreenshotEffectiveBounds.Source.AUTOMATIC_CONFIRMED, session_id, attempt_id
		)
		if resolved != null and _rect_near(resolved.source_bounds_px, grid_result.playable_bounds_px):
			return resolved
	return null


## Compares source-pixel bounds to avoid trusting stale or inconsistent metadata.
static func _rect_near(first: Rect2, second: Rect2) -> bool:
	const TOLERANCE_PX: float = 1.5
	return first.position.distance_to(second.position) <= TOLERANCE_PX \
		and first.size.distance_to(second.size) <= TOLERANCE_PX


## Copies the accepted selection while retaining measured intersection metadata.
static func _copy_selection(selection: ScreenshotBoundsSelection) -> ScreenshotBoundsSelection:
	if selection == null:
		return null
	var copy := ScreenshotBoundsSelection.new()
	copy.session_id = selection.session_id
	copy.attempt_id = selection.attempt_id
	copy.source_image_size = selection.source_image_size
	copy.grid_origin = selection.grid_origin
	copy.grid_size = selection.grid_size
	copy.source_bounds_px = selection.source_bounds_px
	copy.selection_source = selection.selection_source
	copy.was_provisional = selection.was_provisional
	copy.confirmed_by_user = selection.confirmed_by_user
	copy.visible_bounds_px = selection.visible_bounds_px
	copy.visible_grid_cells = selection.visible_grid_cells
	copy.visible_cell_count = selection.visible_cell_count
	copy.extends_beyond_image = selection.extends_beyond_image
	copy.extends_beyond_measured_grid = selection.extends_beyond_measured_grid
	return copy

#endregion


#region Cell Grid and Occupancy

## Retains visibility records only if they belong to the currently effective square.
## Ownership stays with this session; UI consumers should not change these cells.
func set_cell_grid(grid: ScreenshotCellGrid) -> bool:
	if stage != Stage.AWAITING_BOUNDS or grid == null:
		return false
	var bounds: ScreenshotEffectiveBounds = get_effective_bounds()
	if bounds == null or not grid.matches_bounds(bounds):
		return false
	_cell_grid = grid
	cell_visibility_changed.emit(_cell_grid)
	return true


## Enters actual occupancy analysis only after visibility and bounds are validated.
func begin_occupancy_analysis() -> bool:
	if stage != Stage.AWAITING_BOUNDS or _cell_grid == null:
		return false
	var bounds: ScreenshotEffectiveBounds = get_effective_bounds()
	if bounds == null or not _cell_grid.matches_bounds(bounds):
		return false
	_set_stage(Stage.ANALYZING_OCCUPANCY)
	return true


## Publishes completed occupancy only for this still-active screenshot attempt.
func finish_occupancy_analysis() -> bool:
	if stage != Stage.ANALYZING_OCCUPANCY or _cell_grid == null:
		return false
	for cell in _cell_grid.get_cells():
		if cell.has_visible_pixels() and cell.occupancy == ScreenshotCellObservation.Occupancy.NOT_ANALYZED:
			return false
	
	# Allocate only unmeasured room-property results after occupancy is final.
	# No detector runs here, and no connection or barricade is presumed present.
	var properties: ScreenshotRoomPropertyGrid = ScreenshotRoomPropertyGrid.create_for_occupancy(_cell_grid)
	if properties == null or not properties.matches_cell_grid(_cell_grid):
		return false
	_room_properties = properties
	_room_properties.result_changed.connect(_on_room_property_result_changed)
	
	_set_stage(Stage.OCCUPANCY_READY)
	occupancy_recognition_ready.emit(_cell_grid)
	room_properties_changed.emit(_room_properties)
	return true


## Returns the current attempt's visibility snapshot or null if not generated.
func get_cell_grid() -> ScreenshotCellGrid:
	return _cell_grid

#endregion


#region Room Properties

## Starts directional property analysis only when occupancy results are complete.
func begin_room_properties_analysis() -> bool:
	if stage != Stage.OCCUPANCY_READY or _room_properties == null \
			or not _room_properties.matches_cell_grid(_cell_grid):
		return false
	_set_stage(Stage.ANALYZING_ROOM_PROPERTIES)
	return true


## Records completion of cardinal boundaries while retaining unmeasured directions.
func finish_cardinal_connections_analysis() -> bool:
	if stage != Stage.ANALYZING_ROOM_PROPERTIES or _room_properties == null \
			or not _room_properties.matches_cell_grid(_cell_grid) \
			or not _room_properties.has_complete_cardinal_connections():
		return false
	_set_stage(Stage.CARDINAL_CONNECTIONS_READY)
	return true


## Resumes directional analysis after the cardinal checkpoint has completed.
func begin_diagonal_connections_analysis() -> bool:
	if stage != Stage.CARDINAL_CONNECTIONS_READY or _room_properties == null \
			or not _room_properties.matches_cell_grid(_cell_grid) \
			or not _room_properties.has_complete_cardinal_connections():
		return false
	_set_stage(Stage.ANALYZING_ROOM_PROPERTIES)
	return true


## Records completed diagonal observations without claiming barricade completion.
func finish_diagonal_connections_analysis() -> bool:
	if stage != Stage.ANALYZING_ROOM_PROPERTIES or _room_properties == null \
			or not _room_properties.matches_cell_grid(_cell_grid) \
			or not _room_properties.has_complete_cardinal_connections() \
			or not _room_properties.has_complete_diagonal_connections():
		return false
	_set_stage(Stage.DIAGONAL_CONNECTIONS_READY)
	return true


## Continues room-property analysis using the finalized connection observations.
func begin_barricade_analysis() -> bool:
	if stage != Stage.DIAGONAL_CONNECTIONS_READY or _room_properties == null \
			or not _room_properties.matches_cell_grid(_cell_grid) \
			or not _room_properties.has_complete_cardinal_connections() \
			or not _room_properties.has_complete_diagonal_connections():
		return false
	_set_stage(Stage.ANALYZING_ROOM_PROPERTIES)
	return true


## Finishes only when every expected direction was evaluated or marked uncertain.
## Creates unclassified type results without making any visual recognition decision.
func finish_room_properties_analysis() -> bool:
	# Final type eligibility depends on the completed directional snapshot.
	if stage != Stage.ANALYZING_ROOM_PROPERTIES or _room_properties == null \
			or not _room_properties.matches_cell_grid(_cell_grid) \
			or not _room_properties.is_complete():
		return false
	
	# Create room-only type placeholders without changing room properties.
	var types: ScreenshotRoomTypeGrid = ScreenshotRoomTypeGrid.create_for_room_properties(_room_properties)
	if types == null or not types.matches_room_properties(_room_properties):
		return false
	
	# Publish the type grid only after the property checkpoint becomes final.
	_room_types = types
	_set_stage(Stage.ROOM_PROPERTIES_READY)
	room_types_changed.emit(_room_types)
	return true


## Publishes only events belonging to the current active analysis attempt.
func _on_room_property_result_changed(result: ScreenshotRoomPropertyResult) -> void:
	if stage == Stage.ANALYZING_ROOM_PROPERTIES and _room_properties != null \
			and _room_properties.owns_result(result):
		room_property_result_changed.emit(result)


## Exposes one read-only-by-convention source for all preview modes.
func get_room_property_grid() -> ScreenshotRoomPropertyGrid:
	return _room_properties

#endregion


#region Room Type Results

## Returns the current attempt's visual-type result grid, when structure is complete.
func get_room_type_grid() -> ScreenshotRoomTypeGrid:
	return _room_types


## Begins measuring visual patterns only after completed directional results exist.
func begin_room_type_signature_analysis() -> bool:
	# Preserve the completed room-property snapshot as the sole eligibility source.
	if stage != Stage.ROOM_PROPERTIES_READY or _room_types == null \
			or not _room_types.matches_room_properties(_room_properties):
		return false
	_set_stage(Stage.ANALYZING_ROOM_TYPES)
	return true


## Completes visual recognition after every occupied room has a validated decision.
func finish_room_type_signature_analysis() -> bool:
	# Confirm the current attempt still owns all completed structural observations.
	if stage != Stage.ANALYZING_ROOM_TYPES or _room_types == null \
			or not _room_types.matches_room_properties(_room_properties):
		return false
	
	# Require a supported result and the original source evidence for every room.
	for result in _room_types.get_results():
		if result.state == ScreenshotRoomTypeResult.State.NOT_ANALYZED \
				or not result.evidence.has("secret_signature_state") \
				or not result.evidence.has("type_decision_rule"):
			return false
	
	# A completed signature pass is not equivalent to completed type recognition.
	_set_stage(Stage.ROOM_TYPE_SIGNATURES_READY)
	return true

#endregion


#region HUD Counter Results

## Allocates unrecognized HUD observations only after room-type recognition succeeds.
func prepare_hud_counter_results() -> bool:
	# Keep screenshot pixels and room-type observations tied to the same attempt.
	if stage != Stage.ROOM_TYPE_SIGNATURES_READY or _hud_counters != null \
			or source_image == null or source_image.is_empty() \
			or _room_types == null or not _room_types.matches_room_properties(_room_properties):
		return false
	
	# This empty set is NOT_ANALYZED; it must not count as a completed HUD stage.
	var prepared: ScreenshotHudCounterSet = ScreenshotHudCounterSet.create_for_attempt(
		session_id, attempt_id, source_image
	)
	if prepared == null:
		return false
	_hud_counters = prepared
	hud_counters_changed.emit(_hud_counters)
	return true


## Returns the current attempt's observations, or null before preparation/after cleanup.
func get_hud_counter_set() -> ScreenshotHudCounterSet:
	return _hud_counters


## Starts the HUD pass only after the current attempt has prepared its result set.
func begin_hud_counter_analysis() -> bool:
	if stage != Stage.ROOM_TYPE_SIGNATURES_READY or _hud_counters == null \
			or not _hud_counters.matches_attempt(session_id, attempt_id, source_image) \
			or _hud_counters.is_complete():
		return false
	_set_stage(Stage.ANALYZING_HUD_COUNTERS)
	return true


## Completes a measured location scan while keeping Y recognition pending.
func finish_hud_counter_location_analysis() -> bool:
	if stage != Stage.ANALYZING_HUD_COUNTERS or _hud_counters == null \
			or not _hud_counters.matches_attempt(session_id, attempt_id, source_image) \
			or not _hud_counters.is_location_pass_complete() \
			or _hud_counters.is_complete():
		return false
	_set_stage(Stage.HUD_COUNTER_LOCATIONS_READY)
	return true


## Starts numeric recognition only after all counter locations were retained.
func begin_hud_numeric_analysis() -> bool:
	if stage != Stage.HUD_COUNTER_LOCATIONS_READY or _hud_counters == null \
			or not _hud_counters.matches_attempt(session_id, attempt_id, source_image) \
			or not _hud_counters.is_location_pass_complete() \
			or _hud_counters.is_numeric_pass_complete():
		return false
	_set_stage(Stage.ANALYZING_HUD_NUMBERS)
	return true


## Completes numeric inspection without claiming icon/kind identification is ready.
func finish_hud_numeric_analysis() -> bool:
	if stage != Stage.ANALYZING_HUD_NUMBERS or _hud_counters == null \
			or not _hud_counters.matches_attempt(session_id, attempt_id, source_image) \
			or not _hud_counters.is_numeric_pass_complete() or _hud_counters.is_complete():
		return false
	_set_stage(Stage.HUD_COUNTER_NUMBERS_READY)
	return true


## Starts type identification only after all numeric observations have been retained.
func begin_hud_kind_analysis() -> bool:
	if stage != Stage.HUD_COUNTER_NUMBERS_READY or _hud_counters == null \
			or not _hud_counters.matches_attempt(session_id, attempt_id, source_image) \
			or not _hud_counters.is_numeric_pass_complete() or _hud_counters.is_complete():
		return false
	_set_stage(Stage.ANALYZING_HUD_KINDS)
	return true


## Completes recognition and allocates an isolated review overlay for this attempt.
func finish_hud_counter_analysis() -> bool:
	if stage != Stage.ANALYZING_HUD_KINDS or _hud_counters == null \
			or not _hud_counters.matches_attempt(session_id, attempt_id, source_image) \
			or not _hud_counters.is_complete() or _hud_count_review != null:
		return false
	
	# Create the editable layer only after all source evidence has been sealed.
	var review: ScreenshotHudCountReview = ScreenshotHudCountReview.create_for_source(_hud_counters)
	if review == null:
		return false
	_hud_count_review = review
	hud_count_review_changed.emit(_hud_count_review)
	_set_stage(Stage.HUD_COUNTERS_READY)
	return true

## Returns the current attempt's editable HUD review overlay without applying it.
func get_hud_count_review() -> ScreenshotHudCountReview:
	return _hud_count_review


## Saves a reviewed draft only for this completed screenshot attempt.
## [param rows] is the complete, ordered user-edited counter draft.
func save_hud_count_review(rows: Array[Dictionary]) -> bool:
	if stage != Stage.HUD_COUNTERS_READY or _hud_count_review == null or _hud_counters == null \
			or not _hud_counters.matches_attempt(session_id, attempt_id, source_image) \
			or not _hud_count_review.matches_attempt(session_id, attempt_id, _hud_counters):
		return false
	if not _hud_count_review.replace_rows(rows):
		return false
	
	# A successful review save changes the effective maxima, so rebuild the candidate.
	_state_proposal = null
	_state_proposal_error = ""
	
	# Notify only presentation consumers; do not write GameSettings or MapState.
	hud_count_review_changed.emit(_hud_count_review)
	return true

#endregion


#region Import State Proposal

## Materializes a replacement candidate for this completed screenshot attempt.
## Returns false with a readable error if the source became stale or inconsistent.
func prepare_state_proposal() -> bool:
	if stage != Stage.HUD_COUNTERS_READY:
		_state_proposal = null
		_state_proposal_error = "Screenshot analysis is not complete."
		return false
	var bounds: ScreenshotEffectiveBounds = get_effective_bounds()
	if bounds == null:
		_state_proposal = null
		_state_proposal_error = "Accepted screenshot bounds are unavailable."
		return false
	if _state_proposal != null and _state_proposal.matches_attempt(
		session_id, attempt_id, _hud_count_review, bounds.grid_size
	):
		return true
	
	# Rebuild from the effective reviewed maxima, never from raw HUD observations.
	_state_proposal = null
	var builder := ScreenshotImportStateBuilder.new()
	_state_proposal = builder.build(
		session_id, attempt_id, bounds, _cell_grid, _room_properties,
		_room_types, _hud_counters, _hud_count_review, source_image
	)
	_state_proposal_error = builder.last_error
	return _state_proposal != null


## Returns the current detached replacement proposal, or null if it is no longer valid.
func get_state_proposal() -> ScreenshotImportStateProposal:
	var bounds: ScreenshotEffectiveBounds = get_effective_bounds()
	if bounds != null and _state_proposal != null and _state_proposal.matches_attempt(
		session_id, attempt_id, _hud_count_review, bounds.grid_size
	):
		return _state_proposal
	return null


## Returns the reason the last proposal construction failed, if any.
func get_state_proposal_error() -> String:
	return _state_proposal_error

#endregion


#region Result Cleanup

## Discards HUD, type, directional and occupancy observations in dependency order.
func _clear_cell_grid() -> void:
	# Discard every candidate when a screenshot starts, fails, cancels or closes.
	_state_proposal = null
	_state_proposal_error = ""
	
	# Revoke the review before invalidating its recognized source observations.
	if _hud_count_review != null:
		_hud_count_review = null
		hud_count_review_changed.emit(null)
	
	# Release HUD readings before the room-type checkpoint that created them.
	if _hud_counters != null:
		_hud_counters = null
		hud_counters_changed.emit(null)
	
	# Release visual classifications before their directional source is discarded.
	if _room_types != null:
		_room_types = null
		room_types_changed.emit(null)
	
	# Release directional observations before removing their occupancy source.
	if _room_properties != null:
		_room_properties = null
		room_properties_changed.emit(null)
	
	# Notify occupancy consumers only when there was a retained cell grid.
	if _cell_grid == null:
		return
	_cell_grid = null
	cell_visibility_changed.emit(null)

#endregion
