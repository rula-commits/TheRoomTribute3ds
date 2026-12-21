#!/usr/bin/env python3
"""extract_audio.py - Extract embedded DefineSound MP3 tags and SoundStreamBlock
cutscene audio directly from FFDec's swf2xml dump (game.xml).

Usage:
  python3 tools/extract_audio.py game.xml assets/audio

Outputs:
  assets/audio/<name>.mp3               -- 99 DefineSound tags (convert to .ogg with ffmpeg)
  assets/audio/stream_sprite_<sid>.mp3  -- 18 SoundStreamBlock sprite streams
  assets/audio/manifest.json            -- metadata (rate, samples, duration, linkage name)

To convert to OGG for LÖVE / LÖVE Potion (optional, requires ffmpeg on PATH):
  python3 tools/extract_audio.py game.xml assets/audio --ogg
"""
import argparse
import base64
import json
import os
import shutil
import subprocess
import xml.etree.ElementTree as ET


RATE_MAP = {0: 5512, 1: 11025, 2: 22050, 3: 44100}


def read_payload(tag, *field_names):
    """Read a hex or base64 payload from either an XML attribute or a child element."""
    for name in field_names:
        val = tag.get(name)
        if not val:
            el = tag.find(name)
            if el is not None:
                val = el.text or el.get("data") or el.get("value")
        if val:
            txt = "".join(val.split())
            if not txt:
                continue
            try:
                return bytes.fromhex(txt)
            except ValueError:
                return base64.b64decode(txt)
    return b""


def convert_to_ogg(mp3_path):
    ogg_path = os.path.splitext(mp3_path)[0] + ".ogg"
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-i", mp3_path, "-c:a", "libvorbis", "-q:a", "4", ogg_path],
        check=False,
    )


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("xml", help="Path to game.xml from FFDec swf2xml")
    ap.add_argument("out_dir", default="assets/audio", nargs="?")
    ap.add_argument("--ogg", action="store_true", help="Convert extracted MP3s to OGG via ffmpeg")
    args = ap.parse_args()

    os.makedirs(args.out_dir, exist_ok=True)
    root = ET.parse(args.xml).getroot()
    tags = root.find("tags")

    # Map character IDs -> ExportAssets linkage names
    names = {}
    for t in tags:
        if t.get("type") == "ExportAssetsTag":
            t_tags = t.find("tags")
            t_names = t.find("names")
            if t_tags is not None and t_names is not None:
                for cid_el, name_el in zip(t_tags, t_names):
                    if cid_el.text and name_el.text:
                        names[cid_el.text.strip()] = name_el.text.strip()

    sounds = []
    streams = []
    has_ffmpeg = args.ogg and shutil.which("ffmpeg") is not None

    for t in tags:
        ty = t.get("type", "")
        if ty == "DefineSoundTag":
            sid = t.get("soundId")
            fmt = int(t.get("soundFormat", -1))
            rate = RATE_MAP.get(int(t.get("soundRate", 3)), 44100)
            sample_count = int(t.get("soundSampleCount", 0))
            duration = round(sample_count / rate, 2) if rate else 0

            raw = read_payload(t, "soundData", "data")
            # Format 2 = MP3 (first 2 bytes in SWF DefineSound are SeekSamples)
            if fmt == 2 and len(raw) > 2:
                raw = raw[2:]

            ext = "mp3" if fmt == 2 else "bin"
            lname = names.get(sid, f"sound_{sid}")
            safe = "".join(c if c.isalnum() or c in "_-" else "_" for c in lname)
            out_path = os.path.join(args.out_dir, f"{safe}.{ext}")

            if raw:
                with open(out_path, "wb") as fh:
                    fh.write(raw)
                if has_ffmpeg and fmt == 2:
                    convert_to_ogg(out_path)

            sounds.append({
                "id": int(sid) if sid and sid.isdigit() else sid,
                "name": lname,
                "format": fmt,
                "rate_hz": rate,
                "duration_s": duration,
                "bytes": len(raw),
                "kind": "stream" if duration >= 20 else "static",
                "file": os.path.basename(out_path),
            })
        elif ty == "DefineSpriteTag":
            spid = t.get("spriteId")
            st = t.find("subTags")
            if st is None:
                continue
            chunks = []
            for s in st:
                if s.get("type") == "SoundStreamBlockTag":
                    b = read_payload(s, "streamSoundData", "data")
                    # Skip 4-byte MP3 StreamBlock header (sampleCount + seekSamples)
                    if len(b) > 4:
                        chunks.append(b[4:])
            if chunks:
                out_path = os.path.join(args.out_dir, f"stream_sprite_{spid}.mp3")
                blob = b"".join(chunks)
                with open(out_path, "wb") as fh:
                    fh.write(blob)
                if has_ffmpeg:
                    convert_to_ogg(out_path)
                streams.append({
                    "sprite_id": int(spid) if spid and spid.isdigit() else spid,
                    "blocks": len(chunks),
                    "bytes": len(blob),
                    "file": os.path.basename(out_path),
                })

    manifest_path = os.path.join(args.out_dir, "manifest.json")
    with open(manifest_path, "w", encoding="utf-8") as fh:
        json.dump({"sounds": sounds, "streams": streams}, fh, indent=2)

    written_sounds = sum(1 for s in sounds if s["bytes"] > 0)
    print(
        f"Extracted {written_sounds}/{len(sounds)} DefineSound clip(s) "
        f"and {len(streams)} sprite audio stream(s) -> {args.out_dir}"
    )
    if args.ogg and not has_ffmpeg:
        print("Note: --ogg requested but ffmpeg was not found on PATH; kept .mp3 files.")


if __name__ == "__main__":
    main()