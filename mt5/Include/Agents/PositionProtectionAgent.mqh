//+------------------------------------------------------------------+
//| PositionProtectionAgent.mqh                                      |
//| Agent 5: Tick-level break-even position protection submodule.    |
//| Persists initial risk per ticket across restarts, only tightens  |
//| SL, respects broker stop/freeze levels, and throttles retries.   |
//+------------------------------------------------------------------+
#ifndef MAXAU_POSITION_PROTECTION_AGENT_MQH
#define MAXAU_POSITION_PROTECTION_AGENT_MQH

#include <Trade/Trade.mqh>
#include "AgentTypes.mqh"

struct TicketRetryState
{
   ulong    ticket;
   datetime lastAttempt;
};

class CPositionProtectionAgent
{
private:
   AgentConfig      m_cfg;
   CTrade           m_trade;
   double           m_point;
   int              m_digits;
   string           m_riskGvPrefix;
   TicketRetryState m_retries[];
   bool             m_initialized;

   string RiskKey(const ulong ticket) const
   {
      return m_riskGvPrefix + StringFormat("%I64u", ticket);
   }

   bool CanAttemptModify(const ulong ticket, const datetime now) const
   {
      if(m_cfg.protectionCooldownSec <= 0) return true;
      int n = ArraySize(m_retries);
      for(int i = 0; i < n; ++i)
      {
         if(m_retries[i].ticket == ticket)
            return (now - m_retries[i].lastAttempt >= m_cfg.protectionCooldownSec);
      }
      return true;
   }

   void RecordAttempt(const ulong ticket, const datetime now)
   {
      int n = ArraySize(m_retries);
      for(int i = 0; i < n; ++i)
      {
         if(m_retries[i].ticket == ticket)
         {
            m_retries[i].lastAttempt = now;
            return;
         }
      }
      ArrayResize(m_retries, n + 1);
      m_retries[n].ticket      = ticket;
      m_retries[n].lastAttempt = now;
   }

   void RemoveRetryState(const ulong ticket)
   {
      int n = ArraySize(m_retries);
      for(int i = n - 1; i >= 0; --i)
      {
         if(m_retries[i].ticket == ticket)
         {
            for(int j = i; j < n - 1; ++j)
               m_retries[j] = m_retries[j + 1];
            ArrayResize(m_retries, n - 1);
            return;
         }
      }
   }

   double LoadInitialRisk(const ulong ticket,
                          const double openPrice,
                          const double currentSL,
                          const double currentTP) const
   {
      string key = RiskKey(ticket);
      if(GlobalVariableCheck(key))
      {
         double stored = GlobalVariableGet(key);
         if(IsFinitePositive(stored))
            return stored;
      }

      // Fallback when restarted without stored initial-risk GV.
      if(IsFinitePositive(currentTP) && m_cfg.takeProfitR > 0.0)
      {
         double derived = MathAbs(currentTP - openPrice) / m_cfg.takeProfitR;
         if(IsFinitePositive(derived))
            return derived;
      }

      if(IsFinitePositive(currentSL))
      {
         double fromSl = MathAbs(openPrice - currentSL);
         if(IsFinitePositive(fromSl))
            return fromSl;
      }

      return 0.0;
   }

   bool IsPositionTicketOpen(const ulong ticket) const
   {
      for(int i = PositionsTotal() - 1; i >= 0; --i)
      {
         if(PositionGetTicket(i) == ticket)
            return true;
      }
      return false;
   }

public:
   CPositionProtectionAgent()
      : m_point(0.01),
        m_digits(2),
        m_riskGvPrefix(""),
        m_initialized(false)
   {
   }

   bool Init(const AgentConfig &cfg, string &error)
   {
      m_cfg    = cfg;
      m_point  = SymbolInfoDouble(m_cfg.symbol, SYMBOL_POINT);
      m_digits = (int)SymbolInfoInteger(m_cfg.symbol, SYMBOL_DIGITS);
      if(!IsFinitePositive(m_point) || m_digits < 0)
      {
         error = "Invalid symbol point/digits for protection agent";
         return false;
      }

      m_riskGvPrefix = "MAXAU_IR_" + m_cfg.symbol + "_" + StringFormat("%I64u", m_cfg.magicNumber) + "_";
      m_trade.SetExpertMagicNumber(m_cfg.magicNumber);
      m_trade.LogLevel(LOG_LEVEL_ERRORS);
      ArrayResize(m_retries, 0);
      m_initialized = true;
      error = "";
      return true;
   }

   // Record initial 1R distance right after execution fill.
   void RecordInitialRisk(const ulong ticket, const double initialRiskPrice)
   {
      if(!m_initialized || ticket == 0 || !IsFinitePositive(initialRiskPrice))
         return;
      GlobalVariableSet(RiskKey(ticket), initialRiskPrice);
   }

   // Remove metadata for positions that are no longer open.
   void CleanupClosedTickets()
   {
      if(!m_initialized) return;

      for(int i = ArraySize(m_retries) - 1; i >= 0; --i)
      {
         ulong t = m_retries[i].ticket;
         if(!IsPositionTicketOpen(t))
            RemoveRetryState(t);
      }

      int totalGvs = GlobalVariablesTotal();
      int prefixLen = StringLen(m_riskGvPrefix);
      for(int i = totalGvs - 1; i >= 0; --i)
      {
         string name = GlobalVariableName(i);
         if(StringFind(name, m_riskGvPrefix, 0) != 0) continue;
         string ticketStr = StringSubstr(name, prefixLen);
         ulong ticket = (ulong)StringToInteger(ticketStr);
         if(ticket > 0 && !IsPositionTicketOpen(ticket))
            GlobalVariableDel(name);
      }
   }

   // Evaluate and apply break-even protection; returns count of events emitted.
   int ManagePositions(const datetime serverTime, ProtectionEvent &events[])
   {
      ArrayResize(events, 0);
      if(!m_initialized || !m_cfg.useBreakEven || m_cfg.breakEvenTriggerR <= 0.0)
         return 0;

      MqlTick tick;
      if(!SymbolInfoTick(m_cfg.symbol, tick) || tick.ask <= tick.bid || tick.bid <= 0.0)
         return 0;

      long stopsLevel  = SymbolInfoInteger(m_cfg.symbol, SYMBOL_TRADE_STOPS_LEVEL);
      long freezeLevel = SymbolInfoInteger(m_cfg.symbol, SYMBOL_TRADE_FREEZE_LEVEL);
      double minStopDist   = (stopsLevel  > 0) ? (double)stopsLevel  * m_point : 0.0;
      double minFreezeDist = (freezeLevel > 0) ? (double)freezeLevel * m_point : 0.0;
      double minReqDist    = MathMax(minStopDist, minFreezeDist);

      for(int i = PositionsTotal() - 1; i >= 0; --i)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_cfg.symbol ||
            (ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magicNumber)
            continue;

         ENUM_POSITION_TYPE side = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
         double currentSL = PositionGetDouble(POSITION_SL);
         double currentTP = PositionGetDouble(POSITION_TP);
         if(!IsFinitePositive(openPrice)) continue;

         double initialRisk = LoadInitialRisk(ticket, openPrice, currentSL, currentTP);
         if(!IsFinitePositive(initialRisk)) continue;

         double marketPrice = (side == POSITION_TYPE_BUY) ? tick.bid : tick.ask;
         double favorableMove = (side == POSITION_TYPE_BUY)
            ? (marketPrice - openPrice)
            : (openPrice - marketPrice);

         if(favorableMove < initialRisk * m_cfg.breakEvenTriggerR)
            continue;

         double offset = (double)m_cfg.breakEvenOffsetPoints * m_point;
         double newSL  = NormalizeDouble((side == POSITION_TYPE_BUY) ? (openPrice + offset)
                                                                     : (openPrice - offset),
                                         m_digits);

         // Only tighten SL; never move it farther from market.
         if(side == POSITION_TYPE_BUY)
         {
            if(currentSL > 0.0 && newSL <= currentSL + m_point * 0.5) continue;
            if(marketPrice - newSL < minReqDist) continue;
            // Respect freeze zone for existing SL/TP as well.
            if(currentSL > 0.0 && minFreezeDist > 0.0 && (marketPrice - currentSL) < minFreezeDist) continue;
            if(currentTP > 0.0 && minFreezeDist > 0.0 && (currentTP - marketPrice) < minFreezeDist) continue;
         }
         else if(side == POSITION_TYPE_SELL)
         {
            if(currentSL > 0.0 && newSL >= currentSL - m_point * 0.5) continue;
            if(newSL - marketPrice < minReqDist) continue;
            if(currentSL > 0.0 && minFreezeDist > 0.0 && (currentSL - marketPrice) < minFreezeDist) continue;
            if(currentTP > 0.0 && minFreezeDist > 0.0 && (marketPrice - currentTP) < minFreezeDist) continue;
         }
         else
         {
            continue;
         }

         if(!CanAttemptModify(ticket, serverTime))
            continue;

         RecordAttempt(ticket, serverTime);

         ProtectionEvent ev;
         ev.Reset();
         ev.ticket        = ticket;
         ev.openPrice     = openPrice;
         ev.oldSL         = currentSL;
         ev.newSL         = newSL;
         ev.currentTP     = currentTP;
         ev.favorableMove = favorableMove;
         ev.initialRisk   = initialRisk;

         if(m_trade.PositionModify(ticket, newSL, currentTP))
         {
            ev.retcode = m_trade.ResultRetcode();
            if(ev.retcode == TRADE_RETCODE_DONE || ev.retcode == TRADE_RETCODE_NO_CHANGES)
            {
               ev.status = DECISION_MODIFIED;
               ev.reason = StringFormat("Break-even applied ticket=%I64u SL=%.*f",
                                        ticket, m_digits, newSL);
            }
            else
            {
               ev.status = DECISION_ERROR;
               ev.reason = StringFormat("Break-even unconfirmed ticket=%I64u rc=%u (%s)",
                                        ticket, ev.retcode, m_trade.ResultRetcodeDescription());
            }
         }
         else
         {
            ev.retcode = m_trade.ResultRetcode();
            ev.status  = DECISION_ERROR;
            ev.reason  = StringFormat("Break-even request failed ticket=%I64u rc=%u (%s)",
                                      ticket, ev.retcode, m_trade.ResultRetcodeDescription());
         }

         int sz = ArraySize(events);
         ArrayResize(events, sz + 1);
         events[sz] = ev;
      }

      return ArraySize(events);
   }
};

#endif // MAXAU_POSITION_PROTECTION_AGENT_MQH
