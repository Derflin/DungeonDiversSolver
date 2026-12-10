class_name ScreenshotRoomTypeResult
extends RefCounted


## Visual classification is separate from room occupancy and directional properties.
## NONE requires positive ordinary-room evidence; UNCERTAIN represents insufficient evidence.
enum State {
	NOT_ANALYZED,
	NONE,
	SPECIAL,
	SECRET,
	UNCERTAIN,
}


# A result belongs to one previously confirmed occupied room in the source grid.
var map_cell: Vector2i = Vector2i.ZERO

# Type kinds refer to the existing resource enums and never create room instances.
# Heuristic confidence is not a calibrated probability.
var state: State = State.NOT_ANALYZED
var special_kind: RoomSpecialType.Kind = RoomSpecialType.Kind.NONE
var secret_kind: RoomSecretType.Kind = RoomSecretType.Kind.NONE
var confidence: float = 0.0
var evidence: Dictionary = {}


#region Classification

## Stores one visual decision without modifying occupancy, room structure or map state.
## [param next_state] identifies the observed room-type classification.
## [param next_special_kind] is the special type, or NONE for other states.
## [param next_secret_kind] is the secret type, or NONE for other states.
## [param score] is a heuristic confidence in the inclusive range 0..1.
## [param details] holds optional diagnostic evidence copied into the result.
func set_result(
	next_state: State, next_special_kind: RoomSpecialType.Kind,
	next_secret_kind: RoomSecretType.Kind, score: float, details: Dictionary = {}
) -> bool:
	# Reject invalid scores and unsupported ordinary-room claims without evidence.
	if score < 0.0 or score > 1.0 or is_nan(score) or is_inf(score):
		return false
	if next_state == State.NOT_ANALYZED and (score != 0.0 or not details.is_empty()):
		return false
	if next_state == State.NONE and (score <= 0.0 or details.is_empty()):
		return false
	
	# Require exactly one valid resource kind for a recognized special or secret.
	match next_state:
		State.SPECIAL:
			if next_special_kind == RoomSpecialType.Kind.NONE \
					or not RoomSpecialType.Kind.values().has(next_special_kind) \
					or next_secret_kind != RoomSecretType.Kind.NONE:
				return false
		State.SECRET:
			if next_secret_kind == RoomSecretType.Kind.NONE \
					or not RoomSecretType.Kind.values().has(next_secret_kind) \
					or next_special_kind != RoomSpecialType.Kind.NONE:
				return false
		State.NONE, State.UNCERTAIN, State.NOT_ANALYZED:
			if next_special_kind != RoomSpecialType.Kind.NONE \
					or next_secret_kind != RoomSecretType.Kind.NONE:
				return false
		_:
			return false
	
	# Store a detached evidence snapshot to avoid shared mutable diagnostics.
	state = next_state
	special_kind = next_special_kind
	secret_kind = next_secret_kind
	confidence = score
	evidence = details.duplicate(true)
	return true


## Provides a readable state name for inspection without implying a type match.
func get_state_label() -> String:
	match state:
		State.NOT_ANALYZED:
			return "NOT ANALYZED"
		State.NONE:
			return "NONE (ordinary room)"
		State.SPECIAL:
			return "SPECIAL"
		State.SECRET:
			return "SECRET"
		State.UNCERTAIN:
			return "UNCERTAIN"
		_:
			return "INVALID"

#endregion
