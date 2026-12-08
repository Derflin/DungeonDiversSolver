class_name ScreenshotHudNumericDiagnosticExporter
extends RefCounted


# Optional original-image evidence, retained only when explicitly enabled.
const OUTPUT_DIRECTORY: String = "user://import_diagnostics/hud_numbers"


#region Export

## Exports one source-image crop and a JSON table of numeric-only observations.
## [param counters] owns the completed numeric pass and matching source geometry.
## [param source] is the original screenshot, not a rescaled preview.
## [param screenshot_name] identifies the input screenshot for manual inspection.
## Returns created file paths, or an empty dictionary when export fails.
static func export_report(
	counters: ScreenshotHudCounterSet, source: Image, screenshot_name: String
) -> Dictionary:
	if counters == null or source == null or source.is_empty() \
			or not counters.is_numeric_pass_complete() \
			or source.get_size() != counters.source_image_size:
		return {}
	var search: Rect2i = counters.get_location_search_region()
	if not search.has_area():
		return {}
	
	# Export each attempt independently and preserve all current observation states.
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIRECTORY)) != OK:
		return {}
	var safe_name: String = screenshot_name.get_file().get_basename().validate_filename()
	var basename: String = "%s_session_%d_attempt_%d" % [
		safe_name, counters.session_id, counters.attempt_id
	]
	var json_path: String = OUTPUT_DIRECTORY.path_join(basename + "_numbers.json")
	var png_path: String = OUTPUT_DIRECTORY.path_join(basename + "_numbers.png")
	var cropped: Image = source.get_region(search)
	var rows: Array[Dictionary] = []
	var index: int = 0
	for reading in counters.get_numeric_readings():
		index += 1
		# Green frames are readable Y; orange frames are unknown Y.
		var tint: Color = Color.GREEN if reading.has_readable_maximum() else Color.ORANGE
		if reading.maximum_rect.has_area():
			_draw_frame(cropped, Rect2i(
				reading.maximum_rect.position - search.position, reading.maximum_rect.size
			), tint)
		if reading.current_rect.has_area():
			_draw_frame(cropped, Rect2i(
				reading.current_rect.position - search.position, reading.current_rect.size
			), Color.CYAN)
		rows.append({
			"ordinal": index,
			"status": reading.get_state_label(),
			"x_current": reading.current_count,
			"y_maximum": reading.maximum_count,
			"kind_recognized": false,
			"maximum_is_observed_not_applied": reading.has_readable_maximum(),
			"score_not_probability": reading.score,
			"source_slash_rect": _rect_values(reading.location.slash_rect),
			"source_current_rect": _rect_values(reading.current_rect),
			"source_maximum_rect": _rect_values(reading.maximum_rect),
			"geometry_rule": reading.location.evidence.get("geometry_rule", ""),
			"left_glyph": reading.location.has_left_glyph,
			"right_glyph": reading.location.has_right_glyph,
			"current_evidence": _side_evidence(reading.evidence.get("current", {})),
			"maximum_evidence": _side_evidence(reading.evidence.get("maximum", {})),
		})
	
	# Numeric completion is independent of kind recognition or import application.
	var summary: Dictionary = {
		"session_id": counters.session_id,
		"attempt_id": counters.attempt_id,
		"source_size": [counters.source_image_size.x, counters.source_image_size.y],
		"search_region": _rect_values(search),
		"location_count": counters.get_locations().size(),
		"numeric_readings": rows.size(),
		"numeric_pass_complete": true,
		"secret_kind_recognition_performed": false,
		"settings_applied": false,
		"counters": rows,
	}
	var file: FileAccess = FileAccess.open(json_path, FileAccess.WRITE)
	if file == null:
		return {}
	file.store_string(JSON.stringify(summary, "\t"))
	file.close()
	if cropped.save_png(png_path) != OK:
		return {}
	return {"json": json_path, "image": png_path}


## Serializes one side's slot evidence without stringifying Godot rectangle objects.
## [param side] is the numeric reader's current or maximum evidence dictionary.
static func _side_evidence(side: Dictionary) -> Dictionary:
	var evidence: Dictionary = {
		"status": side.get("status", "UNKNOWN"),
		"value": side.get("value", -1),
		"score": side.get("score", 0.0),
		"sample_rect": _rect_values(side.get("sample_rect", Rect2i())),
		"tiles": side.get("tiles", []).duplicate(true),
	}
	
	# Optional recovery metadata distinguishes changed sampling from normal glyph reads.
	if side.has("match_basis"):
		evidence["match_basis"] = side["match_basis"]
	if side.has("measured_slash_height"):
		evidence["measured_slash_height"] = side["measured_slash_height"]
	if side.has("nominal_slash_height"):
		evidence["nominal_slash_height"] = side["nominal_slash_height"]
	return evidence


## Converts one original-image rectangle to JSON-safe coordinates.
## [param rect] is a source-pixel rectangle that may be empty when unsupported.
static func _rect_values(rect: Rect2i) -> Dictionary:
	return {"x": rect.position.x, "y": rect.position.y, "width": rect.size.x, "height": rect.size.y}


## Draws a thin, clipped diagnostic border only into the detached export image.
## [param image] is the separately cropped screenshot image.
## [param rect] is the candidate rectangle relative to that crop.
## [param color] indicates whether the corresponding value was legible.
static func _draw_frame(image: Image, rect: Rect2i, color: Color) -> void:
	var clipped: Rect2i = rect.intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	if not clipped.has_area():
		return
	
	# Never write outside the crop; the import's retained screenshot is untouched.
	for x in range(clipped.position.x, clipped.end.x):
		image.set_pixel(x, clipped.position.y, color)
		image.set_pixel(x, clipped.end.y - 1, color)
	for y in range(clipped.position.y, clipped.end.y):
		image.set_pixel(clipped.position.x, y, color)
		image.set_pixel(clipped.end.x - 1, y, color)

#endregion
