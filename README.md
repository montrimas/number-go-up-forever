# Number Go Up

(Formerly Forever Run Log.) WoW: Forever addon that tracks what you get done each time you play, and shows it in a window in game.

It tracks XP, level, gold, gear changes, kills, profession skill-ups, duels, quests and deaths per run, and keeps the full history so you can see progress over time.

For a short overview of everything, see [FEATURES.md](FEATURES.md).

## Install

Get it from CurseForge, or copy the `NumberGoUp` folder to `World of Warcraft\_forever_\Interface\AddOns\`.

### Upgrading from Forever Run Log

1. Install Number Go Up **next to** Forever Run Log. Don't delete the old `ForeverRunLog` folder yet: Number Go Up copies its data on the first login.
2. Restart the game (a new addon folder needs a full restart, not `/reload`) and log in.
3. Number Go Up copies your runs, friends and settings from every character and turns Forever Run Log off from the next login. Chat says when it's done.
4. After that you can delete the `ForeverRunLog` folder (and its SavedVariables file if you want).

The old data is copied, not moved, so nothing is lost if something goes wrong. Friends need the new addon too: Number Go Up syncs on a new channel, so it can't talk to Forever Run Log.

## Repo layout

| Path | What |
| --- | --- |
| `NumberGoUp/` | The addon. This is the only folder that goes into the CurseForge zip. |
| `dev/tests/` | Simulator and tests (not shipped) |
| `tools/build.py` | Builds `dist/NumberGoUp-<version>.zip` for CurseForge |
| `curseforge/` | Project page text, logo and upload checklist |
| `CHANGELOG.md` | Changes per version (paste into the CurseForge file changelog) |

## Use

- `/ngu` (or `/numbergoup`, or the old `/ngu`) or the minimap button opens the window. Pages are in the sidebar on the left. Drag the bottom-right corner to make the window bigger or smaller (right-click the corner to reset). It opens on the page you used last.
- It's also in the addons menu next to the minimap.
- **This run**: live numbers for the run you're in, with XP and gold per hour, roughly how long until your next level at this pace, and time spent in each zone. Click **Rename** next to the title to give the run a name; it shows in History and the recap too.
- **History**: every run, newest first. A star marks runs that hold a personal best. Hover for the note, click to open.
- **Progress**: totals since you started, XP per run as bars, and your personal bests (best XP/hour, most XP, most gold, most kills, longest run). Click a bar or a best to open that run.

Other commands:

- `/ngu recap` shows a summary of this run. `/ngu recap last` shows the previous one.
- `/ngu share` posts a one-line summary to your party (or raid), or to guild if you're not in a group. Add `guild`, `party` or `say` to pick, or `last` for the previous run, like `/ngu share last guild`.
- `/ngu name <text>` renames this run.
- `/ngu merge` joins this run with the previous one, e.g. after an accidental New run. On the This run page, the **Merge with previous** button does the same for whichever run you're looking at.
- `/ngu new` ends the current run, shows its recap and starts a fresh one.
- `/ngu minimap` hides or shows the minimap button.

The **Recap**, **Share** and **New run** buttons at the top of the window do the same as the commands. They act on the run you're looking at (New run asks you to click twice).

## PvP page

The **PvP** page (in Activity) has your player kills, deaths, K/D, best kill streak, the game's lifetime honorable kills and your duel record. Below that:

- **K/D by class:** a bar per class, deaths to the left in red and kills to the right in green, with the ratio at the end.
- **Rivals:** your nemesis (killed you most), favourite victim, rival (most fights both ways), revenge kills (killing someone who killed you in the last 10 minutes), whether you mostly kill lower or higher levels, and kills with friends in your group.
- **Fight log:** every kill and death with the player's class, level, race, guild, the zone, your level and who you were with.
- **By zone** and **Duels**.

Class, level, race and guild are only known for players you had targeted (or saw a nameplate for). The fight log starts with 0.9; older runs only have counts. Switch between one run and all time with the buttons at the top.

## Kill messages

After each player kill a short message pops up on screen for a few seconds with the most interesting fact about it: "Revenge on ...!", "Kill streak: 5!", "100th player kill!", "First Paladin killed!", "10 Rogues killed", "25 Gnomes killed in total" or "... killed again (3rd time)". Ordinary kills don't get a message. Milestones count the honorable kills you had before the addon. A player who kills you more than once gets a red "... has killed you 3 times". Turn them off in Settings or with `/ngu toasts`.

## Profiles

Runs are always saved per character. A profile picks whose runs the window adds up. Choose it in Settings under **Show stats for**:

- **This character** (default): only the character you're on.
- **Whole account**: every character on the account added up. Runs list who played them, and Progress shows how many characters and your top level.
- **Your own profiles**: click **New**, name it, and tick the characters it should add up (e.g. "Alts"). **Edit** renames it, changes its characters or deletes it. Deleting a profile never deletes runs.

Each character remembers its own choice. Friends always see just the character you're on, whatever profile you view. The login summary, the minimap tooltip and the chat commands (`/ngu recap`, `share`, `name`, `merge`, `new`) also work on the character you're on.

## Settings

The gear button next to the close button opens Settings (or `/ngu settings`):

- the stats profile (see above)
- kill messages and death messages on or off, with a **Test message** button to preview one, and the sound these messages play: PvP warning (default), raid warning, PvP flag captured, or off
- the last-run summary in chat when you log in
- sharing with friends
- where the Share button posts (group else guild, guild, party, say)
- how long in a group counts as playing together (15 min to 2 h, default 1 h)
- how long a break starts a new run (10 min to 2 h, default 20 min)
- the minimap button, resetting the window size, and showing the what's-new tips again

## Dungeons

The **Dungeons** tab lists every dungeon run: when, how long, XP, gold, deaths and who was with you. Hover a run for bosses killed and loot. Going back in within 20 minutes (after a wipe or a corpse run) counts as the same run. "By dungeon" shows how often you've run each one, with your average and best time.

Loot chat is hidden inside instances on Forever, so loot is found by comparing your bags when you enter and leave (green or better), plus any gear you put on inside. Dungeon runs from before 0.7 show time and group only.

## Economy

The **Economy** tab shows where your gold came from and where it went, for one run or all time. Every gold change is sorted by the window you had open: vendor (sold, bought, repairs), trainer, auction house, mailbox (auction sales are told apart from other mail), trade and flight master. Looted gold and quest rewards come from the chat messages. Anything left over shows as "Other", so the totals always match your real gold change. Runs from before 0.6 have no sorting, so their changes show as Other.

It also counts the trade goods you loot (herbs, ore, leather, cloth...) and what they're worth: Auctionator's price if you have it, otherwise the vendor price.

## Level timeline

Progress lists every level: how long it took, when you reached it, and which zones you levelled in. Time before 0.6 is estimated from each session's zones and level-up times. Hover an XP bar to see a run's zones.

## What's new

When you open the window on a new version, a tip points at each new feature, and new tabs get a NEW label until you open them. `/ngu whatsnew` shows the tips again.

## PvP

The **Player kills** tile and the **PvP** box on the This run page show the players you killed and the players who killed you.

- Kills come from the honor messages ("X dies, honorable kill"), with the game's honorable-kill counter as a backup when chat is hidden (battlegrounds). Low-level players give no honor, so an enemy player who is dead when your fight ends counts too.
- The game doesn't tell addons who killed you. When you die, the addon takes your target if it's an enemy player, or an enemy player targeting you. In a battleground, a death with no one to name counts as "someone".
- Duels are still tracked and show at the bottom of the PvP box.

## Playing together

The addon notes who you're grouped with and for how long, and which dungeons you ran with whom. A run where you were grouped with someone for an hour or more shows "with Justas, Vadzis" at the top, and dungeons get a skull in the Zones box (hover to see who was there). The recap, share line and History tooltips include it too.

Forever characters have a surname ("Balys Sruoga"), but the game gives addons only the first name for players around you. The addon fills in full names from your guild and friends lists and from chat (party, guild, whispers...), so group members and friends show up by their full name once it has seen them.

## Friends

The **Friends** tab shows the progress of friends who also use Number Go Up. Click **+ Add friend** and pick someone from your friends list, guild or group, or type a name. Then click a friend to see their level, totals, recent runs, personal bests, and your time together.

Your addons swap a small summary over hidden addon whispers whenever you're both online: level, totals, personal bests and the last 10 runs. Nothing shows in chat. If you track someone who's offline, the "No player named..." error is hidden.

- `/ngu friends` opens the tab. `/ngu add <name>` and `/ngu remove <name>` work too.
- `/ngu sharing` turns sharing your data off (or back on). With it off, friends see "not sharing".

Both of you need the addon. Data only flows while you're both online, so a friend shows their last synced state ("synced 2h ago") until you're online together again.

When you log in and a new run starts, the chat shows a one-line summary of your last run.

Best XP/hour only counts runs of 30 minutes or more, so a quick 5-minute login doesn't set a silly record.

## What counts as a run

A run starts when you log in. If you log back in within 20 minutes it continues the same run, and a `/reload` never starts a new one.

The data lives in the addon's SavedVariables (`WTF\Account\<ACCOUNT>\SavedVariables\NumberGoUp.lua`). WoW writes that file on logout or `/reload`, so if the game crashes, the last bit since then is lost.

## Limits on Forever

Forever runs on the modern client (interface `16001`), so it has the modern addon restrictions:

- The combat log is closed to addons, so kills come from the "X dies, you gain N experience" message. Grey mobs (no XP) don't count.
- Inside dungeons, chat messages can be hidden from addons, so kills there may be missing. XP, gold, level, gear and professions don't depend on chat and are always right.
- Duels are read from the "X has defeated Y in a duel" message, so they only count when you're one of the two players.

## Tests

```
pip install lupa
python dev/tests/simulate.py
python dev/tests/test_migration_profiles.py [path/to/ForeverRunLog.lua]
python dev/tests/test_mail.py
python dev/tests/test_pvp.py
python dev/tests/test_rates.py
python dev/tests/test_bg.py
```

`simulate.py` runs the addon against a fake WoW API (`dev/tests/mock_wow.lua`) over a few sessions: logins, a `/reload`, a crash, kills hidden inside a dungeon, and duels. It checks the numbers, then opens the window and prints what each tab shows, the recap popup, and the lines `/ngu share` sends to chat. A second client (Justas) is started to check that two players' addons sync with each other.

`test_migration_profiles.py` loads a Forever Run Log save file (a made-up one, or a real one if you pass its path), starts Number Go Up next to it and checks everything is copied and the old addon gets turned off. Then it checks the stats profiles.

## Releasing on CurseForge

1. Bump `## Version` in `NumberGoUp/NumberGoUp.toc` and add the version to `CHANGELOG.md`.
2. Run the tests, then `python tools/build.py`. It makes `dist/NumberGoUp-<version>.zip` with just the `NumberGoUp` folder inside.
3. Upload that zip on CurseForge (game version: Forever), paste the version's changelog. See `curseforge/UPLOAD.md` for the first upload.
