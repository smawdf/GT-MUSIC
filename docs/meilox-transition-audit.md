# MeiloX transition audit

Reference: NEORUAA/MeiloX commit a160ef7e54965b86c80946f229bfbd53abb74039.

## Scope

Preserve AppMode.music/book, shared PlayerService, source routing, history,
downloads and the existing audiobook controls. Review player presentation only.

## Findings and applied changes

- Queue selection previously returned early when already selected. The button
  now toggles back to the song page; the More menu uses the same state machine.
- The queue viewport previously extended behind the transport/action area.
  Reserve the controls height and disable the main title hit targets in queue mode.
- Shell back handling previously bypassed music detail navigation. Queue and
  lyrics now return to the song page before the shell closes the player.
- The full player is retained after collapse. Hidden layers remain Offstage with
  TickerMode disabled. The next opening starts at zero and measures mini bounds.
- Artwork uses a fixed layout box and a paint transform instead of per-frame
  layout size changes. Queue artwork no longer intercepts the list.
- Music background is separate from controls. Audiobook rendering retains its
  existing fallback path and source/episode behavior.

## Remaining upstream differences

The Flutter implementation now keeps shared artwork outside the content fade
and follows the queue header endpoint and its clipped opacity. Queue sections
separate the current song, upcoming items and history, with reorder/removal
using the existing PlayQueue. Lyrics measure wrapped lines and translations
before centering and use asymmetric viewport fades.

MeiloX uses its native glass morph renderer and sticky queue mode controls.
The Flutter implementation still uses Flutter compositing and scrolling mode
controls; these do not reproduce the native rendering pipeline.
Do not describe this implementation as complete visual or performance parity.

## Verification

Widget regression covers repeated queue toggles, detail back navigation, stable
page identity through transitions, fixed viewport size and responsive layouts.
Unit/widget tests cannot establish device frame pacing. Record Flutter frame
timings before attributing residual stutter to a particular rendering stage.

2026-10-31 validation: 872 tests passed with concurrency=1. The player/sheet
regression subset passed 37 tests and the queue subset passed 9 tests.
Release APK was installed with adb install -r on emulator-5554, preserving data.
The pulled installed APK and dist/gt_music-latest.apk share SHA-256
5c64bd421f5304eaf42e0a25f2461cd42008682f9c52ec0cfbb2f9c7f4395ad1.
MainActivity was confirmed resumed after launch. Device animation frame pacing
and complete visual parity still require interactive verification.
