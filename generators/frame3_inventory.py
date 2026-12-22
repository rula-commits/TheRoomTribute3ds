#!/usr/bin/env python3
"""
frame3_inventory.py - inventory an AS2 timeline script (e.g. FFDec export of frame_3).

Usage:
    python3 -I frame3_inventory.py path/to/frame_3/DoAction.as out_dir/
    (optionally more .as files after the first: other root frames, used only to
     find which functions they call and which timeline vars they touch)

Outputs in out_dir/:
    functions.csv      one row per function: name, start/end line, code lines,
                       params, locals, timeline vars read/written, calls, callers
    timeline_vars.csv  one row per timeline (_root) variable: readers, writers
    callgraph.dot      Graphviz call graph (functions coloured by module)
    modules.md         proposed module groupings with members and line totals
    inventory.json     everything above, machine-readable

Notes on AS2 semantics handled:
  * Code on the root timeline sees root variables WITHOUT the "_root." prefix,
    so bare identifiers that are not params, locals (var), functions or
    built-ins are counted as timeline variables, alongside explicit _root.x.
  * Line counts exclude blank lines and lines that are only braces, matching
    the counting rule used in the port plan.
"""
import csv, json, re, sys
from collections import defaultdict, Counter
from pathlib import Path

KEYWORDS = set("""
break case catch class continue default delete do dynamic else extends false
finally for function get if implements import in instanceof interface intrinsic
new null private public return set static super switch this throw true try
typeof undefined var void while with eval
""".split())

BUILTINS = set("""
Math String Number Array Object Boolean Date Key Mouse Sound Stage System
MovieClip TextField TextFormat SharedObject Color LoadVars XML XMLNode
Selection Function Error NaN Infinity isNaN isFinite parseInt parseFloat
trace int random getTimer setInterval clearInterval escape unescape
gotoAndPlay gotoAndStop play stop nextFrame prevFrame stopAllSounds
getURL loadMovie unloadMovie duplicateMovieClip removeMovieClip attachMovie
createEmptyMovieClip startDrag stopDrag hitTest getProperty setProperty
fscommand chr ord length substring mbchr mbord mbsubstring targetPath
updateAfterEvent arguments toString
_root _global _parent _level0 _x _y _xscale _yscale _rotation _alpha
_visible _width _height _currentframe _totalframes _name _xmouse _ymouse
_quality _framesloaded _target _url _droptarget _focusrect _soundbuftime
""".split())

GROUP_RULES = [  # (module, regex on function name, lowercase) - first match wins
    ("textbox",    r"text|dialog|talk|say|speech|font|line|caption"),
    ("mission",    r"mission|quest|objective|task|goal|flag|event(?!.*hit)"),
    ("collision",  r"wall|collide|collision|bound|solid|floor|area|zone|overlap"),
    ("movement",   r"walk|move|path|goto|look|face|turn|step|run|jump|xy"),
    ("combat",     r"hit|attack|punch|kick|damage|hurt|rage|fight|enemy|hp|health|block|ko"),
    ("camera",     r"camera|scroll|shake|zoom|view|pan"),
    ("audio",      r"sound|music|sfx|volume|mute|song"),
    ("inventory",  r"item|inv|money|cash|buy|shop|store|pick|give|use"),
    ("ui",         r"menu|button|hud|pause|option|cursor|select|screen|fade"),
    ("save",       r"save|load|shared|continue|reset"),
    ("scene",      r"scene|room|level|frame|spawn|init|setup|start|end|cut"),
]

def strip_code(src):
    """Blank out comments and string contents (keep quotes and newlines) so
    brace matching and identifier scans are not fooled."""
    out, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i)); i = j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append("".join(ch if ch == "\n" else " " for ch in src[i:j])); i = j
        elif c in "\"'":
            q, j = c, i + 1
            while j < n and src[j] != q:
                j += 2 if src[j] == "\\" else 1
            j = min(j + 1, n)
            body = src[i + 1:j - 1]
            out.append(q + "".join(ch if ch == "\n" else " " for ch in body) + (q if j <= n else ""))
            i = j
        else:
            out.append(c); i += 1
    return "".join(out)

def code_lines(text):
    return sum(1 for ln in text.splitlines()
               if ln.strip() and not re.fullmatch(r"[{}\s;]*", ln))

FUNC_RE = re.compile(r"\bfunction\s+([A-Za-z_$][\w$]*)\s*\(([^)]*)\)\s*\{")
ANON_RE = re.compile(r"([A-Za-z_$][\w$.]*)\s*=\s*function\s*\(([^)]*)\)\s*\{")

def find_functions(clean):
    """Return list of (name, params, body_start_idx, body_end_idx, header_idx).
    Only top-level named functions (and top-level `x = function(){}`)."""
    funcs, depth, i, n = [], 0, 0, len(clean)
    while i < n:
        if depth == 0:
            m = FUNC_RE.match(clean, i) or ANON_RE.match(clean, i)
            if m and (i == 0 or not (clean[i-1].isalnum() or clean[i-1] in "_$.")):
                name, params = m.group(1), m.group(2)
                j, d = m.end(), 1
                while j < n and d:
                    if clean[j] == "{": d += 1
                    elif clean[j] == "}": d -= 1
                    j += 1
                funcs.append((name, [p.strip().split(":")[0].strip()
                                     for p in params.split(",") if p.strip()],
                              m.end(), j - 1, i))
                i = j
                continue
        c = clean[i]
        if c == "{": depth += 1
        elif c == "}": depth = max(0, depth - 1)
        i += 1
    return funcs

IDENT = re.compile(r"(?<![\w$.])([A-Za-z_$][\w$]*)")

def analyse_body(body, params, all_funcs):
    locals_ = set(re.findall(r"\bvar\s+([A-Za-z_$][\w$]*)", body))
    locals_ |= set(re.findall(r"\bfor\s*\(\s*var\s+([A-Za-z_$][\w$]*)", body))
    nested = set(m.group(1) for m in FUNC_RE.finditer(body))
    scope = set(params) | locals_ | nested
    reads, writes, calls = Counter(), Counter(), Counter()

    # explicit _root.x / _root["x"] (string contents were blanked, so only dotted)
    for m in re.finditer(r"\b_root\.([A-Za-z_$][\w$]*)(\s*(?:[+\-*/%]?=(?!=)|\+\+|--))?", body):
        (writes if m.group(2) else reads)[m.group(1)] += 1
    for m in re.finditer(r"(?:\+\+|--)\s*_root\.([A-Za-z_$][\w$]*)", body):
        writes[m.group(1)] += 1

    # bare identifiers (timeline scope)
    for m in IDENT.finditer(body):
        name = m.group(1)
        if name in KEYWORDS or name in BUILTINS or name in scope:
            continue
        after = body[m.end():m.end() + 3]
        before = body[max(0, m.start() - 2):m.start()]
        if re.match(r"\s*\(", body[m.end():m.end() + 2] or ""):
            if name in all_funcs:
                calls[name] += 1
            continue                          # call to built-in / method
        if re.match(r"\s*:", after) and not re.search(r"\?", body[max(0,m.start()-60):m.start()]):
            continue                          # object literal key or label
        if name in all_funcs:                 # function passed as a value
            calls[name] += 1
            continue
        if re.match(r"\s*(?:[+\-*/%]?=(?!=)|\+\+|--)", after) or before.endswith(("++", "--")):
            writes[name] += 1
        else:
            reads[name] += 1
    return locals_, reads, writes, calls

def group_for(name):
    low = name.lower()
    low = re.sub(r"^f_", "", low)
    for mod, rx in GROUP_RULES:
        if re.search(rx, low):
            return mod
    return None

def refine_groups(funcs, calls, writes, reads):
    """Assign ungrouped functions to the module they talk to most
    (calls in/out + shared timeline vars), iterating a few times."""
    groups = {f: group_for(f) for f in funcs}
    var_owner = defaultdict(Counter)
    for f in funcs:
        if groups[f]:
            for v in writes[f]: var_owner[v][groups[f]] += 2
            for v in reads[f]:  var_owner[v][groups[f]] += 1
    callers = defaultdict(set)
    for f in funcs:
        for g in calls[f]: callers[g].add(f)
    for _ in range(5):
        changed = False
        for f in funcs:
            if groups[f]: continue
            score = Counter()
            for g in list(calls[f]) + list(callers[f]):
                if groups.get(g): score[groups[g]] += 3
            for v in list(writes[f]) + list(reads[f]):
                for mod, w in var_owner[v].items(): score[mod] += w * 0.25
            if score:
                groups[f] = score.most_common(1)[0][0]; changed = True
        if not changed: break
    for f in funcs:
        groups[f] = groups[f] or "misc"
    return groups

def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    main_path, out = Path(sys.argv[1]), Path(sys.argv[2])
    extra = [Path(p) for p in sys.argv[3:]]
    out.mkdir(parents=True, exist_ok=True)
    raw = main_path.read_text(encoding="utf-8", errors="replace")
    clean = strip_code(raw)
    found = find_functions(clean)
    all_funcs = {f[0] for f in found}
    line_of = lambda idx: clean.count("\n", 0, idx) + 1

    info, calls, reads, writes = {}, {}, {}, {}
    dupes = Counter(f[0] for f in found)
    for name, params, b0, b1, h in found:
        body = clean[b0:b1]
        locals_, r, w, c = analyse_body(body, params, all_funcs)
        c.pop(name, None) if False else None   # keep recursion visible
        key = name if dupes[name] == 1 else f"{name}@{line_of(h)}"
        info[key] = dict(name=name, start=line_of(h), end=line_of(b1),
                         lines=code_lines(raw.splitlines() and
                               "\n".join(raw.splitlines()[line_of(h)-1:line_of(b1)])),
                         params=params, locals=sorted(locals_))
        calls[key], reads[key], writes[key] = c, r, w

    # top-level (non-function) code in the main script
    top = list(clean)
    for _, _, b0, b1, h in found:
        for k in range(h, b1 + 1): top[k] = " "
    top_src = "".join(top)
    _, tr, tw, tc = analyse_body(top_src, [], all_funcs)

    # extra frames: who calls what
    ext_calls = Counter()
    for p in extra:
        _, _, _, c = analyse_body(strip_code(p.read_text(encoding="utf-8", errors="replace")),
                                  [], all_funcs)
        ext_calls.update(c)

    funcs = list(info)
    name_to_key = defaultdict(list)
    for k in funcs: name_to_key[info[k]["name"]].append(k)
    callers = defaultdict(set)
    for f in funcs:
        for g in calls[f]:
            for gk in name_to_key[g]: callers[gk].add(f)
    groups = refine_groups(funcs,
                           {f: {gk for g in calls[f] for gk in name_to_key[g]} for f in funcs},
                           writes, reads)

    # timeline variables
    tv = defaultdict(lambda: {"readers": set(), "writers": set()})
    for f in funcs:
        for v in reads[f]:  tv[v]["readers"].add(f)
        for v in writes[f]: tv[v]["writers"].add(f)
    for v in tr: tv[v]["readers"].add("<top-level>")
    for v in tw: tv[v]["writers"].add("<top-level>")

    with open(out / "functions.csv", "w", newline="") as fh:
        wr = csv.writer(fh)
        wr.writerow(["function", "module", "start", "end", "code_lines", "params",
                     "locals", "timeline_reads", "timeline_writes", "calls",
                     "called_by", "called_from_top_level", "called_from_other_frames"])
        for f in sorted(funcs, key=lambda k: info[k]["start"]):
            d = info[f]
            wr.writerow([f, groups[f], d["start"], d["end"], d["lines"],
                         " ".join(d["params"]), " ".join(d["locals"]),
                         " ".join(sorted(reads[f])), " ".join(sorted(writes[f])),
                         " ".join(sorted(calls[f])), " ".join(sorted(callers[f])),
                         tc.get(d["name"], 0), ext_calls.get(d["name"], 0)])

    with open(out / "timeline_vars.csv", "w", newline="") as fh:
        wr = csv.writer(fh)
        wr.writerow(["variable", "n_writers", "n_readers", "writers", "readers",
                     "modules_touching"])
        for v, d in sorted(tv.items(), key=lambda kv: -len(kv[1]["readers"] | kv[1]["writers"])):
            mods = sorted({groups.get(f, "top") for f in d["readers"] | d["writers"]})
            wr.writerow([v, len(d["writers"]), len(d["readers"]),
                         " ".join(sorted(d["writers"])), " ".join(sorted(d["readers"])),
                         " ".join(mods)])

    palette = ["#e6194b", "#3cb44b", "#4363d8", "#f58231", "#911eb4", "#42d4f4",
               "#f032e6", "#bfef45", "#469990", "#9a6324", "#800000", "#808000", "#000075"]
    mods = sorted(set(groups.values()))
    col = {m: palette[i % len(palette)] for i, m in enumerate(mods)}
    with open(out / "callgraph.dot", "w") as fh:
        fh.write("digraph frame3 {\n  rankdir=LR; node [shape=box, style=filled, fontsize=9];\n")
        for m in mods:
            fh.write(f'  subgraph "cluster_{m}" {{ label="{m}"; color="{col[m]}";\n')
            for f in funcs:
                if groups[f] == m:
                    fh.write(f'    "{f}" [fillcolor="{col[m]}40", tooltip="{info[f]["lines"]} lines"];\n')
            fh.write("  }\n")
        for f in funcs:
            for g in sorted(calls[f]):
                for gk in name_to_key[g]:
                    fh.write(f'  "{f}" -> "{gk}";\n')
        fh.write("}\n")

    # module summary
    cross = Counter()
    for f in funcs:
        for g in calls[f]:
            for gk in name_to_key[g]:
                if groups[f] != groups[gk]: cross[(groups[f], groups[gk])] += 1
    by_mod = defaultdict(list)
    for f in funcs: by_mod[groups[f]].append(f)
    total = sum(d["lines"] for d in info.values())
    with open(out / "modules.md", "w") as fh:
        fh.write(f"# frame_3 inventory\n\n{len(funcs)} functions, {total} code lines in "
                 f"functions, {code_lines(top_src)} code lines at top level, "
                 f"{len(tv)} timeline variables.\n\n")
        fh.write("| Module | Functions | Code lines | Timeline vars written |\n|---|---|---|---|\n")
        for m in sorted(by_mod, key=lambda m: -sum(info[f]["lines"] for f in by_mod[m])):
            wv = {v for f in by_mod[m] for v in writes[f]}
            fh.write(f"| {m} | {len(by_mod[m])} | {sum(info[f]['lines'] for f in by_mod[m])} | {len(wv)} |\n")
        fh.write("\n## Cross-module calls (top 25)\n\n| From | To | Calls |\n|---|---|---|\n")
        for (a, b), k in cross.most_common(25):
            fh.write(f"| {a} | {b} | {k} |\n")
        shared = [(v, d) for v, d in tv.items()
                  if len({groups.get(f, 'top') for f in d['writers']}) > 1]
        fh.write(f"\n## Timeline vars written by more than one module ({len(shared)})\n\n")
        for v, d in sorted(shared, key=lambda x: -len(x[1]["writers"]))[:60]:
            fh.write(f"- `{v}`: " + ", ".join(sorted({groups.get(f,'top') for f in d['writers']})) + "\n")
        for m in sorted(by_mod):
            fh.write(f"\n## {m}\n\n")
            for f in sorted(by_mod[m], key=lambda k: info[k]["start"]):
                fh.write(f"- `{f}` ({info[f]['lines']} lines, L{info[f]['start']})\n")
        orphans = [f for f in funcs if not callers[f] and not tc.get(info[f]["name"])
                   and not ext_calls.get(info[f]["name"])]
        fh.write(f"\n## Never called from frame_3 or the extra frames ({len(orphans)})\n\n"
                 "Check these against clip and button scripts before deleting.\n\n")
        for f in sorted(orphans): fh.write(f"- `{f}`\n")

    json.dump({"functions": {f: {**info[f], "module": groups[f],
                                 "reads": sorted(reads[f]), "writes": sorted(writes[f]),
                                 "calls": sorted(calls[f]), "callers": sorted(callers[f])}
                             for f in funcs},
               "timeline_vars": {v: {k: sorted(s) for k, s in d.items()} for v, d in tv.items()},
               "top_level": {"reads": sorted(tr), "writes": sorted(tw), "calls": sorted(tc)}},
              open(out / "inventory.json", "w"), indent=1)
    print(f"{len(funcs)} functions, {total} lines, {len(tv)} timeline vars, "
          f"{len(mods)} modules -> {out}")

if __name__ == "__main__":
    main()