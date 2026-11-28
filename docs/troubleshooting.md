# Troubleshooting

Start with the logs: `docker compose logs init`, then `docker compose logs worldserver`.
Init and the other modes print one plain sentence that says what to do.

## Compose says a variable is not set

Open `.env` and set the variable it names. `TC_IMAGE_TAG`, `DB_PASSWORD` and `EXTERNAL_ADDRESS` are required. Set `DB_ROOT_PASSWORD` too when you use the bundled database.

## Init says DB_PASSWORD is not allowed

Use only letters, digits and `. _ ~ ! @ % ^ * + = , : -`. It must not be empty or `change-me`.

## Init cannot log in to the database as trinity

`DB_PASSWORD` must match the password used on the first start. If you changed it, set it back.

## Init cannot set up the databases as root

The bundled database keeps the root password it got on its first start. Changing `DB_ROOT_PASSWORD` later has no effect.
On a new install with no data yet, reset the database volume:

1. Stop everything: `docker compose down`.
2. Find the volume: `docker volume ls`. Its name ends in `_db-data`.
3. Remove only that volume: `docker volume rm <project>_db-data`.
4. Start again: `docker compose up -d`.

Never use `docker compose down -v`. It also deletes your extracted client data.

## Init says the first database setup was interrupted

A first start stopped before the database was fully loaded. The data is incomplete.
Reset the database volume with the four steps in the section above. This deletes the database, so use it only on a new install.
If you already have players, restore a backup instead. See [Backup and restore](backup-restore.md).

## Init or restore says to stop the servers

Run `docker compose stop authserver worldserver`, then repeat the command.

## Init says the database is newer than the image

You started an older tag. See [Upgrading](upgrade.md).

## Worldserver exits and mentions missing maps or dbc files

The client data is not extracted. See [Extracting client data](extract.md).

## The client cannot connect

See [Connecting](connect.md).

## Permission errors on ./backups

The servers run as `PUID:PGID` (default 1000:1000). Make the host folder writable for that user, or set `PUID` and `PGID` in `.env` to your own IDs.

## Check what a container runs

Run `docker compose ps`, then `docker image inspect ghcr.io/kingpin/trinitycore:<tag>` to read the image labels.
