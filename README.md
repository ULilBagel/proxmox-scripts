# proxmox-scripts

Helper scripts for Proxmox VE hosts.

## fivem-lxc.sh

Creates an unprivileged Debian LXC running a private, friends-only FiveM (FXServer) sandbox:
anticheat component (`svadhesive`) removed and `sv_lan 1` set, so Linux/Proton clients can join.
Not for public servers.

Run on the Proxmox host as root:

```bash
curl -fsSL https://raw.githubusercontent.com/ULilBagel/proxmox-scripts/main/fivem-lxc.sh -o fivem-lxc.sh
bash fivem-lxc.sh
```

Override defaults with environment variables (see the top of the script):

```bash
CTID=140 STORAGE=tank IP=192.168.1.50/24 GW=192.168.1.1 LICENSE_KEY=cfxk_xxx bash fivem-lxc.sh
```
