# the-galley

Dockerized GrapheneOS build system. Runs once or continuously on a cron schedule.

## Quick start

```bash
git clone https://github.com/gitman-101111/the-galley && cd the-galley
cp docker-compose.public.yml docker-compose.yml
```

Edit `docker-compose.yml` — at minimum set `TGT`, `CN`, `UPDATE_URL`, and `CERTPASS`. Then:

```bash
docker compose up -d
docker logs -f the-galley
```

## Key environment variables

| Variable | Required | Description |
|---|---|---|
| `OS` | yes | Working directory name under `/src/` |
| `TGT` | yes | Comma-separated device codenames (e.g. `tangorpro,caiman`) |
| `TAG` | yes | GrapheneOS branch to sync (e.g. `17`) |
| `VERSION` | yes | Android version — must match a patch dir under `build_mods/patches/` |
| `CN` | yes | Certificate CN for key generation |
| `UPDATE_URL` | yes | OTA update server base URL (trailing slash required) |
| `CERTPASS` | no | Key encryption passphrase (empty = unencrypted) |
| `ROOT_TYPE` | no | `magisk` to embed Magisk via avbroot |
| `CLEAN_SYNC` | no | `true` to wipe and re-sync the source tree |
| `BUILD_CRON` | no | Cron expression for continuous builds (unset = run once) |
| `APPRISE_URLS` | no | [Apprise](https://github.com/caronc/apprise) notification URL |

Changing `TAG` between runs triggers an automatic clean sync.

## Volumes

| Host path | Container path | Purpose |
|---|---|---|
| `./src/` | `/src` | Source tree and build output |
| `./build_mods/` | `/build_mods` | Keys, patches, custom assets |
| `./build_mods/keys/<device>/` | — | Pre-existing signing keys (optional) |

## Patches

Custom patches live in `build_mods/patches/<VERSION>/`. Any `*.patch` file in that directory is applied automatically — the filename (minus `.patch`) maps to the target directory with hyphens as path separators:

- `frameworks-base.patch` → `frameworks/base`
- `build-make.patch` → `build/make`

To add a patch for a new directory, just drop a correctly-named `.patch` file in the version folder. If you're upgrading to a new Android version, diff the new source against the old one and update the hunk offsets accordingly.

## Update server

The included `update-server` compose service serves OTA files via nginx on port 8080. After each build, OTA zips and metadata files are written to `src/<OS>/releases/serve/`, which nginx serves directly. The nginx config is inlined in the compose file. Set `UPDATE_URL` to point devices at it (e.g. `http://<host>:8080/`).
