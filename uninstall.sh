#!/system/bin/sh

DATA_DIR=/data/adb/ffabi

if [ -d "$DATA_DIR" ]; then
  rm -rf "$DATA_DIR"
fi
