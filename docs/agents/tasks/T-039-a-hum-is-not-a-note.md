---
id: T-039
title: A room that hums is not a note
status: blocked
milestone: M3
owner: claude
created: 2026-12-24
---

**Blocked on a recording of a real hum** (since 2026-12-25), under `adr/0037`. What is left is a *pitched* hum that starts while the gate is
open, or one over −50 dBFS as the app starts. It needs that recording, and a rule that tells it from a bowed note, whose plan the owner approves.

## Goal

`PRODUCT_SPEC.md` §2 says that ambient noise raises the gate rather than producing wrong readings. A hum breaks that: it has a pitch,
so the tuner shows it as a note, for as long as it lasts, with nobody playing.

## Context

Read: `docs/AUDIO_ENGINE.md` §2 (the gate), `rust/crates/dsp/src/gate.rs`, `chain::Analysis::unpitched`, `docs/adr/0036`. It is `dsp` work,
so its plan needs the owner's approval first.

- **Seen on the Redmi, 2026-12-24** (`T-031`): about 64 Hz at −55 dBFS, shown as C2 at −29 to −46 cents and at times as B1. Something
  opened the gate at −50 dBFS, and its close threshold of −56 dBFS sits under the hum, so it never closed again.
- **Why:** the floor learns while the gate is closed, or open and *unpitched*. A pitched sound is never learned, or a held note would close
  the gate on the player.
- **It is not only the hum** (2026-12-25, a model of the gate over the owner's `silence` take, scaled). 10 ms blocks of a real room spread
  over 11 dB. The floor is the quietest of them, so the close threshold lands inside the room's own level, and any loud block restarts
  the hold. At −55 dBFS and above the gate never closes again, told it is unpitched or not. White noise, which the tests use, barely
  spreads. With the floor and the closing test on the mean power of 50 ms, it closes in 0.26 s.
- **The plan the owner approved on 2026-12-25:** that change, opening still on one 10 ms block. Single notes then leave the screen up to
  0.9 s sooner at the end of their decay, which the owner accepts. A *pitched* hum that starts under a note stays open.
- **What it costs since the tuner listens by itself:** the screen never sleeps, as a hum counts as a note (`PLATFORM_AUDIO.md` §6).
- **Seen again on the Redmi, 2026-12-25 at 23:00** (`T-033a`): 289.5 Hz, shown as D4 at −24.9 cents, on and off for 20 s and never a tenth of a cent
  away. A string wanders by whole cents: how still a pitch is may be what tells the two apart.
- **Leads, not decisions:** a string decays and a hum does not; a hum sits a few dB over the floor learned just before; a hum keeps its
  level over seconds. A bowed string and a held wind note do not decay either.

## Acceptance criteria

The tails' criterion was reworded on 2026-12-25 to the owner's decision. It asked for no change at all.

- [x] `just verify` passes; all six CI jobs green.
- [x] A room that spreads as a real one, from −62 to −40 dBFS, and hums at 50, 60 and 64 Hz with harmonics in one at −55 dBFS: the gate
      closes after each note, does not open by itself, and nothing is shown while nobody plays.
- [ ] A recording of a real hum under `adr/0037`, and a hum that starts under a note: no note after a few seconds.
- [x] A string plucked over the hum reads within the latency rows of §1. No tail of the owner's takes ends more than 0.9 s sooner.
- [x] A steady note of 30 s stays shown.
- [x] Every figure of the recorded fixtures is unchanged, or the change is recorded.

## Out of scope

Removing the hum from the signal (a notch or a comb): it would eat the strings that share its partials.

## Implementation notes

Decision: `adr/0046`.

- **100 ms, not the 50 ms of the plan.** The first model forced the gate open at one moment only. Over 18 of them, 50 ms took up to 1 s to
  close, and 100 ms never more than the hold.
- **The mean level was not enough, and the phone showed it:** in the owner's room at −53 dBFS the first version sat on "Finding the note…"
  with nothing playing. The gate's own tests *told* it the room was unpitched. The chain never did, because a pick it withheld restarted
  the timer. That is `chain.rs`, one file more than the plan named.
- **The tests were blind because of their noise.** `synth::room_noise` replaces it where a room is meant.

## Verification performed

2026-12-25, Fedora 45, and the owner's takes of 2026-11-02 through `examples/replay`, old gate against new.

- **On the old code** the five new tests fail: a room, a hum, a loud room told it is unpitched, and the whole chain in a humming room and
  under a note as it starts.
- **The takes,** all fourteen: the same first needle. Of the last ones on the right note, D3 and the fifth lose 0.7 s and E4 0.3 s. The slow
  strum's last needle comes 1.8 s sooner, at −58 dBFS. In the repeated E2, 47 frames fewer show another octave.
- **On the Redmi,** over Wi-Fi: `just test-android-device --release` passes, with 0 blocks dropped. The phone's own A4, six runs of 10 s each,
  alternating: locked in 80 to 100 % of readings with the new gate (100 % in five), and 96 to 100 % with the old (100 % in three).
- **`just bench-android --runs 1`:** `chain/front`, the gate's place in the callback, 0.11 % of a block (0.13 % before). Not saved.
- **The app on the Redmi, in the owner's room at −52 to −55 dBFS:** it listens at launch with the gate closed, goes back to listening within
  1.5 s of an A4, and lets the screen sleep a minute later. The first needle came 15 ms after the gate opened; with the first version,
  whose gate was already open, 700 ms.
