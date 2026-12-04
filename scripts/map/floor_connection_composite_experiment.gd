class_name FloorConnectionCompositeExperiment
extends Node2D


const FLOOR_SIZE := Vector2i(15, 15)
const HORIZONTAL_COMPOSITE_SIZE := Vector2i(31, 17)
const VERTICAL_COMPOSITE_SIZE := Vector2i(17, 31)


var _composite_sprite: Sprite2D
var _first_floor: Sprite2D
var _second_floor: Sprite2D
var _shared_connection: Sprite2D
var _first_floor_was_visible: bool = false
var _second_floor_was_visible: bool = false
var _shared_connection_was_visible: bool = false
var _is_valid: bool = false
var _is_active: bool = false


func _ready() -> void:
	# Keep the experimental image separate from the existing room and connection nodes.
	_composite_sprite = Sprite2D.new()
	_composite_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_composite_sprite.visible = false
	add_child(_composite_sprite)
	_composite_sprite.name = "CompositedFloorPair"
	

#region Pair Preparation

## Rebuilds one pair's static floor image from the visuals currently displayed on the map.
## Returns false without hiding existing sprites if the pair cannot be composed safely.
func refresh_pair(first_coords: Vector2i, second_coords: Vector2i, room_cells: Dictionary, connection_layer: SharedRoomConnectionLayer) -> bool:
	var should_restore_active := _is_active
	clear_pair()
	
	# Require a canonical, immediately adjacent cardinal pair.
	var first := first_coords
	var second := second_coords
	if first.x > second.x or first.y > second.y:
		first = second_coords
		second = first_coords
	
	var offset := second - first
	if offset != Vector2i.RIGHT and offset != Vector2i.DOWN:
		return false
	
	var first_room: RoomCell = room_cells.get(first, null)
	var second_room: RoomCell = room_cells.get(second, null)
	if first_room == null or second_room == null:
		return false
	if not (second_room.position - first_room.position).is_equal_approx(Vector2(offset) * 16.0):
		return false
	
	var first_sprite := first_room.get_node_or_null("Content/Floor") as Sprite2D
	var second_sprite := second_room.get_node_or_null("Content/Floor") as Sprite2D
	var connection_sprite := connection_layer.get_connection_sprite(first, second)
	if not _is_supported_floor(first_sprite) or not _is_supported_floor(second_sprite):
		return false
	if not is_instance_valid(connection_sprite) or connection_sprite.texture == null:
		return false
	if not connection_sprite.centered or not connection_sprite.scale.is_equal_approx(Vector2.ONE):
		return false
	
	var first_image := _extract_floor_frame(first_sprite)
	var second_image := _extract_floor_frame(second_sprite)
	var connection_image := connection_sprite.texture.get_image()
	if first_image == null or second_image == null or connection_image == null:
		return false
	
	var composed_image := compose_pair_image(first_image, second_image, connection_image, offset)
	if composed_image == null:
		return false
	
	# Place the combined image at the same map-space midpoint as the original connection.
	_composite_sprite.texture = ImageTexture.create_from_image(composed_image)
	_composite_sprite.position = connection_sprite.position
	_first_floor = first_sprite
	_second_floor = second_sprite
	_shared_connection = connection_sprite
	_is_valid = true
	set_composite_active(should_restore_active)
	return true
	

## Restores the original sprites and removes references to the previous pair.
func clear_pair() -> void:
	set_composite_active(false)
	_first_floor = null
	_second_floor = null
	_shared_connection = null
	_is_valid = false
	if is_instance_valid(_composite_sprite):
		_composite_sprite.texture = null
		_composite_sprite.visible = false
	

## Selects the experimental composite or the unmodified shared-connection rendering.
func set_composite_active(enabled: bool) -> void:
	if enabled and not _is_valid:
		return
	if enabled == _is_active:
		return
	
	if enabled:
		_first_floor_was_visible = _first_floor.visible
		_second_floor_was_visible = _second_floor.visible
		_shared_connection_was_visible = _shared_connection.visible
		_first_floor.visible = false
		_second_floor.visible = false
		_shared_connection.visible = false
		_composite_sprite.visible = true
	else:
		if is_instance_valid(_first_floor):
			_first_floor.visible = _first_floor_was_visible
		if is_instance_valid(_second_floor):
			_second_floor.visible = _second_floor_was_visible
		if is_instance_valid(_shared_connection):
			_shared_connection.visible = _shared_connection_was_visible
		if is_instance_valid(_composite_sprite):
			_composite_sprite.visible = false
	_is_active = enabled
	

## Switches the single test pair between the baseline and composited views.
func toggle_composite() -> void:
	set_composite_active(not _is_active)
	

## Returns whether the composite is being displayed instead of the original sprites.
func is_composite_active() -> bool:
	return _is_active
	

## Returns whether the current pair has a valid combined texture.
func has_composite() -> bool:
	return _is_valid
	

## Exposes the experimental image for local validation without modifying the map.
func get_composite_texture() -> Texture2D:
	if not _is_valid:
		return null
	return _composite_sprite.texture
	

#endregion


#region Static Image Composition

## Combines two floor frames and their existing shared connection at native pixel positions.
## Animated backgrounds, icons, shadows and room-local barricades remain separate.
static func compose_pair_image(first_floor: Image, second_floor: Image, connection_image: Image, offset: Vector2i) -> Image:
	if first_floor == null or second_floor == null or connection_image == null:
		return null
	if first_floor.get_size() != FLOOR_SIZE or second_floor.get_size() != FLOOR_SIZE:
		return null
	
	var composite_size: Vector2i
	var first_origin: Vector2i
	var second_origin: Vector2i
	var connection_origin: Vector2i
	if offset == Vector2i.RIGHT and connection_image.get_size() == Vector2i(3, 17):
		composite_size = HORIZONTAL_COMPOSITE_SIZE
		first_origin = Vector2i(0, 1)
		second_origin = Vector2i(16, 1)
		connection_origin = Vector2i(14, 0)
	elif offset == Vector2i.DOWN and connection_image.get_size() == Vector2i(17, 3):
		composite_size = VERTICAL_COMPOSITE_SIZE
		first_origin = Vector2i(1, 0)
		second_origin = Vector2i(1, 16)
		connection_origin = Vector2i(0, 14)
	else:
		return null
	
	# Reproduce the baseline ordering: shared connection beneath the two room floors.
	var result := Image.create_empty(composite_size.x, composite_size.y, false, Image.FORMAT_RGBA8)
	result.fill(Color.TRANSPARENT)
	result.blend_rect(connection_image, Rect2i(Vector2i.ZERO, connection_image.get_size()), connection_origin)
	result.blend_rect(first_floor, Rect2i(Vector2i.ZERO, FLOOR_SIZE), first_origin)
	result.blend_rect(second_floor, Rect2i(Vector2i.ZERO, FLOOR_SIZE), second_origin)
	return result
	

## Limits the comparison to unmodified, centered 15-pixel room floor sprites.
func _is_supported_floor(sprite: Sprite2D) -> bool:
	return (
		sprite != null
		and sprite.texture != null
		and sprite.visible
		and sprite.centered
		and sprite.position.is_equal_approx(Vector2.ZERO)
		and sprite.scale.is_equal_approx(Vector2.ONE)
		and not sprite.flip_h
		and not sprite.flip_v
		and not sprite.region_enabled
	)
	

## Extracts the exact frame currently shown by a floor Sprite2D.
func _extract_floor_frame(sprite: Sprite2D) -> Image:
	var image := sprite.texture.get_image()
	if image == null or sprite.hframes <= 0 or sprite.vframes <= 0:
		return null
	image.convert(Image.FORMAT_RGBA8)
	
	@warning_ignore("integer_division")
	var frame_width: int = image.get_width() / sprite.hframes
	@warning_ignore("integer_division")
	var frame_height: int = image.get_height() / sprite.vframes
	if frame_width != FLOOR_SIZE.x or frame_height != FLOOR_SIZE.y:
		return null
	
	@warning_ignore("integer_division")
	var frame_row: int = sprite.frame / sprite.hframes
	var frame_position := Vector2i(
		(sprite.frame % sprite.hframes) * frame_width,
		frame_row * frame_height,
	)
	return image.get_region(Rect2i(frame_position, FLOOR_SIZE))
	

#endregion
