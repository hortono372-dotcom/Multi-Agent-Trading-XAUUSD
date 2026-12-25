"""CLI and Python API for Agent 7: Offline QA / Backtest Agent."""

from __future__ import annotations

import argparse
import json
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from .metrics import compute_period_metrics
from .models import AuditEntry, QAConfig, QAReport, TradeRecord
from .parsers import load_audit_csv, load_sweep_json, load_trades_csv
from .report import render_json_report, render_markdown_report
from .validation import (
    build_verdict,
    check_risk_compliance,
    evaluate_parameter_sensitivity,
    run_cost_stress_tests,
    split_in_out_sample,
    summarize_audit_log,
)


def evaluate_strategy(
    trades: list[TradeRecord],
    config: QAConfig | None = None,
    audit_entries: list[AuditEntry] | None = None,
    sweeps: dict[str, list[dict[str, Any]]] | None = None,
) -> QAReport:
    """Run the full offline QA / validation suite on closed trades and optional logs."""
    cfg = config or QAConfig()
    full_metrics = compute_period_metrics(trades, cfg.initial_balance, label="full")

    if len(trades) >= 2 and 0.0 < cfg.oos_fraction < 1.0:
        is_trades, oos_trades = split_in_out_sample(trades, cfg.oos_fraction)
        in_sample = compute_period_metrics(is_trades, cfg.initial_balance, label="in_sample")
        out_of_sample = compute_period_metrics(oos_trades, cfg.initial_balance, label="out_of_sample")
    else:
        in_sample = None
        out_of_sample = None

    compliance = check_risk_compliance(trades, cfg)
    stress_results = run_cost_stress_tests(trades, cfg)
    sensitivity_results = evaluate_parameter_sensitivity(sweeps) if sweeps else []
    audit_summary = summarize_audit_log(audit_entries) if audit_entries is not None else None
    verdict = build_verdict(
        cfg,
        full_metrics,
        out_of_sample,
        compliance,
        stress_results,
        sensitivity_results,
    )

    return QAReport(
        generated_at=datetime.now(timezone.utc).isoformat(timespec="seconds"),
        config=cfg,
        full_metrics=full_metrics,
        in_sample_metrics=in_sample,
        out_of_sample_metrics=out_of_sample,
        compliance=compliance,
        stress_results=stress_results,
        sensitivity_results=sensitivity_results,
        audit_summary=audit_summary,
        verdict=verdict,
    )


def _build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        description="Offline QA / Backtest Agent for Multi-Agent-Trading-XAUUSD (never places trades)."
    )
    p.add_argument("--trades", required=True, help="Path to closed trades CSV/TSV export.")
    p.add_argument("--audit-log", help="Optional path to AuditLogger.mqh CSV output.")
    p.add_argument("--sweep", help="Optional path to parameter sweep JSON file.")
    p.add_argument(
        "--config",
        default="config/defaults.json",
        help="Path to defaults JSON (default: config/defaults.json).",
    )
    p.add_argument("--balance", type=float, help="Override initial account balance.")
    p.add_argument("--oos-fraction", type=float, default=0.30, help="Out-of-sample split ratio.")
    p.add_argument("--output-md", help="Write Markdown report to this path.")
    p.add_argument("--output-json", help="Write JSON report to this path.")
    return p


def main(argv: list[str] | None = None) -> int:
    args = _build_parser().parse_args(argv)
    config_path = Path(args.config)
    if config_path.exists():
        cfg_data = json.loads(config_path.read_text(encoding="utf-8"))
        cfg = QAConfig.from_defaults_dict(cfg_data)
    else:
        cfg = QAConfig()

    if args.balance is not None:
        cfg.initial_balance = args.balance
    cfg.oos_fraction = args.oos_fraction

    trades = load_trades_csv(args.trades)
    audit_entries = load_audit_csv(args.audit_log) if args.audit_log else None
    sweeps = load_sweep_json(args.sweep) if args.sweep else None

    report = evaluate_strategy(trades, cfg, audit_entries=audit_entries, sweeps=sweeps)
    md = render_markdown_report(report)

    if args.output_md:
        Path(args.output_md).write_text(md, encoding="utf-8")
    if args.output_json:
        Path(args.output_json).write_text(render_json_report(report), encoding="utf-8")
    if not args.output_md and not args.output_json:
        print(md)
    else:
        print(f"QA Verdict: {report.verdict.status}")

    return 0 if report.verdict.status in ("PASS", "REVIEW") else 2


if __name__ == "__main__":
    raise SystemExit(main())
