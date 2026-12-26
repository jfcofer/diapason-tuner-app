# 0048 — Golden images are the ones CI drew, fetched by a recipe

**Status:** Accepted · 2026-12-25

## Context

`adr/0016` put goldens on the `ubuntu-24.04` runner and left how to regenerate them to the first golden, with two candidates: images that a
CI job uploads, or a container of our own. The first goldens are here (`T-032`). Until now the job passed because there was nothing to
compare, and `just test-dart` would have run any golden on whatever machine it was on.

## Decision

- **A golden test carries the tag `golden`.** `just test-dart` leaves it out, and `just goldens` runs it, in every package that has one. With
  none, `just goldens` fails: a painted UI without goldens has lost its defence.
- **When the `goldens` job fails it draws the images anew and uploads them.** `just goldens-update` fetches the ones of the branch's last
  commit and puts them in the tree, in place of all the old ones. A person or an agent looks at each, and commits.
- **The comparison is exact.** Text is in the bundled faces and the strobe in our shader, so nothing depends on the machine's fonts. Should two
  runners ever differ, a tolerance is a new decision.

## Consequences

- A change to the UI costs one red run and one more commit. That is also the moment its pictures are looked at.
- There is no second environment to keep at the pin, and no image to build.
- It needs `gh` and the network, as opening a PR does. `just verify` does not run goldens, and says so.
- Images drawn locally are useful to look at, and are never committed.

This answers the paragraph of `adr/0016` on regeneration. The rest of it stands.

## Options rejected

- **A container built from a Dockerfile at the pin.** Offline and quick, but a second place that installs Flutter, which must follow every
  bump, for images that would still have to match the runner's.
- **Drawing them on the developer's machine.** `adr/0016` rules it out.
