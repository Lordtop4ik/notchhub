import ctypes
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

from measure_power import CounterItem, CounterValue, Linux, Windows, busiest_engine, measure


class MeasurementTest(unittest.TestCase):
    def test_linux_units_and_charge_state(self):
        monitor = Linux.__new__(Linux)
        with tempfile.TemporaryDirectory() as directory:
            pack = Path(directory)
            monitor.packs = [pack]
            (pack / "status").write_text("Discharging")
            (pack / "energy_now").write_text("49000000")
            (pack / "voltage_now").write_text("12000000")
            (pack / "current_now").write_text("-500000")
            self.assertEqual(monitor.battery(), (6.0, 49.0))
            (pack / "power_now").write_text("7250000")
            self.assertEqual(monitor.battery(), (7.25, 49.0))
            (pack / "status").write_text("Charging")
            self.assertEqual(monitor.battery(), (None, None))

    def test_windows_rate_and_remaining_capacity(self):
        def supply(_, __, ___, address, size):
            self.assertEqual(size, 32)
            data = ctypes.cast(address, ctypes.POINTER(ctypes.c_ubyte * size)).contents
            data[:4] = (0, 1, 0, 1)
            data[12:16] = (34500).to_bytes(4, "little")
            data[16:20] = (-7400).to_bytes(4, "little", signed=True)
            return 0

        monitor = Windows.__new__(Windows)
        monitor.power = Mock(CallNtPowerInformation=supply)
        self.assertEqual(monitor.battery(), (7.4, 34.5))

    def test_gpu_engine_totals(self):
        samples = [CounterItem(f"pid_{pid}_luid_0_phys_0_eng_{engine}", CounterValue(status, value))
                   for pid, engine, status, value in [(18, 0, 0, 20), (22, 0, 1, 35),
                                                       (18, 1, 0, 9), (24, 1, 7, 100)]]
        self.assertEqual(busiest_engine(samples), 55)
        self.assertIsNone(busiest_engine([]))

    def test_capacity_fallback_requires_uninterrupted_discharge(self):
        for end, expected in [(49.0, 6.0), (None, None), (50.0, None)]:
            with self.subTest(end=end):
                monitor = Mock()
                monitor.process.return_value = (None, None, None)
                monitor.system.side_effect = [(120, 90), (200, 150)]
                monitor.gpu.return_value = None
                monitor.battery.side_effect = [(None, 50.0), (None, end)]
                with patch("time.monotonic", side_effect=[0, 0, 600, 600]), patch("time.sleep"):
                    result = measure(monitor, 600, 600)
                self.assertEqual(result["battery_w"], expected)
                self.assertEqual(result["system_cpu_pct"], 25)


if __name__ == "__main__":
    unittest.main()
