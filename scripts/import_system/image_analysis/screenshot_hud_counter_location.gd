class_name ScreenshotHudCounterLocation
extends RefCounted


# A source-image candidate for a drawn X/Y counter, not a decoded value or kind.
# Coordinates are original screenshot pixels, never preview/map coordinates.
var slash_rect: Rect2i = Rect2i()
var text_rect: Rect2i = Rect2i()
var icon_rect: Rect2i = Rect2i()
var counter_rect: Rect2i = Rect2i()
var has_left_glyph: bool = false
var has_right_glyph: bool = false
var heuristic_score: float = 0.0
var evidence: Dictionary = {}


#region Construction

## Creates a detached geometric HUD candidate with source-pixel bounds.
## [param slash] encloses the separated diagonal slash glyph.
## [param text] estimates the text span without interpreting either number.
## [param icon] estimates the neighboring secret icon's source bounds.
## [param counter] encloses the entire suspected HUD counter row.
## [param left_found] means the current-count side has direct glyph or supporting text-ink evidence.
## [param right_found] means the maximum-count side has direct glyph or supporting text-ink evidence.
## [param score] is geometric evidence strength, not a probability.
## [param details] contains optional detached geometry diagnostics.
static func create(
	slash: Rect2i, text: Rect2i, icon: Rect2i, counter: Rect2i,
	left_found: bool, right_found: bool, score: float, details: Dictionary = {}
) -> ScreenshotHudCounterLocation:
	# A slash with no adjacent text is not a useful candidate.
	if not slash.has_area() or not text.has_area() \
			or not counter.has_area() or (not left_found and not right_found):
		return null
	if is_nan(score) or is_inf(score) or score < 0.0 or score > 1.0:
		return null
	
	# A clipped screenshot can omit the icon entirely while retaining a slash.
	# Require only the slash to remain within the text/counter regions.
	if not text.encloses(slash) or not counter.encloses(slash):
		return null
	
	var location := ScreenshotHudCounterLocation.new()
	location.slash_rect = slash
	location.text_rect = text
	location.icon_rect = icon
	location.counter_rect = counter
	location.has_left_glyph = left_found
	location.has_right_glyph = right_found
	location.heuristic_score = score
	location.evidence = details.duplicate(true)
	return location

#endregion


#region Queries

## Returns whether both sides of the separator contain glyph-like components.
## This does not claim that either number is readable or has been parsed.
func has_both_text_sides() -> bool:
	return has_left_glyph and has_right_glyph


## Returns source-pixel rectangles as a detached diagnostics dictionary.
func get_source_rectangles() -> Dictionary:
	return {
		"slash": slash_rect,
		"text": text_rect,
		"icon": icon_rect,
		"counter": counter_rect,
	}

#endregion
