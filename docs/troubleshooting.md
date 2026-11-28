# Troubleshooting

Start with the logs: `docker compose logs init`, then `docker compose logs worldserver`.
Every failure from this setup is one plain sentence that says what to do.

## Compose says a variable is not set

Open `.env` and set the variable it names. `TC_IMAGE_TAG`, `DB_PASSWORD`, `DB_ROOT_PASSWORD` and `EXTERNAL_ADDRESS` are required.

## Init says DB_PASSWORD is not allowed

Use only letters, digits and `. _ ~ ! @ % ^ * + = , : -`. It must not be empty or `change-me`.

## Init cannot log in to the database as trinity

`DB_PASSWORD` must match the password used on the first start. If you changed it, set it back.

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
