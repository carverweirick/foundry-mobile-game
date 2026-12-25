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
one line, and it doesn't touch game_data.gd. The card moves only while the
step runs; the list keeps pool order otherwise.

**Checked.** Render: `tools/sim/shots/tutorial_hire.gd` (Technician card on
top, Hire outlined). Bot: `tools/sim/bot.sh "style=tutorial minutes=30"`
seeds 1-6 now hire through the outlined button: 6/6 hired a Technician,
0/6 an Engineer, tutorial done at a median 8.7 sim-min (8.7 before).
