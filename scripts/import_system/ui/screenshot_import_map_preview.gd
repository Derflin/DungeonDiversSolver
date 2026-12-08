class_name ScreenshotImportMapPreview
extends Control


# A non-interactive visual copy of the proposed map, independent of GameState.map_state.
# RoomCell and RoomStaticRenderer reuse the normal map artwork and connection compositor.
const ROOM_CELL_SCENE: PackedScene = preload("res://scenes/map/room_cell.tscn")
const GRID_LINE_WIDTH: float = 1.0
const GRID_LINE_CENTER_OFFSET: float = 0.5
const FIT_PADDING: float = 16.0
const PREVIEW_BACKGROUND: Color = Color(0.14733289, 0.12835406, 0.12315822, 1.0)
const GRID_LINE_COLOR: Color = Color(0.78431374, 0.5647059, 0.43137255, 0.16)
const GRID_BORDER_COLOR: Color = Color(0.4509804, 0.15294118, 0.17254902, 0.32)


var _room_cells: Dictionary[Vector2i, RoomCell] = {}
var _grid_size: Vector2i = Vector2i.ZERO
var _room_size: Vector2i = Vector2i(15, 15)
var _cell_pitch: Vector2 = Vector2(16.0, 16.0)
var _grid_extent: Vector2 = Vector2.ZERO
var _display_scale: float = 1.0


@onready var room_canvas: Node2D = $RoomCanvas
@onready var rooms_container: Node2D = $RoomCanvas/Rooms
@onready var room_static_renderer: RoomStaticRenderer = $RoomCanvas/RoomStaticRenderer


#region Initialization

## Sets up a clipped, input-transparent preview that does not consume scrolling events.
func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	resized.connect(_update_preview_layout)
	_update_preview_layout()

#endregion


#region Detached Map Materialization

## Renders the accepted candidate by restoring private room resources into RoomCell scenes.
## [param proposal] contains the validated provider-format replacement, not live map data.
## Returns false without replacing the current preview if required payload fields are absent.
func show_proposal(proposal: ScreenshotImportStateProposal) -> bool:
	if proposal == null or not is_node_ready():
		return false
	var replacement: Dictionary = proposal.get_save_data()
	var settings: Dictionary = replacement.get(GameSettings.get_save_key(), {})
	var saved_state: Dictionary = replacement.get(GameState.get_save_key(), {})
	if settings.is_empty() or saved_state.is_empty() or GameState.map_state == null:
		return false
	var saved_map: Dictionary = saved_state.get(GameState.map_state.get_save_key(), {})
	var saved_rooms: Dictionary = saved_map.get("room_instances", {})
	var new_grid_size: Vector2i = settings.get("map_grid_size", Vector2i.ZERO)
	var new_room_size: Vector2i = settings.get("map_grid_room_size", Vector2i.ZERO)
	if new_grid_size != proposal.grid_size or new_grid_size.x <= 0 or new_grid_size.y <= 0 \
			or new_room_size.x <= 0 or new_room_size.y <= 0:
		return false
	
	# Reject malformed coordinates and serialized entries before discarding the prior preview.
	for coords_variant in saved_rooms:
		if typeof(coords_variant) != TYPE_VECTOR2I or typeof(saved_rooms[coords_variant]) != TYPE_DICTIONARY:
			return false
		var coords: Vector2i = coords_variant
		if coords.x < 0 or coords.y < 0 or coords.x >= new_grid_size.x \
				or coords.y >= new_grid_size.y:
			return false
		var room_data: Dictionary = saved_rooms[coords]
		for required_key in [
			"instance_seed_value", "connection_directions_mask", "barricade_directions_mask",
			"corridor_type_kind", "special_type_kind", "secret_type_kind"
		]:
			if not room_data.has(required_key):
				return false
	
	clear_preview()
	_grid_size = new_grid_size
	_room_size = new_room_size
	_cell_pitch = Vector2(_room_size) + Vector2.ONE * GRID_LINE_WIDTH
	_grid_extent = Vector2(_grid_size) * _cell_pitch + Vector2.ONE * GRID_LINE_WIDTH
	
	# Batch registrations to build connected floor/barricade composites only once.
	room_static_renderer.begin_batch()
	var coordinates: Array = saved_rooms.keys()
	coordinates.sort_custom(_coordinates_less)
	for coords_variant in coordinates:
		var coords: Vector2i = coords_variant
		var room_data := RoomInstanceData.new(true)
		room_data.restore_save_data(saved_rooms[coords])
		var room_cell := ROOM_CELL_SCENE.instantiate() as RoomCell

		# The preview draws its opaque background and grid at Z=0.
		# Raise only the detached shadow above them, below room artwork.
		var shadow_sprite := room_cell.get_node("Shadow") as Sprite2D
		shadow_sprite.z_index = 1

		room_cell.room_coords = coords
		room_cell.position = Vector2(coords) * _cell_pitch \
			+ Vector2.ONE * GRID_LINE_WIDTH + Vector2(_room_size) * 0.5
		room_cell.create(room_data)
		rooms_container.add_child(room_cell)
		_room_cells[coords] = room_cell
		room_static_renderer.register_room_cell(room_cell)
	room_static_renderer.end_batch()
	room_static_renderer.set_compositing_enabled(false, _room_cells)
	_update_preview_layout()
	return true


## Frees only this control's visual room instances and resets its detached renderer.
## This never resets GameSettings, GameState, solver results, or the import proposal.
func clear_preview() -> void:
	if not is_node_ready():
		return
	room_static_renderer.set_compositing_enabled(false, _room_cells)
	room_static_renderer.rebuild_from_room_cells({})
	for room_cell in rooms_container.get_children():
		rooms_container.remove_child(room_cell)
		room_cell.queue_free()
	_room_cells.clear()
	_grid_size = Vector2i.ZERO
	_grid_extent = Vector2.ZERO
	_update_preview_layout()


## Orders logical positions to keep visual reconstruction deterministic.
## [param first] is the first logical cell coordinate.
## [param second] is the second logical cell coordinate.
func _coordinates_less(first: Vector2i, second: Vector2i) -> bool:
	if first.y != second.y:
		return first.y < second.y
	return first.x < second.x

#endregion


#region Layout and Grid

## Fits the entire logical grid within the available control rectangle using uniform scale.
func _update_preview_layout() -> void:
	if not is_node_ready():
		return
	if _grid_extent.x <= 0.0 or _grid_extent.y <= 0.0:
		room_canvas.visible = false
		queue_redraw()
		return
	var available: Vector2 = Vector2(
		maxf(size.x - FIT_PADDING * 2.0, 1.0),
		maxf(size.y - FIT_PADDING * 2.0, 1.0),
	)
	_display_scale = minf(available.x / _grid_extent.x, available.y / _grid_extent.y)
	room_canvas.scale = Vector2.ONE * _display_scale
	room_canvas.position = (size - _grid_extent * _display_scale) * 0.5
	room_canvas.visible = true
	queue_redraw()


## Draws the same subdued palette as the main map behind the separate room canvas.
func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), PREVIEW_BACKGROUND, true)
	if _grid_extent.x <= 0.0 or _grid_extent.y <= 0.0:
		return
	var origin: Vector2 = room_canvas.position
	var extent: Vector2 = _grid_extent * _display_scale
	# Align grid strokes with the normal map's half-pixel line centers.
	# Scale the offset together with the underlying logical grid.
	var line_offset: float = GRID_LINE_CENTER_OFFSET * _display_scale
	
	for x in range(_grid_size.x + 1):
		var line_x: float = origin.x + float(x) * _cell_pitch.x * _display_scale + line_offset
		draw_line(Vector2(line_x, origin.y), Vector2(line_x, origin.y + extent.y), GRID_LINE_COLOR, 1.0)
	
	for y in range(_grid_size.y + 1):
		var line_y: float = origin.y + float(y) * _cell_pitch.y * _display_scale + line_offset
		draw_line(Vector2(origin.x, line_y), Vector2(origin.x + extent.x, line_y), GRID_LINE_COLOR, 1.0)
	draw_rect(Rect2(origin, extent), GRID_BORDER_COLOR, false, 1.0)

#endregion
