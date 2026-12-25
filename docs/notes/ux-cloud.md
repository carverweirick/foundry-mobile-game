# UX notes: cloud branch `cloud/staging-continue` (from 2026-12-25)

The PC (and the UX lead's worktree `~/fs-ux`) is off until about Jan 4, so
this branch carries on the UX list from `review-1.md` in the cloud. Changes
are kept small and file-local so they merge cleanly with the PC work.

## 1. Tutorial hire step: new players hired an Engineer

**Problem.** Ellis says to hire a technician, but the Hire tab lists
applicants in pool order, and the first card is often an Engineer at
Apprentice Tier. A new player reads "Apprentice" and hires it; Engineers
don't count as floor crew, so the step never completes and gold is spent
on someone who can't carry parts.

**Options.**
- A. Outline the right Hire button: move the cheapest affordable floor
  Technician's card to the top of the list, scroll it into view, outline its
  Hire button, and name the role in Ellis's line. Touches tutorial.gd and one
  helper in staff_overlay.gd.
- B. Reorder the pool itself so a starter Technician is always first
  (`GameData._guarantee_starter_technician`). One line, but it lives in
  game_data.gd (the systems lead owns it) and still leaves the player to
  pick out the right card unaided.
- C. Disable every Engineer's Hire button during the step. Removes the
  mistake but hides a real choice without saying why.

**Picked A.** It matches how the tutorial already guides the Trial button
(outline + scroll once, then hands off), it teaches the role difference in
one line, and it doesn't touch game_data.gd. The moved card stays on top
after the step (pool order isn't restored); no row changes height, so
MenuLayout's rules hold.

**Independent review (a reviewer agent that didn't write it) and what changed.**
- Must-fix: with no affordable Technician the first version re-forced the
  Hire tab every frame (player locked out of Roster) and the coach pointed at
  an outline that wasn't there. Now the Hire tab is chosen once per Team
  open, and the coach says why there's no outline (outlines Refresh
  applicants when the player can pay for it).
- Scene changes ran inside the outline's draw callback. Now the reveal runs
  from `_process` on the Team-open edge, deferred until rows exist; the draw
  path is read-only.
- The outline could draw over the tabs or coach bar once the card scrolled
  away. It's now clipped: no outline unless the button is fully in view.
- The pick counted gems; a first hire now has to be payable in gold alone.
- Coach copy split in two: "Tap Team to hire your first Technician." before
  Team is open, then "Hire the outlined Technician. Technicians carry parts
  between stations; Engineers don't." ("Engineers come later" invited "then
  why can I hire one?").
- The bot now goes through the real path: opens Team, switches to Roster
  (checks it stays there), back to Hire, and presses the button whose rect
  matches `_target_rect()`. `tut_broke=1` zeroes gold at the step to check
  the fallback.
- Left for later: the Engineer card below looks just as tempting, and
  "+11.2/h ~11m" is unexplained for a new player (also the broken "~" glyph,
  review-1 #3).

**Checked.** Render: `tools/sim/shots/tutorial_hire.gd` (Technician card on
top, Hire outlined). Bot: `tools/sim/bot.sh "style=tutorial minutes=30"`
seeds 1-6: 6/6 hired a Technician through the outline, 0/6 an Engineer,
6/6 stayed on Roster when switched; tutorial done at a median 8.9 sim-min
(8.7 before; the extra ~0.2 is the bot's slower UI path, a few frames of 2
sim-seconds). `tut_broke=1` seeds 1-2: fallback line shown, tab not pinned.

## 2. Round 2 (2026-12-25): six small fixes, one review pass

| Fix | Options weighed | Picked |
|---|---|---|
| Workers stood in white squares (`technician_L1.png` had no alpha) | redraw the sprite; mask it in a shader; clear the flat background | Clear it: `tools/clear_sprite_background.py` flood-fills near-white from the border (threshold 170; eyes and highlights inside the outline stay). Size and anchor unchanged. The art lead's new set (on the PC) will replace it anyway. |
| "~" drawn like a raised "N" in the HD font (review-1 #3) | patch the font's tilde; swap to "≈" (not in VT323); words | Words: "About 3 trials", "about 25 min", short gain "+11/h, back 11m" (<= 66px at size 12, under the 68px column). |
| Five unlock banners in a row around 46 min (review-1 #6, UX half) | space them out over time; one combined banner; a stacked list | One banner for unlocks within 1s ("A, B and 3 more"), tap opens a sheet with each one, its line and an Open button. Spacing the unlocks themselves stays with Systems. |
| Goals tile showed a bare "2" | "2 ready" (doesn't fit 38px); keep the word plus a badge | Word stays, gold count badge on the corner. |
| Recap: "night shift covers 2h" beside "Night shift - 1h" | drop the line; restate both; one total | One total: "The shop works your first 2h away; the last 1h went unworked." Collect button now says "Collect night shift +Ng" (floor sales are already added). |
| Never-made parts showed red "High" (review-1 #2) | seed familiarity (Systems); a "New part" pill | Grey "New" pill (detail: "New part") computed from current familiarity only, so nothing can flip it back. Offer times from an hour up read "2h 00m" not "120:00". |

**Review fixes applied:** banners now wait while any ModalPanel (recap,
unlock sheet, Ellis) is up instead of timing out behind it; tapping a merged
banner opens the sheet before the next banner starts; merged names capped
at three; per-feature Open buttons in the sheet; "New" only when the
weakest part is never-made and below Med (an experienced crew's Med stays
Med); the short gain picks its format on the rounded rate (no "+10.0/h"
overflow); badge relayout only when the count changes.

**Left for later (noted by the review):** the Attention tile next to Goals
still shows a bare number; "back 11m" has no column header for a new player
(phones have no tooltips); `staff_overlay.gd` keeps its own "120:00"-style
countdown; live contract countdowns over an hour now tick per minute.

**Bot:** tutorial seeds 1-6: 6/6 hire a Technician via the outline, median
8.9 sim-min. grow 120 min, 12 seeds: median gold 1614 vs 1534 on staging,
contracts 7 vs 8 - inside noise. Note: the bot isn't deterministic per seed
(the same seed gave 630-2304 gold on staging across runs), so compare
medians of 12+ seeds, not single seeds.

## 3. Round 3 (2026-12-25): the review's follow-ups

- **Attention tile** said a bare "0"/"1" beside Goals. Options: hide it at 0;
  "1 to do" (too wide for 38px past 9); word plus badge. Picked the word "To do"
  (29px at 16) with the same gold count badge as Goals (shared helper, "9+"
  past nine, raised clear of the icon). Ellis's closing line now names it.
- **"back 11m"** meant nothing without a tooltip. Team > Hire's right column
  now reads "+11 parts/h" over "pays back 11m" (Engineers: "faster learning"
  over "moves no parts"); widest is 61.6px of 68. Always two lines (the no-gain
  case pads its second line) so rows never change height. Factory > Stations
  keeps the one-line "+11/h, back 11m" beside its tier button.
- **Applicant timer** uses Contracts' "2h 00m" from an hour up.

Review (separate agent): fits measured in both fonts, no wrap risk; applied
its copy fix for Ellis's line, the badge position/cap, the padded no-gain
line, and removed the dead count label. Bot: tutorial seeds 1-6 median 8.9
sim-min, 6/6 hire via the outline; grow 60 min seeds 1-4 clean (the usual
bounce warnings only).

## Before merging with the PC's work (~Jan 4)

The PC's unmerged leads (`~/fs-ux`, `~/fs-systems`, `~/fs-art`) overlap this
branch in: `scenes/tutorial.gd` (hire step), `scenes/contracts_overlay.gd`
(risk pill - the UX lead had its own "New part" pill), `scenes/hud.gd`
(banners), `assets/sprites/technician_L1.png` (the art lead's new set
replaces it). Merge the PC branches into staging first, then rebase or merge
this branch and keep whichever version of each overlap reviews better.
