# XAUUSD SmartBot (MetaTrader 5)

بۆتی ئۆتۆماتیکی BUY / SELL بۆ زێڕ (XAUUSD) لە MetaTrader 5، بە لۆتی **0.01**.
Automatic BUY/SELL Expert Advisor for gold on MT5, fixed lot 0.01. Tested target: **Vantage demo**.

> ⚠️ هیچ بۆتێک بێ هەڵە نییە. هەندێک مامەڵە بە زیان دادەخرێن. سەرەتا تەنها لە **DEMO** تاقی بکەرەوە.
> No bot is loss-free. The `InpDemoOnly` switch is ON by default, so it refuses to trade on a real account.

## چۆن بڕیار دەدات / Strategy
| بەش | ڕێسا |
|---|---|
| ئاراستە (H1) | EMA50 > EMA200 و نرخ لەسەر EMA50 → تەنها BUY · پێچەوانەکەی → تەنها SELL |
| چوونەژوورەوە (M15) | گەڕانەوە بۆ EMA20، مۆمی کۆتایی بە ئاراستەی ترێند، RSI 50–70 (buy) / 30–50 (sell)، ADX ≥ 20 |
| ستۆپ لۆس / تەیک پرۆفیت | 1.5 × ATR / 2.5 × ATR |
| پاراستن | Breakeven دوای 1 ATR، Trailing stop، سپرێدی زۆر، دەرەوەی کاتی بازاڕ، زیانی ڕۆژانە 3٪، زۆرترین 4 مامەڵە لە ڕۆژێکدا، داخستن پێش کۆتایی هەفتە |
| ژمارە | تەنها 1 پۆزیشن لە یەک کاتدا، Magic `20261201` (دەست لە مامەڵەکانی تر نادات) |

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
