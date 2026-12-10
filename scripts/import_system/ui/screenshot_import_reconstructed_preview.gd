class_name ScreenshotImportReconstructedPreview
extends Control


# This occupancy-only reconstruction is deliberately independent of the source
# screenshot. Later milestones can add room properties without re-running analysis.
const BACKGROUND_COLOR: Color = Color(0.10, 0.13, 0.17, 1.0)
const UNPROCESSED_FILL: Color = Color(0.18, 0.22, 0.27, 1.0)
const OFFSCREEN_FILL: Color = Color(0.13, 0.14, 0.16, 1.0)
const GRID_STROKE: Color = Color(0.45, 0.56, 0.65, 0.65)
const PARTIAL_STROKE: Color = Color(0.98, 0.80, 0.33, 1.0)
const ROOM_COLOR: Color = Color(0.24, 0.57, 0.83, 0.95)
const EMPTY_COLOR: Color = Color(0.47, 0.23, 0.27, 0.92)
const CHECKED_COLOR: Color = Color(0.58, 0.25, 0.30, 0.96)
const UNCERTAIN_COLOR: Color = Color(0.68, 0.46, 0.20, 0.95)
const ACTIVE_COLOR: Color = Color(1.0, 0.39, 0.72, 1.0)
const INSPECTED_COLOR: Color = Color(1.0, 0.93, 0.42, 1.0)
const MARGIN: float = 12.0


var _cell_grid: ScreenshotCellGrid = null
var _room_properties: ScreenshotRoomPropertyGrid = null
# Visual-type decorations are read from the same attempt-scoped session grid.
var _room_types: ScreenshotRoomTypeGrid = null
var _active_cell: Vector2i = Vector2i(-1, -1)
var _inspected_cell: Vector2i = Vector2i(-1, -1)

# Temporary display-only occupancy values keyed by logical map coordinate.
var _initial_occupancies: Dictionary = {}


#region Lifecycle

## Initializes a passive read-only visualization of the logical map.
func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


## Clears data when a new screenshot attempt begins or the dialog closes.
func clear_preview() -> void:
	_cell_grid = null
	_room_properties = null
	_room_types = null
	_initial_occupancies.clear()
	_active_cell = Vector2i(-1, -1)
	_inspected_cell = Vector2i(-1, -1)
	queue_redraw()


## Receives the same cell-grid reference used by the source-image overlay.
func set_cell_grid(grid: ScreenshotCellGrid) -> void:
	_cell_grid = grid
	_room_properties = null
	_room_types = null
	_initial_occupancies.clear()
	_active_cell = Vector2i(-1, -1)
	_inspected_cell = Vector2i(-1, -1)
	queue_redraw()


## Holds pre-refinement classifications in the preview without editing observations.
func begin_final_reveal(occupancies: Dictionary) -> void:
	_initial_occupancies = occupancies.duplicate()
	queue_redraw()


## Makes one completed final classification visible by removing its override.
func reveal_final_cell(cell: ScreenshotCellObservation) -> void:
	if _cell_grid != null and _cell_grid.get_cell(cell.map_cell) == cell:
		_initial_occupancies.erase(cell.map_cell)
		queue_redraw()


## Shows all authoritative results after presentation completes or is discarded.
func end_final_reveal() -> void:
	_initial_occupancies.clear()
	queue_redraw()


## Marks the cell currently being analyzed without modifying its classification.
func set_active_cell(map_cell: Vector2i) -> void:
	_active_cell = map_cell
	queue_redraw()


## Removes the processing indicator when occupancy analysis completes.
func clear_active_cell() -> void:
	_active_cell = Vector2i(-1, -1)
	queue_redraw()


## Repaints on classification events while retaining the same shared data.
func notify_cell_classified(cell: ScreenshotCellObservation) -> void:
	if _cell_grid != null and _cell_grid.get_cell(cell.map_cell) == cell:
		queue_redraw()


## Outlines the inspected logical cell in the reconstructed preview.
func set_inspected_cell(map_cell: Vector2i) -> void:
	_inspected_cell = map_cell
	queue_redraw()


## Maps a displayed position to a logical cell using the exact drawing geometry.
func get_cell_at_local_position(local_position: Vector2) -> ScreenshotCellObservation:
	if _cell_grid == null or not _cell_grid.is_complete():
		return null
	if _cell_grid.grid_size.x <= 0 or _cell_grid.grid_size.y <= 0:
		return null
	var available: Vector2 = size - Vector2.ONE * (MARGIN * 2.0)
	if available.x <= 0.0 or available.y <= 0.0:
		return null
	var cell_side: float = minf(
		available.x / float(_cell_grid.grid_size.x),
		available.y / float(_cell_grid.grid_size.y)
	)
	var board_size: Vector2 = Vector2(_cell_grid.grid_size) * cell_side
	var board_origin: Vector2 = (size - board_size) * 0.5
	var board_rect: Rect2 = Rect2(board_origin, board_size)
	if not board_rect.has_point(local_position):
		return null
	var relative: Vector2 = local_position - board_origin
	var map_cell: Vector2i = Vector2i(floori(relative.x / cell_side), floori(relative.y / cell_side))
	return _cell_grid.get_cell(map_cell)

#endregion


#region Room-Property Presentation

## Accepts the same attempt-scoped property source as the screenshot overlay.
func set_room_property_grid(properties: ScreenshotRoomPropertyGrid) -> void:
	_room_properties = properties if properties != null and properties.matches_cell_grid(_cell_grid) else null
	queue_redraw()


## Refreshes only the presentation following a property-result event.
func notify_room_property_result(result: ScreenshotRoomPropertyResult) -> void:
	if _room_properties != null and _room_properties.owns_result(result):
		queue_redraw()

## Receives the visual decisions derived from this preview's completed structure.
## [param types] is the current attempt's room-only type grid.
func set_room_type_grid(types: ScreenshotRoomTypeGrid) -> void:
	# Refuse a result grid that belongs to a different structural snapshot.
	_room_types = types if types != null and _room_properties != null \
			and types.matches_room_properties(_room_properties) else null
	queue_redraw()


## Repaints accepted icons without modifying the stored observation.
## [param result] is one result from the currently displayed grid.
func notify_room_type_result(result: ScreenshotRoomTypeResult) -> void:
	if _room_types != null and result != null \
			and _room_types.get_result(result.map_cell) == result:
		queue_redraw()

#endregion


#region Drawing

## Draws the complete logical playable area, including unseen offscreen cells.
func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BACKGROUND_COLOR, true)
	if _cell_grid == null or not _cell_grid.is_complete():
		return
	if _cell_grid.grid_size.x <= 0 or _cell_grid.grid_size.y <= 0:
		return
	
	var available: Vector2 = size - Vector2.ONE * (MARGIN * 2.0)
	if available.x <= 0.0 or available.y <= 0.0:
		return
	var cell_side: float = minf(
		available.x / float(_cell_grid.grid_size.x),
		available.y / float(_cell_grid.grid_size.y)
	)
	var board_size: Vector2 = Vector2(_cell_grid.grid_size) * cell_side
	var board_origin: Vector2 = (size - board_size) * 0.5
	
	for cell in _cell_grid.get_cells():
		var origin: Vector2 = board_origin + Vector2(cell.map_cell) * cell_side
		var cell_rect: Rect2 = Rect2(origin, Vector2.ONE * cell_side)
		_draw_cell(cell, cell_rect)
	
	_draw_room_properties(board_origin, cell_side)
	_draw_room_types(board_origin, cell_side)
	
	if _active_cell.x >= 0:
		var active: ScreenshotCellObservation = _cell_grid.get_cell(_active_cell)
		if active != null:
			var active_origin: Vector2 = board_origin + Vector2(active.map_cell) * cell_side
			draw_rect(Rect2(active_origin, Vector2.ONE * cell_side), ACTIVE_COLOR, false, 2.6)
	
	if _inspected_cell.x >= 0:
		var inspected: ScreenshotCellObservation = _cell_grid.get_cell(_inspected_cell)
		if inspected != null:
			var inspected_origin: Vector2 = board_origin + Vector2(inspected.map_cell) * cell_side
			draw_rect(Rect2(inspected_origin, Vector2.ONE * cell_side), INSPECTED_COLOR, false, 2.6)
		
		if _cell_grid.has_complete_shared_edges():
			_draw_inspected_shared_edges(board_origin, cell_side)


## Draws directional observations over the logical map without changing cell data.
func _draw_room_properties(board_origin: Vector2, cell_side: float) -> void:
	if _room_properties == null or _cell_grid == null:
		return
	var cell_rect_for_property: Callable = func(map_cell: Vector2i) -> Rect2:
		if _cell_grid.get_cell(map_cell) == null:
			return Rect2()
		return Rect2(board_origin + Vector2(map_cell) * cell_side, Vector2.ONE * cell_side)
	ScreenshotRoomPropertyPreviewPainter.draw_properties(self, _room_properties, cell_rect_for_property)


## Draws compact accepted type icons without replacing the occupancy artwork.
## [param board_origin] is the displayed logical map's upper-left position.
## [param cell_side] is the displayed side length of one logical map cell.
func _draw_room_types(board_origin: Vector2, cell_side: float) -> void:
	if _room_types == null or _cell_grid == null:
		return
	
	# Project only confirmed room coordinates into the existing map layout.
	var cell_rect_for_type: Callable = func(map_cell: Vector2i) -> Rect2:
		if _cell_grid.get_cell(map_cell) == null:
			return Rect2()
		return Rect2(board_origin + Vector2(map_cell) * cell_side, Vector2.ONE * cell_side)
	ScreenshotRoomTypePreviewPainter.draw_types(self, _room_types, cell_rect_for_type)


func _draw_inspected_shared_edges(board_origin: Vector2, cell_side: float) -> void:
	for edge in _cell_grid.get_shared_edges_for_cell(_inspected_cell):
		var first: Vector2
		var last: Vector2
		if edge.orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.VERTICAL:
			var x: float = board_origin.x + float(edge.cell_b.x) * cell_side
			var y: float = board_origin.y + float(edge.cell_a.y) * cell_side
			first = Vector2(x, y + cell_side * 0.15)
			last = Vector2(x, y + cell_side * 0.85)
		else:
			var x: float = board_origin.x + float(edge.cell_a.x) * cell_side
			var y: float = board_origin.y + float(edge.cell_b.y) * cell_side
			first = Vector2(x + cell_side * 0.15, y)
			last = Vector2(x + cell_side * 0.85, y)
		draw_line(first, last, _edge_debug_color(edge), 3.0)


static func _edge_debug_color(edge: ScreenshotSharedEdgeObservation) -> Color:
	# Diagnostic colors show the inferred checked relation first. This does
	# not mutate or replace the raw edge state recorded by the analyzer.
	if edge.checked_relation == ScreenshotSharedEdgeObservation.CheckedRelation.ROOM_A_CHECKED_B \
			or edge.checked_relation == ScreenshotSharedEdgeObservation.CheckedRelation.CHECKED_A_ROOM_B:
		return Color(0.78, 0.55, 1.0, 1.0) # Purple: expected wide spill; masked.
	if edge.checked_relation == ScreenshotSharedEdgeObservation.CheckedRelation.BOTH_CHECKED:
		return Color(0.52, 0.68, 0.82, 1.0) # Muted blue: neither side can own a room.
	if edge.checked_relation == ScreenshotSharedEdgeObservation.CheckedRelation.CHECKED_A_OTHER_UNRESOLVED \
			or edge.checked_relation == ScreenshotSharedEdgeObservation.CheckedRelation.OTHER_UNRESOLVED_CHECKED_B:
		return Color(1.0, 0.82, 0.38, 1.0) # Gold: one side checked, room unproven.
	
	# Checked constraints override raw geometry for display only. Otherwise,
	# distinguish strong narrow dividers from strong wide one-sided bands.
	match edge.band_geometry:
		ScreenshotSharedEdgeObservation.BandGeometry.NARROW_DIVIDER_CANDIDATE:
			return Color(0.35, 1.0, 0.63, 1.0) # Green: thin measured divider.
		ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_A:
			return Color(0.18, 0.76, 0.75, 1.0) # Teal: wide into A.
		ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_B:
			return Color(0.18, 0.76, 0.75, 1.0) # Teal: wide into B.
		ScreenshotSharedEdgeObservation.BandGeometry.WIDE_BAND_UNATTRIBUTED:
			return Color(1.0, 0.66, 0.24, 1.0) # Orange: wide but direction unresolved.
		ScreenshotSharedEdgeObservation.BandGeometry.INTERMEDIATE_BAND:
			return Color(1.0, 0.88, 0.50, 1.0) # Pale gold: width uncertain.
	
	# Keep existing fallback state colors for partial, unavailable, and bridge.
	match edge.state:
		ScreenshotSharedEdgeObservation.EvidenceState.DARK_BAND_OBSERVED:
			return Color(1.0, 0.66, 0.24, 1.0) # Strong dark band with unresolved geometry.
		ScreenshotSharedEdgeObservation.EvidenceState.BRIDGE_CANDIDATE:
			return Color(0.20, 0.86, 1.0, 1.0)
		ScreenshotSharedEdgeObservation.EvidenceState.AMBIGUOUS:
			return Color(1.0, 0.66, 0.24, 1.0)
		ScreenshotSharedEdgeObservation.EvidenceState.PARTIAL_DARK_BAND:
			return Color(1.0, 0.88, 0.50, 1.0) # Weak/partial raw band, not confirmed.
		ScreenshotSharedEdgeObservation.EvidenceState.NO_CLEAR_STRUCTURE:
			return Color(0.85, 0.84, 0.77, 1.0)
		_:
			return Color(0.52, 0.54, 0.58, 1.0)


## Renders one occupancy classification without changing the observation.
func _draw_cell(cell: ScreenshotCellObservation, rect: Rect2) -> void:
	var shown_occupancy: int = int(_initial_occupancies.get(cell.map_cell, cell.occupancy))
	
	var fill_color: Color = UNPROCESSED_FILL
	if cell.visibility == ScreenshotCellObservation.Visibility.NOT_VISIBLE:
		fill_color = OFFSCREEN_FILL
	else:
		match shown_occupancy:
			ScreenshotCellObservation.Occupancy.ROOM:
				fill_color = ROOM_COLOR
			ScreenshotCellObservation.Occupancy.EMPTY:
				fill_color = EMPTY_COLOR
			ScreenshotCellObservation.Occupancy.CHECKED_EMPTY:
				fill_color = CHECKED_COLOR
			ScreenshotCellObservation.Occupancy.UNCERTAIN:
				fill_color = UNCERTAIN_COLOR
	
	draw_rect(rect, fill_color, true)
	
	# Unseen cells use a gray cross (not the red diagonal checked-cell stripes).
	if cell.visibility == ScreenshotCellObservation.Visibility.NOT_VISIBLE:
		draw_line(rect.position, rect.end, GRID_STROKE, 1.0)
		draw_line(
			Vector2(rect.end.x, rect.position.y),
			Vector2(rect.position.x, rect.end.y), GRID_STROKE, 1.0
		)
	elif shown_occupancy == ScreenshotCellObservation.Occupancy.CHECKED_EMPTY:
		var radius: float = rect.size.x * 0.25
		draw_line(
			rect.get_center() + Vector2(-radius, -radius),
			rect.get_center() + Vector2(radius, radius), Color(1.0, 0.67, 0.72), 2.0
		)
	elif cell.visibility == ScreenshotCellObservation.Visibility.PARTIALLY_VISIBLE:
		draw_rect(rect.grow(-1.0), PARTIAL_STROKE, false, 1.5)
	
	draw_rect(rect, GRID_STROKE, false, 1.0)

#endregion
