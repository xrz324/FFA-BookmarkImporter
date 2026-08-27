# FFA Bookmark Importer

English | [简体中文](README_zh-CN.md)

This is a KernelSU module that can also be used as a standalone script. It
imports bookmarks from an HTML file into the corresponding database of Firefox
for Android or one of its derivatives.

## Usage

1. The default bookmark source is
   `/storage/emulated/0/Download/bookmarks.html`.
2. Find the module in KernelSU Manager.
3. Tap **Action** and review the result shown in the action console.

The default mode replaces all items below the four Firefox bookmark roots.
Before replacing any data, the importer force-stops the target application and
saves a backup of the previous data to:

`/data/adb/ffabi/places.sqlite.bak`

Each import overwrites the backup file, so only the most recent database backup
is retained.

## Configuration

Edit `/data/adb/ffabi/config.conf` to configure:

- `PACKAGE`: target Firefox package name; defaults to IronFox.
- `HTML_FILE`: source bookmark HTML file path.
- `MODE`: `replace` or `merge`.
- `DATABASE`: explicit `places.sqlite` path.
- `BACKUP_FILE`: explicit database backup file.
- `SQLITE3_BIN`: explicit `sqlite3` executable path.

The configuration and backups are preserved during module upgrades. Newly
introduced settings are added automatically.

## Uninstall

Uninstalling the module removes `/data/adb/ffabi/`, including the
configuration and retained backups.

## Requirements

- KernelSU or one of its derivatives.
- A working `sqlite3` command on the device.
- Firefox Places database schema version 20.

## License

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](https://www.gnu.org/licenses/gpl-3.0)

This project is licensed under the [GNU General Public License v3.0](LICENSE).
