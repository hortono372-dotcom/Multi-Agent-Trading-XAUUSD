//+------------------------------------------------------------------+
//| ExecutionAgent.mqh                                               |
//| Agent 4: Execution preflight, margin & OrderCheck verification,  |
//| broker submission, retcode/slippage auditing, and best-effort    |
//| emergency liquidation. Never increases approved volume or risk.  |
//+------------------------------------------------------------------+
#ifndef MAXAU_EXECUTION_AGENT_MQH
#define MAXAU_EXECUTION_AGENT_MQH

#include <Trade/Trade.mqh>
#include "AgentTypes.mqh"

class CExecutionAgent
{
private:
   AgentConfig m_cfg;
   CTrade      m_trade;
   double      m_point;
   int         m_digits;
   bool        m_initialized;

   bool IsSymbolDirectionAllowed(const ENUM_ORDER_TYPE orderType, string &reason) const
   {
      long mode = SymbolInfoInteger(m_cfg.symbol, SYMBOL_TRADE_MODE);
      if(mode == SYMBOL_TRADE_MODE_FULL) return true;
      if(mode == SYMBOL_TRADE_MODE_LONGONLY && orderType == ORDER_TYPE_BUY) return true;
      if(mode == SYMBOL_TRADE_MODE_SHORTONLY && orderType == ORDER_TYPE_SELL) return true;
      reason = StringFormat("Symbol trade mode %d disallows order type", (int)mode);
      return false;
   }

   ENUM_ORDER_TYPE_FILLING ResolveFillingMode() const
   {
      long flags = SymbolInfoInteger(m_cfg.symbol, SYMBOL_FILLING_MODE);
      if((flags & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
         return ORDER_FILLING_FOK;
      if((flags & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
         return ORDER_FILLING_IOC;
      return ORDER_FILLING_RETURN;
   }

   bool RunOrderCheckPreflight(const ENUM_ORDER_TYPE orderType,
                               const double volume,
                               const double price,
                               const double sl,
                               const double tp,
                               const string comment,
                               string &reason,
                               uint &retcode) const
   {
      MqlTradeRequest req = {};
      MqlTradeCheckResult chk = {};

      req.action       = TRADE_ACTION_DEAL;
      req.symbol       = m_cfg.symbol;
      req.volume       = volume;
      req.type         = orderType;
      req.price        = price;
      req.sl           = sl;
      req.tp           = tp;
      req.deviation    = (ulong)m_cfg.deviationPoints;
      req.magic        = m_cfg.magicNumber;
      req.comment      = comment;
      req.type_time    = ORDER_TIME_GTC;
      req.type_filling = ResolveFillingMode();

      if(!OrderCheck(req, chk))
      {
         retcode = chk.retcode;
         reason  = StringFormat("OrderCheck failed rc=%u (%s)", chk.retcode, chk.comment);
         return false;
      }

      retcode = chk.retcode;
      return true;
   }

public:
   CExecutionAgent()
      : m_point(0.01),
        m_digits(2),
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
         error = "Invalid symbol point/digits for execution agent";
         return false;
      }

      m_trade.SetExpertMagicNumber(m_cfg.magicNumber);
      m_trade.SetDeviationInPoints(m_cfg.deviationPoints);
      m_trade.SetTypeFillingBySymbol(m_cfg.symbol);
      m_trade.LogLevel(LOG_LEVEL_ERRORS);

      m_initialized = true;
      error = "";
      return true;
   }

   ExecutionResult Execute(const SignalProposal &proposal,
                           const RiskDecision &riskDecision)
   {
      ExecutionResult res;
      res.Reset();

      if(!m_initialized)
      {
         res.status = DECISION_ERROR;
         res.reason = "Execution agent not initialized";
         return res;
      }

      if(riskDecision.status != DECISION_PASS || !IsFinitePositive(riskDecision.approvedVolume))
      {
         res.status = DECISION_VETO;
         res.reason = "Risk approval missing or approved volume invalid";
         return res;
      }

      if(proposal.status != DECISION_PASS || proposal.direction == REGIME_NEUTRAL)
      {
         res.status = DECISION_VETO;
         res.reason = "Signal proposal not actionable";
         return res;
      }

      if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) ||
         !MQLInfoInteger(MQL_TRADE_ALLOWED))
      {
         res.status = DECISION_VETO;
         res.reason = "Algo trading permission disabled";
         return res;
      }

      string modeReason = "";
      if(!IsSymbolDirectionAllowed(proposal.orderType, modeReason))
      {
         res.status = DECISION_VETO;
         res.reason = modeReason;
         return res;
      }

      // Re-fetch live tick right before broker submission.
      MqlTick tick;
      if(!SymbolInfoTick(m_cfg.symbol, tick) || tick.ask <= tick.bid || tick.bid <= 0.0)
      {
         res.status = DECISION_VETO;
         res.reason = "Fresh tick unavailable at execution preflight";
         return res;
      }

      bool isBuy = (proposal.orderType == ORDER_TYPE_BUY);
      double entry = NormalizeDouble(isBuy ? tick.ask : tick.bid, m_digits);

      // Re-anchor SL/TP distance from fresh execution price while keeping approved risk distance.
      double stopDist = proposal.stopDistance;
      double tpDist   = stopDist * m_cfg.takeProfitR;
      double sl = NormalizeDouble(isBuy ? entry - stopDist : entry + stopDist, m_digits);
      double tp = NormalizeDouble(isBuy ? entry + tpDist   : entry - tpDist,   m_digits);

      // Re-check broker stop-distance requirement against fresh bid/ask.
      long stopsLevel = SymbolInfoInteger(m_cfg.symbol, SYMBOL_TRADE_STOPS_LEVEL);
      double minStopDist = (stopsLevel > 0) ? (double)stopsLevel * m_point : 0.0;
      double slDistFromMarket = isBuy ? (tick.bid - sl) : (sl - tick.ask);
      double tpDistFromMarket = isBuy ? (tp - tick.bid) : (tick.ask - tp);
      if(slDistFromMarket < minStopDist || tpDistFromMarket < minStopDist)
      {
         res.status = DECISION_VETO;
         res.reason = StringFormat("SL/TP distance below broker stops level (min=%.5f)", minStopDist);
         return res;
      }

      // Never exceed the volume approved by the Risk Management Agent.
      double volume = riskDecision.approvedVolume;
      double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
      double marginRequired = 0.0;
      if(!OrderCalcMargin(proposal.orderType, m_cfg.symbol, volume, entry, marginRequired) ||
         !IsFinitePositive(marginRequired))
      {
         res.status = DECISION_VETO;
         res.reason = "Margin calculation failed";
         return res;
      }

      res.marginRequired = marginRequired;
      res.freeMargin     = freeMargin;
      res.volume         = volume;
      res.requestedPrice = entry;
      res.stopLoss       = sl;
      res.takeProfit     = tp;

      if(!IsFinitePositive(freeMargin) ||
         marginRequired > freeMargin * (m_cfg.maxFreeMarginPercent / 100.0))
      {
         res.status = DECISION_VETO;
         res.reason = StringFormat("Margin veto (req=%.2f > %.0f%% of free=%.2f)",
                                   marginRequired, m_cfg.maxFreeMarginPercent, freeMargin);
         return res;
      }

      string comment = isBuy ? "MA-XAU buy" : "MA-XAU sell";
      if(m_cfg.useOrderCheck)
      {
         string chkReason = "";
         uint chkRetcode = 0;
         if(!RunOrderCheckPreflight(proposal.orderType, volume, entry, sl, tp,
                                    comment, chkReason, chkRetcode))
         {
            res.status  = DECISION_VETO;
            res.retcode = chkRetcode;
            res.reason  = chkReason;
            return res;
         }
      }

      m_trade.SetExpertMagicNumber(m_cfg.magicNumber);
      m_trade.SetDeviationInPoints(m_cfg.deviationPoints);
      m_trade.SetTypeFillingBySymbol(m_cfg.symbol);

      res.submitted = true;
      bool sent = isBuy
         ? m_trade.Buy(volume, m_cfg.symbol, 0.0, sl, tp, comment)
         : m_trade.Sell(volume, m_cfg.symbol, 0.0, sl, tp, comment);

      res.retcode            = m_trade.ResultRetcode();
      res.retcodeDescription = m_trade.ResultRetcodeDescription();
      res.orderTicket        = m_trade.ResultOrder();
      res.dealTicket         = m_trade.ResultDeal();
      res.executedPrice      = m_trade.ResultPrice();

      if(res.executedPrice > 0.0 && m_point > 0.0)
      {
         res.slippagePoints = isBuy
            ? (res.executedPrice - entry) / m_point
            : (entry - res.executedPrice) / m_point;
      }

      if(sent && (res.retcode == TRADE_RETCODE_DONE ||
                  res.retcode == TRADE_RETCODE_PLACED ||
                  res.retcode == TRADE_RETCODE_DONE_PARTIAL))
      {
         res.accepted = true;
         res.status   = DECISION_EXECUTED;
         res.reason   = StringFormat("Accepted rc=%u order=%I64u deal=%I64u fill=%.*f slip=%.1fpts",
                                     res.retcode, res.orderTicket, res.dealTicket,
                                     m_digits, res.executedPrice, res.slippagePoints);
         return res;
      }

      res.accepted = false;
      res.status   = DECISION_ERROR;
      res.reason   = StringFormat("Execution failed rc=%u (%s)",
                                  res.retcode, res.retcodeDescription);
      return res;
   }

   // Best-effort emergency close for all positions matching this EA symbol & magic.
   int CloseAllPositions(const string why, int &failedCount, uint &lastRetcode)
   {
      int closedCount = 0;
      failedCount = 0;
      lastRetcode = 0;

      m_trade.SetExpertMagicNumber(m_cfg.magicNumber);
      m_trade.SetDeviationInPoints(m_cfg.deviationPoints);
      m_trade.SetTypeFillingBySymbol(m_cfg.symbol);

      for(int i = PositionsTotal() - 1; i >= 0; --i)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_cfg.symbol ||
            (ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magicNumber)
            continue;

         if(m_trade.PositionClose(ticket))
         {
            uint rc = m_trade.ResultRetcode();
            lastRetcode = rc;
            if(rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_DONE_PARTIAL ||
               rc == TRADE_RETCODE_PLACED)
            {
               closedCount++;
               Print("[EXECUTION][CLOSE] Closed ticket=", ticket, " reason=", why);
            }
            else
            {
               failedCount++;
               Print("[EXECUTION][ERROR] Close unconfirmed ticket=", ticket,
                     " rc=", rc, " ", m_trade.ResultRetcodeDescription());
            }
         }
         else
         {
            failedCount++;
            lastRetcode = m_trade.ResultRetcode();
            Print("[EXECUTION][ERROR] Close failed ticket=", ticket,
                  " rc=", lastRetcode, " ", m_trade.ResultRetcodeDescription());
         }
      }
      return closedCount;
   }
};

#endif // MAXAU_EXECUTION_AGENT_MQH
