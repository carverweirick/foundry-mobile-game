extends OverlayBase
class_name GoalsOverlay
## Goals and Daily orders (staging idle layer, docs/staging_plan.md M4).
## Goals are the career checklist - the next few unclaimed ones, with a
## Claim button once done. Daily orders are three small tasks a day; nothing
## is lost for a missed day. Opened from the Goals tile beside the Attention
## button.

@onready var content: VBoxContainer = %Content

const VISIBLE_GOALS: int = 4
const REFRESH_INTERVAL: float = 0.5

var _refresh_elapsed: float = 0.0
var _signature: String = ""
## {goal or order, bar, progress, claim}
var _rows: Array[Dictionary] = []


func _on_ready() -> void:
	content.add_theme_constant_override("separation", 4)
	Progression.goals_changed.connect(func(): _needs_rebuild())


func _on_open() -> void:
	_signature = ""
	_refresh()


func _process(delta: float) -> void:
	if not panel.visible:
		return
	_refresh_elapsed += delta
	if _refresh_elapsed < REFRESH_INTERVAL or _click_in_progress():
		return
	_refresh_elapsed = 0.0
	_refresh()


func _needs_rebuild() -> void:
	_signature = ""


func _shown_goals() -> Array:
	# Claimable first (whatever their order), then the next open ones.
	var out: Array = Progression.GOALS.filter(func(g): return Progression.goal_claimable(g))
	for goal in Progression.open_goals():
		if out.size() >= maxi(VISIBLE_GOALS, out.size()) and not out.has(goal):
			break
		if not out.has(goal):
			out.append(goal)
	return out


func _current_signature() -> String:
	var sig := ""
	for goal in _shown_goals():
		sig += "%s:%s," % [goal.id, Progression.goal_claimable(goal)]
	if Progression.is_unlocked("daily"):
		sig += Progression.daily_day
		for order in Progression.daily_orders:
			sig += "%s:%s:%s," % [order.id, order.claimed, Progression.daily_claimable(order)]
		sig += str(Progression.daily_bonus_claimed, Progression.daily_all_done())
	return sig


func _refresh() -> void:
	var sig := _current_signature()
	if sig != _signature:
		_signature = sig
		_rebuild()
	for row in _rows:
		_update_row(row)


func _rebuild() -> void:
	MenuLayout.clear(content)
	_rows.clear()
	var done := Progression.goals_claimed.size()
	content.add_child(UiKit.section("Goals", "st_check", "%d/%d" % [done, Progression.GOALS.size()]))
	var shown := _shown_goals()
	if shown.is_empty():
		content.add_child(_dim("Every goal is done - well run, boss."))
	for goal in shown:
		_add_row(goal, false)

	if Progression.is_unlocked("daily"):
		content.add_child(UiKit.section("Daily orders", "st_clock", Progression.daily_day))
		for order in Progression.daily_orders:
			_add_row(order, true)
		var bonus := UiKit.card("gold" if Progression.daily_all_done() and not Progression.daily_bonus_claimed else "card_border")
		content.add_child(bonus)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 4)
		bonus.add_child(line)
		line.add_child(UiKit.icon("gems"))
		var text := UiKit.label("All three today: +%d gems" % Progression.DAILY_ALL_DONE_GEMS, UiKit.FONT_BODY)
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		line.add_child(text)
		if Progression.daily_bonus_claimed:
			line.add_child(UiKit.pill("Claimed", "good"))
		else:
			var claim := UiKit.button("Claim", "", "primary")
			claim.disabled = not Progression.daily_all_done()
			claim.pressed.connect(func():
				Progression.claim_daily_bonus()
				_needs_rebuild())
			line.add_child(claim)
		content.add_child(_dim("New orders every day at midnight. Miss a day and nothing is lost - anything finished but unclaimed is paid automatically."))
	elif done < 6:
		content.add_child(_dim("Finish a couple of contracts to unlock Daily orders."))


func _dim(text: String) -> Label:
	var l := UiKit.label(text, UiKit.FONT_SMALL, "text_dim")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _add_row(item: Dictionary, daily: bool) -> void:
	var claimable := Progression.daily_claimable(item) if daily else Progression.goal_claimable(item)
	var card := UiKit.card("gold" if claimable else "card_border")
	content.add_child(card)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 2)
	card.add_child(body)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 4)
	body.add_child(head)
	var claimed: bool = daily and item.claimed
	head.add_child(UiKit.icon("st_check" if claimable or claimed else "st_hourglass"))
	var text := UiKit.label(item.text, UiKit.FONT_BODY, "text_dim" if claimed else "text")
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(text)

	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 4)
	body.add_child(foot)
	var bar := UiKit.bar("good" if claimable else "gold", 6)
	bar.custom_minimum_size = Vector2(90, 6)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	foot.add_child(bar)
	var progress := UiKit.label("", UiKit.FONT_SMALL, "text_dim")
	progress.custom_minimum_size = Vector2(54, 0)
	foot.add_child(progress)
	var reward := UiKit.label(_reward_text(item, daily), UiKit.FONT_SMALL, "gold")
	reward.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reward.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	foot.add_child(reward)
	var claim: Button = null
	if claimed:
		foot.add_child(UiKit.pill("Claimed", "good"))
	else:
		claim = UiKit.button("Claim", "", "primary")
		claim.visible = claimable
		claim.pressed.connect(func():
			if daily:
				Progression.claim_daily(item)
			else:
				Progression.claim_goal(item)
			Sfx.play("reward")
			_needs_rebuild())
		foot.add_child(claim)
	_rows.append({"item": item, "daily": daily, "bar": bar, "progress": progress})


func _reward_text(item: Dictionary, daily: bool) -> String:
	var gold: int = Progression.daily_reward_gold() if daily else int(item.get("gold", 0))
	var gems: int = Progression.DAILY_GEMS if daily else int(item.get("gems", 0))
	var parts: Array[String] = []
	if gold > 0:
		parts.append("+%dg" % gold)
	if gems > 0:
		parts.append("+%d gem%s" % [gems, "" if gems == 1 else "s"])
	return " ".join(parts)


func _update_row(row: Dictionary) -> void:
	var item: Dictionary = row.item
	var value: int = Progression.daily_progress(item) if row.daily else Progression.goal_progress(item)
	var target: int = int(item.target)
	row.bar.value = float(value) / maxf(target, 1.0)
	row.progress.text = "%s/%s" % [_short(value), _short(target)]


static func _short(n: int) -> String:
	if n >= 10000:
		return "%dk" % (n / 1000)
	return str(n)
