class_name ScreenshotRoomTypeGrid
extends RefCounted


signal result_changed(result: ScreenshotRoomTypeResult)


## Secret room types cannot coexist with confirmed connections or barricades.
## Values are bit flags, allowing both restrictions to be reported together.
enum SecretRestriction {
	NONE = 0,
	CONNECTION = 1,
	BARRICADE = 2,
	CONNECTION_AND_BARRICADE = 3,
}


# These observations belong to the same completed source and directional snapshot.
# The type grid references those results; it never duplicates their room properties.
var session_id: int = -1
var attempt_id: int = -1
var grid_size: Vector2i = Vector2i.ZERO
var _room_properties: ScreenshotRoomPropertyGrid = null

# Only confirmed occupied rooms receive visual-classification result objects.
var _results: Dictionary = {}
var _result_list: Array[ScreenshotRoomTypeResult] = []


#region Construction

## Creates unclassified type results after all directional properties are final.
## [param properties] is the completed attempt-scoped directional result grid.
static func create_for_room_properties(properties: ScreenshotRoomPropertyGrid) -> ScreenshotRoomTypeGrid:
	if properties == null or not properties.is_complete():
		return null
	var cells: ScreenshotCellGrid = properties.get_cell_grid()
	if cells == null or not properties.matches_cell_grid(cells):
		return null
	
	# Preserve source ownership and create one record for each occupied room.
	var result := ScreenshotRoomTypeGrid.new()
	result._room_properties = properties
	result.session_id = properties.session_id
	result.attempt_id = properties.attempt_id
	result.grid_size = properties.grid_size
	for cell in cells.get_cells():
		if cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
			continue
		var room_type := ScreenshotRoomTypeResult.new()
		room_type.map_cell = cell.map_cell
		result._results[cell.map_cell] = room_type
		result._result_list.append(room_type)
	return result


## Rejects a directional grid from another attempt, even if its dimensions match.
## [param properties] is the expected source of the type grid's restrictions.
func matches_room_properties(properties: ScreenshotRoomPropertyGrid) -> bool:
	return properties != null and properties == _room_properties and properties.is_complete() \
		and session_id == properties.session_id and attempt_id == properties.attempt_id \
		and grid_size == properties.grid_size \
		and properties.matches_cell_grid(properties.get_cell_grid())

#endregion


#region Queries

## Returns the result for a confirmed room, or null for any other cell.
## [param map_cell] is a zero-based coordinate within the accepted map square.
func get_result(map_cell: Vector2i) -> ScreenshotRoomTypeResult:
	return _results.get(map_cell) as ScreenshotRoomTypeResult


## Returns room classifications in stable row-major order.
func get_results() -> Array[ScreenshotRoomTypeResult]:
	return _result_list.duplicate()


## Reports which confirmed structural properties rule out secret room types.
## [param map_cell] is a confirmed room coordinate; non-rooms return -1.
## UNCERTAIN results never contribute to a restriction.
func get_secret_restriction(map_cell: Vector2i) -> int:
	if get_result(map_cell) == null or not matches_room_properties(_room_properties):
		return -1
	
	# A connection belongs to both rooms, including diagonal neighbor pairs.
	var restriction: int = SecretRestriction.NONE
	for direction in ScreenshotRoomPropertyGrid.Direction.values():
		var connection: ScreenshotRoomPropertyResult = _room_properties.get_connection(map_cell, direction)
		if connection != null and connection.state == ScreenshotRoomPropertyResult.State.PRESENT:
			restriction |= SecretRestriction.CONNECTION
			break
	
	# Barricades are independent cardinal observations belonging to one room.
	for direction in ScreenshotRoomPropertyGrid.CARDINAL_DIRECTIONS:
		var barricade: ScreenshotRoomPropertyResult = _room_properties.get_barricade(map_cell, direction)
		if barricade != null and barricade.state == ScreenshotRoomPropertyResult.State.PRESENT:
			restriction |= SecretRestriction.BARRICADE
			break
	return restriction


## Permits secret matching only when no confirmed structure excludes it.
## [param map_cell] is a confirmed occupied room coordinate.
func can_match_secret(map_cell: Vector2i) -> bool:
	return get_secret_restriction(map_cell) == SecretRestriction.NONE

#endregion


#region Updates

## Accepts only validated type decisions for this attempt's occupied rooms.
## [param map_cell] identifies the room that produced the visual evidence.
## [param state] is the candidate classification state.
## [param special_kind] identifies a special type, or NONE if not applicable.
## [param secret_kind] identifies a secret type, or NONE if not applicable.
## [param confidence] is a heuristic score, not a probability.
## [param evidence] is the detached diagnostic evidence for this decision.
func set_type_result(
	map_cell: Vector2i, state: ScreenshotRoomTypeResult.State,
	special_kind: RoomSpecialType.Kind, secret_kind: RoomSecretType.Kind,
	confidence: float, evidence: Dictionary = {}
) -> bool:
	# Guard against stale ownership and secret identities barred by confirmed structure.
	if not matches_room_properties(_room_properties):
		return false
	var result: ScreenshotRoomTypeResult = get_result(map_cell)
	if result == null:
		return false
	if state == ScreenshotRoomTypeResult.State.SECRET and not can_match_secret(map_cell):
		return false
	
	# Publish only fully validated classifications; never update map state here.
	if not result.set_result(state, special_kind, secret_kind, confidence, evidence):
		return false
	result_changed.emit(result)
	return true

#endregion
