"""Generate a synthetic ride: every input the gauge reads, sampled over time.

A longitudinal model (engine torque -> clutch -> gearbox -> rear wheel, against
air drag and rolling resistance) is driven by a scripted rider who launches,
shifts, cruises and brakes. Everything about the bike comes from
bikes/<name>/bike.zon and sim.zon.

Columns are what the gauge would receive, quantized the way the bike sends it,
plus `true_gear` (0 = neutral) as ground truth for checking the gear calculation.
A `gear` column is added when the bike has a gear position sensor.
"""

from __future__ import annotations

import argparse
import csv
import math
import random
from dataclasses import dataclass
from pathlib import Path
from typing import Literal, TypeAlias, Union

import bike_config
from bike_config import BikeSpec, RiderHabits, SimSpec

AIR_DENSITY_KG_M3 = 1.2
GRAVITY_MS2 = 9.81
STEP_MS = 1
CAPTURES_DIR = Path(__file__).resolve().parent.parent / "captures" / "synthetic"

Clutch: TypeAlias = Literal["engaged", "slipping", "disengaged"]


def clamp(x: float, lo: float, hi: float) -> float:
    return max(lo, min(hi, x))


def lerp(pair: list[float], t: float) -> float:
    lo, hi = pair
    return lo + (hi - lo) * t


def interpolate(points: list[list[float]], x: float) -> float:
    """Piecewise-linear lookup in sorted (x, y) points, flat beyond the ends."""
    if x <= points[0][0]:
        return points[0][1]
    for (x0, y0), (x1, y1) in zip(points, points[1:]):
        if x <= x1:
            return y0 + (y1 - y0) * (x - x0) / (x1 - x0)
    return points[-1][1]


@dataclass
class Controls:
    throttle: float = 0.0
    brake_ms2: float = 0.0
    clutch: Clutch = "disengaged"
    free_rpm_target: float | None = None


class Bike:
    def __init__(self, spec: BikeSpec, sim: SimSpec) -> None:
        self.spec = spec
        self.sim = sim
        self.speed_ms = 0.0
        self.rpm = sim.engine.idle_rpm
        self.gear = 0
        self.coolant_c = sim.coolant.start_c
        self.fuel_l = sim.fuel.start_l

    @property
    def top_gear(self) -> int:
        return len(self.spec.drivetrain.gears)

    @property
    def wheel_radius_m(self) -> float:
        return self.spec.drivetrain.tire_circumference_m / (2 * math.pi)

    def locked_rpm(self, gear: int) -> float:
        wheel_rps = self.speed_ms / self.spec.drivetrain.tire_circumference_m
        return wheel_rps * 60 * self.spec.drivetrain.overall_ratio(gear)

    def full_throttle_torque(self) -> float:
        return interpolate(self.sim.engine.torque_curve, self.rpm)

    def engine_braking_torque(self) -> float:
        e = self.sim.engine
        return -(e.engine_braking_nm + e.engine_braking_nm_per_krpm * self.rpm / 1000)

    def engine_torque(self, throttle: float) -> float:
        if self.rpm >= self.sim.engine.limiter_rpm:
            throttle = 0.0
        return throttle * self.full_throttle_torque() + (1 - throttle) * self.engine_braking_torque()

    def wheel_force_n(self, engine_nm: float) -> float:
        return engine_nm * self.spec.drivetrain.overall_ratio(self.gear) / self.wheel_radius_m

    def resistance_n(self) -> float:
        b = self.sim.body
        drag = 0.5 * AIR_DENSITY_KG_M3 * b.drag_area_m2 * self.speed_ms**2
        rolling = b.rolling_coefficient * b.mass_kg * GRAVITY_MS2 if self.speed_ms > 0 else 0.0
        return drag + rolling

    def cruise_throttle(self) -> float:
        """Throttle that holds the current speed: engine torque balances resistance."""
        needed = self.resistance_n() * self.wheel_radius_m / self.spec.drivetrain.overall_ratio(self.gear)
        closed = self.engine_braking_torque()
        return clamp((needed - closed) / (self.full_throttle_torque() - closed), 0.0, 1.0)

    def step(self, c: Controls, dt: float) -> None:
        e = self.sim.engine
        drive_n = 0.0
        if self.gear and c.clutch == "engaged":
            self.rpm = self.locked_rpm(self.gear)
            drive_n = self.wheel_force_n(self.engine_torque(c.throttle))
        else:
            target = e.idle_rpm if c.free_rpm_target is None else c.free_rpm_target
            self.rpm += (target - self.rpm) * (1 - math.exp(-dt / e.free_rev_tau_s))
            if self.gear and c.clutch == "slipping":
                drive_n = self.wheel_force_n(max(0.0, self.engine_torque(c.throttle)))

        accel = (drive_n - self.resistance_n()) / self.sim.body.mass_kg - c.brake_ms2
        self.speed_ms = max(0.0, self.speed_ms + accel * dt)

        k = self.sim.coolant
        stopped = self.speed_ms * 3.6 < 10
        coolant_target = k.cruise_c + k.full_throttle_rise_c * c.throttle + (k.stopped_rise_c if stopped else 0)
        self.coolant_c += (coolant_target - self.coolant_c) * (1 - math.exp(-dt / k.tau_s))
        self.fuel_l -= self.sim.fuel.l_per_rev * self.rpm / 60 * dt * (0.2 + c.throttle)


@dataclass(frozen=True)
class Idle:
    seconds: float


@dataclass(frozen=True)
class Ride:
    target_kmh: float
    hold_s: float
    effort: float


@dataclass(frozen=True)
class Stop:
    wait_s: float
    neutral: bool


Leg: TypeAlias = Union[Idle, Ride, Stop]

RIDE_01: tuple[Leg, ...] = (
    Idle(3),
    Ride(target_kmh=50, hold_s=8, effort=0.35),
    Stop(wait_s=4, neutral=False),
    Ride(target_kmh=100, hold_s=15, effort=0.6),
    Ride(target_kmh=60, hold_s=10, effort=0.3),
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

    def __init__(self, legs: tuple[Leg, ...], habits: RiderHabits) -> None:
        self.legs = legs
        self.habits = habits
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
        duration = self.habits.upshift_s if to_gear > bike.gear else self.habits.downshift_s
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
        return Controls(free_rpm_target=bike.locked_rpm(s.to_gear))

    def _idle(self, leg: Idle, bike: Bike) -> Controls:
        bike.gear = 0
        self.clutch = "disengaged"
        if self.leg_s >= leg.seconds:
            self._next_leg()
        return Controls()

    def _ride(self, leg: Ride, bike: Bike, dt: float) -> Controls:
        h = self.habits
        if bike.gear == 0:
            bike.gear = 1
            return Controls()

        if self.clutch != "engaged":
            if bike.locked_rpm(bike.gear) >= bike.rpm:
                self.clutch = "engaged"
            else:
                self.clutch = "slipping"
                return Controls(
                    throttle=min(1.0, 1.5 * leg.effort),
                    clutch="slipping",
                    free_rpm_target=lerp(h.launch_rpm, leg.effort),
                )

        error_kmh = leg.target_kmh - bike.speed_ms * 3.6
        if abs(error_kmh) <= 2:
            self.held_s += dt
            if self.held_s >= leg.hold_s:
                self._next_leg()

        if bike.gear < bike.top_gear:
            accelerating = error_kmh > 3 and bike.rpm >= lerp(h.upshift_rpm, leg.effort)
            settled = abs(error_kmh) <= 3 and bike.locked_rpm(bike.gear + 1) >= h.cruise_min_rpm
            if accelerating or settled:
                return self._start_shift(bike, bike.gear + 1)
        if bike.gear > 1 and bike.rpm < h.downshift_rpm:
            return self._start_shift(bike, bike.gear - 1)

        hold = bike.cruise_throttle()
        throttle = clamp(hold + 0.05 * error_kmh, 0.0, max(leg.effort, hold + 0.1))
        brake = h.slow_down_brake_ms2 if error_kmh < -8 else 0.0
        return Controls(throttle=throttle, brake_ms2=brake, clutch="engaged")

    def _stop(self, leg: Stop, bike: Bike, dt: float) -> Controls:
        h = self.habits
        if self.clutch == "engaged":
            if bike.gear > 1 and bike.rpm < h.downshift_rpm:
                return self._start_shift(bike, bike.gear - 1)
            if bike.gear == 1 and bike.rpm < h.clutch_in_rpm:
                self.clutch = "disengaged"
        elif bike.gear > 1:
            self.lever_s += dt
            if self.lever_s >= h.lever_click_s:
                self.lever_s = 0.0
                bike.gear -= 1

        if bike.speed_ms > 0:
            return Controls(brake_ms2=h.stop_brake_ms2, clutch=self.clutch)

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
    speed_kmh: float
    coolant_c: int
    fuel_pct: int
    neutral: int
    true_gear: int


def sense(bike: Bike, t_ms: int, rng: random.Random) -> Row:
    """What the gauge would read: noisy, and in the units and steps the bike sends."""
    protocol = bike.spec.protocol
    noise = bike.sim.sensors
    rpm_counts = round((bike.rpm + rng.gauss(0, noise.rpm_noise)) / protocol.rpm_per_count)
    kmh = bike.speed_ms * 3.6
    if kmh > 0:
        kmh += rng.gauss(0, noise.speed_noise_kmh)
    kmh_per_count = bike.spec.ecu.kmh_per_speed_count
    return Row(
        t_ms=t_ms,
        rpm=int(clamp(rpm_counts, 0, protocol.max_rpm_count)) * protocol.rpm_per_count,
        speed_kmh=max(0, round(kmh / kmh_per_count)) * kmh_per_count,
        coolant_c=round(bike.coolant_c),
        fuel_pct=round(bike.fuel_l / bike.sim.fuel.tank_l * 100),
        neutral=int(bike.gear == 0),
        true_gear=bike.gear,
    )


def simulate(spec: BikeSpec, sim: SimSpec, legs: tuple[Leg, ...], rate_hz: int, seed: int) -> list[Row]:
    rng = random.Random(seed)
    bike = Bike(spec, sim)
    rider = Rider(legs, sim.rider)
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


def write_csv(rows: list[Row], out: Path, gear_sensor: bool) -> None:
    columns = ["t_ms", "rpm", "speed_kmh", "coolant_c", "fuel_pct", "neutral"]
    if gear_sensor:
        columns.append("gear")
    columns.append("true_gear")

    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("w", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(columns)
        for r in rows:
            values: list[object] = [r.t_ms, r.rpm, f"{r.speed_kmh:g}", r.coolant_c, r.fuel_pct, r.neutral]
            if gear_sensor:
                values.append(r.true_gear or "")
            values.append(r.true_gear)
            w.writerow(values)


def summarize(rows: list[Row], out: Path) -> str:
    seconds = rows[-1].t_ms / 1000
    top = max(r.speed_kmh for r in rows)
    gears = sorted({r.true_gear for r in rows if r.true_gear})
    return f"{out}: {len(rows)} rows, {seconds:.1f} s, top speed {top:g} km/h, gears used {gears}"


def plot(rows: list[Row], out: Path, title: str) -> None:
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    surface, ink, muted, grid, line = "#fcfcfb", "#1f1e1c", "#6b6a65", "#e8e7e2", "#2a78d6"
    t = [r.t_ms / 1000 for r in rows]
    panels: list[tuple[str, list[float]]] = [
        ("Engine speed (rpm)", [r.rpm for r in rows]),
        ("Road speed (km/h)", [r.speed_kmh for r in rows]),
        ("Gear (true; 0 = neutral)", [r.true_gear for r in rows]),
        ("Coolant (°C)", [r.coolant_c for r in rows]),
    ]

    fig, axes = plt.subplots(len(panels), 1, figsize=(11, 8), sharex=True, facecolor=surface)
    fig.suptitle(title, x=0.01, ha="left", fontsize=11, color=ink)
    for ax, (panel_title, values) in zip(axes, panels):
        ax.set_facecolor(surface)
        ax.step(t, values, where="post", color=line, linewidth=1.5)
        ax.set_title(panel_title, loc="left", fontsize=10, color=ink)
        ax.grid(axis="y", color=grid, linewidth=0.8)
        ax.tick_params(colors=muted, labelsize=8)
        for side in ("top", "right"):
            ax.spines[side].set_visible(False)
        for side in ("left", "bottom"):
            ax.spines[side].set_color(grid)
    axes[2].set_yticks(range(max(r.true_gear for r in rows) + 1))
    axes[-1].set_xlabel("time (s)", color=muted, fontsize=9)
    fig.tight_layout()
    fig.savefig(out, dpi=120)


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--bike", default="xsr700_2025", choices=bike_config.available())
    p.add_argument("--out", type=Path, help="CSV path (default: captures/synthetic/<bike>/ride_01.csv)")
    p.add_argument("--rate-hz", type=int, default=20, help="samples per second (real ECU rate unknown)")
    p.add_argument("--seed", type=int, default=700)
    p.add_argument("--plot", type=Path, metavar="PNG", help="also save a plot (needs matplotlib)")
    args = p.parse_args()

    spec = bike_config.load_bike(args.bike)
    sim = bike_config.load_sim(args.bike)
    out: Path = args.out or CAPTURES_DIR / args.bike / "ride_01.csv"

    rows = simulate(spec, sim, RIDE_01, args.rate_hz, args.seed)
    write_csv(rows, out, sim.sensors.gear_sensor)
    print(summarize(rows, out))
    if args.plot:
        plot(rows, args.plot, spec.name)
        print(f"plot: {args.plot}")


if __name__ == "__main__":
    main()
