extends Node2D


@export_group("Cursor Textures", "cursor_")
@export var cursor_valid_texture: Texture2D
@export var cursor_invalid_texture: Texture2D


var selected_room_cell: RoomCell = null 


@onready var map_cursor: Sprite2D = $MapCursor
@onready var map_cursor_animation_player: AnimationPlayer = $MapCursor/CursorAnimation
@onready var room_selection_cursor: Sprite2D = $RoomSelectionCursor
@onready var room_editor_container: Node2D = $RoomEditorContainer


func _ready() -> void:
	# Each cursor state has a separate texture; no spritesheet frame selection is needed.
	map_cursor.hframes = 1
	map_cursor.vframes = 1
	map_cursor.frame = 0
	map_cursor.texture = cursor_valid_texture


func hide_map_cursor() -> void:
	map_cursor.visible = false
	if map_cursor_animation_player.is_playing():
		map_cursor_animation_player.stop()


func show_map_cursor(cursor_position: Vector2, valid_position: bool) -> void:
	map_cursor.position = cursor_position
	# Select a resource configured in the scene without changing the scale animation.
	map_cursor.texture = cursor_valid_texture if valid_position else cursor_invalid_texture
	map_cursor.visible = true
	
	if not map_cursor_animation_player.is_playing():
		map_cursor_animation_player.play("default")


func hide_room_selection_cursor() -> void:
	room_selection_cursor.visible = false
	
	hide_room_editor_menu()


func show_room_selection_cursor(cursor_position: Vector2) -> void:
	room_selection_cursor.position = cursor_position
	room_selection_cursor.visible = true
	
	show_room_editor_menu(cursor_position)


func is_room_selection_cursor_visible() -> bool:
	return room_selection_cursor.visible


func is_room_selection_cursor_position(cursor_position: Vector2) -> bool:
	return room_selection_cursor.position == cursor_position


## Returns if the room editor is currently opened by checking it's visibility status.
func is_room_editor_menu_open() -> bool:
	return room_editor_container.get_room_editor_visible_status()


func hide_room_editor_menu() -> void:
	room_editor_container.close_room_editor()


func show_room_editor_menu(cursor_position: Vector2) -> void:
	room_editor_container.open_room_editor(cursor_position)
	
	
func is_map_cursor_locked() -> bool:
	return room_editor_container.get_room_editor_visible_status()


func is_room_selection_cursor_locked() -> bool:
	return room_editor_container.get_room_editor_visible_status()


func set_selected_room_cell(_selected_room_cell: RoomCell) -> void:
	selected_room_cell = _selected_room_cell
	if selected_room_cell != null:
		room_editor_container.set_room_editor_menu_toggle_action_state(selected_room_cell)


func update_selected_room_cell() -> void:
	if selected_room_cell != null:
		room_editor_container.set_room_editor_menu_toggle_action_state(selected_room_cell)
