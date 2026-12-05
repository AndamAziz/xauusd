# XAUUSD SmartBot (MetaTrader 5)

بۆتی ئۆتۆماتیکی BUY / SELL بۆ زێڕ (XAUUSD) لە MetaTrader 5، بە لۆتی **0.01**.
Automatic BUY/SELL Expert Advisor for gold on MT5, fixed lot 0.01. Tested target: **Vantage demo**.

> ⚠️ هیچ بۆتێک بێ هەڵە نییە. هەندێک مامەڵە بە زیان دادەخرێن. سەرەتا تەنها لە **DEMO** تاقی بکەرەوە.
> No bot is loss-free. v2.2 is **DEMO-ONLY by default**: on a real account it refuses to start (the reason is written to the log). Real money needs a deliberate code change (`InpDemoOnly=false` AND `InpRealConfirm="I_ACCEPT_REAL_RISK"`).

## چۆن بڕیار دەدات / Strategy (v2)
| بەش | ڕێسا |
|---|---|
| ئاراستە (M15) | EMA50 > EMA200 → تەنها BUY · پێچەوانەکەی → تەنها SELL |
| چوونەژوورەوە (M5) | گەڕانەوە (pullback) بۆ EMA20 + مۆمی ئاراستە + RSI (SELL 30–58, BUY 42–70) + ADX ≥ 18 |
| دژی ڕاوەدونان (anti-chase) | شوێنی بەتاڵ بۆ جووڵە (≥ 1 ATR تا نزمترین/بەرزترین نرخی 4 کاتژمێر)، نەکەوتبێتە زۆر دوور لە EMA20، ATR لە 1.8× ی تێکڕا زیاتر نەبێت |
| ستۆپ لۆس / تەیک پرۆفیت | SL لە پشت swing (0.8–1.3 ATR) · TP 1.4 ATR (کەمتر نا لە 1.3× ی SL) |
| پاراستن | Breakeven دوای 0.7 ATR، Trailing، وەستان دوای 2 زیانی لەسەریەک (45 خولەک)، زیانی ڕۆژانە 3٪ و 25 دۆلار، سپرێدی زۆر، داخستن پێش کۆتایی هەفتە |
| ژمارە | تەنها 1 پۆزیشن لە یەک کاتدا، Magic `20261201` |

## VPS — دامەزراندن (Ubuntu/Debian)
هەموو شتێک لە `/opt/XAUUSD`، بە یوزەری تایبەتی `xauusd`، سەرویسی تایبەتی `xauusd.service`.
دەست لە nginx، php، pm2، بۆتەکانی تر، فایەروۆڵ نادات و `apt upgrade` ناکات. سنووری RAM 1.8GB و CPU 70٪.

```bash
curl -fsSL https://raw.githubusercontent.com/AndamAziz/xauusd/main/vps/install.sh -o /root/xauusd-install.sh && bash /root/xauusd-install.sh
```
```bash
xauusd account
```
```bash
xauusd start
```

## فەرمانەکان / Commands
| فەرمان | کار |
|---|---|
| `xauusd account` | زانیاری ئەکاونتی Vantage demo |
| `xauusd start` / `stop` / `restart` | دەستپێکردن / وەستاندن |
| `xauusd status` | دۆخ + RAM/CPU |
| `xauusd logs` | لۆگی login و سیگناڵ و مامەڵەکان |
| `xauusd live` | لۆگی ڕاستەوخۆ |
| `xauusd update` | وەرگرتنی کۆدی نوێ لە GitHub + compile + restart |
| `xauusd vnc` | بینینی شاشەی MT5 بە SSH tunnel |
| `xauusd uninstall` | سڕینەوەی تەواو |

## Windows / PC
`mql5/XAUUSD_SmartBot.mq5` → MT5 → File → Open Data Folder → `MQL5/Experts` → MetaEditor → Compile → ڕایبکێشە سەر چارتی XAUUSD M15 → Algo Trading ON.

## v2.2 (risk hardening + diagnostics)
- Demo-only guard (OnInit + every trade attempt). REAL accounts are blocked and logged.
- Daily loss = closed profit+swap+commission+fee **plus open positions**. Soft limit (25) stops new trades, hard limit (35) closes only this bot's positions (magic 20261201).
- History is read from the broker on every check. If it cannot be read, new entries are blocked (fail-closed) and the reason/time is logged.
- Restart with an open position: the position is found again, logged, and managed (breakeven/trailing); no new trade.
- Diagnostics: one DIAG + RISK line per M5 bar, order/close details with reason, and CSV files in `MQL5/Files`: `XAUUSD_SmartBot_v22_bars.csv`, `XAUUSD_SmartBot_v22_trades.csv`.
- v2.2.2: SL changes check that the position still exists (no false error when TP/SL closes it at the same moment) and are at least 10 s apart per position (`InpMinModifySec`, kinder to a real broker).

## v3.0 (SCALP mode)
- Trades **both directions on every move**: besides the old pullback entry, a strong M5 candle in the M5 direction (EMA20/EMA50, +DI/-DI, ADX >= 20, body >= 0.25 ATR, strong close, not > 2.5 ATR from EMA20) is entered at once. No deep pullback and no "room" filter needed.
- Scalp exits: SL 0.7-1.1 ATR (swing based), TP 1.0 ATR, breakeven at 0.4 ATR, trailing 0.35 ATR, and a small profit is banked after 15 min.
- Skips when spread > 25% of the TP distance. Cooldown 1 bar, pause 15 min after 3 losses in a row, up to 40 trades/day.
- All v2.2 safety stays: demo-only guard, soft -25 / hard -35 daily loss (incl. open position), fail-closed history.
- Switch off with `InpScalpMode=false` (back to v2.2 behaviour, but the new limits stay).

## v3.1
- Scalp entries no longer miss the start/middle of strong runs: when ADX >= 35 the extension limit is 4.0 ATR (was 2.5), and at the start of a run (EMAs still late) a strong ADX with price beyond both EMAs is enough.
- `tools/replay.py`: replays the scalp rules on the bot's own bars CSV and simulates the trades (rough estimate): `python3 /opt/XAUUSD/repo/tools/replay.py "" 2026.12.03` (or give the CSV path).

## v3.2 (2026-12-03 evening)
Exit change for SCALP mode, based on 25 real bot trades of the day (16 wins, 9 losses, avg win +4.02, avg loss -8.15, net -9.05)
and the replay grid: scalp SL max 1.1 -> 0.8 ATR (smaller losses), scalp TP 1.0 -> 1.8 ATR (let winners run; BE 0.4 / trail 0.35 / bank still lock small profits).
Honest note: one day only, replay is a rough estimate and was too optimistic vs live. Judge after 30+ clean trades; revert by setting the two inputs back.

## v3.2 + watchdog (2026-12-04)
Incident: on 2026-12-04 at 12:46 UTC the MT5 terminal lost its broker connection ("scanning network for access points") and never reconnected.
The process stayed alive, systemd showed "active", but no ticks/bars arrived, so the EA was silent for ~90 minutes and missed a 60 USD spike.
Fix: `xauusd watchdog-install` (once) adds a systemd timer (every 2 min). If the EA log has no new write for 12 min during market hours
(Mon-Fri, not Fri after 20:45 UTC, not 20:45-22:30 UTC daily break), it restarts ONLY xauusd.service (max once per 20 min).
Actions are logged in /opt/XAUUSD/logs/watchdog.log (`xauusd watchdog-log`). Market holidays may cause harmless restarts every 20 min.
Watchdog update (2026-12-05): max 3 restarts per 2 hours, then it logs "GIVING UP" and waits for a human (avoids restart loops like 2026-12-04 14:19-16:39).
Re-enable after a manual stop: `systemctl start xauusd-watchdog.timer`.

## v3.4 (2026-12-05)
Owner decision: keep risk-based sizing on the demo and accept high risk. Risk per trade 0.5% -> 1.0% of equity.
The old fixed USD loss limits (25 / 35) do not fit risk sizing (one stop-out would trip them), so with InpUseRiskPercent=true the daily limits are now
percent of day-start balance: soft 5% (no new trades) and hard 8% (close this bot's positions). Fixed-lot mode keeps the USD limits.
Caution: lot size follows the whole account equity, so big manual trades on the same account change the bot's lot size.
