class_name ConnectedRoomGroupCompositor
extends RefCounted


# Builds one native-resolution image from the existing static room-floor and connection
# sprites. RoomInstanceData remains authoritative and animated visuals remain in RoomCell.


#region Group Composition

## Builds one complete static image for [param members], using their room-floor frames and
## the currently generated [param connection_layer] sprites. All coordinates are expressed
## in the local coordinate space of [param render_parent]. Returns an error dictionary if
## the group cannot be composed without moving or resizing the original pixels.
static func compose_group(members: Array, room_connections: Dictionary, room_cells: Dictionary, connection_layer: SharedRoomConnectionLayer, render_parent: Node2D) -> Dictionary:
	var floor_pieces: Array[Dictionary] = []
	var connection_pieces: Array[Dictionary] = []
	var used_connections: Array[Sprite2D] = []
	var visited_connections: Dictionary = {}
	
	# Require every group member to have one supported, unmodified 15-pixel floor frame.
	for coords_variant in members:
		var room_coords: Vector2i = coords_variant
		var room_cell: RoomCell = room_cells.get(room_coords, null)
		if not is_instance_valid(room_cell):
			return {"error": "Missing RoomCell at %s" % str(room_coords)}
		
		var floor_sprite := room_cell.get_node_or_null("Content/Floor") as Sprite2D
		var floor_image := _extract_15px_frame(floor_sprite)
		if floor_image == null:
			return {"error": "Unsupported floor at %s" % str(room_coords)}
		
		var floor_piece := _make_sprite_piece(floor_sprite, floor_image, render_parent)
		if floor_piece.is_empty():
			return {"error": "Non-pixel-aligned floor at %s" % str(room_coords)}
		floor_pieces.append(floor_piece)
	
	# Include every active directional graphic, including links leading into empty cells.
	# Each shared boundary appears once even when both endpoint rooms reference it.
	for coords_variant in members:
		var room_coords: Vector2i = coords_variant
		for target_variant in room_connections.get(room_coords, []):
			var target_coords: Vector2i = target_variant
			var connection_sprite := connection_layer.get_connection_sprite(room_coords, target_coords)
			if not is_instance_valid(connection_sprite) or connection_sprite.texture == null:
				continue
			
			var sprite_id := connection_sprite.get_instance_id()
			if visited_connections.has(sprite_id):
				continue
			visited_connections[sprite_id] = true
			
			if not _is_plain_sprite(connection_sprite):
				return {"error": "Unsupported connection sprite at %s" % str(room_coords)}
			var connection_image := connection_sprite.texture.get_image()
			if connection_image == null:
				return {"error": "Could not read connection image at %s" % str(room_coords)}
			connection_image.convert(Image.FORMAT_RGBA8)
			var connection_piece := _make_sprite_piece(connection_sprite, connection_image, render_parent)
			if connection_piece.is_empty():
				return {"error": "Non-pixel-aligned connection at %s" % str(room_coords)}
			connection_pieces.append(connection_piece)
			used_connections.append(connection_sprite)
	
	# The old pair experiment drew connection artwork first and floors above it.
	# Preserve that tested overlap rule, including for three-way and diagonal junctions.
	connection_pieces.sort_custom(_piece_name_less)
	var result := compose_images(floor_pieces, connection_pieces)
	if result.is_empty():
		return {"error": "Could not assemble group pixels"}
	result["used_connections"] = used_connections
	return result


## Combines [param connection_pieces] first and [param floor_pieces] second in one image.
## Each piece holds an RGBA8 Image and its native integer top-left position in map space.
## Returns the final image and its centered Sprite2D position without creating scene nodes.
static func compose_images(floor_pieces: Array[Dictionary], connection_pieces: Array[Dictionary]) -> Dictionary:
	if floor_pieces.is_empty():
		return {}
	
	# Determine one integer image rectangle covering every source texture.
	var lower := Vector2i(2147483647, 2147483647)
	var upper := Vector2i(-2147483647, -2147483647)
	for piece in connection_pieces + floor_pieces:
		var source: Image = piece.get("image", null)
		if source == null or source.is_empty():
			return {}
		var origin: Vector2i = piece["origin"]
		lower.x = mini(lower.x, origin.x)
		lower.y = mini(lower.y, origin.y)
		upper.x = maxi(upper.x, origin.x + source.get_width())
		upper.y = maxi(upper.y, origin.y + source.get_height())
	
	var image_size := upper - lower
	if image_size.x <= 0 or image_size.y <= 0 or image_size.x > 8192 or image_size.y > 8192:
		return {}
	
	var result_image := Image.create_empty(image_size.x, image_size.y, false, Image.FORMAT_RGBA8)
	result_image.fill(Color.TRANSPARENT)
	
	# Render shared/dangling connection pixels before room floors, as in the A/B experiment.
	for piece in connection_pieces:
		var image: Image = piece["image"]
		var origin: Vector2i = piece["origin"]
		result_image.blend_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), origin - lower)
	for piece in floor_pieces:
		var image: Image = piece["image"]
		var origin: Vector2i = piece["origin"]
		result_image.blend_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), origin - lower)
	
	return {
		"image": result_image,
		"position": Vector2(lower) + Vector2(image_size) * 0.5,
		"rect": Rect2i(lower, image_size),
	}


## Builds a transparent barricade layer over [param floor_rect], using only actual enabled
## barricades in [param members]. Both images share exactly the same origin and dimensions
## in [param render_parent]'s coordinate system. Does not generate synthetic barricades.
static func compose_barricade_image(members: Array, room_cells: Dictionary, render_parent: Node2D, floor_rect: Rect2i) -> Dictionary:
	if floor_rect.size.x <= 0 or floor_rect.size.y <= 0:
		return {"error": "Invalid floor composite rectangle"}
	
	var overlay := Image.create_empty(floor_rect.size.x, floor_rect.size.y, false, Image.FORMAT_RGBA8)
	overlay.fill(Color.TRANSPARENT)
	
	# Follow the RoomCell scene's barricade-child order for overlapping corner artwork.
	var directions := [
		RoomInstanceData.BarricadeDirectionFlags.UP,
		RoomInstanceData.BarricadeDirectionFlags.RIGHT,
		RoomInstanceData.BarricadeDirectionFlags.DOWN,
		RoomInstanceData.BarricadeDirectionFlags.LEFT,
	]
	for coords_variant in members:
		var room_coords: Vector2i = coords_variant
		var room_cell: RoomCell = room_cells.get(room_coords, null)
		if not is_instance_valid(room_cell) or room_cell.room_instance_data == null:
			return {"error": "Missing room data at %s" % str(room_coords)}
		
		var room_data: RoomInstanceData = room_cell.room_instance_data
		for direction in directions:
			if not room_data.has_barricade(direction):
				continue
			
			# Read the selected frame from the same sprite RoomCell would otherwise draw.
			var barricade_sprite: Sprite2D = room_cell.barricade_sprites.get(direction, null)
			var barricade_image := _extract_15px_frame(barricade_sprite)
			if barricade_image == null:
				return {"error": "Unsupported barricade at %s, direction %s" % [str(room_coords), str(direction)]}
			var piece := _make_sprite_piece(barricade_sprite, barricade_image, render_parent)
			if piece.is_empty():
				return {"error": "Non-pixel-aligned barricade at %s" % str(room_coords)}
			
			# Refuse to clip any barricade; let RoomCell display the original sprites instead.
			var piece_origin: Vector2i = piece["origin"]
			var local_origin := piece_origin - floor_rect.position
			if (local_origin.x < 0 or local_origin.y < 0
				or local_origin.x + barricade_image.get_width() > floor_rect.size.x
				or local_origin.y + barricade_image.get_height() > floor_rect.size.y):
				return {"error": "Barricade outside composite rectangle at %s" % str(room_coords)}
			
			overlay.blend_rect(barricade_image, Rect2i(Vector2i.ZERO, barricade_image.get_size()), local_origin)
	
	return {"image": overlay}

#endregion


#region Sprite Image Helpers

## Extracts the active 15x15 frame of [param sprite], whether a dedicated texture or
## a fallback spritesheet frame is used. Visibility does not affect source pixels.
static func _extract_15px_frame(sprite: Sprite2D) -> Image:
	if not _is_plain_sprite(sprite) or sprite.texture == null:
		return null
	if sprite.hframes <= 0 or sprite.vframes <= 0:
		return null
	
	var image := sprite.texture.get_image()
	if image == null:
		return null
	image.convert(Image.FORMAT_RGBA8)
	
	if image.get_width() % sprite.hframes != 0 or image.get_height() % sprite.vframes != 0:
		return null
	@warning_ignore("integer_division")
	var frame_width: int = image.get_width() / sprite.hframes
	@warning_ignore("integer_division")
	var frame_height: int = image.get_height() / sprite.vframes
	if frame_width != 15 or frame_height != 15:
		return null
	if sprite.frame < 0 or sprite.frame >= sprite.hframes * sprite.vframes:
		return null
	
	@warning_ignore("integer_division")
	var row: int = sprite.frame / sprite.hframes
	var region := Rect2i((sprite.frame % sprite.hframes) * 15, row * 15, 15, 15)
	return image.get_region(region)


## Checks that [param sprite] uses standard pixel geometry and no per-sprite tint.
## Visibility is deliberately ignored: active composites hide their source floors.
static func _is_plain_sprite(sprite: Sprite2D) -> bool:
	return (
		is_instance_valid(sprite)
		and sprite.centered
		and sprite.scale.is_equal_approx(Vector2.ONE)
		and is_zero_approx(sprite.rotation)
		and sprite.offset.is_equal_approx(Vector2.ZERO)
		and not sprite.flip_h
		and not sprite.flip_v
		and not sprite.region_enabled
		and sprite.modulate.is_equal_approx(Color.WHITE)
		and sprite.self_modulate.is_equal_approx(Color.WHITE)
	)


## Converts one [param sprite] and [param image] into an integer-aligned image piece in
## [param render_parent]'s coordinate system. Returns an empty dictionary if misaligned.
static func _make_sprite_piece(sprite: Sprite2D, image: Image, render_parent: Node2D) -> Dictionary:
	if image == null or not is_instance_valid(sprite):
		return {}
	var position := render_parent.to_local(sprite.global_position)
	var top_left := position - Vector2(image.get_size()) * 0.5
	var rounded := Vector2i(roundi(top_left.x), roundi(top_left.y))
	if not top_left.is_equal_approx(Vector2(rounded)):
		return {}
	return {
		"name": String(sprite.name),
		"image": image,
		"origin": rounded,
	}


## Sorts shared-connection pieces by [param name] to keep overlapping junction pixels deterministic.
static func _piece_name_less(first: Dictionary, second: Dictionary) -> bool:
	return String(first["name"]) < String(second["name"])

#endregion
