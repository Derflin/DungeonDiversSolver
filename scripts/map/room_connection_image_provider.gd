class_name RoomConnectionImageProvider
extends RefCounted


# Produces native-pixel connection pieces directly from authoritative room data.
# No scene nodes or temporary connection sprites are created by this helper.
const PAIR_DIRECTIONS := [
	{
		"offset": Vector2i.RIGHT,
		"first": RoomInstanceData.ConnectionDirectionFlags.RIGHT,
		"second": RoomInstanceData.ConnectionDirectionFlags.LEFT,
	},
	{
		"offset": Vector2i.DOWN,
		"first": RoomInstanceData.ConnectionDirectionFlags.DOWN,
		"second": RoomInstanceData.ConnectionDirectionFlags.UP,
	},
	{
		"offset": Vector2i(1, 1),
		"first": RoomInstanceData.ConnectionDirectionFlags.DOWN_RIGHT,
		"second": RoomInstanceData.ConnectionDirectionFlags.UPPER_LEFT,
	},
	{
		"offset": Vector2i(-1, 1),
		"first": RoomInstanceData.ConnectionDirectionFlags.DOWN_LEFT,
		"second": RoomInstanceData.ConnectionDirectionFlags.UPPER_RIGHT,
	},
]

const SOURCE_CENTER := Vector2i(8, 8)
const CELL_STEP := 16
const HALF_CELL_STEP := 8


#region Connection Pieces

## Returns the native image piece for the connection from [param first_coords] to
## [param second_coords]. [param room_cells] supplies visual room instances and
## [param render_parent] determines the coordinate space for the returned origin.
## Returns an empty dictionary for absent/unsupported artwork, or an error dictionary
## when an existing texture cannot be positioned without shifting its pixels.
static func make_connection_piece(first_coords: Vector2i, second_coords: Vector2i, room_cells: Dictionary, render_parent: Node2D) -> Dictionary:
	# Normalize the requested edge into the same orientation as the former shared layer.
	var oriented_first := first_coords
	var oriented_second := second_coords
	var pair_definition: Dictionary = {}
	for candidate: Dictionary in PAIR_DIRECTIONS:
		var offset: Vector2i = candidate["offset"]
		if second_coords == first_coords + offset:
			pair_definition = candidate
			break
		if first_coords == second_coords + offset:
			oriented_first = second_coords
			oriented_second = first_coords
			pair_definition = candidate
			break
	
	if pair_definition.is_empty():
		return {"error": "Invalid room connection offset between %s and %s" % [str(first_coords), str(second_coords)]}
	
	var pair_key := _pair_key(oriented_first, oriented_second)
	var first_room: RoomCell = room_cells.get(oriented_first, null)
	var second_room: RoomCell = room_cells.get(oriented_second, null)
	var image: Image = null
	var center := Vector2.ZERO
	
	# An outward connection keeps the original 17x17 image centered on its room.
	if not is_instance_valid(first_room) or not is_instance_valid(second_room):
		var owner_room: RoomCell = first_room if is_instance_valid(first_room) else second_room
		if not is_instance_valid(owner_room) or owner_room.room_instance_data == null:
			return {}
		var direction: int = pair_definition["first"] if owner_room == first_room else pair_definition["second"]
		var room_data: RoomInstanceData = owner_room.room_instance_data
		if not room_data.has_connection(direction) or room_data.corridor_type == null:
			return {}
		var floor_data := room_data.get_room_floor_visual_data()
		if floor_data == null:
			return {}
		var texture := RoomConnectionTextureGenerator.generate_for_direction(
			floor_data,
			room_data.corridor_type,
			room_data.barricade_directions_mask,
			direction,
		)
		if texture == null:
			return {}
		image = texture.get_image()
		center = render_parent.to_local(owner_room.global_position)
	else:
		var first_data: RoomInstanceData = first_room.room_instance_data
		var second_data: RoomInstanceData = second_room.room_instance_data
		if first_data == null or second_data == null:
			return {}
		var first_active: bool = first_data.has_connection(pair_definition["first"])
		var second_active: bool = second_data.has_connection(pair_definition["second"])
		if not first_active and not second_active:
			return {}
		image = _generate_shared_image(first_data, second_data, pair_definition, first_active, second_active)
		center = render_parent.to_local((first_room.global_position + second_room.global_position) * 0.5)
	
	if image == null or image.is_empty():
		return {}
	image.convert(Image.FORMAT_RGBA8)
	
	# The old connection Sprite2D was centered, unscaled and used the same map space.
	var top_left := center - Vector2(image.get_size()) * 0.5
	var origin := Vector2i(roundi(top_left.x), roundi(top_left.y))
	if not top_left.is_equal_approx(Vector2(origin)):
		return {"error": "Non-pixel-aligned connection %s" % pair_key}
	return {
		"key": pair_key,
		"name": "SharedConnection_%s" % pair_key,
		"image": image,
		"origin": origin,
	}


## Builds one 3x17, 17x3 or 3x3 boundary image from both room contributions.
## Barricade continuation wins over floor pixels exactly as in the previous renderer.
static func _generate_shared_image(first_data: RoomInstanceData, second_data: RoomInstanceData, pair_definition: Dictionary, first_active: bool, second_active: bool) -> Image:
	var offset: Vector2i = pair_definition["offset"]
	var image_size := Vector2i(3, 3)
	if offset.y == 0:
		image_size = Vector2i(3, 17)
	elif offset.x == 0:
		image_size = Vector2i(17, 3)
	
	var first_layers: Dictionary = {}
	var second_layers: Dictionary = {}
	if first_active:
		first_layers = _get_room_connection_layers(first_data, pair_definition["first"])
	if second_active:
		second_layers = _get_room_connection_layers(second_data, pair_definition["second"])
	
	var first_floor := _get_layer_image(first_layers, "floor")
	var first_extension := _get_layer_image(first_layers, "barricade_extension")
	var second_floor := _get_layer_image(second_layers, "floor")
	var second_extension := _get_layer_image(second_layers, "barricade_extension")
	if first_floor == null and second_floor == null:
		return null
	
	var composed_image := Image.create_empty(image_size.x, image_size.y, false, Image.FORMAT_RGBA8)
	composed_image.fill(Color.TRANSPARENT)
	var image_half := Vector2i(image_size.x >> 1, image_size.y >> 1)
	var first_origin := SOURCE_CENTER + offset * HALF_CELL_STEP - image_half
	var second_origin := first_origin - offset * CELL_STEP
	var has_pixel := false
	
	# Resolve each output pixel once, preserving the old shared edge/corner sampling.
	for y in range(image_size.y):
		for x in range(image_size.x):
			var position := Vector2i(x, y)
			var source_first := first_origin + position
			var source_second := second_origin + position
			var pixel := _choose_shared_pixel(
				_get_pixel(first_floor, source_first),
				_get_pixel(second_floor, source_second),
				_get_pixel(first_extension, source_first),
				_get_pixel(second_extension, source_second),
			)
			if pixel.a <= 0.0:
				continue
			composed_image.set_pixel(x, y, pixel)
			has_pixel = true
	
	return composed_image if has_pixel else null


## Resolves the floor and barricade-extension textures for one direction in [param room_data].
static func _get_room_connection_layers(room_data: RoomInstanceData, direction: int) -> Dictionary:
	if room_data.corridor_type == null:
		return {}
	var floor_data := room_data.get_room_floor_visual_data()
	if floor_data == null:
		return {}
	return RoomConnectionTextureGenerator.generate_layers_for_direction(
		floor_data,
		room_data.corridor_type,
		room_data.barricade_directions_mask,
		direction,
	)


## Reads the RGBA image for [param layer_name] from [param layers], if present.
static func _get_layer_image(layers: Dictionary, layer_name: String) -> Image:
	var texture: Texture2D = layers.get(layer_name, null)
	return texture.get_image() if texture != null else null


## Returns a transparent color when [param position] is outside [param source_image].
static func _get_pixel(source_image: Image, position: Vector2i) -> Color:
	if source_image == null:
		return Color.TRANSPARENT
	if position.x < 0 or position.y < 0 or position.x >= source_image.get_width() or position.y >= source_image.get_height():
		return Color.TRANSPARENT
	return source_image.get_pixelv(position)


## Prefers connection barricade continuation, then the first room's floor pixels.
static func _choose_shared_pixel(first_floor: Color, second_floor: Color, first_extension: Color, second_extension: Color) -> Color:
	if first_extension.a > 0.0:
		return first_extension
	if second_extension.a > 0.0:
		return second_extension
	if first_floor.a > 0.0:
		return first_floor
	return second_floor


## Returns a stable key for [param first_coords] and [param second_coords].
static func _pair_key(first_coords: Vector2i, second_coords: Vector2i) -> String:
	var first := first_coords
	var second := second_coords
	if first.y > second.y or (first.y == second.y and first.x > second.x):
		first = second_coords
		second = first_coords
	return "%d_%d__%d_%d" % [first.x, first.y, second.x, second.y]

#endregion
