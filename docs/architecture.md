# System architecture

## Design principle
The first release is a **single MT5 EA with deterministic, separated modules**. The agent roles below define decision ownership and interfaces; they are not autonomous LLM processes running inside MetaTrader. This keeps order placement auditable and avoids network/runtime dependencies in the trading loop.

## Agent roles
1. **Market Regime Agent** — reads M5 EMA 50/200; returns bullish, bearish, or neutral. Neutral means no trade.
2. **Signal Agent** — reads closed M1 bars, EMA 20, RSI 14 and ATR 14; proposes direction, stop distance and confidence conditions.
3. **Risk Agent** — checks daily drawdown, position count, spread and volume risk. It has veto power and must run before execution.
4. **Execution Agent** — validates symbol/trading permissions, computes volume, submits market orders, and records retcodes.
5. **Supervisor Agent** — enforces one-position and daily trade limits, blocks stale/invalid data, and coordinates shutdown.
6. **QA/Backtest Agent** — offline role for data quality, parameter sensitivity, out-of-sample and forward-test reports. It never places live orders.

## Decision pipeline
`Market data -> Regime -> Signal -> Risk veto -> Execution -> Audit log`

Each stage must return a valid result; missing indicator data, invalid prices, failed sizing or failed broker checks result in **no trade**.

## Planned interfaces
- Regime: `{ bias: LONG | SHORT | NEUTRAL }`
- Signal: `{ direction, entry_reference, atr, stop_distance, target_R }`
- Risk: `{ approved, volume, reason }`
- Execution: `{ submitted, retcode, order_ticket }`

## Multi-agent expansion
A future external research service may produce signed, timestamped analysis proposals, but the MT5 Risk Agent remains the final authority. Never allow an external agent to bypass local risk checks or directly hold broker credentials.
