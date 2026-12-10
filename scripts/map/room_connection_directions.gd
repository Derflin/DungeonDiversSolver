class_name RoomConnectionDirections
extends RefCounted


# Provides the grid offset and reciprocal flag for each supported connection direction.
# Connection flags are stored by RoomInstanceData; this class does not own room state.


## Returns the eight distinct directional flags, including diagonals.
static func get_all_directions() -> Array[int]:
	return [
		RoomInstanceData.ConnectionDirectionFlags.UP,
		RoomInstanceData.ConnectionDirectionFlags.DOWN,
		RoomInstanceData.ConnectionDirectionFlags.LEFT,
		RoomInstanceData.ConnectionDirectionFlags.RIGHT,
		RoomInstanceData.ConnectionDirectionFlags.UPPER_LEFT,
		RoomInstanceData.ConnectionDirectionFlags.UPPER_RIGHT,
		RoomInstanceData.ConnectionDirectionFlags.DOWN_LEFT,
		RoomInstanceData.ConnectionDirectionFlags.DOWN_RIGHT,
	]


## Converts one connection direction into the corresponding grid-coordinate offset.
static func get_offset(direction: int) -> Vector2i:
	match direction:
		RoomInstanceData.ConnectionDirectionFlags.UP:
			return Vector2i(0, -1)
		RoomInstanceData.ConnectionDirectionFlags.DOWN:
			return Vector2i(0, 1)
		RoomInstanceData.ConnectionDirectionFlags.LEFT:
			return Vector2i(-1, 0)
		RoomInstanceData.ConnectionDirectionFlags.RIGHT:
			return Vector2i(1, 0)
		RoomInstanceData.ConnectionDirectionFlags.UPPER_LEFT:
			return Vector2i(-1, -1)
		RoomInstanceData.ConnectionDirectionFlags.UPPER_RIGHT:
			return Vector2i(1, -1)
		RoomInstanceData.ConnectionDirectionFlags.DOWN_LEFT:
			return Vector2i(-1, 1)
		RoomInstanceData.ConnectionDirectionFlags.DOWN_RIGHT:
			return Vector2i(1, 1)
	return Vector2i.ZERO


## Returns the direction the neighboring room must enable for a reciprocal connection.
static func get_opposite(direction: int) -> int:
	match direction:
		RoomInstanceData.ConnectionDirectionFlags.UP:
			return RoomInstanceData.ConnectionDirectionFlags.DOWN
		RoomInstanceData.ConnectionDirectionFlags.DOWN:
			return RoomInstanceData.ConnectionDirectionFlags.UP
		RoomInstanceData.ConnectionDirectionFlags.LEFT:
			return RoomInstanceData.ConnectionDirectionFlags.RIGHT
		RoomInstanceData.ConnectionDirectionFlags.RIGHT:
			return RoomInstanceData.ConnectionDirectionFlags.LEFT
		RoomInstanceData.ConnectionDirectionFlags.UPPER_LEFT:
			return RoomInstanceData.ConnectionDirectionFlags.DOWN_RIGHT
		RoomInstanceData.ConnectionDirectionFlags.UPPER_RIGHT:
			return RoomInstanceData.ConnectionDirectionFlags.DOWN_LEFT
		RoomInstanceData.ConnectionDirectionFlags.DOWN_LEFT:
			return RoomInstanceData.ConnectionDirectionFlags.UPPER_RIGHT
		RoomInstanceData.ConnectionDirectionFlags.DOWN_RIGHT:
			return RoomInstanceData.ConnectionDirectionFlags.UPPER_LEFT
	return RoomInstanceData.ConnectionDirectionFlags.NONE


## Identifies one exact directional flag, preventing accidental combined-mask mutations.
static func is_single_direction(direction: int) -> bool:
	return get_all_directions().has(direction)
