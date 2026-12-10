class_name ModalConfirmationDialog
extends Control


signal decision_made(confirmed: bool)


@export_group("Display Transitions", "transition_display_")
@export_range(0.01, 0.50, 0.01) var transition_display_fade_in_duration: float = 0.30
@export_range(0.01, 0.50, 0.01) var transition_display_fade_out_duration: float = 0.27


# One active request owns the modal until its fade-out finishes.
var _request_active: bool = false
# A decision is accepted only after opening finishes and before closing starts.
var _accepting_decision: bool = false
var _display_transition_tween: Tween = null


@onready var title_label: Label = $CenterContainer/DialogPanel/MarginContainer/ContentsContainer/TitleLabel
@onready var message_label: Label = $CenterContainer/DialogPanel/MarginContainer/ContentsContainer/MessageLabel
@onready var cancel_button: Button = $CenterContainer/DialogPanel/MarginContainer/ContentsContainer/Buttons/CancelButton
@onready var confirm_button: Button = $CenterContainer/DialogPanel/MarginContainer/ContentsContainer/Buttons/ConfirmButton


## Initializes confirmation actions and the hidden dialog's resting opacity.
func _ready() -> void:
	cancel_button.pressed.connect(_on_cancel_pressed)
	confirm_button.pressed.connect(_on_confirm_pressed)
	_set_display_alpha(1.0)


## Handles the cancel shortcut while the confirmation dialog owns the screen.
## [param event] is an unhandled input event from the current viewport.
func _unhandled_key_input(event: InputEvent) -> void:
	# Do not intercept shortcuts when the modal is hidden.
	if not is_visible_in_tree():
		return
	
	# Ignore unrelated or repeated keyboard input.
	if not event.is_action_pressed("ui_cancel") or event.is_echo():
		return
	
	# Consume Escape throughout the fade so it cannot reach controls behind the modal.
	get_viewport().set_input_as_handled()
	if not _accepting_decision:
		return
	
	_on_cancel_pressed()


## Opens and closes a modal confirmation using the shared fade style.
## [param title] is the dialog heading.
## [param message] is the confirmation question or warning.
## [param confirm_text] is the label for the affirmative action.
## [param cancel_text] is the label for the negative action.
## [param focus_cancel] chooses the initially focused button after opening.
## Returns the accepted decision only after the closing fade has completed.
func request_confirmation(title: String, message: String, confirm_text: String = "Confirm", cancel_text: String = "Cancel", focus_cancel: bool = false) -> bool:
	# Reject overlapping calls; callers normally protect their own confirmation requests.
	if _request_active:
		push_warning("A modal confirmation request is already active.")
		return false
	
	_request_active = true
	_accepting_decision = false
	
	# Populate the dialog before making it visible.
	title_label.text = title
	message_label.text = message
	confirm_button.text = confirm_text
	cancel_button.text = cancel_text
	cancel_button.disabled = true
	confirm_button.disabled = true
	
	# Release focus from the previous screen until the dialog is ready for input.
	var previous_focus: Control = get_viewport().gui_get_focus_owner()
	if previous_focus != null:
		previous_focus.release_focus()
	
	# Show the blocker immediately, but fade its panel and backdrop into view.
	_set_display_alpha(0.0)
	visible = true
	await _fade_display_to(1.0, transition_display_fade_in_duration)
	
	# Only the fully opened modal can accept a user decision.
	cancel_button.disabled = false
	confirm_button.disabled = false
	_accepting_decision = true
	if focus_cancel:
		cancel_button.grab_focus()
	else:
		confirm_button.grab_focus()
	
	# The first accepted decision disables both actions before emitting this signal.
	var confirmed: bool = await decision_made
	
	# Keep the blocker visible while fading out to preserve modal input suppression.
	await _fade_display_to(0.0, transition_display_fade_out_duration)
	visible = false
	_set_display_alpha(1.0)
	
	# Reset the request state only after the modal is completely hidden.
	_request_active = false
	return confirmed


## Submits an affirmative response when the modal is ready to accept it.
func _on_confirm_pressed() -> void:
	_submit_decision(true)


## Submits a negative response when the modal is ready to accept it.
func _on_cancel_pressed() -> void:
	_submit_decision(false)


## Accepts the first valid button/shortcut decision and prevents repeat submissions.
## [param confirmed] determines the bool response sent to the waiting caller.
func _submit_decision(confirmed: bool) -> void:
	if not _request_active or not _accepting_decision:
		return
	
	_accepting_decision = false
	cancel_button.disabled = true
	confirm_button.disabled = true
	decision_made.emit(confirmed)


## Changes the root opacity while preserving its existing tint.
## [param alpha] is the desired opacity in the zero-to-one range.
func _set_display_alpha(alpha: float) -> void:
	var display_color: Color = modulate
	display_color.a = clampf(alpha, 0.0, 1.0)
	modulate = display_color


## Fades the entire modal to [param target_alpha] over [param duration] seconds.
## The tween runs even when another UI has paused the scene tree.
func _fade_display_to(target_alpha: float, duration: float) -> void:
	# Ensure this dialog never owns two competing display tweens.
	if _display_transition_tween != null and _display_transition_tween.is_valid():
		_display_transition_tween.kill()
	_display_transition_tween = null
	
	if is_equal_approx(modulate.a, target_alpha):
		return
	
	# Match the Save Manager transition shape and permit animation while paused.
	var tween: Tween = create_tween()
	_display_transition_tween = tween
	tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tween.set_trans(Tween.TRANS_QUAD)
	tween.set_ease(Tween.EASE_OUT)
	tween.tween_property(self, "modulate:a", target_alpha, duration)
	await tween.finished
	
	if _display_transition_tween == tween:
		_display_transition_tween = null
