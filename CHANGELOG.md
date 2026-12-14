# Changelog

## 1.1.1

- Fixed battleground results: every match was saved as a win that lasted one second, because the game reports a winner as soon as a match starts. Matches from 1.1.0 show "result not recorded" and don't count toward win rate or time; their kills and honor still count.
- Fixed scoreboard numbers sometimes going blank during a match.
- Each battleground row shows the reputation you gain there (Frostwolf Clan, Warsong Outriders, The Defilers, Darkspear Raiders, or the Alliance ones): total, average a match and your standing.
- "Played with" in battlegrounds only lists friends you track, not the whole raid.
- Lighter in battlegrounds: the scoreboard is read at most every 10 seconds, and kill tracking that battlegrounds don't need is off there.
- New /ngu perf: which addons use the most CPU and memory right now, from the game's addon profiler.

## 1.1.0

- New Battlegrounds page: one row each for Warsong Gulch, Arathi Basin, Darkspear Islands and Alterac Valley with your win rate, honor and Marks of Honor, average and best killing blows, honorable kills, deaths and K/D, average time and fastest win, objectives (flags, bases) and your last results. Totals across all of them at the top. Reads the scoreboard at the end of each match. Open it from the sidebar or with /ngu bg.
- Battleground kills and deaths are kept apart from world PvP. This run, History, Progress, the PvP page, the recap, Share and what friends see count world PvP only; battlegrounds have their own page. Runs from before are split using the fight log. No kill messages inside battlegrounds.

## 1.0.2

- "Per hour" numbers only show once a run has 15 minutes of play, so they don't jump around at the start.
- Time marked AFK no longer counts toward "per hour", the time to next level, or the best XP per hour. Runs show how long you were AFK.

## 1.0.1

- Fixed auction sales from the mailbox: when you collected several sales, only one was counted as an auction sale and the rest showed as plain mail. Now every sale counts, whether you click each mail, use Open All, or another addon collects them.
- Fixed Gathered on the Economy page counting trade goods you bought (auction house, mail, vendors) or got from quests. It now only counts what you loot yourself.
- Fixed player kills going uncounted when the game's "dies, honorable kill" chat line doesn't arrive. The addon now watches the honor counter and names the kill from the enemy you were fighting (target, mouseover or nameplate), or logs it as "someone" if it can't tell. Kill messages show up for these kills too.
- Kill messages only show for interesting kills: revenge, kill streaks, lifetime milestones (counting the honorable kills you had before the addon), firsts and milestones per class or race, and killing the same player for the 3rd, 5th or 10th time. Ordinary kills are still counted and logged, just without a message. "First Mage killed!" style messages only show when you have no older kills.
- Kills nobody could name show in the fight log as one line when they come back to back ("killed 3 unknown players").

## 1.0.0

First release on CurseForge. Forever Run Log is now **Number Go Up**.

- New name. Open it with `/ngu` (`/runlog` still works).
- Stats profiles: in Settings, "Show stats for" switches between this character, your whole account, or your own profile with the characters you pick. Runs are still saved per character, and friends see the character you're on.
- Upgrading from Forever Run Log: install Number Go Up next to it and restart the game. Your runs, friends and settings are copied on the first login, and Forever Run Log is turned off from the next one.
- New users get a short welcome tip instead of the what's-new tour.
- Friend sync uses a new channel, so friends need Number Go Up too (Forever Run Log can't see it).

## 0.10.0

- Settings page (gear button): kill messages, sound, login summary, sharing, Share channel, playing-together time, run break length, minimap button, window size.
- On-screen kill messages with sound, and "killed you" messages.

## 0.9.0

- PvP page: K/D, streaks, K/D by class, nemesis, rivals, revenge kills, fight log, by zone, duels.

## 0.8.0

- Sidebar, corner resize, rename runs.

## 0.7.0

- Dungeons page.

## 0.6.0

- Economy page, level timeline, what's-new tips.

## 0.5.0 and earlier

- Wider window, full-list popups, PvP tracking, full names, friends and sync, recap, share, personal bests, notes, merge runs, the in-game window.
