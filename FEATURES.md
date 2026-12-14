# Number Go Up: what's in it

A WoW Forever addon (formerly Forever Run Log) that logs every play session ("run") and shows it in an in-game window. Friends who run it share their progress with each other in the background. Open it with `/ngu`, the minimap button or the addons menu.

This file is the short overview. [README.md](README.md) has the details and every command.

## The window

Pages are in a sidebar on the left, grouped:

**Character**
- **This run:** level and XP bar with time to next level, XP and gold per hour, mobs killed, player kills, quests, deaths, gear changes, skill-ups, top mobs, zones, PvP. Rename a run, merge it with the previous one.
- **History:** every run with played time, levels, XP, gold, mobs and PvP. A star marks record runs.
- **Progress:** totals, XP per run as bars, a level timeline (time per level and the zones you levelled in), personal bests.

**Activity**
- **Dungeons:** every dungeon run with time, XP, gold, deaths, bosses, group and loot. Average and best time per dungeon.
- **PvP:** kills, deaths, K/D, kill streaks, a K/D-by-class chart, nemesis, favourite victim, rival, revenge kills, a fight log, fights by zone, duels.
- **Battlegrounds:** a row each for Warsong Gulch, Arathi Basin, Darkspear Islands and Alterac Valley: win rate, honor and Marks of Honor, killing blows, honorable kills, deaths and K/D, time, objectives and your last results. Totals across all of them at the top. Battleground kills are kept apart from world PvP.
- **Economy:** where gold came from and went (loot, quests, vendors, auctions, repairs, training, flights, mail, trades), gathered trade goods and their value, auction sales.

**Social**
- **Friends:** track friends who use the addon and see their level, totals, recent runs and bests, plus your time together.

The header has Recap, Share and New run buttons, and a gear for **Settings**. Drag the bottom-right corner to resize the window. It opens on the page you used last.

## Around the window

- **Kill messages:** a short on-screen message with a sound after each player kill ("Kill streak: 5!", "10 Rogues killed", "Revenge on ...!"), and a red one when the same player keeps killing you.
- **Recap and share:** a run summary popup, and a one-line summary posted to party or guild.
- **Login summary:** a line about your last run in chat when a new run starts.
- **What's new:** tips point at new features after an update, and new pages show NEW.
- **Full names:** Forever characters have surnames. The addon learns full names from guild, friends and chat, and uses them everywhere.

## Profiles

Runs are saved per character. In Settings, **Show stats for** picks what the window adds up: this character, the whole account, or your own profile with the characters you tick. Friends always see the character you're on.

## Upgrading from Forever Run Log

Install Number Go Up next to Forever Run Log and restart the game. On the first login it copies all runs, friends and settings, and turns Forever Run Log off from the next login. Then the old folder can go.

## Settings

Stats profile, kill and death messages (with a test button and sound choice), login summary, sharing with friends, where Share posts, how long in a group counts as playing together, how long a break starts a new run, the minimap button, window size, and the what's-new tips.

## Files

| File | What it does |
| --- | --- |
| `NumberGoUp/Core.lua` | Tracking: sessions and runs, profiles, the Forever Run Log import, XP, gold, mobs, quests, gear, professions, zones, levels, group time, dungeons, PvP fights, full names, personal bests |
| `NumberGoUp/Economy.lua` | Sorts gold changes by the open window (vendor, trainer, AH, mail, trade, flights), gathered goods, prices |
| `NumberGoUp/Sync.lua` | Friends: background addon whispers, chunked summaries, the friend list picker |
| `NumberGoUp/UI.lua` | The window, every page, popups, kill messages, settings, slash commands |
| `dev/tests/` | Runs the addon against a mocked WoW API (`python3 dev/tests/simulate.py`), including two players syncing, plus the upgrade and profile tests |
| `tools/build.py` | Builds the CurseForge zip |
| `curseforge/` | Project page text, logo, upload checklist |

Data is saved in `WTF\Account\<account>\SavedVariables\NumberGoUp.lua`.

## Limits on Forever

- The combat log is closed to addons, so mob kills come from XP chat lines and player kills from honor messages.
- Chat is hidden inside instances, so dungeon loot is found by comparing your bags on entry and exit.
- The game never tells addons who killed you, so "killed you" is a best guess from your target and nearby enemy players.
- Class, level and guild of an enemy are only known if you had them targeted or saw their nameplate.
- Friends only sync while both of you are online. Cross-faction sync doesn't work.

## Versions

- **1.1:** Battlegrounds page
- **1.0:** renamed to Number Go Up, first CurseForge release, stats profiles (character / account / your own), imports Forever Run Log data
- **0.10:** Settings page, kill messages with sound
- **0.9:** PvP page
- **0.8:** sidebar, corner resize, rename runs
- **0.7:** Dungeons page
- **0.6:** Economy page, level timeline, what's-new tips
- **0.5:** wider window, full-list popups, version shown
- **0.4:** PvP tracking, full names, friend sync fixes
- **0.3:** friends, playing together, recap, share, personal bests, zones, notes, merge runs
- **0.2:** in-game window instead of an HTML report
