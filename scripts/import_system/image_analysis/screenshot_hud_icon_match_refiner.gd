class_name ScreenshotHudIconMatchRefiner
extends RefCounted


# An already accepted full-circle match is never passed through this refiner.
# The secondary paths require independent evidence and preserve unknown results.
const SAME_REGION_MIN_MARGIN: float = 12.0
const MIN_TRUNCATED_SLASH_DIFFERENCE: int = 4
const UPPER_ICON_ROWS: int = 10
const MIN_UPPER_OPAQUE_POINTS: int = 85
const UPPER_ICON_MAX_ERROR: float = 6.0
const UPPER_ICON_MIN_MARGIN: float = 10.0
const UPPER_ICON_MAX_FULL_ERROR: float = 20.0

# Rescan only the known game HUD geometry when a truncated slash warrants it.
const GAME_SCALE_FACTORS: Array = [1.20, 1.27, 1.33]
const SEARCH_OFFSETS: Array = [-8, -6, -4, -2, 0, 2, 4, 6, 8]
const GAME_HORIZONTAL_OFFSET: float = 21.3
const GAME_VERTICAL_OFFSET: float = 5.3
const ICON_TEXTURE_EDGE: int = 15


#region Evidence Refinement

## Tries independent local uniqueness and then a narrowly gated partial-icon recovery.
## [param image] contains the original unscaled screenshot pixels.
## [param location] owns the detected counter separator rectangle.
## [param catalog] is the prepared static catalog with circular opaque sample points.
## [param base_result] is the original inconclusive full-icon match, left unchanged on failure.
## [param nominal_slash_height] is the median slash height from this screenshot attempt.
## [param maximum_full_error] is the original matcher's accepted error limit.
## [param full_margin] is the original cross-position uniqueness requirement.
## [param score_normalizer] preserves the original score display convention.
## Returns a recovered result only when the corresponding evidence gate succeeds.
static func refine(
	image: Image, location: ScreenshotHudCounterLocation, catalog: Dictionary,
	base_result: Dictionary, nominal_slash_height: int,
	maximum_full_error: float, full_margin: float, score_normalizer: float
) -> Dictionary:
	if image == null or image.is_empty() or location == null \
			or base_result.get("accepted", false) or catalog.is_empty():
		return base_result
	
	# The best source-pixel location may be valid even when another layout
	# happens to match a different icon elsewhere in the search rectangle.
	var same_region: Dictionary = _try_same_region_match(
		image, catalog, base_result, maximum_full_error, full_margin, score_normalizer
	)
	if not same_region.is_empty():
		return same_region
	
	# A shortened slash can corrupt the icon-size estimate. Only a genuinely
	# shortened reading permits a new search using other counters' slash height.
	if nominal_slash_height - location.slash_rect.size.y < MIN_TRUNCATED_SLASH_DIFFERENCE:
		return base_result
	return _try_truncated_slash_match(
		image, location, catalog, base_result, nominal_slash_height, score_normalizer
	)


## Confirms that the best icon wins against every other kind at its own position.
## [param image] is the source screenshot, never a diagnostic export.
## [param catalog] contains the shared circular icon mask and reference colors.
## [param base_result] contains global best-per-kind candidates from the first pass.
## [param maximum_full_error] preserves the original strict full-icon error cutoff.
## [param full_margin] is used only to reject already sufficient global margins.
## [param score_normalizer] retains the score presentation scale.
## Returns an accepted copy, or an empty dictionary when local evidence is insufficient.
static func _try_same_region_match(
	image: Image, catalog: Dictionary, base_result: Dictionary,
	maximum_full_error: float, full_margin: float, score_normalizer: float
) -> Dictionary:
	var ranked: Array[Dictionary] = base_result.get("ranked_candidates", [])
	if ranked.size() < 2 or float(base_result.get("best_error", INF)) > maximum_full_error \
			or float(base_result.get("next_kind_margin", 0.0)) >= full_margin:
		return {}
	var first: Dictionary = ranked[0]
	var second: Dictionary = ranked[1]
	var icon: Rect2i = first.get("icon_rect", Rect2i())
	var competing_icon: Rect2i = second.get("icon_rect", Rect2i())
	if not icon.has_area() or not competing_icon.has_area() \
			or icon.intersects(competing_icon):
		return {}
	
	# Compare all kinds using exactly the winning icon's original pixels.
	var local: Array[Dictionary] = _score_icon_region(
		image, icon.position, float(first.get("icon_scale", 0.0)),
		catalog.get("points", []), catalog.get("references", []), ICON_TEXTURE_EDGE
	)
	if local.size() < 2 or int(local[0]["kind"]) != int(first["kind"]):
		return {}
	var local_error: float = float(local[0]["mean_error"])
	var local_margin: float = float(local[1]["mean_error"]) - local_error
	if local_error > maximum_full_error or local_margin < SAME_REGION_MIN_MARGIN:
		return {}
	
	# Keep the original global margin for diagnostics, since it still describes
	# the competing match at a different location.
	var accepted: Dictionary = base_result.duplicate(true)
	accepted["accepted"] = true
	accepted["kind"] = first["kind"]
	accepted["reason"] = "UNIQUE_SAME_REGION_ICON_MATCH"
	accepted["match_basis"] = "FULL_CIRCULAR_ICON_SAME_REGION"
	accepted["same_region_margin"] = local_margin
	accepted["score"] = clampf(1.0 - local_error / score_normalizer, 0.0, 1.0)
	return accepted


## Recovers an intact upper icon when the counter slash was visibly truncated.
## [param image] is the source screenshot containing partial occlusion.
## [param location] provides the retained original separator position.
## [param catalog] provides the static icon catalog and circular opaque mask.
## [param base_result] is unchanged unless the partial-icon evidence is decisive.
## [param nominal_slash_height] is a consensus height from the same screenshot.
## [param score_normalizer] maintains the original confidence presentation scale.
## Returns an accepted result only for a very low-error and unique upper icon.
static func _try_truncated_slash_match(
	image: Image, location: ScreenshotHudCounterLocation, catalog: Dictionary,
	base_result: Dictionary, nominal_slash_height: int, score_normalizer: float
) -> Dictionary:
	if nominal_slash_height <= 0 or location.slash_rect.size.y <= 0:
		return base_result
	var points: Array[Vector2i] = catalog.get("points", [])
	var references: Array[Dictionary] = catalog.get("references", [])
	if points.is_empty() or references.size() < 2:
		return base_result
	
	# The surrounding game HUD rows supply the font scale; the damaged row's
	# own slash height is not a safe size measurement for the static icon.
	var font_scale: float = float(nominal_slash_height) / 7.0
	var slash: Rect2i = location.slash_rect
	var bounds: Rect2i = Rect2i(Vector2i.ZERO, image.get_size())
	var best_by_kind: Dictionary = {}
	var measured_positions: int = 0
	for scale_factor in GAME_SCALE_FACTORS:
		var icon_scale: float = font_scale * float(scale_factor)
		var origin_x: int = roundi(float(slash.position.x) - GAME_HORIZONTAL_OFFSET * icon_scale)
		var origin_y: int = roundi(float(slash.position.y) - GAME_VERTICAL_OFFSET * icon_scale)
		var edge: int = ceili(float(ICON_TEXTURE_EDGE) * icon_scale)
		for offset_x in SEARCH_OFFSETS:
			for offset_y in SEARCH_OFFSETS:
				var rect: Rect2i = Rect2i(
					origin_x + int(offset_x), origin_y + int(offset_y), edge, edge
				)
				if not bounds.encloses(rect):
					continue
				
				# Retain a large independent subset of the circular image. The
				# remaining lower rows are diagnostic-only, never silently filled.
				var upper: Array[Dictionary] = _score_icon_region(
					image, rect.position, icon_scale, points, references, UPPER_ICON_ROWS
				)
				if upper.size() < 2:
					continue
				measured_positions += 1
				for candidate in upper:
					var kind: int = int(candidate["kind"])
					if float(candidate["mean_error"]) >= float(
						best_by_kind.get(kind, {}).get("mean_error", INF)
					):
						continue
					best_by_kind[kind] = {
						"kind": candidate["kind"],
						"name": candidate["name"],
						"mean_error": candidate["mean_error"],
						"layout": "GAME_HUD",
						"icon_rect": rect,
						"icon_scale": icon_scale,
					}
	
	# Cross-position uniqueness is retained for the partial search, and the
	# full circle must still be reasonably compatible with the winning icon.
	var ranked: Array[Dictionary] = []
	for candidate in best_by_kind.values():
		ranked.append(candidate)
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["mean_error"]) < float(b["mean_error"])
	)
	if ranked.size() < 2:
		return base_result
	var first: Dictionary = ranked[0]
	var upper_error: float = float(first["mean_error"])
	var upper_margin: float = float(ranked[1]["mean_error"]) - upper_error
	if upper_error > UPPER_ICON_MAX_ERROR or upper_margin < UPPER_ICON_MIN_MARGIN:
		return base_result
	var winning_rect: Rect2i = first["icon_rect"]
	var full: Array[Dictionary] = _score_icon_region(
		image, winning_rect.position, float(first["icon_scale"]),
		points, references, ICON_TEXTURE_EDGE
	)
	if full.is_empty() or int(full[0]["kind"]) != int(first["kind"]) \
			or float(full[0]["mean_error"]) > UPPER_ICON_MAX_FULL_ERROR:
		return base_result
	
	# This recovered type remains independent of X/Y decoding and application.
	var accepted: Dictionary = base_result.duplicate(true)
	accepted["accepted"] = true
	accepted["kind"] = first["kind"]
	accepted["icon_rect"] = first["icon_rect"]
	accepted["layout"] = "GAME_HUD"
	accepted["reason"] = "TRUNCATED_SLASH_UPPER_ICON_MATCH"
	accepted["match_basis"] = "UPPER_CIRCULAR_ICON_PARTIAL"
	accepted["best_error"] = float(full[0]["mean_error"])
	accepted["upper_region_error"] = upper_error
	accepted["upper_region_next_kind_margin"] = upper_margin
	accepted["nominal_slash_height"] = nominal_slash_height
	accepted["ranked_candidates"] = ranked
	accepted["positions_examined"] = int(base_result.get("positions_examined", 0)) + measured_positions
	accepted["score"] = clampf(1.0 - upper_error / score_normalizer, 0.0, 1.0)
	return accepted

#endregion


#region Source-Pixel Sampling

## Scores every catalog kind using the same actual screenshot pixels and geometry.
## [param image] is the original screenshot with no preview rescaling.
## [param origin] is the icon's source-pixel top-left corner.
## [param icon_scale] maps 15x15 catalog pixels into screenshot pixels.
## [param points] is the common opaque circular mask from the catalog.
## [param references] are preloaded static icon colors indexed by that mask.
## [param max_row] restricts sampling to undamaged upper rows when appropriate.
## Returns candidates ordered by mean RGB channel error at this exact position.
static func _score_icon_region(
	image: Image, origin: Vector2i, icon_scale: float,
	points: Array[Vector2i], references: Array[Dictionary], max_row: int
) -> Array[Dictionary]:
	var ranked: Array[Dictionary] = []
	if icon_scale <= 0.0 or image == null or image.is_empty():
		return ranked
	var observed: PackedColorArray = PackedColorArray()
	var indices: Array[int] = []
	for index in range(points.size()):
		var point: Vector2i = points[index]
		if point.y >= max_row:
			continue
		var pixel_x: int = roundi(float(origin.x) + (float(point.x) + 0.5) * icon_scale)
		var pixel_y: int = roundi(float(origin.y) + (float(point.y) + 0.5) * icon_scale)
		if pixel_x < 0 or pixel_y < 0 \
				or pixel_x >= image.get_width() or pixel_y >= image.get_height():
			return ranked
		indices.append(index)
		observed.append(image.get_pixel(pixel_x, pixel_y))
	if indices.size() < MIN_UPPER_OPAQUE_POINTS:
		return ranked
	
	# Calculate original RGB-channel error, retaining the catalog's
	# circular-only sampling mask instead of its transparent square corners.
	for catalog_entry in references:
		var colors: PackedColorArray = catalog_entry["colors"]
		if colors.size() != points.size():
			continue
		var total: float = 0.0
		for index in range(indices.size()):
			var actual: Color = observed[index]
			var expected: Color = colors[indices[index]]
			total += (
				absf(actual.r - expected.r)
				+ absf(actual.g - expected.g)
				+ absf(actual.b - expected.b)
			) * (255.0 / 3.0)
		ranked.append({
			"kind": catalog_entry["kind"],
			"name": catalog_entry["name"],
			"mean_error": total / float(indices.size()),
		})
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["mean_error"]) < float(b["mean_error"])
	)
	return ranked

#endregion
