class_name ScreenshotImportSummaryDialog
extends Control


signal dismissed()
signal import_requested(session_id: int, attempt_id: int)


# The modal retains only the detached proposal and its screenshot-attempt identity.
# It must never restore a provider or modify live map and secret-count settings.
var _proposal: ScreenshotImportStateProposal = null
var _session_id: int = -1
var _attempt_id: int = -1
# Prevent repeated clicks while the controller handles the synchronous restore request.
var _apply_request_pending: bool = false


@onready var map_preview: ScreenshotImportMapPreview = $CenterContainer/PanelContainer/MarginContainer/Contents/SummaryScroll/ScrollContent/MapPreview
@onready var secret_maxima_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/SummaryScroll/ScrollContent/SecretMaximaLabel
@onready var warning_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/WarningLabel
@onready var back_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/BackButton
@onready var import_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/ImportButton


#region Initialization

## Initializes the validated replacement summary and its explicit confirmation action.
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	back_button.pressed.connect(close_summary)
	import_button.pressed.connect(_on_import_pressed)
	import_button.disabled = true
	import_button.tooltip_text = "Replace the current map and secret-room maximum settings."

#endregion


#region Summary Lifecycle

## Opens a summary only for a validated proposal and its matching effective HUD review.
## [param proposal] is the complete, detached replacement state from Milestones 6A/6B.
## [param review] is the matching review overlay used to construct that proposal.
## Returns false without opening the modal if its inputs are missing or inconsistent.
func open_summary(proposal: ScreenshotImportStateProposal, review: ScreenshotHudCountReview) -> bool:
	if proposal == null or review == null or GameData.room_secret_types == null:
		return false
	if not proposal.matches_attempt(proposal.session_id, proposal.attempt_id, review, proposal.grid_size):
		return false
	var summary: Dictionary = proposal.get_summary()
	var validation: Dictionary = summary.get("validation", {})
	if not bool(validation.get("derived_counts_match", false)) \
			or int(validation.get("rooms_round_tripped", -1)) != int(summary.get("rooms", -2)):
		return false
	
	# Read the exact validated provider payload; do not infer maxima from raw HUD X.
	var replacement: Dictionary = proposal.get_save_data()
	if not replacement.has(GameSettings.get_save_key()):
		return false
	var settings: Dictionary = replacement[GameSettings.get_save_key()]
	if not settings.has("map_secrets_count_max") or not settings.has("map_grid_size"):
		return false
	var maxima: Dictionary = settings["map_secrets_count_max"]
	var accepted: Dictionary = review.get_proposed_maxima()
	if settings["map_grid_size"] != proposal.grid_size \
			or int(summary.get("hud_maxima_applied", -1)) != accepted.size():
		return false
	for kind in accepted:
		if not maxima.has(kind) or int(maxima[kind]) != int(accepted[kind]):
			return false
	for kind in RoomSecretType.ROOM_SECRET_TYPE_CREATE_ORDER:
		if not maxima.has(kind) or GameData.room_secret_types.get_type(kind) == null:
			return false
	
	# Preview the exact candidate rooms before displaying a replacement warning.
	if not map_preview.show_proposal(proposal):
		return false
	
	# Store identity for future guarded confirmation; this stage only presents data.
	_proposal = proposal
	_session_id = proposal.session_id
	_attempt_id = proposal.attempt_id
	_refresh_summary_text(summary, maxima, accepted)
	_apply_request_pending = false
	back_button.disabled = false
	visible = true
	# The controller ran read-only preflight before presenting this validated summary.
	# perform_restore() will repeat every authority check at the moment of mutation.
	import_button.disabled = false
	back_button.grab_focus()
	return true


## Discards the displayed proposal reference and returns to the main import preview.
func close_summary() -> void:
	var was_open: bool = visible
	visible = false
	_apply_request_pending = false
	import_button.disabled = true
	back_button.disabled = false
	map_preview.clear_preview()
	_proposal = null
	_session_id = -1
	_attempt_id = -1
	if was_open:
		dismissed.emit()


## Requests a single explicit replacement for this displayed screenshot attempt.
## No live state is modified here; the controller owns the guarded restoration.
func _on_import_pressed() -> void:
	if not visible or _proposal == null or _apply_request_pending or import_button.disabled:
		return
	
	# Synchronous signal delivery prevents a second request from being queued.
	_apply_request_pending = true
	import_button.disabled = true
	back_button.disabled = true
	import_requested.emit(_session_id, _attempt_id)


## Displays an unsuccessful import while keeping Back available for review.
## [param message] is a preflight or post-restore error from the controller/restorer.
func show_import_error(message: String) -> void:
	if not visible:
		return
	_apply_request_pending = false
	back_button.disabled = false
	# Do not retry from the same screen. Back and Continue re-run preflight.
	import_button.disabled = true
	warning_label.text += "\n\nImport not completed: %s\nUse Back to review the screenshot and reopen this summary before retrying." % message
	back_button.grab_focus()


## Reports whether the summary currently covers the screenshot import dialog.
func is_summary_open() -> bool:
	return visible


## Verifies that an open summary still belongs to the provided import attempt.
## [param id] is the active import session identity.
## [param attempt] is its active screenshot attempt identity.
func matches_attempt(id: int, attempt: int) -> bool:
	return visible and _proposal != null and _session_id == id and _attempt_id == attempt


## Dismisses the summary with the standard cancel shortcut without closing the import.
## [param event] is an unhandled viewport keyboard event.
func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or event.is_echo() or not event.is_action_pressed("ui_cancel"):
		return
	get_viewport().set_input_as_handled()
	close_summary()

#endregion


#region Presentation

## Displays reviewed maxima and the concise replacement warning beside the detached map preview.
## [param summary] contains validation and HUD source counts for this proposal.
## [param maxima] holds all replacement maxima, including zero defaults.
## [param accepted] identifies HUD/review values, including explicitly recognized zeros.
func _refresh_summary_text(summary: Dictionary, maxima: Dictionary, accepted: Dictionary) -> void:
	var maximum_lines: PackedStringArray = PackedStringArray()
	maximum_lines.append("Secret-room maximum settings:")
	for kind in RoomSecretType.ROOM_SECRET_TYPE_CREATE_ORDER:
		var room_type: RoomSecretType = GameData.room_secret_types.get_type(kind)
		#var source: String = "(from HUD/review)" if accepted.has(kind) else "(default zero)"
		var source: String = "" if accepted.has(kind) else "(default)"
		var parsed_kind_line: String = "   -> %s: %d %s" % [room_type.get_display_name(), int(maxima[kind]), source]
		maximum_lines.append(parsed_kind_line.strip_edges(false, true))
	secret_maxima_label.text = "\n".join(maximum_lines)
	
	# The final warning remains visible below the scrollable preview and maxima.
	warning_label.text = (
		"Importing this screenshot will REPLACE the current map and all secret-room maximum settings. "
		+ "The current map has not been changed."
	)

#endregion
