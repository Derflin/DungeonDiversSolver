class_name ScreenshotRoomTypeDiagnosticExporter
extends RefCounted


# Read-only candidate reports support manual comparison with labeled screenshots.
const OUTPUT_DIRECTORY: String = "user://import_diagnostics/room_types"


#region Export

## Writes cell evidence and the full ranked candidate lists for one completed attempt.
## [param types] contains the room-only visual observations from the current attempt.
## [param properties] is the same completed structural result grid used by [param types].
## [param screenshot_name] identifies the original image in the report filenames and rows.
## Returns absolute output paths or an empty dictionary when exporting fails.
static func export_reports(
	types: ScreenshotRoomTypeGrid, properties: ScreenshotRoomPropertyGrid,
	screenshot_name: String
) -> Dictionary:
	# Require the completed visual result and its exact structural source snapshot.
	if types == null or properties == null or not properties.is_complete() \
			or not types.matches_room_properties(properties):
		push_warning("Room-type diagnostic export requires matching completed room properties.")
		return {}
	var grid: ScreenshotCellGrid = properties.get_cell_grid()
	if grid == null or not grid.is_complete():
		push_warning("Room-type diagnostic export requires a completed cell grid.")
		return {}
	if OS.has_feature("web"):
		push_warning("Room-type diagnostic export currently supports desktop builds only.")
		return {}
	
	# Create unique per-attempt filenames without overwriting earlier labeled data.
	var directory: String = ProjectSettings.globalize_path(OUTPUT_DIRECTORY)
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		push_warning("Cannot create room-type diagnostic folder: %s" % directory)
		return {}
	var prefix: String = "%s_s%d_a%d_%s_%d" % [
		_safe_file_stem(screenshot_name), types.session_id, types.attempt_id,
		Time.get_datetime_string_from_system().replace(":", "-"), Time.get_ticks_msec()
	]
	var cells_path: String = "%s/%s_cells.csv" % [OUTPUT_DIRECTORY, prefix]
	var candidates_path: String = "%s/%s_candidates.csv" % [OUTPUT_DIRECTORY, prefix]
	var summary_path: String = "%s/%s_summary.json" % [OUTPUT_DIRECTORY, prefix]
	
	# Open both CSV destinations before writing any observations.
	var cells_file: FileAccess = FileAccess.open(cells_path, FileAccess.WRITE)
	if cells_file == null:
		push_warning("Cannot write room-type cell diagnostics: %s" % cells_path)
		return {}
	var candidates_file: FileAccess = FileAccess.open(candidates_path, FileAccess.WRITE)
	if candidates_file == null:
		cells_file.close()
		push_warning("Cannot write room-type candidate diagnostics: %s" % candidates_path)
		return {}
	_write_cells_header(cells_file)
	_write_candidates_header(candidates_file)
	
	# Include every logical cell so labeling can also reveal missing room detections.
	var occupancy_counts: Dictionary = {}
	var signature_counts: Dictionary = {}
	var type_decision_counts: Dictionary = {}
	var candidate_rows: int = 0
	var room_rows: int = 0
	for cell: ScreenshotCellObservation in grid.get_cells():
		var room: ScreenshotRoomTypeResult = types.get_result(cell.map_cell)
		var evidence: Dictionary = room.evidence if room != null else {}
		var occupancy: String = _occupancy_name(cell.occupancy)
		occupancy_counts[occupancy] = int(occupancy_counts.get(occupancy, 0)) + 1
		var signature: String = str(evidence.get("secret_signature_state", "NO_ROOM_RESULT"))
		if room != null:
			# Count the accepted and unresolved outcomes without rerunning recognition.
			room_rows += 1
			signature_counts[signature] = int(signature_counts.get(signature, 0)) + 1
			var state_label: String = room.get_state_label()
			type_decision_counts[state_label] = int(type_decision_counts.get(state_label, 0)) + 1
			candidate_rows += _write_candidate_rows(
				candidates_file, screenshot_name, cell, "SECRET",
				evidence.get("secret_candidate_all", [])
			)
			candidate_rows += _write_candidate_rows(
				candidates_file, screenshot_name, cell, "SPECIAL",
				evidence.get("special_candidate_all", [])
			)
		_write_cell_row(cells_file, screenshot_name, cell, room, types)
	cells_file.close()
	candidates_file.close()
	
	# Save a compact provenance summary without mixing in user-supplied ground truth.
	var summary: Dictionary = {
		"format_version": 7,
		"error_icon_matcher": "Independent animated Error icon D4 foreground comparison, reconciled with background evidence",
		"error_background_matcher": "Catalog-derived Error palette and optional D4-transformed animated background shapes; diagnostic only",
		"screenshot": screenshot_name,
		"session_id": types.session_id,
		"attempt_id": types.attempt_id,
		"source_image_size": [grid.source_image_size.x, grid.source_image_size.y],
		"map_size": [grid.grid_size.x, grid.grid_size.y],
		"measured_grid_origin": [grid.grid_origin.x, grid.grid_origin.y],
		"cell_rows": grid.get_cell_count(),
		"occupied_room_rows": room_rows,
		"candidate_rows": candidate_rows,
		"occupancy_counts": occupancy_counts,
		"secret_signature_counts": signature_counts,
		"room_type_decision_counts": type_decision_counts,
		"candidate_scores_comparable_across_families": false,
		"special_matcher": "Silhouette plus exposure-adjusted icon luminance pattern, diagnostic only",
		"secret_matcher": "Static reference ranking with targeted red accents and glyph-aligned or glyph-only icon evidence; diagnostic only",
		"secret_glyph_matcher": "Common/Error shared question-mark geometry including raised-icon alignment; diagnostic only",
	}
	var summary_file: FileAccess = FileAccess.open(summary_path, FileAccess.WRITE)
	if summary_file == null:
		push_warning("Cannot write room-type diagnostic summary: %s" % summary_path)
		return {}
	summary_file.store_string(JSON.stringify(summary, "\t") + "\n")
	summary_file.close()
	
	# Return native desktop paths for convenient retrieval of manual-analysis reports.
	var exported: Dictionary = {
		"cells_path": ProjectSettings.globalize_path(cells_path),
		"candidates_path": ProjectSettings.globalize_path(candidates_path),
		"summary_path": ProjectSettings.globalize_path(summary_path),
		"cell_count": grid.get_cell_count(),
		"candidate_count": candidate_rows,
	}
	print("Saved screenshot room-type diagnostics: ", exported)
	return exported

#endregion


#region CSV Tables

## Writes a row for every map cell with empty columns for manual ground-truth labels.
## [param file] is the opened destination for cell-level measurements.
static func _write_cells_header(file: FileAccess) -> void:
	file.store_csv_line(PackedStringArray([
		"screenshot", "map_row", "map_column", "measured_row", "measured_column",
		"visibility", "visible_fraction", "occupancy", "occupancy_reason",
		"expected_category", "expected_type", "label_notes",
		"type_state", "accepted_type_kind", "decision_score", "decision_rule", "decision_reason",
		"secret_restriction", "secret_pattern_state", "secret_pattern_score",
		"secret_pattern_contrast", "secret_pattern_noise_ratio",
		"secret_candidates_state", "secret_best_type", "secret_best_score", "secret_margin",
		"special_candidates_state", "special_best_type", "special_best_score", "special_margin",
		"source_x", "source_y", "source_width", "source_height",
		"secret_glyph_state", "secret_glyph_score", "secret_glyph_shift_x",
		"secret_glyph_shift_y", "secret_glyph_reference",
		"error_background_state", "error_background_color_coverage",
		"error_background_color_hits", "error_background_template_score",
		"error_background_template_frame", "error_background_template_orientation",
		"error_background_template_shift_x", "error_background_template_shift_y",
		"error_icon_state", "error_icon_score", "error_icon_white_score",
		"error_icon_dark_score", "error_icon_frame", "error_icon_orientation",
		"error_icon_shift_x", "error_icon_shift_y", "error_icon_reason",
	]))


## Writes one row for each resource candidate in both independent ranking families.
## [param file] is the opened candidate destination.
static func _write_candidates_header(file: FileAccess) -> void:
	file.store_csv_line(PackedStringArray([
		"screenshot", "map_row", "map_column", "family", "rank",
		"kind", "type_name", "score", "gap_from_best",
		"silhouette_score", "luminance_pattern_score",
		"legacy_score", "accent_score",
		"comparison_mode", "icon_score", "unshifted_score",
	]))


## Records one cell's known evidence without generating any new classification.
## [param file] is the opened cell-report destination.
## [param screenshot_name] is the source filename shared by all report rows.
## [param cell] contains occupancy, visibility and canonical source coordinates.
## [param room] holds optional type evidence only for occupied rooms.
## [param types] supplies confirmed structural secret restrictions.
static func _write_cell_row(
	file: FileAccess, screenshot_name: String, cell: ScreenshotCellObservation,
	room: ScreenshotRoomTypeResult, types: ScreenshotRoomTypeGrid
) -> void:
	# Read existing evidence only; non-room cells must not be assigned candidate values.
	var evidence: Dictionary = room.evidence if room != null else {}
	var secret_candidates: Array = evidence.get("secret_candidate_all", [])
	var special_candidates: Array = evidence.get("special_candidate_all", [])
	var restriction: int = types.get_secret_restriction(cell.map_cell) if room != null else -1
	var rect: Rect2 = cell.source_rect_px
	
	# Only accepted special and secret results have a meaningful catalog kind.
	var accepted_kind: String = ""
	if room != null:
		if room.state == ScreenshotRoomTypeResult.State.SPECIAL:
			accepted_kind = str(room.special_kind)
		elif room.state == ScreenshotRoomTypeResult.State.SECRET:
			accepted_kind = str(room.secret_kind)
	file.store_csv_line(PackedStringArray([
		screenshot_name, str(cell.map_cell.y + 1), str(cell.map_cell.x + 1),
		str(cell.measured_grid_cell.y + 1), str(cell.measured_grid_cell.x + 1),
		_visibility_name(cell.visibility), str(cell.visible_area_ratio),
		_occupancy_name(cell.occupancy), str(cell.occupancy_evidence.get("reason", "")),
		"", "", "",
		room.get_state_label() if room != null else "NO_ROOM_RESULT",
		accepted_kind,
		str(room.confidence) if room != null and room.state != ScreenshotRoomTypeResult.State.NOT_ANALYZED else "",
		str(evidence.get("type_decision_rule", "")),
		str(evidence.get("type_decision_reason", "")),
		_restriction_name(restriction),
		str(evidence.get("secret_signature_state", "")),
		_number_or_empty(evidence, "secret_signature_score"),
		_number_or_empty(evidence, "secret_signature_contrast"),
		_number_or_empty(evidence, "secret_signature_noise_ratio"),
		str(evidence.get("secret_candidate_state", "")),
		_best_name(secret_candidates), _number_or_empty(evidence, "secret_candidate_score"),
		_number_or_empty(evidence, "secret_candidate_margin"),
		str(evidence.get("special_candidate_state", "")),
		_best_name(special_candidates), _number_or_empty(evidence, "special_candidate_score"),
		_number_or_empty(evidence, "special_candidate_margin"),
		str(rect.position.x), str(rect.position.y), str(rect.size.x), str(rect.size.y),
		str(evidence.get("secret_glyph_state", "")),
		_number_or_empty(evidence, "secret_glyph_score"),
		_number_or_empty(evidence, "secret_glyph_shift_x"),
		_number_or_empty(evidence, "secret_glyph_shift_y"),
		str(evidence.get("secret_glyph_reference", "")),
		str(evidence.get("error_background_state", "")),
		_number_or_empty(evidence, "error_background_color_coverage"),
		_number_or_empty(evidence, "error_background_color_hits"),
		_number_or_empty(evidence, "error_background_template_score"),
		_number_or_empty(evidence, "error_background_template_frame"),
		str(evidence.get("error_background_template_orientation", "")),
		_number_or_empty(evidence, "error_background_template_shift_x"),
		_number_or_empty(evidence, "error_background_template_shift_y"),
		str(evidence.get("error_icon_state", "")),
		_number_or_empty(evidence, "error_icon_score"),
		_number_or_empty(evidence, "error_icon_white_score"),
		_number_or_empty(evidence, "error_icon_dark_score"),
		_number_or_empty(evidence, "error_icon_frame"),
		str(evidence.get("error_icon_orientation", "")),
		_number_or_empty(evidence, "error_icon_shift_x"),
		_number_or_empty(evidence, "error_icon_shift_y"),
		str(evidence.get("error_icon_reason", "")),
	]))


## Writes all ranked candidates for one room and one independently scored family.
## [param file] is the opened candidate-report destination.
## [param screenshot_name] identifies the source screenshot.
## [param cell] identifies the occupied map position.
## [param family] is SECRET or SPECIAL, whose scores must not be compared directly.
## [param candidates] is the stored complete, best-first candidate list.
## Returns the number of CSV rows written.
static func _write_candidate_rows(
	file: FileAccess, screenshot_name: String, cell: ScreenshotCellObservation,
	family: String, candidates: Array
) -> int:
	# The stored full lists preserve low-ranked true types for later calibration.
	if candidates.is_empty():
		return 0
	var first: Dictionary = candidates[0]
	var best: float = float(first.get("score", 0.0))
	for index in range(candidates.size()):
		var candidate: Dictionary = candidates[index]
		var score: float = float(candidate.get("score", 0.0))
		# Keep component columns blank for secret types, which use another scoring model.
		file.store_csv_line(PackedStringArray([
			screenshot_name, str(cell.map_cell.y + 1), str(cell.map_cell.x + 1),
			family, str(index + 1), str(candidate.get("kind", -1)),
			str(candidate.get("name", "")), str(score), str(best - score),
			str(candidate.get("silhouette_score", "")) if family == "SPECIAL" else "",
			str(candidate.get("luminance_pattern_score", "")) if family == "SPECIAL" else "",
			str(candidate.get("legacy_score", "")) if family == "SECRET" else "",
			str(candidate.get("accent_score", "")) if family == "SECRET" else "",
			str(candidate.get("comparison_mode", "")) if family == "SECRET" else "",
			str(candidate.get("icon_score", "")) if family == "SECRET" else "",
			str(candidate.get("unshifted_score", "")) if family == "SECRET" else "",
		]))
	return candidates.size()

#endregion


#region Text Formatting

## Creates a safe report prefix without relying on the source file extension.
## [param source_name] may contain an original screenshot path or filename.
static func _safe_file_stem(source_name: String) -> String:
	var stem: String = source_name.get_file().get_basename()
	for character in [" ", ".", "/", "\\", ":", "*", "?", "\"", "<", ">", "|"]:
		stem = stem.replace(character, "_")
	return stem if not stem.is_empty() else "screenshot"


## Converts known visibility states into stable report text.
## [param value] is the stored cell visibility enum.
static func _visibility_name(value: int) -> String:
	match value:
		ScreenshotCellObservation.Visibility.FULLY_VISIBLE:
			return "FULLY_VISIBLE"
		ScreenshotCellObservation.Visibility.PARTIALLY_VISIBLE:
			return "PARTIALLY_VISIBLE"
		_:
			return "NOT_VISIBLE"


## Converts occupancy states without changing their meaning or confidence.
## [param value] is the stored cell occupancy enum.
static func _occupancy_name(value: int) -> String:
	match value:
		ScreenshotCellObservation.Occupancy.ROOM:
			return "ROOM"
		ScreenshotCellObservation.Occupancy.EMPTY:
			return "EMPTY"
		ScreenshotCellObservation.Occupancy.CHECKED_EMPTY:
			return "CHECKED_EMPTY"
		ScreenshotCellObservation.Occupancy.UNCERTAIN:
			return "UNCERTAIN"
		_:
			return "NOT_ANALYZED"


## Returns a readable confirmed-structure exclusion, or unavailable for non-rooms.
## [param value] is the restriction bit field from the room-type grid.
static func _restriction_name(value: int) -> String:
	match value:
		ScreenshotRoomTypeGrid.SecretRestriction.NONE:
			return "ALLOWED"
		ScreenshotRoomTypeGrid.SecretRestriction.CONNECTION:
			return "CONNECTION"
		ScreenshotRoomTypeGrid.SecretRestriction.BARRICADE:
			return "BARRICADE"
		ScreenshotRoomTypeGrid.SecretRestriction.CONNECTION_AND_BARRICADE:
			return "CONNECTION_AND_BARRICADE"
		_:
			return "NOT_APPLICABLE"


## Extracts the top candidate name from a ranked list without guessing a type.
## [param candidates] contains existing ranked resource dictionaries.
static func _best_name(candidates: Array) -> String:
	if candidates.is_empty():
		return ""
	var first: Dictionary = candidates[0]
	return str(first.get("name", ""))


## Emits a blank cell for unavailable measurements instead of fabricating zeroes.
## [param evidence] is the stored diagnostic dictionary for one room.
## [param key] is the name of a numeric measurement, when available.
static func _number_or_empty(evidence: Dictionary, key: String) -> String:
	return str(evidence[key]) if evidence.has(key) else ""

#endregion
