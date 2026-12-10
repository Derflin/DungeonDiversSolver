class_name WindowShortcutController
extends Node


#region Window Shortcut

## Toggles desktop fullscreen before focused GUI controls consume the keyboard shortcut.
## [param event] is the incoming viewport input event.
func _input(event: InputEvent) -> void:
	# Leave browser fullscreen handling to the web page and its surrounding UI.
	if OS.has_feature("web"):
		return
	
	# Only process non-repeated presses of the project's existing fullscreen action.
	if not (event is InputEventKey):
		return
	if event.is_echo() or not event.is_action_pressed("toggle_fullscreen"):
		return
	
	# Preserve the same desktop window-mode behavior as the original Main handler.
	var window: Window = get_window()
	var is_fullscreen: bool = window.mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]
	window.mode = Window.MODE_WINDOWED if is_fullscreen else Window.MODE_FULLSCREEN
	
	# Do not pass this Alt+Enter press to dialogs, focused fields, or other handlers.
	get_viewport().set_input_as_handled()

#endregion
