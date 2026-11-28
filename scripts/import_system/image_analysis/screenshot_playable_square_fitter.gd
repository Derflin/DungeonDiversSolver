class_name ScreenshotPlayableSquareFitter
extends Node


signal progress_changed(stage: String, completed: int, total: int)


# Toggle for comparing legacy scoring against bounded warm color-quality weighting.
const APPLY_WARM_COLOR_QUALITY: bool = true

const MIN_SQUARE_SIZE_CELLS: int = 5
const PROCESS_CANDIDATE_BATCH: int = 80
const MIN_CANDIDATE_INTERIOR_WARM_COVERAGE: float = 0.12
const MIN_CANDIDATE_CAPTURED_WARM_RATIO: float = 0.50
const MIN_CANDIDATE_SCORE: float = 0.28
const MIN_CONFIRMED_SIDE_RED_COVERAGE: float = 0.20
const MIN_CONFIRMED_INTERIOR_WARM_COVERAGE: float = 0.28
const MIN_UNIQUE_SCORE_MARGIN: float = 0.06
const MAX_CONFIRMED_OUTSIDE_WARM_COVERAGE: float = 0.20
const MIN_BOUNDARY_RED_SPAN_RATIO: float = 0.25
const EXTERIOR_WARM_BAND_DEPTH: int = 3
const MIN_COHERENT_WARM_SUPPORT_RATIO: float = 0.18
const MIN_WARM_LINE_SUPPORT: float = 0.35
const RED_EXTERIOR_BAND_DEPTH: int = 2
const RED_EXTERIOR_DISTANCE_WEIGHT: float = 0.75
const MIN_PERPENDICULAR_RED_SPAN_WEIGHT: float = 0.30


var _cancel_requested: bool = false


#region Square Candidate Evaluation

## Finds a grid-aligned playable-square candidate using classified line-segment evidence.
func analyze(result: ScreenshotGridResult) -> bool:
	_cancel_requested = false
	if result == null or not result.has_grid_geometry:
		return true
	
	# Clear only square-fitting results; preserve the measured grid and stripe evidence.
	result.has_playable_bounds = false
	result.playable_bounds_px = Rect2()
	result.playable_grid_size = Vector2i.ZERO
	result.bounds_confidence = 0.0
	result.has_playable_candidate = false
	result.candidate_playable_bounds_px = Rect2()
	result.candidate_playable_grid_size = Vector2i.ZERO
	result.candidate_score = 0.0
	result.candidate_captured_warm_ratio = 0.0
	result.bounds_rejection_reason = ""
	
	var column_count: int = result.evidence_vertical_lines_px.size()
	var row_count: int = result.evidence_horizontal_lines_px.size()
	var max_size: int = mini(column_count - 1, row_count - 1)
	if max_size < MIN_SQUARE_SIZE_CELLS:
		_set_unresolved(result, "Too few complete grid cells are visible to fit a square.")
		return true
	
	# Index the already classified segments once for inexpensive candidate comparisons.
	var evidence_grids: Dictionary = _build_evidence_grids(result, column_count, row_count)
	var total_candidates: int = 0
	for cell_count in range(MIN_SQUARE_SIZE_CELLS, max_size + 1):
		total_candidates += (column_count - cell_count) * (row_count - cell_count)
	
	var processed: int = 0
	var best: Dictionary = {}
	var second_best: Dictionary = {}
	
	# Evaluate square origins and sizes only at intersections of the fitted grid lines.
	for cell_count in range(MIN_SQUARE_SIZE_CELLS, max_size + 1):
		for top in range(row_count - cell_count):
			for left in range(column_count - cell_count):
				var candidate: Dictionary = _evaluate_candidate(
					evidence_grids, column_count, row_count, left, top, cell_count
				)
				if not candidate.is_empty():
					var score: float = float(candidate["score"])
					if best.is_empty() or score > float(best["score"]):
						second_best = best
						best = candidate
					elif second_best.is_empty() or score > float(second_best["score"]):
						second_best = candidate
				
				processed += 1
				if processed % PROCESS_CANDIDATE_BATCH == 0 or processed == total_candidates:
					progress_changed.emit("Fitting playable map square", processed, total_candidates)
					await get_tree().process_frame
					if _cancel_requested:
						return false
	
	if best.is_empty():
		_set_unresolved(result, "No grid-aligned square has enough coherent warm-line evidence to form a candidate.")
		return true
	
	# Always retain the best candidate for diagnostics, even when it is not resolved.
	var left: int = int(best["left"])
	var top: int = int(best["top"])
	var cell_count: int = int(best["cell_count"])
	var top_left := Vector2(
		result.evidence_vertical_lines_px[left],
		result.evidence_horizontal_lines_px[top]
	)
	var bottom_right := Vector2(
		result.evidence_vertical_lines_px[left + cell_count],
		result.evidence_horizontal_lines_px[top + cell_count]
	)
	result.has_playable_candidate = true
	result.candidate_playable_bounds_px = Rect2(top_left, bottom_right - top_left)
	result.candidate_playable_grid_size = Vector2i(cell_count, cell_count)
	result.candidate_score = float(best["score"])
	result.candidate_captured_warm_ratio = float(best["captured_warm_ratio"])
	
	# Expose the selected edge evidence in verbose logs for diagnostic comparisons.
	print_verbose("Screenshot square candidate: %d×%d at (%d, %d), score=%.3f, captured=%.3f, transition=%.3f, outside=%.3f" % [
		cell_count, cell_count, left, top, result.candidate_score,
		result.candidate_captured_warm_ratio,
		float(best["warm_transition_coverage"]),
		float(best["coherent_outside_warm_coverage"])
	])
	
	# Require independent boundary visibility, strong coverage, and a unique best fit.
	var rejection_reason: String = _get_rejection_reason(
		best, second_best, column_count, row_count
	)
	if not rejection_reason.is_empty():
		_set_unresolved(result, rejection_reason)
		return true
	
	result.has_playable_bounds = true
	result.playable_bounds_px = result.candidate_playable_bounds_px
	result.playable_grid_size = result.candidate_playable_grid_size
	result.bounds_confidence = clampf(
		0.50 * float(best["boundary_red_coverage"])
		+ 0.35 * float(best["interior_warm_coverage"])
		+ 0.15 * float(best["inside_edge_warm_coverage"]),
		0.0, 1.0
	)
	_set_status(result, "Playable square resolved: %d × %d cells (evidence score: %.0f%%)." % [
		cell_count, cell_count, result.candidate_score * 100.0
	])
	return true


## Requests cancellation at the next candidate-evaluation checkpoint.
func request_cancel() -> void:
	_cancel_requested = true

#endregion


#region Evidence Indexing

## Converts classified segments into confidence-weighted horizontal and vertical grids.
func _build_evidence_grids(
	result: ScreenshotGridResult, column_count: int, row_count: int
) -> Dictionary:
	var vertical_count: int = column_count * (row_count - 1)
	var horizontal_count: int = (column_count - 1) * row_count
	var vertical_warm := PackedFloat32Array()
	var vertical_red := PackedFloat32Array()
	var horizontal_warm := PackedFloat32Array()
	var horizontal_red := PackedFloat32Array()
	vertical_warm.resize(vertical_count)
	vertical_red.resize(vertical_count)
	horizontal_warm.resize(horizontal_count)
	horizontal_red.resize(horizontal_count)
	
	# Ignore unknown segments and reduce the weight of red observations affected by stripes.
	for evidence in result.segment_evidence:
		var state: int = int(evidence["state"])
		if state == 0:
			continue
		var confidence: float = clampf(float(evidence["confidence"]), 0.0, 1.0)
		
		# Attenuate weak warm support without removing classified segments.
		if state > 0 and APPLY_WARM_COLOR_QUALITY:
			confidence *= clampf(float(evidence.get("color_quality", 1.0)), 0.0, 1.0)
		
		if state < 0 and int(evidence.get("masked_red_samples", 0)) > 0:
			confidence *= 0.75
		var line_index: int = int(evidence["line_index"])
		var band_index: int = int(evidence["band_index"])
		
		if bool(evidence["vertical"]):
			if line_index < 0 or line_index >= column_count or band_index < 0 or band_index >= row_count - 1:
				continue
			var index: int = band_index * column_count + line_index
			if state > 0:
				vertical_warm[index] = confidence
			else:
				vertical_red[index] = confidence
		else:
			if line_index < 0 or line_index >= row_count or band_index < 0 or band_index >= column_count - 1:
				continue
			var index: int = line_index * (column_count - 1) + band_index
			if state > 0:
				horizontal_warm[index] = confidence
			else:
				horizontal_red[index] = confidence
	
	# Retain the total warm evidence to distinguish real map coverage from tiny subregions.
	var total_warm: float = 0.0
	for weight in vertical_warm:
		total_warm += weight
	for weight in horizontal_warm:
		total_warm += weight
	
	return {
		"vertical_warm": vertical_warm,
		"vertical_red": vertical_red,
		"horizontal_warm": horizontal_warm,
		"horizontal_red": horizontal_red,
		"total_warm": total_warm,
	}

#endregion


#region Candidate Scoring

## Scores one square using coherent warm evidence and nearby red transitions.
func _evaluate_candidate(
	weights: Dictionary, column_count: int, row_count: int,
	left: int, top: int, cell_count: int
) -> Dictionary:
	var right: int = left + cell_count
	var bottom: int = top + cell_count
	var vertical_warm: PackedFloat32Array = weights["vertical_warm"]
	var vertical_red: PackedFloat32Array = weights["vertical_red"]
	var horizontal_warm: PackedFloat32Array = weights["horizontal_warm"]
	var horizontal_red: PackedFloat32Array = weights["horizontal_red"]
	var side_red := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var side_warm := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var side_first := PackedInt32Array([-1, -1, -1, -1])
	var side_last := PackedInt32Array([-1, -1, -1, -1])
	
	# Measure reddish transitions on each boundary or its immediately exterior grid line.
	for offset in range(cell_count):
		var row: int = top + offset
		var column: int = left + offset
		var boundary_indices := PackedInt32Array([
			row * column_count + left,
			row * column_count + right,
			top * (column_count - 1) + column,
			bottom * (column_count - 1) + column,
		])
		for side in range(4):
			var index: int = boundary_indices[side]
			var red_weight: float = vertical_red[index] if side < 2 else horizontal_red[index]
			var warm_weight: float = vertical_warm[index] if side < 2 else horizontal_warm[index]
			# Include a nearby parallel grid line when the boundary line itself is faint.
			# Exterior bands farther away contribute less evidence than the nearest band.
			for distance in range(1, RED_EXTERIOR_BAND_DEPTH + 1):
				var outside_index: int = -1
				match side:
					0:
						if left - distance >= 0:
							outside_index = row * column_count + left - distance
					1:
						if right + distance < column_count:
							outside_index = row * column_count + right + distance
					2:
						if top - distance >= 0:
							outside_index = (top - distance) * (column_count - 1) + column
					3:
						if bottom + distance < row_count:
							outside_index = (bottom + distance) * (column_count - 1) + column
				if outside_index >= 0:
					var outside_red: float = (
						vertical_red[outside_index]
						if side < 2 else horizontal_red[outside_index]
					)
					red_weight = maxf(
						red_weight,
						outside_red * pow(RED_EXTERIOR_DISTANCE_WEIGHT, float(distance - 1))
					)
			side_red[side] += red_weight
			side_warm[side] += warm_weight
			if red_weight >= 0.55:
				if side_first[side] < 0:
					side_first[side] = offset
				side_last[side] = offset
	
	# Measure perpendicular red lines crossing into the exterior beyond each candidate side.
	var side_perpendicular_red := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var side_perpendicular_observable := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var side_perpendicular_warm := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var side_parallel_red := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var side_combined_red := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	for side in range(4):
		var exterior: Dictionary = _get_perpendicular_red_evidence(
			weights, column_count, row_count, left, top, cell_count, side
		)
		side_perpendicular_red[side] = float(exterior["red_coverage"])
		side_perpendicular_observable[side] = float(exterior["observable_coverage"])
		side_perpendicular_warm[side] = float(exterior["warm_coverage"])
		side_parallel_red[side] = side_red[side] / float(cell_count)
		# A supported single orientation can help ranking, while both add confidence.
		side_combined_red[side] = maxf(
			0.70 * side_perpendicular_red[side] + 0.30 * side_parallel_red[side],
			maxf(0.85 * side_perpendicular_red[side], 0.55 * side_parallel_red[side])
		)
		var first: int = int(exterior["first"])
		var last: int = int(exterior["last"])
		if first >= 0:
			if side_first[side] < 0 or first < side_first[side]:
				side_first[side] = first
			side_last[side] = maxi(side_last[side], last)
	
	# Measure the interior without assuming that a red boundary must be visible.
	var interior_warm: float = 0.0
	var interior_red: float = 0.0
	for row in range(top, bottom):
		for column in range(left + 1, right):
			var index: int = row * column_count + column
			interior_warm += vertical_warm[index]
			interior_red += vertical_red[index]
	for row in range(top + 1, bottom):
		for column in range(left, right):
			var index: int = row * (column_count - 1) + column
			interior_warm += horizontal_warm[index]
			interior_red += horizontal_red[index]
	var interior_count: int = 2 * cell_count * (cell_count - 1)
	var interior_warm_coverage: float = interior_warm / float(interior_count)
	var interior_red_coverage: float = interior_red / float(interior_count)
	var captured_warm_ratio: float = interior_warm / maxf(1.0, float(weights["total_warm"]))
	
	# Reject candidates lacking a meaningful warm interior, not those lacking red edges.
	if (
		interior_warm_coverage < MIN_CANDIDATE_INTERIOR_WARM_COVERAGE
		or captured_warm_ratio < MIN_CANDIDATE_CAPTURED_WARM_RATIO
	):
		return {}
	
	# Confirm that the candidate's innermost rows and columns support a warm region.
	var inside_edge_warm: float = 0.0
	for offset in range(cell_count):
		var row: int = top + offset
		var column: int = left + offset
		inside_edge_warm += vertical_warm[row * column_count + left + 1]
		inside_edge_warm += vertical_warm[row * column_count + right - 1]
		inside_edge_warm += horizontal_warm[(top + 1) * (column_count - 1) + column]
		inside_edge_warm += horizontal_warm[(bottom - 1) * (column_count - 1) + column]
	var inside_edge_warm_coverage: float = inside_edge_warm / float(4 * cell_count)
	
	# Compare playable-style lines just inside each edge with coherent lines farther outside.
	# An isolated HUD highlight is weaker evidence than a line supported along the side.
	var side_inside_warm := PackedFloat32Array([
		_get_coherent_side_warm_coverage(vertical_warm, left + 1, top, cell_count, column_count, true),
		_get_coherent_side_warm_coverage(vertical_warm, right - 1, top, cell_count, column_count, true),
		_get_coherent_side_warm_coverage(horizontal_warm, top + 1, left, cell_count, column_count - 1, false),
		_get_coherent_side_warm_coverage(horizontal_warm, bottom - 1, left, cell_count, column_count - 1, false),
	])
	var side_outside_warm := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var sides_with_visible_exterior: int = 0
	
	# Probe several outside grid lines without assuming that the first is unobscured.
	for side in range(4):
		var found_exterior: bool = false
		for distance in range(1, EXTERIOR_WARM_BAND_DEPTH + 1):
			var outside_line: int = 0
			var line_count: int = column_count if side < 2 else row_count
			match side:
				0:
					outside_line = left - distance
				1:
					outside_line = right + distance
				2:
					outside_line = top - distance
				3:
					outside_line = bottom + distance
			if outside_line < 0 or outside_line >= line_count:
				continue
			found_exterior = true
			var outside_warm: float = _get_coherent_side_warm_coverage(
				vertical_warm if side < 2 else horizontal_warm,
				outside_line,
				top if side < 2 else left,
				cell_count,
				column_count if side < 2 else column_count - 1,
				side < 2
			)
			side_outside_warm[side] = maxf(side_outside_warm[side], outside_warm)
		if found_exterior:
			sides_with_visible_exterior += 1
	
	# Real edges should lose warm-line support when crossing into the outside grid.
	var warm_transition_total: float = 0.0
	var outside_warm_total: float = 0.0
	var strongest_outside_warm: float = 0.0
	for side in range(4):
		var interior_support: float = side_inside_warm[side]
		var exterior_support: float = side_outside_warm[side]
		var transition_strength: float = (
			clampf((interior_support - exterior_support) / 0.50, 0.0, 1.0)
			* clampf(interior_support / 0.35, 0.0, 1.0)
		)
		warm_transition_total += transition_strength
		outside_warm_total += exterior_support
		strongest_outside_warm = maxf(strongest_outside_warm, exterior_support)
	var warm_transition_coverage: float = warm_transition_total / 4.0
	var coherent_outside_warm_coverage: float = (
		0.65 * strongest_outside_warm + 0.35 * outside_warm_total / 4.0
	)
	
	# Keep the existing immediate-exterior measurement for boundary confirmation.
	var outside_warm: float = 0.0
	var outside_count: int = 0
	for offset in range(cell_count):
		var row: int = top + offset
		var column: int = left + offset
		if left > 0:
			outside_warm += vertical_warm[row * column_count + left - 1]
			outside_count += 1
		if right + 1 < column_count:
			outside_warm += vertical_warm[row * column_count + right + 1]
			outside_count += 1
		if top > 0:
			outside_warm += horizontal_warm[(top - 1) * (column_count - 1) + column]
			outside_count += 1
		if bottom + 1 < row_count:
			outside_warm += horizontal_warm[(bottom + 1) * (column_count - 1) + column]
			outside_count += 1
	var outside_warm_coverage: float = outside_warm / float(maxi(1, outside_count))
	
	# Red transitions strengthen a candidate; their absence cannot erase warm evidence.
	var boundary_red_total: float = 0.0
	var boundary_warm_total: float = 0.0
	var minimum_side_red: float = 1.0
	for side in range(4):
		var side_coverage: float = side_combined_red[side]
		minimum_side_red = minf(minimum_side_red, side_coverage)
		boundary_red_total += side_coverage * float(cell_count)
		boundary_warm_total += side_warm[side]
	var boundary_red_coverage: float = boundary_red_total / float(4 * cell_count)
	var boundary_warm_coverage: float = boundary_warm_total / float(4 * cell_count)
	
	# Prefer the position where playable-style lines fade at all four edges.
	# Capturing warm lines alone is insufficient when an oversized or shifted square fits.
	var score: float = clampf(
		0.16 * interior_warm_coverage
		+ 0.22 * captured_warm_ratio
		+ 0.16 * inside_edge_warm_coverage
		+ 0.26 * warm_transition_coverage
		+ 0.18 * boundary_red_coverage
		+ 0.02 * boundary_warm_coverage
		- 0.12 * interior_red_coverage
		- 0.34 * coherent_outside_warm_coverage
		- 0.10 * (side_perpendicular_warm[0] + side_perpendicular_warm[1] + side_perpendicular_warm[2] + side_perpendicular_warm[3]) / 4.0
		- 0.06 * float(4 - sides_with_visible_exterior) / 4.0,
		0.0, 1.0
	)
	return {
		"left": left,
		"top": top,
		"cell_count": cell_count,
		"score": score,
		"minimum_side_red_coverage": minimum_side_red,
		"boundary_red_coverage": boundary_red_coverage,
		"interior_warm_coverage": interior_warm_coverage,
		"captured_warm_ratio": captured_warm_ratio,
		"inside_edge_warm_coverage": inside_edge_warm_coverage,
		"outside_warm_coverage": outside_warm_coverage,
		"warm_transition_coverage": warm_transition_coverage,
		"coherent_outside_warm_coverage": coherent_outside_warm_coverage,
		"side_inside_warm": side_inside_warm,
		"side_outside_warm": side_outside_warm,
		"side_red_coverages": side_combined_red,
		"side_perpendicular_red_coverages": side_perpendicular_red,
		"side_parallel_red_coverages": side_parallel_red,
		"side_perpendicular_observable_coverages": side_perpendicular_observable,
		"side_first": side_first,
		"side_last": side_last,
	}


## Measures how consistently a predicted grid line contains warm segments along one side.
func _get_coherent_side_warm_coverage(
	warm_weights: PackedFloat32Array, fixed_line: int, band_start: int,
	band_count: int, stride: int, vertical: bool
) -> float:
	var total: float = 0.0
	var supported_positions: int = 0
	
	# Reject isolated interface highlights without discarding partially obscured lines.
	for offset in range(band_count):
		var index: int = (
			(band_start + offset) * stride + fixed_line
			if vertical else fixed_line * stride + band_start + offset
		)
		var weight: float = warm_weights[index]
		total += weight
		if weight >= MIN_WARM_LINE_SUPPORT:
			supported_positions += 1
	
	if supported_positions < maxi(
		2, ceili(float(band_count) * MIN_COHERENT_WARM_SUPPORT_RATIO)
	):
		return 0.0
	return total / float(band_count)


## Measures outward-pointing reddish grid segments crossing each candidate boundary.
## Returns coverage against the full side, visibility, and the positions of red support.
func _get_perpendicular_red_evidence(
	weights: Dictionary, column_count: int, row_count: int,
	left: int, top: int, cell_count: int, side: int
) -> Dictionary:
	var right: int = left + cell_count
	var bottom: int = top + cell_count
	var vertical_red: PackedFloat32Array = weights["vertical_red"]
	var vertical_warm: PackedFloat32Array = weights["vertical_warm"]
	var horizontal_red: PackedFloat32Array = weights["horizontal_red"]
	var horizontal_warm: PackedFloat32Array = weights["horizontal_warm"]
	var red_sum: float = 0.0
	var warm_sum: float = 0.0
	var observable: int = 0
	var first: int = -1
	var last: int = -1
	
	# The outermost grid lines are included: a side has cell_count + 1 crossings.
	for offset in range(cell_count + 1):
		var red_at_crossing: float = 0.0
		var warm_at_crossing: float = 0.0
		for distance in range(1, RED_EXTERIOR_BAND_DEPTH + 1):
			var index: int = -1
			match side:
				0:
					var band_x_left: int = left - distance
					if band_x_left >= 0:
						index = (top + offset) * (column_count - 1) + band_x_left
				1:
					var band_x_right: int = right + distance - 1
					if band_x_right < column_count - 1:
						index = (top + offset) * (column_count - 1) + band_x_right
				2:
					var band_y_top: int = top - distance
					if band_y_top >= 0:
						index = band_y_top * column_count + left + offset
				3:
					var band_y_bottom: int = bottom + distance - 1
					if band_y_bottom < row_count - 1:
						index = band_y_bottom * column_count + left + offset
			if index < 0:
				continue
			var attenuation: float = pow(RED_EXTERIOR_DISTANCE_WEIGHT, float(distance - 1))
			red_at_crossing = maxf(
				red_at_crossing,
				(horizontal_red[index] if side < 2 else vertical_red[index]) * attenuation
			)
			warm_at_crossing = maxf(
				warm_at_crossing,
				(horizontal_warm[index] if side < 2 else vertical_warm[index]) * attenuation
			)
		red_sum += red_at_crossing
		warm_sum += warm_at_crossing
		if red_at_crossing > 0.0 or warm_at_crossing > 0.0:
			observable += 1
		if red_at_crossing >= MIN_PERPENDICULAR_RED_SPAN_WEIGHT:
			if first < 0:
				first = offset
			last = offset
	
	var denominator: float = float(cell_count + 1)
	return {
		"red_coverage": red_sum / denominator,
		"warm_coverage": warm_sum / denominator,
		"observable_coverage": float(observable) / denominator,
		"first": first,
		"last": last,
	}


## Explains why a plausible square must remain unconfirmed.
func _get_rejection_reason(
	best: Dictionary, second_best: Dictionary, column_count: int, row_count: int
) -> String:
	var left: int = int(best["left"])
	var top: int = int(best["top"])
	var right: int = left + int(best["cell_count"])
	var bottom: int = top + int(best["cell_count"])
	
	# A screenshot-edge candidate cannot prove that the full map boundary is visible.
	if left == 0 or top == 0 or right >= column_count - 1 or bottom >= row_count - 1:
		return "A candidate edge reaches the limit of the visible grid; full bounds remain uncertain."
	
	if float(best["score"]) < MIN_CANDIDATE_SCORE:
		return "The strongest square candidate does not have enough consistent evidence."
	
	# Require four independently supported red transitions only for confirmation.
	if float(best["minimum_side_red_coverage"]) < MIN_CONFIRMED_SIDE_RED_COVERAGE:
		var coverages: PackedFloat32Array = best["side_red_coverages"]
		var perpendicular: PackedFloat32Array = best["side_perpendicular_red_coverages"]
		var parallel: PackedFloat32Array = best["side_parallel_red_coverages"]
		return ("Insufficient reddish transition evidence. Combined L/R/T/B: %.0f/%.0f/%.0f/%.0f%%; "
			+ "perpendicular: %.0f/%.0f/%.0f/%.0f%%; parallel: %.0f/%.0f/%.0f/%.0f%%.") % [
			coverages[0] * 100.0, coverages[1] * 100.0,
			coverages[2] * 100.0, coverages[3] * 100.0,
			perpendicular[0] * 100.0, perpendicular[1] * 100.0,
			perpendicular[2] * 100.0, perpendicular[3] * 100.0,
			parallel[0] * 100.0, parallel[1] * 100.0,
			parallel[2] * 100.0, parallel[3] * 100.0,
		]
	
	var first_positions: PackedInt32Array = best["side_first"]
	var last_positions: PackedInt32Array = best["side_last"]
	for side in range(4):
		var first: int = first_positions[side]
		var last: int = last_positions[side]
		if first < 0 or last - first < maxi(
			1, floori(float(best["cell_count"]) * MIN_BOUNDARY_RED_SPAN_RATIO)
		):
			return "Reddish transition observations are too clustered on one of the four sides."
	
	if float(best["interior_warm_coverage"]) < MIN_CONFIRMED_INTERIOR_WARM_COVERAGE:
		return "The candidate has insufficient playable-style line evidence inside it."
	
	if float(best["outside_warm_coverage"]) > MAX_CONFIRMED_OUTSIDE_WARM_COVERAGE:
		return "Warm grid lines continue outside the proposed playable-map boundary."
	
	if not second_best.is_empty():
		var score_margin: float = float(best["score"]) - float(second_best["score"])
		if score_margin < MIN_UNIQUE_SCORE_MARGIN:
			return "Multiple grid-aligned squares have similar evidence scores."
	
	return ""

#endregion


#region Result Reporting

## Reports an unresolved candidate without modifying the screenshot's recognized map geometry.
func _set_unresolved(result: ScreenshotGridResult, reason: String) -> void:
	result.bounds_rejection_reason = reason
	if result.has_playable_candidate:
		var cells: int = result.candidate_playable_grid_size.x
		_set_status(result, "Best square candidate: %d × %d cells (score: %.0f%%, warm captured: %.0f%%); unresolved. %s" % [
			cells, cells, result.candidate_score * 100.0,
			float(result.candidate_captured_warm_ratio) * 100.0, reason
		])
	else:
		_set_status(result, "Playable bounds unresolved. " + reason)


## Replaces the provisional boundary status with the square-fitting result.
func _set_status(result: ScreenshotGridResult, message: String) -> void:
	var placeholder: String = "Playable bounds are not resolved yet."
	if placeholder in result.status_message:
		result.status_message = result.status_message.replace(placeholder, message)
	else:
		result.status_message += " " + message

#endregion
