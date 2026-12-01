class_name ScreenshotDimRedGridDetector
extends Node


signal progress_changed(stage: String, completed: int, total: int)


# Independent, intentionally permissive measurements for dim reddish grid lines.
# They are not production classifications and must not modify segment_evidence.
# Validated tentative observations can still influence downstream transition scores.
const SEGMENT_SAMPLE_COUNT: int = 9
const MIN_SAMPLE_RED_GAIN: float = 1.5
const MAX_DIM_RED_GAIN: float = 22.0
const MIN_SAMPLE_CHROMA_GAIN: float = 1.0
const MAX_SAMPLE_GREEN_GAIN_RATIO: float = 0.55
const GREEN_GAIN_TOLERANCE: float = 0.8
const MAX_FLANK_RED_DIFFERENCE: float = 18.0
const MIN_SAMPLE_HITS: int = 5
const MIN_COHERENT_RUN: int = 3
const MIN_RUN_CANDIDATES: int = 2

# Amber/red conflicts need stronger evidence than previously unknown segments.
const MIN_WARM_CONFLICT_SAMPLE_HITS: int = 6
const MIN_WARM_CONFLICT_MEAN_RED_GAIN: float = 2.5
const MIN_WARM_CONFLICT_MEAN_CHROMA_GAIN: float = 1.75

# Require reddish pixels to dominate the amber ridge at the SAME sample locations.
# These are conservative experimental scoring parameters, not new class labels.
const MIN_COMPETING_RED_HITS: int = 4
const MAX_COMPETING_AMBER_HITS: int = 2
const MIN_RED_OVER_AMBER_SCORE: float = 1.35
const MIN_RED_DOMINANT_STRENGTH: float = 0.20
const RED_DOMINANCE_RATIO: float = 1.15
const COLOR_DOMINANCE_MARGIN: float = 0.03
const RED_STRENGTH_GAIN_SCALE: float = 10.0
const WARM_STRENGTH_GREEN_SCALE: float = 20.0
const MAX_RED_RELATIVE_GREEN_RATIO: float = 0.45
const MIN_WARM_RELATIVE_GREEN_RATIO: float = 0.50
const WARM_ORIGINAL_RIDGE_SUPPORT: float = 0.80
# A conflict must also have an independent, clean RED observation nearby.
# Long stretches of warm conflicts never validate themselves.
const MIN_RED_ANCHOR_CONFIDENCE: float = 0.52
const MIN_INDEPENDENT_RED_SUPPORT: float = 0.48
const MAX_SAME_LINE_RED_DISTANCE: int = 2

const NEIGHBOR_SPACING_RATIO: float = 0.18
const PROCESS_BATCH_SIZE: int = 80


var _cancel_requested: bool = false


#region Dim-Red Evidence Analysis

## Collects tentative dim-red evidence independently from the playable-area boundary.
func analyze(sample: Image, result: ScreenshotGridResult) -> bool:
	_cancel_requested = false
	if result == null:
		return true
	
	result.tentative_dim_red_evidence.clear()
	result.dim_red_raw_candidate_count = 0
	result.tentative_warm_red_conflicts.clear()
	result.tentative_warm_red_ambiguous.clear()
	result.dim_red_raw_warm_conflict_count = 0
	result.dim_red_warm_color_supported_count = 0
	
	if sample == null or sample.is_empty() or not result.has_grid_geometry:
		return true
	if result.source_size.x <= 0 or result.source_size.y <= 0:
		return true
	if result.segment_evidence.is_empty():
		return true
	
	var rgba: PackedByteArray = sample.get_data()
	var image_size: Vector2i = sample.get_size()
	var image_scale := Vector2(
		float(image_size.x) / float(result.source_size.x),
		float(image_size.y) / float(result.source_size.y)
	)
	var neighbor_distance: int = maxi(
		3,
		roundi(minf(
			result.grid_spacing_px.x * image_scale.x,
			result.grid_spacing_px.y * image_scale.y
		) * NEIGHBOR_SPACING_RATIO)
	)
	var candidates: Dictionary = {}
	var warm_conflict_candidates: Dictionary = {}
	var red_bands: Dictionary = {}
	var clean_red_index: Dictionary = {}
	var total: int = result.segment_evidence.size()
	
	# Preserve production classifications. Retain the existing unknown-segment
	# recovery unchanged, and evaluate amber conflicts in a separate channel.
	for evidence_index in range(total):
		var evidence: Dictionary = result.segment_evidence[evidence_index]
		var line_key: String = _line_key(evidence)
		var band: int = int(evidence["band_index"])
		if _touches_striped_cell(result, evidence):
			# Avoid accepting reds from in-game checked-cell markers as grid evidence.
			pass
		elif int(evidence["state"]) < 0 and int(evidence.get("masked_red_samples", 0)) == 0:
			if not red_bands.has(line_key):
				red_bands[line_key] = {}
			red_bands[line_key][band] = true
			
			# Only verified, non-striped red observations can independently anchor conflicts.
			var red_confidence: float = float(evidence["confidence"])
			if red_confidence >= MIN_RED_ANCHOR_CONFIDENCE:
				clean_red_index[_segment_key(evidence)] = red_confidence
		
		elif int(evidence["state"]) == 0 and int(evidence.get("masked_red_samples", 0)) == 0:
			var observation: Dictionary = _measure_segment(
				rgba, image_size, evidence, image_scale, neighbor_distance
			)
			if int(observation["hit_count"]) >= MIN_SAMPLE_HITS:
				if not candidates.has(line_key):
					candidates[line_key] = {}
				observation["source_segment"] = evidence["source_segment"]
				observation["vertical"] = evidence["vertical"]
				observation["line_index"] = evidence["line_index"]
				observation["band_index"] = band
				candidates[line_key][band] = observation
		elif int(evidence["state"]) > 0 and int(evidence.get("masked_red_samples", 0)) == 0:
			# Keep the original permissive probe as a raw count for A/B comparisons.
			var conflict: Dictionary = _measure_segment(
				rgba, image_size, evidence, image_scale, neighbor_distance
			)
			if (
				int(conflict["hit_count"]) >= MIN_WARM_CONFLICT_SAMPLE_HITS
				and float(conflict["mean_red_gain"]) >= MIN_WARM_CONFLICT_MEAN_RED_GAIN
				and float(conflict["mean_chroma_gain"]) >= MIN_WARM_CONFLICT_MEAN_CHROMA_GAIN
			):
				result.dim_red_raw_warm_conflict_count += 1
				conflict["source_segment"] = evidence["source_segment"]
				conflict["vertical"] = evidence["vertical"]
				conflict["line_index"] = evidence["line_index"]
				conflict["band_index"] = band
				conflict["original_state"] = 1
				conflict["original_confidence"] = float(evidence["confidence"])
				conflict["original_color_quality"] = float(evidence.get("color_quality", 1.0))
				
				# Unlike the old red-maximizing probe, this measures both colors
				# at every grid sample and checks which ridge actually dominates.
				var comparison: Dictionary = _compare_warm_and_red_ridges(
					rgba, image_size, evidence, image_scale, neighbor_distance
				)
				conflict.merge(comparison, true)
				if _has_dominant_red_evidence(comparison):
					result.dim_red_warm_color_supported_count += 1
					if not warm_conflict_candidates.has(line_key):
						warm_conflict_candidates[line_key] = {}
					warm_conflict_candidates[line_key][band] = conflict
				else:
					# The old raw probe disagrees with stronger color evidence.
					# Retain the observation for inspection, never reclassify it.
					conflict["uncertainty_reason"] = "red_does_not_dominate_amber"
					result.tentative_warm_red_ambiguous.append(conflict)
		
		if (evidence_index + 1) % PROCESS_BATCH_SIZE == 0 or evidence_index == total - 1:
			progress_changed.emit("Checking faint exterior grid lines", evidence_index + 1, total)
			await get_tree().process_frame
			if _cancel_requested:
				return false
	
	for line_key in candidates:
		result.dim_red_raw_candidate_count += (candidates[line_key] as Dictionary).size()
	
	# Do not infer the playable region. Require continuous same-line support instead.
	for line_key in candidates:
		var tentative: Dictionary = candidates[line_key]
		var occupied: Dictionary = {}
		for band in tentative:
			occupied[band] = true
		if red_bands.has(line_key):
			for band in red_bands[line_key]:
				occupied[band] = true
		var ordered_bands: Array = occupied.keys()
		ordered_bands.sort()
		var run: Array[int] = []
		for band_value in ordered_bands:
			var band: int = int(band_value)
			if not run.is_empty() and band != run[run.size() - 1] + 1:
				_accept_run(run, tentative, result)
				run.clear()
			run.append(band)
		_accept_run(run, tentative, result)
	
	# Count color conflicts independently; none can affect the established unknown results.
	for line_key in warm_conflict_candidates:
		result.dim_red_raw_warm_conflict_count += (
			warm_conflict_candidates[line_key] as Dictionary
		).size()
	
	# Color-supported conflicts must be backed by EXISTING clean red segments,
	# not simply by a long series of other amber conflicts.
	for line_key in warm_conflict_candidates:
		var conflicts: Dictionary = warm_conflict_candidates[line_key]
		for band_key in conflicts:
			var band: int = int(band_key)
			var conflict: Dictionary = (conflicts[band] as Dictionary).duplicate()
			var support: Dictionary = _independent_red_support(clean_red_index, conflict)
			conflict["independent_red_support"] = float(support["strength"])
			conflict["independent_red_source"] = String(support["source"])
			
			# A second observation on the same line is needed for continuity,
			# but it is NOT allowed to substitute for independent red support.
			var neighbor_conflict: bool = conflicts.has(band - 1) or conflicts.has(band + 1)
			var vertical: bool = bool(conflict["vertical"])
			var line_index: int = int(conflict["line_index"])
			var adjacent_clean_red: bool = (
				_red_confidence_at(clean_red_index, vertical, line_index, band - 1) > 0.0
				or _red_confidence_at(clean_red_index, vertical, line_index, band + 1) > 0.0
			)
			if float(support["strength"]) < MIN_INDEPENDENT_RED_SUPPORT:
				conflict["uncertainty_reason"] = "no_independent_red_anchor"
				result.tentative_warm_red_ambiguous.append(conflict)
				continue
			if not neighbor_conflict and not adjacent_clean_red:
				conflict["uncertainty_reason"] = "isolated_color_conflict"
				result.tentative_warm_red_ambiguous.append(conflict)
				continue
			
			# Keep the underlying amber state and confidence untouched.
			conflict["score"] = clampf(
				0.5 * float(conflict["mean_competing_red_strength"])
				+ 0.5 * float(support["strength"]), 0.0, 1.0
			)
			conflict["coherent_run"] = 2 if neighbor_conflict else 1
			result.tentative_warm_red_conflicts.append(conflict)
	
	return true


## Requests cancellation before the next progress checkpoint.
func request_cancel() -> void:
	_cancel_requested = true


## Stores tentative red segments only when neighboring evidence is coherent.
func _accept_run(run: Array[int], tentative: Dictionary, result: ScreenshotGridResult) -> void:
	if run.size() < MIN_COHERENT_RUN:
		return
	var candidate_count: int = 0
	for band in run:
		if tentative.has(band):
			candidate_count += 1
	if candidate_count < MIN_RUN_CANDIDATES:
		return
	
	for band in run:
		if not tentative.has(band):
			continue
		var evidence: Dictionary = tentative[band].duplicate()
		evidence["coherent_run"] = run.size()
		# This score is a visualization cue, not an estimated probability.
		evidence["score"] = clampf(
			float(evidence["hit_count"]) / float(SEGMENT_SAMPLE_COUNT), 0.0, 1.0
		)
		result.tentative_dim_red_evidence.append(evidence)


## Reports whether directly measured red ridges outweigh corresponding amber ridges.
func _has_dominant_red_evidence(comparison: Dictionary) -> bool:
	if int(comparison["red_dominant_hits"]) < MIN_COMPETING_RED_HITS:
		return false
	if int(comparison["amber_dominant_hits"]) > MAX_COMPETING_AMBER_HITS:
		return false
	return float(comparison["mean_competing_red_strength"]) >= (
		MIN_RED_OVER_AMBER_SCORE
		* maxf(0.05, float(comparison["mean_competing_warm_strength"]))
	)


## Indexes independent, already-classified red segments by orientation and grid cell.
func _segment_key(evidence: Dictionary) -> String:
	return "%s:%d:%d" % [
		"v" if bool(evidence["vertical"]) else "h",
		int(evidence["line_index"]),
		int(evidence["band_index"]),
	]


## Returns the confidence of a clean classified red segment at an exact grid location.
func _red_confidence_at(index: Dictionary, vertical: bool, line: int, band: int) -> float:
	if line < 0 or band < 0:
		return 0.0
	return float(index.get("%s:%d:%d" % ["v" if vertical else "h", line, band], 0.0))


## Finds verified red support on the same line, a parallel line, or at crossings.
## Conflicts and tentative unknown-red segments do NOT anchor one another.
func _independent_red_support(index: Dictionary, evidence: Dictionary) -> Dictionary:
	var vertical: bool = bool(evidence["vertical"])
	var line: int = int(evidence["line_index"])
	var band: int = int(evidence["band_index"])
	var strongest: float = 0.0
	var strongest_source: String = "none"
	
	# A nearby strong red piece on the same grid line is the best anchor.
	for delta in range(-MAX_SAME_LINE_RED_DISTANCE, MAX_SAME_LINE_RED_DISTANCE + 1):
		if delta == 0:
			continue
		var distance_weight: float = 1.0 if absi(delta) == 1 else 0.72
		var score: float = _red_confidence_at(index, vertical, line, band + delta) * distance_weight
		if score > strongest:
			strongest = score
			strongest_source = "same_line"
	
	# Clean red on an adjacent, parallel line adds weaker spatial support.
	for line_offset in [-1, 1]:
		for band_offset in [-1, 0, 1]:
			var score: float = (
				_red_confidence_at(index, vertical, line + line_offset, band + band_offset)
				* (0.66 if band_offset == 0 else 0.50)
			)
			if score > strongest:
				strongest = score
				strongest_source = "parallel"
	
	# A perpendicular red line meeting either end of this segment is independent
	# evidence of a coherent reddish grid; the indices mirror both orientations.
	for crossing_line in [band, band + 1]:
		for crossing_band in [line - 1, line]:
			var score: float = (
				_red_confidence_at(index, not vertical, crossing_line, crossing_band) * 0.82
			)
			if score > strongest:
				strongest = score
				strongest_source = "perpendicular"
	
	return {"strength": strongest, "source": strongest_source}

#endregion


#region Pixel Measurements

## Measures a low-contrast red ridge at known grid positions, without a square prior.
func _measure_segment(
	rgba: PackedByteArray, image_size: Vector2i, evidence: Dictionary,
	image_scale: Vector2, neighbor_distance: int
) -> Dictionary:
	var source_segment: Vector4 = evidence["source_segment"]
	var start_point := Vector2(source_segment.x * image_scale.x, source_segment.y * image_scale.y)
	var end_point := Vector2(source_segment.z * image_scale.x, source_segment.w * image_scale.y)
	var vertical: bool = bool(evidence["vertical"])
	var hit_count: int = 0
	var red_gain_total: float = 0.0
	var chroma_gain_total: float = 0.0
	
	for sample_index in range(SEGMENT_SAMPLE_COUNT):
		var fraction: float = float(sample_index + 1) / float(SEGMENT_SAMPLE_COUNT + 1)
		var point: Vector2 = start_point.lerp(end_point, fraction)
		var best_gain: float = 0.0
		var best_chroma: float = 0.0
		for offset in range(-2, 3):
			var x: int = roundi(point.x) + (offset if vertical else 0)
			var y: int = roundi(point.y) + (0 if vertical else offset)
			if x - neighbor_distance < 0 or x + neighbor_distance >= image_size.x:
				continue
			if y - neighbor_distance < 0 or y + neighbor_distance >= image_size.y:
				continue
			var center_index: int = (y * image_size.x + x) * 4
			var negative_index: int = center_index - (4 if vertical else image_size.x * 4) * neighbor_distance
			var positive_index: int = center_index + (4 if vertical else image_size.x * 4) * neighbor_distance
			var negative_red: float = float(rgba[negative_index])
			var positive_red: float = float(rgba[positive_index])
			if absf(negative_red - positive_red) > MAX_FLANK_RED_DIFFERENCE:
				continue
			var line_red: float = float(rgba[center_index])
			var line_green: float = float(rgba[center_index + 1])
			var background_red: float = maxf(negative_red, positive_red)
			var background_green: float = 0.5 * (
				float(rgba[negative_index + 1]) + float(rgba[positive_index + 1])
			)
			var red_gain: float = line_red - background_red
			var green_gain: float = line_green - background_green
			var average_flank_chroma: float = 0.5 * (
				negative_red - float(rgba[negative_index + 1])
				+ positive_red - float(rgba[positive_index + 1])
			)
			var chroma_gain: float = (line_red - line_green) - average_flank_chroma
			if red_gain < MIN_SAMPLE_RED_GAIN or red_gain > MAX_DIM_RED_GAIN:
				continue
			if chroma_gain < MIN_SAMPLE_CHROMA_GAIN:
				continue
			if green_gain > red_gain * MAX_SAMPLE_GREEN_GAIN_RATIO + GREEN_GAIN_TOLERANCE:
				continue
			if red_gain + chroma_gain > best_gain + best_chroma:
				best_gain = red_gain
				best_chroma = chroma_gain
		if best_gain > 0.0:
			hit_count += 1
			red_gain_total += best_gain
			chroma_gain_total += best_chroma
	
	return {
		"hit_count": hit_count,
		"mean_red_gain": red_gain_total / float(maxi(1, hit_count)),
		"mean_chroma_gain": chroma_gain_total / float(maxi(1, hit_count)),
	}


## Compares red and amber gains at the SAME brightness-selected grid-line pixels.
## The red-maximizing probe remains unchanged for originally unknown segments.
func _compare_warm_and_red_ridges(
	rgba: PackedByteArray, image_size: Vector2i, evidence: Dictionary,
	image_scale: Vector2, neighbor_distance: int
) -> Dictionary:
	var source_segment: Vector4 = evidence["source_segment"]
	var start_point := Vector2(source_segment.x * image_scale.x, source_segment.y * image_scale.y)
	var end_point := Vector2(source_segment.z * image_scale.x, source_segment.w * image_scale.y)
	var vertical: bool = bool(evidence["vertical"])
	var red_dominant_hits: int = 0
	var amber_dominant_hits: int = 0
	var red_strength_sum: float = 0.0
	var warm_strength_sum: float = 0.0
	
	# The production classifier measured this at its chosen brightness ridge.
	# Use it as a conservative counterweight to reddish pixels on amber edges.
	var original_warm_floor: float = WARM_ORIGINAL_RIDGE_SUPPORT * clampf(
		float(evidence.get("warm_green_gain", 0.0)) / WARM_STRENGTH_GREEN_SCALE,
		0.0, 1.0
	)
	
	for sample_index in range(SEGMENT_SAMPLE_COUNT):
		var fraction: float = float(sample_index + 1) / float(SEGMENT_SAMPLE_COUNT + 1)
		var point: Vector2 = start_point.lerp(end_point, fraction)
		var best_luminance_gain: float = 2.0
		var best_red_index: int = -1
		var best_negative_index: int = -1
		var best_positive_index: int = -1
		
		# Use the same narrow ±1-pixel, brightness-first ridge search as the
		# established classifier. Do NOT independently choose the reddest pixel.
		for offset in range(-1, 2):
			var x: int = roundi(point.x) + (offset if vertical else 0)
			var y: int = roundi(point.y) + (0 if vertical else offset)
			if x - neighbor_distance < 0 or x + neighbor_distance >= image_size.x:
				continue
			if y - neighbor_distance < 0 or y + neighbor_distance >= image_size.y:
				continue
			var center_index: int = (y * image_size.x + x) * 4
			var flank_stride: int = (4 if vertical else image_size.x * 4) * neighbor_distance
			var negative_index: int = center_index - flank_stride
			var positive_index: int = center_index + flank_stride
			var center_luminance: float = (
				float(rgba[center_index]) * 0.6
				+ float(rgba[center_index + 1]) * 0.3
				+ float(rgba[center_index + 2]) * 0.1
			)
			var negative_luminance: float = (
				float(rgba[negative_index]) * 0.6
				+ float(rgba[negative_index + 1]) * 0.3
				+ float(rgba[negative_index + 2]) * 0.1
			)
			var positive_luminance: float = (
				float(rgba[positive_index]) * 0.6
				+ float(rgba[positive_index + 1]) * 0.3
				+ float(rgba[positive_index + 2]) * 0.1
			)
			var luminance_gain: float = center_luminance - maxf(
				negative_luminance, positive_luminance
			)
			if luminance_gain > best_luminance_gain:
				best_luminance_gain = luminance_gain
				best_red_index = center_index
				best_negative_index = negative_index
				best_positive_index = positive_index
		
		var red_strength: float = 0.0
		var warm_strength: float = original_warm_floor
		if best_red_index >= 0:
			var negative_red: float = float(rgba[best_negative_index])
			var positive_red: float = float(rgba[best_positive_index])
			var negative_green: float = float(rgba[best_negative_index + 1])
			var positive_green: float = float(rgba[best_positive_index + 1])
			if absf(negative_red - positive_red) <= MAX_FLANK_RED_DIFFERENCE:
				var red_gain: float = (
					float(rgba[best_red_index]) - maxf(negative_red, positive_red)
				)
				var green_gain: float = (
					float(rgba[best_red_index + 1]) - maxf(negative_green, positive_green)
				)
				var chroma_gain: float = (
					float(rgba[best_red_index]) - float(rgba[best_red_index + 1])
					- maxf(negative_red - negative_green, positive_red - positive_green)
				)
				var relative_green: float = green_gain / maxf(red_gain, 1.0)
				if red_gain >= 3.0 and chroma_gain >= MIN_SAMPLE_CHROMA_GAIN:
					if relative_green <= MAX_RED_RELATIVE_GREEN_RATIO:
						red_strength = (
							clampf(red_gain / RED_STRENGTH_GAIN_SCALE, 0.0, 1.0)
							* clampf(
								(MAX_RED_RELATIVE_GREEN_RATIO - relative_green) / 0.30,
								0.0, 1.0
							)
						)
				if red_gain >= 3.0 and green_gain >= 3.0:
					if relative_green >= MIN_WARM_RELATIVE_GREEN_RATIO:
						warm_strength = maxf(warm_strength, (
							clampf(green_gain / WARM_STRENGTH_GREEN_SCALE, 0.0, 1.0)
							* clampf((relative_green - 0.40) / 0.30, 0.0, 1.0)
						))
		
		red_strength_sum += red_strength
		warm_strength_sum += warm_strength
		if (
			red_strength >= MIN_RED_DOMINANT_STRENGTH
			and red_strength >= warm_strength * RED_DOMINANCE_RATIO + COLOR_DOMINANCE_MARGIN
		):
			red_dominant_hits += 1
		elif warm_strength >= 0.40:
			amber_dominant_hits += 1
	
	return {
		"red_dominant_hits": red_dominant_hits,
		"amber_dominant_hits": amber_dominant_hits,
		"mean_competing_red_strength": red_strength_sum / float(SEGMENT_SAMPLE_COUNT),
		"mean_competing_warm_strength": warm_strength_sum / float(SEGMENT_SAMPLE_COUNT),
	}


## Returns whether a segment touches a verified or suspected striped marking.
func _touches_striped_cell(result: ScreenshotGridResult, evidence: Dictionary) -> bool:
	var line_index: int = int(evidence["line_index"])
	var band_index: int = int(evidence["band_index"])
	var neighboring_cells: Array[Vector2i] = []
	if bool(evidence["vertical"]):
		neighboring_cells.append(Vector2i(line_index - 1, band_index))
		neighboring_cells.append(Vector2i(line_index, band_index))
	else:
		neighboring_cells.append(Vector2i(band_index, line_index - 1))
		neighboring_cells.append(Vector2i(band_index, line_index))
	for cell in neighboring_cells:
		if result.striped_cell_confidence.has(cell) or result.suspected_striped_cell_confidence.has(cell):
			return true
	return false


## Groups adjacent segments only along the same fitted grid line and orientation.
func _line_key(evidence: Dictionary) -> String:
	return "%s:%d" % ["v" if bool(evidence["vertical"]) else "h", int(evidence["line_index"])]

#endregion
