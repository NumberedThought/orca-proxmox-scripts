#!/usr/bin/env bash
_CS_DEFAULT_URL="${_CS_DEFAULT_URL:-https://raw.githubusercontent.com/NumberedThought/orca-proxmox-scripts/main}"
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
# shellcheck disable=SC1090
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")

# Copyright (c) 2021-2026 community-scripts ORG
# Author: NumberedThought
# License: MIT | https://github.com/community-scripts/DevScripts/raw/main/LICENSE
# Source: https://github.com/stablyai/orca

APP="Orca-Server"
var_tags="${var_tags:-development;remote}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
var_disk="${var_disk:-8}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"
var_nesting="${var_nesting:-1}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources
  if [[ ! -x /usr/local/sbin/orca-server-update ]]; then
    msg_error "No ${APP} installation found"
    exit 1
  fi
  /usr/local/sbin/orca-server-update
  exit $?
}

start
build_container
description

msg_ok "Completed Successfully!\n"
echo "Orca Server is listening on TCP port 6768 in the container."
echo "Pair from inside the container: runuser -u orca-server -- orca-ide pair --address ${IP}"
echo "Update Orca Server by running update as root inside the container."
