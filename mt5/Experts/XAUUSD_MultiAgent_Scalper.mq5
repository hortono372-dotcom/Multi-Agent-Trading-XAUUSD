//+------------------------------------------------------------------+
//| XAUUSD_MultiAgent_Scalper.mq5                                    |
//| Modular deterministic multi-agent MT5 Expert Advisor.            |
//| Demo-test and validate with the offline QA Agent before use.     |
//+------------------------------------------------------------------+
#property strict
#property version   "0.20"
#property description "Modular Multi-Agent XAUUSD M1 scalper with deterministic risk veto"

#include <Agents/SupervisorAgent.mqh>

//--- Risk & Position Governance (aligned with config/defaults.json)
input group "=== Risk Management Agent ==="
input double InpRiskPercent            = 2.0;    // Nominal risk % per trade (capped at 2.0%)
input double InpDailyLossLimitPct      = 4.0;    // Daily equity drawdown stop %
input int    InpMaxPositions           = 1;      // Max concurrent EA positions on symbol
input int    InpMaxTradesPerDay        = 5;      // Max new entries per broker day
input int    InpMaxSpreadPoints        = 80;     // Absolute spread cap (broker points)
input double InpMaxSpreadATRPercent    = 10.0;   // Relative spread cap (% of M1 ATR)
input int    InpSessionStartHour       = 7;      // Session start (broker server hour)
input int    InpSessionEndHour         = 20;     // Session end (broker server hour)
input int    InpMaxTickAgeSeconds      = 60;     // Max acceptable tick age (0 = disable)

//--- Market Regime Agent
input group "=== Market Regime Agent (M5) ==="
input ENUM_TIMEFRAMES InpRegimeTimeframe = PERIOD_M5;
input int    InpEmaRegimeFast          = 50;     // Fast regime EMA period
input int    InpEmaRegimeSlow          = 200;    // Slow regime EMA period
input int    InpAdxPeriod              = 14;     // ADX/DI period
input double InpMinADX                 = 18.0;   // Minimum ADX trend-strength floor

//--- Signal Agent
input group "=== Signal Agent (M1) ==="
input ENUM_TIMEFRAMES InpEntryTimeframe = PERIOD_M1;
input int    InpEmaPullback            = 20;     // Pullback EMA period
input int    InpRsiPeriod              = 14;     // RSI period
input double InpRsiLongMin             = 52.0;   // Long RSI lower bound
input double InpRsiLongMax             = 68.0;   // Long RSI upper bound
input double InpRsiShortMin            = 32.0;   // Short RSI lower bound
input double InpRsiShortMax            = 48.0;   // Short RSI upper bound
input int    InpAtrPeriod              = 14;     // ATR period
input double InpMinBodyATR             = 0.25;   // Trigger candle body / ATR floor
input double InpStopATRMultiplier      = 1.5;    // Stop distance = multiplier * ATR
input double InpTakeProfitR            = 1.5;    // Target distance = R multiple

//--- Execution Agent
input group "=== Execution Agent ==="
input ulong  InpMagic                  = 26012201; // EA magic number
input int    InpDeviationPoints        = 30;       // Max price deviation (points)
input double InpMaxFreeMarginPercent   = 80.0;     // Max % of free margin allowed
input bool   InpUseOrderCheck          = true;     // Run OrderCheck preflight before submit

//--- Position Protection / Break-Even Agent
input group "=== Position Protection Agent ==="
input bool   InpUseBreakEven           = true;   // Enable automatic break-even SL
input double InpBreakEvenTriggerR      = 1.0;    // Trigger move in R multiples
input int    InpBreakEvenOffsetPoints  = 0;      // Optional lock-in offset (points)
input int    InpProtectionCooldownSec  = 5;      // Min seconds between SL modify attempts

//--- Supervisor & Audit
input group "=== Supervisor & Audit ==="
input int    InpEmergencyRetryCooldownSec = 10;  // Seconds between emergency close retries
input int    InpMaxBarAgeMultiplier       = 3;   // Max regime bar staleness in bars (0=off)
input bool   InpEnableVerboseLogs         = false; // Print all non-veto stage decisions
input bool   InpEnableCsvAudit            = true;  // Write structured CSV audit log
input bool   InpCsvUseCommonFiles         = false; // Write CSV to Terminal Common/Files
input string InpCsvFileName               = "";    // Custom CSV name (blank = auto)

CSupervisorAgent g_supervisor;

AgentConfig BuildConfig()
{
   AgentConfig cfg;
   cfg.symbol                    = _Symbol;
   cfg.magicNumber               = InpMagic;
   cfg.regimeTimeframe           = InpRegimeTimeframe;
   cfg.entryTimeframe            = InpEntryTimeframe;

   cfg.emaRegimeFast             = InpEmaRegimeFast;
   cfg.emaRegimeSlow             = InpEmaRegimeSlow;
   cfg.adxPeriod                 = InpAdxPeriod;
   cfg.minAdx                    = InpMinADX;

   cfg.emaPullback               = InpEmaPullback;
   cfg.rsiPeriod                 = InpRsiPeriod;
   cfg.rsiLongMin                = InpRsiLongMin;
   cfg.rsiLongMax                = InpRsiLongMax;
   cfg.rsiShortMin               = InpRsiShortMin;
   cfg.rsiShortMax               = InpRsiShortMax;
   cfg.atrPeriod                 = InpAtrPeriod;
   cfg.minBodyAtr                = InpMinBodyATR;
   cfg.stopAtrMultiplier         = InpStopATRMultiplier;
   cfg.takeProfitR               = InpTakeProfitR;

   cfg.riskPercent               = InpRiskPercent;
   cfg.dailyLossLimitPct         = InpDailyLossLimitPct;
   cfg.maxPositions              = InpMaxPositions;
   cfg.maxTradesPerDay           = InpMaxTradesPerDay;
   cfg.maxSpreadPoints           = InpMaxSpreadPoints;
   cfg.maxSpreadAtrPercent       = InpMaxSpreadATRPercent;
   cfg.sessionStartHour          = InpSessionStartHour;
   cfg.sessionEndHour            = InpSessionEndHour;
   cfg.maxTickAgeSeconds         = InpMaxTickAgeSeconds;

   cfg.deviationPoints           = InpDeviationPoints;
   cfg.maxFreeMarginPercent      = InpMaxFreeMarginPercent;
   cfg.useOrderCheck             = InpUseOrderCheck;

   cfg.useBreakEven              = InpUseBreakEven;
   cfg.breakEvenTriggerR         = InpBreakEvenTriggerR;
   cfg.breakEvenOffsetPoints     = InpBreakEvenOffsetPoints;
   cfg.protectionCooldownSec     = InpProtectionCooldownSec;

   cfg.emergencyRetryCooldownSec = InpEmergencyRetryCooldownSec;
   cfg.maxBarAgeMultiplier       = InpMaxBarAgeMultiplier;
   cfg.enableVerboseLogs         = InpEnableVerboseLogs;
   cfg.enableCsvAudit            = InpEnableCsvAudit;
   cfg.csvUseCommonFiles         = InpCsvUseCommonFiles;
   cfg.csvFileName               = InpCsvFileName;
   return cfg;
}

int OnInit()
{
   AgentConfig cfg = BuildConfig();
   string error = "";
   if(!g_supervisor.Init(cfg, error))
   {
      Print("Initialization failed: ", error);
      return (StringFind(error, "Risk") >= 0 || StringFind(error, "Invalid") >= 0)
         ? INIT_PARAMETERS_INCORRECT
         : INIT_FAILED;
   }
   Print("XAUUSD Multi-Agent Scalper v0.20 initialized on ", _Symbol,
         ". Run Strategy Tester, offline QA Agent, and demo before any live deployment.");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   g_supervisor.Deinit(reason);
}

void OnTick()
{
   g_supervisor.OnTick();
}

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   g_supervisor.OnTradeTransaction(trans, request, result);
}
