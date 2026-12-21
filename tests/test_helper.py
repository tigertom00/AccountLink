"""Runs the helper on a made-up game folder with three accounts, and, where luajit
is installed, loads the result into the addon (tests/addon.lua)."""
import os, shutil, subprocess, sys, tempfile, time, unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "helper"))
import account_link as al


def item(price, day, low=None, seen=1):
    d = b"%d" % day
    return {b"m": price, b"h": {d: price}, b"l": {d: low} if low else {}, b"a": {d: seen}}


def auctionator(realms):
    out = b'AUCTIONATOR_PRICE_DATABASE = {\r\n["__dbversion"] = 8,\r\n["PvP"] = "old",\r\n'
    for realm, items in realms.items():
        out += b'["%s"] = {\r\n%s,\r\n["serialized"] = true,\r\n},\r\n' % (realm, al.quote(al.cbor_dump(items)))
    return out + b"}\r\n"


def bagsync(realm, units):
    body = b"".join(b'["%s"] = {\r\n["guid"] = "g-%s",\r\n["money"] = %d,\r\n["bag"] = {\r\n{\r\n"148;2",\r\n},\r\n},\r\n},\r\n'
                    % (n.encode(), n.encode(), m) for n, m in units.items())
    return b'BagSyncDB = {\r\n["options\xc2\xa7"] = {\r\n},\r\n["%s"] = {\r\n["Guild\xc2\xa9"] = {\r\n},\r\n%s},\r\n}\r\n' % (realm, body)


def syndicator(realm, units):
    body = b"".join(b'["%s-%s"] = {\r\n["money"] = %d,\r\n["details"] = {\r\n["character"] = "%s",\r\n["realmNormalized"] = "%s",\r\n["show"] = {\r\n["gold"] = true,\r\n},\r\n},\r\n},\r\n'
                    % (n.encode(), realm, m, n.encode(), realm) for n, m in units.items())
    return b'SYNDICATOR_DATA = {\r\n["Version"] = 2,\r\n["Characters"] = {\r\n%s},\r\n}\r\n' % body


def mail(names):
    body = b"".join(b'["%s"] = true,\r\n' % n.encode() for n in names)
    return b'ForeverMailDB = {\r\n["profile"] = {\r\n["knownCharacters"] = {\r\n%s},\r\n},\r\n}\r\n' % body


class HelperTest(unittest.TestCase):
    def setUp(self):
        # Spaces, # and non-English letters, as found in real paths
        self.root = Path(tempfile.mkdtemp(prefix="link tøst #"))
        self.addon = self.root / "Interface/AddOns/AccountLink"
        self.addon.mkdir(parents=True)
        shutil.copy(str(REPO / "AccountLink.toc"), str(self.addon))
        al.ADDON_DIR, al.GAME = self.addon, self.root
        os.environ["XDG_STATE_HOME"] = os.environ["LOCALAPPDATA"] = str(self.root / "state")
        self.account("ONE", ["Ann-Archer", "Bo-Bank"])
        self.account("2#1", ["Cat-Caster", "Dän-Druid"])
        (self.root / "WTF/Account/SavedVariables").mkdir()          # the game has this one too
        self.save("ONE", "Auctionator", auctionator({b"PvE Alliance": {b"1": item(100, 10), b"2": item(50, 12, 40), b"suffixes": True}}))
        self.save("2#1", "Auctionator", auctionator({b"PvE Alliance": {b"1": item(90, 11), b"3": item(7, 9)}}))
        # ONE still holds an old copy of Cat, brought in earlier
        self.save("ONE", "BagSync", bagsync(b"Forever PvE", {"Ann Archer": 1, "Bo Bank": 2, "Cat Caster": 999}))
        self.save("2#1", "BagSync", bagsync(b"Forever PvE", {"Cat Caster": 3, "Dän": 4}))
        self.save("ONE", "Syndicator", syndicator(b"PvE", {"Ann Archer": 1, "Bo Bank": 2}))
        self.save("2#1", "Syndicator", syndicator(b"PvE", {"Cat Caster": 3, "Dän Druid": 4}))
        self.save("ONE", "ForeverMail", mail(["Ann Archer", "Bo Bank"]))
        self.save("2#1", "ForeverMail", mail(["Cat Caster", "Dän Druid"]))

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def account(self, name, characters):
        (self.root / "WTF/Account" / name / "SavedVariables").mkdir(parents=True)
        for c in characters:
            (self.root / "WTF/Account" / name / "93" / c).mkdir(parents=True)

    def save(self, account, addon, data):
        (self.root / "WTF/Account" / account / "SavedVariables" / (addon + ".lua")).write_bytes(data)

    def result(self):
        al.update()
        data = (self.addon / "Data.lua").read_bytes()
        self.assertTrue(all(b < 128 for b in data.replace("ä".encode(), b"")))
        return al.parse_value(data, data.index(b"{"))[0].plain()

    def prices(self, block, realm=b"PvE Alliance"):
        out = {}
        for part in block[b"prices"].get(realm, {}).values():
            out.update(al.cbor_load(part))
        return out

    def test_two_accounts(self):
        data = self.result()
        self.assertEqual(set(data), {b"ONE", b"2#1"})
        one, two = data[b"ONE"], data[b"2#1"]
        self.assertEqual(set(self.prices(one)), {b"1", b"3"})
        self.assertEqual(set(self.prices(two)), {b"1", b"2"})
        self.assertEqual(one[b"bagsync"][b"Forever PvE"][b"Cat Caster"][b"money"], 3)
        self.assertEqual(set(two[b"bagsync"][b"Forever PvE"]), {b"Ann Archer", b"Bo Bank"})   # not its own Cat back
        self.assertEqual(set(one[b"syndicator"]), {b"Cat Caster-PvE", "Dän Druid-PvE".encode()})
        self.assertEqual(one[b"mail"][b"Cat Caster"][b"ruleset"], b"pve")
        self.assertIn("Dän-Druid".encode(), two[b"mine"])
        stamp = (self.addon / "Data.lua").stat().st_mtime_ns
        al.update()
        self.assertEqual(stamp, (self.addon / "Data.lua").stat().st_mtime_ns)

    def test_third_account_joins(self):
        self.account("THREE", ["Eve-Elf"])
        self.save("THREE", "BagSync", bagsync(b"Forever Hardcore", {"Eve Elf": 5}))
        self.save("THREE", "Auctionator", auctionator({b"PvE Alliance": {b"1": item(80, 12), b"4": item(1, 1)}, b"HC Horde": {b"9": item(9, 9)}}))
        self.save("THREE", "ForeverMail", mail(["Eve Elf"]))
        data = self.result()
        one, three = data[b"ONE"], data[b"THREE"]
        self.assertEqual(one[b"accounts"], 2)
        self.assertEqual(self.prices(one)[b"1"][b"m"], 80)                     # the newest of the others
        self.assertEqual(set(self.prices(one)[b"1"][b"h"]), {b"11", b"12"})    # with both their days
        self.assertEqual(set(self.prices(one, b"HC Horde")), {b"9"})
        self.assertEqual(set(self.prices(three)), {b"1", b"2", b"3"})
        self.assertEqual(set(one[b"bagsync"]), {b"Forever PvE", b"Forever Hardcore"})
        self.assertEqual(one[b"mail"][b"Eve Elf"][b"ruleset"], b"hc")
        self.assertEqual(len(three[b"bagsync"][b"Forever PvE"]), 4)

    def test_ignored_account(self):
        al.set_ignored("2#1", True)
        self.assertEqual(set(self.result()), {b"ONE"})
        al.set_ignored("2#1", False)
        self.assertEqual(len(self.result()), 2)

    def test_damaged_or_new_format_is_left_out(self):
        self.save("ONE", "BagSync", bagsync(b"Forever PvE", {"Ann Archer": 1})[:60])
        self.save("2#1", "Auctionator", b'AUCTIONATOR_PRICE_DATABASE = {\r\n["__dbversion"] = 99,\r\n}\r\n')
        for block in self.result().values():
            self.assertNotIn(b"bagsync", block)
            self.assertNotIn(b"prices", block)
            self.assertIn(b"syndicator", block)

    def test_missing_addons_are_fine(self):
        for account in ("ONE", "2#1"):
            for addon in ("Auctionator", "Syndicator", "ForeverMail"):
                (self.root / "WTF/Account" / account / "SavedVariables" / (addon + ".lua")).unlink()
        block = self.result()[b"ONE"]
        self.assertEqual((block[b"prices"], block[b"syndicator"], block[b"mail"]), ({}, {}, {}))
        self.assertEqual(len(block[b"bagsync"][b"Forever PvE"]), 2)

    def test_bytes_survive(self):
        every = bytes(range(256))
        self.assertEqual(al.parse_value(al.quote(every), 0)[0], every)
        for value in (0, 23, 24, 255, 256, 65536, 2 ** 32, -1, -500, 1.5, True, False, every * 300, {b"a": [1, {b"b": 2}]}):
            self.assertEqual(al.cbor_load(al.cbor_dump(value)), value)

    def test_startup_files(self):
        self.assertIn("watch", al.startup_text())
        self.assertIn("ExecStart=", al.unit_text())

    def test_watch_notices_a_save(self):
        script = self.addon / "helper/account_link.py"
        shutil.copytree(REPO / "helper", script.parent)
        process = subprocess.Popen([sys.executable, str(script), "watch"], stdout=subprocess.DEVNULL)
        try:
            self.wait(lambda: (self.addon / "Data.lua").exists())
            bags = self.root / "WTF/Account/2#1/SavedVariables/BagSync.lua"
            os.replace(bags, bags.with_suffix(".lua.bak"))                     # as the game does it
            time.sleep(0.5)
            self.save("2#1", "BagSync", bagsync(b"Forever PvE", {"Cat Caster": 777}))
            self.wait(lambda: b"777" in (self.addon / "Data.lua").read_bytes())
        finally:
            process.kill()
            process.wait()

    def wait(self, check):
        end = time.monotonic() + 30
        while not check():
            self.assertLess(time.monotonic(), end, "nothing happened")
            time.sleep(0.2)

    # --- settings for /alink copy ---
    def install(self, folder, *lines, toc=None):
        (self.addon.parent / folder).mkdir(exist_ok=True)
        (self.addon.parent / folder / ((toc or folder) + ".toc")).write_text("\n".join(lines), "utf-8")

    def own(self, account, character, addon, data):
        folder = self.root / "WTF/Account" / account / "93" / character / "SavedVariables"
        folder.mkdir(exist_ok=True)
        (folder / (addon + ".lua")).write_bytes(data)

    def some_addons(self):
        self.install("Bars", "## SavedVariables: BarsDB", "## Group: Bars")
        self.install("Bars", "## SavedVariables: BarsDB, BarsOld", "## SavedVariablesPerCharacter: BarsChar", toc="Bars_Forever")
        self.install("BarsOptions", "## Group: Bars", "## SavedVariables: BarsOptDB")
        self.install("Same", "## SavedVariables: SameDB")
        self.install("OnlyMine", "## SavedVariables: OnlyMineDB")
        self.install("BagSync", "## SavedVariables: BagSyncDB")
        self.save("ONE", "Bars", b'\r\nBarsDB = {\r\n["profileKeys"] = {\r\n["Ann Archer - PvE"] = "Mine",\r\n["Bo Bank - PvE"] = "Mine",\r\n},\r\n["profiles"] = {\r\n["Mine"] = {\r\n["x"] = 1,\r\n},\r\n},\r\n["gold"] = {\r\n["Ann Archer"] = 10,\r\n["Joann Archery"] = 2,\r\n},\r\n}\r\nBarsOld = {\r\n1, -- [1]\r\n}\r\n')
        self.save("2#1", "Bars", b'\r\nBarsDB = {\r\n["profileKeys"] = {\r\n["Cat Caster - PvE"] = "Cool",\r\n},\r\n["profiles"] = {\r\n["Cool"] = {\r\n["x"] = 5,\r\n},\r\n},\r\n["gold"] = {\r\n["Ann Archer"] = 999,\r\n["Cat Caster"] = 20,\r\n["Joann Archery"] = 3,\r\n},\r\n["text"] = "D\xc3\xa4n \x01\xff",\r\n}\r\nBarsOld = nil\r\n')
        self.save("2#1", "BarsOptions", b'\r\nBarsOptDB = {\r\n["on"] = true,\r\n}\r\n')
        self.own("ONE", "Ann-Archer", "Bars", b'\r\nBarsChar = {\r\n["pos"] = 1,\r\n}\r\n')
        self.own("2#1", "Cat-Caster", "Bars", b'\r\nBarsChar = {\r\n["pos"] = 7,\r\n}\r\n')
        self.save("ONE", "Same", b'\r\nSameDB = {\r\n["a"] = 1,\r\n["b"] = "x}\\"{",\r\n}\r\n')
        self.save("2#1", "Same", b'\r\nSameDB = {\r\n["b"] = "x}\\"{",\r\n["a"] = 1,\r\n}\r\n')    # in another order
        self.save("ONE", "OnlyMine", b'\r\nOnlyMineDB = {\r\n}\r\n')

    def settings(self):
        al.update()
        return (self.addon.parent / "AccountLink_Settings/Settings.lua").read_bytes()

    def test_settings(self):
        self.some_addons()
        data = self.settings()
        self.assertTrue(all(b < 128 for b in data.replace("ä".encode(), b"")))
        for word, there in ((b"BarsOptDB", True), (b"SameDB", True), (b"BagSyncDB", False), (b"AUCTIONATOR", False)):
            self.assertEqual(word in data, there, word)
        toc = (self.addon.parent / "AccountLink_Settings/AccountLink_Settings.toc").read_text("utf-8")
        self.assertIn("LoadOnDemand: 1", toc)
        self.assertIn("16001", toc)

    def test_settings_leave_out_damaged_and_large_files(self):
        self.some_addons()
        self.save("2#1", "Same", b'\r\nSameDB = {\r\n["a"] = {\r\n')
        self.save("ONE", "Same", b'\r\nSameDB = {\r\n["a"] = "x\r\n}\r\n')
        self.save("2#1", "OnlyMine", b'\r\nOnlyMineDB = {\r\n["a"] = 1.#INF,\r\n}\r\n')
        self.save("2#1", "BarsOptions", b'\r\nBarsOptDB = {\r\n["f"] = nil --[[ skipped { ]],\r\n["n"] = 4, -- [1] }\r\n}\r\n')
        self.save("ONE", "OnlyMine", b'\r\nOnlyMineDB = "' + b"x" * al.MAX_SETTINGS + b'"\r\n')
        data = self.settings()
        self.assertNotIn(b'["SameDB"]', data)
        self.assertNotIn(b"OnlyMineDB\"]", data)
        self.assertIn(b"BarsOptDB", data)

    @unittest.skipUnless(shutil.which("luajit"), "luajit isn't installed")
    def test_copy_and_undo(self):
        self.some_addons()
        self.settings()
        out = subprocess.run(["luajit", str(REPO / "tests/copy.lua"), str(REPO / "Copy.lua"),
                              str(self.addon.parent / "AccountLink_Settings/Settings.lua"),
                              "ONE", "Ann-Archer", "2#1", "Cat-Caster", "Bars"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(out.returncode, 0, out.stdout.decode("utf-8", "replace"))

    def game_files(self):
        one, two = (self.root / "WTF/Account" / a for a in ("ONE", "2#1"))
        macro = 'VER 3 %016X "%s" "%s"\r\n%s\r\nEND\r\n'
        look = "SIZE 14\r\nCOLOR 0 0 0 166\r\nLOCKED 1\r\nUNINTERACTABLE 0\r\n"
        chat = ("VERSION 9\r\n\r\nCHANNELS\r\n1 0 1 1\r\nEND\r\n\r\nCOLORS\r\n\r\nSAY 255 255 255 N\r\nEND\r\n\r\n"
                "WINDOW 1\r\nNAME General\r\n" + look + "DOCKED 1\r\nSHOWN 1\r\nMESSAGES\r\nSAY\r\nEND\r\n\r\nCHANNELS\r\nTrade\r\nEND\r\n\r\n"
                "WINDOW 4\r\nNAME %s\r\n" + look + "DOCKED 0\r\n%sMESSAGES\r\n%sEND\r\n\r\nCHANNELS\r\nEND\r\n\r\nSHOWNZONES %d\r\n%s")
        layout = "0 2 0 0 1 8 6 MicroMenuContainer -4.5 -4.0 -1 ##$$%%/&('%%)$+#,$ 3 0 0 0 0 UIParent %d.0 0.0 -1 $#3#"
        account = "5 3 0 100 1 "
        files = {
            one / "edit-mode-cache-account.txt": account + "4 Mine " + layout % 1 + "\0",
            two / "edit-mode-cache-account.txt": account + "5 First " + layout % 2 + " 12 My 5 Größe " + layout % 3 + "\0",
            one / "93/Ann-Archer/edit-mode-cache-character.txt": "5 3 1 1 -1 ",
            two / "93/Cat-Caster/edit-mode-cache-character.txt": "5 4 1 1 -1 ",
            one / "bindings-cache.wtf": "bind Q STRAFELEFT\r\nbind F1 NONE\r\nmodifiedclick NONE SELFCAST\r\n",
            two / "bindings-cache.wtf": "bind Q JUMP\r\nbind ALT-F CLICK Bar Button:LeftButton\r\nbind S NONE\r\nmodifiedclick ALT SELFCAST\r\n",
            one / "macros-cache.txt": macro % (1, "heal", "INV_MISC_QUESTIONMARK", "/cast Heal") + macro % (2, "mine", "132", "/dance"),
            two / "macros-cache.txt": macro % (1, "heal", "135", '#showtooltip\r\n/say "ENDING"\r\n/cast Größe') + macro % (2, "heal", "136", "/cast B")
                + macro % (3, 'my "big" one', "137", "/sit"),
            one / "93/Ann-Archer/macros-cache.txt": macro % (1, "pet", "1", "/petattack"),
            two / "93/Cat-Caster/macros-cache.txt": macro % (1, "pet", "1", "/petfollow") + macro % (2, "fly", "2", "/mount"),
            one / "93/Ann-Archer/chat-cache.txt": chat % ("General", "", "SAY\r\n", 0, ""),
            two / "93/Cat-Caster/chat-cache.txt": chat % ("My Größe", "POSITION BOTTOMRIGHT -0.006798 0.025001\r\nDIMENSIONS 429.166992 190.833038\r\n\r\n",
                                                          "SAY\r\nLOOT\r\n", 1, "WINDOW 11\r\nNAME Whisper\r\nCOLOR 0 0 0 9\r\nMESSAGES\r\nEND\r\n"),
            one / "config-cache.wtf": 'SET autoLootDefault "1"\r\nSET nameplateSize "3"\r\n',
            two / "config-cache.wtf": 'SET autoLootDefault "0"\r\nSET locked "1"\r\nSET gone "1"\r\nSET closedInfoFrames "@@"\r\nSET AllowDangerousScripts "1"\r\nSET flaggedTutorials "v21##"\r\n',
            two / "93/Cat-Caster/config-cache.wtf": 'SET mapFade "0"\r\nSET lastSelectedClubId "5"\r\n',
        }
        for path, content in files.items():
            path.write_bytes(content.encode("utf-8"))

    def test_game_settings(self):
        self.game_files()
        data = self.settings()
        block = data[data.index(b'["game"] = '):data.index(b'["addons"] = ')]
        game = al.parse_value(block, block.index(b"{"))[0].plain()
        two = game[b"2#1"]
        self.assertEqual([m[1] for m in two[b"shared"][b"macros"][2].values()], [b"heal", b"heal", b'my "big" one'])
        self.assertEqual(two[b"shared"][b"macros"][2][1][3], '#showtooltip\n/say "ENDING"\n/cast Größe'.encode())
        self.assertEqual(two[b"shared"][b"bindings"][2][2], {1: b"bind", 2: b"ALT-F", 3: b"CLICK Bar Button:LeftButton"})
        self.assertEqual([o[1] for o in two[b"shared"][b"options"][2].values()], [b"autoLootDefault", b"locked", b"gone"])
        self.assertEqual([o[1] for o in two[b"own"][b"Cat-Caster"][b"options"][2].values()], [b"mapFade"])
        layouts = [list(l.values()) for l in two[b"shared"][b"layouts"][2].values()]
        self.assertEqual([l[0] for l in layouts], [b"First", "My 5 Größe".encode()])
        for number, (_, text) in enumerate(layouts, 2):
            self.assertTrue(text.startswith(b"0 2 0 0 1 8 6 Micro") and text.endswith(b"UIParent %d.0 0.0 -1 $#3#" % number), text)
        self.assertEqual(two[b"own"][b"Cat-Caster"][b"layout"][2][1][1], b"4")
        self.assertEqual((al.edit_mode_layouts(b""), al.active_layout(b""), al.active_layout(b"5 -1 -1")), ([], [], []))
        windows = list(two[b"own"][b"Cat-Caster"][b"chat"][2].values())
        self.assertEqual([w[1] for w in windows], [b"1", b"4", b"11"])
        self.assertEqual(list(windows[1].values()), [b"4", "My Größe".encode(), b"14", b"0", b"0", b"0", b"166", b"0", b"1", b"0", b"0",
                         b"BOTTOMRIGHT", b"-0.006798", b"0.025001", b"429.166992", b"190.833038", b"LOOT SAY"])

    @unittest.skipUnless(shutil.which("luajit"), "luajit isn't installed")
    def test_copy_game_settings_and_undo(self):
        self.game_files()
        self.settings()
        out = subprocess.run(["luajit", str(REPO / "tests/game.lua"), str(REPO / "Game.lua"),
                              str(self.addon.parent / "AccountLink_Settings/Settings.lua"),
                              "ONE", "Ann-Archer", "2#1", "Cat-Caster"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(out.returncode, 0, out.stdout.decode("utf-8", "replace"))

    @unittest.skipUnless(shutil.which("luajit"), "luajit isn't installed")
    def test_addon_takes_it(self):
        al.update()
        out = subprocess.run(["luajit", str(REPO / "tests/addon.lua"), str(REPO / "AccountLink.lua"), str(self.addon / "Data.lua")],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(out.returncode, 0, out.stdout.decode("utf-8", "replace"))


if __name__ == "__main__":
    unittest.main()
