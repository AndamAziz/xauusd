# XAUUSD SmartBot (MetaTrader 5)

بۆتی ئۆتۆماتیکی BUY / SELL بۆ زێڕ (XAUUSD) لە MetaTrader 5، بە لۆتی **0.01**.
Automatic BUY/SELL Expert Advisor for gold on MT5, fixed lot 0.01. Tested target: **Vantage demo**.

> ⚠️ هیچ بۆتێک بێ هەڵە نییە. هەندێک مامەڵە بە زیان دادەخرێن. سەرەتا تەنها لە **DEMO** تاقی بکەرەوە.
> No bot is loss-free. Works on **demo and real** accounts. Test on demo first.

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
