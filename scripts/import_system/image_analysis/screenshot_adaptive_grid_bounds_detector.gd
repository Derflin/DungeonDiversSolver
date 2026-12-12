class_name ScreenshotAdaptiveGridBoundsDetector
extends Node


signal progress_changed(stage: String, completed: int, total: int)


# Measure grid-line appearance independently from fixed warm/red classifications.
const SEGMENT_SAMPLE_COUNT: int = 9
const LINE_NEIGHBOR_SPACING_RATIO: float = 0.18
const MIN_RED_RIDGE_GAIN: float = 2.2
const MIN_LINE_RED: float = 32.0
const MAX_FLANK_RED_DIFFERENCE: float = 35.0
const MIN_SEGMENT_SAMPLES: int = 3
const MIN_SEGMENT_WEIGHT: float = 0.20
const PROCESS_SEGMENT_BATCH: int = 70
const PROCESS_CANDIDATE_BATCH: int = 80

# Require repeated, distinguishable color groups before fitting a square.
const CLUSTER_ITERATIONS: int = 12
const CLUSTER_SEED_LOWER_QUANTILE: float = 0.20
const CLUSTER_SEED_UPPER_QUANTILE: float = 0.80
const MIN_GROUP_SEGMENTS: int = 12
const MIN_GROUP_SEPARATION: float = 0.12
const MIN_SQUARE_SIZE_CELLS: int = 5
const MIN_REGION_WEIGHT: float = 10.0
const MIN_INTERIOR_PURITY: float = 0.70
const MIN_EXTERIOR_CONTRAST: float = 0.70
const MIN_ORIENTATION_SAMPLES: int = 5
const MIN_SIDE_PAIRED_SAMPLES: int = 3
const MIN_SIDE_AGREEMENT: float = 0.60
const MIN_PROPOSAL_SCORE: float = 0.80
const MIN_UNIQUE_SCORE_MARGIN: float = 0.045


var _cancel_requested: bool = false


#region Adaptive Bounds Analysis

## Searches for a spatially coherent grid-color square using the measured grid geometry.
## [param sample] is the RGBA8 image used by the earlier grid detectors.
## [param result] contains the source-space grid lines and primary bounds evidence.
## Returns false if analysis was cancelled; proposals remain unconfirmed until accepted.
func analyze(sample: Image, result: ScreenshotGridResult) -> bool:
	_cancel_requested = false
	if sample == null or sample.is_empty() or result == null or not result.has_grid_geometry:
		return true
	result.adaptive_color_groups.clear()
	result.adaptive_color_segments.clear()
	result.adaptive_color_candidates.clear()
	result.adaptive_color_note = ""
	if sample.get_format() != Image.FORMAT_RGBA8 or result.segment_evidence.is_empty():
		result.adaptive_color_note = "Adaptive color sampling is unavailable."
		return true
	
	# Confirmed squares do not need independent recovery proposals.
	if result.has_playable_bounds:
		result.adaptive_color_note = "Primary playable bounds are already confirmed."
		return true
	
	# Remember whether the primary analysis already offered a user-reviewable draft.
	# An unconfirmed proposal must not suppress a second, independent comparison.
	var has_primary_proposal: bool = not result.get_preferred_bounds_proposal().is_empty()
	
	var observations: Array[Dictionary] = await _collect_observations(sample, result)
	if _cancel_requested:
		return false

	# Preserve measured line colors regardless of whether grouping succeeds.
	# Diagnostic reports use these observations to investigate rejected groups.
	result.adaptive_color_segments = observations.duplicate(true)

	if observations.size() < MIN_GROUP_SEGMENTS * 2:
		result.adaptive_color_note = "Too few reliable line-color observations."
		return true
	
	# Prefer two recurring appearances; allow a third if two groups do not explain a square.
	for group_count in [2, 3]:
		var grouping: Dictionary = _cluster_observations(observations, group_count)
		if grouping.is_empty():
			continue
		var groups: Array[Dictionary] = grouping["groups"]
		var indexed: Dictionary = grouping["indexed"]
		var candidates: Array[Dictionary] = await _find_square_candidates(
			result, observations, indexed, group_count
		)
		if _cancel_requested:
			return false
		result.adaptive_color_groups = groups.duplicate(true)
		result.adaptive_color_segments = observations.duplicate(true)
		result.adaptive_color_candidates = candidates.slice(0, mini(3, candidates.size()))
		if candidates.is_empty():
			continue
		var best: Dictionary = candidates[0]
		var separation: float = 1.0
		if candidates.size() > 1:
			separation = float(best["score"]) - float(candidates[1]["score"])
		# Add independently scored alternatives without changing the existing draft.
		# Near ties are suitable for manual review, not automatic promotion.
		if has_primary_proposal:
			for alternative in result.adaptive_color_candidates:
				_append_review_alternative(result, alternative)
			result.adaptive_color_note = (
				"Compared %d independently scored color squares with the unconfirmed primary proposal; "
				+ "the primary selection is unchanged."
			) % result.adaptive_color_candidates.size()
			return true
		
		if separation < MIN_UNIQUE_SCORE_MARGIN:
			result.adaptive_color_note = "Several similarly supported color squares require manual calibration."
			return true
		
		# Only the no-primary-proposal route may create the original adaptive draft.
		_store_review_candidate(result, best)
		result.adaptive_color_note = "Proposed %dx%d cells at grid (%d,%d) from %d color groups; review required." % [
			int(best["cell_count"]), int(best["cell_count"]),
			int(best["left"]), int(best["top"]), group_count,
		]
		return true
	
	result.adaptive_color_note = "No square has sufficient interior, exterior and four-sided color evidence."
	return true


## Requests cancellation at the next segment or square-processing checkpoint.
func request_cancel() -> void:
	_cancel_requested = true

#endregion


#region Grid-Line Color Sampling

## Extracts reliable line-color ratios without using the primary color labels.
## [param sample] supplies the pixel data at the analysis resolution.
## [param result] supplies grid-indexed segments and verified stripe masks.
## Returns measured segments with normalized color features and confidence weights.
func _collect_observations(sample: Image, result: ScreenshotGridResult) -> Array[Dictionary]:
	var observations: Array[Dictionary] = []
	var size: Vector2i = sample.get_size()
	var rgba: PackedByteArray = sample.get_data()
	var scale := Vector2(
		float(size.x) / float(result.source_size.x),
		float(size.y) / float(result.source_size.y)
	)
	var total: int = result.segment_evidence.size()
	
	for segment_index in range(total):
		var segment: Dictionary = result.segment_evidence[segment_index]
		var vertical: bool = bool(segment["vertical"])
		var line_index: int = int(segment["line_index"])
		var band_index: int = int(segment["band_index"])
		
		# Ignore segments beside checked-cell markings, including suspected markings.
		if _touches_striped_cell(result, vertical, line_index, band_index):
			continue
		var source_line: Vector4 = segment["source_segment"]
		var start_point := Vector2(source_line.x * scale.x, source_line.y * scale.y)
		var end_point := Vector2(source_line.z * scale.x, source_line.w * scale.y)
		var normal_spacing: float = (
			result.grid_spacing_px.x * scale.x
			if vertical else result.grid_spacing_px.y * scale.y
		)
		var flank_distance: int = maxi(3, roundi(normal_spacing * LINE_NEIGHBOR_SPACING_RATIO))
		var green_ratios := PackedFloat32Array()
		var blue_ratios := PackedFloat32Array()
		var red_gains := PackedFloat32Array()
		
		# Use several positions so room artwork cannot dominate a whole line segment.
		for sample_index in range(SEGMENT_SAMPLE_COUNT):
			var fraction: float = float(sample_index + 1) / float(SEGMENT_SAMPLE_COUNT + 1)
			var point: Vector2 = start_point.lerp(end_point, fraction)
			var reading: Dictionary = _measure_ridge(rgba, size, point, vertical, flank_distance)
			if reading.is_empty():
				continue
			green_ratios.append(float(reading["green_ratio"]))
			blue_ratios.append(float(reading["blue_ratio"]))
			red_gains.append(float(reading["red_gain"]))
		
		if green_ratios.size() >= MIN_SEGMENT_SAMPLES:
			var median_gain: float = _median(red_gains)
			var weight: float = minf(1.0, float(green_ratios.size()) / 7.0) \
					* minf(1.0, median_gain / 6.0)
			if weight >= MIN_SEGMENT_WEIGHT:
				observations.append({
					"vertical": vertical,
					"line_index": line_index,
					"band_index": band_index,
					"feature": Vector2(_median(green_ratios), _median(blue_ratios)),
					"weight": weight,
					"samples": green_ratios.size(),
					"group": -1,
				})
		
		if (segment_index + 1) % PROCESS_SEGMENT_BATCH == 0 or segment_index == total - 1:
			progress_changed.emit("Measuring adaptive grid colors", segment_index + 1, total)
			await get_tree().process_frame
			if _cancel_requested:
				return []
	return observations


## Measures a narrow grid ridge by comparing its red channel to adjacent pixels.
## [param rgba] is packed RGBA8 pixel data from [param size].
## [param point] is the expected grid-line position in analysis pixels.
## [param vertical] selects the line orientation.
## [param flank_distance] controls the normal-direction background comparison.
## Returns normalized color ratios and ridge strength, or an empty dictionary.
func _measure_ridge(
	rgba: PackedByteArray, size: Vector2i, point: Vector2,
	vertical: bool, flank_distance: int
) -> Dictionary:
	var center_x: int = roundi(point.x)
	var center_y: int = roundi(point.y)
	if center_x <= flank_distance + 2 or center_y <= flank_distance + 2:
		return {}
	if center_x >= size.x - flank_distance - 3 or center_y >= size.y - flank_distance - 3:
		return {}
	
	var best_gain: float = MIN_RED_RIDGE_GAIN
	var best: Dictionary = {}
	for offset in range(-1, 2):
		var x: int = center_x + offset if vertical else center_x
		var y: int = center_y if vertical else center_y + offset
		var center: int = (y * size.x + x) * 4
		var negative: int = (
			(y * size.x + x - flank_distance) * 4
			if vertical else ((y - flank_distance) * size.x + x) * 4
		)
		var positive: int = (
			(y * size.x + x + flank_distance) * 4
			if vertical else ((y + flank_distance) * size.x + x) * 4
		)
		var line_red: float = float(rgba[center])
		var negative_red: float = float(rgba[negative])
		var positive_red: float = float(rgba[positive])
		var gain: float = line_red - maxf(negative_red, positive_red)
		if line_red < MIN_LINE_RED or gain <= best_gain:
			continue
		if absf(negative_red - positive_red) > MAX_FLANK_RED_DIFFERENCE:
			continue
		best_gain = gain
		best = {
			"green_ratio": float(rgba[center + 1]) / maxf(line_red, 1.0),
			"blue_ratio": float(rgba[center + 2]) / maxf(line_red, 1.0),
			"red_gain": gain,
		}
	return best


## Excludes line segments touching verified or suspected checked-empty cells.
## [param result] contains the measured-grid stripe masks.
## [param vertical] selects segment orientation and index interpretation.
## [param line_index] and [param band_index] locate the segment in the grid.
func _touches_striped_cell(
	result: ScreenshotGridResult, vertical: bool, line_index: int, band_index: int
) -> bool:
	var negative: Vector2i = (
		Vector2i(line_index - 1, band_index) if vertical else Vector2i(band_index, line_index - 1)
	)
	var positive: Vector2i = (
		Vector2i(line_index, band_index) if vertical else Vector2i(band_index, line_index)
	)
	return (
		result.striped_cell_confidence.has(negative)
		or result.striped_cell_confidence.has(positive)
		or result.suspected_striped_cell_confidence.has(negative)
		or result.suspected_striped_cell_confidence.has(positive)
	)


## Returns the median of measured values without depending on their input order.
## [param values] contains one numeric measurement per valid line sample.
func _median(values: PackedFloat32Array) -> float:
	var sorted_values: PackedFloat32Array = values.duplicate()
	sorted_values.sort()
	var middle: int = floori(float(sorted_values.size()) / 2.0)
	if sorted_values.size() % 2 == 0:
		return (sorted_values[middle - 1] + sorted_values[middle]) * 0.5
	return sorted_values[middle]

#endregion


#region Color Grouping

## Groups repeated line appearances using their screenshot-relative channel ratios.
## [param observations] contains independent samples from both line orientations.
## [param group_count] requests two or three distinct color groups.
## Returns group summaries and an indexed view of assigned segments.
func _cluster_observations(observations: Array[Dictionary], group_count: int) -> Dictionary:
	var ordered: Array[Dictionary] = observations.duplicate(true)
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_feature: Vector2 = a["feature"]
		var b_feature: Vector2 = b["feature"]
		return a_feature.x < b_feature.x
	)
	# Initialize color groups using representative observations rather than extremes.
	# This reduces the influence of isolated colors on the initial group centers.
	var centers: Array[Vector2] = []
	for index in range(group_count):
		var progress: float = float(index) / float(group_count - 1)
		var fraction: float = lerpf(
			CLUSTER_SEED_LOWER_QUANTILE,
			CLUSTER_SEED_UPPER_QUANTILE,
			progress
		)
		var position: int = roundi(fraction * float(ordered.size() - 1))
		centers.append(ordered[position]["feature"])
	
	# Recompute weighted color centers without relying on fixed reference palettes.
	for iteration in range(CLUSTER_ITERATIONS):
		var sums: Array[Vector2] = []
		var weights := PackedFloat32Array()
		for group in range(group_count):
			sums.append(Vector2.ZERO)
			weights.append(0.0)
		for observation in observations:
			var feature: Vector2 = observation["feature"]
			var nearest: int = _closest_group(feature, centers)
			var weight: float = float(observation["weight"])
			sums[nearest] += feature * weight
			weights[nearest] += weight
		for group in range(group_count):
			if weights[group] > 0.0:
				centers[group] = sums[group] / weights[group]
	
	# Reject degenerate groups that could be formed by a few decorative pixels.
	var group_sizes := PackedInt32Array()
	for group in range(group_count):
		group_sizes.append(0)
	for observation in observations:
		var feature: Vector2 = observation["feature"]
		var assigned: int = _closest_group(feature, centers)
		observation["group"] = assigned
		group_sizes[assigned] += 1
	for group in range(group_count):
		if group_sizes[group] < MIN_GROUP_SEGMENTS:
			return {}
		for other in range(group):
			if _color_distance(centers[group], centers[other]) < MIN_GROUP_SEPARATION:
				return {}
	
	var groups: Array[Dictionary] = []
	for group in range(group_count):
		groups.append({
			"group": group,
			"center": centers[group],
			"segments": group_sizes[group],
		})
	var indexed: Dictionary = {}
	for observation in observations:
		var key := Vector3i(
			1 if bool(observation["vertical"]) else 0,
			int(observation["line_index"]),
			int(observation["band_index"])
		)
		indexed[key] = observation
	return {"groups": groups, "indexed": indexed}


## Identifies the closest cluster center in normalized color space.
## [param feature] is a green/red and blue/red ratio pair.
## [param centers] contains the current cluster representatives.
func _closest_group(feature: Vector2, centers: Array[Vector2]) -> int:
	var best_index: int = 0
	var best_distance: float = INF
	for index in range(centers.size()):
		var distance: float = _color_distance(feature, centers[index])
		if distance < best_distance:
			best_distance = distance
			best_index = index
	return best_index


## Weights the blue ratio less strongly to prioritize the warm/red color distinction.
## [param a] and [param b] are normalized grid-line color features.
func _color_distance(a: Vector2, b: Vector2) -> float:
	return sqrt(pow(a.x - b.x, 2.0) + 0.25 * pow(a.y - b.y, 2.0))

#endregion


#region Spatial Square Fitting

## Ranks fully visible grid-aligned squares using relative interior/exterior color groups.
## [param result] provides the measured grid indices and valid source geometry.
## [param observations] supplies segmented line-color evidence.
## [param indexed] supports local comparisons across proposed square boundaries.
## [param group_count] determines the available candidate interior groups.
func _find_square_candidates(
	result: ScreenshotGridResult, observations: Array[Dictionary],
	indexed: Dictionary, group_count: int
) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	var columns: int = result.evidence_vertical_lines_px.size()
	var rows: int = result.evidence_horizontal_lines_px.size()
	var maximum: int = mini(columns - 1, rows - 1)
	var processed: int = 0
	var total: int = 0
	for count in range(MIN_SQUARE_SIZE_CELLS, maximum + 1):
		total += (columns - count) * (rows - count)
	
	for count in range(MIN_SQUARE_SIZE_CELLS, maximum + 1):
		for top in range(rows - count):
			for left in range(columns - count):
				var candidate: Dictionary = _evaluate_square(
					observations, indexed, left, top, count, group_count
				)
				if not candidate.is_empty():
					var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(
						result, left, top, count
					)
					if bool(geometry.get("valid", false)) and not bool(geometry.get("provisional", false)):
						candidates.append(candidate)
				processed += 1
				if processed % PROCESS_CANDIDATE_BATCH == 0 or processed == total:
					progress_changed.emit("Fitting adaptive grid-color square", processed, total)
					await get_tree().process_frame
					if _cancel_requested:
						return []
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["score"]) > float(b["score"])
	)
	return candidates


## Scores a square only when interior colors differ from surrounding segments.
## [param observations] contains weighted grid-line group assignments.
## [param indexed] maps each measured segment to its orientation and grid indices.
## [param left], [param top] and [param count] define a candidate square in grid cells.
## [param group_count] controls which recurring appearances can represent its interior.
func _evaluate_square(
	observations: Array[Dictionary], indexed: Dictionary,
	left: int, top: int, count: int, group_count: int
) -> Dictionary:
	var inside_weights := PackedFloat32Array()
	var outside_weights := PackedFloat32Array()
	for group in range(group_count):
		inside_weights.append(0.0)
		outside_weights.append(0.0)
	var inside_vertical: int = 0
	var inside_horizontal: int = 0
	
	for observation in observations:
		var vertical: bool = bool(observation["vertical"])
		var line: int = int(observation["line_index"])
		var band: int = int(observation["band_index"])
		var inside: bool = false
		var boundary: bool = false
		if vertical:
			inside = left < line and line < left + count and top <= band and band < top + count
			boundary = (line == left or line == left + count) and top <= band and band < top + count
		else:
			inside = top < line and line < top + count and left <= band and band < left + count
			boundary = (line == top or line == top + count) and left <= band and band < left + count
		if boundary:
			continue
		var group: int = int(observation["group"])
		var weight: float = float(observation["weight"])
		if inside:
			inside_weights[group] += weight
			if vertical:
				inside_vertical += 1
			else:
				inside_horizontal += 1
		else:
			outside_weights[group] += weight
	
	var inside_total: float = 0.0
	var outside_total: float = 0.0
	for group in range(group_count):
		inside_total += inside_weights[group]
		outside_total += outside_weights[group]
	if inside_total < MIN_REGION_WEIGHT or outside_total < MIN_REGION_WEIGHT:
		return {}
	if inside_vertical < MIN_ORIENTATION_SAMPLES or inside_horizontal < MIN_ORIENTATION_SAMPLES:
		return {}
	
	var best: Dictionary = {}
	for interior_group in range(group_count):
		var purity: float = inside_weights[interior_group] / inside_total
		var exterior_contrast: float = 1.0 - outside_weights[interior_group] / outside_total
		if purity < MIN_INTERIOR_PURITY or exterior_contrast < MIN_EXTERIOR_CONTRAST:
			continue
		
		# Every proposed boundary must be supported by measurable color transitions.
		var supported_sides: int = 0
		var paired_total: int = 0
		var supported_total: int = 0
		for side in range(4):
			var evidence: Dictionary = _measure_boundary_pairs(
				indexed, left, top, count, interior_group, side
			)
			var pairs: int = int(evidence["pairs"])
			var matches: int = int(evidence["matches"])
			paired_total += pairs
			supported_total += matches
			if pairs >= MIN_SIDE_PAIRED_SAMPLES \
					and float(matches) / float(pairs) >= MIN_SIDE_AGREEMENT:
				supported_sides += 1
		if supported_sides != 4:
			continue
		var score: float = clampf(
			0.55 * purity + 0.45 * exterior_contrast \
			+ 0.02 * minf(1.0, inside_total / 35.0), 0.0, 1.0
		)
		if score < MIN_PROPOSAL_SCORE:
			continue
		var candidate: Dictionary = {
			"left": left, "top": top, "cell_count": count,
			"score": score, "interior_group": interior_group,
			"interior_purity": purity, "exterior_contrast": exterior_contrast,
			"paired_support": float(supported_total) / float(maxi(1, paired_total)),
		}
		if best.is_empty() or score > float(best["score"]):
			best = candidate
	return best


## Compares immediately adjacent inside/outside grid bands along one square side.
## [param indexed] contains the classified line observations.
## [param left], [param top] and [param count] define the proposed square.
## [param interior_group] identifies the recurring color appearance inside it.
## [param side] is left/right/top/bottom for values 0/1/2/3.
func _measure_boundary_pairs(
	indexed: Dictionary, left: int, top: int, count: int,
	interior_group: int, side: int
) -> Dictionary:
	var pairs: int = 0
	var matches: int = 0
	for offset in range(count):
		var inside_key: Vector3i = Vector3i.ZERO
		var outside_key: Vector3i = Vector3i.ZERO
		match side:
			0:
				inside_key = Vector3i(0, top + offset, left)
				outside_key = Vector3i(0, top + offset, left - 1)
			1:
				inside_key = Vector3i(0, top + offset, left + count - 1)
				outside_key = Vector3i(0, top + offset, left + count)
			2:
				inside_key = Vector3i(1, left + offset, top)
				outside_key = Vector3i(1, left + offset, top - 1)
			3:
				inside_key = Vector3i(1, left + offset, top + count - 1)
				outside_key = Vector3i(1, left + offset, top + count)
		var inside: Dictionary = indexed.get(inside_key, {})
		var outside: Dictionary = indexed.get(outside_key, {})
		if inside.is_empty() or outside.is_empty():
			continue
		pairs += 1
		if int(inside["group"]) == interior_group and int(outside["group"]) != interior_group:
			matches += 1
	return {"pairs": pairs, "matches": matches}


## Adds an independently scored color square to the existing manual-review choices.
## The [param result] keeps the primary selection and its rejection reason unchanged.
## The [param candidate] contains a grid-aligned square with four-sided color evidence.
## Duplicate geometry contributes another source label rather than a second UI choice.
func _append_review_alternative(result: ScreenshotGridResult, candidate: Dictionary) -> void:
	var left: int = int(candidate["left"])
	var top: int = int(candidate["top"])
	var count: int = int(candidate["cell_count"])
	var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(result, left, top, count)
	if not bool(geometry.get("valid", false)) or bool(geometry.get("provisional", false)):
		return
	
	# Merge independent support with a prior choice without changing its selection.
	for index in range(result.square_fit_review_candidates.size()):
		var existing: Dictionary = result.square_fit_review_candidates[index]
		if int(existing["left"]) != left or int(existing["top"]) != top \
				or int(existing["cell_count"]) != count:
			continue
		var sources: PackedStringArray = existing.get("sources", PackedStringArray())
		if not sources.has("adaptive_color"):
			sources.append("adaptive_color")
		existing["sources"] = sources
		result.square_fit_review_candidates[index] = existing
		return
	
	# New color evidence is reviewable but cannot confirm or replace primary bounds.
	result.square_fit_review_candidates.append({
		"left": left, "top": top, "cell_count": count,
		"raw_score": float(candidate["score"]),
		"sources": PackedStringArray(["adaptive_color"]),
		"selected": false, "provisional": true,
	})
	result.square_fit_review_required = true


## Stores a reviewable square while preserving the original bounds-analysis outcome.
## [param result] retains primary evidence and records the alternative draft.
## [param candidate] is a fully visible, independently scored grid-aligned square.
func _store_review_candidate(result: ScreenshotGridResult, candidate: Dictionary) -> void:
	var left: int = int(candidate["left"])
	var top: int = int(candidate["top"])
	var count: int = int(candidate["cell_count"])
	var geometry: Dictionary = ScreenshotGridBoundsGeometry.validate(result, left, top, count)
	if not bool(geometry.get("valid", false)):
		return
	result.has_playable_candidate = true
	result.candidate_playable_bounds_px = geometry["bounds"]
	result.candidate_playable_grid_size = Vector2i(count, count)
	result.candidate_score = float(candidate["score"])
	result.candidate_captured_warm_ratio = 0.0
	result.square_fit_review_candidates.clear()
	result.square_fit_review_candidates.append({
		"left": left, "top": top, "cell_count": count,
		"raw_score": float(candidate["score"]),
		"sources": PackedStringArray(["adaptive_color"]),
		"selected": true, "provisional": true,
	})
	result.square_fit_review_required = true
	result.square_fit_review_reason = "Adaptive color evidence requires confirmation of playable bounds."
	result.bounds_rejection_reason = result.square_fit_review_reason
	result.square_fit_confirmation_note = result.square_fit_review_reason

#endregion
