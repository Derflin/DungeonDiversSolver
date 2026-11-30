class_name ScreenshotBoundsSelection
extends RefCounted


# Describes an explicitly accepted, grid-aligned playable region without mutating analysis results.
var source_image_size: Vector2i = Vector2i.ZERO
var grid_origin: Vector2i = Vector2i.ZERO
var grid_size: Vector2i = Vector2i.ZERO
var source_bounds_px: Rect2 = Rect2()
var selection_source: String = "manual"
var was_provisional: bool = false
var confirmed_by_user: bool = false
