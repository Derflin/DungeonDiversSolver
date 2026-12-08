class_name ScreenshotCellSharedEdgeAnalyzer
extends Node


signal progress_changed(operation: String, completed: int, total: int)


# This stage measures the geometry of the game's *shared* room-shadow edges.
# No occupancy labels, connection flags, map state, or room sprites are touched.
# All distances are expressed relative to the measured cell spacing.
const EDGE_FRACTIONS := [0.20, 0.30, 0.40, 0.50, 0.60, 0.70, 0.80]
const MAX_SCAN_FRACTION: float = 0.22
const MAX_ABSOLUTE_DARK_LUMA: float = 30.0
const MIN_LOCAL_DARK_CONTRAST: float = 8.0
const CENTER_ALIGNMENT_FRACTION: float = 0.045
const MIN_FOREGROUND_LUMA_FOR_BRIDGE: float = 65.0
const MAX_BRIDGE_LUMA_DIFFERENCE: float = 23.0
const MIN_REPORT_FRACTION: float = 0.43
const MIN_PARTIAL_DARK_SAMPLES: int = 3
const MIN_FULL_EDGE_BRIDGE_FRACTION: float = 0.80
const EDGES_PER_FRAME: int = 12


var _analyzing: bool = false
var _cancel_requested: bool = false
var _last_error: String = ""


#region Processing Lifecycle

## Requests cancellation at the next cooperative edge batch.
func request_cancel() -> void:
	_cancel_requested = true


## Reports whether the shared-edge measurement pass is still active.
func is_analyzing() -> bool:
	return _analyzing


## Returns a diagnostic failure reason after an unsuccessful measurement pass.
func get_last_error() -> String:
	return _last_error


## Samples all internal shared edges once, before occupancy classification.
## Returns false on invalid input or cancellation and clears incomplete results.
func analyze(source: Image, grid: ScreenshotCellGrid) -> bool:
	if _analyzing:
		_last_error = "Shared-edge analysis is already running."
		return false
	if source == null or source.is_empty() or grid == null or not grid.is_complete() \
			or grid.source_image_size != source.get_size():
		_last_error = "Shared-edge analysis requires a complete current-image cell grid."
		return false
	
	_analyzing = true
	_cancel_requested = false
	_last_error = ""
	grid.clear_shared_edges()
	var width: int = grid.grid_size.x
	var height: int = grid.grid_size.y
	var total: int = (width - 1) * height + width * (height - 1)
	var completed: int = 0
	progress_changed.emit("Measuring shared room-shadow edges", 0, total)
	await get_tree().process_frame
	
	# Vertical shared edges: A is left and B is right.
	for y in range(height):
		for x in range(width - 1):
			if _cancel_requested:
				return _abort(grid)
			var a: ScreenshotCellObservation = grid.get_cell(Vector2i(x, y))
			var b: ScreenshotCellObservation = grid.get_cell(Vector2i(x + 1, y))
			var edge: ScreenshotSharedEdgeObservation = _measure_edge(
				source, a, b, ScreenshotSharedEdgeObservation.EdgeOrientation.VERTICAL
			)
			if not grid.append_shared_edge(edge):
				_last_error = "Cannot store a vertical shared-edge observation."
				return _abort(grid, false)
			completed += 1
			progress_changed.emit("Measuring shared room-shadow edges", completed, total)
			if completed % EDGES_PER_FRAME == 0:
				await get_tree().process_frame
	
	# Horizontal shared edges: A is above and B is below.
	for y in range(height - 1):
		for x in range(width):
			if _cancel_requested:
				return _abort(grid)
			var a: ScreenshotCellObservation = grid.get_cell(Vector2i(x, y))
			var b: ScreenshotCellObservation = grid.get_cell(Vector2i(x, y + 1))
			var edge: ScreenshotSharedEdgeObservation = _measure_edge(
				source, a, b, ScreenshotSharedEdgeObservation.EdgeOrientation.HORIZONTAL
			)
			if not grid.append_shared_edge(edge):
				_last_error = "Cannot store a horizontal shared-edge observation."
				return _abort(grid, false)
			completed += 1
			progress_changed.emit("Measuring shared room-shadow edges", completed, total)
			if completed % EDGES_PER_FRAME == 0:
				await get_tree().process_frame
	
	if _cancel_requested:
		return _abort(grid)
	if not grid.has_complete_shared_edges():
		_last_error = "Shared-edge measurements are incomplete."
		return _abort(grid, false)
	
	# Interpret measured width and spill only after the raw edge pass is complete.
	# Does not change raw pixel scores, checked constraints, or occupancy.
	if not ScreenshotSharedEdgeBandClassifier.classify_grid(grid):
		_last_error = "Cannot classify shared-edge band geometry."
		return _abort(grid, false)
	
	_analyzing = false
	return true


## Clears all partial measurements on cancellation or invalid geometry.
func _abort(grid: ScreenshotCellGrid, cancelled: bool = true) -> bool:
	if grid != null:
		grid.clear_shared_edges()
	if cancelled:
		_last_error = "cancelled"
	_analyzing = false
	return false

#endregion


#region Shared-Edge Sampling

## Records observed dark-band shape across an A/B grid line; never decides occupancy.
static func _measure_edge(
	source: Image, a: ScreenshotCellObservation, b: ScreenshotCellObservation,
	orientation: ScreenshotSharedEdgeObservation.EdgeOrientation,
) -> ScreenshotSharedEdgeObservation:
	var edge := ScreenshotSharedEdgeObservation.new()
	edge.orientation = orientation
	edge.cell_a = a.map_cell
	edge.cell_b = b.map_cell
	var first: Rect2 = a.source_rect_px
	var second: Rect2 = b.source_rect_px
	var size_a: float
	var size_b: float
	if orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.VERTICAL:
		edge.source_line_px = (first.end.x + second.position.x) * 0.5
		edge.source_span_start_px = maxf(first.position.y, second.position.y)
		edge.source_span_end_px = minf(first.end.y, second.end.y)
		size_a = first.size.x
		size_b = second.size.x
	else:
		edge.source_line_px = (first.end.y + second.position.y) * 0.5
		edge.source_span_start_px = maxf(first.position.x, second.position.x)
		edge.source_span_end_px = minf(first.end.x, second.end.x)
		size_a = first.size.y
		size_b = second.size.y
	
	var geometry_gap: float = first.end.x - second.position.x \
		if orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.VERTICAL \
		else first.end.y - second.position.y
	if absf(size_a - size_b) > 0.5 or absf(geometry_gap) > 0.5:
		edge.reason = "inconsistent_grid_geometry"
		return edge
	var cell_side: float = minf(size_a, size_b)
	edge.grid_cell_span_px = cell_side
	var span: float = edge.source_span_end_px - edge.source_span_start_px
	if cell_side < 12.0 or span < 12.0:
		edge.reason = "insufficient_edge_geometry"
		return edge
	
	var radius: int = maxi(3, roundi(cell_side * MAX_SCAN_FRACTION))
	var center_tolerance: int = maxi(1, roundi(cell_side * CENTER_ALIGNMENT_FRACTION))
	var width_sum: float = 0.0
	var spill_a_sum: float = 0.0
	var spill_b_sum: float = 0.0
	var threshold_sum: float = 0.0
	var dark_count: int = 0
	var bridge_count: int = 0
	var ambiguous_count: int = 0
	var usable_count: int = 0
	
	# Exclude corners where shadows from diagonal neighbors may spill in.
	# Middle-of-edge samples also reveal whether a full-edge join is present.
	for fraction in EDGE_FRACTIONS:
		var along: float = edge.source_span_start_px + fraction * span
		var result: Dictionary = _sample_cross_section(
			source, edge.source_line_px, along, radius, center_tolerance, orientation
		)
		if not bool(result.get("available", false)):
			continue
		usable_count += 1
		if bool(result.get("ambiguous_dark_context", false)):
			ambiguous_count += 1
			continue
		if bool(result.get("dark_band", false)):
			dark_count += 1
			width_sum += float(result["band_width_px"])
			spill_a_sum += float(result["spill_a_px"])
			spill_b_sum += float(result["spill_b_px"])
			threshold_sum += float(result["threshold"])
		elif bool(result.get("bridge_candidate", false)):
			bridge_count += 1
	
	edge.sample_count = EDGE_FRACTIONS.size()
	edge.valid_samples = usable_count
	edge.ambiguous_dark_samples = ambiguous_count
	edge.dark_band_samples = dark_count
	edge.bridge_candidate_samples = bridge_count
	if usable_count == 0:
		edge.reason = "edge_outside_source_or_partially_clipped"
		return edge
	if dark_count > 0:
		edge.mean_band_width_px = width_sum / float(dark_count)
		edge.mean_spill_a_px = spill_a_sum / float(dark_count)
		edge.mean_spill_b_px = spill_b_sum / float(dark_count)
		edge.mean_dark_threshold = threshold_sum / float(dark_count)
	edge.dark_band_fraction = float(dark_count) / float(usable_count)
	edge.bridge_candidate_fraction = float(bridge_count) / float(usable_count)
	if ambiguous_count == usable_count:
		edge.state = ScreenshotSharedEdgeObservation.EvidenceState.AMBIGUOUS
		edge.reason = "dark_room_or_background_merges_with_shadow"
	elif edge.dark_band_fraction >= MIN_REPORT_FRACTION:
		edge.state = ScreenshotSharedEdgeObservation.EvidenceState.DARK_BAND_OBSERVED
		edge.reason = "dark_band_near_shared_grid_line"
	elif edge.bridge_candidate_fraction >= MIN_FULL_EDGE_BRIDGE_FRACTION:
		edge.state = ScreenshotSharedEdgeObservation.EvidenceState.BRIDGE_CANDIDATE
		edge.reason = "possible_full_edge_foreground_continuity"
	elif dark_count >= MIN_PARTIAL_DARK_SAMPLES and ambiguous_count == 0:
		# Three out of seven is useful partial evidence (3/7 < 0.43).
		# Do not promote it to a verified shadow or alter the measured width.
		edge.state = ScreenshotSharedEdgeObservation.EvidenceState.PARTIAL_DARK_BAND
		edge.reason = "partial_dark_band_three_of_seven"
	elif ambiguous_count > 0:
		edge.state = ScreenshotSharedEdgeObservation.EvidenceState.AMBIGUOUS
		edge.reason = "mixed_or_dark_context"
	else:
		edge.state = ScreenshotSharedEdgeObservation.EvidenceState.NO_CLEAR_STRUCTURE
		edge.reason = "no_consistent_dark_band_or_bridge_evidence"
	return edge


## Samples a short normal profile across the known boundary between two cells.
## The dark-band threshold adapts to both sides; a dark secret-room interior
## makes the measurement ambiguous rather than manufacturing a shadow width.
static func _sample_cross_section(
	source: Image, line: float, along: float, radius: int, alignment: int,
	orientation: int
) -> Dictionary:
	var samples: Array[float] = []
	for offset in range(-radius, radius + 1):
		var point: Vector2
		if orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.VERTICAL:
			point = Vector2(line + float(offset), along)
		else:
			point = Vector2(along, line + float(offset))
		var x: int = roundi(point.x)
		var y: int = roundi(point.y)
		if x < 0 or y < 0 or x >= source.get_width() or y >= source.get_height():
			return {"available": false}
		samples.append(_luma(source.get_pixel(x, y)))
	
	var far_a: float = samples[0]
	var far_b: float = samples[samples.size() - 1]
	var center: float = samples[radius]
	var threshold: float = minf(
		MAX_ABSOLUTE_DARK_LUMA,
		minf(far_a, far_b) - MIN_LOCAL_DARK_CONTRAST
	)
	if threshold <= 0.0:
		return {"available": true, "ambiguous_dark_context": true}
	
	# Find a dark run anchored at or close to the known grid-line position.
	var anchor: int = -1
	for displacement in range(alignment + 1):
		var left_index: int = radius - displacement
		var right_index: int = radius + displacement
		if samples[left_index] <= threshold:
			anchor = left_index
			break
		if samples[right_index] <= threshold:
			anchor = right_index
			break
	if anchor >= 0:
		var left: int = anchor
		var right: int = anchor
		while left > 0 and samples[left - 1] <= threshold:
			left -= 1
		while right + 1 < samples.size() and samples[right + 1] <= threshold:
			right += 1
		# Positions are relative to the shared grid line, not cell membership.
		return {
			"available": true,
			"dark_band": true,
			"band_width_px": float(right - left + 1),
			"spill_a_px": float(maxi(0, radius - left)),
			"spill_b_px": float(maxi(0, right - radius)),
			"threshold": threshold,
		}
	
	# A full-edge join is only a *candidate* if the central pixels resemble
	# both bright interiors. Two dark background cells cannot satisfy this.
	var bridge: bool = far_a >= MIN_FOREGROUND_LUMA_FOR_BRIDGE \
			and far_b >= MIN_FOREGROUND_LUMA_FOR_BRIDGE \
			and absf(center - far_a) <= MAX_BRIDGE_LUMA_DIFFERENCE \
			and absf(center - far_b) <= MAX_BRIDGE_LUMA_DIFFERENCE
	return {"available": true, "bridge_candidate": bridge}


## Returns source pixel luminance in 0..255 without assuming a floor texture.
static func _luma(color: Color) -> float:
	return (0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b) * 255.0

#endregion
