class_name ScreenshotSecretSignatureAnalyzer
extends RefCounted


# The common secret-room artwork provides a geometric mask, not a color palette.
# The outer area belongs to its background; the inner disk belongs to its icon.
const REFERENCE_SIZE: int = 15
const MIN_CELL_SPAN_PX: float = 15.0
const ALIGNMENT_OFFSETS = [-0.025, 0.0, 0.025]

# Reference masks are derived once from opaque, uniform regions of the sprite.
# No reference RGB value is used to classify screenshot pixels.
static var _shape_masks: Dictionary = {}


#region Signature Analysis

## Measures the two-region secret-room signature in a confirmed occupied cell.
## [param source] is the original-resolution screenshot image.
## [param cell] is the canonical occupied cell with source-pixel geometry.
## [param restriction] is the 4A confirmed-structure exclusion bitmask.
## Returns diagnostic evidence only; it never declares a final room type.
static func analyze_cell(
	source: Image, cell: ScreenshotCellObservation, restriction: int
) -> Dictionary:
	# A confirmed structural property prevents any secret-image comparison.
	if restriction != ScreenshotRoomTypeGrid.SecretRestriction.NONE:
		return _unavailable_result("EXCLUDED", "A confirmed connection or barricade excludes secrets.")
	
	# Require enough uncontaminated source pixels for a reliable initial pass.
	if source == null or source.is_empty() or cell == null \
			or cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
		return _unavailable_result("UNAVAILABLE", "The source room or screenshot is missing.")
	if not cell.is_fully_visible() or not cell.has_visible_pixels():
		return _unavailable_result("UNAVAILABLE", "The room is partly outside the screenshot.")
	if minf(cell.source_rect_px.size.x, cell.source_rect_px.size.y) < MIN_CELL_SPAN_PX:
		return _unavailable_result("UNAVAILABLE", "The source cell is too small for this signature pass.")
	
	# Measure the same geometric masks at a few subcell alignments.
	var masks: Dictionary = _get_shape_masks()
	if masks.is_empty():
		return _unavailable_result("UNAVAILABLE", "The static shape reference could not be read.")
	var best: Dictionary = {}
	for offset_y in ALIGNMENT_OFFSETS:
		for offset_x in ALIGNMENT_OFFSETS:
			var candidate: Dictionary = _measure_alignment(
				source, cell.source_rect_px, masks, float(offset_x), float(offset_y)
			)
			if best.is_empty() or float(candidate["score"]) > float(best["score"]):
				best = candidate
	
	# A strong geometric/color-region separation is evidence of a shared pattern.
	# Weak or conflicted evidence remains unclassified for later recognition stages.
	var score: float = float(best["score"])
	var contrast: float = float(best["contrast"])
	var state: String = "AMBIGUOUS"
	if score >= 0.72 and contrast >= 0.05:
		state = "LIKELY"
	elif score < 0.25 and contrast < 0.05:
		state = "NOT_OBSERVED"
	return {
		"secret_signature_state": state,
		"secret_signature_score": score,
		"secret_signature_contrast": contrast,
		"secret_signature_noise_ratio": float(best["noise_ratio"]),
		"secret_signature_shift_x": float(best["shift_x"]),
		"secret_signature_shift_y": float(best["shift_y"]),
		"secret_signature_reason": "Relative outer/inner color separation with reference-shape masks.",
	}


## Returns a meaningful outcome when the visual comparison is not permitted.
## [param state] distinguishes excluded rooms from unavailable observations.
## [param reason] describes which input or structural rule stopped sampling.
static func _unavailable_result(state: String, reason: String) -> Dictionary:
	return {
		"secret_signature_state": state,
		"secret_signature_score": 0.0,
		"secret_signature_reason": reason,
	}

#endregion


#region Reference Geometry

## Builds inner and outer sample masks from a static reference's pixel regions.
## Only pixels surrounded by the same region are sampled to reduce edge bleeding.
static func _get_shape_masks() -> Dictionary:
	# Return previously extracted geometry for subsequent room comparisons.
	if not _shape_masks.is_empty():
		return _shape_masks
	
	# Select a known compatible shape rather than depending on catalog entry order.
	var catalog: RoomSecretCatalog = GameData.room_secret_types
	if catalog == null:
		return {}
	var common_room: RoomSecretType = catalog.get_type(RoomSecretType.Kind.COMMON_ROOM)
	if common_room == null:
		return {}
	var texture: Texture2D = common_room.get_static_texture()
	if texture == null:
		return {}

	# Reject incompatible geometry instead of constructing misleading sample masks.
	var reference_image: Image = texture.get_image()
	if reference_image == null or reference_image.is_empty() \
			or reference_image.get_size() != Vector2i(REFERENCE_SIZE, REFERENCE_SIZE):
		return {}
	
	# The two representative points are inside the outer square and inner disk.
	var outer_color: Color = reference_image.get_pixel(1, 1)
	var inner_color: Color = reference_image.get_pixel(7, 2)
	var outer_points: Array[Vector2i] = []
	var inner_points: Array[Vector2i] = []
	for y in range(1, REFERENCE_SIZE - 1):
		for x in range(1, REFERENCE_SIZE - 1):
			var color: Color = reference_image.get_pixel(x, y)
			if color != outer_color and color != inner_color:
				continue
			
			# Ignore outer corner samples that may overlap room borders or shadows.
			if color == outer_color and (x == 1 or x == REFERENCE_SIZE - 2) \
					and (y == 1 or y == REFERENCE_SIZE - 2):
				continue
			if not _is_region_interior(reference_image, Vector2i(x, y), color):
				continue
			if color == outer_color:
				outer_points.append(Vector2i(x, y))
			else:
				inner_points.append(Vector2i(x, y))
	
	# Fail closed when sprite shapes change and the masks are no longer useful.
	if outer_points.size() < 12 or inner_points.size() < 12:
		return {}
	_shape_masks = {"outer": outer_points, "inner": inner_points}
	return _shape_masks


## Checks that a sample belongs to a solid interior, not a sprite boundary.
## [param reference_image] is the 15x15 static composite reference image.
## [param point] is the candidate reference pixel coordinate.
## [param color] is the region's reference color.
static func _is_region_interior(reference_image: Image, point: Vector2i, color: Color) -> bool:
	for direction in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if reference_image.get_pixelv(point + direction) != color:
			return false
	return true

#endregion


#region Relative Color Measurement

## Evaluates region separation and internal consistency at one cell alignment.
## [param source] is the screenshot at its original resolution.
## [param bounds] is the full logical cell rectangle in source pixels.
## [param masks] supplies stable outer and inner reference coordinates.
## [param shift_x] is a horizontal offset relative to cell width.
## [param shift_y] is a vertical offset relative to cell height.
static func _measure_alignment(
	source: Image, bounds: Rect2, masks: Dictionary,
	shift_x: float, shift_y: float
) -> Dictionary:
	# Gather colors only at the reference region interiors.
	var outer: Array[Color] = _sample_region(source, bounds, masks["outer"], shift_x, shift_y)
	var inner: Array[Color] = _sample_region(source, bounds, masks["inner"], shift_x, shift_y)
	var outer_median: Color = _median_color(outer)
	var inner_median: Color = _median_color(inner)
	
	# Favor a distinct disk whose colors are consistent within each region.
	# All distances are relative, so run-dependent floor colors are not fixed inputs.
	var contrast: float = _rgb_distance(outer_median, inner_median)
	var noise: float = _mean_distance(outer, outer_median) + _mean_distance(inner, inner_median)
	var noise_ratio: float = noise / maxf(contrast, 0.015)
	var contrast_score: float = clampf((contrast - 0.02) / 0.055, 0.0, 1.0)
	var coherence_score: float = clampf(1.0 - noise_ratio / 0.6, 0.0, 1.0)
	return {
		"score": contrast_score * coherence_score,
		"contrast": contrast,
		"noise_ratio": noise_ratio,
		"shift_x": shift_x,
		"shift_y": shift_y,
	}


## Samples reference-normalized positions without resizing the original image.
## [param source] is the original screenshot.
## [param bounds] is the logical room cell in screenshot pixels.
## [param positions] contains reference-pixel coordinates inside one color region.
## [param shift_x] adjusts the horizontal pixel-grid offset.
## [param shift_y] adjusts the vertical pixel-grid offset.
static func _sample_region(
	source: Image, bounds: Rect2, positions: Array,
	shift_x: float, shift_y: float
) -> Array[Color]:
	var colors: Array[Color] = []
	for point: Vector2i in positions:
		var unit_x: float = (float(point.x) + 0.5) / float(REFERENCE_SIZE) + shift_x
		var unit_y: float = (float(point.y) + 0.5) / float(REFERENCE_SIZE) + shift_y
		var pixel_x: int = clampi(roundi(bounds.position.x + bounds.size.x * unit_x), 0, source.get_width() - 1)
		var pixel_y: int = clampi(roundi(bounds.position.y + bounds.size.y * unit_y), 0, source.get_height() - 1)
		colors.append(source.get_pixel(pixel_x, pixel_y))
	return colors


## Finds an RGB median so isolated noisy or compressed pixels have less weight.
## [param colors] is one set of samples from the same reference region.
static func _median_color(colors: Array[Color]) -> Color:
	var red: PackedFloat32Array = PackedFloat32Array()
	var green: PackedFloat32Array = PackedFloat32Array()
	var blue: PackedFloat32Array = PackedFloat32Array()
	for color in colors:
		red.append(color.r)
		green.append(color.g)
		blue.append(color.b)
	red.sort()
	green.sort()
	blue.sort()
	var middle: int = floori(float(red.size()) / 2.0)
	return Color(red[middle], green[middle], blue[middle])


## Returns the average color deviation within one geometric sample region.
## [param colors] supplies the pixels assigned to that region.
## [param reference_color] is the region's median RGB color.
static func _mean_distance(colors: Array[Color], reference_color: Color) -> float:
	var distance: float = 0.0
	for color in colors:
		distance += _rgb_distance(color, reference_color)
	return distance / float(maxi(1, colors.size()))


## Computes normalized Euclidean RGB separation without assuming a floor hue.
## [param first] is the first source-image color.
## [param second] is the second source-image color.
static func _rgb_distance(first: Color, second: Color) -> float:
	var dr: float = first.r - second.r
	var dg: float = first.g - second.g
	var db: float = first.b - second.b
	return sqrt(dr * dr + dg * dg + db * db) / sqrt(3.0)

#endregion
