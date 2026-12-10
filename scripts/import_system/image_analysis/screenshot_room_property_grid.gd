class_name ScreenshotRoomPropertyGrid
extends RefCounted


signal result_changed(result: ScreenshotRoomPropertyResult)


## Direction order mirrors the existing RoomInstanceData connection flag names.
## These are logical neighbors, never evidence that a connection exists.
enum Direction {
	UP,
	DOWN,
	LEFT,
	RIGHT,
	UPPER_LEFT,
	UPPER_RIGHT,
	DOWN_LEFT,
	DOWN_RIGHT,
}


const CARDINAL_DIRECTIONS := [Direction.UP, Direction.DOWN, Direction.LEFT, Direction.RIGHT]
const FORWARD_DIRECTIONS := [Direction.RIGHT, Direction.DOWN, Direction.DOWN_RIGHT, Direction.DOWN_LEFT]


# The source grid owns visibility and occupancy. This result set only adds
# attempt-scoped, nonpersistent room-property observations.
var session_id: int = -1
var attempt_id: int = -1
var grid_size: Vector2i = Vector2i.ZERO
var _cell_grid: ScreenshotCellGrid = null

# Every neighbor pair has precisely one result, irrespective of query direction.
var _connections: Dictionary = {}
var _connection_list: Array[ScreenshotRoomPropertyResult] = []
# Each cardinal barricade belongs to a single occupied cell and direction.
var _barricades: Dictionary = {}


#region Construction

## Creates unmeasured observations only for cells classified as occupied rooms.
static func create_for_occupancy(grid: ScreenshotCellGrid) -> ScreenshotRoomPropertyGrid:
	if grid == null or not grid.is_complete():
		return null
	var result := ScreenshotRoomPropertyGrid.new()
	result._cell_grid = grid
	result.session_id = grid.session_id
	result.attempt_id = grid.attempt_id
	result.grid_size = grid.grid_size

	for cell in grid.get_cells():
		if cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
			continue
		for direction in CARDINAL_DIRECTIONS:
			var barricade := ScreenshotRoomPropertyResult.new()
			barricade.kind = ScreenshotRoomPropertyResult.Kind.BARRICADE
			barricade.cell_a = cell.map_cell
			barricade.direction_from_a = direction
			result._barricades[_barricade_key(cell.map_cell, direction)] = barricade

		# Forward directions create cardinal and diagonal pairs exactly once.
		for direction in FORWARD_DIRECTIONS:
			var neighbor_coords: Vector2i = cell.map_cell + direction_offset(direction)
			var neighbor: ScreenshotCellObservation = grid.get_cell(neighbor_coords)
			if neighbor == null or neighbor.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
				continue
			var connection := ScreenshotRoomPropertyResult.new()
			connection.kind = ScreenshotRoomPropertyResult.Kind.CONNECTION
			connection.cell_a = cell.map_cell
			connection.cell_b = neighbor_coords
			connection.direction_from_a = direction
			result._connections[_connection_key(cell.map_cell, neighbor_coords)] = connection
			result._connection_list.append(connection)
	return result


## Rejects a stale grid even when its dimensions match the current screenshot.
func matches_cell_grid(grid: ScreenshotCellGrid) -> bool:
	return grid != null and grid == _cell_grid and grid.is_complete() \
		and session_id == grid.session_id and attempt_id == grid.attempt_id \
		and grid_size == grid.grid_size

#endregion


#region Direction Queries

## Returns the map-local offset of a connection direction.
static func direction_offset(direction: int) -> Vector2i:
	match direction:
		Direction.UP:
			return Vector2i.UP
		Direction.DOWN:
			return Vector2i.DOWN
		Direction.LEFT:
			return Vector2i.LEFT
		Direction.RIGHT:
			return Vector2i.RIGHT
		Direction.UPPER_LEFT:
			return Vector2i(-1, -1)
		Direction.UPPER_RIGHT:
			return Vector2i(1, -1)
		Direction.DOWN_LEFT:
			return Vector2i(-1, 1)
		Direction.DOWN_RIGHT:
			return Vector2i(1, 1)
		_:
			return Vector2i.ZERO


## Returns the reciprocal direction for the same shared connection result.
static func opposite_direction(direction: int) -> int:
	match direction:
		Direction.UP:
			return Direction.DOWN
		Direction.DOWN:
			return Direction.UP
		Direction.LEFT:
			return Direction.RIGHT
		Direction.RIGHT:
			return Direction.LEFT
		Direction.UPPER_LEFT:
			return Direction.DOWN_RIGHT
		Direction.UPPER_RIGHT:
			return Direction.DOWN_LEFT
		Direction.DOWN_LEFT:
			return Direction.UPPER_RIGHT
		Direction.DOWN_RIGHT:
			return Direction.UPPER_LEFT
		_:
			return -1


## Returns whether a direction is one of the four barricade-capable sides.
static func is_cardinal(direction: int) -> bool:
	return direction == Direction.UP or direction == Direction.DOWN \
		or direction == Direction.LEFT or direction == Direction.RIGHT

#endregion


#region Queries

## Returns the single observation shared by both ends of a room-room pair.
## Missing neighbors, checked cells and uncertain occupancy return null.
func get_connection(map_cell: Vector2i, direction: int) -> ScreenshotRoomPropertyResult:
	var offset: Vector2i = direction_offset(direction)
	if offset == Vector2i.ZERO:
		return null
	return _connections.get(_connection_key(map_cell, map_cell + offset)) as ScreenshotRoomPropertyResult


## Returns one directional barricade observation for an occupied room.
func get_barricade(map_cell: Vector2i, direction: int) -> ScreenshotRoomPropertyResult:
	if not is_cardinal(direction):
		return null
	return _barricades.get(_barricade_key(map_cell, direction)) as ScreenshotRoomPropertyResult


## Returns the occupancy snapshot that owns these property observations.
func get_cell_grid() -> ScreenshotCellGrid:
	return _cell_grid


## Returns each canonical connection once, for presentation and regression.
func get_connections() -> Array[ScreenshotRoomPropertyResult]:
	return _connection_list.duplicate()


## Returns each occupied-room cardinal boundary once in canonical order.
func get_cardinal_connections() -> Array[ScreenshotRoomPropertyResult]:
	var cardinal: Array[ScreenshotRoomPropertyResult] = []
	for connection in _connection_list:
		if is_cardinal(connection.direction_from_a):
			cardinal.append(connection)
	return cardinal


## Returns each diagonal room pair once, in the same canonical order as other results.
func get_diagonal_connections() -> Array[ScreenshotRoomPropertyResult]:
	var diagonals: Array[ScreenshotRoomPropertyResult] = []
	for connection in _connection_list:
		if not is_cardinal(connection.direction_from_a):
			diagonals.append(connection)
	return diagonals


## Returns all room-side barricade observations in stable grid/direction order.
func get_barricades() -> Array[ScreenshotRoomPropertyResult]:
	var observations: Array[ScreenshotRoomPropertyResult] = []
	for cell in _cell_grid.get_cells():
		if cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
			continue
		for direction in CARDINAL_DIRECTIONS:
			var barricade: ScreenshotRoomPropertyResult = get_barricade(cell.map_cell, direction)
			if barricade != null:
				observations.append(barricade)
	return observations


## Reports whether all cardinal pairs have explicit decisions, including uncertainty.
func has_complete_cardinal_connections() -> bool:
	for connection in _connection_list:
		if is_cardinal(connection.direction_from_a) \
				and connection.state == ScreenshotRoomPropertyResult.State.NOT_ANALYZED:
			return false
	return true


## Reports whether all diagonal pairs have an evaluated result, including uncertainty.
func has_complete_diagonal_connections() -> bool:
	for connection in _connection_list:
		if not is_cardinal(connection.direction_from_a) \
				and connection.state == ScreenshotRoomPropertyResult.State.NOT_ANALYZED:
			return false
	return true


## Reports whether all four sides of every occupied room were evaluated.
func has_complete_barricades() -> bool:
	for result in get_barricades():
		if result.state == ScreenshotRoomPropertyResult.State.NOT_ANALYZED:
			return false
	return true


## Returns the number of actual decisions, not the number of rendered arrows.
func get_expected_result_count() -> int:
	return _connection_list.size() + _barricades.size()


## Completion requires decisions for every expected room property.
## Unmeasurable directions must be represented explicitly as UNCERTAIN.
func is_complete() -> bool:
	for result in _connection_list:
		if result.state == ScreenshotRoomPropertyResult.State.NOT_ANALYZED:
			return false
	for item in _barricades.values():
		var result: ScreenshotRoomPropertyResult = item as ScreenshotRoomPropertyResult
		if result.state == ScreenshotRoomPropertyResult.State.NOT_ANALYZED:
			return false
	return true


## Confirms that an event's result belongs to this exact result set.
func owns_result(result: ScreenshotRoomPropertyResult) -> bool:
	if result == null:
		return false
	if result.kind == ScreenshotRoomPropertyResult.Kind.CONNECTION:
		return get_connection(result.cell_a, result.direction_from_a) == result
	if result.kind == ScreenshotRoomPropertyResult.Kind.BARRICADE:
		return get_barricade(result.cell_a, result.direction_from_a) == result
	return false

#endregion


#region Updates

## Commits one shared connection decision for both room endpoints.
func set_connection_result(
	map_cell: Vector2i, direction: int, state: ScreenshotRoomPropertyResult.State,
	confidence: float, evidence: Dictionary = {}
) -> bool:
	var result: ScreenshotRoomPropertyResult = get_connection(map_cell, direction)
	if result == null or not result.set_result(state, confidence, evidence):
		return false
	result_changed.emit(result)
	return true


## Commits one independent cardinal barricade decision for a room.
func set_barricade_result(
	map_cell: Vector2i, direction: int, state: ScreenshotRoomPropertyResult.State,
	confidence: float, evidence: Dictionary = {}
) -> bool:
	var result: ScreenshotRoomPropertyResult = get_barricade(map_cell, direction)
	if result == null or not result.set_result(state, confidence, evidence):
		return false
	result_changed.emit(result)
	return true

#endregion


#region Keys

## Canonicalizes a connection without encoding either endpoint's query direction.
static func _connection_key(first: Vector2i, second: Vector2i) -> String:
	var a: Vector2i = first
	var b: Vector2i = second
	if b.y < a.y or (b.y == a.y and b.x < a.x):
		a = second
		b = first
	return "%d,%d|%d,%d" % [a.x, a.y, b.x, b.y]


## Keeps barricades directional even at a corner shared by two rooms.
static func _barricade_key(map_cell: Vector2i, direction: int) -> String:
	return "%d,%d:%d" % [map_cell.x, map_cell.y, direction]

#endregion
