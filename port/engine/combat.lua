-- engine/combat.lua: changes to the turn-based fights (new in the port, not in the SWF).
--   * a missed meter does no damage, even on a stunned enemy;
--   * timed dodge: press A (or tap) as an enemy hit lands. 3 damage becomes 1, 1 becomes 0.
--     Only the first press of each enemy attack counts, so mashing does not work;
--   * Mark and the dinosaur say a line before their 3-damage attack;
--   * Run still loses the action, but gives your side a 33% auto-dodge for the rest of the fight.
-- Loaded by main.lua after engine.dinofight.
local as2 = require("as2")
local engine = require("engine.core")
local S = require("scripts.clips")
local G, NIL = as2.G, as2.NIL

local M = { enemy = false, first = nil, hitAt = nil, note = nil, noteUntil = 0, steady = false }
M.AUTO = 33        -- percent
M.RUN_NOTE = { 1, "I can't run... but now I can see it coming." }

-- ticks (60 per second) around the moment the hit shows in which a press dodges it
M.BEFORE, M.AFTER = 15, 24
M.WARNING = { mark = { 30, "Watch this, Johnny." }, dino = { 40, "RAAAWR! I'm definitely hungry." } }

local function now() return engine.frameCount end
local function playerSide(zone)
  return zone and (zone.num == 1 or (zone.num == 2 and as2.lt(G.cp_theroom, 100)))
end
local function startAttack() M.enemy, M.first, M.hitAt = true, nil, nil end
local function endAttack() M.enemy, M.first, M.hitAt = false, nil, nil end

function M.press()
  if M.enemy and not M.first and not as2.t(G.textbox) then M.first = now() end
end

local function dodged()
  return M.enemy and M.first ~= nil and M.hitAt ~= nil
    and M.first >= M.hitAt - M.BEFORE and M.first <= M.hitAt + M.AFTER
end
local function note(text) M.note, M.noteUntil = text, now() + 70 end
-- your own press first; after Run there is also the automatic chance
local function dodge()
  if dodged() then note("Dodged!") return true end
  if M.steady and as2.random(100) < M.AUTO then note("Auto-dodge!") return true end
  return false
end

-- text for the bottom screen, or nil
function M.prompt()
  if engine.rootLog[#engine.rootLog] ~= "rpg" or as2.t(G.textbox) then return nil end
  if M.note and now() < M.noteUntil then return M.note end
  if M.enemy and not M.hitAt then return "A: dodge as the hit lands" end
  return nil
end

local slash = S.frames[4160]
do
  local orig = slash[5]     -- the hit shows: decides 0, 1 or 3
  slash[5] = function(self)
    if not as2.t((G.rpg or NIL).perfectHit) then G.rpg.chrisStun = false end
    if playerSide(self._parent) then M.hitAt = now() end
    return orig(self)
  end
end
do
  local orig = slash[64]    -- the damage is applied
  slash[64] = function(self)
    if playerSide(self._parent) and as2.gt(self.health_mod, 0) then
      if dodge() then
        self.health_mod = as2.gt(self.health_mod, 1) and 1 or 0
      end
      endAttack()
    end
    return orig(self)
  end
end
do
  local orig = slash[65]    -- Chris's shot shows
  slash[65] = function(self)
    if playerSide(self._parent) then M.hitAt = now() end
    return orig(self)
  end
end
do
  local orig = slash[98]    -- Chris's shot does its 1 damage
  slash[98] = function(self)
    self.health_mod = 1     -- the original shows whatever number was left over
    local miss = playerSide(self._parent) and dodge()
    local damage = G.f_RPGDamage
    if miss then
      G.f_RPGDamage = as2.fn(function(zone) damage(zone, 0) end)
    end
    orig(self)
    if miss then
      G.f_RPGDamage = damage
      as2.m((self._parent or NIL).healthnum, "gotoAndStop", 1)
    end
    endAttack()
  end
end

-- Run: the original answer (and lost action) stays, then Johnny's line
for _, id in ipairs({ 4461, 4467 }) do
  local orig = S.buttons[id].release
  S.buttons[id].release = function(self)
    orig(self)
    if not M.steady then
      M.steady = true
      G.chat(M.RUN_NOTE[1], M.RUN_NOTE[2])
    end
  end
end

local function wrap(name, fn)
  local orig = G[name]
  G[name] = as2.fn(function(...) return fn(orig, ...) end)
end
wrap("f_SetupRPG", function(orig, ...) M.steady, M.note = false, nil; endAttack(); return orig(...) end)
wrap("f_RPGChrisTurn", function(orig, ...) startAttack(); return orig(...) end)
wrap("f_RPGJohnnyTurn", function(orig, ...) endAttack(); return orig(...) end)
wrap("f_RPGSwitch", function(orig, ...) endAttack(); return orig(...) end)
wrap("f_RPGMarkTurn", function(orig, ...)
  if as2.lt(G.cp_theroom, 100) then endAttack(); return orig(...) end   -- Mark is on your side
  -- Johnny is stunned here only when the big hit is coming
  if as2.t((G.rpg or NIL).chrisStun) then
    local line = G.claudettefight == 1 and M.WARNING.dino or M.WARNING.mark
    local args = { ... }
    endAttack()
    G.chat(line[1], line[2])
    G.textComplete = as2.fn(function() startAttack(); orig((unpack or table.unpack)(args)) end)
    return
  end
  startAttack()
  return orig(...)
end)

return M
