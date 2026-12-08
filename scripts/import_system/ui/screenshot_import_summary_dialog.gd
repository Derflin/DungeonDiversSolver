class_name ScreenshotImportSummaryDialog
extends Control


signal dismissed()


# The modal retains only the detached proposal and its screenshot-attempt identity.
# It must never restore a provider or modify live map and secret-count settings.
var _proposal: ScreenshotImportStateProposal = null
var _session_id: int = -1
var _attempt_id: int = -1


@onready var map_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/SummaryScroll/ScrollContent/MapLabel
@onready var properties_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/SummaryScroll/ScrollContent/PropertiesLabel
@onready var secret_maxima_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/SummaryScroll/ScrollContent/SecretMaximaLabel
@onready var omissions_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/SummaryScroll/ScrollContent/OmissionsLabel
@onready var warning_label: Label = $CenterContainer/PanelContainer/MarginContainer/Contents/SummaryScroll/ScrollContent/WarningLabel
@onready var back_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/BackButton
@onready var import_button: Button = $CenterContainer/PanelContainer/MarginContainer/Contents/Actions/ImportButton


#region Initialization

## Initializes a read-only modal. The apply action remains unavailable in 6C.1.
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	back_button.pressed.connect(close_summary)
	import_button.disabled = true
	import_button.tooltip_text = "Import application will be enabled in a later implementation stage."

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
	
	# Store identity for future guarded confirmation; this stage only presents data.
	_proposal = proposal
	_session_id = proposal.session_id
	_attempt_id = proposal.attempt_id
	_refresh_labels(summary, maxima, accepted)
	visible = true
	import_button.disabled = true
	back_button.grab_focus()
	return true


## Discards the displayed proposal reference and returns to the main import preview.
func close_summary() -> void:
	var was_open: bool = visible
	visible = false
	_proposal = null
	_session_id = -1
	_attempt_id = -1
	if was_open:
		dismissed.emit()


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

## Renders only validated candidate values, leaving all underlying data unchanged.
## [param summary] contains the builder/validator's counts for this proposal.
## [param maxima] holds the complete, zero-initialized replacement secret maxima.
## [param accepted] holds reviewed HUD maxima, distinguishing known zeros from defaults.
func _refresh_labels(summary: Dictionary, maxima: Dictionary, accepted: Dictionary) -> void:
	var size: Vector2i = summary["map_size"]
	map_label.text = (
		"Map size: %d x %d\n" \
		+ "Rooms to import: %d (special %d, secret %d, ordinary %d)"
	) % [
		size.x, size.y, int(summary["rooms"]), int(summary["special_rooms"]),
		int(summary["secret_rooms"]), int(summary["ordinary_rooms"])
	]
	properties_label.text = (
		"Confirmed connections: %d room pairs\n"
		+ "Confirmed barricades: %d room sides"
	) % [int(summary["connections"]), int(summary["barricades"])]
	
	var maximum_lines: PackedStringArray = PackedStringArray()
	maximum_lines.append("Secret-room maximum settings (Y):")
	for kind in RoomSecretType.ROOM_SECRET_TYPE_CREATE_ORDER:
		var room_type: RoomSecretType = GameData.room_secret_types.get_type(kind)
		var source: String = "from HUD/review" if accepted.has(kind) else "default zero"
		maximum_lines.append("%s: %d (%s)" % [
			room_type.get_display_name(), int(maxima[kind]), source
		])
	maximum_lines.append("Accepted maxima: %d; known Y=0: %d; defaulted types: %d; edited rows: %d." % [
		int(summary["hud_maxima_applied"]), int(summary["hud_known_zeros"]),
		int(summary["secret_types_defaulted_to_zero"]), int(summary["hud_edited"])
	])
	secret_maxima_label.text = "\n".join(maximum_lines)
	
	omissions_label.text = (
		"Not imported / unresolved:\n"
		+ "- %d uncertain occupancy cells; %d unseen cells\n"
		+ "- %d uncertain room identities (imported as ordinary rooms)\n"
		+ "- %d uncertain connections; %d uncertain barricade sides\n"
		+ "- %d incomplete HUD rows; %d complete HUD rows excluded"
	) % [
		int(summary["uncertain_cells_omitted"]), int(summary["unseen_cells_omitted"]),
		int(summary["uncertain_room_types"]),
		int(summary["uncertain_connections_omitted"]), int(summary["uncertain_barricades_omitted"]),
		int(summary["hud_unresolved"]), int(summary["hud_complete_rows_excluded"])
	]
	warning_label.text = (
		"Importing this screenshot will REPLACE the current map and all secret-room maximum settings. "
		+ "Types without an accepted HUD maximum will be set to zero. "
		+ "Unreadable HUD observations are not automatically recognized zeros. "
		+ "The current map has not been changed."
	)

#endregion
