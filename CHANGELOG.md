# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.04] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Getting games, The library and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.03] - 2026-12-26
### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is now a darker shade, so it stands out from the window behind it. The dark look is unchanged.

## [1.02] - 2026-12-26
### Changed
- When something goes wrong quietly behind the scenes (for example a game file that can't be got from the archive, or an old Ruffle that can't be moved aside), it's now written to the log, so it's easier to find out why. Nothing else changes in how the app works.

## [1.01] - 2026-12-25
### Changed
- **Help** now names every button: Import from Flashpoint..., Untick all, Remove picture, Add folder... and Rescan now.

## [1.00] - 2026-12-17
First release.

### Added
- A library of your Flash games (`.swf`), starting empty: add folders of games (and the folders inside them) or single game files. New games in your folders are found at each start or with Rescan; files that aren't Flash games are left out.
- Game tiles with pictures: a same-named picture beside the game, or one you set (copied into the app's data); a lime play tile otherwise.
- All games, Favourites and Recent tabs; a Type list with counts (Arcade, Puzzle, Platform, Shoot-em-up, Racing, Sports, Strategy, Adventure, Cards and board, Other), guessed from the name and changed any time; search with Clear; sort by name, most played or newest added.
- Details of the game picked: name, type, star, play count, last played, file and size, what the file says (Flash version, stage size, frame rate), Set picture, Remove picture, Open folder, Remove from library (the file is never touched).
- Play in Ruffle, counting plays. Get or update Ruffle: the newest Windows build from Ruffle's GitHub releases (the newest nightly when there's no full release with one) into `%LOCALAPPDATA%\Flash Games Player\Ruffle`, or browse to your own `ruffle.exe`.
- Playing options passed to Ruffle when it has them: full screen, hide its menu bar, scale, quality and volume.
- Where to get games: Add... > Find games... and a link on the empty library open the Flashpoint Archive website (flashpointarchive.org); Help and the README explain downloading .swf files and adding them.
- Import from the Flashpoint Archive (Add... and the empty library): search for Flash games, tick them and import; each is downloaded with all its files into its own folder (Documents\Flash Games, or Change...), with its picture, maker, year, description and a type from its tags. One download at a time, Stop, games already imported marked, plain-words reasons for games that can't be imported, games that need more files get them from the archive the first time they're played (kept for next time). Imported games are played from their old web address through a small file server on this PC (Ruffle --proxy), as the Flashpoint launcher does, so site checks pass; closing the app while one plays asks first. A game's details show Made by and From (opens its Flashpoint page).
- Settings: Games from the Flashpoint Archive shows where imported games are saved, with Change..., Open and back to Documents\Flash Games. Changing it offers to move the games already imported (each game's folder as it is; the library follows; clashes and failures listed; your own games never moved).
- Settings (stays open after Save), light, dark or the same as Windows, slim scroll bars, keyboard keys, Help (F1), About, and the window's size and place remembered.
