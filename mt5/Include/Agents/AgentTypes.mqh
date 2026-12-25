//+------------------------------------------------------------------+
//| AgentTypes.mqh                                                   |
//| Shared deterministic contracts, enums, configs, and helpers      |
//| for the Multi-Agent XAUUSD MT5 Expert Advisor.                   |
//+------------------------------------------------------------------+
#ifndef MAXAU_AGENT_TYPES_MQH
#define MAXAU_AGENT_TYPES_MQH

//--- Canonical pipeline stages
enum ENUM_AGENT_STAGE
{
   STAGE_MARKET_DATA = 0,
   STAGE_REGIME      = 1,
   STAGE_SIGNAL      = 2,
   STAGE_RISK        = 3,
   STAGE_EXECUTION   = 4,
   STAGE_PROTECTION  = 5,
   STAGE_SUPERVISOR  = 6
};

//--- Regime / trade direction
enum ENUM_REGIME_DIRECTION
{
   REGIME_SHORT   = -1,
   REGIME_NEUTRAL =  0,
   REGIME_LONG    =  1
};

//--- Decision outcome for each pipeline stage
enum ENUM_DECISION_STATUS
{
   DECISION_PASS     = 0,
   DECISION_VETO     = 1,
   DECISION_SKIP     = 2,
   DECISION_ERROR    = 3,
   DECISION_EXECUTED = 4,
   DECISION_MODIFIED = 5
};

//--- Shared EA configuration populated from inputs
struct AgentConfig
{
   string          symbol;
   ulong           magicNumber;
   ENUM_TIMEFRAMES regimeTimeframe;
   ENUM_TIMEFRAMES entryTimeframe;

   // Regime Agent parameters
   int             emaRegimeFast;
   int             emaRegimeSlow;
   int             adxPeriod;
   double          minAdx;

   // Signal Agent parameters
   int             emaPullback;
   int             rsiPeriod;
   double          rsiLongMin;
   double          rsiLongMax;
   double          rsiShortMin;
   double          rsiShortMax;
   int             atrPeriod;
   double          minBodyAtr;
   double          stopAtrMultiplier;
   double          takeProfitR;

   // Risk Management Agent parameters
   double          riskPercent;
   double          dailyLossLimitPct;
   int             maxPositions;
   int             maxTradesPerDay;
   int             maxSpreadPoints;
   double          maxSpreadAtrPercent;
   int             sessionStartHour;
   int             sessionEndHour;
   int             maxTickAgeSeconds;

   // Execution Agent parameters
   int             deviationPoints;
   double          maxFreeMarginPercent;
   bool            useOrderCheck;

   // Position Protection / Break-Even parameters
   bool            useBreakEven;
   double          breakEvenTriggerR;
   int             breakEvenOffsetPoints;
   int             protectionCooldownSec;

   // Supervisor & Audit parameters
   int             emergencyRetryCooldownSec;
   int             maxBarAgeMultiplier;
   bool            enableVerboseLogs;
   bool            enableCsvAudit;
   bool            csvUseCommonFiles;
   string          csvFileName;
};

//--- Snapshot of current market tick & bar times
struct MarketSnapshot
{
   bool     valid;
   MqlTick  tick;
   double   spreadPoints;
   datetime m1BarTime;
   datetime m5BarTime;
   long     tickAgeSeconds;
   string   reason;

   void Reset()
   {
      valid          = false;
      tick.time      = 0;
      tick.bid       = 0.0;
      tick.ask       = 0.0;
      tick.last      = 0.0;
      tick.volume    = 0;
      tick.time_msc  = 0;
      tick.flags     = 0;
      tick.volume_real = 0.0;
      spreadPoints   = 0.0;
      m1BarTime      = 0;
      m5BarTime      = 0;
      tickAgeSeconds = 0;
      reason         = "";
   }
};

//--- Market Regime Agent output
struct RegimeDecision
{
   ENUM_DECISION_STATUS  status;
   ENUM_REGIME_DIRECTION direction;
   double                emaFast;
   double                emaSlow;
   double                closePrice;
   double                adx;
   double                plusDI;
   double                minusDI;
   datetime              barTime;
   string                reason;

   void Reset()
   {
      status     = DECISION_VETO;
      direction  = REGIME_NEUTRAL;
      emaFast    = 0.0;
      emaSlow    = 0.0;
      closePrice = 0.0;
      adx        = 0.0;
      plusDI     = 0.0;
      minusDI    = 0.0;
      barTime    = 0;
      reason     = "";
   }
};

//--- Signal Agent proposal (never executes directly)
struct SignalProposal
{
   ENUM_DECISION_STATUS  status;
   ENUM_REGIME_DIRECTION direction;
   ENUM_ORDER_TYPE       orderType;
   double                emaNow;
   double                emaPrev;
   double                rsi;
   double                atr;
   double                closeNow;
   double                closePrev;
   double                openNow;
   double                bodyAtr;
   double                proposedEntry;
   double                stopDistance;
   double                stopLoss;
   double                takeProfit;
   datetime              barTime;
   string                reason;

   void Reset()
   {
      status        = DECISION_SKIP;
      direction     = REGIME_NEUTRAL;
      orderType     = ORDER_TYPE_BUY;
      emaNow        = 0.0;
      emaPrev       = 0.0;
      rsi           = 0.0;
      atr           = 0.0;
      closeNow      = 0.0;
      closePrev     = 0.0;
      openNow       = 0.0;
      bodyAtr       = 0.0;
      proposedEntry = 0.0;
      stopDistance  = 0.0;
      stopLoss      = 0.0;
      takeProfit    = 0.0;
      barTime       = 0;
      reason        = "";
   }
};

//--- Daily state tracked by Risk Management Agent
struct DailyState
{
   string dayKey;
   double dayStartEquity;
   int    tradesToday;
   bool   baselineValid;

   void Reset()
   {
      dayKey         = "";
      dayStartEquity = 0.0;
      tradesToday    = 0;
      baselineValid  = false;
   }
};

//--- Risk Management Agent output (Final Veto)
struct RiskDecision
{
   ENUM_DECISION_STATUS status;
   bool                 dailyLossBreached;
   double               equity;
   double               dayStartEquity;
   double               drawdownPercent;
   int                  tradesToday;
   int                  openPositions;
   double               spreadPoints;
   double               spreadAtrPercent;
   double               riskBudgetCash;
   double               estimatedLossCash;
   double               lossPerLot;
   double               approvedVolume;
   string               reason;

   void Reset()
   {
      status            = DECISION_VETO;
      dailyLossBreached = false;
      equity            = 0.0;
      dayStartEquity    = 0.0;
      drawdownPercent   = 0.0;
      tradesToday       = 0;
      openPositions     = 0;
      spreadPoints      = 0.0;
      spreadAtrPercent  = 0.0;
      riskBudgetCash    = 0.0;
      estimatedLossCash = 0.0;
      lossPerLot        = 0.0;
      approvedVolume    = 0.0;
      reason            = "";
   }
};

//--- Execution Agent output
struct ExecutionResult
{
   ENUM_DECISION_STATUS status;
   bool                 submitted;
   bool                 accepted;
   uint                 retcode;
   string               retcodeDescription;
   ulong                orderTicket;
   ulong                dealTicket;
   double               requestedPrice;
   double               executedPrice;
   double               slippagePoints;
   double               volume;
   double               stopLoss;
   double               takeProfit;
   double               marginRequired;
   double               freeMargin;
   string               reason;

   void Reset()
   {
      status             = DECISION_VETO;
      submitted          = false;
      accepted           = false;
      retcode            = 0;
      retcodeDescription = "";
      orderTicket        = 0;
      dealTicket         = 0;
      requestedPrice     = 0.0;
      executedPrice      = 0.0;
      slippagePoints     = 0.0;
      volume             = 0.0;
      stopLoss           = 0.0;
      takeProfit         = 0.0;
      marginRequired     = 0.0;
      freeMargin         = 0.0;
      reason             = "";
   }
};

//--- Position Protection / Break-Even event
struct ProtectionEvent
{
   ENUM_DECISION_STATUS status;
   ulong                ticket;
   double               openPrice;
   double               oldSL;
   double               newSL;
   double               currentTP;
   double               favorableMove;
   double               initialRisk;
   uint                 retcode;
   string               reason;

   void Reset()
   {
      status        = DECISION_SKIP;
      ticket        = 0;
      openPrice     = 0.0;
      oldSL         = 0.0;
      newSL         = 0.0;
      currentTP     = 0.0;
      favorableMove = 0.0;
      initialRisk   = 0.0;
      retcode       = 0;
      reason        = "";
   }
};

//--- Structured audit record emitted to Journal and optional CSV
struct AuditRecord
{
   datetime             timestamp;
   ENUM_AGENT_STAGE     stage;
   ENUM_DECISION_STATUS status;
   string               symbol;
   ulong                magic;
   int                  direction;
   double               volume;
   double               price;
   double               stopLoss;
   double               takeProfit;
   double               spreadPoints;
   double               atr;
   double               adx;
   double               rsi;
   double               slippagePoints;
   uint                 retcode;
   string               reason;

   void Reset()
   {
      timestamp      = 0;
      stage          = STAGE_SUPERVISOR;
      status         = DECISION_SKIP;
      symbol         = "";
      magic          = 0;
      direction      = 0;
      volume         = 0.0;
      price          = 0.0;
      stopLoss       = 0.0;
      takeProfit     = 0.0;
      spreadPoints   = 0.0;
      atr            = 0.0;
      adx            = 0.0;
      rsi            = 0.0;
      slippagePoints = 0.0;
      retcode        = 0;
      reason         = "";
   }
};

//--- Shared numeric and string helpers
inline bool IsFiniteNumber(const double value)
{
   return MathIsValidNumber(value) && value != EMPTY_VALUE;
}

inline bool IsFinitePositive(const double value)
{
   return IsFiniteNumber(value) && value > 0.0;
}

inline string StageToString(const ENUM_AGENT_STAGE stage)
{
   switch(stage)
   {
      case STAGE_MARKET_DATA: return "MARKET_DATA";
      case STAGE_REGIME:      return "REGIME";
      case STAGE_SIGNAL:      return "SIGNAL";
      case STAGE_RISK:        return "RISK";
      case STAGE_EXECUTION:   return "EXECUTION";
      case STAGE_PROTECTION:  return "PROTECTION";
      case STAGE_SUPERVISOR:  return "SUPERVISOR";
      default:                return "UNKNOWN";
   }
}

inline string StatusToString(const ENUM_DECISION_STATUS status)
{
   switch(status)
   {
      case DECISION_PASS:     return "PASS";
      case DECISION_VETO:     return "VETO";
      case DECISION_SKIP:     return "SKIP";
      case DECISION_ERROR:    return "ERROR";
      case DECISION_EXECUTED: return "EXECUTED";
      case DECISION_MODIFIED: return "MODIFIED";
      default:                return "UNKNOWN";
   }
}

inline string DirectionToString(const ENUM_REGIME_DIRECTION dir)
{
   switch(dir)
   {
      case REGIME_LONG:  return "LONG";
      case REGIME_SHORT: return "SHORT";
      default:           return "NEUTRAL";
   }
}

inline string BuildDateKey(const datetime serverTime)
{
   MqlDateTime t;
   TimeToStruct(serverTime, t);
   return StringFormat("%04d%02d%02d", t.year, t.mon, t.day);
}

inline int VolumeDigitsFromStep(const double step)
{
   if(step <= 0.0) return 2;
   int digits = 0;
   double scaled = step;
   while(digits < 8 && MathAbs(scaled - MathRound(scaled)) > 1e-8)
   {
      scaled *= 10.0;
      digits++;
   }
   return digits;
}

inline bool ReadIndicatorValue(const int handle, const int buffer, const int shift, double &value)
{
   if(handle == INVALID_HANDLE) return false;
   double buf[];
   ArraySetAsSeries(buf, true);
   if(CopyBuffer(handle, buffer, shift, 1, buf) != 1) return false;
   value = buf[0];
   return IsFiniteNumber(value);
}

inline bool ReadBarClose(const string symbol, const ENUM_TIMEFRAMES tf, const int shift, double &value)
{
   double c[];
   ArraySetAsSeries(c, true);
   if(CopyClose(symbol, tf, shift, 1, c) != 1) return false;
   value = c[0];
   return IsFinitePositive(value);
}

inline bool ReadBarOpen(const string symbol, const ENUM_TIMEFRAMES tf, const int shift, double &value)
{
   double o[];
   ArraySetAsSeries(o, true);
   if(CopyOpen(symbol, tf, shift, 1, o) != 1) return false;
   value = o[0];
   return IsFinitePositive(value);
}

inline int CountSymbolMagicPositions(const string symbol, const ulong magic)
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == magic)
      {
         count++;
      }
   }
   return count;
}

inline string SanitizeCsvText(const string text)
{
   string out = text;
   StringReplace(out, ",", ";");
   StringReplace(out, "\r", " ");
   StringReplace(out, "\n", " ");
   return out;
}

//--- Validate full configuration with safety invariants enforced
inline bool ValidateAgentConfig(const AgentConfig &cfg, string &error)
{
   if(cfg.symbol == "")
   { error = "Symbol must not be empty"; return false; }
   if(cfg.emaRegimeFast < 1 || cfg.emaRegimeSlow <= cfg.emaRegimeFast)
   { error = "Invalid regime EMA periods (require 1 <= fast < slow)"; return false; }
   if(cfg.adxPeriod < 2 || cfg.minAdx < 0.0)
   { error = "Invalid ADX parameters"; return false; }
   if(cfg.emaPullback < 1 || cfg.rsiPeriod < 2 || cfg.atrPeriod < 2)
   { error = "Invalid signal indicator periods"; return false; }
   if(cfg.rsiLongMin < 0.0 || cfg.rsiLongMax > 100.0 || cfg.rsiLongMin >= cfg.rsiLongMax)
   { error = "Invalid long RSI band"; return false; }
   if(cfg.rsiShortMin < 0.0 || cfg.rsiShortMax > 100.0 || cfg.rsiShortMin >= cfg.rsiShortMax)
   { error = "Invalid short RSI band"; return false; }
   if(cfg.minBodyAtr < 0.0)
   { error = "minBodyAtr must be >= 0"; return false; }
   if(cfg.stopAtrMultiplier <= 0.0 || cfg.takeProfitR <= 0.0)
   { error = "stopAtrMultiplier and takeProfitR must be > 0"; return false; }
   // Safety cap: baseline profile forbids > 2.0% nominal risk per trade.
   if(cfg.riskPercent <= 0.0 || cfg.riskPercent > 2.0)
   { error = "Risk percent must be in (0, 2.0] for this baseline"; return false; }
   if(cfg.dailyLossLimitPct <= 0.0 || cfg.dailyLossLimitPct > 20.0)
   { error = "Daily loss limit must be in (0, 20.0]"; return false; }
   if(cfg.maxPositions < 1 || cfg.maxTradesPerDay < 1)
   { error = "maxPositions and maxTradesPerDay must be >= 1"; return false; }
   if(cfg.maxSpreadPoints <= 0 || cfg.maxSpreadAtrPercent <= 0.0)
   { error = "Spread limits must be > 0"; return false; }
   if(cfg.sessionStartHour < 0 || cfg.sessionStartHour > 23 ||
      cfg.sessionEndHour < 0 || cfg.sessionEndHour > 23)
   { error = "Session hours must be in [0, 23]"; return false; }
   if(cfg.maxTickAgeSeconds < 0)
   { error = "maxTickAgeSeconds must be >= 0"; return false; }
   if(cfg.deviationPoints < 0)
   { error = "deviationPoints must be >= 0"; return false; }
   if(cfg.maxFreeMarginPercent <= 0.0 || cfg.maxFreeMarginPercent > 100.0)
   { error = "maxFreeMarginPercent must be in (0, 100]"; return false; }
   if(cfg.breakEvenTriggerR <= 0.0 || cfg.breakEvenOffsetPoints < 0)
   { error = "Invalid break-even parameters"; return false; }
   if(cfg.protectionCooldownSec < 0 || cfg.emergencyRetryCooldownSec < 0)
   { error = "Cooldown values must be >= 0"; return false; }
   if(cfg.maxBarAgeMultiplier < 0)
   { error = "maxBarAgeMultiplier must be >= 0"; return false; }
   error = "";
   return true;
}

#endif // MAXAU_AGENT_TYPES_MQH
