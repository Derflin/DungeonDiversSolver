class_name ScreenshotHudLocationDiagnosticExporter
extends RefCounted


# Optional, read-only inspection artifacts. Never alters the live map or settings.
const OUTPUT_DIRECTORY: String = "user://import_diagnostics/hud_locations"


#region Export

## Writes candidate rectangles and their original-image HUD crop for manual review.
## [param counters] is the current attempt's completed location-only result set.
## [param source] is the original screenshot with source-pixel coordinates.
## [param screenshot_name] identifies the input screenshot without requiring a path.
## Returns created file paths, or an empty dictionary when export fails.
static func export_report(
	counters: ScreenshotHudCounterSet, source: Image, screenshot_name: String
) -> Dictionary:
	if counters == null or source == null or source.is_empty() \
			or not counters.is_location_pass_complete() \
			or source.get_size() != counters.source_image_size:
		return {}
	var search: Rect2i = counters.get_location_search_region()
	if not search.has_area():
		return {}
	
	# Create a distinct screenshot/attempt output so repeats do not overwrite silently.
	var folder: String = ProjectSettings.globalize_path(OUTPUT_DIRECTORY)
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return {}
	var safe_name: String = screenshot_name.get_file().get_basename().validate_filename()
	var basename: String = "%s_session_%d_attempt_%d" % [
		safe_name, counters.session_id, counters.attempt_id
	]
	var png_path: String = OUTPUT_DIRECTORY.path_join(basename + "_locations.png")
	var json_path: String = OUTPUT_DIRECTORY.path_join(basename + "_locations.json")
	
	# Mark image coordinates only; never rescale the source before recording boxes.
	var cropped: Image = source.get_region(search)
	var rows: Array[Dictionary] = []
	for location in counters.get_locations():
		var slash: Rect2i = location.slash_rect
		var counter: Rect2i = location.counter_rect
		# Distinguish partially inferred rows from directly measured slash components.
		var inferred: bool = location.evidence.get("geometry_rule", "") == "PARTIAL_SLASH_ROW_ALIGNMENT"
		_draw_frame(
			cropped, Rect2i(counter.position - search.position, counter.size),
			Color.ORANGE if inferred else Color.YELLOW
		)
		_draw_frame(
			cropped, Rect2i(slash.position - search.position, slash.size),
			Color.CYAN if inferred else Color.MAGENTA
		)
		rows.append({
			"slash_rect": _rect_values(slash),
			"counter_rect": _rect_values(counter),
			"icon_rect": _rect_values(location.icon_rect),
			"text_rect": _rect_values(location.text_rect),
			"left_glyph": location.has_left_glyph,
			"right_glyph": location.has_right_glyph,
			"heuristic_score": location.heuristic_score,
			"evidence": location.evidence.duplicate(true),
		})
	
	# The JSON remains the source of exact rectangles and incomplete observations.
	var summary: Dictionary = {
		"session_id": counters.session_id,
		"attempt_id": counters.attempt_id,
		"source_size": [counters.source_image_size.x, counters.source_image_size.y],
		"search_region": _rect_values(search),
		"location_status": counters.get_location_status(),
		"location_count": rows.size(),
		"numeric_recognition_performed": false,
		"secret_kind_recognition_performed": false,
		"locations": rows,
	}
	var file: FileAccess = FileAccess.open(json_path, FileAccess.WRITE)
	if file == null:
		return {}
	file.store_string(JSON.stringify(summary, "\t"))
	file.close()
	if cropped.save_png(png_path) != OK:
		return {}
	return {"json": json_path, "image": png_path}


## Converts one original-image rectangle into JSON-safe integer fields.
## [param rect] is a source-pixel rectangle.
static func _rect_values(rect: Rect2i) -> Dictionary:
	return {"x": rect.position.x, "y": rect.position.y, "width": rect.size.x, "height": rect.size.y}


## Draws a thin, clipped rectangular frame in the optional diagnostic image.
## [param image] is the independent cropped image to modify.
## [param rect] is a rectangle relative to that crop.
## [param color] is a diagnostic frame color.
static func _draw_frame(image: Image, rect: Rect2i, color: Color) -> void:
	var clipped: Rect2i = rect.intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	if not clipped.has_area():
		return
	
	# Only the image copy is modified, and all drawing stays within its bounds.
	for x in range(clipped.position.x, clipped.end.x):
		image.set_pixel(x, clipped.position.y, color)
		image.set_pixel(x, clipped.end.y - 1, color)
	for y in range(clipped.position.y, clipped.end.y):
		image.set_pixel(clipped.position.x, y, color)
		image.set_pixel(clipped.end.x - 1, y, color)

#endregion
