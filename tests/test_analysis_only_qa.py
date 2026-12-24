import math
import unittest
from pathlib import Path


def round_volume_down(raw_volume: float, min_volume: float, max_volume: float, step: float) -> float:
    """Mirror the EA's safe volume-step rounding policy (not broker P/L sizing)."""
    if step <= 0 or min_volume <= 0 or max_volume < min_volume or raw_volume <= 0:
        return 0.0
    volume = math.floor(raw_volume / step + 1e-9) * step
    if volume < min_volume:
        return 0.0
    return min(volume, max_volume)


class RiskSizingTests(unittest.TestCase):
    def test_rounds_down_to_step(self):
        self.assertAlmostEqual(round_volume_down(0.127, 0.01, 50, 0.01), 0.12)

    def test_never_forces_minimum_when_budget_too_small(self):
        self.assertEqual(round_volume_down(0.009, 0.01, 50, 0.01), 0.0)

    def test_caps_at_symbol_maximum(self):
        self.assertEqual(round_volume_down(100, 0.01, 2, 0.01), 2)

    def test_invalid_step_fails_closed(self):
        self.assertEqual(round_volume_down(1, 0.01, 10, 0), 0.0)

    def test_analysis_only_branch_exists_before_trade_send(self):
        source = Path("mt5/Experts/XAUUSD_MultiAgent_Scalper.mq5").read_text()
        guard = source.index('if(InpAnalysisOnly)')
        signal_log = source.index('ANALYSIS ONLY | signal=')
        order_send = source.index('bool sent = buySignal')
        self.assertLess(guard, signal_log)
        self.assertLess(signal_log, order_send)
        branch = source[guard:order_send]
        self.assertIn("return;", branch)
        self.assertIn("No order sent.", branch)


if __name__ == "__main__":
    unittest.main()
