# Forever Run Log

WoW: Forever addon that tracks what you get done each time you play, and shows it in a window in game.

It tracks XP, level, gold, gear changes, kills, profession skill-ups, duels, quests and deaths per run, and keeps the full history so you can see progress over time.

## Install

Copy the `ForeverRunLog` folder to `World of Warcraft\_forever_\Interface\AddOns\`.

## Use

- `/runlog` or the minimap button opens the window. It's also in the addons menu next to the minimap.
- **This run**: live numbers for the run you're in.
- **History**: every run, newest first. Click one to see its details.
- **Progress**: totals since you started, plus XP per run as bars. Click a bar to open that run.

Other commands:

- `/runlog new` starts a fresh run without logging out.
- `/runlog minimap` hides or shows the minimap button.

## What counts as a run

A run starts when you log in. If you log back in within 20 minutes it continues the same run, and a `/reload` never starts a new one.

The data lives in the addon's SavedVariables (`WTF\Account\<ACCOUNT>\SavedVariables\ForeverRunLog.lua`). WoW writes that file on logout or `/reload`, so if the game crashes, the last bit since then is lost.

## Limits on Forever

Forever runs on the modern client (interface `16001`), so it has the modern addon restrictions:

- The combat log is closed to addons, so kills come from the "X dies, you gain N experience" message. Grey mobs (no XP) don't count.
- Inside dungeons, chat messages can be hidden from addons, so kills there may be missing. XP, gold, level, gear and professions don't depend on chat and are always right.
- Duels are read from the "X has defeated Y in a duel" message, so they only count when you're one of the two players.

## Tests

```
pip install lupa
python tests/simulate.py
```

This runs the addon against a fake WoW API (`tests/mock_wow.lua`) over a few sessions: logins, a `/reload`, a crash, kills hidden inside a dungeon, and duels. It checks the numbers, then opens the window and prints what each tab shows.
