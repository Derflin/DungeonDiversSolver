class_name ScreenshotRoomPropertyResult
extends RefCounted


## A directional observation is not a permanent room setting or a probability.
enum Kind {
	CONNECTION,
	BARRICADE,
}


enum State {
	NOT_ANALYZED,
	PRESENT,
	ABSENT,
	UNCERTAIN,
}


# A connection uses two distinct occupied cells; a barricade uses only cell_a.
# direction_from_a uses ScreenshotRoomPropertyGrid.Direction.
var kind: Kind = Kind.CONNECTION
var cell_a: Vector2i = Vector2i.ZERO
var cell_b: Vector2i = Vector2i(-1, -1)
var direction_from_a: int = -1

# Heuristic scores are not calibrated statistical probabilities.
var state: State = State.NOT_ANALYZED
var confidence: float = 0.0
var evidence: Dictionary = {}


#region Updates

## Stores a detector's decision and a detached evidence snapshot.
func set_result(next_state: State, score: float, details: Dictionary = {}) -> bool:
	if score < 0.0 or score > 1.0 or is_nan(score) or is_inf(score):
		return false
	if next_state != State.NOT_ANALYZED and next_state != State.PRESENT \
			and next_state != State.ABSENT and next_state != State.UNCERTAIN:
		return false
	if next_state == State.NOT_ANALYZED and (score != 0.0 or not details.is_empty()):
		return false
	state = next_state
	confidence = score
	evidence = details.duplicate(true)
	return true

#endregion
