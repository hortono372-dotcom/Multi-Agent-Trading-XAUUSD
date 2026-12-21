# Agent contracts

| Agent | Input | Output | Authority |
|---|---|---|---|
| Regime | M5 EMA50/EMA200 + close | LONG / SHORT / NEUTRAL | May veto |
| Signal | M1 EMA20, RSI14, ATR14, regime | Direction + stop distance | May propose only |
| Risk | Equity, day baseline, spread, positions, sizing | Approve/reject + volume | **Final veto** |
| Execution | Approved request + broker state | Order result/retcode | Cannot change risk |
| Supervisor | State, counters, data validity | Continue/block | May veto |
| QA | Tester reports and datasets | Validation report | Offline only |

The current EA implements these roles as local deterministic functions and checks. No network agent is allowed to place orders or override risk controls.
