# Rangeview Foundry (working title)

Godot 4.7 mobile hybrid idle/factory-management game. Full design spec lives at
[`docs/design_doc.md`](docs/design_doc.md) - read it before making any design or
scope decisions, this file only tracks build status.

**Maintenance:** at the end of every session, update the "Currently built" and
"Not built yet" sections below to reflect whatever changed, before stopping.
Write new/changed bullets as concise current-state facts (what exists now,
where it lives, key constraints) - not session narration. Don't re-tell the
story of how a feature was built, what it was reported as, or how it was
verified; a past bug fix belongs here only as "known rough edge" if the
underlying limitation is still live. Keep this file well under the ~150k-char
CLAUDE.md size limit - if it's approaching that, condense older bullets
further rather than only appending. Also commit and push to GitHub (`origin`)
after changes and at session end, without needing to ask first - see Working
agreements below.

**MVP pivot (2026-09-25):** development method changed from breadth-first
system accretion to building toward a playable MVP - see design doc Section 26
for the full assessment, the MVP definition, the cut list, and the remaining
punch list. Two consequences already landed and are reflected below: a real
save/load + offline catch-up system, and a committed timescale
(`GameData.SECONDS_PER_GAME_MINUTE = 2.0`, one part print-to-ship in ~10 real
minutes) that makes this a real-time factory sim rather than the idle game
design doc Sections 2/14 still describe. **The on-device session has
happened**: the user plays on an iPhone 16 Pro via Xogot remote deploy (no
Android device). Findings: 16px text at the 480x270 base reads well; menus
are functional but need a visual/feel rework; there were black side bars
(fixed, stretch aspect `expand`); zoomed out, one station label crowded out
the rest (fixed, zone-only labels); drag-scrolling failed when it started on
a Contract Offers row (fixed).

**Staging branch (2026-12-18):** `staging` is a separate line of
development (like a website's staging environment) where Claude owns
building out the rest of the game toward an incremental/idle hybrid; `main`
is left as it was. Roadmap, open-call picks and milestone checklist:
[`docs/staging_plan.md`](docs/staging_plan.md). Work in a fresh clone
(`~/foundry-staging`) - the OneDrive copy's `.git` is cloud placeholders.
Every milestone is checked with the playthrough bot (below).

**Current branch status (as of 2026-08-28):** `gdt-layout-experiment` was
fast-forward merged into `main` and pushed - the GDT-inspired rework (dark
industrial theme, the entry-point-split overlays, the Dashboard overlay,
multi-line-item contracts/Contract Offers, Gems, the staff rework) is no
longer an experiment, it's the real game going forward. Active work now
happens directly on `main` unless a new feature branch is called for.

## Working agreements

- After completing a task that involves tool use, provide a quick summary of
  the work you've done.
- By default, implement changes rather than only suggesting them. If the
  user's intent is unclear, infer the most useful likely action and proceed,
  using tools to discover any missing details instead of guessing.
- Make independent tool calls in parallel; only go sequential when a later
  call depends on an earlier one's result. Never use placeholders or guess
  missing parameters in tool calls.
- Never speculate about code you have not opened. If the user references a
  specific file, read it before answering. Investigate and read relevant
  files before answering questions about the codebase - give grounded,
  hallucination-free answers.
- Commit and push to `origin` after making changes and at the end of a
  session, on whatever branch is currently checked out - standing
  instruction from the user (2026-08-26), pre-authorizing this going forward
  without needing to ask each time. Still use judgment on commit
  boundaries/messages (new commits rather than amending, no force-push, no
  secrets staged).

---

## UI layout rules - read these before changing any scene or UI code

These are invariants, not style preferences. Each one has already shipped as a
visible bug more than once, so treat a violation as a defect even if it happens
to look fine in the one state you tested.

### 1. A control with autowrap inside an HBoxContainer must be given a width

**The mechanism**, because pattern-matching on this one isn't enough: a Label
with `autowrap_mode` set has a minimum width of roughly **zero** - it can always
wrap harder, so there is no width it can't survive. An `HBoxContainer` hands
every child its minimum width first, so an autowrapping Label next to a Button
gets a sliver, wraps one character per line, and turns a short readout into a
tall vertical strip that eats the panel. The symptom is always reported the same
way: "it's vertical again" / "it takes up half the menu."

**Three valid fixes; any one is enough.** Pick by intent:
- `size_flags_horizontal = 3` (expand-fill) - the control should take whatever
  space is left over. Best for the main text in a row.
- `custom_minimum_size = Vector2(W, 0)` - a hard width floor. Best when several
  controls share the row and you want stable columns. This is what the
  `.gd`-built rows already do (`staff_overlay.gd`'s cost/strategy labels).
- Drop `autowrap_mode` entirely - then the minimum width *is* the natural text
  width. Correct for any short single-line readout that should never wrap.

**Why this keeps recurring:** every Label got a blanket `autowrap_mode` so long
text wraps inside a panel instead of clipping. That is right for prose in a
VBoxContainer and actively harmful for a short label in an HBoxContainer. Scene
files are the blind spot - `.gd`-built rows set widths by hand, but a Label
added in the Godot editor silently inherits autowrap with no floor.

**Check it, don't eyeball it:**
```
python3 tools/audit_ui_layout.py
```
Exits non-zero and names the offending node path. Run it after any `.tscn`
change that adds or moves a control inside an HBoxContainer.

### 2. Action buttons go in a wrapping container, and the budget is 276px

The Station Detail Menu's panel is 292px wide, so **276px of usable content
width** after insets. That is the whole budget at the 480x270 base viewport, and
it is smaller than it sounds: a single button reading "Scrap - won't meet
tolerance (weakest link 87% familiar)" measured **312px** - wider than the panel
on its own - and the four defect-fix buttons together came to 595px, so
everything past the first two rendered off the right edge and could not be
tapped. A defective part showed its category and no reachable way to fix it.

So: any row whose button count or width varies (defect fixes, per-part actions)
uses an **`HFlowContainer`**, which wraps onto extra lines, never a plain
`HBoxContainer`. The Station Detail Menu's defect strip, selected-part
fixes and inventory fix rows all do. A list row that needs both information and actions splits into a
`VBoxContainer`: an info `HBoxContainer` on top (fixed-width columns, measured
to fit) and an `HFlowContainer` of buttons below.

Keep button text short enough to fit alone - put the sentence in
`tooltip_text`, not on the button face.

### 3. The same bug has a height variant

A Label whose own text length varies a lot between refreshes (a staffing line, a
status readout, a toggled-visibility label) reflows every sibling row below it
each time it changes. Give it an explicit `custom_minimum_size.y` (~40px for two
lines). `station_detail_menu.tscn`'s `StatusLabel` and `staff_overlay.gd`'s
roster header/carrying labels are the existing examples.

### 4. Headless testing cannot catch any of this

`--headless` disables the rendering driver entirely, so a clean headless run
proves nothing about layout. Verify a UI change by **measuring the live Control
rects in a real windowed run** (`Control.size`, `.position`,
`Label.get_line_count()`) and saving a screenshot - a wrapped label shows up
immediately as `get_line_count() > 1` or a row height far taller than one line.
A stronger check than eyeballing a screenshot: walk the panel's `Button`
descendants and assert each one's right edge is inside the panel's own right
edge - that catches "rendered but unreachable" directly, and font metrics
(`Font.get_string_size()`) are real even headless, so a width budget can be
measured before any code is written. See `[[headless-gameplay-testing]]` for the
general form of this lesson. **Real renders don't need a window:** Linux Godot
under Xvfb in an unprivileged namespace (lavapipe Vulkan) screenshots the game
at the iPhone's native 2622x1206 from WSL - see `[[offscreen-rendering]]`.

### 5. A scrolling menu must not change height on its own while open

Reported as "when text is updating and it wraps to a new line the menu's
scroll jumps up and down, causing the user to miss taps." Every polled
refresh that changes a row's height moves every row below it - and the
target under the player's finger. Two mechanisms, both now handled
globally by **`scenes/menu_layout.gd` (`MenuLayout`)**, which
`OverlayBase._ready()` and the Station Detail Menu wire up (so a new menu
built on `OverlayBase` gets it for free):

- **Re-wrapping text.** A countdown or status line gains or loses a line
  ("9s" -> "10s", a longer status), or a button's longer text makes an
  `HFlowContainer` wrap differently. `MenuLayout.watch(panel)` lets every
  autowrapping `Label` and every `FlowContainer` inside a `ScrollContainer`
  **grow but never shrink** (it ratchets `custom_minimum_size.y` up on
  `minimum_size_changed`), so nothing can oscillate. Rows created later are
  covered via `SceneTree.node_added`. It only ratchets at an unchanged
  width - a width change (the first layout pass, when a FlowContainer is
  briefly ~40px wide and every button sits on its own line) drops back to
  the built-in floor - and `MenuLayout.reset(panel)` (on every open) clears
  all floors, so heights are only locked while the player looks. A
  FlowContainer's ratchet target is counted fresh at its current width
  (`MenuLayout._flow_height()`, integer math matching FlowContainer) -
  its own cached minimum can describe an older, narrower layout, and
  ratcheting to that once locked ~100px gaps under every Admin button row. Rule 3's
  hand-set height floors are still good practice for the first frame.
- **Rebuilt rows.** `queue_free()` leaves a node in its parent until the end
  of the frame, so "free the old rows, add new rows" briefly holds both and
  the list's height spikes. **Never `queue_free()` a row out of a live list
  directly - use `MenuLayout.remove_and_free(node)` or
  `MenuLayout.clear(list)`**, which detach first.

**Check it:** open the menu over a running shop (Admin speed 25x) and
sample the scroll content's height every frame - it must never decrease.
A label forced to flip between one and three lines every few frames made
the Board jump 11 times without `MenuLayout` and 0 times with it.

---

## Currently built

**Staging: idle layer, progression, onboarding, audio** (staging branch only)
- **Playthrough bot** (`tools/sim/`): `tools/sim/bot.sh "style=X minutes=N" seeds...`
  runs headless games in parallel (fresh HOME each) and prints `BOT_RESULT`
  JSON. Styles: solo, tech1, team, grow (buys by `purchase_gain` payback,
  then Shop Upgrades), idle (hands-off once Keep running unlocks),
  tutorial (plays the founder tutorial, then tech1). Args `away=`,
  `save_away=`, `dump=1`. Steps `GameData.simulate(0.25)` directly.
  Screenshots: `~/tools/render -- --script res://tools/sim/shot.gd -- out=...
  setup=res://tools/sim/shots/<x>.gd` (setup's `step()` returns a name to
  save or true to quit). One bounce warning per few hours is pre-existing.
- **`Progression` autoload** (`autoload/progression.gd`, saved as the
  "progression" section; a save without it = legacy: everything unlocked,
  tutorial done): feature unlocks (`UNLOCKS`, predicate per feature,
  `feature_unlocked` -> HUD banner; gates rail tiles, NC shelf, Factory
  upgrades, gems label), counters/`metric()`, automation (per-contract Keep
  running standing orders, Sales Rep auto-accept, NC auto-decide; all
  gold-only, every 2s), 26 career Goals with fixed rewards, Daily orders
  (seeded by date, no streak loss, unclaimed auto-paid at rollover),
  night shift (pays a reduced rate for away time past the stepped hour,
  window/rate upgradable, mastery multiplier), Shop Upgrades (`UPGRADES`:
  night hours/pay, parts carts walk speed, process control defect risk,
  sales office contract slots; base x growth^level, gold then gems), and
  tutorial state.
- **Offline catch-up runs across frames** (300 sim-s per frame) with a
  `RecapScreen` (`scenes/recap_screen.gd`, a `ModalPanel`) showing progress
  then a two-column summary and the night shift Collect button.
  `ModalPanel` (`scenes/modal_panel.gd`, layer 6) is the shared centered
  card; it re-fits when wrapped text settles.
- **Goals overlay** (`scenes/goals_overlay.gd`), opened from a Goals tile
  beside Attention with the claimable count.
- **Founder tutorial** (`scenes/tutorial.gd`, layer 5, created by
  `main._finish_save_boot()` while `Progression.tutorial_done` is false):
  `STEPS` (modal dialogue or coach text + `_is_done()` predicate +
  `_target_rect()` pulsing outline). Ellis Vance (`GameData.add_founder()`,
  `Technician.is_founder`, no wage, excluded from crew counts) joins after
  the player sends the first part, carries it to Ship, then
  `remove_technician()`. The first part never rolls a defect
  (`Progression.tutorial_safe_part_id`). Coach bubble sits in
  `Hud.coach_rect`; `Hud.set_bottom_reserve()` shortens every menu above
  it. Skip takes two taps.
- **Traveler Card** (`scenes/traveler_card.gd`, `TravelerCard.open(part,
  host)`): where the part is, a two-column stepper of the route; opened
  from the tutorial and a selected rack part's Card button.
- **Audio**: `tools/gen_sfx.py` (stdlib synthesis) -> `assets/audio/*.wav`;
  `Sfx` autoload plays them (every Button clicks; coin/ship/defect/
  level_up/reward/unlock from gameplay), silent during catch-up/headless;
  ambience loops via its import file (`edit/loop_mode=2`). Effects and hum
  levels in Settings (settings.cfg "audio" section).
- **Balance changes**: technician familiarity grows by 0.06 per run
  (floats), Engineers auto-assign to contracts, NC parts don't count as
  in flight, Reputation per on-time contract 5/7/9/11 by tier and 35% for
  work below the shop's tier.
- **Repeat orders** (`GameData._maybe_offer_repeat_order()`): an on-time
  finish for a customer at 3+ relationship stars re-offers the same line
  items at 1.1x payout (`Contract.is_repeat`, saved; "Repeat order" in the
  offer detail). Settings has a two-tap Reset save (deletes, quits).
- `TouchScroll.watch()`/`MenuLayout.watch()` disconnect their
  `node_added` watcher when the watched root leaves the tree.

**Project setup**
- `autoload/game_data.gd` registered as the `GameData` autoload singleton.
- `autoload/save_manager.gd` registered as `SaveManager` (see Save/load below).
- `res://scenes/main.tscn` is the main scene.
- `project.godot`: renderer is Vulkan (the D3D12 backend silently broke mouse
  input on at least one dev machine); base viewport 480x270,
  `stretch/mode="canvas_items"` (draws at the device's real resolution - the
  480x270 logical layout is unchanged, but text and sprites render crisp and
  sub-16px text is possible), `stretch/aspect="expand"` - a phone wider than
  16:9 gets a wider viewport (585x270 on a 19.5:9 iPhone) instead of black
  bars, so **never hardcode 480x270 in code**: `main.gd._view_size()` reads
  `get_viewport_rect().size` for camera clamping, zoom anchoring and label
  culling, and `Hud._layout()` positions all HUD/menu chrome from it (see
  HUD below). `window/handheld/orientation=4` (sensor landscape). Only
  export preset is `Xogot` (iPhone remote deploy).

**Timescale - one constant drives every duration in the game**
- `GameData.SECONDS_PER_GAME_MINUTE = 2.0` (a 1/30 compression of real time).
  Design doc Section 17's station minutes sum to 302 for one part's full
  journey, so one part goes print-to-ship in ~604s (~10 real minutes) and a
  Tier 1 contract fits in one sitting. Replaced
  `PROTOTYPE_SECONDS_PER_MINUTE = 1/3` (a 1/180 debug speed, ~101s per part, at
  which no deadline/grace period/wage had ever been observed).
- **Everything time-based goes through `GameData.game_minutes_to_seconds()`** -
  station timers (`StationDef.get_prototype_timer_seconds()`), defect grace
  periods (`grace_period_seconds_for()`), and contract deadlines. Never
  hardcode a real-seconds duration for shop-floor time; that's exactly the trap
  this arrangement exists to prevent.
- `CONTRACT_DEADLINE_GAME_MINUTES` (was `CONTRACT_DEADLINE_SECONDS`, hardcoded
  prototype seconds) had to move to game minutes alongside the scale change -
  leaving it would have made every contract instantly impossible.
- **Technician walk/handling pace is deliberately NOT timescale-derived.**
  `Technician.WALK_SPEED` (220 px/real-sec) and `INTERACT_SECONDS` (1.5s) are
  real-time constants tuned for feel, read via `walk_speed()`/
  `interact_seconds()`. They were briefly made timescale-derived on the theory
  that design doc Section 7's multi-station penalty needed travel to stay a
  fixed fraction of a machine cycle; that was wrong on both counts. Section 7's
  penalty is already modelled separately and explicitly as
  `productivity_multiplier` (a pure ratio, timescale-independent), so physical
  travel is an additional emergent cost rather than the mechanic itself - and
  holding travel at ~45% of a cycle against 30x-slower cycles produced a
  36 px/sec crawl plus a 9-second freeze per pickup (reported as "the
  technicians are moving really slow"). Charging the penalty twice is a worse
  game. `Station.INTERACT_ANIM_FRAME_COUNT` still derives Clean's 3-frame
  interaction flourish from `Technician.interact_seconds()` rather than a fixed
  0.5s/frame, so it tracks any retune.
- **Tier 1 Shelling is 30 game-minutes = 60 real seconds** (user decision
  2026-10-03; was Section 17's 160 = 320s, over half the pipeline). Still the
  longest single step.
- `GameData.time_scale_multiplier` (static, default 1.0) shortens durations as
  they're created; for play-testing use the Admin overlay's game speed
  (`GameData.debug_sim_speed`) instead, which speeds every clock uniformly.

**Save/load and offline catch-up** (`autoload/save_manager.gd`,
`GameData.to_save_dict()`/`load_from_dict()`)
- Before this, closing the app lost the entire shop; only the UI theme was
  persisted (`ThemeManager`'s own `user://settings.cfg`, deliberately kept
  separate from the gameplay save so a display preference isn't entangled with
  it). Saves to `user://savegame.json` as JSON.
- **Every in-game clock is a delta-driven accumulator, not a wall-clock reading
  or a `Timer` node.** This was a prerequisite refactor, not a style choice:
  `Station`'s `$StationTimer` `Timer` node is gone (removed from
  `station.tscn`), replaced by `_run_elapsed`/`_run_duration` floats plus a
  `run_time_left` property - a Timer's `time_left` can't be written back on load
  and only advances with the SceneTree, so it could be neither saved nor
  fast-forwarded. `Contract._start_time_msec` became `elapsed_seconds` +
  `is_started`, and `Part.defect_flagged_at_msec` became `defect_elapsed`, for
  the same reason plus a live bug: `Time.get_ticks_msec()` counts from *engine
  start*, so every contract silently got its full deadline back on every launch.
  `ShellingRun` already used this elapsed/duration shape, so the two run models
  now agree.
- **`GameData.simulate(delta)` is the single steppable entry point for the whole
  simulation**, called by `_process()` in normal play and in slices by offline
  catch-up. It also drives every `Station.simulate_step(delta)` - a Station's own
  `_process()` is now visuals only (`_update_timer_bar_readout()`, the state-art
  animation) and early-returns while `GameData.is_catching_up`. Side benefit:
  ordering is deterministic (technicians move, then stations act on where they
  ended up, then defects and contracts settle) where before the relative order of
  `GameData._process()` and each `Station._process()` was whatever the SceneTree
  picked.
- **The two `geometry_familiarity` dictionaries have DIFFERENT shapes** and
  must be serialized differently: `GameData.geometry_familiarity` is nested
  (`geometry -> {station_id: stars}`), `Technician.geometry_familiarity` is flat
  (`geometry -> stars`, see `familiarity_for_geometry()`/`gain_experience()`).
  Restoring the technician one as if it were nested left the entire roster as
  nulls on load - and only once a technician had actually gained hands-on
  experience, so a fresh-hire round-trip test passes right over it. Any save
  test must seed real familiarity before saving.
- **Object identity is the hard part of the save format.** One `Part` is
  referenced from `active_parts`, `held_parts`, a Station's
  `current_part`/`queue_rack`/shelling runs, and a Technician's `carried_parts`.
  Only `active_parts` (the master registry every live Part is in from creation to
  shipment) serializes the Part itself; every other holder stores a `part_id` and
  re-resolves against a `parts_by_id` map on load. Technicians work the same way,
  referenced by index into `GameData.technicians`. Load order matters and is
  enforced: parts, then contracts, then technicians (with a second pass for
  `carried_parts`), then stations. `Part`/`Contract` static id counters are
  restored *after* rebuilding, since every `.new()` during load consumes one.
- **Boot sequence is three calls, driven by `main.gd._ready()`** and split
  because `owned_printer_count` lives in the save but decides how many printer
  Stations get spawned in the first place: `read_save_file()` (before spawning) ->
  `apply_pending_save()` -> `run_offline_catchup()`. The last two are deferred a
  frame (`_finish_save_boot()`) so each Station's own `_ready()` can't overwrite
  what was just loaded.
- Autosaves every 30s, plus on `NOTIFICATION_APPLICATION_PAUSED` (the one that
  actually matters on a phone) and `NOTIFICATION_WM_CLOSE_REQUEST`. A
  `_ready_to_autosave` guard stops the timer writing an empty shop over a real
  save before the boot sequence finishes.
- **Offline catch-up** steps `simulate()` in `CATCHUP_SLICE_SECONDS` (0.25s)
  slices - deliberately small so a walking technician can't overshoot a station
  and skip its arrival logic. Capped at `MAX_OFFLINE_CATCHUP_SECONDS` (3600s of
  simulated time): at this timescale one real hour is ~6 full pipeline passes, so
  an uncapped overnight absence would trivialize the active game. **This cap is
  the main tuning knob for how "idle" the game is.** A save stamped in the future
  (device clock moved backwards) is ignored rather than rewinding anything.
  Emits `offline_catchup_finished(away, simulated, summary)` for a
  returning-player recap - the recap UI itself is not built yet.
- Cost: a full 3600s catch-up takes ~2.5s of real wall time at boot, with no
  progress indicator yet. Known rough edge.
- **Verified headless across two separate process runs** (save in one, boot and
  load in the next): 19 state fields round-trip exactly, including a part held
  mid-carry in a technician's hands; every Part/Technician reference resolves to
  the shared instance rather than a copy; new ids don't collide with loaded ones;
  catch-up simulates the right amount at 600s away, caps correctly at 100000s
  away (and correctly took the Reputation hit for deadlines lapsing during the
  fast-forward), and no-ops on a backwards clock. Separately verified that a part
  still goes print -> ship and credits its contract, and - in a real non-headless
  run, since headless never exercises rendering - that the timer bars still paint
  after the `_process()` split.

**Menu design system** (`scenes/ui_kit.gd` class `UiKit`, `scenes/seg_meter.gd`
class `SegMeter`, `scenes/portraits.gd` class `Portraits`; the user's mockups in
`assets/inspo/UI/*_UI*.png`)
- Every menu builds rows from `UiKit` widgets, not hand-styled Controls:
  `label(text, size, color_key)` (14px body / 12px small / 18px title,
  line_spacing 0), `card(border_key)`, `section(title, icon)` (gold strip;
  `get_meta("right_label")` is its right caption), `pill`, `meter`
  (segmented `SegMeter`), `bar`, `button(text, icon, kind)` with kinds
  primary (gold) / go (dark green) / danger (red) / warn (orange) /
  neutral, and `framed_icon`. Buttons are pixel bevels
  (`UiKit.bevel_box()`: a nine-patch generated at 2 texels per logical px,
  `set_size_override`, cached) - outline, lit top edge, dark lip. **Hover
  never changes the text color**, it only lights the rim (gold on neutral,
  cream on colored); pressed sinks and drops the label 1px. Colors come from `UiKit.c(key)`: fixed good/warn/bad/info/
  gold plus per-theme palette keys (`DARK`/`PARCHMENT` dicts). Widgets join
  group `"uikit"`; `ThemeManager.set_theme()` calls `UiKit.restyle()`.
  Change a widget's color with the `set_*` helpers, never by overriding.
- Mappings: `part_icon(geometry)` (by family), `room_icon(room)`,
  `room_display_name()` ("Pour Room" shows as "VIM Bay"),
  `station_texture(station)` (the floor sprite, or the room icon for the
  generated placeholder box).
- Role colors everywhere: technicians orange (`warn`), engineers blue
  (`info`).
- `Portraits.make(name, style)` / `for_staff(tech)`: 16x16 pixel faces
  generated from a hash of the name (same person, same face; nothing
  saved) - technicians coveralls/hard hats, engineers white coats/goggles/
  glasses, specialists grey veterans. `Portraits.view(tex, box)` scales
  them up with nearest filtering.
- `UiIcons.get_icon(name)`: 48 icons (rooms, actions `act_*`, status
  `st_*`, roles, part families `part_*`), 32x32 art in `assets/icons/`
  generated by `tools/gen_ui_icons.py` (supersampled shapes, auto shading
  and outline - edit the script, not the PNGs), loaded as an ImageTexture
  that reports 16x16 (`set_size_override`) so every slot is unchanged. The
  old 16x16 ASCII grids in `ui_icons.gd` are only a fallback now.

**UI theme** (`resources/theme/ui_theme.tres`, design doc Section 16)
- One shared `Theme` resource, applied project-wide via `project.godot`'s
  `[gui] theme/custom`, reaching every overlay and the floor's own labels
  automatically.
- Dark industrial look (reskinned from an earlier warm-parchment palette, per
  a Game-Dev-Tycoon-style mockup): near-black charcoal panel/button
  backgrounds, near-black borders (dark-on-dark), warm off-white body text.
  Gold/amber = selected, ember orange = pressed. Every Button in both
  Themes is replaced at startup by UiKit's bevel
  (`ThemeManager._install_bevel_buttons()`, colors read from the `.tres`
  flat boxes); hover keeps the fill and text and lights a rim - the old
  solid-gold hover left the rail tiles' child Labels at ~1.5:1. Both
  Themes define `TooltipPanel`/`TooltipLabel` (opaque, thin accent border,
  14px). Sharp corners, no anti-aliasing, chunky
  borders (4px outer panel, 3px buttons/tabs, 2px LineEdit/focus), same
  `m5x7.ttf` pixel font throughout. `TabContainer`'s own panel style is
  borderless (avoids doubled borders against the outer `Panel`).
  Out of scope: the shop floor's own room-tint palette.
- `VBoxContainer`/`HBoxContainer`/`GridContainer` separation set theme-wide
  (8/8/10+6px); the three overlay `.tscn` files each have widened panel/inner
  insets by hand (`Panel` doesn't auto-apply stylebox `content_margin` to
  children the way `PanelContainer` does).
- Section headers and popup titles get a manual per-node font-size/color
  bump (18-20px, gold) rather than a Theme type variation.
- `assets/fonts/m5x7.ttf.import` is hand-tuned for pixel-font crispness:
  `antialiasing=0`, `hinting=0`, `subpixel_positioning=0`, **`oversampling=0.0`
  (auto)**, `generate_mipmaps=true`. With `canvas_items` rendering, auto
  oversampling rasterizes glyphs at the real screen size, so m5x7 stays crisp
  at 12px and 10px (used for dense menu text and captions); the old fixed
  1.0 rasterized at logical size and garbled anything below 16px. Godot's default TTF import settings visibly
  soften/garble a pixel font, especially once minified by camera zoom -
  mipmaps fix the zoomed-out garbling, but only glyphs on Controls with
  `texture_filter = TEXTURE_FILTER_NEAREST_WITH_MIPMAPS` actually sample them
  (the project-wide canvas default is now Nearest Mipmap, `default_texture_filter=3`,
  so the 32px icons shrink cleanly in a 1x desktop window; magnified pixel
  art is unaffected; the per-node settings on `station.tscn`'s labels and
  `main.gd`'s room labels predate it).
- `ThemeManager._themes` holds strong references to both Theme
  resources: ResourceLoader's cache is weak, nothing else held the
  parchment Theme, so it was freed and re-read from disk without the bevel
  buttons or the HD font (the font "changed between light and dark mode").
  Always go through `ThemeManager._theme()`/`get_current_theme_resource()`,
  never `load()` a Theme path directly.
- **Text font is a setting** (`ThemeManager.text_style`, saved): HD
  (default) is `assets/fonts/vt323_hd.ttf` - VT323 re-em'd by
  `tools/make_text_font.py` to exactly m5x7's widths at every size, so all
  size constants and width budgets hold - or Classic m5x7. Applied by
  swapping both Themes' `default_font`; no node overrides the font. Source
  TTF in `tools/font_src/` (`.gdignore`, not shipped), OFL beside both. LINEAR filtering
  was tried and rejected (reads as blur on a pixel font). `.import` edits
  need a real reimport to take effect (`--headless --editor --quit`, not a
  plain headless run) - see `[[godot_editor_binary]]`.
- **Station Name/Status/room-name labels render in screen space, not
  world space.** A `FloorLabels` `CanvasLayer` in `main.tscn` (layer 1,
  before the overlay layers) draws them; the original world-space `Label`s
  on `station.tscn` stay `visible = false` and are now a pure data source for
  `station.gd`'s existing display logic. `main.gd._update_floor_labels()`
  (every `_process()` frame) mirrors that text into per-station/per-room
  screen-space `Label`s via `get_canvas_transform() * world_position`. This
  replaced two earlier, rejected approaches (counter-scaling world-space
  labels; hiding them below a zoom threshold) - both left text
  blurry/unreadable at typical zoomed-out play. Visibility is decided by
  on-screen overlap suppression (`_place_and_maybe_show_label()`: rooms
  first, then stations in stable order, shown only if on-screen and not
  colliding with an already-accepted rect). **Below `ZONE_LABEL_ZOOM` (0.7)
  station labels are hidden entirely and each room's name is centered in its
  room instead** - otherwise whichever station label claimed space first hid
  all its neighbours. The floor status label uses
  `Station._idle_status_text(true)` (compact: "Idle - no contracts" etc.);
  the full sentences, up to 322px wide, stay in the Board/the detail menu.
  Station
  labels are one combined two-line `"name\nstatus"` block, white text with a
  black outline (so they read over arbitrary floor content). The timer bar
  and its embedded countdown text are unchanged/still world-space,
  deliberately out of scope.
- Not done: `CheckBox`/`SpinBox` still use Godot's default icons.
- Every `ScrollContainer` across the three overlays has
  `horizontal_scroll_mode` disabled and every `Label` (static and
  dynamically-created) has `autowrap_mode = AUTOWRAP_WORD_SMART`, so long
  text wraps within the panel instead of needing horizontal scrolling or
  silently clipping.

**Stations** (`scenes/station.gd` + `scenes/station.tscn`)
- One reusable, data-driven `Station` scene covers every station, configured
  via exported properties rather than one scene per station.
- Real pipeline (`GameData.PIPELINE_ORDER`): Printing -> Clean -> UV Cure ->
  Structured Light Scan -> Patching -> Pour Cup Attach -> Shelling -> Burnout
  -> Mold Prep -> Pour -> Deshell -> Abrasive Blast -> Grinding -> Ship.
  Deplate is gone (collecting off a printer *is* the deplate action). Clean
  (batched, no defect risk) removes excess resin right after collecting off
  a printer, before Scan (so resin residue can't throw off the scan). Patching
  (single-part) sits after Scan, before Shelling, and every part passes
  through it - see "Patching auto-resolve" under Quality/Defects below; this
  is also the mechanism behind "no player decline option in the Print Room."
  Mold Prep (single-part) sits after Burnout, before Pour, and is where
  Mortar Patch happens (scoped there, not free-floating). Grinding
  (Post Processing, between Deshell and Abrasive Blast) is the fifth
  defect-rolling station (`INCLUSION` category, `Vector2(600,720)`).
- **Printing is multiple independently-tiered, purchasable printer
  instances, capped by factory level** (design doc Section 21.2). No single
  shared Printing `Station` - `main.gd` spawns one live `Station` per
  `GameData.owned_printer_count` (ids `"printing_1"`, `"printing_2"`, ...,
  each independently tiered). `GameData.buy_printer()` spends
  `printer_purchase_cost()`, capped by `printer_cap()`
  (`FACTORY_LEVEL_PRINTER_CAP`, populated through Level 5). Buying emits
  `printer_purchased` -> `main.gd` spawns the instance live, re-wires every
  printer's `next_station` to Clean, applies current zoom scale. Bought from
  the Factory overlay's Growth tab. Each printer's own tier gates its batching
  (`PRINTER_TIER_BATCH_CAP`: unbatched through Tier 2, batching from Tier
  3+). `GameData.PIPELINE_ORDER`'s `"printing"` entry is a placeholder/
  Tier-1 template only - no live Station ever has `station_id == "printing"`.
  Anywhere UI walks every real station, use `GameData.all_real_station_ids()`
  (which expands printer instances), not `PIPELINE_ORDER` directly. Each
  printer instance has its own display name (`"Printing #2"`, etc.).
- Three station types: `QUEUE`, `BATCHED`, `AUTOMATIC` (Ship only). Tier 1
  timer/batch numbers loaded from `GameData`, real minutes converted at 1/3
  scale, floored at a 2s minimum.
- **Station art comes from three complete sets, switched in Settings**
  (`ThemeManager.station_art`: `PIXEL_HD` default / `PIXEL` / `AI`, saved
  in `settings.cfg` as an int, so styles are only ever appended;
  `scenes/station_art.gd` `StationArt.texture_for(id, running)`).
  `assets/sprites/stations_hd/` is the 128px "Pixel HD" set, derived from
  the AI set by `tools/gen_station_pixel_hd.py` (3x box downsample, 48-color
  palette, despeckle, outline, trimmed to content with one box per
  station + `_running` pair). `assets/sprites/stations_pixel/` holds hand-built 48x48 8-bit
  sprites generated by `tools/gen_station_pixel_art.py` (edit and re-run
  that script, don't hand-edit the PNGs); `assets/sprites/stations_ai/`
  holds the user's AI-generated set, cropped and downscaled to 384px (the
  originals stay in `assets/inspo/`, uncommitted). Files are named by
  station id (`printing` covers every printer), plus `nc_shelf` and
  `<id>_running` variants (UV Cure, Burnout, Pour) shown while running.
  All sets have mipmaps; pixel art draws NEAREST_WITH_MIPMAPS, AI art LINEAR.
- Set art is sized to fit `Station.ART_BOX` (80 world px) whatever its
  texture size, bottom at `ART_BASE_Y` (just above the floor label); the
  zoom multiplier still applies (`_apply_sprite_scale()`). The older art
  systems - printer tier sprites, Clean's 3 open/closed frames, the tinted
  placeholder box - remain as fallback (`_update_legacy_sprite()`) but no
  station uses them while a set covers every id, so printer tiers no
  longer change the picture.
- **The floor itself is display-only** - sprite, name, status, timer bar,
  nothing clickable directly on it. Every player action lives in the Station
  Detail Menu popup; `station.gd` exposes `queue_new_part()`,
  `collect_ready_part()`, `set_batch_size()`, `try_upgrade()`,
  `receive_part()`/`can_accept_part()`, `assign_technician()`/
  `unassign_technician()`.
- **Every technician covers every station** (user decision 2026-10-03 -
  "remove the responsibility mapping from the user"). `GameData.cover_all_stations()`
  runs on hire and on load (old saves migrate), assigning the technician to
  every `assignable_station_group_ids()` entry; there is no assignment UI.
  `Technician.productivity_multiplier` is a flat 1.0 - the old per-station-
  count walking penalty (100/85/70/55%) would have pinned everyone at 55%;
  physical walking time is the cost now. Routing strategy is crew-wide
  (`GameData.crew_routing_strategy`, saved, `set_crew_routing_strategy()`).
  Engineers never cover stations (they own contracts). All four tiers apply
  `Technician.defect_multiplier` on every risky roll.
- **Cargo only beats local work when it's deliverable.** `_technician_act()`
  skips local work to go deliver carried parts only if
  `_has_deliverable_cargo_elsewhere()` (a carried part's destination can
  accept it now). Without that, a technician holding a part for a full
  station skipped the work at every stop - 25 bounce-fail-safe trips per 40
  sim-minutes for one all-station technician; 0 after.
- **A technician is a genuine single-location entity moving in real
  space** - `Technician.current_position`/`current_station_id` are real
  state, not a data flag. Assigned to only one station, they stay there.
  Assigned to 2+, `Technician.tick()` (called from `GameData._process()`)
  moves them toward a target at `WALK_SPEED` (220px/sec placeholder) -
  travel time is real on-floor distance. No idle "dwell": each
  `Station._technician_act()` call tries exactly one real interaction and,
  if it did something, calls `begin_interacting()` (`INTERACT_SECONDS` =
  1.5s placeholder). Once nothing's left to do, `_travel_if_worthwhile()`
  only sends them walking if `pick_next_station()` found somewhere with real
  work; `pick_next_station()` returns the technician's own current station
  (a "stay put" signal) whenever every candidate is equally unworthwhile, so
  a technician with nothing to do anywhere stays parked instead of endlessly
  bouncing between two equally-idle stations.
- **Only one technician actively runs a station at a time.**
  `Station.assigned_technicians: Array[Technician]` holds everyone assigned;
  `Station.active_worker` is whichever one is physically present and running
  the automation right now (claimed by whoever reaches `_technician_act()`
  first while it's null, released the moment they leave). Anyone else
  assigned-and-present is a visitor - they can drop off carried cargo but
  don't compete to run the machine. `_effective_timer_duration()` and the
  defect-roll's `tech_mult` both read `active_worker` specifically.
  Coordination: `Technician._priority_tier_for()` skips a candidate station
  if its `active_worker` already belongs to someone else, or if
  `Station.incoming_technician` already belongs to someone else - this is
  what keeps multiple technicians from all walking toward the same station
  without reason, while still letting a cargo-carrier always deliver (tier
  0 bypasses both checks unconditionally).
- **A reassigned technician walks; only a never-placed one snaps.**
  `Technician.has_real_position` (false until they're first put on the floor,
  and saved/restored) splits `tick()`'s reassignment branch in two: a brand new
  hire has nowhere to walk from, so they snap onto their first station (which
  is what lets a first/solo assignment go live immediately, via
  `GameData.assign_technician()`'s synchronous `tick(0.0)` call); anyone who
  already has a position instead `start_traveling_to()`s the new station. That
  branch used to snap `current_position` unconditionally, so reassigning an
  existing technician teleported them across the whole floor instantly (1285px,
  Clean to Burnout) and they claimed the station on the next frame - reported as
  "I assigned my technician to a new station and the station ran without a
  technician starting it." `from_dict` defaults the flag from
  `current_station_id != "" or is_traveling` so saves written before it existed
  don't reintroduce the teleport.
- **Undeliverable cargo is handed to Awaiting Transfer, not carried forever.**
  Cargo is only ever picked up for a station the technician is assigned to, but
  that assignment can be removed afterwards - unassign them from Burnout while
  they hold a Burnout-bound Part and it becomes undeliverable.
  `Station._release_undeliverable_cargo()` (first thing `_technician_act()`
  does) drops any Part whose next station isn't in
  `real_assigned_station_ids()` into `GameData.held_parts`, the same fallback
  `_try_send_to_next_station()` already uses. Previously such a Part kept the
  technician permanently "busy delivering" AND never surfaced in Awaiting
  Transfer, so the player couldn't route it by hand either.
- **Deferring local work to deliver cargo only applies if the technician
  actually leaves.** `_travel_if_worthwhile()` returns whether it committed to
  a destination, and `_technician_act()`'s cargo branch only returns early when
  it did. It used to return unconditionally, so a technician holding cargo they
  couldn't deliver right now (destination full, or a station they no longer
  work at) skipped local work forever while shuttling between their other
  stations - reported as being "caught between grinding and the printer but
  carrying something for burnout," with Grinding idle next to a part they
  refused to load.
- **Carrying cargo for a station is only a reason to go there if the station
  has room.** `Technician._priority_tier_for()`'s tier-0 cargo branch checks
  `Station.can_accept_part()`. Without it, a technician holding a part for a
  station whose active slot was busy AND whose queue rack was full would walk
  there, fail to deposit, leave for their other station, and immediately commit
  back - forever (reported as bouncing between Shelling and the printer with
  Tier 1 Shelling mid-run and a full one-slot rack; it self-corrected on
  upgrading to Tier 2, which opens extra parallel slots so the deposit
  succeeds). Tier 0 still bypasses the `active_worker`/`incoming_technician`
  coordination checks below, so another technician never blocks a delivery -
  only a physically impossible trip is declined.
- **Routing predictor and actor must agree - the root of every bounce bug.**
  `pick_next_station()` trusts `Station.has_actionable_work()` to predict what
  `_technician_act()` will actually do on arrival; any disagreement is an
  infinite walk between stations. Entry stations share ONE predicate,
  `GameData.has_print_order()`, between the predictor, `_try_create_part()`
  (which pops the order) and `_auto_queue_if_possible()` - an earlier
  mismatch here had a technician covering 2+ printers ping-ponging ~1150
  trips per 15 sim-minutes. Idle printers with an empty queue read "Idle - no
  print orders".
- **Bounce fail-safe** (`Technician.record_departure()`, called from
  `Station._travel_if_worthwhile()` before committing to a trip). Each technician
  keeps `recent_visits` (last 8, each `{station_id, productive}` - productive =
  `begin_interacting()` fired between arriving and leaving). 4 unproductive
  visits in a row suppresses every station in that streak as a destination for
  20s of simulated time (doubling per repeat trip up to 160s; any real work
  resets both), then re-plans - usually "stay put and do local work". Logs a
  `push_warning` with the visit history, since a trip means a new
  predictor/actor mismatch worth fixing at the source. Transient, not saved.
  `bounce_breaks` counts trips for tests.
- **`Station.incoming_technician` - a route reservation, claimed the
  instant a technician COMMITS to traveling somewhere, not on arrival**
  (player report, this session: "id like there to be no point in time
  where technicians are operating at the same station... they need to be
  calculating ahead of time their route and making that known to other
  technicians so they will not path to the same station"). Set in
  `Station._travel_if_worthwhile()` the moment `pick_next_station()`
  returns a real destination, cleared in `Technician.tick()`'s arrival
  branch (or by `Station.unassign_technician()` if unassigned mid-walk
  toward it). Replaced a first-pass real-time "whoever's physically closer
  right now" distance race
  (`GameData.closest_assigned_technician_distance()`, removed) that had a
  genuine gap: a tie (equally distant - common when two technicians start
  out parked together) resolved in nobody's favor under strict
  less-than, so neither backed off and both could commit to the same open
  station in the same frame - the actual mechanism behind a reported
  "technicians bouncing between stations, not making progress" bug.
  Verified headless: a constructed tie scenario (two technicians, each
  assigned to a different home station plus one shared actionable target)
  confirmed both technicians would independently pick the same target
  before either commits, and that after one commits, the other's next
  `pick_next_station()` call correctly falls back to "stay put" instead of
  also traveling there.
- **"Printing" is one assignable responsibility covering every owned
  printer**, not one checkbox per instance.
  `Technician.assigned_station_ids` can contain the virtual string
  `"printing"`; `real_assigned_station_ids()` expands it into every
  currently-owned printer id at call time (not snapshotted), so a printer
  bought later is automatically covered by anyone already in the group.
  `GameData.assign_technician_to_printer_group()`/
  `unassign_technician_from_printer_group()` fan the real per-Station
  assignment out immediately; `main.gd._on_printer_purchased()` re-fans on
  every new printer purchase. (No UI assigns stations any more - every
  technician covers every station via `GameData.cover_all_stations()`.)
- **Backpressure: staffed entry stations (and manual Queue) don't
  overproduce.** `Station.can_start_new_work()` (used by both auto-queue and
  manual `queue_new_part()`) gates new-Part creation on
  `next_station.can_accept_part()` only. A second gate - 3 flagged parts
  anywhere paused every printer - was removed 2026-10-18: it predated the
  NC shelf, so parts merely waiting on the shelf silently stopped all
  production ("why can i not just continue to queue parts"). When gated,
  the printer reads "Idle - Clean full" and its Start button "Clean full".
  Blocked buttons say why on their face (a phone never shows tooltips) -
  the Contracts Trial/Production buttons too: "need gold", "no revert",
  "60% to unlock", "all queued", "max extra", "done" (production is capped
  at what the order still needs - required minus shipped, in production
  and queued - unless Extra parts is on).
- `Station.get_overview_status()` appends a current-part suffix
  (`" - Part #N (Customer)"`, or a bracketed list for parallel-tier
  Shelling) - used by the Board's status lines and the Station Detail Menu's status
  line; deliberately not added to the floor's own compact status label.
- Technician sprites are free-floating (`main.gd._sync_technician_sprites()`
  owns one `Sprite2D` per hired `Technician`, positioned every frame from
  `current_position`) so they visibly walk between stations.
  **Routing strategy** (Section 7): once idle with 2+ stations,
  `Technician.pick_next_station()` picks by `RoutingStrategy` -
  `PUSH_THROUGH` (chase whichever assigned station is READY) or
  `MAXIMIZE_MACHINES` (chase whichever is IDLE with real loadable work,
  default) - always delivers carried cargo first regardless; ties go to the
  nearest candidate. Switchable per-technician from the Staff roster row.
  A technician already carrying cargo and covering 2+ stations prioritizes
  heading toward its delivery destination over starting new local work at
  their current station (otherwise an entry station with endless queueable
  work could strand them there indefinitely).
- **Parts flow technician-carried, not teleported.** A real `Part` resource
  flows through the shop; Printing is the sole pipeline entry point, and each
  part comes from a player-queued print order (see "Print orders, quality and
  revert" below) carrying its contract, line item and trial flag. Every
  `Part` is tracked in `GameData.active_parts` from creation to shipment.
  Non-entry stations are passive receivers - on timer completion the part
  flips to `ready_to_route`. **Unstaffed** stations offer a manual Collect
  action (Station Detail Menu) that moves the part to `GameData.held_parts`
  (Awaiting Transfer). Ship is always automatic (no technician needed).
  **Staffed** stations don't teleport a ready part to `next_station` - the
  technician present personally carries it (`Technician.carried_parts`,
  `CARRY_CAPACITY = 2`) only if they're also assigned to that next station
  and have room; otherwise it falls back to `held_parts` and whoever ends up
  staffing the next station auto-claims it. `Station.queue_rack` also
  auto-claims any `held_parts` bound for it, both when a station becomes
  staffed and as its slot cycles.
- **Station queue racks are independent of batch size** (design doc Section
  21.1). `Station.queue_rack: Array[Part]` buffers up to
  `Station.rack_capacity` (a real exported stat, starts at 1, no longer
  derived from `batch_cap`). Rack capacity is its own purchase
  (`try_upgrade_rack()`, `GameData.rack_upgrade_cost_for()`, capped at
  `MAX_RACK_CAPACITY = 10`) via an "Upgrade Rack" button in the Station
  Detail Menu. This is buffering slack only - racked Parts still process one
  at a time through the single active slot (not Section 4/17's real
  simultaneous multi-part batching, still not built except for Shelling's
  parallel-tier model below).
- **Every tier runs that station's cycles 15% faster**
  (`GameData.station_tier_speed_multiplier()`, applied in
  `Station.base_cycle_seconds()` with the factory-level speed; design doc
  31.4 #5). `Station.capacity_per_hour(tier, speed)` (parts/h if work never
  ran out) feeds the purchase previews - see the Factory overlay.
- **`batch_cap` has no generic upgrade purchase** - it only changes via
  tier for printer instances, Abrasive Blast, Shelling's parallel-run cap and
  Burnout's load size (`Station._apply_tier_batch_effects()`, also run in
  `_ready()` and on load); every other `BATCHED` station's `batch_cap` stays
  flat at Tier 1. Printer/Abrasive Blast `batch_cap` isn't read by anything
  (they run one part per cycle).
- **Batch stations: Burnout, Clean, UV Cure** (user request 2026-10-03,
  explicitly NOT the Shelling model): `Station.is_batch_station()` (keys of
  `GameData.BATCH_TIER_LOAD_CAP`, load size by tier: Burnout 4-12, Clean
  4-10, UV Cure 4-12). An arriving part is loaded into `Station.batch_load`
  (saved) and **its timer does not start** until the next cycle is started;
  then every loaded part runs on one shared duration. Who starts it: a
  present technician (`_try_start_batch_cycle()`, once the load is full,
  nothing more is upstream - `_parts_still_coming()` - or it's waited
  `BATCH_FILL_WAIT_GAME_MINUTES` = 15 = 30s), or at an unstaffed station only
  the player (Start cycle button in the Station Detail Menu, a "Start" Board
  action, and a "Loaded - start the cycle" Attention item;
  `start_batch_cycle_manually()`). The machine only loads once the previous
  cycle's parts are all unloaded (`_batch_machine_free()`); rack overflow
  is moved into the machine every `simulate_step()` once it's free, so the
  fill-wait clock runs for it. Overflow waits on the queue rack (normal
  `rack_capacity`). Shares only the bookkeeping
  with Tier 2+ Shelling (`uses_parallel_runs()`: ShellingRuns while
  running, `shelling_ready_parts` while unloading). `_has_open_slot_to_fill()`
  means "a cycle is ready to start" for a batch station so the route
  predictor matches the actor, and `_batch_claim_waiting()` (room + a part
  in Awaiting Transfer bound here) is a reason to visit in BOTH
  `has_actionable_work()` and `_technician_act()` - without it a held part
  bound for Clean drew nobody and every batch station downstream waited on
  it forever. Old saves' single-part Clean/UV Cure/Burnout migrate on load.
- **Rack first, everywhere** (user request 2026-10-03): `receive_part()`
  always appends an arriving part (a technician's delivery, a held-part
  claim, a player insert) to the BACK of the queue rack and then pulls from
  the front - so parts already waiting go in before anything newly brought,
  and whatever doesn't fit stays on the rack.
- **A staffed station's racked part doesn't start until the technician is
  physically present** (not just assigned) - `_fill_active_slot_if_possible()`'s
  rack-pull step requires `assigned_technician == null or
  _technician_is_present()`. An unstaffed station still drains its rack
  immediately. Scoped to the rack pull only; held-parts claiming and
  auto-queue still fire regardless of presence.
- **Shelling Tier 2+ runs parallel independent timers** (design doc Section
  21.4). Tier 1 is unchanged (single shared `station_timer`). At
  `current_tier >= 2` (`Station.is_parallel_shelling()`),
  `shelling_active_parts: Array[ShellingRun]` (part/elapsed/duration) ticks
  independently per part up to `batch_cap` (repurposed here as parallel-slot
  count, `GameData.SHELLING_TIER_PARALLEL_CAP`, +1 slot per tier from Tier
  2). Finished runs move to `shelling_ready_parts` (several can be ready at
  once). Every generic Station method that assumed a single `current_part`
  branches on `is_parallel_shelling()` via shared predicates
  `_has_ready_part_to_send()`/`_has_open_slot_to_fill()`. Upgrading Shelling
  from Tier 1 to Tier 2 mid-run wraps the in-progress part into a
  `ShellingRun` rather than losing it. **Every parallel run's countdown is
  visible, not just the soonest**: the single floor timer bar fills against
  whichever finishes first (`_soonest_shelling_run()`) while its label lists
  each remaining time (`_parallel_timer_text()`, up to
  `MAX_TIMERS_ON_FLOOR` = 3 then a `+N` tail, sized to the bar's 150px), and
  `_parallel_shelling_status_text()` adds part-numbered countdowns
  (`3/4 running, (#1 308s, #2 312s, #3 316s)`) for the Board and
  Station Detail Menu, which have the room. `_current_part_suffix()` lists
  only the READY parts in parallel mode, since the running ones are already
  named with their timers. Known rough edge:
  `Technician._priority_tier_for()` only checks `current_state == IDLE` for
  "actionable while idle," so a partially-busy parallel-Shelling station
  (some slots running, one open) isn't prioritized in route planning - once
  a technician arrives for any other reason the open slot still fills
  correctly.

**Station Detail Menu** (`scenes/station_detail_menu.gd` + `.tscn`)
- Opened by tapping a station on the floor (press/release under 8px vs a
  camera drag, hit-testing `Station.get_click_rect()`) or from the Board.
  ONE ~292px panel on the left (station_UI1 mockup) so the floor stays
  visible; `main._reveal_beside_station_menu()` pans the camera so the
  station sits in the floor area right of the panel (from a floor tap only
  if it would be hidden; may overshoot the floor bounds by up to the
  panel's width). `layer = 3`, modal (backdrop closes it); the Hud hides its
  rail meanwhile.
- Sections, all built once in `_ready()` and updated in place: header card
  (station sprite, name + tier, `get_overview_status()` with a 20px floor,
  progress bar + time from `Station.progress_fraction()`/
  `display_time_left()`); red defect strip (Mortar/Redesign/Scrap for
  flagged parts at the station); Queue Rack as a 5x2 grid of 24px part-icon
  slots (red = defective, lock icon past `rack_capacity`) beside an action
  column (Start print / Collect / Start N/M for batch stations / Tier /
  Rack); a pinned selected-part card (tap a slot; tap again to deselect;
  hold 0.45s adds the per-station familiarity breakdown); Push Through and
  batch-size options; Transfer Inventory (held parts bound here, Insert);
  Technicians (portrait, where they are, Here/Coming/Away pill - no
  assignment, everyone covers every station).
- The defect strip, selected card and inventory rebuild only when a
  signature of what they show changes; nothing refreshes mid-click and
  every handler defers its refresh.
- Mortar Patch is offered only at Mold Prep (21.4); expertise Scrap shows
  the weakest-link familiarity % on its face (21.7).
- While any menu or this popup is open `main.gd` freezes camera pan/zoom/
  click; all close on outside-click and Escape; only one is open at once
  (`opened()` signals cross-wired over `main._overlays`).

**Contracts** (`resources/contract.gd`)
- `Contract`: `contract_id`, customer, tier, `line_items` (see multi-line-item
  bullet below), `deadline_seconds` (counts down live off a start timestamp),
  `payout`, `deadline_penalty_applied` (one-shot Reputation-hit guard).
- The six starting contracts (Local Hardware Co., Riverside Jewelers,
  Cascade Fluid Systems, Northline Pumps Inc., Summit Industrial Group,
  Meridian Aerospace) load with placeholder deadline/payout numbers matching
  Section 10's tiers (the doc gives no concrete figures). Meridian Aerospace
  is one-time; recurring-flagship behavior isn't modeled. **A fresh game
  starts with 0 active contracts** - all six load into `contract_offers`
  (see Contract Offers below), not immediately active.
- **Reputation** (`GameData.reputation`, shop-wide 0-100, starts at 0) is
  shown on the HUD and as a header on the Contracts/Offers tab. Moves in
  exactly three places: `credit_contract_shipment()` grants
  `REPUTATION_GAIN_ON_TIME_COMPLETE` on a fully-shipped, never-overdue
  contract; `_process_contracts()` applies
  `REPUTATION_LOSS_MISSED_DEADLINE` the instant a contract first goes
  overdue (guarded by `deadline_penalty_applied`); `Station._ship_part()`'s
  defective-discard branch applies `REPUTATION_LOSS_DEFECTIVE_SHIP`. All
  three also move `GameData.company_relationships`
  (`customer_name -> 0-5 stars`), shown per-contract.
- **Factory Level** is a two-step eligibility-then-purchase flow (design
  request, this session: "change how you get to the next factory level by
  paying a price" - reverses an earlier session's explicit "no currency to
  upgrade factory level" decision), same shape as `contract_offers`/
  `applicant_pool` elsewhere in this file. `GameData.factory_exp` gains
  `FACTORY_EXP_PER_PART_TIER` (4/5/6/8) per good part shipped plus
  `FACTORY_EXP_PER_CONTRACT_TIER` (5/15/40/100) on finishing a contract (on
  time or not); it never resets/spends, and crossing
  `FACTORY_LEVEL_EXP_THRESHOLD` (40/500/2500/8000 for L2-5) only flips
  `can_level_up_factory()` true - it no longer auto-levels.
  `GameData.level_up_factory()` is the deliberate paid action (a "Level Up"
  button on the Factory overlay's Growth tab): spends
  `FACTORY_LEVEL_UP_PRICE` (400/1000/3000/8000 for levels 2-5, gold-first-
  then-gems via `try_spend_with_gems()` - a hard affordability gate, disables
  the button), THEN raises `factory_level`, THEN pays every hired
  Technician/Engineer's current wage as a lump sum ("you have to pay your
  technicians salary when you level up") - gold-only, force-deducted, can
  push `currency` negative (see Wage economy below) rather than blocking the
  level-up itself. `FACTORY_LEVEL_PRINTER_CAP` populated through Level 5
  (`{1:2, 2:3, 3:4, 4:5, 5:6}`) - a placeholder ceiling, not a deliberate
  cap. **Active contracts are capped by level too**:
  `FACTORY_LEVEL_CONTRACT_CAP` 2/3/4/5/6 via `max_active_contracts()` (user
  request 2026-10-18; the planned upgrade tree, design doc 31.7, is meant to
  add slots on top). **Leveling up also speeds up every process shop-wide** -
  `GameData.factory_process_speed_multiplier()` (+8%/level, so 1.32x at
  Level 5) divides every station's effective timer duration
  (`Station._effective_timer_duration()`), staffed or not - the one
  factory-level effect that isn't gated behind having a technician present.
  `factory_progress_changed` signal fires on every EXP award and on every
  successful level-up.
- **Gems** (`GameData.gems`, starts at 0) are a second, harder-to-get
  currency. Sources: `FACTORY_LEVEL_UP_GEM_REWARD` (5) per Factory Level
  gained and `ON_TIME_GEM_REWARD` (1/2/3) for an on-time Tier 2/3/4
  contract - milestone rewards, not routine income. **Every
  real purchase goes through `GameData.try_spend_with_gems()`** (gold first,
  then just enough gems at `GEM_TO_CURRENCY_VALUE` = 50 gold/gem, rounded up
  to cover any shortfall, failing cleanly if gold+gems can't cover it) - all
  7 purchase call sites and all 8 "can afford" UI checks use this. Button
  cost text still shows plain gold price only (no gem-split breakdown shown
  yet). Shown on the HUD (`GemsLabel`), reactive via `gems_changed`.
- **Randomized contract generation** (`GameData.generate_contract()`):
  company and geometry/alloy roll from independent pools
  (`COMPANY_POOL`/`GEOMETRY_POOL`/`ALLOY_POOL`/`FAMILY_MIN_TIER`, keyed by
  tier, transcribed from Section 10). `_roll_contract_tier()` only rolls up
  to the highest Reputation-unlocked tier, weighted toward lower tiers even
  once higher ones unlock. `_maybe_pick_repeat_client()` gives a base 20%
  (up to `REPEAT_CLIENT_MAX_CHANCE` = 55%, scaling with average
  relationship) chance to reuse an existing customer instead of rolling a
  new one; a repeat client can also get a tier bump
  (`REPEAT_CLIENT_TIER_BUMP_CHANCE` = 30%), gated by a relationship-star
  threshold that eases from 5 stars down toward `MIN_REPEAT_CLIENT_TIER_BUMP_STARS`
  (3) as shop-wide Reputation climbs. Quantity/payout/deadline per tier are
  placeholders (±15% jitter; per-unit price `CONTRACT_PAYOUT_PER_UNIT`
  40/55/70/90). Generation triggers from `_process_contracts()` whenever
  the *acceptable* offers (locked ones don't count) drop below
  `MIN_ACTIVE_CONTRACTS` (4), the pool is under `MAX_CONTRACT_OFFERS` (8),
  and a 45s cooldown has elapsed. **Offer gating** (design doc 31.4 #3):
  `Contract.required_reputation` (saved) locks the Tier 2-4 starting offers
  until Reputation reaches their tier; generated offers are 0 (already
  rolled within reach). `offer_blocker()` (locked, or contract slots full)
  gates `accept_contract_offer()`, which now returns bool.
  `REPUTATION_QUALITY_BONUS_MAX` (0.35) scales every generated contract's
  quantity/payout up continuously (not just at tier thresholds) as
  Reputation climbs from 0 to `REPUTATION_MAX`.
- **Offer rows scroll on touch**: `row.box` is `MOUSE_FILTER_PASS` (not STOP)
  so a drag starting on a row reaches `OffersScroll`, and a release only
  expands/collapses if the finger moved < `ROW_TAP_MOVE_THRESHOLD` (24px).
  Any future tap-to-expand row inside a ScrollContainer needs the same pair.
- **Drags starting on a button scroll the list** (`scenes/touch_scroll.gd`,
  `TouchScroll.watch(panel)`, called by `OverlayBase._ready()` and the
  Station Detail Menu): every `BaseButton` inside a `ScrollContainer` - now
  and added later, via `SceneTree.node_added` - gets `MOUSE_FILTER_PASS`, and
  so does every STOP control between it and the ScrollContainer (a row's
  `PanelContainer` box stops the press just as well as the button would).
  A plain tap still presses the button; a drag doesn't. Any new menu built
  on `OverlayBase` gets this automatically.
- **Contracts menu** (`contracts_overlay.gd`, contract_UI mockup).
  `GameData.contract_offers` is the pool of rolled-but-unaccepted contracts;
  an offer's deadline starts on `accept_contract_offer()`. **Offers tab**:
  column header, a card per offer (part-family icon, customer, tier pill
  T1-T4 = `ContractTier`, payout, time, familiarity meter, risk pill from
  the *weakest* line item: >=80% Low, >=40% Med, else High); tapping one
  expands a gold detail card under it (accordion, one open): meta line,
  per-line-item table (icon, qty, familiarity meter, alloy, pay each), the
  payment split (metal advance / per part / on-time bonus), Accept (disabled
  with the blocker in red underneath). Acceptable offers list first, locked
  ones after, dimmed, with "Rep N" in place of the risk pill. Each card's
  second line is "~N trials to production" (`GameData.trials_to_production()`,
  summed over distinct geometries). **Active tab** (title "Active (n/cap)"):
  two fixed toggle rows are pinned in `%ActiveHeader` above
  `ContractsScroll` so they never scroll away (user requests 2026-10-18):
  Queue x1/x5/x10/MAX + Extra parts Off/On, then Trial metal Revert/Virgin
  + the revert in stock (red at 0). Inside the scroll: reputation, then a
  card per contract: tier pill, On track / Behind /
  Overdue pill (`_contract_status()`: shipped + half of in-production vs
  share of deadline used), time, shipped bar, Engineer button (tap cycles),
  and per line item a familiarity meter, one clipped line of where its
  parts are ("On floor 3, queued 2 - trials 1 on floor, 0 queued - 1 in
  NC - 2 extra", from `GameData.line_item_part_counts()`; trials/NC/extra
  only when nonzero), "~N trials to production", and
  Trial / Production buttons (Production shows a lock icon below 60% and
  reads "advanced" while the customer's metal covers it).
- **Sales tab** (third tab of the Contracts menu; user request 2026-10-18,
  "a transaction log for when compliant parts are sold"): `GameData.sales_log`
  (saved, newest `SALES_LOG_MAX` = 200) gets an entry from
  `credit_contract_shipment()` for every good part paid for and every
  on-time bonus (`_record_sale()`, `sale_recorded` signal; `t` is
  `stats_elapsed`), plus lifetime `sales_total_gold`/`sales_total_parts`.
  The tab shows last-hour (`sales_gold_since()`) and all-time totals, then
  one card per entry, newest first: part # and type, customer, quality,
  "3/5 shipped", "+28g", and how long ago. Rebuilt only on open; a sale
  while it's open is inserted at the top and, if the player has scrolled
  down, the scroll is pushed by the row's height so nothing moves under
  their finger.
- **Multi-line-item contracts** - `Contract.line_items: Array[Contract.LineItem]`
  (each own geometry/alloy/quantity_required/quantity_shipped);
  `quantity_required`/`quantity_shipped`/`is_complete` are computed
  aggregates. `Part.line_item_index` records which line item a Part is
  being made for; `Station._try_create_part()` picks whichever line item
  still needs Parts via `Contract.first_open_line_item_index()`/
  `GameData.in_flight_counts_for_contract()` (shipped-or-in-flight, so it
  doesn't overproduce one line item while another needs work).
  `generate_contract()` rolls 1-4 line items depending on tier
  (`LINE_ITEM_COUNT_RANGE`), cross-family variety allowed, one alloy for the
  whole contract. Any code reading geometry/alloy for a Part goes through
  `GameData.geometry_name_for_part()`/`alloy_name_for_part()`.
- **Geometry roster**: Turbine family includes Blisks, Nozzle Guide Vanes,
  Compressor Vanes; a HotSection family covers Combustor Liners,
  Recuperators, Hot Section Casings. Both dropped from Flagship-only to
  Industrial-Accounts-eligible. No real per-geometry art yet, only a small
  tinted bordered-box + abbreviation placeholder icon
  (`GameData.family_for_geometry()`, `ContractsOverlay._make_geometry_icon()`).
- Not built from this same design pass (Section 24): performance-based
  reward bonuses, per-geometry-pair familiarity carryover (still a flat
  ~50% per family), Specialist/Engineer skill tiers, per-geometry (not just
  per-family) difficulty rating, "cored geometry" category, the
  familiarity-based reason a customer might not even offer a large
  unfamiliar contract (every offer still rolls regardless of player
  familiarity), and the "start a conversation" outreach action.

**Quality, Defects, and Geometry Familiarity** (Section 9)
- Defect-rolling stations: Printing, Shelling, Burnout, Pour, Grinding only.
  `GameData.STATION_BASE_DEFECT_RISK`/`STATION_DEFECT_CATEGORIES`, keyed by
  station id. Deshell/Abrasive Blast/Clean/UV Cure/Scan/Patching/Pour Cup
  Attach/Mold Prep/Ship never roll. Burnout rolls Warping/Shell Crack evenly;
  Pour rolls Porosity/Misrun evenly; Grinding rolls Inclusion (the only
  source of that category; no Specialist covers it - a known gap).
- **Familiarity is two systems now.** The original shop-wide system
  (`GameData.geometry_familiarity: geometry_name -> {station_id: stars}`,
  tracked only for `shelling, burnout, mold_prep, pour`) still fully governs
  **Burnout and Mold Prep**. A newer **per-worker** system
  (`Technician.geometry_familiarity`, `department_skill`) governs
  **Printing, Shelling, Pour, Patching, and Post Processing** (Deshell/
  Abrasive Blast/Ship/Grinding all map to `"post_process"` via
  `GameData.department_for_station()`/`STATION_DEPARTMENT`) - see the
  per-worker bullet under Technicians-equivalent below for the mechanics.
  `familiarity_multiplier_for_worker()` is what `Station._roll_defect_outcome()`
  calls for a mapped station (unstaffed: the higher of the shop's
  tracked-station stars and the crew's best, so a solo shop's rates
  improve with trials); non-mapped stations still use the old
  `familiarity_multiplier_for()` unaffected. `familiarity_stars()` (the
  geometry's familiarity % as 0-5 stars) is the quick-glance number in part
  lists and the Station Detail Menu; `weakest_familiarity_stars()` (min
  across hired staff) only gates legacy scrap-for-expertise. A genuine
  press-and-hold on a rack slot shows the full per-station/per-worker
  breakdown.
- **Per-worker roles and skills**: `Technician.StaffRole { TECHNICIAN,
  ENGINEER }` on the same class (Engineers hired/waged/assigned exactly like
  Technicians, `role` only changes which departments they roll skill in) -
  `ENGINEER_DEPARTMENTS = ["printing","shelling","pour"]`,
  `TECHNICIAN_DEPARTMENTS = ["patching","post_process"]`. `SkillTier` and
  its cost/wage/defect-multiplier tables are shared and orthogonal to role.
  `department_skill` (rolled once at hire, one independent tier-scaled roll
  per department) is the baseline; `geometry_familiarity` starts empty and
  is what actually grows with hands-on experience
  (`gain_experience()`/`Station._gain_worker_experience()`, fired once per
  completed run at a mapped station, crediting `active_worker` specifically
  - a no-op if unstaffed or at a non-mapped station).
- **Defect roll**: `Station._roll_defect_outcome()` rolls
  `base_risk × familiarity_multiplier × technician_multiplier ×
  GameData.undiagnosed_risk_multiplier(station_id)` (unstaffed = 1.0
  technician multiplier). Defect tables are keyed by `"printing"`, so every
  lookup goes through `GameData.defect_table_key()` (maps `printing_N` ->
  `printing`) - before that existed printers never rolled a defect at all.
- **Nonconformance (NC) shelf** (design doc Section 28): **every flagged
  part leaves the line immediately** - `Station._on_run_finished()` /
  `_finish_shelling_run()` hand it to `GameData.quarantine_part()` and free
  the slot (`_take_active_part()`). **Two sides:** `GameData.nc_shelf`
  (intake, waiting on a decision) and `GameData.nc_pickup` (Rework/Scan
  chosen, waiting for a technician), both saved as ids. The floor shelf is
  `NcShelf` (`scenes/nc_shelf.gd`, two racks side by side, red sign =
  intake with red/gold markers, green sign = pickup with green markers) at
  `main.NC_SHELF_POSITION` in VIM Bay's free left strip beside Pour; tapping
  it or the Attention item calls `main._focus_nc_shelf()` -> `NcOverlay`
  (`scenes/nc_overlay.gd`, nc_UI mockup: intake cards whose border is
  the state - gold waiting for an Engineer, blue being diagnosed with a
  progress bar, green diagnosed - with a stacked Scrap / "Rework at X" /
  Scan to learn column, then a Pickup Side section with "Send to X" (the
  manual path); cards rebuilt on `nc_shelf_changed`, statuses polled in
  place). **Each disposition button shows its payoff:** "+1 revert" on a
  casting's Scrap, "+N% familiarity" on Rework/Scan from
  `GameData.learning_gain_percent(part, scan)` (shop-wide stars it's sure
  to add, in `geometry_familiarity_percent()` units; staff learning not
  counted), or "nothing new to learn" once the stations it would pass are
  mastered (the tooltip then suggests scrapping). The intake card's source
  line shows the geometry's current %.
- **The pickup side is a routing destination, not a Station.**
  `GameData.NC_PICKUP_ID` ("nc_shelf") is used as a technician's
  `current_station_id`/`travel_target_station_id`; `Technician.tick()`
  walks to `GameData.nc_pickup_position` (set by `main`) and its
  reassignment branch exempts the id. `pick_next_station()` adds it as a
  candidate ranked like a READY station (tier 1 under Push Through, 2
  under Maximize) when `nc_pickup_worth_visiting()` (predictor) - which
  must agree with `pick_up_from_nc_shelf()` (actor, called by
  `GameData._nc_pickup_act()` from `simulate()` for technicians standing
  there). `GameData.nc_pickup_incoming` is its reservation (like
  `Station.incoming_technician`; `reserve_destination()` handles both).
  After pickup, carried cargo (tier 0) takes them to the part's station.
  Engineers never collect. `nc_pickup_stranded()` (nobody hired) drives an
  Attention item and the shelf's "!" badge; otherwise the badge is a green
  check while pickups wait. Pre-pickup saves keep released learning parts
  in Awaiting Transfer, which still works. While a part sits undiagnosed, its flagging station's
  risk for the SAME geometry is ×(1 + 0.5 per such part), capped ×2
  (design doc 31.4 #4; it used to count every geometry, capped ×3, and
  turned early trials into a defect spiral) - this replaced the old
  grace-period escalation/contamination (removed; `Part.defect_elapsed`/
  grace fields remain only for save compatibility).
- **Engineers own contracts, not stations** (design doc 28.2):
  `Technician.assigned_contract_ids` (saved); one Engineer per contract via
  `GameData.assign_engineer_to_contract()`, set from a cycling button on
  each Contracts Active row. `assign_technician()` refuses Engineers, the
  Team roster hides their station checks, the Station Detail Menu's assign
  list skips them, and `load_from_dict()` takes any Engineer in an old save
  off every station (carried parts -> Awaiting Transfer). Technicians now
  roll skill in all five departments (`TECHNICIAN_DEPARTMENTS`;
  `backfill_department_skills()` fills old saves). Diagnosis runs in the
  background: `GameData._process_engineers()` (from `simulate()`) works each
  Engineer's oldest undiagnosed shelf part from their contracts for
  `diagnosis_seconds_for()` (10 game-min / tier speed 1-2x / seniority);
  finishing grants +1 familiarity (shop-wide at the flagging station, and
  the Engineer's own) and lifts that part's risk penalty. An Engineer with
  no diagnosis to do gains +1 familiarity on each of their active
  contracts' geometries per 60 game-min (`gain_general_experience()`).
- **Dispositions** (`GameData.scrap_nc_part()`/`rework_nc_part()`/
  `scan_nc_part()`): Scrap anytime (counted in `scrapped_part_count`; the
  scrap inventory is a later idea). **A poured part that leaves without
  shipping is remelted to 1 revert** (`GameData.recover_metal()`): NC scrap,
  expertise scrap, learning-part retirement, a Push Through lost at Pour.
  `Part.is_poured` is set when the Pour run ends, before the defect roll (a
  part flagged at Pour has no quality roll); old saves infer it. The NC
  Scrap button reads "Scrap +1 revert" for castings. Diagnosed + repairable
  (`rework_station_for()`: printer defects -> Patching, Shell Crack -> Mold
  Prep) -> Rework; diagnosed + not repairable -> Scan to learn (index set so
  the next stop is Scan). Both move the part to the shelf's pickup side as
  **learning-only** (`Part.learning_only`): it never rolls defects again,
  gives +1 familiarity at each tracked station it passes, isn't counted as
  in flight for its contract (so a replacement gets made), and is retired
  without credit at Ship, or at Scan for `scan_to_learn`
  (`retire_learning_part()`). Hiring a Specialist now marks matching shelf
  parts diagnosed instead of clearing them.
- **Legacy fix paths**: Mortar Patch / Redesign / Scrap-for-expertise below
  and the Station Detail Menu's DefectRow still exist but only ever see a
  defect on a part flagged before the NC shelf (old saves); new defects
  never stay at a station. Ship still discards any such legacy flagged part.
- **Fix path 1, Mortar Patch** (`GameData.mortar_patch_defect()`) - Shell
  Crack only, `MORTAR_PATCH_COST` (40g), clears the defect with no
  familiarity gain ("a patch, not a fix"). UI-scoped to only show at Mold
  Prep's Station Detail Menu, per design doc Section 21.4's "happens at this
  station" - a Shell-Crack part shown elsewhere only offers Redesign.
- **Fix path 2, Redesign** (`GameData.redesign_defect()`) - any category,
  `REDESIGN_COST` (150g), clears the defect and raises familiarity by
  `FAMILIARITY_GAIN_REDESIGN` (1 star) - the mechanic's actual familiarity
  source.
- **Fix path 3, Specialists** (`GameData.hire_specialist()`,
  `SpecialistType` SHELL/POUR/PATTERN) - one-time hire (no wage,
  `SPECIALIST_HIRE_COST` 650g), covering Shell Crack / Porosity+Misrun /
  Warping respectively (Inclusion has no specialist). Two effects: future
  rolls in covered categories get a 50% (`SPECIALIST_RISK_MULTIPLIER`)
  post-roll suppression chance (applied after category is chosen, since a
  station can roll between categories covered by different specialists);
  every currently-flagged Part in that specialist's categories is
  auto-resolved immediately at hire (`FAMILIARITY_GAIN_SPECIALIST` = 1
  star). Hired from the Staff overlay's Specialists tab (simple hire-once
  list, no roster/assignment UI).
- **The one scrap-before-shipping exception** (design doc Section 21.6) -
  the only decline option anywhere in the game.
  `GameData.can_scrap_for_expertise()` gates it on
  `weakest_familiarity_stars() >= SCRAP_FAMILIARITY_THRESHOLD_STARS` (4/5
  placeholder - no per-station weakness at all). Shown as a "Scrap" button
  alongside Mortar Patch/Redesign wherever a flagged Part appears.
  `GameData.scrap_part_for_expertise()` unregisters the Part from
  `active_parts`; `Station.remove_part()` removes it from wherever it
  physically sits.
- **Push Through** (`Station._resolve_push_through()`, design doc Section
  21.6) - available at the four `GameData.PUSH_THROUGH_ELIGIBLE_STATIONS`
  (shelling, burnout, mold_prep, pour; Printing excluded, no player decision
  point there). A checkbox in the Station Detail Menu arms the *next* part
  to start running there (`Station.push_through_armed`, one-shot). On
  completion: raises familiarity at that specific station
  (`FAMILIARITY_GAIN_PUSH_THROUGH` = 2 stars, bigger than Redesign's) before
  rolling the normal outcome odds (a no-op roll for Mold Prep, which has no
  risk entry - always succeeds there, just always grants free familiarity).
  A miss destroys the part outright (never flagged, never reaches Ship)
  rather than just flagging it.

**Print orders, quality and revert** (design doc 28.7; all numbers placeholders)
- **Production doesn't start by itself.** The player queues parts per
  contract line item from the Contracts Active tab (a Trial and a Production
  button per line item, disabled with the reason in the tooltip via
  `GameData.print_order_blocker()`), paying per part: a revert trial 14% of
  the tier's unit price (6/8/10/13g), a production part 30% (12/17/21/27g) -
  but production is free while the customer's material advance covers it
  (`advance_left()`, `print_orders_cost()`, `LineItem.advanced_count` up to
  the line item's quantity; replacements beyond that are the shop's cost).
  Orders live in
  `GameData.print_orders` (saved, each with the gold `paid` and `revert`
  it cost); printers - staffed (auto-queue) or not
  (Queue button) - pop them front to back in `Station._try_create_part()`.
  `_drop_stale_print_orders()` drops and refunds (gold and revert) every
  order of a finished contract and production orders for a line item that
  has shipped in full. Attention nags "queue parts to
  make" for an active contract with nothing queued or in the line.
- **Extra parts** (user request 2026-10-18, spares for defects): with the
  Active tab's Extra parts toggle on (`_allow_extra`, not saved),
  production can be queued past what the order needs, up to as many again
  as it still has to ship (`production_queue_room()`,
  `EXTRA_PARTS_MAX_SHARE` 1.0), at the material price once the advance is
  used. A production part reaching Ship after its line item filled is
  surplus (`is_surplus_part()`) and remelted to revert, never credited.
- **Contract income** (design doc 31.4 #3, replacing 28.9's 20% up front):
  accepting pays nothing. The customer advances the metal
  (`Contract.advance_per_part`, set when the offer is made, saved; 0 on a
  pre-rebalance contract, which pays for its own material). Delivery pays
  `contract_cash_total()` (payout minus the advance): `contract_per_part_amount()`
  per good part, the remainder on completion, plus `contract_early_bonus()`
  (15%) if not overdue. `Contract.paid_so_far` (saved) counts delivery
  money. An overdue contract multiplies
  `GameData.company_payout_multiplier[customer]` by 0.85 (floor 0.5,
  saved), applied to that company's future generated offers. Saves from
  before the rebalance get every contract and offer re-priced once on load
  (`ECONOMY_VERSION`, `_migrate_contracts_to_economy_v2()`).
- **Trial metal toggle** at the top of the Active tab (`_trial_in_virgin`,
  not saved): a virgin trial costs the production price
  (`GameData.part_cost_for()`), uses no revert, and still returns 1 revert
  when remelted. `print_order_blocker()`/`queueable_count()`/
  `queue_print_order(s)()` take `virgin` and `extra` flags.
- **Tooltips wrap** (`scenes/ui_text.gd`, `UiText.tip()`, 44 chars/line) -
  Godot's tooltip never wraps, so long ones ran off the screen on desktop.
  Use it for any tooltip longer than a few words.
- **Queue multiplier** (AdVenture Capitalist style): a "Queue amount" toggle
  at the top of the Active tab cycles x1 / x5 / x10 / MAX
  (`ContractsOverlay.QUEUE_AMOUNTS`, not saved); each Trial/Production
  button shows how many one tap will really queue and the total price,
  via `GameData.queueable_count()` (capped by revert for trials, by
  `production_queue_room()` for production, and by gold+gems), and
  `queue_print_orders()` queues them.
- **Trial parts** (`Part.is_trial`) are poured in revert: queueing one uses 1
  `GameData.revert_stock` (starts at 10, saved). They roll defects normally,
  never count toward the contract (`Part.counts_toward_contract`), and at
  Ship are retired via `retire_trial_part()`: +1 revert back, +1 star (+2
  from a Senior/Master Engineer) at every familiarity-tracked station and
  for the contract's Engineer.
- **Production parts** are poured in virgin metal and unlock once
  `geometry_familiarity_percent()` >= 60 (design doc 31.4 #1). **100%
  means mastered** - every tracked station at 5 shop stars: 20% per shop
  star (mean over the tracked stations - trials, learning parts and
  diagnosis raise it) plus up to 20% from `crew_best_familiarity_stars()`
  (the best hired worker per department, averaged over departments - hiring
  never lowers it), but the crew never covers more than half the shop's
  remaining gap, so only the shop's own learning reaches 100%. Three
  retired trials reach the gate solo, two with an experienced crew;
  `trials_to_production()` estimates the rest. (A first pass used 29%/star
  with an 85% gate, which hit 100% at ~3.5 stars, so Rework/Scan on the NC
  shelf read "+0%" while real learning was still left.)
- **Quality %** (`Part.quality`, -1 until poured) is rolled at Pour (also on
  a pushed-through Pour) by `roll_casting_quality()`: 86 + 14 x familiarity
  share, +/-4 - so a part made at the 60% gate is always >= 90.4. At Ship a
  production part under `SHIP_QUALITY_THRESHOLD` (90)
  is remelted to revert (`remelt_to_revert()`), never credited; -1 (poured
  before this existed) ships as before.
- **Engineer trial fixes**: finishing a diagnosis stores
  `pending_trial_fixes[contract_id]` (station, risk mult 0.6/0.5/0.4/0.3 by
  Engineer tier, 3 uses, saved); the next 3 trial orders queued on that
  contract carry it (`Part.fix_station_id`/`fix_risk_mult`), multiplying
  defect risk at the matching station (`defect_table_key()` comparison).

**Rail menus: Contracts / Board / Team / Factory** (Section 6,
consolidated per design doc 27.7)
- `MenuOverlay`, `DashboardOverlay`, `AwaitingTransferOverlay`,
  `OverviewOverlay` and `PrintersOverlay` are all deleted: Dashboard +
  Transfer became the Board, Overview + Printers became Factory (both
  below); Team is `StaffOverlay` under a new rail label.
- **`OverlayBase`** (`scenes/overlay_base.gd`) is the shared open/close/
  backdrop chrome (`opened()` signal, `toggle()`, `close()`, `_set_open()`,
  `set_panel_rect()`, `_click_in_progress()`) used by all 7 rail/gear
  overlays. Overlays have **no toggle button of their own** any more - the
  Hud creates one, assigns `rail_button` (whose pressed state `_set_open()`
  mirrors) and places `%Panel` into the shared slot. `StationDetailMenu`
  keeps its own near-identical copy since it opens via `open_for(station)`
  from a floor tap.
- **HUD** (`scenes/hud.gd`, class `Hud`, the `HUD` CanvasLayer in
  `main.tscn`, layer 2; design doc Section 27.2): a top resource bar
  (Gold/Gems/Reputation/Factory Lv, each with an icon, plus a Settings gear
  at its right end) and a right-edge rail of icon-over-label tiles, top to
  bottom Contracts/Board/Team/Factory (order set in
  `main.gd`'s `hud.bind()` call). Every menu opens into one panel slot left
  of the rail (max `PANEL_MAX_WIDTH` 400px). All positions come from
  `_layout()` (live viewport size + safe-area insets, re-run on
  `size_changed`) - nothing is a fixed offset in a `.tscn`. **Safe area:**
  under Xogot on the user's 16 Pro the OS-reported safe area came back
  empty (HUD edge to edge, Dynamic Island over the rail), so
  `_safe_insets()` treats any phone OS or touchscreen as handheld and, on a
  handheld view 2:1 or wider, floors the sides/bottom at `SIMULATED_INSETS`
  (40/0/40/14) with top 0 (landscape-locked). **Only the camera side is
  inset** (`_camera_side()`): the player's Settings choice
  (`ThemeManager.cutout_side`, Auto/Left/Right/Both, saved in
  `settings.cfg`), or in Auto a gravity-sensor reading
  (`_detect_camera_side()`; sensors enabled in `project.godot`) - Godot
  can't report the current landscape direction and iOS reports symmetric
  insets. Confirmed working on the user's iPhone (2026-10-03); until a
  confident reading arrives Auto insets both sides. The bar's ends keep
  `CORNER_INSET` (22px) from both edges on wide handhelds regardless (rounded
  corners, gear). `[Hud] ...` lines print at startup and on each detected
  side change - read them from a device run before changing this logic
  again. Desktop testing args: `--simulate-iphone-safe-area`,
  `--simulate-camera-left`/`--simulate-camera-right`.
- **Money popups**: every gold gain shows a green "+Ng" under the Gold
  readout that drifts down and fades (`Hud._on_currency_changed()` /
  `_show_money_popup()`, ~1.4s; simultaneous gains stack). Skipped during
  offline catch-up and for the first 2s after start-up, so loading a save
  doesn't flash a huge gain.
- **Attention button** (design doc 27.6/27.7): bottom-left "!" tile in the
  Hud with a count; `Attention.collect()` (`scenes/attention.gd`) builds
  the list from `Station.attention_need()` (defect anywhere > ready to
  collect at an unstaffed station > start a print at an unstaffed printer)
  plus two shop-wide items (stranded Awaiting Transfer parts, no active
  contract). Each tap emits `Hud.attention_requested(item)`; `main.gd`
  pans/zooms to the station and spawns an `AttentionPulse` outline around
  `Station.get_sprite_rect()`, or opens Transfer/Contracts. Hidden while
  any menu is open. Test gotcha: a `--script` test that names `Attention`
  directly compiles it before autoloads exist and breaks it for the run -
  go through `main.hud._refresh_attention()`/`_attention_items` instead. Menu content must fit ~384px inner panel width: the
  Contracts Active rows were rebuilt as stacked lines (customer + time
  left / gold progress bar / shipped count + relationship) after four
  fixed columns (~434px) overflowed the slot. Layer 2 sits above every overlay's Backdrop, so rail taps switch
  menus directly instead of first closing the open one. Bar/rail reuse the
  current Theme's StyleBoxes with thinner borders/margins, overriding
  **every** Button state incl. `hover_pressed` and the `*_mirrored` ones
  (an undefined state falls back to Godot's roomier default and silently
  sets the button's minimum size). Rail tiles are a plain Button with a
  VBox(icon, Label) child, not `Button.icon` with
  `vertical_icon_alignment = TOP` - that mode reserves an extra text line
  (45px tiles, six overflowed a 270px screen). Stats are polled each frame
  (a save load doesn't emit their signals); gold turns red in wage debt.
  Desktop testing: run with `-- --simulate-iphone-safe-area` to fake a 16
  Pro's landscape insets (40/0/40/14 logical px). Icons are placeholders
  from `scenes/ui_icons.gd` (`UiIcons.get_icon(name)`, 16x16 ASCII grids
  drawn at runtime) until real icon art exists. **The six-tile rail is a
  stopgap** - consolidate once menus are redefined (Section 27.5). Rail
  tile icons draw at 2x (32px, nearest).
- **Floor status badges** (design doc 27.7): a 16px icon at each station
  sprite's top-right corner, screen-space on the FloorLabels layer
  (`main._update_floor_badges()`, every frame, shown at every zoom incl.
  zone-only mode). `Station.floor_badge()`: "attention" (red "!", pulsing -
  exactly `attention_need()`, so badge and Attention button always agree),
  "ready" (green check - finished parts a technician will move), "running"
  (gold gear), or nothing. The NC shelf gets "!" when
  `GameData.nc_parts_needing_player()` > 0, else the gear while parts are
  being diagnosed. Icons `attention`/`badge_ready`/`badge_running` in
  `UiIcons`.
- `main.gd` cross-wires
  exclusivity generically over a single `_overlays: Array` (every
  `OverlayBase` subclass + `StationDetailMenu`, duck-typed) rather than
  hand-written pairwise close calls.
- **Board** (`scenes/board_overlay.gd`, board_UI mockup): **Stations** -
  gold room strips, then a card per station: sprite (`UiKit.
  station_texture`), name over `Station.board_status_text()` (~20 chars,
  red on a defect), progress bar, and ONE fixed-width verb button
  (`_primary_action()`: Fix > Collect > Start > Queue > Upgrade-if-
  affordable; an empty slot is invisible but keeps the column aligned).
  Tapping the card (not a drag) emits `station_requested` ->
  `main._focus_station(station, true)`. **Transfer** - contract strips,
  per held part: icon, #, familiarity, red defect pill or "No defects",
  Send to `<next station>`; rebuilt only when its signature changes.
  `open_transfer_tab()` is the Attention button's target.
- "Type of part" isn't its own filter axis yet - contract grouping is the
  closest existing equivalent (no real part-type system beyond a contract's
  flavor-text geometry name).
- Not built: the design doc's alternate "assign from the receiving
  station's own Batch Picker" entry point - only Awaiting Transfer's route
  exists.

**Team** (`scenes/staff_overlay.gd` + `.tscn`, class `StaffOverlay`, rail
tile "Team"; team_UI mockup) - three tabs, all persistent cards:
- **Hire**: the rotating applicant pool (`GameData.applicant_pool`,
  `generate_applicant()`/`hire_applicant()` gold-then-gems; gems-only full
  reroll `refresh_applicant_pool()`; passive `_refill_applicant_pool()`
  on a long cooldown). A new game's pool always has an Apprentice
  Technician (`_guarantee_starter_technician()`), and each refill tick
  swaps an Engineer for a Technician if the pool has none
  (`_ensure_technician_applicant()`). Hire costs 60/180/480/1100g, wages
  25/60/130/260g. Card: portrait, name, role pill, "<tier> Tier" (role
  and skill tier share the word "Technician", so they're never joined),
  a 5-segment skill meter per department, hire cost / wage, the hire's
  preview (a Technician's "+N/h ~Mm"; Engineers read "learning"), orange Hire.
- **Roster**: payroll line (red in wage debt), ONE crew-wide strategy
  dropdown (`GameData.set_crew_routing_strategy()`), and a card per worker:
  portrait, name, role pill, single-line clipped status (walking to /
  at / engineers' contracts + diagnosis) and cargo, wage / tier / tenure.
  No per-station assignment UI exists any more.
- **Specialists**: card per `SpecialistType` (grey portrait, what it
  reduces, cost + Hire, or a green "Hired" badge).
- Refresh discipline: the 0.25s poll touches only the Roster and the
  refill countdown; Hire/Specialists refresh on open and on currency/gems/
  pool signals; nothing refreshes mid-click (`_click_in_progress()`) or
  while the strategy dropdown's popup is open.
- **Wage economy, paid at Factory Level-up, not on a timer** (design request,
  this session: "have wages be an addition to the factory level" - replaces
  a same-session first pass that used a flat 90s real-time payday clock,
  since removed). Every hired technician/engineer draws their `wage`
  **regardless of whether they're currently assigned anywhere** - matching
  the existing comment on Specialist hiring ("no ongoing wage, unlike a
  station Technician") - but the payment moment is now
  `GameData.level_up_factory()` (see Factory Level above), not a standing
  clock. (Wage economy and seniority below are game rules; their UI is the
  Team Roster and the Factory Level Up button.) Payroll is gold-only and force-deducted
  (`currency -= total_wage_payroll()`), deliberately NOT routed through
  `try_spend_with_gems()` - an automatic cost triggered by leveling up
  shouldn't silently drain the harder-earned Gems currency the way the
  level-up's own price (a deliberate, hard-gated purchase) can. If gold
  can't cover it, `currency` goes negative (real debt) rather than blocking
  the level-up or firing anyone - nothing currently un-hires a technician.
  Debt already organically blocks every other purchase for free
  (`can_afford`/`can_afford_with_gems` both compare against `currency`, so a
  bigger shortfall just demands more Gems). `GameData.is_in_wage_debt()`
  (`currency < 0`) turns the Hud's gold label and the Team Roster's
  payroll line red. A `payday(total_wages,
  went_into_debt)` signal fires on every level-up-triggered payment for
  StaffOverlay's live readout, separate from `currency_changed` (which also
  fires for every unrelated purchase/sale).
- **Technician seniority** (`Technician.factory_levels_stuck_with_you`,
  design request, this session: "technician salary also increases the more
  amount of factory levels they have stuck with you and also get skill
  level ups like faster processing time and skill experience for defect
  prevention") - a per-technician counter incremented once per technician on
  every successful `level_up_factory()` call, so someone hired after a
  level-up starts at 0 and only earns tenure from their own next level-up
  onward (never backfilled, never decremented - no fire/layoff mechanic
  exists). Three tenure-scaled effects, all first-pass placeholder curves:
  `wage` grows (+15%/tenure level, compounding is linear not exponential -
  the actual "salary increases" mechanic); `defect_multiplier` shrinks
  further below its skill-tier baseline (×0.95/tenure level, floored at
  0.25) - "skill experience for defect prevention," reusing the exact lever
  `Station._roll_defect_outcome()` already reads rather than a new stat; and
  a new `seniority_speed_multiplier` (+6%/tenure level, capped at 1.6x)
  stacks multiplicatively with the existing `productivity_multiplier`
  walking-penalty in `Station._effective_timer_duration()` - "faster
  processing time."

**Factory overlay** (`scenes/factory_overlay.gd` + `.tscn`, class
`FactoryOverlay`, rail tile "Factory"; design doc 27.3/27.7 - "see the
bottleneck, then buy the fix in the same place")
- **Stations tab** (factory_UI mockup): column header (inset to match the
  cards), room strips with station counts, and a card per station (Ship
  excluded): name + tier, cycle, yield (defect-rolling stations only),
  busy meter + %, parts/hr from `GameData.station_stat_summary()`, then
  Tier / Rack buttons in an `HFlowContainer`, the Tier button led by its
  preview ("+N/h ~Mm" or "no gain yet"). The busiest station (above
  `BOTTLENECK_MIN_UTILIZATION` 25%) gets a red border, a BOTTLENECK pill
  and a gold Tier button; an orange line above the list says when the crew,
  not a machine, sets the pace. **Purchase previews** (design doc 31.4 #5,
  `GameData.purchase_gain(change, price)` / `purchase_gain_text()` /
  `purchase_gain_short()`): `line_parts_per_hour()` = min(slowest station
  with all printers summed, crew) where the crew is n^0.85 Technicians x
  3600 / `CREW_SECONDS_PER_PART` (160s; nobody hired = 0.5), and gold per
  part is `profit_per_part_estimate()`. Also on the Station Detail Menu and
  Board Tier tooltips, Buy Printer, the Level Up tooltip and Team hire
  cards. Demand isn't modelled: it assumes the extra capacity gets used.
- **Growth tab**: three cards. Factory Level - EXP bar, "Reach Level N to
  unlock" listing only real effects (+8% speed, printer cap change, active
  contracts change, +5 gems, crew seniority), and the orange Level Up button (the sole caller of
  `GameData.level_up_factory()`; shows price + payroll; disabled until
  `can_level_up_factory()` and `can_afford_factory_level_up()` - payroll
  never gates it). Process Speed. Printers - owned/cap, printer
  silhouettes (unbought dimmed), Buy Printer.
- **Stats collector** (`GameData.station_stats`/`stats_elapsed`):
  per station `completed`/`flagged`/`cycle_total`/`busy`, cumulative since
  the save began (no rolling window yet). `Station.simulate_step()` adds busy
  time; `Station._maybe_flag_defect(part, cycle_seconds)` - called once per
  completed run - records the run and whether it flagged a new defect.
  Advanced only through `simulate()`, so offline catch-up counts; saved and
  loaded (older saves start from zero). Verified: 10 simulated minutes on a
  real staffed save showed Shelling at 99.7% busy (the bottleneck CLAUDE.md
  already predicted) and Burnout at 57% yield; values round-trip exactly
  through the save JSON.

**Admin overlay** (`scenes/admin_overlay.gd` + `.tscn`, class
`AdminOverlay`) - play-testing controls, opened from a wrench in the Hud's
top bar that only exists when `OS.is_debug_build()`; opens into the shared
panel slot. Game speed slider (Pause/1/2/5/10/25/50x ->
`GameData.debug_sim_speed`, which `GameData._process()` multiplies into the
delta and steps in 0.25s slices like offline catch-up; a gold "10x"/"PAUSED"
badge shows in the top bar while not 1x), skip ahead 1 min/10 min/1 hr
(`debug_skip_ahead()`), Finish runs (`Station.debug_finish_run()`),
+1000 gold / +10 gems / +10 rep / EXP to next level, accept an offer, a
defect mode cycle (`GameData.debug_defect_mode`: normal / force the next
roll / off, read at the top of `Station._roll_defect_outcome()`), Save now,
and a two-tap Delete save (`SaveManager.delete_save_and_quit()` - disables
the on-close autosave first, since GameData is an autoload and a scene
reload would keep the old shop). Everything goes through `GameData.debug_*`
helpers or normal APIs so the HUD's signals still fire. Speed isn't saved.

**Settings overlay** (`scenes/settings_overlay.gd` + `.tscn`, extends
`OverlayBase`; `autoload/theme_manager.gd`, registered as the `ThemeManager`
autoload)
- Options: UI theme (dark / parchment), camera cutout side, station art
  (Pixel HD / 8-bit / Painted, see Stations), and text (HD / Classic).
- First real occupant of design doc Section 19's planned Settings Menu -
  scoped to just one option (switch the UI's visual theme) rather than the
  full audio/text-size/haptics/etc. list Section 19 describes; establishes
  the entry point/pattern later settings would slot into. Opened from the
  gear button at the right end of the Hud's top bar, into the same panel
  slot as every rail menu.
- `ThemeManager` (autoload, not GameData) holds `current_theme: ThemeChoice`
  (`DARK`/`PARCHMENT`), persisted to its own `user://settings.cfg` - still
  deliberately separate from `SaveManager`'s `user://savegame.json` now that a
  real gameplay save exists: a display preference shouldn't be entangled with,
  or lost alongside, a gameplay save (and "reset save" shouldn't reset it).
  `set_theme()` swaps the theme, saves, and emits `theme_changed`.
- `resources/theme/ui_theme_parchment.tres` is the original warm-parchment
  palette from before the dark industrial reskin, recovered from git history
  (it's a pure color diff off `ui_theme.tres` - same StyleBox structure,
  shape language, and `m5x7` font) and kept alive as this second selectable
  Theme resource rather than having been deleted.
- **Applying the theme requires setting `.theme` directly on each overlay's
  own top-level Panel/Button, not just `get_tree().root.theme` - a real bug,
  caught only by a real (non-headless) rendered run, not by headless
  testing.** `project.godot`'s `gui/theme/custom` sets Godot's *project
  default theme* (`ThemeDB.get_project_theme()`) once at boot - a separate
  mechanism from `Window.theme`, with no runtime setter exposed to scripts
  in this Godot build. A Control only falls back to its nearest ancestor
  Window's `.theme` if it can reach that Window by walking actual Control
  ancestors (`get_parent_control()`); every overlay panel/button in this
  project is a direct child of a `CanvasLayer` (not a Control), which breaks
  that chain immediately - so reassigning `get_tree().root.theme` alone
  silently did nothing visually, confirmed by comparing a live Button's
  queried `get_theme_stylebox()` color against `Window.theme`'s own
  `resource_path` across a real switch (they never matched, even 10+ frames
  and a manual `queue_redraw()` later). `ThemeManager.apply_theme_to(control)`
  sets `.theme` directly on one Control, which correctly re-themes its whole
  Control-descendant subtree regardless of the CanvasLayer above it; every
  `OverlayBase` subclass, `StationDetailMenu`'s `panel`,
  and the Hud's bar and rail all call this once at `_ready()` and again
  on every `theme_changed`. `ThemeManager._apply_theme()` still also sets
  `get_tree().root.theme` as a harmless default for any future Control that
  genuinely is a Control-ancestor descendant of the root.
- Deliberately does NOT touch the ~16 hardcoded per-node/per-script gold
  accent colors (header labels, risk badges, etc., see the UI theme section
  above) - those stay gold under both themes. This is an accepted scope trim,
  not an oversight: gold/amber was already the accent color in the original
  parchment palette too (its own button hover/pressed colors), so it reads
  fine unswapped under either theme.
- Verified with a real (non-headless) windowed run, not just headless: a
  live Button's queried StyleBox color, and a saved screenshot of the whole
  running scene, both actually change from dark to parchment (and the HUD
  labels' text color, and the Settings panel's own text) on switch. Also
  verified headless: persistence across a simulated restart, a same-choice
  reselect being a no-op, and the overlay's own label/button text correctly
  reflecting `ThemeManager`.

**Shop floor** (`scenes/main.gd` + `scenes/main.tscn`)
- **Pinwheel room layout**: 5 rooms tiling a 1720x960 floor around a small
  central Pour Room island (280x280, centered at (860,480)) - `PRINT_ROOM`
  (top arm, 960x300), `SHELLING_ROOM` (right arm, 680x580), `FURNACE_ROOM`
  (bottom arm, 960x300), `POST_PROCESSING_ROOM` (left arm, 680x580). Every
  `STATION_POSITIONS` entry (except Pour, re-centered onto the shrunk
  island) is unchanged from an earlier equal-corners layout since every new
  room rect is a strict superset of the old one. Rooms are plain rectangles
  (not L-shapes), share real edge segments with their neighbors (not just
  corner points), and account for the full floor area with the 40px outer
  margin ring, with zero overlap between any two.
- **Not built yet**: corner-room expansion (buying more floor space, tied
  to the future Floor Editor's room-size-as-capacity rule) and a second
  "Air Melter" station in the small Pour Room island (design ideas only).
- **Whole-floor grid system, first step toward design doc Section 5.**
  `GRID_CELL_SIZE = 20.0` - every room/station position is expressed in
  whole grid-cell units (almost nothing needed to move to make this true,
  since prior placements were already round-numbered). Station footprints
  aren't yet an explicit multi-cell concept - that's the natural next step
  once a real Floor Editor is built.
- **The real floor tileset renders as one continuous whole-floor grid**
  (`main.gd._build_full_floor_tiles()`, `assets/sprites/floor_tiles/
  print_room_floor_tileset_packed.png`), not per-room - closes dead-space
  gaps in hallway cells between rooms. Every interior cell (room or
  hallway) uses a single plain tile (`TILE_MAIN` = tile 1); an earlier
  weighted-random variety mix was tried and removed as visually messy.
  **Zone boundaries are real bordered-tile art, not a flat tint or
  `ColorRect` outline** - `_zone_index_for_cell()` + `_edge_tile_for()`
  picks the accent-lined `TILE_EDGE`/`TILE_CORNER` tile (rotated per side/
  corner: BL=0°/TL=90°/TR=180°/BR=270°), tinted to that room's palette, for
  any cell on a room's own perimeter, plus the true outer floor boundary.
  Rendered as plain `Sprite2D` + `AtlasTexture` per cell (4128 cells total,
  not a real Godot `TileMap`/`TileMapLayer` - two earlier `TileMapLayer`
  attempts logically verified fine but never actually rendered on screen;
  the real bug was an unrelated draw-order issue, a full-room `ColorRect`
  "border" painting over the tiles underneath it - see
  `[[headless-gameplay-testing]]` for the general lesson: a cheap, obvious
  visual marker settles "is my code even running" far faster than swapping
  between plausible rewrites). Mipmaps + `NEAREST_WITH_MIPMAPS` filtering
  applied same as every other real sprite.
- Every station spawned from `GameData.stations`, hand-positioned per room
  (printers positioned by formula); `main.gd._wire_next_station_links()`
  links `next_station` per `PIPELINE_ORDER`, re-runnable after a printer
  purchase.
- `Camera2D` is pannable/zoomable (0.25x-2.0x), clamped to floor bounds.
  Higher `zoom` = more magnified/less area visible (`MIN_ZOOM` = zoomed all
  the way out, whole floor visible; `MAX_ZOOM` = zoomed in). Panning doesn't
  scale by zoom (a given drag moves the same world-space distance at any
  zoom - felt better than 1:1 cursor tracking, which made drag speed feel
  zoom-dependent). **Zoom anchors to the cursor/pinch position** (computes
  the world point under that screen position before/after the zoom change
  and shifts camera position to keep it pinned), not the screen center.
- **Real mobile pinch-to-zoom.** `InputEventMagnifyGesture` only fires from
  a desktop trackpad's native gesture recognizer, never a real touchscreen -
  fixed by tracking real per-finger state (`_touch_points: Dictionary` from
  `InputEventScreenTouch`/`InputEventScreenDrag`). One finger pans as
  before; two fingers compute the inter-finger distance ratio and feed it
  into the same `_zoom_camera()` zoom-to-point math, anchored to the
  finger midpoint. A second finger touching down clears any stale
  single-finger `_dragging` state first (Godot's mouse-motion emulation
  otherwise keeps tracking the first finger and fights the pinch).
- `_apply_sprite_zoom_scale()` shrinks station sprites toward
  `MAX_ZOOM_SPRITE_SCALE` (0.75x) approaching `MAX_ZOOM`;
  `get_click_rect()` reads the sprite's live scale so click targets shrink
  in step.
- HUD: see the Hud bullet under the "Rail menus" section below.

- Global class registration note: a new or renamed `class_name` doesn't
  take effect for other scripts' static typing until Godot's
  `global_script_class_cache.cfg` regenerates - a plain `--headless
  --quit-after N` run doesn't trigger that, `--headless --editor --quit`
  does.

**Art assets on disk**
- `print_room_floor_tileset.png` sliced into 25 individual tiles plus a
  packed atlas, now rendered across the entire floor as one continuous grid
  (see Shop floor above) - not split per-room, no dead hallway space.
  `resources/tilesets/print_room_floor_tileset.tres` (a hand-authored
  `TileSet`, never actually saved through Godot's editor) is unused, still
  on disk.

---

## Not built yet

**Pending user verification (ask at the start of a session):**
- On-device look of the 2026-10-17 detail pass (design doc Section 30):
  Pixel HD station art, 32px icons, bevel buttons/hover rim, HD text font.
  Checked in offscreen renders at the 16 Pro's native resolution, never on
  the phone. Settings can switch each back.
- The 2026-10-18 changes: the two-sided NC shelf and the Admin menu gaps,
  and how the rebalanced economy (design doc 31.6) feels in real play.
- The Contracts Active tab on the phone: the two pinned toggle rows
  (Queue + Extra parts, Trial metal + revert), the per-item parts line,
  and whether the Extra parts cap (as many again as still to ship) feels
  right. Checked only in offscreen renders.

**Blocking the MVP** (design doc Section 26.4, in dependency order):
- **UI visual/feel rework** - mostly done, pending the user's on-device
  verdict. Built (design doc Section 27): HUD shell, Attention button,
  four-tile rail, floor status badges, and all six menus redesigned from
  the user's mockups with `UiKit` (Contracts, Board, Factory, Team, NC,
  Station Detail). Not touched: Settings and Admin overlays (no mockups);
  portraits are still procedural 16x16 placeholders.
- **Onboarding / unlock gating / recap / audio / upgrade sinks** - built on
  `staging` (see the Staging section); none of it is on `main`. Needs the
  user's on-device verdict, especially the tutorial pacing and how the
  synthesized sounds feel (never listened to).
- **Balance, after the staging pass** - still open: per-worker familiarity
  pacing (now 0.06/run), Options B (capacity-sized contracts, Rush/Relaxed)
  and C, materials 28.10, purchase previews don't model demand, Factory
  Level sits at 3 after 4h for the grow bot. Needs a real play session.

From the design doc, still pending:

- **Real geometry/alloy system** - flavor strings only, no real complexity
  ratings or mastery/familiarity carryover beyond the flat per-family ~50%
  (Section 10).
- **Materials system** - designed in design doc 28.10 (ordered virgin metal,
  resin, ceramic with delivery times; making them in-house as later
  progression), not built. Covers the old "alloy stock" item (Section 11).
- **Recurring flagship contracts** - on `staging`, loyal customers re-order
  (repeat orders); `main` has none.
- Reputation/relationship UI is limited to the Contracts/Offers tab's
  summary line and per-row column - no deeper browsing UI (Section 23's
  live-events/collectible-album retention layer also not built).
- Contract Offers exists, but the familiarity-based reason a customer might
  not even offer a large unfamiliar contract, and the "start a
  conversation" outreach action to unlock that, are not built (Section
  24.9) - every eligible offer rolls regardless of player familiarity.
- **Design doc Section 24** remaining gaps: performance-based reward
  bonuses (24.2), "cored geometry" category (24.4), per-geometry-pair
  familiarity carryover finer than the flat family-wide ~50% (24.5),
  Specialist/Engineer skill tiers (24.7), per-geometry (not per-family)
  difficulty rating (24.8), real per-geometry art (24.3's other half).
- **Real simultaneous multi-part batching** (Section 4/17) - built for
  Burnout only (furnace loads, above); every other batched station's queue
  rack still buffers Parts that process one at a time through the single
  active slot. Shelling's Tier 2+ parallel independent timers is a
  different, already-built answer to "more than one part progressing at
  once," not the same as a shared-batch-timer running several parts
  together on one clock. The batch size `SpinBox` sets `Station.batch_size`
  but nothing reads it except printer instances/Abrasive Blast/Shelling's
  parallel cap.
- **Station upgrade effects (Tier 2-5)** are a flat 15% speed per tier
  everywhere plus the batch/parallel caps above - no per-station flavor
  yet, and tiers don't change the art. Rack capacity is a separate,
  tier-independent upgrade for every station.
- `FACTORY_LEVEL_PRINTER_CAP`/`FACTORY_LEVEL_EXP_THRESHOLD` only go to
  Level 5 (placeholder ceiling); nothing besides printer cap is gated by
  Factory Level yet (the Air Melter idea from Section 5 is earmarked for it
  but doesn't exist).
- **Patching's "quality scales with technician skill"** (Section 21.4) is
  implemented as the existing generic speed-scaling mechanism only (better
  technician = faster), not a new stochastic quality/failure roll - Patching
  isn't a defect-risk station so `defect_multiplier` has no obvious meaning
  there yet.
- A partially-busy parallel-Shelling station isn't prioritized correctly by
  a technician's route planning (`_priority_tier_for()` only checks
  `current_state == IDLE`) - correctness is fine once they arrive for any
  other reason, this is a route-planning quality gap only.
- **Real sprite art on the visual Queue Rack panel** - generic numbered
  slots for now; per-Part sprites are a planned follow-up once real
  geometry art exists.
- **Distinct technician art per tier** - all four tiers share
  `technician_L1.png`, static sprite, no walk-cycle frames.
- **The Floor Editor** (Section 5) - grid-based custom room/equipment
  placement, room-size-as-capacity, anchored equipment, hallway-distance-
  as-mechanic. The whole-floor grid system (`GRID_CELL_SIZE`, the tile
  grid) is a first step, but there's no player-facing editor, no explicit
  per-station cell footprint, and no room-size-as-capacity mechanic yet.
- **Mini games** as a timer-skip option (Section 2).
- **R&D / self-binding resin system** (Section 12).
- **Vertical stepper UI** showing a part's progress through the five phases
  (Section 15) - currently just per-station status text plus the Overview
  tab.
- **Shelling's real per-coat sub-loop** - one combined 160-minute timer
  rather than 8 individual coat cycles (Section 17).
- **Real room art** - the floor itself is now real tiled art (see Shop
  floor above), tinted per room; walls/props and room-specific (non-floor)
  decoration are still open, and only one tile sheet exists on disk, reused/
  tinted across every room.
- **Per-tier station art** - every station now has a distinct picture in
  both art sets (see Stations), but tiers don't change it.
- **Settings Menu** (Section 19) - a real Settings overlay now exists with
  one option (UI theme, see Settings overlay above). Still not built: audio
  volume, station title visibility, text size, reduce motion, offline
  progress/notification toggles, haptics, reset save - all still design-only.
- **The Staff/Printers overlays' list rows** (Hire/Roster/Specialist/
  Printer) weren't part of the columnar/grouped/filtered redesign that hit
  the Overview/Awaiting Transfer/Contracts overlays and the Station Detail
  Menu's Insert list - each row is already a small number of clearly
  separated fields, so it hasn't been an obvious problem, but it's an
  unstyled gap if it turns out to need the same treatment.
- **"Type of part" as its own filter/category** - no real part-type system
  to filter by yet, only a contract's flavor-text geometry/alloy name;
  Awaiting Transfer's contract-grouping is the closest existing equivalent.
