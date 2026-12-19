extends Node2D
class_name Station

## Generic production station: holds at most one Part at a time (batching
## beyond that isn't modeled yet), runs it out, then hands it to
## next_station. Data-driven so one scene covers every station in the shop
## (see GameData). Once staffed by a Technician, it creates/routes parts on
## its own - see assign_technician() and _process().
##
## All player interaction (Queue, Collect, batch size, hiring, inserting a
## held Part, upgrading) now happens through StationDetailMenu, opened by
## tapping the station on the floor (main.gd hit-tests get_click_rect()). The
## floor itself is display-only: sprite, name, status, timer bar. The public
## methods below are that popup's whole surface for driving a Station.
##
## station_id, is_pipeline_entry, and next_station are wired externally by
## main.gd after every Station in GameData.PIPELINE_ORDER has been spawned.

enum StationType { QUEUE, BATCHED, AUTOMATIC }
enum State { IDLE, RUNNING, READY }

## Design doc Section 21.4/Section 4: Shelling's Tier 2+ behavior - "parallel
## independent timers" - is a genuinely different runtime model than every
## other station's one-Part/one-Timer-node setup, not just a bigger batch_cap.
## Each ShellingRun ticks its own elapsed time independently in
## _advance_parallel_shelling() below, rather than sharing the single
## _run_elapsed/_run_duration clock the rest of this class uses. Only used when
## uses_parallel_runs() is true (station_id=="shelling" and
## current_tier>=2); Tier 1 Shelling still runs through the normal
## current_part run-clock path unchanged.
class ShellingRun:
	var part: Part
	var elapsed: float = 0.0
	var duration: float

	func _init(p_part: Part, p_duration: float) -> void:
		part = p_part
		duration = max(p_duration, 0.01)

	var time_left: float:
		get: return max(duration - elapsed, 0.0)
	var is_done: bool:
		get: return elapsed >= duration

## Fallback local-space bounds for the name/status/timer stack below the
## sprite, unioned into get_click_rect() below. On its own this would badly
## undershoot for Burnout/Pour, whose shared full-size art (1254x1254) renders
## far bigger than Printing's (360x460) at the same 0.18 sprite scale.
const LABEL_STACK_RECT: Rect2 = Rect2(-20.0, 0.0, 150.0, 150.0)

## GameData.StationDef.id - lets StationDetailMenu match held Parts destined
## for this specific station without guessing from station_name.
var station_id: String = ""

## Every tier's sprite renders at this scale before any zoom compensation
## (see set_sprite_scale_multiplier()) - was previously hardcoded directly
## on the StationSprite node in station.tscn.
const BASE_SPRITE_SCALE: float = 0.18

@export var station_name: String = "Station"
@export var station_type: StationType = StationType.QUEUE

@export_range(1, 5, 1) var current_tier: int = 1:
	set(value):
		current_tier = clampi(value, 1, 5)
		if is_inside_tree():
			_update_sprite()

## Real seconds at the current timescale (see GameData.game_minutes_to_seconds()), not game minutes.
@export var timer_duration: float = 5.0
## -1 means unlimited (used by Ship, which has no batch cap).
## How many parts run together sharing one timer. Design doc Section 21.1:
## no longer derives rack space from this - rack_capacity below is a fully
## independent stat. batch_cap itself is still mostly a flat Tier 1 number
## except where a station's current_tier is documented to change it
## station-specifically (see _apply_tier_batch_effects() below) - printer
## instances and Abrasive Blast unlock more batching at higher tiers per
## Section 4's revised table; Shelling replaces batching with a different
## runtime model entirely at Tier 2+ (see shelling_active_parts below).
## General "every BATCHED station gets a bigger batch_cap at higher tiers"
## isn't implemented - Section 21.8 only calls out those three cases.
@export var batch_cap: int = 1
## How many parts can physically wait at this station (in the rack, not the
## active slot), completely independent of batch_cap now (design doc Section
## 21.1 - the old batch_cap-derived _rack_capacity() is gone). Every station
## starts at 1 - a small desk-like holding spot - and grows via its own
## purchase, try_upgrade_rack() below. Capped at RACK_SLOT_COUNT worth of
## slots (10) since that's a hard UI limit - see StationDetailMenu's fixed
## 10-button rack grid.
@export var rack_capacity: int = 1
const MAX_RACK_CAPACITY: int = 10
## One texture per tier, index 0 = Tier 1 ... index 4 = Tier 5.
## Leave empty (or entries null) for stations without art yet; a placeholder is used instead.
@export var tier_sprites: Array[Texture2D] = []
## Per-station fudge factor on top of BASE_SPRITE_SCALE, for a real photo
## asset whose native resolution doesn't match the ~360-460px most station
## art assumes (bug fix, design feedback: "the cleaner is a bit larger than
## the rest" - cleaner_1/2/3.png are 1254x1254, the same resolution class as
## Burnout/Pour's real art, but Clean sits packed into a tight row of small
## Print Room stations rather than having a whole room mostly to itself like
## Burnout/Pour do). 1.0 (no change) for every station except Clean.
@export var sprite_scale_override: float = 1.0
## Real per-state art (Clean is the first station to get this - see
## cleaner_1/2/3.png) - index 0 = idle, 1 = running, 2 = ready. Distinct from
## tier_sprites above, which is indexed by current_tier: a station can only
## ever have ONE of these two art systems active at a time (state_sprites
## wins if both are somehow populated - see _update_sprite()), since tier
## and state are two different axes a single static photo can't represent
## at once. Leave empty for a station without real per-state art; falls back
## to tier_sprites, then the generic tinted placeholder, same as before.
@export var state_sprites: Array[Texture2D] = []

## True only for the first station in GameData.PIPELINE_ORDER (Printing) -
## the only place a brand new Part gets created rather than received.
## Exported (default true) so station.tscn's own standalone preview instance
## behaves like Printing when run directly; main.gd overrides this for all
## 11 real instances based on their actual position in the pipeline.
@export var is_pipeline_entry: bool = true
## Where a finished Part goes next; null for Ship, the last station.
var next_station: Station = null

var current_state: State = State.IDLE
var batch_size: int = 1
var current_part: Part = null
## Parts waiting their turn once current_part is running - design doc
## Section 7's "station queue rack". This is buffering slack, NOT the real
## simultaneous multi-part batching from Section 4/17 (still not built):
## rack parts still process one at a time through current_part, sequentially,
## they just don't have to wait for an upstream station to hold onto them.
var queue_rack: Array[Part] = []
## Design request, this session: multiple technicians can now be assigned to
## the same station at once (previously a station only ever had one, which
## replaced whoever was there before). See active_worker below for who
## actually runs the station's automation at any given moment - being
## assigned here doesn't by itself mean "working here."
var assigned_technicians: Array[Technician] = []
## Whichever ONE assigned technician is currently physically present AND
## actually running this station's automation right now - "there shouldn't
## be more than one technician working a station." Claimed by whoever
## arrives first while nobody else holds it (see _technician_act()), cleared
## the moment that technician leaves (_travel_if_worthwhile()) or gets
## unassigned. Anyone else assigned who's ALSO physically present (e.g.
## arrived carrying a part bound here after someone else already claimed the
## slot) is a mere visitor - see _technician_act_as_visitor() - they can
## still drop cargo into the rack, just don't compete to run the machine.
var active_worker: Technician = null

## Player report, this session: "the pathing algorithm for the technicians
## is still messed up... id like there to be no point in time where
## technicians are operating at the same station... maybe they need to be
## calculating ahead of time their route and making that known to other
## technicians so they will not path to the same station" - exactly this
## field. Set the instant a technician COMMITS to traveling here
## (_travel_if_worthwhile() below), not when they arrive - active_worker
## alone only ever reflected who's already physically present, leaving a
## real window where a second (or third) technician, evaluating their own
## next move on some other station this same frame, had no way to see that
## this one was already spoken for and could independently commit to the
## exact same destination. The old defense against that
## (GameData.closest_assigned_technician_distance(), a live real-time "who's
## closer" race) had a real gap of its own: a tie (equally distant, common
## when two technicians start out parked together) resolved in NOBODY's
## favor, so neither backed off. A reservation claimed synchronously the
## moment a decision is made closes that race outright, regardless of
## processing order or distance ties - see Technician._priority_tier_for(),
## which now treats a station with someone else already incoming exactly
## like one with someone else already active_worker. Cleared the instant
## that technician actually arrives (Technician.tick()'s arrival branch) or
## gets unassigned from this specific station (unassign_technician() below).
var incoming_technician: Technician = null
var _has_tiered_art: bool = false
var _has_state_art: bool = false
## Station art from the current StationArt set (8-bit or AI) - when present
## it replaces the tier/state/placeholder art above, and is sized to fit
## ART_BOX whatever its texture size.
var _has_set_art: bool = false
var _art_running: bool = false
var _zoom_scale: float = 1.0
## World px the set art fits inside, and where its bottom edge sits (just
## above the floor label, which starts 66px below the station origin).
const ART_BOX: float = 80.0
const ART_BASE_Y: float = 62.0
const SPRITE_ORIGIN := Vector2(32.0, 32.0)

## How long the interaction-flourish animation holds each state_sprites frame
## before advancing to the next one (design request: "an animation that
## plays when a technician interacts with the station").
##
## Derived from the interaction's own length rather than hardcoded, so the three
## frames always land on the last one exactly as the interaction ends instead of
## being cut off mid-cycle or finishing early and holding. This was a fixed
## 0.5s, tuned against Technician's old real-seconds INTERACT_SECONDS of 1.5s -
## once interaction length became timescale-derived
## (Technician.interact_seconds()), a fixed frame time would have let the
## flourish finish in the first sixth of the interaction and sit frozen.
const INTERACT_ANIM_FRAME_COUNT: int = 3

func _interact_anim_frame_seconds() -> float:
	return Technician.interact_seconds() / float(INTERACT_ANIM_FRAME_COUNT)
var _interact_anim_elapsed: float = 0.0

## Parallel-shelling-only state (design doc Section 21.4) - see
## uses_parallel_runs(). shelling_active_parts holds one ShellingRun per
## Part currently mid-cycle, up to batch_cap of them running at once, each on
## its own independent clock. shelling_ready_parts holds Parts whose run
## finished but haven't been sent/collected onward yet - the parallel
## equivalent of a single READY current_part, except there can be several at
## once here. Both empty, always, for every station except Shelling at
## current_tier >= 2.
var shelling_active_parts: Array[ShellingRun] = []
var shelling_ready_parts: Array[Part] = []


## Whether this Station is currently running Shelling's Tier 2+ parallel
## model rather than the normal single current_part run-clock model -
## design doc Section 4: "Shelling: single part at Tier 1; parallel
## independent timers at Tier 2+." Checked before almost every state-mutating
## method below so the exact same Station scene/script serves both models
## without duplicating the whole class.
## Stations whose finished parts sit in shelling_ready_parts and whose
## running parts are ShellingRuns instead of one current_part: Tier 2+
## Shelling (each part its own timer, started the moment it goes in) and
## every batch station (see is_batch_station()). The two share only this
## bookkeeping - how a run STARTS is completely different.
func uses_parallel_runs() -> bool:
	return (station_id == "shelling" and current_tier >= 2) or is_batch_station()


## Burnout, Clean and UV Cure run a load per cycle (user request,
## 2026-10-03). A part put in is loaded into batch_load and WAITS - no timer
## runs - until the next cycle is started: by the technician when present
## (_try_start_batch_cycle(), once the load is full, nothing more is coming,
## or it's waited BATCH_FILL_WAIT), or by the player at an unstaffed station
## (start_batch_cycle_manually()). Everything in the load then runs on one
## shared clock. Load size is batch_cap, from GameData.BATCH_TIER_LOAD_CAP.
## Parts that don't fit in the load wait on the queue rack, and the rack is
## always loaded first.
func is_batch_station() -> bool:
	return GameData.BATCH_TIER_LOAD_CAP.has(station_id)


## Parts loaded into a batch station's machine, waiting for the next cycle.
## Saved.
var batch_load: Array[Part] = []
## Seconds the current part-full load has been waiting for a cycle start.
var _batch_wait: float = 0.0


## The machine is free to load: no cycle running and the last cycle's
## parts all unloaded.
func _batch_machine_free() -> bool:
	return shelling_active_parts.is_empty() and shelling_ready_parts.is_empty()

## Design doc Section 9, "Push Through" - Pour only. Armed by
## StationDetailMenu's Push Through checkbox (only shown for the Pour
## station); consumed the moment the NEXT part actually starts running here
## (_start_running() stamps it onto that part and disarms this, a one-shot
## per-part choice rather than a sticky mode) - see Part.is_push_through and
## _resolve_push_through() below.
var push_through_armed: bool = false

@onready var station_sprite: Sprite2D = $StationSprite
@onready var name_label: Label = $NameLabel
@onready var status_label: Label = $StatusLabel
@onready var timer_bar: ProgressBar = $TimerBar
@onready var timer_bar_label: Label = $TimerBar/TimerBarLabel

## The active slot's run clock. Was a real `Timer` node ($StationTimer, since
## removed from station.tscn) until the save/load work - a Timer node's
## time_left can't be written back on load, and a Timer only advances with the
## SceneTree's own delta, so offline catch-up couldn't fast-forward it either.
## Both are solved by owning the clock as plain floats advanced in _process():
## the pair round-trips through a save file, and GameData.simulate() can step
## it by an arbitrary delta. Deliberately the same elapsed/duration/time_left
## shape ShellingRun above already used, so the two run models now agree
## rather than one being a node and the other an accumulator.
var _run_elapsed: float = 0.0
var _run_duration: float = 0.0

var run_time_left: float:
	get: return max(_run_duration - _run_elapsed, 0.0)


func _ready() -> void:
	_apply_tier_batch_effects()
	batch_size = batch_cap

	name_label.text = station_name

	ThemeManager.station_art_changed.connect(func(_style): _update_sprite())

	timer_bar.min_value = 0.0
	timer_bar.max_value = max(timer_duration, 0.01)

	_update_sprite()
	_update_display()


## Called by main.gd whenever camera zoom changes. multiplier is applied on
## top of BASE_SPRITE_SCALE, letting the floor shrink sprites a bit extra at
## high magnification (low zoom) so stations don't feel oversized zoomed all
## the way in. get_click_rect() reads station_sprite.scale live, so the
## clickable area shrinks right along with the visible sprite.
func set_sprite_scale_multiplier(multiplier: float) -> void:
	_zoom_scale = multiplier
	_apply_sprite_scale()


func _apply_sprite_scale() -> void:
	if _has_set_art and station_sprite.texture != null:
		var size := station_sprite.texture.get_size()
		var k := ART_BOX / maxf(size.x, size.y) * _zoom_scale
		station_sprite.scale = Vector2(k, k)
		station_sprite.position = Vector2(SPRITE_ORIGIN.x, ART_BASE_Y - size.y * k * 0.5)
	else:
		station_sprite.scale = Vector2.ONE * BASE_SPRITE_SCALE * _zoom_scale * sprite_scale_override
		station_sprite.position = SPRITE_ORIGIN


## The set art has a separate "running" picture for some machines.
func _is_running_visual() -> bool:
	return current_state == State.RUNNING or not shelling_active_parts.is_empty()


func _process(delta: float) -> void:
	# Visuals only. Every clock and every state change this station makes now
	# happens in simulate_step() below, driven by GameData.simulate(), so that
	# offline catch-up can step the sim without the SceneTree running - see
	# GameData.simulate()'s own comment for why the split exists.
	if GameData.is_catching_up:
		return

	_update_timer_bar_readout()

	if _has_set_art and _is_running_visual() != _art_running:
		_update_sprite()
	if _has_state_art:
		if _is_interact_animating():
			_interact_anim_elapsed += delta
		else:
			_interact_anim_elapsed = 0.0
		_apply_state_sprite()


## One step of this station's actual simulation, called by GameData.simulate()
## rather than by the SceneTree. Ordering inside matters: the run clock is
## advanced (and a finished run resolved) before the technician loop, so a part
## that just became READY is actionable on this same step instead of the next.
func simulate_step(delta: float) -> void:
	if current_state == State.RUNNING or not shelling_active_parts.is_empty():
		GameData.record_station_busy(station_id, delta)
	if is_batch_station() and _batch_machine_free():
		# Parts that queued on the rack while a cycle ran go in once it's
		# unloaded - otherwise they sat on the rack with the fill-wait clock
		# stopped, and the route planner never saw a load worth starting.
		_top_up_batch_load()
		if not batch_load.is_empty():
			_batch_wait += delta
	if uses_parallel_runs():
		_advance_parallel_shelling(delta)
	elif current_state == State.RUNNING:
		# Completion fires from here now rather than a Timer node's `timeout`
		# signal (see _run_elapsed above).
		_run_elapsed += delta
		if _run_elapsed >= _run_duration:
			_on_run_finished()

	# Design request, an earlier session: several technicians can be assigned
	# here at once now - iterate a duplicate defensively (an unassign triggered
	# mid-loop, while unlikely, would otherwise mutate assigned_technicians
	# out from under this for-loop).
	for tech: Technician in assigned_technicians.duplicate():
		if tech.current_station_id == station_id:
			_technician_act(tech)


## Ticks every in-progress ShellingRun independently (design doc Section
## 21.4) - each Part finishes on its own schedule rather than all together.
## Iterates a duplicate since _finish_shelling_run() below mutates
## shelling_active_parts (the real array) while this loop is still running.
func _advance_parallel_shelling(delta: float) -> void:
	for run in shelling_active_parts.duplicate():
		run.elapsed += delta
		if run.is_done:
			_finish_shelling_run(run)


## Paints the timer bar and its embedded countdown text from whichever run
## model this station is using. Split out of the old _process_parallel_shelling()
## and the old inline RUNNING branch so that both models' *visual* half sits
## here, on the visuals-only side of the simulate_step() split above.
func _update_timer_bar_readout() -> void:
	if uses_parallel_runs():
		if shelling_active_parts.is_empty():
			_clear_timer_bar()
			return
		# The single bar can only fill for one run, so it tracks whichever
		# finishes first - but the LABEL lists every run's remaining time.
		# Showing only the soonest meant a player with several parts shelling in
		# parallel could see just one countdown and had no way to tell how far
		# along the others were ("i cant see the timers on both parts in the
		# sheller when there is more than one part in work").
		var soonest := _soonest_shelling_run()
		timer_bar.max_value = max(soonest.duration, 0.01)
		timer_bar.value = soonest.time_left
		timer_bar_label.text = _parallel_timer_text()
	elif current_state == State.RUNNING:
		timer_bar.value = run_time_left
		timer_bar_label.text = "%.1fs" % run_time_left


## Whichever parallel run finishes first. Shared by the timer bar (which fills
## against it) and _update_parallel_state()'s callers.
func _soonest_shelling_run() -> ShellingRun:
	var soonest: ShellingRun = shelling_active_parts[0]
	for run in shelling_active_parts:
		if run.time_left < soonest.time_left:
			soonest = run
	return soonest


## Parallel runs sorted soonest-first. Sorting rather than showing them in
## slot order keeps the leftmost number matching what the bar itself is
## filling toward, so the two readouts never disagree.
func _shelling_runs_by_soonest() -> Array:
	var runs: Array = shelling_active_parts.duplicate()
	runs.sort_custom(func(a, b): return a.time_left < b.time_left)
	return runs


## How many countdowns fit across TimerBar's 150px before the text overflows
## the bar. Anything past this collapses into a "+N" tail rather than being
## silently dropped.
const MAX_TIMERS_ON_FLOOR: int = 3


## Compact multi-run countdown for the floor's timer bar - times only, no part
## numbers (there's no room, and the Station Detail Menu carries the labelled
## version via _parallel_shelling_status_text()).
func _parallel_timer_text() -> String:
	var runs := _shelling_runs_by_soonest()
	if runs.size() == 1:
		return "%.1fs" % runs[0].time_left
	var shown: Array[String] = []
	for i in mini(runs.size(), MAX_TIMERS_ON_FLOOR):
		shown.append("%.0fs" % runs[i].time_left)
	var text := " / ".join(PackedStringArray(shown))
	if runs.size() > MAX_TIMERS_ON_FLOOR:
		text += " +%d" % (runs.size() - MAX_TIMERS_ON_FLOOR)
	return text


## Moves queue-rack parts into the machine while there's room - the rack
## is always loaded before anything newly arriving.
func _top_up_batch_load() -> void:
	if not _batch_machine_free():
		return
	while batch_load.size() < batch_cap and not queue_rack.is_empty():
		batch_load.append(queue_rack.pop_front())


## Technician-started cycle: needs a technician physically present, and only
## goes once the load is worth running (_batch_should_start()).
func _try_start_batch_cycle() -> bool:
	if not is_technician_present():
		return false
	_top_up_batch_load()
	if not _batch_machine_free() or not _batch_should_start():
		return false
	_start_batch_cycle()
	return true


## The player's Start Cycle button at a station nobody is running.
func can_start_batch_cycle_manually() -> bool:
	return is_batch_station() and not is_technician_present() and _batch_machine_free() \
		and (not batch_load.is_empty() or not queue_rack.is_empty())


func start_batch_cycle_manually() -> bool:
	if not can_start_batch_cycle_manually():
		return false
	_top_up_batch_load()
	_start_batch_cycle()
	return true


func _start_batch_cycle() -> void:
	var duration := _effective_timer_duration()
	for part in batch_load:
		if push_through_armed:
			part.is_push_through = true
			push_through_armed = false
		shelling_active_parts.append(ShellingRun.new(part, duration))
	batch_load.clear()
	_batch_wait = 0.0
	_update_parallel_state()
	_update_display()


## A technician starts the cycle when the load is full, when nothing more is
## on its way here (no point waiting), or once it's waited BATCH_FILL_WAIT.
func _batch_should_start() -> bool:
	if batch_load.is_empty():
		return false
	if batch_load.size() >= batch_cap:
		return true
	if _batch_wait >= GameData.game_minutes_to_seconds(GameData.BATCH_FILL_WAIT_GAME_MINUTES):
		return true
	return not _parts_still_coming()


func _parts_still_coming() -> bool:
	var my_index := GameData.PIPELINE_ORDER.find(station_id)
	for part in GameData.active_parts:
		if part.current_station_index < my_index and not GameData.nc_shelf.has(part) \
				and not part.scan_to_learn and not queue_rack.has(part) and not batch_load.has(part):
			return true
	return false


func _start_shelling_run(part: Part) -> void:
	# Push Through (design doc Section 21.6, generalized beyond Pour) - same
	# one-shot arm/consume pattern as _start_running() above, just against
	# whichever Part starts the next parallel run instead of the single
	# current_part.
	if push_through_armed:
		part.is_push_through = true
		push_through_armed = false
	shelling_active_parts.append(ShellingRun.new(part, _effective_timer_duration()))
	_update_parallel_state()
	_update_display()


func _finish_shelling_run(run: ShellingRun) -> void:
	shelling_active_parts.erase(run)
	if run.part.is_push_through:
		_resolve_push_through(run.part)
		return
	var part := run.part
	part.status = Part.Status.READY_TO_ROUTE
	_maybe_flag_defect(part, run.duration)
	if part.is_defective:
		GameData.quarantine_part(part)
	else:
		shelling_ready_parts.append(part)
	_update_parallel_state()
	_fill_active_slot_if_possible()
	_update_display()


## Empties the single active slot and returns the part that was in it, then
## pulls the next racked part in (used when a finished part leaves for the
## NC shelf or is retired, rather than waiting to be collected).
func _take_active_part() -> Part:
	var part := current_part
	current_part = null
	current_state = State.IDLE
	_fill_active_slot_if_possible()
	_update_display()
	return part


## Keeps current_state a reasonable aggregate for parallel shelling, so every
## generic reader of current_state (get_overview_status() callers, the
## Station Detail Menu, Technician._priority_tier_for()'s READY/IDLE checks)
## still sees something sensible: READY takes priority (there's something to
## collect/route), then RUNNING (at least one run in progress), else IDLE.
func _update_parallel_state() -> void:
	if not shelling_ready_parts.is_empty():
		current_state = State.READY
	elif not shelling_active_parts.is_empty():
		current_state = State.RUNNING
	else:
		current_state = State.IDLE


## One-time migration for a Shelling station that was already running a Part
## the normal single-current_part way (Tier 1) at the moment it crossed into
## Tier 2 - without this, that in-progress run would keep ticking under the
## old single run clock (which _process() stops advancing entirely once
## uses_parallel_runs() flips
## true, leaving current_part silently stuck instead of visibly wrong. Wraps
## whatever time was already spent into a ShellingRun with the same time_left
## the player was already looking at, then hands off to the parallel model.
func _migrate_to_parallel_shelling() -> void:
	if current_part == null:
		return
	# A finished-but-uncollected part (only possible from a save made before
	# Burnout used loads) is already done - don't run it again.
	if current_state == State.READY:
		shelling_ready_parts.append(current_part)
		current_part = null
		_update_parallel_state()
		return
	var duration := timer_bar.max_value
	var time_left := run_time_left
	_stop_run_clock()
	var run := ShellingRun.new(current_part, duration)
	run.elapsed = max(duration - time_left, 0.0)
	current_part = null
	shelling_active_parts.append(run)
	_update_parallel_state()
	_update_display()


## Called every frame a technician is physically here (Technician.tick()
## keeps them "present" - i.e. tech.current_station_id == station_id, see
## _process()'s loop above - while they're on their post-action interact
## cooldown too, so this just re-checks and
## no-ops until that clears). Tries exactly ONE real interaction - deposit a
## carried part bound here, ship/hand off a ready part, or load the active
## slot from the rack/Awaiting Transfer/a new contract - and if it did
## something, gives the technician a brief real pause
## (Technician.begin_interacting()) before this fires again, representing
## physically handling it rather than instant teleportation. There's no
## fixed "stand around" timer: if there's truly nothing left to interact
## with here and this technician covers more than one station, they head
## straight to the next one in rotation (Technician.start_traveling_to()) -
## a solo-station technician just keeps re-checking here forever instead.
func _technician_act(tech: Technician) -> void:
	if tech.is_interacting:
		return

	# Design request, this session: "only the first one to get there will
	# stay at that station" - claiming happens purely by being the first
	# present technician to reach this point while nobody else holds the
	# slot, regardless of whether they end up finding anything to do.
	if active_worker == null:
		active_worker = tech

	if active_worker != tech:
		_technician_act_as_visitor(tech)
		return

	# Before anything else: a Part this technician can never deliver has to stop
	# being their problem, or it poisons every decision below.
	_release_undeliverable_cargo(tech)

	if _deposit_one_carried_part(tech):
		tech.begin_interacting()
		return

	if _has_ready_part_to_send() and _try_send_to_next_station(tech):
		tech.begin_interacting()
		return

	# Delivering cargo already picked up takes priority over starting brand
	# new local work - without this, a technician working a station that
	# always has more to do (an entry station with contracts queued, or a
	# rack that keeps refilling) would never actually leave to deliver a Part
	# sitting in carried_parts, since _fill_active_slot_if_possible() below
	# would just keep "succeeding" here forever. _deposit_one_carried_part()
	# above already handled anything bound HERE - this is specifically about
	# something bound elsewhere, which only pick_next_station() can route to.
	# Note the `and _travel_if_worthwhile(...)`: deferring local work is only
	# justified if they actually set off somewhere. It used to return
	# unconditionally, so a technician holding cargo they couldn't deliver right
	# now (destination full, or - before _release_undeliverable_cargo() above -
	# a station they no longer work at) skipped local work forever while
	# shuttling between their other stations. Reported as being "caught between
	# grinding and the printer but carrying something for burnout," with
	# Grinding sitting idle next to a part they refused to load.
	# Deliver cargo before local work - but only cargo that can actually be
	# delivered right now. If every carried part's destination is full, the
	# technician used to skip the work in front of them at every stop while
	# wandering between stations (each visit wasted, tripping the bounce
	# fail-safe) - exposed once every technician covered every station.
	if (not tech.carried_parts.is_empty()
			and tech.has_multiple_real_stations()
			and _has_deliverable_cargo_elsewhere(tech)
			and _travel_if_worthwhile(tech)):
		return

	# Not just _auto_queue_if_possible(): a station that's been idle and
	# staffed since before anything was ever held (so its slot never had a
	# "just freed up" moment to react to) still needs to notice a Part
	# sitting in Awaiting Transfer bound for it - see
	# _claim_held_parts_bound_here(). _fill_active_slot_if_possible() tries
	# that before falling through to auto-queue. _has_open_slot_to_fill()
	# rather than a plain "current_state == IDLE" check specifically so a
	# parallel-shelling station with SOME slots busy and one free still gets
	# noticed - current_state alone can't distinguish "fully busy" from
	# "partially busy with room for one more" once there's more than one slot.
	# (A batch station also claims a held part bound here, the same rule
	# has_actionable_work() predicts with.)
	if (_has_open_slot_to_fill() or _batch_claim_waiting()) and _fill_active_slot_if_possible():
		tech.begin_interacting()
		return

	if tech.has_multiple_real_stations():
		_travel_if_worthwhile(tech)


## A technician physically here but NOT the active worker - someone else
## already claimed that role. Design request, this session: "there shouldn't
## be more than one technician working a station but they can transfer a
## part into the queue rack if they have one." Tries exactly one cargo
## deposit (the only thing a visitor can meaningfully do), then - whether
## that succeeded or there was nothing to deposit - immediately looks
## elsewhere rather than lingering with no ongoing role here. In practice
## this mostly only happens for a technician carrying cargo bound here (a
## non-cargo technician should already have excluded this station as a
## candidate once someone else claimed it - see
## Technician._priority_tier_for()) or for the rare loser of a same-tick race
## to claim an unclaimed station.
func _has_deliverable_cargo_elsewhere(tech: Technician) -> bool:
	for part in tech.carried_parts:
		var destination_id := GameData.next_station_id_for(part)
		if destination_id == station_id:
			continue
		var destination: Station = GameData.station_by_id.get(destination_id)
		if destination != null and destination.can_accept_part() \
				and tech.real_assigned_station_ids().has(destination_id):
			return true
	return false


func _technician_act_as_visitor(tech: Technician) -> void:
	if _deposit_one_carried_part(tech):
		tech.begin_interacting()
		return
	if tech.has_multiple_real_stations():
		_travel_if_worthwhile(tech)


## Only actually sends tech walking if Technician.pick_next_station() found
## somewhere that genuinely has something to do - it now returns tech's own
## current_station_id (a "stay put" signal) when every other assigned
## station is equally unworthwhile, rather than always picking a "best of
## nothing" candidate. Calling Technician.start_traveling_to() with tech's
## own current station would be a real bug, not just a no-op: it
## unconditionally sets is_traveling=true and clears current_station_id to
## "", which would make presence checks go false for an instant even though
## they never actually left, and previously caused two technicians with
## nothing productive to do at either of their two stations to walk back and
## forth between them forever (reported as technicians "stuck bouncing back
## and forth between 2 stations") - each arrival found the exact same
## "nothing to do" verdict and immediately turned around again. Also
## releases active_worker if tech was holding it, so whoever's left present
## (if anyone) can claim it next.
## Returns whether it actually sent tech anywhere. Callers rely on that: a
## "stay put" verdict must fall through to local work rather than being treated
## as "travel handled, nothing more to do here."
func _travel_if_worthwhile(tech: Technician) -> bool:
	var next_id := tech.pick_next_station(GameData.station_by_id)
	# Bounce fail-safe (see Technician.record_departure()): if leaving here
	# would complete a streak of wasted trips, the stations involved just got
	# suppressed - so re-plan, which usually means staying put.
	if next_id != tech.current_station_id and tech.record_departure():
		next_id = tech.pick_next_station(GameData.station_by_id)
	if next_id != tech.current_station_id:
		if active_worker == tech:
			active_worker = null
		# Claim the destination the instant the decision is made, not on
		# arrival - see incoming_technician's own comment above for why this
		# specifically is what closes the "two technicians pick the same
		# open station" race. (The destination can also be the NC shelf's
		# pickup side, which isn't a Station.)
		GameData.reserve_destination(tech, next_id)
		tech.start_traveling_to(next_id)
		return true
	return false


## Whether there's a real reason for the assigned technician to come here
## right now - used by Technician.pick_next_station() (design doc Section
## 7's routing strategy) to decide where's actually worth walking to next,
## instead of guessing blindly. Mirrors the same checks _technician_act()
## itself would make on arrival, just evaluated remotely.
func has_actionable_work() -> bool:
	if _has_ready_part_to_send():
		return true
	# A batch station claims held parts bound for it on arrival
	# (_fill_parallel_slot_if_possible()), but _has_open_slot_to_fill() below
	# only sees what's already here - so a part waiting in Awaiting Transfer
	# for Clean drew nobody, and every batch station downstream waited on it
	# forever (a 3-part stall found in the 2026-10-18 playthroughs).
	if _batch_claim_waiting():
		return true
	if _has_open_slot_to_fill():
		# For a batch station an "open slot" already means a load is ready to
		# start - see _has_open_slot_to_fill().
		if is_batch_station() or not queue_rack.is_empty():
			return true
		for part in GameData.held_parts:
			if GameData.next_station_id_for(part) == station_id:
				return true
		# Bug fix (this session): this used to say yes here purely because a
		# contract existed, without checking can_start_new_work() - so a
		# pipeline-entry station paused by the new backpressure gate (see
		# that method's comment) still claimed to have real work. A
		# technician chasing that false signal would arrive, find
		# _fill_active_slot_if_possible() correctly refuse to do anything,
		# and - since the backpressure state hadn't changed - still see this
		# same station as the "best" option again shortly after leaving,
		# producing exactly the same "stuck bouncing back and forth"
		# symptom the earlier NOTHING_TIER fix was meant to end, just with a
		# blocked entry station standing in for "nothing to do anywhere."
		# Must agree exactly with what _auto_queue_if_possible() would actually
		# do on arrival - see GameData.has_print_order().
		if is_pipeline_entry and can_start_new_work() and GameData.has_print_order():
			return true
	return false


## What, if anything, this station needs the player for right now - drives
## the Hud's Attention button (design doc 27.6) and is meant to drive floor
## status badges later. Empty when nothing; otherwise {"priority": int,
## 0 = most urgent, "label": String}. Only counts what no technician will do
## on their own: defects (technicians never fix them, so even a staffed
## station asks), and Collect/Queue at a station with nobody assigned.
## Priorities are shared with Attention.collect()'s non-station items.
func attention_need() -> Dictionary:
	for part in _parts_here():
		if part.is_defective:
			return {"priority": 0, "label": "Defect - %s" % GameData.DEFECT_CATEGORY_LABEL[part.defect_category]}
	if station_type == StationType.AUTOMATIC or not assigned_technicians.is_empty():
		return {}
	if _has_ready_part_to_send():
		return {"priority": 1, "label": "Ready to collect"}
	if can_start_batch_cycle_manually():
		return {"priority": 3, "label": "Loaded - start the cycle"}
	if is_pipeline_entry and current_part == null and can_start_new_work() \
			and GameData.has_print_order():
		return {"priority": 3, "label": "Ready to start a print"}
	return {}


## The status badge drawn on the floor over this station (design doc 27.7):
## "attention" when it needs the player - exactly attention_need(), so the
## badge and the Attention button never disagree - "ready" when finished
## parts are waiting to move on (a technician will handle them), "running"
## while working, "" when idle with nothing to do.
func floor_badge() -> String:
	if station_type == StationType.AUTOMATIC:
		return ""
	if not attention_need().is_empty():
		return "attention"
	if _has_ready_part_to_send():
		return "ready"
	if current_state == State.RUNNING or not shelling_active_parts.is_empty():
		return "running"
	return ""


## Every Part physically at this station, in whichever slot model it uses.
func _parts_here() -> Array[Part]:
	var parts: Array[Part] = []
	if current_part != null:
		parts.append(current_part)
	for run in shelling_active_parts:
		parts.append(run.part)
	parts.append_array(shelling_ready_parts)
	parts.append_array(batch_load)
	parts.append_array(queue_rack)
	return parts


## Whether there's currently a finished Part here worth a technician carrying
## onward - current_part (normal model) or the front of shelling_ready_parts
## (parallel shelling, design doc Section 21.4, where more than one Part can
## be simultaneously done at once).
func _has_ready_part_to_send() -> bool:
	if uses_parallel_runs():
		return not shelling_ready_parts.is_empty()
	return current_state == State.READY and current_part != null

## Whether there's an empty slot a technician could load right now -
## current_part == null (normal model) or fewer running ShellingRuns than
## batch_cap (parallel shelling) - see _technician_act()'s own comment for
## why this can't just be "current_state == IDLE" once a station can be
## simultaneously part-busy and part-free.
func _has_open_slot_to_fill() -> bool:
	if is_batch_station():
		# "Worth a technician's visit to start a cycle" - must match exactly
		# what _try_start_batch_cycle() would do on arrival.
		if not _batch_machine_free():
			return false
		var loadable := mini(batch_cap, batch_load.size() + queue_rack.size())
		if loadable == 0:
			return false
		return loadable >= batch_cap or _batch_wait >= GameData.game_minutes_to_seconds(GameData.BATCH_FILL_WAIT_GAME_MINUTES) \
			or not _parts_still_coming()
	if uses_parallel_runs():
		return shelling_active_parts.size() < max(batch_cap, 1)
	return current_part == null


## Whether this station is currently being actively worked - i.e.
## active_worker is set. Public since it's needed outside this class (design
## doc-adjacent bug fix, this session): a station's manual Collect action
## used to be hidden entirely whenever a technician was assigned here at
## all, even if that technician was off working a different station of
## theirs and might not physically be back for a while. With only a handful
## of technicians now covering a much longer pipeline (Section 21 added
## Clean/Patching/Mold Prep), a Ready Part could sit stuck indefinitely with
## no way for the player to intervene - reported as "there's no way for
## parts to make it to ship." See collect_ready_part()'s own comment for the
## actual fix, and active_worker's own comment for what "actively worked"
## means now that several technicians can be assigned at once.
func is_technician_present() -> bool:
	return active_worker != null


## Extra slop added around the sprite+label bounds below so a tap doesn't
## have to land pixel-perfect - real clicks routinely miss a tight hit box
## by tens of pixels, and this is meant to be touch-friendly per the design doc.
const CLICK_PADDING: float = 24.0

## Local-space bounds main.gd hit-tests a floor tap against to open this
## station's detail menu: the sprite's actual current on-screen footprint
## (Sprite2D.get_rect() already accounts for its texture size and centered
## origin, scaled by the sprite's own scale) unioned with the label stack
## below it, then padded. Computed fresh each call since it depends on
## whatever texture is currently assigned, not a fixed guess - see the
## LABEL_STACK_RECT comment.
## Admin overlay: jump every in-progress run to its finish line so the next
## simulate step completes it through the normal path.
func debug_finish_run() -> void:
	if current_state == State.RUNNING:
		_run_elapsed = _run_duration
	for run in shelling_active_parts:
		run.elapsed = run.duration


func get_click_rect() -> Rect2:
	return get_sprite_rect().merge(LABEL_STACK_RECT).grow(CLICK_PADDING)


## The sprite's current footprint in station-local space, at its live scale.
func get_sprite_rect() -> Rect2:
	var local_sprite_rect := station_sprite.get_rect()
	return Rect2(
		station_sprite.position + local_sprite_rect.position * station_sprite.scale,
		local_sprite_rect.size * station_sprite.scale
	)


## Whether this station can currently take an incoming Part. Ship never
## holds parts - it credits and discards them instantly - so it always has
## room. Otherwise: room if the active slot is free, or the queue rack has
## space (see rack_capacity).
func can_accept_part() -> bool:
	if station_type == StationType.AUTOMATIC:
		return true
	if is_batch_station():
		if _batch_machine_free() and batch_load.size() + queue_rack.size() < batch_cap:
			return true
		return queue_rack.size() < rack_capacity
	if _has_open_slot_to_fill():
		return true
	return queue_rack.size() < rack_capacity


## Called by the previous station in the pipeline (or StationDetailMenu,
## inserting a held Part directly) to hand off a finished Part. Starts
## running immediately if there's an open slot, otherwise waits in the queue
## rack until _fill_active_slot_if_possible() pulls it forward. Parallel
## shelling (design doc Section 21.4) can have more than one open slot at
## once - see _has_open_slot_to_fill()/_start_shelling_run().
func receive_part(part: Part) -> void:
	part.current_station_index += 1

	if station_type == StationType.AUTOMATIC:
		_ship_part(part)
		return

	part.status = Part.Status.IN_STATION

	# Every arriving part joins the BACK of the line: parts already waiting on
	# the queue rack always go in first (user request, 2026-10-03), and
	# whatever doesn't fit waits on the rack.
	if is_batch_station():
		queue_rack.append(part)
		_top_up_batch_load()
		_update_display()
		return

	if uses_parallel_runs():
		queue_rack.append(part)
		while _has_open_slot_to_fill() and not queue_rack.is_empty():
			_start_shelling_run(queue_rack.pop_front())
		_update_display()
		return

	queue_rack.append(part)
	if current_part == null:
		current_part = queue_rack.pop_front()
		_start_running()

	_update_display()


func _ship_part(part: Part) -> void:
	part.status = Part.Status.SHIPPED
	var contract := GameData.get_contract(part.contract_id)
	if part.learning_only:
		GameData.retire_learning_part(part, station_id)
		status_label.text = "Retired learning part #%d" % part.part_id
		return
	# Design doc 28.7: trial parts (poured in revert) never go to a customer,
	# and a production casting under the quality bar is saved as revert.
	if part.is_trial:
		GameData.retire_trial_part(part)
		status_label.text = "Trial part #%d done - remelted to revert" % part.part_id
		return
	if part.quality >= 0.0 and part.quality < GameData.SHIP_QUALITY_THRESHOLD:
		GameData.remelt_to_revert(part)
		status_label.text = "Part #%d at %d%% quality - remelted to revert" % [part.part_id, roundi(part.quality)]
		return
	# Design doc Section 9, escalation point 2: "if it ships anyway, or sits
	# long enough that it ships... the part does not count toward the order."
	# The fix paths now exist (GameData.mortar_patch_defect() /
	# redesign_defect() / hire_specialist()), so is_defective alone still being
	# the right check here just means: whatever the reason, this Part reached
	# Ship still unresolved. The other half of that sentence, "the reputation
	# hit lands on the contract," now lands for real via
	# report_lost_defective_shipment() - Reputation (Section 8) is built.
	if part.is_defective:
		GameData.report_lost_defective_shipment(contract)
		GameData.unregister_part(part)
		status_label.text = "Lost part #%d to an unresolved %s defect (%s)" % [
			part.part_id,
			GameData.DEFECT_CATEGORY_LABEL[part.defect_category],
			contract.customer_name if contract != null else "no contract",
		]
		return
	# An extra part (Contracts "Extra parts") whose line item already shipped
	# in full isn't sold - its metal comes back as revert.
	if GameData.is_surplus_part(part):
		GameData.remelt_to_revert(part)
		status_label.text = "Spare part #%d not needed - remelted to revert" % part.part_id
		return
	GameData.credit_contract_shipment(contract, part)
	GameData.unregister_part(part)
	status_label.text = "Shipped part #%d (%s)" % [
		part.part_id, contract.customer_name if contract != null else "no contract"
	]


## Entry station only, unstaffed IDLE: creates a new Part for whichever
## active contract is first in line (no per-station contract picker - see
## the Menu Overlay's Contracts tab) and starts the timer. Called from
## StationDetailMenu's Queue button. Also gated on can_start_new_work() now -
## see that method's comment.
func queue_new_part() -> bool:
	if current_state != State.IDLE or not is_pipeline_entry:
		return false
	if not can_start_new_work():
		return false
	return _try_create_part()


## Bug fix (this session): whether it's actually worth making a brand new
## Part right now, rather than just always saying yes whenever the active
## slot happens to be free: don't create more work than the very next step
## can physically absorb (next_station.can_accept_part() - its rack AND
## active slot both full means genuinely nowhere for a new Part to go but an
## ever-growing Awaiting Transfer pile). Used by both queue_new_part()
## (manual) and _auto_queue_if_possible() (staffed entry stations) - the two
## only places a Part is ever conjured from nothing rather than received
## from an upstream station.
##
## There used to be a second check: 3 flagged parts anywhere paused every
## printer. That predates the NC shelf, when a defective part stayed at its
## station and clogged the line; now every flagged part leaves the line at
## once, so it only stopped production silently while parts waited on the
## shelf (user report, 2026-10-18: "why can i not just continue to queue
## parts into the system sometimes"). The shelf's own pressure is the risk
## an undiagnosed part adds (GameData.undiagnosed_risk_multiplier()).
func can_start_new_work() -> bool:
	return next_station == null or next_station.can_accept_part()


## Manual action: takes a READY part off the station and into GameData's
## Awaiting Transfer holding inventory, freeing the station up for new work.
## Available whenever this station's OWN assigned technician isn't currently
## the one physically standing here to handle it themselves - not just when
## fully unstaffed. A technician can be assigned to several stations and
## spend a long stretch working elsewhere (see Technician.pick_next_station());
## previously this was hidden the instant ANY technician was assigned here at
## all, which meant a Ready Part at a staffed-but-currently-neglected station
## had no way out except waiting for that technician to eventually cycle back
## around - reported as "there's no way for parts to make it to ship."
func collect_ready_part() -> bool:
	if is_technician_present():
		return false

	if uses_parallel_runs():
		if shelling_ready_parts.is_empty():
			return false
		var part: Part = shelling_ready_parts.pop_front()
		GameData.hold_part(part)
		_update_parallel_state()
		_fill_active_slot_if_possible()
		_update_display()
		return true

	if current_state != State.READY or current_part == null:
		return false

	var part := current_part
	current_part = null
	current_state = State.IDLE
	GameData.hold_part(part)
	_fill_active_slot_if_possible()
	_update_display()
	return true


## Called from StationDetailMenu's batch size control (BATCHED stations only).
func set_batch_size(value: int) -> void:
	batch_size = value


## Design doc Section 21.6, "the one case where not proceeding makes sense" -
## removes part from wherever it's physically sitting at this Station
## (current_part, queue_rack, or the parallel-shelling arrays), freeing up
## the slot it was occupying same as a normal collect/send would. Does NOT
## touch GameData.active_parts/held_parts - see GameData.scrap_part_for_expertise()
## for the bookkeeping half; StationDetailMenu's scrap handler calls both.
## Returns whether part was actually found and removed here.
func remove_part(part: Part) -> bool:
	if current_part == part:
		current_part = null
		current_state = State.IDLE
		_fill_active_slot_if_possible()
		_update_display()
		return true
	if queue_rack.has(part):
		queue_rack.erase(part)
		_update_display()
		return true
	if batch_load.has(part):
		batch_load.erase(part)
		_update_display()
		return true
	for run in shelling_active_parts:
		if run.part == part:
			shelling_active_parts.erase(run)
			_update_parallel_state()
			_fill_active_slot_if_possible()
			_update_display()
			return true
	if shelling_ready_parts.has(part):
		shelling_ready_parts.erase(part)
		_update_parallel_state()
		_update_display()
		return true
	return false


## Spends currency to raise current_tier by one, if not already maxed and
## affordable. Every tier runs cycles faster
## (GameData.station_tier_speed_multiplier()); some stations also batch more
## (_apply_tier_batch_effects()). Called from the Station Detail Menu, the
## Board and the Factory screen.
func try_upgrade() -> bool:
	if current_tier >= 5:
		return false
	var target := current_tier + 1
	if not GameData.try_spend_with_gems(GameData.upgrade_cost_for_tier(target)):
		return false
	current_tier = target
	_apply_tier_batch_effects()
	Progression.note("upgrades")
	return true


## Design doc Section 21.1: rack capacity is its own purchase, fully separate
## from current_tier - see rack_capacity's own comment above. Called from
## StationDetailMenu's Upgrade Rack button.
func try_upgrade_rack() -> bool:
	if rack_capacity >= MAX_RACK_CAPACITY:
		return false
	var target := rack_capacity + 1
	if not GameData.try_spend_with_gems(GameData.rack_upgrade_cost_for(target)):
		return false
	rack_capacity = target
	Progression.note("upgrades")
	return true


## Station-specific tier effects (design doc Section 4: "printer tiers add
## per-printer batching... Shelling tiers add parallel independent timers
## rather than a shared batch timer... Abrasive Blast tiers unlock batching
## that does not exist at Tier 1"). For Shelling, batch_cap is repurposed as
## the parallel-run cap (how many independent ShellingRuns at once) rather
## than a shared-timer batch size - see uses_parallel_runs(). Every other
## BATCHED station's batch_cap stays flat at its Tier 1 value - Section 21.8
## only calls out these three cases, general per-tier batch growth for
## everything else is still "not built yet."
func _apply_tier_batch_effects() -> void:
	if station_id.begins_with("printing"):
		batch_cap = GameData.PRINTER_TIER_BATCH_CAP.get(current_tier, batch_cap)
	elif station_id == "abrasive_blast":
		batch_cap = GameData.ABRASIVE_BLAST_TIER_BATCH_CAP.get(current_tier, batch_cap)
	elif station_id == "shelling":
		batch_cap = GameData.SHELLING_TIER_PARALLEL_CAP.get(current_tier, batch_cap)
		if uses_parallel_runs():
			_migrate_to_parallel_shelling()
	elif is_batch_station():
		batch_cap = GameData.BATCH_TIER_LOAD_CAP[station_id].get(current_tier, batch_cap)


## Called from StationDetailMenu's Push Through checkbox (Pour only - see
## StationDetailMenu._refresh(), which only shows it for station_id=="pour").
func set_push_through_armed(value: bool) -> void:
	push_through_armed = value


## Low-level wiring only - actually staffing a station is GameData.assign_technician(),
## which also keeps tech.assigned_station_ids in sync. This is what that
## calls once the roster bookkeeping is done: from here on the station
## creates/sends parts on its own - no tap needed. _process() picks up
## routing/auto-queue on its own the very next frame once presence is
## resolved (see _technician_act()), so this only needs to handle the one
## thing that wouldn't otherwise happen on its own: catching up a backlog of
## Awaiting Transfer Parts that were waiting specifically for this station to
## get staffed. Design request, this session: idempotent append rather than
## a straight assignment now that several technicians can be assigned here
## at once (assigned_technicians' own comment) - doesn't evict whoever else
## is already assigned.
func assign_technician(tech: Technician) -> void:
	if not assigned_technicians.has(tech):
		assigned_technicians.append(tech)
	_update_display()
	_claim_held_parts_bound_here()


## A Part only ever lands in GameData.held_parts because its next station
## wasn't staffed (or automatic) at the moment it was ready - see
## _try_send_to_next_station()'s "not next_is_reachable" branch, and manual
## Collect. Nothing was re-checking that holding pile once staffing caught
## up, so a Part could get stuck in Awaiting Transfer forever even after a
## technician arrived here. Sweeps for any Parts specifically waiting on
## THIS station and pulls them in now, up to capacity - called both right
## when this station becomes staffed (to catch up a whole backlog at once,
## up to the rack's capacity) and from _fill_active_slot_if_possible() (so
## any overflow beyond that keeps draining as the station cycles through
## work, the same way it would for newly-arriving parts). Returns whether
## it claimed anything.
## A batch station with room and a part in Awaiting Transfer bound for it.
func _batch_claim_waiting() -> bool:
	return is_batch_station() and can_accept_part() and _has_held_part_bound_here()


func _has_held_part_bound_here() -> bool:
	for part in GameData.held_parts:
		if GameData.next_station_id_for(part) == station_id:
			return true
	return false


func _claim_held_parts_bound_here() -> bool:
	var claimed_any := false
	for part in GameData.held_parts.duplicate():
		if GameData.next_station_id_for(part) != station_id:
			continue
		if not can_accept_part():
			break
		GameData.release_held_part(part)
		receive_part(part)
		claimed_any = true
	return claimed_any


## Low-level wiring only, see assign_technician() above - call
## GameData.unassign_technician() instead so the roster stays in sync. If
## tech happened to be the active_worker, releases that slot too so whoever
## else is still assigned (and present) can claim it. Also releases a still-
## pending incoming_technician claim (tech unassigned from this station
## while already mid-walk toward it) - otherwise that claim would dangle
## forever, since nothing else ever clears it besides a real arrival.
func unassign_technician(tech: Technician) -> void:
	assigned_technicians.erase(tech)
	if active_worker == tech:
		active_worker = null
	if incoming_technician == tech:
		incoming_technician = null
	_update_display()


## Entry station only: creates a new Part for the given contract (or, if
## none is given, whichever active contract is first in line - there's no
## per-station contract picker anymore, see the Contracts menu tab instead)
## and starts the timer. Fails if a part is already in progress here, or no
## contract is available to assign it to.
## Starts the next queued print order (design doc 28.7 - production no
## longer starts by itself; the player queues trial or production parts in
## the Contracts menu). Fails if this printer is busy or nothing is queued.
func _try_create_part() -> bool:
	if current_part != null:
		return false
	var order := GameData.pop_print_order()
	if order.is_empty():
		return false

	var part := Part.new()
	part.current_station_index = 0
	part.contract_id = int(order.contract_id)
	part.line_item_index = int(order.line_item_index)
	part.is_trial = bool(order.is_trial)
	part.fix_station_id = str(order.fix_station_id)
	part.fix_risk_mult = float(order.fix_risk_mult)
	GameData.register_part(part)
	current_part = part
	_start_running()
	_update_display()
	return true


## Hands a ready Part onward - but not by teleporting it there. Ship is the
## one exception (it's always automatic, no technician needed to reach it,
## so this still sends straight there instantly). For every other
## next_station, the technician assigned HERE carries the part themselves if
## they can: they pick it up only if they're also assigned to next_station
## (see Technician.assigned_station_ids) - otherwise they'd never actually
## walk it there - and only if their own limited carried_parts has room
## (Technician.CARRY_CAPACITY). A picked-up part leaves this station
## immediately but doesn't arrive at next_station until the technician's
## rotation physically brings them there - see _deposit_carried_parts()
## below, called on every station they visit.
##
## If THIS technician can't personally carry it (not assigned to
## next_station, or already carrying as much as they can), the part falls
## back to the shared Awaiting Transfer pool instead of blocking here
## forever - same as an unstaffed station's manual Collect. Whoever ends up
## staffing next_station (any technician, not necessarily this one) then
## auto-claims it the moment their own slot needs filling, see
## _claim_held_parts_bound_here(). Without this fallback, the single most
## natural staffing setup - one technician per station, nobody deliberately
## double-covering adjacent stations - would silently stall the entire
## pipeline after the first station, since no one tech would ever be
## assigned to both halves of any handoff.
func _try_send_to_next_station(tech: Technician) -> bool:
	if not _has_ready_part_to_send():
		return false
	if next_station == null:
		return false

	var part := shelling_ready_parts[0] if uses_parallel_runs() else current_part

	if next_station.station_type == StationType.AUTOMATIC:
		if not next_station.can_accept_part():
			status_label.text = "Next station busy, try again"
			return false
		_clear_sent_ready_part(part)
		next_station.receive_part(part)
		_update_display()
		return true

	var can_personally_carry := (
		tech.carried_parts.size() < Technician.CARRY_CAPACITY
		and tech.real_assigned_station_ids().has(next_station.station_id)
	)

	_clear_sent_ready_part(part)
	if can_personally_carry:
		tech.carried_parts.append(part)
	else:
		GameData.hold_part(part)
	_update_display()
	return true


## Removes part from wherever it was sitting ready (current_part, or the
## front of shelling_ready_parts for parallel shelling - design doc Section
## 21.4) as the shared last step of _try_send_to_next_station() above,
## regardless of whether it's headed to Ship, a technician's carry inventory,
## or Awaiting Transfer.
func _clear_sent_ready_part(part: Part) -> void:
	if uses_parallel_runs():
		shelling_ready_parts.erase(part)
		_update_parallel_state()
	else:
		current_part = null
		current_state = State.IDLE


## Technician-carried handoff, dropoff half (pickup is in
## _try_send_to_next_station() above): while physically present, hands over
## ONE part the technician is carrying that belongs here - i.e. something
## they picked up on a previous visit to wherever it came from, now actually
## delivered because their rotation brought them to this station. Only one
## per call, same as every other technician action - see _technician_act(),
## which re-calls this on the next interact cycle if they're carrying more
## than one thing bound here.
## Hands any Part the technician physically cannot deliver to Awaiting Transfer
## (GameData.held_parts), the same fallback _try_send_to_next_station() uses
## when a technician isn't able to carry a Part onward in the first place.
##
## Cargo only ever gets picked up for a station the technician is assigned to,
## but that assignment can be taken away afterwards - unassign them from Burnout
## while they're carrying a Burnout-bound Part and it becomes undeliverable
## cargo. Leaving it in their hands was doubly bad: it kept them "busy
## delivering" forever, and the Part never surfaced in Awaiting Transfer, so the
## player couldn't route it by hand either - it was simply invisible.
func _release_undeliverable_cargo(tech: Technician) -> void:
	if tech.carried_parts.is_empty():
		return
	var reachable := tech.real_assigned_station_ids()
	for part in tech.carried_parts.duplicate():
		var destination := GameData.next_station_id_for(part)
		if destination == "" or reachable.has(destination):
			continue
		tech.carried_parts.erase(part)
		GameData.hold_part(part)


func _deposit_one_carried_part(tech: Technician) -> bool:
	for part in tech.carried_parts:
		if GameData.next_station_id_for(part) != station_id:
			continue
		if not can_accept_part():
			return false
		tech.carried_parts.erase(part)
		receive_part(part)
		return true
	return false


## Called whenever the active slot is free (or just freed up). Tries, in
## order: the queue rack, then GameData.held_parts (Parts stuck waiting
## specifically for this station - see _claim_held_parts_bound_here()
## below), and only as a last resort conjures a brand new Part from nothing
## (staffed entry stations only). The held_parts claim and auto-queue steps
## are plain queue mechanics / automation that happen regardless of physical
## technician presence, same as always. The RACK step is different: a
## STAFFED station only pulls from its own queue_rack when the active worker
## is actually standing here right now (is_technician_present()) - a real
## machine doesn't load itself. An unstaffed station (nobody assigned at all)
## still drains its rack immediately, same as before. Returns whether it
## actually loaded something.
func _fill_active_slot_if_possible() -> bool:
	if uses_parallel_runs():
		return _fill_parallel_slot_if_possible()
	if current_part != null:
		return false
	if not queue_rack.is_empty() and (assigned_technicians.is_empty() or is_technician_present()):
		current_part = queue_rack.pop_front()
		_start_running()
		_update_display()
		return true
	if _claim_held_parts_bound_here():
		return true
	return _auto_queue_if_possible()


## Parallel-shelling equivalent of _fill_active_slot_if_possible() above -
## same ordering (rack first, then held parts, then auto-queue), just against
## an open ShellingRun slot instead of the single current_part.
func _fill_parallel_slot_if_possible() -> bool:
	if is_batch_station():
		# Claiming counts as work done, so the visit isn't an empty one.
		var claimed := _claim_held_parts_bound_here()
		return _try_start_batch_cycle() or claimed
	if not _has_open_slot_to_fill():
		return false
	if not queue_rack.is_empty() and (assigned_technicians.is_empty() or is_technician_present()):
		_start_shelling_run(queue_rack.pop_front())
		return true
	if _claim_held_parts_bound_here():
		return true
	return _auto_queue_if_possible()


## Staffed entry station, idle, nothing in progress: keep the line moving
## by starting a new part for whichever active contract is first in line.
## There's no UI yet for a technician to prefer a specific contract.
func _auto_queue_if_possible() -> bool:
	if not (is_pipeline_entry and active_worker != null and current_part == null):
		return false
	if not can_start_new_work():
		return false
	return _try_create_part()


func _update_sprite() -> void:
	_art_running = _is_running_visual()
	var art := StationArt.texture_for(station_id, _art_running)
	_has_set_art = art != null
	if _has_set_art:
		_has_state_art = false
		station_sprite.texture = art
		station_sprite.modulate = Color.WHITE
		station_sprite.texture_filter = StationArt.texture_filter()
		_apply_sprite_scale()
		return
	station_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	_update_legacy_sprite()
	_apply_sprite_scale()


## The art from before the StationArt sets: tier sprites, Clean's state
## frames, or the tinted placeholder - only used when a set has no picture.
func _update_legacy_sprite() -> void:
	_has_state_art = state_sprites.size() >= 3
	if _has_state_art:
		_apply_state_sprite()
		return

	_has_tiered_art = tier_sprites.size() >= current_tier and tier_sprites[current_tier - 1] != null
	if _has_tiered_art:
		station_sprite.texture = tier_sprites[current_tier - 1]
		station_sprite.modulate = Color.WHITE
	else:
		station_sprite.texture = _get_placeholder_texture()
		_apply_state_tint()


## Picks the right state_sprites frame. Bug fix (design feedback: "it should
## be closed when the technician leaves the station"): the machine now
## defaults to frame 0 (closed) at all times, in every one of IDLE/RUNNING/
## READY - not one open frame while running and a different open frame while
## ready, which read as the lid just being left open unattended (like running
## a dishwasher with the door open). state_sprites[1]/[2] (open) only ever
## appear during the interaction flourish itself, while a technician is
## physically mid-interaction here (see INTERACT_ANIM_FRAME_COUNT's
## comment) - open only because someone's actually there with their hands in
## it, closed the rest of the time, including the instant they walk away.
func _apply_state_sprite() -> void:
	station_sprite.modulate = Color.WHITE
	if _is_interact_animating():
		var frame := int(_interact_anim_elapsed / _interact_anim_frame_seconds())
		station_sprite.texture = state_sprites[clampi(frame, 0, state_sprites.size() - 1)]
		return
	station_sprite.texture = state_sprites[0]


func _is_interact_animating() -> bool:
	return active_worker != null and active_worker.is_interacting


## Shared by both _update_display() call sites below - whichever one of the
## three art systems this station actually has (real per-state art, tiered
## art, or the generic tinted placeholder) gets refreshed on a state change.
func _refresh_state_visual() -> void:
	if _has_set_art:
		if _is_running_visual() != _art_running:
			_update_sprite()
		return
	if _has_state_art:
		_apply_state_sprite()
	elif not _has_tiered_art:
		_apply_state_tint()


## The 8 stations with no real art yet (see tier_sprites) previously rendered
## as a bare 64x64 white square - at BASE_SPRITE_SCALE (0.18) that's an
## ~11px dot, basically invisible next to Burnout/Pour's real ~1254px photo
## assets rendering at the same scale (~225px). Sized to roughly match that
## instead (220x220), plus a baked-in border so it still reads as "a station"
## rather than a flat blob even before _apply_state_tint()'s modulate color
## is applied on top.
const PLACEHOLDER_SIZE: int = 220
const PLACEHOLDER_BORDER: int = 10
const PLACEHOLDER_BORDER_COLOR: Color = Color(0.25, 0.15, 0.08)

func _get_placeholder_texture() -> ImageTexture:
	var image := Image.create(PLACEHOLDER_SIZE, PLACEHOLDER_SIZE, true, Image.FORMAT_RGBA8)
	image.fill(PLACEHOLDER_BORDER_COLOR)
	image.fill_rect(Rect2i(
		PLACEHOLDER_BORDER, PLACEHOLDER_BORDER,
		PLACEHOLDER_SIZE - PLACEHOLDER_BORDER * 2, PLACEHOLDER_SIZE - PLACEHOLDER_BORDER * 2
	), Color.WHITE)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


## Starts the timer for whatever Part just entered this station. If staffed,
## the technician's current productivity_multiplier (design doc Section 7 -
## lower when they're spread across more than one station) stretches the
## effective run time; unstaffed stations always run at the base
## timer_duration, a human's own speed isn't modeled as a multiplier. Applied
## once per run, at start - if the technician's station count changes
## mid-run, it only affects their next cycle here, not the one in progress.
func _start_running() -> void:
	if push_through_armed and GameData.PUSH_THROUGH_ELIGIBLE_STATIONS.has(station_id) and current_part != null:
		current_part.is_push_through = true
		push_through_armed = false
	current_state = State.RUNNING
	var effective_duration := _effective_timer_duration()
	timer_bar.max_value = effective_duration
	_run_duration = max(effective_duration, 0.01)
	_run_elapsed = 0.0


## Design request, this session: "when you upgrade to the next factory level
## your processes get faster" - GameData.factory_process_speed_multiplier()
## applies shop-wide, staffed or not (an unstaffed/automatic station still
## benefits). A staffed station additionally divides by the active worker's
## own productivity_multiplier (station-count walking penalty, unchanged)
## and seniority_speed_multiplier (new this session - "faster processing
## time" from sticking around through level-ups).
func _effective_timer_duration() -> float:
	var base_duration: float = base_cycle_seconds(current_tier)
	if active_worker == null:
		return max(base_duration, 0.01)
	var worker_speed := active_worker.productivity_multiplier * active_worker.seniority_speed_multiplier
	return max(base_duration / worker_speed, 0.01)


## One cycle at `tier`, before any worker's own speed: the factory level and
## the station's tier both shorten it.
func base_cycle_seconds(tier: int) -> float:
	return timer_duration / GameData.factory_process_speed_multiplier() / GameData.station_tier_speed_multiplier(tier)


## Parts an hour this station could finish at `tier` if work never ran out -
## what GameData's purchase previews compare. `speed` scales the cycle (a
## factory level-up preview). Batch stations count a full load per cycle and
## Tier 2+ Shelling its parallel slots; every other station runs one part per
## cycle (printer and Abrasive Blast batch caps aren't used by anything yet).
func capacity_per_hour(tier: int = -1, speed: float = 1.0) -> float:
	if tier < 0:
		tier = current_tier
	if station_type == StationType.AUTOMATIC:
		return INF
	var per_cycle := 1
	if is_batch_station():
		per_cycle = GameData.BATCH_TIER_LOAD_CAP[station_id].get(tier, batch_cap)
	elif station_id == "shelling":
		per_cycle = GameData.SHELLING_TIER_PARALLEL_CAP.get(tier, 1)
	return per_cycle * 3600.0 * speed / maxf(base_cycle_seconds(tier), 0.01)


func _on_run_finished() -> void:
	if current_part != null and current_part.is_push_through:
		_resolve_push_through(current_part)
		return
	current_state = State.READY
	if current_part != null:
		current_part.status = Part.Status.READY_TO_ROUTE
		if station_id == "pour":
			current_part.is_poured = true
		_maybe_flag_defect(current_part, _run_duration)
		if station_id == "patching":
			_resolve_patching(current_part)
		# Design doc 28.1: a defective part leaves the line the moment it's
		# found, for the nonconformance shelf - the slot frees immediately.
		if current_part.is_defective:
			GameData.quarantine_part(_take_active_part())
			return
		if current_part.scan_to_learn and station_id == "scan":
			GameData.retire_learning_part(_take_active_part(), station_id)
			return
		if station_id == "pour" and not current_part.learning_only:
			GameData.roll_casting_quality(current_part)
	_update_display()
	# No direct _try_send_to_next_station() call here - if a technician is
	# present, _process()'s next frame picks this up via _technician_act()
	# same as any other state change, one single path instead of two.


## Design doc Section 21.4: "every part passes through here, not just flagged
## ones... Auto-resolves any printer-sourced defect... without a player
## decision." Deterministic, not a risk roll - Patching itself never rolls
## for a NEW defect (it has no entry in GameData.STATION_BASE_DEFECT_RISK, so
## the _maybe_flag_defect() call above this is already a no-op for it), and
## the doc gives Patching no failure case of its own, unlike every real
## defect-roll station. "printer-sourced" specifically means Printing, not
## any defect that happens to still be flagged when a part reaches here (a
## Shelling-origin defect can't happen yet at this point in the pipeline
## anyway - Patching sits before Shelling - but this check is what makes that
## explicit rather than accidental). For an unflagged part this is a no-op,
## matching "still a real pass" either way.
##
## "Outcome quality scales with the assigned technician's skill" (21.4) is
## realized through the existing generic productivity_multiplier speed
## scaling (_effective_timer_duration(), same mechanism every station already
## uses) rather than a new stochastic quality/failure roll - Patching isn't a
## defect-risk station, so Technician.defect_multiplier has no natural
## meaning here the way it does at Printing/Shelling/Burnout/Pour. A richer
## "low-skill technician does a worse smoothing job" mechanic is a reasonable
## future direction but isn't specified with enough detail in Section 21 to
## implement without inventing numbers wholesale.
func _resolve_patching(part: Part) -> void:
	if part.is_defective and part.defect_station_id.begins_with("printing"):
		part.clear_defect()


## Rolls for a defect the instant a part finishes running here (design doc
## Section 9) - combined risk is base station risk x this part's contract's
## geometry familiarity multiplier x the assigned technician's skill
## multiplier (1.0, no reduction, if unstaffed - matching Section 9's "Manual
## or Apprentice" row, neither gets any risk reduction), plus a hired
## specialist's mitigation (see _roll_defect_outcome() below). This only
## flags the defect - clearing it is one of the three fix paths on GameData
## (mortar_patch_defect() / redesign_defect() / hire_specialist()) - and the
## Reputation consequence lands for real at Ship if it's still unresolved by
## then (see _ship_part() / GameData.report_lost_defective_shipment()).
## Runs once per completed run, so it's also where the run is recorded for
## the Factory screen's stats (cycle_seconds = that run's real duration).
func _maybe_flag_defect(part: Part, cycle_seconds: float) -> void:
	_gain_worker_experience(part)
	# A learning-only part (design doc 28.3) is already known-bad: it doesn't
	# roll again, it teaches - one star at each familiarity-tracked station it
	# passes through.
	if part.learning_only:
		GameData.raise_familiarity(GameData.geometry_name_for_part(part), station_id, 1)
		GameData.record_station_run(station_id, cycle_seconds, false)
		return
	var category := _roll_defect_outcome(part)
	GameData.record_station_run(station_id, cycle_seconds, category != GameData.DefectCategory.NONE)
	if category == GameData.DefectCategory.NONE:
		return
	part.flag_defect(category, station_id, GameData.grace_period_seconds_for(station_id))


## Design request, this session: "each time they process a part of a certain
## geometry they gain some amount of familiarity with that geometry" - fires
## once per completed run at a department-mapped station (see
## GameData.department_for_station()), regardless of whether a defect gets
## flagged - Patching included, even though Patching itself never rolls a
## defect (no entry in STATION_BASE_DEFECT_RISK), since it's still one of
## the two Technician departments. A no-op if nobody's physically running it
## right now (no specific worker to credit) or if this station has no
## department mapping at all (Burnout/Mold Prep stay on the old shop-wide
## GameData.raise_familiarity() system, untouched - see _resolve_push_through()
## below for their own path).
func _gain_worker_experience(part: Part) -> void:
	var department := GameData.department_for_station(station_id)
	if department == "" or active_worker == null:
		return
	active_worker.gain_experience(GameData.geometry_name_for_part(part), department, GameData.EXPERIENCE_GAIN_PER_RUN)


## Shared by _maybe_flag_defect() (normal run) and _resolve_push_through()
## (Pour's Push Through, which rolls these exact same odds - "normal odds
## apply, success or failure" per Section 9 - but reacts to a hit
## differently). Returns the rolled category, or NONE if no defect happens
## at all this time. A specialist's mitigation is applied AFTER the category
## is chosen, not folded into the base risk multiply, because a station like
## Burnout rolls between two categories covered by two different specialist
## types (Warping -> Pattern Specialist, Shell Crack -> Shell Specialist) -
## which one matters isn't known until the category roll itself.
func _roll_defect_outcome(part: Part) -> int: # GameData.DefectCategory
	var base_risk := GameData.base_defect_risk_for(station_id)
	if base_risk <= 0.0 or Progression.is_tutorial_safe(part):
		return GameData.DefectCategory.NONE
	match GameData.debug_defect_mode:
		GameData.DebugDefectMode.NONE:
			return GameData.DefectCategory.NONE
		GameData.DebugDefectMode.FORCE_NEXT:
			GameData.debug_defect_mode = GameData.DebugDefectMode.NORMAL
			return GameData.roll_defect_category(station_id)
	var geometry_name := GameData.geometry_name_for_part(part)
	var department := GameData.department_for_station(station_id)
	# Department-mapped stations (Printing/Shelling/Pour/Grinding - Patching
	# never reaches here, its base_risk is 0.0 above) read the specific
	# active worker's own familiarity now, not a shop-wide per-station
	# number - Burnout/Mold Prep have no mapping and stay on the old path.
	var familiarity_mult := (
		GameData.familiarity_multiplier_for_worker(geometry_name, department, active_worker)
		if department != ""
		else GameData.familiarity_multiplier_for(geometry_name, station_id)
	)
	var tech_mult := (
		active_worker.defect_multiplier if active_worker != null else 1.0
	)
	var risk := base_risk * familiarity_mult * tech_mult * GameData.undiagnosed_risk_multiplier(station_id, geometry_name) * Progression.defect_risk_multiplier()
	# An Engineer's trial fix aimed at this station (design doc 28.7).
	if part.fix_station_id != "" and GameData.defect_table_key(part.fix_station_id) == GameData.defect_table_key(station_id):
		risk *= part.fix_risk_mult
	if randf() >= risk:
		return GameData.DefectCategory.NONE
	var category := GameData.roll_defect_category(station_id)
	if category == GameData.DefectCategory.NONE:
		return GameData.DefectCategory.NONE
	if GameData.has_specialist_for(category) and randf() < GameData.SPECIALIST_RISK_MULTIPLIER:
		return GameData.DefectCategory.NONE
	return category


## Design doc Section 9/21.6, "Push Through": now generalized beyond Pour to
## every station in GameData.PUSH_THROUGH_ELIGIBLE_STATIONS (Shelling,
## Burnout, Mold Prep, Pour). "Normal odds apply, success or failure, but a
## push through always grants a bigger familiarity jump than a normal
## completed part would, win or lose... it costs you the part on a failure."
## Familiarity rises either way before the outcome is even known, matching
## "win or lose" - now raised specifically at THIS station (station_id) per
## Section 21.7's per-station familiarity, not a blanket score. A hit
## destroys the part outright (unregistered, never reaches Ship) instead of
## just flagging it, since a flagged Part can still be fixed and shipped,
## which isn't what "costs you the part" describes - this also already
## covers "an unfixable Burnout defect... is kept only as a familiarity
## trial" (21.6) for free, since Push Through already always destroys the
## part on any failure regardless of which station it happened at, no
## Burnout-specific logic needed.
func _resolve_push_through(part: Part) -> void:
	part.is_push_through = false
	if station_id == "pour":
		part.is_poured = true
	GameData.raise_familiarity(
		GameData.geometry_name_for_part(part), station_id, GameData.FAMILIARITY_GAIN_PUSH_THROUGH
	)
	# _maybe_flag_defect() isn't called on this path (Push Through bypasses
	# it entirely - see _on_run_finished()), so the per-worker
	# experience hook needs its own call here too, same reasoning as there:
	# "each time they process a part" still applies to a push-through part.
	_gain_worker_experience(part)
	var outcome := _roll_defect_outcome(part)

	if uses_parallel_runs():
		if outcome == GameData.DefectCategory.NONE:
			part.status = Part.Status.READY_TO_ROUTE
			shelling_ready_parts.append(part)
			status_label.text = "Push Through succeeded on part #%d%s" % [part.part_id, _rack_suffix()]
		else:
			GameData.recover_metal(part)
			GameData.unregister_part(part)
			status_label.text = "Push Through failed - lost part #%d to %s%s" % [
				part.part_id, GameData.DEFECT_CATEGORY_LABEL[outcome], _rack_suffix()
			]
		_update_parallel_state()
		_update_display()
		return

	_clear_timer_bar()
	if outcome == GameData.DefectCategory.NONE:
		current_state = State.READY
		part.status = Part.Status.READY_TO_ROUTE
		if station_id == "pour":
			GameData.roll_casting_quality(part)
		status_label.text = "Push Through succeeded on part #%d%s" % [part.part_id, _rack_suffix()]
		return
	current_part = null
	current_state = State.IDLE
	# A casting lost at Pour still has its metal - remelted to revert.
	GameData.recover_metal(part)
	GameData.unregister_part(part)
	status_label.text = "Push Through failed - lost part #%d to %s%s" % [
		part.part_id, GameData.DEFECT_CATEGORY_LABEL[outcome], _rack_suffix()
	]
	_fill_active_slot_if_possible()


func _clear_timer_bar() -> void:
	timer_bar.value = 0.0
	timer_bar_label.text = ""


## Zeroes the active slot's run clock (see _run_elapsed). Replaces what used
## to be $StationTimer.stop() - only _migrate_to_parallel_shelling() ever
## needed to abort a run mid-flight, since every other path out of RUNNING
## goes through _on_run_finished() and every path back in goes through
## _start_running(), which resets both floats itself.
func _stop_run_clock() -> void:
	_run_elapsed = 0.0
	_run_duration = 0.0


func _apply_state_tint() -> void:
	match current_state:
		State.IDLE:
			station_sprite.modulate = Color.WHITE
		State.RUNNING:
			station_sprite.modulate = Color.YELLOW
		State.READY:
			station_sprite.modulate = Color.GREEN


## Floor-level display only now - no buttons live here anymore, see
## StationDetailMenu for every player action.
func _update_display() -> void:
	if station_type == StationType.AUTOMATIC:
		status_label.text = "Waiting for parts to arrive"
		_clear_timer_bar()
		return

	if uses_parallel_runs():
		status_label.text = _parallel_shelling_status_text() + _rack_suffix() + _defect_suffix()
		_refresh_state_visual()
		return

	match current_state:
		State.IDLE:
			_clear_timer_bar()
			status_label.text = _idle_status_text(true)
		State.RUNNING:
			status_label.text = "Running"
		State.READY:
			_clear_timer_bar()
			status_label.text = "Ready" if active_worker != null else "Ready - awaiting collection"
	status_label.text += _rack_suffix()
	status_label.text += _defect_suffix()

	_refresh_state_visual()


## "2/3 running, 1 ready" - design doc Section 21.4's parallel shelling model
## can have several Parts simultaneously mid-run and/or simultaneously done,
## which a single IDLE/RUNNING/READY line can't represent precisely - shared
## by the floor status label and get_overview_status() below.
func _parallel_shelling_status_text() -> String:
	if is_batch_station():
		return _batch_status_text()
	if shelling_active_parts.is_empty() and shelling_ready_parts.is_empty():
		return "Idle"
	var parts: Array[String] = []
	if batch_cap > 0:
		parts.append("%d/%d running" % [shelling_active_parts.size(), batch_cap])
	# Per-part countdowns, labelled by part number. The floor's timer bar has
	# no room for part numbers (see _parallel_timer_text()), but every menu that
	# reads this - the Overview tab and the Station Detail Menu's status line -
	# does, and it's the only place a player can tell WHICH part is which.
	if not shelling_active_parts.is_empty():
		var each: Array[String] = []
		for run in _shelling_runs_by_soonest():
			each.append("#%d %.0fs" % [run.part.part_id, run.time_left])
		parts.append("(%s)" % ", ".join(PackedStringArray(each)))
	if not shelling_ready_parts.is_empty():
		parts.append("%d ready" % shelling_ready_parts.size())
	return ", ".join(PackedStringArray(parts))


## Player report, this session: "the technicians aren't starting their
## machine they're assigned to." A real headless run (assign a technician to
## a staffed entry station with an active contract, let it tick for real)
## showed the assign -> act -> run pipeline working correctly - the far more
## likely real cause is a staffed entry station sitting genuinely idle for a
## legible reason a bare "Idle" gives the player no way to see: no active
## contract to build for yet (a fresh game starts with zero - see
## GameData.contract_offers), or the can_start_new_work() backpressure gate.
## Shared by the floor's own status label (_update_display()) and
## get_overview_status() (Overview tab / Station Detail Menu) so both stay in
## sync rather than drifting into two different "Idle" messages.
## compact = the floor label's version: the full sentences run up to 322px
## at 16px, wider than two-thirds of the screen, and a label that wide wins
## the floor's overlap suppression and hides every station label near it.
## The Overview tab and Station Detail Menu have the room for the full text.
## One shared clock per cycle, so a single countdown says it all.
func _batch_status_text() -> String:
	var parts: Array[String] = []
	if not shelling_active_parts.is_empty():
		parts.append("Cycle %d/%d - %.0fs" % [shelling_active_parts.size(), batch_cap, shelling_active_parts[0].time_left])
	elif not batch_load.is_empty():
		if assigned_technicians.is_empty():
			parts.append("Loaded %d/%d - start the cycle" % [batch_load.size(), batch_cap])
		else:
			parts.append("Loaded %d/%d - waiting for more" % [batch_load.size(), batch_cap])
	elif shelling_ready_parts.is_empty():
		parts.append("Empty - holds %d" % batch_cap)
	if not shelling_ready_parts.is_empty():
		parts.append("%d ready to unload" % shelling_ready_parts.size())
	return ", ".join(PackedStringArray(parts))


func _idle_status_text(compact: bool = false) -> String:
	if not is_pipeline_entry:
		return "Waiting for part"
	if assigned_technicians.is_empty():
		return "Idle"
	if GameData.get_active_contracts().is_empty():
		return "Idle - no contracts" if compact else "Idle - no active contracts (accept one from Contract Offers)"
	if not can_start_new_work():
		return "Idle - %s full" % next_station.station_name if compact else "Idle - waiting for room at %s" % next_station.station_name
	if not GameData.has_print_order():
		return "Idle - no print orders" if compact else "Idle - no print orders (queue parts in Contracts)"
	return "Idle"


## " (+N waiting)" when the queue rack has Parts buffered behind the active
## one, otherwise empty - shared by the floor status label and Overview tab.
func _rack_suffix() -> String:
	if queue_rack.is_empty():
		return ""

	return " (+%d waiting)" % queue_rack.size()


## " - DEFECT: <category> (<Xs to address> / ESCALATED)" when current_part is
## flagged (design doc Section 9), otherwise empty - shared by the floor
## status label, the Overview tab, and the Station Detail Menu (which reads
## its main status line from get_overview_status(), same as Overview). A
## defect flagged at an EARLIER station stays visible here too - nothing
## clears defect_category until the fix paths exist (next pass), so it rides
## along with the Part for the rest of its trip.
func _defect_suffix() -> String:
	if uses_parallel_runs():
		return _defect_suffix_parallel()
	if current_part == null or not current_part.is_defective:
		return ""
	var label: String = GameData.DEFECT_CATEGORY_LABEL[current_part.defect_category]
	if current_part.defect_escalated:
		return " - DEFECT: %s (ESCALATED)" % label
	return " - DEFECT: %s (%.0fs to address)" % [label, current_part.defect_time_remaining]


## Parallel shelling can have several Parts flagged at once across
## shelling_active_parts/shelling_ready_parts - a single category/countdown
## line doesn't generalize the way it does for one current_part, so this just
## surfaces a count; per-part detail is available from the rack panel and
## Station Detail Menu's defect row (see StationDetailMenu._refresh_defect_row()).
func _defect_suffix_parallel() -> String:
	var count := 0
	for run in shelling_active_parts:
		if run.part.is_defective:
			count += 1
	for part in shelling_ready_parts:
		if part.is_defective:
			count += 1
	if count == 0:
		return ""
	return " - %d part(s) flagged with defects" % count


## Overview menu tab text for this station's current state. Ship never runs
## a timer of its own - it credits and discards a part the instant it
## arrives - so it gets its own fixed description instead of an idle/ready read.
func get_overview_status() -> String:
	if station_type == StationType.AUTOMATIC:
		return "Automatic - ships parts on arrival"
	if uses_parallel_runs():
		return _parallel_shelling_status_text() + _current_part_suffix() + _rack_suffix() + _defect_suffix()

	var status: String
	match current_state:
		State.IDLE:
			status = _idle_status_text()
		State.RUNNING:
			status = "Running (%.1fs left)" % run_time_left
		State.READY:
			status = "Ready - awaiting collection" if active_worker == null else "Ready"
		_:
			status = ""
	return status + _current_part_suffix() + _rack_suffix() + _defect_suffix()


## One short line for a menu row (the Board) - about 20 characters, so it
## fits beside the station name at 10px. The full sentences stay in
## get_overview_status() for the Station Detail Menu.
func board_status_text() -> String:
	if station_type == StationType.AUTOMATIC:
		return "Ships on arrival"
	for part in _parts_here():
		if part.is_defective:
			return "Defect - %s" % GameData.DEFECT_CATEGORY_LABEL[part.defect_category]
	if is_batch_station():
		if not shelling_active_parts.is_empty():
			return "Cycle %d/%d - %s" % [shelling_active_parts.size(), batch_cap, short_time(shelling_active_parts[0].time_left)]
		if not shelling_ready_parts.is_empty():
			return "%d ready to unload" % shelling_ready_parts.size()
		if not batch_load.is_empty():
			return "Loaded %d/%d" % [batch_load.size(), batch_cap]
		return "Empty - holds %d" % batch_cap
	if uses_parallel_runs():
		if not shelling_active_parts.is_empty():
			var soonest := _soonest_shelling_run()
			var text := "%d/%d running - %s" % [shelling_active_parts.size(), batch_cap, short_time(soonest.time_left)]
			if not shelling_ready_parts.is_empty():
				text += ", %d ready" % shelling_ready_parts.size()
			return text
		if not shelling_ready_parts.is_empty():
			return "%d ready" % shelling_ready_parts.size()
		return _idle_status_text(true)
	match current_state:
		State.RUNNING:
			return "Running - %s" % short_time(run_time_left)
		State.READY:
			return "Ready" if active_worker != null else "Ready - collect"
	return _idle_status_text(true)


## How far along the current work is (0-1), for menu progress bars:
## parallel and batch stations read their soonest run, a loaded-but-waiting
## batch station shows how full it is, READY is full.
func progress_fraction() -> float:
	if uses_parallel_runs():
		if not shelling_ready_parts.is_empty():
			return 1.0
		if shelling_active_parts.is_empty():
			if is_batch_station() and not batch_load.is_empty():
				return float(batch_load.size()) / maxf(batch_cap, 1.0)
			return 0.0
		var run := _soonest_shelling_run()
		return clampf(run.elapsed / maxf(run.duration, 0.01), 0.0, 1.0)
	match current_state:
		State.READY:
			return 1.0
		State.RUNNING:
			return clampf(1.0 - run_time_left / maxf(_run_duration, 0.01), 0.0, 1.0)
	return 0.0


## Seconds until the soonest running work finishes, or 0 when nothing runs.
func display_time_left() -> float:
	if uses_parallel_runs():
		return _soonest_shelling_run().time_left if not shelling_active_parts.is_empty() else 0.0
	return run_time_left if current_state == State.RUNNING else 0.0


## Menu color for the progress bar: green ready, gold running/loading, dim idle.
func progress_color_key() -> String:
	if uses_parallel_runs():
		if not shelling_ready_parts.is_empty():
			return "good"
		if not shelling_active_parts.is_empty() or not batch_load.is_empty():
			return "gold"
		return "text_dim"
	match current_state:
		State.READY:
			return "good"
		State.RUNNING:
			return "gold"
	return "text_dim"


## "52s" / "1m 24s".
static func short_time(seconds: float) -> String:
	var total := ceili(seconds)
	if total < 60:
		return "%ds" % total
	return "%dm %02ds" % [total / 60, total % 60]


## Design request, this session: "see which part is currently being worked
## on at each station." Shared by the Menu Overlay's Overview tab and the
## Station Detail Menu's main status line (both read get_overview_status()) -
## deliberately NOT added to the floor's own compact status label, which is
## already tight on space at a small pixel-font size; this info is one tap
## away in either of those two more detailed views instead.
func _current_part_suffix() -> String:
	if uses_parallel_runs():
		# Only the READY parts get named here. The running ones are already
		# listed, with their countdowns, by _parallel_shelling_status_text() -
		# naming them again produced a status line that read
		# "3/4 running, (#1 308s, #2 312s, #3 316s) [#1, #2, #3]".
		var ids: Array[String] = []
		for part in shelling_ready_parts:
			ids.append("#%d" % part.part_id)
		if ids.is_empty():
			return ""
		return " [ready: %s]" % ", ".join(PackedStringArray(ids))
	if current_part == null:
		return ""
	var contract := GameData.get_contract(current_part.contract_id)
	return " - Part #%d (%s)" % [
		current_part.part_id, contract.customer_name if contract != null else "no contract"
	]


# --- Persistence (save/load) ---------------------------------------------
#
# Parts and technicians are saved by reference, not by value: a Part is
# serialized once in GameData.active_parts and a Technician once in
# GameData.technicians, so everything here stores a part_id or an index into
# GameData.technicians and re-resolves the shared instance on load. See
# Part.to_dict()'s note for why object identity matters.
#
# Not saved: station_id/station_name/station_type/room, timer_duration,
# tier_sprites and friends - all of that comes from GameData.StationDef when
# main.gd spawns the station, and is config rather than player progress.


func to_save_dict(tech_indices: Dictionary) -> Dictionary:
	var rack_ids: Array = []
	for part in queue_rack:
		rack_ids.append(part.part_id)

	var shelling_runs: Array = []
	for run in shelling_active_parts:
		shelling_runs.append({
			"part_id": run.part.part_id,
			"elapsed": run.elapsed,
			"duration": run.duration,
		})

	var shelling_ready_ids: Array = []
	for part in shelling_ready_parts:
		shelling_ready_ids.append(part.part_id)

	var assigned_indices: Array = []
	for tech in assigned_technicians:
		if tech_indices.has(tech):
			assigned_indices.append(tech_indices[tech])

	return {
		"current_tier": current_tier,
		"batch_size": batch_size,
		"rack_capacity": rack_capacity,
		"batch_cap": batch_cap,
		"current_state": int(current_state),
		"run_elapsed": _run_elapsed,
		"run_duration": _run_duration,
		"timer_bar_max": timer_bar.max_value,
		"push_through_armed": push_through_armed,
		"current_part_id": current_part.part_id if current_part != null else -1,
		"queue_rack_ids": rack_ids,
		"shelling_active": shelling_runs,
		"shelling_ready_ids": shelling_ready_ids,
		"batch_load_ids": batch_load.map(func(p: Part): return p.part_id),
		"batch_wait": _batch_wait,
		"assigned_technician_indices": assigned_indices,
		"active_worker_index": tech_indices.get(active_worker, -1),
		"incoming_technician_index": tech_indices.get(incoming_technician, -1),
	}


func load_save_dict(data: Dictionary, parts_by_id: Dictionary, techs: Array) -> void:
	current_tier = int(data.get("current_tier", 1))
	batch_cap = int(data.get("batch_cap", batch_cap))
	batch_size = int(data.get("batch_size", batch_cap))
	rack_capacity = int(data.get("rack_capacity", 1))
	current_state = data.get("current_state", State.IDLE) as State
	_run_elapsed = float(data.get("run_elapsed", 0.0))
	_run_duration = float(data.get("run_duration", 0.0))
	push_through_armed = bool(data.get("push_through_armed", false))

	# The bar's max_value is the run's effective duration, which
	# _migrate_to_parallel_shelling() reads back - restore it rather than
	# letting it keep the Tier 1 default from _ready().
	timer_bar.max_value = max(float(data.get("timer_bar_max", timer_duration)), 0.01)

	current_part = parts_by_id.get(int(data.get("current_part_id", -1)))

	queue_rack.clear()
	for raw_id in data.get("queue_rack_ids", []):
		var part: Part = parts_by_id.get(int(raw_id))
		if part != null:
			queue_rack.append(part)

	shelling_active_parts.clear()
	for raw in data.get("shelling_active", []):
		var part: Part = parts_by_id.get(int(raw.get("part_id", -1)))
		if part == null:
			continue
		var run := ShellingRun.new(part, float(raw.get("duration", 1.0)))
		run.elapsed = float(raw.get("elapsed", 0.0))
		shelling_active_parts.append(run)

	shelling_ready_parts.clear()
	for raw_id in data.get("shelling_ready_ids", []):
		var part: Part = parts_by_id.get(int(raw_id))
		if part != null:
			shelling_ready_parts.append(part)

	batch_load.clear()
	for raw_id in data.get("batch_load_ids", []):
		var part: Part = parts_by_id.get(int(raw_id))
		if part != null:
			batch_load.append(part)
	_batch_wait = float(data.get("batch_wait", 0.0))

	# Saves from before batch stations hold the part in current_part, and a
	# rack that may now be over its own capacity (Burnout briefly used the
	# rack as its loading area) - top the load up from it.
	_apply_tier_batch_effects()
	if is_batch_station():
		if current_part != null:
			_migrate_to_parallel_shelling()
		_top_up_batch_load()

	assigned_technicians.clear()
	for raw_index in data.get("assigned_technician_indices", []):
		var index := int(raw_index)
		if index >= 0 and index < techs.size():
			assigned_technicians.append(techs[index])

	active_worker = _tech_at(techs, data.get("active_worker_index", -1))
	incoming_technician = _tech_at(techs, data.get("incoming_technician_index", -1))

	_update_sprite()
	_update_display()


static func _tech_at(techs: Array, raw_index) -> Technician:
	var index := int(raw_index)
	if index < 0 or index >= techs.size():
		return null
	return techs[index]
