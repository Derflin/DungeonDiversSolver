class_name ScreenshotImportStateProposal
extends RefCounted


# A complete, detached replacement state. Only the matching import attempt may apply it.
var session_id: int = -1
var attempt_id: int = -1
var grid_size: Vector2i = Vector2i.ZERO

var _source_review: ScreenshotHudCountReview = null
var _save_data: Dictionary = {}
var _summary: Dictionary = {}


#region Construction

## Stores a snapshot of the candidate save data without changing any live provider.
## [param id] is the current import session identity.
## [param attempt] is the screenshot attempt identity.
## [param bounds] is the accepted complete playable-map geometry.
## [param review] is the retained HUD correction overlay for the same attempt.
## [param replacement_data] contains complete game_settings and game_state provider data.
## [param summary] contains read-only counts describing this specific candidate.
## Returns null if the screenshot attempt is no longer ready for application.
static func create_for_attempt(
	id: int, attempt: int, bounds: ScreenshotEffectiveBounds,
	review: ScreenshotHudCountReview, replacement_data: Dictionary, summary: Dictionary
) -> ScreenshotImportStateProposal:
	if bounds == null or review == null or id != bounds.session_id \
			or attempt != bounds.attempt_id or review.session_id != id \
			or review.attempt_id != attempt:
		return null
	if not replacement_data.has(GameSettings.get_save_key()) \
			or not replacement_data.has(GameState.get_save_key()):
		return null
	var proposal := ScreenshotImportStateProposal.new()
	proposal.session_id = id
	proposal.attempt_id = attempt
	proposal.grid_size = bounds.grid_size
	proposal._source_review = review
	proposal._save_data = replacement_data.duplicate(true)
	proposal._summary = summary.duplicate(true)
	return proposal

#endregion


#region Queries

## Checks the candidate's identity and reviewed HUD source against the live session.
## [param id] is the active import session identity.
## [param attempt] is the active screenshot attempt identity.
## [param review] is the currently owned review overlay (not a detached copy).
## [param current_size] is the currently accepted complete map size.
func matches_attempt(
	id: int, attempt: int, review: ScreenshotHudCountReview, current_size: Vector2i
) -> bool:
	return session_id == id and attempt_id == attempt \
		and review != null and review == _source_review and current_size == grid_size


## Returns an independent copy suitable for a later validated save-provider restore.
func get_save_data() -> Dictionary:
	return _save_data.duplicate(true)


## Returns an independent summary copy for diagnostics and the eventual confirmation UI.
func get_summary() -> Dictionary:
	return _summary.duplicate(true)

#endregion
