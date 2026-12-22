#!/usr/bin/env python3
"""
as2lua.py - translate FFDec-decompiled ActionScript 2 into Lua 5.1 that runs on
the as2 runtime (as2.lua).

Usage:
    python3 -I as2lua.py in.as out.lua [--names f1,f2,...] [--this G|self]
      --names  only emit these top-level functions (default: all)
      --this   what `this` means: G (root timeline, default) or self

Conventions of the output:
  * Root timeline variables and functions live in the table G (the old _root).
  * Function params and `var` locals become Lua locals.
  * Member access is nil-safe like Flash: (x or NIL).y, and method calls go
    through as2.m(obj, "name", ...), which does nothing when obj or the method
    is missing.
  * Conditions use as2.t() for Flash truthiness (0, "", NaN, undefined false)
    unless the expression is already boolean.
  * `+` uses as2.add() unless both sides are known numbers; relational
    operators use as2.lt/le/gt/ge unless both sides are known numbers.
  * Arrays are 0-based as2.Array objects; `.length` goes through as2.len().

Anything the translator cannot express faithfully raises TranslateError with
the line number, so it never silently emits wrong code.
"""
import re, sys

class TranslateError(Exception):
    pass

# ---------------------------------------------------------------- lexer
TOKEN_RE = re.compile(r"""
 (?P<ws>\s+)
|(?P<comment>//[^\n]*|/\*.*?\*/)
|(?P<num>0[xX][0-9a-fA-F]+|(?:\d+\.\d*|\.\d+|\d+)(?:[eE][+-]?\d+)?)
|(?P<str>"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*')
|(?P<id>[A-Za-z_$][\w$]*)
|(?P<op>>>>=|===|!==|>>>|<<=|>>=|==|!=|<=|>=|&&|\|\||\+\+|--|\+=|-=|\*=|/=|%=|&=|\|=|\^=|<<|>>|[{}()\[\];,.?:+\-*/%<>=!~&|^])
""", re.S | re.X)

WORD_OPS = {"and": "&&", "or": "||", "not": "!", "add": "+", "eq": "==", "ne": "!=",
            "lt": "<", "gt": ">", "le": "<=", "ge": ">="}

class Tok:
    __slots__ = ("kind", "val", "line")
    def __init__(s, kind, val, line): s.kind, s.val, s.line = kind, val, line
    def __repr__(s): return f"{s.kind}:{s.val}@{s.line}"

def lex(src):
    toks, pos, line = [], 0, 1
    while pos < len(src):
        m = TOKEN_RE.match(src, pos)
        if not m:
            raise TranslateError(f"line {line}: cannot lex {src[pos:pos+20]!r}")
        k = m.lastgroup; v = m.group(k)
        if k not in ("ws", "comment"):
            if k == "id" and v in WORD_OPS:
                k, v = "op", WORD_OPS[v]
            toks.append(Tok(k, v, line))
        line += v.count("\n"); pos = m.end()
    toks.append(Tok("eof", "", line))
    return toks

def unescape(s):
    body, out, i = s[1:-1], [], 0
    esc = {"n": "\n", "t": "\t", "r": "\r", "b": "\b", "f": "\f", "\\": "\\", "'": "'", '"': '"', "0": "\0"}
    while i < len(body):
        c = body[i]
        if c == "\\" and i + 1 < len(body):
            n = body[i + 1]
            if n == "x":
                out.append(chr(int(body[i+2:i+4], 16))); i += 4; continue
            if n == "u":
                out.append(chr(int(body[i+2:i+6], 16))); i += 6; continue
            out.append(esc.get(n, n)); i += 2; continue
        out.append(c); i += 1
    return "".join(out)

# ---------------------------------------------------------------- parser
# AST nodes are tuples: (kind, line, ...)
BIN_PREC = {"||": 1, "&&": 2, "|": 3, "^": 4, "&": 5,
            "==": 6, "!=": 6, "===": 6, "!==": 6,
            "<": 7, ">": 7, "<=": 7, ">=": 7, "instanceof": 7,
            "<<": 8, ">>": 8, ">>>": 8, "+": 9, "-": 9, "*": 10, "/": 10, "%": 10}
ASSIGN_OPS = {"=", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>=", ">>>="}

class Parser:
    def __init__(s, toks): s.t, s.i = toks, 0
    def peek(s, o=0): return s.t[s.i + o]
    def next(s): t = s.t[s.i]; s.i += 1; return t
    def at(s, v, kind=None):
        t = s.peek(); return t.val == v and (kind is None or t.kind == kind) and t.kind in ("op", "id")
    def eat(s, v):
        t = s.next()
        if t.val != v: raise TranslateError(f"line {t.line}: expected {v!r}, got {t.val!r}")
        return t
    def opt(s, v):
        if s.at(v): s.i += 1; return True
        return False

    def program(s):
        out = []
        while s.peek().kind != "eof": out.append(s.statement())
        return out

    def block(s):
        if s.at("{"):
            s.next(); out = []
            while not s.at("}"): out.append(s.statement())
            s.next(); return out
        return [s.statement()]

    def statement(s):
        t = s.peek(); v = t.val
        if t.kind == "op" and v == ";": s.next(); return ("empty", t.line)
        if t.kind == "op" and v == "{": return ("block", t.line, s.block())
        if t.kind == "id":
            if v == "function" and s.peek(1).kind == "id":
                s.next(); name = s.next().val; params = s.params(); body = s.block()
                return ("funcdecl", t.line, name, params, body)
            if v == "var":
                s.next(); decls = []
                while True:
                    n = s.next().val
                    if s.opt(":"): s.next()
                    init = s.assign_expr() if s.opt("=") else None
                    decls.append((n, init))
                    if not s.opt(","): break
                s.opt(";"); return ("var", t.line, decls)
            if v == "if":
                s.next(); s.eat("("); c = s.expr(); s.eat(")"); a = s.block(); b = None
                if s.at("else"): s.next(); b = s.block()
                return ("if", t.line, c, a, b)
            if v == "while":
                s.next(); s.eat("("); c = s.expr(); s.eat(")"); return ("while", t.line, c, s.block())
            if v == "do":
                s.next(); body = s.block(); s.eat("while"); s.eat("("); c = s.expr(); s.eat(")"); s.opt(";")
                return ("dowhile", t.line, body, c)
            if v == "for":
                s.next(); s.eat("(")
                # for (var x in obj) / for (x in obj)
                j = s.i + (1 if s.at("var") else 0)
                if s.t[j].kind == "id" and s.t[j + 1].val == "in":
                    isvar = s.at("var"); s.i = j; name = s.next().val; s.eat("in"); obj = s.expr(); s.eat(")")
                    return ("forin", t.line, name, isvar, obj, s.block())
                init = None
                if not s.at(";"):
                    init = s.statement_noterm()
                s.eat(";"); cond = None if s.at(";") else s.expr(); s.eat(";")
                step = None if s.at(")") else s.expr(); s.eat(")")
                return ("for", t.line, init, cond, step, s.block())
            if v == "return":
                s.next()
                e = None if (s.at(";") or s.at("}")) else s.expr()
                s.opt(";"); return ("return", t.line, e)
            if v == "break": s.next(); s.opt(";"); return ("break", t.line)
            if v == "continue": raise TranslateError(f"line {t.line}: continue is not supported")
            if v == "switch":
                s.next(); s.eat("("); d = s.expr(); s.eat(")"); s.eat("{"); cases = []
                while not s.at("}"):
                    if s.at("case"): s.next(); val = s.expr(); s.eat(":")
                    else: s.eat("default"); s.eat(":"); val = None
                    body = []
                    while not (s.at("case") or s.at("default") or s.at("}")): body.append(s.statement())
                    cases.append((val, body))
                s.next(); return ("switch", t.line, d, cases)
        e = s.expr(); s.opt(";")
        return ("expr", t.line, e)

    def statement_noterm(s):
        if s.at("var"):
            line = s.next().line; decls = []
            while True:
                n = s.next().val; init = s.assign_expr() if s.opt("=") else None
                decls.append((n, init))
                if not s.opt(","): break
            return ("var", line, decls)
        return ("expr", s.peek().line, s.expr())

    def params(s):
        s.eat("("); ps = []
        while not s.at(")"):
            ps.append(s.next().val)
            if s.opt(":"): s.next()
            s.opt(",")
        s.next()
        if s.opt(":"): s.next()
        return ps

    def expr(s):
        e = s.assign_expr()
        if s.at(","):
            items = [e]
            while s.opt(","): items.append(s.assign_expr())
            return ("seq", e[1], items)
        return e

    def assign_expr(s):
        lhs = s.ternary()
        t = s.peek()
        if t.kind == "op" and t.val in ASSIGN_OPS:
            s.next(); rhs = s.assign_expr()
            return ("assign", t.line, t.val, lhs, rhs)
        return lhs

    def ternary(s):
        c = s.binary(1)
        if s.at("?"):
            line = s.next().line; a = s.assign_expr(); s.eat(":"); b = s.assign_expr()
            return ("cond", line, c, a, b)
        return c

    def binary(s, minp):
        left = s.unary()
        while True:
            t = s.peek()
            op = t.val if t.kind in ("op", "id") else None
            p = BIN_PREC.get(op)
            if p is None or p < minp: return left
            s.next(); right = s.binary(p + 1)
            left = ("bin", t.line, op, left, right)

    def unary(s):
        t = s.peek()
        if t.kind == "op" and t.val in ("!", "-", "+", "~"):
            s.next(); return ("un", t.line, t.val, s.unary())
        if t.kind == "op" and t.val in ("++", "--"):
            s.next(); return ("preinc", t.line, t.val, s.unary())
        if t.kind == "id" and t.val in ("typeof", "delete", "void"):
            s.next(); return ("un", t.line, t.val, s.unary())
        if t.kind == "id" and t.val == "new":
            s.next(); callee = s.primary()
            while s.at("."): s.next(); callee = ("member", t.line, callee, s.next().val)
            args = s.args() if s.at("(") else []
            return s.postfix(("new", t.line, callee, args))
        return s.postfix(s.primary())

    def args(s):
        s.eat("("); out = []
        while not s.at(")"):
            out.append(s.assign_expr()); s.opt(",")
        s.next(); return out

    def postfix(s, e):
        while True:
            t = s.peek()
            if t.kind == "op" and t.val == ".":
                s.next(); n = s.next()
                e = ("member", n.line, e, n.val)
            elif t.kind == "op" and t.val == "[":
                s.next(); k = s.expr(); s.eat("]"); e = ("index", t.line, e, k)
            elif t.kind == "op" and t.val == "(":
                e = ("call", t.line, e, s.args())
            elif t.kind == "op" and t.val in ("++", "--"):
                s.next(); e = ("postinc", t.line, t.val, e)
            else:
                return e

    def primary(s):
        t = s.next()
        if t.kind == "num":
            v = t.val
            return ("num", t.line, str(int(v, 16)) if v.lower().startswith("0x") else v)
        if t.kind == "str": return ("str", t.line, unescape(t.val))
        if t.kind == "op" and t.val == "(":
            e = s.expr(); s.eat(")"); return ("paren", t.line, e)
        if t.kind == "op" and t.val == "[":
            items = []
            while not s.at("]"): items.append(s.assign_expr()); s.opt(",")
            s.next(); return ("arraylit", t.line, items)
        if t.kind == "op" and t.val == "{":
            items = []
            while not s.at("}"):
                k = s.next(); key = unescape(k.val) if k.kind == "str" else k.val
                s.eat(":"); items.append((key, s.assign_expr())); s.opt(",")
            s.next(); return ("objlit", t.line, items)
        if t.kind == "id":
            if t.val == "function":
                params = s.params(); body = s.block(); return ("funcexpr", t.line, params, body)
            if t.val in ("true", "false"): return ("bool", t.line, t.val)
            if t.val in ("undefined", "null"): return ("nil", t.line)
            return ("name", t.line, t.val)
        raise TranslateError(f"line {t.line}: unexpected {t.val!r}")

# ---------------------------------------------------------------- emitter
LUA_KEYWORDS = set("and break do else elseif end false for function if in local nil not or repeat return then true until while goto".split())
GLOBAL_FUNCS = {  # bare Flash globals -> as2 runtime
    "random": "as2.random", "int": "as2.int", "trace": "as2.trace", "isNaN": "as2.isNaN",
    "parseInt": "as2.parseInt", "parseFloat": "as2.parseFloat", "String": "as2.String",
    "Number": "as2.Number", "Boolean": "as2.t", "getTimer": "as2.getTimer",
    "stopAllSounds": "as2.stopAllSounds", "setInterval": "as2.setInterval",
    "clearInterval": "as2.clearInterval", "escape": "as2.escape", "unescape": "as2.unescape",
    "fscommand": "as2.noop", "updateAfterEvent": "as2.noop", "getURL": "as2.noop",
    "removeMovieClip": "as2.removeMovieClip", "startDrag": "as2.noop", "stopDrag": "as2.noop",
}
GLOBAL_OBJS = {"Math": "as2.Math", "Key": "as2.Key", "Mouse": "as2.Mouse", "Stage": "as2.Stage",
               "SharedObject": "as2.SharedObject", "Sound": "as2.Sound", "Array": "as2.Array",
               "Object": "as2.Object", "Infinity": "math.huge", "NaN": "(0/0)",
               "System": "as2.System", "Selection": "as2.Selection", "com": "as2.com"}
CONSTRUCTORS = {"Array": "as2.Array", "Object": "as2.Object", "Sound": "as2.Sound",
                "Date": "as2.Date", "Color": "as2.Color", "String": "as2.String"}
# Flash's own clip properties: always numbers on a clip, NaN on a missing one
# (as2.NIL), so plain Lua arithmetic is safe. Custom fields go through helpers.
NUM_MEMBERS = {"_x", "_y", "_xscale", "_yscale", "_width", "_height", "_alpha", "_rotation",
               "_currentframe", "_totalframes", "_xmouse", "_ymouse"}

BUILTIN_PROPS = {p.lower(): p for p in ("_x", "_y", "_xscale", "_yscale", "_width", "_height", "_alpha",
    "_rotation", "_visible", "_currentframe", "_totalframes", "_name", "_target", "_xmouse", "_ymouse",
    "_droptarget", "_framesloaded", "_url", "_quality", "_highquality", "_focusrect", "_soundbuftime")}
TIMELINE_METHODS = {"stop", "play", "gotoAndStop", "gotoAndPlay", "nextFrame", "prevFrame", "removeMovieClip",
                    "swapDepths", "getDepth", "hitTest", "duplicateMovieClip", "attachMovie", "createEmptyMovieClip"}

def prop(n):
    return BUILTIN_PROPS.get(n.lower(), n) if n.startswith("_") else n

def luastr(s):
    out = ['"']
    for ch in s:
        o = ord(ch)
        if ch == '"': out.append('\\"')
        elif ch == "\\": out.append("\\\\")
        elif ch == "\n": out.append("\\n")
        elif ch == "\r": out.append("\\r")
        elif ch == "\t": out.append("\\t")
        elif o < 32: out.append("\\%d" % o)
        elif o > 126: out.append("".join("\\%d" % b for b in ch.encode("utf-8")))
        else: out.append(ch)
    out.append('"'); return "".join(out)

def ident(n):
    n = n.replace("$", "_S_")
    return n + "_" if n in LUA_KEYWORDS or n in ("G", "NIL", "as2") else n

def key(n):  # property access
    return "." + n if re.fullmatch(r"[A-Za-z_]\w*", n) and n not in LUA_KEYWORDS else "[" + luastr(n) + "]"

class Emitter:
    def __init__(s, this="G", root_names=None, prefix="G"):
        # prefix: where unqualified names live. "G" for root timeline code
        # (frame_3, root frames); "self" for clip, button and clip-event code.
        s.this = this; s.prefix = prefix; s.scopes = []; s.out = []; s.ind = 0
        s.root_names = root_names or set()
        s.warnings = []

    def w(s, line):
        # Lua 5.1 reads "f()\n(x).y = 1" as a call; end the previous statement first.
        if line.startswith("(") and s.out:
            prev = s.out[-1].rstrip()
            if not re.search(r"(\bthen|\bdo|\belse|\brepeat|function\([^)]*\))$", prev):
                s.out[-1] = prev + ";"
        s.out.append("  " * s.ind + line)
    def is_local(s, n): return any(n in sc for sc in s.scopes)

    # ---- expressions
    def numeric(s, e):
        k = e[0]
        if k == "num": return True
        if k == "paren": return s.numeric(e[2])
        if k == "un" and e[2] == "-": return s.numeric(e[3])
        if k == "bin" and e[2] in ("-", "*", "/", "%"): return True
        if k == "bin" and e[2] == "+": return s.numeric(e[3]) and s.numeric(e[4])
        if k == "member" and e[3] in NUM_MEMBERS: return True
        if k == "call" and e[2][0] == "member" and e[2][2] == ("name", 0, "Math"): return True
        if k == "call" and e[2][0] == "member" and e[2][2][0] == "name" and e[2][2][2] == "Math": return True
        if k == "call" and e[2][0] == "name" and e[2][2] in ("random", "int"): return True
        return False

    def stringy(s, e):
        return e[0] == "str" or (e[0] == "bin" and e[2] == "+" and (s.stringy(e[3]) or s.stringy(e[4])))

    def boolean(s, e):
        k = e[0]
        if k == "bool": return True
        if k == "paren": return s.boolean(e[2])
        if k == "un" and e[2] == "!": return True
        if k == "bin" and e[2] in ("==", "!=", "===", "!==", "<", ">", "<=", ">=", "&&", "||"): return True
        return False

    def cond(s, e):
        k = e[0]
        if k == "paren": return s.cond(e[2])
        if k == "bin" and e[2] == "&&": return "(" + s.cond(e[3]) + " and " + s.cond(e[4]) + ")"
        if k == "bin" and e[2] == "||": return "(" + s.cond(e[3]) + " or " + s.cond(e[4]) + ")"
        if k == "un" and e[2] == "!": return "not " + s.cond(e[3])
        if k == "bool": return e[2]
        c = s.ex(e)
        return c if s.boolean(e) else "as2.t(" + c + ")"

    def base(s, e):
        """Expression used as the object of a member access: nil-safe."""
        if e[0] == "name" and e[2] in ("_root", "_level0", "_global"): return "G"
        if e[0] == "name" and e[2] == "this": return s.this
        if e[0] == "name" and e[2] in GLOBAL_OBJS: return GLOBAL_OBJS[e[2]]
        return "(" + s.ex(e) + " or NIL)"

    def ex(s, e):
        k = e[0]
        if k == "num": return e[2]
        if k == "str": return luastr(e[2])
        if k == "bool": return e[2]
        if k == "nil": return "nil"
        if k == "paren": return "(" + s.ex(e[2]) + ")"
        if k == "name":
            n = e[2]
            if s.is_local(n): return ident(n)
            if n in ("_root", "_level0", "_global"): return "G"
            if n == "this": return s.this
            if n == "_parent": return "(" + s.this + "._parent)"
            if n.startswith("_") and n.lower() in BUILTIN_PROPS and s.prefix != "G":
                return s.prefix + key(BUILTIN_PROPS[n.lower()])
            if n in GLOBAL_FUNCS: return GLOBAL_FUNCS[n]
            if n in GLOBAL_OBJS: return GLOBAL_OBJS[n]
            return s.prefix + key(n)
        if k == "member":
            obj, prop = e[2], e[3]
            prop = globals()["prop"](prop)
            if prop == "length": return "as2.len(" + s.ex(obj) + ")"
            b = s.base(obj)
            return b + key(prop)
        if k == "index":
            b = s.base(e[2]); return b + "[" + s.ex(e[3]) + "]"
        if k == "call": return s.call(e)
        if k == "new":
            callee, args = e[2], e[3]
            a = ", ".join(s.ex(x) for x in args)
            if callee[0] == "name" and callee[2] in CONSTRUCTORS: return CONSTRUCTORS[callee[2]] + "(" + a + ")"
            return "as2.new(" + s.ex(callee) + (", " + a if a else "") + ")"
        if k == "arraylit": return "as2.arr(" + ", ".join(s.ex(x) for x in e[2]) + ")"
        if k == "objlit":
            return "{" + ", ".join(("" if re.fullmatch(r"[A-Za-z_]\w*", kk) and kk not in LUA_KEYWORDS else "") +
                                   (kk if re.fullmatch(r"[A-Za-z_]\w*", kk) and kk not in LUA_KEYWORDS else "[" + luastr(kk) + "]") +
                                   " = " + s.ex(v) for kk, v in e[2]) + "}"
        if k == "funcexpr": return s.func(None, e[2], e[3], expr=True)
        if k == "un":
            op, a = e[2], e[3]
            if op == "!": return "not " + s.cond(a)
            if op == "-": return "-" + s.ex(a) if s.numeric(a) else "-as2.num(" + s.ex(a) + ")"
            if op == "+": return "as2.num(" + s.ex(a) + ")"
            if op == "typeof": return "as2.typeof(" + s.ex(a) + ")"
            raise TranslateError(f"line {e[1]}: unary {op} not supported")
        if k == "bin":
            op, a, b = e[2], e[3], e[4]
            if op in ("&&", "||"):
                return "as2." + ("land" if op == "&&" else "lor") + "(" + s.ex(a) + ", function() return " + s.ex(b) + " end)"
            if op == "+":
                if s.numeric(a) and s.numeric(b): return s.ex(a) + " + " + s.ex(b)
                if s.stringy(a) or s.stringy(b): return "as2.str(" + s.ex(a) + ") .. as2.str(" + s.ex(b) + ")"
                return "as2.add(" + s.ex(a) + ", " + s.ex(b) + ")"
            if op in ("-", "*", "/"):
                ea = s.ex(a) if s.numeric(a) else "as2.num(" + s.ex(a) + ")"
                eb = s.ex(b) if s.numeric(b) else "as2.num(" + s.ex(b) + ")"
                return ea + " " + op + " " + eb
            if op == "%": return "as2.mod(" + s.ex(a) + ", " + s.ex(b) + ")"
            if op in ("==", "==="):
                if b[0] == "nil": return s.ex(a) + " == nil"
                if a[0] in ("num", "str", "bool") or b[0] in ("num", "str", "bool"): return s.ex(a) + " == " + s.ex(b)
                return "as2.eq(" + s.ex(a) + ", " + s.ex(b) + ")"
            if op in ("!=", "!=="):
                if b[0] == "nil": return s.ex(a) + " ~= nil"
                if a[0] in ("num", "str", "bool") or b[0] in ("num", "str", "bool"): return s.ex(a) + " ~= " + s.ex(b)
                return "not as2.eq(" + s.ex(a) + ", " + s.ex(b) + ")"
            if op in ("<", ">", "<=", ">="):
                if s.numeric(a) and s.numeric(b): return s.ex(a) + " " + op + " " + s.ex(b)
                fn = {"<": "lt", ">": "gt", "<=": "le", ">=": "ge"}[op]
                return "as2." + fn + "(" + s.ex(a) + ", " + s.ex(b) + ")"
            raise TranslateError(f"line {e[1]}: binary {op} not supported")
        if k == "cond":
            return "as2.sel(" + s.cond(e[2]) + ", " + s.ex(e[3]) + ", " + s.ex(e[4]) + ")"
        if k in ("assign", "postinc", "preinc", "seq"):
            raise TranslateError(f"line {e[1]}: {k} used as a value is not supported")
        raise TranslateError(f"line {e[1]}: expression {k} not supported")

    def call(s, e):
        callee, args = e[2], e[3]
        a = [s.ex(x) for x in args]
        if callee[0] == "member":
            obj, m = callee[2], callee[3]
            if obj[0] == "name" and obj[2] in GLOBAL_OBJS and not s.is_local(obj[2]):
                return GLOBAL_OBJS[obj[2]] + key(m) + "(" + ", ".join(a) + ")"
            if obj[0] == "name" and obj[2] in ("_root", "_level0") and not s.is_local(obj[2]):
                return "as2.fcall(G" + key(m) + (", " if a else "") + ", ".join(a) + ")"
            return "as2.m(" + s.ex(obj) + ", " + luastr(m) + (", " if a else "") + ", ".join(a) + ")"
        if callee[0] == "name":
            n = callee[2]
            if not s.is_local(n) and s.prefix != "G" and n in TIMELINE_METHODS:
                return "as2.m(" + s.prefix + ", " + luastr(n) + (", " if a else "") + ", ".join(a) + ")"
            if not s.is_local(n) and n in GLOBAL_FUNCS: return GLOBAL_FUNCS[n] + "(" + ", ".join(a) + ")"
            if not s.is_local(n) and s.prefix == "G" and n in s.root_names: return "G" + key(n) + "(" + ", ".join(a) + ")"
        return "as2.fcall(" + s.ex(callee) + (", " if a else "") + ", ".join(a) + ")"

    # ---- statements
    def lvalue(s, e):
        k = e[0]
        if k == "name":
            n = e[2]
            if s.is_local(n): return ident(n)
            if n in ("_root", "this"): raise TranslateError(f"line {e[1]}: cannot assign to {n}")
            if n.startswith("_") and n.lower() in BUILTIN_PROPS: n = BUILTIN_PROPS[n.lower()]
            return s.prefix + key(n)
        if k == "member":
            if e[3] == "length": return None  # handled by caller
            return s.base(e[2]) + key(prop(e[3]))
        if k == "index":
            kx = e[3]
            ks = s.ex(kx) if kx[0] in ("num", "str") or s.numeric(kx) else "as2.k(" + s.ex(kx) + ")"
            return s.base(e[2]) + "[" + ks + "]"
        if k == "paren": return s.lvalue(e[2])
        raise TranslateError(f"line {e[1]}: cannot assign to {k}")

    def assign_stmt(s, op, lhs, rhs, line):
        if lhs[0] == "member" and lhs[3] == "length":
            if op != "=": raise TranslateError(f"line {line}: compound assignment to length")
            s.w("as2.setlen(" + s.ex(lhs[2]) + ", " + s.ex(rhs) + ")"); return
        if rhs[0] == "assign":
            s.assign_stmt(rhs[2], rhs[3], rhs[4], line)
            rhs = rhs[3]
        lv = s.lvalue(lhs)
        if op == "=": s.w(lv + " = " + s.ex(rhs)); return
        bop = op[:-1]
        s.w(lv + " = " + s.ex(("bin", line, bop, lhs, ("paren", line, rhs))))

    def stmt(s, st):
        k = st[0]; line = st[1]
        if k == "empty": return
        if k == "block":
            s.w("do"); s.ind += 1; s.scopes.append(set())
            for x in st[2]: s.stmt(x)
            s.scopes.pop(); s.ind -= 1; s.w("end"); return
        if k == "funcdecl":
            name = st[2]
            if s.scopes:
                s.scopes[-1].add(name); s.w("local " + ident(name))
                s.w(ident(name) + " = " + s.func(name, st[3], st[4]))
            else:
                s.w(s.prefix + key(name) + " = " + s.func(name, st[3], st[4]))
            return
        if k == "var":
            for n, init in st[2]:
                if s.scopes:
                    if s.is_local(n):
                        if init is not None: s.w(ident(n) + " = " + s.ex(init))
                    else:
                        s.scopes[-1].add(n)
                        s.w("local " + ident(n) + ("" if init is None else " = " + s.ex(init)))
                elif init is not None:  # `var x;` on the timeline leaves x as it is
                    s.w(s.prefix + key(n) + " = " + s.ex(init))
            return
        if k == "expr":
            e = st[2]
            if e[0] == "assign": s.assign_stmt(e[2], e[3], e[4], line); return
            if e[0] in ("postinc", "preinc"):
                op = "+=" if e[2] == "++" else "-="
                s.assign_stmt(op, e[3], ("num", line, "1"), line); return
            if e[0] == "seq":
                for x in e[2]: s.stmt(("expr", line, x))
                return
            if e[0] == "call": s.w(s.call(e)); return
            if e[0] == "paren": s.stmt(("expr", line, e[2])); return
            s.w("local _ = " + s.ex(e)); return
        if k == "if":
            s.w("if " + s.cond(st[2]) + " then"); s.body(st[3])
            els = st[4]
            while els and len(els) == 1 and els[0][0] == "if":
                x = els[0]; s.w("elseif " + s.cond(x[2]) + " then"); s.body(x[3]); els = x[4]
            if els: s.w("else"); s.body(els)
            s.w("end"); return
        if k == "while":
            s.w("while " + s.cond(st[2]) + " do"); s.body(st[3]); s.w("end"); return
        if k == "dowhile":
            s.w("repeat"); s.body(st[2]); s.w("until not " + s.cond(st[3])); return
        if k == "for":
            s.w("do"); s.ind += 1; s.scopes.append(set())
            if st[2]: s.stmt(st[2])
            s.w("while " + (s.cond(st[3]) if st[3] else "true") + " do")
            s.body(st[5])
            if st[4]:
                s.ind += 1; s.stmt(("expr", line, st[4])); s.ind -= 1
            s.w("end"); s.scopes.pop(); s.ind -= 1; s.w("end"); return
        if k == "forin":
            name, isvar, obj, body = st[2], st[3], st[4], st[5]
            tmp = "_k%d" % line
            s.w("for _, " + tmp + " in ipairs(as2.keys(" + s.ex(obj) + ")) do")
            s.ind += 1; s.scopes.append(set())
            if s.is_local(name):
                s.w(ident(name) + " = " + tmp)
            elif isvar:
                s.scopes[-1].add(name); s.w("local " + ident(name) + " = " + tmp)
            else:
                s.w(s.prefix + key(name) + " = " + tmp)
            for x in body: s.stmt(x)
            s.scopes.pop(); s.ind -= 1; s.w("end"); return
        if k == "return":
            if st[2] is None or st[2][0] == "nil": s.w("do return end")
            else: s.w("do return " + s.ex(st[2]) + " end")
            return
        if k == "break": s.w("break"); return
        if k == "switch":
            d, cases = st[2], st[3]
            tmp = "_sw%d" % line
            s.w("repeat"); s.ind += 1
            s.w("local " + tmp + " = " + s.ex(d))
            first = True; default = None
            for i, (val, body) in enumerate(cases):
                if body and body[-1][0] not in ("break", "return") and i < len(cases) - 1:
                    raise TranslateError(f"line {line}: switch fall-through not supported")
                if val is None: default = body; continue
                s.w(("if " if first else "elseif ") + tmp + " == " + s.ex(val) + " then"); first = False
                s.body([b for b in body if b[0] != "break"])
            if default is not None:
                if first: s.w("do")
                else: s.w("else")
                s.body([b for b in default if b[0] != "break"])
            if not first or default is not None: s.w("end")
            s.ind -= 1; s.w("until true"); return
        raise TranslateError(f"line {line}: statement {k} not supported")

    def body(s, stmts):
        s.ind += 1; s.scopes.append(set())
        for x in stmts: s.stmt(x)
        s.scopes.pop(); s.ind -= 1

    def func(s, name, params, body, expr=False):
        saved = s.out; s.out = []; saved_ind = s.ind; s.ind = 1
        try:
            return s._func(params, body, saved, saved_ind)
        finally:
            s.out = saved; s.ind = saved_ind

    def _func(s, params, body, saved, saved_ind):
        s.scopes.append(set(params))
        # hoist var declarations (AS2 vars are function-scoped)
        hoisted = []
        def scan(stmts):
            for st in stmts:
                if st[0] == "var":
                    for n, _ in st[2]:
                        if n not in params and n not in hoisted: hoisted.append(n)
                elif st[0] in ("if",):
                    scan(st[3]); scan(st[4] or [])
                elif st[0] in ("while",): scan(st[3])
                elif st[0] == "dowhile": scan(st[2])
                elif st[0] == "for":
                    if st[2] and st[2][0] == "var": scan([st[2]])
                    scan(st[5])
                elif st[0] == "forin":
                    if st[3] and st[2] not in hoisted: hoisted.append(st[2])
                    scan(st[5])
                elif st[0] == "block": scan(st[2])
                elif st[0] == "switch":
                    for _, b in st[3]: scan(b)
        scan(body)
        if hoisted:
            s.w("local " + ", ".join(ident(n) for n in hoisted))
            s.scopes[-1].update(hoisted)
        # inside the function, `var x = ...` must not redeclare: mark hoisted
        s.scopes.append(set(hoisted))
        for st in body: s.stmt(st)
        s.scopes.pop(); s.scopes.pop()
        inner = s.out; s.out = saved; s.ind = saved_ind
        if inner and inner[-1].strip().endswith(";"): pass
        head = "as2.fn(function(" + ", ".join(ident(p) for p in params) + ")"
        pad = "  " * s.ind
        return head + "\n" + "\n".join(pad + l for l in inner) + "\n" + pad + "end)"

def translate(src, names=None, this="G", header=True):
    toks = lex(src)
    prog = Parser(toks).program()
    root_names = {st[2] for st in prog if st[0] == "funcdecl"}
    em = Emitter(this=this, root_names=root_names)
    emitted, failed = [], []
    for st in prog:
        if st[0] == "funcdecl":
            if names is not None and st[2] not in names: continue
            mark = len(em.out)
            try:
                em.stmt(st); emitted.append(st[2])
            except TranslateError as err:
                del em.out[mark:]; em.scopes = []; em.ind = 0
                failed.append((st[2], str(err)))
        elif names is None:
            try: em.stmt(st)
            except TranslateError as err: failed.append(("<top-level>", str(err)))
    return "\n".join(em.out) + "\n", emitted, failed

def main():
    args = sys.argv[1:]
    names = None; this = "G"
    if "--names" in args:
        i = args.index("--names"); names = set(args[i + 1].split(",")); del args[i:i + 2]
    if "--this" in args:
        i = args.index("--this"); this = args[i + 1]; del args[i:i + 2]
    src = open(args[0], encoding="utf-8", errors="replace").read()
    lua, ok, bad = translate(src, names, this)
    open(args[1], "w").write("local as2 = require('as2')\nlocal G, NIL = as2.G, as2.NIL\n\n" + lua)
    print(f"{len(ok)} functions translated, {len(bad)} failed")
    for n, e in bad: print("  FAIL", n, e)

if __name__ == "__main__":
    main()
