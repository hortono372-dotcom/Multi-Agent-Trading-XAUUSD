//+------------------------------------------------------------------+
//| SupervisorAgent.mqh                                              |
//| Agent 6: Deterministic pipeline coordinator and state supervisor.|
//| Pipeline:                                                        |
//|   Market Data -> Risk Pre-Guard -> Regime -> Signal              |
//|   -> Risk Final Veto & Sizing -> Execution Preflight -> Audit    |
//+------------------------------------------------------------------+
#ifndef MAXAU_SUPERVISOR_AGENT_MQH
#define MAXAU_SUPERVISOR_AGENT_MQH

#include "AgentTypes.mqh"
#include "AuditLogger.mqh"
#include "MarketRegimeAgent.mqh"
#include "SignalAgent.mqh"
#include "RiskManagementAgent.mqh"
#include "ExecutionAgent.mqh"
#include "PositionProtectionAgent.mqh"

class CSupervisorAgent
{
private:
   AgentConfig              m_cfg;
   CAuditLogger             m_audit;
   CMarketRegimeAgent       m_regime;
   CSignalAgent             m_signal;
   CRiskManagementAgent     m_risk;
   CExecutionAgent          m_execution;
   CPositionProtectionAgent m_protection;

   datetime                 m_lastEntryBarTime;
   string                   m_lastDayKey;
   datetime                 m_lastEmergencyAttempt;
   bool                     m_dailyHalted;
   bool                     m_initialized;

   bool CaptureMarketSnapshot(const datetime serverTime, MarketSnapshot &snap) const
   {
      snap.Reset();
      double point = SymbolInfoDouble(m_cfg.symbol, SYMBOL_POINT);
      if(!IsFinitePositive(point))
      {
         snap.reason = "Invalid symbol point";
         return false;
      }

      if(!SymbolInfoTick(m_cfg.symbol, snap.tick))
      {
         snap.reason = "SymbolInfoTick failed";
         return false;
      }

      if(!IsFinitePositive(snap.tick.bid) || !IsFinitePositive(snap.tick.ask) ||
         snap.tick.ask <= snap.tick.bid)
      {
         snap.reason = "Invalid bid/ask tick values";
         return false;
      }

      snap.spreadPoints   = (snap.tick.ask - snap.tick.bid) / point;
      snap.m1BarTime      = iTime(m_cfg.symbol, m_cfg.entryTimeframe, 0);
      snap.m5BarTime      = iTime(m_cfg.symbol, m_cfg.regimeTimeframe, 0);
      snap.tickAgeSeconds = (serverTime > snap.tick.time) ? (long)(serverTime - snap.tick.time) : 0;

      if(m_cfg.maxTickAgeSeconds > 0 && snap.tickAgeSeconds > m_cfg.maxTickAgeSeconds)
      {
         snap.reason = StringFormat("Stale tick (age=%I64ds > %ds)",
                                    snap.tickAgeSeconds, m_cfg.maxTickAgeSeconds);
         return false;
      }

      if(snap.m1BarTime <= 0 || snap.m5BarTime <= 0)
      {
         snap.reason = "Bar timestamps unavailable";
         return false;
      }

      snap.valid  = true;
      snap.reason = "Market snapshot valid";
      return true;
   }

   bool IsNewEntryBar()
   {
      datetime t = iTime(m_cfg.symbol, m_cfg.entryTimeframe, 0);
      if(t <= 0 || t == m_lastEntryBarTime) return false;
      m_lastEntryBarTime = t;
      return true;
   }

   void CheckContinuousRiskGuard(const datetime serverTime)
   {
      bool breached = false;
      double ddPct = 0.0;
      string ddReason = "";
      m_risk.CheckDailyDrawdown(serverTime, breached, ddPct, ddReason);
      if(!breached) return;

      if(!m_dailyHalted)
      {
         m_dailyHalted = true;
         m_audit.LogSimple(STAGE_SUPERVISOR, DECISION_VETO, ddReason);
      }

      int openCount = CountSymbolMagicPositions(m_cfg.symbol, m_cfg.magicNumber);
      if(openCount <= 0) return;

      if(m_cfg.emergencyRetryCooldownSec > 0 &&
         m_lastEmergencyAttempt > 0 &&
         (serverTime - m_lastEmergencyAttempt) < m_cfg.emergencyRetryCooldownSec)
      {
         return;
      }

      m_lastEmergencyAttempt = serverTime;
      int failed = 0;
      uint lastRc = 0;
      int closed = m_execution.CloseAllPositions(ddReason, failed, lastRc);
      if(closed > 0)
      {
         m_audit.LogSimple(STAGE_SUPERVISOR, DECISION_EXECUTED,
                           StringFormat("Emergency closed %d position(s): %s", closed, ddReason),
                           lastRc);
      }
      if(failed > 0)
      {
         m_audit.LogSimple(STAGE_SUPERVISOR, DECISION_ERROR,
                           StringFormat("Emergency close failed for %d position(s): %s", failed, ddReason),
                           lastRc);
      }
   }

   void RunProtection(const datetime serverTime)
   {
      ProtectionEvent events[];
      int count = m_protection.ManagePositions(serverTime, events);
      for(int i = 0; i < count; ++i)
      {
         AuditRecord rec;
         rec.Reset();
         rec.timestamp = serverTime;
         rec.stage     = STAGE_PROTECTION;
         rec.status    = events[i].status;
         rec.symbol    = m_cfg.symbol;
         rec.magic     = m_cfg.magicNumber;
         rec.price     = events[i].openPrice;
         rec.stopLoss  = events[i].newSL;
         rec.takeProfit= events[i].currentTP;
         rec.retcode   = events[i].retcode;
         rec.reason    = events[i].reason;
         m_audit.Log(rec);
      }
   }

   void RunEntryPipeline(const datetime serverTime)
   {
      if(m_dailyHalted)
      {
         m_audit.LogSimple(STAGE_SUPERVISOR, DECISION_VETO, "Trading halted after daily equity loss limit");
         return;
      }

      if(!MQLInfoInteger(MQL_TESTER) && !TerminalInfoInteger(TERMINAL_CONNECTED))
      {
         m_audit.LogSimple(STAGE_MARKET_DATA, DECISION_VETO, "Terminal disconnected from broker");
         return;
      }

      // Stage 0: Market snapshot validation
      MarketSnapshot snap;
      if(!CaptureMarketSnapshot(serverTime, snap))
      {
         m_audit.LogSimple(STAGE_MARKET_DATA, DECISION_VETO, snap.reason);
         return;
      }

      // Stage 1: Risk pre-trade guard (cheap fail-closed gates + ATR-relative spread)
      double currentAtr = 0.0;
      m_signal.ReadCurrentATR(currentAtr);
      RiskDecision preRisk = m_risk.EvaluatePreTrade(snap, currentAtr, serverTime);
      if(preRisk.status != DECISION_PASS)
      {
         if(preRisk.dailyLossBreached)
         {
            m_dailyHalted = true;
            CheckContinuousRiskGuard(serverTime);
         }
         AuditRecord rRec;
         rRec.Reset();
         rRec.timestamp    = serverTime;
         rRec.stage        = STAGE_RISK;
         rRec.status       = preRisk.status;
         rRec.symbol       = m_cfg.symbol;
         rRec.magic        = m_cfg.magicNumber;
         rRec.spreadPoints = preRisk.spreadPoints;
         rRec.atr          = currentAtr;
         rRec.reason       = preRisk.reason;
         m_audit.Log(rRec);
         return;
      }

      // Stage 2: Market Regime Agent
      RegimeDecision regime = m_regime.Evaluate(serverTime);
      AuditRecord regRec;
      regRec.Reset();
      regRec.timestamp    = serverTime;
      regRec.stage        = STAGE_REGIME;
      regRec.status       = regime.status;
      regRec.symbol       = m_cfg.symbol;
      regRec.magic        = m_cfg.magicNumber;
      regRec.direction    = (int)regime.direction;
      regRec.spreadPoints = snap.spreadPoints;
      regRec.adx          = regime.adx;
      regRec.reason       = regime.reason;
      m_audit.Log(regRec);
      if(regime.status != DECISION_PASS) return;

      // Stage 3: Signal Agent (proposal only)
      SignalProposal prop = m_signal.Evaluate(regime, snap);
      AuditRecord sigRec;
      sigRec.Reset();
      sigRec.timestamp    = serverTime;
      sigRec.stage        = STAGE_SIGNAL;
      sigRec.status       = prop.status;
      sigRec.symbol       = m_cfg.symbol;
      sigRec.magic        = m_cfg.magicNumber;
      sigRec.direction    = (int)prop.direction;
      sigRec.price        = prop.proposedEntry;
      sigRec.stopLoss     = prop.stopLoss;
      sigRec.takeProfit   = prop.takeProfit;
      sigRec.spreadPoints = snap.spreadPoints;
      sigRec.atr          = prop.atr;
      sigRec.adx          = regime.adx;
      sigRec.rsi          = prop.rsi;
      sigRec.reason       = prop.reason;
      m_audit.Log(sigRec);
      if(prop.status != DECISION_PASS) return;

      // Stage 4: Risk Management Agent FINAL VETO & deterministic sizing
      RiskDecision finalRisk = m_risk.ApproveAndSize(prop, snap, serverTime);
      AuditRecord riskRec;
      riskRec.Reset();
      riskRec.timestamp    = serverTime;
      riskRec.stage        = STAGE_RISK;
      riskRec.status       = finalRisk.status;
      riskRec.symbol       = m_cfg.symbol;
      riskRec.magic        = m_cfg.magicNumber;
      riskRec.direction    = (int)prop.direction;
      riskRec.volume       = finalRisk.approvedVolume;
      riskRec.price        = prop.proposedEntry;
      riskRec.stopLoss     = prop.stopLoss;
      riskRec.takeProfit   = prop.takeProfit;
      riskRec.spreadPoints = finalRisk.spreadPoints;
      riskRec.atr          = prop.atr;
      riskRec.adx          = regime.adx;
      riskRec.rsi          = prop.rsi;
      riskRec.reason       = finalRisk.reason;
      m_audit.Log(riskRec);
      if(finalRisk.status != DECISION_PASS) return;

      // Stage 5: Execution Agent preflight & broker submission
      ExecutionResult execRes = m_execution.Execute(prop, finalRisk);
      AuditRecord execRec;
      execRec.Reset();
      execRec.timestamp      = serverTime;
      execRec.stage          = STAGE_EXECUTION;
      execRec.status         = execRes.status;
      execRec.symbol         = m_cfg.symbol;
      execRec.magic          = m_cfg.magicNumber;
      execRec.direction      = (int)prop.direction;
      execRec.volume         = execRes.volume;
      execRec.price          = execRes.executedPrice > 0.0 ? execRes.executedPrice : execRes.requestedPrice;
      execRec.stopLoss       = execRes.stopLoss;
      execRec.takeProfit     = execRes.takeProfit;
      execRec.spreadPoints   = finalRisk.spreadPoints;
      execRec.atr            = prop.atr;
      execRec.adx            = regime.adx;
      execRec.rsi            = prop.rsi;
      execRec.slippagePoints = execRes.slippagePoints;
      execRec.retcode        = execRes.retcode;
      execRec.reason         = execRes.reason;
      m_audit.Log(execRec);

      if(execRes.accepted)
      {
         m_risk.RecordExecutedTrade(serverTime);
         ulong posTicket = ResolveOpenPositionTicket();
         if(posTicket > 0 && prop.stopDistance > 0.0)
            m_protection.RecordInitialRisk(posTicket, prop.stopDistance);
      }
   }

   ulong ResolveOpenPositionTicket() const
   {
      for(int i = PositionsTotal() - 1; i >= 0; --i)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) == m_cfg.symbol &&
            (ulong)PositionGetInteger(POSITION_MAGIC) == m_cfg.magicNumber)
            return ticket;
      }
      return 0;
   }

public:
   CSupervisorAgent()
      : m_lastEntryBarTime(0),
        m_lastDayKey(""),
        m_lastEmergencyAttempt(0),
        m_dailyHalted(false),
        m_initialized(false)
   {
   }

   bool Init(const AgentConfig &cfg, string &error)
   {
      if(!ValidateAgentConfig(cfg, error))
         return false;

      if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) ||
         !MQLInfoInteger(MQL_TRADE_ALLOWED))
      {
         error = "Algo trading is not enabled in terminal/EA settings";
         return false;
      }

      m_cfg = cfg;
      m_audit.Init(m_cfg);

      datetime now = TimeCurrent();
      if(!m_regime.Init(m_cfg, error))     return false;
      if(!m_signal.Init(m_cfg, error))     return false;
      if(!m_risk.Init(m_cfg, now, error))  return false;
      if(!m_execution.Init(m_cfg, error))  return false;
      if(!m_protection.Init(m_cfg, error)) return false;

      m_lastDayKey           = BuildDateKey(now);
      m_lastEntryBarTime     = 0;
      m_lastEmergencyAttempt = 0;
      m_dailyHalted          = false;
      m_initialized          = true;

      m_audit.LogSimple(STAGE_SUPERVISOR, DECISION_PASS,
                        StringFormat("Initialized all agents on %s (magic=%I64u risk=%.2f%% ddCap=%.2f%%)",
                                     m_cfg.symbol, m_cfg.magicNumber,
                                     m_cfg.riskPercent, m_cfg.dailyLossLimitPct));
      return true;
   }

   void Deinit(const int reason)
   {
      if(m_initialized)
      {
         m_audit.LogSimple(STAGE_SUPERVISOR, DECISION_PASS,
                           StringFormat("Supervisor deinitialized (reason=%d)", reason));
      }
      m_regime.Release();
      m_signal.Release();
      m_initialized = false;
   }

   void OnTick()
   {
      if(!m_initialized) return;
      datetime now = TimeCurrent();

      // Handle broker-server date rollover immediately.
      string today = BuildDateKey(now);
      if(today != m_lastDayKey)
      {
         m_lastDayKey           = today;
         m_dailyHalted          = false;
         m_lastEmergencyAttempt = 0;
         m_risk.SyncDailyState(now);
         m_protection.CleanupClosedTickets();
         m_audit.LogSimple(STAGE_SUPERVISOR, DECISION_PASS,
                           "Daily rollover detected; counters/baseline synced for " + today);
      }

      // Tick-level position protection and continuous daily-loss check.
      RunProtection(now);
      CheckContinuousRiskGuard(now);

      // New-bar deterministic entry pipeline.
      if(IsNewEntryBar())
         RunEntryPipeline(now);
   }

   void OnTradeTransaction(const MqlTradeTransaction &trans,
                           const MqlTradeRequest &request,
                           const MqlTradeResult &result)
   {
      if(!m_initialized) return;
      if(trans.type == TRADE_TRANSACTION_DEAL_ADD && trans.symbol == m_cfg.symbol)
      {
         m_protection.CleanupClosedTickets();
      }
   }
};

#endif // MAXAU_SUPERVISOR_AGENT_MQH
