"""Data models for the offline QA / Backtest Agent."""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
from datetime import datetime
from typing import Any


@dataclass(frozen=True)
class TradeRecord:
    """Normalized closed trade record from MT5 Strategy Tester or CSV export."""

    ticket: str
    symbol: str
    side: str  # "BUY" or "SELL"
    volume: float
    entry_time: datetime
    exit_time: datetime
    entry_price: float
    exit_price: float
    profit: float
    commission: float = 0.0
    swap: float = 0.0
    stop_loss: float | None = None
    take_profit: float | None = None
    risk_cash: float | None = None
    comment: str = ""

    @property
    def net_profit(self) -> float:
        return self.profit + self.commission + self.swap

    @property
    def hold_minutes(self) -> float:
        delta = (self.exit_time - self.entry_time).total_seconds()
        return max(0.0, delta / 60.0)

    @property
    def r_multiple(self) -> float | None:
        if self.risk_cash is None or self.risk_cash <= 0:
            return None
        return self.net_profit / self.risk_cash


@dataclass(frozen=True)
class AuditEntry:
    """Structured row from AuditLogger.mqh CSV output."""

    timestamp: datetime
    stage: str
    status: str
    symbol: str
    magic: int
    direction: int
    volume: float
    price: float
    sl: float
    tp: float
    spread_points: float
    atr: float
    adx: float
    rsi: float
    slippage_points: float
    retcode: int
    reason: str


@dataclass
class QAConfig:
    """Validation thresholds and baseline risk-contract expectations."""

    initial_balance: float = 1000.0
    risk_percent_per_trade: float = 2.0
    daily_loss_limit_percent: float = 4.0
    max_positions: int = 1
    max_trades_per_day: int = 5
    oos_fraction: float = 0.30
    min_total_trades: int = 30
    min_oos_trades: int = 10
    min_profit_factor: float = 1.15
    max_drawdown_percent: float = 20.0
    contract_size: float = 100.0  # Standard XAUUSD 100 oz per lot
    point_size: float = 0.01  # Standard 2-digit XAUUSD point
    risk_tolerance_factor: float = 1.15  # Allow modest slippage above nominal risk

    @classmethod
    def from_defaults_dict(cls, data: dict[str, Any]) -> QAConfig:
        return cls(
            initial_balance=float(data.get("reference_balance_usd", 1000.0)),
            risk_percent_per_trade=float(data.get("risk_percent_per_trade", 2.0)),
            daily_loss_limit_percent=float(data.get("daily_loss_limit_percent", 4.0)),
            max_positions=int(data.get("max_positions", 1)),
            max_trades_per_day=int(data.get("max_trades_per_day", 5)),
        )


@dataclass
class PeriodMetrics:
    """Statistical performance summary for a set of trades."""

    label: str
    total_trades: int
    wins: int
    losses: int
    breakevens: int
    win_rate: float
    gross_profit: float
    gross_loss: float
    net_profit: float
    return_percent: float
    profit_factor: float | None
    avg_win: float
    avg_loss: float
    payoff_ratio: float | None
    expectancy_cash: float
    expectancy_r: float | None
    max_drawdown_cash: float
    max_drawdown_percent: float
    return_to_drawdown: float | None
    sharpe_per_trade: float | None
    sortino_per_trade: float | None
    max_consecutive_wins: int
    max_consecutive_losses: int
    avg_hold_minutes: float
    long_trades: int
    short_trades: int
    long_net_profit: float
    short_net_profit: float
    hourly_pnl: dict[int, float] = field(default_factory=dict)


@dataclass
class StressResult:
    """Result of replaying trades with extra spread/commission/slippage."""

    scenario: str
    extra_spread_points: float
    commission_per_lot_round_turn: float
    slippage_points_per_side: float
    total_extra_cost: float
    adjusted_net_profit: float
    adjusted_expectancy: float
    adjusted_profit_factor: float | None
    adjusted_max_drawdown_percent: float
    survives: bool


@dataclass
class SensitivityResult:
    """Parameter-sweep robustness summary."""

    parameter_name: str
    total_sets: int
    profitable_sets: int
    profitable_fraction: float
    median_profit_factor: float | None
    best_profit_factor: float | None
    worst_profit_factor: float | None
    pf_dispersion_ratio: float | None
    robust: bool
    notes: str


@dataclass
class RiskComplianceSummary:
    """Audit of whether observed trades respected EA risk contracts."""

    max_observed_concurrent: int
    concurrency_violations: int
    max_observed_trades_in_day: int
    daily_trade_cap_violations: int
    daily_loss_breach_days: list[str]
    missing_sl_trades: int
    missing_tp_trades: int
    oversized_risk_trades: int
    compliant: bool


@dataclass
class AuditSummary:
    """Summary of EA CSV audit log events."""

    total_records: int
    stage_counts: dict[str, int]
    status_counts: dict[str, int]
    top_veto_reasons: list[tuple[str, int]]
    retcode_counts: dict[int, int]
    avg_spread_points: float | None
    max_spread_points: float | None
    avg_slippage_points: float | None
    max_adverse_slippage_points: float | None


@dataclass
class ValidationVerdict:
    """Overall offline QA gate verdict."""

    status: str  # "PASS", "REVIEW", or "REJECT"
    reasons: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)


@dataclass
class QAReport:
    """Full offline QA / Backtest report."""

    generated_at: str
    config: QAConfig
    full_metrics: PeriodMetrics
    in_sample_metrics: PeriodMetrics | None
    out_of_sample_metrics: PeriodMetrics | None
    compliance: RiskComplianceSummary
    stress_results: list[StressResult]
    sensitivity_results: list[SensitivityResult]
    audit_summary: AuditSummary | None
    verdict: ValidationVerdict

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)
