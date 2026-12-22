-- engine/loadmenu.lua: "Which save do you want to load?" on the title screen.
-- Tapping Continue (or pressing A on it) used to load the autosave straight away. Now it opens
-- this list on the top screen: the autosave (the game's own checkpoint, written when Johnny goes
-- to bed, "resume from morning") and the three manual slots of the pause menu.
-- Logic and input only; main.lua draws it with M.view() and routes D-pad / A / B to it.
local as2 = require("as2")
local G = as2.G
local SG = require("engine.savegame")
local pausemenu = require("engine.pausemenu")
local S = require("scripts.clips")

local M = { isOpen = false, sel = 1, msg = nil, msgTime = 0 }
local MSG_FRAMES = 150

-- rows: autosave, slot 1..SLOTS, back
local rows = { { kind = "auto" } }
for i = 1, SG.SLOTS do rows[#rows + 1] = { kind = "slot", slot = i } end
rows[#rows + 1] = { kind = "back" }

local infos = {}          -- slot -> SG.info
local autoInfo = nil      -- { day, money } of the autosave, or nil
local loadAuto = nil      -- loads the autosave (the game's own Continue)

local REREAD = 30          -- the card can be unreadable for a moment: look again while open
local rereadWait = 0

local function readAuto()
  local ok, has = pcall(function() return as2.t(G.f_SavedGame()) end)
  if ok and has then
    local data = (G.so or {}).data
    if data then autoInfo = { day = data.day, money = data.money } end
  end
end

local function refresh()
  for i = 1, SG.SLOTS do infos[i] = SG.info(i) end
  autoInfo = nil
  readAuto()
end

-- read only what is still missing; a save already listed stays listed
local function reread()
  for i = 1, SG.SLOTS do infos[i] = infos[i] or SG.info(i) end
  if not autoInfo then readAuto() end
end

local function autoText()
  if not autoInfo then return "Empty" end
  local parts = { "Resume from morning" }
  if autoInfo.day then parts[#parts + 1] = "Day " .. tostring(autoInfo.day) end
  if autoInfo.money then parts[#parts + 1] = "$" .. tostring(math.floor(tonumber(autoInfo.money) or 0)) end
  return table.concat(parts, "  ")
end

local function say(text) M.msg, M.msgTime = text, MSG_FRAMES end

function M.open(loadAutosave)
  loadAuto = loadAutosave
  refresh()
  rereadWait = 0
  M.isOpen, M.sel, M.msg = true, 1, nil
  if not autoInfo then
    for i = 1, SG.SLOTS do if infos[i] then M.sel = i + 1; break end end   -- start on a save that exists
  end
end

function M.close() M.isOpen, M.tap = false, false end

function M.move(dir)
  M.sel = M.sel + (dir > 0 and 1 or -1)
  if M.sel < 1 then M.sel = #rows elseif M.sel > #rows then M.sel = 1 end
  M.msg = nil
end

function M.press()
  local row = rows[M.sel]
  if row.kind == "back" then
    M.close()
  elseif row.kind == "auto" then
    if not autoInfo then say("There is no autosave yet."); return end
    M.close()
    if loadAuto then loadAuto() end
  else
    if not infos[row.slot] then say("Slot " .. row.slot .. " is empty."); return end
    local ok, text = SG.load(row.slot)
    if ok then M.close() else say(text) end
  end
end

function M.back() M.close() end

function M.update()
  rereadWait = rereadWait + 1
  if rereadWait >= REREAD then rereadWait = 0; reread() end
  if M.msgTime > 0 then
    M.msgTime = M.msgTime - 1
    if M.msgTime == 0 then M.msg = nil end
  end
end

-- same shape as pausemenu.view(): { title, rows = { {text, enabled, selected} }, msg, footer }
function M.view()
  local out = { title = "LOAD GAME", rows = {}, msg = M.msg }
  for i, row in ipairs(rows) do
    local text, enabled
    if row.kind == "auto" then
      text, enabled = "Autosave:  " .. autoText(), autoInfo ~= nil
    elseif row.kind == "slot" then
      text, enabled = "Slot " .. row.slot .. ":  " .. pausemenu.summary(infos[row.slot]), infos[row.slot] ~= nil
    else
      text, enabled = "Back", true
    end
    out.rows[i] = { text = text, enabled = enabled, selected = (i == M.sel) }
  end
  out.footer = "D-pad: move   A / Continue: load   B: back"
  return out
end

-- Continue button of the title screen (button 332): open the list instead of loading at once.
-- The button's own handler is kept and becomes the "autosave" row.
local btn = S.buttons and S.buttons[332]
local orig = btn and btn.release
if orig then
  btn.release = function(self)
    if M.isOpen then return end
    M.open(function() orig(self) end)
  end
end

return M
