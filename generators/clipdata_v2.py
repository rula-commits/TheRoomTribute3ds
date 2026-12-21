#!/usr/bin/env python3
"""clipdata_v2.py - Extract sprites, shapes (with origin bounds), per-frame
display-list ops (placements, removals, move-only matrix updates, and color
transforms), button hit areas, and room->shape dependency maps from FFDec's
swf2xml dump (game.xml).

Usage:
  python3 -I tools/clipdata_v2.py game.xml data/clips.lua

Also writes:
  data/timelines.lua       -- Lua display-list ops with moves & color tints
  data/timelines.json      -- JSON mirror for Python tools (atlas packer & frame diff)
  data/room_shapes.json    -- Root frame -> reachable shape IDs & sprite IDs

Op format in T.sprites[sid][frame] and T.root[frame]:
  {depth}                                                      -- remove
  {depth, cid, name|false, x, y, sx, sy, r0, r1, ct|false}     -- place (cid > 0)
  {depth, 0, name|false, x, y, sx, sy, r0, r1, ct|false}       -- move/update (keeps instance)

Where:
  x, y   = translation in Flash stage px (divide by 2 for 0.5x 3DS bottom screen)
  sx, sy = scaleX/scaleY in percent (100 = 1.0), matching AS2 _xscale/_yscale
  r0, r1 = rotateSkew0, rotateSkew1 (raw SWF matrix float, 0 when unrotated)
  ct     = false or {rm, gm, bm, am, ra, ga, ba, aa}
           (multiplicative 0..1, additive -255..255)
"""
import json
import os
import sys
import xml.etree.ElementTree as ET


def lua(v):
    if isinstance(v, dict):
        return "{" + ",".join(
            "[%s]=%s" % (k if isinstance(k, int) else json.dumps(k), lua(x))
            for k, x in v.items()
        ) + "}"
    if isinstance(v, list):
        return "{" + ",".join(lua(x) for x in v) + "}"
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    return json.dumps(v)


def parse_matrix(m):
    if m is None:
        return 0.0, 0.0, 1.0, 1.0, 0.0, 0.0, False
    x = int(m.get("translateX", 0)) / 20.0
    y = int(m.get("translateY", 0)) / 20.0
    sx = float(m.get("scaleX", 1.0)) if m.get("hasScale") == "true" else 1.0
    sy = float(m.get("scaleY", 1.0)) if m.get("hasScale") == "true" else 1.0
    r0 = float(m.get("rotateSkew0", 0.0)) if m.get("hasRotate") == "true" else 0.0
    r1 = float(m.get("rotateSkew1", 0.0)) if m.get("hasRotate") == "true" else 0.0
    return round(x, 2), round(y, 2), round(sx, 5), round(sy, 5), round(r0, 5), round(r1, 5), True


def parse_cxform(tag):
    """Parse CXFORM / CXFORMWITHALPHA from PlaceObject2Tag/PlaceObject3Tag."""
    cx = tag.find("colorTransform")
    if cx is None:
        return False
    has_mult = cx.get("hasMultTerms") == "true"
    has_add = cx.get("hasAddTerms") == "true"
    if not has_mult and not has_add:
        return False
    rm = int(cx.get("redMultTerm", 256)) / 256.0 if has_mult else 1.0
    gm = int(cx.get("greenMultTerm", 256)) / 256.0 if has_mult else 1.0
    bm = int(cx.get("blueMultTerm", 256)) / 256.0 if has_mult else 1.0
    am = int(cx.get("alphaMultTerm", 256)) / 256.0 if has_mult else 1.0
    ra = int(cx.get("redAddTerm", 0)) if has_add else 0
    ga = int(cx.get("greenAddTerm", 0)) if has_add else 0
    ba = int(cx.get("blueAddTerm", 0)) if has_add else 0
    aa = int(cx.get("alphaAddTerm", 0)) if has_add else 0
    if (
        abs(rm - 1) < 1e-4 and abs(gm - 1) < 1e-4 and abs(bm - 1) < 1e-4
        and abs(am - 1) < 1e-4 and ra == 0 and ga == 0 and ba == 0 and aa == 0
    ):
        return False
    return [
        round(rm, 4), round(gm, 4), round(bm, 4), round(am, 4),
        ra, ga, ba, aa,
    ]


def parse_place_op(tag):
    """Return an op list for PlaceObject2Tag / PlaceObject3Tag, or None."""
    d = int(tag.get("depth"))
    has_char = tag.get("placeFlagHasCharacter") == "true"
    has_move = tag.get("placeFlagMove") == "true"
    has_name = tag.get("placeFlagHasName") == "true"
    cid = int(tag.get("characterId", 0)) if has_char else 0
    name = (tag.get("name") or False) if has_name else False
    m = tag.find("matrix")
    x, y, sx, sy, r0, r1, has_mat = parse_matrix(m)
    ct = parse_cxform(tag)

    # Skip pure no-ops
    if not has_char and not has_move and not name and not has_mat and ct is False:
        return None

    # Compact representation matching existing player.lua conventions:
    # place: {depth, cid, name|false, x, y, sx*100, sy*100, r0, r1, ct|false}
    # move:  {depth, 0,   name|false, x|false, y|false, sx*100|false, sy*100|false, r0|false, r1|false, ct|false}
    if has_char and cid != 0:
        op = [d, cid, name, x, y, round(sx * 100, 3), round(sy * 100, 3), r0, r1, ct]
    else:
        if has_mat:
            op = [d, 0, name, x, y, round(sx * 100, 3), round(sy * 100, 3), r0, r1, ct]
        else:
            op = [d, 0, name, False, False, False, False, False, False, ct]

    clip_depth = tag.get("clipDepth")
    if clip_depth and int(clip_depth) > 0:
        op.append(int(clip_depth))
    return op


def main():
    if len(sys.argv) < 3:
        print("Usage: python3 -I tools/clipdata_v2.py game.xml data/clips.lua")
        sys.exit(2)

    dump, clips_out = sys.argv[1], sys.argv[2]
    data_dir = os.path.dirname(os.path.abspath(clips_out))
    os.makedirs(data_dir, exist_ok=True)

    root = ET.parse(dump).getroot()
    tags = root.find("tags")

    # 1. Shape & EditText bounds (with exact origin Xmin, Ymin for rendering)
    shapes_meta = {}   # int cid -> [ox, oy, w, h]
    raw_bounds = {}    # str cid -> [xmin, ymin, xmax, ymax]
    for t in tags:
        ty = t.get("type", "")
        if ty.startswith("DefineShape") or ty == "DefineEditTextTag":
            cid = t.get("shapeId") or t.get("characterID")
            b = t.find("shapeBounds")
            if b is None:
                b = t.find("bounds")
            if cid and b is not None:
                xmin = int(b.get("Xmin", 0)) / 20.0
                ymin = int(b.get("Ymin", 0)) / 20.0
                xmax = int(b.get("Xmax", 0)) / 20.0
                ymax = int(b.get("Ymax", 0)) / 20.0
                raw_bounds[cid] = [xmin, ymin, xmax, ymax]
                shapes_meta[int(cid)] = [
                    round(xmax - xmin, 2),
                    round(ymax - ymin, 2),
                    round(xmin, 2),
                    round(ymin, 2),
                ]

    # 2. Sprites (with move updates & color transforms)
    sprites_meta = {}
    sprites_ops = {}
    sprite_deps = {}   # int sid -> set of child cids

    for t in tags:
        if t.get("type") != "DefineSpriteTag":
            continue
        sid = int(t.get("spriteId"))
        st = t.find("subTags")
        frame = 1
        labels = {}
        kids = {}
        disp = {}
        first = {}
        ops = {}
        deps = set()

        for s in (st if st is not None else []):
            ty = s.get("type")
            if ty == "FrameLabelTag":
                labels.setdefault(s.get("name"), frame)
            elif ty == "RemoveObject2Tag":
                ops.setdefault(frame, []).append([int(s.get("depth"))])
            elif ty in ("PlaceObject2Tag", "PlaceObject3Tag"):
                d = s.get("depth")
                if s.get("characterId") and s.get("characterId") != "0":
                    cid_int = int(s.get("characterId"))
                    disp[d] = str(cid_int)
                    deps.add(cid_int)
                op = parse_place_op(s)
                if op is not None:
                    ops.setdefault(frame, []).append(op)
                if frame == 1 and d in disp and (s.find("matrix") is not None or s.get("characterId")):
                    x, y, sx, sy, r0, r1, _ = parse_matrix(s.find("matrix"))
                    first[d] = (disp[d], x, y, sx, sy)
                n = s.get("name")
                if n and n not in kids:
                    x, y, sx, sy, r0, r1, _ = parse_matrix(s.find("matrix"))
                    kids[n] = {"cid": int(disp[d]) if d in disp else None, "x": x, "y": y, "sx": sx * 100, "sy": sy * 100}
            elif ty == "ShowFrameTag":
                frame += 1

        sprites_meta[sid] = {
            "frames": int(t.get("frameCount", 1)),
            "labels": labels,
            "kids": kids,
            "first": list(first.values()),
        }
        sprites_ops[sid] = ops
        sprite_deps[sid] = deps

    # 3. Sprite bounds (recursive over first-frame placements)
    memo = {}
    def sbounds(cid_str, depth=0):
        if cid_str in raw_bounds:
            return raw_bounds[cid_str]
        if cid_str in memo:
            return memo[cid_str]
        sp = sprites_meta.get(int(cid_str)) if cid_str and cid_str.isdigit() else None
        if not sp or depth > 8:
            return None
        acc = None
        for child_cid, x, y, sx, sy in sp["first"]:
            b = sbounds(child_cid, depth + 1)
            if b:
                xs = sorted([b[0] * sx + x, b[2] * sx + x])
                ys = sorted([b[1] * sy + y, b[3] * sy + y])
                acc = [xs[0], ys[0], xs[1], ys[1]] if acc is None else [
                    min(acc[0], xs[0]), min(acc[1], ys[0]),
                    max(acc[2], xs[1]), max(acc[3], ys[1]),
                ]
        memo[cid_str] = acc
        return acc

    # 4. Root timeline (drop Newgrounds API Connector id 73)
    root_labels = {}
    root_ops = {}
    root_frame_cids = {}  # frame -> set of cids placed on that frame
    frame = 1
    for t in tags:
        ty = t.get("type")
        if ty == "FrameLabelTag":
            root_labels.setdefault(t.get("name"), frame)
        elif ty == "ShowFrameTag":
            frame += 1
        elif ty == "RemoveObject2Tag":
            root_ops.setdefault(frame, []).append([int(t.get("depth"))])
        elif ty in ("PlaceObject2Tag", "PlaceObject3Tag"):
            if t.get("characterId") == "73":
                continue
            op = parse_place_op(t)
            if op is not None:
                root_ops.setdefault(frame, []).append(op)
                if op[1] > 0:
                    root_frame_cids.setdefault(frame, set()).add(op[1])

    # 5. Buttons: hit areas + shape/sprite dependencies
    buttons_hb = {}
    button_deps = {}
    for t in tags:
        if t.get("type") != "DefineButton2Tag":
            continue
        bid = int(t.get("buttonId"))
        acc = None
        deps = set()
        for br in t.iter():
            if br.get("type") != "BUTTONRECORD":
                continue
            cid_s = br.get("characterId")
            if cid_s and cid_s.isdigit():
                deps.add(int(cid_s))
            if br.get("buttonStateHitTest") != "true":
                continue
            b = sbounds(cid_s)
            if not b:
                continue
            x, y, sx, sy, _, _, _ = parse_matrix(br.find("placeMatrix"))
            xs = sorted([b[0] * sx + x, b[2] * sx + x])
            ys = sorted([b[1] * sy + y, b[3] * sy + y])
            acc = [xs[0], ys[0], xs[1], ys[1]] if acc is None else [
                min(acc[0], xs[0]), min(acc[1], ys[0]),
                max(acc[2], xs[1]), max(acc[3], ys[1]),
            ]
        if acc is not None:
            buttons_hb[bid] = [round(v, 2) for v in acc]
        button_deps[bid] = deps

    # 6. Compute per-room reachable shapes & sprites (for per-room atlas packing)
    def expand_deps(seed_cids):
        seen_cids = set()
        shapes = set()
        sprites = set()
        stack = list(seed_cids)
        while stack:
            c = stack.pop()
            if c in seen_cids or c == 73:
                continue
            seen_cids.add(c)
            if c in shapes_meta:
                shapes.add(c)
            if c in sprite_deps:
                sprites.add(c)
                stack.extend(sprite_deps[c])
            if c in button_deps:
                stack.extend(button_deps[c])
        return sorted(shapes), sorted(sprites)

    frame_to_label = {v: k for k, v in root_labels.items()}
    room_shapes = {}
    for fr in range(1, frame):
        name = frame_to_label.get(fr, f"frame_{fr}")
        seeds = set()
        # Active root placements at frame fr (approximate persistent + room-local)
        for d, op in _root_display_at(root_ops, fr).items():
            if op[1] > 0:
                seeds.add(op[1])
        # Also include anything placed directly on frame fr
        seeds.update(root_frame_cids.get(fr, ()))
        sh, sp = expand_deps(seeds)
        room_shapes[name] = {"frame": fr, "shapes": sh, "sprites": sp}

    # 7. Write data/clips.lua
    clips_out_data = {
        "labels": root_labels,
        "shapes": shapes_meta,
        "sprites": {
            sid: {
                "frames": meta["frames"],
                "labels": meta["labels"],
                "kids": meta["kids"],
                "w": round((sbounds(str(sid))[2] - sbounds(str(sid))[0]), 2) if sbounds(str(sid)) else 0,
                "h": round((sbounds(str(sid))[3] - sbounds(str(sid))[1]), 2) if sbounds(str(sid)) else 0,
                "place": [[int(c), x, y, round(sx * 100, 3), round(sy * 100, 3)] for c, x, y, sx, sy in meta["first"]],
            }
            for sid, meta in sprites_meta.items()
        },
        "root": [],
    }
    with open(clips_out, "w", encoding="utf-8") as fh:
        fh.write("-- generated by clipdata_v2.py from swf2xml dump; do not edit\n")
        fh.write("local D = {}\n")
        fh.write("D.labels = " + lua(clips_out_data["labels"]) + "\n")
        fh.write("D.shapes = " + lua(clips_out_data["shapes"]) + "\n")
        fh.write("D.sprites = " + lua(clips_out_data["sprites"]) + "\n")
        fh.write("D.root = {}\n")
        fh.write("return D\n")

    # 8. Write data/timelines.lua
    tl_lua_path = os.path.join(data_dir, "timelines.lua")
    with open(tl_lua_path, "w", encoding="utf-8") as fh:
        fh.write("-- generated by clipdata_v2.py: per-frame display-list ops with moves & color tints\n")
        fh.write("-- op: {depth} remove | {depth, cid, name|false, x, y, sx, sy, r0, r1, ct|false}\n")
        fh.write("local T = {}\n")
        fh.write("T.sprites = {\n")
        for sid in sorted(sprites_ops):
            fh.write(f"[{sid}]={lua(sprites_ops[sid])},\n")
        fh.write("}\n")
        fh.write("T.root = " + lua(root_ops) + "\n")
        fh.write("T.buttons = " + lua(buttons_hb) + "\n")
        fh.write("return T\n")

    # 9. Write data/timelines.json & data/room_shapes.json for Python tools
    with open(os.path.join(data_dir, "timelines.json"), "w", encoding="utf-8") as fh:
        json.dump(
            {
                "labels": root_labels,
                "shapes": {str(k): v for k, v in shapes_meta.items()},
                "sprites": {str(k): {str(f): ops for f, ops in v.items()} for k, v in sprites_ops.items()},
                "root": {str(f): ops for f, ops in root_ops.items()},
                "buttons": {str(k): v for k, v in buttons_hb.items()},
            },
            fh,
            separators=(",", ":"),
        )
    with open(os.path.join(data_dir, "room_shapes.json"), "w", encoding="utf-8") as fh:
        json.dump(room_shapes, fh, indent=2)

    # Stats
    move_ops = sum(
        1 for ops_by_f in sprites_ops.values() for ops in ops_by_f.values()
        for op in ops if len(op) >= 2 and op[1] == 0
    )
    tint_ops = sum(
        1 for ops_by_f in sprites_ops.values() for ops in ops_by_f.values()
        for op in ops if len(op) >= 10 and op[9]
    )
    print(f"Wrote {clips_out}, {tl_lua_path}, timelines.json, room_shapes.json")
    print(f"  shapes={len(shapes_meta)}, sprites={len(sprites_ops)}, buttons={len(buttons_hb)}, rooms={len(room_shapes)}")
    print(f"  move_ops={move_ops}, tint_ops={tint_ops}")


def _root_display_at(root_ops, target_frame):
    disp = {}
    for f in range(1, target_frame + 1):
        for op in root_ops.get(f, ()):
            if len(op) == 1:
                disp.pop(op[0], None)
            elif op[1] != 0:
                disp[op[0]] = op
    return disp


if __name__ == "__main__":
    main()
