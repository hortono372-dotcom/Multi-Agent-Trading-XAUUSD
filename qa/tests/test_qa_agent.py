"""Unit tests for the offline QA / Backtest Agent."""

from __future__ import annotations

import json
from datetime import datetime, timedelta
from pathlib import Path

import pytest

from qa.metrics import compute_max_drawdown, compute_period_metrics
from qa.models import QAConfig, TradeRecord
from qa.parsers import load_audit_csv, load_trades_csv
from qa.qa_agent import evaluate_strategy, main as qa_main
from qa.report import render_json_report, render_markdown_report
from qa.validation import (
    check_risk_compliance,
    evaluate_parameter_sensitivity,
    run_cost_stress_tests,
    split_in_out_sample,
)


def _make_trades(count: int = 40, win_every: int = 2) -> list[TradeRecord]:
    """Create deterministic, compliant XAUUSD trades spanning multiple days."""
    base = datetime(2026, 1, 5, 8, 0, 0)
    trades: list[TradeRecord] = []
    for i in range(count):
        day_offset = i // 2
        hour_offset = (i % 2) * 3
        entry_t = base + timedelta(days=day_offset, hours=hour_offset)
        exit_t = entry_t + timedelta(minutes=25)
        is_win = (i % win_every == 0)
        side = "BUY" if i % 2 == 0 else "SELL"
        entry_p = 2650.00
        sl_dist = 2.00
        if side == "BUY":
            sl = entry_p - sl_dist
            tp = entry_p + sl_dist * 1.5
            exit_p = tp if is_win else sl
        else:
            sl = entry_p + sl_dist
            tp = entry_p - sl_dist * 1.5
            exit_p = tp if is_win else sl
        profit = 30.0 if is_win else -20.0
        trades.append(
            TradeRecord(
                ticket=str(1000 + i),
                symbol="XAUUSD",
                side=side,
                volume=0.10,
                entry_time=entry_t,
                exit_time=exit_t,
                entry_price=entry_p,
                exit_price=exit_p,
                profit=profit,
                commission=-0.70,
                swap=0.0,
                stop_loss=sl,
                take_profit=tp,
                risk_cash=20.0,
            )
        )
    return trades


def test_metrics_and_drawdown_empty() -> None:
    m = compute_period_metrics([], 1000.0, "empty")
    assert m.total_trades == 0
    assert m.profit_factor is None
    assert m.max_drawdown_percent == 0.0
    assert compute_max_drawdown([], 1000.0) == (0.0, 0.0)


def test_metrics_calculation() -> None:
    trades = _make_trades(count=40, win_every=2)
    m = compute_period_metrics(trades, initial_balance=1000.0)
    assert m.total_trades == 40
    assert m.wins == 20
    assert m.losses == 20
    assert m.win_rate == pytest.approx(0.5)
    assert m.net_profit == pytest.approx(20 * 29.30 - 20 * 20.70)
    assert m.profit_factor == pytest.approx((20 * 29.30) / (20 * 20.70))
    assert m.expectancy_cash > 0
    assert m.expectancy_r is not None and m.expectancy_r > 0
    assert m.max_drawdown_cash > 0
    assert m.max_consecutive_wins == 1
    assert m.max_consecutive_losses == 1
    assert m.long_trades == 20 and m.short_trades == 20


def test_oos_split_chronological() -> None:
    trades = _make_trades(count=20)
    is_part, oos_part = split_in_out_sample(trades, 0.30)
    assert len(is_part) == 14
    assert len(oos_part) == 6
    assert max(t.exit_time for t in is_part) <= min(t.exit_time for t in oos_part)


def test_compliance_passes_clean_trades() -> None:
    cfg = QAConfig(initial_balance=1000.0)
    summary = check_risk_compliance(_make_trades(count=20), cfg)
    assert summary.compliant is True
    assert summary.max_observed_concurrent == 1
    assert summary.concurrency_violations == 0
    assert summary.daily_trade_cap_violations == 0
    assert summary.missing_sl_trades == 0
    assert summary.missing_tp_trades == 0
    assert summary.oversized_risk_trades == 0


def test_compliance_detects_violations() -> None:
    t1 = TradeRecord(
        ticket="1",
        symbol="XAUUSD",
        side="BUY",
        volume=0.50,
        entry_time=datetime(2026, 2, 1, 9, 0),
        exit_time=datetime(2026, 2, 1, 10, 0),
        entry_price=2650.0,
        exit_price=2648.0,
        profit=-100.0,
        stop_loss=None,
        take_profit=None,
        risk_cash=100.0,
    )
    t2 = TradeRecord(
        ticket="2",
        symbol="XAUUSD",
        side="SELL",
        volume=0.10,
        entry_time=datetime(2026, 2, 1, 9, 30),  # overlaps t1
        exit_time=datetime(2026, 2, 1, 10, 30),
        entry_price=2649.0,
        exit_price=2651.0,
        profit=-20.0,
        stop_loss=2651.0,
        take_profit=2646.0,
        risk_cash=20.0,
    )
    summary = check_risk_compliance([t1, t2], QAConfig(initial_balance=1000.0))
    assert summary.compliant is False
    assert summary.concurrency_violations == 1
    assert summary.missing_sl_trades == 1
    assert summary.missing_tp_trades == 1
    assert summary.oversized_risk_trades == 1
    assert len(summary.daily_loss_breach_days) == 1


def test_stress_testing_reduces_profit() -> None:
    trades = _make_trades(count=40, win_every=2)
    cfg = QAConfig(initial_balance=1000.0)
    results = run_cost_stress_tests(trades, cfg)
    assert len(results) == 3
    assert results[0].total_extra_cost < results[1].total_extra_cost < results[2].total_extra_cost
    assert results[0].adjusted_net_profit > results[1].adjusted_net_profit > results[2].adjusted_net_profit


def test_sensitivity_analysis() -> None:
    robust_sweeps = {
        "stop_atr_multiplier": [
            {"value": 1.25, "net_profit": 110.0, "profit_factor": 1.28},
            {"value": 1.50, "net_profit": 140.0, "profit_factor": 1.35},
            {"value": 1.75, "net_profit": 120.0, "profit_factor": 1.30},
            {"value": 2.00, "net_profit": 90.0, "profit_factor": 1.22},
        ]
    }
    res = evaluate_parameter_sensitivity(robust_sweeps)
    assert len(res) == 1
    assert res[0].robust is True

    fragile_sweeps = {
        "min_adx": [
            {"value": 15, "net_profit": -50.0, "profit_factor": 0.85},
            {"value": 18, "net_profit": 200.0, "profit_factor": 2.50},
            {"value": 21, "net_profit": -30.0, "profit_factor": 0.90},
            {"value": 24, "net_profit": -10.0, "profit_factor": 0.95},
        ]
    }
    res2 = evaluate_parameter_sensitivity(fragile_sweeps)
    assert res2[0].robust is False


def test_evaluate_strategy_and_reports(tmp_path: Path) -> None:
    trades_csv = tmp_path / "trades.csv"
    header = "ticket,symbol,side,volume,entry_time,exit_time,entry_price,exit_price,profit,commission,swap,sl,tp,risk_cash\n"
    rows = []
    for t in _make_trades(count=40):
        rows.append(
            f"{t.ticket},{t.symbol},{t.side},{t.volume},{t.entry_time:%Y-%m-%d %H:%M:%S},"
            f"{t.exit_time:%Y-%m-%d %H:%M:%S},{t.entry_price},{t.exit_price},"
            f"{t.profit},{t.commission},{t.swap},{t.stop_loss},{t.take_profit},{t.risk_cash}"
        )
    trades_csv.write_text(header + "\n".join(rows) + "\n", encoding="utf-8")

    audit_csv = tmp_path / "audit.csv"
    audit_csv.write_text(
        "timestamp,stage,status,symbol,magic,direction,volume,price,sl,tp,spread_points,atr,adx,rsi,slippage_points,retcode,reason\n"
        "2026-01-05 08:00:00,RISK,VETO,XAUUSD,26012201,0,0.0,0,0,0,95.0,1.2,0,0,0,0,Absolute spread veto\n"
        "2026-01-05 08:05:00,EXECUTION,EXECUTED,XAUUSD,26012201,1,0.10,2650.0,2648.0,2653.0,25.0,1.3,22.0,58.0,2.5,10009,Accepted rc=10009\n",
        encoding="utf-8",
    )

    sweep_json = tmp_path / "sweep.json"
    sweep_json.write_text(
        json.dumps(
            {
                "take_profit_r": [
                    {"value": 1.25, "net_profit": 100, "profit_factor": 1.25},
                    {"value": 1.50, "net_profit": 150, "profit_factor": 1.38},
                    {"value": 1.75, "net_profit": 130, "profit_factor": 1.31},
                ]
            }
        ),
        encoding="utf-8",
    )

    out_md = tmp_path / "report.md"
    out_json = tmp_path / "report.json"

    rc = qa_main(
        [
            "--trades",
            str(trades_csv),
            "--audit-log",
            str(audit_csv),
            "--sweep",
            str(sweep_json),
            "--output-md",
            str(out_md),
            "--output-json",
            str(out_json),
        ]
    )
    assert rc == 0
    md_text = out_md.read_text(encoding="utf-8")
    assert "PASS" in md_text or "REVIEW" in md_text
    assert "Absolute spread veto" in md_text

    parsed = json.loads(out_json.read_text(encoding="utf-8"))
    assert parsed["full_metrics"]["total_trades"] == 40
    assert parsed["audit_summary"]["total_records"] == 2
    assert parsed["audit_summary"]["avg_slippage_points"] == 2.5

    # Ensure programmatic API matches.
    loaded_trades = load_trades_csv(trades_csv)
    loaded_audit = load_audit_csv(audit_csv)
    rep = evaluate_strategy(loaded_trades, QAConfig(), audit_entries=loaded_audit)
    assert "Performance Overview" in render_markdown_report(rep)
    assert '"verdict"' in render_json_report(rep)
