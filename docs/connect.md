# Connecting your client

## Steps

1. Make sure the server runs: `docker compose ps`. `authserver` and `worldserver` must be up.
2. Open the folder `Data/<locale>/` inside your WoW client. For example `Data/enUS/`.
3. Edit `realmlist.wtf` so it holds one line: `set realmlist <EXTERNAL_ADDRESS>`. Use the same value as `EXTERNAL_ADDRESS` in `.env`.
4. Start the client and log in with your account.

## Ports

Open or forward these TCP ports on the host:

- 3724 for login (authserver).
- 8085 for the game world (worldserver).

The database port 3306 is never published by default.
Remote access (RA) and SOAP are off.

## Players on your own network

Set `LOCAL_ADDRESS` in `.env` to the LAN address of the host. Players on the LAN are then sent to that address. Run `docker compose up -d` again to apply it.

## Common errors

- "Unable to connect": check that port 3724 is open and that the `realmlist.wtf` address is right.
- "Invalid account": the account does not exist. Create one with `ADMIN_USER` and `ADMIN_PASSWORD`, or from the console (see the [README](../README.md)).
- The realm shows offline or the client hangs on the realm list: check that port 8085 is open, and that `EXTERNAL_ADDRESS` is the address players can reach.
- Still stuck: see [Troubleshooting](troubleshooting.md).
