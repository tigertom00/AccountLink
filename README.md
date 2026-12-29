# <img src=".github/icon.jpg" width="40" height="40" align="top" alt=""> AccountLink

Play on more than one account? AccountLink shares addon data between all the accounts you use on the same computer, and copies settings between computers, for **World of Warcraft: Forever** (interface `16001`).

| Addon | What you get on every account |
|---|---|
| Auctionator | Auction prices from all your accounts: scan on one, use them on all |
| Baganator (Syndicator) | Items and gold of your characters on the other accounts |
| BagSync | The same, for BagSync |
| ForeverMail | Those characters in **My Characters** and as suggestions while you type |
| [InstanceTimer](https://github.com/tigertom00/InstanceTimer) | Their dungeon and raid runs, raid lockouts and weekly quest |
| None needed | Their profession cooldowns: transmutes, Mooncloth, Salt Shaker and Dedicated Study |
| None needed | Their rested XP, and whether they have the Legacy perk Well Rested |

Use any of them; the ones you don't have are skipped. It works with any number of accounts, also when they're online at the same time.

## How it works

Addons can't read another account's files, so AccountLink has two parts:

- a small **helper** that runs on your computer, outside the game. When the game saves, it reads your accounts' addon files and writes what each account is missing to `Data.lua` in this folder.
- the **addon**, which brings that in on every login and `/reload`.

The helper also prepares the settings for `/alink copy`. It never changes your saved files, doesn't touch the game while it runs, and sends nothing over the internet. If you [link a folder](#between-computers), your own sync program does send the settings in it.

## Installation

Close the game first. It only finds new addons when it starts.

1. In [WowUp](https://wowup.io), choose **Get Addons**, **Install from URL**, and paste `https://github.com/tigertom00/AccountLink`. It then updates AccountLink too, and the helper goes on with the new version by itself.
   Or download the zip of the [latest release](https://github.com/tigertom00/AccountLink/releases/latest) and unpack it in `World of Warcraft/_forever_/Interface/AddOns/`.
2. Start the helper:
   - **Windows:** install [Python](https://www.python.org/downloads/), then double-click `Install on Windows.bat` in the `helper` folder.
   - **Linux:** run `python3 helper/account_link.py install`. It needs systemd.
   - **Mac:** run `python3 helper/account_link.py watch` and leave it open while you play.
3. Start the game and make sure AccountLink is enabled on every account.

On Windows and Linux the helper starts with your computer from then on. A new account joins by itself after one of its characters has logged out once.

## Using it

There's a minimap button and a plugin for Titan Panel (and other LibDataBroker displays). Left-click copies settings, right-click has the options, and hovering shows how fresh the other accounts' data is.

A second Titan plugin, **AccountLink Gold**, shows your character's gold. Hover it for the gold of all your characters on all accounts, with a total for each account and for everything, and what you earned or lost this session and per hour. A session starts when you log in, and `/reload` doesn't end it. It needs Baganator (Syndicator) or BagSync, which record the gold. A character appears after logging in on it once with one of those.

A third one, **AccountLink Cooldowns**, shows how long until the next profession cooldown is ready. Hover it for each character's, on all accounts. Transmutes that share a cooldown are one line, named after the last one made. Right-click to leave some out, such as the one-hour transmutes. A character appears after logging in on it once, or right away if OneForAll already knows its cooldowns.

**Characters**, from the right-click menu, `/alink chars` or a left-click on the gold or cooldowns plugin, lists everyone on all accounts in one window: level, rested XP, Well Rested, gold, cooldowns, raid lockouts and the weekly quest. Hover a character for the details.

- Rested XP goes on growing while a character is away, so it's worked out from when you left: 5% of a level per 8 hours in an inn or city, a quarter of that outside, up to 150% of a level. Each of the five ranks of Well Rested adds 4% to both, so 180% at most.
- A character's rested XP and Well Rested appear after logging in on it once. If OneForAll already knows its rested XP, that's there right away; a **?** under Well Rested means it isn't known yet.
- Raids and the weekly quest need InstanceTimer, and gold needs Baganator or BagSync.

The game only saves and reads addon data on logout, login and `/reload`. So after a scan, or after moving items:

1. `/reload` or log out on the account where you did it
2. Wait about 15 seconds
3. `/reload` or log in on the other account

| Command | Effect |
|---|---|
| `/alink` | Show how fresh the other accounts' data is |
| `/alink chars` | All characters in one window |
| `/alink copy` | Copy addon settings, key bindings, macros, options, chat windows and Edit Mode layout from another character |
| `/alink undo` | Undo the last copy |
| `/alink addons` | Compare addons with another character's, and turn them on or off |
| `/alink computers` | Share settings with your other computers |
| `/alink button` | Hide or show the minimap button |
| `/alink quiet` | Turn the message at login off or on |
| `/alink prices`, `bagsync`, `baganator`, `mail`, `instances`, `cooldowns` or `rested` | Turn that part off or on for this account |

## Copying settings

`/alink copy` takes over the settings of other addons, such as profiles and window positions, and your key bindings, macros, interface options, chat windows and Edit Mode layout, from a character on another account. Pick the character with **Change**, tick what you want and press **Copy and reload**. `/alink undo` puts back what you had before the last copy.

- `/reload` or log out on the other account first, so its latest changes are saved.
- It works with nearly every addon, because it copies **everything** the addon saved without knowing what it means. That can include progress or history. What's stored under your own characters' names is kept.
- Addons that keep a separate layout for each character, such as Titan Panel, get the other character's layout too. Choose it in that addon's own menu afterwards.
- Positions only match if both accounts use the same resolution and UI scale.
- **Macros** are added to the ones you have. One with the same name is replaced. General macros and the character's own are separate, so you can leave out those for another class.
- **Key bindings** are replaced completely, in the set you're using now: the account's, or the character's own if you have turned that on.
- **Interface options** covers the game's options that differ per account, such as nameplates, camera and auto loot. Graphics and sound aren't listed, because all accounts already share them.
- **Chat windows** covers each window's name, font size, background, place and the kinds of messages in it. The main window's place is part of the Edit Mode layout. Channels such as Trade stay as they are, and so do the text colors.
- **Characters on the same account** are in the list too, for what each character has of its own: character macros, interface options, chat windows and which Edit Mode layout it uses. Addons and general macros aren't offered there, because one account's characters share those files already.
- **Edit Mode layout** adds the layout the other character uses to yours and switches to it, like Edit Mode's own Export and Import. One with the same name is replaced. The game allows five per account. Layouts saved for one character only aren't offered.
- What's on your action bars isn't included, or an addon's data over 2 MB.
- It copies once. Later changes need another copy.

## Between computers

`/alink copy` can also take settings from your other computers, for example from your desktop to your laptop. It works for the same account on both, and for different ones. You need a folder that syncs between them, with Nextcloud, Syncthing, Dropbox or anything like it.

1. Install AccountLink and its helper on each computer.
2. Make a folder for it in the synced one.
3. In the game, type `/alink computers`. Fill in the whole path of that folder and a name for the computer, and press **Save and reload**. Do this on each computer.

You can also do that outside the game: `python3 helper/account_link.py link ~/Nextcloud/AccountLink --name laptop` (on Windows `python` instead of `python3`).

Then, to take over settings:

1. `/reload` or log out on the computer that has them, and wait until the folder has synced
2. Wait about 15 seconds on the other one, then `/reload` there
3. `/alink copy`, and pick a character under `ACCOUNT (computer)`

**No syncing?** Each computer always keeps its file in `Interface/AddOns/AccountLink_Settings/Computers`, called `<name>.accountlink.zip`. Copy it to the same folder on the other computer, with a USB stick for example. The two need different names.

- Nothing changes until you copy, and `/alink undo` works as usual.
- For the same account, what's stored under your characters' names comes from the other computer too. Pick the character you're on to get all of its own settings.
- A laptop and a desktop often differ in resolution or UI scale, and then window positions don't match.
- Prices, items and characters aren't shared between computers, only settings and which addons you use.
- Keep the folder private: it holds your account names, characters, macros and addon settings. Accounts you `ignore` are left out.
- If your sync program only downloads files when they're opened, set the folder to stay on the computer.
- **Stop syncing** in the same window, or `unlink`, removes this computer's file from the synced folder.

## Using the same addons

Settings can only be copied for addons that are installed and turned on. **Addons...** in the copy window, or `/alink addons`, compares yours with those of the character you chose:

- **On there, off here** is ticked already, and **off there, on here** isn't. **Apply and reload** turns the ticked ones on or off for this character only. The copy window then comes back, so you can copy their settings.
- **Not installed here**: click it for the address to download it from. An addon can't download anything itself. If the other addon doesn't say where it's from, you get a search on CurseForge.
- Different versions are shown too, as settings from another version don't always work.
- **Put back** turns everything on and off as it was before.

## Good to know

- Items and gold are as of each character's last logout or `/reload`.
- BagSync and Baganator both list items in tooltips, so with both you see everything twice. Turn tooltips off in one of them.
- Sharing the computer with somebody else? Leave their account out with `python helper/account_link.py ignore ACCOUNT`. Use `status` to see the account names, and `include` to undo it.
- `Data.lua` and the folder `AccountLink_Settings`, which the helper makes next to this one, hold your account names, characters, items and settings. Don't pass them on.
- When one of the other addons changes the way it saves data, that part is left out until AccountLink is updated. The log says so; `status` shows where it is.

## Removing it

Run `Uninstall on Windows.bat`, or `python3 helper/account_link.py uninstall`, and delete the folders `AccountLink` and `AccountLink_Settings`. Characters already brought in stay in BagSync and Baganator, unless you first turn those parts off with `/alink bagsync` and `/alink baganator` and then `/reload`.

## License

MIT, see [LICENSE](LICENSE).
