# XAUUSD balanced scalping strategy

- Instrument: broker's XAUUSD symbol; attach to the exact symbol/chart.
- Regime: completed M5 candles, EMA50/EMA200 structure plus ADX14 floor (default 18).
- Entry: completed M1 EMA20 reclaim/loss, RSI14 confirmation (long 52–68, short 32–48), signal candle body at least 0.25 × M1 ATR14, and candle close in trade direction.
- Regime confirmation also requires DI+ > DI− for longs or DI− > DI+ for shorts.
- Stop: 1.5 × M1 ATR14. Target: 1.5R.
- Risk: 2% equity nominal risk per trade; maximum five entries/day; daily equity loss limit 4%; one position per symbol+magic.
- Filters: spread default 80 points plus spread <= 10% of M1 ATR (both configurable), broker-server session 07:00–20:00, margin preflight rejects if estimated margin exceeds 80% of free margin.
- Automatic break-even: default trigger at +1.0R; SL moves to entry (optional offset in broker points), only in the protective direction and subject to broker stop/freeze constraints.
- No grid, martingale, averaging down or recovery sizing.

## Why these filters exist
ADX attempts to avoid weak directional structure; candle-body/ATR rejects very small trigger candles; margin preflight avoids sending orders that consume nearly all free margin. They can also reduce trade frequency and may not improve expectancy. Validate thresholds with out-of-sample data rather than optimizing on one period.

## Known limitations
No economic-calendar/news feed, tick-level liquidity model, volatility regime percentile, partial close or trailing stop. Break-even modification is best-effort and can be rejected by broker stop/freeze rules. Emergency liquidation is best-effort and cannot overcome broker/network/market unavailability. Spread, slippage, commission and swap must be modeled realistically.

## Validation gate
Compile in MetaEditor, run real-tick Strategy Tester, inspect every retcode and sizing case, test out-of-sample periods and forward-test on demo. No profitability or production-readiness claim is made.