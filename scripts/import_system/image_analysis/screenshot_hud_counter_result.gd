class_name ScreenshotHudCounterResult
extends RefCounted


## Describes how much of one screenshot HUD counter can be trusted.
## A recognized maximum is a proposed value, never an applied setting.
enum State {
	NOT_ANALYZED,
	READABLE,
	AMBIGUOUS,
	CROPPED,
	OCCLUDED,
	NOT_VISIBLE,
	NOT_DISPLAYED,
	UNIDENTIFIED_KIND,
}


# An unidentified icon or unreadable count never defaults to a secret-room kind.
# Negative counts are missing, whereas an observed zero is a valid count.
var state: State = State.NOT_ANALYZED
var secret_kind: RoomSecretType.Kind = RoomSecretType.Kind.NONE
var current_count: int = -1
var maximum_count: int = -1
var confidence: float = 0.0

# All rectangles are in the original screenshot's source-pixel coordinates.
# Possible keys: counter, icon, current, separator, maximum.
var _source_rectangles: Dictionary = {}
var evidence: Dictionary = {}
var _sealed: bool = false


#region Observation

## Records a detached HUD reading, without altering game or map settings.
## [param next_state] describes whether the reading can be trusted.
## [param next_kind] is the supported secret-room kind or NONE if unknown.
## [param next_current] is the observed X, or -1 if unavailable.
## [param next_maximum] is the observed Y, or -1 if unavailable.
## [param rectangles] contains optional named source-pixel Rect2i regions.
## [param score] is heuristic evidence strength, not a probability.
## [param details] contains diagnostic evidence copied into the observation.
func set_observation(
	next_state: State, next_kind: RoomSecretType.Kind,
	next_current: int, next_maximum: int,
	rectangles: Dictionary = {}, score: float = 0.0, details: Dictionary = {}
) -> bool:
	# Only the owner may fill an unsealed candidate with valid values.
	if _sealed or next_state == State.NOT_ANALYZED:
		return false
	if next_current < -1 or next_maximum < -1:
		return false
	if is_nan(score) or is_inf(score) or score < 0.0 or score > 1.0:
		return false
	if next_kind != RoomSecretType.Kind.NONE and not RoomSecretType.Kind.values().has(next_kind):
		return false
	
	# A confirmed proposal requires an identified type and the right-hand maximum.
	# A visible but unidentified counter must never create a settings proposal.
	match next_state:
		State.READABLE:
			if next_kind == RoomSecretType.Kind.NONE or next_maximum < 0 or score <= 0.0:
				return false
		State.UNIDENTIFIED_KIND:
			if next_kind != RoomSecretType.Kind.NONE or next_maximum < 0:
				return false
		State.NOT_VISIBLE, State.NOT_DISPLAYED:
			if next_current >= 0 or next_maximum >= 0:
				return false
		State.AMBIGUOUS, State.CROPPED, State.OCCLUDED:
			pass
		_:
			return false
	
	# NOT_DISPLAYED is only supportable after the entire relevant HUD is visible.
	if next_state == State.NOT_DISPLAYED and not bool(details.get("hud_region_complete", false)):
		return false
	
	# Accept only known rectangle labels and correctly sized source-pixel regions.
	for key in rectangles:
		if not ["counter", "icon", "current", "separator", "maximum"].has(key):
			return false
		if not (rectangles[key] is Rect2i):
			return false
		var area: Rect2i = rectangles[key]
		if not area.has_area():
			return false
	
	# Keep X distinct from Y and detach all optional visual evidence.
	state = next_state
	secret_kind = next_kind
	current_count = next_current
	maximum_count = next_maximum
	confidence = score
	_source_rectangles = rectangles.duplicate(true)
	evidence = details.duplicate(true)
	return true


## Freezes this observation before the session publishes it for inspection.
func seal() -> bool:
	if _sealed or state == State.NOT_ANALYZED:
		return false
	_sealed = true
	return true

#endregion


#region Queries

## Returns true only for an identified, supported right-hand maximum, including zero.
func has_proposed_maximum() -> bool:
	return state == State.READABLE and secret_kind != RoomSecretType.Kind.NONE and maximum_count >= 0


## Returns the proposed Y, or -1 when the reading is not safe to use.
func get_proposed_maximum() -> int:
	return maximum_count if has_proposed_maximum() else -1


## Returns a detached set of original-image rectangles for review/diagnostics.
func get_source_rectangles() -> Dictionary:
	return _source_rectangles.duplicate(true)


## Provides a readable name for a candidate's trust state.
func get_state_label() -> String:
	match state:
		State.NOT_ANALYZED:
			return "NOT ANALYZED"
		State.READABLE:
			return "READABLE"
		State.AMBIGUOUS:
			return "AMBIGUOUS"
		State.CROPPED:
			return "CROPPED"
		State.OCCLUDED:
			return "OCCLUDED"
		State.NOT_VISIBLE:
			return "NOT VISIBLE"
		State.NOT_DISPLAYED:
			return "NOT DISPLAYED"
		State.UNIDENTIFIED_KIND:
			return "UNIDENTIFIED KIND"
		_:
			return "INVALID"

#endregion
