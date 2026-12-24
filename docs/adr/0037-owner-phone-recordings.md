# 0037 — The owner's phone recordings are fixtures: CC0, their own set, held to the octave

**Status:** Accepted · 2026-12-24 (the owner agreed to publish the cuts, 2026-12-24)

## Context

`adr/0030` chose published libraries over the owner recording instruments, and left phone recordings to a later task.
`T-026` then recorded the owner's guitar through the reference phone, and a real low E read as an E3 with its octave
known on 8–18 % of frames. Every library gate passed. The takes are the only recordings with a phone's microphone, a
room and a player's hand in them, and CI could not see them.

## Decision

- **The owner's own recordings may be checked in,** as short cuts, under CC0-1.0. The statement in
  `fixtures/audio/LICENSES/owner-redmi.txt` is their licence evidence. The owner hears every cut before it is pushed: a
  phone records the room, and a public repository does not forget.
- **They are pinned like a library's.** The takes sit in one archive on the owner's machine. The manifest pins its
  SHA-256 and each member's, and `import` cuts from it. Such a source has **no `url`**, because nobody can download it.
- **They have their own set, `phone`.** `fixtures check` holds the two together: a source without a URL is the owner's,
  and only the owner's recordings are `phone`. A library cannot lose its URL to escape its set.
- **`phone` is gated on the octave, over the whole recording:** no frame shows the note in another octave with that
  octave known, on the estimate or the needle. Cents, and other notes in attacks and tails, are reported until
  `T-003g` sets budgets.

**This supersedes in part `adr/0030`:** its *Licences* and *Evidence* bullets, which assumed a published archive for
every source, its three sets, now four, and its rejection of owner recordings. That rejection was about knowing the
pitch, and these are not there for their pitch. The rest of 0030 stands, its caps and its measured truth included.

## Consequences

- `phone_e2` (5 s of `e2_soft`, seven plucks) showed another octave as known on 195 frames before `adr/0038`, and shows
  none now. `phone_a2` (3.5 s) showed none before or after: it is the control.
- **Only the owner can re-derive a cut from its source.** Anyone can re-derive its reference, which `check` does.
- The takes were not labelled acoustic or electric, so their instrument is `guitar`, which no budget covers.
- The reference of a plucked, decaying string through a phone is loose: ±1.2 ¢ on `phone_e2`, against 0.5 for gold.
- Fixtures now hold 8.7 of their 10 MiB: room for one or two more cuts, not for another set.

## Options rejected

- **Synthetic signals only.** They now cover the mechanism (`synth::WEAK_ODD`), but they were written after the phone
  showed what to synthesise.
- **Keeping the takes private, as a local check:** nothing would run it.
- **Folding them into `ceiling`:** its gate asks for no unvoiced and no gross frame, which a real pluck through a phone
  does not meet, and loosening it would weaken every library fixture.
