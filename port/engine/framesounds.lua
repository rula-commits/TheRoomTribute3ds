-- engine/framesounds.lua: sounds that animation frames start in the original (StartSound tags inside
-- sprites: gunshots, taunts, glamour, hits, ...) and the sprite sound streams. The engine used to
-- play only the sounds that scripts start. Data: data/framesounds.lua (tools/extract_framesounds.py).
--   sounds[spriteId][frame] = { {audio name, stop} }    streams[spriteId] = audio name
local as2 = require("as2")
local engine = require("engine")
local ok, FS = pcall(require, "data.framesounds")
local M = { enabled = true, played = 0, log = nil }
if not ok then FS = { sounds = {}, streams = {} } end

local function src(name)
  if not (as2.audio and as2.audio.source) then return nil end
  local ok2, s = pcall(as2.audio.source, name)
  if ok2 then return s end
  return nil
end

local function fire(name, stop)
  if M.log then M.log[#M.log + 1] = (stop and "stop " or "play ") .. name end
  local s = src(name)
  if not s then return end
  if stop then pcall(s.stop, s); return end
  M.played = M.played + 1
  pcall(s.setVolume, s, 100 * (as2.audio.master or 1))
  pcall(s.play, s)
end

-- a clip entered frame n
function M.onFrame(c, n)
  if not M.enabled then return end
  local sid = rawget(c, "__sid")
  if not sid then return end
  local per = FS.sounds[sid]
  local list = per and per[n]
  if list then
    for i = 1, #list do fire(list[i][1], list[i][2]) end
  end
  local st = FS.streams[sid]
  if st and (n == 2 or (n == 1 and rawget(c, "__playing"))) then
    local now = engine.frameCount or 0
    local last = rawget(c, "__strm")
    if not last or now - last > 20 then
      rawset(c, "__strm", now)
      fire(st, false)
    end
  end
end

local prev = as2.onFrame
as2.onFrame = function(c, n)
  if prev then prev(c, n) end
  M.onFrame(c, n)
end

-- a clip was just placed (frame 1, not announced through onFrame): event sounds on its first frame only
as2.frameSound = function(c)
  if not M.enabled then return end
  local sid = rawget(c, "__sid")
  local list = sid and FS.sounds[sid] and FS.sounds[sid][1]
  if list then for i = 1, #list do fire(list[i][1], list[i][2]) end end
end

return M
