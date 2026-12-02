class_name ScreenshotSharedEdgeDarkForegroundRefiner
extends RefCounted


# Re-measures dark bands next to unresolved low-luminance foregrounds.
# Accepted results retain their original widths for diagnostic comparison.
const EDGE_FRACTIONS := [0.20, 0.30, 0.40, 0.50, 0.60, 0.70, 0.80]
const MAX_SCAN_FRACTION: float = 0.22
const CENTER_ALIGNMENT_FRACTION: float = 0.045
const MAX_ABSOLUTE_DARK_LUMA: float = 30.0
const MIN_LOCAL_DARK_CONTRAST: float = 8.0
const MIN_SHADOW_THRESHOLD: float = 4.0
const SHADOW_THRESHOLD_MARGIN: float = 4.0
const MAX_FOREGROUND_LUMA: float = 65.0
const MIN_FOREGROUND_CHROMA: float = 19.0
const MAX_FOREGROUND_TEXTURE: float = 32.0
const MAX_BACKGROUND_MATCH_FRACTION: float = 0.80
const MIN_WIDTH_REDUCTION_PX: float = 2.0
const MIN_INITIAL_WIDTH_RATIO: float = 0.095
const MAX_VERIFIED_STRIPE_EVIDENCE: float = 0.50


#region Grid Refinement

## Re-measures eligible shared boundaries without changing cell occupancy.
## Returns the number of updated edges or an error when the grid is incomplete.
static func refine_grid(source: Image, grid: ScreenshotCellGrid) -> Dictionary:
	if source == null or source.is_empty() or grid == null \
			or not grid.is_complete() or not grid.has_complete_shared_edges() \
			or source.get_size() != grid.source_image_size:
		return {"ok": false, "error": "Incomplete source image or cell-grid evidence."}
	
	var considered: int = 0
	var refined: int = 0
	for edge in grid.get_shared_edges():
		if edge == null:
			return {"ok": false, "error": "Shared-edge observation is missing."}
		if edge.profile_refined or edge.state != ScreenshotSharedEdgeObservation.EvidenceState.DARK_BAND_OBSERVED:
			continue
		if edge.grid_cell_span_px <= 0.0 or edge.mean_band_width_px / edge.grid_cell_span_px < MIN_INITIAL_WIDTH_RATIO:
			continue
		var cell_a: ScreenshotCellObservation = grid.get_cell(edge.cell_a)
		var cell_b: ScreenshotCellObservation = grid.get_cell(edge.cell_b)
		if cell_a == null or cell_b == null:
			return {"ok": false, "error": "Shared edge refers to a missing cell."}
		
		# Checked markers can obscure the underlying boundary pixels.
		if _has_checked_marker(cell_a) or _has_checked_marker(cell_b):
			continue
		if not (_has_dark_foreground(cell_a) or _has_dark_foreground(cell_b)):
			continue
		considered += 1
		var measurement: Dictionary = _remeasure_edge(source, edge)
		if not bool(measurement.get("usable", false)):
			continue
		if int(measurement["dark_samples"]) != edge.dark_band_samples:
			continue
		var width: float = float(measurement["width"])
		if width <= 0.0 or width + MIN_WIDTH_REDUCTION_PX > edge.mean_band_width_px:
			continue
		
		# Save the original measurement before updating derived band geometry.
		edge.profile_initial_band_width_px = edge.mean_band_width_px
		edge.profile_initial_spill_a_px = edge.mean_spill_a_px
		edge.profile_initial_spill_b_px = edge.mean_spill_b_px
		edge.profile_initial_geometry_label = edge.get_band_geometry_label()
		edge.mean_band_width_px = width
		edge.mean_spill_a_px = float(measurement["spill_a"])
		edge.mean_spill_b_px = float(measurement["spill_b"])
		edge.mean_dark_threshold = float(measurement["threshold"])
		ScreenshotSharedEdgeBandClassifier.classify_edge(edge)
		edge.profile_refined = true
		edge.profile_refinement_reason = "center_anchored_dark_band"
		refined += 1
	return {"ok": true, "considered": considered, "refined": refined}


## Identifies an unresolved, colored foreground that can merge with a dark band.
## Verified checked cells and cells without a reliable background are excluded.
static func _has_dark_foreground(cell: ScreenshotCellObservation) -> bool:
	if cell == null or cell.occupancy != ScreenshotCellObservation.Occupancy.UNCERTAIN:
		return false
	if _has_checked_marker(cell) or cell.visible_area_ratio < 0.90:
		return false
	var data: Dictionary = cell.occupancy_evidence
	if not bool(data.get("interior_background_profile_reliable", false)):
		return false
	if not data.has("interior_rgb_median"):
		return false
	var rgb: Vector3 = data["interior_rgb_median"]
	var luma: float = 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
	return luma <= MAX_FOREGROUND_LUMA \
		and float(data.get("interior_color_chroma", 0.0)) >= MIN_FOREGROUND_CHROMA \
		and float(data.get("interior_texture_gradient", 999.0)) <= MAX_FOREGROUND_TEXTURE \
		and float(data.get("interior_background_match_fraction", 1.0)) < MAX_BACKGROUND_MATCH_FRACTION


## Checks a verified marker independently of an uncertain cell's current label.
static func _has_checked_marker(cell: ScreenshotCellObservation) -> bool:
	if cell.occupancy == ScreenshotCellObservation.Occupancy.CHECKED_EMPTY:
		return true
	return float(cell.occupancy_evidence.get("verified_stripe_confidence", 0.0)) >= MAX_VERIFIED_STRIPE_EVIDENCE

#endregion


#region Pixel Measurements

## Recomputes the same edge samples using a local black-band threshold.
## Unavailable or changed sample coverage leaves the original edge untouched.
static func _remeasure_edge(source: Image, edge: ScreenshotSharedEdgeObservation) -> Dictionary:
	var radius: int = maxi(3, roundi(edge.grid_cell_span_px * MAX_SCAN_FRACTION))
	var alignment: int = maxi(1, roundi(edge.grid_cell_span_px * CENTER_ALIGNMENT_FRACTION))
	var span: float = edge.source_span_end_px - edge.source_span_start_px
	var dark_count: int = 0
	var width_sum: float = 0.0
	var spill_a_sum: float = 0.0
	var spill_b_sum: float = 0.0
	var threshold_sum: float = 0.0
	var valid_samples: int = 0
	for fraction in EDGE_FRACTIONS:
		var along: float = edge.source_span_start_px + fraction * span
		var result: Dictionary = _measure_shadow_profile(
			source, edge.source_line_px, along, radius, alignment, edge.orientation
		)
		if not bool(result.get("available", false)):
			continue
		valid_samples += 1
		if not bool(result.get("dark_band", false)):
			continue
		dark_count += 1
		width_sum += float(result["width"])
		spill_a_sum += float(result["spill_a"])
		spill_b_sum += float(result["spill_b"])
		threshold_sum += float(result["threshold"])
	if valid_samples != edge.valid_samples or dark_count == 0:
		return {"usable": false}
	return {
		"usable": true,
		"dark_samples": dark_count,
		"width": width_sum / float(dark_count),
		"spill_a": spill_a_sum / float(dark_count),
		"spill_b": spill_b_sum / float(dark_count),
		"threshold": threshold_sum / float(dark_count),
	}


## Measures a center-anchored near-black run perpendicular to a grid line.
## The tighter threshold avoids merging low-luminance foreground colors.
static func _measure_shadow_profile(
	source: Image, line: float, along: float, radius: int, alignment: int,
	orientation: int
) -> Dictionary:
	var lumas: Array[float] = []
	for offset in range(-radius, radius + 1):
		var x: int = roundi(line + float(offset)) if orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.VERTICAL else roundi(along)
		var y: int = roundi(along) if orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.VERTICAL else roundi(line + float(offset))
		if x < 0 or y < 0 or x >= source.get_width() or y >= source.get_height():
			return {"available": false}
		var color: Color = source.get_pixel(x, y)
		lumas.append((0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b) * 255.0)
	
	var threshold: float = minf(
		MAX_ABSOLUTE_DARK_LUMA,
		minf(lumas[0], lumas[lumas.size() - 1]) - MIN_LOCAL_DARK_CONTRAST
	)
	if threshold <= 0.0:
		return {"available": true}
	var anchor: int = -1
	for displacement in range(alignment + 1):
		var left_index: int = radius - displacement
		var right_index: int = radius + displacement
		if lumas[left_index] <= threshold:
			anchor = left_index
			break
		if lumas[right_index] <= threshold:
			anchor = right_index
			break
	if anchor < 0:
		return {"available": true}
	
	threshold = minf(threshold, maxf(MIN_SHADOW_THRESHOLD, lumas[anchor] + SHADOW_THRESHOLD_MARGIN))
	if lumas[anchor] > threshold:
		return {"available": true}
	var left: int = anchor
	var right: int = anchor
	while left > 0 and lumas[left - 1] <= threshold:
		left -= 1
	while right + 1 < lumas.size() and lumas[right + 1] <= threshold:
		right += 1
	return {
		"available": true,
		"dark_band": true,
		"width": float(right - left + 1),
		"spill_a": float(maxi(0, radius - left)),
		"spill_b": float(maxi(0, right - radius)),
		"threshold": threshold,
	}

#endregion
