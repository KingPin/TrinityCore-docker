# CLAUDE.md

## Project

TrinityCore-docker publishes ready-to-run Docker images and a Compose setup for the
TrinityCore WoW server (https://github.com/TrinityCore/TrinityCore). The target user is an
average self-hoster, not a TrinityCore developer.

## Layout

- `Dockerfile`: multi-stage build of authserver, worldserver and the extractors.
- `docker/`: entrypoint and modes (`init`, `backup`, `extract`), shared `lib.sh`, `tc-account.c` (SRP6 helper).
- `docker-compose.yml`, `.env.example`: the user-facing stack.
- `.github/workflows/build.yml`, `.github/scripts/resolve.sh`: build, test and GHCR publish.
- `docs/`: user guides linked from `README.md`.

## Tests

Build the test image first: `docker build -t trinitycore:test .`

- `bash tests/tc-account-test.sh`
- `bash tests/entrypoint-check.sh`
- `bash tests/stack-test.sh`

## Hard rules

- Never put Blizzard client files or extracted client data (dbc/db2, maps, vmaps, mmaps,
  cameras, gt) in an image. Users supply them through a volume.
- Images must be pinned and tagged. Users upgrade by changing a tag, never silently.
- GPL-2.0 binaries are redistributed: every image must label the exact upstream commit
  (OCI `org.opencontainers.image.revision` / `source` labels) so the source is findable.
- No AI or process artifacts in the repo (plans, specs, reviews, research, decision logs).
  `CLAUDE.md` is the only exception.
