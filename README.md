# The Room Tribute 3DS

An unofficial Nintendo 3DS port of the 2010 Flash game **The Room Tribute**, with a Windows builder that makes it from the original SWF.

The original game is not included. The builder needs your own copy of the SWF, and turns it into a game folder that runs on the console with LÖVE Potion.

## What you need

- A 3DS or 2DS that can run homebrew
- Windows x64, with about 1 GB free
- The original SWF, `theroom31.swf`: 6,576,988 bytes, SHA-256 `22edb61c7d7e463558db7e209ea8c9da52b219e5ef391832efe2dc39dec504c4`. Other versions are refused.

## Build and install

1. Download `TheRoom3DS-Builder.zip` from Releases. Do not use the "Source code" archives: they leave out the bundled programs.
2. Extract the whole zip to a short path, for example `C:\TheRoomBuilder`.
3. Run `Build.bat`, choose the SWF and press **Build**. It takes one to three minutes and works offline.
4. Copy the `The Room` folder it makes into the `3ds` folder of the SD card.
5. On the console, start `lovepotion.3dsx` in `The Room` from the Homebrew Launcher.

To update, replace only the `game` folder inside `3ds/The Room`.

The builder checks all 332 files before it says "Done". Keep the folder it makes private: it contains the original game's art, sound and scripts.

## Controls

| Control | Action |
| --- | --- |
| Stylus | Tap to walk, look, use and talk |
| D-pad | Walk; choose in menus |
| Circle Pad | Walk faster |
| A | Interact with what Johnny is facing; confirm; dodge in fights |
| B | Skip the intro or a conversation; back |
| X | Switch to the buttons on the top screen |
| Y | Map |
| L / R | Jump to the previous or next hotspot |
| Start | Pause: save, load, medals, debug info |
| Select | Hints |

## Added in this port

- Three save slots, a map, hints and a medal list
- Walking with the buttons and Circle Pad
- Timed dodges, warnings and new odds in turn-based fights: see [docs/combat-system.md](docs/combat-system.md)
- A new dinosaur fight

## Status

The port has been played on a real console through much of the story. The latest combat changes (v24) and the builder's own output have not been confirmed on a console yet.

## How it works

`build.py` exports the SWF with FFDec, translates its ActionScript 2 to Lua, converts the sound, packs the pictures into textures, and adds the port's own files from `port/`. Details for developers are in [docs/building.md](docs/building.md).

## Credits

- Original game: Tom Fulp (programming), Jeff Bandelin (art) and Chris O'Neill (music), Newgrounds, 2010
- Added dinosaur art (`art/dinosaur.png`): made with Google Gemini
- LÖVE Potion: LÖVEBrew Team
- Bundled programs: see [THIRD_PARTY.md](THIRD_PARTY.md)

## Licence

The port's own code is under the MIT licence: see [LICENSE](LICENSE). The licence does not cover the original game, anything built from it, or the bundled programs, which keep their own licences (see [THIRD_PARTY.md](THIRD_PARTY.md)).

This is an unofficial project. It is not affiliated with or endorsed by Newgrounds, the makers of the film *The Room*, or Nintendo.
