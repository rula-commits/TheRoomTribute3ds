# Building from source

## Run it without the bundled programs

You need Python 3.12 with `numpy` and `pillow==13.0.0`, Java 21, FFmpeg, a C compiler and FFDec 26.6.0.

    cc -O3 native/lz.c -o lz
    python build.py theroom31.swf "out/The Room/game" --ffdec path/to/ffdec-cli.jar --lz ./lz

Put LÖVE Potion 3.0.2 at `lovepotion/lovepotion.3dsx` first: the build checks for it.
Pillow must be 13.0: version 12 resizes 80 pictures differently and the check fails.

## Change the port

Edit files in `port/`, then run `build.py` with `--no-check`. When the result is good, update the SHA-256 lines in `layout/checksums.txt`.

| Path | What it is |
| --- | --- |
| `port/` | The port's own Lua: input, drawing, saves, menus, fights |
| `generators/` | ActionScript to Lua, clip and timeline data, sound |
| `patches.py` | Two small edits to translated scripts |
| `layout/` | Where each picture goes on the texture pages, and checksums |
| `art/dinosaur.png` | Art for the added dinosaur fight |

## Make the release zip

Next to the repo files, `tools/` holds `python/` (with NumPy and Pillow in `Lib/site-packages`), `java/`, `ffdec/`, `ffmpeg.exe` (from the `imageio-ffmpeg` 0.8.2 wheel) and `lz.exe`. Versions are in `THIRD_PARTY.md`. `lz.exe` was made with:

    python -m ziglang cc -target x86_64-windows-gnu -O3 -s -o tools/lz.exe native/lz.c
