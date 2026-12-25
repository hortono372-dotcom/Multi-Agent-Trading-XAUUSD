# Multi-Agent XAUUSD Scalping EA (MT5)

A research-first, modular MetaTrader 5 Expert Advisor and offline QA suite for XAUUSD. Initial profile: balanced, 2% nominal risk per trade, and a $1,000 reference balance.

> **Status: development scaffold — not production-ready.** Compile in MetaEditor, backtest with broker-specific real tick data, validate with the offline QA Agent, run out-of-sample tests, and forward-test on demo before any live use. Trading gold can lose money rapidly; the 2% setting is a ceiling target, not a guarantee of loss containment during gaps/slippage.

## Initial strategy
- M5 EMA 50/200 trend filter + ADX(14) strength floor + DI+/DI− confirmation.
- M1 EMA 20 pullback + RSI(14) confirmation + body-to-ATR quality filter.
- ATR(14)-based stop distance (1.5×); target 1.5R; automatic break-even at +1.0R.
- Spread (absolute points and % of M1 ATR), one-position, daily-loss, daily trade-count, tick-age, margin, `OrderCheck`, and session guards.
- Position sizing via `OrderCalcProfit` to estimate loss per lot in account currency (rounded down; skipped if min lot breaches budget).

## Repository map
- `mt5/Experts/XAUUSD_MultiAgent_Scalper.mq5` — thin EA entry point delegating to `CSupervisorAgent`.
- `mt5/Include/Agents/` — modular runtime agents and shared contracts:
  - `AgentTypes.mqh` — shared enums, config, decision structs, validation & numeric helpers.
  - `AuditLogger.mqh` — structured Journal + optional CSV audit logger (`MQL5/Files/`).
  - `MarketRegimeAgent.mqh` — Agent 1: M5 trend/ADX/DI regime filter (veto).
  - `SignalAgent.mqh` — Agent 2: M1 pullback/reclaim/RSI/body-ATR proposal generator (propose only).
  - `RiskManagementAgent.mqh` — Agent 3: daily baseline, drawdown, spread, session, cap & sizing (**final veto**).
  - `ExecutionAgent.mqh` — Agent 4: trade-mode, margin, `OrderCheck`, submission, slippage audit & emergency close.
  - `PositionProtectionAgent.mqh` — Agent 5: tick-level break-even manager with persistent initial-risk tracking & freeze/stops safety.
  - `SupervisorAgent.mqh` — Agent 6: deterministic pipeline coordinator, continuous tick-level DD guard & date rollover manager.
- `qa/` — Agent 7: offline Python QA / Backtest Agent (`qa_agent.py`, parsers, metrics, OOS/stress/sensitivity/compliance validator, Markdown/JSON reporter) and `qa/tests/`.
- `config/defaults.json` — canonical parameter profile aligned with EA inputs.
- `docs/strategy.md` — entry/exit rules and assumptions.
- `docs/risk-management.md` — risk controls and sizing.
- `docs/architecture.md` — multi-agent responsibilities and deterministic hand-off.
- `docs/demo-deployment-checklist.md` — pre-demo validation checklist.
- `agents/README.md` — agent contracts and module map.

## Build (MT5)
1. Copy `mt5/Experts/XAUUSD_MultiAgent_Scalper.mq5` into MetaTrader 5 `MQL5/Experts/`.
2. Copy the `mt5/Include/Agents/` directory into MetaTrader 5 `MQL5/Include/Agents/`.
3. Open `XAUUSD_MultiAgent_Scalper.mq5` in MetaEditor and compile; resolve any warnings or errors.
4. Attach to an XAUUSD M1 chart; enable Algo Trading only in a demo account initially.
5. Verify symbol digits, tick value, contract specification, spread, filling mode, and broker server time.
6. Run Strategy Tester using real ticks and realistic commission/slippage.

## Offline QA & Tests
```bash
# Run unit tests + static MQL5 integrity checks
PYTHONPATH=. pytest -v qa/tests

# Validate a Strategy Tester trade export and EA CSV audit log
python3 -m qa.qa_agent \
  --trades trades.csv \
  --audit-log MAXAU_audit_XAUUSD_26012201.csv \
  --output-md qa_report.md \
  --output-json qa_report.json
```

## Safety defaults
- Risk per trade: 2% of current equity (hard-capped at `<= 2.0%` in config validation).
- Daily equity drawdown stop: 4% from day-start equity (checked on every tick with best-effort emergency close).
- Maximum one open position for this EA/symbol; maximum five entries per broker day.
- No martingale, grid, averaging down, or automatic lot escalation.
- EA blocks new entries if sizing, margin, `OrderCheck`, or market data cannot be validated.

This project is software research, not investment advice or a return guarantee.
