class_name ScreenshotCardinalConnectionDetector
extends Node


signal progress_changed(operation: String, completed: int, total: int)
signal pair_started(map_cell: Vector2i, direction: int)


# Each sample uses the known grid-line position and pixels inside both rooms.
# Border decisions are conservative when image evidence is incomplete or mixed.
const EDGE_FRACTIONS := [0.20, 0.30, 0.40, 0.50, 0.60, 0.70, 0.80]
const FAR_INTERIOR_RATIO: float = 0.18
const NEAR_INTERIOR_RATIO: float = 0.055
const CENTER_SAMPLE_RADIUS_PX: int = 1
const MIN_VALID_SAMPLES: int = 5
const MIN_AGREEING_SAMPLES: int = 5
const MIN_FOREGROUND_LUMA: float = 55.0
const MIN_DIVIDER_DROP: float = 21.0
const MAX_DIVIDER_LUMA: float = 72.0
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

## Distinguishes a visible divider from continuous foreground across one grid line.
## Partially visible rooms and contradictory profiles remain uncertain.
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
	var valid: int = 0
	var dividers: int = 0
	var bridges: int = 0
	var ambiguous: int = 0
	var average_drop: float = 0.0

	# Examine independent slices along the same physical shared boundary.
	for fraction in EDGE_FRACTIONS:
		var along: float = lerpf(span_start, span_end, float(fraction))
		var probe: Dictionary = _sample_profile(
			source, line, along, vertical, far_offset, near_offset
		)
		if not bool(probe.get("available", false)):
			continue
		valid += 1
		var far_a: float = float(probe["far_a"])
		var far_b: float = float(probe["far_b"])
		var near_a: float = float(probe["near_a"])
		var near_b: float = float(probe["near_b"])
		var center: float = float(probe["center"])
		var reference: float = minf(far_a, far_b)
		var drop: float = reference - center
		average_drop += drop

		var divider: bool = reference >= MIN_FOREGROUND_LUMA \
			and center <= MAX_DIVIDER_LUMA and drop >= MIN_DIVIDER_DROP
		var bridge: bool = far_a >= MIN_FOREGROUND_LUMA \
			and far_b >= MIN_FOREGROUND_LUMA and drop <= MAX_BRIDGE_DROP \
			and absf(far_a - far_b) <= MAX_BRIDGE_SIDE_DIFFERENCE \
			and near_a >= far_a - MAX_BRIDGE_DROP \
			and near_b >= far_b - MAX_BRIDGE_DROP
		if divider and not bridge:
			dividers += 1
		elif bridge and not divider:
			bridges += 1
		else:
			ambiguous += 1

	var evidence: Dictionary = {
		"reason": "mixed_boundary_evidence",
		"valid_slices": valid,
		"divider_slices": dividers,
		"bridge_slices": bridges,
		"ambiguous_slices": ambiguous,
		"mean_luma_drop": average_drop / float(valid) if valid > 0 else 0.0,
		"grid_line_px": line,
		"cell_span_px": cell_side,
	}
	if valid < MIN_VALID_SAMPLES:
		evidence["reason"] = "insufficient_visible_slices"
		return {"state": ScreenshotRoomPropertyResult.State.UNCERTAIN,
			"confidence": 0.0, "evidence": evidence}

	# Require a large majority and little contradictory evidence for either decision.
	if dividers >= MIN_AGREEING_SAMPLES and bridges <= 1:
		evidence["reason"] = "consistent_dark_divider"
		return {"state": ScreenshotRoomPropertyResult.State.ABSENT,
			"confidence": minf(0.95, float(dividers) / float(EDGE_FRACTIONS.size())),
			"evidence": evidence}
	if bridges >= MIN_AGREEING_SAMPLES and dividers <= 1:
		evidence["reason"] = "consistent_foreground_continuity"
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

## Samples source-image luminance at the boundary and within both neighboring rooms.
static func _sample_profile(
	source: Image, line: float, along: float, vertical: bool,
	far_offset: float, near_offset: float
) -> Dictionary:
	var far_a: float = _luma_at(source, line, along, -far_offset, vertical)
	var far_b: float = _luma_at(source, line, along, far_offset, vertical)
	var near_a: float = _luma_at(source, line, along, -near_offset, vertical)
	var near_b: float = _luma_at(source, line, along, near_offset, vertical)
	if minf(minf(far_a, far_b), minf(near_a, near_b)) < 0.0:
		return {"available": false}

	# A short median around the exact grid line tolerates pixel rounding.
	var central: Array[float] = []
	for offset in range(-CENTER_SAMPLE_RADIUS_PX, CENTER_SAMPLE_RADIUS_PX + 1):
		var sampled: float = _luma_at(source, line, along, float(offset), vertical)
		if sampled < 0.0:
			return {"available": false}
		central.append(sampled)
	central.sort()
	return {
		"available": true,
		"far_a": far_a,
		"far_b": far_b,
		"near_a": near_a,
		"near_b": near_b,
		"center": central[int(central.size() / 2)],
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
