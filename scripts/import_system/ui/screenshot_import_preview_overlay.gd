class_name ScreenshotImportPreviewOverlay
extends Control


# Restrained user-facing presentation. Detailed classification evidence stays in
# ScreenshotGridDebugOverlay and never modifies the source screenshot texture.
# Suggestions remain visually distinct from session-resolved effective bounds.
const GRID_COLOR: Color = Color(0.36, 0.73, 1.0, 0.46)
const PROPOSAL_COLOR: Color = Color(1.0, 0.78, 0.28, 0.94)
const ACCEPTED_COLOR: Color = Color(0.35, 0.95, 0.68, 0.98)
const OUTLINE_SHADOW: Color = Color(0.06, 0.08, 0.12, 0.94)
const OFFSCREEN_FILL: Color = Color(0.98, 0.78, 0.26, 0.08)

# Shared occupancy colors. These are visual classifications, not calibrated probabilities.
const ROOM_FILL: Color = Color(0.20, 0.61, 0.96, 0.34)
const EMPTY_FILL: Color = Color(0.84, 0.30, 0.30, 0.20)
const CHECKED_FILL: Color = Color(0.92, 0.28, 0.32, 0.28)
const UNCERTAIN_FILL: Color = Color(0.97, 0.67, 0.22, 0.32)
const CHECKED_STRIPE: Color = Color(0.97, 0.26, 0.32, 0.76)
const ACTIVE_COLOR: Color = Color(1.0, 0.39, 0.72, 0.98)
const INSPECTED_COLOR: Color = Color(1.0, 0.93, 0.42, 1.0)


var _result: ScreenshotGridResult = null
var _effective_bounds: ScreenshotEffectiveBounds = null
var _suggested_bounds: Rect2 = Rect2()
var _has_suggestion: bool = false

# The grid owns per-cell results; this overlay only reads them and requests redraws.
var _cell_grid: ScreenshotCellGrid = null
var _room_properties: ScreenshotRoomPropertyGrid = null
# Optional type markers are projected over the original screenshot without editing it.
var _room_types: ScreenshotRoomTypeGrid = null
var _active_cell: Vector2i = Vector2i(-1, -1)
var _inspected_cell: Vector2i = Vector2i(-1, -1)

# Temporary display-only occupancy values keyed by logical map coordinate.
var _initial_occupancies: Dictionary = {}


#region Lifecycle

## Repaints on resize to keep source-image and overlay coordinates aligned.
func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


## Clears all overlays when the screenshot changes or the dialog closes.
func clear_preview() -> void:
	_result = null
	_effective_bounds = null
	_suggested_bounds = Rect2()
	_has_suggestion = false
	_cell_grid = null
	_room_properties = null
	_room_types = null
	_initial_occupancies.clear()
	_active_cell = Vector2i(-1, -1)
	_inspected_cell = Vector2i(-1, -1)
	queue_redraw()


## Displays measured geometry and a provisional proposal without accepting it.
func set_analysis_result(result: ScreenshotGridResult) -> void:
	_result = result
	_suggested_bounds = Rect2()
	_has_suggestion = false
	if result != null:
		var proposal: Dictionary = _select_presentation_proposal(result)
		if bool(proposal.get("valid", false)):
			_suggested_bounds = proposal["bounds"]
			_has_suggestion = true
	queue_redraw()


## Replaces the proposal visually with the validated user/automatic selection.
func set_effective_bounds(bounds: ScreenshotEffectiveBounds) -> void:
	_effective_bounds = bounds
	queue_redraw()


## Attaches the attempt-scoped grid without copying or mutating cell observations.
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


## Highlights the next logical cell during cooperative analysis.
func set_active_cell(map_cell: Vector2i) -> void:
	_active_cell = map_cell
	queue_redraw()


## Ends the processing highlight while keeping all classification fills visible.
func clear_active_cell() -> void:
	_active_cell = Vector2i(-1, -1)
	queue_redraw()


## Repaints the updated observation; no screenshot texture is regenerated.
func notify_cell_classified(cell: ScreenshotCellObservation) -> void:
	if _cell_grid != null and _cell_grid.get_cell(cell.map_cell) == cell:
		queue_redraw()


## Outlines the inspected cell independently from the pink processing marker.
func set_inspected_cell(map_cell: Vector2i) -> void:
	_inspected_cell = map_cell
	queue_redraw()


## Returns the cell under a displayed screenshot pixel, respecting letterboxing.
## Caller supplies a position local to PreviewTexture (same size as this overlay).
func get_cell_at_local_position(local_position: Vector2) -> ScreenshotCellObservation:
	if _cell_grid == null or _result == null or not _result.has_valid_source():
		return null
	var texture_rect: TextureRect = get_parent() as TextureRect
	if texture_rect == null or texture_rect.texture == null:
		return null
	var texture_size: Vector2 = texture_rect.texture.get_size()
	if texture_size.x <= 0.0 or texture_size.y <= 0.0 or size.x <= 0.0 or size.y <= 0.0:
		return null
	var scale_factor: float = minf(size.x / texture_size.x, size.y / texture_size.y)
	var displayed_size: Vector2 = texture_size * scale_factor
	var image_rect: Rect2 = Rect2((size - displayed_size) * 0.5, displayed_size)
	if not image_rect.has_point(local_position):
		return null
	var source_size: Vector2 = Vector2(_result.source_size)
	var source_position: Vector2 = Vector2(
		(local_position.x - image_rect.position.x) / image_rect.size.x * source_size.x,
		(local_position.y - image_rect.position.y) / image_rect.size.y * source_size.y
	)
	for cell in _cell_grid.get_cells():
		if cell.has_visible_pixels() and cell.visible_rect_px.has_point(source_position):
			return cell
	return null

#endregion


#region Room-Property Presentation

## Receives the same canonical attempt-scoped observations as the map preview.
func set_room_property_grid(properties: ScreenshotRoomPropertyGrid) -> void:
	_room_properties = properties if properties != null and properties.matches_cell_grid(_cell_grid) else null
	queue_redraw()


## Requests a repaint without modifying the displayed source image.
func notify_room_property_result(result: ScreenshotRoomPropertyResult) -> void:
	if _room_properties != null and _room_properties.owns_result(result):
		queue_redraw()

## Receives the same validated room-type grid as the reconstructed preview.
## [param types] is the optional current attempt's classification grid.
func set_room_type_grid(types: ScreenshotRoomTypeGrid) -> void:
	# Do not display type data from an unrelated structure or previous attempt.
	_room_types = types if types != null and _room_properties != null \
			and types.matches_room_properties(_room_properties) else null
	queue_redraw()


## Repaints this overlay without editing the original screenshot image.
## [param result] is the currently displayed room-type result.
func notify_room_type_result(result: ScreenshotRoomTypeResult) -> void:
	if _room_types != null and result != null \
			and _room_types.get_result(result.map_cell) == result:
		queue_redraw()

#endregion


#region Presentation Candidates

## Mirrors the review dialog's preference for inferred offscreen candidates.
## This only chooses a display suggestion; it cannot confirm detector evidence.
static func _select_presentation_proposal(result: ScreenshotGridResult) -> Dictionary:
	if result == null or not result.has_grid_geometry:
		return {}
	
	if not result.has_playable_bounds:
		var three_edge: Dictionary = result.three_edge_inference
		if bool(three_edge.get("available", false)) and not bool(three_edge.get("fully_measured", true)):
			var three_proposal: Dictionary = _validate_inference(result, three_edge)
			if bool(three_proposal.get("valid", false)):
				return three_proposal
		var two_edge: Dictionary = result.two_edge_inference
		if bool(two_edge.get("available", false)):
			var two_proposal: Dictionary = _validate_inference(result, two_edge)
			if bool(two_proposal.get("valid", false)):
				return two_proposal
	
	# The current selected square remains visible if no stronger inferred review
	# default exists; it is not silently promoted to automatically confirmed.
	for candidate in result.square_fit_review_candidates:
		if bool(candidate.get("selected", false)):
			return ScreenshotGridBoundsGeometry.validate(
				result, int(candidate.get("left", 0)), int(candidate.get("top", 0)),
				int(candidate.get("cell_count", 0))
			)
	if result.has_playable_candidate:
		return {"valid": true, "bounds": result.candidate_playable_bounds_px}
	return {}


## Validates a stored inference before allowing it to appear as a proposal.
static func _validate_inference(result: ScreenshotGridResult, inference: Dictionary) -> Dictionary:
	return ScreenshotGridBoundsGeometry.validate(
		result, int(inference.get("left", 0)), int(inference.get("top", 0)),
		int(inference.get("cell_count", 0))
	)

#endregion


#region Drawing

## Draws screenshot-aligned occupancy, measured grid, and genuine square edges.
func _draw() -> void:
	if _result == null or not _result.has_valid_source() or not _result.has_grid_geometry:
		return
	var texture_rect: TextureRect = get_parent() as TextureRect
	if texture_rect == null or texture_rect.texture == null:
		return
	var texture_size: Vector2 = texture_rect.texture.get_size()
	var source_size: Vector2 = Vector2(_result.source_size)
	if texture_size.x <= 0.0 or texture_size.y <= 0.0 or size.x <= 0.0 or size.y <= 0.0:
		return
	var display_scale: float = minf(size.x / texture_size.x, size.y / texture_size.y)
	var displayed_size: Vector2 = texture_size * display_scale
	var image_rect := Rect2((size - displayed_size) * 0.5, displayed_size)
	
	var focus_rect: Rect2 = Rect2(Vector2.ZERO, source_size)
	if _effective_bounds != null:
		focus_rect = _effective_bounds.source_bounds_px.intersection(focus_rect)
	elif _has_suggestion:
		focus_rect = _suggested_bounds.intersection(focus_rect)
	
	# Occupancy is shown over original pixels; incomplete/offscreen cells are
	# never painted as empty, and rendering is clipped to the actual screenshot.
	if _cell_grid != null and focus_rect.has_area():
		_draw_occupancy_cells(image_rect, source_size, focus_rect)
	if focus_rect.has_area():
		_draw_clipped_grid(image_rect, source_size, focus_rect)
	
	_draw_room_properties(image_rect, source_size, focus_rect)
	_draw_room_types(image_rect, source_size, focus_rect)
	
	if _effective_bounds != null:
		_draw_source_square(_effective_bounds.source_bounds_px, image_rect, source_size, ACCEPTED_COLOR, false)
	elif _has_suggestion:
		_draw_source_square(_suggested_bounds, image_rect, source_size, PROPOSAL_COLOR, true)
	
	# Keep the pink processing outline above the fills and grid lines.
	if _cell_grid != null and _active_cell.x >= 0:
		var active: ScreenshotCellObservation = _cell_grid.get_cell(_active_cell)
		if active != null and active.has_visible_pixels():
			var clipped: Rect2 = active.visible_rect_px.intersection(focus_rect)
			if clipped.has_area():
				draw_rect(_project_rect(clipped, image_rect, source_size), ACTIVE_COLOR, false, 2.5)
	
	# A selected cell remains highlighted after processing has finished.
	if _cell_grid != null and _inspected_cell.x >= 0:
		var inspected: ScreenshotCellObservation = _cell_grid.get_cell(_inspected_cell)
		if inspected != null and inspected.has_visible_pixels():
			var visible_part: Rect2 = inspected.visible_rect_px.intersection(focus_rect)
			if visible_part.has_area():
				draw_rect(_project_rect(visible_part, image_rect, source_size), INSPECTED_COLOR, false, 2.5)
		
		# Highlight measured internal edges while inspecting a cell. Color denotes
		# evidence availability, not whether the neighboring cell contains a room.
		if _cell_grid.has_complete_shared_edges():
			_draw_inspected_shared_edges(image_rect, source_size, focus_rect)


func _draw_inspected_shared_edges(
	image_rect: Rect2, source_size: Vector2, clip_rect: Rect2
) -> void:
	for edge in _cell_grid.get_shared_edges_for_cell(_inspected_cell):
		var from_point: Vector2
		var to_point: Vector2
		if edge.orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.VERTICAL:
			var x: float = edge.source_line_px
			if x < clip_rect.position.x or x > clip_rect.end.x:
				continue
			var start_y: float = maxf(edge.source_span_start_px, clip_rect.position.y)
			var end_y: float = minf(edge.source_span_end_px, clip_rect.end.y)
			if end_y <= start_y:
				continue
			from_point = Vector2(x, start_y)
			to_point = Vector2(x, end_y)
		else:
			var y: float = edge.source_line_px
			if y < clip_rect.position.y or y > clip_rect.end.y:
				continue
			var start_x: float = maxf(edge.source_span_start_px, clip_rect.position.x)
			var end_x: float = minf(edge.source_span_end_px, clip_rect.end.x)
			if end_x <= start_x:
				continue
			from_point = Vector2(start_x, y)
			to_point = Vector2(end_x, y)
		_draw_edge(from_point, to_point, image_rect, source_size, _edge_debug_color(edge), false, 3.0)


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


## Projects fully visible room-property observations onto the screenshot preview.
## Source pixel positions remain unchanged; only lightweight glyphs are drawn.
func _draw_room_properties(image_rect: Rect2, source_size: Vector2, focus_rect: Rect2) -> void:
	if _room_properties == null or _cell_grid == null:
		return
	var cell_rect_for_property: Callable = func(map_cell: Vector2i) -> Rect2:
		var cell: ScreenshotCellObservation = _cell_grid.get_cell(map_cell)
		if cell == null or not cell.is_fully_visible():
			return Rect2()
		if not focus_rect.encloses(cell.source_rect_px):
			return Rect2()
		return _project_rect(cell.source_rect_px, image_rect, source_size)
	ScreenshotRoomPropertyPreviewPainter.draw_properties(self, _room_properties, cell_rect_for_property)


## Projects accepted type icons through the same screenshot-coordinate transform.
## [param image_rect] is the letterboxed screenshot's displayed rectangle.
## [param source_size] is the original screenshot's pixel dimensions.
## [param focus_rect] is the permitted source-pixel projection region.
func _draw_room_types(image_rect: Rect2, source_size: Vector2, focus_rect: Rect2) -> void:
	if _room_types == null or _cell_grid == null:
		return
	
	# Omit clipped/unseen rooms rather than positioning icons outside their source cells.
	var cell_rect_for_type: Callable = func(map_cell: Vector2i) -> Rect2:
		var cell: ScreenshotCellObservation = _cell_grid.get_cell(map_cell)
		if cell == null or not cell.is_fully_visible():
			return Rect2()
		if not focus_rect.encloses(cell.source_rect_px):
			return Rect2()
		return _project_rect(cell.source_rect_px, image_rect, source_size)
	ScreenshotRoomTypePreviewPainter.draw_types(self, _room_types, cell_rect_for_type)


## Draws per-cell occupancy over the screenshot without editing its texture.
func _draw_occupancy_cells(image_rect: Rect2, source_size: Vector2, clip_rect: Rect2) -> void:
	for cell in _cell_grid.get_cells():
		var shown_occupancy: int = int(_initial_occupancies.get(cell.map_cell, cell.occupancy))
		
		if not cell.has_visible_pixels() or shown_occupancy == ScreenshotCellObservation.Occupancy.NOT_ANALYZED:
			continue
		var clipped: Rect2 = cell.visible_rect_px.intersection(clip_rect)
		if not clipped.has_area():
			continue
		var local_rect: Rect2 = _project_rect(clipped, image_rect, source_size)
		
		match shown_occupancy:
			ScreenshotCellObservation.Occupancy.ROOM:
				draw_rect(local_rect, ROOM_FILL, true)
			ScreenshotCellObservation.Occupancy.EMPTY:
				draw_rect(local_rect, EMPTY_FILL, true)
			ScreenshotCellObservation.Occupancy.CHECKED_EMPTY:
				draw_rect(local_rect, CHECKED_FILL, true)
				_draw_checked_stripes(local_rect, CHECKED_STRIPE)
			ScreenshotCellObservation.Occupancy.UNCERTAIN:
				draw_rect(local_rect, UNCERTAIN_FILL, true)


## Draws a compact checked-cell pattern distinct from plain empty cells.
func _draw_checked_stripes(rect: Rect2, color: Color) -> void:
	if rect.size.x < 5.0 or rect.size.y < 5.0:
		return
	var stripe_count: int = 3
	for index in range(stripe_count):
		var fraction: float = float(index + 1) / float(stripe_count + 1)
		var center: Vector2 = rect.position + rect.size * fraction
		var radius: float = minf(rect.size.x, rect.size.y) * 0.16
		draw_line(
			center + Vector2(-radius, -radius),
			center + Vector2(radius, radius), color, 1.6
		)


## Converts a clipped source-pixel rectangle into preview-local coordinates.
func _project_rect(rect: Rect2, image_rect: Rect2, source_size: Vector2) -> Rect2:
	var first: Vector2 = _to_local(rect.position, image_rect, source_size)
	var last: Vector2 = _to_local(rect.end, image_rect, source_size)
	return Rect2(first, last - first)


## Restricts grid lines to the current playable proposal after bounds detection.
func _draw_clipped_grid(image_rect: Rect2, source_size: Vector2, clip_rect: Rect2) -> void:
	for x_px in _result.evidence_vertical_lines_px:
		if x_px < clip_rect.position.x or x_px > clip_rect.end.x:
			continue
		_draw_edge(Vector2(x_px, clip_rect.position.y), Vector2(x_px, clip_rect.end.y), image_rect, source_size, GRID_COLOR, false, 1.0)
	for y_px in _result.evidence_horizontal_lines_px:
		if y_px < clip_rect.position.y or y_px > clip_rect.end.y:
			continue
		_draw_edge(Vector2(clip_rect.position.x, y_px), Vector2(clip_rect.end.x, y_px), image_rect, source_size, GRID_COLOR, false, 1.0)


## Draws only true sides inside the source image, never a fake crop-border edge.
func _draw_source_square(bounds: Rect2, image_rect: Rect2, source_size: Vector2, color: Color, dashed: bool) -> void:
	var crop: Rect2 = bounds.intersection(Rect2(Vector2.ZERO, source_size))
	if not crop.has_area():
		return
	if bounds.position != crop.position or bounds.end != crop.end:
		var top_left: Vector2 = _to_local(crop.position, image_rect, source_size)
		var bottom_right: Vector2 = _to_local(crop.end, image_rect, source_size)
		var fill_color: Color = OFFSCREEN_FILL if dashed else Color(ACCEPTED_COLOR, 0.09)
		draw_rect(Rect2(top_left, bottom_right - top_left), fill_color, true)
	
	var x_min: float = maxf(0.0, bounds.position.x)
	var x_max: float = minf(source_size.x, bounds.end.x)
	var y_min: float = maxf(0.0, bounds.position.y)
	var y_max: float = minf(source_size.y, bounds.end.y)
	if x_min >= x_max or y_min >= y_max:
		return
	
	if bounds.position.x >= 0.0 and bounds.position.x <= source_size.x:
		_draw_edge(Vector2(bounds.position.x, y_min), Vector2(bounds.position.x, y_max), image_rect, source_size, color, dashed, 3.0)
	if bounds.end.x >= 0.0 and bounds.end.x <= source_size.x:
		_draw_edge(Vector2(bounds.end.x, y_min), Vector2(bounds.end.x, y_max), image_rect, source_size, color, dashed, 3.0)
	if bounds.position.y >= 0.0 and bounds.position.y <= source_size.y:
		_draw_edge(Vector2(x_min, bounds.position.y), Vector2(x_max, bounds.position.y), image_rect, source_size, color, dashed, 3.0)
	if bounds.end.y >= 0.0 and bounds.end.y <= source_size.y:
		_draw_edge(Vector2(x_min, bounds.end.y), Vector2(x_max, bounds.end.y), image_rect, source_size, color, dashed, 3.0)


## Draws one source-aligned line with a shadow for thicker highlighted edges.
func _draw_edge(first: Vector2, last: Vector2, image_rect: Rect2, source_size: Vector2, color: Color, dashed: bool, width: float) -> void:
	var start: Vector2 = _to_local(first, image_rect, source_size)
	var finish: Vector2 = _to_local(last, image_rect, source_size)
	if width > 1.0:
		if dashed:
			draw_dashed_line(start, finish, OUTLINE_SHADOW, width + 3.0, 9.0)
		else:
			draw_line(start, finish, OUTLINE_SHADOW, width + 3.0)
	if dashed:
		draw_dashed_line(start, finish, color, width, 9.0)
	else:
		draw_line(start, finish, color, width)


## Maps a full-resolution source pixel into the displayed texture rectangle.
func _to_local(point: Vector2, image_rect: Rect2, source_size: Vector2) -> Vector2:
	return image_rect.position + Vector2(
		point.x / source_size.x * image_rect.size.x,
		point.y / source_size.y * image_rect.size.y
	)

#endregion
