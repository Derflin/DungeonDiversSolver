class_name ScreenshotBoundsSelection
extends RefCounted


# Identifies the exact dialog session and image attempt that produced this acceptance.
var session_id: int = -1
var attempt_id: int = -1

# Accepted logical square. The controller checks identity, geometry and
# confirmed_by_user before resolving it as effective bounds.
var source_image_size: Vector2i = Vector2i.ZERO
var grid_origin: Vector2i = Vector2i.ZERO
var grid_size: Vector2i = Vector2i.ZERO
var source_bounds_px: Rect2 = Rect2()
var selection_source: String = "manual"
var was_provisional: bool = false
var confirmed_by_user: bool = false

# Measured-grid intersection of the accepted logical square, not a set of
# classified rooms. Pixel visibility and complete-cell visibility are distinct.
var visible_bounds_px: Rect2 = Rect2()
var visible_grid_cells: Rect2i = Rect2i()
var visible_cell_count: int = 0
var extends_beyond_image: bool = false
var extends_beyond_measured_grid: bool = false
