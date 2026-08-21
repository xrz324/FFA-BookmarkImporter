#!/system/bin/sh

set -eu
umask 077

PROGRAM=${0##*/}
PACKAGE=org.ironfoxoss.ironfox
DATABASE=
OUTPUT=
MODE=replace
BACKUP_FILE=/data/adb/ffabi/places.sqlite.bak
HTML_FILE=/storage/emulated/0/Download/bookmark.html
HTML_SPECIFIED=0
QUIET=0
WORK_DIR=
STAGED_DB=
STAGED_BACKUP=
SQLITE3_BIN=${SQLITE3_BIN:-sqlite3}

usage() {
  cat <<EOF
Usage: $PROGRAM [options] [BOOKMARKS.html]

Import a Netscape/floccus bookmark export into IronFox for Android.

Options:
  --package NAME       Android package (default: org.ironfoxoss.ironfox)
  --database PATH      Source places.sqlite path
  --html PATH          Bookmark HTML path
  --output PATH        Write a new database instead of replacing the source
  --merge              Append imported items instead of replacing user roots
  --replace            Replace user-root contents (default)
  --backup-file PATH   Backup file (default: /data/adb/ffabi/places.sqlite.bak)
  --quiet              Suppress progress output
  -h, --help           Show this help

Without --database, the source database is:
  /data/user/0/PACKAGE/files/places.sqlite

Without BOOKMARKS.html, the input file is:
  /storage/emulated/0/Download/bookmarks.html

Examples:
  $PROGRAM
  $PROGRAM /data/local/tmp/floccus-export.html
  $PROGRAM --package org.ironfoxoss.ironfox.nightly --html bookmarks.html
  $PROGRAM --database places.sqlite --output imported.sqlite bookmarks.html
EOF
}

fail() {
  printf '%s: %s\n' "$PROGRAM" "$*" >&2
  exit 1
}

log() {
  [ "$QUIET" -eq 1 ] || printf '%s\n' "$*"
}

cleanup() {
  if [ -n "$STAGED_DB" ] && [ -f "$STAGED_DB" ]; then
    rm -f "$STAGED_DB"
  fi
  if [ -n "$STAGED_BACKUP" ] && [ -f "$STAGED_BACKUP" ]; then
    rm -f "$STAGED_BACKUP"
  fi
  if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then
    rm -rf "$WORK_DIR"
  fi
}

trap cleanup EXIT HUP INT TERM

while [ "$#" -gt 0 ]; do
  case $1 in
  --package)
    [ "$#" -ge 2 ] || fail "--package requires a value"
    PACKAGE=$2
    shift 2
    ;;
  --database)
    [ "$#" -ge 2 ] || fail "--database requires a value"
    DATABASE=$2
    shift 2
    ;;
  --html)
    [ "$#" -ge 2 ] || fail "--html requires a value"
    [ "$HTML_SPECIFIED" -eq 0 ] || fail "only one HTML file may be specified"
    HTML_FILE=$2
    HTML_SPECIFIED=1
    shift 2
    ;;
  --output)
    [ "$#" -ge 2 ] || fail "--output requires a value"
    OUTPUT=$2
    shift 2
    ;;
  --backup-file)
    [ "$#" -ge 2 ] || fail "--backup-file requires a value"
    BACKUP_FILE=$2
    shift 2
    ;;
  --merge)
    MODE=merge
    shift
    ;;
  --replace)
    MODE=replace
    shift
    ;;
  --quiet)
    QUIET=1
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  --)
    shift
    if [ "$#" -gt 0 ]; then
      [ "$HTML_SPECIFIED" -eq 0 ] || fail "only one HTML file may be specified"
      HTML_FILE=$1
      HTML_SPECIFIED=1
      shift
    fi
    break
    ;;
  -*)
    fail "unknown option: $1"
    ;;
  *)
    [ "$HTML_SPECIFIED" -eq 0 ] || fail "only one HTML file may be specified"
    HTML_FILE=$1
    HTML_SPECIFIED=1
    shift
    ;;
  esac
done

[ "$#" -eq 0 ] || fail "unexpected positional arguments"
[ -r "$HTML_FILE" ] || fail "cannot read HTML file: $HTML_FILE"

case $PACKAGE in
'' | *[!A-Za-z0-9._]*) fail "invalid Android package name: $PACKAGE" ;;
esac

if [ -z "$DATABASE" ]; then
  DATABASE=/data/user/0/$PACKAGE/files/places.sqlite
fi

[ -f "$DATABASE" ] || fail "database not found: $DATABASE"
[ -r "$DATABASE" ] || fail "database is not readable: $DATABASE"

for tool in awk mktemp cp rm mkdir stat dirname; do
  command -v "$tool" >/dev/null 2>&1 || fail "required command not found: $tool"
done
command -v "$SQLITE3_BIN" >/dev/null 2>&1 ||
  fail "sqlite3 not found (set SQLITE3_BIN to its absolute path)"

if [ -n "$OUTPUT" ]; then
  [ ! -e "$OUTPUT" ] || fail "output already exists: $OUTPUT"
fi

TMP_BASE=${TMPDIR:-/data/local/tmp}
if [ ! -d "$TMP_BASE" ] || [ ! -w "$TMP_BASE" ]; then
  TMP_BASE=/tmp
fi
[ -d "$TMP_BASE" ] && [ -w "$TMP_BASE" ] || fail "no writable temporary directory"

WORK_DIR=$(mktemp -d "$TMP_BASE/firefox-bookmarks.XXXXXX") || fail "cannot create temporary directory"
ITEMS_FILE=$WORK_DIR/items.tsv
PARSE_META=$WORK_DIR/parse.meta
WORK_DB=$WORK_DIR/places.sqlite

awk -v output="$ITEMS_FILE" -v meta="$PARSE_META" '
function trim(value) {
    sub(/^[[:space:]]+/, "", value)
    sub(/[[:space:]]+$/, "", value)
    return value
}

function utf8(code) {
    if (code < 0 || code > 1114111 || (code >= 55296 && code <= 57343)) {
        return ""
    }
    if (code < 128) {
        return sprintf("%c", code)
    }
    if (code < 2048) {
        return sprintf("%c%c", 192 + int(code / 64), 128 + (code % 64))
    }
    if (code < 65536) {
        return sprintf("%c%c%c", 224 + int(code / 4096),
                       128 + (int(code / 64) % 64), 128 + (code % 64))
    }
    return sprintf("%c%c%c%c", 240 + int(code / 262144),
                   128 + (int(code / 4096) % 64),
                   128 + (int(code / 64) % 64), 128 + (code % 64))
}

function hex_value(text,    i, digit, value, pos) {
    value = 0
    text = toupper(text)
    for (i = 1; i <= length(text); i++) {
        digit = substr(text, i, 1)
        pos = index("0123456789ABCDEF", digit)
        if (!pos) {
            return -1
        }
        value = value * 16 + pos - 1
    }
    return value
}

function decode_entities(value,    token, code, before, after) {
    while (match(value, /&#[0-9][0-9]*;/)) {
        token = substr(value, RSTART, RLENGTH)
        code = substr(token, 3, length(token) - 3) + 0
        before = substr(value, 1, RSTART - 1)
        after = substr(value, RSTART + RLENGTH)
        value = before utf8(code) after
    }
    while (match(value, /&#[xX][0-9A-Fa-f][0-9A-Fa-f]*;/)) {
        token = substr(value, RSTART, RLENGTH)
        code = hex_value(substr(token, 4, length(token) - 4))
        before = substr(value, 1, RSTART - 1)
        after = substr(value, RSTART + RLENGTH)
        value = before utf8(code) after
    }
    gsub(/&quot;/, sprintf("%c", 34), value)
    gsub(/&apos;/, sprintf("%c", 39), value)
    gsub(/&lt;/, "<", value)
    gsub(/&gt;/, ">", value)
    gsub(/&nbsp;/, " ", value)
    gsub(/&amp;/, sprintf("%c", 38), value)
    return value
}

function clean_field(value) {
    gsub(/\r/, "", value)
    gsub(/\t/, " ", value)
    return value
}

function reverse(value,    i, result) {
    result = ""
    for (i = length(value); i > 0; i--) {
        result = result substr(value, i, 1)
    }
    return result
}

function set_origin(url,    head, colon, prefix_end, remainder, cut, p, authority, at) {
    origin_prefix = ""
    origin_host = ""
    origin_rev_host = "."

    head = substr(url, 1, 64)
    colon = index(head, ":")
    if (colon) {
        prefix_end = colon
        if (substr(url, colon + 1, 2) == "//") {
            prefix_end += 2
        }
        origin_prefix = substr(url, 1, prefix_end)
        remainder = substr(url, prefix_end + 1)
    } else {
        remainder = url
    }

    cut = length(remainder) + 1
    p = index(remainder, "/")
    if (p && p < cut) cut = p
    p = index(remainder, "?")
    if (p && p < cut) cut = p
    p = index(remainder, "#")
    if (p && p < cut) cut = p
    authority = substr(remainder, 1, cut - 1)

    at = 0
    while ((p = index(substr(authority, at + 1), "@")) != 0) {
        at += p
    }
    origin_host = tolower(substr(authority, at + 1))
    origin_rev_host = reverse(origin_host) "."
}

function root_guid(title,    value) {
    value = tolower(trim(title))
    if (value == "bookmarks menu") return "menu________"
    if (value == "bookmarks bar" || value == "bookmarks toolbar") return "toolbar_____"
    if (value == "other bookmarks" || value == "unfiled bookmarks") return "unfiled_____"
    if (value == "mobile bookmarks") return "mobile______"
    return ""
}

function tag_text(line, lower, tag,    start, tag_end, close_at) {
    start = index(lower, "<" tag)
    if (!start) return ""
    tag_end = index(substr(line, start), ">")
    if (!tag_end) return ""
    tag_end += start - 1
    close_at = index(substr(lower, tag_end + 1), "</" tag)
    if (!close_at) return ""
    close_at += tag_end
    return decode_entities(substr(line, tag_end + 1, close_at - tag_end - 1))
}

function href_value(line, lower,    start, rest, quote, end_at) {
    start = index(lower, "href=")
    if (!start) return ""
    rest = substr(line, start + 5)
    quote = substr(rest, 1, 1)
    if (quote == sprintf("%c", 34) || quote == sprintf("%c", 39)) {
        rest = substr(rest, 2)
        end_at = index(rest, quote)
        if (!end_at) return ""
        return decode_entities(substr(rest, 1, end_at - 1))
    }
    end_at = match(rest, /[[:space:]>]/)
    if (!end_at) return decode_entities(rest)
    return decode_entities(substr(rest, 1, end_at - 1))
}

function next_position(root, parent,    key, position) {
    key = root SUBSEP parent
    position = child_count[key] + 0
    child_count[key] = position + 1
    return position
}

function emit_item(type, title, url, root, parent,    position) {
    sequence++
    position = next_position(root, parent)
    title = clean_field(title)
    url = clean_field(url)
    set_origin(url)
    print sequence, type, parent, position, root, title, url,
          clean_field(origin_prefix), clean_field(origin_host),
          clean_field(origin_rev_host) > output
    if (type == 1) bookmarks++
    else if (type == 2) folders++
    else separators++
    return sequence
}

BEGIN {
    OFS = "\t"
    printf "" > output
    close(output)
    depth = 0
    sequence = 0
    roots = 0
    unknown_roots = 0
    bookmarks = 0
    folders = 0
    separators = 0
    parse_errors = 0
}

{
    line = $0
    sub(/\r$/, "", line)
    lower = tolower(line)

    if (index(lower, "</dl") != 0) {
        if (depth <= 0) {
            parse_errors++
        } else {
            delete context_root[depth]
            delete context_parent[depth]
            depth--
        }
        pending_kind = ""
        next
    }

    if (index(lower, "<h3") != 0) {
        title = clean_field(tag_text(line, lower, "h3"))
        if (depth == 1) {
            pending_root = root_guid(title)
            if (pending_root == "") {
                unknown_roots++
                pending_kind = "unknown-root"
            } else {
                roots++
                pending_kind = "root"
            }
        } else if (depth > 1 && context_root[depth] != "") {
            pending_sequence = emit_item(2, title, "", context_root[depth],
                                         context_parent[depth])
            pending_root = context_root[depth]
            pending_kind = "folder"
        } else {
            parse_errors++
            pending_kind = "invalid"
        }
        next
    }

    if (index(lower, "<a ") != 0 || index(lower, "<a>") != 0) {
        if (depth <= 1 || context_root[depth] == "") {
            parse_errors++
            next
        }
        url = clean_field(href_value(line, lower))
        title = clean_field(tag_text(line, lower, "a"))
        if (url == "") {
            parse_errors++
            next
        }
        emit_item(1, title, url, context_root[depth], context_parent[depth])
        next
    }

    if (index(lower, "<hr") != 0) {
        if (depth <= 1 || context_root[depth] == "") {
            parse_errors++
            next
        }
        emit_item(3, "", "", context_root[depth], context_parent[depth])
        next
    }

    if (index(lower, "<dl") != 0) {
        depth++
        if (pending_kind == "root") {
            context_root[depth] = pending_root
            context_parent[depth] = 0
        } else if (pending_kind == "folder") {
            context_root[depth] = pending_root
            context_parent[depth] = pending_sequence
        } else if (pending_kind == "unknown-root") {
            context_root[depth] = ""
            context_parent[depth] = 0
        } else if (depth > 1) {
            parse_errors++
        }
        pending_kind = ""
        next
    }
}

END {
    if (depth != 0 || pending_kind != "") {
        parse_errors++
    }
    print "roots=" roots > meta
    print "unknown_roots=" unknown_roots >> meta
    print "items=" sequence >> meta
    print "bookmarks=" bookmarks >> meta
    print "folders=" folders >> meta
    print "separators=" separators >> meta
    print "errors=" parse_errors >> meta
}
' "$HTML_FILE" || fail "failed to parse bookmark HTML"

# The metadata file is generated by this script and contains only integers.
. "$PARSE_META"

[ "${roots:-0}" -gt 0 ] || fail "no recognized Firefox bookmark roots found in HTML"
[ "${unknown_roots:-0}" -eq 0 ] || fail "HTML contains $unknown_roots unrecognized top-level bookmark root(s)"
[ "${errors:-0}" -eq 0 ] || fail "HTML structure has $errors parse error(s)"

log "Parsed: $bookmarks bookmarks, $folders folders, $separators separators in $roots roots"

LIVE_ANDROID=0
case $DATABASE in
/data/user/* | /data/data/*) LIVE_ANDROID=1 ;;
esac

if [ "$LIVE_ANDROID" -eq 1 ] && [ -z "$OUTPUT" ]; then
  [ "$(id -u)" -eq 0 ] || fail "root is required to replace an Android app database"
  for tool in am id mv chown chmod; do
    command -v "$tool" >/dev/null 2>&1 || fail "required command not found: $tool"
  done
  log "Stopping $PACKAGE"
  am force-stop "$PACKAGE" || fail "failed to stop $PACKAGE"
  if command -v pidof >/dev/null 2>&1 && pidof "$PACKAGE" >/dev/null 2>&1; then
    fail "$PACKAGE is still running after force-stop"
  fi
fi

case $WORK_DB in
*'"'*) fail "temporary database path contains an unsupported quote" ;;
esac

"$SQLITE3_BIN" -batch -cmd ".timeout 5000" "$DATABASE" ".backup \"$WORK_DB\"" ||
  fail "failed to create a consistent database snapshot"

SCHEMA_VERSION=$("$SQLITE3_BIN" -batch "$WORK_DB" 'PRAGMA user_version;') ||
  fail "cannot read database schema version"
[ "$SCHEMA_VERSION" = 20 ] ||
  fail "unsupported places.sqlite schema version: $SCHEMA_VERSION (expected 20)"

[ "$("$SQLITE3_BIN" -batch "$WORK_DB" 'PRAGMA quick_check;')" = ok ] ||
  fail "source database failed PRAGMA quick_check"

case $ITEMS_FILE in
*'"'*) fail "temporary import path contains an unsupported quote" ;;
esac

"$SQLITE3_BIN" -batch "$WORK_DB" <<SQL
.bail on
PRAGMA foreign_keys = ON;
.output /dev/null
PRAGMA journal_mode = DELETE;
.output stdout

CREATE TEMP TABLE import_items(
    seq INTEGER PRIMARY KEY,
    type INTEGER NOT NULL,
    parent_seq INTEGER NOT NULL,
    position INTEGER NOT NULL,
    root_guid TEXT NOT NULL,
    title TEXT NOT NULL,
    url TEXT NOT NULL,
    origin_prefix TEXT NOT NULL,
    origin_host TEXT NOT NULL,
    origin_rev_host TEXT NOT NULL
);
.mode tabs
.import "$ITEMS_FILE" import_items

CREATE TEMP TABLE import_guard(value INTEGER CHECK(value = 0));
INSERT INTO import_guard
SELECT count(*) FROM import_items
WHERE type NOT IN (1, 2, 3)
   OR parent_seq < 0
   OR position < 0
   OR root_guid NOT IN ('menu________', 'toolbar_____', 'unfiled_____', 'mobile______')
   OR (type = 1 AND url = '')
   OR (type <> 1 AND url <> '');
INSERT INTO import_guard
SELECT count(*) FROM import_items AS child
WHERE child.parent_seq <> 0
  AND NOT EXISTS (
      SELECT 1 FROM import_items AS parent
      WHERE parent.seq = child.parent_seq
        AND parent.type = 2
        AND parent.seq < child.seq
        AND parent.root_guid = child.root_guid
  );
INSERT INTO import_guard
SELECT count(*) FROM (
    SELECT root_guid, parent_seq, count(*) AS item_count,
           min(position) AS min_position,
           max(position) AS max_position,
           count(DISTINCT position) AS distinct_positions
    FROM import_items
    GROUP BY root_guid, parent_seq
    HAVING min_position <> 0
        OR max_position <> item_count - 1
        OR distinct_positions <> item_count
);
INSERT INTO import_guard
SELECT 1
WHERE (SELECT count(*) FROM moz_bookmarks
       WHERE guid IN ('root________', 'menu________', 'toolbar_____',
                      'unfiled_____', 'mobile______')) <> 5;

CREATE TEMP TABLE url_hashes(
    url TEXT PRIMARY KEY,
    url_hash INTEGER NOT NULL
);

WITH RECURSIVE
unique_urls(url, hex_url) AS (
    SELECT DISTINCT url, hex(CAST(url AS BLOB))
    FROM import_items
    WHERE type = 1
),
hash_state(url, hex_url, pos, phase, byte_value,
           full_hash, prefix_hash, has_prefix, full_x, prefix_x) AS (
    SELECT url, hex_url, 1, 0, 0, 0, 0, 0, 0, 0
    FROM unique_urls
    UNION ALL
    SELECT
        url,
        hex_url,
        CASE WHEN phase = 1 THEN pos + 2 ELSE pos END,
        CASE phase WHEN 0 THEN 1 ELSE 0 END,
        CASE WHEN phase = 0 THEN
            ((instr('0123456789ABCDEF', substr(hex_url, pos, 1)) - 1) * 16) +
             (instr('0123456789ABCDEF', substr(hex_url, pos + 1, 1)) - 1)
            ELSE 0 END,
        CASE WHEN phase = 1 THEN
            (((full_x & 65535) * 31161 +
              (((((full_x >> 16) * 31161 +
                   (full_x & 65535) * 40503) & 65535) << 16))) & 4294967295)
            ELSE full_hash END,
        CASE
            WHEN phase = 1 AND has_prefix = 0
             AND pos <= 99 AND byte_value <> 58 THEN
                (((prefix_x & 65535) * 31161 +
                  (((((prefix_x >> 16) * 31161 +
                       (prefix_x & 65535) * 40503) & 65535) << 16))) & 4294967295)
            ELSE prefix_hash END,
        CASE
            WHEN phase = 1 AND has_prefix = 0
             AND pos <= 99 AND byte_value = 58 THEN 1
            ELSE has_prefix END,
        CASE WHEN phase = 0 THEN
            (((((full_hash << 5) | (full_hash >> 27)) & 4294967295) |
               (((instr('0123456789ABCDEF', substr(hex_url, pos, 1)) - 1) * 16) +
                (instr('0123456789ABCDEF', substr(hex_url, pos + 1, 1)) - 1))) -
             ((((full_hash << 5) | (full_hash >> 27)) & 4294967295) &
               (((instr('0123456789ABCDEF', substr(hex_url, pos, 1)) - 1) * 16) +
                (instr('0123456789ABCDEF', substr(hex_url, pos + 1, 1)) - 1))))
            ELSE 0 END,
        CASE WHEN phase = 0 THEN
            (((((prefix_hash << 5) | (prefix_hash >> 27)) & 4294967295) |
               (((instr('0123456789ABCDEF', substr(hex_url, pos, 1)) - 1) * 16) +
                (instr('0123456789ABCDEF', substr(hex_url, pos + 1, 1)) - 1))) -
             ((((prefix_hash << 5) | (prefix_hash >> 27)) & 4294967295) &
               (((instr('0123456789ABCDEF', substr(hex_url, pos, 1)) - 1) * 16) +
                (instr('0123456789ABCDEF', substr(hex_url, pos + 1, 1)) - 1))))
            ELSE 0 END
    FROM hash_state
    WHERE (phase = 0 AND pos <= min(length(hex_url), 3000)) OR phase = 1
)
INSERT INTO url_hashes(url, url_hash)
SELECT url,
       CASE WHEN has_prefix = 1
            THEN ((prefix_hash & 65535) << 32) + full_hash
            ELSE full_hash END
FROM hash_state
WHERE phase = 0 AND pos > min(length(hex_url), 3000);

BEGIN IMMEDIATE;

INSERT OR REPLACE INTO moz_bookmarks_deleted(guid, dateRemoved)
SELECT guid, CAST(strftime('%s', 'now') AS INTEGER) * 1000
FROM moz_bookmarks
WHERE '$MODE' = 'replace'
  AND guid NOT IN ('root________', 'menu________', 'toolbar_____',
                   'unfiled_____', 'mobile______')
  AND syncStatus = 2;

DELETE FROM moz_bookmarks
WHERE '$MODE' = 'replace'
  AND guid NOT IN ('root________', 'menu________', 'toolbar_____',
                   'unfiled_____', 'mobile______');

CREATE TEMP TABLE root_offsets(root_guid TEXT PRIMARY KEY, offset INTEGER NOT NULL);
INSERT INTO root_offsets(root_guid, offset)
SELECT roots.guid, COALESCE(max(children.position) + 1, 0)
FROM moz_bookmarks AS roots
LEFT JOIN moz_bookmarks AS children ON children.parent = roots.id
WHERE roots.guid IN ('menu________', 'toolbar_____', 'unfiled_____', 'mobile______')
GROUP BY roots.guid;

INSERT INTO moz_origins(prefix, host, rev_host, frecency)
SELECT DISTINCT origin_prefix, origin_host, origin_rev_host, 0
FROM import_items
WHERE type = 1
ON CONFLICT(prefix, host) DO NOTHING;

INSERT INTO moz_places(url, guid, url_hash, origin_id)
SELECT hashes.url,
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1),
       hashes.url_hash,
       origins.id
FROM url_hashes AS hashes
JOIN import_items AS item ON item.url = hashes.url AND item.type = 1
JOIN moz_origins AS origins
  ON origins.prefix = item.origin_prefix AND origins.host = item.origin_host
GROUP BY hashes.url
HAVING NOT EXISTS (
    SELECT 1 FROM moz_places AS existing
    WHERE existing.url_hash = hashes.url_hash AND existing.url = hashes.url
);

CREATE TEMP TABLE import_settings(base_id INTEGER NOT NULL, now_ms INTEGER NOT NULL);
INSERT INTO import_settings
SELECT COALESCE(max(id), 0), CAST(strftime('%s', 'now') AS INTEGER) * 1000
FROM moz_bookmarks;

INSERT INTO moz_bookmarks(
    id, fk, type, parent, position, title, dateAdded, lastModified,
    guid, syncStatus, syncChangeCounter
)
SELECT settings.base_id + item.seq,
       CASE WHEN item.type = 1 THEN (
           SELECT place.id FROM moz_places AS place
           JOIN url_hashes AS hash ON hash.url = item.url
           WHERE place.url_hash = hash.url_hash AND place.url = item.url
           ORDER BY place.id LIMIT 1
       ) ELSE NULL END,
       item.type,
       CASE WHEN item.parent_seq = 0 THEN root.id
            ELSE settings.base_id + item.parent_seq END,
       item.position + CASE WHEN item.parent_seq = 0 THEN offsets.offset ELSE 0 END,
       CASE WHEN item.type IN (1, 2) THEN substr(item.title, 1, 4096) ELSE NULL END,
       settings.now_ms,
       settings.now_ms,
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1) ||
       substr('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-',
              (random() & 63) + 1, 1),
       1,
       1 + CASE WHEN item.type = 2 THEN (
           SELECT count(*) FROM import_items AS child WHERE child.parent_seq = item.seq
       ) ELSE 0 END
FROM import_items AS item
CROSS JOIN import_settings AS settings
JOIN moz_bookmarks AS root ON root.guid = item.root_guid
JOIN root_offsets AS offsets ON offsets.root_guid = item.root_guid
ORDER BY item.seq;

UPDATE moz_bookmarks AS root
SET syncChangeCounter = syncChangeCounter + (
    SELECT count(*) FROM import_items AS item
    WHERE item.parent_seq = 0 AND item.root_guid = root.guid
)
WHERE root.guid IN ('menu________', 'toolbar_____', 'unfiled_____', 'mobile______');

UPDATE moz_places AS place
SET foreign_count =
    (SELECT count(*) FROM moz_bookmarks WHERE fk = place.id) +
    (SELECT count(*) FROM moz_bookmarks_synced WHERE placeId = place.id) +
    (SELECT count(*) FROM moz_keywords WHERE place_id = place.id) +
    (SELECT count(*) FROM moz_tags_relation WHERE place_id = place.id);

COMMIT;

INSERT INTO import_guard
SELECT count(*) FROM import_items AS item
WHERE NOT EXISTS (
    SELECT 1 FROM moz_bookmarks AS bookmark
    JOIN import_settings AS settings ON bookmark.id = settings.base_id + item.seq
    WHERE bookmark.type = item.type
);

INSERT INTO import_guard
SELECT count(*) FROM (
    SELECT parent, count(*) AS item_count, min(position) AS min_position,
           max(position) AS max_position, count(DISTINCT position) AS distinct_positions
    FROM moz_bookmarks
    GROUP BY parent
    HAVING parent IS NOT NULL
       AND (min_position <> 0
         OR max_position <> item_count - 1
         OR distinct_positions <> item_count)
);

INSERT INTO import_guard
SELECT count(*) FROM pragma_foreign_key_check;

PRAGMA optimize;
SQL

[ "$("$SQLITE3_BIN" -batch "$WORK_DB" 'PRAGMA integrity_check;')" = ok ] ||
  fail "imported database failed PRAGMA integrity_check"

IMPORTED_COUNTS=$("$SQLITE3_BIN" -batch -separator ' ' "$WORK_DB" \
  "SELECT coalesce(sum(type=1),0), coalesce(sum(type=2),0), coalesce(sum(type=3),0) FROM moz_bookmarks WHERE guid NOT IN ('root________','menu________','toolbar_____','unfiled_____','mobile______');")

if [ -n "$OUTPUT" ]; then
  OUTPUT_DIR=$(dirname "$OUTPUT")
  [ -d "$OUTPUT_DIR" ] || fail "output directory does not exist: $OUTPUT_DIR"
  command -v mv >/dev/null 2>&1 || fail "required command not found: mv"
  STAGED_DB=$OUTPUT.import.$$
  cp "$WORK_DB" "$STAGED_DB" || fail "failed to stage output database: $OUTPUT"
  mv "$STAGED_DB" "$OUTPUT" || fail "failed to write output database: $OUTPUT"
  STAGED_DB=
  log "Created $OUTPUT (total user items: $IMPORTED_COUNTS)"
  exit 0
fi

for tool in mv chown chmod; do
  command -v "$tool" >/dev/null 2>&1 || fail "required command not found: $tool"
done

DB_DIR=$(dirname "$DATABASE")
if [ -z "$BACKUP_FILE" ]; then
  BACKUP_FILE=/data/adb/ffabi/places.sqlite.bak
fi
BACKUP_PARENT=$(dirname "$BACKUP_FILE")
[ "$BACKUP_FILE" != "$DATABASE" ] ||
  fail "backup file must differ from the source database"
mkdir -p "$BACKUP_PARENT" || fail "cannot create backup directory: $BACKUP_PARENT"

STAGED_BACKUP=$BACKUP_FILE.new.$$
case $STAGED_BACKUP in
*'"'*) fail "backup path contains an unsupported quote" ;;
esac
"$SQLITE3_BIN" -batch -cmd ".timeout 5000" "$DATABASE" ".backup \"$STAGED_BACKUP\"" ||
  fail "failed to back up source database"
mv -f "$STAGED_BACKUP" "$BACKUP_FILE" ||
  fail "failed to install source database backup"
STAGED_BACKUP=

OWNER=$(stat -c '%u:%g' "$DATABASE") || fail "cannot read database owner"
MODE_BITS=$(stat -c '%a' "$DATABASE") || fail "cannot read database mode"
CONTEXT=
if command -v ls >/dev/null 2>&1; then
  CONTEXT=$(ls -Zd "$DATABASE" 2>/dev/null | awk '{print $1}' || true)
fi

STAGED_DB=$DB_DIR/.places.sqlite.import.$$
cp "$WORK_DB" "$STAGED_DB" || fail "failed to stage imported database"
chown "$OWNER" "$STAGED_DB" || fail "failed to restore database ownership"
chmod "$MODE_BITS" "$STAGED_DB" || fail "failed to restore database mode"

case $CONTEXT in
*:*)
  if command -v chcon >/dev/null 2>&1; then
    chcon "$CONTEXT" "$STAGED_DB" || fail "failed to restore SELinux context"
  elif command -v restorecon >/dev/null 2>&1; then
    restorecon -F "$STAGED_DB" || fail "failed to restore SELinux context"
  else
    fail "neither chcon nor restorecon is available to restore the SELinux context"
  fi
  ;;
esac

if command -v sync >/dev/null 2>&1; then
  sync
fi

rm -f "$DATABASE-wal" "$DATABASE-shm"
mv -f "$STAGED_DB" "$DATABASE" || fail "failed to replace source database"
STAGED_DB=

if command -v sync >/dev/null 2>&1; then
  sync
fi

log "Imported database installed: $DATABASE"
log "Backup retained at: $BACKUP_FILE"
log "Total user items: $IMPORTED_COUNTS"
