class_name ScreenshotBoundsReviewOverlay
extends Control


# Drawn image-space boundaries are clipped to visible edge segments only;
# offscreen logical edges must not be replaced with artificial crop borders.
const GRID_COLOR: Color = Color(0.33, 0.72, 1.0, 0.58)
const DRAFT_COLOR: Color = Color(0.95, 0.85, 0.30, 1.0)
const ALTERNATIVE_COLOR: Color = Color(0.98, 0.98, 0.98, 0.62)
const OUTLINE_SHADOW: Color = Color(0.05, 0.07, 0.11, 0.95)


var _result: ScreenshotGridResult = null
var _draft_bounds: Rect2 = Rect2()
var _alternative_bounds: Rect2 = Rect2()
var _has_draft: bool = false
var _has_alternative: bool = false


#region Initialization

## Redraws source-aligned boundaries whenever the preview changes size.
func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)

#endregion


#region Preview Data

## Initializes the image-space grid measurements displayed over the screenshot.
func set_result(result: ScreenshotGridResult) -> void:
	_result = result
	clear_bounds()


## Updates the editable bounds and an optional comparison candidate.
func set_bounds(draft_bounds: Rect2, alternative_bounds: Rect2, show_alternative: bool) -> void:
	_draft_bounds = draft_bounds
	_alternative_bounds = alternative_bounds
	_has_draft = draft_bounds.size.x > 0.0 and draft_bounds.size.y > 0.0
	_has_alternative = show_alternative and alternative_bounds.size.x > 0.0 and alternative_bounds.size.y > 0.0
	queue_redraw()


## Removes editable bounds without discarding the source grid measurements.
func clear_bounds() -> void:
	_has_draft = false
	_has_alternative = false
	_draft_bounds = Rect2()
	_alternative_bounds = Rect2()
	queue_redraw()

#endregion


#region Drawing

## Draws a source-aligned grid and independently styled candidate boundaries.
func _draw() -> void:
	if _result == null or not _result.has_valid_source():
		return
	var texture_rect: TextureRect = get_parent() as TextureRect
	if texture_rect == null or texture_rect.texture == null:
		return
	var texture_size: Vector2 = texture_rect.texture.get_size()
	if texture_size.x <= 0.0 or texture_size.y <= 0.0 or size.x <= 0.0 or size.y <= 0.0:
		return
	var drawn_scale: float = minf(size.x / texture_size.x, size.y / texture_size.y)
	var drawn_size: Vector2 = texture_size * drawn_scale
	var image_rect := Rect2((size - drawn_size) * 0.5, drawn_size)
	var source_size: Vector2 = Vector2(_result.source_size)
	
	# Keep the independent grid visible while the user edits the proposed region.
	for x_px in _result.evidence_vertical_lines_px:
		var first: Vector2 = _to_local(Vector2(x_px, 0.0), image_rect, source_size)
		var last: Vector2 = _to_local(Vector2(x_px, source_size.y), image_rect, source_size)
		draw_line(first, last, GRID_COLOR, 1.0)
	for y_px in _result.evidence_horizontal_lines_px:
		var first: Vector2 = _to_local(Vector2(0.0, y_px), image_rect, source_size)
		var last: Vector2 = _to_local(Vector2(source_size.x, y_px), image_rect, source_size)
		draw_line(first, last, GRID_COLOR, 1.0)
	
	if _has_alternative and (not _has_draft or _alternative_bounds != _draft_bounds):
		_draw_source_rect(_alternative_bounds, image_rect, source_size, ALTERNATIVE_COLOR, true)
	if _has_draft:
		_draw_source_rect(_draft_bounds, image_rect, source_size, DRAFT_COLOR, false)


## Draws only the true rectangle edges visible in the screenshot, not artificial crop borders.
func _draw_source_rect(bounds: Rect2, image_rect: Rect2, source_size: Vector2, color: Color, dashed: bool) -> void:
	var crop: Rect2 = bounds.intersection(Rect2(Vector2.ZERO, source_size))
	if not crop.has_area():
		return
	
	# A subtle fill identifies a valid partially visible selection even if all
	# four logical sides are beyond the screenshot's viewport.
	if not dashed and (bounds.position != crop.position or bounds.end != crop.end):
		var fill_top_left: Vector2 = _to_local(crop.position, image_rect, source_size)
		var fill_bottom_right: Vector2 = _to_local(crop.end, image_rect, source_size)
		draw_rect(Rect2(fill_top_left, fill_bottom_right - fill_top_left), Color(color, 0.10), true)
	
	var x_min: float = maxf(0.0, bounds.position.x)
	var x_max: float = minf(source_size.x, bounds.end.x)
	var y_min: float = maxf(0.0, bounds.position.y)
	var y_max: float = minf(source_size.y, bounds.end.y)
	if x_min >= x_max or y_min >= y_max:
		return
	
	# Draw source-defined sides only where they actually cross the image.
	if bounds.position.x >= 0.0 and bounds.position.x <= source_size.x:
		_draw_clipped_edge(Vector2(bounds.position.x, y_min), Vector2(bounds.position.x, y_max), image_rect, source_size, color, dashed)
	if bounds.end.x >= 0.0 and bounds.end.x <= source_size.x:
		_draw_clipped_edge(Vector2(bounds.end.x, y_min), Vector2(bounds.end.x, y_max), image_rect, source_size, color, dashed)
	if bounds.position.y >= 0.0 and bounds.position.y <= source_size.y:
		_draw_clipped_edge(Vector2(x_min, bounds.position.y), Vector2(x_max, bounds.position.y), image_rect, source_size, color, dashed)
	if bounds.end.y >= 0.0 and bounds.end.y <= source_size.y:
		_draw_clipped_edge(Vector2(x_min, bounds.end.y), Vector2(x_max, bounds.end.y), image_rect, source_size, color, dashed)


## Draws a clipped source-image edge with the selected or reference outline style.
func _draw_clipped_edge(start: Vector2, end: Vector2, image_rect: Rect2, source_size: Vector2, color: Color, dashed: bool) -> void:
	var local_start: Vector2 = _to_local(start, image_rect, source_size)
	var local_end: Vector2 = _to_local(end, image_rect, source_size)
	if dashed:
		draw_dashed_line(local_start, local_end, OUTLINE_SHADOW, 4.0, 9.0)
		draw_dashed_line(local_start, local_end, color, 2.0, 9.0)
	else:
		draw_line(local_start, local_end, OUTLINE_SHADOW, 6.0)
		draw_line(local_start, local_end, color, 3.0)


## Maps full-resolution screenshot coordinates to the displayed texture region.
func _to_local(point: Vector2, image_rect: Rect2, source_size: Vector2) -> Vector2:
	return image_rect.position + Vector2(
		point.x / source_size.x * image_rect.size.x,
		point.y / source_size.y * image_rect.size.y,
	)

#endregion
