#!/usr/bin/env bash
# Started by systemd (user xauusd). Compiles the EA and runs MT5 headless.
set -euo pipefail
BASE="${BASE:-/opt/XAUUSD}"
XDISPLAY="${XDISPLAY:-:77}"
export WINEPREFIX="$BASE/wine" WINEARCH=win64 WINEDEBUG=-all DISPLAY="$XDISPLAY" HOME="$BASE/home"
MT5DIR="$WINEPREFIX/drive_c/Program Files/MetaTrader 5"
WIN_MT5='C:\Program Files\MetaTrader 5'
LOG="$BASE/logs/run.log"
log(){ echo "$(date '+%F %T') $*" | tee -a "$LOG"; }

ENVF="$BASE/config/account.env"
[ -f "$ENVF" ] || { log "No $ENVF - run: xauusd account"; exit 1; }
# shellcheck disable=SC1090
. "$ENVF"
: "${MT5_LOGIN:?MT5_LOGIN missing}" "${MT5_PASSWORD:?MT5_PASSWORD missing}" "${MT5_SERVER:?MT5_SERVER missing}"
MT5_SYMBOL="${MT5_SYMBOL:-XAUUSD}"
[ "$MT5_LOGIN" != "12345678" ] || { log "Edit account first: xauusd account"; exit 1; }

# private virtual screen
if ! pgrep -u "$(id -u)" -f "Xvfb $XDISPLAY" >/dev/null; then
  rm -f "/tmp/.X${XDISPLAY#:}-lock"
  Xvfb "$XDISPLAY" -screen 0 1280x800x24 -nolisten tcp >/dev/null 2>&1 &
  sleep 2
fi
wineserver -k 2>/dev/null || true   # only kills THIS bot's wine processes

# first run of a copied/fresh MT5: let the terminal unpack its standard MQL5 files
if [ ! -f "$MT5DIR/MQL5/Include/Trade/Trade.mqh" ]; then
  log "First start: unpacking MT5 standard files (about 2 min)..."
  ( cd "$MT5DIR" && timeout 150 wine terminal64.exe /portable ) || true
  wineserver -k 2>/dev/null || true
  [ -f "$MT5DIR/MQL5/Include/Trade/Trade.mqh" ] || log "WARNING: MQL5/Include still missing"
fi

# copy + compile EA
mkdir -p "$MT5DIR/MQL5/Experts/XAUUSD" "$MT5DIR/config"
cp "$BASE/repo/mql5/XAUUSD_SmartBot.mq5" "$MT5DIR/MQL5/Experts/XAUUSD/"
rm -f "$MT5DIR/MQL5/Experts/XAUUSD/XAUUSD_SmartBot.ex5" "$MT5DIR/MQL5/Experts/XAUUSD/compile.log"
log "Compiling EA..."
ME=$(cd "$MT5DIR" && ls | grep -i "^metaeditor64.exe$" | head -1)
( cd "$MT5DIR" && timeout 180 wine "${ME:-metaeditor64.exe}" /portable \
    /compile:"$WIN_MT5\\MQL5\\Experts\\XAUUSD\\XAUUSD_SmartBot.mq5" \
    /log:"$WIN_MT5\\MQL5\\Experts\\XAUUSD\\compile.log" ) || true
if [ -f "$MT5DIR/MQL5/Experts/XAUUSD/compile.log" ]; then
  iconv -f UTF-16LE -t UTF-8 "$MT5DIR/MQL5/Experts/XAUUSD/compile.log" 2>/dev/null | tr -d '\r' | tail -5 | tee -a "$LOG" || true
fi
[ -f "$MT5DIR/MQL5/Experts/XAUUSD/XAUUSD_SmartBot.ex5" ] || { log "COMPILE FAILED - see compile log above"; exit 1; }
log "Compile OK"

# startup config (login + attach EA to XAUUSD M15 + allow algo trading)
INI="$MT5DIR/config/xauusd-start.ini"
umask 077
printf '%s\r\n' \
 "[Common]" "Login=$MT5_LOGIN" "Password=$MT5_PASSWORD" "Server=$MT5_SERVER" \
 "KeepPrivate=1" "NewsEnable=0" "CertInstall=0" \
 "[Experts]" "AllowLiveTrading=1" "AllowDllImport=0" "Enabled=1" "Account=0" "Profile=0" \
 "[StartUp]" "Expert=XAUUSD\\XAUUSD_SmartBot" "Symbol=$MT5_SYMBOL" "Period=M15" > "$INI"

log "Starting MetaTrader 5 (account $MT5_LOGIN @ $MT5_SERVER, $MT5_SYMBOL)"
cd "$MT5DIR"
wine terminal64.exe /portable /config:"$WIN_MT5\\config\\xauusd-start.ini"
log "MetaTrader 5 exited"
