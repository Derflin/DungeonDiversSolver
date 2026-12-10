class_name ScreenshotSecretIconCandidateAnalyzer
extends RefCounted


# Compare opaque static icon pixels at an independently observed glyph position.
const REFERENCE_SPAN: int = 15
const MIN_ICON_SAMPLES: int = 8
const COLOR_ERROR_SCALE: float = 0.35


#region Icon Candidate Comparison

## Measures the color agreement of a static secret-room icon at a given registration.
## [param source] is the original-resolution screenshot image.
## [param bounds] identifies the room cell in source-image pixels.
## [param room_type] supplies its existing static icon resource.
## [param shift_x] moves icon sampling horizontally in fractions of a cell.
## [param shift_y] moves icon sampling vertically in fractions of a cell.
## Returns a heuristic score, or -1.0 when the icon cannot be evaluated.
static func score_at_alignment(
	source: Image, bounds: Rect2, room_type: RoomSecretType,
	 shift_x: float, shift_y: float
) -> float:
	# Require a compatible static icon and a source rectangle large enough to sample.
	if source == null or source.is_empty() or room_type == null:
		return -1.0
	if bounds.size.x < float(REFERENCE_SPAN) or bounds.size.y < float(REFERENCE_SPAN):
		return -1.0
	var texture: Texture2D = room_type.get_static_texture(true)
	if texture == null:
		return -1.0
	var icon: Image = texture.get_image()
	if icon == null or icon.is_empty() \
			or icon.get_size() != Vector2i(REFERENCE_SPAN, REFERENCE_SPAN):
		return -1.0
	
	# Compare visible reference-icon pixels without shifting the room background.
	var total_error: float = 0.0
	var count: int = 0
	for y in range(2, REFERENCE_SPAN - 2):
		for x in range(2, REFERENCE_SPAN - 2):
			var expected: Color = icon.get_pixel(x, y)
			if expected.a < 0.75:
				continue
			var observed: Color = _sample_source(source, bounds, x, y, shift_x, shift_y)
			var dr: float = observed.r - expected.r
			var dg: float = observed.g - expected.g
			var db: float = observed.b - expected.b
			total_error += sqrt(dr * dr + dg * dg + db * db) / sqrt(3.0)
			count += 1
	
	# Report unavailable geometry separately from a low but valid match.
	if count < MIN_ICON_SAMPLES:
		return -1.0
	return clampf(1.0 - total_error / float(count) / COLOR_ERROR_SCALE, 0.0, 1.0)

#endregion


#region Source Pixel Sampling

## Reads the screenshot at one icon pixel's shifted cell-relative position.
## [param source] contains the screenshot pixels.
## [param bounds] is the measured room rectangle in source pixels.
## [param x] is the unshifted icon pixel's horizontal index.
## [param y] is the unshifted icon pixel's vertical index.
## [param shift_x] is the fractional horizontal icon offset.
## [param shift_y] is the fractional vertical icon offset.
static func _sample_source(
	source: Image, bounds: Rect2, x: int, y: int,
	shift_x: float, shift_y: float
) -> Color:
	# Keep source sampling bounded for icons close to the map's visible edges.
	var u: float = (float(x) + 0.5) / float(REFERENCE_SPAN) + shift_x
	var v: float = (float(y) + 0.5) / float(REFERENCE_SPAN) + shift_y
	var px: int = clampi(roundi(bounds.position.x + bounds.size.x * u), 0, source.get_width() - 1)
	var py: int = clampi(roundi(bounds.position.y + bounds.size.y * v), 0, source.get_height() - 1)
	return source.get_pixel(px, py)

#endregion
