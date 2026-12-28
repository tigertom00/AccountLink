#!/usr/bin/env python3
"""AccountLink helper: shares addon data between the WoW accounts on this computer.

It reads each account's saved addon files and writes what the others are missing
into Data.lua in the AccountLink addon folder, which the game loads on every login
and /reload. Every addon's settings go into a second folder, AccountLink_Settings,
which the game only loads for /alink copy. The saved files themselves are never
changed. Nothing leaves this computer, unless you link a folder that another program
syncs: then the settings go there, for /alink copy on your other computers.

  account_link.py install          start with the computer, and start now
  account_link.py uninstall        undo that
  account_link.py                  update once
  account_link.py watch            keep updating until closed
  account_link.py status           show the accounts it found
  account_link.py ignore ACCOUNT   leave an account out ("include" brings it back)
  account_link.py link FOLDER [--name NAME]
                                   share settings with your other computers through a
                                   folder that syncs between them ("unlink" stops it).
                                   Also in the game: /alink computers

Needs Python 3.8 or later and nothing else.
"""
import argparse, hashlib, io, json, os, platform, re, shutil, struct, subprocess, sys, time, uuid, zipfile, zlib
from pathlib import Path

ADDON_DIR = Path(__file__).resolve().parent.parent       # .../Interface/AddOns/AccountLink
GAME = ADDON_DIR.parent.parent.parent                     # .../World of Warcraft/_forever_
WATCHED = ("Auctionator", "ForeverMail", "BagSync", "Syndicator", "InstanceTimer", "AccountLink")
PRICE_VERSION = 8          # Auctionator's VERSION_KEY_SERIALIZED
SYNDICATOR_VERSION = 2
PART_SIZE = 5000           # items per packed block
FOREVER = b"Forever "      # BagSync's realm names: "Forever PvE", ...
MAX_SETTINGS = 2000000     # bytes; more than this is data, not settings
# Shared by AccountLink already, or of no use to another account
NO_SETTINGS = {"Auctionator", "BagSync", "Syndicator", "ForeverMail", "AccountLink", "AccountLink_Settings", "!BugGrabber"}
POLL = 2.0                 # seconds between looks at the files
SERVICE = "account-link.service"


def state_dir():
    if os.name == "nt":
        base = Path(os.environ.get("LOCALAPPDATA") or Path.home() / "AppData/Local")
        return base / "AccountLink"
    return Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "account-link"


class Unexpected(Exception):
    """The data isn't what this program knows. That addon is left out."""


def log(msg):
    if sys.stdout:                       # there is none when started in the background on Windows
        print(msg, flush=True)
    try:
        path = state_dir() / "log.txt"
        path.parent.mkdir(parents=True, exist_ok=True)
        if path.exists() and path.stat().st_size > 200000:
            path.write_bytes(path.read_bytes()[-50000:])
        with open(path, "a", encoding="utf-8") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S  ") + msg + "\n")
    except OSError:
        pass


def text(name):
    return name.decode("utf-8", "replace")


# --------------------------------------------------------------------------
# Lua saved variables. Values keep their place in the file, so a character can be
# passed on as the exact text the game wrote.
# --------------------------------------------------------------------------
class Table:
    __slots__ = ("items",)

    def __init__(self):
        self.items = {}          # key -> (value, where the value starts, where it ends)

    def get(self, key, default=None):
        item = self.items.get(key)
        return item[0] if item else default

    def plain(self):
        return {k: v[0].plain() if isinstance(v[0], Table) else v[0] for k, v in self.items.items()}


SPACE = re.compile(rb"(?:\s+|--\[\[.*?\]\]|--[^\n]*)*", re.S)
STRING = re.compile(rb'"((?:[^"\\]|\\.)*)"', re.S)
NUMBER = re.compile(rb"-?(?:0x[0-9a-fA-F]+|(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)")
NAME = re.compile(rb"[A-Za-z_][A-Za-z0-9_]*")
ESCAPE = re.compile(rb"\\(\d{1,3}|.)", re.S)
ESCAPES = {b"n": b"\n", b"r": b"\r", b"t": b"\t", b"a": b"\a", b"b": b"\b", b"f": b"\f", b"v": b"\v"}
PLAIN = re.compile(rb'[^ !#-\[\]-~]')


def unescape(raw):
    if b"\\" not in raw:
        return raw
    return ESCAPE.sub(lambda m: bytes([int(m[1])]) if m[1].isdigit() else ESCAPES.get(m[1], m[1]), raw)


def quote(value):
    """As plain ASCII, so it doesn't matter how the game reads an addon's files."""
    return b'"' + PLAIN.sub(lambda m: b"\\%03d" % m[0][0], value) + b'"'


def skip(d, p):
    return SPACE.match(d, p).end()


def parse_value(d, p):
    c = d[p:p + 1]
    if c == b'"':
        m = STRING.match(d, p)
        if not m:
            raise Unexpected("unfinished text at byte %d" % p)
        return unescape(m[1]), m.end()
    if c == b"{":
        table, index = Table(), 1
        p = skip(d, p + 1)
        while d[p:p + 1] != b"}":
            if d[p:p + 1] == b"[":
                key, p = parse_value(d, skip(d, p + 1))
                p = skip(d, p)
                if d[p:p + 1] != b"]":
                    raise Unexpected("bad key at byte %d" % p)
                p = skip(d, p + 1)
                if d[p:p + 1] != b"=":
                    raise Unexpected("missing = at byte %d" % p)
                p = skip(d, p + 1)
            else:
                key, index = index, index + 1
            at = p
            value, p = parse_value(d, p)
            if key in table.items:
                raise Unexpected("%r is there twice" % key)
            table.items[key] = (value, at, p)
            p = skip(d, p)
            if d[p:p + 1] in (b",", b";"):
                p = skip(d, p + 1)
            elif d[p:p + 1] != b"}":
                raise Unexpected("cut off at byte %d" % p)
        return table, p + 1
    m = NUMBER.match(d, p)
    if m:
        text = m[0]
        return (int(text, 0) if re.fullmatch(rb"-?(0x[0-9a-fA-F]+|\d+)", text) and not re.match(rb"-?0\d", text)
                else float(text)), m.end()
    m = NAME.match(d, p)
    if m and m[0] in (b"true", b"false", b"nil"):
        return {b"true": True, b"false": False, b"nil": None}[m[0]], m.end()
    raise Unexpected("unknown value at byte %d" % p)


def parse_file(d):
    variables, p = {}, skip(d, 0)
    while p < len(d):
        m = NAME.match(d, p)
        if not m:
            raise Unexpected("unknown text at byte %d" % p)
        p = skip(d, m.end())
        if d[p:p + 1] != b"=":
            raise Unexpected("missing = at byte %d" % p)
        variables[m[0]], p = parse_value(d, skip(d, p + 1))
        p = skip(d, p)
    return variables


def lua(value):
    if isinstance(value, dict):
        return b"{" + b"".join(b"[" + lua(k) + b"]=" + lua(v) + b"," for k, v in value.items()) + b"}"
    if value is True or value is False:
        return b"true" if value else b"false"
    if isinstance(value, bytes):
        return quote(value)
    if isinstance(value, (int, float)):
        return repr(value).encode()
    raise Unexpected("can't write %r" % type(value))


def need(value, kind, what):
    if not isinstance(value, kind):
        raise Unexpected("no %s" % what)
    return value


# --------------------------------------------------------------------------
# CBOR, as far as Auctionator's prices use it. Texts are byte strings.
# --------------------------------------------------------------------------
def cbor_load(d):
    size = len(d)

    def read(p):
        if p >= size:
            raise Unexpected("price data is cut off")
        b = d[p]
        major, n = b >> 5, b & 31
        p += 1
        if major == 7:
            if n in (20, 21, 22):
                return {20: False, 21: True, 22: None}[n], p
            width, fmt = {25: (2, ">e"), 26: (4, ">f"), 27: (8, ">d")}.get(n, (0, None))
            if not fmt:
                raise Unexpected("unknown price data")
            return struct.unpack(fmt, d[p:p + width])[0], p + width
        if 24 <= n <= 27:
            width = 1 << (n - 24)
            n, p = int.from_bytes(d[p:p + width], "big"), p + width
        elif n > 27:
            raise Unexpected("unknown price data")
        if major == 0:
            return n, p
        if major == 1:
            return -1 - n, p
        if major == 2:
            if p + n > size:
                raise Unexpected("price data is cut off")
            return d[p:p + n], p + n
        if major == 4:
            out = []
            for _ in range(n):
                v, p = read(p)
                out.append(v)
            return out, p
        if major == 5:
            out = {}
            for _ in range(n):
                k, p = read(p)
                out[k], p = read(p)
            return out, p
        raise Unexpected("unknown price data")

    value, end = read(0)
    if end != size:
        raise Unexpected("extra bytes after the price data")
    return value


def cbor_head(major, n):
    if n < 24:
        return bytes([major << 5 | n])
    for code, width in ((24, 1), (25, 2), (26, 4), (27, 8)):
        if n < 1 << (8 * width):
            return bytes([major << 5 | code]) + n.to_bytes(width, "big")
    raise Unexpected("number too large")


def cbor_dump(value):
    out = []

    def write(v):
        if v is True or v is False or v is None:
            out.append({True: b"\xf5", False: b"\xf4", None: b"\xf6"}[v])
        elif isinstance(v, int):
            out.append(cbor_head(0, v) if v >= 0 else cbor_head(1, -1 - v))
        elif isinstance(v, float):
            out.append(b"\xfb" + struct.pack(">d", v))
        elif isinstance(v, bytes):
            out.append(cbor_head(2, len(v)) + v)
        elif isinstance(v, dict) and v:
            out.append(cbor_head(5, len(v)))
            for k, x in v.items():
                write(k)
                write(x)
        elif not v:
            out.append(b"\x80")      # Lua can't tell an empty list from an empty map; the game writes a list
        else:
            out.append(cbor_head(4, len(v)))
            for x in v:
                write(x)

    write(value)
    return b"".join(out)


# --------------------------------------------------------------------------
# Auctionator
# --------------------------------------------------------------------------
def days(item, field):
    value = item.get(field) or {}
    return need(value, dict, "price history")


def merge_item(newer, older):
    """Both accounts' view of one item. `newer` wins where the last scan was the same day."""
    out = dict(older)
    out.update(newer)
    high, low, available = {}, {}, dict(days(older, b"a"))
    for day, n in days(newer, b"a").items():
        available[day] = max(n, available.get(day, n))
    for item in (older, newer):
        h, l = days(item, b"h"), days(item, b"l")
        for day, price in h.items():
            high[day] = max(price, high.get(day, price))
            lowest = l.get(day, price)
            low[day] = min(lowest, low.get(day, lowest))
        for day, price in l.items():
            if day not in h:
                low[day] = min(price, low.get(day, price))
    out[b"h"] = high
    out[b"l"] = {day: price for day, price in low.items() if day not in high or price < high[day]}
    if b"a" in newer or b"a" in older:
        out[b"a"] = available

    def last(item):
        return max((int(d) for d in days(item, b"h")), default=-1)
    out[b"m"] = (older if last(older) > last(newer) else newer).get(b"m")
    return out


def same(a, b):
    """Equal, with an empty list and an empty map being the same thing."""
    if isinstance(a, dict) and isinstance(b, dict):
        return a.keys() == b.keys() and all(same(v, b[k]) for k, v in a.items())
    if isinstance(a, (dict, list)) and isinstance(b, (dict, list)) and not a and not b:
        return True
    return type(a) == type(b) and a == b


def load_prices(variables):
    """Every auction house this account has prices for: realm -> item -> data"""
    db = variables.get(b"AUCTIONATOR_PRICE_DATABASE")
    if db is None:
        return {}
    if need(db, Table, "price database").get(b"__dbversion") != PRICE_VERSION:
        raise Unexpected("new price format (version %r)" % db.get(b"__dbversion"))
    out = {}
    for name, entry in db.items.items():
        realm = entry[0]
        if not isinstance(realm, Table) or realm.get(b"serialized") is not True:
            continue                     # the version, or prices from an old Auctionator
        items, n = {}, 1
        while n in realm.items:
            items.update(need(cbor_load(need(realm.get(n), bytes, "price block")), dict, "price block"))
            n += 1
        out[name] = items
    return out


def changes(theirs, ours):
    """Their items that would change something on our side."""
    out = {}
    for key, value in theirs.items():
        if isinstance(value, dict):
            mine = ours.get(key)
            if not isinstance(mine, dict) or not same(merge_item(value, mine), mine):
                out[key] = value
    return out


def packed(items):
    items = list(items.items())
    parts = [quote(cbor_dump(dict(items[i:i + PART_SIZE]))) for i in range(0, len(items), PART_SIZE)]
    return b"{" + b",\n".join(parts) + b"}"


# --------------------------------------------------------------------------
# Accounts and their characters. The game keeps a folder per character,
# Account/<account>/<server>/First-Last, which tells who plays whom. That matters
# because an account's files also hold what AccountLink brought in from the others.
# --------------------------------------------------------------------------
class Account:
    def __init__(self, folder):
        self.name, self.saved = folder.name, folder / "SavedVariables"
        self.account, self.pc, self.saved_at, self.addons = folder.name, None, None, None    # see other_computers
        self.characters = {}             # First-Last -> folders, normally one
        for server in sorted(folder.iterdir()):
            if server.is_dir() and server.name != "SavedVariables":
                for character in sorted(server.iterdir()):
                    if character.is_dir():
                        self.characters.setdefault(character.name, []).append(character)

    def path(self, addon):
        return self.saved / (addon + ".lua")

    def signature(self, addon):
        try:
            st = self.path(addon).stat()
            return st.st_mtime_ns, st.st_size
        except FileNotFoundError:
            # The game renames the old file to .bak before it writes the new one
            return "saving" if self.path(addon).with_suffix(".lua.bak").exists() else None


def load_config():
    try:
        config = json.loads((state_dir() / "config.json").read_text("utf-8"))
        return config if isinstance(config, dict) else {}
    except (OSError, ValueError):
        return {}


def save_config(config):
    state_dir().mkdir(parents=True, exist_ok=True)
    write(state_dir() / "config.json", json.dumps(config, indent=1).encode("utf-8"))


def ignored():
    return set(load_config().get("ignore") or ())


def find_accounts(everything=False):
    return accounts_in(GAME / "WTF" / "Account", set() if everything else ignored())


def accounts_in(root, skip=()):
    found = []
    if root.is_dir():
        for folder in sorted(root.iterdir()):
            if (folder / "SavedVariables").is_dir() and folder.name not in skip:
                account = Account(folder)
                if account.characters:
                    found.append(account)
    return found


def owner(name, accounts):
    """The account that plays this character, or None if that isn't certain."""
    name = text(name)
    found = [a for a in accounts if name.replace(" ", "-") in a.characters]
    if not found and " " not in name:    # older versions of addons saved the first name only
        found = [a for a in accounts if any(c.split("-")[0] == name for c in a.characters)]
    return found[0] if len(found) == 1 else None


def ruleset(value):
    """One spelling for "Forever RP-PvP" (BagSync), "RPPvP" (Syndicator), "hardcore" (ForeverMail)"""
    if not isinstance(value, bytes) or not value:
        return None
    value = value.lower().replace(b"forever ", b"").replace(b"-", b"").replace(b" ", b"")
    return {b"hardcore": b"hc"}.get(value, value)


# --------------------------------------------------------------------------
# What one account has to offer the others
# --------------------------------------------------------------------------
class Saved:
    """One account's file of one addon. No file or no data means the addon isn't used."""

    def __init__(self, account, addon):
        self.data, self.vars = b"", {}
        if account.path(addon).exists():
            self.data = account.path(addon).read_bytes()
            self.vars = parse_file(self.data)

    def slice(self, entry):
        return self.data[entry[1]:entry[2]]


def bagsync_units(account, saved, accounts):
    db = saved.vars.get(b"BagSyncDB")
    if db is None:
        return {}
    out = {}
    for realm, entry in need(db, Table, "BagSync data").items.items():
        if isinstance(realm, bytes) and realm.startswith(FOREVER) and isinstance(entry[0], Table):
            units = {name: unit for name, unit in entry[0].items.items()
                     if isinstance(name, bytes) and isinstance(unit[0], Table)
                     and "\u00a9".encode() not in name and owner(name, accounts) is account}
            if units:
                out[realm] = units
    # A bare first name is old data once the character is there under the full name
    full = {name.split(b" ")[0] for units in out.values() for name in units if b" " in name}
    for units in out.values():
        for name in [n for n in units if n in full]:
            del units[name]
    return {realm: units for realm, units in out.items() if units}


def syndicator_characters(account, saved, accounts):
    data = saved.vars.get(b"SYNDICATOR_DATA")
    if data is None:
        return {}
    if need(data, Table, "Syndicator data").get(b"Version") != SYNDICATOR_VERSION:
        raise Unexpected("new format (version %r)" % data.get(b"Version"))
    out = {}
    for key, entry in need(data.get(b"Characters"), Table, "characters").items.items():
        details = need(need(entry[0], Table, "character").get(b"details"), Table, "character details")
        name, realm = details.get(b"character"), details.get(b"realmNormalized")
        # Characters from the beta have no realm, or one called ClassicBeta...
        if isinstance(name, bytes) and realm and not realm.startswith(b"ClassicBeta") \
                and owner(name, accounts) is account:
            out[key] = entry
    return out


def mail_characters(account, saved, accounts):
    db = saved.vars.get(b"ForeverMailDB")
    profile = db.get(b"profile") if isinstance(db, Table) else None
    if not isinstance(profile, Table):
        return {}

    def plain(key):
        value = profile.get(key)
        return value.plain() if isinstance(value, Table) else {}
    info, names = plain(b"knownCharacterInfo"), set(plain(b"knownCharacters"))
    for group in plain(b"knownCharactersByRuleset").values():
        names.update(group or {})
    return {n: info.get(n) or {} for n in names if isinstance(n, bytes) and owner(n, accounts) is account}


def instance_data(account, saved, accounts):
    """InstanceTimer's runs, characters and weekly quest. It never saves another account's."""
    db = saved.vars.get(b"InstanceTimerDB")
    if db is None:
        return {}
    items = need(db, Table, "InstanceTimer data").items
    return {key: items[key] for key in (b"chars", b"runs", b"weekly")
            if key in items and isinstance(items[key][0], Table)}


NOTED = (b"cooldowns", b"rested")


def noted_data(account, saved, accounts):
    """What AccountLink noted for this account's own characters: profession cooldowns and rested XP"""
    db, out = saved.vars.get(b"AccountLinkDB"), {}
    for key in NOTED:
        found = db.get(key) if isinstance(db, Table) else None
        out[key] = {name: entry for name, entry in found.items.items()
                    if isinstance(name, bytes) and isinstance(entry[0], Table) and text(name) in account.characters} \
            if isinstance(found, Table) else {}
    return out


def last_scan(saved):
    db = saved.vars.get(b"AccountLinkDB")
    value = db.get(b"scanned") if isinstance(db, Table) else 0
    return int(value) if isinstance(value, (int, float)) else 0


def table(entries):
    return b"{\n" + b"".join(b"[" + quote(k) + b"] = " + v + b",\n" for k, v in entries) + b"}"


READERS = {
    "Auctionator": lambda account, saved, accounts: load_prices(saved.vars),
    "BagSync": bagsync_units, "Syndicator": syndicator_characters, "ForeverMail": mail_characters,
    "InstanceTimer": instance_data, "AccountLink": noted_data,
}


def build(accounts):
    """The contents of Data.lua, what to say about it, and the problems"""
    saved, offers, errors = {}, {}, {}
    for account in accounts:
        for addon in WATCHED:
            try:
                saved[account, addon] = Saved(account, addon)
                if addon in READERS:
                    offers[account, addon] = READERS[addon](account, saved[account, addon], accounts)
            except (Unexpected, OSError, RecursionError, AttributeError, TypeError, ValueError) as e:
                errors[addon] = "%s: %s" % (account.name, e)
    scans = {a: last_scan(saved[a, "AccountLink"]) if (a, "AccountLink") in saved else 0 for a in accounts}

    blocks, notes = [], []
    for target in accounts:
        others = sorted((a for a in accounts if a is not target), key=lambda a: scans[a])
        stamps = [s[0] for a in others for s in (a.signature(x) for x in WATCHED) if isinstance(s, tuple)]
        fields = [
            (b"accounts", b"%d" % len(others)), (b"saved", b"%d" % (max(stamps, default=0) // 10 ** 9)),
            (b"scanned", b"%d" % max((scans[a] for a in others), default=0)),
            (b"mine", table((c.encode("utf-8"), b"true") for c in sorted(target.characters))),
        ]
        note = []
        if "Auctionator" not in errors:
            realms, count = {}, 0
            for other in others:         # the last one to scan has the final word
                for realm, items in offers[other, "Auctionator"].items():
                    known = realms.setdefault(realm, {})
                    for key, value in items.items():
                        old = known.get(key)
                        known[key] = merge_item(value, old) if isinstance(value, dict) and isinstance(old, dict) else value
            out = []
            for realm, items in sorted(realms.items()):
                new = changes(items, offers[target, "Auctionator"].get(realm, {}))
                count += len(new)
                if new:
                    out.append((realm, packed(new)))
            fields.append((b"prices", table(out)))
            note.append("%d prices" % count)
        rulesets = {}
        if "Syndicator" not in errors:
            out = []
            for other in others:
                for key, entry in sorted(offers[other, "Syndicator"].items()):
                    out.append((key, saved[other, "Syndicator"].slice(entry)))
                    details = entry[0].get(b"details")
                    rulesets[details.get(b"character")] = ruleset(details.get(b"realmNormalized"))
            fields.append((b"syndicator", table(out)))
            note.append("%d characters for Baganator" % len(out))
        if "BagSync" not in errors:
            realms, count = {}, 0
            for other in others:
                for realm, units in offers[other, "BagSync"].items():
                    for name, entry in sorted(units.items()):
                        realms.setdefault(realm, []).append((name, saved[other, "BagSync"].slice(entry)))
                        rulesets[name] = ruleset(realm)
                        count += 1
            fields.append((b"bagsync", table((r, table(u)) for r, u in sorted(realms.items()))))
            note.append("%d for BagSync" % count)
        if "ForeverMail" not in errors:
            out = []
            for other in others:
                for name, info in sorted(offers[other, "ForeverMail"].items()):
                    entry = {k: v for k, v in info.items() if k in (b"level", b"className", b"classFile", b"classID", b"faction")}
                    where = rulesets.get(name) or ruleset(info.get(b"rulesetKey"))
                    out.append((name, lua({b"ruleset": where, b"info": entry} if where else {b"info": entry})))
            fields.append((b"mail", table(out)))
            note.append("%d for ForeverMail" % len(out))
        if "InstanceTimer" not in errors:
            out, count = [], 0
            for other in others:
                found = offers[other, "InstanceTimer"]
                if found:
                    out.append((other.name.encode("utf-8"), table(
                        (key, saved[other, "InstanceTimer"].slice(entry)) for key, entry in sorted(found.items()))))
                    count += len(found[b"runs"][0].items) if b"runs" in found else 0
            fields.append((b"instances", table(out)))
            note.append("%d runs for InstanceTimer" % count)
        if "AccountLink" not in errors:
            for key in NOTED:
                out, count = [], 0
                for other in others:
                    found = offers[other, "AccountLink"][key]
                    if found:
                        out.append((other.name.encode("utf-8"), table(
                            (name, saved[other, "AccountLink"].slice(entry)) for name, entry in sorted(found.items()))))
                        count += len(found)
                fields.append((key, table(out)))
                note.append("%s of %d characters" % ("rested XP" if key == b"rested" else text(key), count))
        blocks.append((target.name.encode("utf-8"), table(fields)))
        notes.append("%s gets %s" % (target.name, ", ".join(note)))

    body = table(blocks)
    parse_value(body, 0)                 # the game has to be able to read this
    return b"-- Written by account_link.py. Holds your characters and items: don't share it.\n" \
           b"local _, ns = ...\nns.data = " + body + b"\n", notes, errors


# --------------------------------------------------------------------------
# Settings of every other addon, for /alink copy. Passed on as they are, without
# knowing what they mean.
# --------------------------------------------------------------------------
TOC_LINE = re.compile(r"^##\s*(SavedVariables|SavedVariablesPerCharacter|Group)\s*:\s*(.*?)\s*$", re.M | re.I)
TOKEN = re.compile(rb'"(?:[^"\\]|\\.)*"|[{}#]|--\[\[.*?\]\]|--[^\n]*|\n(?=[A-Za-z_][A-Za-z0-9_]* = )|"', re.S)
ASSIGN = re.compile(rb"([A-Za-z_][A-Za-z0-9_]*) = ")
NOT_ASCII = re.compile(rb"[^\t\r\n -~]")


def top_level(data):
    """The variables in a saved file as name -> text. Quicker than reading every value."""
    data = b"\n" + data
    depth, starts = 0, []
    for m in TOKEN.finditer(data):
        c = m[0][:1]
        if c == b"{":
            depth += 1
        elif c == b"}":
            depth -= 1
        elif c == b"\n" and depth == 0:
            starts.append(m.end())
        elif m[0] in (b'"', b"#"):       # a text without an end, or a number like 1.#INF
            raise Unexpected("not readable")
    if depth:
        raise Unexpected("cut off")
    out = {}
    for start, end in zip(starts, starts[1:] + [len(data)]):
        m = ASSIGN.match(data, start)
        out[m[1]] = data[m.end():end].strip()
    return out


def digest(variables):
    """The same for the same settings, whatever order the game wrote them in"""
    h = hashlib.md5()
    for name, value in sorted(variables.items()):
        lines = (line.split(b", -- [")[0].strip().rstrip(b",") for line in value.split(b"\n"))
        h.update(name + b"=" + b"\n".join(sorted(lines)) + b"\0")
    return h.hexdigest()[:12].encode()


INFO_LINE = re.compile(r"^##\s*(Title|Version|X-Curse-Project-ID|X-Wago-ID|X-WoWI-ID|X-Website|Interface)\s*:\s*(.*?)\s*$", re.M | re.I)
MARKUP = re.compile(r"\|c[0-9a-fA-F]{8}|\|cn[^:|]*:|\|[TAH].*?\|[tah]|\|[rn]")
LINK = re.compile(r"https?://[\w.-]+(:\d+)?(/[\w./?=&%#~+:@,-]*)?", re.A)


def tocs(folder):
    """Its description files: some have one for each version of the game"""
    return [toc.read_text("utf-8", "replace") for toc in sorted(folder.glob("*.toc"))]


def installed_addons():
    """Folder -> (group, account-wide variables, per-character variables)"""
    out = {}
    for folder in sorted(ADDON_DIR.parent.iterdir()):
        if folder.name in NO_SETTINGS or folder.name.startswith("Blizzard_") or not folder.is_dir():
            continue
        group, names = folder.name, {"savedvariables": set(), "savedvariablespercharacter": set()}
        for toc in tocs(folder):
            for key, value in TOC_LINE.findall(toc):
                if key.lower() == "group":
                    group = value
                else:
                    names[key.lower()].update(v for v in re.split(r"[,\s]+", value) if v)
        out[folder.name] = (group, names["savedvariables"], names["savedvariablespercharacter"])
    return out


def link_to(info):
    """Where an addon can be downloaded, or nothing if it doesn't say"""
    curse, wago, wowi = (info.get(k, "") for k in ("x-curse-project-id", "x-wago-id", "x-wowi-id"))
    if re.fullmatch(r"[\w-]+", curse, re.A):
        return "https://www.curseforge.com/" + ("projects/" if curse.isdigit() else "wow/addons/") + curse
    if re.fullmatch(r"\w+", wago, re.A):
        return "https://addons.wago.io/addons/" + wago
    if re.fullmatch(r"\d+", wowi, re.A):
        return "https://www.wowinterface.com/downloads/info" + wowi
    return info.get("x-website", "")


def addon_list():
    """The addons the game sees here: folder -> title, version, link"""
    out = {}
    for folder in sorted(ADDON_DIR.parent.iterdir()):
        if folder.name in ("AccountLink", "AccountLink_Settings") or folder.name.startswith("Blizzard_") or not folder.is_dir():
            continue
        # The game only looks at files that are called like the folder
        files = [t for t in sorted(folder.glob("*.toc")) if re.fullmatch(re.escape(folder.name) + r"([-_]\w+)?", t.stem, re.I)]
        found = [{k.lower(): v for k, v in reversed(INFO_LINE.findall(t.read_text("utf-8", "replace")))} for t in files]
        if found:
            info = max(found, key=lambda i: re.search(r"\b16\d{3}\b", i.get("interface", "")) is not None)   # Forever's
            out[folder.name] = {"title": info.get("title") or folder.name, "version": info.get("version", ""), "url": link_to(info)}
    return clean_addons(out)


def clean_addons(addons):
    """Only short, plain texts and web addresses, as they can come from another computer"""
    def plain(value, longest):
        value = MARKUP.sub("", value) if isinstance(value, str) else ""
        return "".join(c for c in value if c.isprintable() and c != "|").strip()[:longest]
    out = {}
    for folder, info in list(addons.items())[:5000]:
        if isinstance(info, dict) and len(folder) <= 100 and not BAD_IN_PATH.search(folder) and "/" not in folder and folder.isprintable():
            url = info.get("url")
            out[folder] = {"title": plain(info.get("title"), 80) or folder, "version": plain(info.get("version"), 30),
                           "url": url if isinstance(url, str) and len(url) <= 200 and LINK.fullmatch(url) else ""}
    return out


def addon_states(folder, addons):
    """Which ones a character has on (True) and off. The game's list also has some that were removed
    long ago, and lacks others that are installed: nothing is said about those. None without a list."""
    try:
        lines = (folder / "AddOns.txt").read_text("utf-8", "replace").splitlines()
    except OSError:
        return None
    states = dict(line.rsplit(": ", 1) for line in lines if ": " in line)
    return {name: states[name].strip() == "enabled" for name in sorted(addons) if name in states}


def settings_file(path):
    """{ digest, function that returns the variables }, or None"""
    try:
        size = path.stat().st_size
        if size > MAX_SETTINGS:
            return None
        variables = {k: v for k, v in top_level(path.read_bytes()).items() if v != b"nil"}
    except FileNotFoundError:
        return None
    if not variables:
        return None
    body = b",\n".join(b'["%s"] = ' % name + NOT_ASCII.sub(lambda m: b"\\%03d" % m[0][0], value)
                       for name, value in sorted(variables.items()))
    return b'{ "%s", function() return {\n' % digest(variables) + body + b"\n} end }"


# --------------------------------------------------------------------------
# The game's own settings that differ per account: key bindings, macros, options,
# chat windows and Edit Mode layouts. Graphics and sound are in Config.wtf, which all accounts share.
# --------------------------------------------------------------------------
MACRO = re.compile(rb'^VER \d+ [0-9A-Fa-f]+ "(.*?)" "([^"\r\n]*)"\r?\n(.*?)^END\r?$', re.S | re.M)
OPTION = re.compile(rb'^SET (\w+) "(.*)"\r?$', re.M)
# What you last looked at, closed or tracked, rather than a setting; and the permission for
# scripts in macros, which everybody should give themselves
NOT_AN_OPTION = re.compile(rb"^(last|closed|num[A-Z]|tracked|hardTracked|flagged|cameraSaved|minimapTrack|minimapShape|petJournal|toyBox|EJ"
                           rb"|lfg|playerIdentity|playerColor|questLogOpen|showCreateCharacter|perks|AllowDangerousScripts)|ollapsed|Pending")


CHAT_WINDOW = re.compile(rb"^WINDOW (\d+)\r?\n(.*?)^MESSAGES\r?\n(.*?)^END\r?$", re.S | re.M)


def chat_windows(data):
    """Each window's number, name, look, place and kinds of messages, in the order Game.lua has them.
    The channels are left out: which ones there are depends on the character."""
    out = []
    for number, head, messages in CHAT_WINDOW.findall(data):
        get = dict((line.split(None, 1) + [b""])[:2] for line in head.splitlines() if line.strip())
        color, place, size = (get.get(k, b"").split() for k in (b"COLOR", b"POSITION", b"DIMENSIONS"))
        if len(color) != 4:
            continue
        place, size = place if len(place) == 3 else [b""] * 3, size if len(size) == 2 else [b""] * 2
        out.append((number, get.get(b"NAME", b""), get.get(b"SIZE", b""), *color,
                    *(get.get(k, b"0") for k in (b"SHOWN", b"LOCKED", b"DOCKED", b"UNINTERACTABLE")),
                    *place, *size, b" ".join(sorted(messages.split()))))
    return out


# Where a layout starts: version, number of systems, then the first system
LAYOUT = re.compile(rb"(?<= )\d+ \d+ 0 0 [01] \d \d [A-Za-z]")


def edit_mode_layouts(data):
    """The account's layouts as (name, text), the text being what Edit Mode's own Export gives.
    In the file each has the length of its name and the name in front of it."""
    data, found = data.rstrip(b"\0\r\n "), []
    for m in LAYOUT.finditer(data):
        head = data[:m.start() - 1]
        for n in range(1, min(200, len(head))):
            name = head[-n:]
            before, _, length = head[:-n - 1].rpartition(b" ")
            if head[-n - 1:-n] != b" " or length not in (b"%d" % n, b"%d" % len(name.decode("utf-8", "replace"))):
                continue
            # Not a number in the name itself: this comes after the account's settings or another layout
            parts = before.split()
            if b"#" in parts[-1] if found else len(parts) > 1 and parts[1].isdigit() and len(parts) == 2 + int(parts[1]):
                found.append((len(before), m.start(), name))
                break
    ends = [start for start, _, _ in found[1:]] + [len(data)]
    return [(name, data[start:end].strip()) for (_, start, name), end in zip(found, ends)]


def active_layout(data):
    """Its place in the game's list, which starts with the built-in ones. After the version there's
    one for each specialization, -1 if never chosen."""
    parts = data.split()
    return [(parts[1],)] if len(parts) > 1 and parts[1].isdigit() else []


def lua_list(items):
    return b"{" + b", ".join(b"{" + b", ".join(quote(v) for v in item) + b"}" for item in items) + b"}"


def game_settings(folder):
    """Piece -> { digest, list }, from an account's folder or one of its characters'"""
    def read(name):
        try:
            return (folder / name).read_bytes()
        except OSError:
            return b""
    lines = [line.split(None, 2) for line in read("bindings-cache.wtf").splitlines()]
    macros = [(name, icon, re.sub(rb"\r?\n", b"\n", body).strip(b"\n")) for name, icon, body in MACRO.findall(read("macros-cache.txt"))]
    pieces = {
        b"bindings": [tuple(line) for line in lines if len(line) == 3 and line[0] in (b"bind", b"modifiedclick")],
        b"macros": macros,
        b"options": [(n, v) for n, v in OPTION.findall(read("config-cache.wtf"))
                     if not NOT_AN_OPTION.search(n) and not v.startswith(b"v21")],
        b"layouts": edit_mode_layouts(read("edit-mode-cache-account.txt")),
        b"layout": active_layout(read("edit-mode-cache-character.txt")),
        b"chat": chat_windows(read("chat-cache.txt")),
    }
    out = []
    for name, items in pieces.items():
        if items:
            mark = hashlib.md5(repr(sorted(items)).encode()).hexdigest()[:12].encode()
            out.append((name, b"{" + quote(mark) + b", " + lua_list(items) + b"}"))
    return table(out)


def last_saved(account):
    if account.saved_at is not None:
        return account.saved_at
    stamps = [s[0] for s in (account.signature(a) for a in WATCHED) if isinstance(s, tuple)]
    return max(stamps, default=0) // 10 ** 9


def lua_text(value):
    return quote(value.encode("utf-8", "replace"))


def about_addons(accounts):
    """Which addons there are on each computer, "" being this one, and which each character has on and off"""
    computers, used = {"": addon_list()}, []
    for account in accounts:
        addons = computers.setdefault(account.pc or "", account.addons)
        known = [(c, addon_states(folders[0], addons)) for c, folders in sorted(account.characters.items()) if len(folders) == 1]
        used.append((account.name.encode("utf-8"), table(
            (c.encode("utf-8"), lua({n.encode("utf-8"): is_on for n, is_on in states.items()})) for c, states in known if states is not None)))
    listed = [(pc.encode("utf-8"), table((folder.encode("utf-8"), lua(
        {k.encode(): info[k].encode("utf-8", "replace") for k in ("title", "version", "url")})) for folder, info in sorted(addons.items())))
        for pc, addons in sorted(computers.items())]
    return table(listed), table(used)


def about_this_computer(problem):
    config = load_config()
    fields = [(b"name", lua_text(this_computer()[0])), (b"asked", b"%d" % (config.get("asked") or 0)),
              (b"own", lua_text(str(shared_folders()[0])))]
    if linked():
        fields.append((b"folder", lua_text(str(linked()))))
    if config.get("problem") or problem:
        fields.append((b"problem", lua_text(config.get("problem") or problem)))
    return table(fields)


def build_settings(accounts, problem=None):
    problems = []

    def read(path):
        try:
            return settings_file(path)
        except (Unexpected, OSError) as e:
            problems.append("%s: %s" % (path, e))

    groups = {}
    for folder, (group, shared_names, own_names) in installed_addons().items():
        shared, own = [], []
        for account in accounts:
            text_ = read(account.saved / (folder + ".lua"))
            if text_:
                shared.append((account.name.encode("utf-8"), text_))
            characters = []
            for character, folders in sorted(account.characters.items()):
                if len(folders) == 1:
                    text_ = read(folders[0] / "SavedVariables" / (folder + ".lua"))
                    if text_:
                        characters.append((character.encode("utf-8"), text_))
            if characters:
                own.append((account.name.encode("utf-8"), table(characters)))
        if shared or own:
            names = [b"{" + b", ".join(quote(n.encode()) for n in sorted(v)) + b"}" for v in (shared_names, own_names)]
            groups.setdefault(group, []).append(table([
                (b"folder", quote(folder.encode("utf-8"))), (b"names", names[0]), (b"ownNames", names[1]),
                (b"shared", table(shared)), (b"own", table(own))]))
    listed = []
    for account in accounts:
        names = b", ".join(quote(c.encode("utf-8")) for c in sorted(account.characters))
        fields = [(b"saved", b"%d" % last_saved(account)), (b"characters", b"{" + names + b"}")]
        if account.pc:
            fields += [(b"account", quote(account.account.encode("utf-8"))), (b"pc", quote(account.pc.encode("utf-8")))]
        listed.append((account.name.encode("utf-8"), table(fields)))
    game = []
    for account in accounts:
        own = [(c.encode("utf-8"), game_settings(folders[0])) for c, folders in sorted(account.characters.items()) if len(folders) == 1]
        game.append((account.name.encode("utf-8"), table([
            (b"shared", game_settings(account.saved.parent)), (b"own", table(own))])))
    body = table([
        (b"accounts", table(listed)), (b"game", table(game)),
        (b"addons", table((g.encode("utf-8"), b"{" + b", ".join(parts) + b"}") for g, parts in sorted(groups.items()))),
        (b"computer", about_this_computer(problem)), *zip((b"computers", b"used"), about_addons(accounts))])
    return b"-- Written by account_link.py. Holds your addons' saved data: don't share it.\n" \
           b"AccountLinkSettings = " + body + b"\n", len(groups), problems


def settings_toc():
    toc = (ADDON_DIR / "AccountLink.toc").read_text("utf-8")
    interface = re.search(r"^## Interface:.*$", toc, re.M)[0]
    return (interface + "\n## Title: AccountLink settings data\n## Notes: Written by the AccountLink helper, for /alink copy\n"
            "## LoadOnDemand: 1\n## Dependencies: AccountLink\n\nSettings.lua\n").encode("utf-8")


def update_settings(accounts, problem=None):
    folder = ADDON_DIR.parent / "AccountLink_Settings"
    folder.mkdir(exist_ok=True)
    data, count, problems = build_settings(accounts, problem)
    write(folder / "AccountLink_Settings.toc", settings_toc())
    if write(folder / "Settings.lua", data):
        log("Settings of %d addons are ready for /alink copy" % count)
    for problem in problems:
        log("Settings left out. %s" % problem)


# --------------------------------------------------------------------------
# Between computers. Each one keeps a zip with its settings in a folder that something
# else syncs, such as Nextcloud or Syncthing, and reads those of the others. What comes
# in ends up in a file the game runs, so only plain data gets through.
# There's always a folder next to this addon, for files that are copied by hand.
# --------------------------------------------------------------------------
SUFFIX = ".accountlink.zip"
SHARE_VERSION = 2
MAX_UNPACKED = 200000000   # bytes
GAME_FILES = {"bindings-cache.wtf", "macros-cache.txt", "config-cache.wtf", "chat-cache.txt",
              "edit-mode-cache-account.txt", "edit-mode-cache-character.txt", "AddOns.txt"}
PC_NAME = re.compile(r"\w[\w .-]{0,38}\w|\w")
BAD_IN_PATH = re.compile(r'[\x00-\x1f<>:"\\|?*]|[. ]$')
COMMENT = re.compile(rb'("(?:[^"\\]|\\.)*")|--\[\[.*?\]\]|--[^\n]*', re.S)
RAW_NEWLINE = re.compile(rb'"(?:[^"\\\r\n]|\\.)*[\r\n]', re.S)
UNREADABLE = (Unexpected, OSError, zipfile.BadZipFile, zlib.error, EOFError, KeyError, ValueError, TypeError,
              AttributeError, RuntimeError)          # the last one includes a password and too deep a table


def this_computer():
    """Its name and id, chosen the first time"""
    config = load_config()
    if not (config.get("name") and config.get("id")):
        config.setdefault("id", uuid.uuid4().hex)
        name = re.sub(r"[^\w-]", "", platform.node().split(".")[0])[:40]
        config["name"] = config.get("name") or (name if PC_NAME.fullmatch(name) else "computer")
        save_config(config)
    return config["name"], config["id"]


def linked():
    folder = load_config().get("folder")
    return Path(folder) if folder else None


def shared_folders():
    own = ADDON_DIR.parent / "AccountLink_Settings" / "Computers"
    return [own] + [f for f in (linked(),) if f and f != own]


def read_manifest(z):
    if z.getinfo("manifest.json").file_size > 1000000:
        raise Unexpected("not a file of AccountLink")
    manifest = json.loads(z.read("manifest.json").decode("utf-8"))
    if manifest["version"] != SHARE_VERSION:
        raise Unexpected("made by another version of AccountLink")
    for account in need(manifest["accounts"], dict, "accounts").values():
        need(account["saved"], int, "time")
        for character in need(account["characters"], list, "characters"):
            need(character, str, "character")
    need(manifest["addons"], dict, "addons")
    return manifest


def manifest_of(path):
    """What a computer's zip says about itself, or None if it can't be read"""
    try:
        with zipfile.ZipFile(str(path)) as z:
            return read_manifest(z)
    except UNREADABLE:
        return None


def other_zips():
    """Name of the file -> where it is, for the other computers"""
    own, out = (this_computer()[0] + SUFFIX).lower(), {}
    for folder in shared_folders():
        for path in sorted(folder.glob("*" + SUFFIX)) if folder.is_dir() else ():
            if path.name.lower() != own:
                out.setdefault(path.name, []).append(path)
    return out


def shared_signature():
    """Changes when another computer's file does"""
    out = []
    try:
        for paths in other_zips().values():
            for path in paths:
                st = path.stat()
                out.append((str(path), st.st_mtime_ns, st.st_size))
    except OSError:
        pass
    return out


def last_of(manifest):
    return max((a["saved"] for a in manifest["accounts"].values()), default=0)


def export_files(accounts):
    """Path in the zip -> contents, laid out as in WTF/Account"""
    addons, out = [name + ".lua" for name in installed_addons()], {}

    def add(folder, where):
        for name in sorted(GAME_FILES) + ["SavedVariables/" + a for a in addons]:
            path = folder / name
            try:
                if path.stat().st_size <= MAX_SETTINGS:
                    out[where + "/" + name] = path.read_bytes()
            except FileNotFoundError:
                pass
    for account in accounts:
        add(account.saved.parent, account.name)
        for folders in account.characters.values():
            for folder in folders:
                add(folder, "/".join((account.name, folder.parent.name, folder.name)))
    return out


def export(accounts):
    """Put this computer's settings in the shared folders. Returns what's wrong, if anything."""
    (name, id_), files, problem = this_computer(), export_files(accounts), None
    listed = {a.name: ["%s/%s" % (f.parent.name, f.name) for _, fs in sorted(a.characters.items()) for f in fs] for a in accounts}
    addons = addon_list()
    h = hashlib.md5(json.dumps([listed, addons], sort_keys=True).encode("utf-8"))
    for where, data in sorted(files.items()):
        h.update(b"%s\0%d\0" % (where.encode("utf-8"), len(data)) + data)
    manifest = {"version": SHARE_VERSION, "id": id_, "name": name, "contents": h.hexdigest(), "addons": addons,
                "accounts": {a.name: {"saved": last_saved(a), "characters": listed[a.name]} for a in accounts}}
    packed_ = None
    shared_folders()[0].mkdir(parents=True, exist_ok=True)
    for folder in shared_folders():
        path = folder / (name + SUFFIX)
        try:
            if not folder.is_dir():
                raise Unexpected("The folder %s isn't there now" % folder)
            old = manifest_of(path) if path.exists() else None
            if old and old.get("id") != id_:
                raise Unexpected("Another computer is called %s too. Give this one another name" % name)
            if old and old.get("contents") == manifest["contents"]:
                continue
            if packed_ is None:
                buffer = io.BytesIO()
                with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as z:
                    z.writestr("manifest.json", json.dumps(manifest))
                    for where, data in sorted(files.items()):
                        z.writestr(where, data)
                packed_ = buffer.getvalue()
            if write(path, packed_):
                log("Settings for your other computers are in %s" % path)
        except Unexpected as e:
            problem = str(e)
        except OSError as e:
            problem = "The folder %s can't be written to: %s" % (folder, e.strerror or e)
    if problem:
        log(problem)
    return problem


def expected(where):
    """Whether a path in a zip is one that export_files makes"""
    parts = where.split("/")
    if any(not p or BAD_IN_PATH.search(p) for p in parts):       # also . and ..
        return False
    if len(parts) > 2 and parts[-2] == "SavedVariables":
        return len(parts) in (3, 5) and parts[-1].endswith(".lua") and parts[-1][:-4] not in NO_SETTINGS
    return len(parts) in (2, 4) and parts[-1] in GAME_FILES


def only_data(data):
    """A saved file without its comments, once it's certain that it holds values and no code"""
    data = COMMENT.sub(lambda m: m[1] or b" ", data)
    for value in top_level(data).values():
        if parse_value(value, 0)[1] != len(value):
            raise Unexpected("more than a value")
    # The game never writes a line break inside a text, and couldn't read it
    if any(RAW_NEWLINE.match(m[0]) for m in STRING.finditer(data)):
        raise Unexpected("a text over more than one line")
    return data


def unpack(path, target, stamp):
    with zipfile.ZipFile(str(path)) as z:
        manifest = read_manifest(z)
        name = manifest["name"]
        if not PC_NAME.fullmatch(name) or path.name != name + SUFFIX:
            raise Unexpected("it's a copy of another file, or was renamed")
        entries = [i for i in z.infolist() if i.filename != "manifest.json"]
        if sum(i.file_size for i in entries) > MAX_UNPACKED or len(entries) > 50000:
            raise Unexpected("it's too large")
        fresh = target.with_name("%s.%d.tmp" % (target.name, os.getpid()))
        try:
            for account, info in manifest["accounts"].items():
                # Characters too, as not all of them have files of their own
                for where in [account + "/SavedVariables"] + ["%s/%s" % (account, c) for c in info["characters"]]:
                    if expected(where + "/x.lua") or expected(where + "/macros-cache.txt"):
                        (fresh / where).mkdir(parents=True, exist_ok=True)
            for entry in entries:
                where = entry.filename
                if not expected(where) or where.split("/")[0] not in manifest["accounts"] or entry.file_size > MAX_SETTINGS:
                    log("%s: %s was left out" % (path.name, ascii(where)))
                    continue
                data = z.read(entry)
                if where.endswith(".lua"):
                    try:
                        data = only_data(data)
                    except (Unexpected, ValueError, RecursionError) as e:
                        log("%s: %s was left out. %s" % (path.name, where, e))
                        continue
                (fresh / where).parent.mkdir(parents=True, exist_ok=True)
                (fresh / where).write_bytes(data)
            fresh.mkdir(parents=True, exist_ok=True)
            (fresh / "pc.json").write_text(json.dumps({
                "stamp": stamp, "name": name, "accounts": manifest["accounts"], "addons": clean_addons(manifest["addons"])}), "utf-8")
            if target.exists():
                shutil.rmtree(str(target))
            os.replace(str(fresh), str(target))
        finally:
            shutil.rmtree(str(fresh), ignore_errors=True)
    log("Got the settings of %s" % name)


def unpacked(folder):
    try:
        return json.loads((folder / "pc.json").read_text("utf-8"))
    except (OSError, ValueError):
        return None


def other_computers():
    """The accounts on the other computers. A file that can't be read, or a folder that isn't
    there, leaves what came in before."""
    root, zips = state_dir() / "pcs", other_zips()
    folders = {hashlib.md5(name.encode("utf-8")).hexdigest()[:12]: paths for name, paths in zips.items()}
    for key, paths in folders.items():
        known = unpacked(root / key) or {}
        found = [(last_of(m), str(p), p) for p, m in ((p, manifest_of(p)) for p in paths) if m]
        newest = max(found)[2] if found else paths[0]
        try:
            if found and known.get("accounts") and len(found) < len(paths) and last_of(known) > max(found)[0]:
                continue                     # the newer one is still being synced
            st = newest.stat()
            stamp = [SHARE_VERSION, str(newest), st.st_mtime_ns, st.st_size]
            if known.get("stamp") != stamp:
                unpack(newest, root / key, stamp)
        except UNREADABLE as e:
            log("%s can't be used now: %s" % (newest.name, ascii(str(e))[1:200]))
    all_there, out = all(f.is_dir() for f in shared_folders()), []
    for folder in sorted(root.iterdir()) if root.is_dir() else ():
        if folder.suffix == ".tmp":
            continue
        if all_there and folder.name not in folders:
            shutil.rmtree(str(folder), ignore_errors=True)
            continue
        pc = unpacked(folder)
        for account in accounts_in(folder) if pc else ():
            account.account, account.pc = account.name, pc["name"]
            account.name = "%s (%s)" % (account.account, account.pc)
            account.saved_at, account.addons = pc["accounts"][account.account]["saved"], pc["addons"]
            out.append(account)
    return out


def set_link(folder, name):
    """Share through this folder too, or only the one next to the addon if it's None, and call
    this computer that. Returns what's wrong, if anything."""
    old_name, id_ = this_computer()
    config, old_folders, name = load_config(), shared_folders(), name or old_name
    if not PC_NAME.fullmatch(name):
        return "Use a shorter name, with only letters, numbers, spaces and - . _"
    if folder:
        try:
            folder = Path(folder).expanduser()
            if not folder.is_absolute():
                return "Give the whole path of the folder, from the start"
            folder = folder.resolve()
            if not folder.is_dir():
                return "There's no folder %s. Make it first, in a place that syncs with your other computers" % folder
        except (OSError, ValueError, RuntimeError):
            return "That isn't a folder"
    for place in shared_folders()[:1] + ([folder] if folder else []):
        there = manifest_of(place / (name + SUFFIX))
        if there and there.get("id") != id_:
            return ("Another computer is called %s already. Choose another name, or delete %s if it's from this one"
                    % (name, place / (name + SUFFIX)))
    config.update(folder=str(folder) if folder else None, name=name)
    save_config(config)
    for place in old_folders:                # what isn't used any more
        path = place / (old_name + SUFFIX)
        if (place not in shared_folders() or name.lower() != old_name.lower()) and (manifest_of(path) or {}).get("id") == id_:
            path.unlink()


def link(folder, name):
    problem = set_link(os.path.abspath(os.path.expanduser(folder)), name)
    if problem:
        print(problem + ".")
        return 1
    save_config(dict(load_config(), problem=None))
    print("Linked as %s. Do the same on your other computers, with their copy of this folder." % this_computer()[0])
    update()
    return 0


def unlink():
    set_link(None, None)
    save_config(dict(load_config(), problem=None))
    update()
    print("No longer linked. This computer's settings are gone from the shared folder.")
    return 0


def asked_in_game(accounts):
    """/alink computers: the addon leaves the folder and name in its saved data"""
    newest = None
    for account in accounts:
        try:
            db = Saved(account, "AccountLink").vars.get(b"AccountLinkDB")
            asked = db.get(b"link") if isinstance(db, Table) else None
            asked = asked.plain() if isinstance(asked, Table) else {}
            if isinstance(asked.get(b"at"), int) and asked[b"at"] > (newest or {b"at": load_config().get("asked") or 0})[b"at"]:
                newest = asked
        except (Unexpected, OSError, ValueError, RecursionError):
            pass
    if newest:
        folder, name = (text(v).strip() if isinstance(v, bytes) else "" for v in (newest.get(b"folder"), newest.get(b"name")))
        problem = set_link(folder.strip("\"'") or None, name or None)
        save_config(dict(load_config(), asked=newest[b"at"], problem=problem))
        log(problem or "Set in the game: this is %s, sharing through %s" % (this_computer()[0], linked() or "no other folder"))


# --------------------------------------------------------------------------
# Running
# --------------------------------------------------------------------------
def signatures():
    return {(a.name, addon): a.signature(addon) for a in find_accounts() for addon in WATCHED}


def everything():
    """All saved files of all accounts, to tell when the game has finished writing"""
    out = signatures()
    for account in find_accounts():
        own = [f for fs in account.characters.values() for f in fs]
        for folder in [account.saved, account.saved.parent] + own + [f / "SavedVariables" for f in own]:
            if folder.is_dir():
                for entry in os.scandir(str(folder)):
                    if entry.name.endswith((".lua", ".wtf", "macros-cache.txt", "chat-cache.txt",
                                            "edit-mode-cache-account.txt", "edit-mode-cache-character.txt", "AddOns.txt")):
                        try:
                            st = os.stat(entry.path)
                            out[entry.path] = st.st_mtime_ns, st.st_size
                        except FileNotFoundError:
                            out[entry.path] = "saving"
    return out


def settle(limit=30):
    """Wait until the game has finished writing."""
    last = everything()
    since = end = time.monotonic()
    while time.monotonic() - since < 1.0 and time.monotonic() - end < limit:
        time.sleep(0.25)
        now = everything()
        if now != last or "saving" in now.values():
            last, since = now, time.monotonic()
    return {k: v for k, v in last.items() if isinstance(k, tuple)}


def write(path, data):
    if path.exists() and path.read_bytes() == data:
        return False
    tmp = path.with_name("%s.%d.tmp" % (path.stem, os.getpid()))
    try:
        tmp.write_bytes(data)
        for attempt in range(20):
            try:
                os.replace(tmp, path)    # the game sees the old file or the new one, never half of it
                return True
            except PermissionError:      # Windows: the game is reading it
                if attempt == 19:
                    raise
                time.sleep(0.25)
    finally:
        if tmp.exists():
            tmp.unlink()


def update():
    """Bring Data.lua up to date."""
    for _ in range(5):
        before = settle()
        accounts = find_accounts()
        data, notes, errors = build(accounts)
        if signatures() == before:       # otherwise the game saved again meanwhile
            break
    if write(ADDON_DIR / "Data.lua", data):
        for note in notes:
            log(note)
        if len(notes) < 2:
            log("Found %d account(s) in %s; there's nothing to share until there are two." % (len(notes), GAME))
    for addon, error in errors.items():
        log("%s was left out. %s" % (addon, error))
    asked_in_game(accounts)
    problem = export(accounts)
    update_settings(accounts + other_computers(), problem)


def version_of_this():
    try:
        st = os.stat(__file__)
        return st.st_mtime_ns, st.st_size, st.st_ino
    except OSError:                          # an addon manager is replacing the folder
        return None


def restart():
    """Go on with the new version of this file"""
    log("AccountLink was updated, starting the new version")
    command = [sys.executable, str(Path(__file__).resolve()), "watch"]
    if os.name == "nt":                      # there, exec doesn't handle spaces in a path
        subprocess.Popen(command, creationflags=subprocess.CREATE_NO_WINDOW)
        sys.exit(0)
    os.execv(command[0], command)


def watch():
    log("Watching %s" % GAME)
    done = shared = None
    started = seen = version_of_this()
    while True:
        try:
            now = version_of_this()
            if now and now != started and now == seen:       # and it's no longer being written
                restart()
            seen = now
            if signatures() != done or shared_signature() != shared or not (ADDON_DIR / "Data.lua").exists():
                done, shared = settle(), shared_signature()
                # In a process of its own, so this one stays small in between
                subprocess.run([sys.executable, str(Path(__file__).resolve()), "update"],
                               creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        except OSError as e:             # a drive that's gone, a file in use: try again later
            log("Trying again: %s" % e)
            time.sleep(15)
        time.sleep(POLL)


def startup_script():
    return Path(os.environ["APPDATA"]) / "Microsoft/Windows/Start Menu/Programs/Startup/AccountLink.vbs"


def unit_file():
    return Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "systemd/user" / SERVICE


def unit_text():
    def arg(value):
        value = str(value).replace("\\", "\\\\").replace('"', '\\"').replace("%", "%%").replace("$", "$$")
        return '"%s"' % value
    return ("[Unit]\nDescription=AccountLink: share addon data between WoW accounts\nStartLimitIntervalSec=0\n\n"
            "[Service]\nExecStart=%s %s watch\nRestart=on-failure\nRestartSec=30\nNice=5\n\n"
            "[Install]\nWantedBy=default.target\n" % (arg(sys.executable), arg(Path(__file__).resolve())))


def startup_text():
    python = Path(sys.executable)
    if python.with_name("pythonw.exe").exists():
        python = python.with_name("pythonw.exe")     # no console window
    return 'CreateObject("WScript.Shell").Run """%s"" ""%s"" watch", 0, False\r\n' % (python, Path(__file__).resolve())


def install():
    if not (GAME / "WTF").is_dir():
        log("There's no WTF folder in %s. Is AccountLink in Interface/AddOns of the game?" % GAME)
        return 1
    update()
    if os.name == "nt":
        stop_windows()
        startup_script().write_text(startup_text(), encoding="utf-16")
        subprocess.Popen(["wscript.exe", str(startup_script())])
    elif sys.platform.startswith("linux"):
        unit_file().parent.mkdir(parents=True, exist_ok=True)
        unit_file().write_text(unit_text(), encoding="utf-8")
        for command in (["daemon-reload"], ["enable", SERVICE], ["restart", SERVICE]):
            subprocess.run(["systemctl", "--user"] + command, check=True)
    else:
        log("Data.lua is up to date, but starting by itself only works on Windows and Linux. "
            "Keep this running while you play:  python3 \"%s\" watch" % Path(__file__).resolve())
        return 0
    log("Installed. It runs in the background from now on.")
    return 0


def stop_windows():
    """End a running copy of this script, and nothing else."""
    query = ("Get-CimInstance Win32_Process | Where-Object { $_.Name -like 'python*' -and $_.CommandLine -like "
             "'*account_link.py*watch*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }")
    subprocess.run(["powershell", "-NoProfile", "-Command", query], check=False)


def uninstall():
    if os.name == "nt":
        stop_windows()
        if startup_script().exists():
            startup_script().unlink()
    elif unit_file().exists():
        subprocess.run(["systemctl", "--user", "disable", "--now", SERVICE], check=False)
        unit_file().unlink()
        subprocess.run(["systemctl", "--user", "daemon-reload"], check=False)
    log("It no longer starts by itself. To remove everything, delete the folders AccountLink and AccountLink_Settings.")
    return 0


def status():
    skip = ignored()
    print("Game: %s" % GAME)
    for account in find_accounts(everything=True):
        names = ", ".join(sorted(c.replace("-", " ", 1) for c in account.characters))
        print("%s%s: %s" % (account.name, " (ignored)" if account.name in skip else "", names))
    data = ADDON_DIR / "Data.lua"
    print("Data.lua: " + (time.strftime("%Y-%m-%d %H:%M", time.localtime(data.stat().st_mtime)) if data.exists() else "not written yet"))
    print("This computer: %s" % this_computer()[0])
    for folder in shared_folders():
        print("Shared folder: %s%s" % (folder, "" if folder.is_dir() else " (not there now)"))
    for name, paths in sorted(other_zips().items()):
        saved = [last_of(m) for m in map(manifest_of, paths) if m]
        print("  %s: %s" % (name[:-len(SUFFIX)], "saved " + time.strftime("%Y-%m-%d %H:%M", time.localtime(max(saved))) if saved else "can't be read"))
    print("Log: %s" % (state_dir() / "log.txt"))
    return 0


def set_ignored(name, on):
    if on and name not in [a.name for a in find_accounts(everything=True)]:
        print("There's no account called %s. See: account_link.py status" % name)
        return 1
    names = ignored() | {name} if on else ignored() - {name}
    save_config(dict(load_config(), ignore=sorted(names)))
    update()
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", nargs="?", default="update",
                        choices=("update", "watch", "install", "uninstall", "status", "ignore", "include", "link", "unlink"))
    parser.add_argument("account", nargs="?", metavar="ACCOUNT or FOLDER")
    parser.add_argument("--name", help="what to call this computer, for link")
    args = parser.parse_args()
    if args.command in ("ignore", "include"):
        if not args.account:
            parser.error("which account?")
        return set_ignored(args.account, args.command == "ignore")
    if args.command == "link":
        if not args.account:
            parser.error("which folder?")
        return link(args.account, args.name)
    commands = {"update": update, "watch": watch, "install": install, "uninstall": uninstall, "status": status, "unlink": unlink}
    try:
        result = commands[args.command]()
        return result if isinstance(result, int) else 0
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    sys.exit(main())
