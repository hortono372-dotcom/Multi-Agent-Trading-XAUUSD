# Demo deployment and validation checklist

## Current automation behavior
The EA evaluates signals on each new M1 bar using closed candles. If all filters pass, it calculates volume from a 2% equity risk budget and submits a market order with broker-side stop loss and take profit. The broker/terminal manages those exits while the EA is running; the EA does not need to remain online for already accepted server-side SL/TP orders, but the terminal must remain online for new signals and EA-supervisor actions.

The supervisor blocks new trades after the daily equity loss threshold and attempts to close any open position belonging to this symbol and magic number when that threshold is breached. A failed close is logged and must be investigated; no software can guarantee execution during market closure, disconnection, or broker rejection.

## Before demo activation
- [ ] Compile in MetaEditor and resolve all compiler warnings/errors.
- [ ] Confirm the chart symbol is the broker's exact gold symbol (XAUUSD, GOLD, or suffix).
- [ ] Confirm account currency and contract/tick specifications.
- [ ] Calibrate `InpMaxSpreadPoints` to broker digits and typical live spread.
- [ ] Verify server-time session hours.
- [ ] Verify volume rounding and estimated loss for BUY and SELL with several stop distances.
- [ ] Verify stop/freeze levels and filling mode.
- [ ] Test daily rollover, terminal restart, reconnect, rejected order, spread spike and daily loss close.
- [ ] Run Strategy Tester with real ticks, commission and conservative slippage.
- [ ] Run out-of-sample tests and demo forward testing.

## Live trading gate
Do not enable on a live account until compile, test, and demo evidence has been reviewed. Initial 2% risk is an estimate based on broker-calculated loss at the stop price. Slippage, gaps and execution conditions can cause realized losses to exceed it.
