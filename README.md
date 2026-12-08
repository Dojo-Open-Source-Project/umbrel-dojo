# umbrel-dojo

Umbrel App Store packaging for [Samourai Dojo](https://github.com/Dojo-Open-Source-Project/samourai-dojo),
the private backing server maintained by the Dojo Open Source Project.

This repository holds two things:

1. **Upstream Dojo, vendored at a pinned tag** (currently `v1.30.0`), so the container images can be
   built from a tree anyone can diff against upstream. See [UMBREL.md](./UMBREL.md) for every delta
   and how to bump to a new upstream version.
2. **The Umbrel app package** in [`umbrel/dojo/`](./umbrel/dojo), ready to drop into
   [getumbrel/umbrel-apps](https://github.com/getumbrel/umbrel-apps) as `dojo/`.

Dojo upstream publishes no container images — its own `docker-compose.yaml` uses `pull_policy: never`
and builds everything locally through `dojo.sh`. Umbrel needs prebuilt, publicly pullable, multi-arch
images, so this repository builds and publishes them.

## Images

All five are published to GHCR as multi-arch manifest lists (`linux/amd64` + `linux/arm64`):

| Image | Built from | Version source |
|---|---|---|
| `ghcr.io/dojo-open-source-project/dojo-nodejs` | `docker/my-dojo/node/Dockerfile` (upstream) | `DOJO_NODEJS_VERSION_TAG` |
| `ghcr.io/dojo-open-source-project/dojo-db` | `docker/my-dojo/mysql/Dockerfile` (upstream, one permission delta) | `DOJO_DB_VERSION_TAG` |
| `ghcr.io/dojo-open-source-project/dojo-soroban` | `docker/my-dojo/soroban/Dockerfile` (upstream) | `DOJO_SOROBAN_VERSION_TAG` |
| `ghcr.io/dojo-open-source-project/dojo-nginx` | [`umbrel/images/nginx/`](./umbrel/images/nginx) (ours) | `DOJO_VERSION_TAG` |
| `ghcr.io/dojo-open-source-project/dojo-widget` | [`umbrel/images/widget/`](./umbrel/images/widget) (ours) | `DOJO_VERSION_TAG` |

Versions come from the vendored `docker/my-dojo/.env`, so they cannot drift from the source being built.

The nginx image is ours because the app needs two things upstream's does not provide: the Connect page
that Umbrel opens, and a config that survives app updates. Umbrel only copies `docker-compose.yml`,
top-level `*.template` files, `exports.sh`, `torrc` and `hooks/` into an installed app on update, so
anything bind-mounted out of the package directory stays frozen at whatever the user first installed.
Putting it in a pinned image means a digest bump delivers it like any other code change.

## Cutting a release

Release tags are `v<dojo version>-umbrel<n>` — the upstream Dojo version, then the packaging revision.
Bump `n` for a packaging-only change; the Dojo version follows upstream.

```sh
git tag v1.30.0-umbrel1
git push origin v1.30.0-umbrel1
```

The **Build images** workflow then builds each architecture on a native runner, pushes by digest, and
stitches the digests into one manifest list per image. Each image's full pinned reference and its
platforms are printed to the run summary:

```
ghcr.io/dojo-open-source-project/dojo-db:1.7.0-umbrel1@sha256:...
```

Then, in order:

1. **Pin all five** references in `umbrel/dojo/docker-compose.yml`:

   ```sh
   ./umbrel/scripts/pin-images.sh v1.30.0-umbrel1 umbrel/dojo/docker-compose.yml
   ```

   It resolves each tag from the registry anonymously and pins the index (manifest-list) digest,
   never a per-architecture one, because Umbrel's linter rejects those. It also refuses an image
   that does not list both `linux/amd64` and `linux/arm64`. If it cannot resolve a tag, check that
   the package is public in the repository's package settings, because Umbrel pulls without
   credentials.
2. **Bump `version:` in `umbrel/dojo/umbrel-app.yml`** (`1.30.0` for a new Dojo version, then
   `1.30.0-patch.N` for packaging-only releases) and write `releaseNotes:`.
   umbrelOS decides whether an update exists by comparing the version string alone. A new image digest
   without a new version never reaches an installed app. The linter refuses a version bump with blank
   notes.
3. **Lint with `--check-images`** (below), which pulls every digest anonymously.
4. **Update the official app** (next section).
5. **Regenerate the community store** with `umbrel/scripts/make-community-store.py <your store clone>`,
   check that `git diff --stat` lists the compose file and the manifest, and push it. See
   [`umbrel/store/README.md`](./umbrel/store/README.md).

## Updating the official app

The app in the Umbrel App Store is the `dojo/` folder of
[getumbrel/umbrel-apps](https://github.com/getumbrel/umbrel-apps). umbrelOS devices sync that
repository and offer an update whenever `version:` there differs from what is installed. Every
release reaches users the same way the first one did: as a pull request to that repository, which
Umbrel reviews and merges.

**Their `dojo/` is not a copy of `umbrel/dojo/`.** Umbrel reworked the package while reviewing the
submission (PR 6177). It uses a different app port, API port and nginx IP, gets the hidden-service
hostname through `hooks/pre-start` copying it into `data/tor`, adds a `storage:` block, has its own
description and migration notes, and drops the chain-parking hook. Never copy this repository's
package over theirs. Make the same release edits to their files:

```sh
git clone https://github.com/<you>/umbrel-apps && cd umbrel-apps
git checkout -b dojo-1.30.0
../umbrel-dojo/umbrel/scripts/pin-images.sh v1.30.0-umbrel1 dojo/docker-compose.yml
# then by hand: version and releaseNotes in dojo/umbrel-app.yml, and any
# environment change the release brings (compare with umbrel/dojo/docker-compose.yml)
npm install && npm run lint:apps -- dojo --check-images
```

Open the pull request against `getumbrel/umbrel-apps`. Keep it to `dojo/`, and title it after the
version (for example "Dojo v1.30.0"). Users see the release notes in the update prompt.

Before an update, test their package rather than ours with locally built images, as described in
[`umbrel/testing/README.md`](./umbrel/testing/README.md) (`PACKAGE_DIR=../umbrel-apps/dojo`).
`smoke-test.sh` does not run `hooks/pre-start`, which is the part of their package that differs
most from ours, so check that by reading it.

> Native `ubuntu-24.04-arm` runners are free for public repositories. On a private repository the arm64
> matrix leg will not schedule; fall back to `docker/setup-qemu-action` and a single `platforms:
> linux/amd64,linux/arm64` build, and expect the Soroban build to take a long time.

## Working on the package

```sh
# Lint exactly as the App Store does
git clone --depth 1 https://github.com/getumbrel/umbrel-apps /tmp/umbrel-apps
cp -r umbrel/dojo /tmp/umbrel-apps/dojo
cd /tmp/umbrel-apps && npm install && npm run lint:apps -- dojo --check-images
```

The **Validate** workflow runs that on every push, and also re-fetches the upstream tag `UMBREL.md`
declares and reports any file in the vendored tree that differs from it.

The community store's screenshots come from `umbrel/scripts/render-gallery.mjs`. It renders the real
page against fixtures, never a device, because a real pairing QR encodes a live API key. Re-run it
after any visible change to the page; its header lists the prerequisites.

To build an image locally, first generate the files upstream's installer would have written:

```sh
./umbrel/scripts/prepare-build.sh
docker build -f docker/my-dojo/mysql/Dockerfile -t dojo-db:local .
```

## What the app runs

| Service | Purpose |
|---|---|
| `node` | Dojo itself: accounts API, PushTx, tracker, fee estimator |
| `db` | MariaDB, holding the address and transaction index |
| `nginx` | The Dojo API on 8080 (Tor + LAN) and the app's page on 8081 (behind Umbrel's app proxy) |
| `soroban` | Soroban P2P node, so PandoTx can relay outgoing transactions through someone else's node |
| `widget` | Serves the home-screen fee widget, reshaping Dojo's own next-block estimates for umbrelOS |
| `tor` | Hidden service for the Dojo API |

Bitcoin Core, the Electrum server and the block explorer are **not** bundled. The app depends on
Umbrel's Bitcoin Node, Electrs and Mempool apps. Fulcrum can stand in for Electrs, since it declares
`implements: electrs`. Mempool is the explorer that paired wallets are pointed at.

Whirlpool is not included. Its coordinator was shut down in 2024.

## Upstream

Dojo is developed at
[Dojo-Open-Source-Project/samourai-dojo](https://github.com/Dojo-Open-Source-Project/samourai-dojo)
and licensed AGPL-3.0-only. Bugs in Dojo itself belong upstream; this tracker is for packaging.
