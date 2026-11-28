class_name ScreenshotDimRedGridDetector
extends Node


signal progress_changed(stage: String, completed: int, total: int)


# Independent, intentionally permissive measurements for dim reddish grid lines.
# They are not production classifications and must not modify segment_evidence.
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
const MIN_WARM_CONFLICT_RUN: int = 3
const MIN_WARM_CONFLICT_CANDIDATES: int = 2
const MIN_UNANCHORED_WARM_CANDIDATES: int = 4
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
	result.dim_red_raw_warm_conflict_count = 0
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
			# A previously warm segment can still contain a weak reddish ridge.
			# Never overwrite its original classification or its confidence.
			var conflict: Dictionary = _measure_segment(
				rgba, image_size, evidence, image_scale, neighbor_distance
			)
			if (
				int(conflict["hit_count"]) >= MIN_WARM_CONFLICT_SAMPLE_HITS
				and float(conflict["mean_red_gain"]) >= MIN_WARM_CONFLICT_MEAN_RED_GAIN
				and float(conflict["mean_chroma_gain"]) >= MIN_WARM_CONFLICT_MEAN_CHROMA_GAIN
			):
				if not warm_conflict_candidates.has(line_key):
					warm_conflict_candidates[line_key] = {}
				conflict["source_segment"] = evidence["source_segment"]
				conflict["vertical"] = evidence["vertical"]
				conflict["line_index"] = evidence["line_index"]
				conflict["band_index"] = band
				conflict["original_state"] = 1
				conflict["original_confidence"] = float(evidence["confidence"])
				conflict["original_color_quality"] = float(evidence.get("color_quality", 1.0))
				warm_conflict_candidates[line_key][band] = conflict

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

	# Use only already-classified clean red segments and the established coherent
	# unknown candidates as optional anchors for amber conflicts on the same line.
	var coherent_unknown_bands: Dictionary = {}
	for evidence in result.tentative_dim_red_evidence:
		var line_key: String = _line_key(evidence)
		if not coherent_unknown_bands.has(line_key):
			coherent_unknown_bands[line_key] = {}
		coherent_unknown_bands[line_key][int(evidence["band_index"])] = true

	for line_key in warm_conflict_candidates:
		var conflicts: Dictionary = warm_conflict_candidates[line_key]
		var anchors: Dictionary = {}
		if red_bands.has(line_key):
			for band in red_bands[line_key]:
				anchors[band] = true
		if coherent_unknown_bands.has(line_key):
			for band in coherent_unknown_bands[line_key]:
				anchors[band] = true

		var occupied: Dictionary = anchors.duplicate()
		for band in conflicts:
			occupied[band] = true
		var ordered_bands: Array = occupied.keys()
		ordered_bands.sort()
		var run: Array[int] = []
		for band_value in ordered_bands:
			var band: int = int(band_value)
			if not run.is_empty() and band != run[run.size() - 1] + 1:
				_accept_warm_conflict_run(run, conflicts, anchors, result)
				run.clear()
			run.append(band)
		_accept_warm_conflict_run(run, conflicts, anchors, result)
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


## Retains strong amber/red conflicts only when they form coherent grid-line runs.
func _accept_warm_conflict_run(
	run: Array[int], conflicts: Dictionary, anchors: Dictionary,
	result: ScreenshotGridResult
) -> void:
	if run.size() < MIN_WARM_CONFLICT_RUN:
		return
	var conflict_count: int = 0
	var longest_conflict_run: int = 0
	var current_conflict_run: int = 0
	var has_anchor: bool = false
	for band in run:
		if conflicts.has(band):
			conflict_count += 1
			current_conflict_run += 1
			longest_conflict_run = maxi(longest_conflict_run, current_conflict_run)
		else:
			current_conflict_run = 0
			if anchors.has(band):
				has_anchor = true

	# Two adjacent conflicts next to existing red evidence may be informative.
	# Otherwise require a longer uninterrupted run of independent color conflicts.
	if has_anchor:
		if conflict_count < MIN_WARM_CONFLICT_CANDIDATES or longest_conflict_run < 2:
			return
	elif longest_conflict_run < MIN_UNANCHORED_WARM_CANDIDATES:
		return

	for band in run:
		if not conflicts.has(band):
			continue
		var evidence: Dictionary = conflicts[band].duplicate()
		evidence["coherent_run"] = run.size()
		evidence["anchored_to_red"] = has_anchor
		# This is an independent suspicion, never a correction of the amber state.
		evidence["score"] = clampf(
			float(evidence["hit_count"]) / float(SEGMENT_SAMPLE_COUNT), 0.0, 1.0
		)
		result.tentative_warm_red_conflicts.append(evidence)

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
