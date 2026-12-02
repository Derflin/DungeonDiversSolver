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

# Textured dark foregrounds require multiple consistent shadow measurements.
const MAX_TEXTURED_FOREGROUND_TEXTURE: float = 52.0
const MAX_TEXTURED_FOREGROUND_CHROMA: float = 50.0
const MAX_TEXTURED_BACKGROUND_COLOR_DISTANCE: float = 20.0
const MIN_TEXTURED_BACKGROUND_MATCH_FRACTION: float = 0.25
const MIN_TEXTURED_SUPPORTING_EDGES: int = 3
const MIN_TEXTURED_WIDE_EDGES: int = 1
const MIN_TEXTURED_DARK_SAMPLES: int = 5
const MIN_TEXTURED_WIDE_WIDTH_RATIO: float = 0.16

# Near-black chromatic interiors can merge with the darkest part of a shared
# band and make a real shadow extending into the background appear reversed.
const MASKED_FOREGROUND_MAX_LUMA: float = 25.0
const MASKED_FOREGROUND_MIN_CHROMA: float = 24.0
const MASKED_FOREGROUND_MAX_TEXTURE: float = 18.0
const MASKED_FOREGROUND_MIN_COLOR_DISTANCE: float = 26.0
const MASKED_FOREGROUND_MAX_BACKGROUND_MATCH: float = 0.20
const MASKED_BACKGROUND_MAX_COLOR_DISTANCE: float = 6.0
const MASKED_BACKGROUND_MAX_TEXTURE: float = 6.0
const MASKED_BACKGROUND_MAX_DISPERSION: float = 12.0
const MASKED_BACKGROUND_MIN_MATCH: float = 0.70
const MASKED_MIN_DARK_SAMPLES: int = 4
const MASKED_MIN_AMBIGUOUS_SAMPLES: int = 2
const MASKED_NEAR_OFFSET_FRACTION: float = 0.11
const MASKED_FAR_OFFSET_FRACTION: float = 0.27
const MASKED_BACKGROUND_COLOR_TOLERANCE: float = 15.0
const MASKED_NEAR_DARK_MAX_LUMA: float = 20.0
const MASKED_MIN_NEAR_FAR_CONTRAST: float = 14.0
const MASKED_MIN_CONSISTENT_PROFILES: int = 4


#region Grid Refinement

## Re-measures eligible shared boundaries without changing cell occupancy.
## Returns the number of updated edges or an error when the grid is incomplete.
static func refine_grid(source: Image, grid: ScreenshotCellGrid) -> Dictionary:
	if source == null or source.is_empty() or grid == null \
			or not grid.is_complete() or not grid.has_complete_shared_edges() \
			or source.get_size() != grid.source_image_size:
		return {"ok": false, "error": "Incomplete source image or cell-grid evidence."}
	
	# Resolve eligibility before changing any shared-edge measurements.
	# Later edge updates must not affect which cells qualify for refinement.
	var textured_candidates: Dictionary = {}
	for cell in grid.get_cells():
		if _has_textured_dark_foreground(cell, grid):
			textured_candidates[cell.map_cell] = true
	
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
		if not (
			_has_dark_foreground(cell_a) or _has_dark_foreground(cell_b)
			or textured_candidates.has(edge.cell_a) or textured_candidates.has(edge.cell_b)
		):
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
	
	# Directional geometry is only retained when the background-side pixels
	# agree with the narrow-band interpretation. Raw widths stay untouched.
	var directionally_unresolved: int = _mark_masked_dark_foreground_edges(source, grid)
	return {
		"ok": true, "considered": considered, "refined": refined,
		"directionally_unresolved": directionally_unresolved,
	}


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


## Identifies textured dark foregrounds supported by multiple measured borders.
## Independent edge evidence limits remeasurement of ordinary textured regions.
static func _has_textured_dark_foreground(
	cell: ScreenshotCellObservation, grid: ScreenshotCellGrid
) -> bool:
	if cell == null or grid == null or cell.occupancy != ScreenshotCellObservation.Occupancy.UNCERTAIN:
		return false
	if _has_checked_marker(cell) or cell.visible_area_ratio < 0.90:
		return false
	var data: Dictionary = cell.occupancy_evidence
	if not bool(data.get("interior_background_profile_reliable", false)):
		return false
	if not data.has("interior_rgb_median"):
		return false
	if float(data.get("suspected_stripe_confidence", 0.0)) >= 0.50:
		return false
	var rgb: Vector3 = data["interior_rgb_median"]
	var luma: float = 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
	var chroma: float = float(data.get("interior_color_chroma", 0.0))
	var texture: float = float(data.get("interior_texture_gradient", 999.0))
	var background_match: float = float(data.get("interior_background_match_fraction", 1.0))
	if luma > MAX_FOREGROUND_LUMA \
			or chroma < MIN_FOREGROUND_CHROMA or chroma > MAX_TEXTURED_FOREGROUND_CHROMA \
			or texture <= MAX_FOREGROUND_TEXTURE or texture > MAX_TEXTURED_FOREGROUND_TEXTURE \
			or background_match < MIN_TEXTURED_BACKGROUND_MATCH_FRACTION \
			or background_match >= MAX_BACKGROUND_MATCH_FRACTION \
			or float(data.get("interior_background_color_distance", 999.0)) > MAX_TEXTURED_BACKGROUND_COLOR_DISTANCE:
		return false
	
	var supporting_edges: int = 0
	var wide_edges: int = 0
	for edge in grid.get_shared_edges_for_cell(cell.map_cell):
		if edge == null or edge.profile_refined \
				or edge.state != ScreenshotSharedEdgeObservation.EvidenceState.DARK_BAND_OBSERVED \
				or edge.grid_cell_span_px <= 0.0 \
				or edge.dark_band_samples < MIN_TEXTURED_DARK_SAMPLES:
			continue
		var width_ratio: float = edge.mean_band_width_px / edge.grid_cell_span_px
		if width_ratio < MIN_INITIAL_WIDTH_RATIO:
			continue
		supporting_edges += 1
		if width_ratio >= MIN_TEXTURED_WIDE_WIDTH_RATIO:
			wide_edges += 1
	return supporting_edges >= MIN_TEXTURED_SUPPORTING_EDGES \
		and wide_edges >= MIN_TEXTURED_WIDE_EDGES


## Downgrades misleading one-sided geometry only when a dark chromatic cell,
## a background-like neighbor, and the original source pixels all disagree
## with the apparent spill direction. This changes neither raw widths nor occupancy.
static func _mark_masked_dark_foreground_edges(source: Image, grid: ScreenshotCellGrid) -> int:
	var unresolved: int = 0
	for edge in grid.get_shared_edges():
		if edge == null or edge.profile_refined \
				or edge.state != ScreenshotSharedEdgeObservation.EvidenceState.DARK_BAND_OBSERVED \
				or edge.dark_band_samples < MASKED_MIN_DARK_SAMPLES \
				or edge.ambiguous_dark_samples < MASKED_MIN_AMBIGUOUS_SAMPLES:
			continue
		var foreground_at_a: bool = (
			edge.band_geometry == ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_A
		)
		var foreground_at_b: bool = (
			edge.band_geometry == ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_B
		)
		if not foreground_at_a and not foreground_at_b:
			continue
		var foreground_cell: ScreenshotCellObservation = grid.get_cell(
			edge.cell_a if foreground_at_a else edge.cell_b
		)
		var background_cell: ScreenshotCellObservation = grid.get_cell(
			edge.cell_b if foreground_at_a else edge.cell_a
		)
		if not _has_masking_dark_foreground(foreground_cell) \
				or not _has_clean_background_interior(background_cell) \
				or not _has_other_narrow_divider(grid, foreground_cell.map_cell, edge):
			continue
		if not _has_shadow_on_background_side(source, edge, background_cell, foreground_at_a):
			continue
		# A source-pixel conflict invalidates the apparent direction, not the
		# measured dark pixels. Preserve the width and spill observations.
		edge.band_geometry = ScreenshotSharedEdgeObservation.BandGeometry.WIDE_BAND_UNATTRIBUTED
		edge.band_geometry_reason = "near_black_foreground_masks_directional_shadow"
		unresolved += 1
	return unresolved


## Identifies low-luminance chromatic artwork whose interior can merge with
## the darkest pixels of a room's shared shadow.
static func _has_masking_dark_foreground(cell: ScreenshotCellObservation) -> bool:
	if cell == null or cell.occupancy != ScreenshotCellObservation.Occupancy.UNCERTAIN \
			or cell.visible_area_ratio < 0.90 or _has_checked_marker(cell):
		return false
	if bool(cell.occupancy_evidence.get("source_overlay_occluded", false)):
		return false
	var data: Dictionary = cell.occupancy_evidence
	if not bool(data.get("interior_background_profile_reliable", false)) \
			or not data.has("interior_rgb_median") \
			or float(data.get("suspected_stripe_confidence", 0.0)) >= 0.50:
		return false
	var rgb: Vector3 = data["interior_rgb_median"]
	var luma: float = _rgb_luma(rgb)
	return luma <= MASKED_FOREGROUND_MAX_LUMA \
		and float(data.get("interior_color_chroma", 0.0)) >= MASKED_FOREGROUND_MIN_CHROMA \
		and float(data.get("interior_texture_gradient", 999.0)) <= MASKED_FOREGROUND_MAX_TEXTURE \
		and float(data.get("interior_background_color_distance", 0.0)) >= MASKED_FOREGROUND_MIN_COLOR_DISTANCE \
		and float(data.get("interior_background_match_fraction", 1.0)) <= MASKED_FOREGROUND_MAX_BACKGROUND_MATCH


## Requires a stable, unmarked background on the side where the source image
## shows a shadow, independent of the neighboring cell's provisional label.
static func _has_clean_background_interior(cell: ScreenshotCellObservation) -> bool:
	if cell == null or cell.visible_area_ratio < 0.90 or _has_checked_marker(cell):
		return false
	if bool(cell.occupancy_evidence.get("source_overlay_occluded", false)):
		return false
	var data: Dictionary = cell.occupancy_evidence
	return bool(data.get("interior_background_profile_reliable", false)) \
		and data.has("interior_rgb_median") \
		and float(data.get("interior_background_color_distance", 999.0)) <= MASKED_BACKGROUND_MAX_COLOR_DISTANCE \
		and float(data.get("interior_texture_gradient", 999.0)) <= MASKED_BACKGROUND_MAX_TEXTURE \
		and float(data.get("interior_color_dispersion", 999.0)) <= MASKED_BACKGROUND_MAX_DISPERSION \
		and float(data.get("interior_background_match_fraction", 0.0)) >= MASKED_BACKGROUND_MIN_MATCH


## Requires at least one independently measured divider beside the foreground.
static func _has_other_narrow_divider(
	grid: ScreenshotCellGrid, map_cell: Vector2i, excluded: ScreenshotSharedEdgeObservation
) -> bool:
	for edge in grid.get_shared_edges_for_cell(map_cell):
		if edge != excluded \
				and edge.state != ScreenshotSharedEdgeObservation.EvidenceState.UNAVAILABLE \
				and edge.band_geometry == ScreenshotSharedEdgeObservation.BandGeometry.NARROW_DIVIDER_CANDIDATE:
			return true
	return false


## Checks source-image samples along the background side for a dark band
## followed by the normal background, contradicting one-sided dark geometry.
static func _has_shadow_on_background_side(
	source: Image, edge: ScreenshotSharedEdgeObservation,
	background_cell: ScreenshotCellObservation, foreground_at_a: bool
) -> bool:
	if source == null or source.is_empty() or edge.grid_cell_span_px <= 0.0:
		return false
	var reference_rgb: Vector3 = background_cell.occupancy_evidence["interior_rgb_median"]
	var reference_luma: float = _rgb_luma(reference_rgb)
	var near_offset: int = maxi(4, roundi(edge.grid_cell_span_px * MASKED_NEAR_OFFSET_FRACTION))
	var far_offset: int = maxi(near_offset + 4, roundi(edge.grid_cell_span_px * MASKED_FAR_OFFSET_FRACTION))
	var direction: int = 1 if foreground_at_a else -1
	var matches: int = 0
	for fraction in EDGE_FRACTIONS:
		var along: float = lerpf(edge.source_span_start_px, edge.source_span_end_px, fraction)
		var near_x: int = roundi(along) if edge.orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.HORIZONTAL else roundi(edge.source_line_px) + direction * near_offset
		var near_y: int = roundi(edge.source_line_px) + direction * near_offset if edge.orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.HORIZONTAL else roundi(along)
		var far_x: int = roundi(along) if edge.orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.HORIZONTAL else roundi(edge.source_line_px) + direction * far_offset
		var far_y: int = roundi(edge.source_line_px) + direction * far_offset if edge.orientation == ScreenshotSharedEdgeObservation.EdgeOrientation.HORIZONTAL else roundi(along)
		if near_x < 0 or near_y < 0 or far_x < 0 or far_y < 0 \
				or near_x >= source.get_width() or far_x >= source.get_width() \
				or near_y >= source.get_height() or far_y >= source.get_height():
			continue
		var near_color: Color = source.get_pixel(near_x, near_y)
		var far_color: Color = source.get_pixel(far_x, far_y)
		var near_luma: float = _color_luma(near_color)
		var far_luma: float = _color_luma(far_color)
		if absf(far_luma - reference_luma) <= MASKED_BACKGROUND_COLOR_TOLERANCE \
				and near_luma <= MASKED_NEAR_DARK_MAX_LUMA \
				and far_luma - near_luma >= MASKED_MIN_NEAR_FAR_CONTRAST:
			matches += 1
	return matches >= MASKED_MIN_CONSISTENT_PROFILES


## Computes the same luminance scale for measured median RGB and source pixels.
static func _rgb_luma(rgb: Vector3) -> float:
	return 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z


static func _color_luma(color: Color) -> float:
	return (0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b) * 255.0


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
