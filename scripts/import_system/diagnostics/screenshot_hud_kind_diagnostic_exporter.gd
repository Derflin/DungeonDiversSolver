class_name ScreenshotHudKindDiagnosticExporter
extends RefCounted


# Optional review evidence; neither the PNG nor JSON changes the imported session.
const OUTPUT_DIRECTORY: String = "user://import_diagnostics/hud_kinds"


#region Export

## Writes accepted/uncertain icon rectangles and their ranked catalog matches.
## [param counters] contains finalized attempt-owned numeric and kind observations.
## [param source] is the original screenshot; it is never modified.
## [param screenshot_name] names this independent manual inspection export.
## Returns the JSON/PNG file paths or an empty dictionary when export fails.
static func export_report(
	counters: ScreenshotHudCounterSet, source: Image, screenshot_name: String
) -> Dictionary:
	if counters == null or source == null or source.is_empty() \
			or not counters.is_complete() or source.get_size() != counters.source_image_size:
		return {}
	var search: Rect2i = counters.get_location_search_region()
	if not search.has_area():
		return {}
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIRECTORY)) != OK:
		return {}
	
	# Keep recognized icon rectangles separate from historical 5B estimates.
	var basename: String = "%s_session_%d_attempt_%d" % [
		screenshot_name.get_file().get_basename().validate_filename(),
		counters.session_id, counters.attempt_id
	]
	var json_path: String = OUTPUT_DIRECTORY.path_join(basename + "_kinds.json")
	var png_path: String = OUTPUT_DIRECTORY.path_join(basename + "_kinds.png")
	var cropped: Image = source.get_region(search)
	var rows: Array[Dictionary] = []
	var results: Array[ScreenshotHudCounterResult] = counters.get_results()
	var numeric: Array[ScreenshotHudNumericReading] = counters.get_numeric_readings()
	for index in range(results.size()):
		var result: ScreenshotHudCounterResult = results[index]
		var reading: ScreenshotHudNumericReading = numeric[index]
		var rectangles: Dictionary = result.get_source_rectangles()
		var icon: Rect2i = rectangles.get("icon", Rect2i())
		var identified: bool = result.secret_kind != RoomSecretType.Kind.NONE
		var color: Color = Color.GREEN if identified else Color.ORANGE
		if icon.has_area():
			_draw_frame(cropped, Rect2i(icon.position - search.position, icon.size), color)
		var slash: Rect2i = reading.location.slash_rect
		_draw_frame(cropped, Rect2i(slash.position - search.position, slash.size), Color.MAGENTA)
		var ranks: Array[Dictionary] = []
		for candidate in result.evidence.get("ranked_candidates", []):
			if ranks.size() == 3:
				break
			ranks.append({
				"kind": int(candidate.get("kind", RoomSecretType.Kind.NONE)),
				"name": str(candidate.get("name", "")),
				"mean_error": float(candidate.get("mean_error", -1.0)),
				"layout": str(candidate.get("layout", "")),
				"source_icon_rect": _rect_values(candidate.get("icon_rect", Rect2i())),
			})
		rows.append({
			"ordinal": index + 1,
			"result_state": result.get_state_label(),
			"kind": int(result.secret_kind),
			"kind_name": GameData.room_secret_types.get_type(result.secret_kind).get_display_name() if identified else "UNKNOWN",
			"x_current": result.current_count,
			"y_maximum": result.maximum_count,
			"has_proposed_maximum": result.has_proposed_maximum(),
			"source_slash_rect": _rect_values(slash),
			"source_icon_rect": _rect_values(icon),
			"source_maximum_rect": _rect_values(reading.maximum_rect),
			"matching_rule": result.evidence.get("reason", ""),
			"layout": result.evidence.get("layout", ""),
			"best_error": result.evidence.get("best_error", -1.0),
			"next_kind_margin": result.evidence.get("next_kind_margin", 0.0),
			"match_basis": result.evidence.get("match_basis", "FULL_CIRCULAR_ICON"),
			"same_region_margin": result.evidence.get("same_region_margin", -1.0),
			"upper_region_error": result.evidence.get("upper_region_error", -1.0),
			"upper_region_next_kind_margin": result.evidence.get("upper_region_next_kind_margin", -1.0),
			"nominal_slash_height": result.evidence.get("nominal_slash_height", 0),
			"ranked_error_basis": "UPPER_10_CIRCULAR_ROWS" if result.evidence.get("match_basis", "") == "UPPER_CIRCULAR_ICON_PARTIAL" else "FULL_CIRCULAR_ICON",
			"ranked_candidates": ranks,
		})
	
	# Only unique, readable types have proposals. Missing entries never mean zero.
	var proposed: Array[Dictionary] = []
	for kind in counters.get_proposed_maxima():
		proposed.append({"kind": int(kind), "maximum_y": int(counters.get_proposed_maxima()[kind])})
	var summary: Dictionary = {
		"session_id": counters.session_id,
		"attempt_id": counters.attempt_id,
		"source_size": [counters.source_image_size.x, counters.source_image_size.y],
		"search_region": _rect_values(search),
		"locations": counters.get_locations().size(),
		"numeric_pass_complete": counters.is_numeric_pass_complete(),
		"kind_pass_complete": counters.is_complete(),
		"settings_applied": false,
		"proposed_maxima": proposed,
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


## Encodes source-pixel bounds as ordinary JSON members.
## [param rect] may be empty when an icon could not be located.
static func _rect_values(rect: Rect2i) -> Dictionary:
	return {"x": rect.position.x, "y": rect.position.y, "width": rect.size.x, "height": rect.size.y}


## Draws a thin, clipped frame on a detached diagnostic image only.
## [param image] is the independently cropped image for export.
## [param rect] is relative to that image's origin.
## [param color] marks accepted or uncertain icon evidence.
static func _draw_frame(image: Image, rect: Rect2i, color: Color) -> void:
	var clipped: Rect2i = rect.intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	if not clipped.has_area():
		return
	
	# Bounds are checked so no source pixel or original screenshot is altered.
	for x in range(clipped.position.x, clipped.end.x):
		image.set_pixel(x, clipped.position.y, color)
		image.set_pixel(x, clipped.end.y - 1, color)
	for y in range(clipped.position.y, clipped.end.y):
		image.set_pixel(clipped.position.x, y, color)
		image.set_pixel(clipped.end.x - 1, y, color)

#endregion
