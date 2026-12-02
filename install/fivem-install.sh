#!/usr/bin/env bash

# Author: ULilBagel
# License: MIT
# Source: https://fivem.net/ | Docs: https://docs.fivem.net/docs/server-manual/setting-up-a-server-vanilla/

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Installing Dependencies"
$STD apt install -y xz-utils git jq
msg_ok "Installed Dependencies"

if [[ -z "${var_fivem_channel:-}" ]]; then
  var_fivem_channel=$(prompt_input "FXServer build channel (recommended/latest):" "recommended" 60)
fi
if [[ "$var_fivem_channel" != "recommended" && "$var_fivem_channel" != "latest" ]]; then
  msg_warn "Unknown channel '${var_fivem_channel}' - using recommended"
  var_fivem_channel="recommended"
fi

if [[ -z "${var_fivem_hostname:-}" ]]; then
  var_fivem_hostname=$(prompt_input "Server name shown to players:" "Private GTA Sandbox" 60)
fi
if [[ -z "$var_fivem_hostname" || ${#var_fivem_hostname} -gt 64 || "$var_fivem_hostname" == *[\"\\\$\`]* ]]; then
  msg_warn "Server name must be 1-64 characters without quotes, backslashes, \$ or backticks - using the default"
  var_fivem_hostname="Private GTA Sandbox"
fi

if [[ -z "${var_fivem_maxclients:-}" ]]; then
  var_fivem_maxclients=$(prompt_input "Player slots (1-48):" "8" 60)
fi
if ! [[ "$var_fivem_maxclients" =~ ^[0-9]+$ ]] || ((var_fivem_maxclients < 1 || var_fivem_maxclients > 48)); then
  msg_warn "Player slots must be a number from 1 to 48 - using 8"
  var_fivem_maxclients="8"
fi

if [[ -z "${var_fivem_license_key:-}" ]]; then
  var_fivem_license_key=$(prompt_password "Cfx.re license key from portal.cfx.re (Enter to skip):" "" 120)
fi
if [[ -n "$var_fivem_license_key" && ! "$var_fivem_license_key" =~ ^[A-Za-z0-9_]+$ ]]; then
  msg_warn "License key has unexpected characters - skipping it, add it to server.cfg later"
  var_fivem_license_key=""
fi

msg_info "Fetching FXServer build info (${var_fivem_channel})"
META="$(curl -fsSL https://changelogs-live.fivem.net/api/changelog/versions/linux/server)"
BUILD="$(jq -er ".${var_fivem_channel}" <<<"$META")"
URL="$(jq -er ".${var_fivem_channel}_download" <<<"$META")"
msg_ok "Selected FXServer build ${BUILD}"

msg_info "Installing FXServer build ${BUILD}"
mkdir -p /opt/fivem/server
curl -fsSL "$URL" -o /tmp/fx.tar.xz
tar -xJf /tmp/fx.tar.xz -C /opt/fivem/server
rm -f /tmp/fx.tar.xz
echo "$BUILD" >~/.fivem
echo "$var_fivem_channel" >/opt/fivem/.channel
msg_ok "Installed FXServer build ${BUILD}"

msg_info "Removing anticheat component (svadhesive)"
COMPONENTS=/opt/fivem/server/alpine/opt/cfx-server/components.json
jq 'map(select(. != "svadhesive"))' "$COMPONENTS" >"${COMPONENTS}.new"
mv "${COMPONENTS}.new" "$COMPONENTS"
if grep -q '"svadhesive"' "$COMPONENTS"; then
  msg_error "Could not remove svadhesive from components.json"
  exit 1
fi
msg_ok "Removed anticheat component"

msg_info "Setting up server data"
$STD git clone --depth 1 https://github.com/citizenfx/cfx-server-data.git /opt/fivem/server-data
if [[ -n "$var_fivem_license_key" ]]; then
  KEY_LINE="sv_licenseKey ${var_fivem_license_key}"
else
  KEY_LINE="#sv_licenseKey changeme   # free key from https://portal.cfx.re - add it if the server refuses to start"
fi
cat <<EOF >/opt/fivem/server-data/server.cfg
# Private friends-only sandbox
endpoint_add_tcp "0.0.0.0:30120"
endpoint_add_udp "0.0.0.0:30120"

# LAN mode: no Cfx.re authentication, not shown in the server list.
# Together with the removed svadhesive component this lets Linux/Proton clients join.
sv_lan 1

sv_hostname "${var_fivem_hostname}"
sets sv_projectName "${var_fivem_hostname}"
sets sv_projectDesc "Private sandbox"
sets locale "en-US"
sv_maxclients ${var_fivem_maxclients}
set onesync on

# Allow client-side Script Hook mods (trainers etc.)
sv_scriptHookAllowed 1

ensure mapmanager
ensure chat
ensure spawnmanager
ensure sessionmanager
ensure basic-gamemode
ensure hardcap

# Everyone gets admin commands. Fine for trusted friends; remove otherwise.
add_ace builtin.everyone command allow

${KEY_LINE}
EOF
msg_ok "Set up server data"

msg_info "Creating Service"
useradd --system --home-dir /opt/fivem --shell /usr/sbin/nologin fivem
chown -R fivem:fivem /opt/fivem
chmod 640 /opt/fivem/server-data/server.cfg
cat <<EOF >/etc/systemd/system/fivem.service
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
EOF
systemctl enable -q --now fivem
msg_ok "Created Service"

motd_ssh
customize
cleanup_lxc
