#!/system/bin/sh

set -u

MODDIR=${0%/*}
DATA_DIR=/data/adb/ffabi
CONFIG_FILE=$DATA_DIR/config.conf

CONFIG_VERSION=0
PACKAGE=org.ironfoxoss.ironfox
HTML_FILE=/storage/emulated/0/Download/bookmark.html
MODE=replace
DATABASE=
BACKUP_FILE=$DATA_DIR/places.sqlite.bak
SQLITE3_BIN=

fail() {
  printf '\n[ERROR] %s\n' "$*" >&2
  exit 1
}

find_sqlite3() {
  if [ -n "$SQLITE3_BIN" ]; then
    [ -x "$SQLITE3_BIN" ] || fail "SQLITE3_BIN is not executable: $SQLITE3_BIN"
    printf '%s\n' "$SQLITE3_BIN"
    return
  fi

  for CANDIDATE in \
    /system/bin/sqlite3 \
    /system/xbin/sqlite3 \
    /vendor/bin/sqlite3 \
    /data/adb/ksu/bin/sqlite3 \
    /data/adb/magisk/sqlite3; do
    if [ -x "$CANDIDATE" ]; then
      printf '%s\n' "$CANDIDATE"
      return
    fi
  done

  FOUND=$(command -v sqlite3 2>/dev/null || true)
  if [ -n "$FOUND" ]; then
    printf '%s\n' "$FOUND"
    return
  fi

  fail "sqlite3 not found; set SQLITE3_BIN in $CONFIG_FILE"
}

[ -r "$CONFIG_FILE" ] || fail "module config is not readable: $CONFIG_FILE"
. "$CONFIG_FILE"

[ -n "$BACKUP_FILE" ] || BACKUP_FILE=$DATA_DIR/places.sqlite.bak

case $MODE in
replace | merge) ;;
*) fail "MODE must be replace or merge: $MODE" ;;
esac

[ -x "$MODDIR/ffa-bookmark-importer.sh" ] ||
  fail "module importer is missing or not executable"
[ -r "$HTML_FILE" ] || fail "bookmark file is not readable: $HTML_FILE"

SQLITE3_PATH=$(find_sqlite3) || exit $?

set -- --quiet --package "$PACKAGE" --html "$HTML_FILE"
case $MODE in
replace) set -- "$@" --replace ;;
merge) set -- "$@" --merge ;;
esac
[ -z "$DATABASE" ] || set -- "$@" --database "$DATABASE"
[ -z "$BACKUP_FILE" ] || set -- "$@" --backup-file "$BACKUP_FILE"

printf 'FFA Bookmark Importer\n'
printf 'Target: %s (%s)\n' "$PACKAGE" "$MODE"

SQLITE3_BIN="$SQLITE3_PATH" sh "$MODDIR/ffa-bookmark-importer.sh" "$@"
STATUS=$?
if [ "$STATUS" -eq 0 ]; then
  printf 'Done. Backup: %s\n' "$BACKUP_FILE"
  exit 0
fi

printf 'Import failed (exit %s).\n' "$STATUS" >&2
exit "$STATUS"
