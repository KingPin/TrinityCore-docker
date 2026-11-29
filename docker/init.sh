#!/usr/bin/env bash
# Usage: init.sh
# Creates the databases, applies updates, sets the realm and the first admin account.
set -euo pipefail

# shellcheck source=docker/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

short() { printf '%s' "${1:0:7}"; }

# --- 1. Validate input before any DB access ---------------------------------
DB_PASSWORD="${DB_PASSWORD:-}"
DB_ROOT_PASSWORD="${DB_ROOT_PASSWORD:-}"
ADMIN_USER="${ADMIN_USER:-}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-}"
EXTERNAL_ADDRESS="${EXTERNAL_ADDRESS:-}"
LOCAL_ADDRESS="${LOCAL_ADDRESS:-$EXTERNAL_ADDRESS}"
REALM_NAME="${REALM_NAME:-Trinity}"
ALLOW_DOWNGRADE="${ALLOW_DOWNGRADE:-0}"

realm_re='^[A-Za-z0-9 _-]{1,32}$'
[[ -n $DB_PASSWORD && $DB_PASSWORD != change-me ]] || die "Set DB_PASSWORD in .env to a password of your own."
[[ $DB_PASSWORD =~ ^[A-Za-z0-9._~!@%^*+=,:-]{1,64}$ ]] \
  || die "DB_PASSWORD must be 1 to 64 characters from: letters, digits and . _ ~ ! @ % ^ * + = , : -"
[[ $DB_ROOT_PASSWORD != change-me ]] || die "Set DB_ROOT_PASSWORD in .env to a password of your own."
[[ -n $EXTERNAL_ADDRESS ]] || die "Set EXTERNAL_ADDRESS in .env to the address players use to reach this server."
[[ $EXTERNAL_ADDRESS =~ ^[A-Za-z0-9.-]{1,255}$ ]] || die "EXTERNAL_ADDRESS must be a host name or IP address, such as 203.0.113.7."
[[ $LOCAL_ADDRESS =~ ^[A-Za-z0-9.-]{1,255}$ ]] || die "LOCAL_ADDRESS must be a host name or IP address, such as 192.168.1.10."
[[ $REALM_NAME =~ $realm_re ]] || die "REALM_NAME must be 1 to 32 characters: letters, digits, spaces, _ and -."
if [[ -n $ADMIN_USER ]]; then
  [[ $ADMIN_USER =~ ^[A-Za-z0-9]{1,16}$ ]] || die "ADMIN_USER must be 1 to 16 letters or digits."
fi
if [[ -n $ADMIN_PASSWORD ]]; then
  [[ $(LC_ALL=C; [[ $ADMIN_PASSWORD =~ ^[[:print:]]{1,16}$ ]] && echo ok) == ok ]] \
    || die "ADMIN_PASSWORD must be 1 to 16 printable ASCII characters."
fi
IMG_REV="${TC_IMAGE_REVISION:-}"
IMG_DATE="${TC_IMAGE_REVISION_DATE:-}"
[[ $IMG_REV =~ ^[0-9a-f]{40}$ && $IMG_DATE =~ ^[0-9]+$ ]] || die "This image has no valid /opt/trinitycore/REVISION file. Pull the image again."

# --- 2. Database, user, grants ---------------------------------------------
wait_for_db
if [[ -n $DB_ROOT_PASSWORD ]]; then
  sql="CREATE DATABASE IF NOT EXISTS auth CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE IF NOT EXISTS characters CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE IF NOT EXISTS world CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'trinity'@'%' IDENTIFIED BY '$DB_PASSWORD';
GRANT ALL PRIVILEGES ON auth.* TO 'trinity'@'%';
GRANT ALL PRIVILEGES ON characters.* TO 'trinity'@'%';
GRANT ALL PRIVILEGES ON world.* TO 'trinity'@'%';"
  db_root_query "$sql" || die "Cannot set up the databases as root. Check DB_ROOT_PASSWORD."
fi
db_query 'SELECT 1' >/dev/null 2>&1 \
  || die "Cannot log in to the database as trinity. DB_PASSWORD must match the password used on the first start."

# --- 3. Revision check ------------------------------------------------------
marker_sql="CREATE TABLE IF NOT EXISTS auth.docker_revision (
  id TINYINT UNSIGNED PRIMARY KEY, revision CHAR(40) NOT NULL,
  revision_date BIGINT UNSIGNED NOT NULL, state ENUM('ok','updating') NOT NULL)"
set_marker() { # <state>
  db_query "$marker_sql; INSERT INTO auth.docker_revision VALUES (1, '$IMG_REV', $IMG_DATE, '$1')
    ON DUPLICATE KEY UPDATE revision = VALUES(revision), revision_date = VALUES(revision_date), state = VALUES(state)"
}

tables="$(db_query "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema IN ('auth','characters','world')")"
row_rev="" row_date="" row_state=""
if [[ $tables -gt 0 ]]; then
  has_marker="$(db_query "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='auth' AND table_name='docker_revision'")"
  if [[ $has_marker -gt 0 ]]; then
    read -r row_rev row_date row_state < <(db_query "SELECT revision, revision_date, state FROM auth.docker_revision WHERE id=1") || true
  fi
fi

if [[ $tables -gt 0 && -z $row_state && -e /logs/.init-fresh-in-progress ]]; then
  die "The first database setup was interrupted. Remove the database volume and start again (see docs/troubleshooting.md)."
fi

run_updater=1
if [[ $tables -eq 0 ]]; then
  log "Fresh database. Creating it from the image."
elif [[ $row_state == updating && $row_rev == "$IMG_REV" ]]; then
  log "A previous run of this image did not finish. Continuing."
  require_servers_stopped
elif [[ $row_state == updating ]]; then
  die "An upgrade to $(short "$row_rev") did not finish. Start that image tag again, or restore the pre-upgrade backup (see docs/upgrade.md)."
elif [[ $row_state == ok && $row_rev == "$IMG_REV" ]]; then
  log "Database is up to date."
  run_updater=0
else
  require_servers_stopped
  if [[ -n $row_date && $row_date -gt $IMG_DATE && $ALLOW_DOWNGRADE != 1 ]]; then
    newest="$(find /backups -maxdepth 1 -type d -name "*-pre-upgrade-*-to-$(short "$row_rev")" 2>/dev/null | sort | tail -n 1)"
    die "The database belongs to a newer image ($(short "$row_rev")) than this one ($(short "$IMG_REV")). Start the newer image tag again${newest:+, or restore the backup ${newest##*/}}. To downgrade anyway, set ALLOW_DOWNGRADE=1 (see docs/upgrade.md)."
  fi
  backup.sh run "pre-upgrade-$([[ -n $row_rev ]] && short "$row_rev" || echo unknown)-to-$(short "$IMG_REV")" >/dev/null \
    || die "The pre-upgrade backup failed, so the upgrade did not start. Check free disk space in the backups directory."
  set_marker updating
fi

if [[ $run_updater -eq 1 ]]; then
  # --- 4. Apply updates (creates the schemas on a fresh database) ----------
  log "Applying database updates. A fresh install takes several minutes."
  [[ $tables -eq 0 ]] && touch /logs/.init-fresh-in-progress
  (cd /opt/trinitycore/bin && TC_UPDATES_ENABLE_DATABASES=7 worldserver --update-databases-only) \
    || { [[ $tables -eq 0 ]] \
      && die "The first database setup failed. Read the lines above, then remove the database volume and start again (see docs/troubleshooting.md)."; \
         die "The database update failed. Read the lines above, fix the cause, then run docker compose up -d again."; }
  # --- 5. Record the revision ----------------------------------------------
  set_marker ok
fi
rm -f /logs/.init-fresh-in-progress

# --- 6. Realm entry ---------------------------------------------------------
db_query "UPDATE auth.realmlist SET name='$REALM_NAME', address='$EXTERNAL_ADDRESS', localAddress='$LOCAL_ADDRESS', port=8085 WHERE id=1"

# --- 7. Admin account -------------------------------------------------------
if [[ -n $ADMIN_USER ]]; then
  exists="$(db_query "SELECT COUNT(*) FROM auth.account WHERE username=UPPER('$ADMIN_USER')")"
  if [[ $exists -gt 0 ]]; then
    log "Account ${ADMIN_USER^^} exists, not changed."
  else
    [[ -n $ADMIN_PASSWORD ]] || die "Set ADMIN_PASSWORD to create ADMIN_USER."
    hash="$(printf '%s\n' "$ADMIN_PASSWORD" | tc-account "$ADMIN_USER")" && [[ -n $hash ]] || die "Cannot compute the admin account password hash."
    read -r salt verifier <<<"$hash"
    db_query "INSERT INTO auth.account (username, salt, verifier, expansion) VALUES (UPPER('$ADMIN_USER'), UNHEX('$salt'), UNHEX('$verifier'), 2);
      INSERT INTO auth.account_access (AccountID, SecurityLevel, RealmID, Comment)
        SELECT id, 3, -1, 'created by init' FROM auth.account WHERE username=UPPER('$ADMIN_USER');
      INSERT INTO auth.realmcharacters (realmid, acctid, numchars)
        SELECT realmlist.id, account.id, 0 FROM auth.realmlist, auth.account WHERE account.username=UPPER('$ADMIN_USER')"
    log "Created account ${ADMIN_USER^^}. Remove ADMIN_PASSWORD from .env now."
  fi
fi
log "Init finished."
