class_name ScreenshotPlayableBoundsDetector
extends Node


signal progress_changed(stage: String, completed: int, total: int)


const PROCESS_ROW_BATCH: int = 2
const SEGMENT_SAMPLE_COUNT: int = 9
const MIN_SEGMENT_VOTES: int = 4
const MIN_DOMINANT_VOTE_SHARE: float = 0.70
const MIN_LINE_BRIGHTNESS_GAIN: float = 3.5
const MIN_LINE_RED: float = 40.0
const WARM_GREEN_RED_RATIO: float = 0.74
const RED_GREEN_RED_RATIO: float = 0.62
const LINE_NEIGHBOR_SPACING_RATIO: float = 0.18


var _cancel_requested: bool = false


#region Grid-Line Evidence Analysis

## Classifies visible grid-line segments without estimating the playable rectangle yet.
func analyze(sample: Image, result: ScreenshotGridResult) -> bool:
	_cancel_requested = false
	if sample == null or sample.is_empty() or result == null or not result.has_grid_geometry:
		return true
	
	# Reset diagnostic measurements before processing the current screenshot.
	result.warm_grid_segments_px.clear()
	result.red_grid_segments_px.clear()
	result.has_playable_bounds = false
	result.playable_bounds_px = Rect2()
	result.playable_grid_size = Vector2i.ZERO
	result.bounds_confidence = 0.0
	
	# Convert the fitted grid lines to positions in the bounded analysis image.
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
	var line_data: PackedByteArray = sample.get_data()
	var total_rows: int = y_lines.size() - 1
	var unknown_segments: int = 0
	
	# Scan each cell-row band using predicted grid lines, not neighboring cell colors.
	for row_index in range(total_rows):
		var top: float = y_lines[row_index]
		var bottom: float = y_lines[row_index + 1]
		
		# Sample vertical line segments between consecutive horizontal grid lines.
		for column_index in range(x_lines.size()):
			var x: float = x_lines[column_index]
			var start_point := Vector2(x, top)
			var end_point := Vector2(x, bottom)
			var state: int = _classify_segment(
				line_data, sample_size, start_point, end_point, true,
				float(result.grid_spacing_px.x) * scale_x
			)
			if state == 0:
				unknown_segments += 1
			else:
				_store_segment(result, start_point, end_point, state, source_scale_x, source_scale_y)
		
		# Sample horizontal line segments, including the final bottom grid line.
		for horizontal_line_index in range(2 if row_index == total_rows - 1 else 1):
			var y: float = bottom if horizontal_line_index == 1 else top
			for column_index in range(x_lines.size() - 1):
				var start_point := Vector2(x_lines[column_index], y)
				var end_point := Vector2(x_lines[column_index + 1], y)
				var state: int = _classify_segment(
					line_data, sample_size, start_point, end_point, false,
					float(result.grid_spacing_px.y) * scale_y
				)
				if state == 0:
					unknown_segments += 1
				else:
					_store_segment(result, start_point, end_point, state, source_scale_x, source_scale_y)
		
		# Yield between row bands so the import remains responsive and cancellable.
		if (row_index + 1) % PROCESS_ROW_BATCH == 0 or row_index == total_rows - 1:
			progress_changed.emit("Classifying visible grid-line segments", row_index + 1, total_rows)
			await get_tree().process_frame
			if _cancel_requested:
				return false
	
	# Keep playable bounds unresolved until a separate rectangle-fitting stage validates them.
	_set_evidence_status(result, unknown_segments)
	return true


## Requests cancellation at the next grid-line scanning checkpoint.
func request_cancel() -> void:
	_cancel_requested = true

#endregion


#region Grid-Line Sampling

## Returns grid lines that are sufficiently far from the screenshot edges to sample.
func _visible_lines(source_lines: PackedFloat32Array, scale: float, axis_length: int) -> PackedFloat32Array:
	var lines := PackedFloat32Array()
	for source_position in source_lines:
		var position: float = source_position * scale
		if position >= 3.0 and position < float(axis_length - 3):
			lines.append(position)
	return lines


## Classifies one predicted grid-line segment as warm, red, or unknown.
func _classify_segment(
	rgba: PackedByteArray, image_size: Vector2i, start_point: Vector2,
	end_point: Vector2, vertical: bool, cell_spacing: float
) -> int:
	var warm_votes: int = 0
	var red_votes: int = 0
	var neighbor_distance: int = maxi(3, roundi(cell_spacing * LINE_NEIGHBOR_SPACING_RATIO))
	
	# Sample the interior of the segment to avoid intersections and corner artifacts.
	for sample_index in range(SEGMENT_SAMPLE_COUNT):
		var fraction: float = float(sample_index + 1) / float(SEGMENT_SAMPLE_COUNT + 1)
		var point: Vector2 = start_point.lerp(end_point, fraction)
		var state: int = _classify_line_sample(rgba, image_size, point, vertical, neighbor_distance)
		if state > 0:
			warm_votes += 1
		elif state < 0:
			red_votes += 1
	
	# Require consistent samples, rather than accepting a single bright object edge.
	var required_votes: int = maxi(
		MIN_SEGMENT_VOTES, ceili(float(warm_votes + red_votes) * MIN_DOMINANT_VOTE_SHARE)
	)
	if warm_votes >= required_votes and warm_votes > red_votes:
		return 1
	if red_votes >= required_votes and red_votes > warm_votes:
		return -1
	return 0


## Classifies the visible color of a narrow grid-line ridge relative to both flanks.
func _classify_line_sample(
	rgba: PackedByteArray, image_size: Vector2i, point: Vector2,
	vertical: bool, neighbor_distance: int
) -> int:
	var center_x: int = roundi(point.x)
	var center_y: int = roundi(point.y)
	if center_x <= neighbor_distance + 2 or center_y <= neighbor_distance + 2:
		return 0
	if center_x >= image_size.x - neighbor_distance - 3 or center_y >= image_size.y - neighbor_distance - 3:
		return 0
	
	var best_gain: float = MIN_LINE_BRIGHTNESS_GAIN
	var best_red: float = 0.0
	var best_green: float = 0.0
	
	# Tolerate one-pixel line alignment differences without searching inside the whole cell.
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
		
		# A visible grid line should form a brighter narrow ridge than both flanks.
		var gain: float = _luminance_at(rgba, center_index) - maxf(
			_luminance_at(rgba, negative_index),
			_luminance_at(rgba, positive_index)
		)
		if gain > best_gain and float(rgba[center_index]) >= MIN_LINE_RED:
			best_gain = gain
			best_red = float(rgba[center_index])
			best_green = float(rgba[center_index + 1])
	
	if best_red <= 0.0:
		return 0
	
	# Use broad color families so translucent lines can vary with the background.
	var green_red_ratio: float = best_green / best_red
	if green_red_ratio >= WARM_GREEN_RED_RATIO:
		return 1
	if green_red_ratio <= RED_GREEN_RED_RATIO:
		return -1
	return 0


## Returns a weighted luminance value for an RGBA8 pixel in the analysis image.
func _luminance_at(rgba: PackedByteArray, index: int) -> float:
	return (
		float(rgba[index]) * 0.6
		+ float(rgba[index + 1]) * 0.3
		+ float(rgba[index + 2]) * 0.1
	)

#endregion


#region Diagnostic Results

## Stores a classified segment using source-screenshot coordinates for the preview overlay.
func _store_segment(
	result: ScreenshotGridResult, start_point: Vector2, end_point: Vector2,
	state: int, source_scale_x: float, source_scale_y: float
) -> void:
	var segment := Vector4(
		start_point.x * source_scale_x,
		start_point.y * source_scale_y,
		end_point.x * source_scale_x,
		end_point.y * source_scale_y
	)
	if state > 0:
		result.warm_grid_segments_px.append(segment)
	else:
		result.red_grid_segments_px.append(segment)


## Reports collected line-color evidence without claiming playable bounds were found.
func _set_evidence_status(result: ScreenshotGridResult, unknown_segments: int) -> void:
	var summary: String = (
		"Grid-line evidence: %d warm, %d red, %d unknown segments. "
		+ "Amber = playable-style lines; red = outside-style lines. "
		+ "Playable bounds are not resolved yet."
	) % [
		result.warm_grid_segments_px.size(),
		result.red_grid_segments_px.size(),
		unknown_segments,
	]
	result.status_message = result.status_message.replace(
		"Playable map boundaries are not detected yet.", summary
	)

#endregion
