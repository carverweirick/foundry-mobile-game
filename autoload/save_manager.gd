extends Node

## Owns the save file itself, the autosave cadence, and offline catch-up.
## GameData owns "what my state is, as a Dictionary" (see its to_save_dict()/
## load_from_dict()); this file owns the disk, the clock, and the boot
## sequence. Split that way so GameData doesn't also grow file I/O, and so
## state can be round-tripped through a dict in a test without touching disk.
##
## Why this exists at all: before it, closing the app lost the entire shop -
## every contract, the roster, reputation, factory level, every in-flight Part.
## Nothing was persisted but the UI theme (ThemeManager's own settings.cfg,
## deliberately kept separate from this file - a display preference shouldn't
## be entangled with, or lost alongside, a gameplay save).
##
## Boot sequence, and why it's split across three calls rather than one
## (main.gd drives it, see its _ready()):
##   1. read_save_file()      - pulls the file off disk into _pending_save.
##      Has to happen before stations spawn, because owned_printer_count
##      lives in the save and decides how many printer instances main.gd
##      spawns in the first place.
##   2. apply_pending_save()  - hands the dict to GameData once station_by_id
##      is populated, so per-station state has live Stations to land on.
##   3. run_offline_catchup() - steps the sim forward by however long the
##      player was away.

const SAVE_PATH := "user://savegame.json"

## Seconds of real time between autosaves while playing. Frequent enough that
## a crash costs little, rare enough that the write itself is unnoticeable.
const AUTOSAVE_INTERVAL_SECONDS: float = 30.0

## Hard ceiling on how much time away is actually simulated, regardless of how
## long the player was really gone.
##
## This number matters more than it looks, and is the main tuning knob for how
## "idle" the game is. At the session-sim timescale
## (GameData.SECONDS_PER_GAME_MINUTE), one real hour is roughly 6 full
## passes of the pipeline - so an uncapped overnight absence would hand back
## hundreds of finished parts and trivialize the active game. Capped here
## instead: time away is a helpful head start, never the main way to progress.
## First-pass placeholder, same spirit as every other invented number in
## GameData - tune once the game has actually been played across real sessions.
const MAX_OFFLINE_CATCHUP_SECONDS: float = 3600.0

## Slice size the catch-up loop steps the sim with. Deliberately small: a
## technician walks at Technician.walk_speed() and stations sit
## hundreds of pixels apart, so a coarse slice would let them overshoot
## destinations and skip the arrival logic entirely. Small enough to stay
## faithful, large enough that a full catch-up is a few thousand steps rather
## than tens of thousands.
const CATCHUP_SLICE_SECONDS: float = 0.25

## Simulated seconds stepped per frame during a non-blocking catch-up - about
## a fifth of a second of work on a desktop, so an hour takes ~12 frames.
const CATCHUP_SECONDS_PER_FRAME: float = 300.0

var _catchup_away: float = 0.0
var _catchup_total: float = 0.0
var _catchup_remaining: float = 0.0
var _catchup_before: Dictionary = {}
var last_catchup_summary: Dictionary = {}

## Emitted after a catch-up actually ran, for a "here's what happened while you
## were away" summary. away_seconds is the real time gone (before capping);
## simulated_seconds is what was actually applied.
signal offline_catchup_finished(away_seconds: float, simulated_seconds: float, summary: Dictionary)
signal catchup_started(away_seconds: float)

signal game_saved()
signal game_loaded()

var _pending_save: Dictionary = {}
var _autosave_elapsed: float = 0.0
## False until the boot sequence has run, so the autosave timer can't write an
## empty shop over a real save before main.gd has finished loading it.
var _ready_to_autosave: bool = false


func _process(delta: float) -> void:
	if _catchup_remaining > 0.0:
		_catchup_chunk(CATCHUP_SECONDS_PER_FRAME)
		return
	if not _ready_to_autosave:
		return
	_autosave_elapsed += delta
	if _autosave_elapsed >= AUTOSAVE_INTERVAL_SECONDS:
		_autosave_elapsed = 0.0
		save_game()


## Mobile backgrounding (NOTIFICATION_APPLICATION_PAUSED) is the one that
## actually matters on the target platform - on a phone the app is far more
## likely to be swiped away or backgrounded than cleanly quit, and the OS may
## kill it without any further warning. WM_CLOSE_REQUEST covers a desktop dev
## run closing the window.
func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_CLOSE_REQUEST:
			# Mid catch-up the shop is only partly fast-forwarded; saving now
			# would stamp it as current and lose the rest of the absence.
			if _ready_to_autosave and _catchup_remaining <= 0.0:
				save_game()


# --- boot sequence -------------------------------------------------------


## Step 1. Reads the file into memory without applying it. Returns true if
## there's a real save waiting.
func read_save_file() -> bool:
	_pending_save = {}
	if not FileAccess.file_exists(SAVE_PATH):
		return false

	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file == null:
		push_warning("Save file exists but couldn't be opened: %s" % FileAccess.get_open_error())
		return false
	var raw := file.get_as_text()
	file.close()

	var parsed = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("Save file isn't valid JSON - starting a fresh game rather than guessing.")
		return false

	_pending_save = parsed
	return true


## How many printers the pending save expects. main.gd needs this before it
## spawns anything, since printer instances are spawned per
## GameData.owned_printer_count and a Station can't be loaded into that doesn't
## exist yet. Falls back to whatever GameData already defaults to.
func pending_printer_count() -> int:
	return int(_pending_save.get("owned_printer_count", GameData.owned_printer_count))


func has_pending_save() -> bool:
	return not _pending_save.is_empty()


## Step 2. Applies the pending save to GameData. Call once station_by_id is
## populated. Returns false if there was nothing to apply or the file was
## rejected (e.g. a newer format version).
func apply_pending_save() -> bool:
	if _pending_save.is_empty():
		_ready_to_autosave = true
		return false
	var loaded := GameData.load_from_dict(_pending_save)
	_ready_to_autosave = true
	if loaded:
		game_loaded.emit()
	return loaded


## Step 3. Catches up on the time the player was away. The first
## MAX_OFFLINE_CATCHUP_SECONDS step the real simulation (parts move, contracts
## finish, deadlines run); anything past that, up to the night shift window,
## is paid by Progression.run_night_shift() without moving the floor. No-op
## when there's no save, when the save predates the stamp, or when the clock
## says no meaningful time passed (a device clock that moved backwards must
## never rewind the shop).
##
## The stepped part runs over several frames (CATCHUP_SECONDS_PER_FRAME) so
## the recap can show progress instead of the app freezing at boot; pass
## blocking = true to do it all at once (tests, the playthrough bot).
func run_offline_catchup(blocking: bool = false) -> void:
	if _pending_save.is_empty():
		return
	var saved_at := float(_pending_save.get("saved_at_unix", 0.0))
	if saved_at <= 0.0:
		return
	_start_catchup(Time.get_unix_time_from_system() - saved_at, blocking)


func _start_catchup(away: float, blocking: bool) -> void:
	if away < CATCHUP_SLICE_SECONDS:
		return
	_catchup_away = away
	_catchup_total = minf(away, MAX_OFFLINE_CATCHUP_SECONDS)
	_catchup_remaining = _catchup_total
	_catchup_before = _progress_snapshot()
	GameData.is_catching_up = true
	catchup_started.emit(away)
	if blocking:
		while _catchup_remaining > 0.0:
			_catchup_chunk(INF)
	else:
		_catchup_chunk(CATCHUP_SECONDS_PER_FRAME)


func is_catching_up() -> bool:
	return _catchup_remaining > 0.0


## 0..1 through the stepped part of the catch-up.
func catchup_progress() -> float:
	if _catchup_total <= 0.0:
		return 1.0
	return 1.0 - _catchup_remaining / _catchup_total


func _catchup_chunk(budget: float) -> void:
	var stepped := 0.0
	while _catchup_remaining > 0.0 and stepped < budget:
		var slice: float = minf(CATCHUP_SLICE_SECONDS, _catchup_remaining)
		GameData.simulate(slice)
		_catchup_remaining -= slice
		stepped += slice
	if _catchup_remaining <= 0.0:
		_finish_catchup()


func _finish_catchup() -> void:
	_catchup_remaining = 0.0
	GameData.is_catching_up = false
	var summary := _progress_delta(_catchup_before)
	# The night shift covers the rest of the absence, up to its window.
	var window := Progression.night_shift_window_seconds()
	var night_seconds := maxf(minf(_catchup_away, window) - _catchup_total, 0.0)
	summary["night_shift"] = Progression.run_night_shift(night_seconds) if night_seconds > 0.0 else {}
	summary["night_shift_blocker"] = Progression.night_shift_blocker()
	summary["window_seconds"] = window
	summary["unpaid_seconds"] = maxf(_catchup_away - maxf(window, _catchup_total), 0.0)
	last_catchup_summary = summary
	offline_catchup_finished.emit(_catchup_away, _catchup_total, summary)


## The playthrough bot's "player leaves for `seconds`": save, back-date the
## stamp, read it back and catch up. Returns the recap summary.
func debug_simulate_away(seconds: float) -> Dictionary:
	save_game()
	read_save_file()
	_pending_save["saved_at_unix"] = Time.get_unix_time_from_system() - seconds
	_start_catchup(seconds, true)
	var out := last_catchup_summary.duplicate(true)
	var paid := Progression.collect_night_shift()
	out["night_shift_paid"] = paid.get("gold", 0)
	return out


## What changed across a catch-up, for the returning-player recap.
func _progress_snapshot() -> Dictionary:
	var done := 0
	for c in GameData.contracts:
		if c.is_complete:
			done += 1
	return {
		"currency": GameData.currency,
		"reputation": GameData.reputation,
		"parts_sold": GameData.sales_total_parts,
		"gold_sold": GameData.sales_total_gold,
		"contracts_done": done,
		"factory_exp": GameData.factory_exp,
	}


func _progress_delta(before: Dictionary) -> Dictionary:
	var after := _progress_snapshot()
	return {
		"currency_earned": after["currency"] - before["currency"],
		"sales_gold": after["gold_sold"] - before["gold_sold"],
		"reputation_change": after["reputation"] - before["reputation"],
		"parts_shipped": after["parts_sold"] - before["parts_sold"],
		"contracts_done": after["contracts_done"] - before["contracts_done"],
		"factory_exp": after["factory_exp"] - before["factory_exp"],
		"defects_now": GameData.nc_parts_needing_player(),
		"offers_now": GameData.contract_offers.size(),
		"free_slots": GameData.max_active_contracts() - GameData.get_active_contracts().size(),
	}


# --- writing -------------------------------------------------------------


func save_game() -> bool:
	var data := GameData.to_save_dict()
	# Wall-clock stamp, deliberately NOT one of GameData's own accumulators:
	# this is the one place the game legitimately needs real-world time, to
	# measure how long the player was actually gone. Every in-game clock is an
	# accumulator precisely so it doesn't depend on this.
	data["saved_at_unix"] = Time.get_unix_time_from_system()

	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("Couldn't open save file for writing: %s" % FileAccess.get_open_error())
		return false
	file.store_string(JSON.stringify(data))
	file.close()
	game_saved.emit()
	return true


## Admin overlay's "Delete save": wipes the save and quits WITHOUT the
## on-close autosave writing the current shop straight back, so the next
## launch is a genuinely fresh game. (GameData is an autoload, so reloading
## the scene alone would keep the old shop in memory.)
func delete_save_and_quit() -> void:
	_ready_to_autosave = false
	delete_save()
	get_tree().quit()


## Wipes the save. The Settings overlay's "reset save" option (design doc
## Section 19) would call this behind a confirmation step.
func delete_save() -> bool:
	if not FileAccess.file_exists(SAVE_PATH):
		return false
	var err := DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))
	return err == OK
