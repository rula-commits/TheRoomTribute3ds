-- as2.lua: the slice of Flash 8 / ActionScript 2 semantics that the translated
-- game code relies on. Lua 5.1 / LuaJIT; no LÖVE dependency at load time
-- (LÖVE hooks are used when love.* exists).
--
-- Translated code uses: G (the old _root), NIL (a sink for missing objects),
-- t, m, fcall, fn, add, str, num, eq, lt/le/gt/ge, mod, sel, land, lor,
-- len, setlen, keys, Array, arr, Object, new, Math, random, int, Sound,
-- SharedObject, Stage, Key, Mouse, Clip.

local as2 = {}

-- Root timeline table. Every root variable and frame_3 function lives here.
local G = {}
as2.G = G

-- NIL: reading any field gives nil, writing is ignored. `(x or NIL).y` makes
-- member access on a missing clip behave like Flash (undefined, no error).
local CLIPNUM = { _x = true, _y = true, _xscale = true, _yscale = true, _width = true, _height = true,
  _alpha = true, _rotation = true, _currentframe = true, _totalframes = true, _xmouse = true, _ymouse = true }
local NIL = setmetatable({}, {
  -- a missing clip's _x, _width, ... are NaN in Flash arithmetic
  __index = function(_, k) if CLIPNUM[k] then return 0 / 0 end return nil end,
  __newindex = function() end,
})
as2.NIL = NIL

local NaN = 0 / 0
as2.NaN = NaN

-- Functions written in AS2 (translated) are "plain": called as obj.f() they
-- do not receive obj as their first argument. Built-in methods (clips,
-- sounds, arrays) do.
local plain = setmetatable({}, { __mode = "k" })
function as2.fn(f) plain[f] = true; return f end
function as2.isplain(f) return plain[f] == true end

-- Truthiness: false, nil, 0, NaN and "" are false in Flash.
function as2.t(x)
  return x ~= nil and x ~= false and x ~= 0 and x ~= "" and x == x
end

function as2.land(a, fb) if not as2.t(a) then return a end return fb() end
function as2.lor(a, fb) if as2.t(a) then return a end return fb() end
function as2.sel(c, a, b) if c then return a end return b end

-- Numbers and strings ----------------------------------------------------
function as2.num(x)
  local tx = type(x)
  if tx == "number" then return x end
  if tx == "boolean" then return x and 1 or 0 end
  if tx == "string" then
    if x == "" then return 0 end
    local n = tonumber(x)
    if n then return n end
    return NaN
  end
  return NaN
end

local function numstr(n)
  if n ~= n then return "NaN" end
  if n == math.huge then return "Infinity" end
  if n == -math.huge then return "-Infinity" end
  if n == math.floor(n) and math.abs(n) < 1e15 then return string.format("%d", n) end
  local s = string.format("%.15g", n)
  return s
end

function as2.str(x)
  local tx = type(x)
  if tx == "string" then return x end
  if tx == "number" then return numstr(x) end
  if x == nil then return "undefined" end
  if tx == "boolean" then return x and "true" or "false" end
  if tx == "table" then
    local mt = getmetatable(x)
    if mt and mt.__tostring then return tostring(x) end
    return "[object Object]"
  end
  return tostring(x)
end
as2.String = as2.str
as2.Number = as2.num

function as2.add(a, b)
  if type(a) == "string" or type(b) == "string" then return as2.str(a) .. as2.str(b) end
  if type(a) == "number" and type(b) == "number" then return a + b end
  return as2.num(a) + as2.num(b)
end

function as2.mod(a, b) return math.fmod(as2.num(a), as2.num(b)) end

function as2.eq(a, b)
  if a == b then return true end
  local ta, tb = type(a), type(b)
  if a == nil or b == nil then return false end
  if ta == tb then return false end
  if ta == "number" or tb == "number" or ta == "boolean" or tb == "boolean" then
    if ta == "table" or tb == "table" then return false end
    return as2.num(a) == as2.num(b)
  end
  return false
end

local function cmpargs(a, b)
  if type(a) == "string" and type(b) == "string" then return a, b end
  return as2.num(a), as2.num(b)
end
function as2.lt(a, b) a, b = cmpargs(a, b); return a < b end
function as2.le(a, b) a, b = cmpargs(a, b); return a <= b end
function as2.gt(a, b) a, b = cmpargs(a, b); return a > b end
function as2.ge(a, b) a, b = cmpargs(a, b); return a >= b end

function as2.int(x)
  x = as2.num(x)
  if x ~= x then return 0 end
  if x >= 0 then return math.floor(x) end
  return math.ceil(x)
end
function as2.isNaN(x) x = as2.num(x); return x ~= x end
function as2.parseInt(s, radix)
  s = as2.str(s):match("^%s*([+-]?%w+)") or ""
  local n = tonumber(s:match("^[+-]?%d+") or "", radix or 10)
  return n or NaN
end
function as2.parseFloat(s)
  return tonumber(as2.str(s):match("^%s*([+-]?%d*%.?%d+[eE]?[+-]?%d*)") or "") or NaN
end
function as2.typeof(x)
  local tx = type(x)
  if x == nil then return "undefined" end
  if tx == "table" then return (getmetatable(x) == as2.ClipMT) and "movieclip" or "object" end
  return tx
end
as2.DEBUG = false
function as2.trace(...) if as2.DEBUG then print(...) end end
-- t[k] = v with k undefined: Flash stores it under "undefined"
function as2.k(k) if k == nil then return "undefined" end return k end
function as2.noop() end

-- Calls -----------------------------------------------------------------
local StrM = {}

-- obj.method(args): no-op when obj or method is missing (as in Flash).
function as2.m(o, k, ...)
  if o == nil then return nil end
  local f
  if type(o) == "string" then f = StrM[k] else f = o[k] end
  if f == nil then return nil end
  if plain[f] then return f(...) end
  return f(o, ...)
end

-- f(args) where f is a variable that may hold no function.
function as2.fcall(f, ...)
  if f == nil then return nil end
  return f(...)
end

function as2.new(ctor, ...)
  if type(ctor) == "table" and ctor.new then return ctor.new(...) end
  if type(ctor) == "function" then
    local o = {}
    ctor(o, ...)
    return o
  end
  return {}
end

-- Arrays (0-based, with a tracked length) --------------------------------
local Array = {}
local ArrayMT = {}
as2.ArrayMT = ArrayMT
ArrayMT.__index = function(t, k)
  if k == "length" then return rawget(t, "__n") end
  return Array[k]
end
ArrayMT.__newindex = function(t, k, v)
  if type(k) == "number" then
    rawset(t, k, v)
    if k >= rawget(t, "__n") then rawset(t, "__n", k + 1) end
  elseif k == "length" then
    as2.setlen(t, v)
  else
    rawset(t, k, v)
  end
end
ArrayMT.__tostring = function(t) return Array.join(t, ",") end

local function newarray(n)
  return setmetatable({ __n = n or 0 }, ArrayMT)
end
as2.newarray = newarray

-- new Array(), new Array(n), new Array(a, b, ...)
function as2.Array(...)
  local c = select("#", ...)
  if c == 1 and type((...)) == "number" then return newarray(math.floor((...))) end
  local a = newarray(c)
  for i = 1, c do rawset(a, i - 1, (select(i, ...))) end
  return a
end
-- [a, b, ...]
function as2.arr(...)
  local c = select("#", ...)
  local a = newarray(c)
  for i = 1, c do rawset(a, i - 1, (select(i, ...))) end
  return a
end
function as2.Object() return {} end
function as2.isarray(t) return getmetatable(t) == ArrayMT end

function as2.len(x)
  local tx = type(x)
  if tx == "string" then return #x end
  if tx == "table" then
    if getmetatable(x) == ArrayMT then return rawget(x, "__n") end
    return x.length
  end
  return nil
end

function as2.setlen(t, n)
  if getmetatable(t) ~= ArrayMT then if t then t.length = n end return end
  n = math.floor(as2.num(n))
  local old = rawget(t, "__n")
  for i = n, old - 1 do rawset(t, i, nil) end
  rawset(t, "__n", n)
end

function Array.push(t, ...)
  local n = rawget(t, "__n")
  for i = 1, select("#", ...) do rawset(t, n, (select(i, ...))); n = n + 1 end
  rawset(t, "__n", n)
  return n
end
function Array.pop(t)
  local n = rawget(t, "__n")
  if n == 0 then return nil end
  local v = rawget(t, n - 1); rawset(t, n - 1, nil); rawset(t, "__n", n - 1)
  return v
end
function Array.shift(t)
  local n = rawget(t, "__n")
  if n == 0 then return nil end
  local v = rawget(t, 0)
  for i = 1, n - 1 do rawset(t, i - 1, rawget(t, i)) end
  rawset(t, n - 1, nil); rawset(t, "__n", n - 1)
  return v
end
function Array.unshift(t, ...)
  local c, n = select("#", ...), rawget(t, "__n")
  for i = n - 1, 0, -1 do rawset(t, i + c, rawget(t, i)) end
  for i = 1, c do rawset(t, i - 1, (select(i, ...))) end
  rawset(t, "__n", n + c)
  return n + c
end
function Array.splice(t, start, del, ...)
  local n = rawget(t, "__n")
  start = math.floor(as2.num(start))
  if start < 0 then start = math.max(n + start, 0) end
  if start > n then start = n end
  if del == nil then del = n - start end
  del = math.max(0, math.min(math.floor(as2.num(del)), n - start))
  local removed = newarray(0)
  for i = 0, del - 1 do Array.push(removed, rawget(t, start + i)) end
  local ins = select("#", ...)
  local tail, tn = {}, 0
  for i = start + del, n - 1 do tn = tn + 1; tail[tn] = rawget(t, i) end
  for i = start, n - 1 do rawset(t, i, nil) end
  local p = start
  for i = 1, ins do rawset(t, p, (select(i, ...))); p = p + 1 end
  for i = 1, tn do rawset(t, p, tail[i]); p = p + 1 end
  rawset(t, "__n", p)
  return removed
end
function Array.slice(t, a, b)
  local n = rawget(t, "__n")
  a = a and math.floor(as2.num(a)) or 0; b = b and math.floor(as2.num(b)) or n
  if a < 0 then a = math.max(n + a, 0) end
  if b < 0 then b = n + b end
  if b > n then b = n end
  local r = newarray(0)
  for i = a, b - 1 do Array.push(r, rawget(t, i)) end
  return r
end
function Array.concat(t, ...)
  local r = Array.slice(t)
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if getmetatable(v) == ArrayMT then
      for j = 0, rawget(v, "__n") - 1 do Array.push(r, rawget(v, j)) end
    else
      Array.push(r, v)
    end
  end
  return r
end
function Array.join(t, sep)
  sep = sep == nil and "," or as2.str(sep)
  local parts = {}
  for i = 0, rawget(t, "__n") - 1 do
    local v = rawget(t, i)
    parts[#parts + 1] = v == nil and "" or as2.str(v)
  end
  return table.concat(parts, sep)
end
function Array.reverse(t)
  local n = rawget(t, "__n")
  for i = 0, math.floor(n / 2) - 1 do
    local a, b = rawget(t, i), rawget(t, n - 1 - i)
    rawset(t, i, b); rawset(t, n - 1 - i, a)
  end
  return t
end
function Array.sort(t, cmp)
  local n, tmp = rawget(t, "__n"), {}
  for i = 0, n - 1 do tmp[i + 1] = rawget(t, i) end
  if type(cmp) == "function" then
    table.sort(tmp, function(a, b) return as2.num(cmp(a, b)) < 0 end)
  else
    table.sort(tmp, function(a, b) return as2.str(a) < as2.str(b) end)
  end
  for i = 1, n do rawset(t, i - 1, tmp[i]) end
  return t
end
function Array.toString(t) return Array.join(t, ",") end

-- for (k in obj): arrays give indices from last to first (Flash order);
-- other tables give their keys.
function as2.keys(o)
  local out = {}
  if type(o) ~= "table" then return out end
  if getmetatable(o) == ArrayMT then
    for i = rawget(o, "__n") - 1, 0, -1 do
      if rawget(o, i) ~= nil then out[#out + 1] = i end
    end
    return out
  end
  for k in pairs(o) do
    if type(k) ~= "string" or k:sub(1, 2) ~= "__" then out[#out + 1] = k end
  end
  return out
end

-- String methods (0-based like Flash) -------------------------------------
function StrM.charAt(s, i) i = math.floor(as2.num(i)); if i < 0 then return "" end return s:sub(i + 1, i + 1) end
function StrM.charCodeAt(s, i) local b = s:byte(math.floor(as2.num(i)) + 1); return b or NaN end
function StrM.substr(s, a, n)
  a = math.floor(as2.num(a)); if a < 0 then a = math.max(#s + a, 0) end
  if n == nil then return s:sub(a + 1) end
  n = math.floor(as2.num(n)); if n <= 0 then return "" end
  return s:sub(a + 1, a + n)
end
function StrM.substring(s, a, b)
  a = math.max(0, math.floor(as2.num(a) == as2.num(a) and as2.num(a) or 0))
  b = b == nil and #s or math.max(0, math.floor(as2.num(b)))
  if a > b then a, b = b, a end
  return s:sub(a + 1, b)
end
function StrM.slice(s, a, b)
  a = math.floor(as2.num(a)); b = b == nil and #s or math.floor(as2.num(b))
  if a < 0 then a = #s + a end
  if b < 0 then b = #s + b end
  return s:sub(a + 1, b)
end
function StrM.indexOf(s, sub, from)
  local i = s:find(as2.str(sub), (from and math.floor(as2.num(from)) or 0) + 1, true)
  return i and i - 1 or -1
end
function StrM.lastIndexOf(s, sub)
  sub = as2.str(sub)
  local last, i = -1, 0
  while true do
    local j = s:find(sub, i + 1, true)
    if not j then return last end
    last = j - 1; i = j
  end
end
function StrM.split(s, sep)
  local r = newarray(0)
  if sep == nil then Array.push(r, s); return r end
  sep = as2.str(sep)
  if sep == "" then for i = 1, #s do Array.push(r, s:sub(i, i)) end return r end
  local start = 1
  while true do
    local i, j = s:find(sep, start, true)
    if not i then Array.push(r, s:sub(start)); return r end
    Array.push(r, s:sub(start, i - 1)); start = j + 1
  end
end
function StrM.toLowerCase(s) return s:lower() end
function StrM.toUpperCase(s) return s:upper() end
function StrM.toString(s) return s end
as2.StrM = StrM

-- Math ----------------------------------------------------------------------
local rand = math.random
if love and love.math then rand = love.math.random end
as2.Math = {
  PI = math.pi, E = math.exp(1),
  abs = function(x) return math.abs(as2.num(x)) end,
  floor = function(x) return math.floor(as2.num(x)) end,
  ceil = function(x) return math.ceil(as2.num(x)) end,
  round = function(x) return math.floor(as2.num(x) + 0.5) end,
  sqrt = function(x) return math.sqrt(as2.num(x)) end,
  sin = function(x) return math.sin(as2.num(x)) end,
  cos = function(x) return math.cos(as2.num(x)) end,
  tan = function(x) return math.tan(as2.num(x)) end,
  atan = function(x) return math.atan(as2.num(x)) end,
  atan2 = function(y, x) return math.atan2(as2.num(y), as2.num(x)) end,
  asin = function(x) return math.asin(as2.num(x)) end,
  acos = function(x) return math.acos(as2.num(x)) end,
  pow = function(a, b) return as2.num(a) ^ as2.num(b) end,
  exp = function(x) return math.exp(as2.num(x)) end,
  log = function(x) return math.log(as2.num(x)) end,
  min = function(a, b) a, b = as2.num(a), as2.num(b); if a ~= a or b ~= b then return NaN end return math.min(a, b) end,
  max = function(a, b) a, b = as2.num(a), as2.num(b); if a ~= a or b ~= b then return NaN end return math.max(a, b) end,
  random = function() return rand() end,
}
function as2.setrandom(f) rand = f end
-- random(n): integer 0 .. n-1
function as2.random(n) return math.floor(rand() * as2.num(n)) end

-- Stage, Key, Mouse, System ----------------------------------------------
as2.Stage = { width = 640, height = 480, scaleMode = "noScale", align = "", displayState = "normal" }
as2.Key = { isDown = function() return false end, getCode = function() return 0 end }
as2.Mouse = { hide = as2.noop, show = as2.noop, addListener = as2.noop, removeListener = as2.noop }
as2.System = { capabilities = {}, security = { allowDomain = as2.noop } }
as2.Selection = { setFocus = as2.noop }
local clock = os.clock
if love and love.timer then clock = love.timer.getTime end
local t0 = clock()
function as2.getTimer() return math.floor((clock() - t0) * 1000) end
function as2.setInterval() return 0 end
function as2.clearInterval() end
-- Newgrounds API calls left in game code become no-ops.
as2.com = setmetatable({}, { __index = function(t, k) return t end, __call = function() end })

-- Sound ---------------------------------------------------------------------
-- Backend hooks: as2.audio.source(linkageId) -> object with play/stop/setVolume/
-- setLooping/isPlaying, or nil. Without LÖVE, sounds only record what happened.
as2.audio = { log = {} }
local Sound = {}
Sound.__index = Sound
function as2.Sound(target)
  return setmetatable({ target = target, id = nil, volume = 100, src = nil, loops = 0, position = 0 }, Sound)
end
function Sound:attachSound(id)
  self.id = id
  if as2.audio.source then self.src = as2.audio.source(id) end
end
function Sound:start(offset, loops)
  self.loops = as2.num(loops) == as2.num(loops) and as2.num(loops) or 0
  local log = as2.audio.log; log[#log + 1] = { "start", self.id, self.loops }
  if self.src then
    self.src:stop()
    if self.src.setLooping then self.src:setLooping(self.loops > 0) end
    if self.src.setVolume then self.src:setVolume(self.volume / 100 * (as2.audio.master or 1)) end
    self.src:play()
  end
end
function Sound:stop()
  local log = as2.audio.log; log[#log + 1] = { "stop", self.id }
  if self.src then self.src:stop() end
end
function Sound:setVolume(v)
  self.volume = as2.num(v)
  if self.src and self.src.setVolume then self.src:setVolume(self.volume / 100 * (as2.audio.master or 1)) end
end
function Sound:getVolume() return self.volume end
function as2.stopAllSounds()
  local log = as2.audio.log; log[#log + 1] = { "stopall" }
  if love and love.audio then love.audio.stop() end
end

-- SharedObject --------------------------------------------------------------
-- Saves `data` as a Lua table file through love.filesystem when available.
local function serialize(v, depth)
  depth = depth or 0
  local tv = type(v)
  if tv == "number" then return v ~= v and "0/0" or string.format("%.17g", v) end
  if tv == "string" then return string.format("%q", v) end
  if tv == "boolean" then return tostring(v) end
  if tv == "table" and depth < 8 then
    local isarr = getmetatable(v) == ArrayMT
    local parts = {}
    for k, x in pairs(v) do
      if k ~= "__n" and type(x) ~= "function" then
        local ks = type(k) == "number" and ("[" .. k .. "]") or ("[" .. string.format("%q", k) .. "]")
        parts[#parts + 1] = ks .. "=" .. serialize(x, depth + 1)
      end
    end
    local body = "{" .. table.concat(parts, ",") .. "}"
    if isarr then return "A(" .. rawget(v, "__n") .. "," .. body .. ")" end
    return body
  end
  return "nil"
end
local function deserialize(s)
  local f = loadstring("return " .. s)
  if not f then return nil end
  setfenv(f, { A = function(n, t) t.__n = n; return setmetatable(t, ArrayMT) end })
  local ok, v = pcall(f)
  return ok and v or nil
end
as2.serialize, as2.deserialize = serialize, deserialize

as2.saves = {}  -- in-memory fallback
local SO = {}
SO.__index = SO
function SO:flush()
  local s = serialize(self.data)
  as2.saves[self.name] = s
  if love and love.filesystem then love.filesystem.write(self.name .. ".sav", s) end
  return true
end
function SO:clear() self.data = {} ; self:flush() end
as2.SharedObject = {
  getLocal = function(name)
    name = as2.str(name)
    local s = as2.saves[name]
    if not s and love and love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo(name .. ".sav") then
      s = love.filesystem.read(name .. ".sav")
    end
    return setmetatable({ name = name, data = (s and deserialize(s)) or {} }, SO)
  end,
}

-- MovieClip stand-in ---------------------------------------------------------
-- The timeline player (work plan step 9) will drive these. For now a clip
-- holds position, scale, frame and named children; the frame logic is real
-- (labels, stop/play), the drawing is not.
local Clip = {}
local ClipMT = {}
as2.ClipMT = ClipMT
local computed = {
  _width = function(c) return (rawget(c, "__w") or 0) * c._xscale / 100 end,
  _height = function(c) return (rawget(c, "__h") or 0) * c._yscale / 100 end,
  _name = function(c) return rawget(c, "__name") end,
}
ClipMT.__index = function(c, k)
  local f = computed[k]
  if f then return f(c) end
  local m = Clip[k]
  if m ~= nil then return m end
  -- named child clips are created on first access (see engine/core.lua)
  if as2.childFactory and rawget(c, "__sid") and not rawget(c, "__built") then return as2.childFactory(c, k) end
  return nil
end
ClipMT.__newindex = function(c, k, v)
  if k == "_width" then
    local w = rawget(c, "__w") or 0
    if w ~= 0 then rawset(c, "_xscale", as2.num(v) / w * 100) end
  elseif k == "_height" then
    local h = rawget(c, "__h") or 0
    if h ~= 0 then rawset(c, "_yscale", as2.num(v) / h * 100) end
  else
    rawset(c, k, v)
  end
end
ClipMT.__tostring = function(c) return "_level0." .. tostring(rawget(c, "__name") or "instance") end

-- spec: { name=, w=, h=, frames=, labels={label=frame}, x=, y= }
function Clip.new(spec)
  spec = spec or {}
  local c = {
    __name = spec.name, __w = spec.w or 0, __h = spec.h or 0, __labels = spec.labels or {},
    _x = spec.x or 0, _y = spec.y or 0, _xscale = spec.xscale or 100, _yscale = spec.yscale or 100,
    _alpha = 100, _rotation = 0, _visible = true,
    _currentframe = 1, _totalframes = spec.frames or 1, __playing = (spec.frames or 1) > 1,
    __depth = spec.depth or 0, __removed = false, __sid = spec.sid,
  }
  return setmetatable(c, ClipMT)
end
as2.Clip = Clip

local function resolve(c, f)
  if type(f) == "string" then
    local n = rawget(c, "__labels")[f]
    if n then return n end
    n = tonumber(f)
    if n then return math.floor(n) end
    return nil
  end
  f = as2.num(f)
  if f ~= f then return nil end
  return math.floor(f)
end
local function enter(c, frame)
  if frame < 1 then frame = 1 end
  if frame > c._totalframes then frame = c._totalframes end
  -- Flash: going to the frame you are on changes nothing and runs no script
  if frame == rawget(c, "_currentframe") then return end
  rawset(c, "_currentframe", frame)
  if as2.onFrame then as2.onFrame(c, frame) end
end
function Clip:gotoAndStop(f)
  local n = resolve(self, f); rawset(self, "__playing", false)
  if n then enter(self, n) end
end
function Clip:gotoAndPlay(f)
  local n = resolve(self, f); rawset(self, "__playing", true)
  if n then enter(self, n) end
end
function Clip:play() rawset(self, "__playing", true) end
function Clip:stop() rawset(self, "__playing", false) end
function Clip:nextFrame() rawset(self, "__playing", false); enter(self, self._currentframe + 1) end
function Clip:prevFrame() rawset(self, "__playing", false); enter(self, self._currentframe - 1) end
function Clip:swapDepths(d)
  if type(d) == "table" then
    local a, b = rawget(self, "__depth"), rawget(d, "__depth")
    rawset(self, "__depth", b); rawset(d, "__depth", a)
  else
    rawset(self, "__depth", as2.num(d))
  end
end
function Clip:getDepth() return rawget(self, "__depth") end
function Clip:removeMovieClip() rawset(self, "__removed", true) end
function Clip:hitTest(x, y)
  -- bounding-box test in parent coordinates (no shape flag support)
  if type(x) == "table" then
    local o = x
    return math.abs(self._x - o._x) * 2 < self._width + o._width
       and math.abs(self._y - o._y) * 2 < self._height + o._height
  end
  return math.abs(as2.num(x) - self._x) * 2 <= self._width and math.abs(as2.num(y) - self._y) * 2 <= self._height
end
-- Advance one frame if playing (the timeline player will replace this).
function Clip:tick()
  if rawget(self, "__playing") then
    local f = self._currentframe + 1
    if f > self._totalframes then f = 1 end
    enter(self, f)
  end
end

function as2.removeMovieClip(c) if type(c) == "table" and c.removeMovieClip then c:removeMovieClip() end end

return as2
