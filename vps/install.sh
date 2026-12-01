#!/usr/bin/env bash
# =====================================================================
#  XAUUSD SmartBot - isolated installer for Ubuntu/Debian VPS
#  Everything lives in /opt/XAUUSD and runs as its own user "xauusd".
#  It does NOT touch nginx, php, pm2, other bots, the firewall or
#  existing packages (no apt upgrade). It only ADDS wine + xvfb.
# =====================================================================
set -euo pipefail

BASE="/opt/XAUUSD"
BOT_USER="xauusd"
REPO_URL="https://github.com/AndamAziz/xauusd.git"
XDISPLAY=":77"
MT5_URL="https://download.mql5.com/cdn/web/metaquotes.software.corp/mt5/mt5setup.exe"

g(){ echo -e "\e[32m[XAUUSD]\e[0m $*"; }
r(){ echo -e "\e[31m[XAUUSD ERROR]\e[0m $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || r "Run as root"
. /etc/os-release || r "Unknown OS"
case "$ID" in ubuntu|debian) ;; *) r "Only Ubuntu/Debian supported (found $ID)";; esac

# ---------- preflight ----------
MEM_MB=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
DISK_MB=$(df -Pm /opt | awk 'NR==2{print $4}')
g "Free RAM: ${MEM_MB} MB | Free disk: ${DISK_MB} MB"
[ "$DISK_MB" -ge 3000 ] || r "Need at least 3 GB free disk"
[ "$MEM_MB" -ge 700 ]  || r "Need at least 700 MB free RAM (MT5 + Wine)"
if [ -e "/tmp/.X${XDISPLAY#:}-lock" ] && ! pgrep -u "$BOT_USER" Xvfb >/dev/null 2>&1; then
  r "Display $XDISPLAY is used by something else - edit XDISPLAY in install.sh"
fi

# ---------- packages (add only, never upgrade) ----------
export DEBIAN_FRONTEND=noninteractive
g "Installing Wine + Xvfb (existing packages are not upgraded)..."
dpkg --add-architecture i386
# remove a half-added WineHQ repo from an earlier failed run
command -v wine >/dev/null 2>&1 || rm -f /etc/apt/sources.list.d/winehq-*.sources /etc/apt/keyrings/winehq-archive.key
apt-get update -y
apt-get install -y --no-upgrade wget git ca-certificates gnupg xvfb x11vnc cabextract psmisc

WINE_SRC="/etc/apt/sources.list.d/winehq-${VERSION_CODENAME}.sources"
WINE_KEY="/etc/apt/keyrings/winehq-archive.key"
drop_winehq(){ rm -f "$WINE_SRC" "$WINE_KEY"; apt-get update -y || true; }
distro_wine(){ apt-get install -y --no-upgrade wine wine64 \
                 || apt-get install -y --no-upgrade wine; apt-get install -y --no-upgrade wine32:i386 || true; }

if ! command -v wine >/dev/null 2>&1; then
  apt-get install -y --no-upgrade gpg
  mkdir -pm755 /etc/apt/keyrings
  # key must be de-armored (binary) or apt ignores it
  if wget -qO- https://dl.winehq.org/wine-builds/winehq.key | gpg --dearmor --yes -o "$WINE_KEY" \
     && wget -qO "$WINE_SRC" "https://dl.winehq.org/wine-builds/${ID}/dists/${VERSION_CODENAME}/winehq-${VERSION_CODENAME}.sources" \
     && apt-get update -y \
     && apt-get install -y --no-upgrade --install-recommends winehq-stable; then
    g "WineHQ stable installed"
  else
    g "WineHQ repo not usable here - using Ubuntu's own wine"
    drop_winehq
    distro_wine
  fi
fi
command -v wine >/dev/null || r "Wine install failed"
g "Wine: $(wine --version)"

# ---------- user + folders ----------
id "$BOT_USER" >/dev/null 2>&1 || useradd --system --create-home --home-dir "$BASE/home" --shell /usr/sbin/nologin "$BOT_USER"
mkdir -p "$BASE"/{config,logs,cache,home}
if [ -d "$BASE/repo/.git" ]; then
  git -C "$BASE/repo" pull --ff-only
else
  rm -rf "$BASE/repo"; git clone "$REPO_URL" "$BASE/repo"
fi
chmod +x "$BASE"/repo/vps/*.sh "$BASE/repo/vps/xauusdctl"
chown -R "$BOT_USER:$BOT_USER" "$BASE"
chmod 700 "$BASE/config"

# ---------- wine prefix + MT5 (as xauusd user, private display) ----------
cat > "$BASE/cache/setup-mt5.sh" <<EOF
#!/usr/bin/env bash
set -e
export WINEPREFIX="$BASE/wine" WINEARCH=win64 WINEDEBUG=-all DISPLAY="$XDISPLAY" HOME="$BASE/home"
Xvfb "$XDISPLAY" -screen 0 1280x800x24 -nolisten tcp >/dev/null 2>&1 &
XPID=\$!
sleep 2
wineboot --init
wine reg add "HKCU\\\\Software\\\\Wine" /v Version /t REG_SZ /d win10 /f >/dev/null
MT5="\$WINEPREFIX/drive_c/Program Files/MetaTrader 5/terminal64.exe"
if [ ! -f "\$MT5" ]; then
  wget -qO "$BASE/cache/mt5setup.exe" "$MT5_URL"
  wine "$BASE/cache/mt5setup.exe" /auto &
  for i in \$(seq 1 120); do [ -f "\$MT5" ] && break; sleep 5; done
  sleep 25
fi
wineserver -k || true
kill \$XPID 2>/dev/null || true
[ -f "\$MT5" ] || { echo "MT5 install failed"; exit 1; }
echo "MT5 installed OK"
EOF
chmod +x "$BASE/cache/setup-mt5.sh"
chown "$BOT_USER:$BOT_USER" "$BASE/cache/setup-mt5.sh"
g "Installing MetaTrader 5 inside Wine (takes 3-10 minutes)..."
runuser -u "$BOT_USER" -- "$BASE/cache/setup-mt5.sh" || r "MetaTrader 5 install failed"

# ---------- account file template ----------
if [ ! -f "$BASE/config/account.env" ]; then
  cp "$BASE/repo/vps/account.env.example" "$BASE/config/account.env"
  chown "$BOT_USER:$BOT_USER" "$BASE/config/account.env"
  chmod 600 "$BASE/config/account.env"
fi

# ---------- systemd service + command ----------
cat > /etc/systemd/system/xauusd.service <<EOF
[Unit]
Description=XAUUSD SmartBot (MetaTrader 5 under Wine) - isolated
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$BOT_USER
Group=$BOT_USER
Environment=BASE=$BASE
Environment=XDISPLAY=$XDISPLAY
ExecStart=$BASE/repo/vps/run.sh
Restart=always
RestartSec=30
KillMode=control-group
TimeoutStopSec=30
Nice=10
MemoryMax=1800M
CPUQuota=70%
NoNewPrivileges=true
ProtectSystem=full
ReadWritePaths=$BASE /tmp

[Install]
WantedBy=multi-user.target
EOF
ln -sf "$BASE/repo/vps/xauusdctl" /usr/local/bin/xauusd
systemctl daemon-reload
systemctl enable xauusd.service >/dev/null

g "======================================================"
g " Installed. Next step - add your Vantage DEMO account:"
g "     xauusd account"
g " Then start the bot:"
g "     xauusd start"
g "======================================================"
