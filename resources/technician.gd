extends Resource
class_name Technician

## A hired technician, living on GameData.technicians (the Shop's roster)
## independent of whether they're currently working anywhere. Assigning one
## to a Station is a separate step - see GameData.assign_technician() - and
## a single technician can be assigned to more than one Station at once
## (design doc Section 7, Multi-station assignment and the walking penalty).

enum SkillTier { APPRENTICE, TECHNICIAN, SENIOR_TECHNICIAN, MASTER }

const TIER_LABEL := {
	SkillTier.APPRENTICE: "Apprentice",
	SkillTier.TECHNICIAN: "Technician",
	SkillTier.SENIOR_TECHNICIAN: "Senior Technician",
	SkillTier.MASTER: "Master",
}

## The design doc only gives Hire Cost / Wage as qualitative Low-Highest
## per tier (Section 6); placeholder numbers scaled roughly 2-2.5x per tier.
## Raised in the design doc 31 rebalance (was 50/150/400/900 and wages
## 5/15/35/75): an Apprentice is ~10 minutes of Tier 1 income, and the wage -
## paid in one lump at every factory level-up - is ~5-10 minutes of what that
## worker adds, so a bigger crew is a real cost at each level.
const TIER_HIRE_COST := {
	SkillTier.APPRENTICE: 60,
	SkillTier.TECHNICIAN: 180,
	SkillTier.SENIOR_TECHNICIAN: 480,
	SkillTier.MASTER: 1100,
}
const TIER_WAGE := {
	SkillTier.APPRENTICE: 25,
	SkillTier.TECHNICIAN: 60,
	SkillTier.SENIOR_TECHNICIAN: 130,
	SkillTier.MASTER: 260,
}

## Defect rate multiplier, concrete numbers from Section 9's
## "Technician Skill" table (Manual/Apprentice=100% down to Master=55%).
## Actually applied in Station._maybe_flag_defect() - see CLAUDE.md's
## "Quality, Defects, and Geometry Familiarity" section.
const TIER_DEFECT_MULTIPLIER := {
	SkillTier.APPRENTICE: 1.0,
	SkillTier.TECHNICIAN: 0.85,
	SkillTier.SENIOR_TECHNICIAN: 0.70,
	SkillTier.MASTER: 0.55,
}

## Seniority (design request, this session: "technician salary also
## increases the more amount of factory levels they have stuck with you and
## also get skill level ups like faster processing time and skill experience
## for defect prevention") - factory_levels_stuck_with_you (below) counts how
## many times GameData.level_up_factory() has fired while this specific
## technician was already on the roster; a technician hired after a level-up
## starts at 0 and only accrues from their own next level-up onward, so
## seniority is genuinely earned by sticking around, not backfilled.
##
## Three first-pass placeholder curves off that one counter, all uncapped by
## season/anything except their own multiplier caps below:
## - Wage grows (a raise per level, see wage below) - the actual cost side
##   of "salary increases."
## - defect_multiplier decays further below its tier baseline (see
##   defect_multiplier below) - "skill experience for defect prevention,"
##   reusing the exact lever Station._roll_defect_outcome() already reads,
##   rather than inventing a parallel stat.
## - A new seniority_speed_multiplier (>1.0) stacks with the existing
##   productivity_multiplier walking penalty in Station._effective_timer_duration()
##   - "faster processing time."
const WAGE_TENURE_GROWTH_RATE: float = 0.15
const SENIORITY_DEFECT_MULTIPLIER_DECAY: float = 0.95
const SENIORITY_DEFECT_MULTIPLIER_FLOOR: float = 0.25
const SENIORITY_SPEED_BONUS_PER_LEVEL: float = 0.06
const SENIORITY_SPEED_MULTIPLIER_CAP: float = 1.6

## Never reset, never decremented (no fire/layoff mechanic exists) - see the
## constants block above for what this actually drives.
var factory_levels_stuck_with_you: int = 0

## Design request, this session: "printing, shelling, and pour will be
## engineer skills" - Engineer is a new role on this same class (not a new
## class, and not a repurposing of the separate one-time Specialist hire -
## Engineers are hired/wagd/assigned/walk-around exactly like a Technician
## does today; `role` only changes which departments they roll skill in and
## which stations that skill actually protects). `SkillTier` and its hire
## cost/wage/defect-multiplier tables above are shared by both roles - tier
## is orthogonal to role, a "Senior" can be either a Technician or an
## Engineer with the exact same hire cost/wage/base defect multiplier.
enum StaffRole { TECHNICIAN, ENGINEER }
@export var role: StaffRole = StaffRole.TECHNICIAN

const ROLE_LABEL := {
	StaffRole.TECHNICIAN: "Technician",
	StaffRole.ENGINEER: "Engineer",
}

## Burnout and Mold Prep are deliberately absent - the user named exactly
## these 5 departments; Burnout/Mold Prep keep today's existing tier-only
## defect_multiplier + shop-wide GameData.geometry_familiarity behavior
## completely unchanged (see GameData.department_for_station()).
## "post_process" covers Deshell/Abrasive Blast/Ship and the new Grinding
## station as one skill, matching the mockup's own 3-department grouping
## once Pour moves under Engineer instead.
##
## Design doc 28.2 (2026-10-03): Engineers no longer run stations - they own
## contracts and diagnose defects. Technicians now run every station, so they
## roll skill in every production department; ENGINEER_DEPARTMENTS is kept
## only as the familiarity baseline an Engineer's diagnosis work draws on.
const ENGINEER_DEPARTMENTS: Array[String] = ["printing", "shelling", "pour"]
const TECHNICIAN_DEPARTMENTS: Array[String] = ["printing", "shelling", "pour", "patching", "post_process"]

func departments() -> Array[String]:
	return ENGINEER_DEPARTMENTS if role == StaffRole.ENGINEER else TECHNICIAN_DEPARTMENTS


## First-pass placeholder tier-scaled roll range for department_skill below -
## a higher tier is *usually* better but not deterministically uniform
## (design request: "i want the technicians to be random in the skills they
## possess") - each department gets its own independent roll within this
## range, so e.g. an Apprentice can still roll a genuinely strong department
## alongside a weak one, same shape as the reference mockup's own uneven
## per-department spreads even within one tier.
const TIER_SKILL_ROLL_RANGE := {
	SkillTier.APPRENTICE: Vector2i(0, 2),
	SkillTier.TECHNICIAN: Vector2i(1, 3),
	SkillTier.SENIOR_TECHNICIAN: Vector2i(2, 4),
	SkillTier.MASTER: Vector2i(3, 5),
}

## department_name -> 0-5 stars, one independent roll per entry in
## departments() at hire time (see roll_department_skills() below) - never
## re-rolled afterward. This is the hire's "skill rating" shown before
## they've worked on anything, and doubles as their STARTING per-geometry
## familiarity baseline - see familiarity_for_geometry() below ("the skill
## rating you see is the familiarity baseline they have of all geometries").
var department_skill: Dictionary = {}


## Called once, right after this Technician resource is created (a direct
## hire or a rolled applicant-pool candidate - see GameData) - one
## independent roll per department this role actually has.
func roll_department_skills() -> void:
	var skill_range: Vector2i = TIER_SKILL_ROLL_RANGE[skill_tier]
	for department in departments():
		department_skill[department] = randi_range(skill_range.x, skill_range.y)


## Rolls any department this role now has but a saved worker never got -
## technicians hired before 28.2 only had Patching/Post Processing.
func backfill_department_skills() -> void:
	var skill_range: Vector2i = TIER_SKILL_ROLL_RANGE[skill_tier]
	for department in departments():
		if not department_skill.has(department):
			department_skill[department] = randi_range(skill_range.x, skill_range.y)


## Engineers only (design doc 28.2): the contracts this Engineer owns - they
## diagnose those contracts' shelved defects and passively learn those
## contracts' geometries when idle. Assigned from the Contracts overlay.
var assigned_contract_ids: Array[int] = []

## Seconds of idle time banked toward the next passive familiarity star
## (GameData._process_engineers()). Not saved - losing a partial star on a
## restart is harmless.
var passive_learning_elapsed: float = 0.0

var is_engineer: bool:
	get: return role == StaffRole.ENGINEER


## Shop-wide summaries (GameData.weakest_familiarity_stars(), Engineers'
## general learning) need one number per worker per geometry
## without knowing which specific station/department is relevant - a
## contract's geometry can touch several of this worker's stations. Falls
## back to the average of every department this worker actually has a
## skill in, rather than any one specific department.
func average_department_skill() -> float:
	if department_skill.is_empty():
		return 0.0
	var total := 0.0
	for value in department_skill.values():
		total += value
	return total / department_skill.size()


func shopwide_familiarity_for_geometry(geometry_name: String) -> float:
	if geometry_familiarity.has(geometry_name):
		return float(geometry_familiarity[geometry_name])
	return average_department_skill()

## geometry_name -> 0-5 stars, starts empty. Personal, hands-on familiarity -
## "each time they process a part of a certain geometry they gain some
## amount of familiarity with that geometry" - distinct from the flat
## department_skill baseline above, which never changes after hire.
var geometry_familiarity: Dictionary = {}

## Falls back to this worker's department_skill baseline until real
## hands-on experience with this specific geometry has actually been
## recorded (gain_experience() below) - a brand new hire is only ever as
## good as their rolled department skill at every geometry they haven't
## touched yet, exactly matching "the skill rating you see IS the
## familiarity baseline."
func familiarity_for_geometry(geometry_name: String, department_name: String) -> int:
	return floori(familiarity_progress(geometry_name, department_name))


## The same figure with the fraction toward the next star (0.0-5.0).
## Hands-on experience accumulates in small steps (EXPERIENCE_GAIN_PER_RUN),
## so a worker masters a geometry over a contract or two, not one part.
func familiarity_progress(geometry_name: String, department_name: String) -> float:
	if geometry_familiarity.has(geometry_name):
		return maxf(float(geometry_familiarity[geometry_name]), float(department_skill.get(department_name, 0)))
	return float(department_skill.get(department_name, 0))


## For Engineers' diagnosis and passive learning, which aren't tied to one
## department: builds from their overall baseline for the geometry rather
## than a single department's skill.
func gain_general_experience(geometry_name: String, amount: int) -> void:
	var current := shopwide_familiarity_for_geometry(geometry_name)
	geometry_familiarity[geometry_name] = clampf(current + amount, 0.0, 5.0)


func gain_experience(geometry_name: String, department_name: String, amount: float) -> void:
	var current := familiarity_progress(geometry_name, department_name)
	geometry_familiarity[geometry_name] = clampf(current + amount, 0.0, 5.0)

## Design doc Section 7, "Routing strategy": which of this technician's OTHER
## assigned stations they head to next once there's nothing left to do at
## the current one - see pick_next_station() below. Switchable per-technician
## from the Shop's Technicians tab; doesn't matter at all for a
## single-station technician, only when they're covering 2+.
enum RoutingStrategy { PUSH_THROUGH, MAXIMIZE_MACHINES }

const ROUTING_STRATEGY_LABEL := {
	RoutingStrategy.PUSH_THROUGH: "Push Parts Through",
	RoutingStrategy.MAXIMIZE_MACHINES: "Maximize Machines Running",
}

@export var technician_name: String = "Technician"
@export var skill_tier: SkillTier = SkillTier.APPRENTICE
@export var routing_strategy: RoutingStrategy = RoutingStrategy.MAXIMIZE_MACHINES

## Station ids (GameData.StationDef.id) this technician currently works.
## Populated/cleared only via GameData.assign_technician() /
## unassign_technician() so a Station's own assigned_technicians array stays
## in sync. Design request, this session: this can now also contain the
## literal string "printing" - a virtual group entry meaning "every
## currently-owned printer instance," rather than needing one literal
## "printing_N" entry per printer ("I want the print station responsibility
## to cover all the printers not individual ones"). Never read this directly
## when you actually need real, walkable station ids - use
## real_assigned_station_ids() below, which expands that group entry.
var assigned_station_ids: Array[String] = []


## Expands the virtual "printing" group entry above into every printer
## instance id currently owned (GameData.printer_station_ids()), read fresh
## every call rather than snapshotted at assignment time - so a printer
## bought later is automatically covered by anyone already assigned to the
## group, no extra bookkeeping needed. Every other entry already names a
## real Station and passes through unchanged. Use this instead of
## assigned_station_ids directly anywhere the code needs to actually walk to,
## count, or compare against real Stations (tick()'s snap logic,
## productivity_multiplier, pick_next_station(), has_multiple_real_stations()).
func real_assigned_station_ids() -> Array[String]:
	var ids: Array[String] = []
	for id in assigned_station_ids:
		if id == "printing":
			for printer_id in GameData.printer_station_ids():
				if not ids.has(printer_id):
					ids.append(printer_id)
		elif not ids.has(id):
			ids.append(id)
	return ids


## Whether this technician has more than one real, concrete station to
## actually consider walking between - true for someone assigned to the
## "printing" group with 2+ owned printers even though assigned_station_ids
## itself only has that one literal entry.
func has_multiple_real_stations() -> bool:
	return real_assigned_station_ids().size() > 1

## Parts this technician is physically carrying between assigned stations -
## their own small WIP buffer, distinct from a station's queue rack or the
## Awaiting Transfer holding inventory. Deliberately tiny (not unlimited) so
## a technician assigned to several stations can't silently ferry an
## unbounded amount of work between them - see Station._try_send_to_next_station()
## (pickup, gated on carried_parts having room) and _deposit_carried_parts()
## (dropoff, on arrival at the part's next station).
var carried_parts: Array[Part] = []
const CARRY_CAPACITY: int = 2

## Real movement, not an abstract timer: a technician has an actual
## world-space position (same coordinate space as Station.position, see
## main.gd's STATION_POSITIONS) and walks toward a target station at a fixed
## speed, taking however long that real distance actually requires. This is
## what makes a technician a genuine single individual instead of a data
## flag that's simultaneously "at" every assigned station - only wherever
## current_station_id points is actually staffed at any given moment (see
## Station._technician_is_present()), and getting anywhere else takes real,
## distance-proportional time.
## Walking pace and handling time, in REAL seconds - deliberately NOT derived
## from GameData.SECONDS_PER_GAME_MINUTE the way station timers and contract
## deadlines are.
##
## These were briefly made timescale-derived, on the reasoning that design doc
## Section 7's multi-station walking penalty needed travel to stay a fixed
## fraction of a machine cycle. That reasoning was wrong, twice over:
##
## 1. Section 7's penalty is already modelled explicitly and separately, as
##    productivity_multiplier (100/85/70/55% by station count), which
##    Station._effective_timer_duration() divides into the run time. That's a
##    pure ratio - it is timescale-independent and loses nothing when travel
##    time changes. Physical walking is an additional, emergent cost on top,
##    not the mechanic itself.
## 2. Holding travel at ~45% of a machine cycle meant a technician spent nearly
##    half their life walking. Against the 30x-slower cycles of the committed
##    timescale that came out as a 36 px/sec crawl and a 9-second freeze on
##    every pickup - reported, accurately, as "the technicians are moving
##    really slow." Charging the walking penalty twice (once as the explicit
##    multiplier, once as genuinely sluggish movement) is a worse game.
##
## So these are tuned for how the floor should FEEL - a technician who reads as
## busy and purposeful, arriving promptly - and are free to be retuned without
## touching any other system. 220 px/sec crosses a typical room gap in ~2-3
## seconds against a 30-second print cycle.
const WALK_SPEED: float = 220.0 # pixels per real second

## Brief real pause after actually doing something at a station - depositing
## a carried part, picking one up, or loading the next part into the active
## slot (see Station._technician_act()) - representing physically handling
## it, not idle waiting. There's no fixed "stand around" timer at all: a
## technician assigned to more than one station leaves for the next one the
## moment there's genuinely nothing left to interact with here.
const INTERACT_SECONDS: float = 1.5


## Kept as functions rather than reading the constants directly at the call
## sites, so walking/handling pace stays one thing to retune (and so
## Station.INTERACT_ANIM_FRAME_COUNT can keep deriving Clean's interaction
## flourish from whatever the handling time currently is).
static func walk_speed() -> float:
	return WALK_SPEED * Progression.walk_speed_multiplier()


static func interact_seconds() -> float:
	return INTERACT_SECONDS

## Station id this technician is physically standing at and actively working
## right now - "" if unassigned everywhere or currently mid-walk. While
## is_traveling is true, they are between current_station_id (now "") and
## travel_target_station_id, moving through current_position toward it.
var current_station_id: String = ""
var travel_target_station_id: String = ""
var is_traveling: bool = false
var current_position: Vector2 = Vector2.ZERO

## False until this technician has been placed on the floor for the first
## time. Distinguishes "brand new hire, nowhere to walk from" (snap them onto
## their first station) from "already standing somewhere" (walk there) in
## tick()'s reassignment branch above - see that branch for the teleport bug
## this exists to prevent. Deliberately an explicit flag rather than testing
## current_position against Vector2.ZERO, which is a real coordinate.
var has_real_position: bool = false

var is_interacting: bool = false
var _interact_elapsed: float = 0.0

## --- Bounce fail-safe ------------------------------------------------------
##
## Every "technician bounces between two stations forever" bug so far has had
## the same shape: pick_next_station() (via _priority_tier_for() and
## Station.has_actionable_work()) PREDICTS there's work somewhere, the
## technician walks there, and Station._technician_act() - the thing that
## actually does work - disagrees and finds nothing. Each fix closed one such
## predictor/actor mismatch, but any future one reintroduces the loop. So this
## watches the symptom directly instead of trusting every predictor to be
## right: a short history of recent visits, each marked productive (did at
## least one real action - begin_interacting() - between arriving and leaving)
## or not. BOUNCE_UNPRODUCTIVE_VISITS wasted trips in a row means the routing
## is lying; the stations involved are taken off this technician's candidate
## list for a cooldown (doubling on repeat offences, reset by any real work),
## so they stay put and do local work or head somewhere else that genuinely
## has some. A warning is logged with the visit history, since a trip here
## means there's a new mismatch worth finding and fixing at the source.
##
## Transient on purpose - not saved. A save taken mid-loop just re-detects it
## within a few trips after loading.
const VISIT_HISTORY_SIZE: int = 8
## 4 = two full round trips between the same pair. Low enough to catch a loop
## within ~10 seconds of walking, high enough that one lost race (someone else
## took the work first) doesn't trip it.
const BOUNCE_UNPRODUCTIVE_VISITS: int = 4
const BOUNCE_SUPPRESS_SECONDS: float = 20.0
const BOUNCE_SUPPRESS_MAX_SECONDS: float = 160.0

## Most recent last: {"station_id": String, "productive": bool}.
var recent_visits: Array[Dictionary] = []
## Starts true so a freshly loaded/placed technician's first departure isn't
## counted against them before they've had a real arrival.
var _acted_since_arrival: bool = true
var _unproductive_streak: int = 0
## station_id -> seconds of simulated time left before it's a candidate again.
var _suppressed_stations: Dictionary = {}
var _next_suppress_seconds: float = BOUNCE_SUPPRESS_SECONDS
## How many times the fail-safe has tripped for this technician - for tests
## and debugging, not gameplay.
var bounce_breaks: int = 0

## The outgoing founder, who carries the tutorial's first part through the
## shop and then steps back (staging onboarding). Unpaid, never in the
## applicant pool, doesn't count as crew for goals or the night shift. Saved.
var is_founder: bool = false

var hire_cost: int:
	get: return TIER_HIRE_COST[skill_tier]

## Grows with tenure - see WAGE_TENURE_GROWTH_RATE's own comment above.
var wage: int:
	get: return 0 if is_founder else roundi(TIER_WAGE[skill_tier] * (1.0 + WAGE_TENURE_GROWTH_RATE * factory_levels_stuck_with_you))

## Shrinks (better) with tenure, floored at SENIORITY_DEFECT_MULTIPLIER_FLOOR
## so a long-tenured worker still isn't literally risk-free.
var defect_multiplier: float:
	get:
		var decayed: float = TIER_DEFECT_MULTIPLIER[skill_tier] * pow(SENIORITY_DEFECT_MULTIPLIER_DECAY, factory_levels_stuck_with_you)
		return max(decayed, SENIORITY_DEFECT_MULTIPLIER_FLOOR)

## "Faster processing time" from sticking around - stacks multiplicatively
## with productivity_multiplier in Station._effective_timer_duration(), not
## in place of it (that one's about station-count split-attention, this one's
## about getting better at the job over time).
var seniority_speed_multiplier: float:
	get: return min(1.0 + SENIORITY_SPEED_BONUS_PER_LEVEL * factory_levels_stuck_with_you, SENIORITY_SPEED_MULTIPLIER_CAP)

var tier_label: String:
	get: return TIER_LABEL[skill_tier]

var role_label: String:
	get: return ROLE_LABEL[role]

var is_assigned: bool:
	get: return not assigned_station_ids.is_empty()

## Effective speed multiplier applied at every station this technician
## works, per the walking penalty - splitting attention across more
## stations means less time actually standing at any one of them. Counts
## real_assigned_station_ids() (every concrete printer counts on its own),
## not the possibly-grouped assigned_station_ids - covering 2 printers via
## the "printing" group is exactly as much of a split-attention commitment
## as being assigned to 2 literally-different stations would be.
## Always 100% now: every technician covers every station (user decision,
## 2026-10-03), so the old per-station-count penalty (100/85/70/55%) would
## have stuck everyone at 55%. The real cost of covering a big floor is the
## walking itself, which is simulated physically.
var productivity_multiplier: float:
	get:
		return 1.0


## Advances this technician's real position and interact cooldown by delta
## seconds. Called every frame from GameData._process() for every hired
## technician, given a station_id -> Node2D lookup (GameData.station_by_id,
## populated by main.gd) so travel distance/direction can be computed from
## real station positions. Returns true iff something changed enough to be
## worth a UI refresh (position moved, arrived, started interacting, etc.) -
## the caller uses that to emit technician_updated.
##
## This function only handles movement and the interact cooldown - it never
## decides to start traveling or interacting on its own. Those are Station's
## call: see start_traveling_to() and begin_interacting() below, invoked
## from Station._technician_act() once it knows whether there's real work to
## do here. A technician assigned to zero or one station never leaves - see
## _technician_act(), which only sends someone walking if they have another
## assigned station to check.
func tick(delta: float, station_by_id: Dictionary) -> bool:
	_tick_route_suppression(delta)
	if assigned_station_ids.is_empty():
		if current_station_id == "" and not is_traveling:
			return false
		current_station_id = ""
		is_traveling = false
		is_interacting = false
		return true

	var real_ids := real_assigned_station_ids()
	if real_ids.is_empty():
		# Assigned only to the "printing" group, but zero printers currently
		# owned - shouldn't happen in practice (every shop starts with one),
		# but nothing real to snap onto if it ever did.
		return false

	# The NC shelf's pickup side isn't an assigned station, but standing there
	# is legitimate (GameData._nc_pickup_act() sends them on).
	if not real_ids.has(current_station_id) and current_station_id != GameData.NC_PICKUP_ID and not is_traveling:
		# Either a brand new hire who has never stood anywhere, or someone
		# whose current station just got unassigned out from under them.
		# These two cases have to be handled DIFFERENTLY, which is the bug
		# that used to live here: this branch snapped current_position onto
		# the destination station unconditionally, so reassigning an existing
		# technician teleported them across the whole floor (1285px, in the
		# reported case - Clean to Burnout) the instant the player clicked.
		# They then claimed the station on the very next frame, so it started
		# running with nobody ever visibly walking over to start it - reported
		# as "I assigned my technician to a new station and the station ran
		# without a technician starting it."
		is_interacting = false
		var destination: String = real_ids[0]
		if has_real_position:
			# They're genuinely standing somewhere on the floor - make them
			# walk. Whichever station they're leaving has already released
			# active_worker (GameData.unassign_technician() ->
			# Station.unassign_technician()), so nothing is left holding a
			# slot they're no longer at.
			start_traveling_to(destination)
		else:
			# Never been placed: there's nowhere to walk FROM, so snapping is
			# correct here (and is what lets a first/solo assignment go live
			# immediately - see GameData.assign_technician()'s tick(0.0) call).
			current_station_id = destination
			var station: Node2D = station_by_id.get(destination)
			if station != null:
				current_position = station.position
			has_real_position = true
			_acted_since_arrival = false
		return true

	if is_interacting:
		_interact_elapsed += delta
		if _interact_elapsed < interact_seconds():
			return false
		is_interacting = false
		_interact_elapsed = 0.0
		return true

	if is_traveling:
		var target: Node2D = station_by_id.get(travel_target_station_id)
		var target_position: Vector2
		if target != null:
			target_position = target.position
		elif travel_target_station_id == GameData.NC_PICKUP_ID:
			target_position = GameData.nc_pickup_position
		else:
			return false
		var to_target: Vector2 = target_position - current_position
		var dist := to_target.length()
		var step: float = walk_speed() * delta
		if dist <= step:
			current_position = target_position
			if travel_target_station_id == GameData.NC_PICKUP_ID and GameData.nc_pickup_incoming == self:
				GameData.nc_pickup_incoming = null
			current_station_id = travel_target_station_id
			travel_target_station_id = ""
			is_traveling = false
			_acted_since_arrival = false
			# Release the reservation this technician claimed on committing
			# to this destination (Station._travel_if_worthwhile()) - see
			# Station.incoming_technician's own comment. Arrival is a strictly
			# earlier point in this same frame than Station._process()'s own
			# technician loop, so by the time anyone else's
			# _priority_tier_for() runs this frame, this station already
			# reads as "nobody incoming" again (station is instead now
			# active_worker'd, or open, exactly as if this claim never
			# existed once physically resolved).
			if target is Station and target.incoming_technician == self:
				target.incoming_technician = null
			return true
		current_position += to_target.normalized() * step
		# Position moved but nothing UI-relevant changed - main.gd reads
		# current_position directly every frame for sprite placement, it
		# doesn't need a signal for that. Only discrete transitions (arrival,
		# interact start/end, snap) are worth telling the Shop/Station Detail
		# Menu text about - returning true every single step here would
		# rebuild those lists 60 times a second while anyone's mid-walk.
		return false

	return false


## Called by Station once it's determined there's nothing left to interact
## with here and this technician covers more than one station - starts them
## physically walking toward next_station_id (see tick() above for the
## actual movement).
func start_traveling_to(next_station_id: String) -> void:
	travel_target_station_id = next_station_id
	is_traveling = true
	current_station_id = ""


## Called by Station right after this technician actually does something -
## deposits a carried part, picks one up, or loads the active slot - a brief
## real pause representing physically handling it, during which tick() won't
## let them immediately try another action or decide to leave.
func begin_interacting() -> void:
	is_interacting = true
	_interact_elapsed = 0.0
	# Real work happened - the routing is evidently fine right now, so the
	# bounce fail-safe's streak and escalating cooldown both start over.
	_acted_since_arrival = true
	_unproductive_streak = 0
	_next_suppress_seconds = BOUNCE_SUPPRESS_SECONDS


## Logs the visit this technician is about to walk away from (see the bounce
## fail-safe notes above recent_visits), and trips the fail-safe if it
## completes a streak of wasted trips. Called by Station._travel_if_worthwhile()
## once pick_next_station() has chosen somewhere else, BEFORE committing to it.
## Returns true if the fail-safe just tripped - the caller must then re-plan,
## since the destination it was about to commit to is now suppressed.
func record_departure() -> bool:
	var productive := _acted_since_arrival
	recent_visits.append({"station_id": current_station_id, "productive": productive})
	if recent_visits.size() > VISIT_HISTORY_SIZE:
		recent_visits.pop_front()
	if productive:
		_unproductive_streak = 0
		return false
	_unproductive_streak += 1
	if _unproductive_streak < BOUNCE_UNPRODUCTIVE_VISITS:
		return false

	# Every station in the wasted streak - covers a 2-station ping-pong and a
	# longer cycle alike.
	var looped: Array[String] = []
	for i in range(recent_visits.size() - _unproductive_streak, recent_visits.size()):
		var id: String = recent_visits[i]["station_id"]
		if id != "" and not looped.has(id):
			looped.append(id)
	for id in looped:
		_suppressed_stations[id] = _next_suppress_seconds
	push_warning("%s was bouncing between %s with nothing to do - ignoring them for %.0fs. Recent visits: %s" % [
		technician_name, ", ".join(looped), _next_suppress_seconds, str(recent_visits)])
	bounce_breaks += 1
	_unproductive_streak = 0
	_next_suppress_seconds = min(_next_suppress_seconds * 2.0, BOUNCE_SUPPRESS_MAX_SECONDS)
	return true


func is_route_suppressed(station_id: String) -> bool:
	return _suppressed_stations.has(station_id)


func _tick_route_suppression(delta: float) -> void:
	if _suppressed_stations.is_empty():
		return
	for id in _suppressed_stations.keys():
		_suppressed_stations[id] -= delta
		if _suppressed_stations[id] <= 0.0:
			_suppressed_stations.erase(id)


## Chooses which of this technician's OTHER assigned stations to head to
## next, once Station._technician_act() has determined there's nothing left
## to do at the current one. Regardless of routing_strategy, delivering
## anything already being carried always comes first - there's no reason to
## walk past your own cargo's destination to go start a different machine.
## Beyond that, the two strategies genuinely disagree about what's worth
## doing next:
## - PUSH_THROUGH chases a READY station (a finished part waiting to be
##   picked up and carried onward) ahead of starting fresh work, favoring
##   getting individual Parts through the line fast.
## - MAXIMIZE_MACHINES chases a completely IDLE station with real loadable
##   work available (Station.has_actionable_work()) ahead of collecting a
##   finished part, favoring keeping as many machines running at once as
##   possible over any single Part's speed.
## Ties within a priority tier go to whichever candidate is physically
## closest - a real question now that technicians have real positions.
##
## Bug fix: this used to always return the "best" candidate even when NONE of
## them actually had anything worth doing (every candidate landing in
## _priority_tier_for()'s tier-3 fallback, "nothing special here either") -
## Station._technician_act() then unconditionally walked there anyway, and
## since arriving found the exact same "nothing to do" verdict, immediately
## turned back around next tick. With two stations and nothing productive at
## either, that's a technician stuck permanently walking back and forth
## between them, reported as "two technicians got stuck bouncing back and
## forth between 2 stations." Now returns current_station_id (i.e. "stay put,
## nowhere is actually worth walking to") whenever the best candidate is
## still only tier 3 - NOTHING_TIER below, matching _priority_tier_for()'s
## own fallback value. A technician still reacts immediately once real work
## appears somewhere, since Station._technician_act() re-evaluates every
## frame; this only stops them from wandering when there's genuinely nothing
## productive anywhere among their assigned stations.
const NOTHING_TIER: int = 3

func pick_next_station(station_by_id: Dictionary) -> String:
	var candidates: Array[String] = []
	for id in real_assigned_station_ids():
		# Suppressed = the bounce fail-safe caught this station luring us over
		# with work that wasn't there (see record_departure()).
		if id != current_station_id and not is_route_suppressed(id):
			candidates.append(id)

	var best_id: String = current_station_id
	var best_tier := 99
	var best_dist := INF
	for id in candidates:
		var station: Station = station_by_id.get(id)
		if station == null:
			continue
		var tier := _priority_tier_for(id, station)
		var dist := current_position.distance_to(station.position)
		if tier < best_tier or (tier == best_tier and dist < best_dist):
			best_id = id
			best_tier = tier
			best_dist = dist

	# The NC shelf's pickup side (GameData.nc_pickup): reworked/scanned parts
	# waiting to be carried back to the line rank like a READY station - a
	# finished part to move on.
	var nc := GameData.NC_PICKUP_ID
	if current_station_id != nc and not is_route_suppressed(nc) and GameData.nc_pickup_worth_visiting(self):
		var tier := 1 if routing_strategy == RoutingStrategy.PUSH_THROUGH else 2
		var dist := current_position.distance_to(GameData.nc_pickup_position)
		if tier < best_tier or (tier == best_tier and dist < best_dist):
			best_id = nc
			best_tier = tier
			best_dist = dist

	if best_tier >= NOTHING_TIER:
		return current_station_id
	return best_id


## Design request: multiple technicians can be assigned to the same station
## (Station.assigned_technicians, plural), but "there shouldn't be more than
## one technician working a station," and "there shouldn't be multiple
## technicians ever walking toward a station unless they have a reason to."
## Two coordination checks below implement the exact rules given:
##
## 1. Carrying a part bound here is ALWAYS a valid, unconditional reason to
##    go (tier 0, checked first, bypasses everything below) - "they can
##    transfer a part into the queue rack if they have one" regardless of
##    who else is working the station or headed there. Two technicians who
##    both have cargo for the same station both still walk there for exactly
##    this reason ("only the first one to get there will stay at that
##    station" - see Station._technician_act()'s active_worker claiming).
##
## 2. Without cargo, this is only a real "go do work here" reason if nobody
##    else is already working it (station.active_worker) or already headed
##    there (station.incoming_technician - a reservation claimed the instant
##    another technician commits to this exact destination, see that field's
##    own comment on Station). This REPLACED a live "whoever is physically
##    closest right now" real-time race
##    (GameData.closest_assigned_technician_distance(), removed) - player
##    report: "id like there to be no point in time where technicians are
##    operating at the same station... they need to be calculating ahead of
##    time their route and making that known to other technicians so they
##    will not path to the same station." The distance race had a real gap a
##    reservation doesn't: a tie (equally distant, common when two
##    technicians start out parked together) resolved in NOBODY's favor
##    under strict less-than, so neither backed off and both could commit to
##    the same open station in the same frame - exactly the "technicians
##    bouncing between stations, not making progress" symptom reported. A
##    reservation claimed synchronously at decision time has no such gap:
##    whichever technician's turn happens to come first in a given frame
##    claims it, and every other technician evaluating the same candidate
##    later that same frame (or any frame after) sees the claim and skips it,
##    regardless of relative distance.
func _priority_tier_for(station_id: String, station: Station) -> int:
	for part in carried_parts:
		if GameData.next_station_id_for(part) != station_id:
			continue
		# Carrying a part bound here is a reason to go ONLY if there's somewhere
		# to put it down. Without this capacity check, a technician holding a
		# part for a station whose active slot is busy AND whose queue rack is
		# full would walk there, fail to deposit
		# (Station._deposit_one_carried_part() bails on can_accept_part()),
		# leave for their other station, and immediately commit back again -
		# forever. Reported as a technician "bouncing back and forth between
		# shelling and the printer" while Tier 1 Shelling was mid-run with a
		# full one-slot rack, and self-correcting on upgrade to Tier 2, which
		# opens extra parallel slots so the deposit finally succeeds.
		#
		# This does NOT weaken the coordination rule below it: tier 0 still
		# bypasses the active_worker/incoming_technician checks, so another
		# technician working or heading to this station never blocks a
		# delivery. It only declines to make a trip that physically cannot
		# accomplish anything. Once the station frees up, this returns 0 again
		# and the delivery happens.
		if station.can_accept_part():
			return 0

	if station.active_worker != null and station.active_worker != self:
		return NOTHING_TIER
	if station.incoming_technician != null and station.incoming_technician != self:
		return NOTHING_TIER

	var is_ready := station.current_state == Station.State.READY
	var is_actionable_idle := (
		station.current_state == Station.State.IDLE and station.has_actionable_work()
	)

	if routing_strategy == RoutingStrategy.PUSH_THROUGH:
		if is_ready:
			return 1
		if is_actionable_idle:
			return 2
	else: # MAXIMIZE_MACHINES
		if is_actionable_idle:
			return 1
		if is_ready:
			return 2

	return NOTHING_TIER


# --- Persistence (save/load) ---------------------------------------------
#
# carried_parts saves only part ids: the Part instances themselves are
# serialized once by GameData.active_parts (see Part.to_dict()'s note) and
# handed back here by GameData.load_from_dict() so the technician carries the
# same object the rest of the shop sees. Same reasoning applies in reverse for
# Station.assigned_technicians/active_worker, which save a technician index
# into GameData.technicians rather than a copy of the technician.


func to_dict() -> Dictionary:
	var carried_ids: Array = []
	for part in carried_parts:
		carried_ids.append(part.part_id)
	return {
		"technician_name": technician_name,
		"role": int(role),
		"skill_tier": int(skill_tier),
		"routing_strategy": int(routing_strategy),
		"assigned_station_ids": assigned_station_ids.duplicate(),
		"department_skill": department_skill.duplicate(true),
		"geometry_familiarity": geometry_familiarity.duplicate(true),
		"factory_levels_stuck_with_you": factory_levels_stuck_with_you,
		"current_station_id": current_station_id,
		"travel_target_station_id": travel_target_station_id,
		"is_traveling": is_traveling,
		"has_real_position": has_real_position,
		"position_x": current_position.x,
		"position_y": current_position.y,
		"is_interacting": is_interacting,
		"interact_elapsed": _interact_elapsed,
		"carried_part_ids": carried_ids,
		"assigned_contract_ids": assigned_contract_ids.duplicate(),
		"is_founder": is_founder,
	}


## Rebuilds everything except carried_parts, which GameData.load_from_dict()
## resolves separately once every Part exists - see restore_carried_parts().
static func from_dict(data: Dictionary) -> Technician:
	var tech := Technician.new()
	tech.technician_name = str(data.get("technician_name", "Technician"))
	tech.role = data.get("role", StaffRole.TECHNICIAN) as StaffRole
	tech.skill_tier = data.get("skill_tier", SkillTier.APPRENTICE) as SkillTier
	tech.routing_strategy = data.get("routing_strategy", RoutingStrategy.MAXIMIZE_MACHINES) as RoutingStrategy
	tech.factory_levels_stuck_with_you = int(data.get("factory_levels_stuck_with_you", 0))
	tech.current_station_id = str(data.get("current_station_id", ""))
	tech.travel_target_station_id = str(data.get("travel_target_station_id", ""))
	tech.is_traveling = bool(data.get("is_traveling", false))
	tech.current_position = Vector2(
		float(data.get("position_x", 0.0)), float(data.get("position_y", 0.0)))
	# Defaulted rather than assumed false, so a save written before this field
	# existed doesn't hand back an already-placed technician who then teleports
	# on their next reassignment (the very bug the flag exists to prevent):
	# anyone standing at a station, or mid-walk, demonstrably has a position.
	tech.has_real_position = bool(data.get("has_real_position",
		tech.current_station_id != "" or tech.is_traveling))
	tech.is_interacting = bool(data.get("is_interacting", false))
	tech.is_founder = bool(data.get("is_founder", false))
	tech._interact_elapsed = float(data.get("interact_elapsed", 0.0))

	# Typed Array[String] - a plain .duplicate() off JSON would hand back an
	# untyped Array and fail the assignment.
	tech.assigned_station_ids.clear()
	for id in data.get("assigned_station_ids", []):
		tech.assigned_station_ids.append(str(id))

	tech.department_skill = _int_valued_dict(data.get("department_skill", {}))
	# FLAT (geometry_name -> stars), same shape as department_skill above.
	# Deliberately noted because GameData.geometry_familiarity is the nested
	# shop-wide one (geometry -> {station_id: stars}) and this used to be
	# restored as if it were nested too - which meant a save loaded fine until
	# a technician had actually gained hands-on experience, and from then on
	# every load blew up in _int_valued_dict() and left the whole roster as
	# nulls. See familiarity_for_geometry()/gain_experience() for the real shape.
	tech.geometry_familiarity = {}
	var fam: Dictionary = data.get("geometry_familiarity", {})
	for geometry in fam:
		tech.geometry_familiarity[str(geometry)] = float(fam[geometry])
	tech.backfill_department_skills()
	tech.assigned_contract_ids.clear()
	for id in data.get("assigned_contract_ids", []):
		tech.assigned_contract_ids.append(int(id))
	return tech


## JSON round-trips every number as a float; skill/familiarity values are
## whole stars and are compared/incremented as ints everywhere else, so they
## get coerced back on load rather than silently becoming 3.0 == 3 floats.
static func _int_valued_dict(raw: Dictionary) -> Dictionary:
	var out := {}
	for key in raw:
		out[str(key)] = int(raw[key])
	return out


## Second load pass, called by GameData.load_from_dict() once every Part in
## active_parts exists and can be looked up by id.
func restore_carried_parts(data: Dictionary, parts_by_id: Dictionary) -> void:
	carried_parts.clear()
	for raw_id in data.get("carried_part_ids", []):
		var part: Part = parts_by_id.get(int(raw_id))
		if part != null:
			carried_parts.append(part)
