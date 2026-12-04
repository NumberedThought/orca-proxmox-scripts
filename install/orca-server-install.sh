#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: NumberedThought
# License: MIT | https://github.com/community-scripts/DevScripts/raw/main/LICENSE
# Source: https://github.com/stablyai/orca

# shellcheck disable=SC1091
source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Installing Orca Server dependencies"
$STD apt-get install -y --no-install-recommends ca-certificates curl git jq
msg_ok "Installed Orca Server dependencies"

msg_info "Configuring Orca Server"
if ! id orca-server >/dev/null 2>&1; then
  useradd --system --user-group --home-dir /var/lib/orca-server --shell /bin/bash orca-server
fi
install -d -m 0700 -o orca-server -g orca-server /var/lib/orca-server
install -d -m 0755 /opt/orca-server/releases /usr/local/sbin
ln -sfn /opt/orca-server/current/bin/orca-ide /usr/local/bin/orca-ide

if [[ ! -e /etc/default/orca-server ]]; then
  cat <<'EOF' >/etc/default/orca-server
ORCA_BIND=0.0.0.0
ORCA_PORT=6768
EOF
fi

if [[ ! -e /etc/systemd/system/orca-server.service ]]; then
  cat <<'EOF' >/etc/systemd/system/orca-server.service
[Unit]
Description=Orca headless server
Wants=network-online.target
After=network-online.target

[Service]
Type=exec
User=orca-server
WorkingDirectory=/var/lib/orca-server
Environment=PATH=/var/lib/orca-server/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
EnvironmentFile=/etc/default/orca-server
ExecStart=/usr/local/bin/orca-ide serve --supervise --no-pairing --refuse-public --bind ${ORCA_BIND} --port ${ORCA_PORT}
Restart=on-failure
RestartSec=10
TimeoutStopSec=90
KillMode=mixed

[Install]
WantedBy=multi-user.target
EOF
fi

# The engine passes this installer to bash -c, so write the updater into the
# container here. The local update command can then run without the scripts repo.
cat <<'UPDATER' >/usr/local/sbin/orca-server-update
#!/usr/bin/env bash
set -euo pipefail

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

wait_for_orca() {
  local version="${1#v}" attempt
  for ((attempt = 0; attempt < 30; attempt++)); do
    if systemctl is-active --quiet orca-server.service &&
      timeout 3s /usr/sbin/runuser -u orca-server -- env -u ORCA_USER_DATA_PATH -u XDG_CONFIG_HOME \
        /usr/local/bin/orca-ide status --environment local --json 2>/dev/null |
      jq -e --arg version "$version" \
        '.result.runtime | .state == "ready" and .reachable == true and .appVersion == $version' >/dev/null; then
      return 0
    fi
    sleep 1
  done
  return 1
}

activate() {
  ln -sfn -- "$1" "$stage/current" &&
    mv -Tf -- "$stage/current" "$root/current"
}

# Invoked by the EXIT trap.
# shellcheck disable=SC2317
clean_up() {
  if [[ -n "$pending_release" ]]; then
    if ! systemctl stop orca-server.service; then
      printf '%s\n' "Could not stop the candidate release. Check journalctl -u orca-server." >&2
    elif [[ -z "$previous" ]]; then
      rm -f -- "$root/current"
      rm -rf -- "${root:?}/${pending_release:?}"
    elif activate "$previous"; then
      rm -rf -- "${root:?}/${pending_release:?}"
      systemctl reset-failed orca-server.service || true
      if systemctl start orca-server.service && wait_for_orca "$installed"; then
        printf '%s\n' "Orca Server $installed is running again." >&2
      else
        printf '%s\n' "Restored $installed, but the service is unavailable. Check journalctl -u orca-server." >&2
      fi
    else
      printf '%s\n' "Could not restore $installed. Inspect $root/current." >&2
    fi
  fi
  rm -rf -- "$stage"
}

((EUID == 0)) || die "Run update as root."
[[ $# == 0 || ($# == 1 && ($1 == --install || $1 == --check-os)) ]] || die "Usage: update"

case "$(dpkg --print-architecture)" in
  amd64) arch=x64 ;;
  arm64) arch=arm64 ;;
  *) die "Orca Server requires Debian amd64 or arm64." ;;
esac

root=/opt/orca-server
exec 9>/run/lock/orca-server-update.lock
flock -n 9 || die "Another Orca Server update is running."
previous=$(readlink "$root/current" || true)
if [[ -n "$previous" ]]; then
  [[ "$previous" =~ ^releases/v[0-9]+\.[0-9]+\.[0-9]+\.[a-zA-Z0-9]+$ && -x "$root/current/bin/orca-ide" ]] ||
    die "The current Orca release is invalid. Inspect $root/current."
elif [[ ${1:-} != --install ]]; then
  die "No Orca Server release is installed."
fi

apt_status=0
if [[ ${1:-} == --check-os ]]; then
  printf '%s\n' "Refreshing APT metadata and checking for Debian package upgrades."
  { apt-get -o APT::Update::Error-Mode=any update && apt-get -s upgrade; } || apt_status=$?
  if ((apt_status != 0)); then
    printf 'Debian package update check failed (APT exit %s). Continuing with the Orca Server update.\n' "$apt_status" >&2
  fi
fi

stage=$(mktemp -d "$root/.update.XXXXXXXX")
pending_release=
trap 'clean_up' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

asset="orca-server-linux-$arch.tar.gz"
sums=orca-server-sha256sums.txt
repo=stablyai/orca
curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 --connect-timeout 15 --max-time 300 \
  "https://api.github.com/repos/$repo/releases/latest" -o "$stage/release.json"
tag=$(jq -er '.tag_name | select(type == "string" and test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))' "$stage/release.json") ||
  die "No stable Orca release tag found."

if [[ -n "$previous" ]]; then
  installed=${previous#releases/}
  installed=${installed%.*}
  if dpkg --compare-versions "${tag#v}" le "${installed#v}"; then
    wait_for_orca "$installed" || die "Orca Server $installed is installed but unavailable. Check journalctl -u orca-server."
    printf 'Orca Server %s is ready. No newer release is available.\n' "$installed"
    exit "$apt_status"
  fi
fi

# Resolve both exact assets from the same tag. A partial or unrelated release
# must leave the running installation alone.
base="https://github.com/$repo/releases/download/$tag"
for file in "$sums" "$asset"; do
  jq -e --arg name "$file" --arg url "$base/$file" \
    '[.assets[] | select(.name == $name and .state == "uploaded" and .browser_download_url == $url)] | length == 1' \
    "$stage/release.json" >/dev/null || die "Orca release $tag is missing the expected asset $file."
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 --connect-timeout 15 --max-time 300 \
    "$base/$file" -o "$stage/$file"
done
checksum=$(awk -v asset="$asset" '$2 == asset { print $1 }' "$stage/$sums")
[[ "$checksum" =~ ^[[:xdigit:]]{64}$ ]] || die "Expected one checksum for $asset."
(cd "$stage" && printf '%s  %s\n' "$checksum" "$asset" | sha256sum --check --strict) ||
  die "Checksum verification failed for $asset."

mkdir "$stage/release"
tar -xzf "$stage/$asset" -C "$stage/release" --strip-components=1 --no-same-owner --no-same-permissions
if [[ ! -x "$stage/release/bin/orca-ide" ]] ||
  ! grep -qxF "orca ${tag#v}" "$stage/release/VERSION" ||
  ! grep -qxF "target linux-$arch-glibc" "$stage/release/VERSION"; then
  die "Unexpected archive layout, version or architecture for $asset."
fi
# mktemp creates a private staging directory. Allow the service account to
# traverse it to run the CLI preflight on the staged release.
chmod 0711 "$stage"
timeout 10s /usr/sbin/runuser -u orca-server -- "$stage/release/bin/orca-ide" --version

release="releases/$tag.${stage##*.}"
mv -- "$stage/release" "$root/$release"
pending_release=$release
if [[ -n "$previous" ]] && ! systemctl stop orca-server.service; then
  pending_release=
  rm -rf -- "${root:?}/${release:?}"
  die "Could not stop Orca Server. The release was not switched."
fi
if activate "$release" && systemctl start orca-server.service && wait_for_orca "$tag"; then
  pending_release=
  if [[ -n "$previous" ]]; then
    rm -rf -- "${root:?}/${previous:?}"
  fi
  printf 'Orca Server %s is ready.\n' "$tag"
  exit "$apt_status"
fi

die "Orca Server $tag did not become ready. Check journalctl -u orca-server."
UPDATER
chmod 0755 /usr/local/sbin/orca-server-update
systemctl daemon-reload
/usr/local/sbin/orca-server-update --install
systemctl enable -q orca-server.service
msg_ok "Installed Orca Server"

motd_ssh
customize

# customize writes the engine's /usr/bin/update bootstrap. Install a local
# entry point for both root's standard PATH and shells that only use /usr/bin.
cat <<'EOF' >/usr/local/bin/update
#!/bin/sh
if [ "$#" -eq 0 ]; then
  set -- --check-os
fi
exec /usr/local/sbin/orca-server-update "$@"
EOF
chmod 0755 /usr/local/bin/update
install -m 0755 /usr/local/bin/update /usr/bin/update

cleanup_lxc
