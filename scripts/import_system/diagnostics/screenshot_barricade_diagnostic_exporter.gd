class_name ScreenshotBarricadeDiagnosticExporter
extends RefCounted


const OUTPUT_DIRECTORY: String = "user://import_diagnostics/barricades"


#region Export

## Writes one row per room side and the exact per-station samples used by recognition.
## Results are copied from completed observations without running the detector again.
static func export_reports(properties: ScreenshotRoomPropertyGrid, screenshot_name: String) -> Dictionary:
	if properties == null or not properties.is_complete():
		push_warning("Barricade diagnostic export requires completed room properties.")
		return {}
	var grid: ScreenshotCellGrid = properties.get_cell_grid()
	if grid == null or not properties.matches_cell_grid(grid):
		push_warning("Barricade diagnostic export requires a matching cell grid.")
		return {}
	if OS.has_feature("web"):
		push_warning("Automatic barricade diagnostic files are supported on desktop builds only.")
		return {}
	
	var output_directory: String = ProjectSettings.globalize_path(OUTPUT_DIRECTORY)
	if DirAccess.make_dir_recursive_absolute(output_directory) != OK:
		push_warning("Cannot create barricade diagnostic folder: %s" % output_directory)
		return {}
	
	var safe_name: String = _safe_file_stem(screenshot_name)
	var stamp: String = Time.get_datetime_string_from_system().replace(":", "-")
	var prefix: String = "%s_s%d_a%d_%s_%d" % [
		safe_name, properties.session_id, properties.attempt_id, stamp, Time.get_ticks_msec()
	]
	var edges_path: String = "%s/%s_edges.csv" % [OUTPUT_DIRECTORY, prefix]
	var samples_path: String = "%s/%s_samples.csv" % [OUTPUT_DIRECTORY, prefix]
	var summary_path: String = "%s/%s_summary.json" % [OUTPUT_DIRECTORY, prefix]
	
	var edges_file: FileAccess = FileAccess.open(edges_path, FileAccess.WRITE)
	if edges_file == null:
		push_warning("Cannot write barricade edge report: %s" % edges_path)
		return {}
	var samples_file: FileAccess = FileAccess.open(samples_path, FileAccess.WRITE)
	if samples_file == null:
		edges_file.close()
		push_warning("Cannot write barricade sample report: %s" % samples_path)
		return {}
	
	_write_edge_header(edges_file)
	_write_sample_header(samples_file)
	var counts: Dictionary = {"present": 0, "absent": 0, "uncertain": 0, "not_analyzed": 0}
	var reasons: Dictionary = {}
	var all_edges: Array[Dictionary] = []
	var sample_count: int = 0
	
	# Every occupied room contributes four independent directional records.
	for result in properties.get_barricades():
		var cell: ScreenshotCellObservation = grid.get_cell(result.cell_a)
		if cell == null:
			continue
		var state_name: String = _state_name(result.state)
		counts[state_name] = int(counts.get(state_name, 0)) + 1
		var evidence: Dictionary = result.evidence
		var reason: String = str(evidence.get("reason", ""))
		reasons[reason] = int(reasons.get(reason, 0)) + 1
		var direction_name: String = _direction_name(result.direction_from_a)
		var row: int = result.cell_a.y + 1
		var column: int = result.cell_a.x + 1
		var rect: Rect2 = cell.source_rect_px
		var stations: Array = evidence.get("station_details", [])
		
		edges_file.store_csv_line(PackedStringArray([
			screenshot_name, str(properties.session_id), str(properties.attempt_id),
			str(row), str(column), str(cell.measured_grid_cell.y + 1),
			str(cell.measured_grid_cell.x + 1), direction_name, state_name,
			str(result.confidence), reason, str(cell.visibility),
			str(rect.position.x), str(rect.position.y),
			str(rect.size.x), str(rect.size.y),
			str(evidence.get("floor_luma", "")),
			str(evidence.get("matched_luma", "")),
			str(evidence.get("floor_contrast", "")),
			str(evidence.get("matched_stations", "")),
			str(evidence.get("total_stations", "")),
			str(evidence.get("longest_match_run", "")),
			str(evidence.get("median_reference_distance", "")),
			JSON.stringify(evidence.get("profile_counts", {})),
			str(stations.size()),
		]))
		
		all_edges.append({
			"row": row, "column": column,
			"measured_grid_row": cell.measured_grid_cell.y + 1,
			"measured_grid_column": cell.measured_grid_cell.x + 1,
			"direction": direction_name,
			"state": state_name,
			"confidence": result.confidence,
			"source_rect": [rect.position.x, rect.position.y, rect.size.x, rect.size.y],
			"evidence": evidence.duplicate(true),
		})
		
		# A separate CSV row retains each candidate even when it was not selected.
		for station in stations:
			var candidates: Array = station.get("candidates", [])
			for candidate_index in range(candidates.size()):
				var sample: Dictionary = candidates[candidate_index]
				samples_file.store_csv_line(PackedStringArray([
					screenshot_name, str(row), str(column), direction_name,
					str(int(station.get("station_index", 0)) + 1),
					str(station.get("along_ratio", "")),
					str(station.get("floor_pixel_x", "")),
					str(station.get("floor_pixel_y", "")),
					JSON.stringify(station.get("floor_rgb", [])),
					str(station.get("floor_luma", "")),
					str(candidate_index + 1),
					str(sample.get("inset_ratio", "")),
					str(sample.get("pixel_x", "")),
					str(sample.get("pixel_y", "")),
					JSON.stringify(sample.get("rgb", [])),
					str(sample.get("profile", "")),
					str(sample.get("distance", "")),
					str(sample.get("luma", "")),
					str(sample.get("matches_threshold", false)),
					str(candidate_index == int(station.get("selected_candidate_index", -1))),
					str(station.get("selected_match", false)),
				]))
				sample_count += 1
	
	edges_file.close()
	samples_file.close()
	var summary: Dictionary = {
		"format_version": 1,
		"screenshot": screenshot_name,
		"session_id": properties.session_id,
		"attempt_id": properties.attempt_id,
		"source_image_size": [grid.source_image_size.x, grid.source_image_size.y],
		"logical_map_size": [grid.grid_size.x, grid.grid_size.y],
		"measured_grid_origin": [grid.grid_origin.x, grid.grid_origin.y],
		"counts": counts,
		"reasons": reasons,
		"edge_rows": all_edges.size(),
		"sample_rows": sample_count,
		"edges": all_edges,
	}
	var summary_file: FileAccess = FileAccess.open(summary_path, FileAccess.WRITE)
	if summary_file == null:
		push_warning("Cannot write barricade JSON report: %s" % summary_path)
		return {}
	summary_file.store_string(JSON.stringify(summary, "\t") + "\n")
	summary_file.close()
	
	var exported: Dictionary = {
		"edges_path": ProjectSettings.globalize_path(edges_path),
		"samples_path": ProjectSettings.globalize_path(samples_path),
		"summary_path": ProjectSettings.globalize_path(summary_path),
		"edge_count": all_edges.size(),
		"sample_count": sample_count,
	}
	print("Saved screenshot barricade diagnostics: ", exported)
	return exported

#endregion


#region CSV Headers

## Describes every evaluated room side, including absent and uncertain decisions.
static func _write_edge_header(file: FileAccess) -> void:
	file.store_csv_line(PackedStringArray([
		"screenshot", "session_id", "attempt_id", "map_row", "map_column",
		"measured_grid_row", "measured_grid_column", "direction", "state",
		"confidence", "reason", "visibility", "rect_x", "rect_y",
		"rect_width", "rect_height", "floor_luma", "matched_luma",
		"floor_contrast", "matched_stations", "total_stations",
		"longest_match_run", "median_reference_distance",
		"profile_counts_json", "diagnostic_station_count",
	]))


## Describes individual color samples and which candidate was selected.
static func _write_sample_header(file: FileAccess) -> void:
	file.store_csv_line(PackedStringArray([
		"screenshot", "map_row", "map_column", "direction", "station_index",
		"along_ratio", "floor_x", "floor_y", "floor_rgb", "floor_luma",
		"candidate_index", "inset_ratio", "pixel_x", "pixel_y", "rgb",
		"nearest_profile", "rgb_distance", "luma", "matches_threshold",
		"selected_candidate", "selected_station_match",
	]))

#endregion


#region Formatting

## Replaces path-sensitive characters while preserving a recognizable source name.
static func _safe_file_stem(source_name: String) -> String:
	var stem: String = source_name.get_file().get_basename()
	for character in [" ", ".", "/", "\\", ":", "*", "?", "\"", "<", ">", "|"]:
		stem = stem.replace(character, "_")
	return stem if not stem.is_empty() else "screenshot"


## Converts detector result states into stable text labels.
static func _state_name(state: int) -> String:
	match state:
		ScreenshotRoomPropertyResult.State.PRESENT:
			return "present"
		ScreenshotRoomPropertyResult.State.ABSENT:
			return "absent"
		ScreenshotRoomPropertyResult.State.UNCERTAIN:
			return "uncertain"
		_:
			return "not_analyzed"


## Converts cardinal directions into human-readable CSV labels.
static func _direction_name(direction: int) -> String:
	match direction:
		ScreenshotRoomPropertyGrid.Direction.UP:
			return "up"
		ScreenshotRoomPropertyGrid.Direction.DOWN:
			return "down"
		ScreenshotRoomPropertyGrid.Direction.LEFT:
			return "left"
		ScreenshotRoomPropertyGrid.Direction.RIGHT:
			return "right"
		_:
			return "unknown"

#endregion
