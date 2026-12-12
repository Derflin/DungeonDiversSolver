class_name ScreenshotExternalOverlayOcclusionAnalyzer
extends RefCounted


# Source coverage and map-content visibility are separate properties. Foreground
# artwork continuing outside the playable grid can obscure a perimeter cell.
const SAMPLE_POSITIONS := [0.18, 0.28, 0.38, 0.50, 0.62, 0.72, 0.82]
const EXTERIOR_DEPTHS := [0.36, 0.48, 0.60]
const INTERIOR_DEPTHS := [0.12, 0.24]
const BACKGROUND_COLOR_DISTANCE_MIN: float = 28.0
const MIN_INTERIOR_COLOR_DISTANCE: float = 18.0
const MIN_INTERIOR_TEXTURE: float = 22.0
const MIN_VALID_SAMPLES: int = 5
const MIN_CONTINUOUS_SAMPLES: int = 4
const MIN_EXTERIOR_FOREGROUND_SAMPLES: int = 2

# Screen-space overlays may produce distinctive artwork without room framing.
# Limit the supplementary check to strongly textured, poorly framed content
# near the top of the original screenshot.
const SCREEN_OVERLAY_TOP_BAND_FRACTION: float = 0.18
const SCREEN_OVERLAY_MAX_BORDER_SCORE: float = 0.45
const SCREEN_OVERLAY_MAX_COLOR_DISTANCE: float = 75.0
const SCREEN_OVERLAY_MAX_BACKGROUND_MATCH_FRACTION: float = 0.70
const SCREEN_OVERLAY_MIN_TEXTURE: float = 27.0
const SCREEN_OVERLAY_MIN_DISPERSION: float = 75.0
const SCREEN_OVERLAY_MAX_SINGLE_EDGE_SUPPORT: int = 1

# A dark icon room on the upper logical map boundary can look like unframed
# screen-space artwork. Preserve map-context evidence only when at least two
# strongly verified cardinal checked neighbors accompany a pale-on-dark icon.
const TOP_ROOM_CHECKED_MIN_CONFIDENCE: float = 0.95
const TOP_ROOM_MIN_TEXTURE: float = 45.0
const TOP_ROOM_MIN_DISPERSION: float = 110.0
const TOP_ROOM_MIN_LUMA_SPREAD: float = 140.0
const TOP_ROOM_MAX_BACKGROUND_MATCH: float = 0.65
const TOP_ROOM_ICON_SAMPLE_SIDE: int = 11
const TOP_ROOM_ICON_MIN_LIGHT: int = 10
const TOP_ROOM_ICON_MIN_DARK: int = 30


#region Grid Analysis

## Records high-contrast foreground continuity across the outer grid boundary.
## Source-image pixels are read without changing room or edge classifications.
static func analyze(source: Image, grid: ScreenshotCellGrid) -> Dictionary:
	if source == null or source.is_empty() or grid == null or not grid.is_complete() \
			or not grid.has_complete_shared_edges() \
			or grid.source_image_size != source.get_size():
		return {"ok": false, "error": "Invalid image or cell-grid geometry."}
	
	var inspected: int = 0
	var obscured: int = 0
	for cell in grid.get_cells():
		# Discard measurements from any earlier pass on the same cell grid.
		for key in [
			"source_overlay_continuity_fraction", "source_overlay_boundary",
			"source_overlay_valid_samples", "source_overlay_continuous_samples",
			"source_overlay_occluded", "source_overlay_reason",
		]:
			cell.occupancy_evidence.erase(key)
		if not _can_inspect(cell):
			continue
		
		# A verified barricade neighborhood plus a pale-on-dark central icon
		# provides independent map context. Do not treat this specific top-row
		# cell as an external HUD overlay, even if its rim is ambiguous.
		if _has_barricaded_top_room_context(source, grid, cell):
			cell.occupancy_evidence["source_overlay_continuity_fraction"] = 0.0
			cell.occupancy_evidence["source_overlay_boundary"] = "screen_top"
			cell.occupancy_evidence["source_overlay_valid_samples"] = 0
			cell.occupancy_evidence["source_overlay_continuous_samples"] = 0
			cell.occupancy_evidence["source_overlay_occluded"] = false
			cell.occupancy_evidence["source_overlay_reason"] = "barricaded_top_room_context_preserved"
			inspected += 1
			continue
		
		# Screen-space artwork can create one-sided shadow evidence without a
		# room-sized border. Mark such cells as occluded before the ordinary
		# perimeter-continuity pass skips positive room-edge candidates.
		if _looks_like_unframed_screen_overlay(cell, grid, source.get_size()):
			cell.occupancy_evidence["source_overlay_continuity_fraction"] = 0.0
			cell.occupancy_evidence["source_overlay_boundary"] = "screen_top"
			cell.occupancy_evidence["source_overlay_valid_samples"] = 0
			cell.occupancy_evidence["source_overlay_continuous_samples"] = 0
			cell.occupancy_evidence["source_overlay_occluded"] = true
			cell.occupancy_evidence["source_overlay_reason"] = "unframed_screen_space_foreground"
			inspected += 1
			obscured += 1
			continue
		
		if _has_positive_room_edge(grid, cell):
			continue
		var background: Vector3 = cell.occupancy_evidence["interior_background_rgb_median"]
		var sides: PackedStringArray = _perimeter_sides(cell.map_cell, grid.grid_size)
		var best: Dictionary = {"fraction": 0.0, "side": "", "valid": 0, "continuous": 0}
		for side in sides:
			var measurement: Dictionary = _measure_boundary(source, cell.source_rect_px, side, background)
			if int(measurement["valid"]) < MIN_VALID_SAMPLES:
				continue
			if int(best["valid"]) == 0 or float(measurement["fraction"]) > float(best["fraction"]):
				best = measurement
		inspected += 1
		cell.occupancy_evidence["source_overlay_continuity_fraction"] = float(best["fraction"])
		cell.occupancy_evidence["source_overlay_boundary"] = str(best["side"])
		cell.occupancy_evidence["source_overlay_valid_samples"] = int(best["valid"])
		cell.occupancy_evidence["source_overlay_continuous_samples"] = int(best["continuous"])
		if int(best["continuous"]) >= MIN_CONTINUOUS_SAMPLES:
			cell.occupancy_evidence["source_overlay_occluded"] = true
			cell.occupancy_evidence["source_overlay_reason"] = "foreground_continues_outside_grid"
			obscured += 1
	return {"ok": true, "inspected": inspected, "occluded": obscured}


## Selects sufficiently visible perimeter cells with a reliable color reference.
## Verified checked markers retain their independently established occupancy.
static func _can_inspect(cell: ScreenshotCellObservation) -> bool:
	if cell == null or not cell.is_fully_visible() or not cell.source_rect_px.has_area():
		return false
	if cell.occupancy == ScreenshotCellObservation.Occupancy.NOT_ANALYZED:
		return false
	var evidence: Dictionary = cell.occupancy_evidence
	if float(evidence.get("verified_stripe_confidence", 0.0)) > 0.0:
		return false
	if not bool(evidence.get("interior_background_profile_reliable", false)):
		return false
	if not (evidence.get("interior_background_rgb_median", null) is Vector3):
		return false
	return float(evidence.get("interior_background_color_distance", 0.0)) >= MIN_INTERIOR_COLOR_DISTANCE \
		or float(evidence.get("interior_texture_gradient", 0.0)) >= MIN_INTERIOR_TEXTURE


## Preserves strongly supported map-room context before overlay checks.
## The original [param source] supplies pale-on-dark central icon samples.
## [param grid] supplies independently verified cardinal checked neighbors,
## while [param cell] supplies its measured bounds and interior evidence.
## Returns true only for fully visible top-row room candidates supported by
## two perpendicular checked-neighbor directions and a distinct central icon.
static func _has_barricaded_top_room_context(
	source: Image, grid: ScreenshotCellGrid, cell: ScreenshotCellObservation
) -> bool:
	if cell.map_cell.y != 0:
		return false
	if cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM \
			and cell.occupancy != ScreenshotCellObservation.Occupancy.UNCERTAIN:
		return false
	if not cell.is_fully_visible() or not cell.source_rect_px.has_area():
		return false
	
	var evidence: Dictionary = cell.occupancy_evidence
	if float(evidence.get("verified_stripe_confidence", 0.0)) > 0.0 \
			or float(evidence.get("suspected_stripe_confidence", 0.0)) >= 0.50:
		return false
	if not bool(evidence.get("interior_background_profile_reliable", false)):
		return false
	if float(evidence.get("interior_texture_gradient", 0.0)) < TOP_ROOM_MIN_TEXTURE \
			or float(evidence.get("interior_color_dispersion", 0.0)) < TOP_ROOM_MIN_DISPERSION \
			or float(evidence.get("interior_robust_luma_spread", 0.0)) < TOP_ROOM_MIN_LUMA_SPREAD \
			or float(evidence.get("interior_background_match_fraction", 1.0)) > TOP_ROOM_MAX_BACKGROUND_MATCH:
		return false
	
	# Require measured checked artwork in two cardinal directions, not just
	# proximity to an unrelated striped graphic elsewhere in the screenshot.
	var checked_horizontal: bool = false
	var checked_vertical: bool = false
	for offset in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, 1)]:
		var neighbor: ScreenshotCellObservation = grid.get_cell(cell.map_cell + offset)
		if neighbor == null:
			continue
		if float(neighbor.occupancy_evidence.get("verified_stripe_confidence", 0.0)) \
				< TOP_ROOM_CHECKED_MIN_CONFIDENCE:
			continue
		if offset.y == 0:
			checked_horizontal = true
		else:
			checked_vertical = true
	if not checked_horizontal or not checked_vertical:
		return false
	
	# Do not identify a room from checked neighbors alone. Look for an
	# independently light, near-neutral symbol on a predominantly dark center.
	# Interior sampling avoids adjacent red checked-cell pixels at the rim.
	var bright_samples: int = 0
	var dark_samples: int = 0
	var rect: Rect2 = cell.source_rect_px
	for iy in range(TOP_ROOM_ICON_SAMPLE_SIDE):
		for ix in range(TOP_ROOM_ICON_SAMPLE_SIDE):
			var fx: float = 0.20 + 0.60 * float(ix) / float(TOP_ROOM_ICON_SAMPLE_SIDE - 1)
			var fy: float = 0.20 + 0.60 * float(iy) / float(TOP_ROOM_ICON_SAMPLE_SIDE - 1)
			var point := Vector2i(
				roundi(rect.position.x + rect.size.x * fx),
				roundi(rect.position.y + rect.size.y * fy)
			)
			if not _in_source(point, source.get_size()):
				return false
			var sample: Color = source.get_pixelv(point)
			var low: float = minf(sample.r, minf(sample.g, sample.b))
			var high: float = maxf(sample.r, maxf(sample.g, sample.b))
			if low >= 0.53 and high - low <= 0.17:
				bright_samples += 1
			elif high <= 0.26:
				dark_samples += 1
	return bright_samples >= TOP_ROOM_ICON_MIN_LIGHT \
		and dark_samples >= TOP_ROOM_ICON_MIN_DARK


## Detects possible screen-space overlays that lack independently framed rooms.
## - cell: Observation containing provisional occupancy and interior measurements.
## - grid: Completed shared-edge measurements for structural validation.
## - source_size: Dimensions of the original screenshot for top-band placement.
## Returns true only for top-band artwork with weak room framing and at most
## one apparent one-sided room edge. A matching cell remains uncertain.
static func _looks_like_unframed_screen_overlay(
	cell: ScreenshotCellObservation, grid: ScreenshotCellGrid, source_size: Vector2i
) -> bool:
	# Inspect both confirmed provisional rooms and unresolved cells, since
	# subsequent occupancy refinement may establish a room from either state.
	if source_size.y <= 0:
		return false
	if cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM \
			and cell.occupancy != ScreenshotCellObservation.Occupancy.UNCERTAIN:
		return false
	if cell.source_rect_px.position.y < 0.0 \
			or cell.source_rect_px.position.y > float(source_size.y) * SCREEN_OVERLAY_TOP_BAND_FRACTION:
		return false
	
	var evidence: Dictionary = cell.occupancy_evidence
	if float(evidence.get("suspected_stripe_confidence", 0.0)) >= 0.50:
		return false
	if float(evidence.get("border_score", 1.0)) >= SCREEN_OVERLAY_MAX_BORDER_SCORE:
		return false
	if float(evidence.get("interior_background_color_distance", 1000000.0)) > SCREEN_OVERLAY_MAX_COLOR_DISTANCE:
		return false

	# Preserve background-dominant cells that can be resolved as empty
	# without relying on potentially obscuring foreground artwork.
	if float(evidence.get("interior_background_match_fraction", 1.0)) > SCREEN_OVERLAY_MAX_BACKGROUND_MATCH_FRACTION:
		return false

	if float(evidence.get("interior_texture_gradient", 0.0)) < SCREEN_OVERLAY_MIN_TEXTURE:
		return false
	if float(evidence.get("interior_color_dispersion", 0.0)) < SCREEN_OVERLAY_MIN_DISPERSION:
		return false
	
	# Full divider or bridge evidence indicates a measured room boundary.
	# One-sided shadows alone can also arise from irregular HUD silhouettes.
	var one_sided_room_edges: int = 0
	for edge in grid.get_shared_edges_for_cell(cell.map_cell):
		if edge.state == ScreenshotSharedEdgeObservation.EvidenceState.UNAVAILABLE:
			continue
		var geometry: int = edge.band_geometry
		if geometry == ScreenshotSharedEdgeObservation.BandGeometry.NARROW_DIVIDER_CANDIDATE or geometry == ScreenshotSharedEdgeObservation.BandGeometry.FULL_EDGE_BRIDGE_CANDIDATE:
			return false
		if geometry == ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_A and cell.map_cell == edge.cell_b:
			one_sided_room_edges += 1
		elif geometry == ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_B and cell.map_cell == edge.cell_a:
			one_sided_room_edges += 1
	
	return one_sided_room_edges <= SCREEN_OVERLAY_MAX_SINGLE_EDGE_SUPPORT


## Excludes cells supported by independently measured room-side boundaries.
## A wide shadow spilling into the current cell supports a room opposite it.
static func _has_positive_room_edge(grid: ScreenshotCellGrid, cell: ScreenshotCellObservation) -> bool:
	for edge in grid.get_shared_edges_for_cell(cell.map_cell):
		if edge.state == ScreenshotSharedEdgeObservation.EvidenceState.UNAVAILABLE:
			continue
		var geometry: int = edge.band_geometry
		if geometry == ScreenshotSharedEdgeObservation.BandGeometry.NARROW_DIVIDER_CANDIDATE \
				or geometry == ScreenshotSharedEdgeObservation.BandGeometry.FULL_EDGE_BRIDGE_CANDIDATE:
			return true
		if geometry == ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_A \
				and cell.map_cell == edge.cell_b:
			return true
		if geometry == ScreenshotSharedEdgeObservation.BandGeometry.WIDE_SPILL_INTO_B \
				and cell.map_cell == edge.cell_a:
			return true
	return false

#endregion


#region Exterior Sampling

## Returns the outer sides touched by a cell in logical-map coordinates.
static func _perimeter_sides(pos: Vector2i, size: Vector2i) -> PackedStringArray:
	var sides := PackedStringArray()
	if pos.y == 0:
		sides.append("top")
	if pos.x == size.x - 1:
		sides.append("right")
	if pos.y == size.y - 1:
		sides.append("bottom")
	if pos.x == 0:
		sides.append("left")
	return sides


## Counts sample paths with nonbackground pixels both inside and well beyond
## the playable-grid boundary. The exterior distance exceeds ordinary shadows.
static func _measure_boundary(
	source: Image, rect: Rect2, side: String, background: Vector3
) -> Dictionary:
	var valid: int = 0
	var continuous: int = 0
	for fraction in SAMPLE_POSITIONS:
		var exterior_found: int = 0
		var exterior_valid: int = 0
		for depth in EXTERIOR_DEPTHS:
			var point: Vector2i = _point(rect, side, fraction, depth, true)
			if not _in_source(point, source.get_size()):
				continue
			exterior_valid += 1
			if _color_distance(source.get_pixelv(point), background) >= BACKGROUND_COLOR_DISTANCE_MIN:
				exterior_found += 1
		if exterior_valid != EXTERIOR_DEPTHS.size():
			continue
		var interior_found: bool = false
		var interior_valid: int = 0
		for depth in INTERIOR_DEPTHS:
			var point: Vector2i = _point(rect, side, fraction, depth, false)
			if not _in_source(point, source.get_size()):
				continue
			interior_valid += 1
			if _color_distance(source.get_pixelv(point), background) >= BACKGROUND_COLOR_DISTANCE_MIN:
				interior_found = true
		if interior_valid != INTERIOR_DEPTHS.size():
			continue
		valid += 1
		if exterior_found >= MIN_EXTERIOR_FOREGROUND_SAMPLES and interior_found:
			continuous += 1
	var fraction: float = float(continuous) / float(valid) if valid > 0 else 0.0
	return {"side": side, "fraction": fraction, "valid": valid, "continuous": continuous}


## Converts a normalized boundary sample to a source-image pixel coordinate.
static func _point(rect: Rect2, side: String, along: float, depth: float, exterior: bool) -> Vector2i:
	var direction: float = 1.0 if exterior else -1.0
	match side:
		"top":
			return Vector2i(roundi(rect.position.x + rect.size.x * along), roundi(rect.position.y - direction * rect.size.y * depth))
		"bottom":
			return Vector2i(roundi(rect.position.x + rect.size.x * along), roundi(rect.end.y + direction * rect.size.y * depth))
		"left":
			return Vector2i(roundi(rect.position.x - direction * rect.size.x * depth), roundi(rect.position.y + rect.size.y * along))
		_:
			return Vector2i(roundi(rect.end.x + direction * rect.size.x * depth), roundi(rect.position.y + rect.size.y * along))


## Rejects samples outside the original source image.
static func _in_source(point: Vector2i, size: Vector2i) -> bool:
	return point.x >= 0 and point.y >= 0 and point.x < size.x and point.y < size.y


## Computes the root-mean-square RGB difference in 8-bit channel units.
static func _color_distance(color: Color, background: Vector3) -> float:
	var dr: float = color.r * 255.0 - background.x
	var dg: float = color.g * 255.0 - background.y
	var db: float = color.b * 255.0 - background.z
	return sqrt((dr * dr + dg * dg + db * db) / 3.0)

#endregion
