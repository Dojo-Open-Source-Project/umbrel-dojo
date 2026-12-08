# Dojo OSP community app store

umbrelOS lets you add any GitHub repository as an extra app store, so the Dojo
package can be installed before the official
[umbrel-apps](https://github.com/getumbrel/umbrel-apps) submission lands.

**This repository is not itself a store.** A community store needs
`umbrel-app-store.yml` at its root and the app directory at the root too, and
this repository's root is the vendored Dojo source. The store is generated into
a separate repository instead:

Clone the store repository somewhere that persists, generate straight into it,
and push:

```sh
git clone https://github.com/Dojo-Open-Source-Project/umbrel-dojo-osp-store.git ~/umbrel-dojo-osp-store

./umbrel/scripts/make-community-store.py ~/umbrel-dojo-osp-store

# Lint it as an umbrel-apps app, which catches a port that collides with an
# official app (it does not catch IP clashes or ports umbreld holds; see below).
cp -r ~/umbrel-dojo-osp-store/dojo-osp-dojo ~/umbrel-apps/
(cd ~/umbrel-apps && npm run lint:apps -- dojo-osp-dojo)
rm -r ~/umbrel-apps/dojo-osp-dojo

cd ~/umbrel-dojo-osp-store
git add -A
git commit -m "Dojo OSP: <what changed>"
git push
```

The generator clears the tree it writes into but leaves `.git` alone, so the
same clone is reusable for every update.

**Do not keep that clone under `/tmp`.** The default output path is
`$TMPDIR/umbrel-dojo-osp-store`, which is fine for a one-shot look at the
generated tree, but `/tmp` is cleared on reboot — and when it goes it takes
`.git` with it, so the next push fails with *"not a git repository"* and has to
be re-cloned. Pass a path under your home directory, as above.

Then add the repository's URL in umbrelOS under **Settings → App Store →
Community App Stores**: `https://github.com/Dojo-Open-Source-Project/umbrel-dojo-osp-store`.

The store used to live at `linkinparkrulz/umbrel-dojo-osp-store`. GitHub
redirects that URL, so a device that added the old one keeps receiving updates.
New installs should use the address above.

## Making an update reach installed devices

umbrelOS decides an app has an update by comparing the manifest `version`
string and nothing else — new image digests in `docker-compose.yml` are
invisible to it. Any change to `version` in `umbrel/dojo/umbrel-app.yml`
counts, since the comparison is string inequality rather than semver ordering;
bump the `-patch.N` suffix. The device re-reads the store every five minutes.

## Why the app is called `dojo-osp-dojo`

A community store's `id` has to prefix every app id in it, so the app cannot be
plain `dojo`. The store is `dojo-osp` and the app is `dojo-osp-dojo`.

This is not just a label: umbrelOS derives container names from the app id as
`<app-id>_<service>_1`, so every hardcoded container name in the compose file
moves with it. `make-community-store.py` does that rewrite and asserts on each
substitution, so a service rename in the package fails the generator rather than
producing a store that installs and then cannot talk to itself.

## Differences from the official package

Generated, never hand-edited:

| | `umbrel/dojo/` | Official store (umbrel-apps) | Community |
|---|---|---|---|
| App id | `dojo` | `dojo` | `dojo-osp-dojo` |
| App port | 3023 | 3027 | 3036 |
| Dojo API port | 3024 | 3028 | 3037 |
| nginx IP | 10.21.21.31 | 10.21.21.34 | 10.21.21.35 |

The ports and IP move so the community app can be installed on the same device
as the official one. Umbrel changed the official values during review, so the
middle column is theirs, not something this repository generates.

**These must not collide with anything else on the device.** Before changing
them, check that no app in umbrel-apps claims them, and that umbreld does not
listen on the port itself (it holds `127.0.0.1:3026`). The values used to be
3025, 3026 and 10.21.21.32. All three collided: with Buzz, with umbreld and with
Namecoin ElectrumX. On the API port that left nginx stuck in `Created` and the
app failing to start.

Moving the API port changes the LAN address wallets use
(`http://<umbrel>:3037/v2/`), so a wallet paired over the local network has to
be paired again. Wallets paired over Tor are not affected: the onion address and
its hidden service stay the same.

## Data does not carry over

umbrelOS treats them as different apps. A different app id means a different
`${APP_DATA_DIR}` and different `derive_entropy` secrets, so installing the
official app later gives you an empty Dojo with a new admin key and a new Tor
address. The index rebuilds and wallets have to be re-paired.

If you plan to move across, do it deliberately rather than expecting an upgrade.

## Testing it

The smoke test runs against either package:

```sh
PACKAGE_DIR=/tmp/umbrel-dojo-osp-store/dojo-osp-dojo ./umbrel/testing/smoke-test.sh
```

That is worth doing after regenerating, because it is what proves the renamed
container names still resolve to each other.
