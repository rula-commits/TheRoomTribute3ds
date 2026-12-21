-- engine/savegame.lua: manual save slots (3).
--
-- Separate from the game's own checkpoint (G.f_Save in story/sleep.lua, written when you go
-- to bed, always continues in the bedroom). A manual save stores the room you are in plus
-- the story state, and loading puts Johnny back at the entrance (the door he last used) of
-- that room, with the same inventory, money, flags and mission.
--
--   SG.canSave()      -> ok, reason      (only when idle in a room)
--   SG.save(slot)     -> ok, message
--   SG.load(slot)     -> ok, message
--   SG.info(slot)     -> nil | { room, roomName, day, dayname, money, savedAt }
--
-- Files: save_slot1.sav .. save_slot3.sav in the LÖVE save directory (as2 serialiser).
local as2 = require("as2")
local engine = require("engine.core")
local D = require("data.clips")
local G = as2.G

local SG = { SLOTS = 3, VERSION = 1, mem = {} }

-- Rooms a manual save is allowed in (ordinary walk-around rooms). Minigames, fights,
-- cutscenes, the intro and the endings are not.
SG.ROOMS = {
  theroom = "The Room", bedroom = "Bedroom", aptexterior = "Apartment", foyer1 = "Foyer",
  foyer2 = "Foyer", foyer3 = "Foyer", roof = "Roof", dressexterior = "Dress shop",
  bankexterior = "Bank", flowerexterior = "Flower shop", sidestreet = "Side street",
  electronicexterior = "Electronics", coffeeexterior = "Coffee shop", police = "Police",
  park1 = "Park", park2 = "Park", alley = "Alley", dressinterior = "Dress shop (inside)",
  flowerinterior = "Flower shop (inside)", electronicinterior = "Electronics (inside)",
  coffeeinterior = "Coffee shop (inside)", bankinterior = "Bank (inside)",
  policeinterior = "Police (inside)", dennyroom = "Denny's room", secretroom = "Secret room",
  markroom = "Mark's room", kitchen = "Kitchen",
}

-- Story state that is saved: everything G.f_NewGame sets, plus what the original checkpoint
-- (G.f_Save) and the room scripts keep between rooms. Only plain data (numbers, strings,
-- booleans, arrays and objects of those) is ever written; clips and sounds are skipped.
local VARS = {
  -- progress
  "day", "dayname", "bedtime", "mission", "newgame",
  "cp_theroom", "cp_bedroom", "cp_dennyroom", "cp_phone", "cp_diary",
  -- stats
  "money", "money2", "rage", "outfit", "jacket", "worked", "perfect_catch", "perfect_throw",
  -- items / party
  "a_Inventory", "a_Party", "a_spoons", "smashed", "sandwich1", "sandwich2",
  "gotdress", "gotflowers", "gotrecorder", "usedrecorder", "gottux", "tuxready", "havetape",
  "gotspoon", "havegun", "recording", "newtux",
  -- story flags
  "foundroom", "smashmode", "chasechris", "chrisjoke", "noexit", "drugfight", "claudettefight", "chrisjail",
  "flowertalk", "confront", "starving", "mikealley", "mikevisit", "stairlisten", "tuxhome",
  "showermission", "needshower", "makefood", "hothead", "coffeeshop", "markhall", "jog",
  "dennycoffee",
  "phone1", "phone2", "phone3", "phone4", "phone1new", "phone2new", "phone3new",
  "diary0", "diary1", "diary2", "diary3", "diary4", "diary5", "diary6", "diary7", "diary8", "diary9",
  "diary1new", "diary2new", "diary3new", "diary4new", "diary5new", "diary6new", "diary7new",
  "diary8new", "diary9new",
  "unsee_vandal", "unsee_couch", "unsee_crap", "unsee_hottub", "unsee_worship", "unsee_balloon",
}
local ALLOWED = {}
for _, name in ipairs(VARS) do ALLOWED[name] = true end

-- file access ---------------------------------------------------------------------------
local function path(slot) return "save_slot" .. slot .. ".sav" end

local function fsRead(p)
  if not (love and love.filesystem and love.filesystem.read) then return SG.mem[p] end
  local ok, data = pcall(love.filesystem.read, p)
  if ok and type(data) == "string" and data ~= "" then return data end
  return nil
end

local function fsWrite(p, data)
  if not (love and love.filesystem and love.filesystem.write) then SG.mem[p] = data; return true end
  local ok, res = pcall(love.filesystem.write, p, data)
  return ok and res ~= false
end

-- plain-data copy (nil for clips, sounds, functions, anything deeper than 6 levels) --------
local function snap(v, depth)
  local t = type(v)
  if t == "number" or t == "string" or t == "boolean" then return v end
  if t ~= "table" or depth > 6 then return nil end
  local mt = getmetatable(v)
  if mt ~= nil and mt ~= as2.ArrayMT then return nil end
  if mt == as2.ArrayMT then
    local n = rawget(v, "__n") or 0
    local out = as2.newarray(n)
    for i = 0, n - 1 do rawset(out, i, snap(rawget(v, i), depth + 1)) end
    return out
  end
  local out = {}
  for k, x in pairs(v) do
    if (type(k) == "string" and k:sub(1, 2) ~= "__") or type(k) == "number" then
      out[k] = snap(x, depth + 1)
    end
  end
  return out
end

local function readRecord(slot)
  local text = fsRead(path(slot))
  if not text then return nil end
  local rec = as2.deserialize(text)
  if type(rec) ~= "table" or type(rec.vars) ~= "table" or not SG.ROOMS[rec.room] then return nil end
  return rec
end

-- queries -------------------------------------------------------------------------------
function SG.roomLabel()
  local cur = G._currentframe
  for label, n in pairs(D.labels or {}) do if n == cur then return label end end
  return nil
end

-- Saving is only allowed when nothing is going on: in an ordinary room, no dialogue or
-- menu open, no fade or door transition running, Johnny standing still.
function SG.canSave()
  local room = SG.roomLabel()
  if not room or not SG.ROOMS[room] then return false, "Can't save here." end
  if as2.t(G.textbox) or (G.a_Dialog and (as2.len(G.a_Dialog) or 0) > 0) then
    return false, "Finish talking first."
  end
  -- a scripted scene is running: the dialogue box is not at rest, or a text callback is pending
  local talk = rawget(G, "talk")
  local off = talk and talk.__labels and talk.__labels.off
  if as2.t(G.textComplete) or (off and talk._currentframe ~= off) then
    return false, "Wait for the scene to finish."
  end
  local ui = engine.ui
  if ui and ui.menuChoices and #ui.menuChoices() > 0 then return false, "Finish the menu first." end
  local fade = rawget(G, "fadeMc")
  if fade and rawget(fade, "onEnterFrame") then return false, "Wait for the screen to finish fading." end
  local p1 = rawget(G, "p1")
  if not p1 then return false, "Can't save yet." end
  if as2.t(p1.moving) then return false, "Wait until Johnny stops walking." end
  return true
end

function SG.info(slot)
  local rec = readRecord(slot)
  if not rec then return nil end
  local v = rec.vars
  return {
    room = rec.room, roomName = SG.ROOMS[rec.room],
    day = v.day, dayname = v.dayname, money = v.money, savedAt = rec.savedAt,
  }
end

-- save ----------------------------------------------------------------------------------
function SG.save(slot)
  local ok, why = SG.canSave()
  if not ok then return false, why end
  local vars = {}
  for _, name in ipairs(VARS) do
    local v = snap(rawget(G, name), 0)
    if v ~= nil then vars[name] = v end
  end
  local door = tonumber(G.door)
  local rec = {
    version = SG.VERSION, room = SG.roomLabel(), door = door,
    savedAt = os.time and os.time() or 0, vars = vars,
    map = engine.map and engine.map.snapshot() or nil,   -- visited rooms (engine/map.lua)
  }
  if not fsWrite(path(slot), as2.serialize(rec)) then return false, "Could not write the save file." end
  return true, "Saved to slot " .. slot .. "."
end

-- load ----------------------------------------------------------------------------------
function SG.load(slot)
  local rec = readRecord(slot)
  if not rec then return false, "Slot " .. slot .. " is empty." end
  local P = engine.player

  -- known baseline: forget this session's values, let a new game fill in its defaults,
  -- then lay the saved state over it
  for _, name in ipairs(VARS) do G[name] = nil end
  G.f_NewGame()
  for name, v in pairs(rec.vars) do
    if ALLOWED[name] then G[name] = v end
  end
  G.newgame = false
  G.door = rec.door or 1
  G.blockfader = false
  G.textbox, G.textComplete, G.screen = nil, nil, nil
  if engine.ui then engine.ui.focus = nil end

  G.f_FadeClear(4278190080)                 -- also stops a fade that was running
  if G.song1 and G.song1.m_theme then G.f_ChangeSong(G.song1.m_theme) end

  -- Going to the room we are already in does nothing (Flash rule), so pass through the
  -- stage-only "fadeclear" frame first (the one the game itself uses between rooms): it tears the old room down, then the room is built afresh.
  G.gotoAndStop("fadeclear"); P.flush()
  G.gotoAndStop(rec.room); P.flush()

  -- visited rooms of that save (saves made before the map have none: only this room)
  if engine.map then engine.map.restore(rec.map, true) end

  -- HUD pieces that live on the stage and are not rebuilt by the room script
  if as2.t(G.mission) then G.f_Mission(G.mission) end
  local rage = as2.num(G.rage)
  as2.m(G.ragemeter, "gotoAndStop", (rage == rage and rage > 0) and (rage + 1) or 1)
  return true, "Loaded slot " .. slot .. "."
end

return SG
