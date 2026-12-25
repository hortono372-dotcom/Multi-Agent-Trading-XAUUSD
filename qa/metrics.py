"""Performance, drawdown, and risk-adjusted metrics for the QA Agent."""

from __future__ import annotations

import math
from collections import defaultdict

from .models import PeriodMetrics, TradeRecord


def compute_max_drawdown(pnls: list[float], initial_balance: float) -> tuple[float, float]:
    """Return (max_dd_cash, max_dd_percent) across the closed-trade equity curve."""
    equity = initial_balance
    peak = initial_balance
    max_dd_cash = 0.0
    max_dd_pct = 0.0

    for pnl in pnls:
        equity += pnl
        if equity > peak:
            peak = equity
        dd_cash = peak - equity
        if dd_cash > max_dd_cash:
            max_dd_cash = dd_cash
        if peak > 0:
            dd_pct = 100.0 * dd_cash / peak
            if dd_pct > max_dd_pct:
                max_dd_pct = dd_pct

    return max_dd_cash, max_dd_pct


def _mean(values: list[float]) -> float:
    return sum(values) / len(values) if values else 0.0


def _stdev(values: list[float]) -> float:
    if len(values) < 2:
        return 0.0
    mu = _mean(values)
    var = sum((x - mu) ** 2 for x in values) / (len(values) - 1)
    return math.sqrt(var)


def compute_period_metrics(
    trades: list[TradeRecord],
    initial_balance: float,
    label: str = "full",
) -> PeriodMetrics:
    """Compute comprehensive metrics over an ordered list of TradeRecord items."""
    n = len(trades)
    if n == 0:
        return PeriodMetrics(
            label=label,
            total_trades=0,
            wins=0,
            losses=0,
            breakevens=0,
            win_rate=0.0,
            gross_profit=0.0,
            gross_loss=0.0,
            net_profit=0.0,
            return_percent=0.0,
            profit_factor=None,
            avg_win=0.0,
            avg_loss=0.0,
            payoff_ratio=None,
            expectancy_cash=0.0,
            expectancy_r=None,
            max_drawdown_cash=0.0,
            max_drawdown_percent=0.0,
            return_to_drawdown=None,
            sharpe_per_trade=None,
            sortino_per_trade=None,
            max_consecutive_wins=0,
            max_consecutive_losses=0,
            avg_hold_minutes=0.0,
            long_trades=0,
            short_trades=0,
            long_net_profit=0.0,
            short_net_profit=0.0,
            hourly_pnl={},
        )

    ordered = sorted(trades, key=lambda t: (t.exit_time, t.entry_time, t.ticket))
    pnls = [t.net_profit for t in ordered]

    win_pnls = [p for p in pnls if p > 0]
    loss_pnls = [p for p in pnls if p < 0]
    wins = len(win_pnls)
    losses = len(loss_pnls)
    breakevens = n - wins - losses

    gross_profit = sum(win_pnls)
    gross_loss = abs(sum(loss_pnls))
    net_profit = sum(pnls)
    return_pct = (100.0 * net_profit / initial_balance) if initial_balance > 0 else 0.0
    profit_factor = (gross_profit / gross_loss) if gross_loss > 0 else None

    avg_win = _mean(win_pnls)
    avg_loss = abs(_mean(loss_pnls))
    payoff_ratio = (avg_win / avg_loss) if avg_loss > 0 else None
    expectancy_cash = net_profit / n

    r_vals = [t.r_multiple for t in ordered if t.r_multiple is not None]
    expectancy_r = _mean([r for r in r_vals if r is not None]) if r_vals else None

    max_dd_cash, max_dd_pct = compute_max_drawdown(pnls, initial_balance)
    ret_to_dd = (net_profit / max_dd_cash) if max_dd_cash > 0 else None

    std_all = _stdev(pnls)
    sharpe = (_mean(pnls) / std_all) if std_all > 0 else None
    downside = [p for p in pnls if p < 0]
    downside_dev = math.sqrt(sum(p * p for p in downside) / n) if downside else 0.0
    sortino = (_mean(pnls) / downside_dev) if downside_dev > 0 else None

    max_cw = max_cl = cw = cl = 0
    for p in pnls:
        if p > 0:
            cw += 1
            cl = 0
        elif p < 0:
            cl += 1
            cw = 0
        else:
            cw = 0
            cl = 0
        max_cw = max(max_cw, cw)
        max_cl = max(max_cl, cl)

    avg_hold = _mean([t.hold_minutes for t in ordered])

    longs = [t for t in ordered if t.side == "BUY"]
    shorts = [t for t in ordered if t.side == "SELL"]

    hourly: dict[int, float] = defaultdict(float)
    for t in ordered:
        hourly[t.entry_time.hour] += t.net_profit

    return PeriodMetrics(
        label=label,
        total_trades=n,
        wins=wins,
        losses=losses,
        breakevens=breakevens,
        win_rate=wins / n,
        gross_profit=gross_profit,
        gross_loss=gross_loss,
        net_profit=net_profit,
        return_percent=return_pct,
        profit_factor=profit_factor,
        avg_win=avg_win,
        avg_loss=avg_loss,
        payoff_ratio=payoff_ratio,
        expectancy_cash=expectancy_cash,
        expectancy_r=expectancy_r,
        max_drawdown_cash=max_dd_cash,
        max_drawdown_percent=max_dd_pct,
        return_to_drawdown=ret_to_dd,
        sharpe_per_trade=sharpe,
        sortino_per_trade=sortino,
        max_consecutive_wins=max_cw,
        max_consecutive_losses=max_cl,
        avg_hold_minutes=avg_hold,
        long_trades=len(longs),
        short_trades=len(shorts),
        long_net_profit=sum(t.net_profit for t in longs),
        short_net_profit=sum(t.net_profit for t in shorts),
        hourly_pnl={h: round(v, 2) for h, v in sorted(hourly.items())},
    )
