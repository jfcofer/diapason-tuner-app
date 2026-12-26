# 2026-12-25 — t-039-the-gate-closes

**Agent:** Claude Code (Opus 5.6)  **Task:** T-039  **Milestone:** M3

## Done
- The gate closes when nobody plays, in a room as loud and as uneven as the owner's (`adr/0046`).

## Tried and abandoned
- **A mean over 50 ms:** good in a model that opened the gate once, up to 1 s late in one that opened it 18 times.
- **The gate fixed by itself.** Its PR was green, and the phone still hung on "Finding the note…" in a louder room. A unit test that hands
  the gate its `unpitched` flag proves nothing about who sets it.
- **One stretch of a recording as evidence.** Scaling it to other levels repeats the same accident at each of them.

## Surprises
- **The hum was half the story.** Any real room at −55 dBFS held the gate open. White noise in the tests hid it: its 10 ms blocks hardly
  differ, and a room's spread over 11 dB.
- **A test of mine asserted the old fault:** that a −49 dBFS room still holds the gate open after 2 s. The new gate had learned it.

## Left for next session
- `T-031` with the owner, then `T-032`. `T-039`'s next part: a pitched hum that starts under a note.
