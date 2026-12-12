class_name ScreenshotBoundsReviewCandidateRanker
extends RefCounted


# Compare provisional squares using the same measured segment evidence, regardless
# of whether their source is exhaustive, adaptive, nearby, or clipped inference.
# These weights are review-order heuristics, not bounds-confirmation thresholds.
const MIN_RECOMMENDATION_ADVANTAGE: float = 0.020
const MAX_WARM_CAPTURE_LOSS: float = 0.015
const MIN_EXPANSION_CAPTURE_GAIN: float = 0.015
# A centered two-edge offset is only a convenience. Require independently
# measured red support before preferring a differently aligned square.
const MIN_TWO_EDGE_RED_SUPPORT: float = 0.20
const MIN_TWO_EDGE_RED_ADVANTAGE: float = 0.12

# Local clipped alternatives are review-only unless independent line evidence
# clearly improves on the already selected provisional square.
const LOCAL_CLIPPED_RANK_MAX_SIZE_GAIN: int = 2
const LOCAL_CLIPPED_RANK_MAX_ORIGIN_SHIFT: int = 1
const LOCAL_CLIPPED_RANK_MAX_MISSING_ROWS: int = 2
const LOCAL_CLIPPED_RANK_MIN_VISIBLE_FRACTION: float = 0.85
const LOCAL_CLIPPED_RANK_MIN_SCORE_GAIN: float = 0.050
const LOCAL_CLIPPED_RANK_MIN_WARM_GAIN: float = 0.050
const LOCAL_CLIPPED_RANK_MIN_RED_SUPPORT: float = 0.30
const LOCAL_CLIPPED_RANK_MIN_RED_ADVANTAGE: float = 0.10
const LOCAL_CLIPPED_RANK_MIN_WINNER_MARGIN: float = 0.025


#region Provisional Candidate Ranking

## Ranks unconfirmed review candidates using independently measured grid segments.
## [param result] retains the original detector proposal and confirmation decision.
## Only its preferred review-candidate flag and diagnostic ranking notes can change.
## This does not accept bounds, infer missing pixels, or override user calibration.
static func rank_unconfirmed_candidates(result: ScreenshotGridResult) -> void:
	if result == null or result.has_playable_bounds or result.square_fit_review_candidates.is_empty():
		return
	
	# Three-edge reconstructions retain their established review precedence.
	if bool(result.three_edge_inference.get("available", false)):
		return
	
	var columns: int = result.evidence_vertical_lines_px.size()
	var rows: int = result.evidence_horizontal_lines_px.size()
	if columns < 2 or rows < 2:
		return
	
	var weights: Dictionary = _index_segments(result, columns, rows)
	if float(weights["total_warm"]) <= 0.0:
		return
	
	# The observed opposite edges establish the two-edge size, but a centered
	# perpendicular offset can be improved by an independently visible red edge.
	if bool(result.two_edge_inference.get("available", false)):
		_prefer_measured_two_edge_alignment(result, weights, columns, rows)
		return
	
	# Preserve an independently selected transition square. A general warm-line
	# density heuristic must not demote that stronger boundary-specific evidence.
	if result.square_fit_boundary_selected \
			and result.square_fit_boundary_candidate.has("candidate"):
		return
	
	if result.square_fit_review_candidates.size() < 2:
		return
	
	var current_index: int = -1
	var best_index: int = -1
	var scores: Array[Dictionary] = []
	var best_score: float = -1.0
	
	# Compute a fresh score for *every* geometry. Never compare a clipped
	# candidate's inherited anchor score with an exhaustive raw score.
	for index in range(result.square_fit_review_candidates.size()):
		var candidate: Dictionary = result.square_fit_review_candidates[index]
		if bool(candidate.get("selected", false)) and current_index < 0:
			current_index = index
		var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
			result, int(candidate["left"]), int(candidate["top"]),
			int(candidate["cell_count"])
		)
		var measurement: Dictionary = {}
		if bool(geometry.get("valid", false)):
			measurement = _measure_candidate(candidate, geometry, weights, columns, rows)
		candidate["review_rank_score"] = float(measurement.get("score", -1.0))
		result.square_fit_review_candidates[index] = candidate
		scores.append(measurement)
		if not measurement.is_empty() and float(measurement["score"]) > best_score:
			best_score = float(measurement["score"])
			best_index = index
	
	if best_index < 0 or current_index < 0:
		return
	var current: Dictionary = scores[current_index]
	var strongest: Dictionary = scores[best_index]
	if current.is_empty() or strongest.is_empty():
		return
	
	var current_candidate: Dictionary = result.square_fit_review_candidates[current_index]
	var recommended_index: int = current_index
	var recommended_score: float = float(current["score"])
	
	# Compare every candidate against the original, instead of promoting an
	# unjustified extension just because it has the single highest score.
	for index in range(scores.size()):
		var measurement: Dictionary = scores[index]
		if index == current_index or measurement.is_empty():
			continue
		var alternative: Dictionary = result.square_fit_review_candidates[index]
		var capture_gain: float = (
			float(measurement["captured_warm"]) - float(current["captured_warm"])
		)
		var is_expansion: bool = int(alternative["cell_count"]) > int(current_candidate["cell_count"])
		if float(measurement["score"]) - float(current["score"]) < MIN_RECOMMENDATION_ADVANTAGE:
			continue
		if capture_gain < -MAX_WARM_CAPTURE_LOSS:
			continue
		if is_expansion and capture_gain < MIN_EXPANSION_CAPTURE_GAIN:
			continue
		if float(measurement["score"]) > recommended_score:
			recommended_index = index
			recommended_score = float(measurement["score"])
	
	var recommend_alternative: bool = recommended_index != current_index
	if recommend_alternative:
		for index in range(result.square_fit_review_candidates.size()):
			var candidate: Dictionary = result.square_fit_review_candidates[index]
			candidate["selected"] = index == recommended_index
			result.square_fit_review_candidates[index] = candidate
	
	var preferred: Dictionary = result.square_fit_review_candidates[recommended_index]
	var note: String = "Review evidence ranking %s %dx%d at (%d,%d), score %.3f; highest measured score %.3f." % [
		"prefers" if recommend_alternative else "retains",
		int(preferred["cell_count"]), int(preferred["cell_count"]),
		int(preferred["left"]), int(preferred["top"]),
		recommended_score, best_score,
	]
	var score_details := PackedStringArray()
	for index in range(scores.size()):
		var measurement: Dictionary = scores[index]
		if measurement.is_empty():
			continue
		var candidate: Dictionary = result.square_fit_review_candidates[index]
		score_details.append("%dx%d (%d,%d): rank %.3f, warm %.3f" % [
			int(candidate["cell_count"]), int(candidate["cell_count"]),
			int(candidate["left"]), int(candidate["top"]),
			float(measurement["score"]), float(measurement["captured_warm"]),
		])
	result.square_fit_selection_note += " " + note + " Candidates: " + "; ".join(score_details)


## Prefers a measured perpendicular edge over an unverified centered offset.
## [param result] contains the two-edge inference and independently generated review
## candidates. [param weights] holds the common line evidence indexed by
## [param columns] and [param rows]. The inferred size is never changed.
## Only a clearly supported same-size review option can replace the default.
static func _prefer_measured_two_edge_alignment(
	result: ScreenshotGridResult, weights: Dictionary, columns: int, rows: int
) -> void:
	var inference: Dictionary = result.two_edge_inference
	var placement: String = str(inference.get("placement_source", ""))
	if placement != "centered" and placement != "centered_conflicting_hints":
		return
	
	var count: int = int(inference.get("cell_count", 0))
	var inferred_left: int = int(inference.get("left", 0))
	var inferred_top: int = int(inference.get("top", 0))
	var inferred_geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
		result, inferred_left, inferred_top, count
	)
	if not bool(inferred_geometry.get("valid", false)):
		return
	var inferred_candidate: Dictionary = {
		"left": inferred_left,
		"top": inferred_top,
		"cell_count": count,
	}
	var inferred_measure: Dictionary = _measure_candidate(
		inferred_candidate, inferred_geometry, weights, columns, rows
	)
	var inferred_red: float = _missing_axis_red_support(
		inferred_candidate, str(inference.get("orientation", "")), weights, columns, rows
	)
	var best_index: int = -1
	var best_red: float = inferred_red
	
	# Keep the independently inferred square size. Only compare offsets for that
	# exact size, and refuse alternatives that lose substantial warm evidence.
	for index in range(result.square_fit_review_candidates.size()):
		var candidate: Dictionary = result.square_fit_review_candidates[index]
		if int(candidate["cell_count"]) != count:
			continue
		if int(candidate["left"]) == inferred_left and int(candidate["top"]) == inferred_top:
			continue
		var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
			result, int(candidate["left"]), int(candidate["top"]), count
		)
		if not bool(geometry.get("valid", false)):
			continue
		var evidence: Dictionary = _measure_candidate(candidate, geometry, weights, columns, rows)
		if float(evidence["captured_warm"]) < \
				float(inferred_measure["captured_warm"]) - MAX_WARM_CAPTURE_LOSS:
			continue
		var measured_red: float = _missing_axis_red_support(
			candidate, str(inference.get("orientation", "")), weights, columns, rows
		)
		if measured_red < MIN_TWO_EDGE_RED_SUPPORT:
			continue
		if measured_red - inferred_red < MIN_TWO_EDGE_RED_ADVANTAGE:
			continue
		if best_index < 0 or measured_red > best_red:
			best_index = index
			best_red = measured_red
	
	if best_index < 0:
		result.square_fit_selection_note += (
			" Centered two-edge placement retained: no same-size review option "
			+ "has sufficiently stronger observed perpendicular red evidence."
		)
		return
	
	# Both the import preview and Review Bounds must honor this same decision.
	# The inference remains an available, editable alternative.
	for index in range(result.square_fit_review_candidates.size()):
		var candidate: Dictionary = result.square_fit_review_candidates[index]
		candidate["selected"] = index == best_index
		result.square_fit_review_candidates[index] = candidate
	inference["review_prefers_measured_offset"] = true
	result.two_edge_inference = inference
	var selected: Dictionary = result.square_fit_review_candidates[best_index]
	result.square_fit_selection_note += (
		" Measured perpendicular red evidence prefers same-size review geometry "
		+ "%dx%d at (%d,%d), red %.3f versus centered %.3f; remains provisional."
	) % [count, count, int(selected["left"]), int(selected["top"]), best_red, inferred_red]


## Measures the strongest visible red boundary on the two-edge missing axis.
## [param candidate] supplies the offset and size; [param orientation] indicates
## which axis was determined from observed opposite edges. [param weights] holds
## classified red segments; [param columns] and [param rows] bound measured lines.
## Returns -1 if no perpendicular boundary line is visible.
static func _missing_axis_red_support(
	candidate: Dictionary, orientation: String, weights: Dictionary,
	columns: int, rows: int
) -> float:
	var left: int = int(candidate["left"])
	var top: int = int(candidate["top"])
	var right: int = left + int(candidate["cell_count"])
	var bottom: int = top + int(candidate["cell_count"])
	if orientation == "left_right":
		var horizontal_red: PackedFloat32Array = weights["horizontal_red"]
		var top_red: float = _side_average(
			horizontal_red, top, left, right, columns - 1, rows, columns - 1, false
		)
		var bottom_red: float = _side_average(
			horizontal_red, bottom, left, right, columns - 1, rows, columns - 1, false
		)
		return maxf(top_red, bottom_red)
	if orientation == "top_bottom":
		var vertical_red: PackedFloat32Array = weights["vertical_red"]
		var left_red: float = _side_average(
			vertical_red, left, top, bottom, columns, columns, rows - 1, true
		)
		var right_red: float = _side_average(
			vertical_red, right, top, bottom, columns, columns, rows - 1, true
		)
		return maxf(left_red, right_red)
	return -1.0


## Reconsiders only newly appended local bottom-clipped review alternatives.
## [param result] contains the existing provisional selection and all measured
## grid segments. A candidate is preferred only when its own measured warm,
## red-boundary, and composite evidence improve on the original proposal.
## Returns no value; inferred/confirmed bounds and manual selections are unchanged.
static func prefer_local_clipped_candidate(result: ScreenshotGridResult) -> void:
	if result == null or result.has_playable_bounds:
		return
	if result.square_fit_review_candidates.size() < 2:
		return
	
	# Preserve independent edge inference and transition-based precedence.
	if bool(result.three_edge_inference.get("available", false)) \
			or bool(result.two_edge_inference.get("available", false)) \
			or result.square_fit_boundary_selected:
		return
	
	var columns: int = result.evidence_vertical_lines_px.size()
	var rows: int = result.evidence_horizontal_lines_px.size()
	if columns < 2 or rows < 2:
		return
	
	var selected_index: int = -1
	for index in range(result.square_fit_review_candidates.size()):
		if bool(result.square_fit_review_candidates[index].get("selected", false)):
			selected_index = index
			break
	if selected_index < 0:
		return
	
	var selected: Dictionary = result.square_fit_review_candidates[selected_index]
	var selected_size: int = int(selected["cell_count"])
	var selected_left: int = int(selected["left"])
	var selected_top: int = int(selected["top"])
	var selected_geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
		result, selected_left, selected_top, selected_size
	)
	if not bool(selected_geometry.get("valid", false)):
		return
	
	var weights: Dictionary = _index_segments(result, columns, rows)
	if float(weights["total_warm"]) <= 0.0:
		return
	var baseline: Dictionary = _measure_candidate(
		selected, selected_geometry, weights, columns, rows
	)
	if baseline.is_empty():
		return
	
	var best_index: int = -1
	var best_score: float = -1.0
	var runner_up_score: float = -1.0
	var details := PackedStringArray()
	
	for index in range(result.square_fit_review_candidates.size()):
		if index == selected_index:
			continue
		var candidate: Dictionary = result.square_fit_review_candidates[index]
		var sources: PackedStringArray = candidate.get("sources", PackedStringArray())
		if not sources.has("local_clipped_review_only"):
			continue
		
		var count: int = int(candidate["cell_count"])
		var left: int = int(candidate["left"])
		var top: int = int(candidate["top"])
		var size_gain: int = count - selected_size
		if size_gain < 1 or size_gain > LOCAL_CLIPPED_RANK_MAX_SIZE_GAIN:
			continue
		if absi(left - selected_left) > LOCAL_CLIPPED_RANK_MAX_ORIGIN_SHIFT \
				or absi(top - selected_top) > LOCAL_CLIPPED_RANK_MAX_ORIGIN_SHIFT:
			continue
		if left < 0 or top < 0 or left + count > columns - 1:
			continue
		
		var missing_rows: int = top + count - (rows - 1)
		if missing_rows < 1 or missing_rows > LOCAL_CLIPPED_RANK_MAX_MISSING_ROWS:
			continue
		var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
			result, left, top, count
		)
		if not bool(geometry.get("valid", false)) \
				or not bool(geometry.get("extends_beyond_measured_grid", false)):
			continue
		var visible_fraction: float = float(geometry["visible_cell_count"]) \
				/ float(count * count)
		if visible_fraction < LOCAL_CLIPPED_RANK_MIN_VISIBLE_FRACTION:
			continue
		
		# Score the proposed geometry from its own actual measured segments.
		# Never rank this candidate using its inherited anchor raw_score.
		var measured: Dictionary = _measure_candidate(
			candidate, geometry, weights, columns, rows
		)
		if measured.is_empty():
			continue
		candidate["review_rank_score"] = float(measured["score"])
		result.square_fit_review_candidates[index] = candidate
		
		var score_gain: float = float(measured["score"]) - float(baseline["score"])
		var warm_gain: float = float(measured["captured_warm"]) \
				- float(baseline["captured_warm"])
		var red_gain: float = float(measured["boundary_red"]) \
				- float(baseline["boundary_red"])
		var eligible: bool = score_gain >= LOCAL_CLIPPED_RANK_MIN_SCORE_GAIN \
				and warm_gain >= LOCAL_CLIPPED_RANK_MIN_WARM_GAIN \
				and float(measured["boundary_red"]) >= LOCAL_CLIPPED_RANK_MIN_RED_SUPPORT \
				and red_gain >= LOCAL_CLIPPED_RANK_MIN_RED_ADVANTAGE
		
		# Keep each decision visible in Show analysis diagnostics.
		details.append("%dx%d (%d,%d): rank %.3f (+%.3f), warm %.3f (+%.3f), red %.3f (+%.3f), %s" % [
			count, count, left, top, float(measured["score"]), score_gain,
			float(measured["captured_warm"]), warm_gain,
			float(measured["boundary_red"]), red_gain,
			"eligible" if eligible else "rejected",
		])
		if not eligible:
			continue
		
		var proposed_score: float = float(measured["score"])
		if proposed_score > best_score:
			runner_up_score = best_score
			best_score = proposed_score
			best_index = index
		elif proposed_score > runner_up_score:
			runner_up_score = proposed_score
	
	if details.is_empty():
		return
	
	var summary: String = " Local clipped ranking compared with %dx%d at (%d,%d), rank %.3f, warm %.3f, red %.3f: " % [
		selected_size, selected_size, selected_left, selected_top,
		float(baseline["score"]), float(baseline["captured_warm"]),
		float(baseline["boundary_red"]),
	]
	if best_index < 0:
		result.square_fit_selection_note += summary + "original selection retained. " \
				+ "; ".join(details)
		return
	if runner_up_score >= 0.0 \
			and best_score - runner_up_score < LOCAL_CLIPPED_RANK_MIN_WINNER_MARGIN:
		result.square_fit_selection_note += summary + "competing alternatives too close; original selection retained. " \
				+ "; ".join(details)
		return
	
	for index in range(result.square_fit_review_candidates.size()):
		var candidate: Dictionary = result.square_fit_review_candidates[index]
		candidate["selected"] = index == best_index
		result.square_fit_review_candidates[index] = candidate
	var preferred: Dictionary = result.square_fit_review_candidates[best_index]
	result.square_fit_selection_note += summary + "prefers provisional %dx%d at (%d,%d). " % [
		int(preferred["cell_count"]), int(preferred["cell_count"]),
		int(preferred["left"]), int(preferred["top"]),
	] + "; ".join(details)


## Builds confidence-weighted warm and red segment arrays from [param result].
## [param columns] and [param rows] give measured grid-line counts.
## Returns evidence indexed identically for every provisional candidate.
static func _index_segments(result: ScreenshotGridResult, columns: int, rows: int) -> Dictionary:
	var vertical_warm := PackedFloat32Array()
	var horizontal_warm := PackedFloat32Array()
	var vertical_red := PackedFloat32Array()
	var horizontal_red := PackedFloat32Array()
	vertical_warm.resize(columns * (rows - 1))
	horizontal_warm.resize((columns - 1) * rows)
	vertical_red.resize(columns * (rows - 1))
	horizontal_red.resize((columns - 1) * rows)
	var total_warm: float = 0.0
	
	for entry in result.segment_evidence:
		var state: int = int(entry.get("state", 0))
		if state == 0:
			continue
		var line: int = int(entry["line_index"])
		var band: int = int(entry["band_index"])
		var vertical: bool = bool(entry["vertical"])
		var weight: float = clampf(float(entry["confidence"]), 0.0, 1.0)
		if state > 0:
			weight *= clampf(float(entry.get("color_quality", 1.0)), 0.0, 1.0)
		elif int(entry.get("masked_red_samples", 0)) > 0:
			weight *= 0.75
		if vertical:
			if line < 0 or line >= columns or band < 0 or band >= rows - 1:
				continue
			var offset: int = band * columns + line
			if state > 0:
				vertical_warm[offset] = weight
				total_warm += weight
			else:
				vertical_red[offset] = weight
		else:
			if line < 0 or line >= rows or band < 0 or band >= columns - 1:
				continue
			var offset: int = line * (columns - 1) + band
			if state > 0:
				horizontal_warm[offset] = weight
				total_warm += weight
			else:
				horizontal_red[offset] = weight
	return {
		"vertical_warm": vertical_warm,
		"horizontal_warm": horizontal_warm,
		"vertical_red": vertical_red,
		"horizontal_red": horizontal_red,
		"total_warm": total_warm,
	}


## Measures captured warm evidence, density, and independently observed edges.
## [param candidate] is a grid-aligned review choice; [param geometry] is validated.
## [param weights] holds common measured segments for [param columns] and [param rows].
## Returns only a provisional ranking score and explainable evidence components.
static func _measure_candidate(
	candidate: Dictionary, geometry: Dictionary, weights: Dictionary,
	columns: int, rows: int
) -> Dictionary:
	var left: int = int(candidate["left"])
	var top: int = int(candidate["top"])
	var right: int = left + int(candidate["cell_count"])
	var bottom: int = top + int(candidate["cell_count"])
	var vertical_warm: PackedFloat32Array = weights["vertical_warm"]
	var horizontal_warm: PackedFloat32Array = weights["horizontal_warm"]
	var vertical_red: PackedFloat32Array = weights["vertical_red"]
	var horizontal_red: PackedFloat32Array = weights["horizontal_red"]
	var interior_sum: float = 0.0
	var observed_positions: int = 0
	
	# Count only segments strictly inside the proposed border. Unseen grid
	# extensions contribute no fabricated warm pixels or density measurements.
	for row in range(maxi(0, top), mini(rows - 1, bottom)):
		for column in range(maxi(0, left + 1), mini(columns, right)):
			interior_sum += vertical_warm[row * columns + column]
			observed_positions += 1
	for row in range(maxi(0, top + 1), mini(rows, bottom)):
		for column in range(maxi(0, left), mini(columns - 1, right)):
			interior_sum += horizontal_warm[row * (columns - 1) + column]
			observed_positions += 1
	
	var captured_warm: float = clampf(interior_sum / maxf(1.0, float(weights["total_warm"])), 0.0, 1.0)
	var warm_density: float = interior_sum / float(maxi(1, observed_positions))
	var boundary_red_total: float = 0.0
	var boundary_sides: int = 0
	var transition_total: float = 0.0
	var exterior_warm_total: float = 0.0
	var observed_exterior_sides: int = 0
	
	# Boundary and transition evidence is counted only where BOTH the inner
	# and outer comparison lines have actually been measured.
	for side in range(4):
		var warm_array: PackedFloat32Array = vertical_warm if side < 2 else horizontal_warm
		var red_array: PackedFloat32Array = vertical_red if side < 2 else horizontal_red
		var stride: int = columns if side < 2 else columns - 1
		var start: int = top if side < 2 else left
		var finish: int = bottom if side < 2 else right
		var maximum_line: int = columns if side < 2 else rows
		var maximum_band: int = rows - 1 if side < 2 else columns - 1
		var edge: int = left
		match side:
			1:
				edge = right
			2:
				edge = top
			3:
				edge = bottom
		var interior: int = edge + 1 if side == 0 or side == 2 else edge - 1
		var exterior: int = edge - 1 if side == 0 or side == 2 else edge + 1
		var boundary_red: float = _side_average(red_array, edge, start, finish, stride, maximum_line, maximum_band, side < 2)
		if boundary_red >= 0.0:
			boundary_red_total += boundary_red
			boundary_sides += 1
		var inside_warm: float = _side_average(warm_array, interior, start, finish, stride, maximum_line, maximum_band, side < 2)
		var outside_warm: float = _side_average(warm_array, exterior, start, finish, stride, maximum_line, maximum_band, side < 2)
		if inside_warm < 0.0 or outside_warm < 0.0:
			continue
		observed_exterior_sides += 1
		exterior_warm_total += outside_warm
		transition_total += (
			clampf((inside_warm - outside_warm) / 0.50, 0.0, 1.0)
			* clampf(inside_warm / 0.35, 0.0, 1.0)
		)
	
	var boundary_red_score: float = boundary_red_total / float(maxi(1, boundary_sides))
	var transition_score: float = transition_total / float(maxi(1, observed_exterior_sides))
	var exterior_warm_score: float = exterior_warm_total / float(maxi(1, observed_exterior_sides))
	var exterior_observability: float = float(observed_exterior_sides) / 4.0
	var visible_fraction: float = float(geometry["visible_cell_count"]) / float(int(candidate["cell_count"]) * int(candidate["cell_count"]))
	
	# Captured support prevents undersized proposals; density and independently
	# visible transitions limit overexpansion. Offscreen support is never assumed.
	var score: float = (
		0.46 * captured_warm
		+ 0.22 * warm_density
		+ 0.12 * boundary_red_score
		+ 0.16 * transition_score
		+ 0.04 * exterior_observability
		- 0.14 * exterior_warm_score
		- 0.08 * (1.0 - visible_fraction)
	)
	return {
		"score": score,
		"captured_warm": captured_warm,
		"warm_density": warm_density,
		"boundary_red": boundary_red_score,
		"transition": transition_score,
		"exterior_warm": exterior_warm_score,
		"visible_fraction": visible_fraction,
	}


## Returns the mean measured line support, or -1 when the line is unobservable.
## [param weights] contains warm or red segment confidences.
## [param line] is the fixed grid line; [param start] and [param finish] bound its span.
## [param stride] indexes each band, while [param line_count] and [param band_count]
## limit measured positions; [param vertical] selects the array's index layout.
## Unobserved cells are never counted as zero.
static func _side_average(
	weights: PackedFloat32Array, line: int, start: int, finish: int,
	stride: int, line_count: int, band_count: int, vertical: bool
) -> float:
	if line < 0 or line >= line_count:
		return -1.0
	var visible_start: int = maxi(0, start)
	var visible_finish: int = mini(band_count, finish)
	if visible_finish <= visible_start:
		return -1.0
	var total: float = 0.0
	for band in range(visible_start, visible_finish):
		var offset: int = band * stride + line if vertical else line * stride + band
		total += weights[offset]
	return total / float(visible_finish - visible_start)

#endregion
