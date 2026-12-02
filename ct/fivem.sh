#!/usr/bin/env bash
_CS_DEFAULT_URL="${_CS_DEFAULT_URL:-https://raw.githubusercontent.com/ULilBagel/proxmox-scripts/main}"
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Author: ULilBagel
# License: MIT
# Source: https://fivem.net/ | Docs: https://docs.fivem.net/docs/server-manual/setting-up-a-server-vanilla/
#
# Private, friends-only FiveM sandbox: the server-side anticheat component
# (svadhesive) is removed and sv_lan is on, so Linux/Proton clients can join.
# Built on the community-scripts engine (https://github.com/community-scripts/core).

APP="FiveM"
var_tags="${var_tags:-gaming;gameserver}"
var_cpu="${var_cpu:-4}"
var_ram="${var_ram:-4096}"
var_disk="${var_disk:-20}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-no}"
var_unprivileged="${var_unprivileged:-1}"

# App settings. Set any of these before running to skip the matching prompt.
export var_fivem_channel="${var_fivem_channel:-}"         # recommended | latest
export var_fivem_hostname="${var_fivem_hostname:-}"       # name shown to players
export var_fivem_maxclients="${var_fivem_maxclients:-}"   # 1-48
export var_fivem_license_key="${var_fivem_license_key:-}" # free key from https://portal.cfx.re

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -x /opt/fivem/server/run.sh ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  local channel meta build url current tmp components
  channel="$(cat /opt/fivem/.channel 2>/dev/null || echo recommended)"
  current="$(cat ~/.fivem 2>/dev/null || true)"

  msg_info "Checking for a new FXServer build (${channel})"
  meta="$(curl -fsSL https://changelogs-live.fivem.net/api/changelog/versions/linux/server)"
  build="$(jq -er ".${channel}" <<<"$meta")"
  url="$(jq -er ".${channel}_download" <<<"$meta")"
  if [[ "$build" == "$current" ]]; then
    msg_ok "No update required. ${APP} is already on build ${build}"
    exit
  fi
  msg_ok "Build ${build} is available (installed: ${current:-unknown})"

  msg_info "Downloading FXServer build ${build}"
  tmp="$(mktemp -d)"
  curl -fsSL "$url" -o "${tmp}/fx.tar.xz"
  mkdir "${tmp}/server"
  tar -xJf "${tmp}/fx.tar.xz" -C "${tmp}/server"
  msg_ok "Downloaded FXServer build ${build}"

  msg_info "Removing anticheat component (svadhesive)"
  components="${tmp}/server/alpine/opt/cfx-server/components.json"
  jq 'map(select(. != "svadhesive"))' "$components" >"${components}.new"
  mv "${components}.new" "$components"
  if grep -q '"svadhesive"' "$components"; then
    msg_error "Could not remove svadhesive from components.json"
    rm -rf "$tmp"
    exit 1
  fi
  msg_ok "Removed anticheat component"

  msg_info "Stopping Service"
  systemctl stop fivem
  msg_ok "Stopped Service"

  msg_info "Updating ${APP} to build ${build}"
  rm -rf /opt/fivem/server.old
  mv /opt/fivem/server /opt/fivem/server.old
  mv "${tmp}/server" /opt/fivem/server
  chown -R fivem:fivem /opt/fivem/server
  echo "$build" >~/.fivem
  rm -rf "$tmp"
  msg_ok "Updated ${APP} to build ${build} (previous build kept in /opt/fivem/server.old)"

  msg_info "Starting Service"
  systemctl start fivem
  msg_ok "Started Service"
  msg_ok "Updated successfully!"
  exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Connect from the FiveM client console (F8):${CL}"
echo -e "${GATEWAY}${BGN}connect ${IP}:30120${CL}"
echo -e "${INFO}${YW}Friends outside your LAN need port 30120 TCP+UDP forwarded, or a shared VPN${CL}"
echo -e "${INFO}${YW}Config: /opt/fivem/server-data/server.cfg  |  Logs: journalctl -u fivem -f${CL}"
echo -e "${INFO}${YW}Private sandbox only: anticheat is removed and sv_lan is on. Do not list it publicly.${CL}"
