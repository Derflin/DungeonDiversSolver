class_name ScreenshotEffectiveBounds
extends RefCounted


enum Source {
	AUTOMATIC_CONFIRMED,
	USER_ACCEPTED,
}


# Provenance: resolved bounds are either automatically confirmed or explicitly
# accepted in this exact session/image attempt. They are never merely suggestions.
var source: Source = Source.AUTOMATIC_CONFIRMED
var session_id: int = -1
var attempt_id: int = -1
var source_image_size: Vector2i = Vector2i.ZERO

# Full logical square. grid_origin uses measured-grid line/cell indices (possibly
# negative), while grid_size describes map-local cells starting at (0, 0).
# source_bounds_px may extend beyond the screenshot image rectangle.
var grid_origin: Vector2i = Vector2i.ZERO
var grid_size: Vector2i = Vector2i.ZERO
var source_bounds_px: Rect2 = Rect2()

# Visible intersection: source pixels, complete measured cells, and the same
# complete cells translated into map-local coordinates, respectively.
var visible_bounds_px: Rect2 = Rect2()
var visible_measured_grid_cells: Rect2i = Rect2i()
var visible_map_cells: Rect2i = Rect2i()
var visible_cell_count: int = 0

# Review/provenance notes. A formerly provisional candidate may be user-accepted;
# this flag describes the underlying geometry, not current acceptance status.
var was_provisional: bool = false
var extends_beyond_image: bool = false
var extends_beyond_measured_grid: bool = false


#region Geometry

## Constructs validated logical bounds without promoting the detector's confidence.
static func create(
	result: ScreenshotGridResult,
	origin: Vector2i,
	cell_count: int,
	selection_source: Source,
	current_session_id: int,
	current_attempt_id: int
) -> ScreenshotEffectiveBounds:
	var checked: Dictionary = ScreenshotGridBoundsGeometry.validate(
		result, origin.x, origin.y, cell_count
	)
	if not bool(checked.get("valid", false)):
		return null
	
	var bounds := ScreenshotEffectiveBounds.new()
	bounds.source = selection_source
	bounds.session_id = current_session_id
	bounds.attempt_id = current_attempt_id
	bounds.source_image_size = result.source_size
	bounds.grid_origin = origin
	bounds.grid_size = Vector2i(cell_count, cell_count)
	bounds.source_bounds_px = checked["bounds"]
	bounds.visible_bounds_px = checked["visible_bounds_px"]
	bounds.visible_measured_grid_cells = checked["visible_grid_cells"]
	bounds.visible_map_cells = Rect2i(
		bounds.visible_measured_grid_cells.position - origin,
		bounds.visible_measured_grid_cells.size
	)
	bounds.visible_cell_count = int(checked["visible_cell_count"])
	bounds.was_provisional = bool(checked.get("provisional", false))
	bounds.extends_beyond_image = bool(checked["extends_beyond_image"])
	bounds.extends_beyond_measured_grid = bool(checked["extends_beyond_measured_grid"])
	return bounds


## Converts one measured-grid cell index to a coordinate in the playable map.
func to_map_cell(measured_grid_cell: Vector2i) -> Vector2i:
	return measured_grid_cell - grid_origin


## Converts one playable-map cell coordinate to a measured-grid cell index.
func to_measured_grid_cell(map_cell: Vector2i) -> Vector2i:
	return map_cell + grid_origin


## Returns whether a map coordinate belongs to the complete logical square.
func contains_map_cell(map_cell: Vector2i) -> bool:
	return map_cell.x >= 0 and map_cell.y >= 0 \
		and map_cell.x < grid_size.x and map_cell.y < grid_size.y


## Returns whether a cell lies within the complete measured-cell intersection.
## Partially clipped image pixels require a separate visibility test in recognition.
func is_complete_measured_cell(map_cell: Vector2i) -> bool:
	return visible_map_cells.has_point(map_cell)


## Returns the complete source-pixel rectangle for one logical map cell.
## This geometry may extend outside the screenshot and must not be sampled blindly.
func get_source_cell_rect(result: ScreenshotGridResult, map_cell: Vector2i) -> Rect2:
	if not contains_map_cell(map_cell) or result == null:
		return Rect2()
	if result.source_size != source_image_size:
		return Rect2()
	var measured: Vector2i = to_measured_grid_cell(map_cell)
	var x_lines: PackedFloat32Array = result.evidence_vertical_lines_px
	var y_lines: PackedFloat32Array = result.evidence_horizontal_lines_px
	if x_lines.is_empty() or y_lines.is_empty():
		return Rect2()
	var top_left := Vector2(
		ScreenshotGridBoundsGeometry._grid_line_px(x_lines, result.grid_spacing_px.x, measured.x),
		ScreenshotGridBoundsGeometry._grid_line_px(y_lines, result.grid_spacing_px.y, measured.y)
	)
	var bottom_right := Vector2(
		ScreenshotGridBoundsGeometry._grid_line_px(x_lines, result.grid_spacing_px.x, measured.x + 1),
		ScreenshotGridBoundsGeometry._grid_line_px(y_lines, result.grid_spacing_px.y, measured.y + 1)
	)
	return Rect2(top_left, bottom_right - top_left)


## Clips a logical cell's pixel rectangle to the actual screenshot dimensions.
## An empty intersection denotes a cell with no image pixels, not an empty game cell.
func get_visible_source_cell_rect(result: ScreenshotGridResult, map_cell: Vector2i) -> Rect2:
	var full_rect: Rect2 = get_source_cell_rect(result, map_cell)
	if not full_rect.has_area():
		return Rect2()
	return full_rect.intersection(Rect2(Vector2.ZERO, Vector2(source_image_size)))

#endregion
