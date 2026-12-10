class_name ScreenshotTwoEdgeSquareInference
extends RefCounted


# Two independently observed opposite transitions establish one square dimension.
# Neither an optional weak perpendicular hint nor a centered placement is proof
# of the missing offset. Scores are heuristic thresholds, not probabilities.
const MIN_OBSERVED_EDGE_SCORE: float = 0.65
const MIN_WEAK_PLACEMENT_HINT_SCORE: float = 0.38
const MIN_SQUARE_SIZE_CELLS: int = 5


#region Two-Edge Inference

## Infers the size of a square from two reliable opposite edges and proposes an unverified placement.
static func infer(result: ScreenshotGridResult) -> Dictionary:
	if result == null or not result.has_grid_geometry:
		return {"available": false, "reason": "Grid geometry is unavailable."}
	
	var x_lines: PackedFloat32Array = result.evidence_vertical_lines_px
	var y_lines: PackedFloat32Array = result.evidence_horizontal_lines_px
	if x_lines.size() < 2 or y_lines.size() < 2 \
			or result.grid_spacing_px.x <= 0.0 or result.grid_spacing_px.y <= 0.0:
		return {"available": false, "reason": "The measured grid cannot be extrapolated."}
	
	# The transition detector sorts its hypotheses per side; inspect only rank one.
	# Visible-grid-edge fallbacks cannot establish an independently observed edge.
	var hypotheses: Array[Dictionary] = [{}, {}, {}, {}]
	for hypothesis in result.boundary_hypotheses:
		if int(hypothesis.get("rank", -1)) != 1:
			continue
		var side: int = int(hypothesis.get("side", -1))
		if side >= 0 and side < 4 and hypotheses[side].is_empty():
			hypotheses[side] = hypothesis
	
	var observed_lines := PackedInt32Array([-1, -1, -1, -1])
	var observed_scores := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var observed_count: int = 0
	for side in range(4):
		var hypothesis: Dictionary = hypotheses[side]
		if hypothesis.is_empty() or bool(hypothesis.get("visible_grid_edge", false)):
			continue
		var score: float = float(hypothesis.get("score", 0.0))
		var line_index: int = int(hypothesis.get("line_index", -1))
		if score < MIN_OBSERVED_EDGE_SCORE or line_index < 0:
			continue
		var line_count: int = x_lines.size() if side < 2 else y_lines.size()
		if line_index >= line_count:
			continue
		observed_lines[side] = line_index
		observed_scores[side] = score
		observed_count += 1
	
	if observed_count != 2:
		return {
			"available": false,
			"reason": "Found %d reliable observed edges; exactly two opposite edges are required." % observed_count,
		}
	
	var has_left_right: bool = observed_lines[0] >= 0 and observed_lines[1] >= 0
	var has_top_bottom: bool = observed_lines[2] >= 0 and observed_lines[3] >= 0
	if not has_left_right and not has_top_bottom:
		return {"available": false, "reason": "The two reliable edges are adjacent, not opposite."}
	
	var cell_count: int = (
		observed_lines[1] - observed_lines[0]
		if has_left_right else observed_lines[3] - observed_lines[2]
	)
	if cell_count < MIN_SQUARE_SIZE_CELLS:
		return {"available": false, "reason": "The observed opposite edges do not define a usable square size."}
	
	# Allow a logical origin outside the screenshot, but insist that at least one
	# complete measured grid cell remains within the proposed map square.
	var free_visible_cells: int = (y_lines.size() - 1) if has_left_right else (x_lines.size() - 1)
	var minimum_origin: int = 1 - cell_count
	var maximum_origin: int = free_visible_cells - 1
	if minimum_origin > maximum_origin:
		return {"available": false, "reason": "No full grid cell could overlap the inferred square."}
	
	# Centering is a UI convenience, not image evidence for the missing position.
	var centered_origin: int = floori((float(free_visible_cells) - float(cell_count)) * 0.5)
	var suggested_origin: int = clampi(centered_origin, minimum_origin, maximum_origin)
	var placement_source: String = "centered"
	
	# A single weaker perpendicular transition can provide a useful draft offset.
	# It remains unverified even when it agrees with another weak hint.
	var weak_hints: Array[Dictionary] = []
	for side in range(4):
		if observed_lines[side] >= 0:
			continue
		var hypothesis: Dictionary = hypotheses[side]
		if hypothesis.is_empty() or bool(hypothesis.get("visible_grid_edge", false)):
			continue
		var score: float = float(hypothesis.get("score", 0.0))
		var line_index: int = int(hypothesis.get("line_index", -1))
		if score < MIN_WEAK_PLACEMENT_HINT_SCORE or score >= MIN_OBSERVED_EDGE_SCORE or line_index < 0:
			continue
		var is_perpendicular: bool = (side >= 2) if has_left_right else (side < 2)
		if not is_perpendicular:
			continue
		var hint_origin: int = line_index if side == 0 or side == 2 else line_index - cell_count
		if hint_origin < minimum_origin or hint_origin > maximum_origin:
			continue
		weak_hints.append({
			"side": side,
			"line_index": line_index,
			"score": score,
			"suggested_origin": hint_origin,
		})
	
	if weak_hints.size() == 1:
		suggested_origin = int(weak_hints[0]["suggested_origin"])
		placement_source = "weak_transition_hint"
	elif weak_hints.size() == 2:
		if int(weak_hints[0]["suggested_origin"]) == int(weak_hints[1]["suggested_origin"]):
			suggested_origin = int(weak_hints[0]["suggested_origin"])
			placement_source = "agreeing_weak_hints"
		else:
			placement_source = "centered_conflicting_hints"
	
	var left: int = observed_lines[0] if has_left_right else suggested_origin
	var top: int = suggested_origin if has_left_right else observed_lines[2]
	var right: int = left + cell_count
	var bottom: int = top + cell_count
	
	var visible_left: int = maxi(0, left)
	var visible_top: int = maxi(0, top)
	var visible_right: int = mini(x_lines.size() - 1, right)
	var visible_bottom: int = mini(y_lines.size() - 1, bottom)
	var visible_cells: int = maxi(0, visible_right - visible_left) * maxi(0, visible_bottom - visible_top)
	if visible_cells < 1:
		return {"available": false, "reason": "The proposed square contains no complete visible grid cell."}
	
	# Reconstruct source coordinates from the fitted lattice, not room positions.
	var pixel_left: float = _grid_line_px(x_lines, result.grid_spacing_px.x, left)
	var pixel_right: float = _grid_line_px(x_lines, result.grid_spacing_px.x, right)
	var pixel_top: float = _grid_line_px(y_lines, result.grid_spacing_px.y, top)
	var pixel_bottom: float = _grid_line_px(y_lines, result.grid_spacing_px.y, bottom)
	var source_bounds := Rect2(
		Vector2(pixel_left, pixel_top),
		Vector2(pixel_right - pixel_left, pixel_bottom - pixel_top)
	)
	var image_rect := Rect2(Vector2.ZERO, Vector2(result.source_size))
	var visible_bounds: Rect2 = source_bounds.intersection(image_rect)
	if not source_bounds.has_area() or not visible_bounds.has_area():
		return {"available": false, "reason": "The proposed square does not intersect the source screenshot."}
	
	return {
		"available": true,
		"orientation": "left_right" if has_left_right else "top_bottom",
		"observed_lines": observed_lines,
		"observed_scores": observed_scores,
		"cell_count": cell_count,
		"left": left,
		"top": top,
		"right": right,
		"bottom": bottom,
		"centered_origin": centered_origin,
		"suggested_origin": suggested_origin,
		"placement_source": placement_source,
		"placement_resolved": false,
		"requires_manual_alignment": true,
		"weak_hints": weak_hints,
		"free_axis_origin_min": minimum_origin,
		"free_axis_origin_max": maximum_origin,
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
