#!/system/bin/sh

set -eu
umask 077

PROGRAM=${0##*/}
CURRENT_CONFIG_VERSION=1
MISSING_FILE=
BACKUP_STAGE=

fail() {
  printf '%s: %s\n' "$PROGRAM" "$*" >&2
  exit 1
}

cleanup() {
  if [ -n "$MISSING_FILE" ]; then
    rm -f "$MISSING_FILE"
  fi
  if [ -n "$BACKUP_STAGE" ]; then
    rm -f "$BACKUP_STAGE"
  fi
}

trap cleanup EXIT HUP INT TERM

[ "$#" -eq 3 ] ||
  fail "usage: $PROGRAM DEFAULT_CONFIG CONFIG_FILE CONFIG_BACKUP"

DEFAULT_CONFIG=$1
CONFIG_FILE=$2
CONFIG_BACKUP=$3
CONFIG_CREATED=0

[ -r "$DEFAULT_CONFIG" ] || fail "default config is not readable: $DEFAULT_CONFIG"
CONFIG_DIR=${CONFIG_FILE%/*}
BACKUP_PARENT=${CONFIG_BACKUP%/*}
[ "$CONFIG_FILE" != "$CONFIG_BACKUP" ] ||
  fail "config and config backup must use different paths"
mkdir -p "$CONFIG_DIR" "$BACKUP_PARENT" ||
  fail "cannot create persistent data directories"

if [ ! -e "$CONFIG_FILE" ]; then
  cp "$DEFAULT_CONFIG" "$CONFIG_FILE" ||
    fail "cannot create config: $CONFIG_FILE"
  CONFIG_CREATED=1
  printf 'Created config: %s\n' "$CONFIG_FILE"
fi

[ -f "$CONFIG_FILE" ] || fail "config is not a regular file: $CONFIG_FILE"
[ -r "$CONFIG_FILE" ] || fail "config is not readable: $CONFIG_FILE"

CONFIG_VERSION=$(awk '
/^[[:space:]]*CONFIG_VERSION[[:space:]]*=/ {
    value = $0
    sub(/^[^=]*=/, "", value)
    gsub(/[[:space:]"]/, "", value)
    gsub(sprintf("%c", 39), "", value)
    if (value ~ /^[0-9]+$/ && length(value) <= 9) {
        version = value
    }
}
END {
    if (version == "") print 0
    else print version
}
' "$CONFIG_FILE")

if [ "$CONFIG_VERSION" -gt "$CURRENT_CONFIG_VERSION" ]; then
  printf 'Config schema %s is newer than supported schema %s; preserving it unchanged.\n' \
    "$CONFIG_VERSION" "$CURRENT_CONFIG_VERSION"
  exit 0
fi

MISSING_FILE=$CONFIG_DIR/.config-missing.$$
: >"$MISSING_FILE" || fail "cannot create migration work file"

while IFS= read -r LINE || [ -n "$LINE" ]; do
  case $LINE in
  [A-Z_]*=*)
    KEY=${LINE%%=*}
    case $KEY in
    '' | *[!A-Z0-9_]*) continue ;;
    esac
    if ! grep -Eq "^[[:space:]]*$KEY[[:space:]]*=" "$CONFIG_FILE"; then
      printf '%s\n' "$LINE" >>"$MISSING_FILE"
    fi
    ;;
  esac
done <"$DEFAULT_CONFIG"

if [ "$CONFIG_VERSION" -eq "$CURRENT_CONFIG_VERSION" ] &&
  [ ! -s "$MISSING_FILE" ]; then
  [ "$CONFIG_CREATED" -eq 1 ] ||
    printf 'Config schema is current: %s\n' "$CONFIG_FILE"
  exit 0
fi

BACKUP_STAGE=$CONFIG_BACKUP.new.$$
cp "$CONFIG_FILE" "$BACKUP_STAGE" ||
  fail "cannot back up config before migration"
mv -f "$BACKUP_STAGE" "$CONFIG_BACKUP" ||
  fail "cannot install config backup"
BACKUP_STAGE=

if [ -s "$MISSING_FILE" ]; then
  printf '\n# Added during config migration.\n' >>"$CONFIG_FILE"
  while IFS= read -r LINE || [ -n "$LINE" ]; do
    case $LINE in
    CONFIG_VERSION=*) ;;
    *) printf '%s\n' "$LINE" >>"$CONFIG_FILE" ;;
    esac
  done <"$MISSING_FILE"
fi

if [ "$CONFIG_VERSION" -lt "$CURRENT_CONFIG_VERSION" ]; then
  printf "\nCONFIG_VERSION='%s'\n" "$CURRENT_CONFIG_VERSION" >>"$CONFIG_FILE"
fi

printf 'Migrated config schema %s -> %s\n' \
  "$CONFIG_VERSION" "$CURRENT_CONFIG_VERSION"
printf 'Previous config retained at: %s\n' "$CONFIG_BACKUP"
