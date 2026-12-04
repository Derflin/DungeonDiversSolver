class_name ScreenshotEdgeDiagnosticExporter
extends RefCounted


# Read-only reports for completed occupancy and shared-edge observations.
# Pixel measurements and cell classifications are never recalculated here.
const OUTPUT_DIRECTORY: String = "user://import_diagnostics/edges"


#region Export

## Writes per-edge CSV and per-cell inspector text for the completed current grid.
## Returns the absolute file paths, or an empty dictionary when export fails.
static func export_reports(grid: ScreenshotCellGrid, screenshot_name: String) -> Dictionary:
	if grid == null or not grid.is_complete() or not grid.has_complete_shared_edges():
		push_warning("Shared-edge export requires a completed cell and edge analysis.")
		return {}
	if OS.has_feature("web"):
		push_warning("Automatic shared-edge diagnostic files are supported on desktop builds only.")
		return {}
	
	var output_directory: String = ProjectSettings.globalize_path(OUTPUT_DIRECTORY)
	if DirAccess.make_dir_recursive_absolute(output_directory) != OK:
		push_warning("Cannot create shared-edge diagnostic folder: %s" % output_directory)
		return {}
	
	# Identify every export by source image, attempt and wall-clock timestamp.
	var safe_name: String = _safe_file_stem(screenshot_name)
	var stamp: String = Time.get_datetime_string_from_system().replace(":", "-")
	var prefix: String = "%s_s%d_a%d_%s_%d" % [
		safe_name, grid.session_id, grid.attempt_id, stamp, Time.get_ticks_msec()
	]
	var edge_path: String = "%s/%s_edges.csv" % [OUTPUT_DIRECTORY, prefix]
	var cell_path: String = "%s/%s_cells.txt" % [OUTPUT_DIRECTORY, prefix]
	
	var edge_file: FileAccess = FileAccess.open(edge_path, FileAccess.WRITE)
	if edge_file == null:
		push_warning("Could not write shared-edge CSV: %s" % edge_path)
		return {}
	
	# Each shared edge appears in this CSV exactly once. A is the left/top
	# cell and B is the right/bottom cell. Rows and columns are 1-based.
	edge_file.store_csv_line(PackedStringArray([
		"axis", "a_row", "a_column", "b_row", "b_column",
		"a_occupancy", "b_occupancy", "state", "reason",
		"checked_relation", "checked_relation_reason",
		"band_geometry", "band_geometry_reason", "cell_span_px",
		"band_width_ratio", "spill_asymmetry",
		"sample_count", "valid_samples", "dark_band_samples",
		"bridge_candidate_samples", "ambiguous_dark_samples",
		"dark_band_fraction", "bridge_candidate_fraction",
		"mean_band_width_px", "mean_spill_a_px", "mean_spill_b_px",
		"mean_dark_threshold", "source_line_px",
		"source_span_start_px", "source_span_end_px",
		"foreground_profile_refined", "original_band_width_px",
		"original_spill_a_px", "original_spill_b_px",
		"original_band_geometry", "foreground_refinement_reason"
	]))
	var exported_edges: int = 0
	for cell in grid.get_cells():
		for edge in grid.get_shared_edges_for_cell(cell.map_cell):
			if edge.cell_a != cell.map_cell:
				continue
			var a: ScreenshotCellObservation = grid.get_cell(edge.cell_a)
			var b: ScreenshotCellObservation = grid.get_cell(edge.cell_b)
			var axis: String = "vertical" if edge.cell_a.y == edge.cell_b.y else "horizontal"
			edge_file.store_csv_line(PackedStringArray([
				axis,
				str(edge.cell_a.y + 1), str(edge.cell_a.x + 1),
				str(edge.cell_b.y + 1), str(edge.cell_b.x + 1),
				_occupancy_name(a), _occupancy_name(b),
				edge.get_state_label(), edge.reason,
				edge.get_checked_relation_label(), edge.checked_relation_reason,
				edge.get_band_geometry_label(), edge.band_geometry_reason,
				str(edge.grid_cell_span_px), str(edge.measured_band_width_ratio),
				str(edge.measured_spill_asymmetry),
				str(edge.sample_count), str(edge.valid_samples),
				str(edge.dark_band_samples), str(edge.bridge_candidate_samples),
				str(edge.ambiguous_dark_samples),
				str(edge.dark_band_fraction), str(edge.bridge_candidate_fraction),
				str(edge.mean_band_width_px), str(edge.mean_spill_a_px),
				str(edge.mean_spill_b_px), str(edge.mean_dark_threshold),
				str(edge.source_line_px), str(edge.source_span_start_px),
				str(edge.source_span_end_px),
				str(edge.profile_refined), str(edge.profile_initial_band_width_px),
				str(edge.profile_initial_spill_a_px), str(edge.profile_initial_spill_b_px),
				edge.profile_initial_geometry_label, edge.profile_refinement_reason
			]))
			exported_edges += 1
	edge_file.close()
	
	var cell_file: FileAccess = FileAccess.open(cell_path, FileAccess.WRITE)
	if cell_file == null:
		# Do not leave a misleading half-complete report pair on disk.
		DirAccess.remove_absolute(ProjectSettings.globalize_path(edge_path))
		push_warning("Could not write per-cell diagnostic report: %s" % cell_path)
		return {}
	cell_file.store_line("Screenshot: %s" % screenshot_name)
	cell_file.store_line("Logical map: %d columns x %d rows" % [grid.grid_size.x, grid.grid_size.y])
	cell_file.store_line("Measured-grid origin: %s" % str(grid.grid_origin))
	cell_file.store_line("Session: %d | Attempt: %d" % [grid.session_id, grid.attempt_id])
	cell_file.store_line("Shared-edge count: %d" % exported_edges)
	cell_file.store_line("Shared-edge states: %s" % str(grid.get_shared_edge_counts()))
	cell_file.store_line("Occupancy states: %s" % str(grid.get_occupancy_counts()))
	cell_file.store_line("NOTE: Raw width is measured. Wide shadow spill beside verified checked cells is an inferred category, not a pixel measurement.")
	for cell in grid.get_cells():
		cell_file.store_line("")
		cell_file.store_line("============================================================")
		cell_file.store_line(ScreenshotCellInspectionFormatter.format_cell(cell, grid))
	cell_file.close()
	
	var result: Dictionary = {
		"edge_path": ProjectSettings.globalize_path(edge_path),
		"cell_path": ProjectSettings.globalize_path(cell_path),
		"edges": exported_edges,
	}
	print("Saved screenshot shared-edge diagnostics: ", result)
	return result

#endregion


#region Labels

## Replaces path-sensitive characters while preserving a recognizable source name.
static func _safe_file_stem(source_name: String) -> String:
	var stem: String = source_name.get_file().get_basename()
	for character in [" ", ".", "/", "\\", ":", "*", "?", "\"", "<", ">", "|"]:
		stem = stem.replace(character, "_")
	return stem if not stem.is_empty() else "screenshot"


## Converts provisional occupancy results to stable machine-readable names.
static func _occupancy_name(cell: ScreenshotCellObservation) -> String:
	if cell == null:
		return "missing"
	match cell.occupancy:
		ScreenshotCellObservation.Occupancy.ROOM:
			return "room"
		ScreenshotCellObservation.Occupancy.EMPTY:
			return "empty"
		ScreenshotCellObservation.Occupancy.CHECKED_EMPTY:
			return "checked_empty"
		ScreenshotCellObservation.Occupancy.UNCERTAIN:
			return "uncertain"
		_:
			return "not_analyzed"

#endregion
