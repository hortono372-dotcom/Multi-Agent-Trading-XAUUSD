"""Offline QA / Backtest Agent for Multi-Agent-Trading-XAUUSD."""

from .models import (
    AuditEntry,
    AuditSummary,
    PeriodMetrics,
    QAConfig,
    QAReport,
    RiskComplianceSummary,
    SensitivityResult,
    StressResult,
    TradeRecord,
    ValidationVerdict,
)
from .qa_agent import evaluate_strategy

__all__ = [
    "AuditEntry",
    "AuditSummary",
    "PeriodMetrics",
    "QAConfig",
    "QAReport",
    "RiskComplianceSummary",
    "SensitivityResult",
    "StressResult",
    "TradeRecord",
    "ValidationVerdict",
    "evaluate_strategy",
]
