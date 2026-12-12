class_name ScreenshotPlayableBoundsDetector
extends Node


signal progress_changed(stage: String, completed: int, total: int)


# Scan granularity and segment-level bright-ridge/color voting thresholds.
# These determine measured line evidence, not final playable-boundary acceptance.
const PROCESS_ROW_BATCH: int = 2
const SEGMENT_SAMPLE_COUNT: int = 9
const MIN_SEGMENT_VOTES: int = 4
const MIN_DOMINANT_VOTE_SHARE: float = 0.70
const MIN_SEGMENT_CONFIDENCE: float = 0.55
const MIN_LINE_BRIGHTNESS_GAIN: float = 3.5
const MIN_LINE_RED: float = 40.0
const MIN_RED_COLOR_DELTA: float = 3.0
const MAX_FLANK_LUMINANCE_DIFFERENCE: float = 38.0
const WARM_GREEN_RED_RATIO: float = 0.74
const RED_GREEN_RED_RATIO: float = 0.62
const LINE_NEIGHBOR_SPACING_RATIO: float = 0.18

# Weak warm evidence remains classified but contributes less to boundary scoring.
const MIN_WARM_COLOR_QUALITY: float = 0.70
const WARM_GREEN_GAIN_LOW: float = 4.0
const WARM_GREEN_GAIN_HIGH: float = 25.0

# Secondary verification for faint red grid lines missed by the bright-ridge detector.
const FAINT_RED_MIN_RED: float = 32.0
const FAINT_RED_MAX_GREEN_RED_RATIO: float = 0.72
const FAINT_RED_MIN_RED_GAIN: float = 2.0
const FAINT_RED_MIN_CHROMA_GAIN: float = 1.8
const FAINT_RED_MAX_FLANK_RED_DIFFERENCE: float = 24.0
const MIN_RECOVERED_RED_VOTES: int = 6
const MIN_RECOVERED_RED_ONLY_VOTES: int = 7
const MAX_RECOVERED_RED_WARM_VOTES: int = 1
const MIN_RECOVERED_RED_CONFIDENCE: float = 0.55
const MAX_RECOVERED_RED_CONFIDENCE: float = 0.72

# Diagonal stripe probes mask the game's checked-empty cell markings so they
# do not masquerade as boundary red-line evidence.
const STRIPE_PROBE_NORMAL_OFFSETS = [0.12, 0.24]
const STRIPE_PROBE_TANGENT_OFFSETS = [-0.13, -0.065, 0.0, 0.065, 0.13]
const STRIPE_MIN_RED_PROBES: int = 2
const STRIPE_MIN_DARK_PROBES: int = 2
const STRIPE_MIN_CLASSIFIED_PROBES: int = 7
const STRIPE_SUSPECTED_MIN_RED_PROBES: int = 3
const STRIPE_SUSPECTED_MIN_DARK_PROBES: int = 3
const STRIPE_SUSPECTED_MIN_CLASSIFIED_PROBES: int = 8


var _cancel_requested: bool = false


#region Grid-Line Evidence Analysis

## Measures grid-line colors while excluding evidence contaminated by striped cells.
func analyze(sample: Image, result: ScreenshotGridResult) -> bool:
	_cancel_requested = false
	if sample == null or sample.is_empty() or result == null or not result.has_grid_geometry:
		return true
	
	# Discard the previous screenshot's segment evidence and unresolved boundary state.
	result.warm_grid_segments_px.clear()
	result.red_grid_segments_px.clear()
	result.segment_evidence.clear()
	result.evidence_vertical_lines_px.clear()
	result.evidence_horizontal_lines_px.clear()
	result.has_playable_bounds = false
	result.playable_bounds_px = Rect2()
	result.playable_grid_size = Vector2i.ZERO
	result.bounds_confidence = 0.0
	
	# Locate the fitted grid lines within the bounded analysis image.
	var sample_size: Vector2i = sample.get_size()
	var scale_x: float = float(sample_size.x) / float(result.source_size.x)
	var scale_y: float = float(sample_size.y) / float(result.source_size.y)
	var x_lines: PackedFloat32Array = _visible_lines(result.vertical_lines_px, scale_x, sample_size.x)
	var y_lines: PackedFloat32Array = _visible_lines(result.horizontal_lines_px, scale_y, sample_size.y)
	if x_lines.size() < 2 or y_lines.size() < 2:
		_set_evidence_status(result, 0)
		return true
	
	var source_scale_x: float = float(result.source_size.x) / float(sample_size.x)
	var source_scale_y: float = float(result.source_size.y) / float(sample_size.y)
	for x in x_lines:
		result.evidence_vertical_lines_px.append(x * source_scale_x)
	for y in y_lines:
		result.evidence_horizontal_lines_px.append(y * source_scale_y)
	
	var line_data: PackedByteArray = sample.get_data()
	var total_rows: int = y_lines.size() - 1
	var unknown_segments: int = 0
	result.masked_red_segment_count = 0
	result.masked_red_sample_count = 0
	
	# Examine both orientations between consecutive fitted grid intersections.
	for row_index in range(total_rows):
		var top: float = y_lines[row_index]
		var bottom: float = y_lines[row_index + 1]
		
		# Measure vertical segments and retain their grid indices for future square fitting.
		for column_index in range(x_lines.size()):
			var x: float = x_lines[column_index]
			var start_point := Vector2(x, top)
			var end_point := Vector2(x, bottom)
			var stripe_sides: Array[Dictionary] = _get_adjacent_stripe_evidence(
				result, true, column_index, row_index
			)
			var measurement: Dictionary = _classify_segment(
				line_data, sample_size, start_point, end_point, true,
				float(result.grid_spacing_px.x) * scale_x, stripe_sides
			)
			
			# Count only red samples that overlap locally recognizable stripe colors.
			var masked_samples: int = int(measurement["masked_samples"])
			if masked_samples > 0:
				result.masked_red_segment_count += 1
				result.masked_red_sample_count += masked_samples
			if int(measurement["state"]) == 0:
				unknown_segments += 1
			
			_store_segment(
				result, start_point, end_point, measurement, true,
				column_index, row_index, source_scale_x, source_scale_y
			)
		
		# Include each horizontal line exactly once, including the bottommost line.
		for horizontal_line_index in range(2 if row_index == total_rows - 1 else 1):
			var y_line_index: int = row_index + 1 if horizontal_line_index == 1 else row_index
			var y: float = y_lines[y_line_index]
			for column_index in range(x_lines.size() - 1):
				var start_point := Vector2(x_lines[column_index], y)
				var end_point := Vector2(x_lines[column_index + 1], y)
				var stripe_sides: Array[Dictionary] = _get_adjacent_stripe_evidence(
					result, false, y_line_index, column_index
				)
				var measurement: Dictionary = _classify_segment(
					line_data, sample_size, start_point, end_point, false,
					float(result.grid_spacing_px.y) * scale_y, stripe_sides
				)
				
				# Preserve uncontaminated color votes even beside a striped cell.
				var masked_samples: int = int(measurement["masked_samples"])
				if masked_samples > 0:
					result.masked_red_segment_count += 1
					result.masked_red_sample_count += masked_samples
				if int(measurement["state"]) == 0:
					unknown_segments += 1
				
				_store_segment(
					result, start_point, end_point, measurement, false,
					y_line_index, column_index, source_scale_x, source_scale_y
				)
		
		# Yield between rows so the screenshot dialog can update and cancellation can run.
		if (row_index + 1) % PROCESS_ROW_BATCH == 0 or row_index == total_rows - 1:
			progress_changed.emit("Verifying grid-line colors", row_index + 1, total_rows)
			await get_tree().process_frame
			if _cancel_requested:
				return false
	
	# Keep boundary detection separate until two-dimensional evidence fitting is implemented.
	_set_evidence_status(result, unknown_segments)
	return true


## Requests cancellation at the next grid-line analysis checkpoint.
func request_cancel() -> void:
	_cancel_requested = true

#endregion


#region Grid-Line Sampling

## Returns fitted grid lines that have enough surrounding pixels for local color sampling.
func _visible_lines(source_lines: PackedFloat32Array, scale: float, axis_length: int) -> PackedFloat32Array:
	var lines := PackedFloat32Array()
	for source_position in source_lines:
		var position: float = source_position * scale
		if position >= 3.0 and position < float(axis_length - 3):
			lines.append(position)
	return lines


## Collects verified and suspected markings adjacent to a measured grid-line segment.
func _get_adjacent_stripe_evidence(
	result: ScreenshotGridResult, vertical: bool, line_index: int, band_index: int
) -> Array[Dictionary]:
	var neighbors: Array[Dictionary] = []
	
	# Negative is the left/top cell; positive is the right/bottom cell.
	for side in [-1, 1]:
		var cell: Vector2i = Vector2i.ZERO
		if vertical:
			cell = Vector2i(line_index - 1, band_index) if side < 0 else Vector2i(line_index, band_index)
		else:
			cell = Vector2i(band_index, line_index - 1) if side < 0 else Vector2i(band_index, line_index)
		
		if result.striped_cell_confidence.has(cell):
			neighbors.append({"side": side, "verified": true})
		elif result.suspected_striped_cell_confidence.has(cell):
			neighbors.append({"side": side, "verified": false})
	
	return neighbors


## Classifies a segment using verified colors and conservatively recovered faint red samples.
func _classify_segment(
	rgba: PackedByteArray, image_size: Vector2i, start_point: Vector2,
	end_point: Vector2, vertical: bool, cell_spacing: float,
	stripe_sides: Array[Dictionary]
) -> Dictionary:
	var warm_votes: int = 0
	var red_votes: int = 0
	var recovered_red_votes: int = 0
	var warm_strength_sum: float = 0.0
	var red_strength_sum: float = 0.0
	var recovered_red_strength_sum: float = 0.0
	var warm_ratio_sum: float = 0.0
	var warm_green_gain_sum: float = 0.0
	var red_ratio_sum: float = 0.0
	var recovered_red_ratio_sum: float = 0.0
	var masked_samples: int = 0
	var neighbor_distance: int = maxi(3, roundi(cell_spacing * LINE_NEIGHBOR_SPACING_RATIO))
	
	# Keep strong color observations unchanged; probe faint red only when the primary method is unknown.
	for sample_index in range(SEGMENT_SAMPLE_COUNT):
		var fraction: float = float(sample_index + 1) / float(SEGMENT_SAMPLE_COUNT + 1)
		var point: Vector2 = start_point.lerp(end_point, fraction)
		var evidence: Vector4 = _classify_line_sample(rgba, image_size, point, vertical, neighbor_distance)
		if evidence.x > 0.0:
			warm_votes += 1
			warm_strength_sum += evidence.y
			warm_ratio_sum += evidence.z
			warm_green_gain_sum += evidence.w
		elif evidence.x < 0.0:
			if _has_local_stripe_interference(rgba, image_size, point, vertical, cell_spacing, stripe_sides):
				masked_samples += 1
				continue
			red_votes += 1
			red_strength_sum += evidence.y
			red_ratio_sum += evidence.z
		else:
			var faint_red: Vector2 = _classify_faint_red_line_sample(
				rgba, image_size, point, vertical, neighbor_distance
			)
			if faint_red.x <= 0.0:
				continue
			if _has_local_stripe_interference(rgba, image_size, point, vertical, cell_spacing, stripe_sides):
				masked_samples += 1
				continue
			recovered_red_votes += 1
			recovered_red_strength_sum += faint_red.x
			recovered_red_ratio_sum += faint_red.y
	
	# Preserve the established strong-vote decision before considering faint evidence.
	var classified_votes: int = warm_votes + red_votes
	var required_votes: int = maxi(
		MIN_SEGMENT_VOTES, ceili(float(classified_votes) * MIN_DOMINANT_VOTE_SHARE)
	)
	var state: int = 0
	var winning_votes: int = 0
	var winning_strength_sum: float = 0.0
	var winning_ratio_sum: float = 0.0
	var recovered: bool = false
	if warm_votes >= required_votes and warm_votes > red_votes:
		state = 1
		winning_votes = warm_votes
		winning_strength_sum = warm_strength_sum
		winning_ratio_sum = warm_ratio_sum
	elif red_votes >= required_votes and red_votes > warm_votes:
		state = -1
		winning_votes = red_votes
		winning_strength_sum = red_strength_sum
		winning_ratio_sum = red_ratio_sum
	else:
		# A recovered red segment needs broad support and almost no competing warm evidence.
		var total_red_votes: int = red_votes + recovered_red_votes
		var enough_secondary_support: bool = (
			total_red_votes >= MIN_RECOVERED_RED_VOTES
			and warm_votes <= MAX_RECOVERED_RED_WARM_VOTES
			and (red_votes > 0 or recovered_red_votes >= MIN_RECOVERED_RED_ONLY_VOTES)
		)
		if enough_secondary_support:
			state = -1
			recovered = true
			winning_votes = total_red_votes
			winning_strength_sum = red_strength_sum + recovered_red_strength_sum
			winning_ratio_sum = red_ratio_sum + recovered_red_ratio_sum
		else:
			return {"state": 0, "confidence": 0.0, "color_ratio": 0.0, "color_quality": 1.0, "warm_green_gain": 0.0, "masked_samples": masked_samples, "recovered_red": false}
	
	var coverage: float = float(winning_votes) / float(SEGMENT_SAMPLE_COUNT)
	var agreement: float = float(winning_votes) / float(maxi(1, warm_votes + red_votes + recovered_red_votes))
	var mean_strength: float = winning_strength_sum / float(winning_votes)
	var confidence: float = clampf(
		0.55 * coverage + 0.25 * agreement + 0.20 * mean_strength, 0.0, 1.0
	)
	if recovered:
		# The secondary detector is evidence, but is never as authoritative as strong samples.
		confidence = minf(confidence, MAX_RECOVERED_RED_CONFIDENCE)
	if confidence < (MIN_RECOVERED_RED_CONFIDENCE if recovered else MIN_SEGMENT_CONFIDENCE):
		return {"state": 0, "confidence": 0.0, "color_ratio": 0.0, "color_quality": 1.0, "warm_green_gain": 0.0, "masked_samples": masked_samples, "recovered_red": false}
	
	var color_ratio: float = winning_ratio_sum / float(winning_votes)
	var warm_green_gain: float = 0.0
	var color_quality: float = 1.0
	if state > 0:
		# Measure the green contribution at the same ridge pixels that supplied warm votes.
		warm_green_gain = warm_green_gain_sum / float(maxi(1, warm_votes))
		color_quality = _warm_color_quality(warm_green_gain)
	return {
		"state": state,
		"confidence": confidence,
		"color_ratio": color_ratio,
		"color_quality": color_quality,
		"warm_green_gain": warm_green_gain,
		"masked_samples": masked_samples,
		"recovered_red": recovered,
	}


## Returns a bounded support factor without changing the warm classification or its confidence.
func _warm_color_quality(mean_green_gain: float) -> float:
	var normalized_gain: float = clampf(
		(mean_green_gain - WARM_GREEN_GAIN_LOW) / (WARM_GREEN_GAIN_HIGH - WARM_GREEN_GAIN_LOW),
		0.0, 1.0
	)
	return lerpf(MIN_WARM_COLOR_QUALITY, 1.0, normalized_gain)


## Checks for a red/dark stripe pattern near one sample and an adjacent marked cell.
func _has_local_stripe_interference(
	rgba: PackedByteArray, image_size: Vector2i, point: Vector2,
	vertical: bool, cell_spacing: float, stripe_sides: Array[Dictionary]
) -> bool:
	if stripe_sides.is_empty():
		return false
	
	# Inspect a small interior patch on each marked side of the predicted grid line.
	for neighbor in stripe_sides:
		var side: int = int(neighbor["side"])
		var verified: bool = bool(neighbor["verified"])
		var red_count: int = 0
		var dark_count: int = 0
		for normal_fraction in STRIPE_PROBE_NORMAL_OFFSETS:
			for tangent_fraction in STRIPE_PROBE_TANGENT_OFFSETS:
				var normal_offset: float = float(side) * cell_spacing * normal_fraction
				var tangent_offset: float = cell_spacing * tangent_fraction
				var probe_point: Vector2 = (
					point + Vector2(normal_offset, tangent_offset)
					if vertical else point + Vector2(tangent_offset, normal_offset)
				)
				var x: int = roundi(probe_point.x)
				var y: int = roundi(probe_point.y)
				var band_state: int = ScreenshotStripedCellDetector.classify_band_pixel(
					rgba, image_size, x, y
				)
				if band_state > 0:
					red_count += 1
				elif band_state < 0:
					dark_count += 1
		
		# Suspected cells require stronger nearby evidence than verified markings.
		var min_red: int = STRIPE_MIN_RED_PROBES if verified else STRIPE_SUSPECTED_MIN_RED_PROBES
		var min_dark: int = STRIPE_MIN_DARK_PROBES if verified else STRIPE_SUSPECTED_MIN_DARK_PROBES
		var min_classified: int = (
			STRIPE_MIN_CLASSIFIED_PROBES if verified else STRIPE_SUSPECTED_MIN_CLASSIFIED_PROBES
		)
		if red_count >= min_red and dark_count >= min_dark and red_count + dark_count >= min_classified:
			return true
	
	return false


## Returns (color state, strength, raw green/red ratio, green-channel gain) for a narrow ridge.
func _classify_line_sample(
	rgba: PackedByteArray, image_size: Vector2i, point: Vector2,
	vertical: bool, neighbor_distance: int
) -> Vector4:
	var center_x: int = roundi(point.x)
	var center_y: int = roundi(point.y)
	# Permit the outermost sample whose ±1 ridge offsets and both flank
	# measurements remain inside the image, without reading beyond its edge.
	if center_x < neighbor_distance + 2 or center_y < neighbor_distance + 2:
		return Vector4.ZERO
	if center_x >= image_size.x - neighbor_distance - 3 or center_y >= image_size.y - neighbor_distance - 3:
		return Vector4.ZERO
	
	var best_gain: float = MIN_LINE_BRIGHTNESS_GAIN
	var best_center_index: int = -1
	var best_negative_index: int = -1
	var best_positive_index: int = -1
	
	# Find the strongest visible line ridge near the predicted grid position.
	for offset in range(-1, 2):
		var x: int = center_x + offset if vertical else center_x
		var y: int = center_y if vertical else center_y + offset
		var center_index: int = (y * image_size.x + x) * 4
		var negative_index: int = (
			(y * image_size.x + x - neighbor_distance) * 4
			if vertical else ((y - neighbor_distance) * image_size.x + x) * 4
		)
		var positive_index: int = (
			(y * image_size.x + x + neighbor_distance) * 4
			if vertical else ((y + neighbor_distance) * image_size.x + x) * 4
		)
		
		# Compare the predicted line brightness against its surrounding pixels.
		var ridge_negative_luminance: float = _luminance_at(rgba, negative_index)
		var ridge_positive_luminance: float = _luminance_at(rgba, positive_index)
		var gain: float = _luminance_at(rgba, center_index) - maxf(
			ridge_negative_luminance, ridge_positive_luminance
		)
		if gain <= best_gain or float(rgba[center_index]) < MIN_LINE_RED:
			continue
		
		best_gain = gain
		best_center_index = center_index
		best_negative_index = negative_index
		best_positive_index = positive_index
	
	if best_center_index < 0:
		return Vector4.ZERO
	
	# Classify the visible line color using its primary color characteristics.
	var line_red: float = float(rgba[best_center_index])
	var line_green: float = float(rgba[best_center_index + 1])
	var green_red_ratio: float = line_green / maxf(line_red, 1.0)
	
	var state: int = 0
	var color_separation: float = 0.0
	if green_red_ratio >= WARM_GREEN_RED_RATIO:
		state = 1
		color_separation = green_red_ratio - WARM_GREEN_RED_RATIO
	elif green_red_ratio <= RED_GREEN_RED_RATIO:
		state = -1
		color_separation = RED_GREEN_RED_RATIO - green_red_ratio
	else:
		return Vector4.ZERO
	
	# Measure green gain at the chosen ridge independently from color classification.
	var background_green: float = (
		float(rgba[best_negative_index + 1]) + float(rgba[best_positive_index + 1])
	) * 0.5
	var green_gain: float = maxf(0.0, line_green - background_green)
	
	# Check whether the background-relative color supports the visible line color.
	var relative_support: float = 0.0
	var negative_luminance: float = _luminance_at(rgba, best_negative_index)
	var positive_luminance: float = _luminance_at(rgba, best_positive_index)
	
	if absf(negative_luminance - positive_luminance) <= MAX_FLANK_LUMINANCE_DIFFERENCE:
		var background_red: float = (
			float(rgba[best_negative_index]) + float(rgba[best_positive_index])
		) * 0.5
		
		var red_delta: float = line_red - background_red
		var green_delta: float = line_green - background_green
		
		# Treat relative color as supporting evidence, not a mandatory classification rule.
		if red_delta >= MIN_RED_COLOR_DELTA:
			var relative_ratio: float = green_delta / red_delta
			if (
				(state > 0 and relative_ratio >= WARM_GREEN_RED_RATIO)
				or (state < 0 and relative_ratio <= RED_GREEN_RED_RATIO)
			):
				relative_support = 1.0
	
	# Combine line contrast, visible color separation, and relative color agreement.
	var contrast_strength: float = clampf(best_gain / 24.0, 0.0, 1.0)
	var color_strength: float = clampf(color_separation / 0.35, 0.0, 1.0)
	var strength: float = clampf(
		0.35 + 0.65 * (
			contrast_strength * 0.65
			+ color_strength * 0.25
			+ relative_support * 0.10
		),
		0.0,
		1.0
	)
	
	return Vector4(float(state), strength, green_red_ratio, green_gain)


## Verifies a faint reddish ridge from its red-channel contrast and local red chroma.
## Returns (strength, raw green/red ratio), or zero when the line is not supported.
func _classify_faint_red_line_sample(
	rgba: PackedByteArray, image_size: Vector2i, point: Vector2,
	vertical: bool, neighbor_distance: int
) -> Vector2:
	var center_x: int = roundi(point.x)
	var center_y: int = roundi(point.y)
	# Apply the same border-safe sampling range used by the primary classifier.
	if center_x < neighbor_distance + 2 or center_y < neighbor_distance + 2:
		return Vector2.ZERO
	if center_x >= image_size.x - neighbor_distance - 3 or center_y >= image_size.y - neighbor_distance - 3:
		return Vector2.ZERO
	
	var best_strength: float = 0.0
	var best_ratio: float = 0.0
	# A faint red ridge should be redder than both nearby background flanks.
	for offset in range(-1, 2):
		var x: int = center_x + offset if vertical else center_x
		var y: int = center_y if vertical else center_y + offset
		var center_index: int = (y * image_size.x + x) * 4
		var negative_index: int = (
			(y * image_size.x + x - neighbor_distance) * 4
			if vertical else ((y - neighbor_distance) * image_size.x + x) * 4
		)
		var positive_index: int = (
			(y * image_size.x + x + neighbor_distance) * 4
			if vertical else ((y + neighbor_distance) * image_size.x + x) * 4
		)
		var line_red: float = float(rgba[center_index])
		var line_green: float = float(rgba[center_index + 1])
		if line_red < FAINT_RED_MIN_RED:
			continue
		var ratio: float = line_green / maxf(line_red, 1.0)
		if ratio > FAINT_RED_MAX_GREEN_RED_RATIO:
			continue
		var negative_red: float = float(rgba[negative_index])
		var positive_red: float = float(rgba[positive_index])
		if absf(negative_red - positive_red) > FAINT_RED_MAX_FLANK_RED_DIFFERENCE:
			continue
		var red_gain: float = line_red - maxf(negative_red, positive_red)
		var flank_chroma: float = 0.5 * (
			negative_red - float(rgba[negative_index + 1])
			+ positive_red - float(rgba[positive_index + 1])
		)
		var chroma_gain: float = line_red - line_green - flank_chroma
		if red_gain < FAINT_RED_MIN_RED_GAIN or chroma_gain < FAINT_RED_MIN_CHROMA_GAIN:
			continue
		var strength: float = clampf(
			0.35 + 0.35 * red_gain / 12.0 + 0.30 * chroma_gain / 12.0, 0.0, 1.0
		)
		if strength > best_strength:
			best_strength = strength
			best_ratio = ratio
	return Vector2(best_strength, best_ratio)


## Returns a weighted luminance value for an RGBA8 pixel in the analysis image.
func _luminance_at(rgba: PackedByteArray, index: int) -> float:
	return (
		float(rgba[index]) * 0.6
		+ float(rgba[index + 1]) * 0.3
		+ float(rgba[index + 2]) * 0.1
	)

#endregion


#region Diagnostic Results

## Stores a measured segment, including its confidence and position in the fitted grid.
func _store_segment(
	result: ScreenshotGridResult, start_point: Vector2, end_point: Vector2,
	measurement: Dictionary, vertical: bool, line_index: int, band_index: int,
	source_scale_x: float, source_scale_y: float
) -> void:
	var segment := Vector4(
		start_point.x * source_scale_x,
		start_point.y * source_scale_y,
		end_point.x * source_scale_x,
		end_point.y * source_scale_y
	)
	var state: int = int(measurement["state"])
	
	# Preserve all grid locations, including unknowns, for subsequent square fitting.
	result.segment_evidence.append({
		"vertical": vertical,
		"line_index": line_index,
		"band_index": band_index,
		"state": state,
		"confidence": float(measurement["confidence"]),
		"color_ratio": float(measurement["color_ratio"]),
		"color_quality": float(measurement["color_quality"]),
		"warm_green_gain": float(measurement["warm_green_gain"]),
		"masked_red_samples": int(measurement["masked_samples"]),
		"recovered_red": bool(measurement["recovered_red"]),
		"source_segment": segment,
	})
	if state > 0:
		result.warm_grid_segments_px.append(segment)
	elif state < 0:
		result.red_grid_segments_px.append(segment)


## Reports the classified line colors and their average confidence for diagnostics.
func _set_evidence_status(result: ScreenshotGridResult, unknown_segments: int) -> void:
	var classified_count: int = 0
	var confidence_sum: float = 0.0
	var recovered_red_segments: int = 0
	var warm_quality_sum: float = 0.0
	var weak_warm_count: int = 0
	for evidence in result.segment_evidence:
		if int(evidence["state"]) == 0:
			continue
		classified_count += 1
		confidence_sum += float(evidence["confidence"])
		if int(evidence["state"]) > 0:
			var quality: float = float(evidence["color_quality"])
			warm_quality_sum += quality
			if quality < 0.85:
				weak_warm_count += 1
		if bool(evidence.get("recovered_red", false)):
			recovered_red_segments += 1
	var mean_confidence: float = confidence_sum / float(maxi(1, classified_count))
	var mean_warm_quality: float = warm_quality_sum / float(maxi(1, result.warm_grid_segments_px.size()))
	
	var summary: String = (
		"Grid-line evidence: %d warm, %d red (%d faint recovered), %d unknown segments "
		+ "(mean classified confidence: %.0f%%). "
		+ "Mean warm color quality: %.0f%% (%d below 85%%). "
		+ "Verified striped cells: %d; suspected striped cells: %d. "
		+ "Affected red segments: %d; ignored red samples: %d. "
		+ "Amber = playable-style lines; red = outside-style lines. "
		+ "Playable bounds are not resolved yet."
	) % [
		result.warm_grid_segments_px.size(),
		result.red_grid_segments_px.size(),
		recovered_red_segments,
		unknown_segments,
		mean_confidence * 100.0,
		mean_warm_quality * 100.0,
		weak_warm_count,
		result.striped_cell_evidence.size(),
		result.suspected_striped_cell_evidence.size(),
		result.masked_red_segment_count,
		result.masked_red_sample_count,
	]
	result.status_message = result.status_message.replace(
		"Playable map boundaries are not detected yet.", summary
	)

#endregion
