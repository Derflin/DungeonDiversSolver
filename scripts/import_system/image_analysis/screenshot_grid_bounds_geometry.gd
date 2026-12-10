class_name ScreenshotGridBoundsGeometry
extends RefCounted


# Evaluates grid-aligned logical squares without requiring their four edges to be visible.
# Offscreen positions are extrapolated from the measured grid's first line and spacing.
const MIN_PLAYABLE_SIZE_CELLS: int = 5


#region Grid Geometry

## Validates a full logical square, including extrapolated offscreen edges.
## Requires an actual image intersection and at least one complete measured grid cell.
static func validate(result: ScreenshotGridResult, left: int, top: int, cell_count: int) -> Dictionary:
	if result == null or not result.has_valid_source() or not result.has_grid_geometry:
		return {"valid": false, "message": "Grid geometry is unavailable for calibration."}
	if cell_count < MIN_PLAYABLE_SIZE_CELLS:
		return {"valid": false, "message": "The square is smaller than the minimum playable map size."}
	
	var x_lines: PackedFloat32Array = result.evidence_vertical_lines_px
	var y_lines: PackedFloat32Array = result.evidence_horizontal_lines_px
	if x_lines.size() < 2 or y_lines.size() < 2 \
			or result.grid_spacing_px.x <= 0.0 or result.grid_spacing_px.y <= 0.0:
		return {"valid": false, "message": "The measured grid cannot be extrapolated."}
	
	var right: int = left + cell_count
	var bottom: int = top + cell_count
	
	# Require at least one complete cell bounded by measured grid lines.
	# A pixel-only overlap at the screenshot margin cannot establish a map alignment.
	var visible_left: int = maxi(0, left)
	var visible_top: int = maxi(0, top)
	var visible_right: int = mini(x_lines.size() - 1, right)
	var visible_bottom: int = mini(y_lines.size() - 1, bottom)
	var visible_columns: int = maxi(0, visible_right - visible_left)
	var visible_rows: int = maxi(0, visible_bottom - visible_top)
	var visible_cell_count: int = visible_columns * visible_rows
	if visible_cell_count < 1:
		return {
			"valid": false,
			"message": "The selected square must overlap at least one complete measured grid cell.",
		}
	
	var x_start_px: float = _grid_line_px(x_lines, result.grid_spacing_px.x, left)
	var x_end_px: float = _grid_line_px(x_lines, result.grid_spacing_px.x, right)
	var y_start_px: float = _grid_line_px(y_lines, result.grid_spacing_px.y, top)
	var y_end_px: float = _grid_line_px(y_lines, result.grid_spacing_px.y, bottom)
	var source_bounds := Rect2(
		Vector2(x_start_px, y_start_px),
		Vector2(x_end_px - x_start_px, y_end_px - y_start_px),
	)
	if not source_bounds.has_area():
		return {"valid": false, "message": "The grid lines do not form a positive-area square."}
	
	var source_rect := Rect2(Vector2.ZERO, Vector2(result.source_size))
	var visible_bounds: Rect2 = source_bounds.intersection(source_rect)
	if not visible_bounds.has_area():
		return {"valid": false, "message": "The selected square is entirely outside the screenshot."}
	
	var extends_beyond_grid: bool = (
		left < 0 or top < 0
		or right > x_lines.size() - 1 or bottom > y_lines.size() - 1
	)
	var touches_grid_limit: bool = (
		left == 0 or top == 0
		or right == x_lines.size() - 1 or bottom == y_lines.size() - 1
	)
	var extends_beyond_image: bool = (
		source_bounds.position.x < 0.0 or source_bounds.position.y < 0.0
		or source_bounds.end.x > float(result.source_size.x)
		or source_bounds.end.y > float(result.source_size.y)
	)
	
	var status_message: String = "Grid-aligned bounds are valid. Confirm Bounds accepts these coordinates."
	if extends_beyond_grid or extends_beyond_image:
		status_message = (
			"Part of the map is outside the measured screenshot. "
			+ "%d aligned cells remain visible; verify the inferred position before confirming."
		) % visible_cell_count
	elif touches_grid_limit:
		status_message = "The square touches the measured-grid edge. Verify the proposed playable bounds before confirming."
	
	return {
		"valid": true,
		"bounds": source_bounds,
		"visible_bounds_px": visible_bounds,
		"visible_grid_cells": Rect2i(
			Vector2i(visible_left, visible_top), Vector2i(visible_columns, visible_rows)
		),
		"visible_cell_count": visible_cell_count,
		"extends_beyond_measured_grid": extends_beyond_grid,
		"extends_beyond_image": extends_beyond_image,
		"touches_measured_grid_limit": touches_grid_limit,
		"provisional": extends_beyond_grid or extends_beyond_image or touches_grid_limit,
		"message": status_message,
	}


## Maps a measured or extrapolated grid-line index to source-image pixels.
static func _grid_line_px(lines: PackedFloat32Array, spacing: float, index: int) -> float:
	if index >= 0 and index < lines.size():
		return float(lines[index])
	return float(lines[0]) + float(index) * spacing

#endregion
