//+------------------------------------------------------------------+
//| MarketRegimeAgent.mqh                                            |
//| Agent 1: Deterministic M5 trend & directional-strength filter.   |
//| Authority: Veto (LONG / SHORT / NEUTRAL).                        |
//+------------------------------------------------------------------+
#ifndef MAXAU_MARKET_REGIME_AGENT_MQH
#define MAXAU_MARKET_REGIME_AGENT_MQH

#include "AgentTypes.mqh"

class CMarketRegimeAgent
{
private:
   AgentConfig m_cfg;
   int         m_hEmaFast;
   int         m_hEmaSlow;
   int         m_hAdx;
   bool        m_initialized;

   bool HasEnoughBars(const int handle, const int minBars) const
   {
      if(handle == INVALID_HANDLE) return false;
      return BarsCalculated(handle) >= minBars;
   }

public:
   CMarketRegimeAgent()
      : m_hEmaFast(INVALID_HANDLE),
        m_hEmaSlow(INVALID_HANDLE),
        m_hAdx(INVALID_HANDLE),
        m_initialized(false)
   {
   }

   ~CMarketRegimeAgent()
   {
      Release();
   }

   bool Init(const AgentConfig &cfg, string &error)
   {
      Release();
      m_cfg = cfg;

      m_hEmaFast = iMA(m_cfg.symbol, m_cfg.regimeTimeframe, m_cfg.emaRegimeFast,
                       0, MODE_EMA, PRICE_CLOSE);
      m_hEmaSlow = iMA(m_cfg.symbol, m_cfg.regimeTimeframe, m_cfg.emaRegimeSlow,
                       0, MODE_EMA, PRICE_CLOSE);
      m_hAdx     = iADX(m_cfg.symbol, m_cfg.regimeTimeframe, m_cfg.adxPeriod);

      if(m_hEmaFast == INVALID_HANDLE ||
         m_hEmaSlow == INVALID_HANDLE ||
         m_hAdx     == INVALID_HANDLE)
      {
         Release();
         error = "Failed to initialize Market Regime indicator handles";
         return false;
      }

      m_initialized = true;
      error = "";
      return true;
   }

   void Release()
   {
      if(m_hEmaFast != INVALID_HANDLE) { IndicatorRelease(m_hEmaFast); m_hEmaFast = INVALID_HANDLE; }
      if(m_hEmaSlow != INVALID_HANDLE) { IndicatorRelease(m_hEmaSlow); m_hEmaSlow = INVALID_HANDLE; }
      if(m_hAdx     != INVALID_HANDLE) { IndicatorRelease(m_hAdx);     m_hAdx     = INVALID_HANDLE; }
      m_initialized = false;
   }

   RegimeDecision Evaluate(const datetime serverTime) const
   {
      RegimeDecision dec;
      dec.Reset();

      if(!m_initialized)
      {
         dec.status = DECISION_ERROR;
         dec.reason = "Regime agent not initialized";
         return dec;
      }

      int minSlowBars = m_cfg.emaRegimeSlow + 2;
      if(!HasEnoughBars(m_hEmaFast, m_cfg.emaRegimeFast + 2) ||
         !HasEnoughBars(m_hEmaSlow, minSlowBars) ||
         !HasEnoughBars(m_hAdx, m_cfg.adxPeriod + 2))
      {
         dec.status = DECISION_VETO;
         dec.reason = "Insufficient calculated M5 regime bars";
         return dec;
      }

      dec.barTime = iTime(m_cfg.symbol, m_cfg.regimeTimeframe, 1);
      if(dec.barTime <= 0)
      {
         dec.status = DECISION_VETO;
         dec.reason = "Regime M5 closed bar timestamp unavailable";
         return dec;
      }

      if(m_cfg.maxBarAgeMultiplier > 0)
      {
         int tfSeconds = PeriodSeconds(m_cfg.regimeTimeframe);
         if(tfSeconds > 0 && serverTime > dec.barTime)
         {
            long age = (long)(serverTime - dec.barTime);
            // Closed bar shift=1 opens 1 bar ago and closes at current bar open.
            long maxAllowedAge = (long)tfSeconds * (long)(m_cfg.maxBarAgeMultiplier + 1);
            if(age > maxAllowedAge)
            {
               dec.status = DECISION_VETO;
               dec.reason = StringFormat("Stale regime bar (age=%I64ds)", age);
               return dec;
            }
         }
      }

      if(!ReadIndicatorValue(m_hEmaFast, 0, 1, dec.emaFast) ||
         !ReadIndicatorValue(m_hEmaSlow, 0, 1, dec.emaSlow) ||
         !ReadBarClose(m_cfg.symbol, m_cfg.regimeTimeframe, 1, dec.closePrice) ||
         !ReadIndicatorValue(m_hAdx, 0, 1, dec.adx) ||
         !ReadIndicatorValue(m_hAdx, 1, 1, dec.plusDI) ||
         !ReadIndicatorValue(m_hAdx, 2, 1, dec.minusDI))
      {
         dec.status = DECISION_VETO;
         dec.reason = "Unavailable or invalid regime indicator data";
         return dec;
      }

      if(dec.emaFast <= 0.0 || dec.emaSlow <= 0.0 || dec.closePrice <= 0.0)
      {
         dec.status = DECISION_VETO;
         dec.reason = "Non-positive regime price/EMA value";
         return dec;
      }

      if(dec.adx < m_cfg.minAdx)
      {
         dec.status = DECISION_VETO;
         dec.direction = REGIME_NEUTRAL;
         dec.reason = StringFormat("ADX %.2f below floor %.2f", dec.adx, m_cfg.minAdx);
         return dec;
      }

      if(dec.emaFast > dec.emaSlow && dec.closePrice > dec.emaFast)
      {
         if(dec.plusDI > dec.minusDI)
         {
            dec.status    = DECISION_PASS;
            dec.direction = REGIME_LONG;
            dec.reason    = StringFormat("LONG trend confirmed (ADX=%.2f DI+=%.2f DI-=%.2f)",
                                         dec.adx, dec.plusDI, dec.minusDI);
            return dec;
         }
         dec.status    = DECISION_VETO;
         dec.direction = REGIME_NEUTRAL;
         dec.reason    = StringFormat("Bullish EMA structure lacks DI confirmation (DI+=%.2f DI-=%.2f)",
                                      dec.plusDI, dec.minusDI);
         return dec;
      }

      if(dec.emaFast < dec.emaSlow && dec.closePrice < dec.emaFast)
      {
         if(dec.minusDI > dec.plusDI)
         {
            dec.status    = DECISION_PASS;
            dec.direction = REGIME_SHORT;
            dec.reason    = StringFormat("SHORT trend confirmed (ADX=%.2f DI+=%.2f DI-=%.2f)",
                                         dec.adx, dec.plusDI, dec.minusDI);
            return dec;
         }
         dec.status    = DECISION_VETO;
         dec.direction = REGIME_NEUTRAL;
         dec.reason    = StringFormat("Bearish EMA structure lacks DI confirmation (DI+=%.2f DI-=%.2f)",
                                      dec.plusDI, dec.minusDI);
         return dec;
      }

      dec.status    = DECISION_VETO;
      dec.direction = REGIME_NEUTRAL;
      dec.reason    = "Neutral EMA50/EMA200/close structure";
      return dec;
   }
};

#endif // MAXAU_MARKET_REGIME_AGENT_MQH
