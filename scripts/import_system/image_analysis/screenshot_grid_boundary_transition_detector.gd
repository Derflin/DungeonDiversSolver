class_name ScreenshotGridBoundaryTransitionDetector
extends Node


signal progress_changed(stage: String, completed: int, total: int)


# Bounded warm color-quality weighting affects transition ranking, not the
# original segment classification. Keep enabled for the validated screenshot corpus.
const APPLY_WARM_COLOR_QUALITY: bool = true

# Allow provisional border-only hypotheses when the boundary reaches the last visible line.
const ENABLE_VISIBLE_EDGE_FALLBACK: bool = true

const MIN_WINDOW_BANDS: int = 7
const WINDOW_BAND_STEP: int = 4
const MIN_TRANSITION_SCORE: float = 0.18
const MIN_RED_SUPPORT: float = 0.12
const MIN_WARM_SUPPORT: float = 0.12
const MIN_PAIRED_BANDS: int = 2
const PAIR_SUPPORT_THRESHOLD: float = 0.24
const MAX_HYPOTHESES_PER_SIDE: int = 3

# Parallel grid lines support an observed transition without replacing its direct evidence.
const PARALLEL_SUPPORT_WEIGHT: float = 0.20
const MAX_PARALLEL_BONUS_RATIO: float = 0.30

# Penalize coherent playable-style lines that continue immediately outside a boundary.
const OUTSIDE_WARM_BAND_THRESHOLD: float = 0.20
const MIN_COHERENT_OUTSIDE_WARM_BANDS: int = 3
const OUTSIDE_WARM_PENALTY_WEIGHT: float = 0.24

# Use supplementary red-grid evidence only when comparing transition hypotheses.
# Neither switch changes original segment classifications or square fitting.
const USE_COHERENT_DIM_RED_IN_TRANSITIONS: bool = true
const USE_VALIDATED_AMBER_CONFLICTS_IN_TRANSITIONS: bool = true

# Experimental weights: a tentative red line must never equal verified red evidence.
const MAX_TENTATIVE_RED_TRANSITION_WEIGHT: float = 0.22
const TENTATIVE_RED_SCORE_SCALE: float = 0.24

# A validated amber conflict reduces warm support but never becomes confirmed red.
const MAX_AMBER_CONFLICT_WARM_DISCOUNT: float = 0.22
const AMBER_CONFLICT_SCORE_SCALE: float = 0.30

# Diagnostic-only whole-edge validation; does not affect hypothesis rankings.
const ENABLE_FULL_SPAN_VALIDATION: bool = true
const FULL_SPAN_OUTSIDE_WARM_THRESHOLD: float = 0.35
const FULL_SPAN_OUTSIDE_WARM_RED_RATIO: float = 1.20
const FULL_SPAN_MIN_CONTRADICTION_RUN: int = 3

# Disable to reproduce the previous exact-adjacent-band corner check.
const USE_CORNER_NEIGHBORHOODS: bool = true
# At each candidate corner, inspect the nearest three bands of both sides.
const CORNER_NEIGHBORHOOD_BANDS: int = 3
const CORNER_MIN_SUPPORTED_BANDS: int = 2

const PROCESS_LINES_BATCH: int = 5

# The visible-grid edge has no outward perpendicular samples, so require a coherent
# red border plus strong warm evidence immediately inside before proposing it.
const MIN_EDGE_RED_SUPPORT: float = 0.45
const MIN_EDGE_WARM_SUPPORT: float = 0.35
const MIN_EDGE_PAIRED_BANDS: int = 5
const MIN_EDGE_PAIRED_RUN: int = 5
const EDGE_PAIR_SUPPORT_THRESHOLD: float = 0.35
const MIN_EDGE_TRANSITION_SCORE: float = 0.24
const EDGE_SCORE_MULTIPLIER: float = 0.75
const MAX_EDGE_TRANSITION_SCORE: float = 0.65


var _cancel_requested: bool = false


#region Boundary Hypothesis Analysis

## Finds independently supported grid-aligned color transitions without fitting a square.
func analyze(result: ScreenshotGridResult) -> bool:
	_cancel_requested = false
	if result == null or not result.has_grid_geometry:
		return true
	result.boundary_hypotheses.clear()
	result.transition_full_span_evidence.clear()
	result.transition_span_geometry.clear()
	result.transition_dim_red_used_count = 0
	result.transition_warm_conflicts_discounted_count = 0
	result.transition_dim_red_weight_sum = 0.0
	result.transition_warm_weight_reduction_sum = 0.0
	var columns: int = result.evidence_vertical_lines_px.size()
	var rows: int = result.evidence_horizontal_lines_px.size()
	if columns < 3 or rows < 3:
		return true
	
	# Build one indexed copy of the raw classifications for both grid orientations.
	var weights: Dictionary = _build_evidence_weights(result, columns, rows)
	var total_lines: int = (columns - 1) * 2 + (rows - 1) * 2
	var processed: int = 0
	for side in range(4):
		var line_count: int = columns if side < 2 else rows
		var band_count: int = rows - 1 if side < 2 else columns - 1
		var candidates: Array[Dictionary] = []
		for line_index in range(1, line_count - 1):
			var candidate: Dictionary = _best_window_for_line(
				weights, columns, rows, side, line_index, band_count
			)
			if not candidate.is_empty():
				candidate["source_segment"] = _make_source_segment(result, side, candidate)
				candidates.append(candidate)
			processed += 1
			if processed % PROCESS_LINES_BATCH == 0 or processed == total_lines:
				progress_changed.emit("Finding playable-grid transitions", processed, total_lines)
				await get_tree().process_frame
				if _cancel_requested:
					return false
		
		# Only try the outwardmost visible line when no regular transition is supported.
		# This avoids outranking an observed red-to-warm transition with incomplete edge data.
		if candidates.is_empty() and ENABLE_VISIBLE_EDGE_FALLBACK:
			var edge_line_index: int = 0 if side == 0 or side == 2 else line_count - 1
			var edge_candidate: Dictionary = _best_visible_edge_window(
				weights, columns, rows, side, edge_line_index, band_count
			)
			if not edge_candidate.is_empty():
				edge_candidate["source_segment"] = _make_source_segment(result, side, edge_candidate)
				candidates.append(edge_candidate)
				print_verbose(
					"Screenshot provisional visible-edge transition: side=%d line=%d span=%d..%d score=%.3f (outside unobserved)" % [
						side, edge_line_index, int(edge_candidate["band_start"]),
						int(edge_candidate["band_end"]), float(edge_candidate["score"])
					]
				)
		
		# Account for the terminal-grid-line check, even when the fallback is not needed.
		processed += 1
		if processed % PROCESS_LINES_BATCH == 0 or processed == total_lines:
			progress_changed.emit("Finding playable-grid transitions", processed, total_lines)
			await get_tree().process_frame
			if _cancel_requested:
				return false
		
		# Retain multiple distinct edge hypotheses rather than forcing a single boundary.
		candidates.sort_custom(_is_stronger_hypothesis)
		for index in range(mini(MAX_HYPOTHESES_PER_SIDE, candidates.size())):
			var hypothesis: Dictionary = candidates[index]
			hypothesis["rank"] = index + 1
			result.boundary_hypotheses.append(hypothesis)
			print_verbose("Screenshot edge hypothesis: side=%d rank=%d line=%d span=%d..%d score=%.3f red=%.3f direct_red=%.3f parallel_bonus=%.3f warm=%.3f outside_warm=%.3f paired=%.3f" % [
				side, index + 1, int(hypothesis["line_index"]),
				int(hypothesis["band_start"]), int(hypothesis["band_end"]),
				float(hypothesis["score"]), float(hypothesis["red_coverage"]),
				float(hypothesis["direct_red_coverage"]), float(hypothesis["parallel_red_bonus"]),
				float(hypothesis["warm_coverage"]), float(hypothesis["outside_warm_coverage"]),
				float(hypothesis["paired_coverage"])
			])
	
	# Compare each rank-one line with the *whole* span bounded by the independently
	# detected perpendicular sides. Keep the original selected windows unchanged.
	if ENABLE_FULL_SPAN_VALIDATION:
		_analyze_full_transition_spans(result, weights, columns, rows)
	
	# Results are diagnostic-only until a separate square fitter checks all four sides.
	print_verbose("Screenshot boundary transition hypotheses: %d" % result.boundary_hypotheses.size())
	return true


## Requests cancellation between boundary-line analyses.
func request_cancel() -> void:
	_cancel_requested = true


## Sorts supported hypotheses from strongest to weakest for diagnostic display.
func _is_stronger_hypothesis(a: Dictionary, b: Dictionary) -> bool:
	return float(a["score"]) > float(b["score"])


## Measures full candidate edges without extending their directly observed evidence.
## The perpendicular rank-one hypotheses provide possible endpoints, not proof of corners.
func _analyze_full_transition_spans(
	result: ScreenshotGridResult, weights: Dictionary, columns: int, rows: int
) -> void:
	var selected: Array[Dictionary] = [{}, {}, {}, {}]
	for hypothesis in result.boundary_hypotheses:
		if int(hypothesis["rank"]) == 1:
			var side: int = int(hypothesis["side"])
			if side >= 0 and side < 4:
				selected[side] = hypothesis
	
	# Record the proposed geometry without declaring it playable or confirmed.
	if not selected[0].is_empty() and not selected[1].is_empty() \
			and not selected[2].is_empty() and not selected[3].is_empty():
		var width_cells: int = int(selected[1]["line_index"]) - int(selected[0]["line_index"])
		var height_cells: int = int(selected[3]["line_index"]) - int(selected[2]["line_index"])
		result.transition_span_geometry = {
			"has_four_sides": true,
			"valid": width_cells > 0 and height_cells > 0,
			"square": width_cells > 0 and width_cells == height_cells,
			"width_cells": width_cells,
			"height_cells": height_cells,
			"provisional": (
				bool(selected[0].get("visible_grid_edge", false))
				or bool(selected[1].get("visible_grid_edge", false))
				or bool(selected[2].get("visible_grid_edge", false))
				or bool(selected[3].get("visible_grid_edge", false))
			),
		}
	
	for side in range(4):
		var hypothesis: Dictionary = selected[side]
		if hypothesis.is_empty():
			continue
		# Vertical edges need both top and bottom; horizontal edges need left and right.
		var perpendicular_a: int = 2 if side < 2 else 0
		var perpendicular_b: int = 3 if side < 2 else 1
		if selected[perpendicular_a].is_empty() or selected[perpendicular_b].is_empty():
			continue
		var band_start: int = int(selected[perpendicular_a]["line_index"])
		var band_end: int = int(selected[perpendicular_b]["line_index"])
		var band_limit: int = rows - 1 if side < 2 else columns - 1
		if band_start < 0 or band_end > band_limit or band_start >= band_end:
			continue
		
		var validation: Dictionary = _measure_full_transition_span(
			result, weights, columns, rows, hypothesis, band_start, band_end
		)
		result.transition_full_span_evidence.append(validation)
		print_verbose(
			"Screenshot full boundary span: side=%d line=%d supported=%d/%d contradictory=%d unknown=%d provisional=%s" % [
				side, int(hypothesis["line_index"]), int(validation["supported_bands"]),
				int(validation["total_bands"]), int(validation["contradicted_bands"]),
				int(validation["unknown_bands"]), str(validation["provisional"]),
			]
		)
	
	# A geometric square still needs support at its four corner-adjacent bands.
	_evaluate_transition_corners(result)


## Checks a small neighborhood along both sides of each hypothetical corner.
## A missing corner-adjacent sample is uncertainty, not automatically a failed corner.
func _evaluate_transition_corners(result: ScreenshotGridResult) -> void:
	if not bool(result.transition_span_geometry.get("valid", false)):
		return
	var by_side: Dictionary = {}
	for span in result.transition_full_span_evidence:
		by_side[int(span["side"])] = span
	if by_side.size() != 4:
		return
	
	# Corner order: TL, TR, BL, BR; each side contributes its nearest bands.
	var corners: Array[Dictionary] = [
		{"name": "TL", "a": 2, "a_end": false, "b": 0, "b_end": false},
		{"name": "TR", "a": 2, "a_end": true, "b": 1, "b_end": false},
		{"name": "BL", "a": 3, "a_end": false, "b": 0, "b_end": true},
		{"name": "BR", "a": 3, "a_end": true, "b": 1, "b_end": true},
	]
	var supported: int = 0
	var contradicted: int = 0
	var details: Array[Dictionary] = []
	for corner in corners:
		var a_bands: Array = by_side[int(corner["a"])]["bands"]
		var b_bands: Array = by_side[int(corner["b"])]["bands"]
		var a_evidence: Dictionary = _corner_neighborhood_evidence(a_bands, bool(corner["a_end"]))
		var b_evidence: Dictionary = _corner_neighborhood_evidence(b_bands, bool(corner["b_end"]))
		var status: int = 0
		# Two supported bands per side tolerate one gap; one band restores the old check.
		var required: int = CORNER_MIN_SUPPORTED_BANDS if USE_CORNER_NEIGHBORHOODS else 1
		if int(a_evidence["supported"]) >= required \
				and int(b_evidence["supported"]) >= required:
			status = 1
			supported += 1
		# A coherent contradictory run was already validated at full-span level.
		elif int(a_evidence["contradicted"]) > 0 or int(b_evidence["contradicted"]) > 0:
			status = -1
			contradicted += 1
		details.append({
			"corner": corner["name"], "status": status,
			"a_supported": a_evidence["supported"],
			"b_supported": b_evidence["supported"],
		})
	result.transition_span_geometry["corners_supported"] = supported
	result.transition_span_geometry["corners_contradicted"] = contradicted
	result.transition_span_geometry["corners_uncertain"] = 4 - supported - contradicted
	result.transition_span_geometry["corner_details"] = details


## Counts supported and contradictory bands nearest one end of a full boundary.
func _corner_neighborhood_evidence(bands: Array, from_end: bool) -> Dictionary:
	var supported: int = 0
	var contradicted: int = 0
	var sample_count: int = CORNER_NEIGHBORHOOD_BANDS if USE_CORNER_NEIGHBORHOODS else 1
	var count: int = mini(sample_count, bands.size())
	for i in range(count):
		var index: int = bands.size() - 1 - i if from_end else i
		match int(bands[index]["status"]):
			1:
				supported += 1
			-1:
				contradicted += 1
	return {"supported": supported, "contradicted": contradicted}


## Classifies each full-edge band as supported (1), uncertain (0), or contradicted (-1).
## A contradiction requires a *run* of exterior warm observations, not a single pixel.
func _measure_full_transition_span(
	result: ScreenshotGridResult, weights: Dictionary, columns: int, rows: int,
	hypothesis: Dictionary, band_start: int, band_end: int
) -> Dictionary:
	var side: int = int(hypothesis["side"])
	var line_index: int = int(hypothesis["line_index"])
	var provisional: bool = bool(hypothesis.get("visible_grid_edge", false))
	var threshold: float = EDGE_PAIR_SUPPORT_THRESHOLD if provisional else PAIR_SUPPORT_THRESHOLD
	var bands: Array[Dictionary] = []
	var potential_contradictions := PackedByteArray()
	var supported_count: int = 0
	var longest_supported_run: int = 0
	var supported_run: int = 0
	var red_sum: float = 0.0
	var warm_sum: float = 0.0
	
	for band in range(band_start, band_end):
		var red_support: float = 0.0
		var warm_support: float = 0.0
		var direct_red: float = 0.0
		var outside_warm: float = 0.0
		if provisional:
			# Beyond the visible grid is unobserved; use border red + inward warm only.
			var edge: Vector2 = _visible_edge_band_evidence(weights, columns, rows, side, band)
			red_support = edge.x
			warm_support = edge.y
			direct_red = edge.x
		else:
			var observed: Vector4 = _band_transition_evidence(
				weights, columns, rows, side, line_index, band
			)
			red_support = observed.x
			warm_support = observed.y
			direct_red = observed.z
			outside_warm = observed.w
		
		var paired: float = minf(red_support, warm_support)
		var status: int = 1 if paired >= threshold else 0
		var contradictory: bool = (
			not provisional and status == 0
			and outside_warm >= FULL_SPAN_OUTSIDE_WARM_THRESHOLD
			and outside_warm > FULL_SPAN_OUTSIDE_WARM_RED_RATIO * direct_red
		)
		potential_contradictions.append(1 if contradictory else 0)
		if status == 1:
			supported_count += 1
			supported_run += 1
			longest_supported_run = maxi(longest_supported_run, supported_run)
		else:
			supported_run = 0
		red_sum += red_support
		warm_sum += warm_support
		var segment: Vector4 = _make_source_segment(result, side, {
			"line_index": line_index, "band_start": band, "band_end": band + 1,
		})
		bands.append({
			"band_index": band,
			"status": status,
			"source_segment": segment,
			"red": red_support,
			"warm": warm_support,
			"outside_warm": outside_warm,
		})
	
	# Isolated outward amber observations are ambiguous, not boundary contradictions.
	var contradiction_count: int = 0
	var run_start: int = -1
	for i in range(potential_contradictions.size() + 1):
		var active: bool = i < potential_contradictions.size() and potential_contradictions[i] == 1
		if active and run_start < 0:
			run_start = i
		elif not active and run_start >= 0:
			if i - run_start >= FULL_SPAN_MIN_CONTRADICTION_RUN:
				for j in range(run_start, i):
					bands[j]["status"] = -1
					contradiction_count += 1
			run_start = -1
	
	var count: int = band_end - band_start
	return {
		"side": side,
		"line_index": line_index,
		"band_start": band_start,
		"band_end": band_end,
		"total_bands": count,
		"supported_bands": supported_count,
		"contradicted_bands": contradiction_count,
		"unknown_bands": count - supported_count - contradiction_count,
		"support_ratio": float(supported_count) / float(count),
		"contradiction_ratio": float(contradiction_count) / float(count),
		"longest_supported_run": longest_supported_run,
		"mean_red": red_sum / float(count),
		"mean_warm": warm_sum / float(count),
		"provisional": provisional,
		"bands": bands,
		"source_segment": _make_source_segment(result, side, {
			"line_index": line_index, "band_start": band_start, "band_end": band_end,
		}),
	}

#endregion


#region Segment Evidence Indexing

## Stores confidence-weighted red and warm evidence at each predicted segment position.
func _build_evidence_weights(result: ScreenshotGridResult, columns: int, rows: int) -> Dictionary:
	var vertical_warm := PackedFloat32Array()
	var vertical_red := PackedFloat32Array()
	var horizontal_warm := PackedFloat32Array()
	var horizontal_red := PackedFloat32Array()
	vertical_warm.resize(columns * (rows - 1))
	vertical_red.resize(columns * (rows - 1))
	horizontal_warm.resize((columns - 1) * rows)
	horizontal_red.resize((columns - 1) * rows)
	
	for evidence in result.segment_evidence:
		var state: int = int(evidence["state"])
		if state == 0:
			continue
		var weight: float = clampf(float(evidence["confidence"]), 0.0, 1.0)
		# Weak warm lines remain present but contribute less than strong color evidence.
		if state > 0 and APPLY_WARM_COLOR_QUALITY:
			weight *= clampf(float(evidence.get("color_quality", 1.0)), 0.0, 1.0)
		if state < 0 and int(evidence.get("masked_red_samples", 0)) > 0:
			weight *= 0.75
		var line_index: int = int(evidence["line_index"])
		var band_index: int = int(evidence["band_index"])
		if bool(evidence["vertical"]):
			if line_index < 0 or line_index >= columns or band_index < 0 or band_index >= rows - 1:
				continue
			var offset: int = band_index * columns + line_index
			if state > 0:
				vertical_warm[offset] = weight
			else:
				vertical_red[offset] = weight
		else:
			if line_index < 0 or line_index >= rows or band_index < 0 or band_index >= columns - 1:
				continue
			var offset: int = line_index * (columns - 1) + band_index
			if state > 0:
				horizontal_warm[offset] = weight
			else:
				horizontal_red[offset] = weight
	
	# Supplement confirmed observations without overwriting the original classification.
	# The dim-red detector has already checked striped-cell interference and line coherence.
	if USE_COHERENT_DIM_RED_IN_TRANSITIONS:
		for candidate in result.tentative_dim_red_evidence:
			var offset: int = _flat_segment_offset(candidate, columns, rows)
			if offset < 0:
				continue
			var tentative_weight: float = minf(
				MAX_TENTATIVE_RED_TRANSITION_WEIGHT,
				TENTATIVE_RED_SCORE_SCALE * clampf(float(candidate.get("score", 0.0)), 0.0, 1.0)
			)
			if tentative_weight <= 0.0:
				continue
			if bool(candidate["vertical"]):
				# Candidate must still occupy an unclassified position.
				if vertical_warm[offset] > 0.0 or vertical_red[offset] > 0.0:
					continue
				vertical_red[offset] = tentative_weight
			else:
				if horizontal_warm[offset] > 0.0 or horizontal_red[offset] > 0.0:
					continue
				horizontal_red[offset] = tentative_weight
			result.transition_dim_red_used_count += 1
			result.transition_dim_red_weight_sum += tentative_weight
	
	# Accepted amber conflicts have color comparison AND independent clean-red support.
	# A conflict does not create new red: it only weakens its original amber evidence.
	if USE_VALIDATED_AMBER_CONFLICTS_IN_TRANSITIONS:
		for conflict in result.tentative_warm_red_conflicts:
			var offset: int = _flat_segment_offset(conflict, columns, rows)
			if offset < 0:
				continue
			var discount: float = minf(
				MAX_AMBER_CONFLICT_WARM_DISCOUNT,
				AMBER_CONFLICT_SCORE_SCALE * clampf(float(conflict.get("score", 0.0)), 0.0, 1.0)
			)
			if discount <= 0.0:
				continue
			var original_warm: float = 0.0
			if bool(conflict["vertical"]):
				if vertical_warm[offset] <= 0.0 or vertical_red[offset] > 0.0:
					continue
				original_warm = vertical_warm[offset]
				vertical_warm[offset] = original_warm * (1.0 - discount)
				result.transition_warm_weight_reduction_sum += original_warm - vertical_warm[offset]
			else:
				if horizontal_warm[offset] <= 0.0 or horizontal_red[offset] > 0.0:
					continue
				original_warm = horizontal_warm[offset]
				horizontal_warm[offset] = original_warm * (1.0 - discount)
				result.transition_warm_weight_reduction_sum += original_warm - horizontal_warm[offset]
			result.transition_warm_conflicts_discounted_count += 1
	return {
		"vertical_warm": vertical_warm,
		"vertical_red": vertical_red,
		"horizontal_warm": horizontal_warm,
		"horizontal_red": horizontal_red,
	}


## Resolves either orientation to its flat evidence index, rejecting invalid coordinates.
func _flat_segment_offset(evidence: Dictionary, columns: int, rows: int) -> int:
	var line_index: int = int(evidence["line_index"])
	var band_index: int = int(evidence["band_index"])
	if bool(evidence["vertical"]):
		if line_index < 0 or line_index >= columns or band_index < 0 or band_index >= rows - 1:
			return -1
		return band_index * columns + line_index
	if line_index < 0 or line_index >= rows or band_index < 0 or band_index >= columns - 1:
		return -1
	return line_index * (columns - 1) + band_index

#endregion


#region Transition Scoring

## Finds the strongest contiguous span supporting one directional edge hypothesis.
func _best_window_for_line(
	weights: Dictionary, columns: int, rows: int,
	side: int, line_index: int, band_count: int
) -> Dictionary:
	if band_count < MIN_WINDOW_BANDS:
		return {}
	var best: Dictionary = {}
	
	# Test different visible spans; do not assume that the full map edge is unobscured.
	for window_size in range(MIN_WINDOW_BANDS, band_count + 1, WINDOW_BAND_STEP):
		for start in range(band_count - window_size + 1):
			var red_sum: float = 0.0
			var direct_red_sum: float = 0.0
			var warm_sum: float = 0.0
			var outside_warm_sum: float = 0.0
			var outside_warm_bands: int = 0
			var paired_sum: float = 0.0
			var paired_bands: int = 0
			
			# Aggregate direct transitions separately from neighboring parallel-line support.
			for band in range(start, start + window_size):
				var evidence: Vector4 = _band_transition_evidence(
					weights, columns, rows, side, line_index, band
				)
				red_sum += evidence.x
				direct_red_sum += evidence.z
				warm_sum += evidence.y
				outside_warm_sum += evidence.w
				if evidence.w >= OUTSIDE_WARM_BAND_THRESHOLD:
					outside_warm_bands += 1
				paired_sum += minf(evidence.x, evidence.y)
				if minf(evidence.x, evidence.y) >= PAIR_SUPPORT_THRESHOLD:
					paired_bands += 1
			
			if paired_bands < MIN_PAIRED_BANDS:
				continue
			var red_coverage: float = red_sum / float(window_size)
			var warm_coverage: float = warm_sum / float(window_size)
			if red_coverage < MIN_RED_SUPPORT or warm_coverage < MIN_WARM_SUPPORT:
				continue
			
			var direct_red_coverage: float = direct_red_sum / float(window_size)
			var outside_warm_coverage: float = outside_warm_sum / float(window_size)
			var paired_coverage: float = paired_sum / float(window_size)
			
			# Unknown observations supply no evidence; repeatable warm lines outside are contradictory.
			var exterior_penalty: float = 0.0
			if outside_warm_bands >= MIN_COHERENT_OUTSIDE_WARM_BANDS:
				exterior_penalty = OUTSIDE_WARM_PENALTY_WEIGHT * outside_warm_coverage
			
			# Longer supported spans are more useful than short clusters from interface art.
			var length_factor: float = lerpf(0.80, 1.0, float(window_size) / float(band_count))
			var score: float = maxf(0.0, length_factor * (
				0.40 * paired_coverage + 0.32 * red_coverage + 0.28 * warm_coverage
			) - exterior_penalty)
			if score < MIN_TRANSITION_SCORE:
				continue
			if best.is_empty() or score > float(best["score"]):
				best = {
					"side": side,
					"line_index": line_index,
					"band_start": start,
					"band_end": start + window_size,
					"score": score,
					"red_coverage": red_coverage,
					"direct_red_coverage": direct_red_coverage,
					"parallel_red_bonus": red_coverage - direct_red_coverage,
					"warm_coverage": warm_coverage,
					"outside_warm_coverage": outside_warm_coverage,
					"paired_coverage": paired_coverage,
					"paired_bands": paired_bands,
				}
	return best


## Finds a provisional edge from the border line itself when no outside segment exists.
func _best_visible_edge_window(
	weights: Dictionary, columns: int, rows: int,
	side: int, line_index: int, band_count: int
) -> Dictionary:
	if band_count < MIN_WINDOW_BANDS:
		return {}
	var best: Dictionary = {}
	
	# Require several consecutive paired observations to reject isolated HUD/stripe artifacts.
	for window_size in range(MIN_WINDOW_BANDS, band_count + 1, WINDOW_BAND_STEP):
		for start in range(band_count - window_size + 1):
			var red_sum: float = 0.0
			var warm_sum: float = 0.0
			var paired_sum: float = 0.0
			var paired_bands: int = 0
			var paired_run: int = 0
			var longest_paired_run: int = 0
			for band in range(start, start + window_size):
				var evidence: Vector2 = _visible_edge_band_evidence(
					weights, columns, rows, side, band
				)
				red_sum += evidence.x
				warm_sum += evidence.y
				var paired: float = minf(evidence.x, evidence.y)
				paired_sum += paired
				if paired >= EDGE_PAIR_SUPPORT_THRESHOLD:
					paired_bands += 1
					paired_run += 1
					longest_paired_run = maxi(longest_paired_run, paired_run)
				else:
					paired_run = 0
			
			if paired_bands < MIN_EDGE_PAIRED_BANDS or longest_paired_run < MIN_EDGE_PAIRED_RUN:
				continue
			var red_coverage: float = red_sum / float(window_size)
			var warm_coverage: float = warm_sum / float(window_size)
			if red_coverage < MIN_EDGE_RED_SUPPORT or warm_coverage < MIN_EDGE_WARM_SUPPORT:
				continue
			var paired_coverage: float = paired_sum / float(window_size)
			
			# The absent exterior is unknown, never assumed to be empty or red.
			# Cap the score below a strong fully observed transition.
			var length_factor: float = lerpf(0.80, 1.0, float(window_size) / float(band_count))
			var score: float = minf(MAX_EDGE_TRANSITION_SCORE, EDGE_SCORE_MULTIPLIER * length_factor * (
				0.40 * paired_coverage + 0.32 * red_coverage + 0.28 * warm_coverage
			))
			if score < MIN_EDGE_TRANSITION_SCORE:
				continue
			if best.is_empty() or score > float(best["score"]):
				best = {
					"side": side,
					"line_index": line_index,
					"band_start": start,
					"band_end": start + window_size,
					"score": score,
					"red_coverage": red_coverage,
					"direct_red_coverage": red_coverage,
					"parallel_red_bonus": 0.0,
					"warm_coverage": warm_coverage,
					"outside_warm_coverage": 0.0,
					"paired_coverage": paired_coverage,
					"paired_bands": paired_bands,
					"longest_paired_run": longest_paired_run,
					"visible_grid_edge": true,
					"exterior_unobserved": true,
				}
	return best


## Reads a visible red border line and the immediately inward warm segments.
## Sides: 0=left, 1=right, 2=top, 3=bottom; returns (border_red, inside_warm).
func _visible_edge_band_evidence(
	weights: Dictionary, columns: int, rows: int, side: int, band: int
) -> Vector2:
	var vertical_red: PackedFloat32Array = weights["vertical_red"]
	var vertical_warm: PackedFloat32Array = weights["vertical_warm"]
	var horizontal_red: PackedFloat32Array = weights["horizontal_red"]
	var horizontal_warm: PackedFloat32Array = weights["horizontal_warm"]
	match side:
		0:
			return Vector2(
				vertical_red[band * columns],
				horizontal_warm[band * (columns - 1)]
			)
		1:
			return Vector2(
				vertical_red[band * columns + columns - 1],
				horizontal_warm[band * (columns - 1) + columns - 2]
			)
		2:
			return Vector2(
				horizontal_red[band],
				vertical_warm[band]
			)
		3:
			return Vector2(
				horizontal_red[(rows - 1) * (columns - 1) + band],
				vertical_warm[(rows - 2) * columns + band]
			)
	return Vector2.ZERO


## Measures direct red/warm transitions, parallel support, and contradictory exterior warmth.
## Sides: 0=left, 1=right, 2=top, 3=bottom.
## Returns (supported_red, supported_warm, direct_red, outside_warm).
func _band_transition_evidence(
	weights: Dictionary, columns: int, rows: int,
	side: int, line_index: int, band: int
) -> Vector4:
	var vertical_red: PackedFloat32Array = weights["vertical_red"]
	var vertical_warm: PackedFloat32Array = weights["vertical_warm"]
	var horizontal_red: PackedFloat32Array = weights["horizontal_red"]
	var horizontal_warm: PackedFloat32Array = weights["horizontal_warm"]
	var direct_red: float = 0.0
	var direct_warm: float = 0.0
	var parallel_red: float = 0.0
	var parallel_warm: float = 0.0
	var outside_warm: float = 0.0
	var outside_index: int = 0
	var inside_index: int = 0
	
	# The outward perpendicular segment must support red before parallel red can help.
	match side:
		0:
			outside_index = band * (columns - 1) + line_index - 1
			inside_index = band * (columns - 1) + line_index
			direct_red = horizontal_red[outside_index]
			outside_warm = horizontal_warm[outside_index]
			direct_warm = horizontal_warm[inside_index]
			if line_index >= 2:
				parallel_red = vertical_red[band * columns + line_index - 1]
			if line_index + 1 < columns:
				parallel_warm = vertical_warm[band * columns + line_index + 1]
		1:
			outside_index = band * (columns - 1) + line_index
			inside_index = band * (columns - 1) + line_index - 1
			direct_red = horizontal_red[outside_index]
			outside_warm = horizontal_warm[outside_index]
			direct_warm = horizontal_warm[inside_index]
			if line_index + 1 < columns:
				parallel_red = vertical_red[band * columns + line_index + 1]
			if line_index >= 1:
				parallel_warm = vertical_warm[band * columns + line_index - 1]
		2:
			outside_index = (line_index - 1) * columns + band
			inside_index = line_index * columns + band
			direct_red = vertical_red[outside_index]
			outside_warm = vertical_warm[outside_index]
			direct_warm = vertical_warm[inside_index]
			if line_index >= 2:
				parallel_red = horizontal_red[(line_index - 1) * (columns - 1) + band]
			if line_index + 1 < rows:
				parallel_warm = horizontal_warm[(line_index + 1) * (columns - 1) + band]
		3:
			outside_index = line_index * columns + band
			inside_index = (line_index - 1) * columns + band
			direct_red = vertical_red[outside_index]
			outside_warm = vertical_warm[outside_index]
			direct_warm = vertical_warm[inside_index]
			if line_index + 1 < rows:
				parallel_red = horizontal_red[(line_index + 1) * (columns - 1) + band]
			if line_index >= 1:
				parallel_warm = horizontal_warm[(line_index - 1) * (columns - 1) + band]
	
	# Nearby parallel lines may strengthen measured evidence, but never replace it.
	var supported_red: float = clampf(
		direct_red + minf(MAX_PARALLEL_BONUS_RATIO * direct_red, PARALLEL_SUPPORT_WEIGHT * parallel_red),
		0.0, 1.0
	)
	var supported_warm: float = clampf(
		direct_warm + minf(MAX_PARALLEL_BONUS_RATIO * direct_warm, PARALLEL_SUPPORT_WEIGHT * parallel_warm),
		0.0, 1.0
	)
	return Vector4(supported_red, supported_warm, direct_red, outside_warm)


## Converts a supported line span to its source-screenshot pixel coordinates.
func _make_source_segment(result: ScreenshotGridResult, side: int, evidence: Dictionary) -> Vector4:
	var line: int = int(evidence["line_index"])
	var start: int = int(evidence["band_start"])
	var end: int = int(evidence["band_end"])
	if side < 2:
		var x: float = result.evidence_vertical_lines_px[line]
		return Vector4(x, result.evidence_horizontal_lines_px[start], x, result.evidence_horizontal_lines_px[end])
	var y: float = result.evidence_horizontal_lines_px[line]
	return Vector4(result.evidence_vertical_lines_px[start], y, result.evidence_vertical_lines_px[end], y)

#endregion
