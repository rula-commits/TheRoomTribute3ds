# The Room Tribute for Nintendo 3DS

[Releases](https://github.com/rula-commits/TheRoomTribute3DS/releases) · [Report a bug](https://github.com/rula-commits/TheRoomTribute3DS/issues/new?template=bug.yml)

An unofficial port of the 2010 Flash game **The Room Tribute** to the Nintendo 3DS and 2DS, by **rula-commits**. Explore with the stylus or the buttons, with save slots, a map, hints, reworked fights and a new dinosaur fight.

**[Download the builder for Windows x64](https://github.com/rula-commits/TheRoomTribute3DS/releases/latest/download/TheRoom3DS-Builder.zip)**

The builder turns your own copy of the original SWF into a game folder that runs on the console with LÖVE Potion. It works offline. The original game is not included.

## What you need

- A Windows x64 PC with about 1 GB free
- The original SWF, `theroom31.swf`: 6,576,988 bytes, SHA-256 `22edb61c7d7e463558db7e209ea8c9da52b219e5ef391832efe2dc39dec504c4`. Other versions are refused.
- A 3DS or 2DS that can run homebrew, with an SD card

## Build and install

1. Download `TheRoom3DS-Builder.zip` from [Releases](https://github.com/rula-commits/TheRoomTribute3DS/releases). The "Source code" archives are for developers: they leave out the bundled programs.
2. Extract the whole zip to a short path, for example `C:\TheRoomBuilder`.
3. Run `Build.bat`, choose the SWF and press **Build**. It takes one to three minutes. Wait for "Done".
4. Copy the `The Room` folder it makes into the `3ds` folder of the SD card. There is nothing to install.
5. On the console, start `lovepotion.3dsx` in `The Room` from the Homebrew Launcher.

To update, replace only the `game` folder inside `3ds/The Room`.

The builder checks all 332 files before it says "Done". Keep the folder it makes private: it contains the original game's art, sound and scripts.

## Troubleshooting

| Problem | What to check |
| --- | --- |
| Windows shows a warning | The builder's files are not signed. Check the zip against the SHA-256 on the release page. |
| `Build.bat` asks you to extract the zip | Extract the whole zip, then run `Build.bat` from the extracted folder. |
| "This is not the SWF the port was made from" | Use `theroom31.swf` with the size and SHA-256 listed above. |
| "The output folder is not empty" | Move or delete the old `The Room\game` folder, or choose another output folder. |
| The game shows an error or crashes | Look for `errorlog.txt` in the root of the SD card and attach it to a [bug report](https://github.com/rula-commits/TheRoomTribute3ds/issues/new?template=bug.yml). |
| "files are not as expected", or a step fails | Extract a fresh copy of the zip and build again. If it still fails, [report it](https://github.com/rula-commits/TheRoomTribute3DS/issues/new?template=bug.yml) with the error text. Remove personal paths first. |

## Controls

| Control | Action |
| --- | --- |
| Stylus | Tap to walk, look, use and talk |
| D-pad | Walk; choose in menus |
| Circle Pad | Walk faster |
| A | Interact with what Johnny is facing; confirm; dodge in fights |
| B | Skip the intro or a conversation; back |
| X | Select your held items on the top screen; move through a conversation menu |
| Y | Map |
| L / R | Jump to the previous or next hotspot |
| Start | Pause: save, load, medals, music on/off, debug info |
| Select | Hints |

## Added in this port

- Three save slots, a map, hints and a medal list
- Walking with the buttons and Circle Pad
- Timed dodges, warnings and new odds in turn-based fights: see [docs/combat-system.md](docs/combat-system.md)
- A new dinosaur fight

## Status

The port has been played on a real console through much of the story, and the builder's output has been tested on a console.

## Source and credits

[Build from source](docs/building.md) · [Fight system](docs/combat-system.md) · [Port code](port) · [Converters](generators) · [Third-party programs](THIRD_PARTY.md)

The repository contains the port and the conversion code. The release download adds LÖVE Potion and the conversion tools. `build.py` exports the SWF with FFDec, translates its ActionScript 2 to Lua, converts the sound, packs the pictures into textures, and adds the port's own files from `port/`.

- Original game: Tom Fulp (programming), Jeff Bandelin (art) and Chris O'Neill (music), Newgrounds, 2010
- Added dinosaur art (`art/dinosaur.png`): made with Google Gemini
- LÖVE Potion: LÖVEBrew Team

## Licence

The port's own code is under the MIT licence: see [LICENSE](LICENSE). The licence does not cover the original game, anything built from it, or the bundled programs, which keep their own licences (see [THIRD_PARTY.md](THIRD_PARTY.md)).

## Rights holders

This is an unofficial project. It is not affiliated with or endorsed by Newgrounds, the makers of the film *The Room*, or Nintendo. All names and trademarks belong to their owners.

If you hold rights in the original material and want something reviewed, corrected or removed, [open a rights-holder report](https://github.com/rula-commits/TheRoomTribute3DS/issues/new?template=rights.yml) with the link concerned and a short description. Issues are public, so leave out private contact details, identity documents and game files.
