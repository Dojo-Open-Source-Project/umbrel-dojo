#!/usr/bin/env bash
#
# Generate the files that upstream's dojo.sh install/upgrade scripts normally
# create on the host before `docker compose build` runs.
#
# Upstream keeps these paths in .gitignore because they are per-install choices
# (docker/my-dojo/install/install-scripts.sh). We build images instead of
# running dojo.sh, so we make the same choices here, once, for both CI and
# local builds.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MY_DOJO="${REPO_ROOT}/docker/my-dojo"

# MariaDB config. Umbrel runs on Raspberry Pi 4/5 and similar 4-8 GB devices,
# so we always take upstream's low-memory profile rather than the default one.
cp "${MY_DOJO}/mysql/mysql-low_mem.cnf" "${MY_DOJO}/mysql/mysql-dojo.cnf"
echo "prepared: docker/my-dojo/mysql/mysql-dojo.cnf (from mysql-low_mem.cnf)"

# The Dojo Maintenance Tool used to load a per-network config from
# /admin/conf/index.js. Since 1.30 the network is a build arg of the node image
# instead (COMMON_BTC_NETWORK, compiled into the React app); we build for
# mainnet and route /v2 on testnet too (umbrel/images/nginx/conf.d/
# dojo-testnet.conf), so there is nothing to generate here.
