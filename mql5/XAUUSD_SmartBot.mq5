//+------------------------------------------------------------------+
//|                                              XAUUSD_SmartBot.mq5 |
//|  Gold (XAUUSD) trend-following Expert Advisor for MetaTrader 5   |
//|  v2: smarter entries (no chasing), swing stop loss, loss guards  |
//|  - M15 trend filter (EMA50 / EMA200), M5 pullback entry          |
//|  - Anti-chase: needs room to move, not extended, calm volatility |
//|  - Swing-based stop loss, ATR take profit, breakeven, trailing   |
//|  - Spread, hours, daily-loss ($ and %), loss-streak pause        |
//|  - Fixed lot (default 0.01), one position at a time              |
//|  - Works on DEMO and REAL accounts (InpDemoOnly = false)         |
//+------------------------------------------------------------------+
#property copyright "AndamAziz"
#property link      "https://github.com/AndamAziz/xauusd"
#property version   "2.10"
#property description "XAUUSD Smart Bot - automatic BUY/SELL on gold, fixed lot."

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>

//--- General
input group "General"
input string          InpSymbol          = "";        // Symbol ("" = chart symbol, auto-detect XAUUSD)
input ulong           InpMagic           = 20261201;  // Magic number (identifies this bot's trades)
input double          InpLots            = 0.01;      // Fixed lot size
input bool            InpAllowBuy        = true;      // Allow BUY trades
input bool            InpAllowSell       = true;      // Allow SELL trades
input bool            InpDemoOnly        = false;     // true = trade ONLY on demo accounts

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
input bool            InpUseSwingSL      = true;       // Stop loss behind the recent swing high/low
input int             InpSwingBars       = 5;          // Swing look-back bars
input double          InpSL_MinATR       = 0.8;        // Stop loss minimum = N x ATR
input double          InpSL_ATR          = 1.3;        // Stop loss maximum = N x ATR (fixed SL if swing SL is off)
input double          InpTP_ATR          = 1.4;        // Take profit = N x ATR
input double          InpMinRR           = 1.3;        // Take profit is at least N x the stop distance
input double          InpBE_ATR          = 0.7;        // Move SL to breakeven after N x ATR profit
input double          InpTrail_ATR       = 0.7;        // Trailing distance = N x ATR
input double          InpTrailStepATR    = 0.1;        // Move the trailing stop only in steps of N x ATR
input int             InpMaxSpreadPts    = 60;         // Max spread (points)
input int             InpMaxTradesPerDay = 15;         // Max new trades per day
input double          InpMaxDailyLossPct = 3.0;        // Stop trading for the day after this % loss
input double          InpMaxDailyLossUSD = 25.0;       // Stop trading for the day after this much loss in account currency (0 = off)
input int             InpMaxConsecLosses = 2;          // Pause after N losing trades in a row (0 = off)
input int             InpLossPauseMin    = 45;         // Pause length in minutes
input int             InpCooldownBars    = 2;          // Bars to wait after a trade closes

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
//| Today's trades count, closed P/L and last close time             |
//+------------------------------------------------------------------+
void DayStats(int &tradesToday, double &closedPL, datetime &lastClose, int &consecLoss)
{
   consecLoss  = 0;
   tradesToday = 0;
   closedPL    = 0.0;
   lastClose   = 0;
   datetime ds = DayStart();
   if(!HistorySelect(ds - 86400, TimeCurrent() + 60))
      return;
   int n = HistoryDealsTotal();
   for(int i = 0; i < n; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) != g_sym) continue;
      if((ulong)HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic) continue;
      datetime tm    = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
      long     entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      double   pl    = HistoryDealGetDouble(d, DEAL_PROFIT)
                     + HistoryDealGetDouble(d, DEAL_SWAP)
                     + HistoryDealGetDouble(d, DEAL_COMMISSION);
      if(entry == DEAL_ENTRY_IN)
      {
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
bool TradingAllowed(string &why)
{
   if(!TerminalInfoInteger(TERMINAL_CONNECTED))      { why = "terminal not connected"; return false; }
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))  { why = "Algo Trading is OFF in terminal"; return false; }
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))            { why = "EA not allowed to trade"; return false; }
   if(!AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))    { why = "account trading disabled"; return false; }
   if(!AccountInfoInteger(ACCOUNT_TRADE_EXPERT))     { why = "broker disabled EA trading"; return false; }
   if(InpDemoOnly && AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO)
                                                     { why = "NOT a demo account (InpDemoOnly=true)"; return false; }
   if(SymbolInfoInteger(g_sym, SYMBOL_TRADE_MODE) != SYMBOL_TRADE_MODE_FULL)
                                                     { why = "symbol trading closed"; return false; }
   return true;
}

//+------------------------------------------------------------------+
//| +1 = BUY, -1 = SELL, 0 = no trade                                |
//+------------------------------------------------------------------+
int GetSignal(double &atr, string &info)
{
   double fast, slow, tFast, tSlow, tMid, rsi, adx, pdi, mdi;
   atr = 0.0;
   if(!GetVal(hFast, 0, 1, fast) || !GetVal(hSlow, 0, 1, slow) ||
      !GetVal(hTrendFast, 0, 1, tFast) || !GetVal(hTrendSlow, 0, 1, tSlow) ||
      !GetVal(hTrendMid, 0, 1, tMid) ||
      !GetVal(hRSI, 0, 1, rsi) || !GetVal(hADX, 0, 1, adx) ||
      !GetVal(hADX, 1, 1, pdi) || !GetVal(hADX, 2, 1, mdi) ||
      !GetVal(hATR, 0, 1, atr))
   {
      info = "indicator data not ready";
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
      return 0;
   }

   bool trendUp, trendDn;
   if(InpFastTrend)
   {
      bool fastUp = (tMid > tFast) && (tc > tFast);
      bool fastDn = (tMid < tFast) && (tc < tFast);
      bool momUp  = (adx >= InpMomADX) && pdi > mdi && fast > slow && tc > tMid;
      bool momDn  = (adx >= InpMomADX) && mdi > pdi && fast < slow && tc < tMid;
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
   bool notExt = (MathAbs(c - fast) <= InpMaxExtATR * atr);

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

   bool buyBase  = trendUp && strong && calm && pdi > mdi && fast > slow && (pbBuy || boBuy) &&
                   rsi >= InpRSIBuyMin && rsi <= InpRSIBuyMax;

   bool sellBase = trendDn && strong && calm && mdi > pdi && fast < slow && (pbSell || boSell) &&
                   rsi >= InpRSISellMin && rsi <= InpRSISellMax;

   bool buy  = buyBase  && roomBuy  && notExt && volOK;
   bool sell = sellBase && roomSell && notExt && volOK;

   g_filter = "";
   if((buyBase && !buy) || (sellBase && !sell))
   {
      bool noRoom = buyBase ? !roomBuy : !roomSell;
      if(noRoom)       g_filter = "no room to move (price at recent extreme)";
      else if(!notExt) g_filter = "price overextended from EMA20";
      else if(!volOK)  g_filter = "volatility too high";
   }

   string tr = trendUp ? "UP" : (trendDn ? "DOWN" : "FLAT");
   info = StringFormat("trend=%s adx=%.1f rsi=%.1f atr=%.2f", tr, adx, rsi, atr);

   if(buy && InpAllowBuy)   return 1;
   if(sell && InpAllowSell) return -1;
   return 0;
}

//+------------------------------------------------------------------+
bool OpenTrade(const int dir, const double atr)
{
   double point   = SymbolInfoDouble(g_sym, SYMBOL_POINT);
   int    digits  = (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS);
   double minDist = (double)(SymbolInfoInteger(g_sym, SYMBOL_TRADE_STOPS_LEVEL) + 10) * point;
   double slDist  = atr * InpSL_ATR;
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
      MqlTick t0;
      if(ref > 0.0 && SymbolInfoTick(g_sym, t0))
      {
         double px = (dir > 0) ? t0.ask : t0.bid;
         double d  = ((dir > 0) ? (px - ref) : (ref - px)) + 0.25 * atr;
         slDist = MathMin(MathMax(d, atr * InpSL_MinATR), atr * InpSL_ATR);
      }
   }
   slDist = MathMax(slDist, minDist);
   double tpDist  = MathMax(MathMax(atr * InpTP_ATR, slDist * InpMinRR), minDist);
   double lots    = NormLots(InpLots);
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

      bool ok = (dir > 0) ? trade.Buy(lots, g_sym, price, sl, tp, "XAUUSD SmartBot")
                          : trade.Sell(lots, g_sym, price, sl, tp, "XAUUSD SmartBot");
      uint rc = trade.ResultRetcode();
      if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_DONE_PARTIAL))
      {
         PrintFormat(">>> OPENED %s %.2f %s @ %.2f  SL=%.2f  TP=%.2f",
                     dir > 0 ? "BUY" : "SELL", lots, g_sym, trade.ResultPrice(), sl, tp);
         return true;
      }
      PrintFormat("Order failed (attempt %d): %u %s", attempt, rc, trade.ResultRetcodeDescription());
      if(rc != TRADE_RETCODE_REQUOTE && rc != TRADE_RETCODE_PRICE_CHANGED &&
         rc != TRADE_RETCODE_PRICE_OFF && rc != TRADE_RETCODE_TIMEOUT &&
         rc != TRADE_RETCODE_CONNECTION)
         return false;
      Sleep(1000);
   }
   return false;
}

//+------------------------------------------------------------------+
//| Breakeven, trailing stop, Friday close                           |
//+------------------------------------------------------------------+
void ManagePositions()
{
   if(CountMine() == 0) return;

   double atr;
   if(!GetVal(hATR, 0, 1, atr) || atr <= 0.0) return;
   MqlTick tk;
   if(!SymbolInfoTick(g_sym, tk)) return;

   double point   = SymbolInfoDouble(g_sym, SYMBOL_POINT);
   int    digits  = (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS);
   long   lvl     = MathMax(SymbolInfoInteger(g_sym, SYMBOL_TRADE_STOPS_LEVEL),
                            SymbolInfoInteger(g_sym, SYMBOL_TRADE_FREEZE_LEVEL));
   double minDist = (double)(lvl + 5) * point;
   bool   friday  = IsFridayExit();
   double step    = MathMax(atr * InpTrailStepATR, 5 * point);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posi.SelectByIndex(i)) continue;
      if(posi.Symbol() != g_sym || (ulong)posi.Magic() != InpMagic) continue;

      ulong  ticket = posi.Ticket();
      double open   = posi.PriceOpen();
      double sl     = posi.StopLoss();
      double tp     = posi.TakeProfit();

      if(friday)
      {
         if(trade.PositionClose(ticket))
            PrintFormat("Weekend protection: closed #%I64u", ticket);
         continue;
      }

      if(posi.PositionType() == POSITION_TYPE_BUY)
      {
         if(tk.bid - open < atr * InpBE_ATR) continue;
         double cand = MathMax(open + 10 * point, tk.bid - atr * InpTrail_ATR);
         if(cand > tk.bid - minDist) cand = tk.bid - minDist;
         cand = NormalizeDouble(cand, digits);
         if(cand > sl + step || sl == 0.0)
         {
            if(trade.PositionModify(ticket, cand, tp))
               PrintFormat("BUY #%I64u SL moved to %.2f", ticket, cand);
         }
      }
      else
      {
         if(open - tk.ask < atr * InpBE_ATR) continue;
         double cand = MathMin(open - 10 * point, tk.ask + atr * InpTrail_ATR);
         if(cand < tk.ask + minDist) cand = tk.ask + minDist;
         cand = NormalizeDouble(cand, digits);
         if(sl == 0.0 || cand < sl - step)
         {
            if(trade.PositionModify(ticket, cand, tp))
               PrintFormat("SELL #%I64u SL moved to %.2f", ticket, cand);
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

   if(!TradingAllowed(block))
   {
      // block already filled
   }
   else if(CountMine() > 0)
      block = "position already open";
   else if(!InHours())
      block = "outside trading hours";
   else if((int)SymbolInfoInteger(g_sym, SYMBOL_SPREAD) > InpMaxSpreadPts)
      block = StringFormat("spread too high (%d)", (int)SymbolInfoInteger(g_sym, SYMBOL_SPREAD));
   else
   {
      int trades, consec; double closedPL; datetime lastClose;
      DayStats(trades, closedPL, lastClose, consec);
      double startBal = AccountInfoDouble(ACCOUNT_BALANCE) - closedPL;
      double lossLim  = startBal * InpMaxDailyLossPct / 100.0;
      if(trades >= InpMaxTradesPerDay)
         block = StringFormat("max trades today (%d)", trades);
      else if(closedPL + FloatingPL() <= -lossLim)
         block = StringFormat("daily loss limit hit (%.2f)", closedPL);
      else if(InpMaxDailyLossUSD > 0.0 && closedPL + FloatingPL() <= -InpMaxDailyLossUSD)
         block = StringFormat("daily loss limit in money hit (%.2f)", closedPL);
      else if(InpMaxConsecLosses > 0 && consec >= InpMaxConsecLosses && lastClose > 0 &&
              TimeCurrent() - lastClose < InpLossPauseMin * 60)
         block = StringFormat("pause after %d losses in a row", consec);
      else if(lastClose > 0 && TimeCurrent() - lastClose < InpCooldownBars * PeriodSeconds(InpEntryTF))
         block = "cooldown after last trade";
   }

   string s = (sig > 0) ? "BUY" : ((sig < 0) ? "SELL" : "NONE");
   string b = (block == "") ? "" : (" | skip: " + block);
   string f = (g_filter == "") ? "" : (" | filtered: " + g_filter);
   PrintFormat("[%s] %s signal=%s%s%s", TimeToString(iTime(g_sym, InpEntryTF, 1)), info, s, f, b);

   if(sig == 0 || block != "")
      return;
   OpenTrade(sig, atr);
}

//+------------------------------------------------------------------+
void Process()
{
   if(g_sym == "") return;
   ManagePositions();
   datetime bar = iTime(g_sym, InpEntryTF, 0);
   if(bar == 0 || bar == g_lastBar) return;
   g_lastBar = bar;
   CheckEntry();
}

//+------------------------------------------------------------------+
int OnInit()
{
   g_sym = ResolveSymbol();
   if(g_sym == "")
   {
      Print("ERROR: gold symbol not found (tried '", InpSymbol, "', chart, XAUUSD*)");
      return INIT_FAILED;
   }
   if(InpLots <= 0.0 || InpSL_ATR <= 0.0 || InpTP_ATR <= 0.0)
   {
      Print("ERROR: invalid inputs");
      return INIT_PARAMETERS_INCORRECT;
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
   EventSetTimer(5);

   PrintFormat("XAUUSD SmartBot started | account %I64d @ %s | %s | symbol %s | lot %.2f | magic %I64u",
               AccountInfoInteger(ACCOUNT_LOGIN), AccountInfoString(ACCOUNT_SERVER),
               AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO ? "DEMO" : "REAL",
               g_sym, NormLots(InpLots), InpMagic);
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
