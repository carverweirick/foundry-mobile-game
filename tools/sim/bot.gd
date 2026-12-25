extends RefCounted
## Playthrough bot (design doc Sections 29/31.6). Steps GameData.simulate()
## directly and plays one of four styles, then prints a JSON result line.
## Loaded by run_bot.gd at runtime, after the autoloads exist.

const STEP := 0.25
const STEPS_PER_FRAME := 480 # two simulated minutes per engine frame
const DECIDE_EVERY := 4 # one decision pass per simulated second

var tree: SceneTree
var main: Node
var style := "tech1"
var minutes := 90.0
var seed_value := 1
var elapsed := 0.0
var _step_count := 0
var away_test := 0.0 # >0: after `minutes` of play, run an offline catch-up of this many seconds
var dump := false
var save_away := 0.0 # >0: save at the end, stamped this many seconds in the past
var tut_broke := false # tutorial style: zero the gold at the hire step (fallback check)

var metrics := {
	"first_production_min": -1.0,
	"first_contract_min": -1.0,
	"contracts_done": 0,
	"decisions": 0,
	"purchases": [],
}
var _done_contract_ids := {}
var _flagged_seen := {}


func setup(p_tree: SceneTree, p_main: Node, args: Dictionary) -> void:
	tree = p_tree
	main = p_main
	style = args.get("style", "tech1")
	minutes = float(args.get("minutes", "90"))
	seed_value = int(args.get("seed", "1"))
	away_test = float(args.get("away", "0"))
	dump = args.get("dump", "0") == "1"
	save_away = float(args.get("save_away", "0"))
	tut_broke = args.get("tut_broke", "0") == "1"
	seed(seed_value)


## Returns true when the run is over.
func step_frame() -> bool:
	if _step_count == 0:
		_begin()
	if style == "tutorial" and not Progression.tutorial_done:
		return _tutorial_frame()
	GameData.debug_sim_speed = 0.0
	GameData.is_catching_up = true
	for i in STEPS_PER_FRAME:
		if elapsed >= minutes * 60.0:
			break
		if _step_count % DECIDE_EVERY == 0:
			_decide()
		GameData.simulate(STEP)
		elapsed += STEP
		_step_count += 1
	GameData.is_catching_up = false
	_track()
	if elapsed >= minutes * 60.0:
		_finish()
		return true
	return false


func _begin() -> void:
	seed(seed_value)
	_step_count = 1
	if style != "tutorial":
		Progression.tutorial_done = true
	if style in ["tech1", "team", "grow", "idle"]:
		_hire(false)
	if style in ["team", "grow", "idle"]:
		_hire(true)
	if GameData.has_method("bot_begin_hook"):
		GameData.bot_begin_hook(style)


# --- Tutorial style: plays the founder tutorial through its own UI hooks, a
# few simulated seconds per frame so the Tutorial node sees every step, then
# carries on as tech1.

const TUTORIAL_STEPS_PER_FRAME := 8 # 2 simulated seconds
const TUTORIAL_TIMEOUT_MIN := 45.0
var _tut_acted := -1
var _tut_card_checked := false
var _tut_hire_frames := 0


func _tutorial_frame() -> bool:
	var tutorial: Tutorial = main.tutorial
	if tutorial == null or not is_instance_valid(tutorial):
		metrics["tutorial_error"] = "no tutorial node"
		Progression.tutorial_done = true
		return false
	var index := Progression.tutorial_step
	if index < Tutorial.STEPS.size():
		var id: String = Tutorial.STEPS[index].id
		if not metrics.has("tutorial_steps"):
			metrics["tutorial_steps"] = {}
		if not metrics.tutorial_steps.has(id):
			metrics.tutorial_steps[id] = snappedf(elapsed / 60.0, 0.1)
		if _tut_acted != index and tutorial._step_started == index:
			_tut_acted = index
			_tutorial_act(tutorial, id)
		elif Tutorial.STEPS[index].get("modal", false):
			_press_modal(tutorial) # the modal may appear a frame late
		elif id == "hire" and _tut_acted == index:
			_tutorial_hire_frame(tutorial)
	var part := tutorial.safe_part()
	if part != null and part.is_defective:
		metrics["tutorial_safe_part_defective"] = true
	if GameData.founder() != null:
		metrics["founder_seen"] = true
	if tut_broke and index < Tutorial.STEPS.size() and Tutorial.STEPS[index].id == "hire" and not metrics.has("tutorial_broke_applied"):
		metrics["tutorial_broke_applied"] = true
		GameData.currency = 0
		GameData.currency_changed.emit(0)
	if elapsed / 60.0 > TUTORIAL_TIMEOUT_MIN:
		metrics["tutorial_error"] = "timed out at step %d" % index
		tutorial.skip_tutorial()
	GameData.debug_sim_speed = 0.0
	GameData.is_catching_up = true
	for i in TUTORIAL_STEPS_PER_FRAME:
		GameData.simulate(STEP)
		elapsed += STEP
		_step_count += 1
	GameData.is_catching_up = false
	_track()
	if Progression.tutorial_done:
		metrics["tutorial_done_min"] = snappedf(elapsed / 60.0, 0.1)
		metrics["founder_after"] = GameData.founder() != null
		metrics["technicians_after"] = GameData.technicians.size()
	if elapsed >= minutes * 60.0:
		_finish()
		return true
	return false


func _tutorial_act(tutorial: Tutorial, id: String) -> void:
	var printer: Station = GameData.station_by_id.get("printing_1")
	match id:
		"intro", "founder", "retire", "goals":
			_press_modal(tutorial)
		"open_contracts":
			main.contracts_overlay.toggle()
		"accept":
			for offer in GameData.contract_offers:
				if GameData.offer_blocker(offer) == "" and GameData.accept_contract_offer(offer):
					break
		"trial":
			var contract: Contract = GameData.get_active_contracts()[0]
			GameData.queue_print_orders(contract, 0, true, 1)
			main.contracts_overlay.close()
		"printer":
			main._focus_station(printer, true)
		"start":
			printer.queue_new_part()
			main.station_detail_menu.close()
		"collect":
			printer.collect_ready_part()
		"send":
			main.board_overlay.toggle()
			for part in GameData.held_parts.duplicate():
				var target: Station = GameData.station_by_id.get(GameData.next_station_id_for(part))
				if target != null and target.can_accept_part():
					GameData.release_held_part(part)
					target.receive_part(part)
			main.board_overlay.close()
		"watch":
			var contract: Contract = GameData.get_active_contracts()[0]
			GameData.queue_print_orders(contract, 0, true, 2)
		"hire":
			# Through the UI, as a player would: open Team on another tab,
			# then _tutorial_hire_frame() presses whatever the outline shows.
			main.staff_overlay.toggle()
			_tut_hire_frames = 0


## One frame of the hire step: checks the tutorial can't pin the player to
## the Hire tab, then presses the button the outline sits on.
func _tutorial_hire_frame(tutorial: Tutorial) -> void:
	var team: StaffOverlay = main.staff_overlay
	_tut_hire_frames += 1
	if _tut_hire_frames == 3:
		team.tabs.current_tab = StaffOverlay.TAB_ROSTER
	elif _tut_hire_frames == 5:
		metrics["tutorial_hire_tab_stays"] = team.tabs.current_tab == StaffOverlay.TAB_ROSTER
		metrics["tutorial_hire_text_other_tab"] = tutorial._coach_label.text
		team.tabs.current_tab = StaffOverlay.TAB_HIRE
	elif _tut_hire_frames >= 8:
		var rect := tutorial._target_rect()
		metrics["tutorial_hire_text"] = tutorial._coach_label.text
		if rect.size == Vector2.ZERO:
			return
		for node in team.hire_content.find_children("*", "Button", true, false):
			var button := node as Button
			if button.is_visible_in_tree() and button.get_global_rect() == rect and not button.disabled:
				var engineers_before := GameData.technicians.filter(func(t): return t.is_engineer).size()
				button.pressed.emit()
				metrics["tutorial_hire_via_outline"] = Progression.has_floor_crew()
				metrics["tutorial_hire_was_engineer"] = GameData.technicians.filter(func(t): return t.is_engineer).size() > engineers_before
				team.close()
				return


func _press_modal(tutorial: Tutorial) -> void:
	var modal = tutorial._modal
	if modal == null or not is_instance_valid(modal):
		return
	for node in modal.find_children("*", "Button", true, false):
		var button := node as Button
		if button.text != "Skip tutorial":
			button.pressed.emit()
			break
	# "Show the card" opens the part's Traveler Card - check it built, close it.
	if not _tut_card_checked:
		for child in main.get_children():
			if child is TravelerCard:
				_tut_card_checked = true
				metrics["traveler_card"] = (child as TravelerCard)._where_label.text
				child.close()


func _hire(engineer: bool) -> bool:
	var best: Technician = null
	for a in GameData.applicant_pool:
		if a.is_engineer != engineer or not GameData.can_afford_with_gems(a.hire_cost):
			continue
		if best == null or a.hire_cost < best.hire_cost:
			best = a
	if best == null:
		return false
	if GameData.hire_applicant(best):
		metrics.purchases.append("%s@%d" % ["eng" if engineer else "tech", int(elapsed / 60.0)])
		return true
	return false


func _claim_rewards() -> void:
	for goal in Progression.GOALS:
		if Progression.claim_goal(goal):
			metrics["goals_claimed"] = metrics.get("goals_claimed", 0) + 1
			if not metrics.has("goal_times"):
				metrics["goal_times"] = {}
			metrics.goal_times[goal.id] = int(elapsed / 60.0)
	for order in Progression.daily_orders:
		if Progression.claim_daily(order):
			metrics["daily_claimed"] = metrics.get("daily_claimed", 0) + 1
	Progression.claim_daily_bonus()


func _decide() -> void:
	if _step_count % (DECIDE_EVERY * 30) == 0:
		_claim_rewards()
		for id in Progression.unlocked:
			if not metrics.has("unlock_times"):
				metrics["unlock_times"] = {}
			if not metrics.unlock_times.has(id):
				metrics.unlock_times[id] = int(elapsed / 60.0)
	if style == "idle" and Progression.is_unlocked("keep_running"):
		# Hands off: Auto on every contract, level up when offered, nothing else.
		for contract in GameData.get_active_contracts():
			if not contract.keep_running:
				Progression.set_contract_keep_running(contract, true)
				metrics.decisions += 1
		if not Progression.is_unlocked("sales_rep"):
			_accept_offers()
		if GameData.can_level_up_factory() and GameData.can_afford_factory_level_up() and GameData.level_up_factory():
			metrics.purchases.append("L%d@%d" % [GameData.factory_level, int(elapsed / 60.0)])
		if _step_count % (DECIDE_EVERY * 30) == 0:
			_buy_upgrades(["night_window", "night_rate", "sales_office"])
		if metrics.get("hands_off_min", -1.0) < 0.0:
			metrics["hands_off_min"] = snappedf(elapsed / 60.0, 0.1)
		return
	_accept_offers()
	_queue_work()
	_hands_on()
	_nc_decisions()
	if style == "grow" and _step_count % (DECIDE_EVERY * 30) == 0:
		_grow()


func _accept_offers() -> void:
	if not GameData.has_free_contract_slot():
		return
	var best: Contract = null
	for offer in GameData.contract_offers:
		if GameData.offer_blocker(offer) != "":
			continue
		if best == null or offer.payout > best.payout:
			best = offer
	if best != null and GameData.accept_contract_offer(best):
		metrics.decisions += 1


func _queue_work() -> void:
	for contract in GameData.get_active_contracts():
		if contract.is_complete:
			continue
		for i in contract.line_items.size():
			var li: Contract.LineItem = contract.line_items[i]
			if li.is_complete:
				continue
			var counts: Dictionary = GameData.line_item_part_counts(contract, i)
			if GameData.can_run_production(li.geometry_name):
				if counts.queued == 0:
					var n := GameData.queueable_count(contract, i, false, 99)
					if n > 0 and GameData.queue_print_orders(contract, i, false, n) > 0:
						metrics.decisions += 1
			else:
				# Two trials in the line at a time, like a careful player.
				if counts.trials + counts.queued_trials < 2:
					if GameData.queue_print_orders(contract, i, true, 1) > 0:
						metrics.decisions += 1


## What a player does by hand at stations nobody staffs.
func _hands_on() -> void:
	var stations: Dictionary = GameData.station_by_id
	for station: Station in stations.values():
		if station.station_type == Station.StationType.AUTOMATIC:
			continue
		var staffed := not station.assigned_technicians.is_empty()
		if staffed:
			continue
		if station.current_state == Station.State.READY and station.collect_ready_part():
			metrics.decisions += 1
		if station.can_start_batch_cycle_manually() and station.start_batch_cycle_manually():
			metrics.decisions += 1
		if station.is_pipeline_entry and station.current_state == Station.State.IDLE \
				and station.can_start_new_work() and GameData.has_print_order() and station.queue_new_part():
			metrics.decisions += 1
	for part in GameData.held_parts.duplicate():
		var target: Station = stations.get(GameData.next_station_id_for(part))
		if target != null and target.assigned_technicians.is_empty() and target.can_accept_part():
			GameData.release_held_part(part)
			target.receive_part(part)
			metrics.decisions += 1
	if GameData.technicians.filter(func(t): return not t.is_engineer).is_empty():
		for part in GameData.nc_pickup.duplicate():
			if GameData.send_nc_pickup_part(part):
				metrics.decisions += 1


func _nc_decisions() -> void:
	var has_engineer := not GameData.engineers().is_empty()
	for part in GameData.nc_shelf.duplicate():
		if not part.nc_diagnosed:
			if not has_engineer:
				GameData.scrap_nc_part(part)
				metrics.decisions += 1
			continue
		metrics.decisions += 1
		if GameData.rework_station_for(part) != "" and GameData.learning_gain_percent(part, false) > 0.0:
			GameData.rework_nc_part(part)
		elif GameData.rework_station_for(part) == "" and GameData.learning_gain_percent(part, true) > 0.0:
			GameData.scan_nc_part(part)
		else:
			GameData.scrap_nc_part(part)


## Buys whatever pays back fastest, plus level-ups when eligible.
func _grow() -> void:
	if GameData.can_level_up_factory() and GameData.can_afford_factory_level_up():
		if GameData.level_up_factory():
			metrics.purchases.append("L%d@%d" % [GameData.factory_level, int(elapsed / 60.0)])
			return
	var best_payback := 90.0 # minutes; don't buy anything slower than this
	var best_action := Callable()
	var best_label := ""
	for station: Station in GameData.station_by_id.values():
		if station.station_type == Station.StationType.AUTOMATIC or station.current_tier >= 5:
			continue
		var cost := GameData.upgrade_cost_for_tier(station.current_tier + 1)
		if not GameData.can_afford_with_gems(cost):
			continue
		var gain: Dictionary = GameData.purchase_gain({"station": station, "tier": station.current_tier + 1}, cost)
		if gain.payback_minutes > 0.0 and gain.payback_minutes < best_payback:
			best_payback = gain.payback_minutes
			best_action = station.try_upgrade
			best_label = "%s T%d" % [station.station_id, station.current_tier + 1]
	if GameData.can_buy_printer() and GameData.can_afford_with_gems(GameData.printer_purchase_cost()):
		var gain: Dictionary = GameData.purchase_gain({"printers": 1}, GameData.printer_purchase_cost())
		if gain.payback_minutes > 0.0 and gain.payback_minutes < best_payback:
			best_payback = gain.payback_minutes
			best_action = GameData.buy_printer
			best_label = "printer"
	if GameData.crew_is_bottleneck():
		var cheapest := 0
		for a in GameData.applicant_pool:
			if not a.is_engineer and (cheapest == 0 or a.hire_cost < cheapest):
				cheapest = a.hire_cost
		if cheapest > 0:
			var gain: Dictionary = GameData.purchase_gain({"technicians": 1}, cheapest)
			if gain.payback_minutes > 0.0 and gain.payback_minutes < best_payback:
				best_payback = gain.payback_minutes
				best_action = _hire.bind(false)
				best_label = "tech"
	if best_action.is_valid() and best_action.call() and best_label != "tech":
		metrics.purchases.append("%s@%d" % [best_label, int(elapsed / 60.0)])
	elif not best_action.is_valid():
		_buy_upgrades(["process_control", "carts", "sales_office"])


## Shop upgrades with gold to spare (twice the price in hand), cheapest first.
func _buy_upgrades(ids: Array) -> void:
	var best := ""
	for id in ids:
		if Progression.can_buy_upgrade(id) and GameData.currency >= 2 * Progression.upgrade_cost(id):
			if best == "" or Progression.upgrade_cost(id) < Progression.upgrade_cost(best):
				best = id
	if best != "" and Progression.buy_upgrade(best):
		metrics.purchases.append("%s%d@%d" % [best, Progression.upgrade_level(best), int(elapsed / 60.0)])


func _track() -> void:
	var minute := elapsed / 60.0
	if metrics.first_production_min < 0.0:
		for contract in GameData.get_active_contracts():
			for li in contract.line_items:
				if GameData.can_run_production(li.geometry_name):
					metrics.first_production_min = snappedf(minute, 0.1)
	for contract in GameData.contracts:
		if contract.is_complete and not _done_contract_ids.has(contract.contract_id):
			_done_contract_ids[contract.contract_id] = true
			metrics.contracts_done += 1
			if metrics.first_contract_min < 0.0:
				metrics.first_contract_min = snappedf(minute, 0.1)


func _finish() -> void:
	var r := metrics.duplicate()
	r["style"] = style
	r["seed"] = seed_value
	r["minutes"] = minutes
	r["gold"] = GameData.currency
	r["gems"] = GameData.gems
	r["earned"] = GameData.sales_total_gold
	r["parts_sold"] = GameData.sales_total_parts
	r["level"] = GameData.factory_level
	r["rep"] = GameData.reputation
	r["scrapped"] = GameData.scrapped_part_count
	var flagged := 0
	var runs := 0
	for id in GameData.station_stats:
		flagged += int(GameData.station_stats[id].get("flagged", 0))
		runs += int(GameData.station_stats[id].get("completed", 0))
	r["flagged"] = flagged
	r["runs"] = runs
	var fam := []
	for t in GameData.technicians:
		if not t.is_engineer:
			fam.append(t.geometry_familiarity.duplicate())
	r["tech_familiarity"] = fam
	r["unlocked"] = Progression.unlocked.keys()
	r["repeat_orders"] = (GameData.contracts + GameData.contract_offers).filter(func(c): return c.is_repeat).size()
	if GameData.has_method("bot_extra_metrics"):
		r.merge(GameData.bot_extra_metrics())
	if away_test > 0.0:
		r.merge(_away_test())
	if save_away > 0.0:
		var sm = tree.root.get_node("SaveManager")
		sm.save_game()
		var f := FileAccess.open(sm.SAVE_PATH, FileAccess.READ)
		var data: Dictionary = JSON.parse_string(f.get_as_text())
		f.close()
		data["saved_at_unix"] = Time.get_unix_time_from_system() - save_away
		f = FileAccess.open(sm.SAVE_PATH, FileAccess.WRITE)
		f.store_string(JSON.stringify(data))
		f.close()
	if dump:
		print(dump_state())
	print("BOT_RESULT " + JSON.stringify(r))


## Offline catch-up from the current state, as if the player left for
## away_test seconds: saves, rewinds the save stamp, and reloads.
func _away_test() -> Dictionary:
	var sm = tree.root.get_node("SaveManager")
	var gold_before: int = GameData.currency
	var start := Time.get_ticks_msec()
	var out := {}
	if sm.has_method("debug_simulate_away"):
		out = sm.debug_simulate_away(away_test)
	out["away_gold"] = GameData.currency - gold_before
	out["away_wall_ms"] = Time.get_ticks_msec() - start
	return out


## dump=1: where every part is and what every station is doing.
func dump_state() -> String:
	var lines := []
	for id in GameData.all_real_station_ids():
		var s: Station = GameData.station_by_id.get(id)
		if s == null:
			continue
		lines.append("%s state=%d rack=%d cur=%s load=%d runs=%d status=%s" % [id, s.current_state, s.queue_rack.size(),
			str(s.current_part.part_id) if s.current_part else "-", s.batch_load.size(), s.shelling_active_parts.size(), s.get_overview_status()])
	lines.append("held=%d nc_shelf=%d nc_pickup=%d orders=%d active_parts=%d" % [GameData.held_parts.size(), GameData.nc_shelf.size(), GameData.nc_pickup.size(), GameData.print_orders.size(), GameData.active_parts.size()])
	for t in GameData.technicians:
		lines.append("%s eng=%s at=%s travel=%s carry=%d" % [t.technician_name, t.is_engineer, t.current_station_id, t.travel_target_station_id, t.carried_parts.size()])
	for p in GameData.active_parts:
		lines.append("part %d idx=%d status=%d trial=%s learn=%s def=%s" % [p.part_id, p.current_station_index, p.status, p.is_trial, p.learning_only, p.is_defective])
	return "\n".join(lines)
