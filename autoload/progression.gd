extends Node
## The idle layer on top of the shop simulation (design doc Section 32,
## staging): automation that keeps the shop working while the player is
## away, unlock gating, and the meta progression around them. GameData owns
## the shop itself; this autoload only reads it and acts through GameData's
## normal player-facing calls, so nothing here can do what a player couldn't.
##
## Saved inside GameData's save under "progression". A save written before
## this existed belongs to someone who already had every menu, so loading it
## unlocks everything (see load_from_dict()).

signal automation_changed()
signal feature_unlocked(feature_id: String)


# --- Unlocks ----------------------------------------------------------------

## feature id -> true once unlocked. Checked by the HUD and menus through
## is_unlocked(); the conditions live in UNLOCKS.
var unlocked: Dictionary = {}

## Every feature that starts hidden, in the order a new player meets them.
## "when" names a predicate method below; "open" is the menu a banner tap
## opens. Kept as data so Goals and the founder's lines describe the same
## milestones. Staggered so a new player meets one new thing at a time.
const UNLOCKS := [
	{"id": "team", "name": "Team", "when": "_first_part_shipped", "open": "team",
		"text": "Hire Technicians - they walk the floor and run stations for you."},
	{"id": "night_shift", "name": "Night shift", "when": "has_floor_crew", "open": "",
		"text": "With a crew on staff, the shop keeps earning while you're away."},
	{"id": "nc", "name": "NC shelf", "when": "_first_defect_seen", "open": "nc",
		"text": "Defective parts now go to the NC shelf - scrap them, or rework them to learn."},
	{"id": "factory", "name": "Factory", "when": "_first_contract_done", "open": "factory",
		"text": "Upgrade stations, buy printers and level up the factory."},
	{"id": "keep_running", "name": "Keep running", "when": "_first_contract_done", "open": "contracts",
		"text": "Contracts can queue their own parts. Turn Auto on for a contract."},
	{"id": "nc_auto", "name": "NC auto-decide", "when": "_first_diagnosis", "open": "nc",
		"text": "Defective parts can be decided for you: rework if it teaches, scrap if not."},
	{"id": "daily", "name": "Daily orders", "when": "_second_contract_done", "open": "goals",
		"text": "Three small orders a day for gems. Miss a day and nothing is lost."},
	{"id": "sales_rep", "name": "Sales Rep", "when": "_factory_level_2", "open": "contracts",
		"text": "Your Sales Rep accepts new contracts when a slot frees up."},
	{"id": "gems", "name": "Gems", "when": "_has_gems", "open": "",
		"text": "Gems are rare - from on-time bigger contracts, level-ups, goals and daily orders. They cover gold you're short."},
]


func is_unlocked(feature_id: String) -> bool:
	return unlocked.has(feature_id)


func unlock(feature_id: String) -> void:
	if unlocked.has(feature_id):
		return
	unlocked[feature_id] = true
	feature_unlocked.emit(feature_id)
	automation_changed.emit()


func unlock_all() -> void:
	for entry in UNLOCKS:
		unlocked[entry.id] = true
	automation_changed.emit()


func unlock_info(feature_id: String) -> Dictionary:
	for entry in UNLOCKS:
		if entry.id == feature_id:
			return entry
	return {}


func _check_unlocks() -> void:
	for entry in UNLOCKS:
		if not unlocked.has(entry.id) and call(entry.when):
			unlock(entry.id)


func _first_part_shipped() -> bool:
	return GameData.sales_total_parts + int(counters.get("trials_retired", 0)) > 0 or has_floor_crew()


func _first_contract_done() -> bool:
	return metric("contracts_done") >= 1


func _second_contract_done() -> bool:
	return metric("contracts_done") >= 2


func _first_defect_seen() -> bool:
	if not GameData.nc_shelf.is_empty():
		return true
	for id in GameData.station_stats:
		if int(GameData.station_stats[id].get("flagged", 0)) > 0:
			return true
	return false


func _first_diagnosis() -> bool:
	return int(counters.get("diagnosed", 0)) > 0


func _factory_level_2() -> bool:
	return GameData.factory_level >= 2


func _has_gems() -> bool:
	return GameData.gems > 0


# --- Counters and metrics -----------------------------------------------------

## Lifetime tallies GameData doesn't keep itself; GameData and Station call
## note() at the moment each happens. Saved.
var counters: Dictionary = {}


func note(counter: String, amount: int = 1) -> void:
	counters[counter] = int(counters.get(counter, 0)) + amount


## Every number a goal or daily order can be measured by - all cumulative,
## so a daily order's progress is today's value minus the day's starting one.
func metric(name: String) -> int:
	match name:
		"parts_shipped": return GameData.sales_total_parts
		"sales_gold": return GameData.sales_total_gold
		"contracts_accepted": return GameData.contracts.size()
		"contracts_done":
			return GameData.contracts.filter(func(c): return c.is_complete).size()
		"contracts_on_time":
			return GameData.contracts.filter(func(c): return c.is_complete and not c.deadline_penalty_applied).size()
		"tier3_done":
			return GameData.contracts.filter(func(c): return c.is_complete and int(c.tier) >= 3).size()
		"production_unlocked":
			var n := 0
			for geometry in GameData.geometry_familiarity:
				if GameData.can_run_production(geometry):
					n += 1
			return n
		"mastered": return mastered_geometries().size()
		"factory_level": return GameData.factory_level
		"reputation": return GameData.reputation
		"printers": return GameData.owned_printer_count
		"technicians": return GameData.technicians.filter(func(t): return not t.is_engineer and not t.is_founder).size()
		"engineers": return GameData.engineers().size()
		"night_shift_gold": return lifetime_night_shift_gold
		"parts_reached_ship": return GameData.sales_total_parts + int(counters.get("trials_retired", 0))
	return int(counters.get(name, 0))


# --- Automation ---------------------------------------------------------------

## New contracts start with Keep running on once it's unlocked; each contract
## has its own toggle (Contract.keep_running).
var keep_running_default: bool = true
## The Sales Rep accepts the best offer whenever a contract slot is free.
var sales_rep_enabled: bool = true
## NC shelf default disposition (staging open call 4): rework if it still
## teaches something, scan if it can't be reworked but teaches, else scrap.
var nc_auto_enabled: bool = true

const AUTOMATION_INTERVAL_SECONDS: float = 2.0
## Trials a Keep-running contract keeps in the line at once while it learns
## a geometry - enough to keep a printer busy without burning revert.
const TRIALS_IN_FLIGHT: int = 2
## With no Engineer hired nobody can diagnose, so an undiagnosed part can only
## be scrapped; auto-decide waits this long first, in case the player wants to
## hire one.
const NC_UNDIAGNOSED_SCRAP_SECONDS: float = 120.0

var _automation_elapsed: float = 0.0
var _nc_waiting: Dictionary = {} # part_id -> seconds waited, transient


func keep_running_active(contract: Contract) -> bool:
	return is_unlocked("keep_running") and contract.keep_running


func sales_rep_active() -> bool:
	return is_unlocked("sales_rep") and sales_rep_enabled


func nc_auto_active() -> bool:
	return is_unlocked("nc_auto") and nc_auto_enabled


func set_contract_keep_running(contract: Contract, value: bool) -> void:
	contract.keep_running = value
	if value:
		_run_standing_orders()
	automation_changed.emit()
	GameData.contract_updated.emit(contract)


func set_sales_rep_enabled(value: bool) -> void:
	sales_rep_enabled = value
	automation_changed.emit()


func set_nc_auto_enabled(value: bool) -> void:
	nc_auto_enabled = value
	automation_changed.emit()


## Called by GameData.accept_contract_offer().
func on_contract_accepted(contract: Contract) -> void:
	contract.keep_running = is_unlocked("keep_running") and keep_running_default


## One step of the idle layer; GameData.simulate() calls it every tick, so it
## runs the same live, at Admin speed and during offline catch-up.
func simulate(delta: float) -> void:
	_automation_elapsed += delta
	_tick_nc_waits(delta)
	if _automation_elapsed < AUTOMATION_INTERVAL_SECONDS:
		return
	_automation_elapsed = 0.0
	_check_unlocks()
	_check_goals()
	_check_daily_rollover()
	if sales_rep_active():
		_sales_rep_step()
	_run_standing_orders()
	if nc_auto_active():
		_nc_auto_step()


## Keep running: trials until the geometry reaches the production gate, then
## production up to what the order still needs. Never spends gems and never
## queues what the player couldn't afford in gold.
func _run_standing_orders() -> void:
	if not is_unlocked("keep_running"):
		return
	for contract in GameData.get_active_contracts():
		if not contract.keep_running:
			continue
		for i in contract.line_items.size():
			var item: Contract.LineItem = contract.line_items[i]
			if item.is_complete:
				continue
			if GameData.can_run_production(item.geometry_name):
				var room := GameData.production_queue_room(contract, i, false)
				for n in room:
					if not _queue_with_gold(contract, i, false, false):
						break
			else:
				var counts: Dictionary = GameData.line_item_part_counts(contract, i)
				var in_line: int = counts.trials + counts.queued_trials
				while in_line < TRIALS_IN_FLIGHT:
					var virgin := GameData.revert_stock <= 0
					if not _queue_with_gold(contract, i, true, virgin):
						break
					in_line += 1


func _queue_with_gold(contract: Contract, index: int, is_trial: bool, virgin: bool) -> bool:
	if GameData.print_order_blocker(contract, index, is_trial, virgin, false) != "":
		return false
	var cost := GameData.print_orders_cost(contract, index, is_trial, virgin, 1)
	if cost > GameData.currency:
		return false
	return GameData.queue_print_order(contract, index, is_trial, virgin, false)


## Accepts the offer that best fits the shop: payout, weighted toward
## geometries the shop already knows. Only with a Technician on staff -
## accepting work nobody can make just runs out deadlines.
func _sales_rep_step() -> void:
	if not GameData.has_free_contract_slot():
		return
	if not has_floor_crew():
		return
	var best: Contract = null
	var best_score := -1.0
	for offer in GameData.contract_offers:
		if GameData.offer_blocker(offer) != "":
			continue
		var score := offer_score(offer)
		if score > best_score:
			best_score = score
			best = offer
	if best != null:
		GameData.accept_contract_offer(best)


func offer_score(offer: Contract) -> float:
	var familiarity := 0.0
	for item in offer.line_items:
		familiarity += GameData.geometry_familiarity_percent(item.geometry_name) / 100.0
	familiarity /= maxf(offer.line_items.size(), 1)
	var minutes := maxf(offer.deadline_seconds / 60.0, 1.0)
	return offer.payout / minutes * (0.6 + 0.4 * familiarity)


func _tick_nc_waits(delta: float) -> void:
	for part in GameData.nc_shelf:
		if not part.nc_diagnosed:
			_nc_waiting[part.part_id] = _nc_waiting.get(part.part_id, 0.0) + delta


func _nc_auto_step() -> void:
	var has_engineer := not GameData.engineers().is_empty()
	for part in GameData.nc_shelf.duplicate():
		if not part.nc_diagnosed:
			if not has_engineer and _nc_waiting.get(part.part_id, 0.0) >= NC_UNDIAGNOSED_SCRAP_SECONDS:
				_nc_waiting.erase(part.part_id)
				GameData.scrap_nc_part(part)
			continue
		_nc_waiting.erase(part.part_id)
		var repairable := GameData.rework_station_for(part) != ""
		if repairable and GameData.learning_gain_percent(part, false) > 0.0:
			GameData.rework_nc_part(part)
		elif not repairable and GameData.learning_gain_percent(part, true) > 0.0:
			GameData.scan_nc_part(part)
		else:
			GameData.scrap_nc_part(part)


# --- Goals (career milestones) ------------------------------------------------

signal goal_completed(goal: Dictionary)
signal goals_changed()

## The career path, roughly in the order a player reaches them. A goal is
## done the moment its metric reaches the target and waits to be claimed for
## its reward. Rewards are modest and fixed - no randomness, nothing for sale.
const GOALS := [
	{"id": "accept_first", "text": "Accept your first contract", "metric": "contracts_accepted", "target": 1, "gold": 20},
	{"id": "trial_first", "text": "Queue a trial part", "metric": "trials_queued", "target": 1, "gold": 10},
	{"id": "ship_first", "text": "Get your first part to Ship", "metric": "parts_reached_ship", "target": 1, "gold": 30},
	{"id": "hire_first", "text": "Hire a Technician", "metric": "technicians", "target": 1, "gold": 30},
	{"id": "production_first", "text": "Unlock production on a part type (60% familiarity)", "metric": "production_unlocked", "target": 1, "gold": 40},
	{"id": "contract_first", "text": "Finish your first contract", "metric": "contracts_done", "target": 1, "gold": 60, "gems": 2},
	{"id": "upgrade_first", "text": "Buy a station upgrade", "metric": "upgrades", "target": 1, "gold": 50},
	{"id": "engineer_first", "text": "Hire an Engineer", "metric": "engineers", "target": 1, "gold": 40},
	{"id": "diagnose_first", "text": "Diagnose a defective part", "metric": "diagnosed", "target": 1, "gold": 60},
	{"id": "night_first", "text": "Collect a night shift", "metric": "night_shifts", "target": 1, "gold": 50},
	{"id": "contracts_3", "text": "Finish 3 contracts on time", "metric": "contracts_on_time", "target": 3, "gold": 120, "gems": 1},
	{"id": "level_2", "text": "Reach Factory Level 2", "metric": "factory_level", "target": 2, "gold": 150},
	{"id": "master_first", "text": "Master a part type (100% familiarity)", "metric": "mastered", "target": 1, "gold": 100, "gems": 2},
	{"id": "printer_2", "text": "Own 2 printers", "metric": "printers", "target": 2, "gold": 150},
	{"id": "rep_30", "text": "Reach Reputation 30", "metric": "reputation", "target": 30, "gold": 200},
	{"id": "ship_100", "text": "Ship 100 parts", "metric": "parts_shipped", "target": 100, "gold": 300, "gems": 2},
	{"id": "techs_3", "text": "Have 3 Technicians on the floor", "metric": "technicians", "target": 3, "gold": 250},
	{"id": "level_3", "text": "Reach Factory Level 3", "metric": "factory_level", "target": 3, "gold": 400, "gems": 2},
	{"id": "tier3_first", "text": "Finish a Tier 3 contract", "metric": "tier3_done", "target": 1, "gold": 500, "gems": 2},
	{"id": "master_5", "text": "Master 5 part types", "metric": "mastered", "target": 5, "gold": 600, "gems": 3},
	{"id": "contracts_25", "text": "Finish 25 contracts on time", "metric": "contracts_on_time", "target": 25, "gold": 800, "gems": 3},
	{"id": "sales_10k", "text": "Earn 10,000g from sales", "metric": "sales_gold", "target": 10000, "gold": 1000, "gems": 3},
	{"id": "level_4", "text": "Reach Factory Level 4", "metric": "factory_level", "target": 4, "gold": 1500, "gems": 3},
	{"id": "ship_1000", "text": "Ship 1,000 parts", "metric": "parts_shipped", "target": 1000, "gold": 2500, "gems": 5},
	{"id": "level_5", "text": "Reach Factory Level 5", "metric": "factory_level", "target": 5, "gold": 4000, "gems": 5},
	{"id": "master_12", "text": "Master 12 part types", "metric": "mastered", "target": 12, "gold": 5000, "gems": 5},
]

var goals_claimed: Dictionary = {} # goal id -> true
var _goals_announced: Dictionary = {} # goal id -> true, transient (so a done goal banners once)


func goal_progress(goal: Dictionary) -> int:
	return mini(metric(goal.metric), goal.target)


func goal_done(goal: Dictionary) -> bool:
	return metric(goal.metric) >= goal.target


func goal_claimable(goal: Dictionary) -> bool:
	return goal_done(goal) and not goals_claimed.has(goal.id)


func claimable_goal_count() -> int:
	var n := 0
	for goal in GOALS:
		if goal_claimable(goal):
			n += 1
	if is_unlocked("daily"):
		for order in daily_orders:
			if daily_claimable(order):
				n += 1
	return n


## Unclaimed goals, in order - the Goals list shows the first few.
func open_goals() -> Array:
	return GOALS.filter(func(g): return not goals_claimed.has(g.id))


func claim_goal(goal: Dictionary) -> bool:
	if not goal_claimable(goal):
		return false
	goals_claimed[goal.id] = true
	_pay_reward(int(goal.get("gold", 0)), int(goal.get("gems", 0)))
	goals_changed.emit()
	return true


func _pay_reward(gold: int, gems: int) -> void:
	GameData._pay(gold)
	if gems > 0:
		GameData.gems += gems
		GameData.gems_changed.emit(GameData.gems)


func _check_goals() -> void:
	for goal in GOALS:
		if goal_claimable(goal) and not _goals_announced.has(goal.id):
			_goals_announced[goal.id] = true
			if not GameData.is_catching_up:
				goal_completed.emit(goal)
			goals_changed.emit()


# --- Daily orders ---------------------------------------------------------------

## Three small orders a calendar day (local time). Fair by design: no
## streak to lose, a finished order left unclaimed is paid automatically at
## rollover, and the reward is the same every day - nothing random.
const DAILY_POOL := [
	{"id": "ship", "text": "Ship %d parts", "metric": "parts_shipped", "targets": [4, 8, 15, 25, 40]},
	{"id": "sales", "text": "Earn %dg from sales", "metric": "sales_gold", "targets": [150, 400, 900, 2000, 4000]},
	{"id": "contract", "text": "Finish %d contracts", "metric": "contracts_done", "targets": [1, 1, 2, 2, 3]},
	{"id": "trials", "text": "Get %d trial parts to Ship", "metric": "trials_retired", "targets": [2, 2, 3, 4, 5]},
	{"id": "upgrade", "text": "Buy %d upgrades", "metric": "upgrades", "targets": [1, 1, 2, 2, 3]},
	{"id": "diagnose", "text": "Diagnose %d defective parts", "metric": "diagnosed", "targets": [1, 2, 2, 3, 4], "needs": "engineers"},
	{"id": "night", "text": "Collect a night shift", "metric": "night_shifts", "targets": [1, 1, 1, 1, 1], "needs": "technicians"},
]
const DAILY_GEMS: int = 1
const DAILY_GOLD_PER_LEVEL: int = 40
const DAILY_ALL_DONE_GEMS: int = 2

var daily_day: String = ""
## [{id, text, metric, target, start, claimed}]
var daily_orders: Array = []
var daily_bonus_claimed: bool = false


func _today() -> String:
	return Time.get_date_string_from_system()


func _check_daily_rollover() -> void:
	if not is_unlocked("daily"):
		return
	var today := _today()
	if today == daily_day:
		return
	# Pay anything finished but unclaimed - a missed tap never costs a reward.
	for order in daily_orders:
		if daily_claimable(order):
			claim_daily(order)
	if not daily_orders.is_empty() and daily_all_done() and not daily_bonus_claimed:
		claim_daily_bonus()
	daily_day = today
	daily_bonus_claimed = false
	daily_orders = _roll_daily_orders(today)
	goals_changed.emit()


func _roll_daily_orders(day: String) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(day)
	var pool := DAILY_POOL.filter(func(o): return not o.has("needs") or metric(o.needs) > 0)
	var tier := clampi(GameData.factory_level - 1, 0, 4)
	var out: Array = []
	while out.size() < 3 and not pool.is_empty():
		var pick: Dictionary = pool.pop_at(rng.randi_range(0, pool.size() - 1))
		var target: int = pick.targets[mini(tier, pick.targets.size() - 1)]
		out.append({"id": pick.id, "text": pick.text % target if pick.text.contains("%d") else pick.text,
			"metric": pick.metric, "target": target, "start": metric(pick.metric), "claimed": false})
	return out


func daily_progress(order: Dictionary) -> int:
	return clampi(metric(order.metric) - int(order.start), 0, int(order.target))


func daily_claimable(order: Dictionary) -> bool:
	return not order.claimed and daily_progress(order) >= int(order.target)


func daily_reward_gold() -> int:
	return DAILY_GOLD_PER_LEVEL * GameData.factory_level


func claim_daily(order: Dictionary) -> bool:
	if not daily_claimable(order):
		return false
	order.claimed = true
	_pay_reward(daily_reward_gold(), DAILY_GEMS)
	goals_changed.emit()
	return true


func daily_all_done() -> bool:
	if daily_orders.is_empty():
		return false
	for order in daily_orders:
		if not order.claimed:
			return false
	return true


func claim_daily_bonus() -> bool:
	if daily_bonus_claimed or not daily_all_done():
		return false
	daily_bonus_claimed = true
	_pay_reward(0, DAILY_ALL_DONE_GEMS)
	goals_changed.emit()
	return true


# --- Night shift (time away past the stepped catch-up) -------------------------

## SaveManager steps the real simulation for the first hour away
## (MAX_OFFLINE_CATCHUP_SECONDS) - accurate, but ~0.7s of work per simulated
## hour, so a whole night can't be stepped. Past that the night shift pays out
## by formula: the line's parts per hour x profit per part x the night shift
## rate x the mastery bonus. Deadlines don't move during it (staging open
## call 1), so being away never costs Reputation; nothing on the floor moves
## either - it's repeat work, paid as gold and Factory EXP.
const NIGHT_SHIFT_BASE_RATE: float = 0.5
const NIGHT_SHIFT_RATE_PER_LEVEL: float = 0.06
const NIGHT_SHIFT_MAX_RATE_LEVEL: int = 5
const NIGHT_SHIFT_BASE_HOURS: float = 2.0
const NIGHT_SHIFT_HOURS_PER_LEVEL: float = 2.0
const NIGHT_SHIFT_MAX_WINDOW_LEVEL: int = 5
## Each mastered geometry (100% familiarity) adds this much to the night
## shift - the long-term payoff for learning parts properly.
const MASTERY_BONUS_PER_GEOMETRY: float = 0.1
const MASTERY_BONUS_MAX: float = 1.0
const NIGHT_SHIFT_EXP_PER_PART: int = 4

var night_shift_rate_level: int = 0
var night_shift_window_level: int = 0
## Earned but not collected yet (the recap's Collect button). Saved, so
## closing the app before tapping Collect loses nothing.
var pending_night_shift: Dictionary = {}


func night_shift_window_seconds() -> float:
	return (NIGHT_SHIFT_BASE_HOURS + NIGHT_SHIFT_HOURS_PER_LEVEL * night_shift_window_level) * 3600.0


func night_shift_rate() -> float:
	return NIGHT_SHIFT_BASE_RATE + NIGHT_SHIFT_RATE_PER_LEVEL * night_shift_rate_level


## Geometries the shop has mastered (familiarity 100%).
func mastered_geometries() -> Array[String]:
	var out: Array[String] = []
	for geometry in GameData.geometry_familiarity:
		if GameData.geometry_familiarity_percent(geometry) >= 100.0:
			out.append(geometry)
	return out


func mastery_multiplier() -> float:
	return 1.0 + minf(mastered_geometries().size() * MASTERY_BONUS_PER_GEOMETRY, MASTERY_BONUS_MAX)


func has_floor_crew() -> bool:
	for tech in GameData.technicians:
		if not tech.is_engineer and not tech.is_founder:
			return true
	return false


## "" when the night shift runs, otherwise why it doesn't.
func night_shift_blocker() -> String:
	if not is_unlocked("night_shift"):
		return "Hire a Technician to start a night shift"
	if not has_floor_crew():
		return "Hire a Technician - nobody's on the floor overnight"
	return ""


func night_shift_parts_per_hour() -> float:
	if night_shift_blocker() != "":
		return 0.0
	return GameData.line_parts_per_hour() * night_shift_rate()


func night_shift_gold_per_hour() -> float:
	return night_shift_parts_per_hour() * GameData.profit_per_part_estimate() * mastery_multiplier()


## Works out what `seconds` of night shift earned and adds it to the pending
## pay. Returns this stretch's {seconds, gold, exp, parts}.
func run_night_shift(seconds: float) -> Dictionary:
	var hours := maxf(seconds, 0.0) / 3600.0
	var parts := night_shift_parts_per_hour() * hours
	var result := {
		"seconds": seconds if parts > 0.0 else 0.0,
		"gold": roundi(night_shift_gold_per_hour() * hours),
		"exp": roundi(parts * NIGHT_SHIFT_EXP_PER_PART),
		"parts": floori(parts),
	}
	for key in result:
		pending_night_shift[key] = pending_night_shift.get(key, 0) + result[key]
	return result


func collect_night_shift() -> Dictionary:
	var paid := pending_night_shift.duplicate()
	pending_night_shift = {}
	GameData._pay(int(paid.get("gold", 0)))
	GameData._award_factory_exp(int(paid.get("exp", 0)))
	lifetime_night_shift_gold += int(paid.get("gold", 0))
	if int(paid.get("gold", 0)) > 0:
		note("night_shifts")
	return paid


var lifetime_night_shift_gold: int = 0


# --- Shop upgrades (design doc 31.7's upgrade tree, first pass) --------------
# Permanent perks bought with gold (gems top up, like every purchase). They
# are the late-game gold sink the balance pass found missing: a shop that has
# maxed its stations still has these to buy. Each appears once its feature
# unlocks. Price = base x growth^level.

signal upgrades_changed()

const UPGRADES: Array[Dictionary] = [
	{"id": "night_window", "name": "Night shift hours", "max": 5, "base": 500, "growth": 2.2, "unlock": "night_shift",
		"text": "+2h of night shift pay while you're away"},
	{"id": "night_rate", "name": "Night shift pay", "max": 5, "base": 800, "growth": 2.2, "unlock": "night_shift",
		"text": "Night shift pays 6% more of your line's rate"},
	{"id": "carts", "name": "Parts carts", "max": 3, "base": 900, "growth": 2.5, "unlock": "team",
		"text": "Technicians move 10% faster between stations"},
	{"id": "process_control", "name": "Process control", "max": 4, "base": 1200, "growth": 2.4, "unlock": "nc",
		"text": "5% fewer defects at every station"},
	{"id": "sales_office", "name": "Sales office", "max": 3, "base": 2500, "growth": 3.0, "unlock": "factory",
		"text": "+1 active contract slot"},
]
const CART_SPEED_PER_LEVEL: float = 0.10
const PROCESS_CONTROL_PER_LEVEL: float = 0.05

var upgrade_levels: Dictionary = {}


func upgrade_info(id: String) -> Dictionary:
	for u in UPGRADES:
		if u.id == id:
			return u
	return {}


func upgrade_level(id: String) -> int:
	match id:
		"night_window": return night_shift_window_level
		"night_rate": return night_shift_rate_level
	return int(upgrade_levels.get(id, 0))


func upgrade_visible(id: String) -> bool:
	return is_unlocked(String(upgrade_info(id).get("unlock", "")))


func upgrade_maxed(id: String) -> bool:
	return upgrade_level(id) >= int(upgrade_info(id).get("max", 0))


func upgrade_cost(id: String) -> int:
	var u := upgrade_info(id)
	if u.is_empty():
		return 0
	return roundi(float(u.base) * pow(float(u.growth), upgrade_level(id)) / 10.0) * 10


func can_buy_upgrade(id: String) -> bool:
	return upgrade_visible(id) and not upgrade_maxed(id) and GameData.can_afford_with_gems(upgrade_cost(id))


func buy_upgrade(id: String) -> bool:
	if not can_buy_upgrade(id) or not GameData.try_spend_with_gems(upgrade_cost(id)):
		return false
	match id:
		"night_window": night_shift_window_level += 1
		"night_rate": night_shift_rate_level += 1
		_: upgrade_levels[id] = upgrade_level(id) + 1
	note("upgrades")
	Sfx.play("unlock")
	upgrades_changed.emit()
	return true


func walk_speed_multiplier() -> float:
	return 1.0 + CART_SPEED_PER_LEVEL * upgrade_level("carts")


func defect_risk_multiplier() -> float:
	return pow(1.0 - PROCESS_CONTROL_PER_LEVEL, upgrade_level("process_control"))


func extra_contract_slots() -> int:
	return upgrade_level("sales_office")


# --- Tutorial state (the Tutorial node in main.tscn drives the steps) ----------

## Step index into Tutorial.STEPS; tutorial_done once finished or skipped.
var tutorial_step: int = 0
var tutorial_done: bool = false
## The tutorial's first part never rolls a defect (design doc Section 1:
## "well trodden work the company has done a hundred times").
var tutorial_safe_part_id: int = -1


## GameData.register_part() calls this for every new part.
func on_part_created(part: Part) -> void:
	if not tutorial_done and tutorial_safe_part_id < 0:
		tutorial_safe_part_id = part.part_id


func is_tutorial_safe(part: Part) -> bool:
	return part != null and part.part_id == tutorial_safe_part_id


func finish_tutorial() -> void:
	tutorial_done = true
	var founder := GameData.founder()
	if founder != null:
		GameData.remove_technician(founder)


# --- Saving -------------------------------------------------------------------

func reset_for_new_game() -> void:
	unlocked = {}
	keep_running_default = true
	sales_rep_enabled = true
	nc_auto_enabled = true
	_automation_elapsed = 0.0
	_nc_waiting = {}
	night_shift_rate_level = 0
	night_shift_window_level = 0
	upgrade_levels = {}
	pending_night_shift = {}
	lifetime_night_shift_gold = 0
	counters = {}
	goals_claimed = {}
	_goals_announced = {}
	daily_day = ""
	daily_orders = []
	daily_bonus_claimed = false
	tutorial_step = 0
	tutorial_done = false
	tutorial_safe_part_id = -1


func to_save_dict() -> Dictionary:
	return {
		"unlocked": unlocked.keys(),
		"keep_running_default": keep_running_default,
		"sales_rep_enabled": sales_rep_enabled,
		"nc_auto_enabled": nc_auto_enabled,
		"night_shift_rate_level": night_shift_rate_level,
		"night_shift_window_level": night_shift_window_level,
		"upgrade_levels": upgrade_levels.duplicate(),
		"pending_night_shift": pending_night_shift.duplicate(),
		"lifetime_night_shift_gold": lifetime_night_shift_gold,
		"counters": counters.duplicate(),
		"goals_claimed": goals_claimed.keys(),
		"daily_day": daily_day,
		"daily_orders": daily_orders.duplicate(true),
		"daily_bonus_claimed": daily_bonus_claimed,
		"tutorial_step": tutorial_step,
		"tutorial_done": tutorial_done,
		"tutorial_safe_part_id": tutorial_safe_part_id,
	}


## `data` is the "progression" section, or null for a save that predates it.
func load_from_dict(data) -> void:
	reset_for_new_game()
	if typeof(data) != TYPE_DICTIONARY:
		unlock_all()
		tutorial_done = true
		for goal in GOALS:
			if goal_claimable(goal):
				_goals_announced[goal.id] = true
		return
	for id in data.get("unlocked", []):
		unlocked[str(id)] = true
	keep_running_default = bool(data.get("keep_running_default", true))
	sales_rep_enabled = bool(data.get("sales_rep_enabled", true))
	nc_auto_enabled = bool(data.get("nc_auto_enabled", true))
	night_shift_rate_level = int(data.get("night_shift_rate_level", 0))
	night_shift_window_level = int(data.get("night_shift_window_level", 0))
	upgrade_levels = {}
	var saved_upgrades = data.get("upgrade_levels", {})
	if typeof(saved_upgrades) == TYPE_DICTIONARY:
		for key in saved_upgrades:
			upgrade_levels[String(key)] = int(saved_upgrades[key])
	var pending: Dictionary = data.get("pending_night_shift", {})
	for key in pending:
		pending_night_shift[str(key)] = pending[key]
	lifetime_night_shift_gold = int(data.get("lifetime_night_shift_gold", 0))
	var raw_counters: Dictionary = data.get("counters", {})
	for key in raw_counters:
		counters[str(key)] = int(raw_counters[key])
	for id in data.get("goals_claimed", []):
		goals_claimed[str(id)] = true
	# Done-but-unclaimed goals were already announced in an earlier session.
	for goal in GOALS:
		if goal_claimable(goal):
			_goals_announced[goal.id] = true
	daily_day = str(data.get("daily_day", ""))
	daily_orders = data.get("daily_orders", [])
	for order in daily_orders:
		order.target = int(order.target)
		order.start = int(order.start)
	daily_bonus_claimed = bool(data.get("daily_bonus_claimed", false))
	tutorial_step = int(data.get("tutorial_step", 0))
	tutorial_done = bool(data.get("tutorial_done", true))
	tutorial_safe_part_id = int(data.get("tutorial_safe_part_id", -1))
	automation_changed.emit()
	goals_changed.emit()
