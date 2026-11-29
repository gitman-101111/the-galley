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
| `TAG` | yes | What to sync: a release channel (`stable`, `beta`, `alpha`), a release tag (e.g. `2026100200`) or a branch (e.g. `17`) |
| `VERSION` | yes | Android version — must match a patch dir under `build_mods/patches/` |
| `CN` | yes | Certificate CN for key generation |
| `UPDATE_URL` | yes | OTA update server base URL (trailing slash required) |
| `CERTPASS` | no | Key encryption passphrase (empty = unencrypted) |
| `ROOT_TYPE` | no | `magisk` to embed Magisk via avbroot |
| `CLEAN_SYNC` | no | `true` to wipe and re-sync the source tree |
| `SECURITY_PREVIEW` | no | `true` to merge the security preview release paired with `TAG` (see below) |
| `HOSTS_SOURCES` | no | Space-separated blocklists merged into the system hosts file (first one required), in hosts format or uBlock Origin syntax (only whole-site blocks carry over). Default: StevenBlack unified. `docker-compose.public.yml` sets the uBlock Origin lists that block whole domains |
| `DRY_RUN` | no | `true` to report what a run would do without changing anything |
| `BUILD_CRON` | no | Cron expression for continuous builds (unset = run once) |
| `APPRISE_URLS` | no | [Apprise](https://github.com/caronc/apprise) notification URL |

A new `TAG` of the same `VERSION` syncs in place. Changing `VERSION` between runs triggers an automatic clean sync.

## Following releases

With `TAG=stable` (or `beta`, `alpha`) every run first asks the official GrapheneOS update server which release that channel currently offers for the devices in `TGT`, and builds that release tag. A scheduled build therefore follows new releases without the container being touched. The tag's signature is checked during the sync, as for any release tag. If the devices are on different releases the newest one is built for all of them, and if the release cannot be determined the build stops.

A channel follows GrapheneOS into the next Android version too. When that happens the patches for the configured `VERSION` stop applying and the build stops there until `VERSION` and its patch directory are updated.

## Security preview releases

GrapheneOS [security preview releases](https://grapheneos.org/releases) contain Android Security Bulletin patches that are still under embargo, so they are published as binaries only. With `SECURITY_PREVIEW=true` (or `-p`) the build downloads the official OTA for `TAG` and for its security preview (`TAG` + 1), verifies both against the official GrapheneOS verified boot key, and copies every file that differs between them into the freshly built `target_files` before it is signed. Everything else is still built from source and the result is signed with your own keys.

- `TAG` must be a release channel or a release tag, since the preview only lines up with the exact release it was built from. A fixed tag does not move on its own and its official OTAs disappear from the server after a couple of releases, so `TAG=stable` is the setting that keeps working.
- Files of yours that the preview also changes are replaced by the preview version, so a local patch to one of those files is lost for that build. The Updater app and build properties are always kept. The kernel, firmware, `dtbo` and `pvmfw` are never taken from the preview.
- If anything does not line up (no preview for the tag, verification failure, added or removed files, changes to key material, or more than a quarter of the compared files in your build differing from the official release) the merge is skipped and the build continues without it.
- Each run writes a report next to the downloaded OTAs in `src/<OS>/releases/official/` and, after a merge, to `src/<OS>/releases/<build>/`.

## Dry run

`DRY_RUN=true` (or `-n`) prints what each selected step would do and exits before anything is synced, patched, built, signed or published. Combined with `SECURITY_PREVIEW=true` it still downloads and verifies the official OTAs and prints the merge report against the most recent `target_files`, which is the way to see what a merge would touch:

```bash
docker compose run --rm -e BUILD_CRON= -e DRY_RUN=true -e SECURITY_PREVIEW=true the-galley
```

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
