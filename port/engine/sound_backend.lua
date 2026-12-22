-- engine/sound_backend.lua: connects as2.Sound to LÖVE's love.audio.
-- Looks for assets/audio/<name>.ogg first, then assets/audio/<name>.mp3.
--
-- Sound effects ("static" sources) live in the 3DS linear memory, which the textures also use, and
-- LÖVE Potion crashes (memcpy to null) when it runs out. So the effects cache is capped: before a
-- new effect is allocated, the least recently used idle ones are released. Music is streamed and
-- is not counted. Callers hold wrappers that look the source up by name, so a released effect is
-- simply loaded again the next time it is played.
local as2 = require("as2")
local M = { dir = "assets/audio", cache = {}, active = {},
            limit = 3 * 1024 * 1024, bytes = 0, count = 0, evicted = 0 }

local clock = 0   -- use counter for "least recently used"

local function safeName(id)
  return (tostring(id):gsub("[^%w_%-]", "_"))
end

local function isMusic(id)
  local s = tostring(id):lower()
  return s:find("^music_") ~= nil or s:find("theme") ~= nil
end

local function findAudioPath(id)
  if not (love and love.filesystem and love.filesystem.getInfo) then return nil end
  local base = M.dir .. "/" .. safeName(id)
  if love.filesystem.getInfo(base .. ".ogg") then return base .. ".ogg" end
  if love.filesystem.getInfo(base .. ".mp3") then return base .. ".mp3" end
  return nil
end

local function now()
  return love.timer and love.timer.getTime() or os.clock()
end

-- Still sounding? Judged by our own clock: isPlaying is not reliable on this backend.
local function busy(e)
  if not e.startedAt then return false end
  if e.looping then return true end
  return now() - e.startedAt < e.duration + 0.25
end

local function drop(key)
  local e = M.cache[key]
  pcall(e.src.stop, e.src)
  if e.src.release then pcall(e.src.release, e.src) end   -- frees the linear memory
  M.cache[key] = nil
  M.active[key] = nil
  M.bytes, M.count = M.bytes - e.bytes, M.count - 1
  M.evicted = M.evicted + 1
end

-- release idle effects, oldest first, until `need` more bytes fit under the limit
local function makeRoom(need)
  while M.bytes + need > M.limit do
    local oldest, key
    for k, e in pairs(M.cache) do
      if not e.music and not busy(e) and (not oldest or e.used < oldest) then oldest, key = e.used, k end
    end
    if not key then return end   -- everything left is playing
    drop(key)
  end
end

-- release every effect that is not sounding now (music is left alone)
function M.trim()
  local idle = {}
  for k, e in pairs(M.cache) do
    if not e.music and not busy(e) then idle[#idle + 1] = k end
  end
  for _, k in ipairs(idle) do drop(k) end
  return #idle
end

local function load(key)
  local e = M.cache[key]
  if e then return e end
  local path = findAudioPath(key)
  if not path then M.failed[key] = "no file"; return nil end
  local music = isMusic(key)
  local bytes, duration, data = 0, 5, nil
  if not music then
    -- decode first: it tells the exact size, so room is made BEFORE linear memory is taken
    if love.sound and love.sound.newSoundData then
      local ok, sd = pcall(love.sound.newSoundData, path)
      if ok and sd then
        data = sd
        bytes = sd:getSize()
        local okd, d = pcall(sd.getDuration, sd)
        if okd and d then duration = d end
      end
    end
    if not data then
      local info = love.filesystem.getInfo(path)
      bytes = (info and info.size or 20000) * 8      -- rough guess from the file size
    end
    makeRoom(bytes)
  end
  local ok, src
  if music then ok, src = pcall(love.audio.newSource, path, "stream")
  elseif data then ok, src = pcall(love.audio.newSource, data)
  else ok, src = pcall(love.audio.newSource, path, "static") end
  if data and data.release then pcall(data.release, data) end
  if not ok or not src then M.failed[key] = "load failed: " .. tostring(src):sub(1, 40); return nil end
  M.failed[key] = nil
  e = { src = src, music = music, bytes = bytes, duration = duration, used = clock }
  M.cache[key] = e
  if not music then M.bytes, M.count = M.bytes + bytes, M.count + 1 end
  return e
end

-- debug line: why the current music track is or is not sounding
M.failed = {}
function M.musicStatus(id)
  if not id then return "none" end
  local key = tostring(id)
  local name = key:gsub("^music_", "")
  if M.failed[key] then return name .. " " .. M.failed[key] end
  local e = M.cache[key]
  if not e then return name .. " not loaded" end
  local ok, playing = pcall(e.src.isPlaying, e.src)
  local okv, vol = pcall(e.src.getVolume, e.src)
  return name .. (ok and playing and " playing" or " NOT playing") ..
    (okv and type(vol) == "number" and string.format(" vol %d%%", math.floor(vol * 100 + 0.5)) or "")
end

function M.source(linkageId)
  if not (love and love.audio and linkageId) then return nil end
  local key = tostring(linkageId)
  -- The game attaches its songs once, at startup, when the card sometimes fails to read. Keep the
  -- source even if this first load fails: play() tries again.
  load(key)
  local volume, looping = nil, false   -- reapplied if the effect was released in between

  local function touch(e)
    clock = clock + 1
    e.used = clock
  end

  return {
    play = function(_, offset)
      local e = load(key)
      if not e then return end
      touch(e)
      local src = e.src
      src:stop()
      if volume then src:setVolume(volume) end
      src:setLooping(looping)
      if offset and offset > 0 and src.seek then pcall(src.seek, src, offset) end
      e.startedAt, e.looping = now(), looping
      M.active[key] = true
      src:play()
    end,
    stop = function()
      local e = M.cache[key]
      M.active[key] = nil
      if e then e.startedAt = nil; e.src:stop() end
    end,
    setVolume = function(_, v)
      local vol = tonumber(v) or 100
      volume = math.max(0, math.min(1, vol / 100))
      local e = M.cache[key]
      if e then e.src:setVolume(volume) end
    end,
    setLooping = function(_, loop)
      looping = loop and true or false
      local e = M.cache[key]
      if e then e.looping = looping; e.src:setLooping(looping) end
    end,
    isPlaying = function()
      local e = M.cache[key]
      return e ~= nil and e.src:isPlaying() or false
    end,
  }
end

-- Pause menu: stop the music the game started, and start it again after (from its beginning).
-- Uses only stop/play: Source:pause froze the console.
local held = {}
function M.pauseAll()
  if #held > 0 then return end
  for key in pairs(M.active) do
    local e = M.cache[key]
    if e and e.music then
      held[#held + 1] = e.src
      pcall(e.src.stop, e.src)
    end
  end
end

function M.resumeAll()
  for _, src in ipairs(held) do pcall(src.play, src) end
  held = {}
end

-- "stop all sounds": nothing is playing any more, so every effect may be released again
local function forgetPlaying()
  for _, e in pairs(M.cache) do e.startedAt = nil end
  M.active = {}
end

function M.install()
  as2.audio.source = M.source
  -- before a room's textures are loaded, give back the memory they share with the effects
  local ok, renderer = pcall(require, "engine.renderer")
  if ok then
    renderer.beforeLoad = function() M.trim(); collectgarbage("collect") end
  end
  if not M.wrapped and as2.stopAllSounds then
    M.wrapped = true
    local stopAll = as2.stopAllSounds
    as2.stopAllSounds = function(...) forgetPlaying(); return stopAll(...) end
  end
  return M
end

return M
