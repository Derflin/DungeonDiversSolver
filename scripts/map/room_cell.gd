@tool
class_name RoomCell
extends Node2D


@export var cell_size := Vector2(17, 17): 
	set(value): 
		cell_size = value 
		queue_redraw() 

@export var show_editor_guide := true: 
	set(value): 
		show_editor_guide = value 
		queue_redraw()

@export var room_instance_data: RoomInstanceData:
	set(value):
		if room_instance_data == value:
			return
			
		_disconnect_room_instance_data()
		
		room_instance_data = value
		
		_connect_room_instance_data()
		
		if is_node_ready():
			refresh_visuals()

@export var room_coords: Vector2i = Vector2i(-1, -1)


# Only groups without a valid static composite draw their connections locally.
var _connection_fallback_enabled: bool = false

var refresh_room_seed: int
var background_last_frame: int = -1
var icon_last_frame: int = -1
var _static_visuals_composited: bool = false


@onready var connection_sprites: Dictionary = {
	RoomInstanceData.ConnectionDirectionFlags.UP: $Content/Connections/ConnectionUp,
	RoomInstanceData.ConnectionDirectionFlags.DOWN: $Content/Connections/ConnectionDown,
	RoomInstanceData.ConnectionDirectionFlags.LEFT: $Content/Connections/ConnectionLeft,
	RoomInstanceData.ConnectionDirectionFlags.RIGHT: $Content/Connections/ConnectionRight,
	RoomInstanceData.ConnectionDirectionFlags.UPPER_LEFT: $Content/Connections/ConnectionUpperLeft,
	RoomInstanceData.ConnectionDirectionFlags.UPPER_RIGHT: $Content/Connections/ConnectionUpperRight,
	RoomInstanceData.ConnectionDirectionFlags.DOWN_LEFT: $Content/Connections/ConnectionDownLeft,
	RoomInstanceData.ConnectionDirectionFlags.DOWN_RIGHT: $Content/Connections/ConnectionDownRight,
}

@onready var barricade_sprites: Dictionary = {
	RoomInstanceData.BarricadeDirectionFlags.UP: $Content/Barricades/BarricadeUp,
	RoomInstanceData.BarricadeDirectionFlags.DOWN: $Content/Barricades/BarricadeDown,
	RoomInstanceData.BarricadeDirectionFlags.LEFT: $Content/Barricades/BarricadeLeft,
	RoomInstanceData.BarricadeDirectionFlags.RIGHT: $Content/Barricades/BarricadeRight,
}


func create(_room_instance_data: RoomInstanceData) -> void:
	room_instance_data = _room_instance_data


func _ready() -> void:
	if Engine.is_editor_hint():
		queue_redraw()
		return
		
	_connect_room_instance_data()
	refresh_visuals()


func _connect_room_instance_data() -> void:
	if room_instance_data == null:
		return
	
	if not room_instance_data.changed.is_connected(refresh_visuals):
		room_instance_data.changed.connect(refresh_visuals)


func _disconnect_room_instance_data() -> void:
	if room_instance_data == null:
		return
		
	if room_instance_data.changed.is_connected(refresh_visuals):
		room_instance_data.changed.disconnect(refresh_visuals)


func refresh_visuals() -> void:
	if not is_node_ready():
		return
		
	_clear_visuals()
	
	if room_instance_data == null:
		return
		
	refresh_room_seed = randi()
		
	_refresh_room_shadow()
	_refresh_room_content()
	_apply_static_visual_visibility()


## Assigns floor and barricade drawing to the external renderer when [param enabled]
## is true. RoomCell retains its data, shadows, animated background, and icon.
func set_static_visuals_composited(enabled: bool) -> void:
	if _static_visuals_composited == enabled:
		return
	
	_static_visuals_composited = enabled
	_apply_static_visual_visibility()


## Enables the room-local directional connection sprites only for a group without a
## valid static composite. [param enabled] does not change the stored connection flags.
## Other room visuals and animation seeds are deliberately left untouched.
func set_connection_fallback_enabled(enabled: bool) -> void:
	if _connection_fallback_enabled == enabled:
		return
	
	_connection_fallback_enabled = enabled
	if not is_node_ready():
		return
	
	# Recreate connection textures on demand without refreshing animated backgrounds.
	if enabled:
		_clear_local_connection_visuals()
		_refresh_room_content_connections()
	else:
		_clear_local_connection_visuals()


## Clears local connection textures and barricade continuations without touching floors,
## room backgrounds, icons, or the authoritative RoomInstanceData connection mask.
func _clear_local_connection_visuals() -> void:
	for connection_sprite_variant in connection_sprites.values():
		var connection_sprite := connection_sprite_variant as Sprite2D
		connection_sprite.texture = null
		connection_sprite.visible = false
		var extension_sprite := connection_sprite.get_node_or_null("BarricadeExtension") as Sprite2D
		if extension_sprite != null:
			extension_sprite.texture = null
			extension_sprite.visible = false


## Reapplies presentation ownership after refresh_visuals() updates source textures.
## Source barricade sprites remain populated so a composite can be rebuilt or restored.
func _apply_static_visual_visibility() -> void:
	if not is_node_ready():
		return
	
	# Hide the locally drawn floor without clearing the floor image used by the manager.
	var floor_sprite := $Content/Floor as Sprite2D
	floor_sprite.visible = floor_sprite.texture != null and not _static_visuals_composited
	
	# Keep all four barricade textures ready, but draw none when a composite owns them.
	$Content/Barricades.visible = not _static_visuals_composited


func _clear_visuals() -> void:
	$Shadow.visible = false
	
	$Content/Floor.texture = null
	$Content/Floor.visible = false
	
	$Content/Background.texture = null
	$Content/Background.visible = false
	
	for child_node: Node in $Content/Connections.get_children():
		if child_node is Sprite2D:
			child_node.texture = null
			child_node.visible = false
			
			# Clear any generated barricade extension before rebuilding the connection.
			var extension_sprite := child_node.get_node_or_null("BarricadeExtension") as Sprite2D
			if extension_sprite != null:
				extension_sprite.texture = null
				extension_sprite.visible = false
	
	for child_node: Node in $Content/Barricades.get_children():
		if child_node is Sprite2D:
			child_node.texture = null
			child_node.visible = false
			
	$Content/Icon.texture = null
	$Content/Icon.visible = false


func _refresh_room_shadow() -> void:
	$Shadow.visible = true
	

func _refresh_room_content() -> void:
	_refresh_room_content_floor()
	_refresh_room_content_background()
	_refresh_room_content_connections()
	_refresh_room_content_barricades()
	_refresh_room_content_icon()


func _refresh_room_content_floor() -> void:
	var floor_data = room_instance_data.get_room_floor_visual_data()
	
	if floor_data == null:
		return
		
	apply_sprite_from_visual_data($Content/Floor, floor_data)


func _refresh_room_content_background() -> void:
	var background_data = room_instance_data.get_room_background_visual_data(refresh_room_seed)
	
	if background_data == null:
		return
		
	apply_sprite_from_visual_data($Content/Background, background_data)


func _refresh_room_content_connections(generate_connection_based_on_neighbour_pixels: bool = true) -> void:
	# The permanent compositor owns connections unless the room needs a local fallback.
	if not _connection_fallback_enabled:
		return
	
	if generate_connection_based_on_neighbour_pixels:
		if room_instance_data == null:
			return
		
		if room_instance_data.corridor_type == null:
			return
		
		var floor_data := room_instance_data.get_room_floor_visual_data()
		if floor_data == null:
			return
		
		for direction_flag in connection_sprites.keys():
			if not room_instance_data.has_connection(direction_flag):
				continue
			
			var connection_sprite: Sprite2D = connection_sprites[direction_flag]
			
			# Draw room-floor continuity and barricade extension on distinct layers.
			var connection_layers := RoomConnectionTextureGenerator.generate_layers_for_direction(
				floor_data,
				room_instance_data.corridor_type,
				room_instance_data.barricade_directions_mask,
				direction_flag,
			)
			
			var floor_texture: Texture2D = connection_layers.get("floor", null)
			connection_sprite.texture = floor_texture
			connection_sprite.hframes = 1
			connection_sprite.vframes = 1
			connection_sprite.frame = 0
			connection_sprite.visible = floor_texture != null
			
			var extension_sprite := _get_connection_barricade_extension_sprite(connection_sprite)
			var extension_texture: Texture2D = connection_layers.get("barricade_extension", null)
			extension_sprite.texture = extension_texture
			extension_sprite.visible = extension_texture != null
	
	else:
		var connections_data = room_instance_data.get_room_connections_visual_data()
		
		if connections_data == null:
			return
			
		for direction_flag: RoomInstanceData.ConnectionDirectionFlags in connection_sprites:
			if room_instance_data.has_connection(direction_flag):
				var connection_sprite: Sprite2D = connection_sprites[direction_flag]
				var frame_index: int = connections_data.dictionary_frame_per_direction[direction_flag]
				connections_data.frame = frame_index
			
				apply_sprite_from_visual_data(connection_sprite, connections_data)


## Returns the connection sprite's upper overlay used for barricade-colored pixels.
## The overlay inherits the connection's position and uses the next drawing layer.
func _get_connection_barricade_extension_sprite(connection_sprite: Sprite2D) -> Sprite2D:
	var extension_sprite := connection_sprite.get_node_or_null("BarricadeExtension") as Sprite2D
	if extension_sprite != null:
		return extension_sprite
	
	extension_sprite = Sprite2D.new()
	extension_sprite.name = "BarricadeExtension"
	extension_sprite.centered = connection_sprite.centered
	extension_sprite.z_index = 1
	connection_sprite.add_child(extension_sprite)
	return extension_sprite


## Refreshes each enabled barricade sprite from the room corridor's visual resources.
## Prefer dedicated textures to avoid sampling adjacent spritesheet frames.
func _refresh_room_content_barricades() -> void:
	var barricades_data := room_instance_data.get_room_barricades_visual_data() as ResolvedTextureVisualData
	
	if barricades_data == null:
		return
	
	for direction_flag: RoomInstanceData.BarricadeDirectionFlags in barricade_sprites:
		if not room_instance_data.has_barricade(direction_flag):
			continue
		
		var barricade_sprite: Sprite2D = barricade_sprites[direction_flag]
		
		# Use the specific texture assigned to this corridor and direction.
		var isolated_texture: Texture2D = room_instance_data.corridor_type.get_barricade_texture_for_direction(direction_flag)
		if isolated_texture != null:
			barricade_sprite.hframes = 1
			barricade_sprite.vframes = 1
			barricade_sprite.frame = 0
			barricade_sprite.texture = isolated_texture
			barricade_sprite.visible = true
			continue
		
		# Preserve spritesheet rendering for corridor resources without isolated textures.
		var frame_index: int = barricades_data.dictionary_frame_per_direction[direction_flag]
		barricades_data.frame = frame_index
		apply_sprite_from_visual_data(barricade_sprite, barricades_data)


func _refresh_room_content_icon() -> void:
	var icon_data = room_instance_data.get_room_icon_visual_data(refresh_room_seed)
	
	if icon_data == null:
		return
		
	apply_sprite_from_visual_data($Content/Icon, icon_data)


func _draw() -> void: 
	_draw_editor_guide()


func _draw_editor_guide() -> void:
	if not Engine.is_editor_hint(): 
		return 
		
	if not show_editor_guide: 
		return 
		
	var half_size := cell_size / 2.0
	var line_width := 1.0
	var inset := line_width / 2.0
		
	var guide_rect := Rect2(
		-half_size + Vector2.ONE * inset, 
		cell_size - Vector2.ONE * line_width
	) 
		
	# Outer room boundary. 
	draw_rect( 
		guide_rect, 
		Color(0.3, 0.7, 1.0, 0.8), 
		false, 
		1.0
	) 
	
	# Horizontal center line. 
	draw_line( 
		Vector2(-half_size.x, 0), 
		Vector2(half_size.x, 0), 
		Color(0.3, 0.7, 1.0, 0.35), 
		1.0 
	) 
	
	# Vertical center line. 
	draw_line( 
		Vector2(0, -half_size.y), 
		Vector2(0, half_size.y), 
		Color(0.3, 0.7, 1.0, 0.35), 
		1.0 
	)


func apply_sprite_from_visual_data(sprite: Sprite2D, visual_data: ResolvedVisualData) -> void:
	if visual_data is ResolvedTextureVisualData:
		sprite.texture = visual_data.texture
		sprite.hframes = visual_data.hframes
		sprite.vframes = visual_data.vframes
		sprite.frame = visual_data.frame
		sprite.visible = visual_data.texture != null
		
	elif visual_data is ResolvedSpriteFramesVisualData:
		apply_sprite_frame(sprite, visual_data.sprite_frames, visual_data.animation_name, visual_data.frame)
		sprite.visible = sprite.texture != null
		
		if visual_data.animated_variants:
			var related_timer = $Timers/VariationAnimationTimer
			if related_timer.is_stopped():
				related_timer.start(visual_data.animation_timer_interval)


func apply_sprite_frame(sprite: Sprite2D, sprite_frames: SpriteFrames, animation_name: StringName, frame_index: int) -> void:
	if sprite_frames == null:
		sprite.texture = null
		return
		
	if not sprite_frames.has_animation(animation_name):
		sprite.texture = null
		return
		
	var frame_count = sprite_frames.get_frame_count(animation_name)
	
	if frame_index < 0 or frame_index >= frame_count:
		sprite.texture = null
		return
		
	sprite.texture = sprite_frames.get_frame_texture(animation_name, frame_index)


func _on_variation_animation_timer_timeout() -> void:
	refresh_room_seed = randi()
	_refresh_room_content_background()
	_refresh_room_content_icon()
