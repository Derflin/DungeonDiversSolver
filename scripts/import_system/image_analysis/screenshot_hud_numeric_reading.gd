class_name ScreenshotHudNumericReading
extends RefCounted


## Describes whether source pixels support a right-hand maximum independently of X.
## Room-secret identity remains unknown until icon recognition runs separately.
enum State {
	MAXIMUM_READABLE,
	AMBIGUOUS,
	OCCLUDED,
	CROPPED,
	UNREADABLE,
}


# This record corresponds to one existing location in the same attempt.
# Negative numeric values mean unknown; zero is a valid, observed digit.
var location: ScreenshotHudCounterLocation = null
var state: State = State.UNREADABLE
var current_count: int = -1
var maximum_count: int = -1
var current_rect: Rect2i = Rect2i()
var maximum_rect: Rect2i = Rect2i()
var score: float = 0.0
var evidence: Dictionary = {}


#region Construction

## Creates one detached, numeric-only screenshot observation.
## [param source_location] is the location whose slash anchored both text regions.
## [param next_state] expresses the independent trust state for Y.
## [param current] is the decoded X, or -1 if uncertain.
## [param maximum] is the decoded Y, or -1 if uncertain.
## [param current_pixels] is the sampled source rectangle for X, when available.
## [param maximum_pixels] is the sampled source rectangle for Y, when available.
## [param strength] measures template agreement, not a probability.
## [param details] contains copied, non-authoritative recognition diagnostics.
static func create(
	source_location: ScreenshotHudCounterLocation, next_state: State,
	current: int, maximum: int, current_pixels: Rect2i,
	maximum_pixels: Rect2i, strength: float, details: Dictionary
) -> ScreenshotHudNumericReading:
	if source_location == null or current < -1 or maximum < -1:
		return null
	if next_state == State.MAXIMUM_READABLE and maximum < 0:
		return null
	if next_state != State.MAXIMUM_READABLE and maximum >= 0:
		return null
	if is_nan(strength) or is_inf(strength) or strength < 0.0 or strength > 1.0:
		return null
	
	# The provisional numeric result cannot identify a RoomSecretType.Kind.
	var created := ScreenshotHudNumericReading.new()
	created.location = source_location
	created.state = next_state
	created.current_count = current
	created.maximum_count = maximum
	created.current_rect = current_pixels
	created.maximum_rect = maximum_pixels
	created.score = strength
	created.evidence = details.duplicate(true)
	return created

#endregion


#region Queries

## Reports whether Y is independently legible; this is not a settings proposal.
func has_readable_maximum() -> bool:
	return state == State.MAXIMUM_READABLE and maximum_count >= 0


## Returns the inspection-only state label for one located HUD counter.
func get_state_label() -> String:
	match state:
		State.MAXIMUM_READABLE:
			return "MAXIMUM_READABLE"
		State.AMBIGUOUS:
			return "AMBIGUOUS"
		State.OCCLUDED:
			return "OCCLUDED"
		State.CROPPED:
			return "CROPPED"
		_:
			return "UNREADABLE"

#endregion
