-- engine/fixes.lua: small hand-written corrections to the generated engine / story code.
-- (The generated files say "edit the generator"; this file is separate so a regeneration
-- does not lose these.)
local as2 = require("as2")
local engine = require("engine.core")
local G = as2.G

-- Bedroom closet / bathroom overlay. A trigger clip (sprite 157) inside the closet fades the
-- overlay out when Johnny walks into the up-left corner (the alcove with the tub) and back in
-- when he leaves; while it is up, a blocker button covers the tub and its hotspot.
-- The trigger's load handler does `self.p1 = G.p1`, but it loads before Johnny's own clip exists,
-- so p1 stayed nil: the overlay never faded and the tub could neither be seen nor tapped.
-- Give the trigger the live player every tick.
local TRIGGER_SID = 157
local function giveClosetTriggerThePlayer()
  local game = rawget(G, "game")
  local closet = game and rawget(game, "closet")
  local disp = closet and rawget(closet, "__disp")
  local p1 = rawget(G, "p1")
  if not disp or not p1 then return end
  for _, kid in pairs(disp) do
    if rawget(kid, "__sid") == TRIGGER_SID and rawget(kid, "p1") ~= p1 then
      rawset(kid, "p1", p1)
    end
  end
end

local tick = engine.tick
engine.tick = function(...)
  giveClosetTriggerThePlayer()
  return tick(...)
end
