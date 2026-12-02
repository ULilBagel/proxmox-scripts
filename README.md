# proxmox-scripts

Helper scripts for Proxmox VE hosts, written in the
[community-scripts](https://github.com/community-scripts/ProxmoxVE) format and
running on its shared engine ([community-scripts/core](https://github.com/community-scripts/core)).

Layout follows the upstream convention:

```
ct/<app>.sh               runs on the Proxmox host: creates the LXC, and updates the app when run inside it
install/<app>-install.sh  runs inside the new container
```

## FiveM (private sandbox)

A friends-only FiveM (FXServer) server in an unprivileged Debian 13 LXC. The
server-side anticheat component (`svadhesive`) is removed and `sv_lan 1` is set,
so Linux/Proton clients can join. Not for public servers.

Run on the Proxmox host as root:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/ULilBagel/proxmox-scripts/main/ct/fivem.sh)"
```

You get the usual helper-script menu (default or advanced settings for CT ID,
storage, network, resources), then four app prompts. Defaults: 4 cores, 4 GB RAM,
20 GB disk.

To skip the app prompts, set them first:

```bash
export var_fivem_channel=recommended        # or latest
export var_fivem_hostname="Private GTA Sandbox"
export var_fivem_maxclients=8               # 1-48
export var_fivem_license_key=cfxk_xxx       # free key from https://portal.cfx.re, optional
```

The standard `var_cpu`, `var_ram`, `var_disk`, `var_ctid`, `var_storage` and
`var_bridge` overrides work as they do upstream.

After install:

| What | Where |
| ---- | ----- |
| Connect | F8 in the FiveM client, then `connect <container-ip>:30120` |
| Config | `/opt/fivem/server-data/server.cfg` |
| Resources | `/opt/fivem/server-data/resources` |
| Logs | `journalctl -u fivem -f` |
| Update | run `update` inside the container |

`update` pulls the newest build on the channel chosen at install, strips
`svadhesive` again, and keeps the previous build in `/opt/fivem/server.old`.

Friends outside your LAN need port 30120 TCP and UDP forwarded, or a shared VPN.

### Notes

- The engine is fetched from community-scripts/core at run time, so these scripts
  depend on that project staying compatible.
- The engine follows the host's existing community-scripts diagnostics setting.
  If that is enabled, the run is reported to their telemetry as an external script.

### Standalone fallback

`fivem-lxc.sh` is the earlier single-file version with no engine dependency:

```bash
curl -fsSL https://raw.githubusercontent.com/ULilBagel/proxmox-scripts/main/fivem-lxc.sh -o fivem-lxc.sh && bash fivem-lxc.sh
```
