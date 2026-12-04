# CurseForge upload checklist

Everything CurseForge asks for, and where it is in this repo.

## Create the project (first time only)

| Field | Value |
| --- | --- |
| Game | World of Warcraft |
| Project type | Addons |
| Name | Number Go Up |
| Summary | `curseforge/summary.txt` (max 255 characters, not a copy of the description) |
| Description | `curseforge/description.md` (paste into the editor; it takes Markdown) |
| Avatar | `curseforge/logo.png` (400 x 400 PNG) |
| Main category | Leveling |
| Other categories | PvP, Dungeons & Raids, Auction & Economy |
| License | MIT (`LICENSE`) |
| Source | https://github.com/montrimas/number-go-up-forever (the Source link field, not in the description) |

Moderation rules this was checked against (support.curseforge.com, Moderation policies):

- Name is English, with no game name, class name or version number in it.
- Summary is short and different from the description.
- Description says what the addon does and how to use it. No download links in it.
- Avatar is 400 x 400, not one solid colour, not WebP, and not using anyone else's art. If it was made with an AI image tool, check the current CurseForge policy on AI images first.
- Every file upload has a changelog.
- No copyrighted content: no Blizzard art or sounds are shipped. The addon only uses the game's built-in icons and sounds by ID.
- Data sharing with friends is explained in the description.
- If you add screenshots, use real in-game ones. Anything edited with AI needs a note saying so.

## Upload a file (every release)

1. Run the tests:
   ```
   python dev/tests/simulate.py
   python dev/tests/test_migration_profiles.py
   ```
2. Build: `python tools/build.py` makes `dist/NumberGoUp-<version>.zip`. The zip has a single `NumberGoUp/` folder with the .toc and .lua files, nothing else.
3. On the project, Files > Upload file:
   - File: the zip
   - Display name: `Number Go Up <version>` (or leave it as the file name)
   - Release type: Release
   - Game version: **Forever** (1.60.1). Don't tick Retail or Classic: the addon is built for Forever's API.
   - Changelog: that version's section from `CHANGELOG.md`
4. Moderation usually takes a few hours for a first file.

## After the project exists

- Project ID 1844552 is in the toc (`## X-Curse-Project-ID`) so the CurseForge app can match installs:
  `## X-Curse-Project-ID: <id>` in `NumberGoUp/NumberGoUp.toc`.

## Screenshots worth taking

1. This run page mid-session (shows the XP bar and per-hour numbers).
2. Progress with the XP bars and level timeline.
3. PvP page with the K/D by class chart.
4. Economy page.
5. Friends tab with a friend open.
6. A kill message on screen.
7. Settings with the profile choice.
