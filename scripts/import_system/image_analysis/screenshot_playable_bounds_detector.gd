class_name ScreenshotPlayableBoundsDetector
extends Node


signal progress_changed(stage: String, completed: int, total: int)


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
	
	# Examine both orientations between consecutive fitted grid intersections.
	for row_index in range(total_rows):
		var top: float = y_lines[row_index]
		var bottom: float = y_lines[row_index + 1]
		
		# Measure vertical segments and retain their grid indices for future square fitting.
		for column_index in range(x_lines.size()):
			var x: float = x_lines[column_index]
			var start_point := Vector2(x, top)
			var end_point := Vector2(x, bottom)
			var measurement: Vector3 = _classify_segment(
				line_data, sample_size, start_point, end_point, true,
				float(result.grid_spacing_px.x) * scale_x
			)
			
			# Red pixels along a marked cell cannot establish an outside-map boundary.
			if measurement.x < 0.0 and _segment_touches_striped_cell(result, true, column_index, row_index):
				result.masked_red_segment_count += 1
				measurement = Vector3.ZERO
			if is_zero_approx(measurement.x):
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
				var measurement: Vector3 = _classify_segment(
					line_data, sample_size, start_point, end_point, false,
					float(result.grid_spacing_px.y) * scale_y
				)
				
				# Mask red evidence on either side of a verified diagonal marking.
				if measurement.x < 0.0 and _segment_touches_striped_cell(result, false, y_line_index, column_index):
					result.masked_red_segment_count += 1
					measurement = Vector3.ZERO
				if is_zero_approx(measurement.x):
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


## Returns whether a measured segment borders a verified red-striped grid cell.
func _segment_touches_striped_cell(
	result: ScreenshotGridResult, vertical: bool, line_index: int, band_index: int
) -> bool:
	if vertical:
		return (
			result.striped_cell_confidence.has(Vector2i(line_index - 1, band_index))
			or result.striped_cell_confidence.has(Vector2i(line_index, band_index))
		)
	return (
		result.striped_cell_confidence.has(Vector2i(band_index, line_index - 1))
		or result.striped_cell_confidence.has(Vector2i(band_index, line_index))
	)


## Returns (classification, confidence, color ratio) for a predicted grid-line segment.
func _classify_segment(
	rgba: PackedByteArray, image_size: Vector2i, start_point: Vector2,
	end_point: Vector2, vertical: bool, cell_spacing: float
) -> Vector3:
	var warm_votes: int = 0
	var red_votes: int = 0
	var warm_strength_sum: float = 0.0
	var red_strength_sum: float = 0.0
	var warm_ratio_sum: float = 0.0
	var red_ratio_sum: float = 0.0
	var neighbor_distance: int = maxi(3, roundi(cell_spacing * LINE_NEIGHBOR_SPACING_RATIO))
	
	# Measure the same nine interior positions across every line segment.
	for sample_index in range(SEGMENT_SAMPLE_COUNT):
		var fraction: float = float(sample_index + 1) / float(SEGMENT_SAMPLE_COUNT + 1)
		var point: Vector2 = start_point.lerp(end_point, fraction)
		var evidence: Vector3 = _classify_line_sample(rgba, image_size, point, vertical, neighbor_distance)
		if evidence.x > 0.0:
			warm_votes += 1
			warm_strength_sum += evidence.y
			warm_ratio_sum += evidence.z
		elif evidence.x < 0.0:
			red_votes += 1
			red_strength_sum += evidence.y
			red_ratio_sum += evidence.z
	
	# Require a substantial number of agreeing samples before assigning any color.
	var classified_votes: int = warm_votes + red_votes
	var required_votes: int = maxi(
		MIN_SEGMENT_VOTES, ceili(float(classified_votes) * MIN_DOMINANT_VOTE_SHARE)
	)
	var state: int = 0
	var winning_votes: int = 0
	var winning_strength_sum: float = 0.0
	var winning_ratio_sum: float = 0.0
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
		return Vector3.ZERO
	
	# Confidence combines coverage, agreement, and strength of verified line samples.
	var coverage: float = float(winning_votes) / float(SEGMENT_SAMPLE_COUNT)
	var agreement: float = float(winning_votes) / float(maxi(1, classified_votes))
	var mean_strength: float = winning_strength_sum / float(winning_votes)
	var confidence: float = clampf(
		0.55 * coverage + 0.25 * agreement + 0.20 * mean_strength, 0.0, 1.0
	)
	if confidence < MIN_SEGMENT_CONFIDENCE:
		return Vector3.ZERO
	
	var color_ratio: float = winning_ratio_sum / float(winning_votes)
	return Vector3(float(state), confidence, color_ratio)


## Returns (color state, strength, raw green/red ratio) for a narrow bright ridge.
func _classify_line_sample(rgba: PackedByteArray, image_size: Vector2i, point: Vector2, vertical: bool, neighbor_distance: int) -> Vector3:
	var center_x: int = roundi(point.x)
	var center_y: int = roundi(point.y)
	if center_x <= neighbor_distance + 2 or center_y <= neighbor_distance + 2:
		return Vector3.ZERO
	if center_x >= image_size.x - neighbor_distance - 3 or center_y >= image_size.y - neighbor_distance - 3:
		return Vector3.ZERO
	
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
		var negative_luminance: float = _luminance_at(rgba, negative_index)
		var positive_luminance: float = _luminance_at(rgba, positive_index)
		var gain: float = _luminance_at(rgba, center_index) - maxf(
			negative_luminance, positive_luminance
		)
		if gain <= best_gain or float(rgba[center_index]) < MIN_LINE_RED:
			continue
		
		best_gain = gain
		best_center_index = center_index
		best_negative_index = negative_index
		best_positive_index = positive_index
	
	if best_center_index < 0:
		return Vector3.ZERO
	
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
		return Vector3.ZERO
	
	# Check whether the background-relative color supports the visible line color.
	var relative_support: float = 0.0
	var negative_luminance: float = _luminance_at(rgba, best_negative_index)
	var positive_luminance: float = _luminance_at(rgba, best_positive_index)
	
	if absf(negative_luminance - positive_luminance) <= MAX_FLANK_LUMINANCE_DIFFERENCE:
		var background_red: float = (
			float(rgba[best_negative_index]) + float(rgba[best_positive_index])
		) * 0.5
		var background_green: float = (
			float(rgba[best_negative_index + 1]) + float(rgba[best_positive_index + 1])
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
	
	return Vector3(float(state), strength, green_red_ratio)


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
	measurement: Vector3, vertical: bool, line_index: int, band_index: int,
	source_scale_x: float, source_scale_y: float
) -> void:
	var segment := Vector4(
		start_point.x * source_scale_x,
		start_point.y * source_scale_y,
		end_point.x * source_scale_x,
		end_point.y * source_scale_y
	)
	var state: int = roundi(measurement.x)
	
	# Preserve all grid locations, including unknowns, for subsequent square fitting.
	result.segment_evidence.append({
		"vertical": vertical,
		"line_index": line_index,
		"band_index": band_index,
		"state": state,
		"confidence": measurement.y,
		"color_ratio": measurement.z,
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
	for evidence in result.segment_evidence:
		if int(evidence["state"]) == 0:
			continue
		classified_count += 1
		confidence_sum += float(evidence["confidence"])
	var mean_confidence: float = confidence_sum / float(maxi(1, classified_count))
	
	var summary: String = (
		"Grid-line evidence: %d warm, %d red, %d unknown segments "
		+ "(mean classified confidence: %.0f%%). "
		+ "Verified striped cells: %d; red segments masked: %d. "
		+ "Amber = playable-style lines; red = outside-style lines. "
		+ "Playable bounds are not resolved yet."
	) % [
		result.warm_grid_segments_px.size(),
		result.red_grid_segments_px.size(),
		unknown_segments,
		mean_confidence * 100.0,
		result.striped_cell_evidence.size(),
		result.masked_red_segment_count,
	]
	result.status_message = result.status_message.replace(
		"Playable map boundaries are not detected yet.", summary
	)

#endregion
