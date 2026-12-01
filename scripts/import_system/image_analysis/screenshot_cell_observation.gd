class_name ScreenshotCellObservation
extends RefCounted


## Distinguishes image coverage from an eventual room/empty classification.
enum Visibility {
	NOT_VISIBLE,
	PARTIALLY_VISIBLE,
	FULLY_VISIBLE,
}


## Recognition outcomes are reserved for 3A.2; 3A.1 never assigns one.
enum Occupancy {
	NOT_ANALYZED,
	ROOM,
	EMPTY,
	CHECKED_EMPTY,
	UNCERTAIN,
}


# Coordinates: map_cell is zero-based within the accepted playable square;
# measured_grid_cell is an index into the detected grid and may be negative.
var map_cell: Vector2i = Vector2i.ZERO
var measured_grid_cell: Vector2i = Vector2i.ZERO

# Full source-image rectangle and its actual visible intersection, in original
# source pixels. The full rectangle may extend outside the screenshot.
var source_rect_px: Rect2 = Rect2()
var visible_rect_px: Rect2 = Rect2()
var visible_area_ratio: float = 0.0
var visibility: Visibility = Visibility.NOT_VISIBLE

# Reserved for the occupancy classifier. Visibility is not an occupancy result;
# notably, NOT_VISIBLE is never equivalent to EMPTY.
var occupancy: Occupancy = Occupancy.NOT_ANALYZED
var occupancy_confidence: float = 0.0
var occupancy_evidence: Dictionary = {}


#region Visibility Queries

## Returns whether the screenshot includes any positive-area part of this cell.
## A partially visible cell may still contain too little data for classification.
func has_visible_pixels() -> bool:
	return visibility != Visibility.NOT_VISIBLE and visible_rect_px.has_area()


## Returns whether the entire logical cell is covered by source-image pixels.
func is_fully_visible() -> bool:
	return visibility == Visibility.FULLY_VISIBLE

#endregion
