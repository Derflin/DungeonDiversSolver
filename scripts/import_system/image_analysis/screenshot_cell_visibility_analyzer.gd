class_name ScreenshotCellVisibilityAnalyzer
extends RefCounted


# Treat only effectively complete pixel rectangles as fully visible. This small
# area tolerance covers floating-point alignment, not partially clipped tiles.
const FULL_VISIBILITY_RATIO: float = 0.9999


#region Visibility Analysis

## Builds a visibility-only record for every cell of validated effective bounds.
## No pixels are sampled and no room, empty, or checked status is assigned.
static func analyze(
	result: ScreenshotGridResult,
	bounds: ScreenshotEffectiveBounds
) -> ScreenshotCellGrid:
	if result == null or bounds == null or not result.has_valid_source() \
			or not result.has_grid_geometry or result.source_size != bounds.source_image_size:
		return null
	if bounds.grid_size.x <= 0 or bounds.grid_size.x != bounds.grid_size.y:
		return null
	
	# Revalidate the underlying geometry instead of trusting an old pixel rectangle.
	# Only the import session can decide whether this candidate was accepted.
	var validated: ScreenshotEffectiveBounds = ScreenshotEffectiveBounds.create(
		result, bounds.grid_origin, bounds.grid_size.x, bounds.source,
		bounds.session_id, bounds.attempt_id
	)
	if validated == null or not _same_rectangle(validated.source_bounds_px, bounds.source_bounds_px):
		return null
	
	var grid: ScreenshotCellGrid = ScreenshotCellGrid.create_for_bounds(validated)
	if grid == null:
		return null
	
	# Work in original-image pixels. A crop can contain partial cells whose grid
	# coordinates are valid even when their complete rectangles are offscreen.
	for y in range(bounds.grid_size.y):
		for x in range(bounds.grid_size.x):
			var map_cell := Vector2i(x, y)
			var full_rect: Rect2 = validated.get_source_cell_rect(result, map_cell)
			if not full_rect.has_area():
				return null
			var visible_rect: Rect2 = validated.get_visible_source_cell_rect(result, map_cell)
			var cell := ScreenshotCellObservation.new()
			cell.map_cell = map_cell
			cell.measured_grid_cell = validated.to_measured_grid_cell(map_cell)
			cell.source_rect_px = full_rect
			cell.visible_rect_px = visible_rect if visible_rect.has_area() else Rect2()
			cell.visible_area_ratio = _coverage_ratio(full_rect, cell.visible_rect_px)
			if cell.visible_area_ratio >= FULL_VISIBILITY_RATIO:
				cell.visibility = ScreenshotCellObservation.Visibility.FULLY_VISIBLE
			elif cell.visible_area_ratio > 0.0:
				cell.visibility = ScreenshotCellObservation.Visibility.PARTIALLY_VISIBLE
			else:
				cell.visibility = ScreenshotCellObservation.Visibility.NOT_VISIBLE
			if not grid.append_cell(cell):
				return null
	
	return grid if grid.is_complete() else null


## Returns the fraction of a complete logical cell covered by the image.
static func _coverage_ratio(full_rect: Rect2, visible_rect: Rect2) -> float:
	if not full_rect.has_area() or not visible_rect.has_area():
		return 0.0
	var full_area: float = full_rect.size.x * full_rect.size.y
	var visible_area: float = visible_rect.size.x * visible_rect.size.y
	return clampf(visible_area / full_area, 0.0, 1.0)


## Compares source-pixel bounds without requiring bit-identical float values.
static func _same_rectangle(first: Rect2, second: Rect2) -> bool:
	return first.position.distance_to(second.position) <= 0.01 \
		and first.size.distance_to(second.size) <= 0.01

#endregion
