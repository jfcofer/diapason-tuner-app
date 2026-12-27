# Design system

This document owns the **visual and motion language**: direction, tokens, components, layout and accessibility. It describes what
`packages/core_ui` holds. What is planned and not built names its task or milestone.

## 1. Direction

"Clean, minimal, modern" is where most tuner apps arrive at the same dark screen with a green needle. The way out is to take the
direction from the subject: **the instrument itself.** A string, brass, the felt of an open case, and the strobe disc that studio tuners
have used since the 1930s.

**The signature is one string.** At rest it stands upright, a third of the way into the screen, and trembles with the sound of the room. A note
pulls it to the left and into a strobe: a two-band sweep that comes in from the upper right, goes over the top and around the left, and ends
before the lower right, which stays open for the note. Its segments drift up when the note is sharp, down when it is flat, and **stop** when it is
in tune. It is upright because only an upright string can become that sweep by bending alone, and because sharp and flat are up and down. It is one object from launch to lock (`adr/0047`). Everything else is quiet so that it
can carry the app: generous space, one accent, no gradients for decoration, no cards, no title bar.

**Trade dress.** Peterson's hardware set the direction, and this is a paid app. The segments' counts, proportions and rounding, the palette
and the string are our own. `T-033` has the limits, and M7 a legal review.

### Colours

A test reads this table and the one in §3, and fails if the code says otherwise (`tokens_test.dart`). `check-deps` rejects a colour or a
typeface named outside `core_ui`.

| Token | Dark | Light | Use |
|---|---|---|---|
| `surface` | `#14100D` | `#F6F1E9` | Ground: the inside of a case; paper |
| `surfaceRaised` | `#1E1915` | `#FFFBF4` | Sheets |
| `ink` | `#F2EDE6` | `#1E1813` | The note, and primary text |
| `inkMuted` | `#9A9086` | `#6A5F55` | Secondary text |
| `brass` | `#C9A227` | `#7D6000` | The string, lit segments, the main button |
| `resolved` | `#5FB49C` | `#1C6B56` | In tune. A jade, never a signal green |
| `drift` | `#D0806B` | `#A0432C` | Flat or sharp, in words. A clay, never a warning red |
| `track` | `#2B231C` | `#E2D8C9` | Unlit bands, a string nobody listens to, quiet buttons, hairlines |

Light is a theme of its own, for tuning outdoors: the same hues, dark enough to read. Every colour that carries text has 4.5:1 on both grounds.

### Type

One bundled face, **`Instrument Sans`**, OFL, its licence in the app's licence page. The note is cut a little heavier and narrower from it, to be read from
afar beside the strobe. Figures are tabular wherever a number changes, so a readout does not shiver. The face has no sharp sign, so `NoteGlyph` draws
one. The note does not grow with the system's text size, as it is already as large as its space; all other text does.

The note was first in a serif, for character. The owner did not like it (2026-12-26): the string and the strobe have enough of their own.

## 2. Scale and spacing

A 4 dp grid: 4/8/12/16/24/32/48/64. Text sizes are Material 3's. Buttons are pills. One elevation step (`surfaceRaised`), never a shadow stack.

## 3. Motion

Motion has to be earned in an app where one animation is a measuring instrument. Two rules hold for all of it:

- **What is measured never waits for what moves.** The note, its cents and its state show in the first frame that has them.
- **What does not move draws nothing.** Paused, resting, or waiting for the next note, the app asks for no frame.

| Moment | The string |
|---|---|
| Paused, or no microphone | Dark, still, and aside, at the left |
| Listening starts | It slides to its place, light runs down it, and it is struck once |
| Listening | Lit. It trembles with the microphone's level, quick to answer and slow to die away. It is drawn as a long exposure: a veil as wide as the swing, brightest at its edges. A glint runs along it now and then. In a quiet room it sways, by less than 2 dp and far too slowly to be taken for sound, so that a tuner that hears nothing still looks awake |
| Struck, the note not known yet | It swings at once |
| A note | Its middle is pulled to the left, it coils, opens into two bands, and its loops become segments that already turn at the true rate |
| Locked (`adr/0049`) | The bands close up and turn to `resolved`, and one wave of light runs the whole sweep, once for each lock. The segments go on showing the true drift. Lost, all of it is gone at once: losing it must not feel gentle |
| The note ends | Note and cents fade. The strobe stays, unlit, for 3 s, so that tuning one string does not coil it with every pluck. Then it uncoils and rings out |
| A minute without a note | Lit and still, until something is played |

**A stroke is a real one.** The string is the sum of its first four modes, each as many times faster than the first as its number, and dying away as many
times sooner. A stroke near the lower end sends a bend up the string, which comes back turned over and settles into the slow first mode. It gives the
string speed and not place, so that it goes on from wherever it is.

| Name | Time | What |
|---|---|---|
| `coil` | 280 ms | String to strobe: a critically damped spring, which can turn back at any moment |
| `uncoil` | 700 ms | And back |
| `arrive` | 600 ms | The string to its place, or out of it, on the same spring |
| `swing` | 320 ms | There and back once, in the string's first mode. A bend takes as long to run up and back |
| `sway` | 5600 ms | There and back once, in a quiet room |
| `fade` | 150 ms | A note that is over |
| `lock` | 220 ms | The bands close, ease-out cubic |
| `wave` | 900 ms | The light a lock sends along the sweep |
| `glint` | 2400 ms | One glint's way along the string |
| `glintEvery` | 7000 ms | From one to the next |

The strobe's rate and its clock are `adr/0047`'s. Its painter allocates nothing in a frame and repaints one `RepaintBoundary`
(`ARCHITECTURE.md` §5). The budget is the display's own rate, and at least 60 fps on the Redmi.

**Reduced motion** (the platform's animations off, or motion reduced): nothing coils, slides, trembles or turns. One still picture gives way to another
behind a fade, and the lit part of the arc grows with the error, up or down from the middle.

**The metronome** (M5) takes the same string and sweep: one arc at one radius, so that changing tabs turns the same object around. Its pulse
arrives *on* the beat's timestamp.

## 4. Components in `core_ui`

| Built | What it is |
|---|---|
| `StrobeArc` | The string and the strobe, with room inside for the note. It takes a `StrobeLook` and a `StrobeFeed` |
| `NoteGlyph` | The letter, its accidental and its octave |
| `CentsReadout` | The cents, whole: a string's pitch wanders by more than a tenth. It changes only once the value is clearly nearer to the next |
| `Lingering` | Shows what is new at once, lets what is over fade, and then brings back what stands there otherwise |

To come: `StringSelector` (presets), `TempoDial`, `TapTempoTarget`, `AccentPatternEditor` (M5), `SettingRow`, `SegmentedControl` (M6).

They take values and callbacks: no Riverpod, no `dart:io`, no plugin (`check-deps`). Each has goldens at three widths in both themes (`TESTING.md` §3).

## 5. Icons

No icon font for a dozen icons: a small set of our own, drawn or bundled as SVG at 24 dp. The app icon, with a monochrome layer for themed
icons, comes with M6.

## 6. Layout

By the shape of the *window*, never the device:

| Window | The tuner |
|---|---|
| Taller than wide | The sweep leaves the right edge at the top. The note stands right of the middle, its cents and what to do under it |
| Wider than tall | The same sweep at the left, leaving the bottom edge. The cents and what to do stand beside it |

- **While there is no note, what the tuner is doing takes its place,** in the middle of the height: "Listening. Play a string."
- **The microphone's button is at the bottom, in the middle,** where a thumb finds it. Start and pause are one place. What the microphone needs is explained over it.
- **The string comes from the top edge.** In a tall window it fades out above the button, as it would run through it; in a wide one it goes on to the bottom.
- **The letter is about half as high as the sweep's radius:** the strobe is what is read from afar.

Text that outgrows its space scrolls. Usable from 320 dp, at 200 % text, in both shapes.

To come: tabs at the bottom, and a rail from 600 dp, once a second screen exists (M5). Two panes from 840 dp, and hinges (M6).

## 7. Accessibility

`PRODUCT_SPEC.md` §4 is the requirement. How the tuner meets it:

- **Four channels say "in tune":** the slowing strobe, the closed bands, the colour, and the words. Never colour alone.
- **A live region says the note once it has settled,** "F sharp 2, 4 cents flat", at most every 2 s, and the state while there is no note. The
  picture and the running numbers are out of the semantics tree.
- **Words say what to do:** "Flat: tune up".
- Widget tests hold contrast, tap targets of 48 dp and labels at every size in §6.
