class_name ScreenshotHudNumberReader
extends RefCounted


# Source HUD glyphs use five by seven pixel-art cells with varying integer scales.
# Base shapes 0–5 were verified from game captures; shapes 6–9 were transcribed
# from the app's matching pixel font and still require in-game HUD verification.
# Unrecognized or obscured shapes remain ambiguous instead of being guessed.
const DIGIT_PATTERNS: Dictionary = {
	0: [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
	1: ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", "#####"],
	2: [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
	3: [".###.", "#...#", "....#", "..##.", "....#", "#...#", ".###."],
	4: [".#..#", ".#..#", "#...#", "#####", "....#", "....#", "....#"],
	5: ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
	6: [".###.", "#....", "#....", "####.", "#...#", "#...#", ".###."],
	7: ["#####", "....#", "....#", "...#.", "..#..", "..#..", "..#.."],
	8: [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
	9: [".###.", "#...#", "#...#", ".####", "....#", "#...#", ".###."],
}

# Additional verified shapes belong to the same digit identity as the base form.
# A second shape of 3 must not count as another digit in runner-up comparisons.
const ADDITIONAL_DIGIT_PATTERNS: Dictionary = {
	3: [
		[".###.", "#...#", "....#", "..###", "....#", "#...#", ".####"],
	],
}

# Favor refusal over a wrong digit; these are agreement heuristics, not probabilities.
const MAX_TILE_MISMATCHES: int = 3
const MIN_RUNNER_UP_MARGIN: int = 3
const FULL_GLYPH_MAX_MISMATCHES: int = 2
const FULL_GLYPH_EXACT_MIN_MARGIN: int = 2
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
			"supported_digit_shapes": [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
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
	var recovered_lower_rows: bool = false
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
			var agreement: float = 1.0 - float(last_error) / 35.0
			if recovered_lower_rows:
				agreement = minf(agreement, 0.65)
			var completed: Dictionary = _side_output(
				"READABLE", digits.to_int(), agreement, union_rect, samples
			)
			if recovered_lower_rows:
				completed["match_basis"] = "BLUE_OVERLAY_LOWER_ROWS"
			return completed
		if union_rect.has_area():
			union_rect = union_rect.merge(slot)
		else:
			union_rect = slot
		
		# Do not truncate a three-digit number or promote unsupported glyph shapes.
		if index == MAX_DIGITS_PER_SIDE:
			return _side_output("AMBIGUOUS", -1, 0.0, union_rect, samples)
		var matched: Dictionary = _match_tile(sampled)
		
		# The slash locator may measure a glyph one source pixel too short.
		# Only retry ambiguous Y glyphs with a slightly taller sampling window.
		# Require the same leading digit identity and an exact complete-glyph match
		# so this cannot broadly recover decorative or obstructed HUD artwork.
		if not left_side and not bool(matched.get("accepted", false)) \
				and int(matched.get("digit", -1)) >= 0 \
				and int(matched.get("errors", 35)) <= MAX_TILE_MISMATCHES:
			var extended_slot: Rect2i = Rect2i(
				slot.position, slot.size + Vector2i(0, 1)
			)
			if source.encloses(extended_slot):
				var extended_sample: Dictionary = _sample_tile(image, extended_slot)
				var extended_match: Dictionary = _match_tile(extended_sample)
				var same_identity: bool = int(extended_match.get("digit", -1)) == int(matched.get("digit", -2))
				var exact_full_match: bool = int(extended_match.get("errors", 35)) == 0 \
						and int(extended_match.get("margin", 0)) >= FULL_GLYPH_EXACT_MIN_MARGIN \
						and str(extended_match.get("matching_basis", "")) == "FULL_5X7"
				if same_identity and exact_full_match and bool(extended_match.get("accepted", false)):
					sampled = extended_sample
					matched = extended_match
					# Make the recovery auditable in existing per-tile diagnostics.
					sampled["matching_basis"] = "FULL_5X7_EXTENDED_HEIGHT_1PX"
					sampled["original_slot_height"] = slot.size.y
					sampled["sampled_slot_height"] = extended_slot.size.y
					union_rect = union_rect.merge(extended_slot)
		
		# A blue foreground graphic may hide the upper rows of an otherwise
		# distinctive Y glyph; never use this fallback for X or later digit slots.
		if not bool(matched.get("accepted", false)) and not left_side and index == 0:
			var partial: Dictionary = _match_blue_overlay_lower_rows(image, slot, sampled)
			if bool(partial.get("accepted", false)):
				matched = partial
				recovered_lower_rows = true
				sampled["matching_basis"] = "BLUE_OVERLAY_LOWER_ROWS"
				sampled["visible_rows"] = [3, 4, 5, 6]
				sampled["upper_blue_coverage"] = partial.get("upper_blue_coverage", 0.0)
		# Preserve an existing blue-overlay reason; otherwise record whether the
		# result came from complete-glyph evidence or the restricted legacy path.
		if not sampled.has("matching_basis"):
			sampled["matching_basis"] = matched.get("matching_basis", "FULL_5X7")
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


## Finds the lowest mismatch count among verified shapes of one digit identity.
## The [param observed] tile contains seven rows of sampled text cells;
## [param digit] identifies the number being evaluated, and [param first_row]
## selects whether to compare all rows or only the lower four rows.
## Returns the best error count without counting alternate shapes as rival digits.
static func _best_pattern_errors_for_digit(observed: Array, digit: int, first_row: int) -> int:
	var references: Array = [DIGIT_PATTERNS[digit]]
	references.append_array(ADDITIONAL_DIGIT_PATTERNS.get(digit, []))
	var best_errors: int = 36
	for cur_reference in references:
		var errors: int = 0
		for y in range(first_row, 7):
			for x in range(5):
				if str(observed[y])[x] != str(cur_reference[y])[x]:
					errors += 1
		best_errors = mini(best_errors, errors)
	return best_errors


## Ranks distinct digit identities using their best matching verified shape.
## [param observed] contains the seven sampled rows of one glyph slot.
## [param first_row] selects the first compared row, from zero through six.
## [param legacy_digits_only] restricts the fallback to the original digits 0–5.
## Returns the best digit identity, its mismatch count, and the runner-up margin.
static func _rank_digit_patterns(
	observed: Array, first_row: int, legacy_digits_only: bool = false
) -> Dictionary:
	var best_digit: int = -1
	var best_errors: int = 36
	var next_errors: int = 36
	for candidate in DIGIT_PATTERNS:
		var digit: int = int(candidate)
		if legacy_digits_only and digit > 5:
			continue
		var errors: int = _best_pattern_errors_for_digit(observed, digit, first_row)
		if errors < best_errors:
			next_errors = best_errors
			best_errors = errors
			best_digit = digit
		elif errors < next_errors:
			next_errors = errors
	return {
		"digit": best_digit,
		"errors": best_errors,
		"margin": next_errors - best_errors,
	}


## Recovers one Y digit only when blue artwork masks the complete top three rows.
## [param image] supplies original source pixels, including the foreground obstruction.
## [param slot] fixes one complete digit cell beside its detected slash.
## [param sampled] contains the existing seven-by-five text-ink sampling result.
## Returns a uniquely supported partial match or an empty dictionary.
static func _match_blue_overlay_lower_rows(
	image: Image, slot: Rect2i, sampled: Dictionary
) -> Dictionary:
	var observed: Array = sampled.get("patterns", [])
	if observed.size() != 7 or slot.size.y < 25:
		return {}
	
	# Three fully dark rows above four surviving ink rows indicate an occlusion,
	# not a complete glyph. The source must also visibly contain blue artwork.
	for row in range(3):
		if str(observed[row]).contains("#"):
			return {}
	for row in range(3, 7):
		if not str(observed[row]).contains("#"):
			return {}
	var upper_limit: int = slot.position.y + maxi(1, floori(float(slot.size.y) * 3.0 / 7.0))
	var blue_pixels: int = 0
	var examined_pixels: int = 0
	for y in range(slot.position.y, upper_limit):
		for x in range(slot.position.x, slot.end.x):
			var pixel: Color = image.get_pixel(x, y)
			examined_pixels += 1
			if pixel.b > 0.23 and pixel.b > pixel.r * 1.35 \
					and pixel.b > pixel.g * 1.10:
				blue_pixels += 1
	var blue_coverage: float = float(blue_pixels) / float(maxi(1, examined_pixels))
	if blue_coverage < 0.65:
		return {}
	
	# Preserve the strict full-tile check used by this partial-overlay fallback,
	# but compare all verified shapes within each digit identity first.
	var best_digit: int = -1
	var best_errors: int = 36
	var next_errors: int = 36
	for digit in DIGIT_PATTERNS:
		var errors: int = _best_pattern_errors_for_digit(observed, int(digit), 0)
		if errors < best_errors:
			next_errors = best_errors
			best_errors = errors
			best_digit = int(digit)
		elif errors < next_errors:
			next_errors = errors
	var margin: int = next_errors - best_errors
	if best_errors > 1 or margin < 4:
		return {}
	return {
		"accepted": true,
		"digit": best_digit,
		"errors": best_errors,
		"margin": margin,
		"upper_blue_coverage": blue_coverage,
	}


## Identifies a digit using complete glyph evidence before conservative fallback.
## The [param sampled] observation contains seven rows of five on/off cells.
## Exact seven-row matches require a distinct two-cell lead; imperfect matches
## require a stronger three-cell lead. Older digits may use the lower-row fallback
## only when the complete-glyph ranking agrees with that digit identity.
## Returns the accepted identity, mismatch count, margin, and comparison basis.
static func _match_tile(sampled: Dictionary) -> Dictionary:
	var observed: Array = sampled.get("patterns", [])
	if observed.size() != 7:
		return {
			"accepted": false,
			"digit": -1,
			"errors": 35,
			"margin": 0,
			"matching_basis": "INVALID_GLYPH_TILE",
		}
	
	# Full seven-row comparison avoids confusing the new 6–9 shapes with older
	# digits that happen to share the same lower four rows.
	var complete: Dictionary = _rank_digit_patterns(observed, 0)
	var full_errors: int = int(complete.get("errors", 35))
	var full_margin: int = int(complete.get("margin", 0))
	var exact_match: bool = full_errors == 0 \
			and full_margin >= FULL_GLYPH_EXACT_MIN_MARGIN
	var distinct_imperfect_match: bool = full_errors <= FULL_GLYPH_MAX_MISMATCHES \
			and full_margin >= MIN_RUNNER_UP_MARGIN
	if exact_match or distinct_imperfect_match:
		complete["accepted"] = true
		complete["matching_basis"] = "FULL_5X7"
		return complete
	
	# Retain a restricted legacy path for established digit shapes only.
	# A partially matching new digit must not be reinterpreted as an old digit
	# merely because their lower rows look similar.
	var legacy: Dictionary = _rank_digit_patterns(observed, 3, true)
	var same_digit: bool = int(legacy.get("digit", -1)) == int(complete.get("digit", -2))
	var legacy_supported: bool = int(legacy.get("digit", -1)) >= 0 \
			and int(legacy.get("digit", -1)) <= 5
	var legacy_distinct: bool = int(legacy.get("errors", 35)) <= MAX_TILE_MISMATCHES \
			and int(legacy.get("margin", 0)) >= MIN_RUNNER_UP_MARGIN
	if same_digit and legacy_supported and legacy_distinct:
		legacy["accepted"] = true
		legacy["matching_basis"] = "LEGACY_LOWER_4_ROWS"
		return legacy
	
	complete["accepted"] = false
	complete["matching_basis"] = "FULL_5X7_UNRESOLVED"
	return complete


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
