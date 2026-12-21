# Risk management

## Initial limits
- Nominal risk per trade: 2% of current equity.
- Reference balance: USD 1,000; 2% is approximately USD 20 when equity is $1,000.
- Daily equity loss limit: 4% of the recorded day-start equity; block new entries after the limit is reached.
- Maximum open positions: one per symbol and EA magic number.
- Maximum entries per day: five.
- Spread must pass both the absolute points cap and the relative spread-to-M1-ATR cap (default 10%).
- No martingale, grid, lot multiplier or loss recovery.

## Position sizing
The EA calculates stop price from ATR and uses `OrderCalcProfit` for a one-lot hypothetical loss between entry and stop. Volume is then:
`risk_cash / abs(loss_for_1_lot)`
It is rounded down to the broker's volume step and constrained by min/max volume. If the minimum lot would exceed the risk budget, the EA skips the trade.

## Automatic break-even
The EA can move the stop to entry after the configured favorable R multiple (default 1.0R). An optional point offset can place the stop slightly beyond entry, but it does not guarantee net breakeven after commission, swap, spread or slippage. The manager only tightens stops and respects broker stop/freeze distances. If the modification is rejected or terminal connectivity is lost, the original broker-side SL remains in place.

## Important caveats
The 2% is a planned risk estimate, not a guaranteed maximum. Gaps, slippage, spread widening, execution failures and broker contract specifications can cause a larger realized loss. The daily baseline is stored in a terminal Global Variable; test restart/day-rollover behavior on the target terminal. Broker server time controls the session and daily boundary.

## Required validation
1. Verify contract size, tick size/value, volume min/max/step and account currency.
2. Test risk sizing for both long and short trades and multiple account balances.
3. Test spread spikes, missing history, disconnections, rejected orders and market gaps.
4. Backtest real ticks, then out-of-sample and demo forward-test.
5. Do not enable live trading until results and operational safeguards have been independently reviewed.
