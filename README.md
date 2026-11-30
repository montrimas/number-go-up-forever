# Forever Run Log

A WoW: Forever addon that records what you get done each time you play. When you log out, it shows a local HTML page with your XP, levels, quests, kills, loot, gold, gear, reputation and professions for that run, plus your history across all runs.

![report](docs/report.png)

*(Screenshot uses made-up sample data from `tests/simulate.py`.)*

## Install

1. Copy the `ForeverRunLog` folder to
   `World of Warcraft\_forever_\Interface\AddOns\`
2. Log in and play. `/runlog` prints a quick summary of the current run in chat.
3. Log out.

## See the report

Pick one:

- **Automatic:** double-click `report\Watch-RunLog.bat` before you play and leave it running. The report opens in your browser every time you log out.
- **Once:** double-click `report\Open-Report.bat` after you log out.
- **No scripts:** open `report\report.html` and drag in
  `World of Warcraft\_forever_\WTF\Account\<ACCOUNT>\SavedVariables\ForeverRunLog.lua`.

If WoW isn't installed in a standard folder, run it like this:
`Watch-RunLog.bat -WowPath "D:\Games\World of Warcraft"`

The generated report goes to `%LOCALAPPDATA%\ForeverRunLog\report.html`.

## How it works

- WoW only lets addons write files when you log out or `/reload`, so the addon keeps everything in memory and the report updates after logout.
- If you log back in within 20 minutes, both logins count as one run. A `/reload` never starts a new run.
- If the game crashes, any data since the last logout or `/reload` is lost. The run still shows up, ending at the last point the addon saved.

## WoW: Forever notes

- Forever runs on the modern client (interface `16001`), not the Classic client, so Classic-era addons won't load. This addon targets the modern API.
- The combat log is closed to addons, so kills are counted from the "X dies, you gain N experience" chat line. Grey mobs (no XP) aren't counted.
- Inside dungeons, chat text can be hidden from addons ("secret values"), so kills and loot there may be missing. XP, gold, levels, quests, gear and professions come from regular game APIs and are always recorded.
- I couldn't find a Blizzard Web API for Forever characters, so all data comes from inside the game.

## Development

```
pip install lupa
python tests/simulate.py
```

This runs the addon against a fake WoW API (`tests/mock_wow.lua`) over a few sessions, checks the numbers, and writes sample data to `tests/out/ForeverRunLog.lua`. Drop that file on `report.html` to see the report.
