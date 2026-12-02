#!/usr/bin/env bash
# fivem-lxc.sh — Proxmox VE helper: private FiveM (FXServer) sandbox in a Debian LXC
#
# Run on the Proxmox HOST as root:
#   bash fivem-lxc.sh
#
# Override any default with an env var, e.g.:
#   CTID=140 STORAGE=tank IP=192.168.1.50/24 GW=192.168.1.1 LICENSE_KEY=cfxk_xxx bash fivem-lxc.sh
#
# What you get:
#   - Unprivileged Debian LXC with FXServer in /opt/fivem
#   - Anticheat (svadhesive) removed from the server and sv_lan 1 set,
#     so Linux/Proton clients with adhesive disabled can join
#   - systemd service "fivem" (no txAdmin), running as user "fivem"
#   - "fivem-update" inside the container to pull a newer build
#
# This is a private, unlisted, friends-only server. Do not expose it as a
# public server: it has no anticheat and no Cfx.re authentication.

set -euo pipefail

# ---------- settings (env-overridable) ----------
CTID="${CTID:-}"                         # blank = next free ID
CT_HOSTNAME="${CT_HOSTNAME:-fivem}"
STORAGE="${STORAGE:-local-lvm}"          # rootfs storage
TEMPLATE_STORAGE="${TEMPLATE_STORAGE:-local}"
BRIDGE="${BRIDGE:-vmbr0}"
VLAN="${VLAN:-}"                         # optional VLAN tag
IP="${IP:-dhcp}"                         # "dhcp" or CIDR, e.g. 192.168.1.50/24
GW="${GW:-}"                             # required when IP is static
CORES="${CORES:-4}"
RAM_MB="${RAM_MB:-4096}"
SWAP_MB="${SWAP_MB:-512}"
DISK_GB="${DISK_GB:-20}"
CHANNEL="${CHANNEL:-recommended}"        # recommended | latest
SERVER_NAME="${SERVER_NAME:-Private GTA Sandbox}"
MAX_CLIENTS="${MAX_CLIENTS:-8}"
PORT="${PORT:-30120}"
LICENSE_KEY="${LICENSE_KEY:-}"           # free key from https://portal.cfx.re (see notes)
# ------------------------------------------------

msg()  { printf '\e[1;32m==>\e[0m %s\n' "$*"; }
warn() { printf '\e[1;33m!!\e[0m  %s\n' "$*" >&2; }
die()  { printf '\e[1;31mxx\e[0m  %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Run as root on the Proxmox host."
command -v pct >/dev/null || die "pct not found — this must run on a Proxmox VE host."
[[ "$CHANNEL" == "recommended" || "$CHANNEL" == "latest" ]] || die "CHANNEL must be recommended or latest."
[[ "$IP" == "dhcp" || -n "$GW" ]] || die "Static IP needs GW=<gateway>."
[[ "$SERVER_NAME" != *'"'* ]] || die "SERVER_NAME must not contain double quotes."

[[ -n "$CTID" ]] || CTID="$(pvesh get /cluster/nextid)"
pct status "$CTID" &>/dev/null && die "CT $CTID already exists."

# ---------- template ----------
msg "Finding a Debian template"
pveam update >/dev/null
TEMPLATE=""
for ver in 13 12; do
  TEMPLATE="$(pveam available --section system | awk -v p="debian-${ver}-standard" '$2 ~ p {print $2}' | sort -V | tail -n1)"
  [[ -n "$TEMPLATE" ]] && break
done
[[ -n "$TEMPLATE" ]] || die "No Debian 12/13 template available from pveam."
if ! pveam list "$TEMPLATE_STORAGE" | grep -q "$TEMPLATE"; then
  msg "Downloading $TEMPLATE"
  pveam download "$TEMPLATE_STORAGE" "$TEMPLATE"
fi

# ---------- container ----------
NET="name=eth0,bridge=${BRIDGE},ip=${IP}"
[[ "$IP" != "dhcp" ]] && NET+=",gw=${GW}"
[[ -n "$VLAN" ]] && NET+=",tag=${VLAN}"

msg "Creating CT $CTID ($CT_HOSTNAME)"
pct create "$CTID" "${TEMPLATE_STORAGE}:vztmpl/${TEMPLATE}" \
  --hostname "$CT_HOSTNAME" \
  --ostype debian \
  --unprivileged 1 \
  --features nesting=1 \
  --cores "$CORES" \
  --memory "$RAM_MB" \
  --swap "$SWAP_MB" \
  --rootfs "${STORAGE}:${DISK_GB}" \
  --net0 "$NET" \
  --onboot 1 \
  --tags "fivem;gameserver"

pct start "$CTID"

msg "Waiting for network"
for _ in $(seq 1 30); do
  pct exec "$CTID" -- getent hosts changelogs-live.fivem.net &>/dev/null && break
  sleep 2
done
pct exec "$CTID" -- getent hosts changelogs-live.fivem.net &>/dev/null \
  || die "Container has no working DNS/network. Fix it, then re-run the install by hand (pct enter $CTID)."

# ---------- in-container installer ----------
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# fivem-update: fetch an FXServer build and strip the anticheat component.
# Used for the first install and for later updates.
cat >"$TMP/fivem-update" <<'UPDATE'
#!/usr/bin/env bash
# Usage: fivem-update [recommended|latest]
set -euo pipefail
CHANNEL="${1:-$(cat /opt/fivem/.channel 2>/dev/null || echo recommended)}"
API="https://changelogs-live.fivem.net/api/changelog/versions/linux/server"
BASE=/opt/fivem

meta="$(curl -fsSL "$API")"
url="$(jq -er ".${CHANNEL}_download" <<<"$meta")"
build="$(jq -er ".${CHANNEL}" <<<"$meta")"

if [[ "$(cat "$BASE/.build" 2>/dev/null || true)" == "$build" ]]; then
  echo "Already on build $build ($CHANNEL)."; exit 0
fi

echo "Downloading FXServer build $build ($CHANNEL)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
curl -fSL --progress-bar "$url" -o "$tmp/fx.tar.xz"
mkdir "$tmp/server"
tar -xJf "$tmp/fx.tar.xz" -C "$tmp/server"

# Remove the server-side anticheat component so clients without adhesive can join.
comp="$tmp/server/alpine/opt/cfx-server/components.json"
[[ -f "$comp" ]] || { echo "components.json not found — artifact layout changed?" >&2; exit 1; }
jq 'map(select(. != "svadhesive"))' "$comp" >"$comp.new" && mv "$comp.new" "$comp"
if grep -q '"svadhesive"' "$comp"; then
  echo "Failed to strip svadhesive from components.json" >&2; exit 1
fi

was_active=0
systemctl is-active --quiet fivem 2>/dev/null && { was_active=1; systemctl stop fivem; }
rm -rf "$BASE/server.old"
[[ -d "$BASE/server" ]] && mv "$BASE/server" "$BASE/server.old"
mv "$tmp/server" "$BASE/server"
echo "$build"   >"$BASE/.build"
echo "$CHANNEL" >"$BASE/.channel"
chown -R fivem:fivem "$BASE/server" "$BASE/.build" "$BASE/.channel"
[[ $was_active -eq 1 ]] && systemctl start fivem
echo "Now on build $build. Previous build kept in $BASE/server.old"
UPDATE

cat >"$TMP/install.sh" <<'INSTALL'
#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
BASE=/opt/fivem

apt-get update -qq
apt-get install -y -qq curl ca-certificates xz-utils git jq >/dev/null

id fivem &>/dev/null || useradd --system --home-dir "$BASE" --shell /usr/sbin/nologin fivem
mkdir -p "$BASE"

install -m 0755 /root/fivem-update /usr/local/bin/fivem-update
fivem-update "$CHANNEL"

if [[ ! -d "$BASE/server-data/resources" ]]; then
  git clone --depth 1 https://github.com/citizenfx/cfx-server-data.git "$BASE/server-data"
fi

if [[ -n "$LICENSE_KEY" ]]; then
  KEY_LINE="sv_licenseKey ${LICENSE_KEY}"
else
  KEY_LINE="#sv_licenseKey changeme   # add a free key from https://portal.cfx.re if the server refuses to start"
fi

cat >"$BASE/server-data/server.cfg" <<CFG
# Private friends-only sandbox — generated by fivem-lxc.sh
endpoint_add_tcp "0.0.0.0:${PORT}"
endpoint_add_udp "0.0.0.0:${PORT}"

# LAN mode: no Cfx.re authentication, not shown in the server list.
# Needed (with svadhesive removed) for Linux/Proton clients.
sv_lan 1

sv_hostname "${SERVER_NAME}"
sets sv_projectName "${SERVER_NAME}"
sets sv_projectDesc "Private sandbox"
sets locale "en-US"
sv_maxclients ${MAX_CLIENTS}
set onesync on

# Allow client-side Script Hook mods (trainers etc.) — it's a sandbox.
sv_scriptHookAllowed 1

# Default resources
ensure mapmanager
ensure chat
ensure spawnmanager
ensure sessionmanager
ensure basic-gamemode
ensure hardcap

# Give everyone admin ACE (fine for trusted friends; remove otherwise)
add_ace builtin.everyone command allow

${KEY_LINE}
CFG

chown -R fivem:fivem "$BASE"

cat >/etc/systemd/system/fivem.service <<'UNIT'
[Unit]
Description=FiveM FXServer (private sandbox)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=fivem
Group=fivem
WorkingDirectory=/opt/fivem/server-data
ExecStart=/bin/bash /opt/fivem/server/run.sh +exec server.cfg
Restart=on-failure
RestartSec=10
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now fivem
INSTALL

msg "Installing FXServer inside CT $CTID"
pct push "$CTID" "$TMP/fivem-update" /root/fivem-update --perms 0755
pct push "$CTID" "$TMP/install.sh"   /root/install.sh   --perms 0755
pct exec "$CTID" -- env \
  CHANNEL="$CHANNEL" PORT="$PORT" SERVER_NAME="$SERVER_NAME" \
  MAX_CLIENTS="$MAX_CLIENTS" LICENSE_KEY="$LICENSE_KEY" \
  bash /root/install.sh
pct exec "$CTID" -- rm -f /root/install.sh /root/fivem-update

# ---------- verify ----------
msg "Checking the server answers"
ok=0
for _ in $(seq 1 20); do
  if pct exec "$CTID" -- curl -fs "http://127.0.0.1:${PORT}/info.json" >/dev/null 2>&1; then ok=1; break; fi
  sleep 3
done

CT_IP="$(pct exec "$CTID" -- hostname -I 2>/dev/null | awk '{print $1}')"

echo
if [[ $ok -eq 1 ]]; then
  msg "FXServer is up."
else
  warn "FXServer did not answer on port ${PORT} yet. Check the log:"
  warn "  pct exec $CTID -- journalctl -u fivem -n 50 --no-pager"
  [[ -z "$LICENSE_KEY" ]] && warn "If it complains about sv_licenseKey, add one to /opt/fivem/server-data/server.cfg and restart."
fi
cat <<EOF

  Container : $CTID ($CT_HOSTNAME)   IP: ${CT_IP:-unknown}
  Connect   : F8 in FiveM  ->  connect ${CT_IP:-<ip>}:${PORT}
  Config    : /opt/fivem/server-data/server.cfg
  Resources : /opt/fivem/server-data/resources
  Logs      : pct exec $CTID -- journalctl -u fivem -f
  Restart   : pct exec $CTID -- systemctl restart fivem
  Update    : pct exec $CTID -- fivem-update [recommended|latest]

  For friends outside your LAN: forward ${PORT} TCP+UDP to ${CT_IP:-the container},
  or put everyone on the same VPN/tailnet.
EOF
