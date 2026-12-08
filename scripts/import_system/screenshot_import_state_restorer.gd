class_name ScreenshotImportStateRestorer
extends RefCounted


# Performs provider restoration only after a fresh, attempt-owned source validation.
# No live state is modified by preflight(); perform_restore() is reserved for 6C.3.
# The existing GameSaveAdapter owns provider restore ordering and signal deferral.
var last_error: String = ""
var last_report: Dictionary = {}

var _restoring: bool = false
# A failed rollback is not safe to retry during the current application run.
var _recovery_failed: bool = false
var _completed_session_id: int = -1
var _completed_attempt_id: int = -1


#region Read-only Preflight

## Checks that the current screenshot's complete replacement is still eligible for restoration.
## [param session] owns the completed recognition, current review and active proposal.
## [param adapter] is the active main-scene save adapter, used for read-only capture here.
## Returns false with [member last_error] when applying would be unsafe.
func preflight(session: ScreenshotImportSession, adapter: GameSaveAdapter) -> bool:
	last_error = ""
	last_report = {}
	if _recovery_failed:
		return _fail("A previous screenshot import could not restore the original state. Inspect the map before importing again.")
	if _restoring:
		return _fail("A screenshot replacement is already in progress.")
	if session == null or adapter == null or not is_instance_valid(adapter) \
			or not adapter.is_inside_tree():
		return _fail("The current import session or game save adapter is unavailable.")
	if SaveManager.is_busy():
		return _fail("The save manager is busy. Finish its operation before importing.")
	if session.stage != ScreenshotImportSession.Stage.HUD_COUNTERS_READY:
		return _fail("Screenshot recognition is no longer at the completed HUD stage.")
	if _completed_session_id == session.session_id \
			and _completed_attempt_id == session.attempt_id:
		return _fail("This screenshot attempt has already been applied.")
	
	# Require the exact proposal owned by the active attempt and effective HUD review.
	var bounds: ScreenshotEffectiveBounds = session.get_effective_bounds()
	var review: ScreenshotHudCountReview = session.get_hud_count_review()
	var proposal: ScreenshotImportStateProposal = session.get_state_proposal()
	if bounds == null or review == null or proposal == null:
		return _fail("The current screenshot has no complete, reviewed replacement proposal.")
	if not proposal.matches_attempt(
		session.session_id, session.attempt_id, review, bounds.grid_size
	):
		return _fail("The replacement proposal belongs to an older screenshot or HUD review.")
	
	# Re-run the source-aware 6B validator immediately before committing.
	# A saved summary flag by itself is not sufficient authorization.
	var candidate: Dictionary = proposal.get_save_data()
	var summary: Dictionary = proposal.get_summary()
	var validator := ScreenshotImportStateValidator.new()
	if not validator.validate(
		candidate, summary, bounds.grid_size,
		session.get_cell_grid(), session.get_room_property_grid(),
		session.get_room_type_grid(), review
	):
		return _fail("Replacement validation failed: %s" % validator.last_error)
	if not summary.has("validation") or summary["validation"] != validator.last_report:
		return _fail("The replacement validation report is stale or inconsistent.")
	
	# Do not silently skip an unknown provider in GameSaveAdapter.restore_game_state().
	# This version of the project registers exactly GameSettings and GameState.
	var live_snapshot: Dictionary = adapter.capture_game_state()
	if not _has_exact_providers(candidate) or not _has_exact_providers(live_snapshot):
		return _fail("Both the replacement and live save adapter must have exactly the two game providers.")
	
	last_report = {
		"session_id": session.session_id,
		"attempt_id": session.attempt_id,
		"map_size": bounds.grid_size,
		"validated_rooms": int(validator.last_report["rooms_round_tripped"]),
		"validated_connections": int(validator.last_report["reciprocal_connections"]),
		"validated_barricades": int(validator.last_report["barricade_sides"]),
		"provider_keys_checked": 2,
	}
	return true

#endregion


#region Guarded Restoration

## Rechecks the active attempt, snapshots the existing game and restores its replacement.
## [param session] is the current completed screenshot attempt, never an old cached one.
## [param adapter] is the active main-scene adapter already used by the save system.
## Returns true only if both providers match the expected replacement afterward.
## This is a synchronous best-effort rollback, not a fully atomic signal transaction.
func perform_restore(session: ScreenshotImportSession, adapter: GameSaveAdapter) -> bool:
	if not preflight(session, adapter):
		return false
	
	# Nothing may yield or await between checking the attempt and committing the data.
	var proposal: ScreenshotImportStateProposal = session.get_state_proposal()
	if proposal == null:
		return _fail("The replacement was invalidated before application.")
	var candidate: Dictionary = proposal.get_save_data()
	var previous: Dictionary = adapter.capture_game_state().duplicate(true)
	if not _has_exact_providers(previous):
		return _fail("The existing game state could not be captured for recovery.")
	
	# Use the same registered-provider lifecycle as ordinary save loading.
	# The adapter defers provider signals; MapState room signals are still incremental.
	_restoring = true
	adapter.restore_game_state(candidate.duplicate(true))
	var observed: Dictionary = adapter.capture_game_state()
	if not _providers_equal(candidate, observed):
		# Undo unexpected partial/mutated outcomes using the original provider data.
		adapter.restore_game_state(previous.duplicate(true))
		var rolled_back: bool = _providers_equal(previous, adapter.capture_game_state())
		_restoring = false
		if not rolled_back:
			_recovery_failed = true
			push_error("Screenshot import restoration failed and the previous game state could not be verified after rollback.")
			return _fail("Import failed and rollback could not be verified. Do not continue editing until state is inspected.")
		return _fail("Import did not reproduce the validated map/settings; the previous game state was restored.")
	
	# The controller must close the successful session in 6C.3; reject repeats meanwhile.
	_completed_session_id = session.session_id
	_completed_attempt_id = session.attempt_id
	_restoring = false
	last_report["restored"] = true
	return true

#endregion


#region Provider Comparison

## Checks that a save payload contains exactly the providers registered in this project.
## [param data] is a provider-keyed dictionary captured from the adapter or proposal.
func _has_exact_providers(data: Dictionary) -> bool:
	return data.size() == 2 and data.has(GameSettings.get_save_key()) \
		and data.has(GameState.get_save_key()) \
		and typeof(data[GameSettings.get_save_key()]) == TYPE_DICTIONARY \
		and typeof(data[GameState.get_save_key()]) == TYPE_DICTIONARY


## Compares complete settings and game-state provider data after a restore.
## [param expected] is a snapshot or the validated replacement payload.
## [param actual] is freshly captured authoritative state from the adapter.
func _providers_equal(expected: Dictionary, actual: Dictionary) -> bool:
	if not _has_exact_providers(expected) or not _has_exact_providers(actual):
		return false
	return expected[GameSettings.get_save_key()] == actual[GameSettings.get_save_key()] \
		and expected[GameState.get_save_key()] == actual[GameState.get_save_key()]


## Clears any previous success report and records the reason this operation failed.
## [param message] describes the failed eligibility check or restore postcondition.
func _fail(message: String) -> bool:
	last_error = message
	last_report = {}
	return false

#endregion
