"""Parsers for trade history CSV/TSV exports, audit logs, and parameter sweeps."""

from __future__ import annotations

import csv
import json
from datetime import datetime
from pathlib import Path
from typing import Any

from .models import AuditEntry, TradeRecord

_DATETIME_FORMATS = (
    "%Y-%m-%d %H:%M:%S",
    "%Y.%m.%d %H:%M:%S",
    "%Y-%m-%dT%H:%M:%S",
    "%Y-%m-%d %H:%M",
    "%Y.%m.%d %H:%M",
    "%Y/%m/%d %H:%M:%S",
    "%Y-%m-%d",
    "%Y.%m.%d",
)


def parse_datetime(raw: str) -> datetime:
    text = raw.strip()
    if text.endswith("Z"):
        text = text[:-1]
    for fmt in _DATETIME_FORMATS:
        try:
            return datetime.strptime(text, fmt)
        except ValueError:
            continue
    return datetime.fromisoformat(text)


def _normalize_header(name: str) -> str:
    return name.strip().lower().replace(" ", "_").replace("-", "_").replace(".", "_")


def _pick(row: dict[str, str], aliases: tuple[str, ...], default: str = "") -> str:
    for key in aliases:
        if key in row and row[key] is not None and row[key].strip() != "":
            return row[key].strip()
    return default


def _to_float(raw: str, default: float = 0.0) -> float:
    text = raw.strip().replace(" ", "").replace(",", "")
    if text == "":
        return default
    return float(text)


def _to_optional_float(raw: str) -> float | None:
    text = raw.strip().replace(" ", "").replace(",", "")
    if text == "":
        return None
    val = float(text)
    return val if val != 0.0 else None


def _detect_delimiter(sample: str) -> str:
    if "\t" in sample and sample.count("\t") >= sample.count(","):
        return "\t"
    if ";" in sample and sample.count(";") > sample.count(","):
        return ";"
    return ","


def load_trades_csv(path: str | Path) -> list[TradeRecord]:
    """Load closed trades from a CSV/TSV file with flexible MT5/generic headers."""
    file_path = Path(path)
    content = file_path.read_text(encoding="utf-8-sig")
    if not content.strip():
        return []

    delimiter = _detect_delimiter(content.splitlines()[0])
    reader = csv.DictReader(content.splitlines(), delimiter=delimiter)
    trades: list[TradeRecord] = []

    for idx, raw_row in enumerate(reader, start=1):
        row = {_normalize_header(k): (v or "") for k, v in raw_row.items() if k is not None}
        ticket = _pick(row, ("ticket", "position", "position_id", "deal", "id"), str(idx))
        symbol = _pick(row, ("symbol", "instrument"), "XAUUSD")
        side_raw = _pick(row, ("side", "type", "direction", "order_type"), "").upper()
        if side_raw in ("BUY", "LONG", "1", "OP_BUY"):
            side = "BUY"
        elif side_raw in ("SELL", "SHORT", "-1", "OP_SELL"):
            side = "SELL"
        else:
            raise ValueError(f"Row {idx}: unrecognized trade side '{side_raw}'")

        volume = _to_float(_pick(row, ("volume", "lots", "lot", "size"), "0"))
        entry_time_str = _pick(row, ("entry_time", "open_time", "time_in", "time_open", "time"))
        exit_time_str = _pick(row, ("exit_time", "close_time", "time_out", "time_close"), entry_time_str)
        if not entry_time_str:
            raise ValueError(f"Row {idx}: missing entry_time / open_time")

        entry_time = parse_datetime(entry_time_str)
        exit_time = parse_datetime(exit_time_str)
        entry_price = _to_float(_pick(row, ("entry_price", "open_price", "price_in", "price"), "0"))
        exit_price = _to_float(_pick(row, ("exit_price", "close_price", "price_out"), str(entry_price)))
        profit = _to_float(_pick(row, ("profit", "pnl", "gross_profit"), "0"))
        commission = _to_float(_pick(row, ("commission", "comm"), "0"))
        swap = _to_float(_pick(row, ("swap", "rollover"), "0"))
        sl = _to_optional_float(_pick(row, ("sl", "stop_loss", "s_l"), ""))
        tp = _to_optional_float(_pick(row, ("tp", "take_profit", "t_p"), ""))
        risk_cash = _to_optional_float(_pick(row, ("risk_cash", "initial_risk", "risk"), ""))
        comment = _pick(row, ("comment", "note"), "")

        trades.append(
            TradeRecord(
                ticket=ticket,
                symbol=symbol,
                side=side,
                volume=volume,
                entry_time=entry_time,
                exit_time=exit_time,
                entry_price=entry_price,
                exit_price=exit_price,
                profit=profit,
                commission=commission,
                swap=swap,
                stop_loss=sl,
                take_profit=tp,
                risk_cash=risk_cash,
                comment=comment,
            )
        )

    trades.sort(key=lambda t: (t.exit_time, t.entry_time, t.ticket))
    return trades


def load_audit_csv(path: str | Path) -> list[AuditEntry]:
    """Load structured audit entries written by mt5/Include/Agents/AuditLogger.mqh."""
    file_path = Path(path)
    content = file_path.read_text(encoding="utf-8-sig")
    if not content.strip():
        return []

    reader = csv.DictReader(content.splitlines())
    entries: list[AuditEntry] = []
    for raw_row in reader:
        row = {_normalize_header(k): (v or "") for k, v in raw_row.items() if k is not None}
        ts_raw = _pick(row, ("timestamp", "time"))
        if not ts_raw:
            continue
        entries.append(
            AuditEntry(
                timestamp=parse_datetime(ts_raw),
                stage=_pick(row, ("stage",), "UNKNOWN").upper(),
                status=_pick(row, ("status",), "UNKNOWN").upper(),
                symbol=_pick(row, ("symbol",), ""),
                magic=int(_to_float(_pick(row, ("magic",), "0"))),
                direction=int(_to_float(_pick(row, ("direction",), "0"))),
                volume=_to_float(_pick(row, ("volume",), "0")),
                price=_to_float(_pick(row, ("price",), "0")),
                sl=_to_float(_pick(row, ("sl",), "0")),
                tp=_to_float(_pick(row, ("tp",), "0")),
                spread_points=_to_float(_pick(row, ("spread_points",), "0")),
                atr=_to_float(_pick(row, ("atr",), "0")),
                adx=_to_float(_pick(row, ("adx",), "0")),
                rsi=_to_float(_pick(row, ("rsi",), "0")),
                slippage_points=_to_float(_pick(row, ("slippage_points",), "0")),
                retcode=int(_to_float(_pick(row, ("retcode",), "0"))),
                reason=_pick(row, ("reason",), ""),
            )
        )
    return entries


def load_sweep_json(path: str | Path) -> dict[str, list[dict[str, Any]]]:
    """Load parameter sensitivity sweep results from JSON.

    Expected shape:
    {
      "stop_atr_multiplier": [
        {"value": 1.25, "net_profit": 120.0, "profit_factor": 1.32},
        ...
      ]
    }
    """
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError("Sweep JSON must map parameter names to lists of result dicts")
    return data
