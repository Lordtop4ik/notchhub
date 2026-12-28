#!/usr/bin/env python3
"""Measure a running build or the baseline. Writes one aggregate JSON line per run."""
import argparse
import ctypes as c
import json
import os
from pathlib import Path
import platform
import re
from statistics import mean
import sys
import time


def number(path):
    try:
        return int(path.read_text().strip())
    except (OSError, ValueError):
        return None


class Linux:
    def __init__(self, pid):
        self.pid = pid
        self.hz = os.sysconf("SC_CLK_TCK")
        self.page = os.sysconf("SC_PAGE_SIZE")
        self.gpus = list(Path("/sys/class/drm").glob("card[0-9]*/device/gpu_busy_percent"))
        self.packs = []
        for device in Path("/sys/class/power_supply").glob("*"):
            try:
                if (device / "type").read_text().strip() == "Battery":
                    self.packs.append(device)
            except OSError:
                continue

    def process(self):
        if not self.pid:
            return None, None, None
        values = Path(f"/proc/{self.pid}/stat").read_text().rsplit(")", 1)[1].split()
        if values[0] == "Z":
            raise RuntimeError("The monitored process exited")
        # utime, stime and waited-for children (including legacy command line tools).
        seconds = sum(map(int, values[11:15])) / self.hz
        return seconds, int(values[21]) * self.page / 2**20, values[19]

    def system(self):
        times = list(map(int, Path("/proc/stat").read_text().splitlines()[0].split()[1:9]))
        return sum(times), times[3] + times[4]

    def battery(self):
        watts = []
        energy = []
        for pack in self.packs:
            try:
                status = (pack / "status").read_text().strip()
            except OSError:
                return None, None
            energy.append(number(pack / "energy_now"))
            if status == "Not charging" or status == "Full":
                continue
            if status != "Discharging":
                return None, None
            power = number(pack / "power_now")
            if power is None:
                current = number(pack / "current_now")
                voltage = number(pack / "voltage_now")
                if current is not None and voltage is not None:
                    power = current * voltage / 1e6
            watts.append(abs(power) / 1e6 if power else None)
        if not watts:
            return None, None
        # power_now is in µW. energy_now is in µWh, unlike charge_now (µAh).
        return (sum(watts) if None not in watts else None,
                sum(energy) / 1e6 if None not in energy else None)

    def gpu(self):
        samples = [number(path) for path in self.gpus]
        return max((s for s in samples if s is not None and 0 <= s <= 100), default=None)


class CounterValue(c.Structure):
    _fields_ = [("status", c.c_uint32), ("value", c.c_double)]


class CounterItem(c.Structure):
    _fields_ = [("name", c.c_wchar_p), ("counter", CounterValue)]


def busiest_engine(items):
    # PDH splits each GPU engine into per-process instances. Sum contributions
    # to the same hardware engine before taking the busiest one system-wide.
    engines = {}
    for item in items:
        if not item.name or item.counter.status not in (0, 1):
            continue
        key = re.sub(r"^pid_\d+_", "", item.name.lower()).split("#")[0]
        if 0 <= item.counter.value <= 100:
            engines[key] = engines.get(key, 0) + item.counter.value
    return min(100, max(engines.values())) if engines else None


class WindowsGpu:
    def __init__(self):
        self.query = c.c_void_p()
        self.counter = c.c_void_p()
        self.pdh = c.WinDLL("pdh")
        name = c.c_wchar_p(r"\GPU Engine(*)\Utilization Percentage")
        if (self.pdh.PdhOpenQueryW(None, 0, c.byref(self.query)) or
                self.pdh.PdhAddEnglishCounterW(self.query, name, 0, c.byref(self.counter)) or
                self.pdh.PdhCollectQueryData(self.query)):
            self.close()

    def sample(self):
        if not self.query or self.pdh.PdhCollectQueryData(self.query):
            return None
        size, count = c.c_uint32(), c.c_uint32()
        args = (self.counter, 0x200, c.byref(size), c.byref(count))  # PDH_FMT_DOUBLE
        read = self.pdh.PdhGetFormattedCounterArrayW
        if read(*args, None) & 0xFFFFFFFF != 0x800007D2 or not 0 < size.value <= 16 * 1024**2:
            return None  # The first call should report PDH_MORE_DATA and the required bytes.
        buffer = c.create_string_buffer(size.value)
        if read(*args, buffer) or count.value * c.sizeof(CounterItem) > len(buffer):
            return None
        return busiest_engine((CounterItem * count.value).from_buffer(buffer))

    def close(self):
        if self.query:
            self.pdh.PdhCloseQuery(self.query)
            self.query = None


class Windows:
    def __init__(self, pid):
        self.kernel = c.WinDLL("kernel32", use_last_error=True)
        self.power = c.WinDLL("powrprof")
        self.psapi = c.WinDLL("psapi")
        self.kernel.OpenProcess.restype = c.c_void_p
        self.handle = c.c_void_p(self.kernel.OpenProcess(0x1000 | 0x10, False, pid)) if pid else None
        if pid and not self.handle:
            raise c.WinError(c.get_last_error())
        try:
            self.graphics = WindowsGpu()
        except (OSError, AttributeError):
            self.graphics = None

    def process(self):
        if not self.handle:
            return None, None, None
        created, exited, kernel, user = (c.c_uint64() for _ in range(4))
        # GetProcessTimes leaves the exit FILETIME undefined for a live process.
        status = c.c_uint32()
        if (not self.kernel.GetExitCodeProcess(self.handle, c.byref(status)) or status.value != 259
                or not self.kernel.GetProcessTimes(self.handle, c.byref(created), c.byref(exited),
                                                   c.byref(kernel), c.byref(user))):
            raise RuntimeError("The monitored process exited or is unavailable")
        # PROCESS_MEMORY_COUNTERS starts with two DWORDs followed by eight SIZE_Ts.
        counters = (c.c_size_t * (8 + 8 // c.sizeof(c.c_size_t)))()
        size = c.sizeof(counters)
        if not self.psapi.GetProcessMemoryInfo(self.handle, c.byref(counters), size):
            raise c.WinError(c.get_last_error())
        rss = counters[8 // c.sizeof(c.c_size_t) + 1] / 2**20
        return (kernel.value + user.value) / 1e7, rss, created.value

    def system(self):
        idle, kernel, user = (c.c_uint64() for _ in range(3))
        if not self.kernel.GetSystemTimes(c.byref(idle), c.byref(kernel), c.byref(user)):
            raise c.WinError(c.get_last_error())
        return kernel.value + user.value, idle.value

    def battery(self):
        # SYSTEM_BATTERY_STATE. Rate is a signed LONG in mW when discharging.
        data = (c.c_ubyte * 32)()
        if self.power.CallNtPowerInformation(5, None, 0, c.byref(data), c.sizeof(data)):
            return None, None
        if data[0] or not data[1] or data[2] or not data[3]:
            return None, None
        capacity = c.c_uint32.from_buffer(data, 12).value
        rate = c.c_int32.from_buffer(data, 16).value
        return (-rate / 1000 if -2**31 < rate < 0 else None,
                capacity / 1000 if capacity < 0xFFFFFFFF else None)

    def gpu(self):
        return self.graphics.sample() if self.graphics else None

    def close(self):
        if self.graphics:
            self.graphics.close()
        if self.handle:
            self.kernel.CloseHandle(self.handle)


def measure(monitor, duration, interval):
    start = time.monotonic()
    cpu0, _, identity = monitor.process()
    total0, idle0 = monitor.system()
    samples = {"rss_mib": [], "battery_w": [], "gpu_busy_pct": []}
    remaining = []
    while True:
        cpu, rss, current = monitor.process()
        if current != identity:
            raise RuntimeError("The monitored process was replaced")
        samples["rss_mib"].append(rss)
        watts, energy = monitor.battery()
        samples["battery_w"].append(watts)
        remaining.append(energy)
        samples["gpu_busy_pct"].append(monitor.gpu())
        left = start + duration - time.monotonic()
        if left <= 0:
            break
        time.sleep(min(interval, left))
    total, idle = monitor.system()
    elapsed = time.monotonic() - start
    result = {"seconds": round(elapsed, 2),
              "system_cpu_pct": round(100 * (1 - (idle - idle0) / max(1, total - total0)), 3),
              "process_cpu_pct": round(100 * (cpu - cpu0) / elapsed, 3) if cpu is not None else None}
    for key, values in samples.items():
        result[key] = round(mean(values), 3) if None not in values else None
    result["battery_source"] = "sensor" if result["battery_w"] is not None else None
    if None not in remaining and remaining[0] > remaining[-1]:
        lost = remaining[0] - remaining[-1]
        result["energy_drop_wh"] = round(lost, 6)
        if result["battery_w"] is None:
            result["battery_w"] = round(lost * 3600 / elapsed, 3)
            result["battery_source"] = "capacity_delta"
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pid", type=int, help="Omit for baseline with NotchHub closed")
    parser.add_argument("--label", choices=("baseline", "legacy", "desktop"), required=True)
    parser.add_argument("--scene", choices=("idle", "playing"), required=True)
    for name, value in (("warmup", 60), ("seconds", 600), ("repeats", 3), ("interval", 5)):
        parser.add_argument("--" + name, type=int, default=value)
    args = parser.parse_args()
    if args.warmup < 0 or min(args.seconds, args.repeats, args.interval) <= 0:
        parser.error("Use positive sample times and counts")
    if (args.label == "baseline") != (args.pid is None) or (args.pid is not None and args.pid <= 0):
        parser.error("Specify a positive PID only for legacy or desktop")
    backend = {"linux": Linux, "win32": Windows}.get(sys.platform)
    if backend is None:
        parser.error("Run this measurement on Linux or Windows")
    monitor = backend(args.pid)
    try:
        time.sleep(args.warmup)
        for run in range(1, args.repeats + 1):
            row = measure(monitor, args.seconds, args.interval)
            row.update(label=args.label, scene=args.scene, run=run, os=platform.system())
            print(json.dumps(row, sort_keys=True), flush=True)
    finally:
        if isinstance(monitor, Windows):
            monitor.close()


if __name__ == "__main__":
    main()
