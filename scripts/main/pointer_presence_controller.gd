class_name PointerPresenceController
extends Node


## Emitted when the physical pointer enters or leaves the application surface.
signal pointer_presence_changed(inside: bool)


var _pointer_inside: bool = true

# Browser callbacks are retained so JavaScriptBridge does not release them.
var _web_canvas: Variant = null
var _web_enter_callback: Variant = null
var _web_leave_callback: Variant = null


#region Initialization

## Tracks window mouse enter/exit and supplements them with browser canvas events.
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("pointer_presence_controller")
	get_window().mouse_entered.connect(_on_window_mouse_entered)
	get_window().mouse_exited.connect(_on_window_mouse_exited)
	
	# Browser canvas events provide a direct boundary signal in embedded websites.
	if OS.has_feature("web"):
		_connect_web_canvas_events()


## Detaches browser listeners when the owning application tree is destroyed.
func _exit_tree() -> void:
	if OS.has_feature("web") and _web_canvas != null:
		_web_canvas.removeEventListener("pointerenter", _web_enter_callback)
		_web_canvas.removeEventListener("pointerleave", _web_leave_callback)

#endregion


#region Pointer Presence

## Returns whether the pointer is currently within the application surface.
func is_pointer_inside() -> bool:
	return _pointer_inside


## Updates the shared state without emitting redundant notifications.
## [param inside] indicates whether the pointer is inside the game surface.
func _set_pointer_inside(inside: bool) -> void:
	if _pointer_inside == inside:
		return
	
	_pointer_inside = inside
	pointer_presence_changed.emit(inside)


## Receives the native window mouse-enter event.
func _on_window_mouse_entered() -> void:
	_set_pointer_inside(true)


## Receives the native window mouse-exit event.
func _on_window_mouse_exited() -> void:
	_set_pointer_inside(false)

#endregion


#region Web Canvas Events

## Subscribes to actual canvas boundaries without synthesizing pointer motion.
func _connect_web_canvas_events() -> void:
	var document_js: Variant = JavaScriptBridge.get_interface("document")
	if document_js == null:
		return
	
	_web_canvas = document_js.querySelector("canvas")
	if _web_canvas == null:
		push_warning("PointerPresenceController: web canvas was not found.")
		return
	
	_web_enter_callback = JavaScriptBridge.create_callback(_on_web_canvas_enter)
	_web_leave_callback = JavaScriptBridge.create_callback(_on_web_canvas_leave)
	_web_canvas.addEventListener("pointerenter", _web_enter_callback)
	_web_canvas.addEventListener("pointerleave", _web_leave_callback)


## Marks a browser canvas entry as valid pointer presence.
## [param _arguments] contains the JavaScript event arguments.
func _on_web_canvas_enter(_arguments: Array) -> void:
	_set_pointer_inside(true)


## Invalidates stale viewport coordinates after browser canvas exit.
## [param _arguments] contains the JavaScript event arguments.
func _on_web_canvas_leave(_arguments: Array) -> void:
	_set_pointer_inside(false)

#endregion
