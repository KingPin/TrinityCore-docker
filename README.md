# TrinityCore-docker

Ready-to-run Docker images and a Compose setup for the TrinityCore 3.3.5 WoW server.
You do not build anything. You pull an image, fill in a `.env` file, and start it.

## What you need

- Linux with Docker and Docker Compose 2.20 or newer. See [Windows and macOS](docs/windows-macos.md) for other systems.
- Your own WoW 3.3.5a client folder (the one that contains `Data/`).
- About 10 GB of free disk space and 4 GB of RAM. Extracting the client data is the heavy part.

## Quickstart

1. Create a folder and open it: `mkdir trinitycore && cd trinitycore`.
2. Download the two files:
   `curl -fsSLO https://raw.githubusercontent.com/KingPin/TrinityCore-docker/main/docker-compose.yml`
   `curl -fsSLO https://raw.githubusercontent.com/KingPin/TrinityCore-docker/main/.env.example`
3. Copy the example: `cp .env.example .env`.
4. Edit `.env`:
   - Set `DB_PASSWORD` and `DB_ROOT_PASSWORD` to new passwords.
   - Set `PUID` and `PGID` to the output of `id -u` and `id -g`. Then you can read `./backups`.
   - Set `EXTERNAL_ADDRESS` to the IP address or name your players use to reach this host.
   - Set `WOW_CLIENT_DIR` to your WoW client folder.
   - Set `ADMIN_USER` and `ADMIN_PASSWORD` to create your first game master account.
5. Extract the client data. This runs once and can take hours: `docker compose run --rm extract`. See [Extracting client data](docs/extract.md).
6. Start the server: `docker compose up -d`.
7. Watch it start: `docker compose logs -f`. Press Ctrl-C to stop watching.
8. Remove `ADMIN_PASSWORD` from `.env`. The account stays.
9. Point your client at the server. See [Connecting](docs/connect.md).

## Stable and edge

- Stable tags look like `3.3.5-TDB335.26091`. They are the default. Use them unless you know you need more.
- The edge tag `3.3.5-edge` follows the newest upstream commit. It can break.
- There is no `latest` tag. You always choose a tag in `TC_IMAGE_TAG` in `.env`.
- You can move from stable to edge. You cannot move from edge back to stable without restoring a backup. See [Upgrading](docs/upgrade.md).

## Server console

1. Run `docker compose attach worldserver`.
2. Type worldserver commands, for example `account create NAME PASSWORD`.
3. Detach with Ctrl-P then Ctrl-Q. Do not press Ctrl-C. Ctrl-C stops the server.

## Guides

- [Extracting client data](docs/extract.md)
- [Connecting your client](docs/connect.md)
- [Upgrading](docs/upgrade.md)
- [Backup and restore](docs/backup-restore.md)
- [Using an external database](docs/external-db.md)
- [Windows and macOS](docs/windows-macos.md)
- [Troubleshooting](docs/troubleshooting.md)

## License and source

The images contain TrinityCore, which is licensed GPL-2.0. This repository is also GPL-2.0.
Every image carries labels with the exact upstream commit it was built from:

- `org.opencontainers.image.revision` is the full upstream commit SHA.
- `org.opencontainers.image.source` is this repository.
- `io.github.kingpin.trinitycore.upstream.source` is the upstream repository.

Read them with `docker image inspect ghcr.io/kingpin/trinitycore:<tag>`.
The images contain no Blizzard files. You supply the client data yourself.
