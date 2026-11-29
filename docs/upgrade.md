# Upgrading

The init service backs up the database and updates it when the image changes. You only change the tag.

## Steps

1. Stop everything: `docker compose down`. An old worldserver must not run while init updates the database.
2. Edit `.env` and set `TC_IMAGE_TAG` to the new tag.
3. Download the image: `docker compose pull`.
4. Start: `docker compose up -d`.
5. Watch the start: `docker compose logs -f init`.

Before it changes anything, init makes a backup in `./backups`. The folder name starts with a time stamp and ends with `pre-upgrade-<old>-to-<new>`. It stops if the backup fails.
Packaging rebuilds of the same upstream version end in `-r2`, `-r3` and so on. They upgrade the same way.

## Stable and edge

- Stable to edge works.
- Edge to stable does not. The edge database is newer than the stable code.
- Init refuses it, so your data stays safe.

## If init refuses to start

Init prints one sentence and exits. Two cases exist.

- It says an upgrade did not finish. Start the image it names again, or restore the pre-upgrade backup.
- It says the database is newer than the image. You tried to go back to an older tag. Set `TC_IMAGE_TAG` to the newer tag again, or restore the backup it names.

The messages name an image by a short commit (the first 7 characters of its upstream commit), not by a tag.
To see the commit of an image, run:
`docker image inspect <image> --format '{{index .Config.Labels "org.opencontainers.image.revision"}}'`
Compare the first 7 characters with the commit in the message to find the matching tag.

To restore, follow [Backup and restore](backup-restore.md).

## ALLOW_DOWNGRADE

`ALLOW_DOWNGRADE=1` turns off the check for an older image. Do not use it unless you know why.
An older server on a newer database can corrupt data. Restoring a backup is the safe way back.
