-- engine/player.lua: timeline player (logic + animation + color tints).
-- Replays every clip's display list frame by frame from data/timelines.lua,
-- applies move-only matrix updates and color transforms (CXFORM) without
-- tearing down live instances, runs translated scripts in Flash's order, and
-- dispatches button events.
--
-- Script order when a timeline enters a frame (root or clip):
--   1. the display list changes: new instances are built with their whole
--      subtree (children at their frame 1); existing instances with move/tint
--      updates are updated in place
--   2. onClipEvent(load) of every new instance, outer before inner
--   3. the timeline's own frame script
--   4. frame-1 scripts of the new instances, outer before inner
--
-- Supported op formats (from clipdata.py or clipdata_v2.py):
--   {depth}                                                   -- remove
--   {depth, cid, name|false, x, y, sx, sy [, r0, r1, ct]}     -- place (cid > 0)
--   {depth, 0,   name|false [, x, y, sx, sy, r0, r1, ct]}     -- move/update
local as2 = require("as2")
local engine = require("engine.core")
local D = require("data.clips")
local T = require("data.timelines")
local S = require("scripts.clips")
local R = require("scripts.root")
local G = as2.G

local P = { buttons = {}, hover = nil }
engine.player = P

-- the root timeline as a clip-like record; named instances live in G
local root = { __disp = {}, __root = true }
P.root = root

-- identity color transform: {rm, gm, bm, am, ra, ga, ba, aa}
local IDENTITY_CT = { 1, 1, 1, 1, 0, 0, 0, 0 }

-- display list at frame n: depth -> state entry
-- entry = { place = op, frame = f, x, y, sx, sy, r0, r1, ct, name }
-- One cached display list per sprite: stepping n-1 -> n copies it and applies
-- frame n's ops; any other jump replays from frame 1.
local last = {}       -- sid -> { n = frame, disp = depth -> entry }
local function opsOf(sid) if sid == "root" then return T.root end return T.sprites[sid] end

local function applyEntry(disp, list, f)
  for _, op in ipairs(list) do
    local d = op[1]
    if #op == 1 then
      disp[d] = nil
    elseif op[2] ~= 0 then
      -- Place a new character at depth d (replaces any prior character)
      disp[d] = {
        place = op,
        frame = f,
        cid = op[2],
        name = op[3] or false,
        x = op[4] or 0,
        y = op[5] or 0,
        sx = op[6] or 100,
        sy = op[7] or 100,
        r0 = op[8] or 0,
        r1 = op[9] or 0,
        ct = op[10] or false,
        clipDepth = op[11] or false,
      }
    else
      -- Move/update existing entry at depth d (keeps the live instance!)
      local e = disp[d]
      if e then
        -- Copy-on-write so cached frames aren't mutated
        local ne = {
          place = e.place, frame = e.frame, cid = e.cid,
          name = (op[3] and op[3] ~= false) and op[3] or e.name,
          x  = (op[4] ~= nil and op[4] ~= false) and op[4] or e.x,
          y  = (op[5] ~= nil and op[5] ~= false) and op[5] or e.y,
          sx = (op[6] ~= nil and op[6] ~= false) and op[6] or e.sx,
          sy = (op[7] ~= nil and op[7] ~= false) and op[7] or e.sy,
          r0 = (op[8] ~= nil and op[8] ~= false) and op[8] or e.r0,
          r1 = (op[9] ~= nil and op[9] ~= false) and op[9] or e.r1,
          ct = (op[10] ~= nil and op[10] ~= false) and op[10] or e.ct,
          clipDepth = op[11] or e.clipDepth,
        }
        disp[d] = ne
      end
    end
  end
end

local EMPTY = {}
local function displayAt(sid, n)
  local ops = opsOf(sid)
  if not ops then return EMPTY end
  local l = last[sid]
  if l and l.n == n then return l.disp end
  local disp, from = {}, 1
  if l and l.n < n then
    for k, v in pairs(l.disp) do disp[k] = v end
    from = l.n + 1
  end
  for f = from, n do
    local list = ops[f]
    if list then applyEntry(disp, list, f) end
  end
  last[sid] = { n = n, disp = disp }
  return disp
end
P.displayAt = displayAt

-- pending script work for the current step ----------------------------------
local loads, scripts = {}, {}
local flushing = false

local function isButton(cid) return T.buttons[cid] ~= nil or (S.buttons[cid] ~= nil) end

local build  -- forward
local function sidOf(c) if c == root then return "root" end return rawget(c, "__sid") end

local function applyTransformAndTint(c, e)
  rawset(c, "_x", e.x)
  rawset(c, "_y", e.y)
  rawset(c, "_xscale", e.sx)
  rawset(c, "_yscale", e.sy)
  rawset(c, "__r0", e.r0 or 0)
  rawset(c, "__r1", e.r1 or 0)
  local ct = e.ct
  if ct then
    rawset(c, "__ct", ct)
    -- Keep AS2 _alpha in sync with colorTransform alpha multiplier
    if ct[4] then rawset(c, "_alpha", ct[4] * 100) end
  else
    rawset(c, "__ct", nil)
  end
  if e.clipDepth then rawset(c, "__clipDepth", e.clipDepth) end
end

local function addChild(parent, e)
  local depth, cid, name = e.place[1], e.cid, e.name
  local frame = e.frame or 1
  local c
  if D.sprites[cid] then
    local sp = D.sprites[cid]
    c = engine.newClip({ name = name or nil, sid = cid, frames = sp.frames, labels = sp.labels, w = sp.w, h = sp.h, x = e.x, y = e.y })
  else
    local b = D.shapes[cid]
    c = engine.newClip({ name = name or nil, w = b and b[1] or 0, h = b and b[2] or 0, x = e.x, y = e.y })
    rawset(c, "__shapeId", cid)
    if isButton(cid) then
      rawset(c, "__button", cid)
      local hb = T.buttons[cid]
      if hb then rawset(c, "__w", hb[3] - hb[1]); rawset(c, "__h", hb[4] - hb[2]) end
      P.buttons[#P.buttons + 1] = c
    end
  end
  rawset(c, "__built", true)
  rawset(c, "__cid", cid)
  rawset(c, "__op", e.place)
  rawset(c, "__depth", depth)
  applyTransformAndTint(c, e)
  rawset(c, "_parent", parent ~= root and parent or nil)
  rawset(c, "__parent", parent)
  parent.__disp[depth] = c
  if name then
    if parent == root then G[name] = c else rawset(parent, name, c) end
  end
  -- clip events attached to this placement
  local psid = sidOf(parent)
  local evs
  if psid == "root" then evs = R.events[frame] and R.events[frame][depth]
  else evs = S.events[psid] and S.events[psid][frame] and S.events[psid][frame][depth] end
  if evs then
    rawset(c, "__events", evs)
    if evs.load then loads[#loads + 1] = c end
    if evs.enterFrame then engine.onClipEnterFrame(c, evs.enterFrame) end
  end
  if rawget(c, "__sid") then
    rawset(c, "__disp", {})
    rawset(c, "_currentframe", 1)
    scripts[#scripts + 1] = { c, 1 }
    build(c, 1)
    if as2.frameSound then as2.frameSound(c) end   -- sounds on the clip's first frame (engine/framesounds.lua)
  end
  return c
end

local function removeTree(c)
  rawset(c, "__removed", true)
  local disp = rawget(c, "__disp")
  if disp then for _, k in pairs(disp) do removeTree(k) end end
end

local function removeChild(parent, depth)
  local c = parent.__disp[depth]
  if not c then return end
  parent.__disp[depth] = nil
  removeTree(c)
  local name = rawget(c, "__name")
  if name then
    if parent == root then
      if rawget(G, name) == c then G[name] = nil end
    elseif rawget(parent, name) == c then
      rawset(parent, name, nil)
    end
  end
end

-- bring parent's children in line with its display list at frame n
build = function(parent, n)
  local want = displayAt(sidOf(parent), n)
  local have = parent.__disp
  for depth, c in pairs(have) do
    local e = want[depth]
    if not e or e.place ~= rawget(c, "__op") then
      removeChild(parent, depth)
    else
      -- Existing instance: apply move-only matrix & color-transform updates in place
      applyTransformAndTint(c, e)
      if e.name and not rawget(c, "__name") then
        rawset(c, "__name", e.name)
        if parent == root then G[e.name] = c else rawset(parent, e.name, c) end
      end
    end
  end
  local depths = {}
  for depth in pairs(want) do if not have[depth] then depths[#depths + 1] = depth end end
  table.sort(depths)
  for _, depth in ipairs(depths) do
    addChild(parent, want[depth])
  end
end

-- run queued load events and frame scripts until nothing is left
P.MAX_SCRIPTS = 20000  -- per flush; a real game step runs far fewer
local function flush()
  if flushing then return end
  flushing = true
  local runs = 0
  while #loads > 0 or #scripts > 0 do
    runs = runs + #loads + #scripts
    if runs > P.MAX_SCRIPTS then
      local item = scripts[1]
      local c = item and item[1]
      loads, scripts, flushing = {}, {}, false
      error(string.format("script loop: still running after %d scripts (sprite %s, frame %s)", runs,
        tostring(c and rawget(c, "__sid")), tostring(item and item[2])))
    end
    if #loads > 0 then
      local list = loads; loads = {}
      for _, c in ipairs(list) do
        if not rawget(c, "__removed") then rawget(c, "__events").load(c) end
      end
    else
      local list = scripts; scripts = {}
      for _, item in ipairs(list) do
        local c, n = item[1], item[2]
        if c == root then
          local f = R.frames[n]
          if f then f() end
        elseif not rawget(c, "__removed") and rawget(c, "_currentframe") == n then
          local fs = S.frames[rawget(c, "__sid")]
          local f = fs and fs[n]
          if f then f(c) end
        end
      end
    end
  end
  flushing = false
end
P.flush = flush

-- a built clip entered frame n (gotoAndStop, gotoAndPlay, play).
as2.onFrame = function(c, n)
  if not rawget(c, "__built") or rawget(c, "__removed") or not rawget(c, "__sid") then return end
  scripts[#scripts + 1] = { c, n }
  build(c, n)
end

-- root timeline (engine.core calls this from G.gotoAndStop) -------------------
function P.rootGoto(n, label, runScript)
  if runScript ~= false then scripts[#scripts + 1] = { root, n } end
  build(root, n)
end
engine.onRootFrame = function(n, label) P.rootGoto(n, label) end

-- advance every playing clip one frame (called from engine.tick)
function P.advance()
  local clips = engine.clips
  for i = 1, #clips do
    local c = clips[i]
    if rawget(c, "__playing") and rawget(c, "__sid") and not rawget(c, "__removed") then
      local f = rawget(c, "_currentframe") + 1
      if f > rawget(c, "_totalframes") then f = 1 end
      rawset(c, "_currentframe", f)
      as2.onFrame(c, f)
    end
  end
end

-- Clip-tree traversal for rendering ------------------------------------------
-- Calls fn(clip, depth, parent) in depth-sorted order for every visible clip.
-- Color transforms are composed multiplicatively through `parentCT`.
local function composeCT(parentCT, c)
  local ct = rawget(c, "__ct")
  local alpha = (rawget(c, "_alpha") or 100) / 100
  local rm, gm, bm, am = 1, 1, 1, alpha
  local ra, ga, ba, aa = 0, 0, 0, 0
  if ct then
    rm, gm, bm, am = ct[1], ct[2], ct[3], ct[4]
    ra, ga, ba, aa = ct[5] or 0, ct[6] or 0, ct[7] or 0, ct[8] or 0
  end
  if not parentCT then
    return { rm, gm, bm, am, ra, ga, ba, aa }
  end
  return {
    parentCT[1] * rm,
    parentCT[2] * gm,
    parentCT[3] * bm,
    parentCT[4] * am,
    parentCT[5] + parentCT[1] * ra,
    parentCT[6] + parentCT[2] * ga,
    parentCT[7] + parentCT[3] * ba,
    parentCT[8] + parentCT[4] * aa,
  }
end

function P.walkTree(startClip, onEnter, onExit, parentCT)
  startClip = startClip or root
  local disp = rawget(startClip, "__disp")
  if not disp then return end
  -- Draw order is the clip's live depth (__depth), which swapDepths changes: the game sorts
  -- Johnny and the NPCs by their y with it (G.f_Depth). The display list key stays the depth the
  -- timeline placed the clip at, so sorting by key alone ignored the y-sorting and Johnny was
  -- always drawn behind (or in front of) a character, whatever side he stood on.
  local depths, zs = {}, {}
  for d, c in pairs(disp) do
    depths[#depths + 1] = d
    zs[d] = c and rawget(c, "__depth") or d
  end
  table.sort(depths, function(a, b)
    local za, zb = zs[a], zs[b]
    if za ~= zb then return za < zb end
    return a < b
  end)
  for _, d in ipairs(depths) do
    local c = disp[d]
    if c and not rawget(c, "__removed") and rawget(c, "_visible") ~= false then
      local ct = composeCT(parentCT, c)
      local recurse = true
      if onEnter then recurse = onEnter(c, ct) ~= false end
      if recurse then
        if rawget(c, "__disp") then
          P.walkTree(c, onEnter, onExit, ct)
        end
        if onExit then onExit(c) end
      end
    end
  end
end

-- buttons --------------------------------------------------------------------
local function visible(c)
  while c and c ~= root do
    if rawget(c, "__removed") or rawget(c, "_visible") == false then return false end
    c = rawget(c, "__parent")
  end
  return true
end
P.visible = visible

function P.toStage(c, x, y)
  while c and c ~= root do
    x = c._x + x * c._xscale / 100
    y = c._y + y * c._yscale / 100
    c = rawget(c, "__parent")
  end
  return x, y
end

local function toLocal(c, x, y)
  local chain = {}
  while c and c ~= root do chain[#chain + 1] = c; c = rawget(c, "__parent") end
  for i = #chain, 1, -1 do
    local k = chain[i]
    x = (x - k._x) / (k._xscale / 100)
    y = (y - k._y) / (k._yscale / 100)
  end
  return x, y
end
P.toLocal = toLocal

local function zkey(c)
  local k = {}
  while c and c ~= root do table.insert(k, 1, rawget(c, "__depth") or 0); c = rawget(c, "__parent") end
  return k
end
local function above(a, b)
  for i = 1, math.max(#a, #b) do
    local x, y = a[i] or -1, b[i] or -1
    if x ~= y then return x > y end
  end
  return false
end

function P.hit(x, y)
  local best, bestz
  local live = {}
  for _, b in ipairs(P.buttons) do
    if not rawget(b, "__removed") then
      live[#live + 1] = b
      local hb = T.buttons[rawget(b, "__button")]
      if hb and visible(b) and (not P.filter or P.filter(b)) then
        local lx, ly = toLocal(b, x, y)
        if lx >= hb[1] and lx <= hb[3] and ly >= hb[2] and ly <= hb[4] then
          local z = zkey(b)
          if not best or above(z, bestz) then best, bestz = b, z end
        end
      end
    end
  end
  P.buttons = live
  return best
end

function P.fire(b, ev)
  if not b or rawget(b, "__removed") then return end
  local h = S.buttons[rawget(b, "__button")]
  local f = h and h[ev]
  if f then f(rawget(b, "__parent") ~= root and rawget(b, "__parent") or G) end
  flush()
end

function P.pointerDown(x, y)
  engine.pointer(x, y)
  as2.fcall(rawget(G, "onMouseDown")); flush()
  P.hover = P.hit(x, y)
  P.fire(P.hover, "rollOver")
  P.fire(P.hover, "press")
end
function P.pointerMove(x, y)
  engine.pointer(x, y)
  local h = P.hit(x, y)
  if h ~= P.hover then
    P.fire(P.hover, "rollOut")
    P.hover = h
    P.fire(h, "rollOver")
  end
end
function P.pointerUp(x, y)
  engine.pointer(x, y)
  local h = P.hover
  if h and P.hit(x, y) == h then P.fire(h, "release") end
  as2.fcall(rawget(G, "onMouseUp")); flush()
  P.fire(h, "rollOut")
  P.hover = nil
end
function P.tap(x, y) P.pointerDown(x, y); P.pointerUp(x, y) end

function P.key(k)
  for _, b in ipairs(P.buttons) do
    if not rawget(b, "__removed") and visible(b) then
      local h = S.buttons[rawget(b, "__button")]
      if h and h["keyPress_" .. k] then P.fire(b, "keyPress_" .. k) end
    end
  end
end

return P
