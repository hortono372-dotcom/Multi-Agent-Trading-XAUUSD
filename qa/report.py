"""Markdown and JSON report formatting for the offline QA / Backtest Agent."""

from __future__ import annotations

import json

from .models import PeriodMetrics, QAReport


def _fmt_opt(value: float | None, decimals: int = 2, prefix: str = "", suffix: str = "") -> str:
    if value is None:
        return "n/a"
    return f"{prefix}{value:.{decimals}f}{suffix}"


def _metrics_row(m: PeriodMetrics) -> str:
    return (
        f"| {m.label} | {m.total_trades} | {m.win_rate * 100:.1f}% | "
        f"${m.net_profit:.2f} | {_fmt_opt(m.profit_factor)} | "
        f"${m.expectancy_cash:.2f} | {m.max_drawdown_percent:.2f}% | "
        f"{_fmt_opt(m.payoff_ratio)} | {m.max_consecutive_losses} |"
    )


def render_markdown_report(report: QAReport) -> str:
    """Render a concise, human-readable Markdown QA report."""
    lines: list[str] = [
        "# Multi-Agent XAUUSD — Offline QA / Backtest Report",
        "",
        f"- **Generated:** `{report.generated_at}`",
        f"- **Verdict:** **`{report.verdict.status}`**",
        f"- **Initial balance:** `${report.config.initial_balance:.2f}`",
        f"- **Nominal risk cap:** `{report.config.risk_percent_per_trade:.2f}%` / daily loss limit `{report.config.daily_loss_limit_percent:.2f}%`",
        "",
        "## Verdict Summary",
    ]

    for reason in report.verdict.reasons:
        lines.append(f"- {reason}")
    if report.verdict.warnings:
        lines.append("")
        lines.append("### Warnings & Caveats")
        for w in report.verdict.warnings:
            lines.append(f"- {w}")

    lines.extend([
        "",
        "## Performance Overview",
        "",
        "| Segment | Trades | Win Rate | Net Profit | Profit Factor | Expectancy | Max DD % | Payoff | Max Loss Streak |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|",
        _metrics_row(report.full_metrics),
    ])
    if report.in_sample_metrics is not None:
        lines.append(_metrics_row(report.in_sample_metrics))
    if report.out_of_sample_metrics is not None:
        lines.append(_metrics_row(report.out_of_sample_metrics))

    c = report.compliance
    lines.extend([
        "",
        "## Risk-Contract Compliance",
        "",
        f"- Compliant: **{'YES' if c.compliant else 'NO'}**",
        f"- Max concurrent positions: `{c.max_observed_concurrent}` (violations: `{c.concurrency_violations}`)",
        f"- Max trades in a day: `{c.max_observed_trades_in_day}` (violations: `{c.daily_trade_cap_violations}`)",
        f"- Daily loss breach days: `{len(c.daily_loss_breach_days)}`",
        f"- Missing SL/TP trades: `{c.missing_sl_trades}` / `{c.missing_tp_trades}`",
        f"- Oversized risk trades: `{c.oversized_risk_trades}`",
    ])

    if report.stress_results:
        lines.extend([
            "",
            "## Cost Stress Testing",
            "",
            "| Scenario | Extra Cost | Adj Net Profit | Adj PF | Adj Expectancy | Adj Max DD % | Survives |",
            "|---|---:|---:|---:|---:|---:|---|",
        ])
        for s in report.stress_results:
            lines.append(
                f"| {s.scenario} | ${s.total_extra_cost:.2f} | ${s.adjusted_net_profit:.2f} | "
                f"{_fmt_opt(s.adjusted_profit_factor)} | ${s.adjusted_expectancy:.2f} | "
                f"{s.adjusted_max_drawdown_percent:.2f}% | {'YES' if s.survives else 'NO'} |"
            )

    if report.sensitivity_results:
        lines.extend([
            "",
            "## Parameter Sensitivity",
            "",
            "| Parameter | Sets | Profitable | Median PF | Best/Median Ratio | Robust | Notes |",
            "|---|---:|---:|---:|---:|---|---|",
        ])
        for s in report.sensitivity_results:
            lines.append(
                f"| {s.parameter_name} | {s.total_sets} | {s.profitable_sets} ({s.profitable_fraction * 100:.0f}%) | "
                f"{_fmt_opt(s.median_profit_factor)} | {_fmt_opt(s.pf_dispersion_ratio)} | "
                f"{'YES' if s.robust else 'NO'} | {s.notes} |"
            )

    if report.audit_summary is not None:
        a = report.audit_summary
        lines.extend([
            "",
            "## EA Decision Audit Summary",
            "",
            f"- Total logged events: `{a.total_records}`",
            f"- Avg / max spread (pts): `{_fmt_opt(a.avg_spread_points)}` / `{_fmt_opt(a.max_spread_points)}`",
            f"- Avg / max adverse slippage (pts): `{_fmt_opt(a.avg_slippage_points)}` / `{_fmt_opt(a.max_adverse_slippage_points)}`",
            f"- Retcodes: `{a.retcode_counts}`",
        ])
        if a.top_veto_reasons:
            lines.append("")
            lines.append("### Top Veto / Error Reasons")
            for reason, count in a.top_veto_reasons:
                lines.append(f"- `{count}×` {reason}")

    return "\n".join(lines) + "\n"


def render_json_report(report: QAReport) -> str:
    """Serialize a QAReport to formatted JSON."""
    return json.dumps(report.to_dict(), indent=2, default=str) + "\n"
