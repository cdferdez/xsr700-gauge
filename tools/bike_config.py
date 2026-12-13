"""Typed access to a bike folder in bikes/.

bike.zon is shared with the firmware (which checks it at compile time); only
the sections the tools use are read here. sim.zon is read only by the tools.
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

import zon

BIKES_DIR = Path(__file__).resolve().parent.parent / "bikes"


@dataclass(frozen=True)
class Drivetrain:
    primary: float
    gears: list[float]
    front_sprocket: int
    rear_sprocket: int
    tire_circumference_m: float

    @property
    def final(self) -> float:
        return self.rear_sprocket / self.front_sprocket

    def overall_ratio(self, gear: int) -> float:
        return self.primary * self.gears[gear - 1] * self.final


@dataclass(frozen=True)
class Ecu:
    protocol: str
    kmh_per_speed_count: float


@dataclass(frozen=True)
class Protocol:
    """How a wire protocol quantizes values. Mirrors firmware/src/core/serial/."""

    rpm_per_count: int
    max_rpm_count: int


PROTOCOLS = {
    "yamaha5": Protocol(rpm_per_count=50, max_rpm_count=255),
}


@dataclass(frozen=True)
class BikeSpec:
    name: str
    drivetrain: Drivetrain
    ecu: Ecu

    @property
    def protocol(self) -> Protocol:
        return PROTOCOLS[self.ecu.protocol]


@dataclass(frozen=True)
class Engine:
    idle_rpm: float
    limiter_rpm: float
    torque_curve: list[list[float]]
    engine_braking_nm: float
    engine_braking_nm_per_krpm: float
    free_rev_tau_s: float


@dataclass(frozen=True)
class Body:
    mass_kg: float
    drag_area_m2: float
    rolling_coefficient: float


@dataclass(frozen=True)
class Coolant:
    start_c: float
    cruise_c: float
    full_throttle_rise_c: float
    stopped_rise_c: float
    tau_s: float


@dataclass(frozen=True)
class Fuel:
    tank_l: float
    start_l: float
    l_per_rev: float


@dataclass(frozen=True)
class Sensors:
    rpm_noise: float
    speed_noise_kmh: float
    gear_sensor: bool


@dataclass(frozen=True)
class RiderHabits:
    launch_rpm: list[float]
    upshift_rpm: list[float]
    downshift_rpm: float
    cruise_min_rpm: float
    clutch_in_rpm: float
    upshift_s: float
    downshift_s: float
    lever_click_s: float
    stop_brake_ms2: float
    slow_down_brake_ms2: float


@dataclass(frozen=True)
class SimSpec:
    engine: Engine
    body: Body
    coolant: Coolant
    fuel: Fuel
    sensors: Sensors
    rider: RiderHabits


def available() -> list[str]:
    return sorted(p.name for p in BIKES_DIR.iterdir() if (p / "bike.zon").is_file())


def load_bike(name: str) -> BikeSpec:
    path = BIKES_DIR / name / "bike.zon"
    raw = zon.load(path)
    try:
        spec = BikeSpec(
            name=raw["name"],
            drivetrain=Drivetrain(**raw["drivetrain"]),
            ecu=Ecu(**raw["ecu"]),
        )
    except (KeyError, TypeError) as e:
        raise ValueError(f"{path}: {e}") from None
    if spec.ecu.protocol not in PROTOCOLS:
        raise ValueError(f"{path}: unknown protocol {spec.ecu.protocol!r}")
    return spec


def load_sim(name: str) -> SimSpec:
    path = BIKES_DIR / name / "sim.zon"
    raw = zon.load(path)
    try:
        return SimSpec(
            engine=Engine(**raw["engine"]),
            body=Body(**raw["body"]),
            coolant=Coolant(**raw["coolant"]),
            fuel=Fuel(**raw["fuel"]),
            sensors=Sensors(**raw["sensors"]),
            rider=RiderHabits(**raw["rider"]),
        )
    except (KeyError, TypeError) as e:
        raise ValueError(f"{path}: {e}") from None
