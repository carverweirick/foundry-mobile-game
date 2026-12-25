class_name RecapScreen
extends ModalPanel
## "While you were away": shown when the game opens after a real absence.
## First a progress bar while SaveManager fast-forwards the shop, then what
## happened - the stepped hour on the floor and the night shift - and a
## Collect button that pays the night shift (Progression.collect_night_shift()).

## Absences shorter than this catch up silently.
const MIN_AWAY_SECONDS: float = 120.0

var _away: float = 0.0
var _progress: ProgressBar
var _progress_label: Label


func _init() -> void:
	super._init("gold")


func start(away_seconds: float) -> void:
	_away = away_seconds
	title("Welcome back", "st_clock")
	text("You were away %s. Catching up on the shop..." % format_duration(away_seconds), UiKit.FONT_BODY, "text_dim")
	_progress = UiKit.bar("gold", 8)
	body.add_child(_progress)
	_progress_label = text("", UiKit.FONT_SMALL, "text_dim")
	SaveManager.offline_catchup_finished.connect(_on_finished, CONNECT_ONE_SHOT)
	relayout()


func _process(_delta: float) -> void:
	if _progress != null and is_instance_valid(_progress):
		_progress.value = SaveManager.catchup_progress()
		_progress_label.text = "%d%%" % roundi(SaveManager.catchup_progress() * 100.0)


func _on_finished(away: float, simulated: float, summary: Dictionary) -> void:
	MenuLayout.clear(body)
	_progress = null
	title("While you were away", "st_clock")
	text("Gone %s." % format_duration(away), UiKit.FONT_BODY, "text_dim")

	body.add_child(UiKit.section("On the floor - %s" % format_duration(simulated), "room_print"))
	var floor_grid := stat_grid()
	grid_stat(floor_grid, "Shipped", "%d" % summary.get("parts_shipped", 0), "text", "act_send")
	grid_stat(floor_grid, "Sales", "+%dg" % summary.get("sales_gold", 0), "good", "gold")
	grid_stat(floor_grid, "Contracts", "%d done" % summary.get("contracts_done", 0), "good" if summary.get("contracts_done", 0) > 0 else "text_dim", "contracts")
	var rep: int = summary.get("reputation_change", 0)
	grid_stat(floor_grid, "Reputation", "%+d" % rep, "good" if rep > 0 else ("bad" if rep < 0 else "text_dim"), "reputation")
	grid_stat(floor_grid, "Factory EXP", "+%d" % summary.get("factory_exp", 0), "info", "factory")

	var night: Dictionary = summary.get("night_shift", {})
	var pending: Dictionary = Progression.pending_night_shift
	if not night.is_empty() and float(night.get("seconds", 0.0)) > 0.0:
		body.add_child(UiKit.section("Night shift - %s at %d%%" % [format_duration(night.seconds), roundi(Progression.night_shift_rate() * 100.0)], "badge_running"))
		var night_grid := stat_grid()
		grid_stat(night_grid, "Repeat work", "%d parts" % night.get("parts", 0), "text", "act_queue")
		grid_stat(night_grid, "Gold", "+%dg" % night.get("gold", 0), "good", "gold")
		grid_stat(night_grid, "Factory EXP", "+%d" % night.get("exp", 0), "info", "factory")
		if Progression.mastery_multiplier() > 1.0:
			grid_stat(night_grid, "Mastery", "x%.1f" % Progression.mastery_multiplier(), "gold", "st_check")
	elif away > simulated + 60.0 and summary.get("night_shift_blocker", "") != "":
		body.add_child(UiKit.section("Night shift", "badge_running"))
		text(summary.night_shift_blocker, UiKit.FONT_SMALL, "warn")
	if float(summary.get("unpaid_seconds", 0.0)) > 60.0:
		# One number for the whole covered stretch (floor + night shift add up
		# to it); "night shift covers 2h" beside a "Night shift - 1h" header
		# read as two times that disagreed.
		text("The shop works your first %s away; the last %s went unworked. More hours: Factory > Growth." % [
			format_duration(maxf(summary.window_seconds, simulated)), format_duration(summary.unpaid_seconds)], UiKit.FONT_SMALL, "text_dim")

	var nudges: Array[String] = []
	if summary.get("defects_now", 0) > 0:
		nudges.append("%d defective part%s wait for you on the NC shelf." % [summary.defects_now, "" if summary.defects_now == 1 else "s"])
	if summary.get("free_slots", 0) > 0 and summary.get("offers_now", 0) > 0 and not Progression.sales_rep_active():
		nudges.append("%d contract slot%s free - new offers are waiting." % [summary.free_slots, "" if summary.free_slots == 1 else "s"])
	for n in nudges:
		text(n, UiKit.FONT_SMALL, "warn")

	var row := buttons()
	var gold := int(pending.get("gold", 0))
	# Floor sales are already in your gold; only the night shift waits here.
	var collect := UiKit.button("Collect night shift +%dg" % gold if gold > 0 else "Back to the shop", "gold" if gold > 0 else "", "primary")
	collect.pressed.connect(_on_collect)
	row.add_child(collect)
	relayout()


func _on_collect() -> void:
	Progression.collect_night_shift()
	close()


static func format_duration(seconds: float) -> String:
	var minutes := roundi(seconds / 60.0)
	if minutes < 60:
		return "%dm" % maxi(minutes, 1)
	var hours := minutes / 60
	if hours < 24:
		return "%dh %02dm" % [hours, minutes % 60]
	return "%dd %dh" % [hours / 24, hours % 24]
