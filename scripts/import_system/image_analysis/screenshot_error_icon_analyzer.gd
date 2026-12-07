class_name ScreenshotErrorIconAnalyzer
extends RefCounted


# Error icon frames are independent of Error background frames and orientation.
# Template matching supplies evidence; it never chooses a room type directly.
const MIN_CELL_SPAN_PX: float = 15.0
const CELL_FRAME_SPAN: int = 15
const ANIMATED_FRAME_SPAN: int = 19
const FRAME_BORDER_PX: int = 2
const ALIGNMENT_OFFSETS: Array[float] = [-0.025, 0.0, 0.025]
const OBSERVED_WHITE_MIN: float = 0.80
const OBSERVED_WHITE_CHROMA_MAX: float = 0.18
const OBSERVED_DARK_MAX: float = 0.20
const LIKELY_MIN_SCORE: float = 0.80
const LIKELY_MIN_WHITE_SCORE: float = 0.70
const LIKELY_MIN_DARK_SCORE: float = 0.70
const POSSIBLE_MIN_SCORE: float = 0.50
const POSSIBLE_MIN_WHITE_SCORE: float = 0.40

# Cache catalog-derived icon masks, not measurements from any particular screenshot.
static var _icon_variants: Array[Dictionary] = []


#region Error Icon Evidence

## Compares an eligible room's foreground against independently animated Error icons.
## [param source] is the original-resolution screenshot.
## [param cell] is the attempt-owned occupied cell and its original source rectangle.
## [param restriction] contains confirmed structural exclusions for secret rooms.
## [param evidence] includes Error-background evidence already measured for this cell.
## Returns diagnostic icon evidence and never changes the map or accepted room type.
static func analyze_cell(
	source: Image, cell: ScreenshotCellObservation, restriction: int,
	evidence: Dictionary
) -> Dictionary:
	# Preserve structural exclusions and skip unavailable/cropped source imagery.
	if restriction != ScreenshotRoomTypeGrid.SecretRestriction.NONE:
		return _unavailable_result("EXCLUDED", "Confirmed structural properties exclude secret rooms.")
	if source == null or source.is_empty() or cell == null \
			or cell.occupancy != ScreenshotCellObservation.Occupancy.ROOM:
		return _unavailable_result("UNAVAILABLE", "The source screenshot or occupied cell is unavailable.")
	if not cell.is_fully_visible() or not cell.has_visible_pixels() \
			or minf(cell.source_rect_px.size.x, cell.source_rect_px.size.y) < MIN_CELL_SPAN_PX:
		return _unavailable_result("UNAVAILABLE", "The room is cropped or too small for icon sampling.")
	
	# The cheap independent background prefilter avoids unnecessary icon searches.
	var background_state: String = str(evidence.get("error_background_state", "UNAVAILABLE"))
	if background_state != "POSSIBLE_COLOR" and background_state != "LIKELY_COLOR":
		return _unavailable_result("NOT_EVALUATED", "No plausible Error background palette was observed.")
	var variants: Array[Dictionary] = _get_icon_variants()
	if variants.is_empty():
		return _unavailable_result("UNAVAILABLE", "Animated Error Room icon references are unavailable.")
	
	# Evaluate each icon independently, never pairing its frame with a background frame.
	var best: Dictionary = {
		"score": 0.0, "white_score": 0.0, "dark_score": 0.0,
		"frame": -1, "orientation": "NONE", "shift_x": 0.0, "shift_y": 0.0,
	}
	for shift_y: float in ALIGNMENT_OFFSETS:
		for shift_x: float in ALIGNMENT_OFFSETS:
			var observed: PackedByteArray = _sample_icon_pixels(
				source, cell.source_rect_px, shift_x, shift_y
			)
			for variant: Dictionary in variants:
				var comparison: Dictionary = _compare_icon_masks(observed, variant["mask"])
				if float(comparison["score"]) > float(best["score"]):
					best = {
						"score": float(comparison["score"]),
						"white_score": float(comparison["white_score"]),
						"dark_score": float(comparison["dark_score"]),
						"frame": int(variant["frame"]),
						"orientation": str(variant["orientation"]),
						"shift_x": shift_x,
						"shift_y": shift_y,
					}
	
	# Require both bright and dark sprite evidence for a strong match.
	var score: float = float(best["score"])
	var white_score: float = float(best["white_score"])
	var dark_score: float = float(best["dark_score"])
	var state: String = "NOT_OBSERVED"
	if score >= LIKELY_MIN_SCORE and white_score >= LIKELY_MIN_WHITE_SCORE \
			and dark_score >= LIKELY_MIN_DARK_SCORE:
		state = "LIKELY"
	elif score >= POSSIBLE_MIN_SCORE and white_score >= POSSIBLE_MIN_WHITE_SCORE:
		state = "POSSIBLE"
	return {
		"error_icon_state": state,
		"error_icon_score": score,
		"error_icon_white_score": white_score,
		"error_icon_dark_score": dark_score,
		"error_icon_frame": int(best["frame"]),
		"error_icon_orientation": str(best["orientation"]),
		"error_icon_shift_x": float(best["shift_x"]),
		"error_icon_shift_y": float(best["shift_y"]),
		"error_icon_reason": "Animated Error icon foreground match; icon and background frames are independent.",
	}


## Returns a labeled non-scoring observation for excluded or unavailable analysis.
## [param state] identifies why icon comparison was not performed.
## [param reason] explains the missing evidence to the inspector.
static func _unavailable_result(state: String, reason: String) -> Dictionary:
	return {"error_icon_state": state, "error_icon_reason": reason}

#endregion


#region Catalog Reference Icon Masks

## Loads every available Error animated-icon frame and its independent D4 orientations.
## Returns an empty array when the catalog contains no usable 19x19 animation frames.
static func _get_icon_variants() -> Array[Dictionary]:
	if not _icon_variants.is_empty():
		return _icon_variants
	
	# Read the existing catalog resource instead of duplicating PNG or TRES paths.
	var catalog: RoomSecretCatalog = GameData.room_secret_types
	if catalog == null:
		return _icon_variants
	var error_room: RoomSecretType = catalog.get_type(RoomSecretType.Kind.ERROR_ROOM)
	if error_room == null or error_room.animated_icon == null:
		return _icon_variants
	var frames: SpriteFrames = error_room.animated_icon
	if not frames.has_animation("default"):
		return _icon_variants
	
	# Rotation/reflection is permitted as an optional reference comparison, not a game claim.
	var variants: Array[Dictionary] = []
	for frame_index in range(frames.get_frame_count("default")):
		var texture: Texture2D = frames.get_frame_texture("default", frame_index)
		if texture == null:
			continue
		var icon_image: Image = texture.get_image()
		if icon_image == null or icon_image.is_empty() \
				or icon_image.get_size() != Vector2i(ANIMATED_FRAME_SPAN, ANIMATED_FRAME_SPAN):
			continue
		variants.append_array(_make_d4_variants(icon_image, frame_index))
	if not variants.is_empty():
		_icon_variants = variants
	return variants


## Converts one reference frame into dark/white masks under eight orientations.
## [param image] contains the source frame's opaque dark and white icon pixels.
## [param frame_index] identifies this frame in the Error icon animation resource.
static func _make_d4_variants(image: Image, frame_index: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for reflected in [false, true]:
		for turns in range(4):
			var mask: PackedByteArray = PackedByteArray()
			mask.resize(ANIMATED_FRAME_SPAN * ANIMATED_FRAME_SPAN)
			for y in range(ANIMATED_FRAME_SPAN):
				for x in range(ANIMATED_FRAME_SPAN):
					var color: Color = image.get_pixel(x, y)
					if color.a < 0.90:
						continue
					var value: int = 0
					if _max_channel(color) <= 0.15:
						value = 1
					elif _min_channel(color) >= 0.80:
						value = 2
					if value == 0:
						continue
					var position: Vector2i = _orient_point(Vector2i(x, y), reflected, turns)
					mask[position.y * ANIMATED_FRAME_SPAN + position.x] = value
			result.append({
				"mask": mask,
				"frame": frame_index,
				"orientation": "MIRROR_R%d" % (turns * 90) if reflected else "R%d" % (turns * 90),
			})
	return result


## Applies an independent reflection and clockwise quarter-turn rotation.
## [param position] is the original 19x19 source-frame coordinate.
## [param reflected] toggles a horizontal reflection before rotation.
## [param turns] is the number of clockwise quarter-turns from zero to three.
static func _orient_point(position: Vector2i, reflected: bool, turns: int) -> Vector2i:
	var transformed: Vector2i = position
	if reflected:
		transformed.x = ANIMATED_FRAME_SPAN - 1 - transformed.x
	for turn in range(turns):
		transformed = Vector2i(ANIMATED_FRAME_SPAN - 1 - transformed.y, transformed.x)
	return transformed

#endregion


#region Original-Image Foreground Comparison

## Samples a 19x19 extended icon footprint and classifies dark/white screenshot pixels.
## [param source] is the unmodified source screenshot image.
## [param bounds] is the room's canonical 15x15-scale source rectangle.
## [param shift_x] offsets the icon independently in cell-width units.
## [param shift_y] offsets the icon independently in cell-height units.
static func _sample_icon_pixels(
	source: Image, bounds: Rect2, shift_x: float, shift_y: float
) -> PackedByteArray:
	var samples: PackedByteArray = PackedByteArray()
	samples.resize(ANIMATED_FRAME_SPAN * ANIMATED_FRAME_SPAN)
	for y in range(ANIMATED_FRAME_SPAN):
		for x in range(ANIMATED_FRAME_SPAN):
			var u: float = (float(x) - float(FRAME_BORDER_PX) + 0.5) / float(CELL_FRAME_SPAN) + shift_x
			var v: float = (float(y) - float(FRAME_BORDER_PX) + 0.5) / float(CELL_FRAME_SPAN) + shift_y
			var color: Color = _sample_source(source, bounds, u, v)
			var index: int = y * ANIMATED_FRAME_SPAN + x
			if _max_channel(color) <= OBSERVED_DARK_MAX:
				samples[index] = 1
			elif _min_channel(color) >= OBSERVED_WHITE_MIN \
					and _max_channel(color) - _min_channel(color) <= OBSERVED_WHITE_CHROMA_MAX:
				samples[index] = 2
	return samples


## Measures both bright-pixel shape overlap and dark-pixel correspondence.
## [param observed] contains the full footprint's detected bright and dark pixels.
## [param expected] contains opaque foreground pixels of a transformed icon frame.
## White uses F1 to penalize unrelated bright pixels; dark uses reference recall.
static func _compare_icon_masks(observed: PackedByteArray, expected: PackedByteArray) -> Dictionary:
	var observed_white: int = 0
	var reference_white: int = 0
	var matching_white: int = 0
	var reference_dark: int = 0
	var matching_dark: int = 0
	for index in range(mini(observed.size(), expected.size())):
		if observed[index] == 2:
			observed_white += 1
		if expected[index] == 2:
			reference_white += 1
			if observed[index] == 2:
				matching_white += 1
		elif expected[index] == 1:
			reference_dark += 1
			if observed[index] == 1:
				matching_dark += 1
	
	# Avoid a high score when a template has no distinctive bright or dark pixels.
	var white_score: float = 0.0
	var dark_score: float = 0.0
	if observed_white + reference_white > 0:
		white_score = 2.0 * float(matching_white) / float(observed_white + reference_white)
	if reference_dark > 0:
		dark_score = float(matching_dark) / float(reference_dark)
	return {
		"score": 0.70 * white_score + 0.30 * dark_score,
		"white_score": white_score,
		"dark_score": dark_score,
	}


## Reads a pixel from the original screenshot without snapping beyond its edges.
## [param source] is the complete source screenshot.
## [param bounds] contains the room's canonical source-image rectangle.
## [param u] is the normalized horizontal sample position, possibly outside the cell.
## [param v] is the normalized vertical sample position, possibly outside the cell.
static func _sample_source(source: Image, bounds: Rect2, u: float, v: float) -> Color:
	var px: int = roundi(bounds.position.x + bounds.size.x * u)
	var py: int = roundi(bounds.position.y + bounds.size.y * v)
	if px < 0 or py < 0 or px >= source.get_width() or py >= source.get_height():
		return Color(0.0, 0.0, 0.0, 1.0)
	return source.get_pixel(px, py)


## Returns the maximum RGB channel of an image pixel.
## [param color] is a source or reference pixel.
static func _max_channel(color: Color) -> float:
	return maxf(color.r, maxf(color.g, color.b))


## Returns the minimum RGB channel of an image pixel.
## [param color] is a source or reference pixel.
static func _min_channel(color: Color) -> float:
	return minf(color.r, minf(color.g, color.b))

#endregion
