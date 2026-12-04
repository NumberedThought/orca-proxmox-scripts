# Orca Server for Proxmox

Install the headless Orca Server in an LXC using the community-scripts engine.
[Orca source and releases](https://github.com/stablyai/orca) · [Community-scripts core](https://github.com/community-scripts/core)

## Install

From the **Proxmox host shell**, run:

```bash
installer=$(curl -fsSL https://raw.githubusercontent.com/NumberedThought/orca-proxmox-scripts/main/ct/orca-server.sh) && bash -c "$installer"
```

For a local install or to test a branch before merge, check out that branch on
the Proxmox host and run `bash ct/orca-server.sh` from the repo root.

The helper creates an unprivileged Debian 13 LXC with 2 vCPU, 2 GB RAM, and 8 GB disk
by default. It installs Orca's Linux server-only release for amd64 or arm64. The
tarball includes the runtime and `orca-ide` CLI and needs glibc 2.28 or newer.
The helper also installs Git, curl, CA certificates, and jq. Install and authenticate
any agent CLIs you plan to use as the `orca-server` user inside the container.
[Orca server-only installation and requirements](https://github.com/stablyai/orca/blob/v1.4.290/docs/site/content/docs/remote-servers.mdx#install-only-the-server-on-linux)

## Pair

Keep TCP port 6768 on a trusted LAN or private network. From the **container shell**
as root, substitute an IP address or hostname your client can reach:

```bash
runuser -u orca-server -- orca-ide pair --address <container-ip-or-hostname>
```

Paste the access link into **Settings → Remote Orca Servers → Add server** in
Orca. Keep the link private. To change the bind address or port, edit
`/etc/default/orca-server` and run `systemctl restart orca-server`.
[Orca remote server documentation](https://orca.dev/docs/remote-servers)

## Update and check

Run `update` as root inside the container. It refreshes APT metadata from the
configured package sources and reports pending Debian upgrades using a simulation.
It leaves installed packages unchanged. Orca's update still runs if the Debian
check fails. The command returns Orca's failure status if Orca fails, or APT's
failure status if only the Debian check fails. Run `orca-server-update` to
update Orca alone.

The updater downloads the exact archive and SHA-256 manifest for the same stable
release before it stops the service.
If the new server fails its readiness check, the updater restores the previous
release. The restart may interrupt running terminals and agents. The service
account, its home and runtime state in `/var/lib/orca-server`, and service settings
stay in place. Back up that home directory and your service configuration with
the container.

```bash
systemctl is-active orca-server
runuser -u orca-server -- orca-ide status --environment local
journalctl -u orca-server -n 50 --no-pager
```

Check that the runtime reports ready and that your paired client reconnects.
