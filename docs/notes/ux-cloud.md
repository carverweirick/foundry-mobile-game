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
