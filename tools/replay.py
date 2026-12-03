#!/usr/bin/env python3
"""Replay the scalp rules on the bot's own bars CSV and simulate the trades (ROUGH estimate).
Usage: python3 replay.py [path-to-bars.csv] [date-filter e.g. 2026.12.03]
- Uses only data the bot logged (closed M5 bars). Entry = close of the signal bar (+spread for BUY).
- Inside one bar the worst case is assumed (stop loss is checked before take profit).
- No commission/swap. 0.01 lot of XAUUSD = about 1 USD per 1.00 price move.
This is an estimate to compare rules, NOT a promise of profit."""
import csv, sys

DEFAULT = "/opt/XAUUSD/wine/drive_c/Program Files/MetaTrader 5/MQL5/Files/XAUUSD_SmartBot_v22_bars.csv"
path = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] else DEFAULT
dfilter = sys.argv[2] if len(sys.argv) > 2 else ""

# --- scalp parameters (same as the EA defaults, v3.1) ---
P = dict(adx=20.0, body=0.25, ext=2.5, strong_adx=35.0, ext_strong=4.0, vol=2.5, counter_adx=28.0,
         rsi_min=50.0, rsi_max=82.0, sl_min=0.7, sl_max=1.1, tp=1.0, rr=0.9, be=0.4, trail=0.35,
         bank_min=15, bank_atr=0.2, max_spread_tp=0.25, cooldown=1, step=0.1)

def f(x):
    try: return float(x)
    except: return None

rows = []
with open(path, newline="", encoding="utf-8", errors="replace") as fh:
    for r in csv.DictReader(fh):
        o = f(r.get("o"))
        if o is None: continue
        rows.append(dict(t=r["bar_server"], o=o, h=f(r["h"]), l=f(r["l"]), c=f(r["c"]), ema20=f(r["m5_ema20"]),
                         ema50=f(r["m5_ema50"]), rsi=f(r["rsi"]), adx=f(r["adx"]), pdi=f(r["plus_di"]), mdi=f(r["minus_di"]),
                         atr=f(r["atr"]), avg=f(r["avg_atr"]), trendUp=r["trendUp"] == "1", trendDn=r["trendDn"] == "1",
                         spr=(f(r["spread"]) or 21) / 100.0, sig=r.get("signal", "")))
if not rows:
    print("No usable rows in", path); sys.exit(1)

def scalp(r):
    atr = r["atr"]; c = r["c"]; o = r["o"]; h = r["h"]; l = r["l"]; adx = r["adx"]
    body = abs(c - o); rng = h - l
    ext = abs(c - r["ema20"])
    lim = P["ext_strong"] if adx >= P["strong_adx"] else P["ext"]
    calm = rng <= 2.5 * atr
    vol = atr <= P["vol"] * r["avg"]
    adxS = adx >= P["adx"]; bodyOK = body >= P["body"] * atr
    earlyUp = c > r["ema50"] and adx >= P["adx"] + 10; earlyDn = c < r["ema50"] and adx >= P["adx"] + 10
    dirUp = c > r["ema20"] and r["pdi"] > r["mdi"] and (r["ema20"] > r["ema50"] or earlyUp)
    dirDn = c < r["ema20"] and r["mdi"] > r["pdi"] and (r["ema20"] < r["ema50"] or earlyDn)
    cUp = r["trendDn"] and adx < P["counter_adx"]; cDn = r["trendUp"] and adx < P["counter_adx"]
    buy = dirUp and adxS and c > o and bodyOK and (c - l) >= 0.6 * rng and ext <= lim * atr and vol and calm \
          and P["rsi_min"] <= r["rsi"] <= P["rsi_max"] and not cUp
    sell = dirDn and adxS and c < o and bodyOK and (h - c) >= 0.6 * rng and ext <= lim * atr and vol and calm \
           and 100 - P["rsi_max"] <= r["rsi"] <= 100 - P["rsi_min"] and not cDn
    return 1 if buy else (-1 if sell else 0)

trades = []; i = 0; n = len(rows); free_from = 0
sigs_all = []
while i < n - 1:
    r = rows[i]
    d = scalp(r) if i >= free_from else 0
    if r["t"].startswith(dfilter) and d != 0: sigs_all.append((r["t"], "BUY" if d > 0 else "SELL"))
    if d == 0 or not r["t"].startswith(dfilter):
        i += 1; continue
    atr = r["atr"]; spr = r["spr"]
    entry = r["c"] + spr if d > 0 else r["c"]
    win = rows[max(0, i - 4): i + 1]
    if d > 0: dist = (entry - min(x["l"] for x in win)) + 0.25 * atr
    else:     dist = (max(x["h"] for x in win) - entry) + 0.25 * atr
    dist = min(max(dist, P["sl_min"] * atr), P["sl_max"] * atr)
    tpd = max(P["tp"] * atr, dist * P["rr"])
    if spr > P["max_spread_tp"] * tpd:
        i += 1; continue
    sl = entry - dist if d > 0 else entry + dist
    tp = entry + tpd if d > 0 else entry - tpd
    exit_px = None; why = ""; j = i + 1
    while j < n:
        b = rows[j]
        hi, lo = (b["h"], b["l"]) if d > 0 else (b["h"] + spr, b["l"] + spr)   # SELL exits at ask
        if d > 0:
            if lo <= sl: exit_px, why = sl, ("SL" if (sl < entry if d > 0 else sl > entry) else "TRAIL"); break
            if hi >= tp: exit_px, why = tp, "TP"; break
            prof_best = hi - entry
        else:
            if hi >= sl: exit_px, why = sl, ("SL" if (sl < entry if d > 0 else sl > entry) else "TRAIL"); break
            if lo <= tp: exit_px, why = tp, "TP"; break
            prof_best = entry - lo
        if prof_best >= P["be"] * atr:       # breakeven + trailing
            if d > 0:
                cand = max(entry + 0.10, hi - P["trail"] * atr)
                if cand > sl + P["step"] * atr: sl = cand
            else:
                cand = min(entry - 0.10, lo + P["trail"] * atr)
                if cand < sl - P["step"] * atr: sl = cand
        age_min = (j - i) * 5
        cl = b["c"] if d > 0 else b["c"] + spr
        prof = (cl - entry) if d > 0 else (entry - cl)
        if P["bank_min"] and age_min >= P["bank_min"] and prof >= P["bank_atr"] * atr:
            exit_px, why = cl, "BANK"; break
        j += 1
    if exit_px is None:
        j = n - 1; b = rows[j]; exit_px = b["c"] if d > 0 else b["c"] + spr; why = "OPEN/END"
    pnl = (exit_px - entry) if d > 0 else (entry - exit_px)
    trades.append((r["t"], "BUY" if d > 0 else "SELL", entry, exit_px, why, pnl, rows[j]["t"]))
    free_from = j + P["cooldown"] + 1
    i = max(j, i + 1)

print("Rows used: %d  (%s .. %s)  filter='%s'" % (n, rows[0]["t"], rows[-1]["t"], dfilter))
print("\nScalp signals found: %d" % len(sigs_all))
print("\nSimulated scalp trades (0.01 lot):")
print("%-17s %-5s %9s %9s %-8s %7s  closed" % ("signal bar", "side", "entry", "exit", "reason", "USD"))
tot = gp = gl = 0.0; w = 0
for t, s_, e, x, why, pnl, tc in trades:
    print("%-17s %-5s %9.2f %9.2f %-8s %+7.2f  %s" % (t, s_, e, x, why, pnl, tc))
    tot += pnl
    if pnl > 0: gp += pnl; w += 1
    else: gl += -pnl
k = len(trades)
print("\nTrades: %d  wins: %d (%.0f%%)  net: %+.2f USD  profit factor: %s" %
      (k, w, 100.0 * w / k if k else 0, tot, ("%.2f" % (gp / gl)) if gl > 0 else "n/a"))
print("Remember: ROUGH estimate from closed bars; the real bot may differ. Not a promise of profit.")
