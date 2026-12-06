class_name ScreenshotSpecialTypeCandidateAnalyzer
extends RefCounted


# Compare icon silhouettes independently of the room's floor and secret-pattern palette.
const SPECIAL_CATALOG = preload("res://data/room_special_types/room_special_catalog.tres")
const REFERENCE_SPAN: int = 15
const TOP_CANDIDATES: int = 3
const ALIGNMENT_OFFSETS: Array[float] = [-0.025, 0.0, 0.025]
const FOREGROUND_WEIGHT: float = 0.65
const MIN_ICON_PIXELS: int = 8
const MIN_CLEAR_PIXELS: int = 8

# Native reference masks are shared across cells in a single running application.
static var _reference_masks: Dictionary = {}


#region Special Candidate Ranking

## Ranks static special-room icons without assigning an accepted room identity.
## [param source] is the original-resolution screenshot image.
## [param cell] is an occupied cell with its source-pixel bounds.
## Returns diagnostic evidence describing the three strongest silhouettes.
static func rank_cell(source: Image, cell: ScreenshotCellObservation) -> Dictionary:
	# Preserve cropped, unknown and insufficient-resolution rooms as unavailable.
	if source == null or source.is_empty() or cell == null \
			or cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM \
			or not cell.is_fully_visible() or not cell.has_visible_pixels():
		return _skipped("UNAVAILABLE", "The source room is missing or partly cropped.")
	if minf(cell.source_rect_px.size.x, cell.source_rect_px.size.y) < float(REFERENCE_SPAN):
		return _skipped("UNAVAILABLE", "The source room is too small for icon matching.")
	
	# Compare all catalog entries, regardless of secret-pattern or connection evidence.
	var candidates: Array[Dictionary] = []
	for room_type: RoomSpecialType in SPECIAL_CATALOG.get_all():
		if room_type == null:
			continue
		var mask: Dictionary = _get_icon_mask(room_type)
		if mask.is_empty():
			continue
		var best_score: float = 0.0
		for offset_y: float in ALIGNMENT_OFFSETS:
			for offset_x: float in ALIGNMENT_OFFSETS:
				best_score = maxf(best_score, _score_alignment(
					source, cell.source_rect_px, mask, offset_x, offset_y
				))
		candidates.append({
			"kind": int(room_type.kind),
			"name": room_type.get_display_name(),
			"score": best_score,
		})
	
	# Record alternatives and separation without treating the leading score as a type.
	if candidates.is_empty():
		return _skipped("UNAVAILABLE", "No compatible special-room icon masks were available.")
	candidates.sort_custom(_higher_score_first)
	var best: float = float(candidates[0]["score"])
	var second: float = float(candidates[1]["score"]) if candidates.size() > 1 else 0.0
	return {
		"special_candidate_state": "RANKED",
		"special_candidate_score": best,
		"special_candidate_margin": best - second,
		"special_candidate_top": candidates.slice(0, mini(TOP_CANDIDATES, candidates.size())),
		"special_candidate_all": candidates.duplicate(true),
		"special_candidate_reason": "Opaque icon silhouette and clear-space ranking only; no room identity assigned.",
	}


## Returns a labeled non-ranking result for unavailable source or reference data.
## [param state] distinguishes the skipped-result category.
## [param reason] explains why icon comparison did not run.
static func _skipped(state: String, reason: String) -> Dictionary:
	return {"special_candidate_state": state, "special_candidate_reason": reason}


## Orders candidate dictionaries from strongest to weakest silhouette agreement.
## [param first] is the first ranked candidate.
## [param second] is the comparison candidate.
static func _higher_score_first(first: Dictionary, second: Dictionary) -> bool:
	return float(first["score"]) > float(second["score"])

#endregion


#region Reference Silhouettes

## Returns opaque icon pixels and safely empty neighboring pixels for one catalog type.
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
	
	# Ignore the perimeter and classify opaque artwork separately from clear space.
	var foreground: Array[Vector2i] = []
	var clear: Array[Vector2i] = []
	for y in range(2, REFERENCE_SPAN - 2):
		for x in range(2, REFERENCE_SPAN - 2):
			var alpha: float = image.get_pixel(x, y).a
			if alpha >= 0.75:
				foreground.append(Vector2i(x, y))
			elif alpha <= 0.05 and _is_clear_in_neighbors(image, x, y):
				clear.append(Vector2i(x, y))
	
	# Decline references with too little positive or negative evidence to rank safely.
	if foreground.size() < MIN_ICON_PIXELS or clear.size() < MIN_CLEAR_PIXELS:
		return {}
	var mask: Dictionary = {"foreground": foreground, "clear": clear}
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

## Scores local icon contrast and the expected unpainted region at one alignment.
## [param source] is the original screenshot image.
## [param bounds] is the measured full cell rectangle in source pixels.
## [param mask] contains the reference foreground and clear pixel positions.
## [param shift_x] is the horizontal alignment adjustment in cell units.
## [param shift_y] is the vertical alignment adjustment in cell units.
static func _score_alignment(
	source: Image, bounds: Rect2, mask: Dictionary,
	shift_x: float, shift_y: float
) -> float:
	# Estimate the local background from outer samples rather than fixed floor RGB.
	var base: Color = _sample_base_color(source, bounds, shift_x, shift_y)
	var foreground: Array = mask["foreground"]
	var clear: Array = mask["clear"]
	
	# An opaque icon pixel should visibly differ from its own room background.
	var foreground_score: float = 0.0
	for point: Vector2i in foreground:
		var observed: Color = _sample_source(source, bounds, point, shift_x, shift_y)
		var delta: float = _rgb_distance(observed, base)
		foreground_score += clampf((delta - 0.075) / 0.15, 0.0, 1.0)
	foreground_score /= float(maxi(1, foreground.size()))
	
	# The unpainted area should resemble its background, not unrelated artwork.
	var clear_score: float = 0.0
	for point: Vector2i in clear:
		var observed: Color = _sample_source(source, bounds, point, shift_x, shift_y)
		var delta: float = _rgb_distance(observed, base)
		clear_score += 1.0 - clampf((delta - 0.045) / 0.15, 0.0, 1.0)
	clear_score /= float(maxi(1, clear.size()))
	
	# Balance both regions so a uniformly flat or uniformly busy room scores poorly.
	return clampf(
		FOREGROUND_WEIGHT * foreground_score + (1.0 - FOREGROUND_WEIGHT) * clear_score,
		0.0, 1.0
	)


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
	var middle: int = int(reds.size() / 2)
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
