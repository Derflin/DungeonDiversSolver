class_name ScreenshotImportPreviewOverlay
extends Control


# Restrained user-facing presentation. Detailed classification evidence stays in
# ScreenshotGridDebugOverlay and never modifies the source screenshot texture.
# Suggestions remain visually distinct from session-resolved effective bounds.
const GRID_COLOR: Color = Color(0.36, 0.73, 1.0, 0.46)
const PROPOSAL_COLOR: Color = Color(1.0, 0.78, 0.28, 0.94)
const ACCEPTED_COLOR: Color = Color(0.35, 0.95, 0.68, 0.98)
const OUTLINE_SHADOW: Color = Color(0.06, 0.08, 0.12, 0.94)
const OFFSCREEN_FILL: Color = Color(0.98, 0.78, 0.26, 0.08)


var _result: ScreenshotGridResult = null
var _effective_bounds: ScreenshotEffectiveBounds = null
var _suggested_bounds: Rect2 = Rect2()
var _has_suggestion: bool = false


#region Lifecycle

## Repaints on resize to keep source-image and overlay coordinates aligned.
func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


## Clears all overlays when the screenshot changes or the dialog closes.
func clear_preview() -> void:
	_result = null
	_effective_bounds = null
	_suggested_bounds = Rect2()
	_has_suggestion = false
	queue_redraw()


## Displays measured geometry and a provisional proposal without accepting it.
func set_analysis_result(result: ScreenshotGridResult) -> void:
	_result = result
	_suggested_bounds = Rect2()
	_has_suggestion = false
	if result != null:
		var proposal: Dictionary = _select_presentation_proposal(result)
		if bool(proposal.get("valid", false)):
			_suggested_bounds = proposal["bounds"]
			_has_suggestion = true
	queue_redraw()


## Replaces the proposal visually with the validated user/automatic selection.
func set_effective_bounds(bounds: ScreenshotEffectiveBounds) -> void:
	_effective_bounds = bounds
	queue_redraw()

#endregion


#region Presentation Candidates

## Mirrors the review dialog's preference for inferred offscreen candidates.
## This only chooses a display suggestion; it cannot confirm detector evidence.
static func _select_presentation_proposal(result: ScreenshotGridResult) -> Dictionary:
	if result == null or not result.has_grid_geometry:
		return {}
	
	if not result.has_playable_bounds:
		var three_edge: Dictionary = result.three_edge_inference
		if bool(three_edge.get("available", false)) and not bool(three_edge.get("fully_measured", true)):
			var three_proposal: Dictionary = _validate_inference(result, three_edge)
			if bool(three_proposal.get("valid", false)):
				return three_proposal
		var two_edge: Dictionary = result.two_edge_inference
		if bool(two_edge.get("available", false)):
			var two_proposal: Dictionary = _validate_inference(result, two_edge)
			if bool(two_proposal.get("valid", false)):
				return two_proposal
	
	# The current selected square remains visible if no stronger inferred review
	# default exists; it is not silently promoted to automatically confirmed.
	for candidate in result.square_fit_review_candidates:
		if bool(candidate.get("selected", false)):
			return ScreenshotGridBoundsGeometry.validate(
				result, int(candidate.get("left", 0)), int(candidate.get("top", 0)),
				int(candidate.get("cell_count", 0))
			)
	if result.has_playable_candidate:
		return {"valid": true, "bounds": result.candidate_playable_bounds_px}
	return {}


## Validates a stored inference before allowing it to appear as a proposal.
static func _validate_inference(result: ScreenshotGridResult, inference: Dictionary) -> Dictionary:
	return ScreenshotGridBoundsGeometry.validate(
		result, int(inference.get("left", 0)), int(inference.get("top", 0)),
		int(inference.get("cell_count", 0))
	)

#endregion


#region Drawing

## Draws a subtle measured grid and only genuine visible edges of the square.
func _draw() -> void:
	if _result == null or not _result.has_valid_source() or not _result.has_grid_geometry:
		return
	var texture_rect: TextureRect = get_parent() as TextureRect
	if texture_rect == null or texture_rect.texture == null:
		return
	var texture_size: Vector2 = texture_rect.texture.get_size()
	var source_size: Vector2 = Vector2(_result.source_size)
	if texture_size.x <= 0.0 or texture_size.y <= 0.0 or size.x <= 0.0 or size.y <= 0.0:
		return
	var display_scale: float = minf(size.x / texture_size.x, size.y / texture_size.y)
	var displayed_size: Vector2 = texture_size * display_scale
	var image_rect := Rect2((size - displayed_size) * 0.5, displayed_size)
	
	var focus_rect: Rect2 = Rect2(Vector2.ZERO, source_size)
	if _effective_bounds != null:
		focus_rect = _effective_bounds.source_bounds_px.intersection(focus_rect)
	elif _has_suggestion:
		focus_rect = _suggested_bounds.intersection(focus_rect)
	
	if focus_rect.has_area():
		_draw_clipped_grid(image_rect, source_size, focus_rect)
	
	if _effective_bounds != null:
		_draw_source_square(_effective_bounds.source_bounds_px, image_rect, source_size, ACCEPTED_COLOR, false)
	elif _has_suggestion:
		_draw_source_square(_suggested_bounds, image_rect, source_size, PROPOSAL_COLOR, true)


## Restricts grid lines to the current playable proposal after bounds detection.
func _draw_clipped_grid(image_rect: Rect2, source_size: Vector2, clip_rect: Rect2) -> void:
	for x_px in _result.evidence_vertical_lines_px:
		if x_px < clip_rect.position.x or x_px > clip_rect.end.x:
			continue
		_draw_edge(Vector2(x_px, clip_rect.position.y), Vector2(x_px, clip_rect.end.y), image_rect, source_size, GRID_COLOR, false, 1.0)
	for y_px in _result.evidence_horizontal_lines_px:
		if y_px < clip_rect.position.y or y_px > clip_rect.end.y:
			continue
		_draw_edge(Vector2(clip_rect.position.x, y_px), Vector2(clip_rect.end.x, y_px), image_rect, source_size, GRID_COLOR, false, 1.0)


## Draws only true sides inside the source image, never a fake crop-border edge.
func _draw_source_square(bounds: Rect2, image_rect: Rect2, source_size: Vector2, color: Color, dashed: bool) -> void:
	var crop: Rect2 = bounds.intersection(Rect2(Vector2.ZERO, source_size))
	if not crop.has_area():
		return
	if bounds.position != crop.position or bounds.end != crop.end:
		var top_left: Vector2 = _to_local(crop.position, image_rect, source_size)
		var bottom_right: Vector2 = _to_local(crop.end, image_rect, source_size)
		var fill_color: Color = OFFSCREEN_FILL if dashed else Color(ACCEPTED_COLOR, 0.09)
		draw_rect(Rect2(top_left, bottom_right - top_left), fill_color, true)
	
	var x_min: float = maxf(0.0, bounds.position.x)
	var x_max: float = minf(source_size.x, bounds.end.x)
	var y_min: float = maxf(0.0, bounds.position.y)
	var y_max: float = minf(source_size.y, bounds.end.y)
	if x_min >= x_max or y_min >= y_max:
		return
	
	if bounds.position.x >= 0.0 and bounds.position.x <= source_size.x:
		_draw_edge(Vector2(bounds.position.x, y_min), Vector2(bounds.position.x, y_max), image_rect, source_size, color, dashed, 3.0)
	if bounds.end.x >= 0.0 and bounds.end.x <= source_size.x:
		_draw_edge(Vector2(bounds.end.x, y_min), Vector2(bounds.end.x, y_max), image_rect, source_size, color, dashed, 3.0)
	if bounds.position.y >= 0.0 and bounds.position.y <= source_size.y:
		_draw_edge(Vector2(x_min, bounds.position.y), Vector2(x_max, bounds.position.y), image_rect, source_size, color, dashed, 3.0)
	if bounds.end.y >= 0.0 and bounds.end.y <= source_size.y:
		_draw_edge(Vector2(x_min, bounds.end.y), Vector2(x_max, bounds.end.y), image_rect, source_size, color, dashed, 3.0)


## Draws one source-aligned line with a shadow for thicker highlighted edges.
func _draw_edge(first: Vector2, last: Vector2, image_rect: Rect2, source_size: Vector2, color: Color, dashed: bool, width: float) -> void:
	var start: Vector2 = _to_local(first, image_rect, source_size)
	var finish: Vector2 = _to_local(last, image_rect, source_size)
	if width > 1.0:
		if dashed:
			draw_dashed_line(start, finish, OUTLINE_SHADOW, width + 3.0, 9.0)
		else:
			draw_line(start, finish, OUTLINE_SHADOW, width + 3.0)
	if dashed:
		draw_dashed_line(start, finish, color, width, 9.0)
	else:
		draw_line(start, finish, color, width)


## Maps a full-resolution source pixel into the displayed texture rectangle.
func _to_local(point: Vector2, image_rect: Rect2, source_size: Vector2) -> Vector2:
	return image_rect.position + Vector2(
		point.x / source_size.x * image_rect.size.x,
		point.y / source_size.y * image_rect.size.y
	)

#endregion
