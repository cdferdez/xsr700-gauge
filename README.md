# XSR700 Custom Gauge

Custom instrument display for a **2025 Yamaha XSR700** (US).

- **Stage 1:** add-on gauge mounted next to the stock meter. It is read-only and fully reversible.
- **Stage 2 (end goal):** full replacement of the stock round LCD meter.

## Bike facts (verify against service manual)

- The 2025 XSR700 carries over the 2022 spec with new colours. It is the CP2 platform shared with the 2021–2024 MT-07, **not** the new 2025 MT-07 (TFT, Y-AMT).
- Stock meter: round negative LCD showing speed, tach, gear, coolant temp, ambient temp, fuel gauge, clock, trips, fuel consumption and the ECO indicator.
- ABS is standard. Ignition is TCI. The immobilizer uses a MORIC/immobilizer unit that talks to the ECU over K-line.

See `docs/research/` for details and open questions.

## Layout

```
docs/
  research/     findings, data-source notes, open questions
  datasheets/   transceiver / controller datasheets
  manuals/      owner's manual(s); service manual goes here once purchased
reference/      cloned open-source projects (read-only reference, check licenses)
firmware/       Zig firmware + desktop simulator in src/sim/ (chip TBD: RP2350 or ESP32-P4)
bikes/          one folder per supported bike: bike.zon (firmware + tools), sim.zon (tools only)
tools/          Python dev tooling (test-vector generation, ride synthesis)
hardware/       KiCad schematics/PCB
enclosure/      CAD + STL files
ui/             UI mockups (Paper / SVG concepts), LVGL assets
captures/       logic-analyzer / serial captures from the bike (.sal, .csv, .bin)
ROADMAP.md      phases, tasks, exit criteria
BOM.md          parts list
LEARNING_PLAN.md  step-by-step build plan for the simulator
```

## Development setup

### Python tooling (conda)

Uses miniconda for setting up the environment.

```sh
conda create -n xsr700-gauge python=3.14
conda activate xsr700-gauge
pip install --group dev
mypy                    # type-checks tools/ (config in pyproject.toml)
python tools/make_ride.py --plot ride.png   # regenerate captures/synthetic/<bike>/ride_01.csv (--bike <folder>)
```

To add a package, list it under `[dependency-groups]` in `pyproject.toml` and rerun `pip install --group dev`.

### Zig firmware

Zig version is pinned in `firmware/.zigversion` (0.17.1). The simulator window needs SDL2: `brew install sdl2 pkgconf`. LVGL is fetched by `zig build` (pinned in `build.zig.zon`).

```sh
cd firmware
zig build test          # all unit tests, including generated vectors
zig build run           # simulator window (-Dbike=<folder in bikes/>, default xsr700_2025)
zig build run -- --display=text --source=replay:../captures/synthetic/xsr700_2025/ride_01.csv --speed=4
zig build vectors       # regenerate testdata/ (run inside the conda env)
```

### Adding a bike

1. Copy `bikes/xsr700_2025/` to `bikes/<new_name>/` and edit both files.
2. `cd firmware && zig build test -Dbike=<new_name>`. A missing, misspelled or invalid value (for example, gear bands that overlap) is a compile error pointing into `bike.zon`.
3. `python tools/make_ride.py --bike <new_name> --plot ride.png` and check that the plot looks like a believable ride.

A new ECU protocol also needs a decoder in `firmware/src/core/serial/`, an entry in `Protocol` in `firmware/src/bike.zig`, and one in `PROTOCOLS` in `tools/bike_config.py`.
