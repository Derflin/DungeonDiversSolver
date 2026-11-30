class_name ScreenshotBoundsSelection
extends RefCounted


# Identifies the exact dialog session and image attempt that produced this acceptance.
var session_id: int = -1
var attempt_id: int = -1

# Describes an explicitly accepted, grid-aligned playable region without mutating analysis results.
var source_image_size: Vector2i = Vector2i.ZERO
var grid_origin: Vector2i = Vector2i.ZERO
var grid_size: Vector2i = Vector2i.ZERO
var source_bounds_px: Rect2 = Rect2()
var selection_source: String = "manual"
var was_provisional: bool = false
var confirmed_by_user: bool = false

# Measured portion of the logical square; room analysis must not sample outside it.
var visible_bounds_px: Rect2 = Rect2()
var visible_grid_cells: Rect2i = Rect2i()
var visible_cell_count: int = 0
var extends_beyond_image: bool = false
var extends_beyond_measured_grid: bool = false
