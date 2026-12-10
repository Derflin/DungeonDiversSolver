class_name ScreenshotImportStateValidator
extends RefCounted


# Checks a detached import candidate against the actual save-provider contract.
# Never calls a live restore method or changes authoritative map/settings state.
const VALID_CONNECTION_MASK: int = (1 << 8) - 1
const VALID_BARRICADE_MASK: int = (1 << 4) - 1

var last_error: String = ""
var last_report: Dictionary = {}


#region Entry Point

## Validates the complete detached replacement before it becomes an import proposal.
## [param replacement_data] contains the game_settings and game_state provider dictionaries.
## [param summary] contains the builder's reported room, edge and HUD statistics.
## [param expected_grid_size] is the accepted complete map size from this screenshot.
## [param cells] is the completed attempt-owned occupancy grid.
## [param properties] is the completed attempt-owned directional grid.
## [param types] is the completed attempt-owned room-type grid.
## [param review] is the effective saved-or-original HUD review layer.
## Returns true only when the replacement and its summary are internally consistent.
func validate(
	replacement_data: Dictionary, summary: Dictionary, expected_grid_size: Vector2i,
	cells: ScreenshotCellGrid, properties: ScreenshotRoomPropertyGrid,
	types: ScreenshotRoomTypeGrid, review: ScreenshotHudCountReview
) -> bool:
	last_error = ""
	last_report = {}
	if GameData.room_corridor_types == null or GameData.room_special_types == null \
			or GameData.room_secret_types == null:
		return _fail("A required room-type catalog is unavailable.")
	if expected_grid_size.x <= 0 or expected_grid_size.y <= 0 \
			or expected_grid_size.x != expected_grid_size.y:
		return _fail("The accepted map size must be a positive square.")
	if replacement_data.size() != 2 or not replacement_data.has(GameSettings.get_save_key()) \
			or not replacement_data.has(GameState.get_save_key()):
		return _fail("The replacement must contain exactly the game_settings and game_state providers.")
	if typeof(replacement_data[GameSettings.get_save_key()]) != TYPE_DICTIONARY \
			or typeof(replacement_data[GameState.get_save_key()]) != TYPE_DICTIONARY:
		return _fail("An import provider has an invalid data type.")
	
	# Check the provider shapes and all catalog maxima before examining room resources.
	var settings: Dictionary = replacement_data[GameSettings.get_save_key()]
	var state: Dictionary = replacement_data[GameState.get_save_key()]
	var settings_error: String = _validate_settings(settings, expected_grid_size)
	if not settings_error.is_empty():
		return _fail(settings_error)
	var state_error: String = _validate_state_shape(state)
	if not state_error.is_empty():
		return _fail(state_error)
	var map_data: Dictionary = state[GameState.map_state.get_save_key()]
	var rooms: Dictionary = map_data["room_instances"]
	
	# Detached RoomInstanceData round-trips reproduce what the actual map loader reads.
	var analysis: Dictionary = _inspect_rooms(rooms, expected_grid_size)
	if analysis.has("error"):
		return _fail(str(analysis["error"]))
	var connection_result: Dictionary = _inspect_connections(rooms)
	if connection_result.has("error"):
		return _fail(str(connection_result["error"]))
	analysis["connections"] = int(connection_result["connections"])
	var current_error: String = _validate_current_counts(state["map_secrets_count_current"], analysis["current_counts"])
	if not current_error.is_empty():
		return _fail(current_error)
	var summary_error: String = _validate_summary(summary, analysis, settings["map_secrets_count_max"], expected_grid_size)
	if not summary_error.is_empty():
		return _fail(summary_error)
	var evidence_error: String = _validate_evidence(
		rooms, settings["map_secrets_count_max"], summary, cells, properties, types, review
	)
	if not evidence_error.is_empty():
		return _fail(evidence_error)
	
	# Report only validated facts; this is not a recognition-quality score.
	last_report = {
		"rooms_round_tripped": int(analysis["rooms"]),
		"special_rooms": int(analysis["special_rooms"]),
		"secret_rooms": int(analysis["secret_rooms"]),
		"reciprocal_connections": int(analysis["connections"]),
		"barricade_sides": int(analysis["barricades"]),
		"secret_kinds_checked": GameData.room_secret_types.get_all_kinds().size(),
		"derived_counts_match": true,
	}
	return true

#endregion


#region Provider Validation

## Checks the exact settings fields consumed by GameSettings.restore_save_data().
## [param settings] is the detached game_settings dictionary.
## [param expected_grid_size] is the accepted playable grid size.
## Returns an error message, or an empty string when the settings are valid.
func _validate_settings(settings: Dictionary, expected_grid_size: Vector2i) -> String:
	for field in ["map_secrets_count_max", "map_grid_size", "map_grid_room_size"]:
		if not settings.has(field):
			return "Missing game_settings field: %s." % field
	if typeof(settings["map_grid_size"]) != TYPE_VECTOR2I \
			or settings["map_grid_size"] != expected_grid_size:
		return "The replacement grid size differs from the accepted screenshot bounds."
	if typeof(settings["map_grid_room_size"]) != TYPE_VECTOR2I:
		return "The map room-size setting must be Vector2i."
	var room_size: Vector2i = settings["map_grid_room_size"]
	if room_size.x <= 0 or room_size.y <= 0:
		return "The map room-size setting must be positive."
	if typeof(settings["map_secrets_count_max"]) != TYPE_DICTIONARY:
		return "The imported secret maxima are not a dictionary."
	
	var maxima: Dictionary = settings["map_secrets_count_max"]
	var kinds: Array[RoomSecretType.Kind] = GameData.room_secret_types.get_all_kinds()
	if maxima.size() != kinds.size():
		return "Secret maxima must contain every catalog kind exactly once."
	for kind in kinds:
		if not maxima.has(kind) or typeof(maxima[kind]) != TYPE_INT:
			return "Secret maximum is missing or not an integer for kind %s." % kind
		if int(maxima[kind]) < 0 or int(maxima[kind]) > ScreenshotHudCountReview.MAX_MANUAL_COUNT:
			return "Secret maximum is outside the HUD review limits for kind %s." % kind
	return ""


## Checks the fields consumed by GameState and MapState restoration.
## [param state] is the detached game_state dictionary.
## Returns an error message, or an empty string when its provider shape is valid.
func _validate_state_shape(state: Dictionary) -> String:
	if GameState.map_state == null:
		return "The map state provider is unavailable."
	var map_key: StringName = GameState.map_state.get_save_key()
	for field in [map_key, "map_secrets_count_current", "map_solver_state", "map_solver_secret_kind", "map_solver_result"]:
		if not state.has(field):
			return "Missing game_state field: %s." % field
	if typeof(state[map_key]) != TYPE_DICTIONARY:
		return "The nested map_state is not a dictionary."
	var map_data: Dictionary = state[map_key]
	if not map_data.has("room_instances") or typeof(map_data["room_instances"]) != TYPE_DICTIONARY:
		return "MapState requires a room_instances dictionary."
	if typeof(state["map_secrets_count_current"]) != TYPE_DICTIONARY:
		return "The derived current secret counts are not a dictionary."
	if typeof(state["map_solver_state"]) != TYPE_INT \
			or state["map_solver_state"] != GameState.MapSolverState.NONE \
			or typeof(state["map_solver_secret_kind"]) != TYPE_INT \
			or state["map_solver_secret_kind"] != RoomSecretType.Kind.NONE \
			or state["map_solver_result"] != null:
		return "The imported map must start with the solver cleared."
	return ""


## Ensures saved current counts equal the counts derived from imported room types.
## [param current] is the game_state current-count dictionary.
## [param derived] is the independently recalculated count dictionary.
## Returns an error message, or an empty string when every catalog kind agrees.
func _validate_current_counts(current: Dictionary, derived: Dictionary) -> String:
	if current.size() != derived.size():
		return "Current secret counts have missing or unexpected kinds."
	for kind in derived:
		if not current.has(kind) or typeof(current[kind]) != TYPE_INT \
				or int(current[kind]) != int(derived[kind]):
			return "Current secret count disagrees with imported rooms for kind %s." % kind
	return ""

#endregion


#region Room and Connection Validation

## Checks every serialized room and performs a detached RoomInstanceData restore/capture.
## [param rooms] is the saved room_instances dictionary keyed by map coordinates.
## [param grid_size] is the accepted complete logical map size.
## Returns independently derived counts, or an error dictionary.
func _inspect_rooms(rooms: Dictionary, grid_size: Vector2i) -> Dictionary:
	var corridor_kinds: Array[RoomCorridorType.Kind] = GameData.room_corridor_types.get_all_kinds()
	var special_kinds: Array[RoomSpecialType.Kind] = GameData.room_special_types.get_all_kinds()
	var secret_kinds: Array[RoomSecretType.Kind] = GameData.room_secret_types.get_all_kinds()
	var derived_counts: Dictionary = {}
	for kind in secret_kinds:
		derived_counts[kind] = 0
	var special_total: int = 0
	var secret_total: int = 0
	var barricade_total: int = 0
	for coords in rooms:
		if typeof(coords) != TYPE_VECTOR2I:
			return {"error": "A saved room has a non-Vector2i coordinate key."}
		if coords.x < 0 or coords.y < 0 or coords.x >= grid_size.x or coords.y >= grid_size.y:
			return {"error": "Saved room at %s is outside the accepted map." % coords}
		if typeof(rooms[coords]) != TYPE_DICTIONARY:
			return {"error": "Saved room at %s is not a dictionary." % coords}
		var room_data: Dictionary = rooms[coords]
		for field in ["instance_seed_value", "connection_directions_mask", "barricade_directions_mask", "corridor_type_kind", "special_type_kind", "secret_type_kind"]:
			if not room_data.has(field) or typeof(room_data[field]) != TYPE_INT:
				return {"error": "Saved room at %s has a missing/noninteger %s." % [coords, field]}
		var corridor_kind: int = int(room_data["corridor_type_kind"])
		var special_kind: int = int(room_data["special_type_kind"])
		var secret_kind: int = int(room_data["secret_type_kind"])
		var connection_mask: int = int(room_data["connection_directions_mask"])
		var barricade_mask: int = int(room_data["barricade_directions_mask"])
		if not corridor_kinds.has(corridor_kind):
			return {"error": "Room at %s has an unknown corridor kind %d." % [coords, corridor_kind]}
		if special_kind != RoomSpecialType.Kind.NONE and not special_kinds.has(special_kind):
			return {"error": "Room at %s has an unknown special kind %d." % [coords, special_kind]}
		if secret_kind != RoomSecretType.Kind.NONE and not secret_kinds.has(secret_kind):
			return {"error": "Room at %s has an unknown secret kind %d." % [coords, secret_kind]}
		if special_kind != RoomSpecialType.Kind.NONE and secret_kind != RoomSecretType.Kind.NONE:
			return {"error": "Room at %s has conflicting special and secret types." % coords}
		if (connection_mask & ~VALID_CONNECTION_MASK) != 0 \
				or (barricade_mask & ~VALID_BARRICADE_MASK) != 0:
			return {"error": "Room at %s contains unsupported direction flags." % coords}
		if secret_kind != RoomSecretType.Kind.NONE and (connection_mask != 0 or barricade_mask != 0):
			return {"error": "Secret room at %s has forbidden connections/barricades." % coords}
		
		# Restore into an unregistered resource: never call MapState.restore_save_data().
		var detached_room := RoomInstanceData.new(true)
		detached_room.restore_save_data(room_data)
		if detached_room.capture_save_data() != room_data:
			return {"error": "Room at %s does not round-trip through RoomInstanceData." % coords}
		if special_kind != RoomSpecialType.Kind.NONE:
			special_total += 1
		if secret_kind != RoomSecretType.Kind.NONE:
			secret_total += 1
			derived_counts[secret_kind] = int(derived_counts[secret_kind]) + 1
		for direction in [RoomInstanceData.BarricadeDirectionFlags.UP, RoomInstanceData.BarricadeDirectionFlags.DOWN, RoomInstanceData.BarricadeDirectionFlags.LEFT, RoomInstanceData.BarricadeDirectionFlags.RIGHT]:
			if (barricade_mask & direction) != 0:
				barricade_total += 1
	return {
		"rooms": rooms.size(),
		"special_rooms": special_total,
		"secret_rooms": secret_total,
		"ordinary_rooms": rooms.size() - special_total - secret_total,
		"barricades": barricade_total,
		"current_counts": derived_counts,
	}


## Verifies that every set connection references a room with an opposite-side flag.
## [param rooms] contains the already shape-validated saved room dictionaries.
## Returns the confirmed unique pair count, or an error dictionary.
func _inspect_connections(rooms: Dictionary) -> Dictionary:
	var pair_total: int = 0
	for coords in rooms:
		var room_data: Dictionary = rooms[coords]
		var directions_mask: int = int(room_data["connection_directions_mask"])
		for direction in RoomConnectionDirections.get_all_directions():
			if (directions_mask & direction) == 0:
				continue
			var target: Vector2i = coords + RoomConnectionDirections.get_offset(direction)
			if not rooms.has(target):
				return {"error": "Room at %s has a connection toward missing room %s." % [coords, target]}
			var other: Dictionary = rooms[target]
			var reverse: int = RoomConnectionDirections.get_opposite(direction)
			if reverse == RoomInstanceData.ConnectionDirectionFlags.NONE \
					or (int(other["connection_directions_mask"]) & reverse) == 0:
				return {"error": "Room connection %s -> %s is not reciprocal." % [coords, target]}
			if coords.y < target.y or (coords.y == target.y and coords.x < target.x):
				pair_total += 1
	return {"connections": pair_total}

#endregion


#region Evidence-to-Map Validation

## Confirms that the serialized replacement contains precisely the accepted observations.
## [param rooms] is the detached room_instances payload, not the live MapState.
## [param maxima] holds all catalog types and their proposed maximum values.
## [param summary] contains the builder's omission and HUD review statistics.
## [param cells] owns zero-based occupancy decisions for this screenshot attempt.
## [param properties] owns confirmed/absent/uncertain directional observations.
## [param types] owns recognized special and secret classifications.
## [param review] contains effective user-reviewed HUD kinds and maxima.
## Returns an error message, or an empty string when the proposal matches the evidence.
func _validate_evidence(
	rooms: Dictionary, maxima: Dictionary, summary: Dictionary, cells: ScreenshotCellGrid,
	properties: ScreenshotRoomPropertyGrid, types: ScreenshotRoomTypeGrid,
	review: ScreenshotHudCountReview
) -> String:
	if cells == null or not cells.is_complete() or properties == null \
			or not properties.matches_cell_grid(cells) or types == null \
			or not types.matches_room_properties(properties) or review == null:
		return "The original screenshot evidence is missing or no longer consistent."
	var occupancy: Dictionary = cells.get_occupancy_counts()
	var visibility: Dictionary = cells.get_visibility_counts()
	if rooms.size() != int(occupancy["room"]):
		return "The imported room count differs from the confirmed occupied cells."
	if int(summary["uncertain_cells_omitted"]) != int(occupancy["uncertain"]) \
			or int(summary["unseen_cells_omitted"]) != int(visibility["not_visible"]):
		return "The summary does not match the omitted uncertain/offscreen observations."
	var uncertain_types: int = 0
	for cell in cells.get_cells():
		var is_confirmed_room: bool = cell.occupancy == ScreenshotCellObservation.Occupancy.ROOM
		if rooms.has(cell.map_cell) != is_confirmed_room:
			return "Imported occupancy does not match the screenshot at %s." % cell.map_cell
		if not is_confirmed_room:
			continue
		var observed: ScreenshotRoomTypeResult = types.get_result(cell.map_cell)
		if observed == null:
			return "The screenshot has no room classification at %s." % cell.map_cell
		var expected_special: int = RoomSpecialType.Kind.NONE
		var expected_secret: int = RoomSecretType.Kind.NONE
		match observed.state:
			ScreenshotRoomTypeResult.State.SPECIAL:
				expected_special = observed.special_kind
			ScreenshotRoomTypeResult.State.SECRET:
				expected_secret = observed.secret_kind
			ScreenshotRoomTypeResult.State.UNCERTAIN:
				uncertain_types += 1
			ScreenshotRoomTypeResult.State.NONE:
				pass
			_:
				return "The source room at %s was not fully classified." % cell.map_cell
		var saved: Dictionary = rooms[cell.map_cell]
		if int(saved["special_type_kind"]) != expected_special \
				or int(saved["secret_type_kind"]) != expected_secret:
			return "Imported room type disagrees with screenshot at %s." % cell.map_cell
	if uncertain_types != int(summary["uncertain_room_types"]):
		return "The uncertain room-type count does not match the source."
	
	# Every directional observation must map to exactly its certain saved flags.
	var uncertain_connections: int = 0
	for edge in properties.get_connections():
		var direction: int = _import_connection_flag(edge.direction_from_a)
		var reverse: int = RoomConnectionDirections.get_opposite(direction)
		if direction == 0 or reverse == 0 or not rooms.has(edge.cell_a) or not rooms.has(edge.cell_b):
			return "The screenshot contains invalid connection geometry."
		var first: Dictionary = rooms[edge.cell_a]
		var second: Dictionary = rooms[edge.cell_b]
		var expected_connection: bool = edge.state == ScreenshotRoomPropertyResult.State.PRESENT
		if edge.state == ScreenshotRoomPropertyResult.State.UNCERTAIN:
			uncertain_connections += 1
		elif edge.state != ScreenshotRoomPropertyResult.State.PRESENT \
				and edge.state != ScreenshotRoomPropertyResult.State.ABSENT:
			return "The screenshot contains an uncompleted connection observation."
		if ((int(first["connection_directions_mask"]) & direction) != 0) != expected_connection \
				or ((int(second["connection_directions_mask"]) & reverse) != 0) != expected_connection:
			return "Imported connection disagrees with the screenshot at %s." % edge.cell_a
	if uncertain_connections != int(summary["uncertain_connections_omitted"]):
		return "The omitted uncertain connection count does not match the source."
	var uncertain_barricades: int = 0
	for edge in properties.get_barricades():
		var flag: int = _import_barricade_flag(edge.direction_from_a)
		if flag == 0 or not rooms.has(edge.cell_a):
			return "The screenshot contains an invalid barricade location."
		var saved_room: Dictionary = rooms[edge.cell_a]
		var expected_barricade: bool = edge.state == ScreenshotRoomPropertyResult.State.PRESENT
		if edge.state == ScreenshotRoomPropertyResult.State.UNCERTAIN:
			uncertain_barricades += 1
		elif edge.state != ScreenshotRoomPropertyResult.State.PRESENT \
				and edge.state != ScreenshotRoomPropertyResult.State.ABSENT:
			return "The screenshot contains an uncompleted barricade observation."
		if ((int(saved_room["barricade_directions_mask"]) & flag) != 0) != expected_barricade:
			return "Imported barricade disagrees with the screenshot at %s." % edge.cell_a
	if uncertain_barricades != int(summary["uncertain_barricades_omitted"]):
		return "The omitted uncertain barricade count does not match the source."
	
	# Compare reviewed Y maxima; missing kinds must remain deliberate zero defaults.
	var proposals: Dictionary = review.get_proposed_maxima()
	var known_zeros: int = 0
	for kind in maxima:
		if int(maxima[kind]) != int(proposals.get(kind, 0)):
			return "The saved maximum for kind %s differs from reviewed HUD Y." % kind
	for kind in proposals:
		if int(proposals[kind]) == 0:
			known_zeros += 1
	if int(summary["hud_maxima_applied"]) != proposals.size() \
			or int(summary["hud_known_zeros"]) != known_zeros \
			or int(summary["hud_unresolved"]) != review.get_unresolved_count() \
			or int(summary["hud_edited"]) != review.get_edited_count() \
			or bool(summary["hud_review_saved"]) != review.has_saved_review():
		return "The HUD proposal summary no longer matches the current review."
	var complete_rows: int = 0
	for row in review.get_rows():
		if int(row["kind"]) != RoomSecretType.Kind.NONE and int(row["maximum"]) >= 0:
			complete_rows += 1
	if int(summary["hud_complete_rows_excluded"]) != maxi(0, complete_rows - proposals.size()):
		return "The HUD completeness summary differs from the current review."
	return ""


## Converts one screenshot connection direction into its persistent room flag.
## [param direction] is a ScreenshotRoomPropertyGrid.Direction value.
## Returns zero for unsupported directions.
func _import_connection_flag(direction: int) -> int:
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
	return 0


## Converts one screenshot barricade side into its persistent cardinal flag.
## [param direction] is a ScreenshotRoomPropertyGrid.Direction value.
## Returns zero for unsupported directions.
func _import_barricade_flag(direction: int) -> int:
	match direction:
		ScreenshotRoomPropertyGrid.Direction.UP:
			return RoomInstanceData.BarricadeDirectionFlags.UP
		ScreenshotRoomPropertyGrid.Direction.DOWN:
			return RoomInstanceData.BarricadeDirectionFlags.DOWN
		ScreenshotRoomPropertyGrid.Direction.LEFT:
			return RoomInstanceData.BarricadeDirectionFlags.LEFT
		ScreenshotRoomPropertyGrid.Direction.RIGHT:
			return RoomInstanceData.BarricadeDirectionFlags.RIGHT
	return 0

#endregion


#region Summary Validation

## Compares user-facing proposal statistics to the independently inspected provider data.
## [param summary] is the builder's candidate summary.
## [param analysis] is the room and connection analysis just produced.
## [param maxima] holds zero-initialized and reviewed maximum secret counts.
## [param expected_grid_size] is the accepted logical map size.
## Returns an error message, or an empty string when the summary is consistent.
func _validate_summary(summary: Dictionary, analysis: Dictionary, maxima: Dictionary, expected_grid_size: Vector2i) -> String:
	if not summary.has("map_size") or typeof(summary["map_size"]) != TYPE_VECTOR2I \
			or summary["map_size"] != expected_grid_size:
		return "The proposal summary has no valid map size."
	for field in ["rooms", "special_rooms", "secret_rooms", "ordinary_rooms", "connections", "barricades"]:
		if not summary.has(field) or typeof(summary[field]) != TYPE_INT \
				or int(summary[field]) != int(analysis[field]):
			return "Proposal summary does not match serialized data for %s." % field
	for field in ["uncertain_room_types", "uncertain_connections_omitted", "uncertain_barricades_omitted", "uncertain_cells_omitted", "unseen_cells_omitted", "hud_maxima_applied", "hud_complete_rows_excluded", "hud_known_zeros", "hud_unresolved", "hud_edited", "secret_types_defaulted_to_zero"]:
		if not summary.has(field) or typeof(summary[field]) != TYPE_INT or int(summary[field]) < 0:
			return "Proposal summary has an invalid nonnegative metric: %s." % field
	if not summary.has("hud_review_saved") or typeof(summary["hud_review_saved"]) != TYPE_BOOL:
		return "Proposal summary has an invalid HUD review flag."
	if int(summary["uncertain_room_types"]) > int(summary["ordinary_rooms"]):
		return "More uncertain room types were reported than imported ordinary rooms."
	if int(summary["hud_maxima_applied"]) + int(summary["secret_types_defaulted_to_zero"]) != maxima.size():
		return "HUD applied/defaulted maximum counts do not cover the catalog."
	if int(summary["hud_known_zeros"]) > int(summary["hud_maxima_applied"]):
		return "The number of recognized zero maxima exceeds all applied maxima."
	return ""

#endregion


#region Failure

## Records the first validation failure and clears any previous success report.
## [param message] describes the exact rejected candidate property.
## Returns false so callers can reject the candidate without any live changes.
func _fail(message: String) -> bool:
	last_error = message
	last_report = {}
	return false

#endregion
