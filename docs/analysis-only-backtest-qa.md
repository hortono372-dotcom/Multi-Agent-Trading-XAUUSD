# Analysis Only and Backtest QA Plan

## Scope
This branch adds an explicit `InpAnalysisOnly=true` safety mode to the MT5 EA. In this mode, the EA evaluates its existing strategy, runs sizing and margin preflight, logs a BUY/SELL signal with entry, SL, TP, volume and estimated stop loss in account currency, then returns before any trade submission.

## Safety behavior
- Default is Analysis Only (`true`).
- No market order is sent while Analysis Only is enabled.
- Daily-loss supervisor does not attempt emergency liquidation in Analysis Only mode.
- The existing live/demo execution path remains available only when the input is deliberately disabled.
- This is not a guarantee against mistakes in future code; verify the input and Strategy Tester logs before use.

## Backtest/QA sequence
1. Compile in MetaEditor and record all compiler warnings/errors.
2. In MT5 Strategy Tester select the broker's exact gold symbol and M1 timeframe (strategy reads M1 and M5).
3. Use Every tick based on real ticks when available; set commission and conservative slippage.
4. Start with Analysis Only enabled and inspect Experts/Journal output for signal direction, entry, SL, TP, volume and estimated risk.
5. Verify no trade is opened in Analysis Only mode.
6. Check BUY and SELL sizing; test min lot, volume step, symbol suffix, spread spikes, missing history and stop/freeze limits.
7. Run separate in-sample and out-of-sample date ranges; do not optimize only for net profit.
8. Evaluate expectancy, profit factor, max equity drawdown, trade count, average R, consecutive losses, session distribution and sensitivity to spread/slippage.
9. Demo forward-test only after the above checks pass. Keep live execution disabled until independently reviewed.

## Current limitations
- Analysis Only logs signals from the existing deterministic EMA/ADX + EMA20/RSI/ATR strategy; it is not an independent AI/LLM multi-agent stack.
- The repository branch has not been compiled or tested in MetaTrader here. A real broker-specific MT5 Strategy Tester run is required.
- Backtest outputs must be reviewed for realistic costs, symbol specifications and overfitting.
