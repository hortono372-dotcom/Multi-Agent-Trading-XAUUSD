# Agent architecture and intelligence contracts

## Operating model
The six runtime roles are deterministic MQL5 classes under `mt5/Include/Agents/`, orchestrated inside one MetaTrader 5 Expert Advisor (`mt5/Experts/XAUUSD_MultiAgent_Scalper.mq5`). The seventh role (QA / Backtest) is an offline Python package under `qa/`. None are cloud/LLM agents. Every module has a narrow contract, typed struct output (`AgentTypes.mqh`), explicit veto authority, and fail-closed behavior: unavailable, stale, or invalid inputs mean no trade.

## 1. Market Regime Agent (`MarketRegimeAgent.mqh`)
- Inputs: completed M5 EMA(50), EMA(200), close, ADX(14), DI+/DI−, and bar timestamp.
- Rejects insufficient calculated bars or stale closed M5 bars.
- LONG only when EMA50 > EMA200, close > EMA50, and DI+ > DI−.
- SHORT only when EMA50 < EMA200, close < EMA50, and DI− > DI+.
- Rejects neutral structure and ADX below configurable floor (default 18).
- ADX measures strength, not direction; direction comes from EMA structure and DI spread.

## 2. Signal Agent (`SignalAgent.mqh`)
- Inputs: completed M1 EMA(20), RSI(14), ATR(14), prior/current closed candles, and `RegimeDecision`.
- Exposes `ReadCurrentATR()` so Risk Management reuses the same ATR indicator handle.
- Requires a pullback/reclaim across EMA20 in the regime direction.
- Long RSI band 52–68; short RSI band 32–48 (configurable).
- Rejects signal candles whose body is below 0.25 ATR by default.
- Requires the completed trigger candle to close in the proposed trade direction.
- ATR defines initial stop distance (`1.5 × ATR`) and target (`1.5R`). Proposal only, never an order.

## 3. Risk Management Agent (`RiskManagementAgent.mqh`)
- Final veto authority.
- Enforces risk percentage `<= 2%`, continuous tick-level daily equity drawdown stop (`4%`), trade-count cap (`5/day`), one-position rule, absolute (`80 pts`) and ATR-relative (`10%`) spread filters, server-time session window (including overnight wrap), and safe downward-rounded volume.
- Refuses to persist a zero/invalid daily equity baseline.
- Validates broker contract/volume specs and uses `OrderCalcProfit` for both 1-lot sizing and final rounded-volume verification; if minimum lot breaches budget, skip.
- No martingale, grid, averaging down, or recovery sizing.

## 4. Execution Agent (`ExecutionAgent.mqh`)
- Rechecks trade permissions, symbol trade mode, and fresh tick validity right before submission.
- Re-anchors SL/TP from fresh execution price while keeping approved stop distance, and rechecks broker stop levels.
- Calculates margin with `OrderCalcMargin` and rejects if estimated margin exceeds 80% of free margin.
- Runs broker `OrderCheck` preflight validation (configurable via `InpUseOrderCheck`).
- Applies symbol filling mode and deviation; logs retcode, order/deal tickets, fill price, and slippage in points.
- Never increases approved risk or volume. Provides best-effort `CloseAllPositions()` for emergency Supervisor shutdown.

## 5. Position Protection Agent (`PositionProtectionAgent.mqh`)
- Runs on every tick for EA-owned positions (`symbol + magic`).
- Persists each ticket's initial 1R distance in terminal Global Variables across restarts (with fallback to `|TP - openPrice| / takeProfitR`) and cleans up metadata once closed.
- At the configured favorable move (default 1.0R), moves SL to entry plus/minus the optional point offset.
- Only tightens SL; never moves it farther from market. Respects broker stop and freeze distances on both new and existing SL/TP, and applies per-ticket retry cooldowns.
- Broker rejection or market disconnection can prevent modification; broker-side SL remains the fallback.

## 6. Supervisor Agent (`SupervisorAgent.mqh`)
- Owns and coordinates all five runtime agents plus `AuditLogger`.
- Runs position protection and continuous daily-loss checks on **every tick**.
- Handles broker-server date rollover immediately.
- On each new M1 bar, runs the deterministic entry pipeline and blocks duplicate positions, disconnected terminal states, stale/invalid data, and daily-limit breaches.
- Emergency close attempts are best-effort with retry cooldown; broker rejection, disconnection, or closed markets can prevent closure.

## 7. Audit Logger (`AuditLogger.mqh`)
- Emits consistent Journal logs and optional CSV audit rows (`MAXAU_audit_<symbol>_<magic>.csv`) capturing stage, status, direction, volume, price, SL/TP, spread, ATR, ADX, RSI, slippage, retcode, and reason.

## 8. QA / Backtest Agent (`qa/`)
- Offline only (`python3 -m qa.qa_agent`).
- Evaluates MT5/generic trade exports and EA CSV audit logs.
- Checks full, in-sample, and out-of-sample metrics, risk-contract compliance, spread/commission/slippage stress tests, and parameter-sweep neighborhood stability.
- Emits `PASS` / `REVIEW` / `REJECT` verdicts in Markdown and JSON. Cannot place trades or modify live risk settings.

## Decision protocol
`Market data -> Risk pre-guard -> Regime -> Signal -> Risk final veto & sizing -> Execution preflight -> Broker -> Audit`

Every stage must pass. Do not interpret an agent's output or a backtest result as a guarantee of future returns.