class_name ScreenshotCellGrid
extends RefCounted


# An attempt-scoped, complete logical map. The original source image and its
# detector result remain in ScreenshotImportSession; this class stores cell data.
var session_id: int = -1
var attempt_id: int = -1
var source_image_size: Vector2i = Vector2i.ZERO
var grid_origin: Vector2i = Vector2i.ZERO
var grid_size: Vector2i = Vector2i.ZERO
var source_bounds_px: Rect2 = Rect2()

# One record per logical map cell, stored row-first (x varies fastest).
# The container is populated once by ScreenshotCellVisibilityAnalyzer.
var _cells: Array[ScreenshotCellObservation] = []

# Shared-edge measurements are attempt-scoped observations, not occupancy
# decisions. Their canonical order is vertical row-first, then horizontal.
var _shared_edges: Array[ScreenshotSharedEdgeObservation] = []


#region Construction

## Copies an already validated effective-bounds snapshot into the new cell grid.
static func create_for_bounds(bounds: ScreenshotEffectiveBounds) -> ScreenshotCellGrid:
	if bounds == null or bounds.grid_size.x <= 0 or bounds.grid_size.y <= 0:
		return null
	
	var grid := ScreenshotCellGrid.new()
	grid.session_id = bounds.session_id
	grid.attempt_id = bounds.attempt_id
	grid.source_image_size = bounds.source_image_size
	grid.grid_origin = bounds.grid_origin
	grid.grid_size = bounds.grid_size
	grid.source_bounds_px = bounds.source_bounds_px
	return grid


## Appends the next cell in row-major order; used only while building the grid.
func append_cell(cell: ScreenshotCellObservation) -> bool:
	if cell == null or _cells.size() >= grid_size.x * grid_size.y:
		return false
	var index: int = _cells.size()
	var expected := Vector2i(index % grid_size.x, floori(float(index) / float(grid_size.x)))
	if cell.map_cell != expected or cell.measured_grid_cell != expected + grid_origin:
		return false
	_cells.append(cell)
	return true


## Returns whether all logical map cells have a visibility record.
func is_complete() -> bool:
	return grid_size.x > 0 and grid_size.y > 0 \
		and _cells.size() == grid_size.x * grid_size.y

#endregion


#region Shared-Edge Evidence

## Clears all shared-edge observations without modifying occupancy results.
func clear_shared_edges() -> void:
	_shared_edges.clear()


## Appends a measurement only at the expected canonical edge position.
func append_shared_edge(edge: ScreenshotSharedEdgeObservation) -> bool:
	if edge == null or not is_complete():
		return false
	var vertical_total: int = (grid_size.x - 1) * grid_size.y
	var index: int = _shared_edges.size()
	var expected_a: Vector2i
	var expected_b: Vector2i
	var expected_axis: int
	if index < vertical_total:
		var width: int = grid_size.x - 1
		if width <= 0:
			return false
		expected_a = Vector2i(index % width, floori(float(index) / float(width)))
		expected_b = expected_a + Vector2i.RIGHT
		expected_axis = ScreenshotSharedEdgeObservation.EdgeOrientation.VERTICAL
	else:
		var height_index: int = index - vertical_total
		if height_index >= grid_size.x * (grid_size.y - 1):
			return false
		expected_a = Vector2i(height_index % grid_size.x, floori(float(height_index) / float(grid_size.x)))
		expected_b = expected_a + Vector2i.DOWN
		expected_axis = ScreenshotSharedEdgeObservation.EdgeOrientation.HORIZONTAL
	if edge.orientation != expected_axis or edge.cell_a != expected_a or edge.cell_b != expected_b:
		return false
	_shared_edges.append(edge)
	return true


## Returns a shallow list of each canonical edge once; edge objects remain shared.
func get_shared_edges() -> Array[ScreenshotSharedEdgeObservation]:
	return _shared_edges.duplicate()


## Reports whether every internal shared edge has been recorded, including offscreen edges.
func has_complete_shared_edges() -> bool:
	return is_complete() and _shared_edges.size() == \
		(grid_size.x - 1) * grid_size.y + grid_size.x * (grid_size.y - 1)


## Returns the existing measurements touching one logical cell, never inferred labels.
func get_shared_edges_for_cell(map_cell: Vector2i) -> Array[ScreenshotSharedEdgeObservation]:
	var edges: Array[ScreenshotSharedEdgeObservation] = []
	if get_cell(map_cell) == null:
		return edges
	for edge in _shared_edges:
		if edge.cell_a == map_cell or edge.cell_b == map_cell:
			edges.append(edge)
	return edges


## Returns aggregate measurement states for diagnostics; unavailable is not empty.
func get_shared_edge_counts() -> Dictionary:
	var counts: Dictionary = {
		"total": _shared_edges.size(),
		"dark_band": 0,
		"bridge_candidate": 0,
		"no_clear_structure": 0,
		"partial_dark_band": 0,
		"ambiguous": 0,
		"unavailable": 0,
	}
	for edge in _shared_edges:
		match edge.state:
			ScreenshotSharedEdgeObservation.EvidenceState.DARK_BAND_OBSERVED:
				counts["dark_band"] += 1
			ScreenshotSharedEdgeObservation.EvidenceState.BRIDGE_CANDIDATE:
				counts["bridge_candidate"] += 1
			ScreenshotSharedEdgeObservation.EvidenceState.NO_CLEAR_STRUCTURE:
				counts["no_clear_structure"] += 1
			ScreenshotSharedEdgeObservation.EvidenceState.PARTIAL_DARK_BAND:
				counts["partial_dark_band"] += 1
			ScreenshotSharedEdgeObservation.EvidenceState.AMBIGUOUS:
				counts["ambiguous"] += 1
			_:
				counts["unavailable"] += 1
	return counts

#endregion


#region Cell Queries

## Returns one cell by zero-based map coordinate, or null when out of bounds.
func get_cell(map_cell: Vector2i) -> ScreenshotCellObservation:
	if map_cell.x < 0 or map_cell.y < 0 \
			or map_cell.x >= grid_size.x or map_cell.y >= grid_size.y:
		return null
	var index: int = map_cell.y * grid_size.x + map_cell.x
	if index >= _cells.size():
		return null
	return _cells[index]


## Returns a shallow copy of the row-major list; cell records remain shared.
func get_cells() -> Array[ScreenshotCellObservation]:
	return _cells.duplicate()


## Returns the total number of logical map cells, including offscreen cells.
func get_cell_count() -> int:
	return _cells.size()


## Counts source-image coverage without claiming any occupancy recognition.
func get_visibility_counts() -> Dictionary:
	var counts: Dictionary = {
		"fully_visible": 0,
		"partially_visible": 0,
		"not_visible": 0,
	}
	for cell in _cells:
		match cell.visibility:
			ScreenshotCellObservation.Visibility.FULLY_VISIBLE:
				counts["fully_visible"] += 1
			ScreenshotCellObservation.Visibility.PARTIALLY_VISIBLE:
				counts["partially_visible"] += 1
			_:
				counts["not_visible"] += 1
	return counts


## Counts classification outcomes independently of geometric visibility.
## NOT_ANALYZED includes deliberately skipped offscreen cells.
func get_occupancy_counts() -> Dictionary:
	var counts: Dictionary = {
		"room": 0,
		"empty": 0,
		"checked_empty": 0,
		"uncertain": 0,
		"not_analyzed": 0,
	}
	for cell in _cells:
		match cell.occupancy:
			ScreenshotCellObservation.Occupancy.ROOM:
				counts["room"] += 1
			ScreenshotCellObservation.Occupancy.EMPTY:
				counts["empty"] += 1
			ScreenshotCellObservation.Occupancy.CHECKED_EMPTY:
				counts["checked_empty"] += 1
			ScreenshotCellObservation.Occupancy.UNCERTAIN:
				counts["uncertain"] += 1
			_:
				counts["not_analyzed"] += 1
	return counts


## Checks that this grid belongs to the exact accepted screenshot attempt.
func matches_bounds(bounds: ScreenshotEffectiveBounds) -> bool:
	if bounds == null:
		return false
	return session_id == bounds.session_id and attempt_id == bounds.attempt_id \
		and source_image_size == bounds.source_image_size \
		and grid_origin == bounds.grid_origin and grid_size == bounds.grid_size \
		and source_bounds_px.position.distance_to(bounds.source_bounds_px.position) <= 0.01 \
		and source_bounds_px.size.distance_to(bounds.source_bounds_px.size) <= 0.01 \
		and is_complete()

#endregion
