class_name ScreenshotHudNumberReader
extends RefCounted


# Source HUD glyphs use five by seven pixel-art cells with varying integer scales.
# These templates cover digits confirmed in the provided reference screenshots.
# Unseen glyph forms remain ambiguous rather than being guessed as another digit.
const DIGIT_PATTERNS: Dictionary = {
	0: [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
	1: ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", "#####"],
	2: [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
	3: [".###.", "#...#", "....#", "..##.", "....#", "#...#", ".###."],
	4: [".#..#", ".#..#", "#...#", "#####", "....#", "....#", "....#"],
	5: ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
}

# Favor refusal over a wrong digit; these are agreement heuristics, not probabilities.
const MAX_TILE_MISMATCHES: int = 3
const MIN_RUNNER_UP_MARGIN: int = 3
const MIN_GLYPH_INK_CELLS: int = 4
const MAX_DIGITS_PER_SIDE: int = 3


#region Counter Recognition

## Inspects independent X and Y pixel regions anchored at one previously located slash.
## [param image] is the original, unscaled screenshot.
## [param location] supplies source-pixel slash geometry and visible-side evidence.
## [param nominal_slash_height] is the attempt-local font height, or zero when unavailable.
## This never reads GameSettings or assigns RoomSecretType.Kind.
static func read(
	image: Image, location: ScreenshotHudCounterLocation, nominal_slash_height: int = 0
) -> ScreenshotHudNumericReading:
	if image == null or image.is_empty() or location == null:
		return null
	
	# Decode Y independently before considering X or an unrecognized room-type icon.
	var maximum: Dictionary = _read_side(image, location.slash_rect, false)
	
	# Recheck only an unresolved maximum beside an unusually truncated slash.
	# Requiring an exact, uniquely ranked single glyph prevents scale guesses.
	if str(maximum.get("status", "")) != "READABLE" and location.has_right_glyph \
			and nominal_slash_height >= location.slash_rect.size.y + 4 \
			and nominal_slash_height <= roundi(float(location.slash_rect.size.y) * 1.5) \
			and location.slash_rect.position.y + nominal_slash_height <= image.get_height():
		var adjusted_slash: Rect2i = Rect2i(
			location.slash_rect.position,
			Vector2i(location.slash_rect.size.x, nominal_slash_height)
		)
		var candidate: Dictionary = _read_side(image, adjusted_slash, false)
		var tiles: Array = candidate.get("tiles", [])
		if str(candidate.get("status", "")) == "READABLE" and tiles.size() == 1 \
				and int(tiles[0].get("best_errors", 35)) <= 1 \
				and int(tiles[0].get("runner_up_margin", 0)) >= 5:
			candidate["match_basis"] = "PEER_SLASH_HEIGHT_RESCUE"
			candidate["measured_slash_height"] = location.slash_rect.size.y
			candidate["nominal_slash_height"] = nominal_slash_height
			maximum = candidate
	
	var current: Dictionary = _read_side(image, location.slash_rect, true)
	var maximum_status: String = str(maximum.get("status", "UNREADABLE"))
	var current_status: String = str(current.get("status", "UNREADABLE"))
	var accepted_y: int = -1
	var accepted_x: int = -1
	var state: ScreenshotHudNumericReading.State = ScreenshotHudNumericReading.State.UNREADABLE
	
	# Geometrically inferred rows cannot supply absent right-hand glyph evidence.
	# Legible source pixels, rather than row spacing, are required for every Y.
	if not location.has_right_glyph:
		state = ScreenshotHudNumericReading.State.OCCLUDED
	elif maximum_status == "READABLE":
		state = ScreenshotHudNumericReading.State.MAXIMUM_READABLE
		accepted_y = int(maximum["value"])
	elif maximum_status == "CROPPED":
		state = ScreenshotHudNumericReading.State.CROPPED
	elif maximum_status == "AMBIGUOUS":
		state = ScreenshotHudNumericReading.State.AMBIGUOUS
	elif str(location.evidence.get("geometry_rule", "")) == "PARTIAL_SLASH_ROW_ALIGNMENT":
		state = ScreenshotHudNumericReading.State.OCCLUDED
	
	# X can remain unknown while Y is confidently readable; never substitute X for Y.
	if location.has_left_glyph and current_status == "READABLE":
		accepted_x = int(current["value"])
	var source: Rect2i = Rect2i(Vector2i.ZERO, image.get_size())
	var current_region: Rect2i = current.get("sample_rect", Rect2i())
	var maximum_region: Rect2i = maximum.get("sample_rect", Rect2i())
	var score: float = float(maximum.get("score", 0.0)) if accepted_y >= 0 else 0.0
	return ScreenshotHudNumericReading.create(
		location, state, accepted_x, accepted_y,
		current_region.intersection(source), maximum_region.intersection(source), score,
		{
			"numeric_rule": "SOURCE_PIXEL_5X7_TEMPLATES",
			"supported_digit_shapes": [0, 1, 2, 3, 4, 5],
			"current": current.duplicate(true),
			"maximum": maximum.duplicate(true),
			"geometry_rule": location.evidence.get("geometry_rule", ""),
			"kind_analyzed": false,
		}
	)


## Reads successive glyph slots on one side of the slash without crossing to the other.
## [param image] is the original screenshot.
## [param slash] fixes font scale and baseline from an existing location.
## [param left_side] selects X when true, the target Y when false.
## An additional blank slot is required to prove the number has ended.
static func _read_side(image: Image, slash: Rect2i, left_side: bool) -> Dictionary:
	var source: Rect2i = Rect2i(Vector2i.ZERO, image.get_size())
	if not slash.has_area() or not source.encloses(slash):
		return {"status": "CROPPED", "value": -1, "score": 0.0, "sample_rect": Rect2i()}
	
	# A five-by-seven glyph has the same width/height as the measured slash.
	# The advance includes one empty font cell between adjacent glyphs.
	var advance: int = maxi(1, roundi(float(slash.size.x) * 1.2))
	var digits: String = ""
	var last_error: int = 35
	var samples: Array[Dictionary] = []
	var union_rect: Rect2i = Rect2i()
	for index in range(MAX_DIGITS_PER_SIDE + 1):
		var slot_x: int = slash.position.x + advance * (index + 1) if not left_side \
			else slash.position.x - advance * (index + 1)
		var slot: Rect2i = Rect2i(slot_x, slash.position.y, slash.size.x, slash.size.y)
		if not source.encloses(slot):
			return _side_output("CROPPED", -1, 0.0, union_rect, samples)
		
		# Pixel snapshots are saved for diagnostics, even if a glyph is rejected.
		var sampled: Dictionary = _sample_tile(image, slot)
		var ink: int = int(sampled.get("ink_cells", 0))
		if ink < MIN_GLYPH_INK_CELLS:
			if digits.is_empty():
				return _side_output("UNREADABLE", -1, 0.0, slot, samples)
			# The blank terminator proves the count ended, but is not part of its border.
			return _side_output("READABLE", digits.to_int(), 1.0 - float(last_error) / 35.0, union_rect, samples)
		if union_rect.has_area():
			union_rect = union_rect.merge(slot)
		else:
			union_rect = slot
		
		# Do not truncate a three-digit number or promote unsupported glyph shapes.
		if index == MAX_DIGITS_PER_SIDE:
			return _side_output("AMBIGUOUS", -1, 0.0, union_rect, samples)
		var matched: Dictionary = _match_tile(sampled)
		sampled["best_digit"] = matched.get("digit", -1)
		sampled["best_errors"] = matched.get("errors", 35)
		sampled["runner_up_margin"] = matched.get("margin", 0)
		samples.append(sampled)
		if not bool(matched.get("accepted", false)):
			return _side_output("AMBIGUOUS", -1, 0.0, union_rect, samples)
		
		# A left-side number is encountered in reverse reading order.
		var recognized: String = str(matched["digit"])
		digits = recognized + digits if left_side else digits + recognized
		last_error = maxi(last_error if last_error < 35 else 0, int(matched["errors"]))
	return _side_output("AMBIGUOUS", -1, 0.0, union_rect, samples)

#endregion


#region Glyph Evidence

## Samples a colored pixel-art glyph into five-by-seven majority-vote cells.
## [param image] supplies source pixels without preview scaling or OCR libraries.
## [param rect] is one entire glyph slot in source coordinates.
static func _sample_tile(image: Image, rect: Rect2i) -> Dictionary:
	var lines: Array[String] = []
	var ink_cells: int = 0
	for cell_y in range(7):
		var line: String = ""
		var begin_y: int = rect.position.y + int(floor(float(cell_y * rect.size.y) / 7.0))
		var end_y: int = rect.position.y + int(floor(float((cell_y + 1) * rect.size.y) / 7.0))
		for cell_x in range(5):
			var begin_x: int = rect.position.x + int(floor(float(cell_x * rect.size.x) / 5.0))
			var end_x: int = rect.position.x + int(floor(float((cell_x + 1) * rect.size.x) / 5.0))
			var lit: int = 0
			var total: int = 0
			for source_y in range(begin_y, end_y):
				for source_x in range(begin_x, end_x):
					total += 1
					if ScreenshotHudCounterLocator._is_text_ink(image.get_pixel(source_x, source_y)):
						lit += 1
			var filled: bool = total > 0 and float(lit) / float(total) > 0.42
			line += "#" if filled else "."
			if filled:
				ink_cells += 1
		lines.append(line)
	return {"patterns": lines, "ink_cells": ink_cells}


## Compares a glyph against verified 5x7 pixel shapes and checks second-best margin.
## [param sampled] contains exactly seven rows of five on/off cell observations.
static func _match_tile(sampled: Dictionary) -> Dictionary:
	var observed: Array = sampled.get("patterns", [])
	var best_digit: int = -1
	var best_errors: int = 36
	var next_errors: int = 36
	for digit in DIGIT_PATTERNS:
		var reference: Array = DIGIT_PATTERNS[digit]
		var errors: int = 0
		for y in range(7):
			for x in range(5):
				if str(observed[y])[x] != str(reference[y])[x]:
					errors += 1
		if errors < best_errors:
			next_errors = best_errors
			best_errors = errors
			best_digit = int(digit)
		elif errors < next_errors:
			next_errors = errors
	var margin: int = next_errors - best_errors
	return {
		"accepted": best_errors <= MAX_TILE_MISMATCHES and margin >= MIN_RUNNER_UP_MARGIN,
		"digit": best_digit,
		"errors": best_errors,
		"margin": margin,
	}


## Packages the side's numeric evidence with a distinct not-read state.
## [param status] is READABLE, AMBIGUOUS, CROPPED or UNREADABLE.
## [param value] is the whole count, or -1 when not supported.
## [param score] measures accepted-template agreement only.
## [param region] is the sampled source-pixel span.
## [param samples] is the recorded sequence of glyph slots.
static func _side_output(
	status: String, value: int, score: float,
	region: Rect2i, samples: Array[Dictionary]
) -> Dictionary:
	return {
		"status": status,
		"value": value,
		"score": score,
		"sample_rect": region,
		"tiles": samples.duplicate(true),
	}

#endregion
