#!/usr/bin/env bash
# Installs MetaTrader 5 into the bot's own Wine prefix. Runs as user "xauusd".
# Plan A: official installer (+ WebView2).  Plan B: a copied MT5 folder in $BASE/upload.
BASE="${BASE:-/opt/XAUUSD}"
XDISPLAY="${XDISPLAY:-:77}"
export WINEPREFIX="$BASE/wine" WINEARCH=win64 WINEDEBUG=-all DISPLAY="$XDISPLAY" HOME="$BASE/home"
PF="$WINEPREFIX/drive_c/Program Files"
MT5DIR="$PF/MetaTrader 5"
LOG="$BASE/logs/mt5-install.log"
MT5_URL="https://download.mql5.com/cdn/web/metaquotes.software.corp/mt5/mt5setup.exe"
WV2_URL="https://go.microsoft.com/fwlink/p/?LinkId=2124703"
say(){ echo "[MT5] $*" | tee -a "$LOG"; }

mkdir -p "$BASE/logs" "$BASE/cache"
: > "$LOG"

if ! pgrep -u "$(id -u)" -f "Xvfb $XDISPLAY" >/dev/null; then
  rm -f "/tmp/.X${XDISPLAY#:}-lock"
  Xvfb "$XDISPLAY" -screen 0 1280x800x24 -nolisten tcp >/dev/null 2>&1 &
  sleep 2
fi

say "Preparing Wine prefix..."
wineboot --init >>"$LOG" 2>&1
wine reg add 'HKCU\Software\Wine' /v Version /t REG_SZ /d win10 /f >>"$LOG" 2>&1

find_terminal(){ find "$WINEPREFIX/drive_c" -iname terminal64.exe 2>/dev/null | head -1; }

# ---- Plan B: MT5 folder (or .zip of it) uploaded from a Windows PC ----
if [ ! -f "$MT5DIR/terminal64.exe" ]; then
  ZIP=$(ls -t "$BASE"/upload/*.zip 2>/dev/null | head -1)
  if [ -n "$ZIP" ]; then
    say "Unpacking $ZIP ..."
    rm -rf "$BASE/upload/unzipped"; mkdir -p "$BASE/upload/unzipped"
    unzip -q -o "$ZIP" -d "$BASE/upload/unzipped" >>"$LOG" 2>&1 || say "unzip reported a problem"
  fi
  SRC=$(find "$BASE/upload" -iname terminal64.exe 2>/dev/null | head -1)
  if [ -n "$SRC" ]; then
    say "Using uploaded MT5 folder: $(dirname "$SRC")"
    mkdir -p "$MT5DIR"
    cp -a "$(dirname "$SRC")"/. "$MT5DIR"/
  fi
fi

# ---- Plan A: official installer ----
if [ ! -f "$MT5DIR/terminal64.exe" ]; then
  say "Downloading WebView2 + MT5 installer..."
  wget -q -O "$BASE/cache/webview2.exe" "$WV2_URL" && \
    { say "Installing WebView2 (can take a few minutes)..."; timeout 600 wine "$BASE/cache/webview2.exe" /silent /install >>"$LOG" 2>&1 || say "WebView2 skipped"; }
  wget -q -O "$BASE/cache/mt5setup.exe" "$MT5_URL" || { say "Download of mt5setup.exe failed"; }
  ls -la "$BASE/cache" >>"$LOG"
  if [ -s "$BASE/cache/mt5setup.exe" ]; then
    say "Running MT5 installer (up to 15 min)..."
    wine "$BASE/cache/mt5setup.exe" /auto >>"$LOG" 2>&1 &
    for i in $(seq 1 180); do
      T=$(find_terminal); [ -n "$T" ] && break
      [ $((i % 12)) -eq 0 ] && say "  still installing... $((i*5/60)) min"
      sleep 5
    done
    sleep 30
  fi
fi

# installer used another folder name -> link it
if [ ! -f "$MT5DIR/terminal64.exe" ]; then
  T=$(find_terminal)
  if [ -n "$T" ]; then
    say "Found terminal at: $T"
    ln -sfn "$(dirname "$T")" "$MT5DIR"
  fi
fi

wineserver -k 2>/dev/null || true
pkill -u "$(id -u)" -f "Xvfb $XDISPLAY" 2>/dev/null || true

if [ -n "$(find -L "$MT5DIR" -maxdepth 1 -iname terminal64.exe)" ] && [ -n "$(find -L "$MT5DIR" -maxdepth 1 -iname metaeditor64.exe)" ]; then
  say "MT5 installed OK"
  exit 0
fi
say "MT5 install FAILED. Files in Program Files:"
ls -la "$PF" 2>&1 | tee -a "$LOG"
exit 1
