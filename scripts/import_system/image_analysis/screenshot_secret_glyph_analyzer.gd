class_name ScreenshotSecretGlyphAnalyzer
extends RefCounted


# Compare a shared question-mark silhouette independently of secret-room background colors.
const REFERENCE_SPAN: int = 15
const MIN_CELL_SPAN_PX: float = 15.0
const MIN_GLYPH_PAIRS: int = 8
const LIKELY_THRESHOLD: float = 0.70
const AMBIGUOUS_THRESHOLD: float = 0.40
const NORMAL_OFFSETS: Array[float] = [-0.025, 0.0, 0.025]
const RAISED_ICON_OFFSETS: Array[float] = [-0.150, -0.125, -0.100]

# Catalog-derived contrast pairs are shared across cells in the current process.
static var _reference_pairs: Dictionary = {}


#region Shared Glyph Analysis

## Measures evidence of the question-mark icon shared by known secret-room sprites.
## [param source] is the original-resolution screenshot image.
## [param cell] is a fully visible, confirmed occupied cell.
## [param restriction] is the confirmed structural secret-room exclusion mask.
## Returns diagnostic evidence without choosing a specific secret-room type.
static func analyze_cell(
	source: Image, cell: ScreenshotCellObservation, restriction: int
) -> Dictionary:
	# Preserve confirmed structural exclusions independently of visual evidence.
	if restriction != ScreenshotRoomTypeGrid.SecretRestriction.NONE:
		return _unavailable_result("EXCLUDED", "Confirmed connections or barricades exclude secrets.")
	if source == null or source.is_empty() or cell == null \
			or cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
		return _unavailable_result("UNAVAILABLE", "The source screenshot or occupied cell is missing.")
	if not cell.is_fully_visible() or not cell.has_visible_pixels() \
			or minf(cell.source_rect_px.size.x, cell.source_rect_px.size.y) < MIN_CELL_SPAN_PX:
		return _unavailable_result("UNAVAILABLE", "The room is cropped or too small for glyph analysis.")
	
	# Use the known shared glyph plus Error Room's related static glyph geometry.
	var pairs_by_type: Dictionary = _get_reference_pairs()
	if pairs_by_type.is_empty():
		return _unavailable_result("UNAVAILABLE", "Compatible secret-room icon resources are unavailable.")
	var best_score: float = 0.0
	var best_kind: int = RoomSecretType.Kind.NONE
	var best_shift: Vector2 = Vector2.ZERO
	for kind in pairs_by_type:
		var pairs: Array = pairs_by_type[kind]
		for shift_y: float in NORMAL_OFFSETS:
			for shift_x: float in NORMAL_OFFSETS:
				var score: float = _measure_pairs(source, cell.source_rect_px, pairs, shift_x, shift_y)
				if score > best_score:
					best_score = score
					best_kind = int(kind)
					best_shift = Vector2(shift_x, shift_y)
	
	# Search a small raised-icon band only if normal registration was inconclusive.
	if best_score < LIKELY_THRESHOLD:
		for kind in pairs_by_type:
			var pairs: Array = pairs_by_type[kind]
			for shift_y: float in RAISED_ICON_OFFSETS:
				for shift_x: float in NORMAL_OFFSETS:
					var score: float = _measure_pairs(source, cell.source_rect_px, pairs, shift_x, shift_y)
					if score > best_score:
						best_score = score
						best_kind = int(kind)
						best_shift = Vector2(shift_x, shift_y)
	
	# Report a visual shape observation, never a secret type or probability.
	var state: String = "NOT_OBSERVED"
	if best_score >= LIKELY_THRESHOLD:
		state = "LIKELY"
	elif best_score >= AMBIGUOUS_THRESHOLD:
		state = "AMBIGUOUS"
	return {
		"secret_glyph_state": state,
		"secret_glyph_score": best_score,
		"secret_glyph_shift_x": best_shift.x,
		"secret_glyph_shift_y": best_shift.y,
		"secret_glyph_reference": "Error" if best_kind == RoomSecretType.Kind.ERROR_ROOM else "Common",
		"secret_glyph_reason": "Question-mark contrast geometry; not a specific room-type identity.",
	}


## Returns a labeled non-scoring observation for excluded or unavailable cells.
## [param state] describes the reason no glyph score was produced.
## [param reason] explains the missing evidence in the inspector.
static func _unavailable_result(state: String, reason: String) -> Dictionary:
	return {"secret_glyph_state": state, "secret_glyph_reason": reason}

#endregion


#region Catalog Reference Geometry

## Collects dark-glyph and adjacent bright-pixel pairs from static catalog icons.
## The returned dictionary is keyed by the reference kind, not by screenshot identity.
static func _get_reference_pairs() -> Dictionary:
	# Reuse masks after the first successful resource lookup.
	if not _reference_pairs.is_empty():
		return _reference_pairs
	var catalog: RoomSecretCatalog = GameData.room_secret_types
	if catalog == null:
		return {}
	
	# Extract local contrast pairs from two documented question-mark geometries.
	var collected: Dictionary = {}
	var references: Array[RoomSecretType] = []
	references.append(catalog.get_type(RoomSecretType.Kind.COMMON_ROOM))
	references.append(catalog.get_type(RoomSecretType.Kind.ERROR_ROOM))
	for room_type: RoomSecretType in references:
		if room_type == null:
			continue
		var texture: Texture2D = room_type.get_static_texture(true)
		if texture == null:
			continue
		var icon: Image = texture.get_image()
		if icon == null or icon.is_empty() \
				or icon.get_size() != Vector2i(REFERENCE_SPAN, REFERENCE_SPAN):
			continue
		var pairs: Array[Vector4i] = _make_pairs(icon)
		if pairs.size() >= MIN_GLYPH_PAIRS:
			collected[int(room_type.kind)] = pairs
	
	# Do not cache missing resources so a later valid catalog can be read.
	if not collected.is_empty():
		_reference_pairs = collected
	return collected


## Finds an adjacent colored pixel for each dark question-mark reference pixel.
## [param icon] is the static, uncomposited 15x15 icon texture.
## Each Vector4i stores dark x/y followed by colored neighbor x/y.
static func _make_pairs(icon: Image) -> Array[Vector4i]:
	var pairs: Array[Vector4i] = []
	var directions: Array[Vector2i] = [
		Vector2i(-1, 0), Vector2i(1, 0),
		Vector2i(0, -1), Vector2i(0, 1),
	]
	
	# Compare the dark question-mark pixels with their local opaque neighbors.
	for y in range(1, REFERENCE_SPAN - 1):
		for x in range(1, REFERENCE_SPAN - 1):
			var glyph_color: Color = icon.get_pixel(x, y)
			if glyph_color.a < 0.75 or _max_channel(glyph_color) > 0.08:
				continue
			for direction: Vector2i in directions:
				var neighbor: Vector2i = Vector2i(x, y) + direction
				var fill_color: Color = icon.get_pixelv(neighbor)
				if fill_color.a >= 0.75 and _max_channel(fill_color) > 0.08:
					pairs.append(Vector4i(x, y, neighbor.x, neighbor.y))
					break
	return pairs

#endregion


#region Source Pixel Comparison

## Measures local darkness at question-mark coordinates relative to nearby icon fill.
## [param source] contains the source-resolution screenshot.
## [param bounds] is the canonical rectangle of this map cell.
## [param pairs] contains dark-pixel and nearby-fill coordinates in the reference.
## [param shift_x] is a horizontal fraction-of-cell translation.
## [param shift_y] is a vertical fraction-of-cell translation.
static func _measure_pairs(
	source: Image, bounds: Rect2, pairs: Array,
	shift_x: float, shift_y: float
) -> float:
	# Accumulate both contrast strength and agreement with the expected dark direction.
	var contrast_sum: float = 0.0
	var direction_sum: float = 0.0
	for pair: Vector4i in pairs:
		var dark: Color = _sample_source(source, bounds, pair.x, pair.y, shift_x, shift_y)
		var fill: Color = _sample_source(source, bounds, pair.z, pair.w, shift_x, shift_y)
		var fill_value: float = _max_channel(fill)
		var relative: float = (fill_value - _max_channel(dark)) / (fill_value + 0.04)
		contrast_sum += clampf((relative - 0.10) / 0.40, 0.0, 1.0)
		direction_sum += clampf((relative + 0.05) / 0.12, 0.0, 1.0)
	
	# Require both adequate contrast and consistent dark-on-light orientation.
	var total: float = float(maxi(1, pairs.size()))
	return (contrast_sum / total) * (direction_sum / total)


## Samples a native icon coordinate from the source image at the requested shift.
## [param source] is the original screenshot.
## [param bounds] is the observed cell rectangle in source pixels.
## [param x] is the reference pixel's horizontal index.
## [param y] is the reference pixel's vertical index.
## [param shift_x] is a fractional horizontal registration offset.
## [param shift_y] is a fractional vertical registration offset.
static func _sample_source(
	source: Image, bounds: Rect2, x: int, y: int,
	shift_x: float, shift_y: float
) -> Color:
	var u: float = (float(x) + 0.5) / float(REFERENCE_SPAN) + shift_x
	var v: float = (float(y) + 0.5) / float(REFERENCE_SPAN) + shift_y
	var px: int = clampi(roundi(bounds.position.x + bounds.size.x * u), 0, source.get_width() - 1)
	var py: int = clampi(roundi(bounds.position.y + bounds.size.y * v), 0, source.get_height() - 1)
	return source.get_pixel(px, py)


## Returns the brightest normalized RGB channel for shape-contrast measurements.
## [param color] is one sampled screenshot or reference pixel.
static func _max_channel(color: Color) -> float:
	return maxf(color.r, maxf(color.g, color.b))

#endregion
