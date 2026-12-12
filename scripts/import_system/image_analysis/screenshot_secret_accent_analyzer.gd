class_name ScreenshotSecretAccentAnalyzer
extends RefCounted


# Small bright-icon accents provide additional color evidence for similar red secret types.
const REFERENCE_SPAN: int = 15
const ACCENT_SAMPLE_COUNT: int = 8
const COMPARISON_SCALE: float = 0.30

# Compare bright and dark foreground details shared by the red-room references.
const RED_PAIR_MIN_BRIGHT_POINTS: int = 6
const RED_PAIR_MIN_DARK_POINTS: int = 8
const RED_PAIR_MIN_REFERENCE_RED_DELTA: float = 0.25
const RED_PAIR_DARK_RED_LIMIT: float = 0.07
const RED_PAIR_ALIGNMENT_OFFSETS = [-0.025, 0.0, 0.025]

# Cache selected bright reference pixels for repeatable comparison across cells.
static var _accent_points: Dictionary = {}


#region Accent Reference Selection

## Returns the brightest opaque icon pixels of a room's static catalog artwork.
## [param room_type] supplies its icon texture and stable secret kind.
## The returned points are native 15x15 icon coordinates.
static func get_accent_points(room_type: RoomSecretType) -> Array[Vector2i]:
	# Return cached reference coordinates without re-reading the icon texture.
	if _accent_points.has(room_type.kind):
		return _accent_points[room_type.kind]
	var points: Array[Vector2i] = []
	var texture: Texture2D = room_type.get_static_texture(true)
	if texture == null:
		return points
	var icon: Image = texture.get_image()
	if icon == null or icon.is_empty() \
			or icon.get_size() != Vector2i(REFERENCE_SPAN, REFERENCE_SPAN):
		return points
	
	# Rank opaque icon pixels by their actual reference brightness.
	var ranked: Array[Dictionary] = []
	for y in range(2, REFERENCE_SPAN - 2):
		for x in range(2, REFERENCE_SPAN - 2):
			var color: Color = icon.get_pixel(x, y)
			if color.a < 0.75:
				continue
			ranked.append({
				"position": Vector2i(x, y),
				"brightness": _luminance(color),
			})
	
	# Retain a small, comparable sample of each icon's brightest detail.
	ranked.sort_custom(_brighter_first)
	for index in range(mini(ACCENT_SAMPLE_COUNT, ranked.size())):
		points.append(ranked[index]["position"])
	if not points.is_empty():
		_accent_points[room_type.kind] = points
	return points


## Compares two reference-pixel records by decreasing luminance.
## [param first] is the first pixel record.
## [param second] is the second pixel record.
static func _brighter_first(first: Dictionary, second: Dictionary) -> bool:
	return float(first["brightness"]) > float(second["brightness"])

#endregion


#region Accent Comparison

## Scores bright accent pixels after subtracting their respective base colors.
## [param source] is the full-resolution screenshot.
## [param bounds] is the canonical source rectangle of the cell.
## [param reference_image] is the room's full static 15x15 artwork.
## [param points] contains catalog-derived bright icon positions.
## [param shift_x] is a horizontal fraction-of-cell translation.
## [param shift_y] is a vertical fraction-of-cell translation.
static func score_alignment(
	source: Image, bounds: Rect2, reference_image: Image, points: Array[Vector2i],
	shift_x: float, shift_y: float
) -> float:
	# Measure accent differences relative to local and reference outer-background colors.
	if points.is_empty():
		return 0.0
	var source_base: Color = _sample_source(source, bounds, 1, 1, shift_x, shift_y)
	var reference_base: Color = reference_image.get_pixel(1, 1)
	var total_error: float = 0.0
	for point: Vector2i in points:
		var observed: Color = _sample_source(source, bounds, point.x, point.y, shift_x, shift_y)
		var expected: Color = reference_image.get_pixelv(point)
		var red: float = (observed.r - source_base.r) - (expected.r - reference_base.r)
		var green: float = (observed.g - source_base.g) - (expected.g - reference_base.g)
		var blue: float = (observed.b - source_base.b) - (expected.b - reference_base.b)
		total_error += sqrt(red * red + green * green + blue * blue) / sqrt(3.0)
	
	# Normalize the residual as a bounded similarity, not a calibrated probability.
	return clampf(
		1.0 - total_error / float(points.size()) / COMPARISON_SCALE,
		0.0, 1.0
	)


## Samples a native reference pixel from the full-size screenshot rectangle.
## [param source] is the original screenshot.
## [param bounds] is the measured room rectangle in source pixels.
## [param x] is the horizontal reference-pixel index.
## [param y] is the vertical reference-pixel index.
## [param shift_x] is an optional horizontal fraction-of-cell offset.
## [param shift_y] is an optional vertical fraction-of-cell offset.
static func _sample_source(
	source: Image, bounds: Rect2, x: int, y: int,
	shift_x: float, shift_y: float
) -> Color:
	var u: float = (float(x) + 0.5) / float(REFERENCE_SPAN) + shift_x
	var v: float = (float(y) + 0.5) / float(REFERENCE_SPAN) + shift_y
	var px: int = clampi(roundi(bounds.position.x + bounds.size.x * u), 0, source.get_width() - 1)
	var py: int = clampi(roundi(bounds.position.y + bounds.size.y * v), 0, source.get_height() - 1)
	return source.get_pixel(px, py)


## Computes normalized luminance of one catalog icon pixel.
## [param color] is a pixel with normalized RGB channels.
static func _luminance(color: Color) -> float:
	return color.r * 0.2126 + color.g * 0.7152 + color.b * 0.0722

#endregion


#region Red Room Foreground Comparison

## Measures how bright foreground details differ from dark details in two red-room references.
## [param source] is the original-resolution screenshot image.
## [param bounds] is the detected cell rectangle in source-image pixels.
## [param devil_type] supplies the Devil Room's static icon reference.
## [param red_type] supplies the Red Room's static icon reference.
## Returns independent foreground contrast evidence, or an empty dictionary when unavailable.
static func measure_red_pair_contrast(
	source: Image, bounds: Rect2,
	devil_type: RoomSecretType, red_type: RoomSecretType
) -> Dictionary:
	# Only compare complete cells with both original catalog icon textures available.
	if source == null or source.is_empty() or devil_type == null or red_type == null \
			or minf(bounds.size.x, bounds.size.y) < float(REFERENCE_SPAN):
		return {}
	var devil_texture: Texture2D = devil_type.get_static_texture(true)
	var red_texture: Texture2D = red_type.get_static_texture(true)
	if devil_texture == null or red_texture == null:
		return {}
	var devil_icon: Image = devil_texture.get_image()
	var red_icon: Image = red_texture.get_image()
	if devil_icon == null or red_icon == null or devil_icon.is_empty() or red_icon.is_empty() \
			or devil_icon.get_size() != Vector2i(REFERENCE_SPAN, REFERENCE_SPAN) \
			or red_icon.get_size() != Vector2i(REFERENCE_SPAN, REFERENCE_SPAN):
		return {}
	
	# Derive discriminating points from both icons rather than hardcoding positions.
	# Dark glyph pixels act as a local reference for foreground brightness.
	var bright_points: Array[Vector2i] = []
	var dark_points: Array[Vector2i] = []
	for y in range(2, REFERENCE_SPAN - 2):
		for x in range(2, REFERENCE_SPAN - 2):
			var position: Vector2i = Vector2i(x, y)
			var devil_pixel: Color = devil_icon.get_pixelv(position)
			var red_pixel: Color = red_icon.get_pixelv(position)
			if devil_pixel.a < 0.75 or red_pixel.a < 0.75:
				continue
			if devil_pixel.r - red_pixel.r >= RED_PAIR_MIN_REFERENCE_RED_DELTA:
				bright_points.append(position)
			elif devil_pixel.r <= RED_PAIR_DARK_RED_LIMIT \
					and red_pixel.r <= RED_PAIR_DARK_RED_LIMIT:
				dark_points.append(position)
	if bright_points.size() < RED_PAIR_MIN_BRIGHT_POINTS \
			or dark_points.size() < RED_PAIR_MIN_DARK_POINTS:
		return {}
	
	# Measure how each reference separates bright and dark icon details.
	var devil_bright: float = 0.0
	var red_bright: float = 0.0
	var devil_dark: float = 0.0
	var red_dark: float = 0.0
	for point: Vector2i in bright_points:
		devil_bright += devil_icon.get_pixelv(point).r
		red_bright += red_icon.get_pixelv(point).r
	for point: Vector2i in dark_points:
		devil_dark += devil_icon.get_pixelv(point).r
		red_dark += red_icon.get_pixelv(point).r
	var devil_reference_contrast: float = devil_bright / float(bright_points.size()) \
			- devil_dark / float(dark_points.size())
	var red_reference_contrast: float = red_bright / float(bright_points.size()) \
			- red_dark / float(dark_points.size())
	var reference_midpoint: float = (devil_reference_contrast + red_reference_contrast) * 0.5
	
	# Allow small alignment differences without changing the existing candidate ranking.
	var best_observed_contrast: float = -1.0
	for offset_y in RED_PAIR_ALIGNMENT_OFFSETS:
		for offset_x in RED_PAIR_ALIGNMENT_OFFSETS:
			var observed_bright: float = 0.0
			var observed_dark: float = 0.0
			for point: Vector2i in bright_points:
				observed_bright += _sample_source(
					source, bounds, point.x, point.y, float(offset_x), float(offset_y)
				).r
			for point: Vector2i in dark_points:
				observed_dark += _sample_source(
					source, bounds, point.x, point.y, float(offset_x), float(offset_y)
				).r
			var contrast: float = observed_bright / float(bright_points.size()) \
					- observed_dark / float(dark_points.size())
			best_observed_contrast = maxf(best_observed_contrast, contrast)
	
	# Keep numerical evidence separate from acceptance thresholds and room identity.
	return {
		"observed_contrast": best_observed_contrast,
		"reference_midpoint": reference_midpoint,
		"contrast_margin": best_observed_contrast - reference_midpoint,
		"bright_point_count": bright_points.size(),
		"dark_point_count": dark_points.size(),
	}

#endregion
