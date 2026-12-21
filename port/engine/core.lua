-- engine/core.lua: what Flash's player did around frame_3's code.
--   * the root timeline (G.gotoAndStop / G._currentframe), with a hook for
--     the state machine (work plan step 5)
--   * stage clips: the persistent root instances (talk, cursor, moneyhud, ...)
--     with labels and named children taken from the swf2xml dump
--   * the frame loop: onClipEvent(enterFrame) handlers and clip.onEnterFrame
--   * pointer input in Flash stage coordinates (_xmouse/_ymouse, onMouseDown)
--   * text measuring for formatText
local as2 = require("as2")
local D = require("data.clips")
local G = as2.G

local engine = { clips = {}, handlers = {}, rootLog = {}, frameCount = 0 }

-- Text wrap: formatTextField is 437 px wide with a 24 px font in Flash.
-- 2 px gutters on each side leave 433 px for glyphs.
engine.TEXT_WRAP_WIDTH = 433
engine.font = nil  -- set to a LÖVE Font at 24 px to measure real glyph widths
function engine.measure(s)
  if engine.font then return engine.font:getWidth(s) end
  return #s * 11  -- estimate for a 24 px proportional font
end

-- Clips ---------------------------------------------------------------------
function engine.newClip(spec)
  local c = as2.Clip.new(spec)
  engine.clips[#engine.clips + 1] = c
  return c
end

local function clipFromCid(cid, name, x, y)
  local sp = D.sprites[cid]
  if sp then
    return engine.newClip({ name = name, sid = cid, frames = sp.frames, labels = sp.labels,
                            w = sp.w, h = sp.h, x = x, y = y })
  end
  local b = D.shapes[cid]
  return engine.newClip({ name = name, w = b and b[1] or 0, h = b and b[2] or 0, x = x, y = y })
end
engine.clipFromCid = clipFromCid

-- Named children appear the first time code touches them (talk.face, ...).
as2.childFactory = function(c, k)
  if type(k) ~= "string" then return nil end
  local sp = D.sprites[rawget(c, "__sid")]
  local kid = sp and sp.kids[k]
  if not kid then return nil end
  local child = clipFromCid(kid.cid, k, kid.x, kid.y)
  rawset(child, "_xscale", kid.sx or 100); rawset(child, "_yscale", kid.sy or 100)
  rawset(child, "_parent", c)
  rawset(c, k, child)
  return child
end

-- Root timeline ----------------------------------------------------------------
G._currentframe = 1
G._totalframes = 47
engine.onRootFrame = nil  -- function(frame, label): the state machine hooks in here
local function rootFrame(f)
  if type(f) == "string" then return D.labels[f] or tonumber(f), f end
  f = math.floor(as2.num(f))
  for label, n in pairs(D.labels) do if n == f then return f, label end end
  return f, nil
end
local function rootGoto(f, play)
  local n, label = rootFrame(f)
  if not n then return end
  if n == G._currentframe then return end  -- same frame: nothing happens (Flash)
  G._currentframe = n
  engine.rootLog[#engine.rootLog + 1] = label or n
  if engine.onRootFrame then engine.onRootFrame(n, label, play) end
end
G.gotoAndStop = as2.fn(function(f) rootGoto(f, false) end)
G.gotoAndPlay = as2.fn(function(f) rootGoto(f, true) end)
G.nextFrame = as2.fn(function() rootGoto(G._currentframe + 1, false) end)
G.prevFrame = as2.fn(function() rootGoto(G._currentframe - 1, false) end)
G.play = as2.fn(function() end)
G.stop = as2.fn(function() end)

-- Stage: persistent root instances --------------------------------------------
function engine.buildStage()
  for _, o in ipairs(D.root) do
    if G[o.name] == nil then G[o.name] = clipFromCid(o.cid, o.name, o.x, o.y) end
  end
end

-- Frame loop ------------------------------------------------------------------
-- onClipEvent(enterFrame) code is registered per clip; clip.onEnterFrame
-- functions assigned at runtime (fadeMc) are picked up automatically.
function engine.onClipEnterFrame(clip, fn)
  engine.handlers[#engine.handlers + 1] = { clip = clip, fn = fn }
end
-- One Flash frame: enterFrame handlers, clip.onEnterFrame functions, then
-- every playing timeline advances (engine/player.lua) and runs its scripts.
function engine.tick()
  engine.frameCount = engine.frameCount + 1
  local P = engine.player
  local hs = engine.handlers
  for i = 1, #hs do
    local h = hs[i]
    if not rawget(h.clip, "__removed") then h.fn(h.clip) end
  end
  if P then P.flush() end
  local clips = engine.clips
  for i = 1, #clips do
    local c = clips[i]
    local f = rawget(c, "onEnterFrame")
    if f and not rawget(c, "__removed") then as2.m(c, "onEnterFrame") end
  end
  if P then
    P.flush()
    P.advance()
    P.flush()
  end
  if engine.frameCount % 120 == 0 then engine.prune() end
end

-- drop removed clips and their handlers from the per-frame lists
function engine.prune()
  local live = {}
  for _, c in ipairs(engine.clips) do if not rawget(c, "__removed") then live[#live + 1] = c end end
  engine.clips = live
  local hl = {}
  for _, h in ipairs(engine.handlers) do if not rawget(h.clip, "__removed") then hl[#hl + 1] = h end end
  engine.handlers = hl
end

-- Pointer: Flash stage coordinates (0..640, 0..480) ----------------------------
function engine.pointer(x, y)
  G._xmouse, G._ymouse = x, y
  local cur = rawget(G, "cursor")
  if cur then cur._x, cur._y = x, y end  -- startDrag("", true) on the cursor
end
-- with the player loaded, these go through button hit tests (player.lua)
function engine.pointerDown(x, y)
  if engine.player then return engine.player.pointerDown(x, y) end
  engine.pointer(x, y)
  as2.fcall(rawget(G, "onMouseDown"))
end
function engine.pointerMove(x, y)
  if engine.player then return engine.player.pointerMove(x, y) end
  engine.pointer(x, y)
end
function engine.pointerUp(x, y)
  if engine.player then return engine.player.pointerUp(x, y) end
  engine.pointer(x, y)
  as2.fcall(rawget(G, "onMouseUp"))
end

return engine
