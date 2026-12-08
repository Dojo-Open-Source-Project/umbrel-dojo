# Umbrel deltas

This repository vendors [Samourai Dojo](https://github.com/Dojo-Open-Source-Project/samourai-dojo)
so that Umbrel-ready container images can be built from a pinned, reviewable tree.

**Vendored upstream version:** `v1.30.0` — tag `984ae50413efd9d0d0f30e2c0713b4419b9459a9`,
commit `b63beba7c855112cd9be54eb0f8207dcee4f0721` (2026-12-07).

Everything outside the list below is byte-identical to that tag. Verify at any time with:

```sh
git fetch --no-tags https://github.com/Dojo-Open-Source-Project/samourai-dojo refs/tags/v1.30.0:refs/tags/v1.30.0
git diff v1.30.0 -- . ':!umbrel' ':!.github' ':!UMBREL.md' ':!README.md'
```

## Deltas against upstream

### 1. `docker/my-dojo/mysql/Dockerfile` — file modes `0440`/`0550` → `0444`/`0555`

Upstream tightened these modes in v1.29.3 ("Fixed permissions on mysql docker image files").
They assume the container runs as root or as a member of the `mysql` group.

Umbrel runs app containers as `user: "1000:1000"` (the UID that owns `${APP_DATA_DIR}`), which
is neither. With upstream's modes the entrypoint fails on first boot:

```
/usr/local/bin/docker-entrypoint.sh: line 88: /docker-entrypoint-initdb.d/1_db.sql: Permission denied
```

and the container exits 1 before the schema is created. Making the config, the init SQL and
`update-db.sh` world-readable/-executable fixes it. These files contain no secrets — they are the
public Dojo schema and a copy of a config file that is also in this repo.

Worth upstreaming.

### 2. `lib/auth/auth-rest-api.ts` — guard `verifierSoroban` on the hostname

Upstream builds two auth47 verifiers. `verifier` is guarded on
`keys.auth.strategies?.auth47?.hostname`; `verifierSoroban`, three lines below,
is not. When Dojo has no onion address that second one evaluates
`new URL("/v2/auth/auth47/authenticate/soroban")` with no base, which throws:

```
TypeError: Invalid URL ... at new Auth47Verifier ... at lib/auth/auth-rest-api.js:45
```

It throws at module load, so the **Accounts process dies before it can listen**
on 8080. Nothing else in the app comes up behind it.

`keys/index.js` reads that onion from `/var/lib/tor/hsv3dojo/hostname`. In
MyDojo `/var/lib/tor` is a volume shared with Dojo's own Tor container, so the
file is always there and upstream never hits this. Under Umbrel the hidden
service lives in Umbrel's Tor data directory instead, so without the bind mount
the package now adds, the file is absent and Dojo will not start at all.

The guard restores what the code already expects: the request handler at line
287 checks `if (!verifierSoroban)` and answers "Auth47 not enabled", so a null
verifier is the anticipated state, not an error.

Definitely worth upstreaming.

### 3. `admin-app/src/ui.tsx` — transaction links for Mempool

`explorerUrl()` picks the transaction path by explorer type and knows only OXT
(`/transaction/`) and BTC RPC Explorer (`/tx/`):

```ts
const suffix =
	explorer.type === "explorer.oxt"
		? "transaction"
		: explorer.type === "explorer.btc_rpc_explorer"
			? "tx"
			: undefined;
```

`explorer.mempool_space` is a type `keys.index.ts` itself can produce, and it is
the one we configure (Umbrel's Mempool app — see `umbrel/dojo/hooks/pre-start`),
so the Maintenance Tool showed no transaction links at all. Added it to the
`tx` branch: Mempool uses the same `/tx/<txid>` path as BTC RPC Explorer.

History: up to 1.29.3 the tool was plain JS (`static/admin/lib/common-script.js`)
and the same gap returned `null`, which five call sites rendered as a literal
`href="null"`. The 1.30 React rewrite returns `undefined` and renders no link,
so the delta now restores links rather than fixing broken ones.

Worth upstreaming: this is a gap in upstream's own supported set, not something
specific to our packaging.

### 4. `docker/my-dojo/node/keys.index.ts` — guard the remaining hostname reads

This file is imported by every pm2 app, so anything it throws at module load
stops Dojo starting at all rather than disabling one feature. Upstream already
knows this: the `hsv3dojo` read and the `hsv3explorer` read are both wrapped in
try/catch. Two others are not.

```js
indexerUrl = `...${fs.readFileSync("/var/lib/tor/hsv3electrum/hostname", ...)}:50001`;   // INDEXER_INSTALL=on
sorobanExternalUrl = `http://${fs.readFileSync("/var/lib/tor/hsv3soroban/hostname", ...)}/rpc`;  // SOROBAN_ANNOUNCE=on
```

Both read a path that exists in MyDojo, where `/var/lib/tor` is a volume shared
with Dojo's own Tor container, and neither exists in the node container under
Umbrel unless the package mounts it.

**This shipped as a live bug.** `1.29.3-patch.9` exposed `SOROBAN_ANNOUNCE` as an
umbrelOS app setting; turning it on made all five processes die at import with
`ENOENT: /var/lib/tor/hsv3soroban/hostname`, and the app never listened on 8080.
The warning against `INDEXER_INSTALL` in section 8 below had described the
identical hazard for a year without anyone applying it to its neighbour.

The package now mounts `${APP_DATA_DIR}/data/soroban` at `/var/lib/tor/hsv3soroban`
and waits for the file before starting the node, so the read normally succeeds —
these guards are the backstop for a lost race, not the fix.

Kept local rather than upstreamed, by choice. Worth revisiting: it costs
upstream nothing and removes the same trap for every other packager.

### 5. `pushtx/status.ts` — report the node's headers and initial-download flag

`/pushtx/status/` reports Bitcoin Core's `blocks` and nothing about how far the
chain goes, although `_refreshBlockchainInfo` already fetches
`getblockchaininfo`, which has both. Two fields are copied out of that same reply:

```js
this.status.bitcoind.headers = info.headers;
this.status.bitcoind.ibd = info.initialblockdownload === true;
```

Without them the app's page cannot tell a fully synced node from one still
mid-download. Dojo follows the node block for block, so Dojo-versus-node always
looks level. Umbrel's review caught this: a fresh node read
**"At the chain tip — 0 of 0 blocks"**, and halfway through the download it
would have read "400,000 of 400,000". The page now reads "Waiting for Bitcoin to
sync" or "Bitcoin is syncing 43.6%" instead.

The fields are additive, so nothing that reads the old shape changes. The page
still handles an image without this delta: a node at block 0 is read as waiting
either way.

Worth upstreaming: Dojo's own Maintenance Tool would benefit for the same reason.

### 6. `docker/my-dojo/node/Dockerfile` — `node` is uid/gid 1000

1.30 moved the node image from `node:24-alpine` to the Debian-based `ghcr.io/pnpm/pnpm`, and
creates `node` itself as a system account, which Debian allocates as uid 100. Umbrel runs the
container as `user: "1000:1000"`, which `node:alpine`'s own `node` user happened to be, so
everything the image gives `node` used to be ours. Now it is not:

```
sh: 1: exec: /home/node/app/wait-for-it.sh: Permission denied
```

The start scripts are copied `--chmod=754`, owner `node`, so 1000 can read but not execute them.
`/home/node`, where pm2 keeps its state, is not writable either. The container crash-loops before
Dojo starts.

`addgroup`/`adduser` now pass `--gid 1000`/`--uid 1000`, which restores the pre-1.30 contract
exactly. Nothing else in the image changes, and the `tor` group (`TOR_LINUX_GID`, 1107) does not
collide.

Worth upstreaming as a stable uid: anyone running the image with `--user` hits the same thing.

### 7. Files upstream generates at install time

Upstream's `docker/my-dojo/install/install-scripts.sh` writes several gitignored files on the host
before `docker compose build` runs. We do not run `dojo.sh`, so `umbrel/scripts/prepare-build.sh`
makes the same choices, once, for both CI and local builds:

| File | Upstream source | Our choice |
|---|---|---|
| `docker/my-dojo/mysql/mysql-dojo.cnf` | `mysql-default.cnf` or `mysql-low_mem.cnf` | always `mysql-low_mem.cnf` — Umbrel targets Raspberry Pi 4/5 and similar 4–8 GB devices |
| Maintenance Tool API prefix | `COMMON_BTC_NETWORK` build arg (since 1.30; compiled into the React app) | always `mainnet` (`/v2`); the testnet nginx config also routes `/v2` so the tool works there too, and the image stays network-agnostic (see `umbrel/images/nginx/conf.d/dojo-testnet.conf`) |
| `docker/my-dojo/nginx/dojo.conf` | `mainnet.conf` or `testnet.conf` | not used; we build our own nginx image |

### 8. Things deliberately *not* patched

- `docker/my-dojo/node/keys.index.ts` takes everything else from the environment —
  `BITCOIND_*`, `INDEXER_*`, `NET_DOJO_MYSQL_IPV4`, `NET_DOJO_SOROBAN_IPV4`,
  `NET_DOJO_TOR_IPV4` and the `NODE_*` settings — and needs no changes beyond the guards in
  delta 4.
- **Do not set `INDEXER_INSTALL=on`** in the Umbrel package. That branch reads
  `/var/lib/tor/hsv3electrum/hostname`, which only exists when Dojo runs its own bundled indexer
  behind its own Tor container. Delta 4 means it no longer takes Dojo down, but the indexer URL
  would be null and the setting pointless: Umbrel points Dojo at the `electrs` (or `fulcrum`) app
  instead, via `NODE_ACTIVE_INDEXER=local_indexer` + `INDEXER_IP`/`INDEXER_RPC_PORT`.
- **`db-scripts/2_update.sql` is not applied to existing installs.** Upstream runs it from
  `dojo.sh upgrade` (`docker exec db /update-db.sh`). On Umbrel it only runs on a fresh install,
  as part of the init scripts. 1.30's additions are two `CREATE INDEX IF NOT EXISTS` for query
  speed. Existing installs keep working without them, since `outputs.txnID` and `hd_addresses.hdID`
  are already indexed, but they do not get the speed-up.
- `docker/my-dojo/dojo.sh`, `install/`, `overrides/`, and the bitcoind/explorer/indexer/fulcrum
  image definitions are kept as upstream ships them. Umbrel provides those services as separate
  apps, so we simply do not build or run them.

## Bumping to a new upstream version

```sh
git fetch --no-tags https://github.com/Dojo-Open-Source-Project/samourai-dojo refs/tags/vX.Y.Z:refs/tags/vX.Y.Z
git rm -rq . && git checkout vX.Y.Z -- .        # restores our own files in the next step
git checkout HEAD -- umbrel .github UMBREL.md README.md   # HEAD is still the pre-bump commit
```

Then re-apply deltas 1 to 6, re-read `RELEASES.md` for anything affecting the package (new env vars,
schema migrations, service topology), update the version tags in `umbrel/dojo/`, and rebuild.

Since 1.30 the backend is TypeScript, so check the re-applied deltas compile and pass upstream's own
tests before building images (in a scratch copy, as this writes `node_modules/`, `dist/` and
`keys/index.ts`):

```sh
pnpm install --frozen-lockfile
DOJO_DOCKER_BUILD=1 pnpm run build && pnpm run typecheck
cp keys/index-example.ts keys/index.ts && pnpm test
```

Then build the images locally and run `umbrel/testing/smoke-test.sh` against them (see
`umbrel/testing/README.md`).
