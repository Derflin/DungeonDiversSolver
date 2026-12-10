class_name ScreenshotHudCountReview
extends RefCounted


# Accepted screenshot observations remain sealed; only explicit review overrides are editable.
const MAX_MANUAL_COUNT: int = 9999

var session_id: int = -1
var attempt_id: int = -1
var _source: ScreenshotHudCounterSet = null
var _overrides: Dictionary = {}
var _review_saved: bool = false


#region Ownership

## Constructs an attempt-owned review layer over completed, immutable HUD observations.
## [param counters] is the finished original-image observation set.
## Returns null when recognition is still running or the source is invalid.
static func create_for_source(counters: ScreenshotHudCounterSet) -> ScreenshotHudCountReview:
	if counters == null or not counters.is_complete():
		return null
	
	# The review stores edits separately so diagnostic evidence cannot be overwritten.
	var review := ScreenshotHudCountReview.new()
	review.session_id = counters.session_id
	review.attempt_id = counters.attempt_id
	review._source = counters
	return review


## Checks that this review still refers to the same retained attempt and observation set.
## [param id] is the active import session identity.
## [param attempt] is the active screenshot attempt identity.
## [param counters] is the currently owned finished HUD counter set.
func matches_attempt(id: int, attempt: int, counters: ScreenshotHudCounterSet) -> bool:
	return _source != null and _source == counters and _source.is_complete() \
		and session_id == id and attempt_id == attempt \
		and counters.session_id == id and counters.attempt_id == attempt

#endregion


#region Review Rows

## Returns detached original and effective observations in source-counter order.
## The reviewer may modify these dictionaries without changing stored recognition evidence.
func get_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if _source == null or not _source.is_complete():
		return rows
	
	# The raw observation remains available after every user edit.
	var observations: Array[ScreenshotHudCounterResult] = _source.get_results()
	for index in range(observations.size()):
		var original: ScreenshotHudCounterResult = observations[index]
		var changed: bool = _overrides.has(index)
		var edited: Dictionary = _overrides.get(index, {})
		rows.append({
			"index": index,
			"kind": int(edited.get("kind", original.secret_kind)),
			"maximum": int(edited.get("maximum", original.maximum_count)),
			"raw_kind": int(original.secret_kind),
			"raw_maximum": original.maximum_count,
			"raw_current": original.current_count,
			"recognition_state": original.get_state_label(),
			"confidence": original.confidence,
			"rectangles": original.get_source_rectangles(),
			"evidence": original.evidence.duplicate(true),
			"edited": changed,
		})
	return rows


## Atomically saves a complete review draft without changing the original observations.
## [param rows] is one row per source counter, in its original ordinal order.
## Returns false for a wrong owner, invalid value, missing row, or duplicate known kind.
func replace_rows(rows: Array[Dictionary]) -> bool:
	if _source == null or not _source.is_complete():
		return false
	var originals: Array[ScreenshotHudCounterResult] = _source.get_results()
	if rows.size() != originals.size():
		return false
	
	# Validate all input before updating any saved corrections.
	var permitted: Array[RoomSecretType.Kind] = GameData.room_secret_types.get_all_kinds()
	var seen_kinds: Dictionary = {}
	var candidate_overrides: Dictionary = {}
	for index in range(rows.size()):
		var row: Dictionary = rows[index]
		if not row.has("index") or int(row["index"]) != index \
				or not row.has("kind") or not row.has("maximum"):
			return false
		var kind: int = int(row["kind"])
		var maximum: int = int(row["maximum"])
		if kind != RoomSecretType.Kind.NONE and not permitted.has(kind):
			return false
		if maximum < -1 or maximum > MAX_MANUAL_COUNT:
			return false
		if kind != RoomSecretType.Kind.NONE:
			if seen_kinds.has(kind):
				return false
			seen_kinds[kind] = true
		
		# An unchanged row needs no override; the original recognition stays authoritative evidence.
		var original: ScreenshotHudCounterResult = originals[index]
		if kind != int(original.secret_kind) or maximum != original.maximum_count:
			candidate_overrides[index] = {"kind": kind, "maximum": maximum}
	
	_overrides = candidate_overrides
	_review_saved = true
	return true

#endregion


#region Review Queries

## Reports whether the user explicitly saved a review, even if no value was changed.
func has_saved_review() -> bool:
	return _review_saved


## Counts counters still missing either an identified room type or a readable maximum.
func get_unresolved_count() -> int:
	var count: int = 0
	for row in get_rows():
		if int(row["kind"]) == RoomSecretType.Kind.NONE or int(row["maximum"]) < 0:
			count += 1
	return count


## Reports how many proposed maxima have unique supported kinds and known Y values.
## Raw recognition is promoted only when its original state was accepted.
func get_proposed_maxima() -> Dictionary:
	var proposed: Dictionary = {}
	if _source == null or not _source.is_complete():
		return proposed
	
	# Duplicate identities are never silently resolved by selecting a preferred row.
	var rows: Array[Dictionary] = get_rows()
	var counts: Dictionary = {}
	for row in rows:
		var kind: int = int(row["kind"])
		if kind != RoomSecretType.Kind.NONE:
			counts[kind] = int(counts.get(kind, 0)) + 1
	
	var originals: Array[ScreenshotHudCounterResult] = _source.get_results()
	for index in range(rows.size()):
		var row: Dictionary = rows[index]
		var kind: int = int(row["kind"])
		var maximum: int = int(row["maximum"])
		if kind == RoomSecretType.Kind.NONE or maximum < 0 or int(counts.get(kind, 0)) != 1:
			continue
		if not bool(row["edited"]) and not originals[index].has_proposed_maximum():
			continue
		proposed[kind] = maximum
	return proposed


## Returns how many entries have explicit corrections distinct from recognition output.
func get_edited_count() -> int:
	return _overrides.size()

#endregion
