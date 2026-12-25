# Offline QA / Backtest Agent (`qa/`)

Offline-only validation agent for **Multi-Agent-Trading-XAUUSD**. It never places trades, connects to a broker, or modifies live risk parameters.

## Capabilities
- Parses closed trade exports (CSV/TSV with flexible MT5 or generic column aliases).
- Parses structured CSV audit logs emitted by `mt5/Include/Agents/AuditLogger.mqh`.
- Computes performance metrics: win rate, profit factor, payoff ratio, expectancy ($ and R), max drawdown ($ and %), Sharpe/Sortino per trade, loss streaks, BUY/SELL split, and hourly PnL distribution.
- Audits risk-contract compliance: max concurrent positions, max entries/day, daily equity drawdown breach days, missing SL/TP, and oversized risk trades.
- Evaluates chronological in-sample vs. out-of-sample splits.
- Runs cost stress tests across mild, moderate, and severe spread/commission/slippage scenarios.
- Evaluates parameter-sweep JSON files to flag narrow curve-fit peaks.
- Produces a `PASS` / `REVIEW` / `REJECT` verdict in Markdown and/or JSON.

## Usage
```bash
python3 -m qa.qa_agent \
  --trades path/to/trades.csv \
  --audit-log path/to/MAXAU_audit_XAUUSD_26012201.csv \
  --sweep path/to/sweep.json \
  --config config/defaults.json \
  --output-md qa_report.md \
  --output-json qa_report.json
```

### Expected trade CSV columns
Required: `side` (BUY/SELL/LONG/SHORT), `entry_time`, `profit`.
Optional (aliases supported): `ticket`, `symbol`, `volume`/`lots`, `exit_time`/`close_time`, `entry_price`/`open_price`, `exit_price`/`close_price`, `commission`, `swap`, `sl`/`stop_loss`, `tp`/`take_profit`, `risk_cash`.

### Parameter sweep JSON shape
```json
{
  "stop_atr_multiplier": [
    {"value": 1.25, "net_profit": 110.0, "profit_factor": 1.28},
    {"value": 1.50, "net_profit": 140.0, "profit_factor": 1.35}
  ]
}
```

## Running tests
```bash
PYTHONPATH=. pytest -v qa/tests
```
No third-party runtime dependencies are required beyond the Python standard library (`pytest` is only used for tests).
