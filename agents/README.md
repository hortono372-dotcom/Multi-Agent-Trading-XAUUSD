# Agent contracts and decision rules

| Agent | Inputs | Decision/output | Authority |
|---|---|---|---|
| Market Regime | M5 EMA50/200, close, ADX14 | LONG / SHORT / NEUTRAL | Veto |
| Signal | M1 EMA20, RSI14, ATR14, candle body, regime | Direction + stop/target proposal | Propose only |
| Risk Management | Equity, daily baseline, spread, session, positions, trade count, stop risk | Approve/reject + volume | **Final veto** |
| Execution | Approved request, tick, broker limits, margin | Submit + retcode | Cannot change risk |
| Supervisor | Agent results, state, counters, permissions | Continue/block/close attempt | Veto |
| QA/Backtest | Tester data and reports | Robustness/validation report | Offline only |

## Intelligence upgrades
- Regime adds ADX strength and directional DI+/DI− confirmation to EMA trend structure.
- Signal adds a minimum candle-body-to-ATR quality test and candle-direction confirmation to reject weak reclaim candles.
- Position-protection submodule manages automatic break-even on every tick, only tightening SL at the configured R trigger.
- Risk remains deterministic and fail-closed; volume is rounded down, below-minimum safe volume means no trade, and spread is checked both in points and relative to ATR.
- Execution adds an estimated-margin preflight and retains broker retcode auditing.
- Supervisor coordinates the sequence and prevents duplicate exposure.
- QA evaluates out-of-sample performance, parameter sensitivity, realistic costs and drawdown; it must not optimize solely for net profit.

All modules run locally inside one EA. They are not separate autonomous AI services. No network agent may bypass local risk checks or access broker credentials.