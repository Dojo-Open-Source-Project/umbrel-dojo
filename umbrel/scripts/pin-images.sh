#!/usr/bin/env bash
#
# Pin the five Dojo images of a release into one or more compose files.
#
#   ./umbrel/scripts/pin-images.sh v1.30.0-umbrel1 umbrel/dojo/docker-compose.yml
#   ./umbrel/scripts/pin-images.sh v1.30.0-umbrel1 ../umbrel-apps/dojo/docker-compose.yml
#
# Works on this repository's package and on the official copy in
# getumbrel/umbrel-apps alike. That copy is not a mirror of umbrel/dojo/:
# Umbrel reworked it during review (ports, hidden-service handling, hooks), so
# an update to it has to be an edit to their files, never a copy of ours.
#
# For each image this resolves the tag the Build images workflow pushed, checks
# that it is a multi-arch index listing both linux/amd64 and linux/arm64 (the
# two Umbrel requires), and rewrites the `image:` line to tag@index-digest. It
# also sets DOJO_VERSION_TAG, which the node and nginx services report as the
# Dojo version. It does not touch the manifest: bump `version:` and write
# `releaseNotes:` by hand.
#
# Needs docker with buildx. Resolving reads the registry anonymously, which is
# also what proves the packages are public.
set -euo pipefail

if [ "$#" -lt 2 ]; then
	echo "usage: $0 <release tag, e.g. v1.30.0-umbrel1> <docker-compose.yml>..." >&2
	exit 2
fi

release="$1"
shift
case "${release}" in
	v*-*) ;;
	*) echo "release tag must look like v1.30.0-umbrel1, got: ${release}" >&2; exit 2 ;;
esac
revision="${release#*-}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# The same versions the Build images workflow tags with.
set -a
# shellcheck disable=SC1091
. "${REPO_ROOT}/docker/my-dojo/.env"
set +a

registry="ghcr.io/dojo-open-source-project"
declare -A versions=(
	[dojo-nodejs]="${DOJO_NODEJS_VERSION_TAG}"
	[dojo-db]="${DOJO_DB_VERSION_TAG}"
	[dojo-soroban]="${DOJO_SOROBAN_VERSION_TAG}"
	[dojo-nginx]="${DOJO_VERSION_TAG}"
	[dojo-widget]="${DOJO_VERSION_TAG}"
)

declare -A pinned
for repository in dojo-nodejs dojo-db dojo-soroban dojo-nginx dojo-widget; do
	ref="${registry}/${repository}:${versions[${repository}]}-${revision}"
	manifest="$(docker buildx imagetools inspect "${ref}" --format '{{json .Manifest}}')" || {
		echo "cannot resolve ${ref} -- has the Build images run for ${release} finished, and is the package public?" >&2
		exit 1
	}
	digest="$(printf '%s' "${manifest}" | python3 -c '
import json, sys
m = json.load(sys.stdin)
kinds = ("application/vnd.oci.image.index.v1+json",
         "application/vnd.docker.distribution.manifest.list.v2+json")
if m.get("mediaType") not in kinds:
    sys.exit("not a multi-arch index: %s" % m.get("mediaType"))
found = {"%s/%s" % (e["platform"]["os"], e["platform"]["architecture"])
         for e in m.get("manifests", []) if "platform" in e}
missing = {"linux/amd64", "linux/arm64"} - found
if missing:
    sys.exit("missing platforms: %s" % ", ".join(sorted(missing)))
print(m["digest"])
')" || { echo "${ref} is not usable on Umbrel" >&2; exit 1; }
	pinned[${repository}]="${ref}@${digest}"
	echo "${pinned[${repository}]}"
done

for compose in "$@"; do
	for repository in "${!pinned[@]}"; do
		count="$(grep -cE "image: ${registry}/${repository}:" "${compose}" || true)"
		if [ "${count}" != "1" ]; then
			echo "${compose}: expected one ${repository} image line, found ${count}" >&2
			exit 1
		fi
		sed -i -E "s#(image: )${registry}/${repository}:[^[:space:]]+#\\1${pinned[${repository}]}#" "${compose}"
	done
	count="$(grep -cE '^ +DOJO_VERSION_TAG: ' "${compose}" || true)"
	if [ "${count}" = "0" ]; then
		echo "${compose}: no DOJO_VERSION_TAG to set" >&2
		exit 1
	fi
	sed -i -E "s#^( +DOJO_VERSION_TAG: ).*#\\1${DOJO_VERSION_TAG}#" "${compose}"
	echo "pinned: ${compose}"
done
