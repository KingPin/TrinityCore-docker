# Using an external database

By default Compose starts a MariaDB container. You can use your own server instead.

## Requirements

- MariaDB 10.6.3 or newer. A MySQL server does not work. The server build uses the MariaDB client library and rejects it.
- The host must reach the database on its port.

## Steps

1. Edit `.env`. Remove `db` from `COMPOSE_PROFILES` so the bundled database does not start.
2. Set `DB_HOST` and `DB_PORT` to your server. `localhost` means the container itself, not your host. Use the LAN IP of the host, or `host.docker.internal` with this `docker-compose.override.yml`:

   ```yaml
   services:
     init: &host-gw { extra_hosts: ["host.docker.internal:host-gateway"] }
     authserver: *host-gw
     worldserver: *host-gw
     backup: *host-gw
   ```
3. Set `DB_PASSWORD`. Use only these characters: letters, digits and `. _ ~ ! @ % ^ * + = , : -`. Spaces and quotes are not allowed.
4. Choose how the databases are made.
   - Let init make them. Set `DB_ROOT_PASSWORD` to the root password of your server. Init creates the databases `auth`, `characters` and `world`, and the user `trinity`. It also grants `trinity` the `PROCESS` privilege, so init and restore can see running servers.
   - Make them yourself. Set `DB_ROOT_PASSWORD=` explicitly empty in `.env` and run the SQL below as an admin.
5. Start: `docker compose up -d`.

## SQL for pre-created databases

Replace `YOUR_PASSWORD` with the value of `DB_PASSWORD`.

```sql
CREATE DATABASE auth CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE characters CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE world CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER 'trinity'@'%' IDENTIFIED BY 'YOUR_PASSWORD';
GRANT ALL PRIVILEGES ON auth.* TO 'trinity'@'%';
GRANT ALL PRIVILEGES ON characters.* TO 'trinity'@'%';
GRANT ALL PRIVILEGES ON world.* TO 'trinity'@'%';
GRANT PROCESS ON *.* TO 'trinity'@'%';
```

## Reaching the bundled database from the host

Port 3306 is not published by default. To publish it on the host only:

1. Create `docker-compose.override.yml` next to `docker-compose.yml`:

   ```yaml
   services:
     db:
       ports:
         - "127.0.0.1:3306:3306"
   ```

2. Run `docker compose up -d`.

Do not publish 3306 to the internet.
