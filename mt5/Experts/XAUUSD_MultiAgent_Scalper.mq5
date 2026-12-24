//+------------------------------------------------------------------+
//| XAUUSD_MultiAgent_Scalper.mq5                                    |
//| Deterministic multi-role MT5 EA scaffold. Demo-test before use.  |
//+------------------------------------------------------------------+
#property strict
#property version   "0.10"
#property description "Balanced XAUUSD M1 pullback scalper with local risk veto"

#include <Trade/Trade.mqh>
CTrade trade;

input bool   InpAnalysisOnly      = true; // true: analyze/log signals; never submit orders
input double InpRiskPercent       = 2.0;
input double InpDailyLossLimitPct = 4.0;
input int    InpMaxTradesPerDay   = 5;
input int    InpMaxSpreadPoints   = 80;
input double InpMaxSpreadATRPercent = 10.0; // Spread must be <= this % of M1 ATR
input int    InpSessionStartHour  = 7;   // broker server time
input int    InpSessionEndHour    = 20;  // broker server time
input double InpStopATRMultiplier = 1.5;
input double InpTakeProfitR       = 1.5;
input ulong  InpMagic             = 26012201;
input int    InpDeviationPoints   = 30;
input double InpMinADX            = 18.0; // M5 trend-strength floor
input double InpMinBodyATR        = 0.25; // M1 signal candle body / ATR floor
input bool   InpUseBreakEven      = true;
input double InpBreakEvenTriggerR = 1.0;  // Move SL at this open-profit multiple
input int    InpBreakEvenOffsetPoints = 0; // Optional lock-in offset beyond entry

int hEma50 = INVALID_HANDLE, hEma200 = INVALID_HANDLE;
int hEma20 = INVALID_HANDLE, hRsi = INVALID_HANDLE, hAtr = INVALID_HANDLE;
int hAdx = INVALID_HANDLE;
datetime lastM1Bar = 0;
string gvPrefix, dayKey;
double dayStartEquity = 0.0;
int tradesToday = 0;

// Return the terminal date key (broker server calendar).
string DateKey()
{
   MqlDateTime t; TimeToStruct(TimeCurrent(), t);
   return StringFormat("%04d%02d%02d", t.year, t.mon, t.day);
}

void LoadDailyState()
{
   string key = gvPrefix + "_equity_" + DateKey();
   if(GlobalVariableCheck(key))
      dayStartEquity = GlobalVariableGet(key);
   else
   {
      dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
      GlobalVariableSet(key, dayStartEquity);
   }
   string countKey = gvPrefix + "_trades_" + DateKey();
   tradesToday = GlobalVariableCheck(countKey) ? (int)GlobalVariableGet(countKey) : 0;
}

void SaveTradeCount()
{
   GlobalVariableSet(gvPrefix + "_trades_" + DateKey(), tradesToday);
}

bool ReadValue(const int handle, const int buffer, const int shift, double &value)
{
   double v[];
   ArraySetAsSeries(v, true);
   if(CopyBuffer(handle, buffer, shift, 1, v) != 1) return false;
   value = v[0];
   return MathIsValidNumber(value) && value != EMPTY_VALUE;
}

bool ReadClose(ENUM_TIMEFRAMES tf, int shift, double &value)
{
   double c[];
   ArraySetAsSeries(c, true);
   if(CopyClose(_Symbol, tf, shift, 1, c) != 1) return false;
   value = c[0];
   return MathIsValidNumber(value) && value > 0;
}

bool IsNewM1Bar()
{
   datetime t = iTime(_Symbol, PERIOD_M1, 0);
   if(t <= 0 || t == lastM1Bar) return false;
   lastM1Bar = t;
   return true;
}

bool SessionAllowed()
{
   MqlDateTime t; TimeToStruct(TimeCurrent(), t);
   if(InpSessionStartHour == InpSessionEndHour) return true;
   if(InpSessionStartHour < InpSessionEndHour)
      return (t.hour >= InpSessionStartHour && t.hour < InpSessionEndHour);
   return (t.hour >= InpSessionStartHour || t.hour < InpSessionEndHour);
}

bool HasOurPosition()
{
   for(int i = PositionsTotal()-1; i >= 0; --i)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0 && PositionGetString(POSITION_SYMBOL) == _Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
         return true;
   }
   return false;
}

void CloseOurPositions(const string why)
{
   for(int i = PositionsTotal()-1; i >= 0; --i)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket > 0 && PositionGetString(POSITION_SYMBOL) == _Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
      {
         if(!trade.PositionClose(ticket))
            Print("Emergency close failed: ", why, " retcode=", trade.ResultRetcode(),
                  " ", trade.ResultRetcodeDescription());
         else
            Print("Position closed by risk supervisor: ", why);
      }
   }
}

bool RiskGuard(string &reason)
{
   LoadDailyState();
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(dayStartEquity <= 0) { reason = "Invalid daily equity baseline"; return false; }
   double ddPct = 100.0 * (dayStartEquity - eq) / dayStartEquity;
   if(ddPct >= InpDailyLossLimitPct)
   {
      reason = "Daily equity loss limit reached";
      if(!InpAnalysisOnly) CloseOurPositions(reason);
      return false;
   }
   if(tradesToday >= InpMaxTradesPerDay) { reason = "Daily trade limit reached"; return false; }
   if(HasOurPosition()) { reason = "Position already open"; return false; }
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.ask <= tick.bid)
   { reason = "Invalid tick"; return false; }
   double spreadPts = (tick.ask - tick.bid) / _Point;
   if(spreadPts > InpMaxSpreadPoints) { reason = "Absolute spread filter"; return false; }
   double currentAtr = 0.0;
   if(!ReadValue(hAtr, 0, 1, currentAtr) || currentAtr <= 0)
   { reason = "ATR unavailable for relative spread check"; return false; }
   double spreadAtrPct = 100.0 * (tick.ask - tick.bid) / currentAtr;
   if(spreadAtrPct > InpMaxSpreadATRPercent)
   { reason = "Spread too large relative to ATR"; return false; }
   if(!SessionAllowed()) { reason = "Outside server-time session"; return false; }
   reason = "Approved";
   return true;
}

// Risk sizing in account currency using broker-calculated one-lot loss.
double CalculateVolume(ENUM_ORDER_TYPE orderType, double entry, double stop)
{
   double riskCash = AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPercent / 100.0;
   if(riskCash <= 0) return 0.0;
   double pnl = 0.0;
   if(!OrderCalcProfit(orderType, _Symbol, 1.0, entry, stop, pnl)) return 0.0;
   double lossPerLot = MathAbs(pnl);
   if(lossPerLot <= 0) return 0.0;

   double raw = riskCash / lossPerLot;
   double vMin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vMax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0 || vMin <= 0 || vMax < vMin) return 0.0;

   // Round down. Never force minimum volume if it breaches risk budget.
   double volume = MathFloor(raw / step + 1e-9) * step;
   if(volume < vMin) return 0.0;
   volume = MathMin(volume, vMax);
   int digits = 2;
   if(step >= 1.0) digits = 0;
   else if(step >= 0.1) digits = 1;
   else if(step >= 0.01) digits = 2;
   else if(step >= 0.001) digits = 3;
   else digits = 4;
   return NormalizeDouble(volume, digits);
}


void ManageBreakEven()
{
   if(!InpUseBreakEven || InpBreakEvenTriggerR <= 0) return;
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.ask <= tick.bid) return;
   int stopsLevel = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   int freezeLevel = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   double minDistance = MathMax(stopsLevel, freezeLevel) * _Point;

   for(int i = PositionsTotal()-1; i >= 0; --i)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;

      ENUM_POSITION_TYPE side = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);
      if(openPrice <= 0 || currentTP <= 0) continue;

      double initialRisk = MathAbs(currentTP - openPrice) / InpTakeProfitR;
      if(initialRisk <= 0) continue;
      double marketPrice = (side == POSITION_TYPE_BUY) ? tick.bid : tick.ask;
      double favorableMove = (side == POSITION_TYPE_BUY)
                             ? marketPrice - openPrice : openPrice - marketPrice;
      if(favorableMove < initialRisk * InpBreakEvenTriggerR) continue;

      double offset = InpBreakEvenOffsetPoints * _Point;
      double newSL = (side == POSITION_TYPE_BUY) ? openPrice + offset : openPrice - offset;
      newSL = NormalizeDouble(newSL, _Digits);

      // Only tighten protection; never move SL farther from market.
      if(side == POSITION_TYPE_BUY)
      {
         if(currentSL > 0 && newSL <= currentSL + _Point * 0.5) continue;
         if(marketPrice - newSL < minDistance) continue;
      }
      else if(side == POSITION_TYPE_SELL)
      {
         if(currentSL > 0 && newSL >= currentSL - _Point * 0.5) continue;
         if(newSL - marketPrice < minDistance) continue;
      }
      else continue;

      if(trade.PositionModify(ticket, newSL, currentTP))
      {
         uint rc = trade.ResultRetcode();
         if(rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_NO_CHANGES)
            Print("Break-even applied. Ticket=", ticket, " SL=", newSL);
         else
            Print("Break-even modify not confirmed. Ticket=", ticket, " retcode=", rc,
                  " ", trade.ResultRetcodeDescription());
      }
      else
         Print("Break-even request failed. Ticket=", ticket, " retcode=",
               trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
   }
}

void EvaluateAndTrade()
{
   string reason;
   if(!RiskGuard(reason)) { Print("Risk/Supervisor veto: ", reason); return; }

   // Regime Agent: completed M5 candle only.
   double ema50, ema200, m5Close, adx, plusDI, minusDI;
   if(!ReadValue(hEma50, 0, 1, ema50) ||
      !ReadValue(hEma200, 0, 1, ema200) ||
      !ReadClose(PERIOD_M5, 1, m5Close) ||
      !ReadValue(hAdx, 0, 1, adx) ||
      !ReadValue(hAdx, 1, 1, plusDI) ||
      !ReadValue(hAdx, 2, 1, minusDI)) return;
   // Regime Agent rejects weak/indecisive trends; ADX is directional-neutral.
   if(adx < InpMinADX) return;

   int direction = 0;
   if(ema50 > ema200 && m5Close > ema50 && plusDI > minusDI) direction = 1;
   if(ema50 < ema200 && m5Close < ema50 && minusDI > plusDI) direction = -1;
   if(direction == 0) return;

   // Signal Agent: EMA20 reclaim/loss + RSI confirmation on closed M1 bars.
   double emaNow, emaPrev, rsi, atr, closeNow, closePrev;
   if(!ReadValue(hEma20, 0, 1, emaNow) ||
      !ReadValue(hEma20, 0, 2, emaPrev) ||
      !ReadValue(hRsi, 0, 1, rsi) ||
      !ReadValue(hAtr, 0, 1, atr) ||
      !ReadClose(PERIOD_M1, 1, closeNow) ||
      !ReadClose(PERIOD_M1, 2, closePrev) || atr <= 0) return;

   double signalOpen = iOpen(_Symbol, PERIOD_M1, 1);
   double bodyAtr = MathAbs(closeNow - signalOpen) / atr;
   if(signalOpen <= 0 || bodyAtr < InpMinBodyATR) return;
   if(direction == 1 && closeNow <= signalOpen) return;
   if(direction == -1 && closeNow >= signalOpen) return;

   bool buySignal  = direction == 1 && closePrev <= emaPrev && closeNow > emaNow && rsi >= 52 && rsi <= 68;
   bool sellSignal = direction == -1 && closePrev >= emaPrev && closeNow < emaNow && rsi >= 32 && rsi <= 48;
   if(!buySignal && !sellSignal) return;

   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;
   ENUM_ORDER_TYPE type = buySignal ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double entry = buySignal ? tick.ask : tick.bid;
   double stopDist = atr * InpStopATRMultiplier;
   double sl = buySignal ? entry - stopDist : entry + stopDist;
   double tp = buySignal ? entry + stopDist * InpTakeProfitR : entry - stopDist * InpTakeProfitR;

   int stopsLevel = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   if(stopDist < stopsLevel * _Point) { Print("Stop distance below broker minimum"); return; }

   // Execution Agent preflight: ensure broker margin estimate is affordable.
   double volume = CalculateVolume(type, entry, sl);
   if(volume <= 0) { Print("Risk Agent veto: volume below minimum or sizing failed"); return; }
   double marginRequired = 0.0;
   if(!OrderCalcMargin(type, _Symbol, volume, entry, marginRequired) ||
      marginRequired <= 0 || marginRequired > AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.80)
   { Print("Execution Agent veto: insufficient free margin or margin calculation failed"); return; }

   if(InpAnalysisOnly)
   {
      double estimatedLoss = 0.0;
      double pnlAtStop = 0.0;
      if(OrderCalcProfit(type, _Symbol, volume, entry, sl, pnlAtStop))
         estimatedLoss = MathAbs(pnlAtStop);
      Print("ANALYSIS ONLY | signal=", (buySignal ? "BUY" : "SELL"),
            " entry=", DoubleToString(entry, _Digits),
            " SL=", DoubleToString(sl, _Digits),
            " TP=", DoubleToString(tp, _Digits),
            " volume=", DoubleToString(volume, 2),
            " estimatedRisk=", DoubleToString(estimatedLoss, 2),
            " accountCurrency. No order sent.");
      return;
   }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpDeviationPoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   bool sent = buySignal
      ? trade.Buy(volume, _Symbol, 0.0, NormalizeDouble(sl, _Digits), NormalizeDouble(tp, _Digits), "MA-XAU buy")
      : trade.Sell(volume, _Symbol, 0.0, NormalizeDouble(sl, _Digits), NormalizeDouble(tp, _Digits), "MA-XAU sell");

   if(sent && (trade.ResultRetcode() == TRADE_RETCODE_DONE ||
               trade.ResultRetcode() == TRADE_RETCODE_PLACED ||
               trade.ResultRetcode() == TRADE_RETCODE_DONE_PARTIAL))
   {
      tradesToday++;
      SaveTradeCount();
      Print("Execution accepted. Retcode=", trade.ResultRetcode(), " volume=", volume);
   }
   else
      Print("Execution failed. Retcode=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
}

int OnInit()
{
   if(InpRiskPercent <= 0 || InpRiskPercent > 2.0 ||
      InpDailyLossLimitPct <= 0 || InpMaxTradesPerDay < 1 ||
      InpStopATRMultiplier <= 0 || InpTakeProfitR <= 0 ||
      InpMinADX < 0 || InpMinBodyATR < 0 || InpMaxSpreadATRPercent <= 0 ||
      InpBreakEvenTriggerR <= 0 || InpBreakEvenOffsetPoints < 0)
   {
      Print("Invalid inputs. Risk is capped at 2% per trade in this baseline.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if(!InpAnalysisOnly && (!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) ||
      !MQLInfoInteger(MQL_TRADE_ALLOWED)))
   {
      Print("Algo trading is not enabled in terminal/EA settings.");
      return INIT_FAILED;
   }

   gvPrefix = "MAXAU_" + _Symbol + "_" + (string)InpMagic;
   dayKey = DateKey();
   LoadDailyState();

   hEma50  = iMA(_Symbol, PERIOD_M5, 50, 0, MODE_EMA, PRICE_CLOSE);
   hEma200 = iMA(_Symbol, PERIOD_M5, 200, 0, MODE_EMA, PRICE_CLOSE);
   hEma20  = iMA(_Symbol, PERIOD_M1, 20, 0, MODE_EMA, PRICE_CLOSE);
   hRsi    = iRSI(_Symbol, PERIOD_M1, 14, PRICE_CLOSE);
   hAtr    = iATR(_Symbol, PERIOD_M1, 14);
   hAdx    = iADX(_Symbol, PERIOD_M5, 14);

   if(hEma50 == INVALID_HANDLE || hEma200 == INVALID_HANDLE ||
      hEma20 == INVALID_HANDLE || hRsi == INVALID_HANDLE || hAtr == INVALID_HANDLE ||
      hAdx == INVALID_HANDLE)
   {
      Print("Indicator initialization failed.");
      return INIT_FAILED;
   }
   trade.SetExpertMagicNumber(InpMagic);
   Print("XAUUSD Multi-Agent Scalper initialized on ", _Symbol,
         ". Use Strategy Tester and demo before any live deployment.");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(hEma50 != INVALID_HANDLE) IndicatorRelease(hEma50);
   if(hEma200 != INVALID_HANDLE) IndicatorRelease(hEma200);
   if(hEma20 != INVALID_HANDLE) IndicatorRelease(hEma20);
   if(hRsi != INVALID_HANDLE) IndicatorRelease(hRsi);
   if(hAtr != INVALID_HANDLE) IndicatorRelease(hAtr);
   if(hAdx != INVALID_HANDLE) IndicatorRelease(hAdx);
}

void OnTick()
{
   ManageBreakEven();
   // Reset daily baseline/counters on broker-server date rollover.
   string today = DateKey();
   if(today != dayKey)
   {
      dayKey = today;
      LoadDailyState();
   }
   if(IsNewM1Bar()) EvaluateAndTrade();
}
