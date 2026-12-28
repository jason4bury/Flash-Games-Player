<p align="center">
  <img src="assets/Flash-Games-Player.png" alt="Flash Games Player icon" width="128">
</p>

# Flash Games Player

Your old Flash games in one tidy library, played with Ruffle.

![Version](https://img.shields.io/badge/version-v1.04-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Flash-Games-Player)

## ✨ Features

Flash Games Player is a PowerShell/WPF tool for the Flash games (`.swf` files) you've kept from the old days. Flash itself was switched off in 2020; [Ruffle](https://ruffle.rs), the free Flash Player emulator, plays most of those games safely on today's Windows. This app keeps them in one library and starts each one in Ruffle with a double-click. No games come with it.

- **Your library**: add a folder of games (every `.swf` in it, and in the folders inside it, comes in) or pick game files one by one. It starts empty: nothing is chosen for you. New games put in your folders turn up each time the app starts, or press **Rescan**. Files that aren't Flash games are left out.
- **Tiles with pictures**: a picture with the same name beside the game (`Moon Miner.swf` and `Moon Miner.png` or `.jpg`) is used by itself, or **Set picture...** for any game (the app keeps a copy). Games with no picture get a lime play tile.
- **All games, Favourites and Recent** tabs; give games a star, and Recent shows what you played last, first.
- **Types** on the left, with how many games of each: Arcade, Puzzle, Platform, Shoot-em-up, Racing, Sports, Strategy, Adventure, Cards and board, and Other. The type is guessed from the game's name when it's added (Other when nothing fits) and changed any time, from the details or by right-clicking a tile.
- **Search** by name or file name (with a Clear button), and **sort** by name, most played or newest added.
- **Details** of the game picked: change its name, type and star, how many times it was played and when, the file and its size, what the file says about itself (Flash version, stage size and frame rate), **Open folder** and **Remove from library** (the file is never touched).
- **Get Ruffle**: if Ruffle isn't on the PC, the app downloads the newest Windows build from [Ruffle's own GitHub releases](https://github.com/ruffle-rs/ruffle/releases) (the newest nightly build if there's no full release with one) into its own folder. Nothing is installed. Or browse to a `ruffle.exe` you already have. **Get or update Ruffle** in Settings checks for a newer one.
- **Playing options** passed to Ruffle: start full screen, hide Ruffle's menu bar, how the game fills the window, quality and volume. Options the Ruffle in use hasn't got are left out (the app reads `ruffle.exe --help`).
- Play counts and last played for every game, **light, dark or the same as Windows**, slim scroll bars, keyboard keys, Help (F1) and About. It remembers the window's size and place.

## 🖼️ Screenshots

![The library](docs/screenshots/library.png)

![The library in the dark look](docs/screenshots/library-dark.png)

![The first start: an empty library](docs/screenshots/first-start.png)

![Importing games from the Flashpoint Archive](docs/screenshots/flashpoint-import.png)

*The games and pictures in the library screenshots are made up for the screenshots. The import screenshot shows real Flashpoint Archive search results; those games belong to their makers.*

### Where to get games

No games yet? **Add... > Import from the Flashpoint Archive...** (also on the empty library) searches the [Flashpoint Archive](https://flashpointarchive.org/), a free, volunteer-run archive of old web games, for Flash games. Tick the games you want and press **Import ticked**: one at a time, each is downloaded from the archive into its own folder (`Documents\Flash Games` unless you choose another), with all of its files kept where the game expects them, and added to your library with its picture, name, maker, year and a type from its tags. Games already in your library are marked. The folder is in **Settings > Games from the Flashpoint Archive** (with **Change...**, **Open** and a button to go back to the default). When you change it, the app asks whether to move the games already imported there; games you added from your own folders are never moved.

Imported games are played from their old web address, as the Flashpoint launcher does: while one plays, the app hands Ruffle the game's files from its folder (through a small server on your PC only), so games that check which site they're on still start. Some games get the rest of their files from the archive the first time you play them, so be online then; they're kept in the game's folder for next time. Keep the app open while a Flashpoint game plays.

The games belong to their makers: you download them from the Flashpoint Archive for your own play, and none come with this app. The import reads the archive's public web pages (there is no public search service), so it can stop working if the archive changes its site. **Add... > Find games...** opens the archive's website, and **From: Flashpoint Archive** in a game's details opens its page there. Flashpoint's own launcher is separate from this app; only Flash games are imported.

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- [Ruffle](https://ruffle.rs) desktop for Windows to play the games. The app can get it for you (about 20 MB, from GitHub), or use one you have.
- Flash games (`.swf` files): your own, or imported from the [Flashpoint Archive](https://flashpointarchive.org/) (needs an internet connection).

## 📦 Installation

1. Download `Flash-Games-Player-v1.04.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Flash Games Player.cmd** in the unzipped folder. It makes a **Flash Games Player** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Flash Games Player.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Flash Games Player v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Flash Games Player.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1` draws the icon in the app's colour (read from `$script:AccentColour` in the main script); it isn't part of the release.

## 🚀 Usage

1. Start Flash Games Player and press **Add...**: **Add a folder of games...** or **Add game files (.swf)...**.
2. If the bottom bar says **Ruffle not found**, press **Get Ruffle** (or, in Settings, **Browse...** to your own `ruffle.exe`).
3. Pick a game and press **Play** (or double-click it, or press Enter). It opens in its own Ruffle window.
4. Give your best games a star, set their types and pictures, and find them again with the tabs, the Type list and Search.

Keys: **Enter** play, **F2** rename, **Delete** remove from the library, **Ctrl+F** search, **Esc** clear the search, **F1** Help.

## ⚙️ Configuration

**Settings** has your games folders (add, remove and rescan; these count straight away), which Ruffle to use (**Browse...**, or empty for the app's own copy or one it finds), **Get or update Ruffle...**, the playing options (full screen, Ruffle's menu bar, scale, quality and volume) and the look (Light, Dark or the same as Windows, used from the next start). Settings stays open after Save.

**Where settings live:** settings, the library and the pictures you set are in `%APPDATA%\Flash Games Player\` (`settings.json`, `library.json`, `pictures\`). Ruffle, when the app gets it, goes in `%LOCALAPPDATA%\Flash Games Player\Ruffle\`. None of it is ever inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it. Your games are only read, never changed or moved. Game saves are kept by Ruffle itself.

The only things that go on the internet are **Get Ruffle** and **Get or update Ruffle**, which ask GitHub for Ruffle's newest release and download it. Nothing else is sent anywhere.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Ruffle is a separate program with its own licences (MIT and Apache 2.0); it isn't part of this tool. Flash is a trademark of Adobe.

Created by Jason Rhodes, built with Claude (Anthropic).
