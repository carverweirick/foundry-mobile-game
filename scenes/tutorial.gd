class_name Tutorial
extends CanvasLayer
## The founder handoff (design doc Section 1): Ellis Vance, who built the
## shop, walks the new owner through one zero-risk part, carries it the rest of
## the way while the player follows its Traveler Card, then retires and leaves
## hiring a crew to them. A coach bubble along the bottom of the screen says
## what to do next and a gold outline pulses on what to tap; every step can be
## skipped. Progress is saved (Progression.tutorial_step / tutorial_done) and a
## save from before the tutorial existed counts as done.

const COACH_HEIGHT: float = 48.0
const PULSE_SPEED: float = 5.0

## Each step: id, coach text (modal steps build their own dialogue).
const STEPS: Array[Dictionary] = [
	{"id": "intro", "modal": true},
	{"id": "open_contracts", "text": "Customers send us work as contracts. Tap Contracts."},
	{"id": "accept", "text": "Tap an offer to see it, then Accept. Simple, familiar work is the best start."},
	{"id": "trial", "text": "We learn a new part with a trial, poured in reclaimed metal so mistakes are cheap. Tap Trial on the Active tab."},
	{"id": "printer", "text": "Now close the menu and tap the printer in the Print Room."},
	{"id": "start", "text": "Tap Start print. The printer builds the wax-like pattern we cast around."},
	{"id": "wait", "text": "Printing takes under a minute. The bar under the printer shows the time left."},
	{"id": "collect", "text": "It's done. Open the printer and tap Collect to take the part off."},
	{"id": "send", "text": "Collected parts wait in Transfer. Tap Board, then Send the part to Clean."},
	{"id": "founder", "modal": true},
	{"id": "watch", "text": "I'm carrying part #%d through the shop. While you wait, queue two more trials: three teach us a part."},
	{"id": "retire", "modal": true},
	{"id": "hire", "text": "Tap Team to hire your first Technician."},
	{"id": "goals", "modal": true},
]

var main: Node
var _coach: PanelContainer
var _coach_label: Label
var _coach_card_button: Button
var _highlight: Control
var _modal: ModalPanel = null
var _step_started := -1
var _pulse_time: float = 0.0
var _trial_scroll_frames := 0
var _team_was_open := false


func _init() -> void:
	layer = 5


func _ready() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_highlight = Control.new()
	_highlight.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_highlight.draw.connect(_draw_highlight)
	root.add_child(_highlight)
	_build_coach(root)
	main.hud.layout_changed.connect(_layout_coach)
	main.hud.set_bottom_reserve(COACH_HEIGHT)
	_layout_coach()


func _build_coach(root: Control) -> void:
	_coach = UiKit.card("gold")
	_coach.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(_coach)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_coach.add_child(row)
	var face := Portraits.view(Portraits.make(GameData.FOUNDER_NAME, Portraits.Style.SPECIALIST), 32)
	face.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(face)
	_coach_label = UiKit.label("", UiKit.FONT_SMALL)
	_coach_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_coach_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_coach_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_coach_label)
	var side := VBoxContainer.new()
	side.add_theme_constant_override("separation", 2)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(side)
	_coach_card_button = UiKit.button("Card", "", "primary")
	_coach_card_button.tooltip_text = "Open the part's Traveler Card"
	_coach_card_button.pressed.connect(_open_safe_part_card)
	side.add_child(_coach_card_button)
	var skip := UiKit.button("Skip", "", "neutral")
	skip.tooltip_text = "Skip the tutorial (tap twice)"
	skip.pressed.connect(func() -> void:
		# Two taps, so a stray touch on the bubble can't end it.
		if skip.text == "Sure?":
			skip_tutorial()
			return
		skip.text = "Sure?"
		get_tree().create_timer(3.0).timeout.connect(func() -> void:
			if is_instance_valid(skip):
				skip.text = "Skip"))
	side.add_child(skip)
	ThemeManager.apply_theme_to(_coach)


func _layout_coach() -> void:
	var rect: Rect2 = main.hud.coach_rect
	_coach.position = rect.position
	_coach.size = rect.size
	_coach.custom_minimum_size = rect.size


func _process(delta: float) -> void:
	if Progression.tutorial_done:
		_teardown()
		return
	var index := Progression.tutorial_step
	if index >= STEPS.size():
		finish()
		return
	var step: Dictionary = STEPS[index]
	if _step_started != index:
		_step_started = index
		_enter(step.id)
	if step.get("modal", false):
		_coach.visible = false
	else:
		_coach.visible = true
		var text: String = step.text
		if "%d" in text:
			var part := safe_part()
			text = text % (part.part_id if part != null else 0)
		if step.id == "hire":
			text = _hire_text()
		_coach_label.text = text
		_coach_card_button.visible = safe_part() != null and index >= _index_of("watch")
		if step.id == "hire":
			_watch_team_open()
		if _is_done(step.id):
			advance()
	_pulse_time += delta
	_highlight.queue_redraw()


## Team > Hire during the "hire" step: on each open, show the Hire tab with
## the starter Technician on top - once, so the player can then switch tabs
## and scroll freely. Runs here, not in the outline's draw callback.
func _watch_team_open() -> void:
	var open: bool = main.staff_overlay.panel.visible
	if open and not _team_was_open:
		main.staff_overlay.tabs.current_tab = StaffOverlay.TAB_HIRE
		# Rows are built by a deferred refresh after opening.
		main.staff_overlay.reveal_starter_hire.call_deferred()
	_team_was_open = open


func _hire_text() -> String:
	var team: StaffOverlay = main.staff_overlay
	if not team.panel.visible:
		return STEPS[_index_of("hire")].text
	if team.tabs.current_tab != StaffOverlay.TAB_HIRE:
		return "Your first Technician is on the Hire tab."
	if team.starter_hire_row() == null:
		if team.refresh_applicants_button() != null and not team.refresh_applicants_button().disabled:
			return "No Technician you can afford in this group. Refresh applicants, or wait for new ones."
		return "No Technician you can afford yet. Earn gold from your contract, or wait for new applicants below."
	return "Hire the outlined Technician. Technicians carry parts between stations; Engineers don't."


func advance() -> void:
	Progression.tutorial_step += 1


func skip_tutorial() -> void:
	finish()


func finish() -> void:
	Progression.finish_tutorial()
	_teardown()


func _teardown() -> void:
	if _modal != null and is_instance_valid(_modal):
		_modal.queue_free()
	main.hud.set_bottom_reserve(0.0)
	queue_free()


func _index_of(id: String) -> int:
	for i in STEPS.size():
		if STEPS[i].id == id:
			return i
	return -1


# --- The tutorial part ----------------------------------------------------------

func safe_part() -> Part:
	for part: Part in GameData.active_parts:
		if part.part_id == Progression.tutorial_safe_part_id:
			return part
	return null


func _printer() -> Station:
	return GameData.station_by_id.get("printing_1")


func _part_at_printer(part: Part) -> bool:
	return part != null and part.current_station_index == 0 and not GameData.held_parts.has(part)


# --- Steps ------------------------------------------------------------------------

func _enter(id: String) -> void:
	match id:
		"intro":
			_show_dialogue("Welcome to Rangeview Foundry", [
				"I'm %s. I started this shop thirty years ago, and as of today it's yours." % GameData.FOUNDER_NAME,
				"We make metal parts by investment casting: print a pattern, coat it in a ceramic shell, burn the pattern out, pour metal in, break the shell off.",
				"Let's make one part together before I hand over the keys.",
			], "Show me")
		"accept":
			if main.contracts_overlay.panel.visible:
				main.contracts_overlay.tabs.current_tab = ContractsOverlay.TAB_OFFERS
		"trial":
			main.contracts_overlay.tabs.current_tab = ContractsOverlay.TAB_ACTIVE
		"printer":
			var printer := _printer()
			if printer != null and not main.contracts_overlay.panel.visible and not main.station_detail_menu.panel.visible:
				main._focus_station(printer, false)
		"founder":
			GameData.add_founder()
			main._sync_technician_sprites()
			_show_dialogue("That's the job", [
				"Every part visits fourteen stations on its way to the customer. When nobody works a station, you move parts by hand like that.",
				"I'll carry this one the rest of the way. Its Traveler Card shows where it is and what comes next.",
			], "Show the card", _open_safe_part_card)
		"retire":
			_show_dialogue("Our first part", [
				"That trial taught us the part. Familiarity is how well the shop knows a part: production unlocks at 60%, and the better we know it, the fewer defects.",
				"That's my last part. Hire a crew to keep the line moving - a technician carries parts between stations so you don't have to.",
			], "Thanks, Ellis", Callable(), true)
		"goals":
			_show_dialogue("Over to you", [
				"The To do tile in the corner jumps to whatever needs you. Goals, next to it, lists what to aim for next and pays out when you get there.",
				"When you leave, the shop keeps working for a while, and a night shift keeps earning after that. Good luck.",
			], "Start")


func _is_done(id: String) -> bool:
	var part := safe_part()
	match id:
		"open_contracts":
			return main.contracts_overlay.panel.visible or not GameData.get_active_contracts().is_empty()
		"accept":
			return not GameData.get_active_contracts().is_empty()
		"trial":
			return not GameData.print_orders.is_empty() or part != null
		"printer":
			return part != null or (main.station_detail_menu.panel.visible and main.station_detail_menu._station == _printer())
		"start":
			return part != null
		"wait":
			return part == null or not _part_at_printer(part) or part.status == Part.Status.READY_TO_ROUTE
		"collect":
			return part == null or not _part_at_printer(part)
		"send":
			if main.board_overlay.panel.visible and main.board_overlay.tabs.current_tab != BoardOverlay.TAB_TRANSFER and part != null and GameData.held_parts.has(part):
				main.board_overlay.open_transfer_tab()
			return part == null or (part.current_station_index >= 1 and not GameData.held_parts.has(part))
		"watch":
			return part == null
		"hire":
			return Progression.has_floor_crew()
	return false


## The screen rect to outline for the current step, or an empty Rect2.
func _target_rect() -> Rect2:
	if Progression.tutorial_step >= STEPS.size():
		return Rect2()
	var id: String = STEPS[Progression.tutorial_step].id
	match id:
		"trial":
			if main.contracts_overlay.panel.visible:
				if main.contracts_overlay.tabs.current_tab != ContractsOverlay.TAB_ACTIVE:
					return Rect2()
				# Scroll it into view at first; after that the player may scroll freely.
				# Layout settles over a few frames after the tab switch.
				var button: Button = main.contracts_overlay.reveal_first_trial_button(_trial_scroll_frames < 20)
				if button != null and button.is_visible_in_tree():
					_trial_scroll_frames += 1
				return _button_rect(button)
			return _button_rect(main.contracts_overlay.rail_button)
		"open_contracts", "accept":
			if main.contracts_overlay.panel.visible:
				return Rect2()
			return _button_rect(main.contracts_overlay.rail_button)
		"printer", "wait":
			if main.station_detail_menu.panel.visible or main.contracts_overlay.panel.visible:
				return Rect2()
			return _station_rect(_printer())
		"collect":
			if main.station_detail_menu.panel.visible:
				return Rect2()
			return _station_rect(_printer())
		"send":
			if main.board_overlay.panel.visible:
				return Rect2()
			return _button_rect(main.board_overlay.rail_button)
		"hire":
			var team: StaffOverlay = main.staff_overlay
			if team.panel.visible:
				if team.tabs.current_tab != StaffOverlay.TAB_HIRE:
					return Rect2()
				if team.starter_hire_row() == null:
					var refresh := team.refresh_applicants_button()
					return _button_rect(refresh) if refresh != null and not refresh.disabled else Rect2()
				return team.starter_hire_rect()
			return _button_rect(main.staff_overlay.rail_button)
	return Rect2()


func _button_rect(button: Control) -> Rect2:
	if button == null or not button.is_visible_in_tree():
		return Rect2()
	return button.get_global_rect()


func _station_rect(station: Station) -> Rect2:
	if station == null:
		return Rect2()
	var local := station.get_sprite_rect()
	var xform: Transform2D = station.get_viewport().get_canvas_transform() * station.get_global_transform()
	var a := xform * local.position
	var b := xform * local.end
	return Rect2(a, b - a).abs()


func _draw_highlight() -> void:
	var rect := _target_rect()
	if rect.size == Vector2.ZERO:
		return
	var pulse := 0.5 + 0.5 * sin(_pulse_time * PULSE_SPEED)
	var color := UiKit.c("gold")
	color.a = 0.45 + 0.55 * pulse
	_highlight.draw_rect(rect.grow(2.0 + 3.0 * pulse), color, false, 3.0)


# --- Dialogue ---------------------------------------------------------------------

func _show_dialogue(heading: String, paragraphs: Array, ok_text: String, on_ok: Callable = Callable(), remove_founder: bool = false) -> void:
	if _modal != null and is_instance_valid(_modal):
		_modal.queue_free()
	_modal = ModalPanel.new("gold")
	main.add_child(_modal)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	_modal.body.add_child(head)
	head.add_child(Portraits.view(Portraits.make(GameData.FOUNDER_NAME, Portraits.Style.SPECIALIST), 40))
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", 0)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(names)
	names.add_child(UiKit.label(heading, UiKit.FONT_TITLE, "gold"))
	names.add_child(UiKit.label("%s, founder" % GameData.FOUNDER_NAME, UiKit.FONT_SMALL, "text_dim"))
	for paragraph: String in paragraphs:
		var label := _modal.text(paragraph)
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var row := _modal.buttons()
	var ok := UiKit.button(ok_text, "", "primary")
	ok.pressed.connect(func() -> void:
		_modal.close()
		_modal = null
		if remove_founder:
			var founder := GameData.founder()
			if founder != null:
				GameData.remove_technician(founder)
				main._sync_technician_sprites()
		advance()
		if Progression.tutorial_step >= STEPS.size():
			finish()
		if on_ok.is_valid():
			on_ok.call())
	row.add_child(ok)
	if Progression.tutorial_step == 0:
		var skip := UiKit.button("Skip tutorial")
		skip.pressed.connect(func() -> void:
			_modal.close()
			_modal = null
			skip_tutorial())
		row.add_child(skip)
	_modal.relayout()


func _open_safe_part_card() -> void:
	var part := safe_part()
	if part != null:
		TravelerCard.open(part, main)
