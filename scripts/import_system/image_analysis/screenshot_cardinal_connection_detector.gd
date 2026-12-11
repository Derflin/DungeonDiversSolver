class_name ScreenshotCardinalConnectionDetector
extends Node


signal progress_changed(operation: String, completed: int, total: int)
signal pair_started(map_cell: Vector2i, direction: int)


# Sample multiple interior points along a known shared grid line.
# Dark separators are identified relative to the nearby room interiors.
const EDGE_FRACTIONS := [0.20, 0.30, 0.40, 0.50, 0.60, 0.70, 0.80]
const FAR_INTERIOR_RATIO: float = 0.18
const NEAR_INTERIOR_RATIO: float = 0.055
const CENTER_SAMPLE_RADIUS_PX: int = 1
const BAND_ALIGNMENT_RATIO: float = 0.045
const MIN_VALID_SAMPLES: int = 5
const MIN_AGREEING_SAMPLES: int = 5
const MIN_UNOPPOSED_DIVIDER_SAMPLES: int = 4
# A shorter bridge run is acceptable only if it crosses the center without divider evidence.
const MIN_UNOPPOSED_BRIDGE_SAMPLES: int = 4
const MIN_FOREGROUND_LUMA: float = 55.0
const MAX_DIVIDER_LUMA: float = 72.0
const MIN_DIVIDER_CONTEXT_DROP: float = 10.0
const MIN_OPPOSITE_SIDE_CONTEXT: float = -5.0
const MAX_BRIDGE_DROP: float = 18.0
const MAX_BRIDGE_SIDE_DIFFERENCE: float = 43.0


var _analyzing: bool = false
var _cancel_requested: bool = false
var _last_error: String = ""


#region Lifecycle

## Requests cancellation at the next rendered-frame checkpoint.
func request_cancel() -> void:
	_cancel_requested = true


## Returns whether a connection-analysis operation is active.
func is_analyzing() -> bool:
	return _analyzing


## Returns a failure or cancellation reason after an unsuccessful operation.
func get_last_error() -> String:
	return _last_error


## Evaluates each canonical cardinal room pair without editing occupancy or map state.
func analyze(source: Image, properties: ScreenshotRoomPropertyGrid) -> bool:
	if _analyzing:
		_last_error = "Cardinal connection analysis is already running."
		return false
	if source == null or source.is_empty() or properties == null:
		_last_error = "Cardinal connection analysis requires source pixels and room observations."
		return false
	var grid: ScreenshotCellGrid = properties.get_cell_grid()
	if not properties.matches_cell_grid(grid) or grid.source_image_size != source.get_size():
		_last_error = "Cardinal connection data does not belong to this screenshot."
		return false
	if not grid.has_complete_shared_edges():
		_last_error = "The existing shared-edge measurement pass is incomplete."
		return false
	
	_analyzing = true
	_cancel_requested = false
	_last_error = ""
	var pairs: Array[ScreenshotRoomPropertyResult] = properties.get_cardinal_connections()
	var total: int = pairs.size()
	progress_changed.emit("Inspecting cardinal room boundaries", 0, total)
	await get_tree().process_frame
	
	for index in range(total):
		if _cancel_requested:
			return _abort()
		var pair: ScreenshotRoomPropertyResult = pairs[index]
		if not properties.owns_result(pair) or pair.state != ScreenshotRoomPropertyResult.State.NOT_ANALYZED:
			_last_error = "Cardinal connection observations were modified during analysis."
			return _abort(false)
		pair_started.emit(pair.cell_a, pair.direction_from_a)
		# Draw the highlighted source room before sampling its shared border.
		await get_tree().process_frame
		if _cancel_requested:
			return _abort()
		
		var first: ScreenshotCellObservation = grid.get_cell(pair.cell_a)
		var second: ScreenshotCellObservation = grid.get_cell(pair.cell_b)
		var evaluation: Dictionary = evaluate_pair(source, first, second, pair.direction_from_a)
		# Retain the earlier measurement for comparison without letting it decide the connection.
		var previous: ScreenshotSharedEdgeObservation = _find_previous_edge(grid, pair)
		if previous != null:
			evaluation["evidence"]["previous_edge_state"] = previous.get_state_label()
			evaluation["evidence"]["previous_edge_geometry"] = previous.get_band_geometry_label()
		var decision: ScreenshotRoomPropertyResult.State = evaluation["state"]
		if not properties.set_connection_result(
			pair.cell_a, pair.direction_from_a, decision,
			float(evaluation["confidence"]), evaluation["evidence"]
		):
			_last_error = "Cannot commit a cardinal connection observation."
			return _abort(false)
		progress_changed.emit("Inspecting cardinal room boundaries", index + 1, total)
		# Give the preview one render opportunity after each committed result.
		await get_tree().process_frame
	
	if _cancel_requested:
		return _abort()
	_analyzing = false
	return true


## Stops a pending worker without presenting incomplete observations as final.
func _abort(cancelled: bool = true) -> bool:
	if cancelled:
		_last_error = "cancelled"
	_analyzing = false
	return false

#endregion


#region Previous Measurements

## Returns the existing measurement for this neighbor pair without modifying it.
static func _find_previous_edge(
	grid: ScreenshotCellGrid, pair: ScreenshotRoomPropertyResult
) -> ScreenshotSharedEdgeObservation:
	for edge in grid.get_shared_edges_for_cell(pair.cell_a):
		if edge.get_other_cell(pair.cell_a) == pair.cell_b:
			return edge
	return null

#endregion


#region Pair Evaluation

## Classifies the shared boundary between [param first] and [param second] in [param source].
## [param direction] identifies the cardinal direction from the first cell to the second.
## Returns a connection state, confidence score, and sampling evidence; incomplete or contradictory observations remain uncertain.
static func evaluate_pair(
	source: Image, first: ScreenshotCellObservation,
	second: ScreenshotCellObservation, direction: int
) -> Dictionary:
	if source == null or source.is_empty() or first == null or second == null:
		return _uncertain("missing_source_or_room")
	if first.occupancy != ScreenshotCellObservation.Occupancy.ROOM \
			or second.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
		return _uncertain("neighbor_not_confirmed_room")
	if first.visibility != ScreenshotCellObservation.Visibility.FULLY_VISIBLE \
			or second.visibility != ScreenshotCellObservation.Visibility.FULLY_VISIBLE:
		return _uncertain("cropped_or_unavailable_room")
	if direction != ScreenshotRoomPropertyGrid.Direction.RIGHT \
			and direction != ScreenshotRoomPropertyGrid.Direction.DOWN:
		return _uncertain("unsupported_direction")
	if second.map_cell != first.map_cell + ScreenshotRoomPropertyGrid.direction_offset(direction):
		return _uncertain("non_neighboring_rooms")
	
	var vertical: bool = direction == ScreenshotRoomPropertyGrid.Direction.RIGHT
	var a_rect: Rect2 = first.source_rect_px
	var b_rect: Rect2 = second.source_rect_px
	var line: float = (a_rect.end.x + b_rect.position.x) * 0.5 if vertical \
		else (a_rect.end.y + b_rect.position.y) * 0.5
	var span_start: float = maxf(a_rect.position.y, b_rect.position.y) if vertical \
		else maxf(a_rect.position.x, b_rect.position.x)
	var span_end: float = minf(a_rect.end.y, b_rect.end.y) if vertical \
		else minf(a_rect.end.x, b_rect.end.x)
	var side_a: float = a_rect.size.x if vertical else a_rect.size.y
	var side_b: float = b_rect.size.x if vertical else b_rect.size.y
	var gap: float = a_rect.end.x - b_rect.position.x if vertical \
		else a_rect.end.y - b_rect.position.y
	if absf(gap) > 0.5 or absf(side_a - side_b) > 0.5 \
			or minf(side_a, side_b) < 12.0 or span_end - span_start < 12.0:
		return _uncertain("invalid_shared_edge_geometry")
	
	var cell_side: float = minf(side_a, side_b)
	var far_offset: float = cell_side * FAR_INTERIOR_RATIO
	var near_offset: float = cell_side * NEAR_INTERIOR_RATIO
	var alignment_radius: int = maxi(1, roundi(cell_side * BAND_ALIGNMENT_RATIO))
	var valid: int = 0
	var dividers: int = 0
	var bridges: int = 0
	var ambiguous: int = 0
	var current_bridge_run: int = 0
	var longest_bridge_run: int = 0
	var center_bridge: bool = false
	var average_drop: float = 0.0
	var band_luma_sum: float = 0.0
	var band_contrast_sum: float = 0.0
	var shifted_band_slices: int = 0
	var slice_evidence: Array[Dictionary] = []
	
	# Inspect the same physical border at positions away from the room corners.
	for fraction in EDGE_FRACTIONS:
		var along: float = lerpf(span_start, span_end, float(fraction))
		var probe: Dictionary = _sample_profile(
			source, line, along, vertical, far_offset, near_offset, alignment_radius
		)
		if not bool(probe.get("available", false)):
			current_bridge_run = 0
			continue
		valid += 1
		var far_a: float = float(probe["far_a"])
		var far_b: float = float(probe["far_b"])
		var near_a: float = float(probe["near_a"])
		var near_b: float = float(probe["near_b"])
		var center: float = float(probe["center"])
		var band_luma: float = float(probe["band_luma"])
		var band_shift: int = int(probe["band_shift_px"])
		var original_drop: float = minf(far_a, far_b) - center
		var side_a_contrast: float = maxf(far_a, near_a) - band_luma
		var side_b_contrast: float = maxf(far_b, near_b) - band_luma
		var strongest_contrast: float = maxf(side_a_contrast, side_b_contrast)
		average_drop += original_drop
		band_luma_sum += band_luma
		band_contrast_sum += strongest_contrast
		if band_shift != 0:
			shifted_band_slices += 1
		
		# A genuine divider is a dark strip close to the shared line with
		# distinguishable room foreground on at least one of its two sides.
		var divider: bool = band_luma <= MAX_DIVIDER_LUMA \
			and strongest_contrast >= MIN_DIVIDER_CONTEXT_DROP \
			and minf(side_a_contrast, side_b_contrast) >= MIN_OPPOSITE_SIDE_CONTEXT
		
		# A bridge must preserve visible foreground across the shared boundary.
		# Allow brighter center pixels while limiting drops toward a dark divider.
		var bridge: bool = center >= MIN_FOREGROUND_LUMA \
			and far_a >= MIN_FOREGROUND_LUMA and far_b >= MIN_FOREGROUND_LUMA \
			and center >= far_a - MAX_BRIDGE_DROP \
			and center >= far_b - MAX_BRIDGE_DROP \
			and absf(far_a - far_b) <= MAX_BRIDGE_SIDE_DIFFERENCE \
			and near_a >= far_a - MAX_BRIDGE_DROP \
			and near_b >= far_b - MAX_BRIDGE_DROP
		
		var classification: String = "ambiguous"
		if divider:
			# Sustained near-line darkness takes precedence over a bright
			# center pixel caused by a slightly displaced border.
			dividers += 1
			current_bridge_run = 0
			classification = "divider"
		elif bridge:
			bridges += 1
			current_bridge_run += 1
			longest_bridge_run = maxi(longest_bridge_run, current_bridge_run)
			if is_equal_approx(float(fraction), 0.5):
				center_bridge = true
			classification = "bridge"
		else:
			ambiguous += 1
			current_bridge_run = 0
		
		# Retain a small, source-aligned diagnostic record for local inspection.
		slice_evidence.append({
			"fraction": float(fraction),
			"kind": classification,
			"center_luma": center,
			"band_luma": band_luma,
			"band_shift_px": band_shift,
			"far_a_luma": far_a,
			"near_a_luma": near_a,
			"far_b_luma": far_b,
			"near_b_luma": near_b,
			"side_a_contrast": side_a_contrast,
			"side_b_contrast": side_b_contrast,
			"divider_candidate": divider,
			"bridge_candidate": bridge,
		})
	
	var evidence: Dictionary = {
		"reason": "mixed_boundary_evidence",
		"valid_slices": valid,
		"divider_slices": dividers,
		"bridge_slices": bridges,
		"ambiguous_slices": ambiguous,
		"longest_bridge_run": longest_bridge_run,
		"center_bridge": center_bridge,
		"mean_luma_drop": average_drop / float(valid) if valid > 0 else 0.0,
		"mean_band_luma": band_luma_sum / float(valid) if valid > 0 else 0.0,
		"mean_band_contrast": band_contrast_sum / float(valid) if valid > 0 else 0.0,
		"shifted_band_slices": shifted_band_slices,
		"slice_profiles": slice_evidence,
		"grid_line_px": line,
		"span_start_px": span_start,
		"span_end_px": span_end,
		"cell_span_px": cell_side,
	}
	if valid < MIN_VALID_SAMPLES:
		evidence["reason"] = "insufficient_visible_slices"
		return {"state": ScreenshotRoomPropertyResult.State.UNCERTAIN,
			"confidence": 0.0, "evidence": evidence}
	
	# Four unopposed dark bands support a divider; contradictory bridge
	# evidence still prevents a forced separation.
	if (dividers >= MIN_AGREEING_SAMPLES and bridges <= 1) \
			or (dividers >= MIN_UNOPPOSED_DIVIDER_SAMPLES and bridges == 0):
		evidence["reason"] = "consistent_dark_band"
		return {"state": ScreenshotRoomPropertyResult.State.ABSENT,
			"confidence": minf(0.95, float(dividers) / float(EDGE_FRACTIONS.size())),
			"evidence": evidence}
	if bridges >= MIN_AGREEING_SAMPLES and dividers <= 1:
		evidence["reason"] = "consistent_foreground_continuity"
		return {"state": ScreenshotRoomPropertyResult.State.PRESENT,
			"confidence": minf(0.95, float(bridges) / float(EDGE_FRACTIONS.size())),
			"evidence": evidence}
	
	# A continuous central join with no divider evidence remains valid even when
	# decorative pixels make a few outer samples inconclusive.
	if bridges >= MIN_UNOPPOSED_BRIDGE_SAMPLES and dividers == 0 \
			and longest_bridge_run >= MIN_UNOPPOSED_BRIDGE_SAMPLES and center_bridge:
		evidence["reason"] = "unopposed_central_foreground_continuity"
		return {"state": ScreenshotRoomPropertyResult.State.PRESENT,
			"confidence": minf(0.95, float(bridges) / float(EDGE_FRACTIONS.size())),
			"evidence": evidence}
	return {"state": ScreenshotRoomPropertyResult.State.UNCERTAIN,
		"confidence": 0.0, "evidence": evidence}


## Builds an explicit unknown result for missing or unmeasurable geometry.
static func _uncertain(reason: String) -> Dictionary:
	return {"state": ScreenshotRoomPropertyResult.State.UNCERTAIN,
		"confidence": 0.0, "evidence": {"reason": reason}}

#endregion


#region Pixel Sampling

## Measures a narrow dark band near the exact shared grid line and both room interiors.
static func _sample_profile(
	source: Image, line: float, along: float, vertical: bool,
	far_offset: float, near_offset: float, alignment_radius: int
) -> Dictionary:
	var far_a: float = _luma_at(source, line, along, -far_offset, vertical)
	var far_b: float = _luma_at(source, line, along, far_offset, vertical)
	var near_a: float = _luma_at(source, line, along, -near_offset, vertical)
	var near_b: float = _luma_at(source, line, along, near_offset, vertical)
	if minf(minf(far_a, far_b), minf(near_a, near_b)) < 0.0:
		return {"available": false}
	
	var center: float = -1.0
	var darkest_band: float = INF
	var band_shift: int = 0
	for shift in range(-alignment_radius, alignment_radius + 1):
		var band_pixels: Array[float] = []
		for delta in range(-CENTER_SAMPLE_RADIUS_PX, CENTER_SAMPLE_RADIUS_PX + 1):
			var brightness: float = _luma_at(
				source, line, along, float(shift + delta), vertical
			)
			if brightness < 0.0:
				return {"available": false}
			band_pixels.append(brightness)
		band_pixels.sort()
		var band_median: float = band_pixels[floori(float(band_pixels.size()) / 2.0)]
		if shift == 0:
			center = band_median
		if band_median < darkest_band:
			darkest_band = band_median
			band_shift = shift
	
	# The three-pixel median rejects a lone dark speck. Searching near the
	# shared line accommodates subpixel rounding and slightly displaced art.
	return {
		"available": true,
		"far_a": far_a,
		"far_b": far_b,
		"near_a": near_a,
		"near_b": near_b,
		"center": center,
		"band_luma": darkest_band,
		"band_shift_px": band_shift,
	}


## Returns luminance in source-pixel coordinates, or -1 outside the image.
static func _luma_at(
	source: Image, line: float, along: float, offset: float, vertical: bool
) -> float:
	var x: int = roundi(line + offset) if vertical else roundi(along)
	var y: int = roundi(along) if vertical else roundi(line + offset)
	if x < 0 or y < 0 or x >= source.get_width() or y >= source.get_height():
		return -1.0
	var color: Color = source.get_pixel(x, y)
	return (0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b) * 255.0

#endregion
