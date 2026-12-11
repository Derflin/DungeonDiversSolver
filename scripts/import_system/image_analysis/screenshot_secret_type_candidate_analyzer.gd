class_name ScreenshotSecretTypeCandidateAnalyzer
extends RefCounted


# Resource-based candidates are diagnostic evidence, not accepted room identities.
const REFERENCE_SPAN: int = 15
const TOP_CANDIDATES: int = 3
const ALIGNMENT_OFFSETS = [-0.025, 0.0, 0.025]
const COMPARISON_SCALE: float = 0.30
const RED_ACCENT_WEIGHT: float = 0.50
const SHIFTED_ICON_BLEND: float = 0.80
const SHIFTED_GLYPH_THRESHOLD: float = 0.075


# Reference images are reused across rooms within the same import attempt.
static var _reference_images: Dictionary = {}


#region Candidate Ranking

## Ranks static secret-room resources relative to the photographed room image.
## [param source] is the original-resolution screenshot.
## [param cell] is a fully visible, confirmed occupied cell.
## [param signature] contains the shared-pattern and independently measured glyph observations.
## [param restriction] contains confirmed structural restrictions from the type grid.
## Returns diagnostic evidence only, without selecting a final secret kind.
static func rank_cell(
	source: Image, cell: ScreenshotCellObservation,
	signature: Dictionary, restriction: int
) -> Dictionary:
	# Do not score excluded, cropped, or unconfirmed source cells.
	if restriction != ScreenshotRoomTypeGrid.SecretRestriction.NONE:
		return _skipped("EXCLUDED", "Confirmed structure excludes secret rooms.")
	if source == null or source.is_empty() or cell == null \
			or cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM \
			or not cell.is_fully_visible() or not cell.has_visible_pixels():
		return _skipped("UNAVAILABLE", "The source room is missing or partly cropped.")
	if minf(cell.source_rect_px.size.x, cell.source_rect_px.size.y) < float(REFERENCE_SPAN):
		return _skipped("UNAVAILABLE", "The source room is too small for static artwork ranking.")
	
	# Use the layered pattern when available, or retain glyph-only evidence when it is absent.
	var signature_state: String = str(signature.get("secret_signature_state", "UNAVAILABLE"))
	var pattern_supported: bool = signature_state == "LIKELY" or signature_state == "AMBIGUOUS"
	var glyph_supported: bool = str(signature.get("secret_glyph_state", "")) == "LIKELY"
	if not pattern_supported and not glyph_supported:
		return _skipped("NOT_EVALUATED", "Neither the layered pattern nor the shared glyph was observed.")
	
	# A displaced glyph can be sampled independently without shifting the tile background.
	var glyph_shift_x: float = float(signature.get("secret_glyph_shift_x", 0.0))
	var glyph_shift_y: float = float(signature.get("secret_glyph_shift_y", 0.0))
	var glyph_only: bool = not pattern_supported and glyph_supported
	var glyph_displaced: bool = pattern_supported and glyph_supported and (
		absf(glyph_shift_x) >= SHIFTED_GLYPH_THRESHOLD
		or absf(glyph_shift_y) >= SHIFTED_GLYPH_THRESHOLD
	)
	
	# Use the shared secret-room catalog assigned to the GameData autoload.
	var catalog: RoomSecretCatalog = GameData.room_secret_types
	if catalog == null:
		return _skipped("UNAVAILABLE", "The secret-room catalog is unavailable.")
	
	# Compare color differences relative to each artwork's outer background.
	# This reduces the effect of overall floor-color and lighting changes.
	var candidates: Array[Dictionary] = []
	for room_type: RoomSecretType in catalog.get_all():
		if room_type == null:
			continue
		var reference_image: Image = _get_reference_image(room_type)
		if reference_image == null:
			continue
		
		# Compare the uncomposited icon at the independent glyph alignment when needed.
		var icon_score: float = -1.0
		if glyph_only or glyph_displaced:
			icon_score = ScreenshotSecretIconCandidateAnalyzer.score_at_alignment(
				source, cell.source_rect_px, room_type, glyph_shift_x, glyph_shift_y
			)
		if glyph_only:
			if icon_score < 0.0:
				continue
			candidates.append({
				"kind": int(room_type.kind),
				"name": room_type.get_display_name(),
				"score": icon_score,
				"icon_score": icon_score,
				"comparison_mode": "GLYPH_ONLY",
			})
			continue
		
		# Compare bright accent details only for the two similarly colored red secret types.
		var accent_points: Array[Vector2i] = []
		if room_type.kind == RoomSecretType.Kind.DEVIL_ROOM \
				or room_type.kind == RoomSecretType.Kind.RED_ROOM:
			accent_points = ScreenshotSecretAccentAnalyzer.get_accent_points(room_type)
		
		# Select the best common alignment for the original and additional measurements.
		var best_score: float = 0.0
		var best_base_score: float = 0.0
		var best_accent_score: float = 0.0
		for offset_y in ALIGNMENT_OFFSETS:
			for offset_x in ALIGNMENT_OFFSETS:
				var base_score: float = _score_alignment(
					source, cell.source_rect_px, reference_image, float(offset_x), float(offset_y)
				)
				var accent_score: float = base_score
				var combined_score: float = base_score
				if not accent_points.is_empty():
					accent_score = ScreenshotSecretAccentAnalyzer.score_alignment(
						source, cell.source_rect_px, reference_image, accent_points,
						float(offset_x), float(offset_y)
					)
					combined_score = lerpf(base_score, accent_score, RED_ACCENT_WEIGHT)
				if combined_score > best_score:
					best_score = combined_score
					best_base_score = base_score
					best_accent_score = accent_score
		
		# Preserve the original comparison when blending a successfully aligned icon score.
		var candidate: Dictionary = {
			"kind": int(room_type.kind),
			"name": room_type.get_display_name(),
			"score": best_score,
			"legacy_score": best_base_score,
			"comparison_mode": "STATIC",
		}
		if not accent_points.is_empty():
			candidate["accent_score"] = best_accent_score
		if glyph_displaced and icon_score >= 0.0:
			candidate["unshifted_score"] = best_score
			candidate["icon_score"] = icon_score
			candidate["score"] = lerpf(best_score, icon_score, SHIFTED_ICON_BLEND)
			candidate["comparison_mode"] = "ICON_ALIGNED"
		candidates.append(candidate)
	
	# Preserve the best alternatives and score margin for manual calibration.
	if candidates.is_empty():
		return _skipped("UNAVAILABLE", "No compatible static reference images were available.")
	candidates.sort_custom(_higher_score_first)
	var best: float = float(candidates[0]["score"])
	var runner_up: float = float(candidates[1]["score"]) if candidates.size() > 1 else 0.0
	
	# Record additional red-foreground evidence only for fully supported glyph artwork.
	# This comparison never modifies the original resource ranking or its scores.
	var red_pair_evidence: Dictionary = {}
	if pattern_supported and glyph_supported:
		var devil_reference: RoomSecretType = catalog.get_type(RoomSecretType.Kind.DEVIL_ROOM)
		var red_reference: RoomSecretType = catalog.get_type(RoomSecretType.Kind.RED_ROOM)
		if devil_reference != null and red_reference != null:
			red_pair_evidence = ScreenshotSecretAccentAnalyzer.measure_red_pair_contrast(
				source, cell.source_rect_px, devil_reference, red_reference
			)
	
	# Distinguish reliable layered-artwork ranking from a glyph-only fallback.
	var state: String = "GLYPH_ONLY" if glyph_only else "RANKED"
	var reason: String = "Static reference ranking with targeted red-icon accent evidence; no room identity assigned."
	if glyph_only:
		reason = "Shared glyph only; static icon colors do not reliably identify a room type without layered-background evidence."
	elif glyph_displaced:
		reason = "Static artwork and independently aligned icon evidence; no room identity assigned."
	return {
		"secret_candidate_state": state,
		"secret_candidate_score": best,
		"secret_candidate_margin": best - runner_up,
		"secret_candidate_top": candidates.slice(0, mini(TOP_CANDIDATES, candidates.size())),
		"secret_candidate_all": candidates.duplicate(true),
		"secret_candidate_reason": reason,
		"secret_red_pair_evidence": red_pair_evidence,
	}


## Creates a documented outcome when candidate matching must be skipped.
## [param state] describes the reason no ranking was attempted.
## [param reason] is a readable explanation for inspection.
static func _skipped(state: String, reason: String) -> Dictionary:
	return {"secret_candidate_state": state, "secret_candidate_reason": reason}


## Orders result dictionaries by descending heuristic similarity.
## [param first] is the left candidate.
## [param second] is the right candidate.
static func _higher_score_first(first: Dictionary, second: Dictionary) -> bool:
	return float(first["score"]) > float(second["score"])

#endregion


#region Reference Images

## Returns the existing resource's full static artwork at its native resolution.
## [param room_type] is one resource from the project's secret-room catalog.
static func _get_reference_image(room_type: RoomSecretType) -> Image:
	if _reference_images.has(room_type.kind):
		return _reference_images[room_type.kind] as Image
	
	# Error Room uses its static frame only; animation matching is deliberately deferred.
	var texture: Texture2D = room_type.get_static_texture()
	if texture == null:
		return null
	var image: Image = texture.get_image()
	if image == null or image.is_empty() \
			or image.get_size() != Vector2i(REFERENCE_SPAN, REFERENCE_SPAN):
		return null
	_reference_images[room_type.kind] = image
	return image

#endregion


#region Normalized Artwork Comparison

## Measures agreement of sprite details after removing each tile's base color.
## [param source] is the unscaled original screenshot.
## [param bounds] is the source-pixel rectangle of the room.
## [param reference_image] is the existing 15x15 composite static artwork.
## [param offset_x] is a small horizontal registration adjustment in cell units.
## [param offset_y] is a small vertical registration adjustment in cell units.
static func _score_alignment(
	source: Image, bounds: Rect2, reference_image: Image,
	offset_x: float, offset_y: float
) -> float:
	# Use corner colors as a local anchor rather than matching absolute RGB values.
	var source_base: Color = _sample_source(source, bounds, 1, 1, offset_x, offset_y)
	var reference_base: Color = reference_image.get_pixel(1, 1)
	var total_error: float = 0.0
	var count: int = 0
	for y in range(2, REFERENCE_SPAN - 2, 2):
		for x in range(2, REFERENCE_SPAN - 2, 2):
			var observed: Color = _sample_source(source, bounds, x, y, offset_x, offset_y)
			var expected: Color = reference_image.get_pixel(x, y)
			total_error += _relative_color_error(observed, source_base, expected, reference_base)
			count += 1
	
	# Return a bounded heuristic score, not a probability.
	return clampf(1.0 - (total_error / float(maxi(1, count))) / COMPARISON_SCALE, 0.0, 1.0)


## Samples a point expressed in native 15x15 texture coordinates.
## [param source] is the original screenshot.
## [param bounds] is the detected cell rectangle.
## [param x] is the horizontal reference pixel position.
## [param y] is the vertical reference pixel position.
## [param shift_x] is an optional fraction-of-cell translation.
## [param shift_y] is an optional fraction-of-cell translation.
static func _sample_source(
	source: Image, bounds: Rect2, x: int, y: int,
	shift_x: float, shift_y: float
) -> Color:
	var u: float = (float(x) + 0.5) / float(REFERENCE_SPAN) + shift_x
	var v: float = (float(y) + 0.5) / float(REFERENCE_SPAN) + shift_y
	var px: int = clampi(roundi(bounds.position.x + bounds.size.x * u), 0, source.get_width() - 1)
	var py: int = clampi(roundi(bounds.position.y + bounds.size.y * v), 0, source.get_height() - 1)
	return source.get_pixel(px, py)


## Compares RGB differences relative to the reference and observed base colors.
## [param observed] is a pixel from the screenshot.
## [param observed_base] is the screenshot's local background reference.
## [param expected] is a corresponding resource-art pixel.
## [param expected_base] is the resource's local background reference.
static func _relative_color_error(
	observed: Color, observed_base: Color,
	expected: Color, expected_base: Color
) -> float:
	var red: float = (observed.r - observed_base.r) - (expected.r - expected_base.r)
	var green: float = (observed.g - observed_base.g) - (expected.g - expected_base.g)
	var blue: float = (observed.b - observed_base.b) - (expected.b - expected_base.b)
	return sqrt(red * red + green * green + blue * blue) / sqrt(3.0)

#endregion
