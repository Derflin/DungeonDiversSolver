class_name ScreenshotSpecialTypeCandidateAnalyzer
extends RefCounted


# Compare each special-room icon's silhouette and relative luminance pattern.
const REFERENCE_SPAN: int = 15
const TOP_CANDIDATES: int = 3
const ALIGNMENT_OFFSETS: Array[float] = [-0.025, 0.0, 0.025]
const FOREGROUND_WEIGHT: float = 0.65
const LUMINANCE_PATTERN_WEIGHT: float = 0.30
const LUMINANCE_PATTERN_TOLERANCE: float = 0.25
const MIN_ICON_PIXELS: int = 8
const MIN_CLEAR_PIXELS: int = 8

# Compare the Library book's native pale pages and blue lower edge independently
# from the generic candidate ranking and the Shop/Treasure gold masks.
const LIBRARY_COLOR_MAX_CHANNEL_ERROR: float = 0.08
const LIBRARY_COLOR_ALIGNMENT_OFFSETS: Array[float] = [-0.10, -0.05, 0.0, 0.05, 0.10]

# Recognize the warm-gold pigment separately from generic icon contrast.
# The reference and screenshot use slightly different thresholds to allow
# image scaling while excluding the ordinary tan room floor.
const GOLD_REFERENCE_MIN_RED: float = 0.50
const GOLD_REFERENCE_MIN_GREEN: float = 0.30
const GOLD_REFERENCE_RED_BLUE_RATIO: float = 1.60
const GOLD_SOURCE_MIN_RED: float = 0.57
const GOLD_SOURCE_MIN_GREEN: float = 0.38
const GOLD_SOURCE_RED_BLUE_RATIO: float = 1.80
const GOLD_SOURCE_GREEN_BLUE_RATIO: float = 1.50

# Compare a Shop coin's pale highlight and golden/amber pixels with their
# original catalog colors, separately from generic icon candidate scores.
# Wider alignment offsets accommodate different pixel-art placement/scale.
const SHOP_COLOR_REFERENCE_MIN_RED: float = 0.50
const SHOP_COLOR_REFERENCE_MIN_GREEN: float = 0.40
const SHOP_COLOR_MAX_CHANNEL_ERROR: float = 0.08
const SHOP_COLOR_ALIGNMENT_OFFSETS: Array[float] = [-0.10, -0.05, 0.0, 0.05, 0.10]


# Native reference masks are shared across cells in a single running application.
static var _reference_masks: Dictionary = {}


#region Special Candidate Ranking

## Ranks static special-room icons without assigning an accepted room identity.
## [param source] is the original-resolution screenshot image.
## [param cell] is an occupied cell with its source-pixel bounds.
## Returns diagnostic rankings from silhouette and reference-pixel luminance.
static func rank_cell(source: Image, cell: ScreenshotCellObservation) -> Dictionary:
	# Preserve cropped, unknown and insufficient-resolution rooms as unavailable.
	if source == null or source.is_empty() or cell == null \
			or cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM \
			or not cell.is_fully_visible() or not cell.has_visible_pixels():
		return _skipped("UNAVAILABLE", "The source room is missing or partly cropped.")
	if minf(cell.source_rect_px.size.x, cell.source_rect_px.size.y) < float(REFERENCE_SPAN):
		return _skipped("UNAVAILABLE", "The source room is too small for icon matching.")
	
	# Use the shared special-room catalog assigned to the GameData autoload.
	var catalog: RoomSpecialCatalog = GameData.room_special_types
	if catalog == null:
		return _skipped("UNAVAILABLE", "The special-room catalog is unavailable.")
	
	# Compare all catalog entries, regardless of secret-pattern or connection evidence.
	var candidates: Array[Dictionary] = []
	var gold_reference_masks: Dictionary = {}
	var library_reference_mask: Dictionary = {}
	for room_type: RoomSpecialType in catalog.get_all():
		if room_type == null:
			continue
		var mask: Dictionary = _get_icon_mask(room_type)
		if mask.is_empty():
			continue
		
		# Reuse catalog-derived gold masks for an independent Shop/Treasure
		# shape comparison; do not alter the existing overall candidate scores.
		if room_type.kind == RoomSpecialType.Kind.SHOP \
				or room_type.kind == RoomSpecialType.Kind.TREASURE:
			gold_reference_masks[int(room_type.kind)] = mask
		
		# Preserve the original catalog Library mask for an independent book-color
		# comparison; do not modify any candidate's score or ordering.
		if room_type.kind == RoomSpecialType.Kind.LIBRARY:
			library_reference_mask = mask
		
		# Retain the strongest combined alignment and the independent silhouette baseline.
		var best_alignment: Dictionary = {}
		var best_silhouette: float = 0.0
		for offset_y: float in ALIGNMENT_OFFSETS:
			for offset_x: float in ALIGNMENT_OFFSETS:
				var measurement: Dictionary = _score_alignment(
					source, cell.source_rect_px, mask, offset_x, offset_y
				)
				best_silhouette = maxf(best_silhouette, float(measurement["silhouette_score"]))
				if best_alignment.is_empty() or float(measurement["score"]) > float(best_alignment["score"]):
					best_alignment = measurement
		
		# Report independent score components without accepting a room identity.
		candidates.append({
			"kind": int(room_type.kind),
			"name": room_type.get_display_name(),
			"score": float(best_alignment["score"]),
			"silhouette_score": best_silhouette,
			"luminance_pattern_score": float(best_alignment["luminance_pattern_score"]),
		})
	
	# Record alternatives and separation without treating the leading score as a type.
	if candidates.is_empty():
		return _skipped("UNAVAILABLE", "No compatible special-room icon masks were available.")
	candidates.sort_custom(_higher_score_first)
	var best: float = float(candidates[0]["score"])
	var second: float = float(candidates[1]["score"]) if candidates.size() > 1 else 0.0
	var result: Dictionary = {
		"special_candidate_state": "RANKED",
		"special_candidate_score": best,
		"special_candidate_margin": best - second,
		"special_candidate_top": candidates.slice(0, mini(TOP_CANDIDATES, candidates.size())),
		"special_candidate_all": candidates.duplicate(true),
		"special_candidate_reason": "Icon silhouette and exposure-adjusted luminance-pattern ranking; no room identity assigned.",
	}
	
	# Gold-shape evidence is measured separately and never changes the ranking.
	# Only sample it when Shop or Treasure already appears in the top three.
	var gold_relevant: bool = false
	for index in range(mini(TOP_CANDIDATES, candidates.size())):
		var candidate_kind: int = int(candidates[index].get("kind", -1))
		if candidate_kind == RoomSpecialType.Kind.SHOP \
				or candidate_kind == RoomSpecialType.Kind.TREASURE:
			gold_relevant = true
			break
	if gold_relevant:
		result.merge(
			_score_gold_icon_pair(source, cell.source_rect_px, gold_reference_masks),
			true
		)
		
		# Measure the Shop icon's native colors only when Shop ranks first.
		# This never changes the candidate order or any generic score.
		if int(candidates[0].get("kind", -1)) == RoomSpecialType.Kind.SHOP \
				and gold_reference_masks.has(int(RoomSpecialType.Kind.SHOP)):
			result.merge(
				_score_shop_reference_colors(
					source, cell.source_rect_px,
					gold_reference_masks[int(RoomSpecialType.Kind.SHOP)]
				),
				true
			)
	
	# The book's page and blue-edge colors can corroborate an otherwise
	# narrowly separated Library winner, without changing its original score.
	if int(candidates[0].get("kind", -1)) == RoomSpecialType.Kind.LIBRARY \
			and not library_reference_mask.is_empty():
		result.merge(
			_score_library_reference_colors(
				source, cell.source_rect_px, library_reference_mask
			),
			true
		)
	return result


## Returns a labeled non-ranking result for unavailable source or reference data.
## [param state] distinguishes the skipped-result category.
## [param reason] explains why icon comparison did not run.
static func _skipped(state: String, reason: String) -> Dictionary:
	return {"special_candidate_state": state, "special_candidate_reason": reason}


## Orders candidate dictionaries by combined visual evidence.
## [param first] is the first ranked candidate.
## [param second] is the comparison candidate.
static func _higher_score_first(first: Dictionary, second: Dictionary) -> bool:
	return float(first["score"]) > float(second["score"])

#endregion


#region Reference Silhouettes

## Returns opaque icon coordinates/colors and safely clear pixels for one catalog type.
## [param room_type] is one special-room resource with a 15x15 static icon.
static func _get_icon_mask(room_type: RoomSpecialType) -> Dictionary:
	# Reuse masks so each room only resamples the screenshot, not resource textures.
	if _reference_masks.has(room_type.kind):
		return _reference_masks[room_type.kind]
	var texture: Texture2D = room_type.get_static_texture(true)
	if texture == null:
		return {}
	var image: Image = texture.get_image()
	if image == null or image.is_empty() \
			or image.get_size() != Vector2i(REFERENCE_SPAN, REFERENCE_SPAN):
		return {}
	
	# Record opaque reference pixels and their colors in the same sampling order.
	var foreground: Array[Vector2i] = []
	var foreground_colors: Array[Color] = []
	var clear: Array[Vector2i] = []
	var gold_positions: Dictionary = {}
	for y in range(2, REFERENCE_SPAN - 2):
		for x in range(2, REFERENCE_SPAN - 2):
			var pixel: Color = image.get_pixel(x, y)
			if pixel.a >= 0.75:
				foreground.append(Vector2i(x, y))
				foreground_colors.append(pixel)
				if pixel.r > GOLD_REFERENCE_MIN_RED \
						and pixel.g > GOLD_REFERENCE_MIN_GREEN \
						and pixel.r > pixel.b * GOLD_REFERENCE_RED_BLUE_RATIO:
					gold_positions[Vector2i(x, y)] = true
			elif pixel.a <= 0.05 and _is_clear_in_neighbors(image, x, y):
				clear.append(Vector2i(x, y))
	
	# Decline references with too little positive or negative evidence to rank safely.
	if foreground.size() < MIN_ICON_PIXELS or clear.size() < MIN_CLEAR_PIXELS:
		return {}
	var mask: Dictionary = {
		"foreground": foreground,
		"foreground_colors": foreground_colors,
		"clear": clear,
		"gold_positions": gold_positions,
	}
	_reference_masks[room_type.kind] = mask
	return mask


## Checks that a clear reference pixel is not immediately adjacent to icon artwork.
## [param image] contains the resource's uncomposited transparent icon.
## [param x] is the candidate pixel's horizontal coordinate.
## [param y] is the candidate pixel's vertical coordinate.
static func _is_clear_in_neighbors(image: Image, x: int, y: int) -> bool:
	return image.get_pixel(x - 1, y).a <= 0.05 \
		and image.get_pixel(x + 1, y).a <= 0.05 \
		and image.get_pixel(x, y - 1).a <= 0.05 \
		and image.get_pixel(x, y + 1).a <= 0.05

#endregion


#region Silhouette Sampling

## Scores local icon contrast and exposure-adjusted per-pixel luminance at one alignment.
## [param source] is the original-resolution screenshot image.
## [param bounds] is the measured full cell rectangle in source pixels.
## [param mask] contains opaque reference pixels, colors and safely clear positions.
## [param shift_x] is the horizontal alignment adjustment in cell units.
## [param shift_y] is the vertical alignment adjustment in cell units.
## Returns the combined score and independent diagnostic components.
static func _score_alignment(
	source: Image, bounds: Rect2, mask: Dictionary,
	shift_x: float, shift_y: float
) -> Dictionary:
	# Estimate the local background without assuming a fixed floor palette.
	var base: Color = _sample_base_color(source, bounds, shift_x, shift_y)
	var foreground: Array = mask["foreground"]
	var reference_colors: Array = mask["foreground_colors"]
	var clear: Array = mask["clear"]
	
	# Measure opaque-shape contrast and preserve relative reference-pixel brightness.
	var foreground_score: float = 0.0
	var luminance_offsets: Array[float] = []
	for index in range(foreground.size()):
		var point: Vector2i = foreground[index]
		var observed: Color = _sample_source(source, bounds, point, shift_x, shift_y)
		var expected: Color = reference_colors[index]
		var delta: float = _rgb_distance(observed, base)
		foreground_score += clampf((delta - 0.075) / 0.15, 0.0, 1.0)
		luminance_offsets.append(_luminance(observed) - _luminance(expected))
	foreground_score /= float(maxi(1, foreground.size()))
	
	# Measure safely clear space without treating barricades as icon colors.
	var clear_score: float = 0.0
	for point: Vector2i in clear:
		var observed: Color = _sample_source(source, bounds, point, shift_x, shift_y)
		var delta: float = _rgb_distance(observed, base)
		clear_score += 1.0 - clampf((delta - 0.045) / 0.15, 0.0, 1.0)
	clear_score /= float(maxi(1, clear.size()))
	
	# Keep the original silhouette measurement separately for diagnostics.
	var silhouette_score: float = clampf(
		FOREGROUND_WEIGHT * foreground_score + (1.0 - FOREGROUND_WEIGHT) * clear_score,
		0.0, 1.0
	)
	
	# Remove a common brightness shift, then compare the internal icon pattern.
	luminance_offsets.sort()
	var middle: int = floori(float(luminance_offsets.size()) / 2.0)
	var exposure_shift: float = luminance_offsets[middle]
	if luminance_offsets.size() % 2 == 0:
		exposure_shift = (luminance_offsets[middle - 1] + luminance_offsets[middle]) * 0.5
	var luminance_score: float = 0.0
	for offset: float in luminance_offsets:
		luminance_score += 1.0 - clampf(
			absf(offset - exposure_shift) / LUMINANCE_PATTERN_TOLERANCE, 0.0, 1.0
		)
	luminance_score /= float(maxi(1, luminance_offsets.size()))
	
	# Rank candidates using both shape and relative artwork, without assigning types.
	var combined: float = clampf(
		(1.0 - LUMINANCE_PATTERN_WEIGHT) * silhouette_score
		+ LUMINANCE_PATTERN_WEIGHT * luminance_score,
		0.0, 1.0
	)
	return {
		"score": combined,
		"silhouette_score": silhouette_score,
		"luminance_pattern_score": luminance_score,
	}


## Compares the native Library book's colored pages and blue lower edge with a room.
## [param source] contains original screenshot pixels without changing their format.
## [param bounds] is the confirmed, fully visible room rectangle in source pixels.
## [param reference_mask] contains the catalog Library icon's pixels and colors.
## Returns independent color evidence without changing the special candidate ranking.
static func _score_library_reference_colors(
	source: Image, bounds: Rect2, reference_mask: Dictionary
) -> Dictionary:
	var foreground: Array = reference_mask.get("foreground", [])
	var reference_colors: Array = reference_mask.get("foreground_colors", [])
	if foreground.is_empty() or foreground.size() != reference_colors.size():
		return {}
	
	# Exclude the near-black icon outline. Preserve neutral paper colors and
	# blue bindings, which together distinguish the Library's open-book motif.
	var positions: Array[Vector2i] = []
	var colors: Array[Color] = []
	var blue_flags: Array[bool] = []
	var page_flags: Array[bool] = []
	var blue_reference_count: int = 0
	var page_reference_count: int = 0
	for index in range(foreground.size()):
		var expected: Color = reference_colors[index]
		if expected.r < 0.30 or expected.g < 0.30 or expected.b < 0.20:
			continue
		positions.append(foreground[index])
		colors.append(expected)
		var is_blue: bool = expected.b >= expected.r + 0.18 \
				and expected.b >= expected.g + 0.06
		var is_page: bool = expected.r >= 0.72 \
				and expected.g >= 0.68 and expected.b >= 0.59
		blue_flags.append(is_blue)
		page_flags.append(is_page)
		if is_blue:
			blue_reference_count += 1
		if is_page:
			page_reference_count += 1
	if positions.size() < 38 or blue_reference_count < 5 \
			or page_reference_count < 16:
		return {}
	
	# Keep one coherent alignment for every sampled book pixel. Choosing
	# separate offsets per color would produce unsupported apparent matches.
	var best_matches: int = -1
	var best_blue_matches: int = 0
	var best_page_matches: int = 0
	var best_offset_x: float = 0.0
	var best_offset_y: float = 0.0
	for shift_y: float in LIBRARY_COLOR_ALIGNMENT_OFFSETS:
		for shift_x: float in LIBRARY_COLOR_ALIGNMENT_OFFSETS:
			var matches: int = 0
			var blue_matches: int = 0
			var page_matches: int = 0
			for index in range(positions.size()):
				var observed: Color = _sample_source(
					source, bounds, positions[index], shift_x, shift_y
				)
				var expected: Color = colors[index]
				var matched: bool = \
						absf(observed.r - expected.r) <= LIBRARY_COLOR_MAX_CHANNEL_ERROR \
						and absf(observed.g - expected.g) <= LIBRARY_COLOR_MAX_CHANNEL_ERROR \
						and absf(observed.b - expected.b) <= LIBRARY_COLOR_MAX_CHANNEL_ERROR
				if matched:
					matches += 1
					if blue_flags[index]:
						blue_matches += 1
					if page_flags[index]:
						page_matches += 1
			if matches > best_matches:
				best_matches = matches
				best_blue_matches = blue_matches
				best_page_matches = page_matches
				best_offset_x = shift_x
				best_offset_y = shift_y
	
	return {
		"special_library_color_state": "MEASURED",
		"special_library_color_score": float(best_matches) / float(positions.size()),
		"special_library_color_matches": best_matches,
		"special_library_color_reference_count": positions.size(),
		"special_library_blue_reference_count": blue_reference_count,
		"special_library_blue_matches": best_blue_matches,
		"special_library_page_reference_count": page_reference_count,
		"special_library_page_matches": best_page_matches,
		"special_library_color_offset_x": best_offset_x,
		"special_library_color_offset_y": best_offset_y,
	}


## Compares the Shop reference's pale highlight and gold colors with the screenshot.
## [param source] contains original-resolution pixels before a room type is assigned.
## [param bounds] is the fully visible cell rectangle in source-image coordinates.
## [param reference_mask] is the cached native Shop icon foreground/colors mask.
## Returns separate measured color-match evidence without changing candidate scores.
static func _score_shop_reference_colors(
	source: Image, bounds: Rect2, reference_mask: Dictionary
) -> Dictionary:
	var foreground: Array = reference_mask.get("foreground", [])
	var reference_colors: Array = reference_mask.get("foreground_colors", [])
	if foreground.is_empty() or foreground.size() != reference_colors.size():
		return {}
	
	# Include the pale vertical highlight as well as solid gold/shadow pixels.
	# Exclude the near-black icon outline and the ordinary tan room floor.
	var color_positions: Array[Vector2i] = []
	var color_values: Array[Color] = []
	for index in range(foreground.size()):
		var expected: Color = reference_colors[index]
		if expected.r > SHOP_COLOR_REFERENCE_MIN_RED \
				and expected.g > SHOP_COLOR_REFERENCE_MIN_GREEN:
			color_positions.append(foreground[index])
			color_values.append(expected)
	if color_positions.size() < 20:
		return {}
	
	# Use one common alignment for the entire Shop palette, not a separate
	# alignment for each color. The compared pixels remain spatially coherent.
	var best_match_count: int = 0
	var best_shift_x: float = 0.0
	var best_shift_y: float = 0.0
	for shift_y: float in SHOP_COLOR_ALIGNMENT_OFFSETS:
		for shift_x: float in SHOP_COLOR_ALIGNMENT_OFFSETS:
			var match_count: int = 0
			for index in range(color_positions.size()):
				var observed: Color = _sample_source(
					source, bounds, color_positions[index], shift_x, shift_y
				)
				var expected: Color = color_values[index]
				if absf(observed.r - expected.r) <= SHOP_COLOR_MAX_CHANNEL_ERROR \
						and absf(observed.g - expected.g) <= SHOP_COLOR_MAX_CHANNEL_ERROR \
						and absf(observed.b - expected.b) <= SHOP_COLOR_MAX_CHANNEL_ERROR:
					match_count += 1
			if match_count > best_match_count:
				best_match_count = match_count
				best_shift_x = shift_x
				best_shift_y = shift_y
	
	return {
		"special_shop_color_state": "MEASURED",
		"special_shop_color_score": float(best_match_count) / float(color_positions.size()),
		"special_shop_color_match_count": best_match_count,
		"special_shop_color_reference_count": color_positions.size(),
		"special_shop_color_shift_x": best_shift_x,
		"special_shop_color_shift_y": best_shift_y,
	}


## Compares source gold-pigment placement with the native Shop and Treasure masks.
## [param source] contains the screenshot pixels before any type is assigned.
## [param bounds] identifies the fully visible source room rectangle.
## [param reference_masks] contains the cached Shop and Treasure icon masks.
## Returns the best independent Dice similarities and observed gold-pixel count.
static func _score_gold_icon_pair(
	source: Image, bounds: Rect2, reference_masks: Dictionary
) -> Dictionary:
	if not reference_masks.has(int(RoomSpecialType.Kind.TREASURE)) \
			or not reference_masks.has(int(RoomSpecialType.Kind.SHOP)):
		return {}
	
	var treasure_mask: Dictionary = reference_masks[int(RoomSpecialType.Kind.TREASURE)]
	var shop_mask: Dictionary = reference_masks[int(RoomSpecialType.Kind.SHOP)]
	var treasure_gold: Dictionary = treasure_mask.get("gold_positions", {})
	var shop_gold: Dictionary = shop_mask.get("gold_positions", {})
	if treasure_gold.is_empty() or shop_gold.is_empty():
		return {}
	
	var best_treasure_score: float = 0.0
	var best_shop_score: float = 0.0
	var best_treasure_gold_count: int = 0
	for offset_y: float in ALIGNMENT_OFFSETS:
		for offset_x: float in ALIGNMENT_OFFSETS:
			var observed_gold_count: int = 0
			var treasure_overlap: int = 0
			var shop_overlap: int = 0
			for y in range(2, REFERENCE_SPAN - 2):
				for x in range(2, REFERENCE_SPAN - 2):
					var point: Vector2i = Vector2i(x, y)
					var observed: Color = _sample_source(
						source, bounds, point, offset_x, offset_y
					)
					if not _is_gold_source_pixel(observed):
						continue
					observed_gold_count += 1
					if treasure_gold.has(point):
						treasure_overlap += 1
					if shop_gold.has(point):
						shop_overlap += 1
			
			var treasure_score: float = (2.0 * float(treasure_overlap)) \
					/ float(treasure_gold.size() + observed_gold_count)
			var shop_score: float = (2.0 * float(shop_overlap)) \
					/ float(shop_gold.size() + observed_gold_count)
			if treasure_score > best_treasure_score:
				best_treasure_score = treasure_score
				best_treasure_gold_count = observed_gold_count
			best_shop_score = maxf(best_shop_score, shop_score)
	
	return {
		"special_gold_shape_state": "MEASURED",
		"special_treasure_gold_score": best_treasure_score,
		"special_shop_gold_score": best_shop_score,
		"special_gold_observed_pixels": best_treasure_gold_count,
	}


## Checks whether a sampled foreground pixel has the warm-gold pigment signature.
## [param pixel] is the normalized screenshot color sampled inside a cell.
static func _is_gold_source_pixel(pixel: Color) -> bool:
	return pixel.r > GOLD_SOURCE_MIN_RED \
			and pixel.g > GOLD_SOURCE_MIN_GREEN \
			and pixel.r > pixel.b * GOLD_SOURCE_RED_BLUE_RATIO \
			and pixel.g > pixel.b * GOLD_SOURCE_GREEN_BLUE_RATIO


## Converts a sampled color into its luminance for relative icon-pattern comparison.
## [param color] is a source or reference pixel in normalized RGB channels.
static func _luminance(color: Color) -> float:
	return color.r * 0.2126 + color.g * 0.7152 + color.b * 0.0722


## Estimates a robust base color without assuming the game's floor palette.
## [param source] contains the original screenshot pixels.
## [param bounds] is the cell rectangle in screenshot coordinates.
## [param shift_x] offsets all ring samples horizontally in cell units.
## [param shift_y] offsets all ring samples vertically in cell units.
static func _sample_base_color(
	source: Image, bounds: Rect2, shift_x: float, shift_y: float
) -> Color:
	# Use several perimeter positions so one dark edge does not define the base.
	var points: Array[Vector2i] = [
		Vector2i(1, 1), Vector2i(7, 1), Vector2i(13, 1),
		Vector2i(1, 7), Vector2i(13, 7),
		Vector2i(1, 13), Vector2i(7, 13), Vector2i(13, 13),
	]
	var reds: Array[float] = []
	var greens: Array[float] = []
	var blues: Array[float] = []
	for point: Vector2i in points:
		var sample: Color = _sample_source(source, bounds, point, shift_x, shift_y)
		reds.append(sample.r)
		greens.append(sample.g)
		blues.append(sample.b)
	
	# Channel medians reduce sensitivity to edges, shadows and compressed pixels.
	reds.sort()
	greens.sort()
	blues.sort()
	var middle: int = floori(float(reds.size()) / 2.0)
	return Color(
		(reds[middle - 1] + reds[middle]) * 0.5,
		(greens[middle - 1] + greens[middle]) * 0.5,
		(blues[middle - 1] + blues[middle]) * 0.5
	)


## Samples a native icon coordinate from the full-size source rectangle.
## [param source] supplies source-resolution screenshot pixels.
## [param bounds] is the corresponding grid cell rectangle.
## [param point] is a location in 15x15 reference icon coordinates.
## [param shift_x] offsets horizontal sampling in fractions of a cell.
## [param shift_y] offsets vertical sampling in fractions of a cell.
static func _sample_source(
	source: Image, bounds: Rect2, point: Vector2i,
	shift_x: float, shift_y: float
) -> Color:
	# Register the reference pixel center to the screenshot's measured cell bounds.
	var u: float = (float(point.x) + 0.5) / float(REFERENCE_SPAN) + shift_x
	var v: float = (float(point.y) + 0.5) / float(REFERENCE_SPAN) + shift_y
	var px: int = clampi(roundi(bounds.position.x + bounds.size.x * u), 0, source.get_width() - 1)
	var py: int = clampi(roundi(bounds.position.y + bounds.size.y * v), 0, source.get_height() - 1)
	return source.get_pixel(px, py)


## Returns normalized RGB distance between two screenshot pixels.
## [param first] is a sampled foreground or background pixel.
## [param second] is the local room-background reference.
static func _rgb_distance(first: Color, second: Color) -> float:
	var red: float = first.r - second.r
	var green: float = first.g - second.g
	var blue: float = first.b - second.b
	return sqrt(red * red + green * green + blue * blue) / sqrt(3.0)

#endregion
