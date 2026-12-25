"""Robustness, out-of-sample, cost-stress, sensitivity, and compliance validation."""

from __future__ import annotations

import statistics
from collections import Counter, defaultdict
from typing import Any

from .metrics import compute_period_metrics
from .models import (
    AuditEntry,
    AuditSummary,
    PeriodMetrics,
    QAConfig,
    RiskComplianceSummary,
    SensitivityResult,
    StressResult,
    TradeRecord,
    ValidationVerdict,
)

DEFAULT_STRESS_SCENARIOS: tuple[tuple[str, float, float, float], ...] = (
    ("Mild (+10pt spread, $3/lot comm, 5pt slip/side)", 10.0, 3.0, 5.0),
    ("Moderate (+20pt spread, $7/lot comm, 10pt slip/side)", 20.0, 7.0, 10.0),
    ("Severe (+40pt spread, $10/lot comm, 20pt slip/side)", 40.0, 10.0, 20.0),
)


def split_in_out_sample(
    trades: list[TradeRecord], oos_fraction: float
) -> tuple[list[TradeRecord], list[TradeRecord]]:
    """Chronologically split trades into (in_sample, out_of_sample)."""
    if not trades or oos_fraction <= 0.0 or oos_fraction >= 1.0:
        return list(trades), []
    ordered = sorted(trades, key=lambda t: (t.exit_time, t.entry_time, t.ticket))
    split_idx = int(round(len(ordered) * (1.0 - oos_fraction)))
    split_idx = max(1, min(len(ordered) - 1, split_idx)) if len(ordered) >= 2 else len(ordered)
    return ordered[:split_idx], ordered[split_idx:]


def check_risk_compliance(
    trades: list[TradeRecord], config: QAConfig
) -> RiskComplianceSummary:
    """Verify trades obeyed concurrency, daily cap, daily DD, SL/TP, and risk budget rules."""
    if not trades:
        return RiskComplianceSummary(
            max_observed_concurrent=0,
            concurrency_violations=0,
            max_observed_trades_in_day=0,
            daily_trade_cap_violations=0,
            daily_loss_breach_days=[],
            missing_sl_trades=0,
            missing_tp_trades=0,
            oversized_risk_trades=0,
            compliant=True,
        )

    ordered = sorted(trades, key=lambda t: (t.entry_time, t.exit_time, t.ticket))

    # Concurrency sweep-line (close events processed before simultaneous open events).
    events: list[tuple[object, int]] = []
    for t in ordered:
        events.append((t.entry_time, 1))
        events.append((t.exit_time, 0))
    events.sort(key=lambda e: (e[0], e[1]))

    active = 0
    max_active = 0
    concurrency_violations = 0
    for _, kind in events:
        if kind == 1:
            active += 1
            if active > max_active:
                max_active = active
            if active > config.max_positions:
                concurrency_violations += 1
        else:
            active = max(0, active - 1)

    # Daily trade count & daily equity loss limit check.
    entries_by_day: dict[str, int] = defaultdict(int)
    pnl_by_day: dict[str, float] = defaultdict(float)
    for t in ordered:
        entries_by_day[t.entry_time.strftime("%Y-%m-%d")] += 1
        pnl_by_day[t.exit_time.strftime("%Y-%m-%d")] += t.net_profit

    max_trades_day = max(entries_by_day.values()) if entries_by_day else 0
    daily_cap_violations = sum(
        1 for cnt in entries_by_day.values() if cnt > config.max_trades_per_day
    )

    equity = config.initial_balance
    breach_days: list[str] = []
    for day in sorted(pnl_by_day):
        day_start = equity
        day_pnl = pnl_by_day[day]
        if day_start > 0 and (-day_pnl / day_start) * 100.0 > (
            config.daily_loss_limit_percent * config.risk_tolerance_factor
        ):
            breach_days.append(day)
        equity += day_pnl

    missing_sl = sum(1 for t in ordered if t.stop_loss is None or t.stop_loss <= 0)
    missing_tp = sum(1 for t in ordered if t.take_profit is None or t.take_profit <= 0)

    # Check per-trade risk budget against running equity before trade.
    oversized = 0
    eq = config.initial_balance
    for t in sorted(ordered, key=lambda x: (x.exit_time, x.entry_time, x.ticket)):
        budget = eq * (config.risk_percent_per_trade / 100.0) * config.risk_tolerance_factor
        if t.risk_cash is not None and eq > 0 and t.risk_cash > budget:
            oversized += 1
        elif t.stop_loss is not None and t.stop_loss > 0 and eq > 0 and t.volume > 0:
            est_risk = abs(t.entry_price - t.stop_loss) * config.contract_size * t.volume
            if est_risk > budget:
                oversized += 1
        eq += t.net_profit

    compliant = (
        concurrency_violations == 0
        and daily_cap_violations == 0
        and len(breach_days) == 0
        and missing_sl == 0
        and missing_tp == 0
        and oversized == 0
    )

    return RiskComplianceSummary(
        max_observed_concurrent=max_active,
        concurrency_violations=concurrency_violations,
        max_observed_trades_in_day=max_trades_day,
        daily_trade_cap_violations=daily_cap_violations,
        daily_loss_breach_days=breach_days,
        missing_sl_trades=missing_sl,
        missing_tp_trades=missing_tp,
        oversized_risk_trades=oversized,
        compliant=compliant,
    )


def run_cost_stress_tests(
    trades: list[TradeRecord],
    config: QAConfig,
    scenarios: tuple[tuple[str, float, float, float], ...] = DEFAULT_STRESS_SCENARIOS,
) -> list[StressResult]:
    """Replay trades under harsher spread, commission, and slippage assumptions."""
    if not trades:
        return []

    point_value_per_lot = config.contract_size * config.point_size
    results: list[StressResult] = []

    for label, extra_spread_pts, comm_per_lot, slip_pts_side in scenarios:
        adjusted: list[TradeRecord] = []
        total_extra = 0.0
        for t in trades:
            spread_cost = extra_spread_pts * point_value_per_lot * t.volume
            slip_cost = 2.0 * slip_pts_side * point_value_per_lot * t.volume
            comm_cost = comm_per_lot * t.volume
            extra = spread_cost + slip_cost + comm_cost
            total_extra += extra
            adjusted.append(
                TradeRecord(
                    ticket=t.ticket,
                    symbol=t.symbol,
                    side=t.side,
                    volume=t.volume,
                    entry_time=t.entry_time,
                    exit_time=t.exit_time,
                    entry_price=t.entry_price,
                    exit_price=t.exit_price,
                    profit=t.profit,
                    commission=t.commission - comm_cost,
                    swap=t.swap - spread_cost - slip_cost,
                    stop_loss=t.stop_loss,
                    take_profit=t.take_profit,
                    risk_cash=t.risk_cash,
                    comment=t.comment,
                )
            )
        m = compute_period_metrics(adjusted, config.initial_balance, label=label)
        survives = (
            m.net_profit > 0
            and m.expectancy_cash > 0
            and (m.profit_factor is None or m.profit_factor >= 1.0)
            and m.max_drawdown_percent <= config.max_drawdown_percent * 1.25
        )
        results.append(
            StressResult(
                scenario=label,
                extra_spread_points=extra_spread_pts,
                commission_per_lot_round_turn=comm_per_lot,
                slippage_points_per_side=slip_pts_side,
                total_extra_cost=round(total_extra, 2),
                adjusted_net_profit=round(m.net_profit, 2),
                adjusted_expectancy=round(m.expectancy_cash, 2),
                adjusted_profit_factor=m.profit_factor,
                adjusted_max_drawdown_percent=round(m.max_drawdown_percent, 2),
                survives=survives,
            )
        )
    return results


def evaluate_parameter_sensitivity(
    sweeps: dict[str, list[dict[str, Any]]],
    min_profitable_fraction: float = 0.60,
    max_dispersion_ratio: float = 2.0,
) -> list[SensitivityResult]:
    """Reject narrow curve-fit parameter peaks using sweep neighborhood stability."""
    results: list[SensitivityResult] = []
    for param, rows in sweeps.items():
        if not rows:
            results.append(
                SensitivityResult(
                    parameter_name=param,
                    total_sets=0,
                    profitable_sets=0,
                    profitable_fraction=0.0,
                    median_profit_factor=None,
                    best_profit_factor=None,
                    worst_profit_factor=None,
                    pf_dispersion_ratio=None,
                    robust=False,
                    notes="No sweep observations supplied",
                )
            )
            continue

        total = len(rows)
        profitable = sum(1 for r in rows if float(r.get("net_profit", 0.0)) > 0.0)
        frac = profitable / total

        pfs = [
            float(r["profit_factor"])
            for r in rows
            if r.get("profit_factor") is not None and float(r["profit_factor"]) > 0.0
        ]
        if pfs:
            med_pf = statistics.median(pfs)
            best_pf = max(pfs)
            worst_pf = min(pfs)
            dispersion = (best_pf / med_pf) if med_pf > 0 else None
        else:
            med_pf = best_pf = worst_pf = dispersion = None

        robust = frac >= min_profitable_fraction and (
            dispersion is None or dispersion <= max_dispersion_ratio
        )
        notes = (
            "Stable across tested neighborhood"
            if robust
            else "Sensitive/narrow profitability peak — high curve-fit risk"
        )
        results.append(
            SensitivityResult(
                parameter_name=param,
                total_sets=total,
                profitable_sets=profitable,
                profitable_fraction=round(frac, 4),
                median_profit_factor=round(med_pf, 3) if med_pf is not None else None,
                best_profit_factor=round(best_pf, 3) if best_pf is not None else None,
                worst_profit_factor=round(worst_pf, 3) if worst_pf is not None else None,
                pf_dispersion_ratio=round(dispersion, 3) if dispersion is not None else None,
                robust=robust,
                notes=notes,
            )
        )
    return results


def summarize_audit_log(entries: list[AuditEntry]) -> AuditSummary:
    """Summarize agent decisions, vetoes, retcodes, spreads, and slippage."""
    stage_counts = Counter(e.stage for e in entries)
    status_counts = Counter(e.status for e in entries)
    veto_reasons = Counter(
        f"{e.stage}: {e.reason}"
        for e in entries
        if e.status in ("VETO", "ERROR") and e.reason
    )
    retcodes = Counter(e.retcode for e in entries if e.retcode > 0)
    spreads = [e.spread_points for e in entries if e.spread_points > 0]
    slips = [e.slippage_points for e in entries if e.stage == "EXECUTION" and e.status == "EXECUTED"]
    adverse_slips = [s for s in slips if s > 0]

    return AuditSummary(
        total_records=len(entries),
        stage_counts=dict(sorted(stage_counts.items())),
        status_counts=dict(sorted(status_counts.items())),
        top_veto_reasons=veto_reasons.most_common(10),
        retcode_counts=dict(sorted(retcodes.items())),
        avg_spread_points=round(sum(spreads) / len(spreads), 2) if spreads else None,
        max_spread_points=round(max(spreads), 2) if spreads else None,
        avg_slippage_points=round(sum(slips) / len(slips), 2) if slips else None,
        max_adverse_slippage_points=round(max(adverse_slips), 2) if adverse_slips else None,
    )


def build_verdict(
    config: QAConfig,
    full_metrics: PeriodMetrics,
    oos_metrics: PeriodMetrics | None,
    compliance: RiskComplianceSummary,
    stress_results: list[StressResult],
    sensitivity_results: list[SensitivityResult],
) -> ValidationVerdict:
    """Determine PASS / REVIEW / REJECT without claiming future profitability."""
    reasons: list[str] = []
    warnings: list[str] = []
    hard_fail = False
    needs_review = False

    if full_metrics.total_trades == 0:
        return ValidationVerdict(
            status="REJECT",
            reasons=["No trades available to evaluate"],
            warnings=[],
        )

    # Risk contract compliance is a hard gate.
    if not compliance.compliant:
        hard_fail = True
        if compliance.concurrency_violations > 0:
            reasons.append(f"Concurrency violated {compliance.concurrency_violations} time(s)")
        if compliance.daily_trade_cap_violations > 0:
            reasons.append(f"Daily trade cap violated on {compliance.daily_trade_cap_violations} day(s)")
        if compliance.daily_loss_breach_days:
            reasons.append(
                f"Daily loss limit exceeded on {len(compliance.daily_loss_breach_days)} day(s)"
            )
        if compliance.missing_sl_trades > 0:
            reasons.append(f"{compliance.missing_sl_trades} trade(s) missing stop loss")
        if compliance.missing_tp_trades > 0:
            reasons.append(f"{compliance.missing_tp_trades} trade(s) missing take profit")
        if compliance.oversized_risk_trades > 0:
            reasons.append(f"{compliance.oversized_risk_trades} trade(s) breached nominal risk budget")

    if full_metrics.net_profit <= 0 or full_metrics.expectancy_cash <= 0:
        hard_fail = True
        reasons.append(
            f"Non-positive expectancy (${full_metrics.expectancy_cash:.2f}/trade, net=${full_metrics.net_profit:.2f})"
        )

    if full_metrics.profit_factor is not None and full_metrics.profit_factor < config.min_profit_factor:
        hard_fail = True
        reasons.append(
            f"Profit factor {full_metrics.profit_factor:.2f} below minimum {config.min_profit_factor:.2f}"
        )

    if full_metrics.max_drawdown_percent > config.max_drawdown_percent:
        hard_fail = True
        reasons.append(
            f"Max drawdown {full_metrics.max_drawdown_percent:.2f}% exceeds limit {config.max_drawdown_percent:.2f}%"
        )

    if full_metrics.total_trades < config.min_total_trades:
        needs_review = True
        warnings.append(
            f"Small sample size: {full_metrics.total_trades} trades (< {config.min_total_trades})"
        )

    # Out-of-sample gate.
    if oos_metrics is None or oos_metrics.total_trades == 0:
        needs_review = True
        warnings.append("No out-of-sample split evaluated")
    else:
        if oos_metrics.total_trades < config.min_oos_trades:
            needs_review = True
            warnings.append(
                f"Small out-of-sample size: {oos_metrics.total_trades} trades (< {config.min_oos_trades})"
            )
        if oos_metrics.net_profit <= 0 or oos_metrics.expectancy_cash <= 0:
            hard_fail = True
            reasons.append(
                f"Out-of-sample performance negative (net=${oos_metrics.net_profit:.2f})"
            )

    # Stress testing: mild scenario must survive; moderate failure triggers review.
    if stress_results:
        if not stress_results[0].survives:
            hard_fail = True
            reasons.append(f"Collapsed under mild cost stress: {stress_results[0].scenario}")
        elif len(stress_results) > 1 and not stress_results[1].survives:
            needs_review = True
            warnings.append(f"Did not survive moderate cost stress: {stress_results[1].scenario}")

    # Sensitivity check.
    for s in sensitivity_results:
        if not s.robust:
            needs_review = True
            warnings.append(f"Parameter '{s.parameter_name}' failed sensitivity stability: {s.notes}")

    if hard_fail:
        status = "REJECT"
    elif needs_review:
        status = "REVIEW"
    else:
        status = "PASS"
        reasons.append("Passed offline sample, compliance, OOS, and mild cost-stress checks")

    warnings.append(
        "Offline validation is not a guarantee of future returns; demo forward-test before live use."
    )
    return ValidationVerdict(status=status, reasons=reasons, warnings=warnings)
