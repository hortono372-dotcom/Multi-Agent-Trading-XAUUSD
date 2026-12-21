# Agent architecture and intelligence contracts

## Operating model
The six roles are deterministic modules inside one MetaTrader 5 Expert Advisor. They are not independent cloud/LLM agents. Each module has a narrow contract, explicit veto authority and fail-closed behavior: unavailable, stale or invalid inputs mean no trade.

## 1. Market Regime Agent
- Inputs: completed M5 EMA(50), EMA(200), close and ADX(14).
- LONG only when EMA50 > EMA200 and close > EMA50.
- SHORT only when EMA50 < EMA200 and close < EMA50.
- Reject neutral structure and ADX below configurable floor (default 18).
- Require DI+ > DI− for LONG and DI− > DI+ for SHORT; ADX is strength, DI spread is directional confirmation.
- ADX measures strength, not direction; direction comes from EMA structure.

## 2. Signal Agent
- Inputs: completed M1 EMA(20), RSI(14), ATR(14), prior/current closed candles and regime.
- Requires a pullback/reclaim across EMA20 in the regime direction.
- Long RSI band 52–68; short RSI band 32–48.
- Rejects signal candles whose body is below 0.25 ATR by default.
- Requires the completed trigger candle to close in the proposed trade direction.
- ATR defines initial stop distance. Signal is a proposal, never an order.

## 3. Risk Management Agent
- Final veto authority.
- Enforces risk percentage <= 2%, daily equity drawdown, trade-count cap, one-position rule, absolute and ATR-relative spread filters, session filters and safe volume rounding.
- Uses OrderCalcProfit for stop-loss cash risk; if minimum lot breaches budget, skip.
- No martingale, grid, averaging down or recovery sizing.

## 4. Execution Agent
- Rechecks trade permission and tick validity.
- Calculates margin with OrderCalcMargin and rejects if estimated margin exceeds 80% of free margin.
- Applies symbol filling mode, deviation, broker stop-distance checks and records server retcodes.
- Never increases approved risk or volume.

## 5. Break-even management (position-protection submodule)
- Runs on every tick for EA-owned positions.
- Reconstructs initial risk from the original TP distance and configured target-R multiple.
- At the configured favorable move (default 1.0R), moves SL to entry plus/minus the optional point offset.
- Only tightens SL; never moves it farther from market. Respects broker stop/freeze distance and retains TP.
- Broker rejection or market disconnection can prevent modification; broker-side SL remains the fallback.

## 6. Supervisor Agent
- Coordinates pipeline and blocks duplicate positions, stale/invalid data and daily-limit breaches.
- Risk veto is authoritative. Emergency close attempts are best-effort; broker rejection, disconnection or closed markets can prevent closure.
- Daily counters/baseline use terminal Global Variables and broker-server date.

## 7. QA / Backtest Agent
- Offline only. Evaluates real-tick backtests, spread/commission/slippage assumptions, out-of-sample periods, parameter sensitivity, drawdown, expectancy and trade distribution.
- Rejects parameter sets that only work in a narrow period or collapse under modest cost changes.
- Cannot place trades or modify live risk settings.

## Decision protocol
`Market data -> Regime -> Signal -> Risk veto -> Execution preflight -> Broker -> Audit`

Every stage must pass. Do not interpret an agent's confidence or a backtest result as a guarantee of future returns.