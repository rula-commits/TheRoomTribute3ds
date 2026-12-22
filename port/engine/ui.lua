-- engine/ui.lua: the top-screen UI for input model option B.
--
-- The game draws its UI inside the Flash stage. On the 3DS the stage is the
-- touch screen and the UI moves to the top screen, so:
--   * buttons inside the UI clips (talk, HUD, popups) leave the touch-screen
--     hit test, except the dialogue box's click catcher (548), which covers
--     the whole stage while text is open: any tap advances text, as a click
--     anywhere did in Flash
--   * the remaining UI buttons (menus in the dialogue box such as the coffee
--     order, the music and mission HUD buttons) are reached with the D-pad
--     and pressed with A
--   * ui.state() describes what the top screen shows; the renderer draws it
-- Port features (not in the original), chosen 2026-12-18:
--   * hold A to fast-forward dialogue
--   * Select cycles optional hints: mission, spoons, unseeable things, secret room
local as2 = require("as2")
local engine = require("engine.core")
local P = require("engine.player")
local D = require("data.clips")
local H = require("data.hints")
local G = as2.G

local ui = { focus = nil, hintPage = 0, holdA = 0, fullSince = nil }
engine.ui = ui

-- root clips that belong on the top screen (see the plan, UI layer)
ui.UI_CLIPS = { talk = true, moneyhud = true, timer = true, missionhud = true, ragemeter = true,
                spooninv = true, hudmusic = true, spoonfind = true, medalbox = true,
                progressbar = true, buttonhelp = true, cursor = true,
                i0 = true, i1 = true, i2 = true }  -- inventory slots: D-pad + A, no stylus taps
ui.CLICK_CATCHER = 548
ui.FF_DELAY = 8  -- frames a full line stays up while A is held

local function uiRoot(c)
  while c and c ~= P.root do
    local parent = rawget(c, "__parent")
    if parent == P.root then
      local name = rawget(c, "__name")
      return name and ui.UI_CLIPS[name] and name or nil
    end
    c = parent
  end
  return nil
end
ui.uiRoot = uiRoot

-- touch screen: everything except UI buttons, but keep the click catcher
-- The cursor clip is also on the top screen, but the item it shows while you hold one
-- (dress, flowers, ...) carries the invisible "use item" button (ids 201, 206, ...).
-- It must stay tappable, or tapping Lisa with the dress just triggers her normal click.
P.filter = function(b)
  if rawget(b, "__button") == ui.CLICK_CATCHER then return true end
  local root = uiRoot(b)
  return root == nil or root == "cursor"
end

local S = require("scripts.clips")
local function clickable(b)
  local h = S.buttons[rawget(b, "__button")]
  return h and (h.release or h.press)
end

-- an inventory slot (i0..i2) is only a choice while it holds an item
local function slotFilled(root)
  local n = tonumber(root:match("^i(%d)$"))
  if not n then return true end
  return n < (as2.len(G.a_Inventory) or 0)
end

-- top-screen buttons the D-pad can reach, in reading order
function ui.choices()
  local list = {}
  for _, b in ipairs(P.buttons) do
    if not rawget(b, "__removed") and rawget(b, "__button") ~= ui.CLICK_CATCHER and P.visible(b)
       and uiRoot(b) and uiRoot(b) ~= "cursor" and uiRoot(b) ~= "hudmusic"   -- music is in the Start menu
       and clickable(b) and slotFilled(uiRoot(b)) then
      local x, y = P.toStage(b, 0, 0)
      list[#list + 1] = { button = b, root = uiRoot(b), x = x, y = y }
    end
  end
  table.sort(list, function(a, b) if math.abs(a.y - b.y) > 8 then return a.y < b.y end return a.x < b.x end)
  return list
end

-- menu choices inside the dialogue box (coffee order, tapes, books, ...)
-- the RPG battle menu (Throw football / Glamour / Run ...) is a clip on the bottom screen, so it is
-- not a top-screen button: its buttons are collected here so the D-pad and A can pick from it
local function inBattleMenu(b)
  local rpg = rawget(G, "rpg")
  local menu = rpg and rawget(rpg, "battlemenu")
  if not menu then return false end
  local c = b
  while c do
    if c == menu then return true end
    c = rawget(c, "__parent")
  end
  return false
end

local function menuChoices()
  local out = {}
  for _, c in ipairs(ui.choices()) do if c.root == "talk" then out[#out + 1] = c end end
  if #out == 0 and rawget(G, "rpg") then
    for _, b in ipairs(P.buttons) do
      if not rawget(b, "__removed") and P.visible(b) and clickable(b) and inBattleMenu(b) then
        local x, y = P.toStage(b, 0, 0)
        out[#out + 1] = { button = b, root = "battle", x = x, y = y }
      end
    end
    table.sort(out, function(a, b) if math.abs(a.y - b.y) > 8 then return a.y < b.y end return a.x < b.x end)
  end
  return out
end
ui.menuChoices = menuChoices

local function textOpen() return as2.t(G.textbox) end
local function lineFull() return textOpen() and G.a_Dialog and G.textbox == G.a_Dialog[0] end

-- D-pad: move focus through top-screen buttons
function ui.move(dir)
  -- an open menu in the dialogue box takes the D-pad; otherwise every top-screen button
  local list = menuChoices()
  if #list == 0 then list = ui.choices() end
  if #list == 0 then ui.focus = nil; return end
  local idx = 0
  for i, c in ipairs(list) do if c.button == ui.focus then idx = i end end
  idx = idx + (dir > 0 and 1 or -1)
  if idx < 1 then idx = #list elseif idx > #list then idx = 1 end
  if ui.focus and ui.focus ~= list[idx].button then P.fire(ui.focus, "rollOut") end
  ui.focus = list[idx].button
  P.fire(ui.focus, "rollOver")
end

-- X: start on the first held item; holding nothing, it does nothing (a dialogue menu still moves)
function ui.focusFirst()
  if #menuChoices() > 0 then ui.move(1); return end
  for _, c in ipairs(ui.choices()) do
    if c.root == "i0" then
      ui.focus = c.button; P.fire(ui.focus, "rollOver"); return
    end
  end
end

local function press(b)
  P.fire(b, "rollOver"); P.fire(b, "press"); P.fire(b, "release"); P.fire(b, "rollOut")
end

-- A pressed: a focused top-screen button, else the first menu choice, else text
function ui.a()
  ui.holdA, ui.fullSince = 0, nil
  if ui.focus and not rawget(ui.focus, "__removed") and P.visible(ui.focus) then
    local b = ui.focus; ui.focus = nil; press(b); return
  end
  ui.focus = nil
  local menu = menuChoices()
  if #menu > 0 then return end  -- a menu is up: pick with the D-pad first
  if textOpen() then G.f_TextClick(); P.flush() end
end

-- A held (called every frame while held): fast-forward dialogue
function ui.holdingA()
  ui.holdA = ui.holdA + 1
  if ui.holdA < 12 or not textOpen() or #menuChoices() > 0 then return end
  if not lineFull() then
    G.f_TextClick(); P.flush()                                     -- finish the line now
  elseif not ui.fullSince then
    ui.fullSince = engine.frameCount
  elseif engine.frameCount - ui.fullSince >= ui.FF_DELAY then
    G.f_TextClick(); P.flush(); ui.fullSince = nil                -- next line
  end
end
function ui.releaseA() ui.holdA, ui.fullSince = 0, nil end

-- B: the original "s" key (skip intro, clear the conversation)
function ui.b() P.key("s") end

-- Select: cycle the hint pages (0 = off)
ui.HINT_PAGES = { "mission", "spoons", "unsee", "secret" }
function ui.select() ui.hintPage = (ui.hintPage + 1) % (#ui.HINT_PAGES + 1) end

function ui.hint()
  local page = ui.HINT_PAGES[ui.hintPage]
  if not page then return nil end
  if page == "mission" then
    local m = as2.t(G.mission) and as2.str(G.mission) or nil
    local lines = { m and (H.missions[m] or "No hint for this mission.") or H.noMission }
    if m and H.extra[m] then lines[2] = H.extra[m] end
    return { title = "Hint", lines = lines }
  elseif page == "spoons" then
    local lines, found = {}, 0
    for i = 1, 10 do
      if G.a_spoons and as2.t(G.a_spoons[i]) then found = found + 1
      else lines[#lines + 1] = H.spoons[i].name .. ": " .. H.spoons[i].where end
    end
    if #lines == 0 then lines[1] = "You found every spoon. " .. H.spoonsNote end
    return { title = string.format("Spoons %d/10", found), lines = lines }
  elseif page == "unsee" then
    local lines, seen, total = {}, 0, 0
    for flag, where in pairs(H.unsee) do
      total = total + 1
      if as2.t(G[flag]) then seen = seen + 1 else lines[#lines + 1] = where end
    end
    table.sort(lines)
    if #lines == 0 then lines[1] = "You have seen them all." end
    return { title = string.format("Things to unsee %d/%d", seen, total), lines = lines }
  else
    return { title = "Secret room", lines = { as2.t(G.foundroom) and "You found it." or H.secretRoom } }
  end
end

-- what the top screen shows ----------------------------------------------------
local cursorLabels = {}
for name, f in pairs(D.sprites[296].labels) do cursorLabels[f] = name end
local ITEMS = { dress = true, flowers = true, recorder = true, tape = true, tux = true, gun = true,
                knife = true, bananas = true, cheese = true, drano = true, ham = true, jellyjar = true,
                lettuce = true, loaf = true, mouse = true, pbjar = true, sponge = true, tomatoes = true,
                toppings = true, football = true }

function ui.state()
  local verb = G.cursor and cursorLabels[G.cursor._currentframe]
  local menu = {}
  for i, c in ipairs(menuChoices()) do
    menu[i] = { button = rawget(c.button, "__button"), parent = rawget(rawget(c.button, "__parent"), "__name"),
                focused = c.button == ui.focus }
  end
  return {
    room = engine.rootLog[#engine.rootLog],
    verb = (verb and not ITEMS[verb]) and verb or nil,
    held = (verb and ITEMS[verb]) and verb or nil,
    text = textOpen() and G.textbox or nil,
    speaker = textOpen() and G.a_Face and G.a_Face[0] or nil,
    queued = textOpen() and ((as2.len(G.a_Dialog) or 1) - 1) or 0,
    menu = menu,
    focus = ui.focus and rawget(ui.focus, "__button") or nil,
    focusSlot = ui.focus and (uiRoot(ui.focus) or ""):match("^i%d$") or nil,  -- "i0".."i2" while an item is highlighted
    focusName = ui.focus and (function()
      local root = uiRoot(ui.focus) or ""
      local slot = tonumber(root:match("^i(%d)$"))
      if slot then return tostring(G.a_Inventory and G.a_Inventory[slot] or "item") end
      return ({ hudmusic = "music", missionhud = "mission" })[root]
    end)() or nil,
    mission = as2.t(G.mission) and as2.str(G.mission) or nil,
    money = G.money, rage = G.rage,
    inventory = G.a_Inventory,
    hint = ui.hint(),
    fastForward = ui.holdA >= 12,
  }
end

return ui
