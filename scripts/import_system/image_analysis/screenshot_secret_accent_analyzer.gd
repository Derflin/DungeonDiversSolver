class_name ScreenshotSecretAccentAnalyzer
extends RefCounted


# Small bright-icon accents provide additional color evidence for similar red secret types.
const REFERENCE_SPAN: int = 15
const ACCENT_SAMPLE_COUNT: int = 8
const COMPARISON_SCALE: float = 0.30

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
