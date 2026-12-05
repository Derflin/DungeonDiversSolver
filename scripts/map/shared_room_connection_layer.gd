class_name SharedRoomConnectionLayer
extends Node2D


# Each directional pair is evaluated once from the first coordinate toward the second.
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


var connection_sprites: Dictionary = {}


#region Connection Management

## Rebuilds every shared connection from the currently instantiated room cells.
func refresh_all(room_cells: Dictionary) -> void:
	# Remove stale graphics before rebuilding the complete set of boundaries.
	clear_connections()
	
	for room_coords: Vector2i in room_cells:
		for pair_definition: Dictionary in PAIR_DIRECTIONS:
			var offset: Vector2i = pair_definition["offset"]
			# Inspect both endpoints so single-room connections can point in either direction.
			_refresh_pair(room_coords, room_coords + offset, pair_definition, room_cells)
			_refresh_pair(room_coords - offset, room_coords, pair_definition, room_cells)


## Rebuilds only boundaries that touch the specified cell.
## Both positions of a pair are inspected so removing a room clears its old connection.
func refresh_near(room_coords: Vector2i, room_cells: Dictionary) -> void:
	for pair_definition: Dictionary in PAIR_DIRECTIONS:
		var offset: Vector2i = pair_definition["offset"]
		_refresh_pair(room_coords, room_coords + offset, pair_definition, room_cells)
		_refresh_pair(room_coords - offset, room_coords, pair_definition, room_cells)


## Removes all generated connection sprites without modifying room data.
func clear_connections() -> void:
	for connection_sprite: Sprite2D in connection_sprites.values():
		connection_sprite.visible = false
		connection_sprite.queue_free()
	
	connection_sprites.clear()


## Returns the number of unique shared connection visuals currently displayed.
func get_connection_count() -> int:
	return connection_sprites.size()


## Finds an existing shared connection between two map coordinates.
func get_connection_sprite(first_coords: Vector2i, second_coords: Vector2i) -> Sprite2D:
	return connection_sprites.get(_pair_key(first_coords, second_coords), null)


## Creates, updates, or removes the one visual owned by a shared room boundary.
func _refresh_pair(first_coords: Vector2i, second_coords: Vector2i, pair_definition: Dictionary, room_cells: Dictionary) -> void:
	var pair_key := _pair_key(first_coords, second_coords)
	
	# A missing neighbor still leaves an outward-facing connection on the existing room.
	var first_room: RoomCell = room_cells.get(first_coords, null)
	var second_room: RoomCell = room_cells.get(second_coords, null)
	if first_room == null or second_room == null:
		var existing_room: RoomCell = first_room if first_room != null else second_room
		var outward_direction: int = pair_definition["first"] if first_room != null else pair_definition["second"]
		_refresh_dangling_connection(pair_key, existing_room, outward_direction)
		return
	
	var first_data := first_room.room_instance_data
	var second_data := second_room.room_instance_data
	if first_data == null or second_data == null:
		_remove_pair(pair_key)
		return
	
	var first_has_connection := first_data.has_connection(pair_definition["first"])
	var second_has_connection := second_data.has_connection(pair_definition["second"])
	if not first_has_connection and not second_has_connection:
		_remove_pair(pair_key)
		return
	
	# Compose opposing edge contributions in one texture, with barricade pixels
	# taking priority over ordinary floor pixels where both sides overlap.
	var offset: Vector2i = pair_definition["offset"]
	var shared_texture := _generate_pair_texture(first_data, second_data, pair_definition, offset, first_has_connection, second_has_connection)
	if shared_texture == null:
		_remove_pair(pair_key)
		return
	
	var connection_sprite: Sprite2D = connection_sprites.get(pair_key, null)
	if connection_sprite == null:
		connection_sprite = Sprite2D.new()
		connection_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(connection_sprite)
		connection_sprites[pair_key] = connection_sprite
	
	# Restore the shared-edge identity if this sprite was previously a dangling connection.
	connection_sprite.name = "SharedConnection_%s" % pair_key
	connection_sprite.texture = shared_texture
	connection_sprite.position = (first_room.position + second_room.position) * 0.5
	connection_sprite.visible = true


## Draws [param room_cell]'s connection in [param direction] when its neighboring cell does not exist.
## Reuses [param pair_key] so the same sprite becomes a shared boundary when the neighbor is later created.
func _refresh_dangling_connection(pair_key: String, room_cell: RoomCell, direction: int) -> void:
	# Remove the previous graphic if no active room or connection flag remains.
	if room_cell == null or room_cell.room_instance_data == null:
		_remove_pair(pair_key)
		return
	
	var room_data := room_cell.room_instance_data
	if not room_data.has_connection(direction) or room_data.corridor_type == null:
		_remove_pair(pair_key)
		return
	
	# Generate the same full-size directional artwork that RoomCell formerly drew locally.
	var floor_visual_data := room_data.get_room_floor_visual_data()
	if floor_visual_data == null:
		_remove_pair(pair_key)
		return
	var dangling_texture := RoomConnectionTextureGenerator.generate_for_direction(
		floor_visual_data,
		room_data.corridor_type,
		room_data.barricade_directions_mask,
		direction,
	)
	if dangling_texture == null:
		_remove_pair(pair_key)
		return
	
	# Reuse the pair's existing sprite, or create one for the outward connection.
	var connection_sprite: Sprite2D = connection_sprites.get(pair_key, null)
	if connection_sprite == null:
		connection_sprite = Sprite2D.new()
		connection_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(connection_sprite)
		connection_sprites[pair_key] = connection_sprite
	
	# Unlike shared boundaries, dangling artwork is centered on its one existing room.
	connection_sprite.name = "SharedConnection_%s" % pair_key
	connection_sprite.texture = dangling_texture
	connection_sprite.position = room_cell.position
	connection_sprite.visible = true


## Hides and deletes a boundary visual that no longer has a valid connection.
func _remove_pair(pair_key: String) -> void:
	if not connection_sprites.has(pair_key):
		return
	
	var connection_sprite: Sprite2D = connection_sprites[pair_key]
	connection_sprites.erase(pair_key)
	connection_sprite.visible = false
	connection_sprite.queue_free()


## Builds an order-independent key for the two cells sharing one connection.
func _pair_key(first_coords: Vector2i, second_coords: Vector2i) -> String:
	var first := first_coords
	var second := second_coords
	if first.y > second.y or (first.y == second.y and first.x > second.x):
		var swap_coords := first
		first = second
		second = swap_coords
	
	return "%d_%d__%d_%d" % [first.x, first.y, second.x, second.y]

#endregion


#region Texture Composition

## Creates one texture covering the shared edge or corner between two cells.
## The image contains only the small boundary region, not either complete room.
func _generate_pair_texture(first_data: RoomInstanceData, second_data: RoomInstanceData, pair_definition: Dictionary, offset: Vector2i, first_active: bool, second_active: bool) -> Texture2D:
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
	
	# Every target pixel is assigned once, regardless of which room supplied it.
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
	
	if not has_pixel:
		return null
	
	return ImageTexture.create_from_image(composed_image)


## Resolves the floor and barricade-extension images for one directional mask.
func _get_room_connection_layers(room_data: RoomInstanceData, direction: int) -> Dictionary:
	if room_data.corridor_type == null:
		return {}
	
	var floor_visual_data := room_data.get_room_floor_visual_data()
	if floor_visual_data == null:
		return {}
	
	return RoomConnectionTextureGenerator.generate_layers_for_direction(
		floor_visual_data,
		room_data.corridor_type,
		room_data.barricade_directions_mask,
		direction,
	)


## Extracts a rendered image only when the requested layer has a texture.
func _get_layer_image(layers: Dictionary, layer_name: String) -> Image:
	var layer_texture: Texture2D = layers.get(layer_name, null)
	if layer_texture == null:
		return null
	return layer_texture.get_image()


## Reads a pixel safely from a connection image, including transparent overscan.
func _get_pixel(source_image: Image, source_pos: Vector2i) -> Color:
	if source_image == null:
		return Color.TRANSPARENT
	if source_pos.x < 0 or source_pos.y < 0 or source_pos.x >= source_image.get_width() or source_pos.y >= source_image.get_height():
		return Color.TRANSPARENT
	return source_image.get_pixelv(source_pos)


## Prefers barricade continuation to ordinary floor, then the first room on ties.
func _choose_shared_pixel(first_floor: Color, second_floor: Color, first_extension: Color, second_extension: Color) -> Color:
	if first_extension.a > 0.0:
		return first_extension
	if second_extension.a > 0.0:
		return second_extension
	if first_floor.a > 0.0:
		return first_floor
	return second_floor

#endregion
