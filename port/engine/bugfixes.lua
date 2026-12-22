-- engine/bugfixes.lua: fixes for bugs players reported in the original game
-- (see "Player feedback on the original" in the port plan). Separate from the generated files.
local as2 = require("as2")
local G = as2.G

local M = {}

-- Football throw: Johnny could walk while the throw meter was running, so the ball left from
-- a spot the scene did not expect and could end up stuck (reports p198, p284, p291, p303, p318).
-- While the throw meter is up (the clip G.fmv sits on its "throw" frame) walk requests for
-- Johnny are ignored. The catch (frame "catch") is not locked: Johnny has to walk to the X there.
function M.inThrow()
  local fmv = rawget(G, "fmv")
  if not fmv then return false end
  local labels = rawget(fmv, "__labels")
  local throw = labels and labels.throw
  return throw ~= nil and rawget(fmv, "_currentframe") == throw
end

local walk = G.f_WalktoXY
G.f_WalktoXY = as2.fn(function(zone, x, y)
  if zone ~= nil and zone == rawget(G, "p1") and M.inThrow() then return end
  return walk(zone, x, y)
end)

-- Title screen: the Continue screen used to appear only when the autosave (written when Johnny goes
-- to bed) existed. A player with a manual save but no autosave went straight to the intro and could
-- not reach the save. Now any save (autosave or one of the manual slots) shows the Continue screen.
local goTime = G.f_GoTime
G.f_GoTime = as2.fn(function()
  if not as2.t(G.f_SavedGame()) then
    local SG = require("engine.savegame")
    for slot = 1, SG.SLOTS do
      if SG.info(slot) then return G.gotoAndStop("continue") end
    end
  end
  return goTime()
end)

-- Day 2: after the bank scene the player has to buy flowers, but stepping back outside the bank set
-- "Go home." (and a load from a slot saved after that left no mission at all), so the hint box was
-- wrong or empty. While the flowers are still owed the mission is "Buy roses for Lisa.".
local FLOWERS = "Buy roses for Lisa."
function M.flowersOwed()
  return G.day == 2 and as2.t(G.worked) and not as2.t(G.gotflowers) and G.flowertalk == 2
end
local mission = G.f_Mission
G.f_Mission = as2.fn(function(text)
  if text == "Go home." and M.flowersOwed() then text = FLOWERS end
  return mission(text)
end)
local SGm = require("engine.savegame")
local sgLoad = SGm.load
function SGm.load(slot)
  local ok, msg = sgLoad(slot)
  if ok and not as2.t(G.mission) and M.flowersOwed() then G.f_Mission(FLOWERS) end
  return ok, msg
end

-- Placing Johnny also places his followers. Where a screen has no follower clip and no Johnny clip
-- (the battle screen), both are "nothing", which compare as equal, so f_SetXY called itself until
-- the stack overflowed. Flash stopped such a loop silently. Never place a clip inside its own call.
do
  local G = require("as2").G
  local orig, busy, NONE = G.f_SetXY, {}, {}
  G.f_SetXY = require("as2").fn(function(zone, x, y)
    local key = zone == nil and NONE or zone
    if busy[key] then return end
    busy[key] = true
    orig(zone, x, y)
    busy[key] = nil
  end)
end

-- The battle menu clip can stay hidden from an earlier fight, and no fight opens it at its start.
do
  local as2 = require("as2")
  local G, NIL = as2.G, as2.NIL
  local orig = G.f_SetupRPG
  G.f_SetupRPG = as2.fn(function(...)
    orig(...)
    if as2.ge(G.cp_theroom, 100) then
      G.f_RPGJohnnyTurn()   -- Johnny always starts these fights
    else
      as2.m((G.rpg or NIL).battlemenu, "gotoAndStop", 1)
    end
  end)
end

return M
