#!/usr/bin/env python3
"""Rebuild The Room (3DS port) from the original SWF.

    python build.py theroom31.swf output_folder [--ffdec path/to/ffdec-cli.jar]

The kit holds only the port's own files. All of the game's scripts, pictures and sound
come from the SWF given by the user. Steps: see STEPS at the bottom.
"""
import argparse, ctypes, hashlib, os, re, shutil, struct, subprocess, sys, time
import concurrent.futures as cf
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SWF_SHA256 = "22edb61c7d7e463558db7e209ea8c9da52b219e5ef391832efe2dc39dec504c4"
P = lambda *a: os.path.join(*a)
NT = os.name == "nt"
QUIET = {"creationflags": 0x08000000} if NT else {}      # no console windows popping up
PYTHON = P(os.path.dirname(sys.executable), "python.exe") if NT else sys.executable


def bundled(*path, fallback):
    f = P(HERE, "tools", *path)
    return f if os.path.exists(f) else fallback


class BuildError(Exception):
    pass


def run(cmd, what):
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", **QUIET)
    if r.returncode:
        raise BuildError(f"{what} failed:\n{(r.stderr or r.stdout)[-1500:]}")
    return r.stdout


def gen(name, *args):
    return run([PYTHON, "-I", "-X", "utf8", P(HERE, "generators", name + ".py"), *args], name)


# --- small hand edits on top of the translated scripts live in patches.py
def unix_newlines(folder):
    """Windows writes CRLF in text files; the port uses LF everywhere."""
    for d, _, files in os.walk(folder):
        for f in files:
            if f.endswith((".lua", ".json")):
                b = open(P(d, f), "rb").read()
                if b"\r\n" in b:
                    open(P(d, f), "wb").write(b.replace(b"\r\n", b"\n"))


def apply_patches(out):
    sys.path.insert(0, HERE)
    import patches
    for path, old, new in patches.PATCHES:
        f = P(out, path)
        s = open(f, encoding="utf-8", newline="").read()
        if s.count(old) != 1:
            raise BuildError(f"patch for {path} matches {s.count(old)} places, expected 1")
        open(f, "w", encoding="utf-8", newline="").write(s.replace(old, new))


# --- textures -------------------------------------------------------------------------------
XS = np.array([(i & 1) | ((i >> 1) & 2) | ((i >> 2) & 4) for i in range(64)])
YS = np.array([((i >> 1) & 1) | ((i >> 2) & 2) | ((i >> 3) & 4) for i in range(64)])
ENTRY = re.compile(r"\[(\d+)\]=\{(\d+),(\d+),(\d+),(\d+),(\d+),")


def write_t3x(path, img, lz):
    """RGBA8 .t3x, LZ11, rows stored bottom-up (renderer.lua pageFlip)."""
    h = img.shape[0]
    t = img[::-1].reshape(h // 8, 8, 128, 8, 4).transpose(0, 2, 1, 3, 4)
    raw = t[:, :, YS, XS][..., ::-1].tobytes()
    out = subprocess.run([lz], input=raw, capture_output=True, check=True, **QUIET).stdout
    head = struct.pack("<HBBB", 1, 7 | {1024: 7, 512: 6}[h] << 3, 0, 0) + struct.pack("<6H", 1024, h, 0, 0, 1024, 1024)
    with open(path, "wb") as fh:
        fh.write(head + out)


class Shapes:
    def __init__(self, folder):
        self.folder, self.cache = folder, {}

    def get(self, sid):
        if sid not in self.cache:
            im = Image.open(P(self.folder, f"{sid}.png")).convert("RGBA")
            for f in (0.5, None):
                f = f or min(1.0, 1020 / max(im.size))
                size = max(1, int(round(im.width * f))), max(1, int(round(im.height * f)))
                if size != im.size:
                    im = im.resize(size, Image.Resampling.LANCZOS)
            self.cache[sid] = np.array(im)
        return self.cache[sid]


def compose(entries, npages, get):
    """entries: (id, page, x, y, w, h). A picture whose size does not fit its slot stops the build."""
    bottom = [0] * npages
    for _, p, _, y, _, h in entries:
        bottom[p - 1] = max(bottom[p - 1], y + h)
    pages = [np.zeros((1024, 1024, 4), np.uint8) for _ in range(npages)]
    for sid, p, x, y, w, h in entries:
        im = get(sid)
        if im.shape[:2] != (h, w):
            raise BuildError(f"picture {sid} is {im.shape[1]}x{im.shape[0]}, the layout expects {w}x{h}")
        pages[p - 1][y:y + h, x:x + w] = im
    return pages


def build_textures(work, out, lz, say):
    shapes = Shapes(P(work, "shapes"))
    dst = P(out, "assets", "atlases"); os.makedirs(dst, exist_ok=True)
    text = open(P(HERE, "layout", "atlases.lua"), encoding="utf-8").read()
    heads = list(re.finditer(r'\["(\w+)"\]=\{\["pages"\]=\{([^}]*)\}', text))
    small = set(open(P(HERE, "layout", "half_pages.txt"), encoding="utf-8").read().split())   # 1024x512 pages
    jobs, seen = [], 0
    ex = cf.ThreadPoolExecutor(max(1, os.cpu_count() or 1))

    def emit(names, pages):
        for name, img in zip(names, pages):
            jobs.append(ex.submit(write_t3x, P(dst, name + ".t3x"), img[:512] if name in small else img, lz))
        while len(jobs) > 8:
            jobs.pop(0).result()

    for i, m in enumerate(heads):
        end = heads[i + 1].start() if i + 1 < len(heads) else len(text)
        entries = [tuple(map(int, e.groups())) for e in ENTRY.finditer(text, m.end(), end)]
        names = re.findall(r"assets/atlases/(\w+)\.png", m.group(2))
        emit(names, compose(entries, len(names), shapes.get)); seen += len(entries)
        say(f"  {m.group(1)}: {len(entries)} pictures, {len(names)} pages")

    # the dinosaur fight has its own set: original pictures plus the port's own dinosaur art
    text = open(P(HERE, "layout", "dino_fight_atlas.lua"), encoding="utf-8").read()
    entries = [tuple(map(int, e.groups())) for e in ENTRY.finditer(text)]
    art = np.array(Image.open(P(HERE, "art", "dinosaur.png")).convert("RGBA"))
    quads = {m.group(1): [int(float(v)) for v in m.group(2).split(",")[:4]] for m in re.finditer(
        r'\["([^"]+)"\] = \{([^}]*)\}', open(P(HERE, "port", "data", "dino_atlas.lua"), encoding="utf-8").read())}
    keys = sorted(quads)

    def get(sid):
        if sid <= 90000:
            return shapes.get(sid)
        x, y, w, h = quads[keys[sid - 90001]]
        return art[y:y + h, x:x + w]
    names = re.findall(r"assets/atlases/(\w+)\.png", text)
    emit(names, compose(entries, len(names), get))
    for j in jobs:
        j.result()
    ex.shutdown()
    say(f"  {seen + len(entries)} pictures in total")


PLAYER_SHA256 = "2ea6697a73e379d7ff7bdfa45bd82b04416a904d73f73f7c1f62b72f743e335c"      # LOVE Potion 3.0.2


def self_check(out):
    """Compare with the known good build. Sound files only need to exist: encoders differ slightly."""
    bad, known = [], set()
    player = P(HERE, "lovepotion", "lovepotion.3dsx")
    if not os.path.isfile(player) or hashlib.sha256(open(player, "rb").read()).hexdigest() != PLAYER_SHA256:
        bad.append("lovepotion.3dsx (missing or different in the builder)")
    for line in open(P(HERE, "layout", "checksums.txt"), encoding="utf-8").read().splitlines():
        want, path = line.split("  ", 1); f = P(out, *path.split("/")); known.add(path)
        if not os.path.isfile(f) or os.path.getsize(f) == 0:
            bad.append(path + " (missing)")
        elif want != "present" and hashlib.sha256(open(f, "rb").read()).hexdigest() != want:
            bad.append(path + " (different)")
    for d, _, files in os.walk(out):
        bad += [r + " (unexpected)" for r in (os.path.relpath(P(d, f), out).replace(os.sep, "/") for f in files) if r not in known]
    if bad:
        raise BuildError(f"{len(bad)} files are not as expected:\n" + "\n".join(bad[:15]))
    return len(known)


# --- build ----------------------------------------------------------------------------------
def build(swf, out, ffdec=None, java=None, lz=None, ffmpeg=None, work=None, say=print, check=True):
    ffdec = ffdec or P(HERE, "tools", "ffdec", "ffdec-cli.jar")
    java = java or bundled("java", "bin", "java.exe", fallback="java")
    ffmpeg = ffmpeg or bundled("ffmpeg.exe", fallback="ffmpeg")
    lz = lz or P(HERE, "tools", "lz.exe" if NT else "lz")
    t0 = time.time()
    if hashlib.sha256(open(swf, "rb").read()).hexdigest() != SWF_SHA256:
        raise BuildError("This is not the SWF the port was made from (theroom31.swf, 6,576,988 bytes).")
    if os.path.isdir(out) and os.listdir(out):
        raise BuildError(f"The output folder is not empty: {out}")
    for tool in (java, ffmpeg):
        if not shutil.which(tool):
            raise BuildError(f"{tool} was not found")
    final = out                                     # moved there only when everything worked
    work = work or P(os.path.dirname(final), "theroom_builder_temp")
    shutil.rmtree(work, ignore_errors=True)
    out = P(work, "game")
    for d in ("inv", "data"):
        os.makedirs(P(work, d))
    for d in ("engine", "story", "scripts", "data", "assets/audio"):
        os.makedirs(P(out, d))
    ff = [java, "-Xmx2g", "-Djava.awt.headless=true", "-jar", ffdec]
    dump, exp = P(work, "dump.xml"), P(work, "export")

    say("1/6 Unpacking the SWF")
    run(ff + ["-swf2xml", swf, dump], "FFDec dump")
    run(ff + ["-format", "shape:png", "-export", "script,shape", exp, swf], "FFDec export")
    scripts = P(exp, "scripts"); os.rename(P(exp, "shapes"), P(work, "shapes"))
    main_as = P(scripts, "frame_3", "DoAction.as")

    say("2/6 Translating the scripts")
    inv = P(work, "inv"); rooms = P(inv, "rooms.csv")
    gen("rootplace", dump, P(inv, "root.json"))
    gen("frame3_inventory", main_as, inv)
    gen("rooms", dump, scripts, P(inv, "inventory.json"), P(inv, "r1.csv"), P(inv, "root.json"))
    gen("refine", main_as, P(inv, "inventory.json"), P(inv, "r1.csv"), rooms)
    gen("build_engine", main_as, P(out, "engine"))
    gen("build_story", main_as, rooms, P(out, "story"))
    gen("build_scripts", scripts, dump, P(out, "scripts"))
    unix_newlines(out)
    apply_patches(out)

    say("3/6 Reading the animations")
    gen("clipdata_v2", dump, P(work, "data", "clips.lua"))
    for f in ("clips.lua", "timelines.lua"):
        shutil.copy(P(work, "data", f), P(out, "data", f))

    say("4/6 Converting the sound")
    gen("extract_audio", dump, P(work, "audio"))
    mp3 = sorted(f for f in os.listdir(P(work, "audio")) if f.endswith(".mp3"))
    audio = P(out, "assets", "audio")
    with cf.ThreadPoolExecutor(os.cpu_count() or 1) as ex:
        list(ex.map(lambda f: run([ffmpeg, "-y", "-loglevel", "error", "-i", P(work, "audio", f), "-c:a", "libvorbis",
                                   "-q:a", "4", P(audio, f[:-4] + ".ogg")], "ffmpeg " + f), mp3))
    shutil.copy(P(work, "audio", "manifest.json"), audio)
    gen("extract_framesounds", dump, out)

    say("5/6 Building the textures")
    build_textures(work, out, lz, say)

    unix_newlines(out)
    say("6/6 Adding the port's own files")
    shutil.copytree(P(HERE, "port"), out, dirs_exist_ok=True, copy_function=shutil.copy)
    for f in ("atlases.lua", "dino_fight_atlas.lua"):
        shutil.copy(P(HERE, "layout", f), P(out, "data", f))
    if check:
        say(f"Checked {self_check(out)} files")
    if os.path.isdir(final):
        os.rmdir(final)                             # empty, checked at the start
    os.rename(out, final)
    player = P(os.path.dirname(final), "lovepotion.3dsx")          # runs the game folder beside it
    if os.path.basename(final) == "game" and not os.path.exists(player):
        shutil.copyfile(P(HERE, "lovepotion", "lovepotion.3dsx"), player)
    shutil.rmtree(work, ignore_errors=True)
    say(f"Done in {time.time() - t0:.0f} s: {final}")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("swf"); ap.add_argument("out")
    ap.add_argument("--ffdec")
    ap.add_argument("--java"); ap.add_argument("--ffmpeg")
    ap.add_argument("--lz")
    ap.add_argument("--no-check", action="store_true", help="after changing the port files")
    a = ap.parse_args()
    try:
        build(os.path.abspath(a.swf), os.path.abspath(a.out), a.ffdec, a.java, a.lz, a.ffmpeg, check=not a.no_check)
    except BuildError as e:
        sys.exit("ERROR: " + str(e))
