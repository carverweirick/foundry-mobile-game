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
## "when" names a predicate method below. Kept as data so the Goals list
## (and the founder's tutorial lines) can describe the same milestones.
const UNLOCKS := [
	{"id": "keep_running", "name": "Keep running", "when": "_first_contract_done",
		"text": "Contracts can now queue their own parts. Tap Auto on a contract."},
	{"id": "night_shift", "name": "Night shift", "when": "_first_contract_done",
		"text": "While you're away, your crew keeps a night shift going and you collect what it earned."},
	{"id": "nc_auto", "name": "NC auto-decide", "when": "_first_defect_seen",
		"text": "Defective parts can be decided for you: rework if it teaches, scrap if not."},
	{"id": "sales_rep", "name": "Sales Rep", "when": "_factory_level_2",
		"text": "Your Sales Rep accepts new contracts when a slot frees up."},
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


func _first_contract_done() -> bool:
	for c in GameData.contracts:
		if c.is_complete:
			return true
	return false


func _first_defect_seen() -> bool:
	if not GameData.nc_shelf.is_empty():
		return true
	for id in GameData.station_stats:
		if int(GameData.station_stats[id].get("flagged", 0)) > 0:
			return true
	return false


func _factory_level_2() -> bool:
	return GameData.factory_level >= 2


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
	var has_technician := false
	for tech in GameData.technicians:
		if not tech.is_engineer:
			has_technician = true
			break
	if not has_technician:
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
		if not tech.is_engineer:
			return true
	return false


## "" when the night shift runs, otherwise why it doesn't.
func night_shift_blocker() -> String:
	if not is_unlocked("night_shift"):
		return "Finish your first contract to start a night shift"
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
	return paid


var lifetime_night_shift_gold: int = 0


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
	pending_night_shift = {}
	lifetime_night_shift_gold = 0


func to_save_dict() -> Dictionary:
	return {
		"unlocked": unlocked.keys(),
		"keep_running_default": keep_running_default,
		"sales_rep_enabled": sales_rep_enabled,
		"nc_auto_enabled": nc_auto_enabled,
		"night_shift_rate_level": night_shift_rate_level,
		"night_shift_window_level": night_shift_window_level,
		"pending_night_shift": pending_night_shift.duplicate(),
		"lifetime_night_shift_gold": lifetime_night_shift_gold,
	}


## `data` is the "progression" section, or null for a save that predates it.
func load_from_dict(data) -> void:
	reset_for_new_game()
	if typeof(data) != TYPE_DICTIONARY:
		unlock_all()
		return
	for id in data.get("unlocked", []):
		unlocked[str(id)] = true
	keep_running_default = bool(data.get("keep_running_default", true))
	sales_rep_enabled = bool(data.get("sales_rep_enabled", true))
	nc_auto_enabled = bool(data.get("nc_auto_enabled", true))
	night_shift_rate_level = int(data.get("night_shift_rate_level", 0))
	night_shift_window_level = int(data.get("night_shift_window_level", 0))
	var pending: Dictionary = data.get("pending_night_shift", {})
	for key in pending:
		pending_night_shift[str(key)] = pending[key]
	lifetime_night_shift_gold = int(data.get("lifetime_night_shift_gold", 0))
	automation_changed.emit()
