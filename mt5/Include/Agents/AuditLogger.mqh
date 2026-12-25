//+------------------------------------------------------------------+
//| AuditLogger.mqh                                                  |
//| Structured journal and optional CSV audit trail for all agents.  |
//| Produces records compatible with the offline QA/Backtest Agent.  |
//+------------------------------------------------------------------+
#ifndef MAXAU_AUDIT_LOGGER_MQH
#define MAXAU_AUDIT_LOGGER_MQH

#include "AgentTypes.mqh"

class CAuditLogger
{
private:
   bool   m_csvEnabled;
   bool   m_useCommon;
   bool   m_verbose;
   string m_fileName;
   string m_symbol;
   ulong  m_magic;
   int    m_digits;
   bool   m_headerChecked;

   void EnsureCsvHeader()
   {
      if(!m_csvEnabled || m_headerChecked || m_fileName == "") return;
      int flags = FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ;
      if(m_useCommon) flags |= FILE_COMMON;

      int handle = FileOpen(m_fileName, flags);
      if(handle == INVALID_HANDLE)
      {
         Print("[AUDIT] Failed to open CSV audit log '", m_fileName,
               "' err=", GetLastError());
         return;
      }

      if(FileSize(handle) == 0)
      {
         FileWrite(handle,
                   "timestamp,stage,status,symbol,magic,direction,volume,"
                   "price,sl,tp,spread_points,atr,adx,rsi,slippage_points,retcode,reason");
         FileFlush(handle);
      }
      FileClose(handle);
      m_headerChecked = true;
   }

   void AppendCsvLine(const AuditRecord &rec)
   {
      if(!m_csvEnabled || m_fileName == "") return;
      EnsureCsvHeader();

      int flags = FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ;
      if(m_useCommon) flags |= FILE_COMMON;

      int handle = FileOpen(m_fileName, flags);
      if(handle == INVALID_HANDLE) return;

      FileSeek(handle, 0, SEEK_END);
      string ts = TimeToString(rec.timestamp > 0 ? rec.timestamp : TimeCurrent(),
                               TIME_DATE | TIME_SECONDS);
      StringReplace(ts, ".", "-");

      string line = StringFormat(
         "%s,%s,%s,%s,%I64u,%d,%.4f,%.*f,%.*f,%.*f,%.2f,%.6f,%.2f,%.2f,%.2f,%u,%s",
         ts,
         StageToString(rec.stage),
         StatusToString(rec.status),
         SanitizeCsvText(rec.symbol),
         rec.magic,
         rec.direction,
         rec.volume,
         m_digits, rec.price,
         m_digits, rec.stopLoss,
         m_digits, rec.takeProfit,
         rec.spreadPoints,
         rec.atr,
         rec.adx,
         rec.rsi,
         rec.slippagePoints,
         rec.retcode,
         SanitizeCsvText(rec.reason)
      );
      FileWrite(handle, line);
      FileFlush(handle);
      FileClose(handle);
   }

public:
   CAuditLogger()
      : m_csvEnabled(false),
        m_useCommon(false),
        m_verbose(false),
        m_fileName(""),
        m_symbol(""),
        m_magic(0),
        m_digits(2),
        m_headerChecked(false)
   {
   }

   void Init(const AgentConfig &cfg)
   {
      m_csvEnabled    = cfg.enableCsvAudit;
      m_useCommon     = cfg.csvUseCommonFiles;
      m_verbose       = cfg.enableVerboseLogs;
      m_symbol        = cfg.symbol;
      m_magic         = cfg.magicNumber;
      m_digits        = (int)SymbolInfoInteger(cfg.symbol, SYMBOL_DIGITS);
      if(m_digits < 0) m_digits = 2;
      m_fileName      = cfg.csvFileName;
      if(m_fileName == "")
         m_fileName = StringFormat("MAXAU_audit_%s_%I64u.csv", cfg.symbol, cfg.magicNumber);
      m_headerChecked = false;

      if(m_csvEnabled) EnsureCsvHeader();
   }

   void Log(const AuditRecord &rec)
   {
      bool important = (rec.status == DECISION_EXECUTED ||
                        rec.status == DECISION_MODIFIED ||
                        rec.status == DECISION_ERROR ||
                        rec.stage  == STAGE_EXECUTION ||
                        rec.stage  == STAGE_PROTECTION ||
                        (rec.stage == STAGE_SUPERVISOR && rec.status == DECISION_VETO) ||
                        (rec.stage == STAGE_RISK && rec.status == DECISION_VETO));

      if(important || m_verbose)
      {
         Print("[", StageToString(rec.stage), "][", StatusToString(rec.status), "] ",
               rec.reason,
               (rec.volume > 0.0 ? StringFormat(" vol=%.4f", rec.volume) : ""),
               (rec.retcode > 0 ? StringFormat(" rc=%u", rec.retcode) : ""),
               (rec.spreadPoints > 0.0 ? StringFormat(" spread=%.1f", rec.spreadPoints) : ""),
               (rec.slippagePoints != 0.0 ? StringFormat(" slip=%.1f", rec.slippagePoints) : ""));
      }

      if(m_csvEnabled)
         AppendCsvLine(rec);
   }

   void LogSimple(const ENUM_AGENT_STAGE stage,
                  const ENUM_DECISION_STATUS status,
                  const string reason,
                  const uint retcode = 0)
   {
      AuditRecord rec;
      rec.Reset();
      rec.timestamp = TimeCurrent();
      rec.stage     = stage;
      rec.status    = status;
      rec.symbol    = m_symbol;
      rec.magic     = m_magic;
      rec.retcode   = retcode;
      rec.reason    = reason;
      Log(rec);
   }
};

#endif // MAXAU_AUDIT_LOGGER_MQH
