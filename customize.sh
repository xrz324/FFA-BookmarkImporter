#!/system/bin/sh

DATA_DIR=/data/adb/ffabi
CONFIG_FILE=$DATA_DIR/config.conf
CONFIG_BACKUP=$DATA_DIR/config.conf.bak
DATABASE_BACKUP=$DATA_DIR/places.sqlite.bak
DEFAULT_CONFIG=$MODPATH/config.default.conf

ui_print "- Installing FFA Bookmark Importer"
ui_print "- Default bookmark input: /storage/emulated/0/Download/bookmark.html"
ui_print "- Default target package: org.ironfoxoss.ironfox"
ui_print "- Config: $CONFIG_FILE"
ui_print "- Database backup: $DATABASE_BACKUP"
ui_print "- Config backup: $CONFIG_BACKUP"

mkdir -p "$DATA_DIR" ||
  abort "! Cannot create $DATA_DIR"

sh "$MODPATH/migrate-config.sh" \
  "$DEFAULT_CONFIG" "$CONFIG_FILE" "$CONFIG_BACKUP" ||
  abort "! Failed to initialize or migrate the configuration"

chown 0:0 "$DATA_DIR" "$CONFIG_FILE" ||
  abort "! Cannot set persistent data ownership"
chmod 0700 "$DATA_DIR" ||
  abort "! Cannot setup persistent data directories"
chmod 0600 "$CONFIG_FILE" ||
  abort "! Cannot setup $CONFIG_FILE"
if [ -f "$CONFIG_BACKUP" ]; then
  chown 0:0 "$CONFIG_BACKUP" ||
    abort "! Cannot set config backup ownership"
  chmod 0600 "$CONFIG_BACKUP" ||
    abort "! Cannot setup $CONFIG_BACKUP"
fi
if [ -f "$DATABASE_BACKUP" ]; then
  chown 0:0 "$DATABASE_BACKUP" ||
    abort "! Cannot set database backup ownership"
  chmod 0600 "$DATABASE_BACKUP" ||
    abort "! Cannot setup $DATABASE_BACKUP"
fi

set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/ffa-bookmark-importer.sh" 0 0 0755
set_perm "$MODPATH/migrate-config.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
set_perm "$MODPATH/customize.sh" 0 0 0755
set_perm "$MODPATH/module.prop" 0 0 0644
set_perm "$MODPATH/config.default.conf" 0 0 0644
