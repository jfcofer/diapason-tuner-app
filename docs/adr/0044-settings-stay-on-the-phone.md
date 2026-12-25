# 0044 — Settings stay on the phone: stored with shared_preferences, never backed up

**Status:** Accepted · 2026-12-24

## Context

The tuner listens by itself after one consent (`adr/0036`), so the app has a first thing to remember. `ARCHITECTURE.md` §5 had
named the store, `SettingsStore` over `SharedPreferencesAsync`, and nobody had looked at what Android does with stored data.

- **Android backs up an app's data by default:** `allowBackup` is true unless the manifest says otherwise, and copies go to the user's
  Google account. `PRODUCT_SPEC.md` §1 promises that nothing leaves the device.
- **`allowBackup="false"` is not enough.** From Android 12, some manufacturers still move app data between phones. Only data
  extraction rules stop that (Android's documentation on Auto Backup).
- `shared_preferences` brings 17 packages into the lockfile, most of them for platforms we do not build. On Android it ships
  `libdartjni.so` and `libdatastore_shared_counter.so`. `adr/0009` wants the tree small.

## Decision

- **Nothing is backed up or transferred** (owner, 2026-12-24): `allowBackup="false"`, and rules that exclude every domain from the
  cloud and from transfers. `check-android-release` fails a build without either.
- **`SettingsStore` in `core_platform` is the only door to stored settings.** It has a method per setting, not a map of keys. It never
  throws: a store that cannot be read has no consent in it.
- **It is `shared_preferences`, through its async API** (owner, 2026-12-24): the Flutter team's, BSD-3-Clause, and it makes no network
  calls. The settings still to come (`PRODUCT_SPEC.md` §2) are numbers, words and flags, which is what it holds.
- **Consent is stored on the tap that asks,** not when the system grants it. So a later launch can tell a refusal from a
  permission nobody has asked for, which Android cannot.
- **The screen is kept on through our own Pigeon channel** (`adr/0024`), not a plugin: it is one window flag.

## Consequences

- A new phone starts afresh: the tuner explains itself again, and settings are set again. The store listing can say
  "nothing leaves the device" without a footnote.
- The two libraries add about 140 KB per 64-bit ABI. Both are 16 KB-aligned, checked in the bundle.
- iOS needs its own answer when it comes back: preferences there are in the device's backup.

## Options rejected

- **Backing up all but the consent.** Settings would still leave the device, and the promise would need an exception.
- **Our own channel for settings too.** No dependency, but it would be a typed store written twice, in Kotlin and later in Swift.
- **Treating a granted permission as the consent.** Somebody can grant it in Settings without ever having been told why.
- **`wakelock_plus`:** a third-party plugin and its dependencies for one flag.
