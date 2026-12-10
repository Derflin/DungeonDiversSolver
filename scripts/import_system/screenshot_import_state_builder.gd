class_name ScreenshotImportStateBuilder
extends RefCounted


# The builder is read-only with respect to GameState, GameSettings and MapState.
# RoomInstanceData objects created here are private candidates, not map instances.
var last_error: String = ""


#region Construction

## Builds a complete, detached replacement from finalized, reviewed screenshot evidence.
## [param id] is the owning import session identity.
## [param attempt] is the owning screenshot attempt identity.
## [param bounds] is the accepted playable-map geometry.
## [param cells] contains completed occupancy and visibility observations.
## [param properties] contains completed connection and barricade observations.
## [param types] contains completed occupied-room type observations.
## [param counters] contains original completed HUD recognition observations.
## [param review] contains effective reviewed HUD kind and Y values.
## [param source_image] is the original source for ownership verification only.
## Returns a candidate or null with [member last_error] describing why it failed.
func build(
	id: int, attempt: int, bounds: ScreenshotEffectiveBounds, cells: ScreenshotCellGrid,
	properties: ScreenshotRoomPropertyGrid, types: ScreenshotRoomTypeGrid,
	counters: ScreenshotHudCounterSet, review: ScreenshotHudCountReview, source_image: Image
) -> ScreenshotImportStateProposal:
	last_error = ""
	var source_error: String = _validate_sources(
		id, attempt, bounds, cells, properties, types, counters, review, source_image
	)
	if not source_error.is_empty():
		return _fail(source_error)
	
	# Create candidate room resources only for confidently occupied cells.
	var room_result: Dictionary = _build_rooms(cells, types)
	if room_result.has("error"):
		return _fail(room_result["error"])
	var rooms: Dictionary = room_result["rooms"]
	
	# Canonical connection pairs become reciprocal flags; barricades remain per side.
	var connection_result: Dictionary = _apply_connections(properties, rooms)
	if connection_result.has("error"):
		return _fail(connection_result["error"])
	var barricade_result: Dictionary = _apply_barricades(properties, rooms)
	if barricade_result.has("error"):
		return _fail(barricade_result["error"])
	
	# All secret types default to zero; only accepted/reviewed Y values overwrite them.
	var maxima_result: Dictionary = _build_secret_maxima(review)
	if maxima_result.has("error"):
		return _fail(maxima_result["error"])
	var maxima: Dictionary = maxima_result["maxima"]
	
	# Serialize using the exact RoomInstanceData and GameSaveAdapter provider shapes.
	var saved_rooms: Dictionary = {}
	var current_counts: Dictionary = {}
	for kind in GameData.room_secret_types.get_all_kinds():
		current_counts[kind] = 0
	for coords in rooms:
		var room: RoomInstanceData = rooms[coords] as RoomInstanceData
		saved_rooms[coords] = room.capture_save_data()
		var secret_kind: RoomSecretType.Kind = room.get_secret_type_kind()
		if secret_kind != RoomSecretType.Kind.NONE:
			current_counts[secret_kind] = int(current_counts[secret_kind]) + 1
	
	var settings_data: Dictionary = {
		"map_secrets_count_max": maxima,
		"map_grid_size": cells.grid_size,
		"map_grid_room_size": GameSettings.map_grid_room_size,
	}
	var state_data: Dictionary = {
		GameState.map_state.get_save_key(): {"room_instances": saved_rooms},
		"map_secrets_count_current": current_counts,
		"map_solver_state": GameState.MapSolverState.NONE,
		"map_solver_secret_kind": RoomSecretType.Kind.NONE,
		"map_solver_result": null,
	}
	var replacement_data: Dictionary = {
		GameSettings.get_save_key(): settings_data,
		GameState.get_save_key(): state_data,
	}
	
	# The counts describe omissions without treating unknown or offscreen cells as empty.
	var occupancy_counts: Dictionary = cells.get_occupancy_counts()
	var visibility_counts: Dictionary = cells.get_visibility_counts()
	var summary: Dictionary = {
		"map_size": cells.grid_size,
		"rooms": rooms.size(),
		"special_rooms": int(room_result["special_rooms"]),
		"secret_rooms": int(room_result["secret_rooms"]),
		"ordinary_rooms": rooms.size() - int(room_result["special_rooms"]) - int(room_result["secret_rooms"]),
		"uncertain_room_types": int(room_result["uncertain_room_types"]),
		"connections": int(connection_result["confirmed"]),
		"uncertain_connections_omitted": int(connection_result["uncertain"]),
		"barricades": int(barricade_result["confirmed"]),
		"uncertain_barricades_omitted": int(barricade_result["uncertain"]),
		"uncertain_cells_omitted": int(occupancy_counts["uncertain"]),
		"unseen_cells_omitted": int(visibility_counts["not_visible"]),
		"hud_maxima_applied": int(maxima_result["applied"]),
		"hud_complete_rows_excluded": int(maxima_result["complete_rows_excluded"]),
		"hud_known_zeros": int(maxima_result["known_zeros"]),
		"hud_unresolved": review.get_unresolved_count(),
		"hud_edited": review.get_edited_count(),
		"hud_review_saved": review.has_saved_review(),
		"secret_types_defaulted_to_zero": maxima.size() - int(maxima_result["applied"]),
	}
	# Reject structural errors and discrepancies before publishing this replacement.
	# Validation reads catalogs and detached data but never restores a live provider.
	var validator := ScreenshotImportStateValidator.new()
	if not validator.validate(
		replacement_data, summary, cells.grid_size, cells, properties, types, review
	):
		return _fail("Screenshot replacement validation failed: %s" % validator.last_error)
	summary["validation"] = validator.last_report.duplicate(true)
	var proposal: ScreenshotImportStateProposal = ScreenshotImportStateProposal.create_for_attempt(
		id, attempt, bounds, review, replacement_data, summary
	)
	if proposal == null:
		return _fail("The screenshot attempt changed while the replacement was prepared.")
	return proposal

#endregion


#region Input Validation

## Rejects incomplete, cancelled or mixed-attempt recognition results.
## [param id] and [param attempt] identify the owning screenshot attempt.
## [param bounds] is the accepted logical map geometry.
## [param cells] is its complete occupancy/visibility grid.
## [param properties] is its completed directional-result grid.
## [param types] is its completed occupied-room type grid.
## [param counters] is its completed original HUD result set.
## [param review] is its attached HUD correction overlay.
## [param source_image] must match the HUD result set's original source.
## Returns an empty string only when all required result layers are complete.
func _validate_sources(
	id: int, attempt: int, bounds: ScreenshotEffectiveBounds, cells: ScreenshotCellGrid,
	properties: ScreenshotRoomPropertyGrid, types: ScreenshotRoomTypeGrid,
	counters: ScreenshotHudCounterSet, review: ScreenshotHudCountReview, source_image: Image
) -> String:
	if bounds == null or cells == null or properties == null or types == null \
			or counters == null or review == null:
		return "The screenshot lacks one or more completed analysis layers."
	if bounds.session_id != id or bounds.attempt_id != attempt \
			or bounds.grid_size.x <= 0 or bounds.grid_size.x != bounds.grid_size.y \
			or not cells.matches_bounds(bounds):
		return "The accepted map size and cell coordinates are inconsistent."
	if not properties.matches_cell_grid(cells) or not properties.is_complete() \
			or not types.matches_room_properties(properties):
		return "The room properties and room types do not match the completed cell grid."
	if not counters.matches_attempt(id, attempt, source_image) \
			or not counters.is_complete() \
			or not review.matches_attempt(id, attempt, counters):
		return "HUD counter review belongs to an incomplete or different screenshot attempt."
	if GameData.room_corridor_types == null or GameData.room_secret_types == null \
			or GameData.room_special_types == null or GameState.map_state == null:
		return "Required map catalogs or the state provider are unavailable."
	if GameData.room_corridor_types.get_default_type() == null:
		return "The default corridor type could not be resolved."
	return ""

#endregion


#region Room Materialization

## Creates private RoomInstanceData objects for confirmed rooms and their certain types.
## [param cells] contains the complete logical screenshot grid.
## [param types] contains final visual classification of its occupied rooms.
## Returns room resources plus counts, or an error dictionary.
func _build_rooms(cells: ScreenshotCellGrid, types: ScreenshotRoomTypeGrid) -> Dictionary:
	var rooms: Dictionary = {}
	var special_count: int = 0
	var secret_count: int = 0
	var uncertain_type_count: int = 0
	var permitted_special: Array = GameData.room_special_types.get_all_kinds()
	var permitted_secret: Array = GameData.room_secret_types.get_all_kinds()
	for cell in cells.get_cells():
		if cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
			continue
		if rooms.has(cell.map_cell):
			return {"error": "Duplicate occupied cell at %s." % cell.map_cell}
		var observed: ScreenshotRoomTypeResult = types.get_result(cell.map_cell)
		if observed == null or observed.state == ScreenshotRoomTypeResult.State.NOT_ANALYZED:
			return {"error": "Room at %s has no completed type decision." % cell.map_cell}
		var room := RoomInstanceData.new()
		if room.corridor_type == null:
			return {"error": "The default corridor type is missing at %s." % cell.map_cell}
		match observed.state:
			ScreenshotRoomTypeResult.State.SPECIAL:
				if not permitted_special.has(observed.special_kind):
					return {"error": "Unknown special-room kind at %s." % cell.map_cell}
				room.set_special_type(observed.special_kind)
				if room.get_special_type_kind() != observed.special_kind:
					return {"error": "Special-room resource failed to resolve at %s." % cell.map_cell}
				special_count += 1
			ScreenshotRoomTypeResult.State.SECRET:
				if not permitted_secret.has(observed.secret_kind):
					return {"error": "Unknown secret-room kind at %s." % cell.map_cell}
				room.set_secret_type(observed.secret_kind)
				if room.get_secret_type_kind() != observed.secret_kind:
					return {"error": "Secret-room resource failed to resolve at %s." % cell.map_cell}
				secret_count += 1
			ScreenshotRoomTypeResult.State.UNCERTAIN:
				uncertain_type_count += 1
			ScreenshotRoomTypeResult.State.NONE:
				pass
			_:
				return {"error": "Unsupported room classification at %s." % cell.map_cell}
		rooms[cell.map_cell] = room
	return {
		"rooms": rooms,
		"special_rooms": special_count,
		"secret_rooms": secret_count,
		"uncertain_room_types": uncertain_type_count,
	}


## Applies only PRESENT canonical room-room connections, on both endpoints.
## [param properties] holds completed shared connection observations.
## [param rooms] is the detached room dictionary indexed by map-local coordinates.
## Returns confirmed/uncertain counts or an error dictionary.
func _apply_connections(properties: ScreenshotRoomPropertyGrid, rooms: Dictionary) -> Dictionary:
	var confirmed: int = 0
	var uncertain: int = 0
	for edge in properties.get_connections():
		if edge.kind != ScreenshotRoomPropertyResult.Kind.CONNECTION:
			return {"error": "A connection observation has the wrong kind."}
		if edge.state == ScreenshotRoomPropertyResult.State.UNCERTAIN:
			uncertain += 1
			continue
		if edge.state == ScreenshotRoomPropertyResult.State.ABSENT:
			continue
		if edge.state != ScreenshotRoomPropertyResult.State.PRESENT:
			return {"error": "An uncompleted connection observation was encountered."}
		var direction: int = edge.direction_from_a
		var opposite: int = ScreenshotRoomPropertyGrid.opposite_direction(direction)
		var first_flag: int = _connection_flag(direction)
		var second_flag: int = _connection_flag(opposite)
		if first_flag == 0 or second_flag == 0 \
				or edge.cell_b != edge.cell_a + ScreenshotRoomPropertyGrid.direction_offset(direction) \
				or not rooms.has(edge.cell_a) or not rooms.has(edge.cell_b):
			return {"error": "Invalid connection geometry between %s and %s." % [edge.cell_a, edge.cell_b]}
		var first: RoomInstanceData = rooms[edge.cell_a] as RoomInstanceData
		var second: RoomInstanceData = rooms[edge.cell_b] as RoomInstanceData
		if first.has_secret_type() or second.has_secret_type():
			return {"error": "A secret room has a confirmed connection at %s." % edge.cell_a}
		first.connection_directions_mask |= first_flag
		second.connection_directions_mask |= second_flag
		confirmed += 1
	return {"confirmed": confirmed, "uncertain": uncertain}


## Applies only confirmed barricades to their owning occupied room side.
## [param properties] holds completed directional barricade observations.
## [param rooms] is the detached room dictionary indexed by map-local coordinates.
## Returns confirmed/uncertain counts or an error dictionary.
func _apply_barricades(properties: ScreenshotRoomPropertyGrid, rooms: Dictionary) -> Dictionary:
	var confirmed: int = 0
	var uncertain: int = 0
	for edge in properties.get_barricades():
		if edge.kind != ScreenshotRoomPropertyResult.Kind.BARRICADE:
			return {"error": "A barricade observation has the wrong kind."}
		if edge.state == ScreenshotRoomPropertyResult.State.UNCERTAIN:
			uncertain += 1
			continue
		if edge.state == ScreenshotRoomPropertyResult.State.ABSENT:
			continue
		if edge.state != ScreenshotRoomPropertyResult.State.PRESENT:
			return {"error": "An uncompleted barricade observation was encountered."}
		var flag: int = _barricade_flag(edge.direction_from_a)
		if flag == 0 or not rooms.has(edge.cell_a):
			return {"error": "Invalid barricade location at %s." % edge.cell_a}
		var room: RoomInstanceData = rooms[edge.cell_a] as RoomInstanceData
		if room.has_secret_type():
			return {"error": "A secret room has a confirmed barricade at %s." % edge.cell_a}
		room.barricade_directions_mask |= flag
		confirmed += 1
	return {"confirmed": confirmed, "uncertain": uncertain}

#endregion


#region Settings Materialization

## Initializes all catalog secret types to zero and overlays reviewed HUD Y values.
## [param review] is the accepted, attempt-owned HUD correction layer.
## Returns maxima and diagnostic counts, or an error dictionary.
func _build_secret_maxima(review: ScreenshotHudCountReview) -> Dictionary:
	var maxima: Dictionary = {}
	var permitted: Array = GameData.room_secret_types.get_all_kinds()
	for kind in permitted:
		maxima[kind] = 0
	var proposed: Dictionary = review.get_proposed_maxima()
	var complete_rows: int = 0
	for row in review.get_rows():
		if int(row["kind"]) != RoomSecretType.Kind.NONE and int(row["maximum"]) >= 0:
			complete_rows += 1
	var known_zeros: int = 0
	for kind in proposed:
		var maximum: int = int(proposed[kind])
		if not permitted.has(kind) or maximum < 0 \
				or maximum > ScreenshotHudCountReview.MAX_MANUAL_COUNT:
			return {"error": "A reviewed HUD maximum is invalid for secret kind %s." % kind}
		maxima[kind] = maximum
		if maximum == 0:
			known_zeros += 1
	return {
		"maxima": maxima,
		"applied": proposed.size(),
		"known_zeros": known_zeros,
		"complete_rows_excluded": maxi(0, complete_rows - proposed.size()),
	}

#endregion


#region Flag Mapping

## Converts an importer direction to the corresponding persistent room connection flag.
## [param direction] is a ScreenshotRoomPropertyGrid.Direction value.
func _connection_flag(direction: int) -> int:
	match direction:
		ScreenshotRoomPropertyGrid.Direction.UP:
			return RoomInstanceData.ConnectionDirectionFlags.UP
		ScreenshotRoomPropertyGrid.Direction.DOWN:
			return RoomInstanceData.ConnectionDirectionFlags.DOWN
		ScreenshotRoomPropertyGrid.Direction.LEFT:
			return RoomInstanceData.ConnectionDirectionFlags.LEFT
		ScreenshotRoomPropertyGrid.Direction.RIGHT:
			return RoomInstanceData.ConnectionDirectionFlags.RIGHT
		ScreenshotRoomPropertyGrid.Direction.UPPER_LEFT:
			return RoomInstanceData.ConnectionDirectionFlags.UPPER_LEFT
		ScreenshotRoomPropertyGrid.Direction.UPPER_RIGHT:
			return RoomInstanceData.ConnectionDirectionFlags.UPPER_RIGHT
		ScreenshotRoomPropertyGrid.Direction.DOWN_LEFT:
			return RoomInstanceData.ConnectionDirectionFlags.DOWN_LEFT
		ScreenshotRoomPropertyGrid.Direction.DOWN_RIGHT:
			return RoomInstanceData.ConnectionDirectionFlags.DOWN_RIGHT
		_:
			return 0


## Converts an importer cardinal direction to a persistent barricade-side flag.
## [param direction] is a ScreenshotRoomPropertyGrid.Direction value.
func _barricade_flag(direction: int) -> int:
	match direction:
		ScreenshotRoomPropertyGrid.Direction.UP:
			return RoomInstanceData.BarricadeDirectionFlags.UP
		ScreenshotRoomPropertyGrid.Direction.DOWN:
			return RoomInstanceData.BarricadeDirectionFlags.DOWN
		ScreenshotRoomPropertyGrid.Direction.LEFT:
			return RoomInstanceData.BarricadeDirectionFlags.LEFT
		ScreenshotRoomPropertyGrid.Direction.RIGHT:
			return RoomInstanceData.BarricadeDirectionFlags.RIGHT
		_:
			return 0

#endregion


#region Failure Reporting

## Retains the first reason why a detached candidate could not be created.
## [param message] describes an invalid or stale source without altering any live state.
func _fail(message: String) -> ScreenshotImportStateProposal:
	last_error = message
	return null

#endregion
