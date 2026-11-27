class_name ScreenshotGridResult
extends RefCounted


var source_size: Vector2i = Vector2i.ZERO
var status_message: String = "Grid geometry detection is not implemented yet."

var has_grid_geometry: bool = false
var grid_spacing_px: Vector2 = Vector2.ZERO
var grid_line_phase_px: Vector2 = Vector2.ZERO
var vertical_lines_px: PackedFloat32Array = PackedFloat32Array()
var horizontal_lines_px: PackedFloat32Array = PackedFloat32Array()
var grid_confidence: float = 0.0

# Store classified cell centers for screenshot-space boundary diagnostics.
# Each Vector4 stores (start_x, start_y, end_x, end_y) in source pixels.
var warm_grid_segments_px: PackedVector4Array = PackedVector4Array()
var red_grid_segments_px: PackedVector4Array = PackedVector4Array()

var has_playable_bounds: bool = false
var playable_bounds_px: Rect2 = Rect2()
var playable_grid_size: Vector2i = Vector2i.ZERO
var bounds_confidence: float = 0.0

var warnings: PackedStringArray = PackedStringArray()


#region Validation

## Returns whether the result describes a nonempty source image.
func has_valid_source() -> bool:
	return source_size.x > 0 and source_size.y > 0

#endregion
