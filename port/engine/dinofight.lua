-- engine/dinofight.lua: the Claudette dinosaur fight (new content, not in the SWF).
-- See "Future - Claudette fight.md" and "Dinosaur battler art spec.md".
--
-- At the roof birthday party, clicking Claudette plays four new lines; she turns into a
-- dinosaur (a pteranodon) and Johnny fights it alone in the RPG battle (root frame 37).
-- At the party cp_theroom is 101, so the battle code takes its ">= 100" path, the one the
-- Mark fight at the party uses: Johnny alone, the enemy on the Mark side of every check
-- (turns, damage, health bar). The dinosaur therefore reuses Mark's turn logic as it is.
-- This module only adds:
--   * the art: a new frame 5 in the enemy-side and party-side battler clips (4327, 4451),
--     new body clips built from data/dino_atlas.lua, and a portrait frame (3) in the health
--     bar clip 4490;
--   * the start (f_RoofClaudette), the win (back to the party), the loss and the try-again.
-- G.claudettefight: nil = not yet, 1 = fighting (also while retrying), 2 = won.
-- Loaded by main.lua's "Patches" step, after the story code and the renderer.
local as2 = require("as2")
local engine = require("engine.core")
local D = require("data.clips")
local T = require("data.timelines")
local S = require("scripts.clips")
local A = require("data.atlases")
local Q = require("data.dino_atlas")
local G, NIL = as2.G, as2.NIL

local M = {}
engine.dinofight = M

-- tuning (the same as the Mark fight: Johnny 12, Mark 9)
M.JOHNNY_HEALTH = 12
M.DINO_HEALTH = 9
M.DINO = 5            -- frame of the battler clips 4327 / 4451 that holds the dinosaur

-- dialogue (speaker 40 = Claudette, 1 = Johnny)
M.LINES = {
  { 40, "Have you changed your mind about lending Shirley that money?" },
  { 40, "I just found out I'm definitely turning into a dinosaur." },
  { 1, "I thought you said you definitely have cancer." },
  { 40, "But I don't want to have cancer. I want to turn into a dinosaur." },
}
M.AFTER = { 40, "Oh, I feel much better now." }   -- placeholder: clicked again after the fight

local function active() return G.claudettefight == 1 end

---------------------------------------------------------------------------------------------
-- Art: shapes, clips and the atlas page
---------------------------------------------------------------------------------------------
local SHAPE0, SPRITE0 = 90001, 90100
local shapeOf = {}
do
  local keys = {}
  for k in pairs(Q) do keys[#keys + 1] = k end
  table.sort(keys)
  for i, k in ipairs(keys) do
    local q, id = Q[k], SHAPE0 + i - 1
    -- shape bounds {w, h, xmin, ymin} in Flash units (x2); the atlas quads are in data/dino_fight_atlas.lua
    D.shapes[id] = { q[3] * 2, q[4] * 2, q[5] * 2, q[6] * 2 }
    shapeOf[k] = id
  end
end

-- The console has no room for the dinosaur on top of the normal battle pages (and has no smaller
-- texture format with transparency), so this fight has its own set with only what it can show.
local normalRoom, dinoRoom = A.rooms.rpg, require("data.dino_fight_atlas")
local function setPage(on)
  A.rooms.rpg = on and dinoRoom or normalRoom
end
M.setPage = setPage

local function place(depth, cid, name, x, y)
  return { depth, cid, name or false, x or 0, y or 0, 100, 100, 0, 0, false }
end

-- a sprite: frames = { [f] = {ops} }, labels = { name = f }, scripts = { [f] = fn(self) }
local function sprite(id, n, frames, labels, scripts)
  D.sprites[id] = { frames = n, labels = labels or {}, kids = {}, place = {}, w = 0, h = 0 }
  T.sprites[id] = frames
  S.frames[id] = scripts or {}
end

-- a clip that shows images in turn: seq = { {key, firstFrame}, ... }, n frames long
local function strip(id, n, seq, scripts)
  local frames = {}
  for i, s in ipairs(seq) do
    local f = s[2]
    frames[f] = frames[f] or {}
    if i > 1 then table.insert(frames[f], { 1 }) end
    table.insert(frames[f], place(1, shapeOf[s[1]]))
  end
  sprite(id, n, frames, {}, scripts)
end

local function stop(self) as2.m(self, "stop") end
-- inside a state clip: self._parent = body, body._parent = the battler clip (p1..p4)
local function battler(self) return ((self._parent) or NIL)._parent end

local FRONT_BODY, BACK_BODY = SPRITE0, SPRITE0 + 1
local MAD, DIE, TAUNT, ATTACK, PORTRAIT = SPRITE0 + 2, SPRITE0 + 3, SPRITE0 + 4, SPRITE0 + 5, SPRITE0 + 6

-- front view (the enemy side, Johnny's turn)
strip(MAD, 31, { { "front/mad/001", 1 }, { "front/mad/002", 31 } }, { [31] = stop })
strip(DIE, 150, { { "front/die/001", 1 }, { "front/die/002", 21 }, { "front/die/003", 41 } }, {
  [1] = function() G.f_FadeSong(nil) end,
  [150] = function(self) G.f_DinoWin(); stop(self) end,
})
sprite(FRONT_BODY, 5, {
  [1] = { place(1, shapeOf["front/idle/001"]) },
  [2] = { { 1 }, place(1, shapeOf["front/hit/001"]) },
  [3] = { { 1 }, place(1, MAD) },
  [4] = { { 1 }, place(1, shapeOf["front/block/001"]) },
  [5] = { { 1 }, place(1, DIE) },
}, {
  -- "pimp" is Mark's answer to a taunt (f_RPGTaunt picks it 1 time in 3): the dinosaur blocks
  idle = 1, hit = 2, mad = 3, block = 4, die = 5, pimp = 4, glamoured = 2,
}, { [1] = stop })

-- back view (the dinosaur's turn); timings follow Mark's taunt (4412) and attack (4432)
strip(TAUNT, 120, { { "back/taunt/001", 1 } }, {
  [60] = function(self)   -- the roar makes Johnny flinch (Mark's Glamour gives heart eyes here)
    as2.m(((battler(self) or NIL).victim or NIL).body, "gotoAndStop", "hit")
  end,
  [120] = function(self) as2.m(battler(self), "f_Destin"); stop(self) end,
})
strip(ATTACK, 110, { { "back/attack/001", 1 }, { "back/attack/002", 25 }, { "back/attack/003", 60 } }, {
  [25] = function(self)   -- the strike lands: the victim's hit effect works out the damage
    as2.m(((battler(self) or NIL).victim or NIL).slash, "gotoAndPlay", "go")
  end,
  [110] = function(self) as2.m(battler(self), "f_Destin"); stop(self) end,
})
sprite(BACK_BODY, 3, {
  [1] = { place(1, shapeOf["back/idle/001"]) },
  [2] = { { 1 }, place(1, TAUNT) },
  [3] = { { 1 }, place(1, ATTACK) },
}, { idle = 1, taunt = 2, attack = 3 }, { [1] = stop })

-- battler clips: frame 5 = the dinosaur. Positions in each clip's own coordinates:
--   4327 (enemy side): feet on Mark's ground line (y 6), body centred where Mark stands
--   4451 (party side): torso bottom at the screen's bottom-left, cut off by the edge
local function addFrame(sid, n, ops)
  D.sprites[sid].frames = math.max(D.sprites[sid].frames, n)
  T.sprites[sid][n] = ops
end
addFrame(4327, M.DINO, { { 1 }, place(1, FRONT_BODY, "body", 15, 6) })
addFrame(4451, M.DINO, { { 1 }, place(1, BACK_BODY, "body", 62, 17) })

-- health bar: frame 3 = frame 2 (Johnny + one enemy on the mbar) with the dinosaur's portrait
sprite(PORTRAIT, 1, { [1] = { place(1, shapeOf["portrait"]) } })
-- and the name plate (shape 4489: "JOHNNY ... MARK") swapped for "JOHNNY ... CLAUDETTE"
addFrame(4490, 3, { { 1 }, place(1, PORTRAIT, false, 179, 29), { 15 }, place(15, shapeOf["nameplate"]) })
do
  local orig = S.frames[4490][1]
  S.frames[4490][1] = function(self)
    if active() then as2.m(self, "gotoAndStop", 3) else orig(self) end
  end
end

---------------------------------------------------------------------------------------------
-- Story: start, win, loss, try again
---------------------------------------------------------------------------------------------
G.f_DinoFightStart = as2.fn(function()
  if G.claudettefight ~= 1 then M.partySong = G.song end   -- not again on a retry
  G.claudettefight = 1
  setPage(true)
  as2.m(G.cursor, "gotoAndStop", 1)
  G.f_ChangeSong((G.song2 or NIL).m_battle)
  -- a straight cut into the battle: the dither fade the other fights use, no intro clip
  G.fader.destin = "rpg"
  G.f_FadeDitherGradient(1, 4294901760, G.f_FadedOut, "middle")
end)

G.f_DinoWin = as2.fn(function()
  G.claudettefight = 2
  M.returning = true   -- the roof must not replay the burglar scene
  setPage(false)
  G.f_FadeSong(M.partySong or (G.song1 or NIL).m_theme)
  -- back to the party: cp_theroom is still 101, so the roof sets the party up again
  G.fader.destin = "roof"
  G.f_FadeDitherGradient(1, 4278190080, G.f_FadedOut, "middle")
end)

G.f_RoofClaudette = as2.fn(function()
  if G.claudettefight == 2 then
    G.chat(M.AFTER[1], M.AFTER[2])
    return
  end
  for _, l in ipairs(M.LINES) do G.chat(l[1], l[2]) end
  G.textComplete = G.f_DinoFightStart
end)

-- Back from a won fight: the roof runs f_RoofParty0 again, which would fade out the music and
-- replay the burglar scene. That one time, only place the party. The lines below are the setup
-- part of f_RoofParty0 (story/roof.lua, generated); keep them in step with it.
local function partyWithoutScene()
  G.f_SetXY(G.p1, ((G.game or NIL).p_johnny or NIL)._x, ((G.game or NIL).p_johnny or NIL)._y)
  G.f_LookDown(G.p1)
  G.denny = (G.game or NIL).p3;
  (G.denny or NIL).num = 27
  G.f_SetXY(G.denny, ((G.game or NIL).p_denny or NIL)._x, ((G.game or NIL).p_denny or NIL)._y)
  G.f_LookRight(G.denny);
  (G.denny or NIL).f_Click = G.f_RoofDenny
  as2.m((G.denny or NIL).clicker, "gotoAndStop", "on")
  G.claudette = (G.game or NIL).p5;
  (G.claudette or NIL).num = 42
  G.f_SetXY(G.claudette, ((G.game or NIL).p_claudette or NIL)._x, ((G.game or NIL).p_claudette or NIL)._y)
  G.f_LookLeft(G.claudette);
  (G.claudette or NIL).f_Click = G.f_RoofClaudette
  as2.m((G.claudette or NIL).clicker, "gotoAndStop", "on")
  G.boss = (G.game or NIL).p7;
  (G.boss or NIL).num = 100
  G.f_SetXY(G.boss, ((G.game or NIL).p_boss or NIL)._x, ((G.game or NIL).p_boss or NIL)._y);
  (G.boss or NIL).f_Click = G.f_RoofBoss
  as2.m((G.boss or NIL).clicker, "gotoAndStop", "on")
  G.michelle = (G.game or NIL).f1;
  (G.michelle or NIL).num = 62
  G.f_SetXY(G.michelle, ((G.game or NIL).p_michelle or NIL)._x, ((G.game or NIL).p_michelle or NIL)._y);
  (G.michelle or NIL).f_Click = G.f_RoofMichelle
  as2.m((G.michelle or NIL).clicker, "gotoAndStop", "on")
  G.mike = (G.game or NIL).f2;
  (G.mike or NIL).num = 66
  G.f_SetXY(G.mike, ((G.game or NIL).p_mike or NIL)._x, ((G.game or NIL).p_mike or NIL)._y);
  (G.mike or NIL).f_Click = G.f_RoofMike
  as2.m((G.mike or NIL).clicker, "gotoAndStop", "on")
  G.game_default_y = (G.game or NIL)._y
end

do
  local orig = G.f_RoofParty0
  G.f_RoofParty0 = as2.fn(function(...)
    if M.returning then
      M.returning = false
      partyWithoutScene()
    else
      orig(...)
    end
  end)
end

-- Battle setup: the >= 100 branch sets up the Mark fight; swap Mark for the dinosaur.
do
  local orig = G.f_SetupRPG
  G.f_SetupRPG = as2.fn(function(...)
    orig(...)
    if not active() then return end
    local rpg = G.rpg
    rpg.p3.num = M.DINO
    as2.m((rpg or NIL).p3, "gotoAndStop", M.DINO)
    rpg.jhealth_max = M.JOHNNY_HEALTH
    rpg.mhealth_max = M.DINO_HEALTH
    rpg.jhealth = rpg.jhealth_max
    rpg.mhealth = rpg.mhealth_max
    -- Open Johnny's menu ourselves: after a lost fight it can still be hidden.
    G.f_RPGJohnnyTurn()
  end)
end

-- Damage: the dinosaur's health is the Mark-side health (mhealth, mbar).
do
  local orig = G.f_RPGDamage
  G.f_RPGDamage = as2.fn(function(zone, health_mod)
    if zone and zone ~= NIL and zone.num == M.DINO then
      zone.num = 2
      orig(zone, health_mod)
      zone.num = M.DINO
    else
      orig(zone, health_mod)
    end
  end)
end

-- Run: the menu is the Mark party fight's, whose Run answers with a line of Lisa's.
M.RUN_LINE = { 40, "Don't you walk away from me, Johnny!" }
do
  local orig = S.buttons[4461].release
  S.buttons[4461].release = function(self)
    if not active() then return orig(self) end
    G.chat(M.RUN_LINE[1], M.RUN_LINE[2])
    G.textComplete = G.f_RPGSwitch          -- the turn is lost, as in the original
    as2.m(self, "gotoAndStop", "blank")
  end
end

-- Loss: at the party Johnny's KO ends with f_InteruptFight (the Mark fight is always
-- interrupted). In the dinosaur fight it goes to the try-again screen instead.
do
  local orig = G.f_InteruptFight
  G.f_InteruptFight = as2.fn(function(...)
    if active() then
      G.fader.destin = "tryagain"
      G.f_FadeOut()
    else
      orig(...)
    end
  end)
end

do
  local orig = G.f_TryAgain
  G.f_TryAgain = as2.fn(function(...)
    if active() then
      G.chat(1, "Let's try that again, shall we?")
      G.textComplete = G.f_DinoFightStart
    else
      orig(...)
    end
  end)
end

return M
