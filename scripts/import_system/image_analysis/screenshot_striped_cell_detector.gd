class_name ScreenshotStripedCellDetector
extends Node


signal progress_changed(stage: String, completed: int, total: int)


# Samples red and dark diagonal cell markings without modifying occupancy states.
const PROCESS_ROW_BATCH: int = 2
const MIN_CELL_SIDE_PX: float = 16.0
const SAMPLE_ROWS: int = 5
const SAMPLE_COLUMNS: int = 21
const SAMPLE_MARGIN_RATIO: float = 0.14
const MIN_MATCHING_ROWS: int = 4
const MIN_TRANSITIONS_PER_ROW: int = 3
const MIN_RED_FRACTION: float = 0.24
const MIN_DARK_FRACTION: float = 0.18
const MAX_RED_FRACTION: float = 0.78
const MIN_DIAGONAL_PAIRS: int = 2
const MIN_DIAGONAL_SIMILARITY: float = 0.68
const MIN_CELL_CONFIDENCE: float = 0.72
const MAX_ROW_SHIFT: int = 5
const MIN_PIXEL_RED: float = 65.0
const MIN_RED_GREEN_GAP: float = 30.0
const MIN_RED_BLUE_GAP: float = 24.0
const MAX_DARK_LUMINANCE: float = 84.0
const MIN_SUSPECTED_DIAGONAL_PAIRS: int = 1
const MIN_SUSPECTED_CELL_CONFIDENCE: float = 0.48

# Require stripe colors to extend into multiple outer cell regions before verification.
const OUTER_REGION_SAMPLE_COUNT: int = 4
const OUTER_REGION_FIRST_FRACTION: float = 0.06
const OUTER_REGION_FRACTION_STEP: float = 0.05
const MIN_OUTER_RED_FRACTION: float = 0.125
const MIN_OUTER_RED_REGIONS: int = 2
const MIN_SUSPECTED_MATCHING_ROWS: int = 2


var _cancel_requested: bool = false


#region Stripe Analysis

## Detects red-and-dark diagonal markings using the measured grid positions.
## Retries unverified markings against a matching full-resolution source image.
func analyze(sample: Image, result: ScreenshotGridResult, source_image: Image = null) -> bool:
	_cancel_requested = false
	if sample == null or sample.is_empty() or result == null or not result.has_grid_geometry:
		return true
	
	# Rebuild stripe evidence for the current screenshot without changing map state.
	result.striped_cell_evidence.clear()
	result.striped_cell_confidence.clear()
	result.suspected_striped_cell_evidence.clear()
	result.suspected_striped_cell_confidence.clear()
	result.masked_red_segment_count = 0
	result.masked_red_sample_count = 0
	
	var image_size: Vector2i = sample.get_size()
	var scale_x: float = float(image_size.x) / float(result.source_size.x)
	var scale_y: float = float(image_size.y) / float(result.source_size.y)
	var x_lines: PackedFloat32Array = _visible_lines(result.vertical_lines_px, scale_x, image_size.x)
	var y_lines: PackedFloat32Array = _visible_lines(result.horizontal_lines_px, scale_y, image_size.y)
	if x_lines.size() < 2 or y_lines.size() < 2:
		return true
	
	var source_scale_x: float = float(result.source_size.x) / float(image_size.x)
	var source_scale_y: float = float(result.source_size.y) / float(image_size.y)
	
	# Verify existing markers on the analysis image before retrying unresolved cells.
	var analysis_image: Image = sample
	if analysis_image.get_format() != Image.FORMAT_RGBA8:
		analysis_image = analysis_image.duplicate() as Image
		analysis_image.convert(Image.FORMAT_RGBA8)
	var analysis_rgba: PackedByteArray = analysis_image.get_data()
	
	# Keep measured grid indices stable across the two sampling resolutions.
	var has_source_image: bool = (
		source_image != null
		and not source_image.is_empty()
		and source_image.get_size() == result.source_size
		and source_image.get_size() != image_size
	)
	var source_rgba := PackedByteArray()
	var source_pixel_size: Vector2i = image_size
	var source_pixel_scale_x: float = 1.0
	var source_pixel_scale_y: float = 1.0
	if has_source_image:
		var pixel_image: Image = source_image
		if pixel_image.get_format() != Image.FORMAT_RGBA8:
			pixel_image = pixel_image.duplicate() as Image
			pixel_image.convert(Image.FORMAT_RGBA8)
		source_pixel_size = pixel_image.get_size()
		source_pixel_scale_x = float(source_pixel_size.x) / float(image_size.x)
		source_pixel_scale_y = float(source_pixel_size.y) / float(image_size.y)
		source_rgba = pixel_image.get_data()
	var total_rows: int = y_lines.size() - 1
	
	# Inspect cell interiors in bounded batches so Web exports remain responsive.
	for row_index in range(total_rows):
		for column_index in range(x_lines.size() - 1):
			var cell_rect := Rect2(
				Vector2(x_lines[column_index], y_lines[row_index]),
				Vector2(
					x_lines[column_index + 1] - x_lines[column_index],
					y_lines[row_index + 1] - y_lines[row_index]
				)
			)
			if minf(cell_rect.size.x, cell_rect.size.y) < MIN_CELL_SIDE_PX:
				continue
			
			var measurement: Dictionary = _measure_stripe_evidence(analysis_rgba, image_size, cell_rect)
			var measurement_size: Vector2i = image_size
			var analysis_verified: bool = (
				bool(measurement["verified"])
				and float(measurement["confidence"]) >= MIN_CELL_CONFIDENCE
			)
			if has_source_image and not analysis_verified:
				var pixel_rect := Rect2(
					Vector2(
						cell_rect.position.x * source_pixel_scale_x,
						cell_rect.position.y * source_pixel_scale_y
					),
					Vector2(
						cell_rect.size.x * source_pixel_scale_x,
						cell_rect.size.y * source_pixel_scale_y
					)
				)
				var source_measurement: Dictionary = _measure_stripe_evidence(
					source_rgba, source_pixel_size, pixel_rect
				)
				var source_verified: bool = (
					bool(source_measurement["verified"])
					and float(source_measurement["confidence"]) >= MIN_CELL_CONFIDENCE
				)
				if source_verified or float(source_measurement["confidence"]) > float(measurement["confidence"]):
					measurement = source_measurement
					measurement_size = source_pixel_size
			var confidence: float = float(measurement["confidence"])
			if confidence < MIN_SUSPECTED_CELL_CONFIDENCE:
				continue
			
			# Preserve the same visible-grid indices for both confidence levels.
			var grid_cell := Vector2i(column_index, row_index)
			var evidence: Dictionary = {
				"grid_cell": grid_cell,
				"confidence": confidence,
				"qualifying_rows": int(measurement["qualifying_rows"]),
				"diagonal_pairs": int(measurement["diagonal_pairs"]),
				"sampling_size": measurement_size,
				"source_rect": Rect2(
					Vector2(cell_rect.position.x * source_scale_x, cell_rect.position.y * source_scale_y),
					Vector2(cell_rect.size.x * source_scale_x, cell_rect.size.y * source_scale_y)
				),
			}
			var is_verified: bool = bool(measurement["verified"]) and confidence >= MIN_CELL_CONFIDENCE
			if is_verified:
				result.striped_cell_confidence[grid_cell] = confidence
				result.striped_cell_evidence.append(evidence)
			else:
				result.suspected_striped_cell_confidence[grid_cell] = confidence
				result.suspected_striped_cell_evidence.append(evidence)
		
		if (row_index + 1) % PROCESS_ROW_BATCH == 0 or row_index == total_rows - 1:
			progress_changed.emit("Checking diagonal striped cells", row_index + 1, total_rows)
			await get_tree().process_frame
			if _cancel_requested:
				return false
	
	return true


## Requests cancellation at the next batch of cell measurements.
func request_cancel() -> void:
	_cancel_requested = true

#endregion


#region Cell Pattern Sampling

## Measures stripe confidence and whether the pattern satisfies verified-cell requirements.
func _measure_stripe_evidence(rgba: PackedByteArray, image_size: Vector2i, cell_rect: Rect2) -> Dictionary:
	var matching_rows: int = 0
	var sampled_rows: Array[PackedInt32Array] = []
	var qualifying_rows: Array[bool] = []
	var red_fraction_sum: float = 0.0
	var dark_fraction_sum: float = 0.0
	
	# Sample the interior so ordinary grid lines at cell boundaries cannot qualify.
	for row_index in range(SAMPLE_ROWS):
		var fraction_y: float = SAMPLE_MARGIN_RATIO + (
			(1.0 - 2.0 * SAMPLE_MARGIN_RATIO) * float(row_index) / float(SAMPLE_ROWS - 1)
		)
		var pixel_y: int = roundi(cell_rect.position.y + cell_rect.size.y * fraction_y)
		var row_states := PackedInt32Array()
		var red_count: int = 0
		var dark_count: int = 0
		var transitions: int = 0
		var previous_state: int = 0
		
		for column_index in range(SAMPLE_COLUMNS):
			var fraction_x: float = SAMPLE_MARGIN_RATIO + (
				(1.0 - 2.0 * SAMPLE_MARGIN_RATIO) * float(column_index) / float(SAMPLE_COLUMNS - 1)
			)
			var pixel_x: int = roundi(cell_rect.position.x + cell_rect.size.x * fraction_x)
			var state: int = classify_band_pixel(rgba, image_size, pixel_x, pixel_y)
			row_states.append(state)
			if state > 0:
				red_count += 1
			elif state < 0:
				dark_count += 1
			if previous_state != 0 and state != 0 and state != previous_state:
				transitions += 1
			previous_state = state
		
		var red_fraction: float = float(red_count) / float(SAMPLE_COLUMNS)
		var dark_fraction: float = float(dark_count) / float(SAMPLE_COLUMNS)
		var row_matches: bool = (
			red_fraction >= MIN_RED_FRACTION
			and red_fraction <= MAX_RED_FRACTION
			and dark_fraction >= MIN_DARK_FRACTION
			and transitions >= MIN_TRANSITIONS_PER_ROW
		)
		if row_matches:
			matching_rows += 1
			red_fraction_sum += red_fraction
			dark_fraction_sum += dark_fraction
		sampled_rows.append(row_states)
		qualifying_rows.append(row_matches)
	
	if matching_rows < MIN_SUSPECTED_MATCHING_ROWS:
		return {
			"confidence": 0.0,
			"verified": false,
			"qualifying_rows": matching_rows,
			"diagonal_pairs": 0,
		}
	
	# Verify that the repeating bands shift sideways between vertically separated rows.
	var diagonal_pairs: int = 0
	var diagonal_strength_sum: float = 0.0
	var positive_shifts: int = 0
	var negative_shifts: int = 0
	for row_index in range(SAMPLE_ROWS - 1):
		var first_row: PackedInt32Array = sampled_rows[row_index]
		var second_row: PackedInt32Array = sampled_rows[row_index + 1]
		if not qualifying_rows[row_index] or not qualifying_rows[row_index + 1]:
			continue
		var fit: Vector2 = _measure_diagonal_shift(first_row, second_row)
		if fit.y < MIN_DIAGONAL_SIMILARITY:
			continue
		diagonal_pairs += 1
		diagonal_strength_sum += fit.y
		if fit.x > 0.0:
			positive_shifts += 1
		else:
			negative_shifts += 1
	
	if diagonal_pairs < MIN_SUSPECTED_DIAGONAL_PAIRS:
		return {
			"confidence": 0.0,
			"verified": false,
			"qualifying_rows": matching_rows,
			"diagonal_pairs": diagonal_pairs,
		}
	
	# Verify repeated rows and a consistent diagonal shift across the marking.
	var is_verified: bool = (
		matching_rows >= MIN_MATCHING_ROWS
		and diagonal_pairs >= MIN_DIAGONAL_PAIRS
		and maxi(positive_shifts, negative_shifts) >= MIN_DIAGONAL_PAIRS
	)
	
	# Verify that the red bands extend beyond a central icon into the cell corners.
	if is_verified:
		var outer_red_regions: int = _count_outer_red_regions(rgba, image_size, cell_rect)
		if outer_red_regions < MIN_OUTER_RED_REGIONS:
			is_verified = false
	
	# Use both repeated-row coverage and diagonal consistency for the final score.
	var row_coverage: float = float(matching_rows) / float(SAMPLE_ROWS)
	var diagonal_coverage: float = float(diagonal_pairs) / float(SAMPLE_ROWS - 1)
	var diagonal_consistency: float = diagonal_strength_sum / float(diagonal_pairs)
	var color_coverage: float = clampf(
		(red_fraction_sum + dark_fraction_sum) / float(matching_rows), 0.0, 1.0
	)
	var confidence: float = clampf(
		0.40 * row_coverage + 0.25 * diagonal_coverage
		+ 0.25 * diagonal_consistency + 0.10 * color_coverage,
		0.0, 1.0
	)
	return {
		"confidence": confidence,
		"verified": is_verified,
		"qualifying_rows": matching_rows,
		"diagonal_pairs": diagonal_pairs,
	}


## Counts outer cell regions containing the red bands expected from full-cell markings.
## [param rgba] contains the source image pixels in RGBA8 format.
## [param image_size] is the pixel width and height of the sampled image.
## [param cell_rect] identifies the cell boundaries in the sampled image.
func _count_outer_red_regions(rgba: PackedByteArray, image_size: Vector2i, cell_rect: Rect2) -> int:
	var qualifying_regions: int = 0
	var samples_per_region: int = OUTER_REGION_SAMPLE_COUNT * OUTER_REGION_SAMPLE_COUNT
	
	# Sample four corner regions away from the grid lines and the central room icon.
	for region_y in range(2):
		for region_x in range(2):
			var red_samples: int = 0
			for sample_y in range(OUTER_REGION_SAMPLE_COUNT):
				var fraction_y: float = OUTER_REGION_FIRST_FRACTION + float(sample_y) * OUTER_REGION_FRACTION_STEP
				if region_y == 1:
					fraction_y = 1.0 - fraction_y
				var pixel_y: int = roundi(cell_rect.position.y + cell_rect.size.y * fraction_y)
				for sample_x in range(OUTER_REGION_SAMPLE_COUNT):
					var fraction_x: float = OUTER_REGION_FIRST_FRACTION + float(sample_x) * OUTER_REGION_FRACTION_STEP
					if region_x == 1:
						fraction_x = 1.0 - fraction_x
					var pixel_x: int = roundi(cell_rect.position.x + cell_rect.size.x * fraction_x)
					if classify_band_pixel(rgba, image_size, pixel_x, pixel_y) > 0:
						red_samples += 1
			
			# Count only corners with enough red pixels to demonstrate outer coverage.
			var red_fraction: float = float(red_samples) / float(samples_per_region)
			if red_fraction >= MIN_OUTER_RED_FRACTION:
				qualifying_regions += 1
	
	return qualifying_regions


## Classifies a pixel as red, dark, or unrelated to the striped pattern.
static func classify_band_pixel(rgba: PackedByteArray, image_size: Vector2i, x: int, y: int) -> int:
	if x < 0 or y < 0 or x >= image_size.x or y >= image_size.y:
		return 0
	var index: int = (y * image_size.x + x) * 4
	var red: float = float(rgba[index])
	var green: float = float(rgba[index + 1])
	var blue: float = float(rgba[index + 2])
	
	if red >= MIN_PIXEL_RED and red - green >= MIN_RED_GREEN_GAP and red - blue >= MIN_RED_BLUE_GAP:
		return 1
	var luminance: float = red * 0.6 + green * 0.3 + blue * 0.1
	if luminance <= MAX_DARK_LUMINANCE:
		return -1
	return 0


## Returns the horizontal shift and agreement of diagonal bands in adjacent rows.
func _measure_diagonal_shift(first_row: PackedInt32Array, second_row: PackedInt32Array) -> Vector2:
	var best_shift: int = 0
	var best_similarity: float = 0.0
	
	# Ignore zero-shift matches so horizontal bars cannot mimic diagonal stripes.
	for shift in range(-MAX_ROW_SHIFT, MAX_ROW_SHIFT + 1):
		if shift == 0:
			continue
		var matching: int = 0
		var comparable: int = 0
		for column_index in range(SAMPLE_COLUMNS):
			var other_index: int = column_index + shift
			if other_index < 0 or other_index >= SAMPLE_COLUMNS:
				continue
			var first_state: int = first_row[column_index]
			var second_state: int = second_row[other_index]
			if first_state == 0 or second_state == 0:
				continue
			comparable += 1
			if first_state == second_state:
				matching += 1
		if comparable < floori(float(SAMPLE_COLUMNS) / 2.0):
			continue
		var similarity: float = float(matching) / float(comparable)
		if similarity > best_similarity:
			best_shift = shift
			best_similarity = similarity
	
	return Vector2(float(best_shift), best_similarity)


## Returns fitted line positions that remain fully inside the sampled image.
func _visible_lines(source_lines: PackedFloat32Array, scale: float, axis_length: int) -> PackedFloat32Array:
	var lines := PackedFloat32Array()
	for source_position in source_lines:
		var position: float = source_position * scale
		if position >= 3.0 and position < float(axis_length - 3):
			lines.append(position)
	return lines

#endregion
