The Room 3DS Builder
====================
1. Extract the whole zip to a short path, for example C:\TheRoomBuilder
2. Run Build.bat
3. Choose the original SWF (theroom31.swf, 6,576,988 bytes) and press Build. It takes a few minutes.
4. New console: copy the whole "The Room" folder into the 3ds folder of the SD card.
   Updating: replace only the "game" folder in sdmc:/3ds/The Room
5. Start lovepotion.3dsx in The Room from the Homebrew Launcher.

The card should look like this:
    sdmc:/3ds/The Room/lovepotion.3dsx
    sdmc:/3ds/The Room/game/main.lua

You need a 3DS that can run homebrew. LOVE Potion 3.0.2, the program that runs the game, is
included. It is made by the LOVEBrew Team (github.com/lovebrew/lovepotion).

Works offline. The original SWF is not included, and every script, picture and sound of the
original game is made from it. Keep the output private.

What is in here
  build.py, window.py    the build and its window (build.py also runs from a command line)
  generators/            turn the SWF export into Lua and data
  patches.py             small edits on top of the translated scripts
  port/                  the port's own files; edit these, then run build.py with --no-check
  layout/                where each picture goes on the texture pages, and the checksums
  art/dinosaur.png       the port's own dinosaur
  lovepotion/            LOVE Potion 3.0.2 for Nintendo 3DS, unmodified
  tools/                 Python, Java (Temurin), FFDec (GPL 3), ffmpeg (GPL), lz.exe (native/lz.c)
