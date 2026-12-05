class_name RoomCorridorType
extends RoomType

enum Kind {
	NONE = -1,
	BASE = 10,
}

const CONNECTION_FRAME_BY_DIRECTION: Dictionary[RoomInstanceData.ConnectionDirectionFlags, int] = {
	RoomInstanceData.ConnectionDirectionFlags.UP: 0,
	RoomInstanceData.ConnectionDirectionFlags.DOWN: 1,
	RoomInstanceData.ConnectionDirectionFlags.LEFT: 2,
	RoomInstanceData.ConnectionDirectionFlags.RIGHT: 3,
	RoomInstanceData.ConnectionDirectionFlags.UPPER_LEFT: 4,
	RoomInstanceData.ConnectionDirectionFlags.UPPER_RIGHT: 5,
	RoomInstanceData.ConnectionDirectionFlags.DOWN_LEFT: 6,
	RoomInstanceData.ConnectionDirectionFlags.DOWN_RIGHT: 7,
}

const CONNECTION_DISPLAY_NAME_BY_DIRECTION: Dictionary[RoomInstanceData.ConnectionDirectionFlags, String] = {
	RoomInstanceData.ConnectionDirectionFlags.UP: "Up",
	RoomInstanceData.ConnectionDirectionFlags.DOWN: "Down",
	RoomInstanceData.ConnectionDirectionFlags.LEFT: "Left",
	RoomInstanceData.ConnectionDirectionFlags.RIGHT: "Right",
	RoomInstanceData.ConnectionDirectionFlags.UPPER_LEFT: "Upper Left",
	RoomInstanceData.ConnectionDirectionFlags.UPPER_RIGHT: "Upper Right",
	RoomInstanceData.ConnectionDirectionFlags.DOWN_LEFT: "Down Left",
	RoomInstanceData.ConnectionDirectionFlags.DOWN_RIGHT: "Down Right",
}

const BARRICADE_FRAME_BY_DIRECTION: Dictionary[RoomInstanceData.BarricadeDirectionFlags, int] = {
	RoomInstanceData.BarricadeDirectionFlags.UP: 0,
	RoomInstanceData.BarricadeDirectionFlags.DOWN: 2,
	RoomInstanceData.BarricadeDirectionFlags.LEFT: 3,
	RoomInstanceData.BarricadeDirectionFlags.RIGHT: 1,
}

const BARRICADE_DISPLAY_NAME_BY_DIRECTION: Dictionary[RoomInstanceData.BarricadeDirectionFlags, String] = {
	RoomInstanceData.BarricadeDirectionFlags.UP: "Up",
	RoomInstanceData.BarricadeDirectionFlags.DOWN: "Down",
	RoomInstanceData.BarricadeDirectionFlags.LEFT: "Left",
	RoomInstanceData.BarricadeDirectionFlags.RIGHT: "Right",
}


@export var kind: Kind = Kind.NONE

@export_group("Floor", "floor_")
@export var floor_variants: SpriteFrames

@export_group("Connections", "connections_")
@export var connections_texture: Texture2D
@export_range(1.0, 128.0, 1.0)
var connections_texture_hframes: int = 8
@export_range(1.0, 128.0, 1.0)
var connections_texture_vframes: int = 1

@export_group("Barricades", "barricades_")
@export var barricades_texture: Texture2D
@export_range(1.0, 128.0, 1.0)
var barricades_texture_hframes: int = 4
@export_range(1.0, 128.0, 1.0)
var barricades_texture_vframes: int = 1

# Dedicated textures for the four barricade directions.
# Each texture contains one isolated frame, avoiding neighboring-frame sampling.
@export var barricades_up_texture: Texture2D
@export var barricades_right_texture: Texture2D
@export var barricades_down_texture: Texture2D
@export var barricades_left_texture: Texture2D


func get_kind() -> Kind:
	return kind


func get_id() -> StringName:
	return id


func get_display_name() -> String:
	return display_name


## Returns the individual barricade texture matching [param direction_flag].
## Returns null when the corridor has no separate texture for that direction.
func get_barricade_texture_for_direction(direction_flag: RoomInstanceData.BarricadeDirectionFlags) -> Texture2D:
	# Select the independently stored texture using the requested barricade direction.
	match direction_flag:
		RoomInstanceData.BarricadeDirectionFlags.UP:
			return barricades_up_texture
		RoomInstanceData.BarricadeDirectionFlags.RIGHT:
			return barricades_right_texture
		RoomInstanceData.BarricadeDirectionFlags.DOWN:
			return barricades_down_texture
		RoomInstanceData.BarricadeDirectionFlags.LEFT:
			return barricades_left_texture
	
	# Undefined directions cannot resolve to a barricade texture.
	return null


func get_floor_variant_frame_index(seed_value: int) -> int:
	if seed_value == -1 or seed_value == null:
		seed_value = randi()
		
	var rng = RandomNumberGenerator.new()
	rng.seed = seed_value
	
	return rng.randi_range(0, floor_variants.get_frame_count("default") - 1)
	
