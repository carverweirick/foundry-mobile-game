# Staging roadmap (branch `staging`)

User brief (2026-12-18): build out the rest of the game on `staging`, leave
`main` alone. Idle layer (plan below) + every remaining design doc feature +
onboarding, gating, recap, balance, audio, engagement mechanics that are fair
(no manipulative monetization). Commit as I go, check each step with the
playthrough bot (`tools/sim/bot.sh`), post short progress notes.

Working copy: `~/foundry-staging` (Linux disk; the OneDrive repo's `.git`
has cloud-only placeholder files and can't be written from WSL while
OneDrive isn't running). Headless Godot: `~/tools/godot/`.

## Open calls - my picks
1. Deadlines pause during the estimated (night shift) part of time away: **yes**.
2. Automation unlocks free at milestones; upgrade levels are bought with gold.
3. Night shift starts at 50% of the live rate; window 2h, upgradable to 12h.
4. NC parts get a default disposition (rework if it teaches, else scrap) -
   on by default, switchable to manual.

## Engagement mechanics chosen (research summary)
Kept: reduced-rate offline earnings with an upgradable cap (Egg, Inc.-style),
career goals that unlock things and pay out (Two Point-style), a daily
objective set that never punishes a missed day (Duolingo-style lesson: a
small daily goal, no streak loss), visible milestones, short early timers so
no wall. Rejected: random daily reward boxes (slot-machine schedule), streaks
that reset, paid timers, ads, FOMO limited-time offers, energy systems.
Prestige is deferred to the full incremental rework.

## Milestones
- [x] M0 Bot in repo; fixes it found (Engineers auto-assign; NC parts don't block replacements)
- [x] M1 Familiarity grows per part, mastery defined
- [x] M2 Automation: Keep running, Sales Rep, NC default disposition
- [x] M3 Night shift + offline window + recap screen
- [x] M4 Goals + unlock gating + daily orders
- [x] M5 Onboarding: founder, zero-risk first part, Traveler Card (tutorial bot: done in ~9 sim-min, 3/3 seeds)
- [x] M6 Audio: 8 synthesized effects + shop-floor ambience loop (tools/gen_sfx.py), volume in Settings
- [x] M7 Shop Upgrades card (5 perks) + Reputation pace (grow bot 4h: rep 63-67 was 96, idle gold 3-5k was 9-10k)
- [ ] M8 Remaining design doc features (recurring flagships, performance bonuses, tier flavor, settings, ...)
  - [x] Repeat orders from loyal customers (3+ stars, 1.1x payout); Settings reset save

## Studio structure (from 2026-12-19)

The owner asked for the staging work to run like a studio: a director who
owns the plan and merges, leads for separate areas working in parallel, and
a reviewer who didn't build a piece critiquing it before it lands.

- **Director** (main session): plan, file ownership, review, merge into
  `staging` only after review and bot checks pass.
- **Leads**, each in its own git worktree branched from `staging`
  (`~/fs-<area>`, branch `staging-<area>`), owning a disjoint set of files so
  shared files (e.g. `game_data.gd`) have one owner at a time:
  - Art (`staging-art`): one consistent style across stations, workers,
    floor/props, icons, portraits, UI chrome. `docs/art_direction.md`,
    `assets/CREDITS.md` (outside assets only if licensed for commercial
    mobile release).
  - Systems (`staging-systems`): M8 - performance bonuses, per-station tier
    flavor, specialist/engineer tiers, materials design. `docs/notes/systems.md`.
  - UX/onboarding (`staging-ux`): first hour, tutorial, menus' clarity -
    starts from the reviewer's findings.
  - Balance: playthrough-bot tuning after systems lands.
- **Reviewer**: an agent that didn't build the work critiques it (new-player
  comprehension, depth vs. clutter, "one-take" design) before merge.

**Quality process for every system, art direction and flow:** sketch 2-3
options, pick one with reasons, build, independent review, revise, then
merge. The alternatives and reasons are written down (docs/notes/*.md,
docs/art_direction.md) so the iteration is visible. Target: depth
underneath, but anyone gets the core idea in the first few minutes.
