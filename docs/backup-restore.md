# Backup and restore

## What gets backed up

Backups go to `./backups` on the host (or `BACKUP_DIR` in `.env`).
Each backup is one folder named `<UTC time>-<reason>`, for example `20261128T031500Z-daily`.
Each folder holds one file, `trinity.sql.gz`. It contains the `auth`, `characters` and `world` databases.

The reasons are:

- `daily`: made by the backup service about once a day. Old ones are deleted after `BACKUP_KEEP_DAYS` days (default 7).
- `manual`: made by you. Never deleted automatically.
- `pre-upgrade-<old>-to-<new>`: made by init before an upgrade. Never deleted automatically.

Set `BACKUP_ENABLED=0` to turn off the daily backup.

## Make a backup now

1. Run `docker compose run --rm --no-deps backup now`.
2. The command prints the folder it made.

## Restore a backup

1. Stop everything: `docker compose down`.
2. Start the bundled database: `docker compose up -d db`. Skip this step if you use an external database.
3. Restore: `docker compose run --rm --no-deps backup restore <folder>`. Use the folder name only, for example `20261128T031500Z-daily`.
4. Edit `.env` and set `TC_IMAGE_TAG` to the tag that made the backup.
5. Start: `docker compose up -d`.

The restore replaces all three databases. Anything newer than the backup is lost.
The backup also holds the database revision marker. Init reads it and accepts the older tag.

## Copy backups elsewhere

A backup on the same disk does not protect you from a disk failure. Copy `./backups` to another machine on a schedule.
