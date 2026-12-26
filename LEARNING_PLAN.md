# Plan: Learn-as-you-build desktop emulator for the XSR700 gauge

## Context
`~/Workspace/xsr700-gauge` has research, a roadmap, and four UI concepts in Paper, but no code. The user wants a **Mac-only environment** for developing and testing the display software. The user's main goal is to **understand what they're building**, so the work is split into small steps. Each step teaches one bounded set of concepts and ends with something that runs.

**Decisions made:**
- Zig on the Mac (0.17.1 already installed). The chip is decided later.
- The first screen is Concept 01 "Redline", 960×320.
- Desktop only.

**Already installed:** zig 0.17.1, SDL2 (brew), pkg-config, VS Code. Python 3.14 comes from the `xsr700-gauge` conda env (see `README.md`).

## How each step works
- **Learn:** the few concepts the step introduces. Claude explains them first, with short readings.
- **Build:** one small piece of the code. **You write the logic; Claude reviews it and explains.** Claude writes the boilerplate (e.g. the LVGL build wiring) and walks you through it line by line.
- **Done when:** something you can run or test.
- **Explain it back:** one question you should be able to answer before moving on.

Each step is sized for one sitting of about 1–3 hours. Stages A and B need no graphics at all, so you learn Zig and the data side first.

---

## Source layout

File paths in the step descriptions are as originally built; the code has since been reorganized into:

```
firmware/src/
  core/                    module "core": portable logic that knows no specific bike
    core.zig               public API
    reading.zig            Reading (input boundary)
    state.zig              State, Lamps (output boundary)
    units.zig              unit conversions
    serial.zig + serial/   protocol contract, FrameReader, yamaha5
    signals.zig + signals/ SignalStore, gear, smoothing
  bike.zig                 module "bike": turns the chosen bikes/<name>/bike.zon into typed config
  sim/                     desktop only: the gauge-sim program, never shipped on the bike
    main.zig               entry point: options, pacing, the main loop
    dashboard.zig          State as one line of terminal text (--display=text)
    window.zig             the LVGL window through SDL2 (--display=window, the default)
    lv_conf.h              LVGL settings for the simulator; only overrides of LVGL's defaults
    sources.zig + sources/ Source union: sweep (test pattern), replay (CSV log)
  ui/                      module "ui": the LVGL screen, which ships; imports only lvgl
    ui.zig                 public API
    theme.zig              Redline palette and fonts
    redline.zig            the Redline layout
```

`build.zig` gives each module only the imports it may use, so a forbidden import is a compile error.

Bike data lives outside the firmware, shared with the Python tools:

```
bikes/<name>/
  bike.zon                 what the gauge needs: drivetrain, ECU protocol, gauge tuning
  sim.zon                  only for tools/make_ride.py: engine, body, coolant, fuel, sensors, rider
```

## Stage A: Zig foundations and the bike's data (terminal only)

**A1. Project skeleton**
- Learn: `zig init`, what `build.zig` is (a Zig program that describes the build), steps (`run`, `test`), and pinning a Zig version.
- Build: `firmware/` with `.zigversion` = 0.17.1; `zig build run` prints "XSR700 gauge".
- Done when: both `zig build run` and `zig build test` work.
- Explain it back: what happens, in order, when you type `zig build run`?

**A2. The telemetry state**
- Learn: structs, sized integers (`u8`, `u16`), floats vs integers, `?T` optionals, `test` blocks.
- Build: `src/core/telemetry.zig` with State{rpm, speed_mph, gear (?u3, null = neutral), coolant_f, fuel_pct, trip_mi}, plus °C→°F and km/h→mph helpers and tests.
- Done when: the tests pass.
- Explain it back: why is gear optional and not just `0`?

**A3. Decoding a K-line frame**
- Learn: bytes and slices, checksums, error unions (`!T`), and what the ECU stream looks like (`docs/research/data-sources.md`).
- Build: `src/core/kline.zig` with `decodeFrame([5]u8) !Frame`: checksum = sum of bytes 0–3 & 0xFF, RPM = b0×50, coolant = b3−30. Mark it UNVERIFIED in comments. Write the tests with hand-crafted bytes.
- Done when: a good frame decodes and a bad checksum returns an error.
- Explain it back: what does the checksum protect against on a noisy 12 V wire?

**A4. Finding frames in a byte stream**
- Learn: streams vs messages, sliding windows / ring buffers, resynchronizing after garbage.
- Build: `FrameReader` that takes bytes one at a time and yields valid frames.
- Done when: a test feeding garbage + frames + a corrupted frame yields exactly the good ones.
- Explain it back: why can't you just read 5 bytes at a time?

**A5. Test vectors from Python**
- Learn: generating fixtures in a language you know, JSON, `@embedFile` + `std.json`.
- Build: `tools/gen_vectors.py` (stdlib only) writes `firmware/testdata/kline_vectors.json`; a Zig test decodes every vector.
- Done when: `zig build test` runs the Python-generated cases.
- Explain it back: why generate tests in Python rather than hand-write them all in Zig?

**A6. Calculating the gear**
- Learn: the drivetrain ratio chain (engine → primary 1.925 → gear ratio → final drive 43/16 → rear tire), and tolerance for noisy data.
- Build: `src/core/gear.zig` with `GearDetector.gear(rpm, mph) ?u3`. Use the CP2 ratios 2.846/2.125/1.632/1.300/1.091/0.964, flagged "verify against the service manual". Return null when the clutch is pulled, the bike is stopped, or the measurement is too coarse to tell.
- Done when: tests cover all 6 gears, a mid-shift case, and a stopped case.
- Explain it back: why is gear ambiguous at low speed?

**A7. Seams: readings, a generic reader, and a bike profile**
- Learn: separating "what the bike sends" from "what the gauge needs", tagged unions (`union(enum)`) and exhaustive `switch`, generics as type-returning functions (`fn FrameReader(comptime P: type) type`), compile-time interface checks (`@hasDecl`, `@compileError`), and the direction of dependencies between modules.
- Build:
  - `src/core/reading.zig`: a `Reading` tagged union in metric units (rpm, speed_kmh, coolant_c, engine_error, gear, neutral). Sources produce these and never touch `State`.
  - `src/core/protocols/yamaha5.zig`: the current `kline.zig` layout, renamed for what it is (the 5-byte layout seen on an XT660X). It decodes to `Reading`s instead of writing `State`.
  - Make `FrameReader` generic over a protocol type; the existing tests run against `yamaha5`.
  - `src/core/signal_store.zig`: the only code that writes `State`. Converts units, picks gear (a sensor `.gear` reading if one arrived recently, else `gear.zig`), and tracks staleness per signal.
  - `src/core/profile.zig`: every UNVERIFIED constant (drivetrain, speed scale, protocol choice) in one place.
- Done when: all existing tests pass through the new seams, a test with a fake protocol proves the reader is protocol-agnostic, and a signal store test shows a sensor gear reading overriding the calculated one and a stale signal clearing.
- Explain it back: if Phase 1 shows an 8-byte frame with a gear byte, which files change, and which don't?

**A8. Smoothing**
- Learn: exponential moving average, rate limiting, time-step independence (dt), and why a raw signal makes a jittery gauge.
- Build: `src/core/signals/smoothing.zig` (a time-based `Ema`) with tests, used inside `signal_store.zig` for the shown rpm and speed. The gear is calculated from the raw values, and the last calculated gear is held for `gear_hold_ms` so the readout doesn't blank during a shift. All timing knobs live in a `Tuning` struct supplied by the bike file.
- Done when: a noisy input test produces a smooth output that still reaches its target within N ms.
- Explain it back: what's the trade-off between smoothness and lag?

## Stage B: A simulated bike (still terminal only)

**B1. A synthetic ride (Python)**
- Learn: a simple vehicle model: throttle → RPM → shift points → speed through the gear ratios.
- Build: `tools/make_ride.py` writes `captures/synthetic/ride_01.csv` with every input the gauge reads, in metric and quantized like the bike sends it (t_ms, rpm, speed_kmh, coolant_c, fuel_pct, neutral), plus a `true_gear` column for checking `gear.zig`. `--plot` saves a matplotlib chart.
- Done when: the plot looks like a believable ride (sawtooth RPM, rising speed).
- Explain it back: why does RPM drop on each upshift?

**B2. Data sources behind one interface**
- Learn: choosing an implementation at runtime with a tagged union of sources (vs. the compile-time protocol choice from A7), reading files and parsing CSV.
- Build: `src/sim/sources/` with `sweep.zig` and `replay.zig` behind a single `Source` union in `src/sim/sources.zig`, selected by `--source=sweep|replay:<file>` (`--speed=<factor>` replays faster). Both emit timed `Sample`s of `Reading`s. `Reading` gains `fuel_pct`. Replay reads the optional `gear` column as the sensor gear and scores the shown gear against `true_gear`.
- Done when: the terminal prints a live text dashboard at 10 Hz from either source, passed through `signal_store.zig`.
- Explain it back: what would you add to support real bike data later?

## Stage C: Graphics with LVGL

**C1. First window (toolchain risk gate)**
- Learn: how Zig compiles a C library (LVGL), `lv_conf.h`, linking a system library (SDL2), translating C headers into Zig (`b.addTranslateC`), and why a C shim is sometimes needed.
- Build: `zig fetch --save` LVGL v9.6.1 (pinned). `build.zig` compiles LVGL's C sources into a static library linked to SDL2, and translates `lvgl.h` into the `lvgl` Zig module. `src/sim/window.zig` opens a 960×320 window with a label; `--display=text` keeps the terminal dashboard.
- Done when: `zig build run` opens the window.
- Explain it back: where does LVGL draw, and how do the pixels reach the window?

**C2. LVGL basics: a static Redline layout**
- Learn: objects and the parent/child tree, styles, flex layout, and how LVGL redraws only changed areas.
- Build: `src/ui/theme.zig` (the Redline palette, with exact values pulled from the Paper file) and `src/ui/redline.zig` with static speed, gear box, and TEMP/FUEL bars.
- Done when: the window resembles the Paper artboard with fixed numbers.
- Explain it back: why does changing one label not redraw the whole screen?

**C3. The bar tach**
- Learn: generating UI from math (port the segment math from `ui/concepts/gen.py`), and updating only segments whose state changed.
- Build: 30 rising segments, a 0–10 scale, and a red zone; `setRpm(rpm)` lights the right segments.
- Done when: a test hook steps RPM and the bars respond.
- Explain it back: how many segments change when RPM goes from 6,000 to 6,400?

**C4. Fonts**
- Learn: TTF vs bitmap fonts on microcontrollers, and why size and glyph count cost memory.
- Build: load Saira Condensed and Share Tech Mono (Google Fonts, OFL) with LVGL's tiny_ttf.
- Done when: the typography matches the Paper design.
- Explain it back: why will the real device probably use pre-rendered bitmap fonts instead?

**C5. Wiring it all together**
- Learn: the main loop (tick, poll source, update state, LVGL timer handler) and frame pacing.
- Build: source → `Reading`s → signal store → State → `redline.update(State)` at 30 Hz. Add the keyboard source: ↑ held to rev, 1–6/N for gear, T/H/A to toggle lamps.
- Done when: sweep, keys, and replay of `ride_01.csv` all drive the screen.
- Explain it back: what's the only file that would change when this runs on the real chip?

## Stage D: Dev-loop tools

**D1. Seeing it like the real thing**
- Learn: physical size and PPI (4.58″ 960×320 ≈ 221 ppi), and measuring render time with LVGL's sysmon.
- Build: `--zoom` and a sysmon overlay.
- Done when: the window matches the panel's real size when measured with a ruler, and render times are visible.
- Explain it back: why are render times on the Mac misleading?

**D2. Screenshots for review**
- Learn: frame buffers, RGB565, and snapshotting.
- Build: `--frames=N --screenshot=out.png` (lv_snapshot → BMP → PNG via `sips`). Claude can then view and critique real renders.
- Done when: the PNG matches what's on screen.

**D3. Night mode, debugger, docs**
- Build: a `--night` palette, a VS Code CodeLLDB `launch.json` with ZLS, `firmware/README.md`, a "Software stack" section in `README.md`, and the simulator stage added to `ROADMAP.md`.
- Done when: you can set a breakpoint in `gear.zig` while the sim runs.

---

## Rules that keep it portable
`core/` never imports LVGL or SDL. Sources and protocols emit `Reading`s and never touch `State`; only `signal_store.zig` writes `State`. `ui/` only reads `State`. Unverified bike facts live in `bikes/<name>/`; `core` never imports a bike. Only `sim/` knows it's running on a Mac; code that ships on the bike lives outside it.

## Risks
- **C1 (translate-c on LVGL headers) is the biggest unknown.** The fallback is a small C shim.
- **Check Zig 0.17 APIs** against `zig init` output and the std docs, not old blog posts.
- **Use SDL2** (installed), not SDL3.

## Verification (end of Stage D)
1. `cd firmware && zig build test` passes, including the Python-generated vectors.
2. `zig build run -- --source=sweep`: bars sweep into red, gears cycle, and temp and fuel move.
3. `zig build run -- --source=keys` responds smoothly to held ↑ and the gear keys.
4. `zig build run -- --source=replay:../captures/synthetic/xsr700_2025/ride_01.csv` plays end to end.
5. `--screenshot` output compared against the Paper "01 Redline" artboard.
