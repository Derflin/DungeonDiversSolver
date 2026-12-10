class_name ScreenshotThreeEdgeSquareInference
extends RefCounted


# A missing fourth line may be inferred only from three independently supported transitions.
# These thresholds are heuristic safety gates, not probabilities of correct map geometry.
const MIN_OBSERVED_EDGE_SCORE: float = 0.65
const MIN_COMPLETE_SPAN_SUPPORT: float = 0.60
const MAX_COMPLETE_SPAN_CONTRADICTION: float = 0.10
const MIN_SQUARE_SIZE_CELLS: int = 5


#region Three-Edge Inference

## Infers the fourth boundary of a square without claiming that the edge was observed.
static func infer(result: ScreenshotGridResult) -> Dictionary:
	if result == null or not result.has_grid_geometry:
		return {"available": false, "reason": "Grid geometry is unavailable."}
	
	# Only rank-one observed transitions may define the three known edges.
	# Visible-grid-edge fallback hypotheses are not directly measured transitions.
	var hypotheses: Array[Dictionary] = [{}, {}, {}, {}]
	for hypothesis in result.boundary_hypotheses:
		if int(hypothesis.get("rank", -1)) != 1:
			continue
		var side: int = int(hypothesis.get("side", -1))
		if side >= 0 and side < 4 and hypotheses[side].is_empty():
			hypotheses[side] = hypothesis
	
	var positions := PackedInt32Array([-1, -1, -1, -1])
	var observed_count: int = 0
	var score_total: float = 0.0
	for side in range(4):
		var hypothesis: Dictionary = hypotheses[side]
		if hypothesis.is_empty():
			continue
		
		# Weak/fallback rank-one hints do not count as independently verified
		# edges. The fourth side may have weak evidence rather than no signal.
		if bool(hypothesis.get("visible_grid_edge", false)):
			continue
		var score: float = float(hypothesis.get("score", 0.0))
		var index: int = int(hypothesis.get("line_index", -1))
		if score < MIN_OBSERVED_EDGE_SCORE or index < 0:
			continue
		positions[side] = index
		score_total += score
		observed_count += 1
	
	if observed_count < 3:
		return {
			"available": false,
			"reason": "Only %d reliable observed edges; three are required." % observed_count,
		}
	if observed_count > 3:
		return {"available": false, "reason": "Four reliable edges belong to the full-boundary evaluator."}
	
	var missing_side: int = positions.find(-1)
	if missing_side < 0:
		return {"available": false, "reason": "No unverified boundary was found."}
	
	# Side index order is L/R/T/B. Opposite observed edges establish one
	# dimension; the remaining observed edge anchors the perpendicular dimension.
	var left: int = positions[0]
	var right: int = positions[1]
	var top: int = positions[2]
	var bottom: int = positions[3]
	var cell_count: int = 0
	match missing_side:
		0:
			cell_count = bottom - top
			left = right - cell_count
		1:
			cell_count = bottom - top
			right = left + cell_count
		2:
			cell_count = right - left
			top = bottom - cell_count
		3:
			cell_count = right - left
			bottom = top + cell_count
		_:
			return {"available": false, "reason": "The missing side could not be identified."}
	if cell_count < MIN_SQUARE_SIZE_CELLS or right - left != cell_count or bottom - top != cell_count:
		return {"available": false, "reason": "Three observed transitions cannot define a valid square."}
	
	# A full measured span on the single edge perpendicular to the observed pair
	# is required. The transition detector already evaluates this between both
	# observed endpoints, without inventing evidence on the missing side.
	var anchored_side: int = -1
	match missing_side:
		0:
			anchored_side = 1  # Right anchors the missing left side.
		1:
			anchored_side = 0  # Left anchors the missing right side.
		2:
			anchored_side = 3  # Bottom anchors the missing top side.
		3:
			anchored_side = 2  # Top anchors the missing bottom side.
	var supported_span: Dictionary = {}
	for span in result.transition_full_span_evidence:
		if int(span.get("side", -1)) == anchored_side \
				and int(span.get("line_index", -1)) == positions[anchored_side] \
				and int(span.get("total_bands", -1)) == cell_count:
			supported_span = span
			break
	if supported_span.is_empty():
		return {"available": false, "reason": "The observed cross-edge has no full-span validation."}
	var support_ratio: float = float(supported_span.get("supported_bands", 0)) / float(cell_count)
	var contradiction_ratio: float = float(supported_span.get("contradicted_bands", 0)) / float(cell_count)
	if support_ratio < MIN_COMPLETE_SPAN_SUPPORT or contradiction_ratio > MAX_COMPLETE_SPAN_CONTRADICTION:
		return {"available": false, "reason": "The observed cross-edge lacks reliable full-span support."}
	
	# Preserve logical indices beyond the measured lattice. Reconstruct source
	# coordinates only from the fitted phase/spacing, never from content positions.
	var x_lines: PackedFloat32Array = result.evidence_vertical_lines_px
	var y_lines: PackedFloat32Array = result.evidence_horizontal_lines_px
	if x_lines.is_empty() or y_lines.is_empty() or result.grid_spacing_px.x <= 0.0 or result.grid_spacing_px.y <= 0.0:
		return {"available": false, "reason": "The measured grid cannot be extrapolated."}
	var visible_left: int = maxi(0, left)
	var visible_top: int = maxi(0, top)
	var visible_right: int = mini(x_lines.size() - 1, right)
	var visible_bottom: int = mini(y_lines.size() - 1, bottom)
	var visible_columns: int = maxi(0, visible_right - visible_left)
	var visible_rows: int = maxi(0, visible_bottom - visible_top)
	var visible_cells: int = visible_columns * visible_rows
	if visible_cells < 1:
		return {"available": false, "reason": "The inferred square has no grid-aligned cell visible in the screenshot."}
	
	var pixel_left: float = _grid_line_px(x_lines, result.grid_spacing_px.x, left)
	var pixel_right: float = _grid_line_px(x_lines, result.grid_spacing_px.x, right)
	var pixel_top: float = _grid_line_px(y_lines, result.grid_spacing_px.y, top)
	var pixel_bottom: float = _grid_line_px(y_lines, result.grid_spacing_px.y, bottom)
	var source_bounds := Rect2(
		Vector2(pixel_left, pixel_top),
		Vector2(pixel_right - pixel_left, pixel_bottom - pixel_top)
	)
	var source_image_rect := Rect2(Vector2.ZERO, Vector2(result.source_size))
	var visible_bounds: Rect2 = source_bounds.intersection(source_image_rect)
	if not source_bounds.has_area() or not visible_bounds.has_area():
		return {"available": false, "reason": "The inferred square does not intersect the source screenshot."}
	
	var inferred_index: int = -1
	match missing_side:
		0:
			inferred_index = left
		1:
			inferred_index = right
		2:
			inferred_index = top
		3:
			inferred_index = bottom
	
	# Keep any weak fourth-side hint for diagnostics rather than silently
	# claiming it was a verified observation or discarding it altogether.
	var weak_side_hint: Dictionary = {}
	var unverified_hypothesis: Dictionary = hypotheses[missing_side]
	if not unverified_hypothesis.is_empty():
		var weak_index: int = int(unverified_hypothesis.get("line_index", -1))
		weak_side_hint = {
			"line_index": weak_index,
			"score": float(unverified_hypothesis.get("score", 0.0)),
			"is_visible_grid_fallback": bool(unverified_hypothesis.get("visible_grid_edge", false)),
			"agrees_with_inference": weak_index == inferred_index,
		}
	
	return {
		"available": true,
		"left": left,
		"top": top,
		"right": right,
		"bottom": bottom,
		"cell_count": cell_count,
		"missing_side": missing_side,
		"inferred_line_index": inferred_index,
		"weak_side_hint": weak_side_hint,
		"observed_lines": positions,
		"observed_mean_score": score_total / 3.0,
		"cross_edge_support_ratio": support_ratio,
		"cross_edge_contradiction_ratio": contradiction_ratio,
		"visible_cell_count": visible_cells,
		"fully_measured": (
			left >= 0 and top >= 0 and right < x_lines.size() and bottom < y_lines.size()
		),
		"source_bounds_px": source_bounds,
		"visible_bounds_px": visible_bounds,
		"provisional": true,
	}


## Returns the source-pixel location of an observed or extrapolated grid line.
static func _grid_line_px(lines: PackedFloat32Array, spacing: float, index: int) -> float:
	if index >= 0 and index < lines.size():
		return float(lines[index])
	return float(lines[0]) + float(index) * spacing

#endregion
