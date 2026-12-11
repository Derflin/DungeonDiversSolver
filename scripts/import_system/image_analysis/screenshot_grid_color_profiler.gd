class_name ScreenshotGridColorProfiler
extends Node


signal progress_changed(stage: String, completed: int, total: int)


const SEGMENT_SAMPLE_COUNT: int = 9
const LINE_NEIGHBOR_SPACING_RATIO: float = 0.18
const PROCESS_SEGMENT_BATCH: int = 75
const BRIGHT_RIDGE_GAIN_THRESHOLD: float = 3.5
const BRIGHT_RIDGE_RED_THRESHOLD: float = 40.0


var _cancel_requested: bool = false


#region Color Profiling

## Records grid-line pixel colors and neighboring background colors without changing recognition results.
func analyze(sample: Image, result: ScreenshotGridResult) -> void:
	_cancel_requested = false
	if sample == null or sample.is_empty() or result == null:
		return
	if result.source_size.x <= 0 or result.source_size.y <= 0:
		return
	if result.segment_evidence.is_empty():
		return
	if sample.get_format() != Image.FORMAT_RGBA8:
		push_warning("Grid color profiler requires the existing RGBA8 analysis image.")
		return
	
	var size: Vector2i = sample.get_size()
	var rgba: PackedByteArray = sample.get_data()
	var source_to_sample := Vector2(
		float(size.x) / float(result.source_size.x),
		float(size.y) / float(result.source_size.y)
	)
	var segment_rows: Array[PackedStringArray] = []
	var sample_rows: Array[PackedStringArray] = []
	var total: int = result.segment_evidence.size()
	
	# Retain the existing classifier's decision as metadata, not as a ground-truth label.
	for segment_id in range(total):
		var segment: Dictionary = result.segment_evidence[segment_id]
		var vertical: bool = bool(segment["vertical"])
		var source_line: Vector4 = segment["source_segment"]
		var start_point := Vector2(source_line.x, source_line.y) * source_to_sample
		var end_point := Vector2(source_line.z, source_line.w) * source_to_sample
		var perpendicular_spacing: float = (
			result.grid_spacing_px.x * source_to_sample.x
			if vertical else result.grid_spacing_px.y * source_to_sample.y
		)
		var flank_distance: int = maxi(
			3, roundi(perpendicular_spacing * LINE_NEIGHBOR_SPACING_RATIO)
		)
		var green_red_ratios := PackedFloat32Array()
		var gain_green_red_ratios := PackedFloat32Array()
		var red_gains := PackedFloat32Array()
		var green_gains := PackedFloat32Array()
		var chroma_gains := PackedFloat32Array()
		var luminance_gains := PackedFloat32Array()
		var bright_ridge_hits: int = 0
		var positive_red_gain_hits: int = 0
		
		# Measure the same nine interior locations used by the current segment classifier.
		for sample_index in range(SEGMENT_SAMPLE_COUNT):
			var fraction: float = float(sample_index + 1) / float(SEGMENT_SAMPLE_COUNT + 1)
			var point: Vector2 = start_point.lerp(end_point, fraction)
			var reading: Dictionary = _measure_point(rgba, size, point, vertical, flank_distance)
			if reading.is_empty():
				continue
			
			green_red_ratios.append(float(reading["green_red_ratio"]))
			gain_green_red_ratios.append(float(reading["gain_green_red_ratio"]))
			red_gains.append(float(reading["red_gain"]))
			green_gains.append(float(reading["green_gain"]))
			chroma_gains.append(float(reading["chroma_gain"]))
			luminance_gains.append(float(reading["luminance_gain"]))
			if bool(reading["bright_ridge"]):
				bright_ridge_hits += 1
			if float(reading["red_gain"]) > 0.0:
				positive_red_gain_hits += 1
			
			# Preserve individual observations so distributions can be checked, not just their averages.
			sample_rows.append(PackedStringArray([
				str(segment_id), str(sample_index),
				_f(float(reading["x"])), _f(float(reading["y"])),
				_f(float(reading["line_r"])), _f(float(reading["line_g"])), _f(float(reading["line_b"])),
				_f(float(reading["background_r"])), _f(float(reading["background_g"])),
				_f(float(reading["background_b"])),
				_f(float(reading["red_gain"])), _f(float(reading["green_gain"])),
				_f(float(reading["chroma_gain"])), _f(float(reading["luminance_gain"])),
				_f(float(reading["green_red_ratio"])), _f(float(reading["gain_green_red_ratio"])),
				str(int(bool(reading["bright_ridge"]))),
			]))
		
		# Leave manual_label empty: automatic warm/red labels must never masquerade as truth.
		segment_rows.append(PackedStringArray([
			"", str(segment_id), "vertical" if vertical else "horizontal",
			str(int(segment["line_index"])), str(int(segment["band_index"])),
			str(int(segment["state"])), _f(float(segment["confidence"])),
			str(int(segment["masked_red_samples"])),
			str(int(bool(segment.get("recovered_red", false)))),
			str(int(_touches_stripe(result, vertical, int(segment["line_index"]), int(segment["band_index"])))),
			_f(source_line.x), _f(source_line.y), _f(source_line.z), _f(source_line.w),
			str(red_gains.size()), str(bright_ridge_hits), str(positive_red_gain_hits),
			_f(_median(green_red_ratios)), _f(_median(gain_green_red_ratios)),
			_f(_median(red_gains)), _f(_median(green_gains)),
			_f(_median(chroma_gains)), _f(_median(luminance_gains)),
		]))
		
		# Yield regularly; diagnostics must not make the import dialog appear frozen.
		if (segment_id + 1) % PROCESS_SEGMENT_BATCH == 0 or segment_id == total - 1:
			progress_changed.emit("Measuring grid-line color samples", segment_id + 1, total)
			await get_tree().process_frame
			if _cancel_requested:
				return
	
	# Store reports outside res:// so profiling cannot modify project assets or game state.
	var folder: String = "user://screenshot_color_diagnostics"
	var absolute_folder: String = ProjectSettings.globalize_path(folder)
	if DirAccess.make_dir_recursive_absolute(absolute_folder) != OK:
		push_warning("Grid color profiler could not create the output directory: " + absolute_folder)
		return
	var stamp: String = Time.get_datetime_string_from_system().replace(":", "-")
	var base_name: String = "%s/grid_colors_%s_%d" % [folder, stamp, Time.get_ticks_msec()]
	var segments_path: String = base_name + "_segments.csv"
	var samples_path: String = base_name + "_samples.csv"
	
	# Write the summary and the individual observations as two linked CSV tables.
	var segments_ok: bool = _write_csv(segments_path, PackedStringArray([
		"manual_label", "segment_id", "orientation", "line_index", "band_index",
		"predicted_state", "predicted_confidence", "masked_red_samples", "recovered_red",
		"adjacent_striped_cell", "source_x1", "source_y1", "source_x2", "source_y2",
		"sample_count", "bright_ridge_hits", "positive_red_gain_hits",
		"median_raw_g_over_r", "median_gain_g_over_r", "median_red_gain",
		"median_green_gain", "median_chroma_gain", "median_luminance_gain",
	]), segment_rows)
	var samples_ok: bool = _write_csv(samples_path, PackedStringArray([
		"segment_id", "sample_index", "analysis_x", "analysis_y", "line_r", "line_g",
		"line_b", "background_r", "background_g", "background_b", "red_gain",
		"green_gain", "chroma_gain", "luminance_gain", "raw_g_over_r",
		"gain_g_over_r", "passes_primary_brightness_gate",
	]), sample_rows)
	if segments_ok and samples_ok:
		print("Screenshot color diagnostics saved: " + ProjectSettings.globalize_path(segments_path))
		print("Screenshot color sample measurements saved: " + ProjectSettings.globalize_path(samples_path))
	else:
		push_warning("Grid color diagnostics could not write one or both CSV files.")


## Requests cancellation before the profiler writes its diagnostic files.
func request_cancel() -> void:
	_cancel_requested = true

#endregion


#region Pixel Measurements

## Measures the strongest red-channel ridge near a known grid location and its two flanks.
func _measure_point(
	rgba: PackedByteArray, size: Vector2i, point: Vector2,
	vertical: bool, flank_distance: int
) -> Dictionary:
	var center_x: int = roundi(point.x)
	var center_y: int = roundi(point.y)
	# Include the nearest border-safe line while preserving the full flank comparison.
	if center_x < flank_distance + 2 or center_y < flank_distance + 2:
		return {}
	if center_x >= size.x - flank_distance - 3 or center_y >= size.y - flank_distance - 3:
		return {}
	
	var best_red_gain: float = -1000000.0
	var best: Dictionary = {}
	
	# Select by red-channel contrast, independently of the classifier's brightness threshold.
	for normal_offset in range(-1, 2):
		var x: int = center_x + normal_offset if vertical else center_x
		var y: int = center_y if vertical else center_y + normal_offset
		var center: int = (y * size.x + x) * 4
		var negative: int = (
			(y * size.x + x - flank_distance) * 4
			if vertical else ((y - flank_distance) * size.x + x) * 4
		)
		var positive: int = (
			(y * size.x + x + flank_distance) * 4
			if vertical else ((y + flank_distance) * size.x + x) * 4
		)
		var line_r: float = float(rgba[center])
		var line_g: float = float(rgba[center + 1])
		var line_b: float = float(rgba[center + 2])
		var background_r: float = 0.5 * (float(rgba[negative]) + float(rgba[positive]))
		var background_g: float = 0.5 * (float(rgba[negative + 1]) + float(rgba[positive + 1]))
		var background_b: float = 0.5 * (float(rgba[negative + 2]) + float(rgba[positive + 2]))
		var red_gain: float = line_r - maxf(float(rgba[negative]), float(rgba[positive]))
		if red_gain <= best_red_gain:
			continue
		best_red_gain = red_gain
		var green_gain: float = line_g - background_g
		var chroma_gain: float = (line_r - line_g) - (background_r - background_g)
		var luminance_gain: float = _luminance(rgba, center) - maxf(
			_luminance(rgba, negative), _luminance(rgba, positive)
		)
		best = {
			"x": float(x), "y": float(y),
			"line_r": line_r, "line_g": line_g, "line_b": line_b,
			"background_r": background_r, "background_g": background_g,
			"background_b": background_b,
			"red_gain": red_gain, "green_gain": green_gain,
			"chroma_gain": chroma_gain, "luminance_gain": luminance_gain,
			"green_red_ratio": line_g / maxf(line_r, 1.0),
			"gain_green_red_ratio": green_gain / red_gain if red_gain > 0.001 else 0.0,
			"bright_ridge": luminance_gain > BRIGHT_RIDGE_GAIN_THRESHOLD and line_r >= BRIGHT_RIDGE_RED_THRESHOLD,
		}
	return best


## Returns the classifier's existing weighted luminance for a pixel.
func _luminance(rgba: PackedByteArray, index: int) -> float:
	return (
		float(rgba[index]) * 0.6
		+ float(rgba[index + 1]) * 0.3
		+ float(rgba[index + 2]) * 0.1
	)


## Checks whether either cell beside a segment is marked as striped.
func _touches_stripe(result: ScreenshotGridResult, vertical: bool, line: int, band: int) -> bool:
	var negative: Vector2i = Vector2i(line - 1, band) if vertical else Vector2i(band, line - 1)
	var positive: Vector2i = Vector2i(line, band) if vertical else Vector2i(band, line)
	return (
		result.striped_cell_confidence.has(negative)
		or result.striped_cell_confidence.has(positive)
		or result.suspected_striped_cell_confidence.has(negative)
		or result.suspected_striped_cell_confidence.has(positive)
	)


## Returns a median sample measurement to reduce the effect of a single occluded pixel.
func _median(values: PackedFloat32Array) -> float:
	if values.is_empty():
		return 0.0
	var sorted_values: PackedFloat32Array = values.duplicate()
	sorted_values.sort()
	var middle: int = floori(float(sorted_values.size()) / 2.0)
	if sorted_values.size() % 2 == 0:
		return (sorted_values[middle - 1] + sorted_values[middle]) * 0.5
	return sorted_values[middle]


## Formats an observed numerical measurement for a CSV column.
func _f(value: float) -> String:
	return "%.3f" % value

#endregion


#region CSV Export

## Writes an RFC-style CSV file through Godot's built-in escaping and file APIs.
func _write_csv(path: String, headers: PackedStringArray, rows: Array[PackedStringArray]) -> bool:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_csv_line(headers)
	for row in rows:
		file.store_csv_line(row)
	file.close()
	return true

#endregion
