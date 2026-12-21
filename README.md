# Multi-Agent XAUUSD Scalping EA (MT5)

A research-first MetaTrader 5 Expert Advisor scaffold for XAUUSD. Initial profile: balanced, 2% nominal risk per trade, and a $1,000 reference balance.

> **Status: development scaffold — not production-ready.** Compile, backtest with broker-specific tick data, run out-of-sample tests, and forward-test on demo before any live use. Trading gold can lose money rapidly; the 2% setting is a ceiling target, not a guarantee of loss containment during gaps/slippage.

## Initial strategy
- M5 EMA 50/200 trend filter.
- M1 EMA 20 pullback + RSI(14) confirmation.
- ATR(14)-based stop distance; target 1.5R.
- Spread, one-position, daily-loss and session guards.
- Position sizing via `OrderCalcProfit` to estimate loss per lot in account currency.

## Repository map
- `mt5/Experts/XAUUSD_MultiAgent_Scalper.mq5` — EA implementation.
- `docs/strategy.md` — entry/exit rules and assumptions.
- `docs/risk-management.md` — risk controls and sizing.
- `docs/architecture.md` — multi-agent responsibilities and deterministic hand-off.
- `agents/README.md` — agent contracts and orchestration.
- `config/defaults.json` — initial parameter profile.

## Build
1. Copy the MQ5 file into MetaTrader 5 `MQL5/Experts/`.
2. Open it in MetaEditor and compile.
3. Attach to an XAUUSD M1 chart; enable Algo Trading only in a demo account initially.
4. Verify symbol digits, tick value, contract specification, spread, and broker server time.
5. Run Strategy Tester using real ticks and realistic commission/slippage.

## Safety defaults
- Risk per trade: 2% of current equity.
- Daily equity drawdown stop: 4% from day-start equity.
- Maximum one open position for this EA/symbol.
- No martingale, grid, averaging down, or automatic lot escalation.
- EA blocks new entries if sizing or market data cannot be validated.

This project is software research, not investment advice or a return guarantee.
