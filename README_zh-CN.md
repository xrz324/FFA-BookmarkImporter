# FFA Bookmark Importer

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](https://www.gnu.org/licenses/gpl-3.0)

[English](README.md) | 简体中文

这是一个 KernelSU 模块，亦可作独立脚本使用，用于将 HTML 格式的书签文件导入 Android 版 Firefox 及其衍生版本的对应数据库。

## 使用方法

1. 默认书签文件来源 `/storage/emulated/0/Download/bookmarks.html`。
2. 在 KernelSU 管理器中找到本模块。
3. 点击 **Action**，并在操作控制台中查看执行结果。

默认模式会替换 Firefox 四个书签根目录下的全部内容。替换数据前会强制停止对应软件，并将操作前数据备份保存到：

`/data/adb/ffabi/places.sqlite.bak`

每次导入都会覆盖备份文件，只保留最近一份数据库备份。

## 配置

编辑 `/data/adb/ffabi/config.conf`，可设置：

- `PACKAGE`：目标 Firefox 包名，默认为 IronFox。
- `HTML_FILE`：源书签 HTML 文件路径。
- `MODE`：`replace` 或 `merge`。
- `DATABASE`：明确指定 `places.sqlite` 路径。
- `BACKUP_FILE`：明确指定数据库备份文件。
- `SQLITE3_BIN`：明确指定 `sqlite3` 可执行文件。

配置和备份升级模块时会被保留，新增设置将被补充。

## 卸载

卸载模块时会删除 `/data/adb/ffabi/`，包括配置和保留的备份。

## 要求

- KernelSU 及其衍生作品。
- 设备上存在可用的 `sqlite3` 命令。
- Firefox Places 数据库 schema 版本 20。

## 许可证

本项目基于 [GNU General Public License v3.0](LICENSE) 发布。
