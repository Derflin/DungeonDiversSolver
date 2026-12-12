class_name ScreenshotAdaptiveBoundsDiagnosticExporter
extends RefCounted


#region Diagnostic Export

## Writes group, segment and candidate measurements for an adaptive bounds analysis.
## [param result] contains the measurements for one completed grid-analysis attempt.
## Does not modify evidence, selected proposals, or the user's working map.
static func export_report(result: ScreenshotGridResult) -> void:
	# Export available measurements even when color grouping or square fitting fails.
	# Empty data collections are written with headers for diagnostic completeness.
	if result == null:
		push_warning("Adaptive bounds diagnostics could not be exported: missing grid result.")
		return
	var folder: String = "user://import_diagnostics/adaptive_bounds"
	var absolute_folder: String = ProjectSettings.globalize_path(folder)
	if DirAccess.make_dir_recursive_absolute(absolute_folder) != OK:
		push_warning("Could not create adaptive bounds diagnostics directory: " + absolute_folder)
		return
	var stamp: String = Time.get_datetime_string_from_system().replace(":", "-")
	var base: String = "%s/adaptive_bounds_%s_%d" % [folder, stamp, Time.get_ticks_msec()]
	var group_rows: Array[PackedStringArray] = []
	var segment_rows: Array[PackedStringArray] = []
	var candidate_rows: Array[PackedStringArray] = []
	
	# Record adaptive group centers separately from the primary warm/red labels.
	for group in result.adaptive_color_groups:
		var center: Vector2 = group["center"]
		group_rows.append(PackedStringArray([
			str(int(group["group"])), str(int(group["segments"])),
			"%.4f" % center.x, "%.4f" % center.y,
		]))
	for segment in result.adaptive_color_segments:
		var feature: Vector2 = segment["feature"]
		segment_rows.append(PackedStringArray([
			"vertical" if bool(segment["vertical"]) else "horizontal",
			str(int(segment["line_index"])), str(int(segment["band_index"])),
			str(int(segment["group"])), "%.4f" % float(segment["weight"]),
			str(int(segment["samples"])), "%.4f" % feature.x, "%.4f" % feature.y,
		]))
	for candidate in result.adaptive_color_candidates:
		candidate_rows.append(PackedStringArray([
			str(int(candidate["left"])), str(int(candidate["top"])),
			str(int(candidate["cell_count"])), str(int(candidate["interior_group"])),
			"%.4f" % float(candidate["score"]),
			"%.4f" % float(candidate["interior_purity"]),
			"%.4f" % float(candidate["exterior_contrast"]),
			"%.4f" % float(candidate["paired_support"]),
		]))
	
	# Keep all diagnostic files in the importer diagnostics directory.
	var groups_ok: bool = _write_csv(base + "_groups.csv", PackedStringArray([
		"group", "segment_count", "center_green_over_red", "center_blue_over_red"
	]), group_rows)
	var segments_ok: bool = _write_csv(base + "_segments.csv", PackedStringArray([
		"orientation", "line_index", "band_index", "group", "weight",
		"sample_count", "green_over_red", "blue_over_red"
	]), segment_rows)
	var candidates_ok: bool = _write_csv(base + "_candidates.csv", PackedStringArray([
		"left", "top", "cell_count", "interior_group", "score",
		"interior_purity", "exterior_contrast", "paired_support"
	]), candidate_rows)
	if groups_ok and segments_ok and candidates_ok:
		print("Adaptive bounds diagnostics saved: " + ProjectSettings.globalize_path(base))
	else:
		push_warning("One or more adaptive bounds diagnostic CSV files could not be written.")


## Writes one CSV file using Godot's built-in escaping.
## [param path] is the output path within user://.
## [param headers] contains the first CSV row.
## [param rows] contains the subsequent measurement rows.
## Returns whether the file was successfully opened and written.
static func _write_csv(
	path: String, headers: PackedStringArray, rows: Array[PackedStringArray]
) -> bool:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_csv_line(headers)
	for row in rows:
		file.store_csv_line(row)
	file.close()
	return true

#endregion
