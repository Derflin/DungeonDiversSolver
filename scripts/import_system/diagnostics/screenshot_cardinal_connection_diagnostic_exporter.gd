class_name ScreenshotCardinalConnectionDiagnosticExporter
extends RefCounted


# Read-only reports for completed cardinal room-to-room connection observations.
const OUTPUT_DIRECTORY: String = "user://import_diagnostics/cardinal_connections"


#region Export

## Writes one row per room boundary and one row per measured cross-section.
## Returns absolute output paths, or an empty dictionary when an export fails.
static func export_reports(properties: ScreenshotRoomPropertyGrid, screenshot_name: String) -> Dictionary:
	if properties == null or not properties.has_complete_cardinal_connections():
		push_warning("Cardinal connection diagnostics require completed cardinal observations.")
		return {}
	
	var grid: ScreenshotCellGrid = properties.get_cell_grid()
	if grid == null or not properties.matches_cell_grid(grid):
		push_warning("Cardinal connection observations do not match a completed cell grid.")
		return {}
	if OS.has_feature("web"):
		push_warning("Automatic cardinal diagnostic files are supported on desktop builds only.")
		return {}
	
	var output_directory: String = ProjectSettings.globalize_path(OUTPUT_DIRECTORY)
	if DirAccess.make_dir_recursive_absolute(output_directory) != OK:
		push_warning("Cannot create cardinal connection diagnostic directory: %s" % output_directory)
		return {}
	
	# Identify reports by screenshot and processing attempt without overwriting old runs.
	var safe_name: String = _safe_file_stem(screenshot_name)
	var stamp: String = Time.get_datetime_string_from_system().replace(":", "-")
	var prefix: String = "%s_s%d_a%d_%s_%d" % [
		safe_name, properties.session_id, properties.attempt_id, stamp, Time.get_ticks_msec()
	]
	var edges_path: String = "%s/%s_cardinal_edges.csv" % [OUTPUT_DIRECTORY, prefix]
	var slices_path: String = "%s/%s_cardinal_slices.csv" % [OUTPUT_DIRECTORY, prefix]
	var json_path: String = "%s/%s_cardinal_details.json" % [OUTPUT_DIRECTORY, prefix]
	
	var edge_file: FileAccess = FileAccess.open(edges_path, FileAccess.WRITE)
	if edge_file == null:
		push_warning("Could not create cardinal edge report: %s" % edges_path)
		return {}
	var slice_file: FileAccess = FileAccess.open(slices_path, FileAccess.WRITE)
	if slice_file == null:
		edge_file.close()
		_remove_file(edges_path)
		push_warning("Could not create cardinal sample report: %s" % slices_path)
		return {}
	var json_file: FileAccess = FileAccess.open(json_path, FileAccess.WRITE)
	if json_file == null:
		edge_file.close()
		slice_file.close()
		_remove_file(edges_path)
		_remove_file(slices_path)
		push_warning("Could not create cardinal JSON report: %s" % json_path)
		return {}
	
	edge_file.store_csv_line(PackedStringArray([
		"a_row", "a_column", "b_row", "b_column", "direction", "state",
		"reason", "confidence", "grid_line_px", "span_start_px", "span_end_px",
		"cell_span_px", "valid_slices", "divider_slices", "bridge_slices",
		"ambiguous_slices", "shifted_band_slices", "mean_band_luma",
		"mean_band_contrast", "previous_edge_state", "previous_edge_geometry"
	]))
	slice_file.store_csv_line(PackedStringArray([
		"a_row", "a_column", "b_row", "b_column", "direction", "state",
		"slice_index", "fraction", "kind", "center_luma", "band_luma",
		"band_shift_px", "far_a_luma", "near_a_luma", "far_b_luma",
		"near_b_luma", "side_a_contrast", "side_b_contrast",
		"divider_candidate", "bridge_candidate"
	]))
	
	var counts: Dictionary = {"present": 0, "absent": 0, "uncertain": 0, "not_analyzed": 0}
	var rows: Array[Dictionary] = []
	var pairs: Array[ScreenshotRoomPropertyResult] = properties.get_cardinal_connections()
	for pair in pairs:
		var state_label: String = _state_name(pair.state)
		counts[state_label] = int(counts[state_label]) + 1
		var direction_label: String = _direction_name(pair.direction_from_a)
		var evidence: Dictionary = pair.evidence.duplicate(true)
		var reason: String = str(evidence.get("reason", ""))
		var coordinates: PackedStringArray = PackedStringArray([
			str(pair.cell_a.y + 1), str(pair.cell_a.x + 1),
			str(pair.cell_b.y + 1), str(pair.cell_b.x + 1),
			direction_label, state_label
		])
		var edge_fields: PackedStringArray = coordinates.duplicate()
		edge_fields.append_array(PackedStringArray([
			reason, str(pair.confidence), str(evidence.get("grid_line_px", "")),
			str(evidence.get("span_start_px", "")), str(evidence.get("span_end_px", "")),
			str(evidence.get("cell_span_px", "")), str(evidence.get("valid_slices", "")),
			str(evidence.get("divider_slices", "")), str(evidence.get("bridge_slices", "")),
			str(evidence.get("ambiguous_slices", "")), str(evidence.get("shifted_band_slices", "")),
			str(evidence.get("mean_band_luma", "")), str(evidence.get("mean_band_contrast", "")),
			str(evidence.get("previous_edge_state", "")),
			str(evidence.get("previous_edge_geometry", ""))
		]))
		edge_file.store_csv_line(edge_fields)
		
		var slice_profiles: Array = evidence.get("slice_profiles", []) as Array
		for slice_index in range(slice_profiles.size()):
			var sample: Dictionary = slice_profiles[slice_index] as Dictionary
			var slice_fields: PackedStringArray = coordinates.duplicate()
			slice_fields.append_array(PackedStringArray([
				str(slice_index), str(sample.get("fraction", "")), str(sample.get("kind", "")),
				str(sample.get("center_luma", "")), str(sample.get("band_luma", "")),
				str(sample.get("band_shift_px", "")), str(sample.get("far_a_luma", "")),
				str(sample.get("near_a_luma", "")), str(sample.get("far_b_luma", "")),
				str(sample.get("near_b_luma", "")), str(sample.get("side_a_contrast", "")),
				str(sample.get("side_b_contrast", "")),
				str(sample.get("divider_candidate", "")),
				str(sample.get("bridge_candidate", ""))
			]))
			slice_file.store_csv_line(slice_fields)
		
		var first: ScreenshotCellObservation = grid.get_cell(pair.cell_a)
		var second: ScreenshotCellObservation = grid.get_cell(pair.cell_b)
		rows.append({
			"a_row": pair.cell_a.y + 1,
			"a_column": pair.cell_a.x + 1,
			"b_row": pair.cell_b.y + 1,
			"b_column": pair.cell_b.x + 1,
			"direction": direction_label,
			"state": state_label,
			"confidence": pair.confidence,
			"source_rect_a": _rect_to_dictionary(first.source_rect_px) if first != null else {},
			"source_rect_b": _rect_to_dictionary(second.source_rect_px) if second != null else {},
			"evidence": evidence,
		})
	
	# Keep all numeric evidence unchanged, including earlier edge labels.
	json_file.store_string(JSON.stringify({
		"screenshot": screenshot_name,
		"session_id": properties.session_id,
		"attempt_id": properties.attempt_id,
		"grid_size": {"columns": grid.grid_size.x, "rows": grid.grid_size.y},
		"source_image_size": {"width": grid.source_image_size.x, "height": grid.source_image_size.y},
		"counts": counts,
		"connections": rows,
	}, "\t"))
	edge_file.close()
	slice_file.close()
	json_file.close()
	
	var result: Dictionary = {
		"edges_path": ProjectSettings.globalize_path(edges_path),
		"slices_path": ProjectSettings.globalize_path(slices_path),
		"json_path": ProjectSettings.globalize_path(json_path),
		"connections": pairs.size(),
	}
	print("Saved cardinal connection diagnostics: ", result)
	return result

#endregion


#region Formatting

## Names direction results without relying on enum index values in exported files.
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


## Distinguishes the canonical horizontal and vertical pair orientations.
static func _direction_name(direction: int) -> String:
	if direction == ScreenshotRoomPropertyGrid.Direction.RIGHT:
		return "right"
	if direction == ScreenshotRoomPropertyGrid.Direction.DOWN:
		return "down"
	return "unsupported"


## Exports source-cell geometry in the image's original pixel coordinates.
static func _rect_to_dictionary(rect: Rect2) -> Dictionary:
	return {"x": rect.position.x, "y": rect.position.y,
		"width": rect.size.x, "height": rect.size.y}


## Removes characters that are invalid or ambiguous in diagnostic filenames.
static func _safe_file_stem(source_name: String) -> String:
	var stem: String = source_name.get_file().get_basename()
	for character in [" ", ".", "/", "\\", ":", "*", "?", "\"", "<", ">", "|"]:
		stem = stem.replace(character, "_")
	return stem if not stem.is_empty() else "screenshot"


## Removes an incomplete report if a subsequent output file could not be opened.
static func _remove_file(path: String) -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

#endregion
