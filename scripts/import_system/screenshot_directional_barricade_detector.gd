class_name ScreenshotDirectionalBarricadeDetector
extends Node


signal progress_changed(operation: String, completed: int, total: int)
signal room_started(map_cell: Vector2i, direction: int)


# Sampling distances are measured inward from a room's own grid-cell boundary.
# Colors represent alternative source-art palettes rather than exact pixel matches.
const EDGE_FRACTIONS := [0.18, 0.26, 0.34, 0.42, 0.50, 0.58, 0.66, 0.74, 0.82]
const EDGE_INSET_RATIOS := [0.105, 0.140, 0.175]
const FLOOR_REFERENCE_RATIOS := [0.32, 0.38, 0.45]
const MIN_CELL_SIDE_PX: float = 20.0
const MIN_READABLE_FLOOR_LUMA: float = 52.0
const MAX_BARRICADE_LUMA: float = 65.0
const MAX_RGB_DISTANCE: float = 36.0
const MIN_PRESENT_STATIONS: int = 8
const MIN_PRESENT_RUN: int = 4
const MIN_PRESENT_CONTRAST: float = 30.0
const MIN_POSSIBLE_STATIONS: int = 6
const MIN_POSSIBLE_CONTRAST: float = 15.0
# Strict palette strips can remain readable when room artwork obscures floor samples.
# Small color deviations require continuous strip evidence and brighter interior references.
const MAX_EXACT_PALETTE_DISTANCE: float = 0.5
const MAX_NEAR_PALETTE_DISTANCE: float = 4.0
const MIN_EXACT_BRIGHT_REFERENCE_STATIONS: int = 3
# Readable-but-low-contrast bright-warm strips require a tighter palette
# match and stronger independent interior corroboration than dark-floor strips.
const MAX_BRIGHT_WARM_NEAR_PALETTE_DISTANCE: float = 1.0
const MIN_BRIGHT_WARM_BRIGHT_REFERENCE_STATIONS: int = 5
# An otherwise near-exact barricade strip may be interrupted locally by
# nearly black foreground artwork. Do not relax ordinary station thresholds.
const MIN_INTERRUPTED_BRIGHT_WARM_RUN: int = 6
const MIN_INTERRUPTED_BRIGHT_WARM_CONTRAST: float = 80.0
const MAX_INTERRUPTED_BLACK_LUMA: float = 4.0
# Entrance-colored barricades may differ slightly without losing strip coherence.
# This tolerance is used only when all stations match the Entrance palette.
const MAX_NEAR_ENTRANCE_PALETTE_DISTANCE: float = 5.0
const MIN_EXACT_REFERENCE_CONTRAST: float = 40.0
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

## Classifies a confirmed room edge by comparing coherent barricade-colored strips
## against the surrounding room interior in the screenshot [param source].
## The occupied [param cell] provides the sampling bounds, while [param direction]
## identifies which cardinal side is evaluated.
## When [param capture_diagnostics] is enabled, individual sampling measurements
## are preserved for diagnostic inspection.
## Returns a detached dictionary containing the detected state, confidence,
## and supporting evidence without modifying the room or its properties.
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
	
	var inset_match_counts: Array[int] = []
	var inset_lumas: Array = []
	var inset_distances: Array = []
	var inset_profiles: Array = []
	var inset_matches: Array = []
	for _index in range(EDGE_INSET_RATIOS.size()):
		inset_match_counts.append(0)
		inset_lumas.append([])
		inset_distances.append([])
		inset_profiles.append([])
		inset_matches.append([])
	
	var floor_lumas: Array = []
	for _index in range(FLOOR_REFERENCE_RATIOS.size()):
		floor_lumas.append([])
	var station_details: Array[Dictionary] = []
	
	# Measure all candidate depths at every station before selecting a strip.
	# Selecting one depth for the entire edge prevents unrelated pixels from combining.
	for fraction in EDGE_FRACTIONS:
		var along: float = float(fraction)
		var floor_samples: Array[Color] = []
		for reference_index in range(FLOOR_REFERENCE_RATIOS.size()):
			var floor_color: Color = _sample_edge_pixel(
				source, rect, direction, along, float(FLOOR_REFERENCE_RATIOS[reference_index])
			)
			floor_samples.append(floor_color)
			floor_lumas[reference_index].append(_luma(floor_color))
		
		var candidates: Array[Dictionary] = []
		for inset_index in range(EDGE_INSET_RATIOS.size()):
			var inset: float = float(EDGE_INSET_RATIOS[inset_index])
			var pixel: Color = _sample_edge_pixel(source, rect, direction, along, inset)
			var match_result: Dictionary = _nearest_reference(pixel)
			var distance: float = float(match_result["distance"])
			var matches: bool = distance <= MAX_RGB_DISTANCE
			inset_lumas[inset_index].append(_luma(pixel))
			inset_distances[inset_index].append(distance)
			inset_profiles[inset_index].append(str(match_result["profile"]))
			inset_matches[inset_index].append(matches)
			if matches:
				inset_match_counts[inset_index] += 1
			if capture_diagnostics:
				var at: Vector2i = _edge_pixel_position(
					source, rect, direction, along, inset
				)
				candidates.append({
					"inset_ratio": inset,
					"pixel_x": at.x,
					"pixel_y": at.y,
					"rgb": _rgb_8(pixel),
					"distance": distance,
					"profile": str(match_result["profile"]),
					"luma": _luma(pixel),
					"matches_threshold": matches,
				})
		
		# Retain the original reference pixel fields used by the CSV exporter.
		if capture_diagnostics:
			var middle_floor_index: int = 1
			var floor_at: Vector2i = _edge_pixel_position(
				source, rect, direction, along,
				float(FLOOR_REFERENCE_RATIOS[middle_floor_index])
			)
			var deeper_floor_at: Vector2i = _edge_pixel_position(
				source, rect, direction, along,
				float(FLOOR_REFERENCE_RATIOS[2])
			)
			station_details.append({
				"station_index": station_details.size(),
				"along_ratio": along,
				"floor_pixel_x": floor_at.x,
				"floor_pixel_y": floor_at.y,
				"floor_rgb": _rgb_8(floor_samples[middle_floor_index]),
				"floor_luma": _luma(floor_samples[middle_floor_index]),
				"deeper_floor_pixel_x": deeper_floor_at.x,
				"deeper_floor_pixel_y": deeper_floor_at.y,
				"deeper_floor_rgb": _rgb_8(floor_samples[2]),
				"deeper_floor_luma": _luma(floor_samples[2]),
				"candidates": candidates,
			})
	
	# Choose a consistent inward offset for all stations instead of selecting
	# an unrelated nearest-color pixel at each position along the edge.
	var best_inset_index: int = 0
	for inset_index in range(1, inset_match_counts.size()):
		if inset_match_counts[inset_index] > inset_match_counts[best_inset_index]:
			best_inset_index = inset_index
	var selected_matches: Array = inset_matches[best_inset_index]
	var selected_profiles: Array = inset_profiles[best_inset_index]
	var selected_lumas: Array[float] = []
	var selected_distances: Array[float] = []
	var matched_lumas: Array[float] = []
	var profile_counts: Dictionary = {}
	var matched_stations: int = inset_match_counts[best_inset_index]
	var current_run: int = 0
	var longest_run: int = 0
	for station_index in range(EDGE_FRACTIONS.size()):
		var luma: float = float(inset_lumas[best_inset_index][station_index])
		var distance: float = float(inset_distances[best_inset_index][station_index])
		var matches: bool = bool(selected_matches[station_index])
		selected_lumas.append(luma)
		selected_distances.append(distance)
		if matches:
			matched_lumas.append(luma)
			current_run += 1
			longest_run = maxi(longest_run, current_run)
			var profile: String = str(selected_profiles[station_index])
			profile_counts[profile] = int(profile_counts.get(profile, 0)) + 1
		else:
			current_run = 0
		if capture_diagnostics:
			var station: Dictionary = station_details[station_index]
			station["selected_candidate_index"] = best_inset_index
			station["selected_distance"] = distance
			station["selected_profile"] = str(selected_profiles[station_index])
			station["selected_match"] = matches
	
	# A single interior reference may land on an icon or a dark texture.
	# The brightest of several robust interior summaries is used for contrast.
	var reference_medians: Array[float] = []
	for reference_index in range(FLOOR_REFERENCE_RATIOS.size()):
		var reference_lumas: Array[float] = []
		for value in floor_lumas[reference_index]:
			reference_lumas.append(float(value))
		reference_medians.append(_median(reference_lumas))
	var floor_luma: float = reference_medians[0]
	for reference_luma in reference_medians:
		floor_luma = maxf(floor_luma, reference_luma)
	var strip_luma: float = _median(selected_lumas)
	var matched_luma: float = _median(matched_lumas) if not matched_lumas.is_empty() else 0.0
	var contrast: float = floor_luma - strip_luma
	
	var evidence: Dictionary = {
		"reason": "coherent_directional_strip",
		"direction": direction,
		"selected_inset_ratio": float(EDGE_INSET_RATIOS[best_inset_index]),
		"inset_match_counts": inset_match_counts.duplicate(),
		"floor_reference_lumas": reference_medians,
		"floor_luma": floor_luma,
		"sampled_strip_luma": strip_luma,
		"matched_luma": matched_luma,
		"floor_contrast": contrast,
		"matched_stations": matched_stations,
		"total_stations": EDGE_FRACTIONS.size(),
		"longest_match_run": longest_run,
		"station_matches": selected_matches.duplicate(),
		"median_reference_distance": _median(selected_distances),
		"profile_counts": profile_counts,
	}
	if capture_diagnostics:
		evidence["station_details"] = station_details
	
	# A barricade requires a stable, sufficiently dark strip with a visible
	# difference from the room interior, not merely a few palette matches.
	if matched_stations >= MIN_PRESENT_STATIONS and longest_run >= MIN_PRESENT_RUN \
			and strip_luma <= MAX_BARRICADE_LUMA and contrast >= MIN_PRESENT_CONTRAST:
		evidence["reason"] = "coherent_barricade_strip"
		var score: float = float(matched_stations) / float(EDGE_FRACTIONS.size())
		return _result(ScreenshotRoomPropertyResult.State.PRESENT, score, evidence)
	
	# A dark median interior is not sufficient to reject an uninterrupted,
	# pixel-exact strip when several independent interior stations are brighter.
	# Ordinary palette matches still require the normal floor-contrast checks.
	if floor_luma < MIN_READABLE_FLOOR_LUMA:
		# Count exact and near-reference color matches independently.
		# The latter allows small source-image variations without changing
		# the ordinary barricade color or contrast requirements.
		# Retain the original exact and standard near-palette counts, and
		# independently track the slightly wider Entrance-art allowance.
		var exact_palette_stations: int = 0
		var near_palette_stations: int = 0
		var near_entrance_palette_stations: int = 0
		for distance in selected_distances:
			if distance <= MAX_EXACT_PALETTE_DISTANCE:
				exact_palette_stations += 1
			if distance <= MAX_NEAR_PALETTE_DISTANCE:
				near_palette_stations += 1
			if distance <= MAX_NEAR_ENTRANCE_PALETTE_DISTANCE:
				near_entrance_palette_stations += 1
		
		var brighter_reference_stations: int = 0
		for station_index in range(EDGE_FRACTIONS.size()):
			for reference_index in range(FLOOR_REFERENCE_RATIOS.size()):
				var reference_luma: float = float(
					floor_lumas[reference_index][station_index]
				)
				if reference_luma - strip_luma >= MIN_EXACT_REFERENCE_CONTRAST:
					brighter_reference_stations += 1
					break
		
		evidence["exact_palette_stations"] = exact_palette_stations
		evidence["near_palette_stations"] = near_palette_stations
		evidence["near_entrance_palette_stations"] = near_entrance_palette_stations
		evidence["brighter_reference_stations"] = brighter_reference_stations
		if matched_stations == EDGE_FRACTIONS.size() \
				and longest_run == EDGE_FRACTIONS.size() \
				and exact_palette_stations == EDGE_FRACTIONS.size() \
				and int(profile_counts.get("standard_game_or_solver", 0)) == EDGE_FRACTIONS.size() \
				and brighter_reference_stations >= MIN_EXACT_BRIGHT_REFERENCE_STATIONS \
				and strip_luma <= MAX_BARRICADE_LUMA:
			evidence["reason"] = "exact_palette_strip_with_obscured_reference"
			return _result(ScreenshotRoomPropertyResult.State.PRESENT, 1.0, evidence)
		
		# Warm-source artwork can contain a complete, pixel-exact barricade strip
		# even when an obscuring room interior defeats the median floor contrast.
		# Require nine coherent matches from the same warm palette and several
		# independently brighter interior stations before confirming this edge.
		if matched_stations == EDGE_FRACTIONS.size() \
				and longest_run == EDGE_FRACTIONS.size() \
				and exact_palette_stations == EDGE_FRACTIONS.size() \
				and int(profile_counts.get("warm_game", 0)) == EDGE_FRACTIONS.size() \
				and brighter_reference_stations >= MIN_EXACT_BRIGHT_REFERENCE_STATIONS \
				and strip_luma <= MAX_BARRICADE_LUMA:
			evidence["reason"] = "exact_warm_palette_strip_with_obscured_reference"
			return _result(ScreenshotRoomPropertyResult.State.PRESENT, 1.0, evidence)
		
		# A fully coherent near-reference strip can also be confirmed when
		# independent interior samples establish brighter room foreground.
		if matched_stations == EDGE_FRACTIONS.size() \
				and longest_run == EDGE_FRACTIONS.size() \
				and near_palette_stations == EDGE_FRACTIONS.size() \
				and int(profile_counts.get("standard_game_or_solver", 0)) == EDGE_FRACTIONS.size() \
				and brighter_reference_stations >= MIN_EXACT_BRIGHT_REFERENCE_STATIONS \
				and strip_luma <= MAX_BARRICADE_LUMA:
			evidence["reason"] = "near_palette_strip_with_obscured_reference"
			return _result(ScreenshotRoomPropertyResult.State.PRESENT, 1.0, evidence)
		
		# Recover an uninterrupted Entrance-art barricade when its median
		# interior reference is obscured, but several independent samples
		# still establish a brighter surrounding room foreground.
		if matched_stations == EDGE_FRACTIONS.size() \
				and longest_run == EDGE_FRACTIONS.size() \
				and near_entrance_palette_stations == EDGE_FRACTIONS.size() \
				and int(profile_counts.get("entrance_game", 0)) == EDGE_FRACTIONS.size() \
				and brighter_reference_stations >= MIN_EXACT_BRIGHT_REFERENCE_STATIONS \
				and strip_luma <= MAX_BARRICADE_LUMA:
			evidence["reason"] = "entrance_palette_strip_with_obscured_reference"
			return _result(ScreenshotRoomPropertyResult.State.PRESENT, 1.0, evidence)
		
		# Without any complete-strip exception, retain uncertainty.
		evidence["reason"] = "unreadable_room_interior"
		return _result(ScreenshotRoomPropertyResult.State.UNCERTAIN, 0.0, evidence)
	
	# Some bright-warm barricade art can be near-exact across the whole strip
	# while icons and decorations make the median interior reference unreadable.
	# Recover only a fully continuous, tightly matched strip with several
	# independently brighter interior stations and a low readable floor median.
	if matched_stations == EDGE_FRACTIONS.size() \
			and longest_run == EDGE_FRACTIONS.size() \
			and int(profile_counts.get("bright_warm_game", 0)) == EDGE_FRACTIONS.size() \
			and floor_luma >= MIN_READABLE_FLOOR_LUMA \
			and floor_luma <= MAX_BARRICADE_LUMA \
			and strip_luma <= MAX_BARRICADE_LUMA \
			and contrast < MIN_PRESENT_CONTRAST:
		var near_bright_warm_stations: int = 0
		for distance in selected_distances:
			if distance <= MAX_BRIGHT_WARM_NEAR_PALETTE_DISTANCE:
				near_bright_warm_stations += 1
		
		var brighter_reference_stations: int = 0
		for station_index in range(EDGE_FRACTIONS.size()):
			for reference_index in range(FLOOR_REFERENCE_RATIOS.size()):
				var reference_luma: float = float(floor_lumas[reference_index][station_index])
				if reference_luma - strip_luma >= MIN_EXACT_REFERENCE_CONTRAST:
					brighter_reference_stations += 1
					break
		
		# Retain the corroboration measurements for the existing exporter.
		evidence["near_bright_warm_stations"] = near_bright_warm_stations
		evidence["brighter_reference_stations"] = brighter_reference_stations
		if near_bright_warm_stations == EDGE_FRACTIONS.size() \
				and brighter_reference_stations >= MIN_BRIGHT_WARM_BRIGHT_REFERENCE_STATIONS:
			evidence["reason"] = "bright_warm_palette_strip_with_obscured_reference"
			return _result(ScreenshotRoomPropertyResult.State.PRESENT, 1.0, evidence)
	
	# Some bright-warm room edges contain a continuous palette strip whose
	# interior is briefly obscured by a black icon or foreground outline.
	# Require seven near-exact palette stations, two adjacent black interruptions
	# strictly between matching stations, strong contrast, and corroborating
	# evidence from both near-edge inset depths. Other incomplete strips stay
	# uncertain instead of being promoted by a lower global station threshold.
	if matched_stations == EDGE_FRACTIONS.size() - 2 \
			and longest_run >= MIN_INTERRUPTED_BRIGHT_WARM_RUN \
			and int(profile_counts.get("bright_warm_game", 0)) == matched_stations \
			and inset_match_counts[0] >= matched_stations \
			and inset_match_counts[1] >= matched_stations \
			and floor_luma >= MIN_READABLE_FLOOR_LUMA \
			and strip_luma <= MAX_BARRICADE_LUMA \
			and contrast >= MIN_INTERRUPTED_BRIGHT_WARM_CONTRAST:
		var near_palette_matches: int = 0
		var black_interruptions: Array[int] = []
		for station_index in range(EDGE_FRACTIONS.size()):
			if bool(selected_matches[station_index]):
				if str(selected_profiles[station_index]) == "bright_warm_game" \
						and selected_distances[station_index] <= MAX_BRIGHT_WARM_NEAR_PALETTE_DISTANCE:
					near_palette_matches += 1
			elif selected_lumas[station_index] <= MAX_INTERRUPTED_BLACK_LUMA:
				black_interruptions.append(station_index)
		
		# Retain the explicit station evidence for diagnostic inspection.
		evidence["interrupted_near_palette_matches"] = near_palette_matches
		evidence["interrupted_black_station_indices"] = black_interruptions.duplicate()
		if near_palette_matches == matched_stations \
				and black_interruptions.size() == 2 \
				and black_interruptions[0] >= 1 \
				and black_interruptions[1] < EDGE_FRACTIONS.size() - 1 \
				and black_interruptions[1] == black_interruptions[0] + 1:
			evidence["reason"] = "bright_warm_strip_with_short_black_occlusion"
			var recovered_confidence: float = float(matched_stations) / float(EDGE_FRACTIONS.size())
			return _result(ScreenshotRoomPropertyResult.State.PRESENT, recovered_confidence, evidence)
	
	if matched_stations >= MIN_POSSIBLE_STATIONS and strip_luma <= MAX_BARRICADE_LUMA \
			and contrast >= MIN_POSSIBLE_CONTRAST:
		evidence["reason"] = "incomplete_barricade_strip"
		return _result(ScreenshotRoomPropertyResult.State.UNCERTAIN, 0.0, evidence)
	
	# Readable edges without a coherent, contrasting barricade strip are empty.
	evidence["reason"] = "no_coherent_barricade_strip"
	var absence_score: float = 1.0 - float(matched_stations) / float(EDGE_FRACTIONS.size())
	return _result(ScreenshotRoomPropertyResult.State.ABSENT, absence_score, evidence)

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
