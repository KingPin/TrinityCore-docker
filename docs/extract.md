# Extracting client data

TrinityCore needs maps and other data made from your WoW client. The image does not contain them. You make them once with the `extract` service.

## Steps

1. Set `WOW_CLIENT_DIR` in `.env` to your WoW 3.3.5a folder. This is the folder that contains `Data/`.
2. Run `docker compose run --rm extract`.
3. Wait until it ends with exit code 0. The output goes to the `tc-data` Docker volume.
4. Run `docker compose up -d`.

The client folder is mounted read-only. The tool never changes it.

## How long it takes

- Maps and vmaps take about 10 to 30 minutes.
- Mmaps (movement paths for creatures) can take several hours. They use all CPU cores.
- You can skip mmaps. Set `SKIP_MMAPS=1` in `.env`. Creatures then move less well around obstacles. You can run extract again later with `SKIP_MMAPS=0`.

## Resuming

Each step writes a marker when it finishes. If extract stops, run the same command again. It skips the finished steps and continues.
Partly finished mmaps tiles are kept, so a rerun picks up where it stopped.

## Starting over

To rebuild everything, run `docker compose run --rm -e FORCE=1 extract`.
This removes the markers and all extracted data first. It then runs every step again.

## Errors

- "WOW_CLIENT_DIR in .env must point to your WoW 3.3.5a folder": the path is wrong, or it does not contain `Data/`.
- "<step> produced no output": the client files are missing or damaged. Read the messages above the error.
