# Diapasón

An **instrument tuner and metronome** for Android phones and tablets. iOS comes after 1.0
([why](docs/adr/0035-android-only-for-1-0.md)).

Flutter for the interface, Rust for every sample of audio. Offline, no accounts, no telemetry,
no network calls.

> **Diapasón**: in Spanish, both *tuning fork* and *fretboard*. The name is a placeholder you can
> change — see "Renaming" below — but it earns its keep.

---

## Status

In development, with nothing released. What works today, what is next and what is missing are in one
place, rewritten every session: **[`docs/agents/STATE.md`](docs/agents/STATE.md)**. The way to 1.0 is
[`docs/ROADMAP.md`](docs/ROADMAP.md).

## What it is for

**Tuner**: chromatic and per instrument (guitar, bass, ukulele, violin family, mandolin, banjo), with
a strobe display that stands still at pitch, a configurable A4, historical and sweetened
temperaments, and note names in letters, fixed-do solfège or German.

**Metronome**: sample-accurate and drift-free, with any time signature, subdivisions, accents, tap
tempo, a tempo trainer, a gap trainer, background playback, and haptics on the audio clock.

Requirements: [`docs/PRODUCT_SPEC.md`](docs/PRODUCT_SPEC.md). The accuracy and latency it has to meet,
with what has been measured: [`docs/AUDIO_ENGINE.md`](docs/AUDIO_ENGINE.md) §1.

## Architecture in one paragraph

A pure-Rust DSP core (`rust/crates/dsp`) with no I/O and no allocation in its hot path, driven by a
real-time engine (`rust/crates/engine`) that owns the audio callback, fed by swappable platform
backends (`rust/crates/audio_io`: AAudio on Android, and an offline one for deterministic tests) and
kept alive by a supervisor (`rust/crates/session`). A thin flutter_rust_bridge layer (`diapason_ffi`,
in `packages/audio_engine/rust`) takes commands in and gives state snapshots and tuner readings out:
audio buffers never cross into Dart. Flutter consumes that stream through a feature-first package graph with a
one-way dependency rule. Full reasoning and diagrams: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

## Quick start

```bash
just setup     # toolchains, dependencies, codegen
just verify    # the gate: format, lint, test, drift check — Dart and Rust
just run       # the dev flavour, on the attached Android device
```

Prerequisites and versions: [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md).

## Working with AI agents

This repo is designed to be built primarily by AI coding agents, and to survive switching between
them mid-project. [`AGENTS.md`](AGENTS.md) is the canonical contract for every agent;
[`CLAUDE.md`](CLAUDE.md) imports it and adds Claude Code mechanics. The durable-memory model —
what gets written where, so context survives a session ending — is
[`docs/agents/CONTEXT_SYSTEM.md`](docs/agents/CONTEXT_SYSTEM.md).

## Renaming

The codename appears in: package names (`diapason_*`), the Rust crate prefix, the bundle ID
(`dev.jfcofer.diapason`, `adr/0013`), and the app display name. `just rename <new_name>
<com.your.bundle>` handles all of them, including the generated iOS project.

## License

[Functional Source License 1.1, Apache-2.0 future licence](LICENSE.md) (`FSL-1.1-ALv2`).

- **Allowed:** read, audit, build, modify and share it for any purpose except offering a competing
  commercial product.
- **Becomes Apache-2.0:** each version converts automatically two years after its release.
- **Why:** [`docs/adr/0017-project-licence.md`](docs/adr/0017-project-licence.md).

**Contributions:** by submitting a contribution you license it to the project's licensor under the
[Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0), and agree that it is
distributed as part of this project under the licence above.
