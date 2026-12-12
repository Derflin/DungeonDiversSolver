class_name ScreenshotPlayableSquareFitter
extends Node


signal progress_changed(stage: String, completed: int, total: int)


# Enables square-candidate ranking using independently detected transition boundaries.
# When disabled, selection uses only exhaustive image-evidence scoring.
const ENABLE_BOUNDARY_AWARE_CANDIDATE_SELECTION: bool = true
const MIN_BOUNDARY_SIDE_SUPPORT_RATIO: float = 0.45
const MAX_BOUNDARY_CONTRADICTION_RATIO: float = 0.10
const MAX_BOUNDARY_BASE_SCORE_DEFICIT: float = 0.26
const MIN_BOUNDARY_RANKING_ADVANTAGE: float = 0.015
const BOUNDARY_SPAN_BONUS_WEIGHT: float = 0.28
const BOUNDARY_HYPOTHESIS_BONUS_WEIGHT: float = 0.08
const BOUNDARY_CORNER_BONUS_WEIGHT: float = 0.04
const BOUNDARY_PROVISIONAL_PENALTY: float = 0.05

# Allows independently observed edges to break near-ties between existing visible squares.
const ENABLE_THREE_EDGE_NEAR_TIE_SELECTION: bool = true
const MAX_THREE_EDGE_RAW_SCORE_DEFICIT: float = 0.01
const MIN_THREE_EDGE_HYPOTHESIS_SCORE: float = 0.70
const MIN_THREE_EDGE_FULL_SPAN_SUPPORT: float = 0.75

# Select a reconstructed three-edge candidate only when it can be scored fully.
const ENABLE_THREE_EDGE_RECONSTRUCTED_SELECTION: bool = true
const MAX_RECONSTRUCTED_RAW_SCORE_DEFICIT: float = 0.12
const MIN_RECONSTRUCTED_CAPTURED_WARM_RELATIVE: float = 0.80

# Enables conservative confirmation for selected squares derived from transition boundaries.
# Existing exhaustive-search confirmation rules remain unchanged.
const ENABLE_TRANSITION_CANDIDATE_CONFIRMATION: bool = true
const MIN_TRANSITION_CONFIRMATION_RAW_SCORE: float = 0.60
const MIN_TRANSITION_CONFIRMATION_TOTAL_SUPPORT: float = 0.80
const MIN_TRANSITION_CONFIRMATION_SIDE_SUPPORT: float = 0.65
const MIN_TRANSITION_CONFIRMATION_HYPOTHESIS_SCORE: float = 0.75
const MIN_TRANSITION_CONFIRMATION_CORNERS: int = 2
const MIN_TRANSITION_CONFIRMATION_INTERIOR_WARM: float = 0.28
const MIN_TRANSITION_CONFIRMATION_SIDE_RED: float = 0.15
const MAX_TRANSITION_CONFIRMATION_OUTSIDE_WARM: float = 0.20
const MAX_TRANSITION_CONFIRMATION_RAW_DEFICIT: float = 0.03
const MIN_TRANSITION_CONFIRMATION_RANK_ADVANTAGE: float = 0.15

# Toggle for comparing legacy scoring against bounded warm color-quality weighting.
const APPLY_WARM_COLOR_QUALITY: bool = true

# Baseline exhaustive-search candidate thresholds and confirmation rules;
# independent transition support can change ranking but not these numeric gates.
const MIN_SQUARE_SIZE_CELLS: int = 5
const PROCESS_CANDIDATE_BATCH: int = 80

# Offer a small set of evidence-scored nearby sizes only when confirmation fails.
# These choices are never used to change the automatic square selection.
const ENABLE_NEARBY_BOUNDS_REVIEW_CANDIDATES: bool = true
const NEARBY_REVIEW_MAX_SIZE_DELTA: int = 2
const NEARBY_REVIEW_MAX_ORIGIN_DELTA: int = 1
const NEARBY_REVIEW_MAX_SCORE_DEFICIT: float = 0.30

# Permit one additional logical cell beyond a measured grid limit, but only
# as an explicitly provisional option in Review Bounds.
const ENABLE_CLIPPED_BOUNDS_REVIEW_CANDIDATES: bool = true
const CLIPPED_REVIEW_MAX_EXTENSION_CELLS: int = 1
const CLIPPED_REVIEW_MIN_VISIBLE_FRACTION: float = 0.90

# Independently scored smaller anchors may touch the last measured grid row.
# Add their clipped extensions only as review choices, after default ranking.
const ENABLE_LOCAL_CLIPPED_BOUNDS_REVIEW_CANDIDATES: bool = true
const LOCAL_CLIPPED_MAX_ANCHOR_SIZE_DELTA: int = 2
const LOCAL_CLIPPED_MAX_EXTRA_CELLS: int = 2
const LOCAL_CLIPPED_MIN_MEASURED_FRACTION: float = 0.85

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
	
	# Reset candidate-comparison diagnostics before processing a screenshot.
	result.square_fit_legacy_candidate.clear()
	result.square_fit_boundary_candidate.clear()
	result.square_fit_boundary_selected = false
	result.square_fit_selection_note = ""
	result.square_fit_confirmation_note = ""
	result.square_fit_review_candidates.clear()
	result.square_fit_review_required = false
	result.square_fit_review_reason = ""
	result.three_edge_inference.clear()
	result.two_edge_inference.clear()
	
	var column_count: int = result.evidence_vertical_lines_px.size()
	var row_count: int = result.evidence_horizontal_lines_px.size()
	# Preserve three-edge logical geometry independently of visible-square fitting.
	result.three_edge_inference = ScreenshotThreeEdgeSquareInference.infer(result)
	# Retain a suggested logical square even when the missing-axis offset is unknown.
	# This must not replace the image-evidence winner or an automatically confirmed square.
	result.two_edge_inference = ScreenshotTwoEdgeSquareInference.infer(result)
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
	
	# Retain the highest-scoring exhaustive-search candidate as the comparison baseline.
	# Keep a confirmed candidate unless its own acceptance checks reject it.
	var legacy_best: Dictionary = best
	var legacy_rejection: String = _get_rejection_reason(
		legacy_best, second_best, column_count, row_count
	)
	result.square_fit_legacy_candidate = _summarize_square_candidate(legacy_best)
	
	if ENABLE_BOUNDARY_AWARE_CANDIDATE_SELECTION:
		var boundary_evaluation: Dictionary = _evaluate_transition_square(
			result, evidence_grids, column_count, row_count
		)
		result.square_fit_boundary_candidate = boundary_evaluation
		if boundary_evaluation.has("candidate"):
			var suggested: Dictionary = boundary_evaluation["candidate"]
			var same_square: bool = _same_square(suggested, legacy_best)
			var ranking_score: float = float(boundary_evaluation["ranking_score"])
			var legacy_score: float = float(legacy_best["score"])
			var base_deficit: float = legacy_score - float(suggested["score"])
			if same_square:
				result.square_fit_selection_note = "Green boundaries agree with the legacy square."
			elif legacy_rejection.is_empty():
				result.square_fit_selection_note = "Kept the already confirmed legacy square."
			elif base_deficit > MAX_BOUNDARY_BASE_SCORE_DEFICIT:
				result.square_fit_selection_note = "Boundary square has too little original image evidence."
			elif ranking_score < legacy_score + MIN_BOUNDARY_RANKING_ADVANTAGE:
				result.square_fit_selection_note = "Legacy square still ranks higher after boundary support."
			else:
				# Select a better-supported alternative for preview without confirming its bounds.
				best = suggested
				result.square_fit_boundary_selected = true
				result.square_fit_selection_note = "Selected transition-derived square provisionally."
		else:
			result.square_fit_selection_note = str(boundary_evaluation.get("reason", "No usable boundary square."))
	else:
		result.square_fit_selection_note = "Boundary-aware selection disabled."
	
	# Resolve near-tied visible squares only when the four-sided route found no candidate.
	if ENABLE_BOUNDARY_AWARE_CANDIDATE_SELECTION \
			and ENABLE_THREE_EDGE_NEAR_TIE_SELECTION \
			and not result.square_fit_boundary_candidate.has("candidate"):
		var partial_evaluation: Dictionary = _evaluate_three_edge_near_tie(
			result, legacy_best, second_best
		)
		if partial_evaluation.has("candidate"):
			best = partial_evaluation["candidate"]
			result.square_fit_boundary_candidate = partial_evaluation
			result.square_fit_boundary_selected = true
			result.square_fit_selection_note = (
				"Selected a near-tied square matching three observed transitions; "
				+ "the missing fourth boundary requires manual review."
			)
	
	# Compare an inferred square only when all of its grid lines were measured.
	# Offscreen geometry remains separate metadata until calibration supports it.
	var reconstruction: Dictionary = result.three_edge_inference
	if ENABLE_THREE_EDGE_RECONSTRUCTED_SELECTION \
			and bool(reconstruction.get("available", false)) \
			and bool(reconstruction.get("fully_measured", false)) \
			and not result.square_fit_boundary_selected \
			and not result.square_fit_boundary_candidate.has("candidate") \
			and not legacy_rejection.is_empty():
		var reconstructed: Dictionary = _evaluate_candidate(
			evidence_grids, column_count, row_count,
			int(reconstruction["left"]), int(reconstruction["top"]),
			int(reconstruction["cell_count"])
		)
		if not reconstructed.is_empty():
			var raw_deficit: float = float(legacy_best["score"]) - float(reconstructed["score"])
			var captured_ratio: float = float(reconstructed["captured_warm_ratio"]) / maxf(
				0.001, float(legacy_best["captured_warm_ratio"])
			)
			if raw_deficit <= MAX_RECONSTRUCTED_RAW_SCORE_DEFICIT \
					and captured_ratio >= MIN_RECONSTRUCTED_CAPTURED_WARM_RELATIVE:
				best = reconstructed
				result.square_fit_boundary_candidate = {
					"candidate": reconstructed,
					"left": int(reconstruction["left"]),
					"top": int(reconstruction["top"]),
					"cell_count": int(reconstruction["cell_count"]),
					"legacy_score": float(reconstructed["score"]),
					"ranking_score": float(reconstructed["score"]),
					"provisional": true,
					"three_edge_reconstructed": true,
				}
				result.square_fit_boundary_selected = true
				result.square_fit_selection_note = (
					"Selected a three-edge reconstructed square provisionally; "
					+ "the missing fourth boundary requires manual review."
				)
	
	# Store the selected candidate geometry and evidence even if confirmation fails.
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
	
	# Evaluate confirmation separately from candidate selection and ranking.
	var rejection_reason: String = ""
	if result.square_fit_boundary_selected:
		if bool(result.square_fit_boundary_candidate.get("three_edge_near_tie", false)):
			rejection_reason = (
				"Three observed transitions support this square, but the fourth "
				+ "boundary is unavailable; manual review is required."
			)
		elif bool(result.square_fit_boundary_candidate.get("three_edge_reconstructed", false)):
			rejection_reason = (
				"Three measured transitions imply this square, but the fourth "
				+ "boundary is inferred; manual review is required."
			)
		elif ENABLE_TRANSITION_CANDIDATE_CONFIRMATION:
			rejection_reason = _get_transition_confirmation_rejection_reason(
				result, best, legacy_best, column_count, row_count
			)
		else:
			rejection_reason = "Transition-derived square requires separate confirmation."
	else:
		# Preserve the established exhaustive-search confirmation rules.
		rejection_reason = _get_rejection_reason(
			best, second_best, column_count, row_count
		)
	if not rejection_reason.is_empty():
		result.square_fit_confirmation_note = rejection_reason
		_set_unresolved(result, rejection_reason)
		# Only after final rejection, score nearby sizes and offsets for manual review.
		if ENABLE_NEARBY_BOUNDS_REVIEW_CANDIDATES:
			_append_nearby_review_candidates(
				result, evidence_grids, column_count, row_count, best
			)
		
		# An offscreen final boundary cannot be sampled by the exhaustive fitter.
		# Expose a narrowly extrapolated square for manual inspection instead.
		if ENABLE_CLIPPED_BOUNDS_REVIEW_CANDIDATES:
			_append_clipped_review_candidates(result, column_count, row_count)
		return true
	result.square_fit_confirmation_note = (
		"Confirmed from matching image and transition evidence."
		if result.square_fit_boundary_selected
		else "Confirmed using exhaustive image-evidence checks."
	)
	
	result.has_playable_bounds = true
	result.playable_bounds_px = result.candidate_playable_bounds_px
	result.playable_grid_size = result.candidate_playable_grid_size
	result.bounds_confidence = clampf(
		0.50 * float(best["boundary_red_coverage"])
		+ 0.35 * float(best["interior_warm_coverage"])
		+ 0.15 * float(best["inside_edge_warm_coverage"]),
		0.0, 1.0
	)
	_update_review_metadata(result)
	_set_status(result, "Playable square resolved: %d × %d cells (evidence score: %.0f%%)." % [
		cell_count, cell_count, result.candidate_score * 100.0
	])
	return true


## Requests cancellation at the next candidate-evaluation checkpoint.
func request_cancel() -> void:
	_cancel_requested = true

#endregion


#region Boundary-Aware Candidate Comparison

## Summarizes a square candidate's grid position, dimensions, and image-evidence score.
func _summarize_square_candidate(candidate: Dictionary) -> Dictionary:
	return {
		"left": int(candidate["left"]),
		"top": int(candidate["top"]),
		"cell_count": int(candidate["cell_count"]),
		"score": float(candidate["score"]),
	}


## Compares exact visible-grid origins and sizes, not floating-point pixel rectangles.
func _same_square(a: Dictionary, b: Dictionary) -> bool:
	return (
		int(a["left"]) == int(b["left"])
		and int(a["top"]) == int(b["top"])
		and int(a["cell_count"]) == int(b["cell_count"])
	)


## Checks whether a square's four grid indices agree with all available rank-one edges.
func _matches_observed_transition_lines(
	candidate: Dictionary, hypotheses: Array[Dictionary]
) -> bool:
	var left: int = int(candidate["left"])
	var top: int = int(candidate["top"])
	var count: int = int(candidate["cell_count"])
	var candidate_lines := PackedInt32Array([left, left + count, top, top + count])
	
	for side in range(4):
		if hypotheses[side].is_empty():
			continue
		if int(hypotheses[side]["line_index"]) != candidate_lines[side]:
			return false
	return true


## Finds an independently supported near-tied square without reconstructing offscreen edges.
func _evaluate_three_edge_near_tie(
	result: ScreenshotGridResult, raw_winner: Dictionary, runner_up: Dictionary
) -> Dictionary:
	if raw_winner.is_empty() or runner_up.is_empty():
		return {}
	
	var raw_deficit: float = float(raw_winner["score"]) - float(runner_up["score"])
	if raw_deficit < 0.0 or raw_deficit > MAX_THREE_EDGE_RAW_SCORE_DEFICIT:
		return {}
	
	# Require exactly three independently detected rank-one transitions.
	var hypotheses: Array[Dictionary] = [{}, {}, {}, {}]
	for hypothesis in result.boundary_hypotheses:
		if int(hypothesis.get("rank", -1)) != 1:
			continue
		var side: int = int(hypothesis.get("side", -1))
		if side >= 0 and side < 4 and hypotheses[side].is_empty():
			hypotheses[side] = hypothesis
	
	var observed_count: int = 0
	for hypothesis in hypotheses:
		if hypothesis.is_empty():
			continue
		observed_count += 1
		if float(hypothesis.get("score", 0.0)) < MIN_THREE_EDGE_HYPOTHESIS_SCORE:
			return {}
	if observed_count != 3:
		return {}
	
	# The runner-up must explain all three edges; the raw winner must not.
	if not _matches_observed_transition_lines(runner_up, hypotheses):
		return {}
	if _matches_observed_transition_lines(raw_winner, hypotheses):
		return {}
	
	# Require a supported, non-contradicted full-span observation on at least one edge.
	var has_supported_span: bool = false
	for span in result.transition_full_span_evidence:
		var side: int = int(span.get("side", -1))
		if side < 0 or side >= 4 or hypotheses[side].is_empty():
			continue
		if int(span.get("line_index", -1)) != int(hypotheses[side]["line_index"]):
			continue
		var total: int = int(span.get("total_bands", 0))
		if total != int(runner_up["cell_count"]) or total <= 0:
			continue
		if int(span.get("contradicted_bands", 0)) != 0:
			continue
		if float(span.get("supported_bands", 0)) / float(total) >= MIN_THREE_EDGE_FULL_SPAN_SUPPORT:
			has_supported_span = true
			break
	if not has_supported_span:
		return {}
	
	# Report a provisional alternative without modifying original image-evidence scores.
	return {
		"candidate": runner_up,
		"left": int(runner_up["left"]),
		"top": int(runner_up["top"]),
		"cell_count": int(runner_up["cell_count"]),
		"legacy_score": float(runner_up["score"]),
		"ranking_score": float(runner_up["score"]),
		"provisional": true,
		"three_edge_near_tie": true,
	}


## Scores the square implied by four independently detected transition positions.
## Rejects inconsistent or unsupported geometry without deleting any observations.
func _evaluate_transition_square(
	result: ScreenshotGridResult, weights: Dictionary,
	column_count: int, row_count: int
) -> Dictionary:
	var geometry: Dictionary = result.transition_span_geometry
	if not bool(geometry.get("has_four_sides", false)) or not bool(geometry.get("valid", false)):
		return {"reason": "Four usable transition sides are unavailable."}
	if not bool(geometry.get("square", false)):
		return {"reason": "Independent transitions do not form a square."}
	
	# Side order: left, right, top, bottom; use only rank-one hypotheses.
	var positions := PackedInt32Array([-1, -1, -1, -1])
	var hypothesis_score_total: float = 0.0
	var hypothesis_count: int = 0
	for hypothesis in result.boundary_hypotheses:
		if int(hypothesis.get("rank", -1)) != 1:
			continue
		var side: int = int(hypothesis["side"])
		if side < 0 or side >= 4 or positions[side] >= 0:
			continue
		positions[side] = int(hypothesis["line_index"])
		hypothesis_score_total += clampf(float(hypothesis["score"]), 0.0, 1.0)
		hypothesis_count += 1
	if hypothesis_count != 4:
		return {"reason": "Incomplete rank-one boundary hypotheses."}
	
	var left: int = positions[0]
	var right: int = positions[1]
	var top: int = positions[2]
	var bottom: int = positions[3]
	var cell_count: int = right - left
	if cell_count < MIN_SQUARE_SIZE_CELLS or cell_count != bottom - top:
		return {"reason": "Rank-one boundaries do not define a valid square."}
	if left < 0 or top < 0 or right >= column_count or bottom >= row_count:
		return {"reason": "Transition-derived square exceeds the visible grid."}
	if cell_count != int(geometry["width_cells"]) or cell_count != int(geometry["height_cells"]):
		return {"reason": "Full-span geometry disagrees with transition positions."}
	
	# Each edge must be measured between the same four proposed corners.
	var side_seen := PackedByteArray([0, 0, 0, 0])
	var supported_total: int = 0
	var bands_total: int = 0
	var contradicted_total: int = 0
	var minimum_side_support_ratio: float = 1.0
	for span in result.transition_full_span_evidence:
		var side: int = int(span["side"])
		if side < 0 or side >= 4 or side_seen[side] == 1:
			continue
		if int(span["line_index"]) != positions[side]:
			continue
		if int(span["total_bands"]) != cell_count:
			continue
		var supported: int = int(span["supported_bands"])
		var contradicted: int = int(span["contradicted_bands"])
		var side_support_ratio: float = float(supported) / float(cell_count)
		if side_support_ratio < MIN_BOUNDARY_SIDE_SUPPORT_RATIO:
			return {"reason": "A transition-derived side lacks sufficient observed support."}
		if float(contradicted) / float(cell_count) > MAX_BOUNDARY_CONTRADICTION_RATIO:
			return {"reason": "A transition-derived side has coherent contradictory evidence."}
		side_seen[side] = 1
		minimum_side_support_ratio = minf(minimum_side_support_ratio, side_support_ratio)
		supported_total += supported
		contradicted_total += contradicted
		bands_total += cell_count
	for seen in side_seen:
		if seen == 0:
			return {"reason": "Missing a matching corner-to-corner transition span."}
	
	# Require the candidate to satisfy the image-evidence checks for a playable square.
	var square: Dictionary = _evaluate_candidate(
		weights, column_count, row_count, left, top, cell_count
	)
	if square.is_empty():
		return {"reason": "Boundary square fails the original warm-evidence candidate gates."}
	
	var support_ratio: float = float(supported_total) / float(bands_total)
	var corner_ratio: float = clampf(float(geometry.get("corners_supported", 0)) / 4.0, 0.0, 1.0)
	var provisional: bool = bool(geometry.get("provisional", false))
	var bonus: float = (
		BOUNDARY_SPAN_BONUS_WEIGHT * support_ratio
		+ BOUNDARY_HYPOTHESIS_BONUS_WEIGHT * (hypothesis_score_total / 4.0)
		+ BOUNDARY_CORNER_BONUS_WEIGHT * corner_ratio
		- (BOUNDARY_PROVISIONAL_PENALTY if provisional else 0.0)
	)
	# Use transition support to rank candidates without changing confirmation status.
	return {
		"candidate": square,
		"left": left,
		"top": top,
		"cell_count": cell_count,
		"legacy_score": float(square["score"]),
		"bonus": maxf(0.0, bonus),
		"ranking_score": float(square["score"]) + maxf(0.0, bonus),
		"support_ratio": support_ratio,
		"minimum_side_support_ratio": minimum_side_support_ratio,
		"hypothesis_mean_score": hypothesis_score_total / 4.0,
		"contradicted_bands": contradicted_total,
		"corners_supported": int(geometry.get("corners_supported", 0)),
		"provisional": provisional,
	}


## Returns the first unmet condition for confirming a selected transition-derived square.
## Independent transition support reinforces image evidence but never replaces visibility checks.
func _get_transition_confirmation_rejection_reason(
	result: ScreenshotGridResult, selected: Dictionary, legacy_best: Dictionary,
	column_count: int, row_count: int
) -> String:
	var boundary: Dictionary = result.square_fit_boundary_candidate
	if not boundary.has("candidate"):
		return "Independent transition geometry is unavailable for confirmation."
	if bool(boundary.get("provisional", true)):
		return "A proposed boundary reaches the visible-grid edge; manual verification is required."
	
	# An edge without observable grid cells beyond it cannot establish complete map bounds.
	var left: int = int(selected["left"])
	var top: int = int(selected["top"])
	var right: int = left + int(selected["cell_count"])
	var bottom: int = top + int(selected["cell_count"])
	if left <= 0 or top <= 0 or right >= column_count - 1 or bottom >= row_count - 1:
		return "The selected square lacks visible exterior grid cells on at least one side."
	
	if float(selected["score"]) < MIN_TRANSITION_CONFIRMATION_RAW_SCORE:
		return "Original image evidence remains too weak to confirm the transition-derived square."
	if float(selected["interior_warm_coverage"]) < MIN_TRANSITION_CONFIRMATION_INTERIOR_WARM:
		return "The proposed playable interior lacks sufficient warm-grid evidence."
	if float(selected["minimum_side_red_coverage"]) < MIN_TRANSITION_CONFIRMATION_SIDE_RED:
		return "One side lacks sufficient directly classified red-line evidence."
	if float(selected["outside_warm_coverage"]) > MAX_TRANSITION_CONFIRMATION_OUTSIDE_WARM:
		return "Warm-grid observations outside the proposed square remain too strong."
	
	# Validate the complete four-sided boundary, not only its strongest supporting window.
	if float(boundary.get("support_ratio", 0.0)) < MIN_TRANSITION_CONFIRMATION_TOTAL_SUPPORT:
		return "Complete-boundary transition support is insufficient for confirmation."
	if float(boundary.get("minimum_side_support_ratio", 0.0)) < MIN_TRANSITION_CONFIRMATION_SIDE_SUPPORT:
		return "At least one full boundary side has insufficient measured support."
	if float(boundary.get("hypothesis_mean_score", 0.0)) < MIN_TRANSITION_CONFIRMATION_HYPOTHESIS_SCORE:
		return "The independent boundary hypotheses are not sufficiently consistent."
	if int(boundary.get("contradicted_bands", 0)) > 0:
		return "A proposed boundary contains coherent contradictory observations."
	if int(result.transition_span_geometry.get("corners_contradicted", 0)) > 0:
		return "Contradictory evidence is present near a proposed corner."
	if int(boundary.get("corners_supported", 0)) < MIN_TRANSITION_CONFIRMATION_CORNERS:
		return "Too few corners have independently supported neighboring segments."
	
	# A large original-evidence deficit cannot be overcome by a weighted boundary bonus.
	if float(legacy_best["score"]) - float(selected["score"]) > MAX_TRANSITION_CONFIRMATION_RAW_DEFICIT:
		return "Another square is appreciably stronger in the original image evidence."
	if float(boundary.get("ranking_score", 0.0)) - float(legacy_best["score"]) < MIN_TRANSITION_CONFIRMATION_RANK_ADVANTAGE:
		return "The transition-derived square is not sufficiently distinct from its strongest alternative."
	return ""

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
			var exterior_side_warm: float = _get_coherent_side_warm_coverage(
				vertical_warm if side < 2 else horizontal_warm,
				outside_line,
				top if side < 2 else left,
				cell_count,
				column_count if side < 2 else column_count - 1,
				side < 2
			)
			side_outside_warm[side] = maxf(side_outside_warm[side], exterior_side_warm)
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

## Scores small changes in size and origin around an unconfirmed primary square.
## The [param result] receives review-only alternatives, never confirmed bounds.
## The [param weights] dictionary holds the existing red/warm grid measurements.
## [param column_count] and [param row_count] are the measured grid-line counts.
## The [param selected] dictionary identifies the primary square being compared.
## Returns no result; only valid, supported alternative squares are appended.
func _append_nearby_review_candidates(
	result: ScreenshotGridResult, weights: Dictionary,
	column_count: int, row_count: int, selected: Dictionary
) -> void:
	var selected_left: int = int(selected["left"])
	var selected_top: int = int(selected["top"])
	var selected_count: int = int(selected["cell_count"])
	var selected_score: float = float(selected["score"])
	var maximum_count: int = mini(column_count - 1, row_count - 1)
	
	# Keep at most one highest-scoring candidate per adjacent map size.
	for size_delta in [1, 2, -1, -2]:
		if absi(size_delta) > NEARBY_REVIEW_MAX_SIZE_DELTA:
			continue
		var count: int = selected_count + size_delta
		if count < MIN_SQUARE_SIZE_CELLS or count > maximum_count:
			continue
		var best_alternative: Dictionary = {}
		for offset_y in range(-NEARBY_REVIEW_MAX_ORIGIN_DELTA, NEARBY_REVIEW_MAX_ORIGIN_DELTA + 1):
			for offset_x in range(-NEARBY_REVIEW_MAX_ORIGIN_DELTA, NEARBY_REVIEW_MAX_ORIGIN_DELTA + 1):
				var left: int = selected_left + offset_x
				var top: int = selected_top + offset_y
				if left < 0 or top < 0 \
						or left + count >= column_count or top + count >= row_count:
					continue
				var alternative: Dictionary = _evaluate_candidate(
					weights, column_count, row_count, left, top, count
				)
				if alternative.is_empty():
					continue
				var score: float = float(alternative["score"])
				if score < MIN_CANDIDATE_SCORE \
						or selected_score - score > NEARBY_REVIEW_MAX_SCORE_DEFICIT:
					continue
				if best_alternative.is_empty() or score > float(best_alternative["score"]):
					best_alternative = alternative
		if best_alternative.is_empty():
			continue
		var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
			result, int(best_alternative["left"]), int(best_alternative["top"]), count
		)
		if not bool(geometry.get("valid", false)):
			continue
		best_alternative["provisional"] = true
		_append_review_candidate(result, best_alternative, "nearby_square_evidence", false)


## Adds provisional offscreen-square review options to [param result] from
## strongly supported, maximally visible measured-grid candidates.
## A candidate reaching the last measured horizontal line can also generate a
## one-row-lower origin, so the extrapolated size does not dictate top alignment.
## [param column_count] and [param row_count] describe measured grid-line counts.
## Neither extrapolated size nor inferred origin is automatically confirmed.
func _append_clipped_review_candidates(
	result: ScreenshotGridResult, column_count: int, row_count: int
) -> void:
	var maximum_visible_count: int = mini(column_count - 1, row_count - 1)
	if maximum_visible_count < MIN_SQUARE_SIZE_CELLS:
		return
	
	# Inspect a snapshot so newly appended alternatives are never extended again.
	var anchors: Array[Dictionary] = result.square_fit_review_candidates.duplicate(true)
	for anchor in anchors:
		var anchor_count: int = int(anchor.get("cell_count", 0))
		if anchor_count != maximum_visible_count:
			continue
		if float(anchor.get("raw_score", 0.0)) < MIN_CANDIDATE_SCORE:
			continue
		
		var left: int = int(anchor["left"])
		var top: int = int(anchor["top"])
		var reaches_trailing_limit: bool = (
			left + anchor_count == column_count - 1
			or top + anchor_count == row_count - 1
		)
		if not reaches_trailing_limit:
			continue
		
		# The original square has been evaluated using measured grid evidence.
		# Extended and shifted options must use grid geometry extrapolation only.
		for extra_cells in range(1, CLIPPED_REVIEW_MAX_EXTENSION_CELLS + 1):
			var count: int = anchor_count + extra_cells
			var review_tops: Array[int] = [top]
			
			# A clipped lower boundary does not independently establish the map's
			# upper alignment. Offer a one-cell-lower draft only in that case.
			if top + anchor_count == row_count - 1:
				review_tops.append(top + 1)
			
			for review_top in review_tops:
				var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
					result, left, review_top, count
				)
				if not bool(geometry.get("valid", false)):
					continue
				if not bool(geometry.get("extends_beyond_measured_grid", false)):
					continue
				
				# Keep a substantial independently measured intersection even after
				# adjusting the origin; do not infer a mostly invisible square.
				var visible_cells: Rect2i = geometry["visible_grid_cells"]
				var visible_count: int = visible_cells.size.x * visible_cells.size.y
				var visible_fraction: float = float(visible_count) / float(count * count)
				if visible_fraction < CLIPPED_REVIEW_MIN_VISIBLE_FRACTION:
					continue
				
				# Reuse the anchor's score for ordering only, not as new evidence.
				# Review Bounds still requires explicit user confirmation.
				var review_source: String = (
					"clipped_grid_extension" if review_top == top
					else "clipped_grid_shifted_extension"
				)
				_append_review_candidate(result, {
					"left": left,
					"top": review_top,
					"cell_count": count,
					"score": float(anchor["raw_score"]),
					"provisional": true,
				}, review_source, false)


## Adds extra provisional bottom-clipped review choices from measured anchors.
## [param result] already contains the selected/ranked proposals and grid evidence.
## The candidates are offered only after ranking, so no inferred extension can
## become the new automatic default merely through an inherited anchor score.
## Returns no result and never confirms, selects, or applies playable bounds.
func append_local_clipped_review_candidates(result: ScreenshotGridResult) -> void:
	if not ENABLE_LOCAL_CLIPPED_BOUNDS_REVIEW_CANDIDATES:
		return
	if result == null or result.has_playable_bounds or not result.has_grid_geometry:
		return
	
	var column_count: int = result.evidence_vertical_lines_px.size()
	var row_count: int = result.evidence_horizontal_lines_px.size()
	var suggested_count: int = result.candidate_playable_grid_size.x
	if column_count < 2 or row_count < 2 or suggested_count < MIN_SQUARE_SIZE_CELLS:
		return
	
	# Analyze the pre-extension list only. Previously inferred clipped squares
	# must never become anchors for another unobserved extension.
	var anchors: Array[Dictionary] = result.square_fit_review_candidates.duplicate(true)
	for anchor in anchors:
		var anchor_count: int = int(anchor.get("cell_count", 0))
		if anchor_count < MIN_SQUARE_SIZE_CELLS:
			continue
		if absi(anchor_count - suggested_count) > LOCAL_CLIPPED_MAX_ANCHOR_SIZE_DELTA:
			continue
		if float(anchor.get("raw_score", 0.0)) < MIN_CANDIDATE_SCORE:
			continue
		
		# Only the primary, transition, or nearby-square scorer can establish
		# an anchor. An already extrapolated candidate has no new edge evidence.
		var sources: PackedStringArray = anchor.get("sources", PackedStringArray())
		if not sources.has("exhaustive") and not sources.has("transition") \
				and not sources.has("nearby_square_evidence"):
			continue
		
		var left: int = int(anchor.get("left", -1))
		var top: int = int(anchor.get("top", -1))
		if left < 0 or top < 0:
			continue
		if top + anchor_count != row_count - 1:
			continue
		if left + anchor_count > column_count - 1:
			continue
		
		var anchor_geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
			result, left, top, anchor_count
		)
		if not bool(anchor_geometry.get("valid", false)):
			continue
		if bool(anchor_geometry.get("extends_beyond_measured_grid", false)) \
				or bool(anchor_geometry.get("extends_beyond_image", false)):
			continue
		
		# A clipped lower boundary does not by itself establish the top row.
		# Retain the anchor row and offer one downward shift for manual review.
		for extra_cells in range(1, LOCAL_CLIPPED_MAX_EXTRA_CELLS + 1):
			var count: int = anchor_count + extra_cells
			if absi(count - suggested_count) > LOCAL_CLIPPED_MAX_ANCHOR_SIZE_DELTA:
				continue
			if left + count > column_count - 1:
				continue
			
			var review_tops: Array[int] = [top, top + 1]
			for review_top in review_tops:
				var missing_rows: int = review_top + count - (row_count - 1)
				if missing_rows < 1 or missing_rows > LOCAL_CLIPPED_MAX_EXTRA_CELLS:
					continue
				
				var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
					result, left, review_top, count
				)
				if not bool(geometry.get("valid", false)):
					continue
				if not bool(geometry.get("extends_beyond_measured_grid", false)):
					continue
				
				var visible: Rect2i = geometry["visible_grid_cells"]
				var measured_fraction: float = float(visible.size.x * visible.size.y) \
						/ float(count * count)
				if measured_fraction < LOCAL_CLIPPED_MIN_MEASURED_FRACTION:
					continue
				
				# Do not change any already supplied alternative or add its source
				# again: older one-row clipped choices retain their existing ranking.
				var already_offered: bool = false
				for existing in result.square_fit_review_candidates:
					if int(existing["left"]) == left \
							and int(existing["top"]) == review_top \
							and int(existing["cell_count"]) == count:
						already_offered = true
						break
				if already_offered:
					continue
				
				_append_review_candidate(result, {
					"left": left,
					"top": review_top,
					"cell_count": count,
					"score": float(anchor["raw_score"]),
					"provisional": true,
				}, "local_clipped_review_only", false)


## Records viable square alternatives without changing the selected or confirmed bounds.
func _update_review_metadata(result: ScreenshotGridResult) -> void:
	result.square_fit_review_candidates.clear()
	result.square_fit_review_required = not result.has_playable_bounds
	result.square_fit_review_reason = ""
	
	var legacy: Dictionary = result.square_fit_legacy_candidate
	if not legacy.is_empty():
		_append_review_candidate(result, legacy, "exhaustive", not result.square_fit_boundary_selected)
	
	var boundary: Dictionary = result.square_fit_boundary_candidate
	if boundary.has("candidate"):
		var alternative: Dictionary = {
			"left": int(boundary["left"]),
			"top": int(boundary["top"]),
			"cell_count": int(boundary["cell_count"]),
			"score": float(boundary["legacy_score"]),
			"provisional": bool(boundary.get("provisional", false)),
		}
		_append_review_candidate(result, alternative, "transition", result.square_fit_boundary_selected)
	
	if not result.square_fit_review_required:
		return
	if not result.has_playable_candidate:
		result.square_fit_review_reason = "No usable playable-square candidate was identified."
	elif result.square_fit_boundary_selected and bool(boundary.get("three_edge_near_tie", false)):
		result.square_fit_review_reason = (
			"Three observed transitions support the selected square, "
			+ "but the fourth boundary is unavailable."
		)
	elif result.square_fit_boundary_selected and bool(boundary.get("three_edge_reconstructed", false)):
		result.square_fit_review_reason = (
			"Three independently observed transitions imply this square; "
			+ "the remaining edge was inferred and requires manual review."
		)
	elif result.square_fit_boundary_selected and bool(boundary.get("provisional", false)):
		result.square_fit_review_reason = "A selected boundary reaches the visible grid limit."
	elif result.square_fit_boundary_selected:
		result.square_fit_review_reason = "The selected transition-derived square did not pass confirmation."
	else:
		result.square_fit_review_reason = "The selected image-evidence square did not pass confirmation."


## Adds a reviewable candidate once for each unique grid origin and size.
func _append_review_candidate(
	result: ScreenshotGridResult, candidate: Dictionary, source: String, selected: bool
) -> void:
	var left: int = int(candidate["left"])
	var top: int = int(candidate["top"])
	var count: int = int(candidate["cell_count"])
	for existing in result.square_fit_review_candidates:
		if int(existing["left"]) == left and int(existing["top"]) == top and int(existing["cell_count"]) == count:
			var sources: PackedStringArray = existing["sources"]
			sources.append(source)
			existing["sources"] = sources
			existing["selected"] = bool(existing["selected"]) or selected
			return
	result.square_fit_review_candidates.append({
		"left": left,
		"top": top,
		"cell_count": count,
		"raw_score": float(candidate["score"]),
		"sources": PackedStringArray([source]),
		"selected": selected,
		"provisional": bool(candidate.get("provisional", false)),
	})


## Reports an unresolved candidate without modifying the screenshot's recognized map geometry.
func _set_unresolved(result: ScreenshotGridResult, reason: String) -> void:
	result.bounds_rejection_reason = reason
	_update_review_metadata(result)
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
