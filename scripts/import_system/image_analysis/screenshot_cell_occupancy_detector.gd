class_name ScreenshotCellOccupancyDetector
extends Node


signal cell_started(cell: ScreenshotCellObservation, completed: int, total: int)
signal cell_classified(cell: ScreenshotCellObservation, completed: int, total: int)
signal progress_changed(operation: String, completed: int, total: int)


# Initial conservative heuristics, not calibrated probabilities. Tune against
# manually labelled screenshots, never against the solver's approximate sprites.
const MIN_SAMPLE_COVERAGE: float = 0.90
const MIN_CELL_SIDE_PX: float = 12.0
const MIN_STRIPE_OVERLAP: float = 0.75
const ROOM_SCORE_MIN: float = 0.60
const EMPTY_SCORE_MAX: float = 0.24
const BORDER_ROOM_MIN: float = 0.37
const BORDER_EMPTY_MAX: float = 0.18
const INTERIOR_ROOM_MIN: float = 0.76
# A room interior may be exposed even when adjacent rooms hide every border.
const BRIGHT_INTERIOR_ROOM_MIN: float = 0.90
# Empty is a positive background match, not simply the absence of a room rim.
const EMPTY_LUMA_SIMILARITY_MAX: float = 6.0
const INTERIOR_EMPTY_MAX: float = 0.23
const MAX_EMPTY_INTERIOR_SPREAD: float = 18.0
const SAMPLE_POSITIONS := [0.15, 0.29, 0.42, 0.58, 0.71, 0.85]


var _cancel_requested: bool = false
var _analyzing: bool = false
var _last_error: String = ""


#region Processing Lifecycle

## Cancels recognition at the next cell boundary without applying map changes.
func request_cancel() -> void:
	_cancel_requested = true


## Returns whether a recognition pass is currently running.
func is_analyzing() -> bool:
	return _analyzing


## Reports cancellation or an input error after an unsuccessful analysis.
func get_last_error() -> String:
	return _last_error


## Classifies eligible visible cells in their accepted logical-map coordinates.
## Returns false on invalid input or cancellation; never writes game state.
func analyze(source: Image, result: ScreenshotGridResult, grid: ScreenshotCellGrid) -> bool:
	if _analyzing:
		_last_error = "Occupancy analysis is already running."
		return false
	if not _is_valid_input(source, result, grid):
		_last_error = "The source image, grid geometry or visibility records are invalid."
		return false
	
	_analyzing = true
	_last_error = ""
	_cancel_requested = false
	var eligible: Array[ScreenshotCellObservation] = []
	for cell in grid.get_cells():
		# Cells without image evidence must remain NOT_ANALYZED, never EMPTY.
		if cell.has_visible_pixels():
			eligible.append(cell)
		else:
			cell.occupancy = ScreenshotCellObservation.Occupancy.NOT_ANALYZED
			cell.occupancy_confidence = 0.0
			cell.occupancy_evidence = {"reason": "offscreen"}
	
	# The background reference comes from this screenshot, not a hardcoded floor
	# texture or a solver sprite. It is only supporting evidence for borders.
	var background_luma: float = _estimate_background_luma(source, eligible)
	# Collect adaptive color/texture evidence independently of the 3A.2
	# occupancy decisions. Do not use these features as room scores yet.
	var interior_analyzer := ScreenshotCellInteriorEvidenceAnalyzer.new()
	if not interior_analyzer.prepare(source, grid, background_luma):
		_last_error = "Could not prepare screenshot-local interior measurements."
		_analyzing = false
		return false
	var total: int = eligible.size()
	progress_changed.emit("Analyzing room occupancy", 0, total)
	await get_tree().process_frame
	if _cancel_requested:
		_last_error = "cancelled"
		_analyzing = false
		return false
	
	for index in range(total):
		if _cancel_requested:
			_last_error = "cancelled"
			_analyzing = false
			return false
		var cell: ScreenshotCellObservation = eligible[index]
		cell_started.emit(cell, index, total)
		# One frame yield per cell makes the next pink processing marker visible.
		# The previous completed classification is drawn during that same frame.
		await get_tree().process_frame
		if _cancel_requested:
			_last_error = "cancelled"
			_analyzing = false
			return false
		_classify_cell(source, result, cell, background_luma)
		# Store additional diagnostics after the original decision. Never
		# replace its reason, score, or occupancy status.
		cell.occupancy_evidence.merge(interior_analyzer.measure_cell(source, cell), true)
		progress_changed.emit("Analyzing room occupancy", index + 1, total)
		cell_classified.emit(cell, index + 1, total)
	
	_analyzing = false
	if _cancel_requested:
		_last_error = "cancelled"
		return false
	return true


## Rejects a missing or mismatched source, logical grid, or detector geometry.
func _is_valid_input(source: Image, result: ScreenshotGridResult, grid: ScreenshotCellGrid) -> bool:
	return source != null and not source.is_empty() and result != null \
		and result.has_grid_geometry and grid != null and grid.is_complete() \
		and result.source_size == source.get_size() \
		and grid.source_image_size == source.get_size()

#endregion


#region Classification

## Assigns one evidence-backed outcome, leaving ambiguous cells uncertain.
func _classify_cell(
	source: Image, result: ScreenshotGridResult,
	cell: ScreenshotCellObservation, background_luma: float
) -> void:
	cell.occupancy = ScreenshotCellObservation.Occupancy.UNCERTAIN
	cell.occupancy_confidence = 0.0
	cell.occupancy_evidence = {}
	if cell.visible_area_ratio < MIN_SAMPLE_COVERAGE \
			or minf(cell.source_rect_px.size.x, cell.source_rect_px.size.y) < MIN_CELL_SIDE_PX:
		cell.occupancy_evidence = {
			"reason": "insufficient_image_coverage",
			"visible_ratio": cell.visible_area_ratio,
		}
		return
	
	# Map stripe evidence by source-pixel intersection: stripe grid indices
	# refer to *filtered visible lines*, not the full map or its origin.
	var verified: float = _matching_stripe_confidence(result.striped_cell_evidence, cell)
	var suspected: float = _matching_stripe_confidence(result.suspected_striped_cell_evidence, cell)
	var interior_luma: float = _sample_interior_luma(source, cell.source_rect_px)
	var interior_spread: float = _sample_interior_spread(source, cell.source_rect_px)
	var border_score: float = _measure_border_score(source, cell.source_rect_px)
	var interior_score: float = clampf((interior_luma - background_luma - 8.0) / 42.0, 0.0, 1.0)
	var room_score: float = 0.65 * border_score + 0.35 * interior_score
	
	# Neighboring rooms and connections may hide the entire edge. Very strong
	# interior contrast can therefore independently support occupancy.
	var bright_interior_support: bool = interior_score >= BRIGHT_INTERIOR_ROOM_MIN
	# Dark unusual rooms must not become EMPTY merely for lacking a bright floor.
	var background_like_luma: bool = absf(interior_luma - background_luma) <= EMPTY_LUMA_SIMILARITY_MAX
	
	cell.occupancy_evidence = {
		"border_score": border_score,
		"interior_score": interior_score,
		"room_score": room_score,
		"bright_interior_support": bright_interior_support,
		"background_luma_delta": interior_luma - background_luma,
		"background_like_luma": background_like_luma,
		"interior_luma": interior_luma,
		"interior_spread": interior_spread,
		"background_reference_luma": background_luma,
		"verified_stripe_confidence": verified,
		"suspected_stripe_confidence": suspected,
		"visible_ratio": cell.visible_area_ratio,
	}
	
	if verified > 0.0:
		# Conflicting structural evidence stays uncertain rather than erasing
		# a possible room beneath an overlay or a mismatched stripe marker.
		if room_score >= ROOM_SCORE_MIN:
			cell.occupancy_evidence["reason"] = "room_stripe_conflict"
			return
		cell.occupancy = ScreenshotCellObservation.Occupancy.CHECKED_EMPTY
		cell.occupancy_confidence = verified
		cell.occupancy_evidence["reason"] = "verified_checked_marker"
		return
	if suspected > 0.0:
		cell.occupancy_evidence["reason"] = "suspected_checked_marker"
		return
	
	var structural_room_support: bool = room_score >= ROOM_SCORE_MIN \
			and (border_score >= BORDER_ROOM_MIN or interior_score >= INTERIOR_ROOM_MIN)
	if structural_room_support or bright_interior_support:
		cell.occupancy = ScreenshotCellObservation.Occupancy.ROOM
		# Confidence remains heuristic, not a calibrated probability. A strong
		# interior-only classification should not report the low blended score.
		cell.occupancy_confidence = maxf(room_score, 0.65) if bright_interior_support else room_score
		if bright_interior_support and not structural_room_support:
			cell.occupancy_evidence["reason"] = "strong_interior_without_border"
		else:
			cell.occupancy_evidence["reason"] = "structural_room_support"
	elif room_score <= EMPTY_SCORE_MAX and border_score <= BORDER_EMPTY_MAX \
			and interior_score <= INTERIOR_EMPTY_MAX \
			and interior_spread <= MAX_EMPTY_INTERIOR_SPREAD and background_like_luma:
		cell.occupancy = ScreenshotCellObservation.Occupancy.EMPTY
		cell.occupancy_confidence = 1.0 - room_score
		cell.occupancy_evidence["reason"] = "background_like_empty"
	else:
		cell.occupancy_evidence["reason"] = "ambiguous_structure"

#endregion


#region Stripe Evidence

## Matches stripe markers to the full source rectangle, never raw grid indices.
static func _matching_stripe_confidence(evidence: Array[Dictionary], cell: ScreenshotCellObservation) -> float:
	var best: float = 0.0
	for entry in evidence:
		var rect_variant: Variant = entry.get("source_rect", null)
		if not (rect_variant is Rect2):
			continue
		var rect: Rect2 = rect_variant
		if not rect.has_area():
			continue
		var intersection: Rect2 = rect.intersection(cell.source_rect_px)
		if not intersection.has_area():
			continue
		var overlap: float = intersection.get_area() / minf(rect.get_area(), cell.source_rect_px.get_area())
		var offset: Vector2 = rect.get_center() - cell.source_rect_px.get_center()
		if overlap >= MIN_STRIPE_OVERLAP \
				and absf(offset.x) <= cell.source_rect_px.size.x * 0.20 \
				and absf(offset.y) <= cell.source_rect_px.size.y * 0.20:
			best = maxf(best, clampf(float(entry.get("confidence", 0.0)), 0.0, 1.0))
	return best

#endregion


#region Image Sampling

## Estimates the darker screenshot background from cell interiors; a weak
## reference is safer than treating one reconstructed floor texture as truth.
static func _estimate_background_luma(source: Image, cells: Array[ScreenshotCellObservation]) -> float:
	var values: Array[float] = []
	for cell in cells:
		if cell.visible_area_ratio >= MIN_SAMPLE_COVERAGE:
			values.append(_sample_interior_luma(source, cell.source_rect_px))
	if values.is_empty():
		return 50.0
	values.sort()
	return values[clampi(floori(float(values.size() - 1) * 0.20), 0, values.size() - 1)]


## Samples a distributed set inside the cell, avoiding icons at its center.
static func _sample_interior_luma(source: Image, rect: Rect2) -> float:
	var samples: Array[float] = []
	for fy in [0.23, 0.38, 0.62, 0.77]:
		for fx in [0.23, 0.38, 0.62, 0.77]:
			samples.append(_luma(source, rect.position + rect.size * Vector2(fx, fy)))
	samples.sort()
	# Median is robust to a few bright icons or dark decorations.
	return (samples[7] + samples[8]) * 0.5


## Measures interior texture variation before declaring an unpatterned empty.
## Decorated or unusual dark rooms should preferentially remain uncertain.
static func _sample_interior_spread(source: Image, rect: Rect2) -> float:
	var samples: Array[float] = []
	for fy in [0.23, 0.38, 0.62, 0.77]:
		for fx in [0.23, 0.38, 0.62, 0.77]:
			samples.append(_luma(source, rect.position + rect.size * Vector2(fx, fy)))
	samples.sort()
	return samples[14] - samples[1]


## Measures a broad dark rim relative to the cell's interior, not absolute
## black pixels. Inspect multiple segments so connections may interrupt an edge.
static func _measure_border_score(source: Image, rect: Rect2) -> float:
	var side_scores: Array[float] = []
	for side in range(4):
		var supported: int = 0
		for fraction in SAMPLE_POSITIONS:
			var rim1: Vector2
			var rim2: Vector2
			var interior: Vector2
			match side:
				0: # left
					rim1 = Vector2(0.04, fraction)
					rim2 = Vector2(0.08, fraction)
					interior = Vector2(0.22, fraction)
				1: # right
					rim1 = Vector2(0.96, fraction)
					rim2 = Vector2(0.92, fraction)
					interior = Vector2(0.78, fraction)
				2: # top
					rim1 = Vector2(fraction, 0.04)
					rim2 = Vector2(fraction, 0.08)
					interior = Vector2(fraction, 0.22)
				_: # bottom
					rim1 = Vector2(fraction, 0.96)
					rim2 = Vector2(fraction, 0.92)
					interior = Vector2(fraction, 0.78)
			var first: float = _luma(source, rect.position + rect.size * rim1)
			var second: float = _luma(source, rect.position + rect.size * rim2)
			var inner: float = _luma(source, rect.position + rect.size * interior)
			# A thin grid line alone usually does not satisfy both rim samples.
			if inner - maxf(first, second) >= 13.0:
				supported += 1
		side_scores.append(float(supported) / float(SAMPLE_POSITIONS.size()))
	side_scores.sort()
	# A connected side can be obscured; keep the two strongest independent
	# edges instead of requiring a complete four-sided black frame.
	return (side_scores[2] + side_scores[3]) * 0.5


## Reads source-image luminance in approximately 0..255, preserving colors.
static func _luma(source: Image, pos: Vector2) -> float:
	var px: int = clampi(roundi(pos.x), 0, source.get_width() - 1)
	var py: int = clampi(roundi(pos.y), 0, source.get_height() - 1)
	var color: Color = source.get_pixel(px, py)
	return (0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b) * 255.0

#endregion
