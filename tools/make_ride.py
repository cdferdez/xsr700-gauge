"""Generate a synthetic ride: every input the gauge reads, sampled over time.

A longitudinal model (engine torque -> clutch -> gearbox -> rear wheel, against
air drag and rolling resistance) is driven by a scripted rider who launches,
shifts, cruises and brakes. Drivetrain figures mirror
firmware/src/bikes/xsr700_2025.zig (UNVERIFIED). Engine, mass and drag figures
are rough estimates; the goal is believable shapes, not lap times.

Columns are what the gauge would receive, quantized the way the bike sends it,
plus `true_gear` (0 = neutral) as ground truth for checking the gear calculation.
"""

from __future__ import annotations

import argparse
import csv
import math
import random
from dataclasses import dataclass
from pathlib import Path
from typing import Literal, TypeAlias, Union

PRIMARY = 1.925
GEARS = (2.846, 2.125, 1.632, 1.300, 1.091, 0.964)
FINAL = 43 / 16
TIRE_CIRCUMFERENCE_M = 1.979
WHEEL_RADIUS_M = TIRE_CIRCUMFERENCE_M / (2 * math.pi)

MASS_KG = 270.0
DRAG_AREA_M2 = 0.6
AIR_DENSITY_KG_M3 = 1.2
ROLLING_COEFFICIENT = 0.015
GRAVITY_MS2 = 9.81

IDLE_RPM = 1300.0
LIMITER_RPM = 10000.0
PEAK_TORQUE_NM = 67.0
PEAK_TORQUE_RPM = 6500.0
FREE_REV_TAU_S = 0.1

UPSHIFT_S = 0.3
DOWNSHIFT_S = 0.4
LEVER_CLICK_S = 0.3
DOWNSHIFT_RPM = 2600.0
CRUISE_MIN_RPM = 3200.0
CLUTCH_IN_RPM = 2300.0
STOP_BRAKE_MS2 = 3.0
SLOW_DOWN_BRAKE_MS2 = 1.5

TANK_L = 14.0
FUEL_L_PER_REV = 2.6e-5
COOLANT_TAU_S = 90.0

RPM_PER_COUNT = 50
MAX_RPM_COUNT = 255

STEP_MS = 1
DEFAULT_OUT = Path(__file__).resolve().parent.parent / "captures" / "synthetic" / "ride_01.csv"

Clutch: TypeAlias = Literal["engaged", "slipping", "disengaged"]


def overall_ratio(gear: int) -> float:
    return PRIMARY * GEARS[gear - 1] * FINAL


def locked_rpm(speed_ms: float, gear: int) -> float:
    return speed_ms / TIRE_CIRCUMFERENCE_M * 60 * overall_ratio(gear)


def full_throttle_torque(rpm: float) -> float:
    shape = 1 - ((rpm - PEAK_TORQUE_RPM) / 7000) ** 2
    return PEAK_TORQUE_NM * max(0.35, shape)


def engine_braking_torque(rpm: float) -> float:
    return -(6 + 0.002 * rpm)


def engine_torque(rpm: float, throttle: float) -> float:
    if rpm >= LIMITER_RPM:
        throttle = 0.0
    return throttle * full_throttle_torque(rpm) + (1 - throttle) * engine_braking_torque(rpm)


def resistance_n(speed_ms: float) -> float:
    drag = 0.5 * AIR_DENSITY_KG_M3 * DRAG_AREA_M2 * speed_ms**2
    rolling = ROLLING_COEFFICIENT * MASS_KG * GRAVITY_MS2 if speed_ms > 0 else 0.0
    return drag + rolling


def clamp(x: float, lo: float, hi: float) -> float:
    return max(lo, min(hi, x))


def cruise_throttle(speed_ms: float, gear: int, rpm: float) -> float:
    """Throttle that holds the current speed: engine torque balances resistance."""
    needed = resistance_n(speed_ms) * WHEEL_RADIUS_M / overall_ratio(gear)
    closed = engine_braking_torque(rpm)
    return clamp((needed - closed) / (full_throttle_torque(rpm) - closed), 0.0, 1.0)


@dataclass
class Controls:
    throttle: float = 0.0
    brake_ms2: float = 0.0
    clutch: Clutch = "disengaged"
    free_rpm_target: float = IDLE_RPM


@dataclass
class Bike:
    speed_ms: float = 0.0
    rpm: float = IDLE_RPM
    gear: int = 0
    coolant_c: float = 62.0
    fuel_l: float = 10.0

    def step(self, c: Controls, dt: float) -> None:
        drive_n = 0.0
        if self.gear and c.clutch == "engaged":
            self.rpm = locked_rpm(self.speed_ms, self.gear)
            drive_n = engine_torque(self.rpm, c.throttle) * overall_ratio(self.gear) / WHEEL_RADIUS_M
        else:
            self.rpm += (c.free_rpm_target - self.rpm) * (1 - math.exp(-dt / FREE_REV_TAU_S))
            if self.gear and c.clutch == "slipping":
                clutch_torque = max(0.0, engine_torque(self.rpm, c.throttle))
                drive_n = clutch_torque * overall_ratio(self.gear) / WHEEL_RADIUS_M

        accel = (drive_n - resistance_n(self.speed_ms)) / MASS_KG - c.brake_ms2
        self.speed_ms = max(0.0, self.speed_ms + accel * dt)

        kmh = self.speed_ms * 3.6
        coolant_target = 88 + 7 * c.throttle + (6 if kmh < 10 else 0) - 5 * min(kmh, 80) / 80
        self.coolant_c += (coolant_target - self.coolant_c) * (1 - math.exp(-dt / COOLANT_TAU_S))
        self.fuel_l -= FUEL_L_PER_REV * self.rpm / 60 * dt * (0.2 + c.throttle)


@dataclass(frozen=True)
class Idle:
    seconds: float


@dataclass(frozen=True)
class Ride:
    target_kmh: float
    hold_s: float
    effort: float
    upshift_rpm: float


@dataclass(frozen=True)
class Stop:
    wait_s: float
    neutral: bool


Leg: TypeAlias = Union[Idle, Ride, Stop]

RIDE_01: tuple[Leg, ...] = (
    Idle(3),
    Ride(target_kmh=50, hold_s=8, effort=0.35, upshift_rpm=5500),
    Stop(wait_s=4, neutral=False),
    Ride(target_kmh=100, hold_s=15, effort=0.6, upshift_rpm=7500),
    Ride(target_kmh=60, hold_s=10, effort=0.3, upshift_rpm=5000),
    Stop(wait_s=3, neutral=True),
    Idle(3),
)


@dataclass
class Shift:
    to_gear: int
    duration_s: float
    elapsed_s: float = 0.0


class Rider:
    """Turns a list of legs into controls, one time step at a time."""

    def __init__(self, legs: tuple[Leg, ...]) -> None:
        self.legs = legs
        self.index = 0
        self.leg_s = 0.0
        self.held_s = 0.0
        self.lever_s = 0.0
        self.clutch: Clutch = "disengaged"
        self.shift: Shift | None = None

    def control(self, bike: Bike, dt: float) -> Controls | None:
        if self.shift is not None:
            return self._continue_shift(bike, dt)
        if self.index >= len(self.legs):
            return None
        leg = self.legs[self.index]
        self.leg_s += dt
        if isinstance(leg, Idle):
            return self._idle(leg, bike)
        if isinstance(leg, Ride):
            return self._ride(leg, bike, dt)
        return self._stop(leg, bike, dt)

    def _next_leg(self) -> None:
        self.index += 1
        self.leg_s = 0.0
        self.held_s = 0.0

    def _start_shift(self, bike: Bike, to_gear: int) -> Controls:
        duration = UPSHIFT_S if to_gear > bike.gear else DOWNSHIFT_S
        self.shift = Shift(to_gear, duration)
        return Controls(free_rpm_target=bike.rpm)

    def _continue_shift(self, bike: Bike, dt: float) -> Controls:
        assert self.shift is not None
        s = self.shift
        s.elapsed_s += dt
        if s.elapsed_s >= s.duration_s / 2:
            bike.gear = s.to_gear
        if s.elapsed_s >= s.duration_s:
            self.shift = None
            return Controls(clutch="engaged")
        return Controls(free_rpm_target=locked_rpm(bike.speed_ms, s.to_gear))

    def _idle(self, leg: Idle, bike: Bike) -> Controls:
        bike.gear = 0
        self.clutch = "disengaged"
        if self.leg_s >= leg.seconds:
            self._next_leg()
        return Controls()

    def _ride(self, leg: Ride, bike: Bike, dt: float) -> Controls:
        if bike.gear == 0:
            bike.gear = 1
            return Controls()

        if self.clutch != "engaged":
            launch_rpm = 1800 + 3000 * leg.effort
            if locked_rpm(bike.speed_ms, bike.gear) >= bike.rpm:
                self.clutch = "engaged"
            else:
                self.clutch = "slipping"
                return Controls(throttle=min(1.0, 1.5 * leg.effort), clutch="slipping", free_rpm_target=launch_rpm)

        error_kmh = leg.target_kmh - bike.speed_ms * 3.6
        if abs(error_kmh) <= 2:
            self.held_s += dt
            if self.held_s >= leg.hold_s:
                self._next_leg()

        if bike.gear < 6:
            accelerating = error_kmh > 3 and bike.rpm >= leg.upshift_rpm
            settled = abs(error_kmh) <= 3 and locked_rpm(bike.speed_ms, bike.gear + 1) >= CRUISE_MIN_RPM
            if accelerating or settled:
                return self._start_shift(bike, bike.gear + 1)
        if bike.gear > 1 and bike.rpm < DOWNSHIFT_RPM:
            return self._start_shift(bike, bike.gear - 1)

        hold = cruise_throttle(bike.speed_ms, bike.gear, bike.rpm)
        throttle = clamp(hold + 0.05 * error_kmh, 0.0, max(leg.effort, hold + 0.1))
        brake = SLOW_DOWN_BRAKE_MS2 if error_kmh < -8 else 0.0
        return Controls(throttle=throttle, brake_ms2=brake, clutch="engaged")

    def _stop(self, leg: Stop, bike: Bike, dt: float) -> Controls:
        if self.clutch == "engaged":
            if bike.gear > 1 and bike.rpm < DOWNSHIFT_RPM:
                return self._start_shift(bike, bike.gear - 1)
            if bike.gear == 1 and bike.rpm < CLUTCH_IN_RPM:
                self.clutch = "disengaged"
        elif bike.gear > 1:
            self.lever_s += dt
            if self.lever_s >= LEVER_CLICK_S:
                self.lever_s = 0.0
                bike.gear -= 1

        if bike.speed_ms > 0:
            return Controls(brake_ms2=STOP_BRAKE_MS2, clutch=self.clutch)

        self.held_s += dt
        if leg.neutral and self.held_s >= 1.0:
            bike.gear = 0
        if self.held_s >= leg.wait_s:
            self._next_leg()
        return Controls(clutch=self.clutch)


@dataclass(frozen=True)
class Row:
    t_ms: int
    rpm: int
    speed_kmh: int
    coolant_c: int
    fuel_pct: int
    neutral: int
    true_gear: int


COLUMNS = ("t_ms", "rpm", "speed_kmh", "coolant_c", "fuel_pct", "neutral", "true_gear")


def sense(bike: Bike, t_ms: int, rng: random.Random) -> Row:
    """What the gauge would read: noisy, and in the units and steps the bike sends."""
    counts = round((bike.rpm + rng.gauss(0, 25)) / RPM_PER_COUNT)
    kmh = bike.speed_ms * 3.6
    if kmh > 0:
        kmh += rng.gauss(0, 0.3)
    return Row(
        t_ms=t_ms,
        rpm=int(clamp(counts, 0, MAX_RPM_COUNT)) * RPM_PER_COUNT,
        speed_kmh=max(0, round(kmh)),
        coolant_c=round(bike.coolant_c),
        fuel_pct=round(bike.fuel_l / TANK_L * 100),
        neutral=int(bike.gear == 0),
        true_gear=bike.gear,
    )


def simulate(legs: tuple[Leg, ...], rate_hz: int, seed: int) -> list[Row]:
    rng = random.Random(seed)
    bike = Bike()
    rider = Rider(legs)
    sample_every_ms = round(1000 / rate_hz)
    dt = STEP_MS / 1000
    rows: list[Row] = []
    t_ms = 0
    while True:
        controls = rider.control(bike, dt)
        if controls is None:
            return rows
        bike.step(controls, dt)
        if t_ms % sample_every_ms == 0:
            rows.append(sense(bike, t_ms, rng))
        t_ms += STEP_MS


def write_csv(rows: list[Row], out: Path) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("w", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(COLUMNS)
        for r in rows:
            w.writerow([getattr(r, c) for c in COLUMNS])


def summarize(rows: list[Row], out: Path) -> str:
    seconds = rows[-1].t_ms / 1000
    top = max(r.speed_kmh for r in rows)
    gears = sorted({r.true_gear for r in rows if r.true_gear})
    return f"{out}: {len(rows)} rows, {seconds:.1f} s, top speed {top} km/h, gears used {gears}"


def plot(rows: list[Row], out: Path) -> None:
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    surface, ink, muted, grid, line = "#fcfcfb", "#1f1e1c", "#6b6a65", "#e8e7e2", "#2a78d6"
    t = [r.t_ms / 1000 for r in rows]
    panels: list[tuple[str, list[int]]] = [
        ("Engine speed (rpm)", [r.rpm for r in rows]),
        ("Road speed (km/h)", [r.speed_kmh for r in rows]),
        ("Gear (true; 0 = neutral)", [r.true_gear for r in rows]),
        ("Coolant (°C)", [r.coolant_c for r in rows]),
    ]

    fig, axes = plt.subplots(len(panels), 1, figsize=(11, 8), sharex=True, facecolor=surface)
    for ax, (title, values) in zip(axes, panels):
        ax.set_facecolor(surface)
        ax.step(t, values, where="post", color=line, linewidth=1.5)
        ax.set_title(title, loc="left", fontsize=10, color=ink)
        ax.grid(axis="y", color=grid, linewidth=0.8)
        ax.tick_params(colors=muted, labelsize=8)
        for side in ("top", "right"):
            ax.spines[side].set_visible(False)
        for side in ("left", "bottom"):
            ax.spines[side].set_color(grid)
    axes[2].set_yticks(range(7))
    axes[-1].set_xlabel("time (s)", color=muted, fontsize=9)
    fig.tight_layout()
    fig.savefig(out, dpi=120)


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("out", nargs="?", type=Path, default=DEFAULT_OUT)
    p.add_argument("--rate-hz", type=int, default=20, help="samples per second (real ECU rate unknown)")
    p.add_argument("--seed", type=int, default=700)
    p.add_argument("--plot", type=Path, metavar="PNG", help="also save a plot (needs matplotlib)")
    args = p.parse_args()

    rows = simulate(RIDE_01, args.rate_hz, args.seed)
    write_csv(rows, args.out)
    print(summarize(rows, args.out))
    if args.plot:
        plot(rows, args.plot)
        print(f"plot: {args.plot}")


if __name__ == "__main__":
    main()
