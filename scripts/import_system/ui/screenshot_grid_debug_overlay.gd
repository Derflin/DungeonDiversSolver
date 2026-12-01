class_name ScreenshotGridDebugOverlay
extends Control


# Development-only evidence view. The normal screenshot preview uses a
# separate lightweight overlay; these colors never affect classification.
const IMAGE_FRAME_COLOR: Color = Color(0.29, 0.87, 0.80, 0.95)
const GRID_LINE_COLOR: Color = Color(0.33, 0.72, 1.0, 0.80)
const PLAYABLE_BOUNDS_COLOR: Color = Color(0.30, 1.0, 0.60, 1.0)
const CANDIDATE_BOUNDS_COLOR: Color = Color(1.0, 1.0, 1.0, 1.0)
const BOUNDS_SHADOW_COLOR: Color = Color(0.07, 0.08, 0.12, 0.95)
const WARM_LINE_EVIDENCE_COLOR: Color = Color(1.0, 0.85, 0.30, 0.95)
const RED_LINE_EVIDENCE_COLOR: Color = Color(1.0, 0.28, 0.30, 0.90)
const SHOW_LINE_EVIDENCE: bool = true
# Coral dashes are tentative low-contrast red evidence, not confirmed red segments.
const TENTATIVE_DIM_RED_COLOR: Color = Color(1.0, 0.58, 0.41, 0.86)
const SHOW_TENTATIVE_DIM_RED: bool = true
# Magenta dashes flag amber segments with contradictory faint-red evidence.
const AMBER_RED_CONFLICT_COLOR: Color = Color(1.0, 0.26, 0.68, 0.95)
const SHOW_AMBER_RED_CONFLICTS: bool = true
const TRANSITION_HYPOTHESIS_COLOR: Color = Color(0.47, 1.0, 0.67, 0.90)
const SHOW_TRANSITION_HYPOTHESES: bool = true
const SHOW_FULL_TRANSITION_SPANS: bool = true
# Full proposed edges: bright mint = supported; faint mint = inferred; orange = coherent conflict.
const FULL_SPAN_INFERRED_COLOR: Color = Color(0.55, 0.90, 0.72, 0.35)
const FULL_SPAN_CONTRADICTED_COLOR: Color = Color(1.0, 0.58, 0.32, 0.88)
# Offset only the rendered marker so it remains visible above the square outline.
const TRANSITION_MARKER_OFFSET_PX: float = 7.0
const STRIPED_CELL_OUTLINE_COLOR: Color = Color(0.92, 0.36, 1.0, 0.95)
const STRIPED_CELL_FILL_COLOR: Color = Color(0.92, 0.36, 1.0, 0.10)
const SUSPECTED_STRIPED_CELL_OUTLINE_COLOR: Color = Color(0.75, 0.55, 1.0, 0.55)


var _result: ScreenshotGridResult = null


#region Initialization

## Keeps the diagnostic overlay aligned with the screenshot when resized.
func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)
	visible = false

#endregion


#region Result Display

## Displays image-space diagnostic measurements over the screenshot preview.
func set_result(result: ScreenshotGridResult) -> void:
	_result = result
	visible = _result != null and _result.has_valid_source()
	queue_redraw()


## Removes diagnostic measurements from the screenshot preview.
func clear_result() -> void:
	_result = null
	visible = false
	queue_redraw()

#endregion


#region Diagnostic Drawing

## Draws the preview image boundary and any available grid analysis measurements.
func _draw() -> void:
	if _result == null or not _result.has_valid_source():
		return
	
	# Match the centered, aspect-preserving stretch mode of the parent TextureRect.
	var preview_texture: TextureRect = get_parent() as TextureRect
	if preview_texture == null or preview_texture.texture == null:
		return
	
	var texture_size: Vector2 = preview_texture.texture.get_size()
	var source_size: Vector2 = Vector2(_result.source_size)
	if texture_size.x <= 0.0 or texture_size.y <= 0.0 or size.x <= 0.0 or size.y <= 0.0:
		return
	
	var display_scale: float = minf(size.x / texture_size.x, size.y / texture_size.y)
	var displayed_size: Vector2 = texture_size * display_scale
	var image_rect := Rect2((size - displayed_size) * 0.5, displayed_size)
	
	# Outline the displayed source image, not the playable map boundary.
	draw_rect(image_rect.grow(-1.0), IMAGE_FRAME_COLOR, false, 1.5)
	
	# Draw candidate grid lines using positions measured in full-resolution pixels.
	if _result.has_grid_geometry:
		for x_px in _result.vertical_lines_px:
			var start_point := _source_to_local(Vector2(x_px, 0.0), image_rect, source_size)
			var end_point := _source_to_local(Vector2(x_px, source_size.y), image_rect, source_size)
			draw_line(start_point, end_point, GRID_LINE_COLOR, 1.0)
		
		for y_px in _result.horizontal_lines_px:
			var start_point := _source_to_local(Vector2(0.0, y_px), image_rect, source_size)
			var end_point := _source_to_local(Vector2(source_size.x, y_px), image_rect, source_size)
			draw_line(start_point, end_point, GRID_LINE_COLOR, 1.0)
	
	# Draw verified line colors with opacity proportional to their measured confidence.
	if SHOW_LINE_EVIDENCE:
		for evidence in _result.segment_evidence:
			var state: int = int(evidence["state"])
			if state == 0:
				continue
			
			var segment: Vector4 = evidence["source_segment"]
			var start_point := _source_to_local(Vector2(segment.x, segment.y), image_rect, source_size)
			var end_point := _source_to_local(Vector2(segment.z, segment.w), image_rect, source_size)
			var confidence: float = clampf(float(evidence["confidence"]), 0.0, 1.0)
			var evidence_color: Color = (
				WARM_LINE_EVIDENCE_COLOR if state > 0 else RED_LINE_EVIDENCE_COLOR
			)
			evidence_color.a = lerpf(0.35, 0.95, confidence)
			draw_line(start_point, end_point, evidence_color, 2.0)
	
	# Show coherently supported faint red *candidates* without changing verified colors.
	if SHOW_TENTATIVE_DIM_RED:
		for evidence in _result.tentative_dim_red_evidence:
			var segment: Vector4 = evidence["source_segment"]
			var start_point := _source_to_local(Vector2(segment.x, segment.y), image_rect, source_size)
			var end_point := _source_to_local(Vector2(segment.z, segment.w), image_rect, source_size)
			var color: Color = TENTATIVE_DIM_RED_COLOR
			color.a = lerpf(0.45, 0.88, float(evidence["score"]))
			draw_dashed_line(start_point, end_point, color, 2.0, 6.0)
	
	# Highlight independently observed red evidence contradicting an amber label.
	# Do not redraw these as confirmed red or hide the original amber classification.
	if SHOW_AMBER_RED_CONFLICTS:
		for evidence in _result.tentative_warm_red_conflicts:
			var segment: Vector4 = evidence["source_segment"]
			var start_point := _source_to_local(Vector2(segment.x, segment.y), image_rect, source_size)
			var end_point := _source_to_local(Vector2(segment.z, segment.w), image_rect, source_size)
			var color: Color = AMBER_RED_CONFLICT_COLOR
			color.a = lerpf(0.55, 0.95, float(evidence["score"]))
			# Dark underlay keeps conflicts visible over the existing yellow highlight.
			draw_dashed_line(start_point, end_point, BOUNDS_SHADOW_COLOR, 4.5, 5.0)
			draw_dashed_line(start_point, end_point, color, 2.5, 5.0)
	
	# Outline verified striped cells independently from their surrounding grid-line evidence.
	for evidence in _result.striped_cell_evidence:
		var source_rect: Rect2 = evidence["source_rect"]
		var top_left := _source_to_local(source_rect.position, image_rect, source_size)
		var bottom_right := _source_to_local(source_rect.end, image_rect, source_size)
		var cell_rect := Rect2(top_left, bottom_right - top_left).grow(-1.5)
		draw_rect(cell_rect, STRIPED_CELL_FILL_COLOR, true)
		draw_rect(cell_rect, STRIPED_CELL_OUTLINE_COLOR, false, 1.5)
	
	# Outline suspected markings more faintly to distinguish them from verified stripes.
	for evidence in _result.suspected_striped_cell_evidence:
		var source_rect: Rect2 = evidence["source_rect"]
		var top_left := _source_to_local(source_rect.position, image_rect, source_size)
		var bottom_right := _source_to_local(source_rect.end, image_rect, source_size)
		var cell_rect := Rect2(top_left, bottom_right - top_left).grow(-2.0)
		draw_rect(cell_rect, SUSPECTED_STRIPED_CELL_OUTLINE_COLOR, false, 1.0)
	
	# Display unresolved candidate bounds as dashed lines, never as a confirmed rectangle.
	if _result.has_playable_candidate and not _result.has_playable_bounds:
		var candidate_rect: Rect2 = _result.candidate_playable_bounds_px
		var top_left := _source_to_local(candidate_rect.position, image_rect, source_size)
		var bottom_right := _source_to_local(candidate_rect.end, image_rect, source_size)
		_draw_dashed_bounds(Rect2(top_left, bottom_right - top_left), CANDIDATE_BOUNDS_COLOR)
	
	# Outline playable map bounds only when the detector explicitly resolves them.
	if _result.has_playable_bounds:
		var top_left := _source_to_local(_result.playable_bounds_px.position, image_rect, source_size)
		var bottom_right := _source_to_local(_result.playable_bounds_px.end, image_rect, source_size)
		var bounds_rect := Rect2(top_left, bottom_right - top_left)
		draw_rect(bounds_rect, BOUNDS_SHADOW_COLOR, false, 6.0)
		draw_rect(bounds_rect, PLAYABLE_BOUNDS_COLOR, false, 3.0)
	
	# Draw hypotheses last, above the square outlines, to expose coincident grid lines.
	if SHOW_TRANSITION_HYPOTHESES:
		_draw_transition_hypotheses(image_rect, source_size)


## Draws corner-to-corner diagnostic spans when available; otherwise preserves partial markers.
func _draw_transition_hypotheses(image_rect: Rect2, source_size: Vector2) -> void:
	var full_span_sides: Dictionary = {}
	if SHOW_FULL_TRANSITION_SPANS:
		for span in _result.transition_full_span_evidence:
			full_span_sides[int(span["side"])] = true
			_draw_full_transition_span(span, image_rect, source_size)
	
	# Missing perpendicular transitions cannot safely determine a full side's endpoints.
	for hypothesis in _result.boundary_hypotheses:
		if int(hypothesis["rank"]) != 1 or full_span_sides.has(int(hypothesis["side"])):
			continue
		var segment: Vector4 = hypothesis["source_segment"]
		var start_point: Vector2 = _source_to_local(Vector2(segment.x, segment.y), image_rect, source_size)
		var end_point: Vector2 = _source_to_local(Vector2(segment.z, segment.w), image_rect, source_size)
		var offset: Vector2 = _transition_marker_offset(int(hypothesis["side"]))
		var color: Color = TRANSITION_HYPOTHESIS_COLOR
		color.a = clampf(float(hypothesis["score"]), 0.40, 1.0)
		draw_line(start_point, end_point, color, 1.0)
		draw_dashed_line(start_point + offset, end_point + offset, BOUNDS_SHADOW_COLOR, 5.0, 5.0)
		draw_dashed_line(start_point + offset, end_point + offset, color, 2.5, 5.0)
		draw_line(start_point, start_point + offset, color, 1.0)
		draw_line(end_point, end_point + offset, color, 1.0)


## Draws measured bands and explicitly marks gaps inferred from the perpendicular sides.
func _draw_full_transition_span(span: Dictionary, image_rect: Rect2, source_size: Vector2) -> void:
	var offset: Vector2 = _transition_marker_offset(int(span["side"]))
	var complete_segment: Vector4 = span["source_segment"]
	var full_start: Vector2 = _source_to_local(
		Vector2(complete_segment.x, complete_segment.y), image_rect, source_size
	)
	var full_end: Vector2 = _source_to_local(
		Vector2(complete_segment.z, complete_segment.w), image_rect, source_size
	)
	# This thin baseline is a *hypothesis* connecting inferred corners, not confirmed evidence.
	draw_line(full_start, full_end, FULL_SPAN_INFERRED_COLOR, 1.0)
	for band in span["bands"]:
		var segment: Vector4 = band["source_segment"]
		var start_point: Vector2 = _source_to_local(
			Vector2(segment.x, segment.y), image_rect, source_size
		) + offset
		var end_point: Vector2 = _source_to_local(
			Vector2(segment.z, segment.w), image_rect, source_size
		) + offset
		match int(band["status"]):
			1:
				draw_dashed_line(start_point, end_point, BOUNDS_SHADOW_COLOR, 4.5, 5.0)
				draw_dashed_line(start_point, end_point, TRANSITION_HYPOTHESIS_COLOR, 2.5, 5.0)
			-1:
				draw_dashed_line(start_point, end_point, FULL_SPAN_CONTRADICTED_COLOR, 2.0, 4.0)
			_:
				# Sparse evidence remains pale and dotted, never promoted to measured support.
				draw_dashed_line(start_point, end_point, FULL_SPAN_INFERRED_COLOR, 1.5, 2.5)


## Offsets only the presentation marker, never the measured grid-line coordinate.
func _transition_marker_offset(side: int) -> Vector2:
	match side:
		0:
			return Vector2(-TRANSITION_MARKER_OFFSET_PX, 0.0)
		1:
			return Vector2(TRANSITION_MARKER_OFFSET_PX, 0.0)
		2:
			return Vector2(0.0, -TRANSITION_MARKER_OFFSET_PX)
		3:
			return Vector2(0.0, TRANSITION_MARKER_OFFSET_PX)
	return Vector2.ZERO


## Draws a high-contrast dashed outline for an unconfirmed playable-square candidate.
func _draw_dashed_bounds(bounds: Rect2, color: Color) -> void:
	var top_left: Vector2 = bounds.position
	var top_right := Vector2(bounds.end.x, bounds.position.y)
	var bottom_left := Vector2(bounds.position.x, bounds.end.y)
	var bottom_right: Vector2 = bounds.end
	var corners: PackedVector2Array = PackedVector2Array([
		top_left, top_right, bottom_right, bottom_left
	])
	
	# Dark backing separates the candidate from existing amber and blue grid lines.
	for side in range(4):
		var start_point: Vector2 = corners[side]
		var end_point: Vector2 = corners[(side + 1) % 4]
		draw_dashed_line(start_point, end_point, BOUNDS_SHADOW_COLOR, 6.0, 11.0)
		draw_dashed_line(start_point, end_point, color, 3.0, 11.0)


## Converts full-resolution screenshot coordinates into preview Control coordinates.
func _source_to_local(point: Vector2, image_rect: Rect2, source_size: Vector2) -> Vector2:
	return image_rect.position + Vector2(
		point.x / source_size.x * image_rect.size.x,
		point.y / source_size.y * image_rect.size.y,
	)

#endregion
