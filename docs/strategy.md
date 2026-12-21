# XAUUSD balanced scalping strategy

## Instruments and timeframes
- Intended symbol: broker's XAUUSD symbol (suffixes must be configured by attaching EA to the exact chart symbol).
- Regime timeframe: M5.
- Entry timeframe: M1.
- Decisions use completed candles only; entries are evaluated once per new M1 bar.

## Regime filter
- Long bias: M5 EMA(50) > EMA(200), and last completed close above EMA(50).
- Short bias: M5 EMA(50) < EMA(200), and last completed close below EMA(50).
- Otherwise neutral; do not trade.

## Entry trigger
- Long: bullish regime, previous completed M1 close at/below EMA(20), latest completed M1 close above EMA(20), and RSI(14) between 52 and 68.
- Short: bearish regime, previous completed M1 close at/above EMA(20), latest completed M1 close below EMA(20), and RSI(14) between 32 and 48.
- ATR(14) on M1 must be valid. Initial stop distance = 1.5 × ATR.
- Take-profit distance = 1.5 × initial stop distance (1.5R).

## Filters and execution
- Maximum spread is an input in broker points; default 80 points is only a starting placeholder and must be calibrated to the broker's XAUUSD quote precision.
- One open position per symbol and magic number.
- Server-time trading window defaults to 07:00–20:00; adjust for broker time and liquidity.
- No entry on incomplete bars. No averaging down, grid, martingale or recovery sizing.

## Known limitations
The baseline has no news calendar, volatility-event classifier, dynamic spread percentile, partial close, break-even or trailing stop. These are candidates for later research, not assumptions of profitability. Backtest across different volatility regimes and include realistic spread, commission and slippage.
