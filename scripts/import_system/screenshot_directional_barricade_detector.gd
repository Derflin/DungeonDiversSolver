class_name ScreenshotDirectionalBarricadeDetector
extends Node


signal progress_changed(operation: String, completed: int, total: int)
signal room_started(map_cell: Vector2i, direction: int)


# Sampling distances are measured inward from a room's own grid-cell boundary.
# Colors represent alternative source-art palettes rather than exact pixel matches.
const EDGE_FRACTIONS := [0.18, 0.26, 0.34, 0.42, 0.50, 0.58, 0.66, 0.74, 0.82]
const EDGE_INSET_RATIOS := [0.105, 0.140, 0.175]
const FLOOR_REFERENCE_RATIO: float = 0.38
const MIN_CELL_SIDE_PX: float = 20.0
const MIN_READABLE_FLOOR_LUMA: float = 52.0
const MIN_LOCAL_CONTRAST: float = 9.0
const MAX_RGB_DISTANCE: float = 36.0
const MIN_PRESENT_STATIONS: int = 6
const MIN_PRESENT_RUN: int = 4
const MAX_ABSENT_STATIONS: int = 2

const STANDARD_RGB: Vector3 = Vector3(48.0, 40.0, 38.0)
const SECONDARY_RGB: Vector3 = Vector3(35.0, 31.0, 30.0)
const WARM_RGB: Vector3 = Vector3(52.0, 42.0, 30.0)
const BRIGHT_WARM_RGB: Vector3 = Vector3(73.0, 58.0, 39.0)
const DARK_RGB: Vector3 = Vector3(35.0, 27.0, 25.0)
const ENTRANCE_RGB: Vector3 = Vector3(53.0, 61.0, 22.0)


# Sample-level diagnostics are retained only when explicitly requested by the caller.
var capture_sample_diagnostics: bool = false
var _analyzing: bool = false
var _cancel_requested: bool = false
var _last_error: String = ""


#region Lifecycle

## Requests cancellation at the next visible processing checkpoint.
func request_cancel() -> void:
	_cancel_requested = true


## Indicates whether an analysis pass is currently running.
func is_analyzing() -> bool:
	return _analyzing


## Returns the last failure or cancellation message.
func get_last_error() -> String:
	return _last_error


## Evaluates each occupied room's four independent barricade directions.
## Results belong to the supplied attempt and do not modify any permanent map data.
func analyze(source: Image, properties: ScreenshotRoomPropertyGrid) -> bool:
	if _analyzing:
		_last_error = "Barricade analysis is already running."
		return false
	if source == null or source.is_empty() or properties == null:
		_last_error = "Barricade analysis requires image pixels and room observations."
		return false
	var grid: ScreenshotCellGrid = properties.get_cell_grid()
	if not properties.matches_cell_grid(grid) or grid.source_image_size != source.get_size() \
			or not properties.has_complete_cardinal_connections() \
			or not properties.has_complete_diagonal_connections():
		_last_error = "Barricade analysis requires finalized occupancy and connection observations."
		return false
	
	_analyzing = true
	_cancel_requested = false
	_last_error = ""
	var observations: Array[ScreenshotRoomPropertyResult] = properties.get_barricades()
	var total: int = observations.size()
	progress_changed.emit("Inspecting directional barricades", 0, total)
	await get_tree().process_frame
	
	for index in range(total):
		if _cancel_requested:
			return _abort()
		var observation: ScreenshotRoomPropertyResult = observations[index]
		if not properties.owns_result(observation) \
				or observation.state != ScreenshotRoomPropertyResult.State.NOT_ANALYZED:
			_last_error = "Barricade observations changed during analysis."
			return _abort(false)
		room_started.emit(observation.cell_a, observation.direction_from_a)
		# Display the active cell before evaluating its directional edge.
		await get_tree().process_frame
		if _cancel_requested:
			return _abort()
		
		var cell: ScreenshotCellObservation = grid.get_cell(observation.cell_a)
		var evaluation: Dictionary = evaluate_side(
			source, cell, observation.direction_from_a, capture_sample_diagnostics
		)
		if not properties.set_barricade_result(
			observation.cell_a, observation.direction_from_a, evaluation["state"],
			float(evaluation["confidence"]), evaluation["evidence"]
		):
			_last_error = "Cannot commit a directional barricade observation."
			return _abort(false)
		progress_changed.emit("Inspecting directional barricades", index + 1, total)
		# Repaint the committed direction before the next sample is processed.
		await get_tree().process_frame
	
	if _cancel_requested:
		return _abort()
	_analyzing = false
	return true


## Ends a pass without treating partially evaluated directions as complete.
func _abort(cancelled: bool = true) -> bool:
	if cancelled:
		_last_error = "cancelled"
	_analyzing = false
	return false

#endregion


#region Directional Evidence

## Classifies one interior room edge using color-profile continuity and local contrast.
## A fully visible but poorly distinguishable edge remains uncertain.
static func evaluate_side(
	source: Image, cell: ScreenshotCellObservation, direction: int,
	capture_diagnostics: bool = false
) -> Dictionary:
	if source == null or source.is_empty() or cell == null:
		return _uncertain("missing_source_or_room")
	if cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
		return _uncertain("not_a_confirmed_room")
	if cell.visibility != ScreenshotCellObservation.Visibility.FULLY_VISIBLE:
		return _uncertain("cropped_or_unavailable_room")
	if not ScreenshotRoomPropertyGrid.is_cardinal(direction):
		return _uncertain("unsupported_direction")
	
	var rect: Rect2 = cell.source_rect_px
	if minf(rect.size.x, rect.size.y) < MIN_CELL_SIDE_PX \
			or rect.position.x < 0.0 or rect.position.y < 0.0 \
			or rect.end.x > float(source.get_width()) \
			or rect.end.y > float(source.get_height()):
		return _uncertain("invalid_source_rect")
	
	var floor_lumas: Array[float] = []
	var matched_lumas: Array[float] = []
	var closest_distances: Array[float] = []
	var profile_counts: Dictionary = {}
	var station_matches: Array[bool] = []
	var station_details: Array[Dictionary] = []
	var matched_stations: int = 0
	var current_run: int = 0
	var longest_run: int = 0
	
	# Inspect narrow inward-facing strips and a separate room-interior reference.
	for fraction in EDGE_FRACTIONS:
		var along: float = float(fraction)
		var floor_color: Color = _sample_edge_pixel(
			source, rect, direction, along, FLOOR_REFERENCE_RATIO
		)
		floor_lumas.append(_luma(floor_color))
		var best_match: Dictionary = {"distance": INF, "luma": 0.0, "profile": ""}
		var candidate_samples: Array[Dictionary] = []
		var selected_index: int = -1
		for inset in EDGE_INSET_RATIOS:
			var pixel: Color = _sample_edge_pixel(source, rect, direction, along, float(inset))
			var match_result: Dictionary = _nearest_reference(pixel)
			if capture_diagnostics:
				var at: Vector2i = _edge_pixel_position(
					source, rect, direction, along, float(inset)
				)
				candidate_samples.append({
					"inset_ratio": float(inset),
					"pixel_x": at.x,
					"pixel_y": at.y,
					"rgb": _rgb_8(pixel),
					"distance": float(match_result["distance"]),
					"profile": str(match_result["profile"]),
					"luma": float(match_result["luma"]),
					"matches_threshold": float(match_result["distance"]) <= MAX_RGB_DISTANCE,
				})
			if float(match_result["distance"]) < float(best_match["distance"]):
				best_match = match_result
				if capture_diagnostics:
					selected_index = candidate_samples.size() - 1
		closest_distances.append(float(best_match["distance"]))
		var is_match: bool = float(best_match["distance"]) <= MAX_RGB_DISTANCE
		station_matches.append(is_match)
		if is_match:
			matched_stations += 1
			current_run += 1
			longest_run = maxi(longest_run, current_run)
			matched_lumas.append(float(best_match["luma"]))
			var name: String = str(best_match["profile"])
			profile_counts[name] = int(profile_counts.get(name, 0)) + 1
		else:
			current_run = 0
		
		# Retain the exact source pixels and alternate candidates used in each decision.
		if capture_diagnostics:
			var floor_at: Vector2i = _edge_pixel_position(
				source, rect, direction, along, FLOOR_REFERENCE_RATIO
			)
			station_details.append({
				"station_index": station_details.size(),
				"along_ratio": along,
				"floor_pixel_x": floor_at.x,
				"floor_pixel_y": floor_at.y,
				"floor_rgb": _rgb_8(floor_color),
				"floor_luma": _luma(floor_color),
				"selected_candidate_index": selected_index,
				"selected_distance": float(best_match["distance"]),
				"selected_profile": str(best_match["profile"]),
				"selected_match": is_match,
				"candidates": candidate_samples,
			})
	
	var floor_luma: float = _median(floor_lumas)
	var barricade_luma: float = _median(matched_lumas) if not matched_lumas.is_empty() else 0.0
	var contrast: float = floor_luma - barricade_luma if not matched_lumas.is_empty() else 0.0
	var evidence: Dictionary = {
		"reason": "directional_color_and_continuity",
		"direction": direction,
		"floor_luma": floor_luma,
		"matched_luma": barricade_luma,
		"floor_contrast": contrast,
		"matched_stations": matched_stations,
		"total_stations": EDGE_FRACTIONS.size(),
		"longest_match_run": longest_run,
		"station_matches": station_matches,
		"median_reference_distance": _median(closest_distances),
		"profile_counts": profile_counts,
	}
	if capture_diagnostics:
		evidence["station_details"] = station_details
	
	# When the room itself is dark, neither a match nor an absence is reliable.able.
	if floor_luma < MIN_READABLE_FLOOR_LUMA:
		evidence["reason"] = "dark_room_reference"
		return _result(ScreenshotRoomPropertyResult.State.UNCERTAIN, 0.0, evidence)
	if matched_stations >= MIN_PRESENT_STATIONS and longest_run >= MIN_PRESENT_RUN \
			and contrast >= MIN_LOCAL_CONTRAST:
		evidence["reason"] = "continuous_barricade_color"
		var score: float = float(matched_stations) / float(EDGE_FRACTIONS.size())
		return _result(ScreenshotRoomPropertyResult.State.PRESENT, score, evidence)
	if matched_stations <= MAX_ABSENT_STATIONS:
		evidence["reason"] = "no_consistent_barricade_color"
		var absence_score: float = 1.0 - float(matched_stations) / float(EDGE_FRACTIONS.size())
		return _result(ScreenshotRoomPropertyResult.State.ABSENT, absence_score, evidence)
	
	# Partial color matches or dark segments without interior contrast are inconclusive.
	evidence["reason"] = "mixed_or_low_contrast_edge"
	return _result(ScreenshotRoomPropertyResult.State.UNCERTAIN, 0.0, evidence)

#endregion


#region Pixel Sampling

## Returns a pixel at a proportional distance from the requested interior edge.
static func _sample_edge_pixel(
	source: Image, rect: Rect2, direction: int, along: float, inward: float
) -> Color:
	var position: Vector2i = _edge_pixel_position(source, rect, direction, along, inward)
	return source.get_pixel(position.x, position.y)


## Converts proportional edge coordinates to the source pixel used by the detector.
static func _edge_pixel_position(
	source: Image, rect: Rect2, direction: int, along: float, inward: float
) -> Vector2i:
	var u: float = along
	var v: float = inward
	match direction:
		ScreenshotRoomPropertyGrid.Direction.UP:
			pass
		ScreenshotRoomPropertyGrid.Direction.DOWN:
			v = 1.0 - inward
		ScreenshotRoomPropertyGrid.Direction.LEFT:
			u = inward
			v = along
		ScreenshotRoomPropertyGrid.Direction.RIGHT:
			u = 1.0 - inward
			v = along
	var px: int = clampi(floori(rect.position.x + rect.size.x * u), 0, source.get_width() - 1)
	var py: int = clampi(floori(rect.position.y + rect.size.y * v), 0, source.get_height() - 1)
	return Vector2i(px, py)


## Finds the nearest supported artwork palette in ordinary RGB space.
static func _nearest_reference(pixel: Color) -> Dictionary:
	var rgb := Vector3(pixel.r * 255.0, pixel.g * 255.0, pixel.b * 255.0)
	var palettes: Array[Vector3] = [
		STANDARD_RGB, SECONDARY_RGB, WARM_RGB,
		BRIGHT_WARM_RGB, DARK_RGB, ENTRANCE_RGB,
	]
	var names: PackedStringArray = [
		"standard_game_or_solver", "secondary_solver", "warm_game",
		"bright_warm_game", "dark_game", "entrance_game",
	]
	var nearest: float = INF
	var selected: String = ""
	for index in range(palettes.size()):
		var reference: Vector3 = palettes[index]
		var distance: float = absf(rgb.x - reference.x) \
			+ absf(rgb.y - reference.y) + absf(rgb.z - reference.z)
		if distance < nearest:
			nearest = distance
			selected = names[index]
	return {"distance": nearest, "profile": selected, "luma": _luma(pixel)}


## Measures perceptual brightness using a standard weighted RGB sum.
static func _luma(color: Color) -> float:
	return (0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b) * 255.0


## Returns integer RGB channels suitable for JSON and CSV serialization.
static func _rgb_8(color: Color) -> Array[int]:
	return [
		clampi(roundi(color.r * 255.0), 0, 255),
		clampi(roundi(color.g * 255.0), 0, 255),
		clampi(roundi(color.b * 255.0), 0, 255),
	]


## Computes a robust center value without allowing a few decorative pixels to dominate.
static func _median(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var sorted_values: Array[float] = values.duplicate()
	sorted_values.sort()
	var middle: int = floori(float(sorted_values.size()) * 0.5)
	if sorted_values.size() % 2 == 0:
		return (sorted_values[middle - 1] + sorted_values[middle]) * 0.5
	return sorted_values[middle]

#endregion


#region Results

## Returns a detached heuristic observation with auditable measurement details.
static func _result(
	state: ScreenshotRoomPropertyResult.State, confidence: float, evidence: Dictionary
) -> Dictionary:
	return {"state": state, "confidence": clampf(confidence, 0.0, 1.0), "evidence": evidence}


## Records why a particular room edge could not be evaluated.
static func _uncertain(reason: String) -> Dictionary:
	return _result(ScreenshotRoomPropertyResult.State.UNCERTAIN, 0.0, {"reason": reason})

#endregion
