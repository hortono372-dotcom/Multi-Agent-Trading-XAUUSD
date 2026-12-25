"""Static integrity tests for all MQL5 agent modules and EA entry point.

Note: Linux cloud environments do not include MetaEditor. These tests catch
structural syntax issues, broken includes, missing include guards, config drift,
unsafe risk patterns, and CSV schema mismatches with the offline QA Agent.
"""

from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MT5_ROOT = ROOT / "mt5"
INCLUDE_DIR = MT5_ROOT / "Include" / "Agents"
EA_FILE = MT5_ROOT / "Experts" / "XAUUSD_MultiAgent_Scalper.mq5"

EXPECTED_HEADERS = [
    "AgentTypes.mqh",
    "AuditLogger.mqh",
    "MarketRegimeAgent.mqh",
    "SignalAgent.mqh",
    "RiskManagementAgent.mqh",
    "ExecutionAgent.mqh",
    "PositionProtectionAgent.mqh",
    "SupervisorAgent.mqh",
]


def _strip_comments_and_strings(source: str) -> str:
    """Strip C/MQL5 comments and string/char literals for bracket balancing."""
    pattern = re.compile(
        r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'',
        re.DOTALL,
    )
    return pattern.sub("", source)


def _check_balanced_delimiters(text: str, filename: str) -> None:
    cleaned = _strip_comments_and_strings(text)
    pairs = {"{": "}", "(": ")", "[": "]"}
    closing = {v: k for k, v in pairs.items()}
    stack: list[str] = []
    for idx, ch in enumerate(cleaned):
        if ch in pairs:
            stack.append(ch)
        elif ch in closing:
            assert stack and stack[-1] == closing[ch], (
                f"{filename}: unbalanced delimiter '{ch}' at offset {idx}"
            )
            stack.pop()
    assert not stack, f"{filename}: unclosed delimiters remaining: {stack}"


def test_all_agent_files_exist() -> None:
    assert EA_FILE.exists()
    for name in EXPECTED_HEADERS:
        path = INCLUDE_DIR / name
        assert path.exists(), f"Missing agent module: {path}"


def test_mql5_delimiters_and_guards() -> None:
    for name in EXPECTED_HEADERS:
        path = INCLUDE_DIR / name
        src = path.read_text(encoding="utf-8")
        _check_balanced_delimiters(src, name)
        assert "#ifndef " in src and "#define " in src and "#endif" in src, (
            f"{name}: missing include guard"
        )

    ea_src = EA_FILE.read_text(encoding="utf-8")
    _check_balanced_delimiters(ea_src, EA_FILE.name)
    for required_fn in ("int OnInit()", "void OnDeinit(", "void OnTick()", "void OnTradeTransaction("):
        assert required_fn in ea_src, f"EA missing lifecycle handler: {required_fn}"


def test_mql5_includes_resolve() -> None:
    files = [EA_FILE, *(INCLUDE_DIR / name for name in EXPECTED_HEADERS)]
    for path in files:
        src = path.read_text(encoding="utf-8")
        for match in re.finditer(r'#include\s+"([^"]+)"', src):
            rel = match.group(1)
            assert (path.parent / rel).exists(), f"{path.name}: broken local include '{rel}'"
        for match in re.finditer(r"#include\s+<Agents/([^>]+)>", src):
            hdr = match.group(1)
            assert (INCLUDE_DIR / hdr).exists(), f"{path.name}: broken <Agents/{hdr}> include"


def test_no_unsafe_zeromemory_on_string_structs() -> None:
    for path in (INCLUDE_DIR / name for name in EXPECTED_HEADERS):
        src = path.read_text(encoding="utf-8")
        assert "ZeroMemory(" not in src, (
            f"{path.name}: avoid ZeroMemory on structs that may contain strings in MQL5"
        )


def test_safety_invariants_and_no_duplicate_classes() -> None:
    seen_classes: dict[str, str] = {}
    for name in EXPECTED_HEADERS:
        src = (INCLUDE_DIR / name).read_text(encoding="utf-8")
        for cls in re.findall(r"^\s*class\s+([A-Za-z_][A-Za-z0-9_]*)", src, re.MULTILINE):
            assert cls not in seen_classes, (
                f"Duplicate class {cls} in {name} and {seen_classes[cls]}"
            )
            seen_classes[cls] = name

        # Ensure no martingale/grid multiplier logic crept in.
        code_only = _strip_comments_and_strings(src).lower()
        assert "martingale" not in code_only
        assert "lot_multiplier" not in code_only
        assert "grid_step" not in code_only

    assert seen_classes == {
        "CAuditLogger": "AuditLogger.mqh",
        "CMarketRegimeAgent": "MarketRegimeAgent.mqh",
        "CSignalAgent": "SignalAgent.mqh",
        "CRiskManagementAgent": "RiskManagementAgent.mqh",
        "CExecutionAgent": "ExecutionAgent.mqh",
        "CPositionProtectionAgent": "PositionProtectionAgent.mqh",
        "CSupervisorAgent": "SupervisorAgent.mqh",
    }

    types_src = (INCLUDE_DIR / "AgentTypes.mqh").read_text(encoding="utf-8")
    assert "cfg.riskPercent > 2.0" in types_src


def test_defaults_json_aligned_with_ea_inputs() -> None:
    defaults = json.loads((ROOT / "config" / "defaults.json").read_text(encoding="utf-8"))
    ea_src = EA_FILE.read_text(encoding="utf-8")

    mapping = {
        "risk_percent_per_trade": "InpRiskPercent",
        "daily_loss_limit_percent": "InpDailyLossLimitPct",
        "max_positions": "InpMaxPositions",
        "max_trades_per_day": "InpMaxTradesPerDay",
        "ema_regime_fast": "InpEmaRegimeFast",
        "ema_regime_slow": "InpEmaRegimeSlow",
        "adx_period": "InpAdxPeriod",
        "min_adx": "InpMinADX",
        "ema_pullback": "InpEmaPullback",
        "rsi_period": "InpRsiPeriod",
        "rsi_long_min": "InpRsiLongMin",
        "rsi_long_max": "InpRsiLongMax",
        "rsi_short_min": "InpRsiShortMin",
        "rsi_short_max": "InpRsiShortMax",
        "atr_period": "InpAtrPeriod",
        "min_body_atr": "InpMinBodyATR",
        "stop_atr_multiplier": "InpStopATRMultiplier",
        "take_profit_r": "InpTakeProfitR",
        "max_spread_points": "InpMaxSpreadPoints",
        "max_spread_atr_percent": "InpMaxSpreadATRPercent",
        "session_start_server_hour": "InpSessionStartHour",
        "session_end_server_hour": "InpSessionEndHour",
        "max_tick_age_seconds": "InpMaxTickAgeSeconds",
        "deviation_points": "InpDeviationPoints",
        "max_free_margin_percent": "InpMaxFreeMarginPercent",
        "use_order_check": "InpUseOrderCheck",
        "use_break_even": "InpUseBreakEven",
        "break_even_trigger_r": "InpBreakEvenTriggerR",
        "break_even_offset_points": "InpBreakEvenOffsetPoints",
        "protection_cooldown_seconds": "InpProtectionCooldownSec",
        "emergency_retry_cooldown_seconds": "InpEmergencyRetryCooldownSec",
        "max_bar_age_multiplier": "InpMaxBarAgeMultiplier",
        "enable_verbose_logs": "InpEnableVerboseLogs",
        "enable_csv_audit": "InpEnableCsvAudit",
        "csv_use_common_files": "InpCsvUseCommonFiles",
        "magic_number": "InpMagic",
    }

    for json_key, input_name in mapping.items():
        match = re.search(rf"input\s+\w+\s+{input_name}\s*=\s*([^;]+);", ea_src)
        assert match, f"Missing EA input {input_name} for config key {json_key}"
        raw_val = match.group(1).strip()
        expected = defaults[json_key]
        if isinstance(expected, bool):
            assert (raw_val == "true") == expected, f"{input_name} mismatch: {raw_val} vs {expected}"
        elif isinstance(expected, int):
            assert int(raw_val) == expected, f"{input_name} mismatch: {raw_val} vs {expected}"
        else:
            assert float(raw_val) == float(expected), f"{input_name} mismatch: {raw_val} vs {expected}"


def test_audit_csv_schema_matches_qa_parser() -> None:
    audit_src = (INCLUDE_DIR / "AuditLogger.mqh").read_text(encoding="utf-8")
    parser_src = (ROOT / "qa" / "parsers.py").read_text(encoding="utf-8")
    expected_cols = [
        "timestamp",
        "stage",
        "status",
        "symbol",
        "magic",
        "direction",
        "volume",
        "price",
        "sl",
        "tp",
        "spread_points",
        "atr",
        "adx",
        "rsi",
        "slippage_points",
        "retcode",
        "reason",
    ]
    for col in expected_cols:
        assert col in audit_src, f"AuditLogger.mqh missing CSV column '{col}'"
        assert f'"{col}"' in parser_src, f"qa/parsers.py missing CSV column '{col}'"
