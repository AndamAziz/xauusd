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

# copy + compile EA (skip if already compiled from the same source)
EXP="$MT5DIR/MQL5/Experts/XAUUSD"
SRC="$BASE/repo/mql5/XAUUSD_SmartBot.mq5"
mkdir -p "$EXP" "$MT5DIR/config"
if [ -f "$EXP/XAUUSD_SmartBot.ex5" ] && cmp -s "$SRC" "$EXP/XAUUSD_SmartBot.mq5"; then
  log "EA already compiled (source unchanged)"
else
  # keep the last working build, so a failed compile never stops the bot
  [ -f "$EXP/XAUUSD_SmartBot.ex5" ] && cp -f "$EXP/XAUUSD_SmartBot.ex5" "$BASE/XAUUSD_SmartBot.ex5.good"
  [ -f "$EXP/XAUUSD_SmartBot.mq5" ] && cp -f "$EXP/XAUUSD_SmartBot.mq5" "$BASE/XAUUSD_SmartBot.mq5.good"
  cp "$SRC" "$EXP/"
  rm -f "$EXP/XAUUSD_SmartBot.ex5" "$EXP"/*.log
  ME=$(cd "$MT5DIR" && ls | grep -i "^metaeditor64.exe$" | head -1); ME="${ME:-MetaEditor64.exe}"
  REL='MQL5\Experts\XAUUSD\XAUUSD_SmartBot.mq5'
  for MODE in "/portable" ""; do
    log "Compiling EA ($ME $MODE)..."
    # shellcheck disable=SC2086
    ( cd "$MT5DIR" && timeout 180 wine "$ME" $MODE "/compile:$REL" /log ) >>"$BASE/logs/compile-wine.log" 2>&1 || true
    sleep 2
    [ -f "$EXP/XAUUSD_SmartBot.ex5" ] && break
  done
  for f in "$EXP"/*.log "$MT5DIR"/*.log; do
    [ -f "$f" ] && iconv -f UTF-16LE -t UTF-8 "$f" 2>/dev/null | tr -d '\r' | grep -iE "error|warning|result|compil" | tail -8 | tee -a "$LOG"
  done
  if [ ! -f "$EXP/XAUUSD_SmartBot.ex5" ]; then
    log "COMPILE FAILED. wine output:"; tail -n 15 "$BASE/logs/compile-wine.log" | tee -a "$LOG"
    if [ -f "$BASE/XAUUSD_SmartBot.ex5.good" ]; then
      log "Using the PREVIOUS working version of the bot instead"
      cp -f "$BASE/XAUUSD_SmartBot.ex5.good" "$EXP/XAUUSD_SmartBot.ex5"
      [ -f "$BASE/XAUUSD_SmartBot.mq5.good" ] && cp -f "$BASE/XAUUSD_SmartBot.mq5.good" "$EXP/XAUUSD_SmartBot.mq5"
    else
      sleep 120; exit 1
    fi
  fi
fi
log "Compile OK"

# broker server list (copied from a Windows MT5: Data Folder/config/servers.dat)
if [ -f "$BASE/upload/servers.dat" ]; then
  for d in Config config; do mkdir -p "$MT5DIR/$d"; cp -f "$BASE/upload/servers.dat" "$MT5DIR/$d/servers.dat"; done
fi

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
wine terminal64.exe /portable '/config:config\xauusd-start.ini'
# MT5 can restart itself (LiveUpdate) - keep the service alive while any of its processes run
wineserver -w 2>/dev/null || true
log "MetaTrader 5 exited"
