# Agent contracts and module map

| Agent | Module | Inputs | Decision/output | Authority |
|---|---|---|---|---|
| Market Regime | `mt5/Include/Agents/MarketRegimeAgent.mqh` | M5 EMA50/200, close, ADX14, DI+/DI−, bar freshness | `RegimeDecision` (`LONG` / `SHORT` / `NEUTRAL`) | Veto |
| Signal | `mt5/Include/Agents/SignalAgent.mqh` | M1 EMA20, RSI14, ATR14, candle body/direction, regime | `SignalProposal` (direction + stop/target) | Propose only |
| Risk Management | `mt5/Include/Agents/RiskManagementAgent.mqh` | Equity, daily baseline, spread, ATR, session, positions, trade count, stop risk | `RiskDecision` (approve/reject + volume) | **Final veto** |
| Execution | `mt5/Include/Agents/ExecutionAgent.mqh` | Approved request, fresh tick, broker limits, margin, `OrderCheck` | `ExecutionResult` (submit, fill, slippage, retcode) | Cannot change risk |
| Position Protection | `mt5/Include/Agents/PositionProtectionAgent.mqh` | EA-owned positions, tick, stored initial risk, stop/freeze levels | `ProtectionEvent` (break-even SL tighten) | Protective tighten only |
| Supervisor | `mt5/Include/Agents/SupervisorAgent.mqh` | All agent results, connectivity, date rollover, counters | Pipeline control, tick-level DD guard, emergency close | Veto |
| Audit Logger | `mt5/Include/Agents/AuditLogger.mqh` | `AuditRecord` from every stage | MT5 Journal + optional CSV log | Observe only |
| QA / Backtest | `qa/` (`python3 -m qa.qa_agent`) | Tester trade CSV/TSV, EA audit CSV, parameter sweeps | `QAReport` (Markdown/JSON + `PASS`/`REVIEW`/`REJECT`) | Offline only |

## Intelligence and safety upgrades
- **Market Regime** adds ADX strength floor, DI+/DI− directional confirmation, `BarsCalculated` checks, and closed-bar staleness rejection.
- **Signal** adds candle-body-to-ATR quality testing, directional candle close confirmation, configurable RSI bands, and shares its ATR handle with Risk Management to avoid duplicate indicator instances.
- **Risk Management** runs continuous tick-level daily drawdown checks (not only on new M1 bars), guards against non-positive equity baselines, checks both absolute and ATR-relative spread caps, validates broker contract specs, rounds volume down, and verifies final estimated stop loss against the risk budget.
- **Execution** validates symbol trade mode, re-anchors SL/TP against a fresh tick, runs `OrderCalcMargin` and `OrderCheck` preflight validation, audits realized slippage in points, and exposes best-effort emergency liquidation.
- **Position Protection** persists each ticket's initial 1R stop distance in terminal Global Variables across restarts, cleans up stale metadata on close, enforces both stop and freeze levels on existing/new SL/TP, and applies per-ticket retry cooldowns.
- **Supervisor** orchestrates the deterministic pipeline on every new M1 bar, handles broker-server date rollover immediately, and keeps the EA file (`XAUUSD_MultiAgent_Scalper.mq5`) thin and free of duplicated logic.
- **QA / Backtest** evaluates full/in-sample/out-of-sample metrics, risk-contract compliance, spread/commission/slippage stress tests, parameter neighborhood stability, and EA CSV audit logs without any live broker access.

All runtime modules run locally inside one MT5 EA. They are not separate autonomous AI services. No network agent may bypass local risk checks or access broker credentials.