//+------------------------------------------------------------------+
//| RiskManagementAgent.mqh                                          |
//| Agent 3: Deterministic Risk Management Agent (FINAL VETO).       |
//| Enforces daily equity DD, trade cap, single-position rule,       |
//| absolute & ATR-relative spread caps, session window, and         |
//| safe downward-rounded OrderCalcProfit position sizing.           |
//| No martingale, grid, averaging down, or recovery multipliers.    |
//+------------------------------------------------------------------+
#ifndef MAXAU_RISK_MANAGEMENT_AGENT_MQH
#define MAXAU_RISK_MANAGEMENT_AGENT_MQH

#include "AgentTypes.mqh"

class CRiskManagementAgent
{
private:
   AgentConfig m_cfg;
   string      m_gvPrefix;
   DailyState  m_daily;
   double      m_point;
   bool        m_initialized;

   string EquityKey(const string dk) const
   {
      return m_gvPrefix + "_equity_" + dk;
   }

   string TradesKey(const string dk) const
   {
      return m_gvPrefix + "_trades_" + dk;
   }

public:
   CRiskManagementAgent()
      : m_gvPrefix(""),
        m_point(0.01),
        m_initialized(false)
   {
      m_daily.Reset();
   }

   bool Init(const AgentConfig &cfg, const datetime serverTime, string &error)
   {
      m_cfg      = cfg;
      m_gvPrefix = "MAXAU_" + m_cfg.symbol + "_" + StringFormat("%I64u", m_cfg.magicNumber);
      m_point    = SymbolInfoDouble(m_cfg.symbol, SYMBOL_POINT);
      if(!IsFinitePositive(m_point))
      {
         error = "Invalid SYMBOL_POINT for risk agent";
         return false;
      }

      m_daily.Reset();
      SyncDailyState(serverTime);
      m_initialized = true;
      error = "";
      return true;
   }

   // Loads or initializes broker-server daily baseline & trade count.
   // Never caches a non-positive equity baseline.
   void SyncDailyState(const datetime serverTime)
   {
      string today = BuildDateKey(serverTime);
      if(m_daily.dayKey != today)
      {
         m_daily.dayKey         = today;
         m_daily.dayStartEquity = 0.0;
         m_daily.tradesToday    = 0;
         m_daily.baselineValid  = false;
      }

      string eqKey = EquityKey(today);
      if(GlobalVariableCheck(eqKey))
      {
         double stored = GlobalVariableGet(eqKey);
         if(IsFinitePositive(stored))
         {
            m_daily.dayStartEquity = stored;
            m_daily.baselineValid  = true;
         }
      }
      else
      {
         double currentEq = AccountInfoDouble(ACCOUNT_EQUITY);
         if(IsFinitePositive(currentEq))
         {
            m_daily.dayStartEquity = currentEq;
            m_daily.baselineValid  = true;
            GlobalVariableSet(eqKey, currentEq);
         }
      }

      string trKey = TradesKey(today);
      if(GlobalVariableCheck(trKey))
      {
         int storedCount = (int)MathRound(GlobalVariableGet(trKey));
         m_daily.tradesToday = MathMax(0, storedCount);
      }
      else
      {
         m_daily.tradesToday = 0;
      }
   }

   void RecordExecutedTrade(const datetime serverTime)
   {
      SyncDailyState(serverTime);
      m_daily.tradesToday++;
      GlobalVariableSet(TradesKey(m_daily.dayKey), (double)m_daily.tradesToday);
   }

   DailyState GetDailyState() const
   {
      return m_daily;
   }

   bool IsSessionAllowed(const datetime serverTime) const
   {
      MqlDateTime t;
      TimeToStruct(serverTime, t);
      if(m_cfg.sessionStartHour == m_cfg.sessionEndHour)
         return true; // 24h mode when start == end
      if(m_cfg.sessionStartHour < m_cfg.sessionEndHour)
         return (t.hour >= m_cfg.sessionStartHour && t.hour < m_cfg.sessionEndHour);
      // Overnight session window (e.g., 22 -> 06)
      return (t.hour >= m_cfg.sessionStartHour || t.hour < m_cfg.sessionEndHour);
   }

   // Continuous tick-level daily drawdown check for Supervisor emergency stop.
   bool CheckDailyDrawdown(const datetime serverTime,
                           bool &breached,
                           double &drawdownPct,
                           string &reason)
   {
      breached    = false;
      drawdownPct = 0.0;
      if(!m_initialized)
      {
         reason = "Risk agent not initialized";
         return false;
      }

      SyncDailyState(serverTime);
      double eq = AccountInfoDouble(ACCOUNT_EQUITY);
      if(!m_daily.baselineValid || !IsFinitePositive(m_daily.dayStartEquity) || !IsFinitePositive(eq))
      {
         reason = "Invalid daily equity baseline or current equity";
         return false;
      }

      drawdownPct = 100.0 * (m_daily.dayStartEquity - eq) / m_daily.dayStartEquity;
      if(drawdownPct >= m_cfg.dailyLossLimitPct)
      {
         breached = true;
         reason   = StringFormat("Daily equity loss limit reached (DD=%.2f%% >= %.2f%%)",
                                 drawdownPct, m_cfg.dailyLossLimitPct);
         return false;
      }

      reason = "Daily drawdown within limit";
      return true;
   }

   // Stage 3a: Entry pre-guards before running Regime/Signal pipeline.
   RiskDecision EvaluatePreTrade(const MarketSnapshot &snapshot,
                                 const double currentAtr,
                                 const datetime serverTime)
   {
      RiskDecision dec;
      dec.Reset();

      if(!m_initialized)
      {
         dec.status = DECISION_ERROR;
         dec.reason = "Risk agent not initialized";
         return dec;
      }

      SyncDailyState(serverTime);
      dec.equity         = AccountInfoDouble(ACCOUNT_EQUITY);
      dec.dayStartEquity = m_daily.dayStartEquity;
      dec.tradesToday    = m_daily.tradesToday;
      dec.openPositions  = CountSymbolMagicPositions(m_cfg.symbol, m_cfg.magicNumber);

      bool ddBreached = false;
      string ddReason = "";
      if(!CheckDailyDrawdown(serverTime, ddBreached, dec.drawdownPercent, ddReason))
      {
         dec.status            = DECISION_VETO;
         dec.dailyLossBreached = ddBreached;
         dec.reason            = ddReason;
         return dec;
      }

      if(dec.tradesToday >= m_cfg.maxTradesPerDay)
      {
         dec.status = DECISION_VETO;
         dec.reason = StringFormat("Daily trade limit reached (%d/%d)",
                                   dec.tradesToday, m_cfg.maxTradesPerDay);
         return dec;
      }

      if(dec.openPositions >= m_cfg.maxPositions)
      {
         dec.status = DECISION_VETO;
         dec.reason = StringFormat("Position limit active (%d/%d)",
                                   dec.openPositions, m_cfg.maxPositions);
         return dec;
      }

      if(!snapshot.valid || snapshot.tick.ask <= snapshot.tick.bid || snapshot.tick.bid <= 0.0)
      {
         dec.status = DECISION_VETO;
         dec.reason = "Invalid market tick for risk validation";
         return dec;
      }

      double spreadPrice = snapshot.tick.ask - snapshot.tick.bid;
      dec.spreadPoints   = spreadPrice / m_point;
      if(dec.spreadPoints > (double)m_cfg.maxSpreadPoints)
      {
         dec.status = DECISION_VETO;
         dec.reason = StringFormat("Absolute spread veto (%.1f > %d pts)",
                                   dec.spreadPoints, m_cfg.maxSpreadPoints);
         return dec;
      }

      if(!IsFinitePositive(currentAtr))
      {
         dec.status = DECISION_VETO;
         dec.reason = "ATR unavailable for relative spread check";
         return dec;
      }

      dec.spreadAtrPercent = 100.0 * spreadPrice / currentAtr;
      if(dec.spreadAtrPercent > m_cfg.maxSpreadAtrPercent)
      {
         dec.status = DECISION_VETO;
         dec.reason = StringFormat("Volatility-adjusted spread veto (%.2f%% > %.2f%% of ATR)",
                                   dec.spreadAtrPercent, m_cfg.maxSpreadAtrPercent);
         return dec;
      }

      if(!IsSessionAllowed(serverTime))
      {
         dec.status = DECISION_VETO;
         dec.reason = StringFormat("Outside broker-server session [%02d:00, %02d:00)",
                                   m_cfg.sessionStartHour, m_cfg.sessionEndHour);
         return dec;
      }

      dec.status = DECISION_PASS;
      dec.reason = "Pre-trade risk checks passed";
      return dec;
   }

   // Stage 3b: Final veto & deterministic position sizing for a SignalProposal.
   RiskDecision ApproveAndSize(const SignalProposal &proposal,
                               const MarketSnapshot &snapshot,
                               const datetime serverTime)
   {
      RiskDecision dec = EvaluatePreTrade(snapshot, proposal.atr, serverTime);
      if(dec.status != DECISION_PASS)
         return dec;

      if(proposal.status != DECISION_PASS || proposal.direction == REGIME_NEUTRAL)
      {
         dec.status = DECISION_VETO;
         dec.reason = "Signal proposal is not actionable";
         return dec;
      }

      double entry = (proposal.orderType == ORDER_TYPE_BUY) ? snapshot.tick.ask : snapshot.tick.bid;
      double sl    = proposal.stopLoss;

      // Verify SL lies on the protective side of the entry price.
      if((proposal.orderType == ORDER_TYPE_BUY && sl >= entry) ||
         (proposal.orderType == ORDER_TYPE_SELL && sl <= entry))
      {
         dec.status = DECISION_VETO;
         dec.reason = "Proposed SL is not on the protective side of entry";
         return dec;
      }

      // Guard broker stop-distance requirement early in sizing.
      long stopsLevel = SymbolInfoInteger(m_cfg.symbol, SYMBOL_TRADE_STOPS_LEVEL);
      double minStopDist = (stopsLevel > 0) ? (double)stopsLevel * m_point : 0.0;
      if(MathAbs(entry - sl) < minStopDist)
      {
         dec.status = DECISION_VETO;
         dec.reason = StringFormat("Stop distance %.5f below broker stops level %.5f",
                                   MathAbs(entry - sl), minStopDist);
         return dec;
      }

      // Validate contract specs before computing lot size.
      double tickValue = SymbolInfoDouble(m_cfg.symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(m_cfg.symbol, SYMBOL_TRADE_TICK_SIZE);
      double vMin      = SymbolInfoDouble(m_cfg.symbol, SYMBOL_VOLUME_MIN);
      double vMax      = SymbolInfoDouble(m_cfg.symbol, SYMBOL_VOLUME_MAX);
      double step      = SymbolInfoDouble(m_cfg.symbol, SYMBOL_VOLUME_STEP);
      if(!IsFinitePositive(tickValue) || !IsFinitePositive(tickSize) ||
         !IsFinitePositive(step) || !IsFinitePositive(vMin) ||
         !IsFinitePositive(vMax) || vMax < vMin)
      {
         dec.status = DECISION_VETO;
         dec.reason = "Broker symbol contract/volume specifications invalid";
         return dec;
      }

      double equity = AccountInfoDouble(ACCOUNT_EQUITY);
      dec.equity         = equity;
      dec.riskBudgetCash = equity * m_cfg.riskPercent / 100.0;
      if(!IsFinitePositive(dec.riskBudgetCash))
      {
         dec.status = DECISION_VETO;
         dec.reason = "Invalid risk budget cash amount";
         return dec;
      }

      double oneLotPnl = 0.0;
      if(!OrderCalcProfit(proposal.orderType, m_cfg.symbol, 1.0, entry, sl, oneLotPnl))
      {
         dec.status = DECISION_VETO;
         dec.reason = StringFormat("OrderCalcProfit failed (err=%d)", GetLastError());
         return dec;
      }

      dec.lossPerLot = MathAbs(oneLotPnl);
      if(!IsFinitePositive(dec.lossPerLot))
      {
         dec.status = DECISION_VETO;
         dec.reason = "Calculated loss per lot is non-positive";
         return dec;
      }

      // Round DOWN to volume step. Never force minimum lot if it exceeds risk budget.
      double rawVol = dec.riskBudgetCash / dec.lossPerLot;
      double volume = MathFloor(rawVol / step + 1e-9) * step;
      if(volume < vMin - 1e-9)
      {
         dec.status = DECISION_VETO;
         dec.reason = StringFormat("Safe volume %.4f below broker min %.4f (budget=%.2f loss/lot=%.2f)",
                                   rawVol, vMin, dec.riskBudgetCash, dec.lossPerLot);
         return dec;
      }

      volume = MathMin(volume, vMax);
      int volDigits = VolumeDigitsFromStep(step);
      volume = NormalizeDouble(volume, volDigits);

      // Final verification with the actual rounded volume.
      double actualPnl = 0.0;
      if(!OrderCalcProfit(proposal.orderType, m_cfg.symbol, volume, entry, sl, actualPnl))
      {
         dec.status = DECISION_VETO;
         dec.reason = StringFormat("OrderCalcProfit volume check failed (err=%d)", GetLastError());
         return dec;
      }

      dec.estimatedLossCash = MathAbs(actualPnl);
      if(!IsFinitePositive(dec.estimatedLossCash) ||
         dec.estimatedLossCash > dec.riskBudgetCash * 1.0001)
      {
         dec.status = DECISION_VETO;
         dec.reason = StringFormat("Estimated stop loss %.2f breaches risk budget %.2f",
                                   dec.estimatedLossCash, dec.riskBudgetCash);
         return dec;
      }

      dec.approvedVolume = volume;
      dec.status         = DECISION_PASS;
      dec.reason         = StringFormat("Approved vol=%.4f estLoss=%.2f budget=%.2f",
                                        dec.approvedVolume, dec.estimatedLossCash, dec.riskBudgetCash);
      return dec;
   }
};

#endif // MAXAU_RISK_MANAGEMENT_AGENT_MQH
