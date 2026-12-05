//+------------------------------------------------------------------+
//|                                              XAUUSD_SmartBot.mq5 |
//|  Gold (XAUUSD) trend-following Expert Advisor for MetaTrader 5   |
//|  v3.0: SCALP mode (BUY and SELL on every move) + v2.2 safety     |
//|  - M15 trend filter (EMA50 / EMA200), M5 pullback entry          |
//|  - Anti-chase: needs room to move, not extended, calm volatility |
//|  - Swing-based stop loss, ATR take profit, breakeven, trailing   |
//|  - Spread, hours, daily-loss ($ and %), loss-streak pause        |
//|  - Fixed lot (default 0.01), one position at a time              |
//|  - DEMO only by default. REAL needs InpDemoOnly=false AND the    |
//|    InpRealConfirm key (deliberate, written in the code)          |
//+------------------------------------------------------------------+
#property copyright "AndamAziz"
#property link      "https://github.com/AndamAziz/xauusd"
#property version   "3.40"
#property description "XAUUSD Smart Bot - automatic BUY/SELL on gold, risk-based sizing."

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>

#define EA_VERSION   "v3.4"
#define REAL_KEY     "I_ACCEPT_REAL_RISK"
#define BARS_FILE    "XAUUSD_SmartBot_v22_bars.csv"
#define TRADES_FILE  "XAUUSD_SmartBot_v22_trades.csv"

//--- General
input group "General"
input string          InpSymbol          = "";        // Symbol ("" = chart symbol, auto-detect XAUUSD)
input ulong           InpMagic           = 20261201;  // Magic number (identifies this bot's trades)
input double          InpLots            = 0.01;      // Fixed lot size
input bool            InpAllowBuy        = true;      // Allow BUY trades
input bool            InpAllowSell       = true;      // Allow SELL trades
input bool            InpDemoOnly        = true;      // true = trade ONLY on demo accounts (safe default)
input string          InpRealConfirm     = "";        // REAL account also needs: InpDemoOnly=false AND this = I_ACCEPT_REAL_RISK

//--- Strategy
input group "Strategy"
input ENUM_TIMEFRAMES InpEntryTF         = PERIOD_M5;  // Entry timeframe (scalping)
input ENUM_TIMEFRAMES InpTrendTF         = PERIOD_M15; // Trend timeframe
input int             InpFastEMA         = 20;         // Entry fast EMA
input int             InpSlowEMA         = 50;         // Entry slow EMA / trend fast EMA
input int             InpTrendEMA        = 200;        // Trend slow EMA (used when InpFastTrend = false)
input bool            InpFastTrend       = true;       // Fast trend: M15 EMA20 vs EMA50 (catches reversals early)
input double          InpMomADX          = 30.0;       // Strong momentum: ADX above this = trade the momentum direction even if M15 trend is late
input int             InpRSIPeriod       = 14;         // RSI period
input double          InpRSIBuyMin       = 42.0;       // RSI min for BUY
input double          InpRSIBuyMax       = 70.0;       // RSI max for BUY (above = overbought, do not chase)
input double          InpRSISellMin      = 30.0;       // RSI min for SELL (below = oversold, do not chase)
input double          InpRSISellMax      = 58.0;       // RSI max for SELL
input int             InpADXPeriod       = 14;         // ADX period
input double          InpMinADX          = 18.0;       // Minimum ADX (trend strength)
input int             InpATRPeriod       = 14;         // ATR period
input bool            InpUseBreakout     = false;      // Also trade momentum breakouts (OFF: they chase the extreme)
input int             InpBreakoutBars    = 6;          // Breakout of last N bars
input double          InpMaxCandleATR    = 2.5;        // Skip if signal candle > N x ATR (news spike)
input int             InpRoomBars        = 48;         // Look-back bars for the recent high/low
input double          InpMinRoomATR      = 0.8;        // Need N x ATR of free room to the recent low (SELL) / high (BUY)
input double          InpMaxExtATR       = 1.5;        // Skip if price is > N x ATR away from EMA20 (overextended)
input double          InpMaxATRRatio     = 1.8;        // Skip if ATR > N x its 50-bar average (news / panic)

//--- Risk
input group "Risk management"
input bool            InpUseRiskPercent  = true;       // Size each trade from equity risk percentage
input double          InpRiskPercent     = 1.0;        // Account equity risk per trade (%) - demo: high risk accepted
input double          InpSoftLossPct     = 5.0;        // Risk sizing ON: no new trades after this day loss (% of day-start balance)
input double          InpHardLossPct     = 8.0;        // Risk sizing ON: close this bot's positions at this day loss (% of day-start balance)
input bool            InpUseSwingSL      = true;       // Stop loss behind the recent swing high/low
input int             InpSwingBars       = 5;          // Swing look-back bars
input double          InpSL_MinATR       = 0.8;        // Stop loss minimum = N x ATR
input double          InpSL_ATR          = 1.3;        // Stop loss maximum = N x ATR (fixed SL if swing SL is off)
input double          InpTP_ATR          = 1.4;        // Take profit = N x ATR
input double          InpMinRR           = 1.3;        // Take profit is at least N x the stop distance
input double          InpBE_ATR          = 0.7;        // Move SL to breakeven after N x ATR profit
input double          InpTrail_ATR       = 0.7;        // Trailing distance = N x ATR
input double          InpTrailStepATR    = 0.1;        // Move the trailing stop only in steps of N x ATR
input int             InpMinModifySec    = 10;         // Min seconds between two SL changes of the same position (0 = off)
input int             InpMaxSpreadPts    = 60;         // Max spread (points)
input int             InpMaxTradesPerDay = 40;         // Max new trades per day
input double          InpMaxDailyLossPct = 3.0;        // Stop trading for the day after this % loss
input double          InpMaxDailyLossUSD = 25.0;       // SOFT limit (fixed-lot mode only): no new trades after this much loss (0 = off)
input double          InpHardLossUSD     = 35.0;       // HARD limit (fixed-lot mode only): close this bot's open positions at this much loss (0 = off)
input int             InpMaxConsecLosses = 3;          // Pause after N losing trades in a row (0 = off)
input int             InpLossPauseMin    = 15;         // Pause length in minutes
input int             InpCooldownBars    = 1;          // Bars to wait after a trade closes

//--- Scalp mode
input group "Scalp mode (trade every move, BUY and SELL)"
input bool            InpScalpMode       = true;       // ON: also enter on momentum candles in the M5 direction (no deep pullback needed)
input double          InpScalpADX        = 20.0;       // Min M5 ADX for a scalp entry
input double          InpScalpBodyATR    = 0.25;       // Signal candle body at least N x ATR
input double          InpScalpMaxExtATR  = 2.5;        // Skip if price is > N x ATR away from EMA20
input double          InpScalpStrongADX  = 35.0;       // Strong trend: when ADX >= this, the extension limit below is used
input double          InpScalpMaxExtStrongATR = 4.0;   // Extension limit in a strong trend (do not miss big runs)
input double          InpScalpMaxATRRatio= 2.5;        // Skip if ATR > N x its 50-bar average
input double          InpScalpCounterADX = 28.0;       // Against the M15 trend only if ADX >= this
input double          InpScalpRSIMin     = 50.0;       // BUY RSI min (SELL uses 100 - this as max)
input double          InpScalpRSIMax     = 82.0;       // BUY RSI max (SELL uses 100 - this as min)
input double          InpScalpSL_MinATR  = 0.7;        // Scalp stop loss minimum (x ATR)
input double          InpScalpSL_MaxATR  = 0.8;        // Scalp stop loss maximum (x ATR)
input double          InpScalpTP_ATR     = 1.8;        // Scalp take profit (x ATR)
input double          InpScalpMinRR      = 0.9;        // Scalp TP at least N x the stop distance
input double          InpScalpBE_ATR     = 0.4;        // Scalp: breakeven after N x ATR profit
input double          InpScalpTrail_ATR  = 0.35;       // Scalp: trailing distance (x ATR)
input int             InpScalpBankMin    = 15;         // Scalp: after N minutes close the trade if it is in profit (0 = off)
input double          InpScalpBankATR    = 0.2;        // ... and profit is at least N x ATR (covers the spread)
input double          InpScalpMaxSpreadTP= 0.25;       // Skip if spread > N x take-profit distance

//--- Time
input group "Trading hours (broker server time)"
input int             InpStartHour       = 1;          // Start hour
input int             InpEndHour         = 23;         // End hour
input bool            InpFridayClose     = true;       // Close positions before the weekend
input int             InpFridayCloseHour = 21;         // Friday close hour

//--- Globals
CTrade        trade;
CPositionInfo posi;
string        g_sym      = "";
int           hFast      = INVALID_HANDLE;
int           hSlow      = INVALID_HANDLE;
int           hTrendFast = INVALID_HANDLE;
int           hTrendMid  = INVALID_HANDLE;
int           hTrendSlow = INVALID_HANDLE;
int           hRSI       = INVALID_HANDLE;
int           hADX       = INVALID_HANDLE;
int           hATR       = INVALID_HANDLE;
datetime      g_lastBar  = 0;
string        g_filter   = "";   // why a trend signal was filtered out (for the log)

// risk state (always read from broker history, never kept only in memory)
bool          g_histOK     = false;   // false = history not readable -> NO new entries (fail-closed)
string        g_histErr    = "";
datetime      g_histFailAt = 0;
datetime      g_histLogAt  = 0;
datetime      g_startTime  = 0;
ulong         g_nextRisk   = 0;
int           g_trades     = 0;
double        g_closedPL   = 0.0;
double        g_floating   = 0.0;
double        g_dayLoss    = 0.0;      // closed (profit+swap+commission+fee) + open positions
datetime      g_lastClose  = 0;
int           g_consec     = 0;
datetime      g_hardDay    = 0;        // day on which the hard limit was already acted on
bool          g_atrWarned  = false;
ulong         g_lastModTicket = 0;
datetime      g_lastModTime   = 0;

// per-bar diagnostics
struct DiagT
{
   bool     valid;
   double   o, h, l, c, fast, slow, rsi, adx, pdi, mdi, atr, avgAtr, tc, tMid, tFast, tSlow;
   double   lowN, highN, roomBuyAtr, roomSellAtr, extAtr;
   bool     fastUp, fastDn, momUp, momDn, trendUp, trendDn, strong, calm;
   bool     pbBuy, pbSell, boBuy, boSell, volOK, scBuy, scSell;
   string   fails;
};
DiagT         g_d;
bool          g_fileWarned = false;
string        g_sigMode    = "PULLBACK";   // which rule produced the signal (PULLBACK or SCALP)

//+------------------------------------------------------------------+
//| Find the gold symbol (handles broker suffixes like XAUUSD+, .r)  |
//+------------------------------------------------------------------+
string ResolveSymbol()
{
   if(InpSymbol != "" && SymbolSelect(InpSymbol, true))
      return InpSymbol;
   if(StringFind(_Symbol, "XAU") == 0 && SymbolSelect(_Symbol, true))
      return _Symbol;
   if(SymbolSelect("XAUUSD", true))
      return "XAUUSD";
   int total = SymbolsTotal(false);
   for(int i = 0; i < total; i++)
   {
      string s = SymbolName(i, false);
      if(StringFind(s, "XAUUSD") == 0 && SymbolSelect(s, true))
         return s;
   }
   return "";
}

//+------------------------------------------------------------------+
bool GetVal(const int handle, const int buffer, const int shift, double &val)
{
   double tmp[];
   if(CopyBuffer(handle, buffer, shift, 1, tmp) != 1)
      return false;
   val = tmp[0];
   return (val != EMPTY_VALUE);
}

//+------------------------------------------------------------------+
double NormLots(const double v)
{
   double step = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MAX);
   if(step <= 0.0)
      step = 0.01;
   double l = MathFloor(v / step + 1e-9) * step;
   if(l < vmin) l = vmin;
   if(l > vmax) l = vmax;
   return NormalizeDouble(l, 2);
}

//+------------------------------------------------------------------+
//| Calculate volume so the estimated loss at SL equals risk budget. |
//| OrderCalcProfit uses the account currency and symbol contract.   |
//| Commission and slippage are not included in this estimate.      |
//+------------------------------------------------------------------+
double RiskLots(const ENUM_ORDER_TYPE type, const double entry, const double stop)
{
   double oneLotPL = 0.0;
   ResetLastError();
   if(!OrderCalcProfit(type, g_sym, 1.0, entry, stop, oneLotPL))
   {
      PrintFormat("Risk sizing failed: OrderCalcProfit error %d", GetLastError());
      return 0.0;
   }
   double lossPerLot = MathAbs(oneLotPL);
   if(lossPerLot <= 0.0 || oneLotPL >= 0.0)
   {
      PrintFormat("Risk sizing blocked: invalid stop-loss estimate %.2f", oneLotPL);
      return 0.0;
   }

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double budget = equity * InpRiskPercent / 100.0;
   if(equity <= 0.0 || budget <= 0.0)
      return 0.0;

   double rawLots = budget / lossPerLot;
   double step = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MAX);
   if(step <= 0.0 || vmin <= 0.0 || vmax < vmin)
   {
      Print("Risk sizing blocked: broker volume limits are invalid");
      return 0.0;
   }

   // Round DOWN to the broker's volume step. Never force the minimum lot,
   // because that could exceed the configured percentage risk.
   if(rawLots + 1e-12 < vmin)
   {
      PrintFormat("Risk sizing blocked: %.4f lots is below broker minimum %.4f (risk budget %.2f)",
                  rawLots, vmin, budget);
      return 0.0;
   }
   double lots = MathMin(MathFloor(rawLots / step + 1e-9) * step, vmax);
   int volDigits = 0;
   double stepCheck = step;
   while(volDigits < 8 && MathAbs(stepCheck - MathRound(stepCheck)) > 1e-8)
   {
      stepCheck *= 10.0;
      volDigits++;
   }
   lots = NormalizeDouble(lots, volDigits);
   if(lots < vmin || lots <= 0.0)
      return 0.0;

   PrintFormat("RISK SIZE: equity %.2f risk %.2f%% budget %.2f loss/lot %.2f lots %.4f",
               equity, InpRiskPercent, budget, lossPerLot, lots);
   return lots;
}

//+------------------------------------------------------------------+
//| Daily loss limits. With risk-based sizing the money limits scale  |
//| with the account (% of day-start balance); in fixed-lot mode the  |
//| original USD limits are used.                                     |
//+------------------------------------------------------------------+
double DayStartBalance()
{
   return AccountInfoDouble(ACCOUNT_BALANCE) - g_closedPL;
}
double LossSoft()
{
   return InpUseRiskPercent ? DayStartBalance() * InpSoftLossPct / 100.0 : InpMaxDailyLossUSD;
}
double LossHard()
{
   return InpUseRiskPercent ? DayStartBalance() * InpHardLossPct / 100.0 : InpHardLossUSD;
}

//+------------------------------------------------------------------+
int CountMine()
{
   int c = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posi.SelectByIndex(i)) continue;
      if(posi.Symbol() == g_sym && (ulong)posi.Magic() == InpMagic)
         c++;
   }
   return c;
}

//+------------------------------------------------------------------+
double FloatingPL()
{
   double s = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posi.SelectByIndex(i)) continue;
      if(posi.Symbol() == g_sym && (ulong)posi.Magic() == InpMagic)
         s += posi.Profit() + posi.Swap();
   }
   return s;
}

//+------------------------------------------------------------------+
datetime DayStart()
{
   MqlDateTime t;
   TimeToStruct(TimeCurrent(), t);
   t.hour = 0; t.min = 0; t.sec = 0;
   return StructToTime(t);
}

//+------------------------------------------------------------------+
string Fm(const double v, const int d = 2) { return DoubleToString(v, d); }
string Bs(const bool b) { return b ? "1" : "0"; }

//+------------------------------------------------------------------+
//| Append one line to a CSV/text file in MQL5/Files                 |
//+------------------------------------------------------------------+
void AppendFile(const string name, const string header, const string line)
{
   int h = FileOpen(name, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE)
   {
      if(!g_fileWarned)
      {
         g_fileWarned = true;
         Print("WARNING: cannot write file ", name, ", error ", GetLastError());
      }
      return;
   }
   if(FileSize(h) == 0)
      FileWriteString(h, header + "\r\n");
   FileSeek(h, 0, SEEK_END);
   FileWriteString(h, line + "\r\n");
   FileClose(h);
}

//+------------------------------------------------------------------+
void TradeCsv(const string ev, const ulong ticket, const string side, const double vol, const double price,
              const double sl, const double tp, const double atr, const string reason,
              const double profit, const double swap, const double comm, const double fee, const string note)
{
   string line = TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS) + "," +
                 TimeToString(TimeGMT(), TIME_DATE | TIME_SECONDS) + "," + ev + "," +
                 IntegerToString((long)ticket) + "," + side + "," + Fm(vol, 2) + "," + Fm(price, 2) + "," +
                 Fm(sl, 2) + "," + Fm(tp, 2) + "," + Fm(atr, 2) + "," + reason + "," +
                 Fm(profit, 2) + "," + Fm(swap, 2) + "," + Fm(comm, 2) + "," + Fm(fee, 2) + "," +
                 Fm(profit + swap + comm + fee, 2) + "," + note;
   AppendFile(TRADES_FILE,
              "time_server,time_utc,event,ticket,side,volume,price,sl,tp,atr,reason,profit,swap,commission,fee,net,note",
              line);
}

//+------------------------------------------------------------------+
//| Today's trades count, closed P/L (profit+swap+commission+fee),   |
//| last close time, losing streak.                                  |
//| Returns false if history is NOT reliably readable (fail-closed). |
//+------------------------------------------------------------------+
bool DayStats(int &tradesToday, double &closedPL, datetime &lastClose, int &consecLoss, string &err)
{
   consecLoss  = 0;
   tradesToday = 0;
   closedPL    = 0.0;
   lastClose   = 0;
   err         = "";
   datetime ds = DayStart();
   ResetLastError();
   if(!HistorySelect(ds - 86400, TimeCurrent() + 60))
   {
      err = StringFormat("HistorySelect failed, error %d", GetLastError());
      return false;
   }
   int n = HistoryDealsTotal();
   if(n < 0)
   {
      err = "HistoryDealsTotal returned a negative number";
      return false;
   }
   ulong entryPos[];
   int   ne = 0;
   for(int i = 0; i < n; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0)
      {
         err = StringFormat("HistoryDealGetTicket(%d) failed, error %d", i, GetLastError());
         return false;
      }
      if(HistoryDealGetString(d, DEAL_SYMBOL) != g_sym) continue;
      if((ulong)HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic) continue;
      datetime tm    = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
      long     entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      double   pl    = HistoryDealGetDouble(d, DEAL_PROFIT)
                     + HistoryDealGetDouble(d, DEAL_SWAP)
                     + HistoryDealGetDouble(d, DEAL_COMMISSION)
                     + HistoryDealGetDouble(d, DEAL_FEE);
      if(entry == DEAL_ENTRY_IN)
      {
         ArrayResize(entryPos, ne + 1);
         entryPos[ne++] = (ulong)HistoryDealGetInteger(d, DEAL_POSITION_ID);
         if(tm >= ds) { tradesToday++; closedPL += pl; }
      }
      else
      {
         if(tm > lastClose) lastClose = tm;
         if(tm >= ds) closedPL += pl;
         if(pl < 0.0)      consecLoss++;
         else if(pl > 0.0) consecLoss = 0;
      }
   }
   // consistency: every open position of this bot opened in the window must have its entry deal in history
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posi.SelectByIndex(i)) continue;
      if(posi.Symbol() != g_sym || (ulong)posi.Magic() != InpMagic) continue;
      if(posi.Time() < ds - 86400) continue;
      ulong pid = (ulong)posi.Identifier();
      bool found = false;
      for(int k = 0; k < ne; k++)
         if(entryPos[k] == pid) { found = true; break; }
      if(!found)
      {
         err = StringFormat("history incomplete: no entry deal for open position #%I64u", posi.Ticket());
         return false;
      }
   }
   return true;
}

//+------------------------------------------------------------------+
//| Close this bot's open positions only (never other bots/manual)   |
//+------------------------------------------------------------------+
void CloseAllMine(const string why)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posi.SelectByIndex(i)) continue;
      if(posi.Symbol() != g_sym || (ulong)posi.Magic() != InpMagic) continue;
      ulong tk = posi.Ticket();
      if(trade.PositionClose(tk))
         PrintFormat("%s: closed #%I64u", why, tk);
      else
         PrintFormat("%s: close #%I64u FAILED: %u %s", why, tk, trade.ResultRetcode(), trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
//| Refresh risk state from broker history (every 5 s or forced).    |
//+------------------------------------------------------------------+
void RiskUpdate(const bool force)
{
   ulong now = GetTickCount64();
   if(!force && now < g_nextRisk) return;
   g_nextRisk = now + 5000;

   int trades, consec; double closed; datetime lastClose; string err;
   bool ok = DayStats(trades, closed, lastClose, consec, err);
   if(!ok)
   {
      if(g_histOK || g_histLogAt == 0 || TimeCurrent() - g_histLogAt >= 60)
      {
         PrintFormat("HISTORY FAIL at %s (%d s after start): %s -> NEW ENTRIES BLOCKED until history is readable",
                     TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), (int)(TimeCurrent() - g_startTime), err);
         g_histLogAt = TimeCurrent();
      }
      if(g_histOK || g_histFailAt == 0) g_histFailAt = TimeCurrent();
      g_histOK  = false;
      g_histErr = err;
      return;
   }
   if(!g_histOK)
   {
      if(g_histFailAt > 0)
         PrintFormat("HISTORY OK again after %d s (trades today %d, closed P/L %.2f)",
                     (int)(TimeCurrent() - g_histFailAt), trades, closed);
      else
         PrintFormat("HISTORY OK (trades today %d, closed P/L %.2f)", trades, closed);
      g_histFailAt = 0;
      g_histLogAt  = 0;
   }
   g_histOK    = true;
   g_histErr   = "";
   g_trades    = trades;
   g_closedPL  = closed;
   g_lastClose = lastClose;
   g_consec    = consec;
   g_floating  = FloatingPL();
   g_dayLoss   = g_closedPL + g_floating;

   // HARD limit: close this bot's own open positions
   double hardLim = LossHard();
   if(hardLim > 0.0 && g_dayLoss <= -hardLim && CountMine() > 0)
   {
      PrintFormat("HARD LOSS LIMIT: day loss %.2f <= -%.2f (closed %.2f, open %.2f). Closing the bot's positions.",
                  g_dayLoss, hardLim, g_closedPL, g_floating);
      CloseAllMine("HARD LIMIT");
      g_hardDay = DayStart();
      g_nextRisk = 0;
   }
}

//+------------------------------------------------------------------+
bool InHours()
{
   MqlDateTime t;
   TimeToStruct(TimeCurrent(), t);
   if(t.day_of_week == 0 || t.day_of_week == 6)
      return false;
   // no new trades in the last 2 hours before Friday close
   if(InpFridayClose && t.day_of_week == 5 && t.hour >= InpFridayCloseHour - 2)
      return false;
   if(InpStartHour <= InpEndHour)
      return (t.hour >= InpStartHour && t.hour < InpEndHour);
   return (t.hour >= InpStartHour || t.hour < InpEndHour);
}

//+------------------------------------------------------------------+
bool IsFridayExit()
{
   if(!InpFridayClose) return false;
   MqlDateTime t;
   TimeToStruct(TimeCurrent(), t);
   return (t.day_of_week == 5 && t.hour >= InpFridayCloseHour);
}

//+------------------------------------------------------------------+
//| Demo-only guard. DEMO always passes. REAL/CONTEST needs a        |
//| deliberate change in the code (two keys).                        |
//+------------------------------------------------------------------+
bool AccountGuard(string &why)
{
   if(!TerminalInfoInteger(TERMINAL_CONNECTED) || AccountInfoInteger(ACCOUNT_LOGIN) <= 0)
   {
      why = "account not known yet (terminal not connected)";
      return false;
   }
   long mode = AccountInfoInteger(ACCOUNT_TRADE_MODE);
   if(mode == ACCOUNT_TRADE_MODE_DEMO)
      return true;
   string m = (mode == ACCOUNT_TRADE_MODE_REAL) ? "REAL" : "CONTEST";
   if(InpDemoOnly)
   {
      why = StringFormat("BLOCKED: %s account %I64d @ %s - demo-only guard is ON (InpDemoOnly=true)",
                         m, AccountInfoInteger(ACCOUNT_LOGIN), AccountInfoString(ACCOUNT_SERVER));
      return false;
   }
   if(InpRealConfirm != REAL_KEY)
   {
      why = StringFormat("BLOCKED: %s account %I64d @ %s - InpRealConfirm key is missing",
                         m, AccountInfoInteger(ACCOUNT_LOGIN), AccountInfoString(ACCOUNT_SERVER));
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
bool TradingAllowed(string &why)
{
   if(!TerminalInfoInteger(TERMINAL_CONNECTED))      { why = "terminal not connected"; return false; }
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))  { why = "Algo Trading is OFF in terminal"; return false; }
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))            { why = "EA not allowed to trade"; return false; }
   if(!AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))    { why = "account trading disabled"; return false; }
   if(!AccountInfoInteger(ACCOUNT_TRADE_EXPERT))     { why = "broker disabled EA trading"; return false; }
   if(!AccountGuard(why))                            return false;
   if(SymbolInfoInteger(g_sym, SYMBOL_TRADE_MODE) != SYMBOL_TRADE_MODE_FULL)
                                                     { why = "symbol trading closed"; return false; }
   return true;
}

//+------------------------------------------------------------------+
//| +1 = BUY, -1 = SELL, 0 = no trade. Fills g_d for the diagnostics |
//+------------------------------------------------------------------+
int GetSignal(double &atr, string &info)
{
   double fast, slow, tFast, tSlow, tMid, rsi, adx, pdi, mdi;
   atr = 0.0;
   g_filter = "";
   g_d.valid = false;
   g_d.fails = "";
   if(!GetVal(hFast, 0, 1, fast) || !GetVal(hSlow, 0, 1, slow) ||
      !GetVal(hTrendFast, 0, 1, tFast) || !GetVal(hTrendSlow, 0, 1, tSlow) ||
      !GetVal(hTrendMid, 0, 1, tMid) ||
      !GetVal(hRSI, 0, 1, rsi) || !GetVal(hADX, 0, 1, adx) ||
      !GetVal(hADX, 1, 1, pdi) || !GetVal(hADX, 2, 1, mdi) ||
      !GetVal(hATR, 0, 1, atr))
   {
      string miss = "";
      if(!GetVal(hFast, 0, 1, fast))      miss += "M5EMA20 ";
      if(!GetVal(hSlow, 0, 1, slow))      miss += "M5EMA50 ";
      if(!GetVal(hTrendFast, 0, 1, tFast)) miss += "M15EMA50 ";
      if(!GetVal(hTrendSlow, 0, 1, tSlow)) miss += "M15EMA200 ";
      if(!GetVal(hTrendMid, 0, 1, tMid))  miss += "M15EMA20 ";
      if(!GetVal(hRSI, 0, 1, rsi))        miss += "RSI ";
      if(!GetVal(hADX, 0, 1, adx))        miss += "ADX ";
      if(!GetVal(hADX, 1, 1, pdi))        miss += "+DI ";
      if(!GetVal(hADX, 2, 1, mdi))        miss += "-DI ";
      if(!GetVal(hATR, 0, 1, atr))        miss += "ATR ";
      info = "indicator data not ready: " + miss;
      g_d.fails = "data not ready: " + miss;
      return 0;
   }

   double o  = iOpen(g_sym,  InpEntryTF, 1);
   double h  = iHigh(g_sym,  InpEntryTF, 1);
   double l  = iLow(g_sym,   InpEntryTF, 1);
   double c  = iClose(g_sym, InpEntryTF, 1);
   double tc = iClose(g_sym, InpTrendTF, 1);
   if(o <= 0.0 || c <= 0.0 || tc <= 0.0 || atr <= 0.0)
   {
      info = "price data not ready";
      g_d.fails = "price data not ready";
      return 0;
   }

   bool fastUp = false, fastDn = false, momUp = false, momDn = false;
   bool trendUp, trendDn;
   if(InpFastTrend)
   {
      fastUp = (tMid > tFast) && (tc > tFast);
      fastDn = (tMid < tFast) && (tc < tFast);
      momUp  = (adx >= InpMomADX) && pdi > mdi && fast > slow && tc > tMid;
      momDn  = (adx >= InpMomADX) && mdi > pdi && fast < slow && tc < tMid;
      trendUp = fastUp || momUp;
      trendDn = fastDn || momDn;
   }
   else
   {
      trendUp = (tFast > tSlow);
      trendDn = (tFast < tSlow);
   }
   if(trendUp && trendDn)   // conflicting signals = no clear trend
   {
      trendUp = false;
      trendDn = false;
   }
   bool strong  = (adx >= InpMinADX);
   bool calm    = ((h - l) <= InpMaxCandleATR * atr);

   // --- anti-chase filters ---
   double ext  = MathAbs(c - fast);
   bool notExt = (ext <= InpMaxExtATR * atr);

   double lowN = 0.0, highN = 0.0;
   int    iLN  = iLowest(g_sym,  InpEntryTF, MODE_LOW,  InpRoomBars, 1);
   int    iHN  = iHighest(g_sym, InpEntryTF, MODE_HIGH, InpRoomBars, 1);
   if(iLN >= 0) lowN  = iLow(g_sym,  InpEntryTF, iLN);
   if(iHN >= 0) highN = iHigh(g_sym, InpEntryTF, iHN);
   bool roomSell = (lowN  > 0.0 && (c - lowN)  >= InpMinRoomATR * atr);
   bool roomBuy  = (highN > 0.0 && (highN - c) >= InpMinRoomATR * atr);

   double avgAtr = atr;
   double ab[];
   int    got    = CopyBuffer(hATR, 0, 1, 50, ab);
   if(got >= 20)
   {
      double sm = 0.0;
      for(int k = 0; k < got; k++)
         sm += ab[k];
      avgAtr = sm / got;
   }
   bool volOK = (atr <= InpMaxATRRatio * avgAtr);

   // pullback to EMA20 in trend direction
   double nearZone = 0.25 * atr;   // "touch" of EMA20 may stop a little short
   bool pbBuy  = l <= fast + nearZone && c > fast && c > o;
   bool pbSell = h >= fast - nearZone && c < fast && c < o;

   // momentum breakout of the last N bars
   bool boBuy = false, boSell = false;
   if(InpUseBreakout && InpBreakoutBars > 1)
   {
      int ih = iHighest(g_sym, InpEntryTF, MODE_HIGH, InpBreakoutBars, 2);
      int il = iLowest(g_sym,  InpEntryTF, MODE_LOW,  InpBreakoutBars, 2);
      if(ih >= 0 && il >= 0)
      {
         boBuy  = (c > iHigh(g_sym, InpEntryTF, ih) && c > o && (c - o) >= 0.4 * atr);
         boSell = (c < iLow(g_sym,  InpEntryTF, il) && c < o && (o - c) >= 0.4 * atr);
      }
   }

   bool rsiBuyOK  = (rsi >= InpRSIBuyMin  && rsi <= InpRSIBuyMax);
   bool rsiSellOK = (rsi >= InpRSISellMin && rsi <= InpRSISellMax);

   bool buyBase  = trendUp && strong && calm && pdi > mdi && fast > slow && (pbBuy || boBuy) && rsiBuyOK;
   bool sellBase = trendDn && strong && calm && mdi > pdi && fast < slow && (pbSell || boSell) && rsiSellOK;

   bool buy  = buyBase  && roomBuy  && notExt && volOK;
   bool sell = sellBase && roomSell && notExt && volOK;

   // --- SCALP entries: follow the M5 direction on a strong candle, no deep pullback needed ---
   bool   scBuy = false, scSell = false;
   string scFails = "";
   if(InpScalpMode)
   {
      double body   = MathAbs(c - o);
      double rng    = h - l;
      bool bodyOK   = (body >= InpScalpBodyATR * atr);
      bool closeHi  = (rng > 0.0 && (c - l) >= 0.6 * rng);
      bool closeLo  = (rng > 0.0 && (h - c) >= 0.6 * rng);
      bool adxS     = (adx >= InpScalpADX);
      double extLim = (adx >= InpScalpStrongADX) ? InpScalpMaxExtStrongATR : InpScalpMaxExtATR;
      bool extS     = (ext <= extLim * atr);
      bool volS     = (atr <= InpScalpMaxATRRatio * avgAtr);
      bool counterUp = trendDn && adx < InpScalpCounterADX;   // BUY against a weak M15 downtrend
      bool counterDn = trendUp && adx < InpScalpCounterADX;   // SELL against a weak M15 uptrend
      bool rsiSB    = (rsi >= InpScalpRSIMin && rsi <= InpScalpRSIMax);
      bool rsiSS    = (rsi <= 100.0 - InpScalpRSIMin && rsi >= 100.0 - InpScalpRSIMax);
      // M5 direction. At the start of a run the EMAs are late, so a strong ADX with price beyond both EMAs is enough.
      bool earlyUp  = (c > slow && adx >= InpScalpADX + 10.0);
      bool earlyDn  = (c < slow && adx >= InpScalpADX + 10.0);
      bool dirUp    = (c > fast && pdi > mdi && (fast > slow || earlyUp));
      bool dirDn    = (c < fast && mdi > pdi && (fast < slow || earlyDn));
      scBuy  = dirUp && adxS && c > o && bodyOK && closeHi && extS && volS && calm && rsiSB && !counterUp;
      scSell = dirDn && adxS && c < o && bodyOK && closeLo && extS && volS && calm && rsiSS && !counterDn;
      if(scBuy || scSell)
         scFails = "scalp: signal; ";
      else if(dirUp)
      {
         scFails = "scalp BUY blocked: ";
         if(!adxS)      scFails += "ADX low, ";
         if(!(c > o))   scFails += "candle not bullish, ";
         if(!bodyOK)    scFails += "body small, ";
         if(!closeHi)   scFails += "weak close, ";
         if(!extS)      scFails += "too extended, ";
         if(!volS)      scFails += "volatility high, ";
         if(!calm)      scFails += "candle too big, ";
         if(!rsiSB)     scFails += "RSI outside, ";
         if(counterUp)  scFails += "against M15 trend, ";
         scFails += "; ";
      }
      else if(dirDn)
      {
         scFails = "scalp SELL blocked: ";
         if(!adxS)      scFails += "ADX low, ";
         if(!(c < o))   scFails += "candle not bearish, ";
         if(!bodyOK)    scFails += "body small, ";
         if(!closeLo)   scFails += "weak close, ";
         if(!extS)      scFails += "too extended, ";
         if(!volS)      scFails += "volatility high, ";
         if(!calm)      scFails += "candle too big, ";
         if(!rsiSS)     scFails += "RSI outside, ";
         if(counterDn)  scFails += "against M15 trend, ";
         scFails += "; ";
      }
      else
         scFails = "scalp: M5 direction unclear; ";
   }

   g_filter = "";
   if((buyBase && !buy) || (sellBase && !sell))
   {
      bool noRoom = buyBase ? !roomBuy : !roomSell;
      if(noRoom)       g_filter = "no room to move (price at recent extreme)";
      else if(!notExt) g_filter = "price overextended from EMA20";
      else if(!volOK)  g_filter = "volatility too high";
   }

   // every failed condition (not only the first), for the diagnostics
   string fails = "";
   if(!trendUp && !trendDn)
      fails = "trend FLAT (neither or conflicting); ";
   else
   {
      bool up = trendUp;
      if(!strong) fails += "ADX below min; ";
      if(!calm)   fails += "signal candle too big; ";
      if(up)
      {
         if(!(pdi > mdi))        fails += "DI not bullish; ";
         if(!(fast > slow))      fails += "M5 EMA20 not above EMA50; ";
         if(!(pbBuy || boBuy))   fails += "no pullback/breakout; ";
         if(!rsiBuyOK)           fails += "RSI outside BUY window; ";
         if(!roomBuy)            fails += "no room to recent high; ";
      }
      else
      {
         if(!(mdi > pdi))        fails += "DI not bearish; ";
         if(!(fast < slow))      fails += "M5 EMA20 not below EMA50; ";
         if(!(pbSell || boSell)) fails += "no pullback/breakout; ";
         if(!rsiSellOK)          fails += "RSI outside SELL window; ";
         if(!roomSell)           fails += "no room to recent low; ";
      }
      if(!notExt) fails += "overextended from EMA20; ";
      if(!volOK)  fails += "volatility too high; ";
   }

   g_d.valid = true;
   g_d.o = o; g_d.h = h; g_d.l = l; g_d.c = c;
   g_d.fast = fast; g_d.slow = slow; g_d.rsi = rsi; g_d.adx = adx; g_d.pdi = pdi; g_d.mdi = mdi;
   g_d.atr = atr; g_d.avgAtr = avgAtr; g_d.tc = tc; g_d.tMid = tMid; g_d.tFast = tFast; g_d.tSlow = tSlow;
   g_d.lowN = lowN; g_d.highN = highN;
   g_d.roomBuyAtr  = (highN > 0.0) ? (highN - c) / atr : 0.0;
   g_d.roomSellAtr = (lowN  > 0.0) ? (c - lowN)  / atr : 0.0;
   g_d.extAtr = ext / atr;
   g_d.fastUp = fastUp; g_d.fastDn = fastDn; g_d.momUp = momUp; g_d.momDn = momDn;
   g_d.trendUp = trendUp; g_d.trendDn = trendDn; g_d.strong = strong; g_d.calm = calm;
   g_d.pbBuy = pbBuy; g_d.pbSell = pbSell; g_d.boBuy = boBuy; g_d.boSell = boSell; g_d.volOK = volOK;
   g_d.fails = fails + scFails;
   g_d.scBuy = scBuy; g_d.scSell = scSell;

   string tr = trendUp ? "UP" : (trendDn ? "DOWN" : "FLAT");
   info = StringFormat("trend=%s adx=%.1f rsi=%.1f atr=%.2f", tr, adx, rsi, atr);

   if(buy && InpAllowBuy)   { g_sigMode = "PULLBACK"; return 1; }
   if(sell && InpAllowSell) { g_sigMode = "PULLBACK"; return -1; }
   if(scBuy && InpAllowBuy)   { g_sigMode = "SCALP"; return 1; }
   if(scSell && InpAllowSell) { g_sigMode = "SCALP"; return -1; }
   return 0;
}

//+------------------------------------------------------------------+
bool OpenTrade(const int dir, const double atr)
{
   string gw = "";
   if(!AccountGuard(gw))
   {
      Print(gw);
      return false;
   }
   double point   = SymbolInfoDouble(g_sym, SYMBOL_POINT);
   int    digits  = (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS);
   double minDist = (double)(SymbolInfoInteger(g_sym, SYMBOL_TRADE_STOPS_LEVEL) + 10) * point;
   bool   sc      = (g_sigMode == "SCALP");
   double slMaxA  = sc ? InpScalpSL_MaxATR : InpSL_ATR;
   double slMinA  = sc ? InpScalpSL_MinATR : InpSL_MinATR;
   double tpA     = sc ? InpScalpTP_ATR    : InpTP_ATR;
   double rrA     = sc ? InpScalpMinRR     : InpMinRR;
   double slDist  = atr * slMaxA;
   double swingRef = 0.0;
   if(InpUseSwingSL)
   {
      double ref = 0.0;
      if(dir > 0)
      {
         int iL = iLowest(g_sym, InpEntryTF, MODE_LOW, InpSwingBars, 1);
         if(iL >= 0) ref = iLow(g_sym, InpEntryTF, iL);
      }
      else
      {
         int iH = iHighest(g_sym, InpEntryTF, MODE_HIGH, InpSwingBars, 1);
         if(iH >= 0) ref = iHigh(g_sym, InpEntryTF, iH);
      }
      swingRef = ref;
      MqlTick t0;
      if(ref > 0.0 && SymbolInfoTick(g_sym, t0))
      {
         double px = (dir > 0) ? t0.ask : t0.bid;
         double d  = ((dir > 0) ? (px - ref) : (ref - px)) + 0.25 * atr;
         slDist = MathMin(MathMax(d, atr * slMinA), atr * slMaxA);
      }
   }
   slDist = MathMax(slDist, minDist);
   double tpDist  = MathMax(MathMax(atr * tpA, slDist * rrA), minDist);
   if(sc)
   {
      double spreadPx = (double)SymbolInfoInteger(g_sym, SYMBOL_SPREAD) * point;
      if(spreadPx > InpScalpMaxSpreadTP * tpDist)
      {
         PrintFormat("SCALP skipped: spread %.2f is more than %.0f%% of the take-profit distance %.2f", spreadPx, InpScalpMaxSpreadTP * 100.0, tpDist);
         return false;
      }
   }
   ENUM_ORDER_TYPE type = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;

   for(int attempt = 1; attempt <= 3; attempt++)
   {
      if(attempt > 1 && CountMine() > 0)   // previous attempt actually filled
         return true;

      MqlTick tk;
      if(!SymbolInfoTick(g_sym, tk))
         return false;
      double price = (dir > 0) ? tk.ask : tk.bid;
      double sl    = NormalizeDouble((dir > 0) ? price - slDist : price + slDist, digits);
      double tp    = NormalizeDouble((dir > 0) ? price + tpDist : price - tpDist, digits);
      double lots  = InpUseRiskPercent ? RiskLots(type, price, sl) : NormLots(InpLots);
      if(lots <= 0.0)
      {
         Print("Trade skipped: risk-based volume could not be calculated safely");
         return false;
      }

      double margin = 0.0;
      if(!OrderCalcMargin(type, g_sym, lots, price, margin))
      {
         Print("OrderCalcMargin failed, error ", GetLastError());
         return false;
      }
      if(margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.8)
      {
         PrintFormat("Not enough free margin: need %.2f, free %.2f", margin, AccountInfoDouble(ACCOUNT_MARGIN_FREE));
         return false;
      }

      uint t1 = GetTickCount();
      bool ok = (dir > 0) ? trade.Buy(lots, g_sym, price, sl, tp, "XAUUSD SmartBot")
                          : trade.Sell(lots, g_sym, price, sl, tp, "XAUUSD SmartBot");
      uint ms = GetTickCount() - t1;
      uint rc = trade.ResultRetcode();
      if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_DONE_PARTIAL))
      {
         double fill = trade.ResultPrice();
         if(fill <= 0.0) fill = price;
         double slip = (dir > 0) ? (fill - price) : (price - fill);   // positive = worse than requested
         int    sprd = (int)SymbolInfoInteger(g_sym, SYMBOL_SPREAD);
         PrintFormat(">>> OPENED %s %.2f %s @ %.2f  SL=%.2f  TP=%.2f", dir > 0 ? "BUY" : "SELL", lots, g_sym, fill, sl, tp);
         PrintFormat("    ORDER DETAIL [%s]: requested=%.2f fill=%.2f slippage=%.2f spread=%d pts SLdist=%.2f (%.2f ATR) TPdist=%.2f (%.2f ATR) swingRef=%.2f atr=%.2f retcode=%u exec=%u ms attempt=%d",
                     g_sigMode, price, fill, slip, sprd, slDist, slDist / atr, tpDist, tpDist / atr, swingRef, atr, rc, ms, attempt);
         // log the POSITION ticket (same number as in SL_MOVE and CLOSE rows)
         ulong posTicket = trade.ResultOrder();
         for(int pi = PositionsTotal() - 1; pi >= 0; pi--)
         {
            if(!posi.SelectByIndex(pi)) continue;
            if(posi.Symbol() == g_sym && (ulong)posi.Magic() == InpMagic) { posTicket = posi.Ticket(); break; }
         }
         if(ms > 2000)
            PrintFormat("WARNING: SLOW ORDER EXECUTION: %u ms (normal is about 100 ms). Check VPS network/load.", ms);
         TradeCsv("OPEN", posTicket, dir > 0 ? "BUY" : "SELL", lots, fill, sl, tp, atr, "signal",
                  0, 0, 0, 0,
                  "mode=" + g_sigMode + " " + StringFormat("req=%.2f slip=%.2f spread=%d swingRef=%.2f exec_ms=%u%s deal=%I64u", price, slip, sprd, swingRef, ms,
                               ms > 2000 ? " SLOW" : "", trade.ResultDeal()));
         g_nextRisk = 0;
         return true;
      }
      PrintFormat("Order failed (attempt %d): %u %s", attempt, rc, trade.ResultRetcodeDescription());
      TradeCsv("ORDER_FAIL", 0, dir > 0 ? "BUY" : "SELL", lots, price, sl, tp, atr, "retcode " + IntegerToString((int)rc),
               0, 0, 0, 0, trade.ResultRetcodeDescription());
      if(rc != TRADE_RETCODE_REQUOTE && rc != TRADE_RETCODE_PRICE_CHANGED &&
         rc != TRADE_RETCODE_PRICE_OFF && rc != TRADE_RETCODE_TIMEOUT &&
         rc != TRADE_RETCODE_CONNECTION)
         return false;
      Sleep(1000);
   }
   return false;
}

//+------------------------------------------------------------------+
//| Change SL only if the position still exists. A position that was |
//| just closed by TP/SL is NOT an error (no noise in the log).      |
//+------------------------------------------------------------------+
bool SafeModify(const ulong ticket, const double sl, const double tp)
{
   if(!PositionSelectByTicket(ticket))
      return false;   // closed a moment ago (TP/SL hit)
   if(trade.PositionModify(ticket, sl, tp))
   {
      g_lastModTicket = ticket;
      g_lastModTime   = TimeCurrent();
      return true;
   }
   uint rc = trade.ResultRetcode();
   if(rc != TRADE_RETCODE_POSITION_CLOSED && rc != TRADE_RETCODE_NO_CHANGES)
      PrintFormat("SL change of #%I64u failed: %u %s", ticket, rc, trade.ResultRetcodeDescription());
   return false;
}

//+------------------------------------------------------------------+
//| Breakeven, trailing stop, Friday close                           |
//+------------------------------------------------------------------+
void ManagePositions()
{
   if(CountMine() == 0) { g_atrWarned = false; return; }

   double atr;
   if(!GetVal(hATR, 0, 1, atr) || atr <= 0.0)
   {
      if(!g_atrWarned)
      {
         g_atrWarned = true;
         Print("ATR not ready: managing of the open position is postponed (its own SL/TP stay active at the broker)");
      }
      return;
   }
   g_atrWarned = false;
   MqlTick tk;
   if(!SymbolInfoTick(g_sym, tk)) return;

   double point   = SymbolInfoDouble(g_sym, SYMBOL_POINT);
   int    digits  = (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS);
   long   lvl     = MathMax(SymbolInfoInteger(g_sym, SYMBOL_TRADE_STOPS_LEVEL),
                            SymbolInfoInteger(g_sym, SYMBOL_TRADE_FREEZE_LEVEL));
   double minDist = (double)(lvl + 5) * point;
   bool   friday  = IsFridayExit();
   double step    = MathMax(atr * InpTrailStepATR, 5 * point);
   double beATR    = InpScalpMode ? InpScalpBE_ATR    : InpBE_ATR;
   double trailATR = InpScalpMode ? InpScalpTrail_ATR : InpTrail_ATR;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posi.SelectByIndex(i)) continue;
      if(posi.Symbol() != g_sym || (ulong)posi.Magic() != InpMagic) continue;

      ulong  ticket = posi.Ticket();
      double open   = posi.PriceOpen();
      double sl     = posi.StopLoss();
      double tp     = posi.TakeProfit();
      double prof   = posi.Profit();

      if(friday)
      {
         if(trade.PositionClose(ticket))
            PrintFormat("Weekend protection: closed #%I64u", ticket);
         continue;
      }

      // scalp: bank a small profit when the trade did not reach TP within N minutes
      if(InpScalpMode && InpScalpBankMin > 0)
      {
         double cs        = SymbolInfoDouble(g_sym, SYMBOL_TRADE_CONTRACT_SIZE);
         double bankMoney = InpScalpBankATR * atr * posi.Volume() * cs;
         long   ageMin    = (long)((TimeCurrent() - posi.Time()) / 60);
         if(bankMoney > 0.0 && ageMin >= InpScalpBankMin && prof >= bankMoney)
         {
            if(trade.PositionClose(ticket))
               PrintFormat("Scalp: banked profit %.2f after %d min on #%I64u", prof, (int)ageMin, ticket);
            continue;
         }
      }

      if(posi.PositionType() == POSITION_TYPE_BUY)
      {
         if(tk.bid - open < atr * beATR) continue;
         double cand = MathMax(open + 10 * point, tk.bid - atr * trailATR);
         if(cand > tk.bid - minDist) cand = tk.bid - minDist;
         cand = NormalizeDouble(cand, digits);
         if(cand > sl + step || sl == 0.0)
         {
            if(InpMinModifySec > 0 && ticket == g_lastModTicket && TimeCurrent() - g_lastModTime < InpMinModifySec) continue;
            if(SafeModify(ticket, cand, tp))
            {
               PrintFormat("BUY #%I64u SL moved %.2f -> %.2f (atr %.2f, profit %.2f)", ticket, sl, cand, atr, prof);
               TradeCsv("SL_MOVE", ticket, "BUY", posi.Volume(), tk.bid, cand, tp, atr, "trail/breakeven", prof, 0, 0, 0,
                        StringFormat("old_sl=%.2f", sl));
            }
         }
      }
      else
      {
         if(open - tk.ask < atr * beATR) continue;
         double cand = MathMin(open - 10 * point, tk.ask + atr * trailATR);
         if(cand < tk.ask + minDist) cand = tk.ask + minDist;
         cand = NormalizeDouble(cand, digits);
         if(sl == 0.0 || cand < sl - step)
         {
            if(InpMinModifySec > 0 && ticket == g_lastModTicket && TimeCurrent() - g_lastModTime < InpMinModifySec) continue;
            if(SafeModify(ticket, cand, tp))
            {
               PrintFormat("SELL #%I64u SL moved %.2f -> %.2f (atr %.2f, profit %.2f)", ticket, sl, cand, atr, prof);
               TradeCsv("SL_MOVE", ticket, "SELL", posi.Volume(), tk.ask, cand, tp, atr, "trail/breakeven", prof, 0, 0, 0,
                        StringFormat("old_sl=%.2f", sl));
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
void CheckEntry()
{
   double atr  = 0.0;
   string info = "";
   int    sig  = GetSignal(atr, info);
   string block = "";

   RiskUpdate(true);   // fresh numbers from broker history

   if(!TradingAllowed(block))
   {
      // block already filled
   }
   else if(CountMine() > 0)
      block = "position already open";
   else if(!g_histOK)
      block = "history not available (fail-closed): " + g_histErr;
   else if(!InHours())
      block = "outside trading hours";
   else if((int)SymbolInfoInteger(g_sym, SYMBOL_SPREAD) > InpMaxSpreadPts)
      block = StringFormat("spread too high (%d)", (int)SymbolInfoInteger(g_sym, SYMBOL_SPREAD));
   else
   {
      double startBal = AccountInfoDouble(ACCOUNT_BALANCE) - g_closedPL;
      double lossLim  = startBal * InpMaxDailyLossPct / 100.0;
      if(g_trades >= InpMaxTradesPerDay)
         block = StringFormat("max trades today (%d)", g_trades);
      else if(!InpUseRiskPercent && g_dayLoss <= -lossLim)
         block = StringFormat("daily loss limit (%% of balance) hit (%.2f)", g_dayLoss);
      else if(LossSoft() > 0.0 && g_dayLoss <= -LossSoft())
         block = StringFormat("daily loss limit in money hit (%.2f, limit %.2f)", g_dayLoss, LossSoft());
      else if(g_hardDay == DayStart())
         block = "hard loss limit was hit today";
      else if(InpMaxConsecLosses > 0 && g_consec >= InpMaxConsecLosses && g_lastClose > 0 &&
              TimeCurrent() - g_lastClose < InpLossPauseMin * 60)
         block = StringFormat("pause after %d losses in a row", g_consec);
      else if(g_lastClose > 0 && TimeCurrent() - g_lastClose < InpCooldownBars * PeriodSeconds(InpEntryTF))
         block = "cooldown after last trade";
   }

   string s = (sig > 0) ? "BUY" : ((sig < 0) ? "SELL" : "NONE");
   if(sig != 0) s += "(" + g_sigMode + ")";
   string b = (block == "") ? "" : (" | skip: " + block);
   string f = (g_filter == "") ? "" : (" | filtered: " + g_filter);
   PrintFormat("[%s] %s signal=%s%s%s", TimeToString(iTime(g_sym, InpEntryTF, 1)), info, s, f, b);

   // --- detailed diagnostics (one line in the log + one CSV row) ---
   double bid = SymbolInfoDouble(g_sym, SYMBOL_BID);
   double ask = SymbolInfoDouble(g_sym, SYMBOL_ASK);
   int    spr = (int)SymbolInfoInteger(g_sym, SYMBOL_SPREAD);
   if(g_d.valid)
   {
      PrintFormat("DIAG M5 [scalpBuy=%d scalpSell=%d]: ema20=%.2f ema50=%.2f +DI=%.1f -DI=%.1f atr=%.2f avgATR=%.2f | M15: close=%.2f ema20=%.2f ema50=%.2f ema200=%.2f | trend: fastUp=%d fastDn=%d momUp=%d momDn=%d | pbBuy=%d pbSell=%d | room(buy/sell ATR)=%.2f/%.2f ext=%.2f ATR volOK=%d | failed: %s",
                  g_d.scBuy, g_d.scSell, g_d.fast, g_d.slow, g_d.pdi, g_d.mdi, g_d.atr, g_d.avgAtr, g_d.tc, g_d.tMid, g_d.tFast, g_d.tSlow,
                  g_d.fastUp, g_d.fastDn, g_d.momUp, g_d.momDn, g_d.pbBuy, g_d.pbSell,
                  g_d.roomBuyAtr, g_d.roomSellAtr, g_d.extAtr, g_d.volOK, g_d.fails == "" ? "-" : g_d.fails);
   }
   else
      Print("DIAG: ", g_d.fails);
   PrintFormat("RISK: trades today %d/%d | closed P/L %.2f | open P/L %.2f | day P/L %+.2f (stop new trades at -%.2f, close all at -%.2f) | losing streak %d | history %s | balance %.2f equity %.2f",
               g_trades, InpMaxTradesPerDay, g_closedPL, g_floating, g_dayLoss, LossSoft(), LossHard(),
               g_consec, g_histOK ? "OK" : "FAIL", AccountInfoDouble(ACCOUNT_BALANCE), AccountInfoDouble(ACCOUNT_EQUITY));

   string csv = TimeToString(iTime(g_sym, InpEntryTF, 1), TIME_DATE | TIME_MINUTES) + "," +
                TimeToString(TimeGMT(), TIME_DATE | TIME_SECONDS) + "," + Fm(bid) + "," + Fm(ask) + "," + IntegerToString(spr) + ",";
   if(g_d.valid)
      csv += Fm(g_d.o) + "," + Fm(g_d.h) + "," + Fm(g_d.l) + "," + Fm(g_d.c) + "," +
             Fm(g_d.fast) + "," + Fm(g_d.slow) + "," + Fm(g_d.rsi, 1) + "," + Fm(g_d.adx, 1) + "," +
             Fm(g_d.pdi, 1) + "," + Fm(g_d.mdi, 1) + "," + Fm(g_d.atr) + "," + Fm(g_d.avgAtr) + "," +
             Fm(g_d.tc) + "," + Fm(g_d.tMid) + "," + Fm(g_d.tFast) + "," + Fm(g_d.tSlow) + "," +
             Bs(g_d.fastUp) + "," + Bs(g_d.fastDn) + "," + Bs(g_d.momUp) + "," + Bs(g_d.momDn) + "," +
             Bs(g_d.trendUp) + "," + Bs(g_d.trendDn) + "," + Bs(g_d.strong) + "," + Bs(g_d.calm) + "," +
             Bs(g_d.pbBuy) + "," + Bs(g_d.pbSell) + "," + Bs(g_d.boBuy) + "," + Bs(g_d.boSell) + "," +
             Fm(g_d.lowN) + "," + Fm(g_d.highN) + "," + Fm(g_d.roomBuyAtr) + "," + Fm(g_d.roomSellAtr) + "," +
             Fm(g_d.extAtr) + "," + Bs(g_d.volOK) + ",";
   else
      csv += ",,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,,";
   StringReplace(g_d.fails, ",", ";");
   string bl = block; StringReplace(bl, ",", ";");
   csv += s + "," + g_d.fails + "," + bl + "," + IntegerToString(g_trades) + "," + Fm(g_closedPL) + "," +
          Fm(g_floating) + "," + Fm(g_dayLoss) + "," + IntegerToString(g_consec) + "," + (g_histOK ? "1" : "0") + "," +
          Fm(AccountInfoDouble(ACCOUNT_BALANCE)) + "," + Fm(AccountInfoDouble(ACCOUNT_EQUITY));
   AppendFile(BARS_FILE,
              "bar_server,time_utc,bid,ask,spread,o,h,l,c,m5_ema20,m5_ema50,rsi,adx,plus_di,minus_di,atr,avg_atr,m15_close,m15_ema20,m15_ema50,m15_ema200,fastUp,fastDn,momUp,momDn,trendUp,trendDn,strong,calm,pbBuy,pbSell,boBuy,boSell,lowN,highN,room_buy_atr,room_sell_atr,ext_atr,volOK,signal,failed,block,trades_today,closed_pl,open_pl,day_loss,consec_losses,history_ok,balance,equity",
              csv);

   if(sig == 0 || block != "")
      return;
   OpenTrade(sig, atr);
}

//+------------------------------------------------------------------+
void Process()
{
   if(g_sym == "") return;
   RiskUpdate(false);
   ManagePositions();
   datetime bar = iTime(g_sym, InpEntryTF, 0);
   if(bar == 0 || bar == g_lastBar) return;
   g_lastBar = bar;
   CheckEntry();
}

//+------------------------------------------------------------------+
string ReasonText(const long r)
{
   switch((int)r)
   {
      case DEAL_REASON_SL:      return "SL";
      case DEAL_REASON_TP:      return "TP";
      case DEAL_REASON_EXPERT:  return "EA (trail/friday/hard limit)";
      case DEAL_REASON_CLIENT:
      case DEAL_REASON_MOBILE:
      case DEAL_REASON_WEB:     return "MANUAL";
      case DEAL_REASON_SO:      return "STOP-OUT";
   }
   return "other(" + IntegerToString((int)r) + ")";
}

//+------------------------------------------------------------------+
//| Log every closing deal of this bot with its reason and costs     |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || trans.deal == 0) return;
   if(!HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetString(trans.deal, DEAL_SYMBOL) != g_sym) return;
   if((ulong)HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpMagic) return;
   g_nextRisk = 0;   // force a fresh risk update
   if(HistoryDealGetInteger(trans.deal, DEAL_ENTRY) != DEAL_ENTRY_OUT) return;

   double p  = HistoryDealGetDouble(trans.deal, DEAL_PROFIT);
   double sw = HistoryDealGetDouble(trans.deal, DEAL_SWAP);
   double cm = HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
   double fe = HistoryDealGetDouble(trans.deal, DEAL_FEE);
   double px = HistoryDealGetDouble(trans.deal, DEAL_PRICE);
   double vo = HistoryDealGetDouble(trans.deal, DEAL_VOLUME);
   long   dt = HistoryDealGetInteger(trans.deal, DEAL_TYPE);
   string side = (dt == DEAL_TYPE_BUY) ? "SELL" : "BUY";   // closing deal is the opposite of the position
   string why  = ReasonText(HistoryDealGetInteger(trans.deal, DEAL_REASON));
   ulong  pid  = (ulong)HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
   PrintFormat("<<< CLOSED %s #%I64u %.2f @ %.2f reason=%s | profit %.2f swap %.2f commission %.2f fee %.2f = net %.2f",
               side, pid, vo, px, why, p, sw, cm, fe, p + sw + cm + fe);
   TradeCsv("CLOSE", pid, side, vo, px, 0, 0, 0, why, p, sw, cm, fe, "deal " + IntegerToString((long)trans.deal));
}

//+------------------------------------------------------------------+
int OnInit()
{
   g_startTime = TimeCurrent();
   g_sym = ResolveSymbol();
   if(g_sym == "")
   {
      Print("ERROR: gold symbol not found (tried '", InpSymbol, "', chart, XAUUSD*)");
      return INIT_FAILED;
   }
   if(InpLots <= 0.0 || InpSL_ATR <= 0.0 || InpTP_ATR <= 0.0 ||
      (InpUseRiskPercent && (InpRiskPercent <= 0.0 || InpRiskPercent > 5.0)))
   {
      Print("ERROR: invalid inputs (risk percent must be > 0 and <= 5 when enabled)");
      return INIT_PARAMETERS_INCORRECT;
   }

   // demo-only guard: a blocked account never gets an EA that is running
   string gw = "";
   bool connected = (TerminalInfoInteger(TERMINAL_CONNECTED) && AccountInfoInteger(ACCOUNT_LOGIN) > 0);
   if(connected && !AccountGuard(gw))
   {
      Print(gw);
      Print("XAUUSD SmartBot ", EA_VERSION, " will NOT start on this account. To allow real money you must change the code on purpose (InpDemoOnly=false and InpRealConfirm).");
      return INIT_FAILED;
   }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(30);
   trade.SetTypeFillingBySymbol(g_sym);
   trade.SetAsyncMode(false);

   hFast      = iMA(g_sym, InpEntryTF, InpFastEMA,  0, MODE_EMA, PRICE_CLOSE);
   hSlow      = iMA(g_sym, InpEntryTF, InpSlowEMA,  0, MODE_EMA, PRICE_CLOSE);
   hTrendFast = iMA(g_sym, InpTrendTF, InpSlowEMA,  0, MODE_EMA, PRICE_CLOSE);
   hTrendSlow = iMA(g_sym, InpTrendTF, InpTrendEMA, 0, MODE_EMA, PRICE_CLOSE);
   hTrendMid  = iMA(g_sym, InpTrendTF, InpFastEMA,  0, MODE_EMA, PRICE_CLOSE);
   hRSI       = iRSI(g_sym, InpEntryTF, InpRSIPeriod, PRICE_CLOSE);
   hADX       = iADX(g_sym, InpEntryTF, InpADXPeriod);
   hATR       = iATR(g_sym, InpEntryTF, InpATRPeriod);
   if(hFast == INVALID_HANDLE || hSlow == INVALID_HANDLE || hTrendFast == INVALID_HANDLE ||
      hTrendSlow == INVALID_HANDLE || hTrendMid == INVALID_HANDLE || hRSI == INVALID_HANDLE || hADX == INVALID_HANDLE ||
      hATR == INVALID_HANDLE)
   {
      Print("ERROR: failed to create indicators, error ", GetLastError());
      return INIT_FAILED;
   }

   // wait for the next new bar before the first entry (no late entries after restart)
   g_lastBar = iTime(g_sym, InpEntryTF, 0);
   g_histOK  = false;   // fail-closed until the first successful history read
   EventSetTimer(5);

   long   mode = AccountInfoInteger(ACCOUNT_TRADE_MODE);
   string mt   = (mode == ACCOUNT_TRADE_MODE_DEMO) ? "DEMO" : ((mode == ACCOUNT_TRADE_MODE_REAL) ? "REAL" : "CONTEST");
   PrintFormat("XAUUSD SmartBot %s (build 3.40) started | account %I64d @ %s | %s | currency %s | symbol %s | sizing %s | magic %I64u",
               EA_VERSION, AccountInfoInteger(ACCOUNT_LOGIN), AccountInfoString(ACCOUNT_SERVER), mt,
               AccountInfoString(ACCOUNT_CURRENCY), g_sym,
               InpUseRiskPercent ? StringFormat("risk %.2f%% equity", InpRiskPercent) : StringFormat("fixed %.2f lots", NormLots(InpLots)), InpMagic);
   PrintFormat("GUARD: InpDemoOnly=%s, real confirm key %s | limits: soft -%.2f, hard -%.2f, %.1f%%, max trades %d, loss streak %d -> pause %d min",
               InpDemoOnly ? "true" : "false", (InpRealConfirm == REAL_KEY) ? "SET" : "not set",
               LossSoft(), LossHard(), InpMaxDailyLossPct, InpMaxTradesPerDay, InpMaxConsecLosses, InpLossPauseMin);
   PrintFormat("INPUTS: TF %s/%s EMA %d/%d/%d fastTrend=%s momADX=%.0f RSI buy %.0f-%.0f sell %.0f-%.0f minADX=%.0f room=%.1f ext=%.1f volRatio=%.1f SL %.1f-%.1f TP %.1f RR %.1f BE %.1f trail %.1f spread<=%d hours %d-%d fridayClose=%s@%d cooldown %d bars",
               EnumToString(InpEntryTF), EnumToString(InpTrendTF), InpFastEMA, InpSlowEMA, InpTrendEMA,
               InpFastTrend ? "true" : "false", InpMomADX, InpRSIBuyMin, InpRSIBuyMax, InpRSISellMin, InpRSISellMax,
               InpMinADX, InpMinRoomATR, InpMaxExtATR, InpMaxATRRatio, InpSL_MinATR, InpSL_ATR, InpTP_ATR, InpMinRR,
               InpBE_ATR, InpTrail_ATR, InpMaxSpreadPts, InpStartHour, InpEndHour, InpFridayClose ? "true" : "false",
               InpFridayCloseHour, InpCooldownBars);
   PrintFormat("SCALP INPUTS: on=%s ADX>=%.0f body>=%.2f ATR ext<=%.1f (strong ADX>=%.0f: %.1f) volRatio<=%.1f RSI %.0f-%.0f counter-trend ADX>=%.0f | SL %.1f-%.1f TP %.1f RR %.1f | BE %.1f trail %.2f | bank %d min @ %.2f ATR | spread<=%.0f%% of TP",
               InpScalpMode ? "true" : "false", InpScalpADX, InpScalpBodyATR, InpScalpMaxExtATR, InpScalpStrongADX, InpScalpMaxExtStrongATR,
               InpScalpMaxATRRatio, InpScalpRSIMin, InpScalpRSIMax, InpScalpCounterADX, InpScalpSL_MinATR, InpScalpSL_MaxATR,
               InpScalpTP_ATR, InpScalpMinRR, InpScalpBE_ATR, InpScalpTrail_ATR, InpScalpBankMin, InpScalpBankATR, InpScalpMaxSpreadTP * 100.0);
   PrintFormat("TIME: server %s, UTC %s, offset %d h | symbol digits %d, stops level %d, spread %d pts",
               TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), TimeToString(TimeGMT(), TIME_DATE | TIME_SECONDS),
               (int)((TimeTradeServer() - TimeGMT()) / 3600), (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS),
               (int)SymbolInfoInteger(g_sym, SYMBOL_TRADE_STOPS_LEVEL), (int)SymbolInfoInteger(g_sym, SYMBOL_SPREAD));
   if(AccountInfoString(ACCOUNT_CURRENCY) != "USD")
      Print("NOTE: account currency is not USD. Money limits are in ", AccountInfoString(ACCOUNT_CURRENCY), " (no conversion).");
   if(LossHard() > 0.0 && LossSoft() > 0.0 && LossHard() <= LossSoft())
      Print("WARNING: hard loss limit should be larger than the soft limit.");

   // positions found after a restart
   int found = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posi.SelectByIndex(i)) continue;
      if(posi.Symbol() != g_sym || (ulong)posi.Magic() != InpMagic) continue;
      found++;
      PrintFormat("FOUND open position #%I64u %s %.2f @ %.2f SL=%.2f TP=%.2f profit %.2f - managed again (breakeven/trailing continue, no new trade)",
                  posi.Ticket(), posi.PositionType() == POSITION_TYPE_BUY ? "BUY" : "SELL", posi.Volume(),
                  posi.PriceOpen(), posi.StopLoss(), posi.TakeProfit(), posi.Profit());
      if(posi.StopLoss() == 0.0 || posi.TakeProfit() == 0.0)
         PrintFormat("WARNING: position #%I64u has no SL or no TP. The bot does NOT add one by itself; check it by hand.", posi.Ticket());
   }
   PrintFormat("Open positions of this bot: %d", found);

   RiskUpdate(true);
   if(g_histOK)
      PrintFormat("History check at start: OK (trades today %d, closed P/L %.2f)", g_trades, g_closedPL);
   else
      Print("History check at start: not ready yet, new entries stay blocked and it is retried every 5 s");

   string why = "";
   if(!TradingAllowed(why))
      Print("WARNING: trading not possible yet: ", why);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   if(hFast      != INVALID_HANDLE) IndicatorRelease(hFast);
   if(hSlow      != INVALID_HANDLE) IndicatorRelease(hSlow);
   if(hTrendFast != INVALID_HANDLE) IndicatorRelease(hTrendFast);
   if(hTrendSlow != INVALID_HANDLE) IndicatorRelease(hTrendSlow);
   if(hTrendMid  != INVALID_HANDLE) IndicatorRelease(hTrendMid);
   if(hRSI       != INVALID_HANDLE) IndicatorRelease(hRSI);
   if(hADX       != INVALID_HANDLE) IndicatorRelease(hADX);
   if(hATR       != INVALID_HANDLE) IndicatorRelease(hATR);
   Print("XAUUSD SmartBot stopped, reason ", reason);
}

void OnTick()  { Process(); }
void OnTimer() { Process(); }
//+------------------------------------------------------------------+
