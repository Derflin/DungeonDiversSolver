class_name Main
extends Node


var _confirmation_pending: bool = false


@onready var map_display: MapDisplay = $World/MapRoot/MapDisplay
@onready var map_manager_control: MapManagerControl = $HudLayer/HudRoot/MapManagerControl

@onready var confirmation_dialog: ModalConfirmationDialog = $HudLayer/HudRoot/ModalConfirmationDialog

@onready var screenshot_import_dialog: ScreenshotImportDialog = $HudLayer/HudRoot/ScreenshotImportDialog
@onready var map_parameters_control: MapParametersControl = $HudLayer/HudRoot/MapParametersControl

@onready var screenshot_import_controller: ScreenshotImportController = $Systems/ScreenshotImportController


#region Initialization

## Connects map-management requests to their corresponding handlers.
func _ready() -> void:
	# Connect the map reset and settings reset requests.al.
	map_manager_control.map_manager_reset_map_state_requested.connect(_on_map_manager_control_reset_map_state_requested)
	map_manager_control.map_manager_reset_map_settings_requested.connect(_on_map_manager_control_reset_map_settings_requested)
	
	# Connect the request to open the screenshot import workflow.
	map_manager_control.map_manager_import_screenshot_requested.connect(_on_map_manager_control_import_screenshot_requested)
	
	# Full-screen modal visibility controls the map-parameter help interaction.
	confirmation_dialog.visibility_changed.connect(_refresh_map_parameter_help_blocking)
	screenshot_import_dialog.visibility_changed.connect(_refresh_map_parameter_help_blocking)
	_refresh_map_parameter_help_blocking()

#endregion


#region Window Shortcut

## Handles keyboard shortcuts for toggling fullscreen and returning to windowed mode.
func _unhandled_key_input(event: InputEvent) -> void:
	# Filter out repeated input and active confirmation dialogs.
	if event.is_echo() or _confirmation_pending or screenshot_import_controller.is_dialog_open():
		return
	
	# Disable fullscreen keyboard shortcuts in web builds.
	if OS.has_feature("web"):
		return
	
	var window := get_window()
	var is_fullscreen := window.mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]
	
	# Toggle fullscreen mode.
	if event.is_action_pressed("toggle_fullscreen"):
		window.mode = Window.MODE_WINDOWED if is_fullscreen else Window.MODE_FULLSCREEN
		return
	
	# Exit fullscreen mode when the cancel shortcut is pressed.
	if event.is_action_pressed("ui_cancel") and is_fullscreen:
		window.mode = Window.MODE_WINDOWED
		get_viewport().set_input_as_handled()

#endregion


#region Modal Help Blocking

## Reconciles contextual-help blocking with the visible full-screen dialogs.
## The final visible blocker owns suppression, including during fade-out.
func _refresh_map_parameter_help_blocking() -> void:
	map_parameters_control.set_help_blocked(
		confirmation_dialog.visible or screenshot_import_dialog.visible
	)

#endregion


#region Screenshot Import

## Opens the screenshot import dialog when requested by the map manager.
func _on_map_manager_control_import_screenshot_requested() -> void:
	# Keep the confirmation and save-manager dialogs mutually exclusive with import.
	if _confirmation_pending or map_manager_control.save_manager_control.visible:
		return
	
	# Delegate screenshot input and preparation to the dedicated controller.
	screenshot_import_controller.open_dialog()

#endregion


#region Map Reset

## Handles opening up the confirmation dialog for the map state reset and then if confirmed also handles map state reset process.
## After confirmation calls appropriate function from the GameState autoloaded scene to trigger the map state reset.
func _on_map_manager_control_reset_map_state_requested() -> void:
	# Show user the confirmation dialog and await his response.
	var confirmed := await _request_confirmation(
		"Reset Map",
		"Do you want to reset the current map to a default empty state?",
		"Reset",
		"Cancel",
		true
	)
	
	# Filter out processing if the user didn't confirm the reset operation.
	if not confirmed:
		return
	
	# Clear the map display room editor menu if it's opened.
	map_display.hide_map_room_editor_menu()
	
	# Reset game map state.
	GameState.reset_map_state_to_default()


## Handles opening up the confirmation dialog for the map settings reset and then if confirmed also handles map settings reset process.
## After confirmation calls appropriate function from the GameSettings autoloaded scene to trigger the map settings reset.
func _on_map_manager_control_reset_map_settings_requested() -> void:
	# Show user the confirmation dialog and await his response.
	var confirmed := await _request_confirmation(
		"Reset Settings",
		"Do you want to reset the current settings to a default empty state?",
		"Reset",
		"Cancel",
		true
	)
	
	# Filter out processing if the user didn't confirm the reset operation.
	if not confirmed:
		return
	
	# Reset game map settings.
	GameSettings.reset_map_settings_to_default()

#endregion


#region Confirmation

## Checks if there aren't any other pending confirmation dialogs and creates a new one if that's case.
## All provided parameters are used as call parameters for requesting confirmation dialog.
func _request_confirmation(title: String, message: String, confirm_text: String = "Confirm", cancel_text: String = "Cancel", focus_cancel: bool = false) -> bool:
	# Filter out processing if there is already an existing confirmation pending.
	if _confirmation_pending:
		return false
	
	# Mark confirmation as currently pending.
	_confirmation_pending = true
	
	# Show user the confirmation dialog and await his response.
	var confirmed := await confirmation_dialog.request_confirmation(
		title,
		message,
		confirm_text,
		cancel_text,
		focus_cancel,
	)
	
	# Mark confirmation as no longer pending.
	_confirmation_pending = false
	
	return confirmed

#endregion
