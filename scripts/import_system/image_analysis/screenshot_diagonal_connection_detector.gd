class_name ScreenshotDiagonalConnectionDetector
extends Node


signal progress_changed(operation: String, completed: int, total: int)
signal pair_started(map_cell: Vector2i, direction: int)


## Determines how many valid two-step cardinal routes establish a diagonal connection.
enum InferenceMode {
	ANY_INDIRECT_PATH,
	BOTH_INDIRECT_PATHS,
}


# Choose the inference rule used during normal screenshot imports.
const ACTIVE_INFERENCE_MODE: InferenceMode = InferenceMode.BOTH_INDIRECT_PATHS


var _analyzing: bool = false
var _cancel_requested: bool = false
var _last_error: String = ""


#region Lifecycle

## Requests a graceful stop at the next rendered-frame checkpoint.
func request_cancel() -> void:
	_cancel_requested = true


## Returns whether the current detector operation is still active.
func is_analyzing() -> bool:
	return _analyzing


## Returns the last failure reason or the cancellation status.
func get_last_error() -> String:
	return _last_error


## Infers each diagonal room pair once from finalized cardinal observations.
func analyze(properties: ScreenshotRoomPropertyGrid) -> bool:
	if _analyzing:
		_last_error = "Diagonal connection analysis is already running."
		return false
	if properties == null or not properties.matches_cell_grid(properties.get_cell_grid()) \
			or not properties.has_complete_cardinal_connections():
		_last_error = "Diagonal connection analysis requires completed cardinal observations."
		return false
	
	_analyzing = true
	_cancel_requested = false
	_last_error = ""
	var pairs: Array[ScreenshotRoomPropertyResult] = properties.get_diagonal_connections()
	var total: int = pairs.size()
	progress_changed.emit("Inferring diagonal room connections", 0, total)
	await get_tree().process_frame
	
	for index in range(total):
		if _cancel_requested:
			return _abort()
		var pair: ScreenshotRoomPropertyResult = pairs[index]
		if not properties.owns_result(pair) \
				or pair.state != ScreenshotRoomPropertyResult.State.NOT_ANALYZED:
			_last_error = "Diagonal observations changed during analysis."
			return _abort(false)
		pair_started.emit(pair.cell_a, pair.direction_from_a)
		# Let the preview show the active room before its result is committed.
		await get_tree().process_frame
		if _cancel_requested:
			return _abort()
		
		var evaluation: Dictionary = evaluate_pair(properties, pair, ACTIVE_INFERENCE_MODE)
		if not properties.set_connection_result(
			pair.cell_a, pair.direction_from_a, evaluation["state"],
			float(evaluation["confidence"]), evaluation["evidence"]
		):
			_last_error = "Cannot commit a diagonal connection observation."
			return _abort(false)
		progress_changed.emit("Inferring diagonal room connections", index + 1, total)
		# Display the committed result before examining another pair.
		await get_tree().process_frame
	
	if _cancel_requested:
		return _abort()
	_analyzing = false
	return true


## Ends work without marking a partially evaluated collection as complete.
func _abort(cancelled: bool = true) -> bool:
	if cancelled:
		_last_error = "cancelled"
	_analyzing = false
	return false

#endregion


#region Pair Inference

## Combines two indirect cardinal routes into one reciprocal diagonal result.
static func evaluate_pair(
	properties: ScreenshotRoomPropertyGrid, pair: ScreenshotRoomPropertyResult,
	mode: InferenceMode = ACTIVE_INFERENCE_MODE
) -> Dictionary:
	if properties == null or pair == null or not properties.owns_result(pair) \
			or ScreenshotRoomPropertyGrid.is_cardinal(pair.direction_from_a):
		return _uncertain("invalid_diagonal_pair")
	if not properties.has_complete_cardinal_connections():
		return _uncertain("cardinal_connections_incomplete")
	
	var first: Vector2i = pair.cell_a
	var second: Vector2i = pair.cell_b
	var offset: Vector2i = second - first
	if absi(offset.x) != 1 or absi(offset.y) != 1:
		return _uncertain("non_diagonal_neighbors")
	
	# The two corner routes pass through different orthogonal neighbors.
	var via_horizontal := Vector2i(second.x, first.y)
	var via_vertical := Vector2i(first.x, second.y)
	var horizontal_route: Dictionary = _inspect_route(properties, first, via_horizontal, second)
	var vertical_route: Dictionary = _inspect_route(properties, first, via_vertical, second)
	var state: ScreenshotRoomPropertyResult.State = ScreenshotRoomPropertyResult.State.UNCERTAIN
	var confidence: float = 0.0
	var horizontal_state: int = int(horizontal_route["state"])
	var vertical_state: int = int(vertical_route["state"])
	
	match mode:
		InferenceMode.ANY_INDIRECT_PATH:
			if horizontal_state == ScreenshotRoomPropertyResult.State.PRESENT \
					or vertical_state == ScreenshotRoomPropertyResult.State.PRESENT:
				state = ScreenshotRoomPropertyResult.State.PRESENT
				confidence = maxf(
					float(horizontal_route["confidence"]) if horizontal_state == state else 0.0,
					float(vertical_route["confidence"]) if vertical_state == state else 0.0
				)
			elif horizontal_state == ScreenshotRoomPropertyResult.State.ABSENT \
					and vertical_state == ScreenshotRoomPropertyResult.State.ABSENT:
				state = ScreenshotRoomPropertyResult.State.ABSENT
				confidence = minf(float(horizontal_route["confidence"]), float(vertical_route["confidence"]))
		InferenceMode.BOTH_INDIRECT_PATHS:
			if horizontal_state == ScreenshotRoomPropertyResult.State.ABSENT \
					or vertical_state == ScreenshotRoomPropertyResult.State.ABSENT:
				state = ScreenshotRoomPropertyResult.State.ABSENT
				confidence = maxf(
					float(horizontal_route["confidence"]) if horizontal_state == state else 0.0,
					float(vertical_route["confidence"]) if vertical_state == state else 0.0
				)
			elif horizontal_state == ScreenshotRoomPropertyResult.State.PRESENT \
					and vertical_state == ScreenshotRoomPropertyResult.State.PRESENT:
				state = ScreenshotRoomPropertyResult.State.PRESENT
				confidence = minf(float(horizontal_route["confidence"]), float(vertical_route["confidence"]))
		_:
			return _uncertain("unsupported_inference_mode")
	
	return {
		"state": state,
		"confidence": confidence,
		"evidence": {
			"reason": "indirect_cardinal_routes",
			"inference_mode": mode,
			"via_horizontal": horizontal_route,
			"via_vertical": vertical_route,
		},
	}


## Evaluates whether a two-edge route through one intermediate room is usable.
static func _inspect_route(
	properties: ScreenshotRoomPropertyGrid,
	first: Vector2i, via: Vector2i, second: Vector2i
) -> Dictionary:
	var first_direction: int = _direction_between(first, via)
	var second_direction: int = _direction_between(via, second)
	var first_edge: ScreenshotRoomPropertyResult = properties.get_connection(first, first_direction)
	var second_edge: ScreenshotRoomPropertyResult = properties.get_connection(via, second_direction)
	var evidence: Dictionary = {"intermediate_cell": via}
	
	# A missing intermediate room means there is no two-step cardinal route.
	if first_edge == null or second_edge == null:
		evidence["state"] = ScreenshotRoomPropertyResult.State.ABSENT
		evidence["confidence"] = 1.0
		evidence["reason"] = "missing_cardinal_route"
		return evidence
	
	evidence["first_edge_state"] = first_edge.state
	evidence["second_edge_state"] = second_edge.state
	if first_edge.state == ScreenshotRoomPropertyResult.State.ABSENT \
			or second_edge.state == ScreenshotRoomPropertyResult.State.ABSENT:
		evidence["state"] = ScreenshotRoomPropertyResult.State.ABSENT
		evidence["confidence"] = maxf(
			first_edge.confidence if first_edge.state == ScreenshotRoomPropertyResult.State.ABSENT else 0.0,
			second_edge.confidence if second_edge.state == ScreenshotRoomPropertyResult.State.ABSENT else 0.0
		)
		evidence["reason"] = "separated_cardinal_edge"
	elif first_edge.state == ScreenshotRoomPropertyResult.State.PRESENT \
			and second_edge.state == ScreenshotRoomPropertyResult.State.PRESENT:
		evidence["state"] = ScreenshotRoomPropertyResult.State.PRESENT
		evidence["confidence"] = minf(first_edge.confidence, second_edge.confidence)
		evidence["reason"] = "connected_cardinal_route"
	else:
		evidence["state"] = ScreenshotRoomPropertyResult.State.UNCERTAIN
		evidence["confidence"] = 0.0
		evidence["reason"] = "unresolved_cardinal_edge"
	return evidence


## Converts one orthogonal neighbor offset to its stored connection direction.
static func _direction_between(first: Vector2i, second: Vector2i) -> int:
	var offset: Vector2i = second - first
	if offset == Vector2i.RIGHT:
		return ScreenshotRoomPropertyGrid.Direction.RIGHT
	if offset == Vector2i.LEFT:
		return ScreenshotRoomPropertyGrid.Direction.LEFT
	if offset == Vector2i.UP:
		return ScreenshotRoomPropertyGrid.Direction.UP
	if offset == Vector2i.DOWN:
		return ScreenshotRoomPropertyGrid.Direction.DOWN
	return -1


## Produces an explicit unknown result when an observation cannot be evaluated.
static func _uncertain(reason: String) -> Dictionary:
	return {
		"state": ScreenshotRoomPropertyResult.State.UNCERTAIN,
		"confidence": 0.0,
		"evidence": {"reason": reason},
	}

#endregion
