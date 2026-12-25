//+------------------------------------------------------------------+
//| SignalAgent.mqh                                                  |
//| Agent 2: Deterministic M1 EMA pullback/reclaim + RSI + candle    |
//| body quality filter. Authority: Propose only (never orders).     |
//+------------------------------------------------------------------+
#ifndef MAXAU_SIGNAL_AGENT_MQH
#define MAXAU_SIGNAL_AGENT_MQH

#include "AgentTypes.mqh"

class CSignalAgent
{
private:
   AgentConfig m_cfg;
   int         m_hEmaPullback;
   int         m_hRsi;
   int         m_hAtr;
   int         m_digits;
   bool        m_initialized;

   bool HasEnoughBars(const int handle, const int minBars) const
   {
      if(handle == INVALID_HANDLE) return false;
      return BarsCalculated(handle) >= minBars;
   }

public:
   CSignalAgent()
      : m_hEmaPullback(INVALID_HANDLE),
        m_hRsi(INVALID_HANDLE),
        m_hAtr(INVALID_HANDLE),
        m_digits(2),
        m_initialized(false)
   {
   }

   ~CSignalAgent()
   {
      Release();
   }

   bool Init(const AgentConfig &cfg, string &error)
   {
      Release();
      m_cfg    = cfg;
      m_digits = (int)SymbolInfoInteger(m_cfg.symbol, SYMBOL_DIGITS);
      if(m_digits < 0) m_digits = 2;

      m_hEmaPullback = iMA(m_cfg.symbol, m_cfg.entryTimeframe, m_cfg.emaPullback,
                           0, MODE_EMA, PRICE_CLOSE);
      m_hRsi         = iRSI(m_cfg.symbol, m_cfg.entryTimeframe, m_cfg.rsiPeriod,
                            PRICE_CLOSE);
      m_hAtr         = iATR(m_cfg.symbol, m_cfg.entryTimeframe, m_cfg.atrPeriod);

      if(m_hEmaPullback == INVALID_HANDLE ||
         m_hRsi         == INVALID_HANDLE ||
         m_hAtr         == INVALID_HANDLE)
      {
         Release();
         error = "Failed to initialize Signal Agent indicator handles";
         return false;
      }

      m_initialized = true;
      error = "";
      return true;
   }

   void Release()
   {
      if(m_hEmaPullback != INVALID_HANDLE) { IndicatorRelease(m_hEmaPullback); m_hEmaPullback = INVALID_HANDLE; }
      if(m_hRsi         != INVALID_HANDLE) { IndicatorRelease(m_hRsi);         m_hRsi         = INVALID_HANDLE; }
      if(m_hAtr         != INVALID_HANDLE) { IndicatorRelease(m_hAtr);         m_hAtr         = INVALID_HANDLE; }
      m_initialized = false;
   }

   // Exposed so Risk Management Agent shares the single ATR handle for relative spread checks.
   bool ReadCurrentATR(double &atrOut) const
   {
      atrOut = 0.0;
      if(!m_initialized || !HasEnoughBars(m_hAtr, m_cfg.atrPeriod + 2))
         return false;
      double val = 0.0;
      if(!ReadIndicatorValue(m_hAtr, 0, 1, val) || val <= 0.0)
         return false;
      atrOut = val;
      return true;
   }

   SignalProposal Evaluate(const RegimeDecision &regime, const MarketSnapshot &snapshot) const
   {
      SignalProposal prop;
      prop.Reset();

      if(!m_initialized)
      {
         prop.status = DECISION_ERROR;
         prop.reason = "Signal agent not initialized";
         return prop;
      }

      if(regime.status != DECISION_PASS || regime.direction == REGIME_NEUTRAL)
      {
         prop.status = DECISION_SKIP;
         prop.reason = "No active regime direction";
         return prop;
      }

      if(!snapshot.valid)
      {
         prop.status = DECISION_VETO;
         prop.reason = "Invalid market snapshot";
         return prop;
      }

      if(!HasEnoughBars(m_hEmaPullback, m_cfg.emaPullback + 3) ||
         !HasEnoughBars(m_hRsi, m_cfg.rsiPeriod + 3) ||
         !HasEnoughBars(m_hAtr, m_cfg.atrPeriod + 3))
      {
         prop.status = DECISION_VETO;
         prop.reason = "Insufficient calculated M1 signal bars";
         return prop;
      }

      prop.barTime = iTime(m_cfg.symbol, m_cfg.entryTimeframe, 1);
      if(prop.barTime <= 0)
      {
         prop.status = DECISION_VETO;
         prop.reason = "Entry M1 closed bar timestamp unavailable";
         return prop;
      }

      if(!ReadIndicatorValue(m_hEmaPullback, 0, 1, prop.emaNow) ||
         !ReadIndicatorValue(m_hEmaPullback, 0, 2, prop.emaPrev) ||
         !ReadIndicatorValue(m_hRsi, 0, 1, prop.rsi) ||
         !ReadIndicatorValue(m_hAtr, 0, 1, prop.atr) ||
         !ReadBarClose(m_cfg.symbol, m_cfg.entryTimeframe, 1, prop.closeNow) ||
         !ReadBarClose(m_cfg.symbol, m_cfg.entryTimeframe, 2, prop.closePrev) ||
         !ReadBarOpen(m_cfg.symbol, m_cfg.entryTimeframe, 1, prop.openNow))
      {
         prop.status = DECISION_VETO;
         prop.reason = "Unavailable or invalid signal indicator/bar data";
         return prop;
      }

      if(prop.atr <= 0.0 || prop.emaNow <= 0.0 || prop.emaPrev <= 0.0)
      {
         prop.status = DECISION_VETO;
         prop.reason = "Non-positive ATR or pullback EMA value";
         return prop;
      }

      // Candle body quality test relative to ATR.
      prop.bodyAtr = MathAbs(prop.closeNow - prop.openNow) / prop.atr;
      if(prop.bodyAtr < m_cfg.minBodyAtr)
      {
         prop.status = DECISION_SKIP;
         prop.reason = StringFormat("Trigger candle body/ATR %.3f below floor %.3f",
                                    prop.bodyAtr, m_cfg.minBodyAtr);
         return prop;
      }

      bool isLong = (regime.direction == REGIME_LONG);
      if(isLong)
      {
         if(prop.closeNow <= prop.openNow)
         {
            prop.status = DECISION_SKIP;
            prop.reason = "Long trigger candle did not close bullish";
            return prop;
         }
         bool reclaimed = (prop.closePrev <= prop.emaPrev && prop.closeNow > prop.emaNow);
         if(!reclaimed)
         {
            prop.status = DECISION_SKIP;
            prop.reason = "No M1 EMA pullback reclaim for LONG";
            return prop;
         }
         if(prop.rsi < m_cfg.rsiLongMin || prop.rsi > m_cfg.rsiLongMax)
         {
            prop.status = DECISION_SKIP;
            prop.reason = StringFormat("RSI %.2f outside LONG band [%.1f, %.1f]",
                                       prop.rsi, m_cfg.rsiLongMin, m_cfg.rsiLongMax);
            return prop;
         }
      }
      else
      {
         if(prop.closeNow >= prop.openNow)
         {
            prop.status = DECISION_SKIP;
            prop.reason = "Short trigger candle did not close bearish";
            return prop;
         }
         bool lostEma = (prop.closePrev >= prop.emaPrev && prop.closeNow < prop.emaNow);
         if(!lostEma)
         {
            prop.status = DECISION_SKIP;
            prop.reason = "No M1 EMA pullback break for SHORT";
            return prop;
         }
         if(prop.rsi < m_cfg.rsiShortMin || prop.rsi > m_cfg.rsiShortMax)
         {
            prop.status = DECISION_SKIP;
            prop.reason = StringFormat("RSI %.2f outside SHORT band [%.1f, %.1f]",
                                       prop.rsi, m_cfg.rsiShortMin, m_cfg.rsiShortMax);
            return prop;
         }
      }

      prop.direction     = regime.direction;
      prop.orderType     = isLong ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      prop.proposedEntry = isLong ? snapshot.tick.ask : snapshot.tick.bid;
      prop.stopDistance  = prop.atr * m_cfg.stopAtrMultiplier;
      if(prop.stopDistance <= 0.0 || prop.proposedEntry <= 0.0)
      {
         prop.status = DECISION_VETO;
         prop.reason = "Invalid computed stop distance or entry price";
         return prop;
      }

      double tpDist = prop.stopDistance * m_cfg.takeProfitR;
      prop.stopLoss = NormalizeDouble(isLong ? prop.proposedEntry - prop.stopDistance
                                             : prop.proposedEntry + prop.stopDistance,
                                      m_digits);
      prop.takeProfit = NormalizeDouble(isLong ? prop.proposedEntry + tpDist
                                               : prop.proposedEntry - tpDist,
                                        m_digits);
      prop.status = DECISION_PASS;
      prop.reason = StringFormat("%s proposal: RSI=%.2f body/ATR=%.2f stopDist=%.*f",
                                 DirectionToString(prop.direction),
                                 prop.rsi,
                                 prop.bodyAtr,
                                 m_digits,
                                 prop.stopDistance);
      return prop;
   }
};

#endif // MAXAU_SIGNAL_AGENT_MQH
