-- engine/pausemenu.lua: the Start-button menu (save / load / resume / quit).
-- Logic and input only; main.lua draws it with M.view() on the top screen.
--   M.toggle()  Start / Esc            M.move(dir)  D-pad up/down
--   M.press()   A                      M.back()     B
-- While the menu is open the game is paused (main.lua stops ticking the engine).
local SG = require("engine.savegame")
local medals = require("engine.medals")

-- debug: show the version / memory line on the top screen (off at every start)
local M = { isOpen = false, sel = 1, confirm = nil, msg = nil, msgTime = 0, debug = false }

local MSG_FRAMES = 150

local function game() return require("as2").G end
local function musicOff() return require("as2").t(game().musicoff) end

-- rows: Save 1..3, Load 1..3, Resume, Quit
local rows = {}
for i = 1, SG.SLOTS do rows[#rows + 1] = { kind = "save", slot = i } end
for i = 1, SG.SLOTS do rows[#rows + 1] = { kind = "load", slot = i } end
rows[#rows + 1] = { kind = "resume" }
rows[#rows + 1] = { kind = "medals" }
rows[#rows + 1] = { kind = "music" }
rows[#rows + 1] = { kind = "debug" }
rows[#rows + 1] = { kind = "quit" }

local infos = {}            -- slot -> SG.info, read when the menu opens / after a save
local canSave, saveWhy = false, nil

local function commas(n)
  n = tonumber(n)
  if not n then return "?" end
  local s = string.format("%d", math.floor(n + 0.5))
  local sign = ""
  if s:sub(1, 1) == "-" then sign, s = "-", s:sub(2) end
  local out = (s:reverse():gsub("(%d%d%d)", "%1,")):reverse()
  return sign .. out:gsub("^,", "")
end

local function stamp(t)
  if not (t and os and os.date) then return "" end
  local ok, s = pcall(os.date, "%m/%d %H:%M", t)
  return ok and s or ""
end

local function summary(info)
  if not info then return "Empty" end
  local parts = { info.roomName or info.room }
  if info.day then parts[#parts + 1] = "Day " .. tostring(info.day) end
  if info.money then parts[#parts + 1] = "$" .. commas(info.money) end
  local when = stamp(info.savedAt)
  if when ~= "" then parts[#parts + 1] = when end
  return table.concat(parts, "  ")
end

M.summary = summary   -- shared with engine/loadmenu.lua

-- The console sometimes cannot read the card for a moment, so a slot that reads as empty may not be.
-- Missing slots are read again every REREAD frames while the menu is open.
local REREAD = 30
local rereadWait = 0

local function reread(slot)
  infos[slot] = infos[slot] or SG.info(slot)
  return infos[slot]
end

local function refresh()
  for i = 1, SG.SLOTS do infos[i] = SG.info(i) end
  canSave, saveWhy = SG.canSave()
end

local function say(text) M.msg, M.msgTime = text, MSG_FRAMES end

function M.open()
  refresh()
  rereadWait = 0
  M.isOpen, M.sel, M.confirm, M.msg = true, 1, nil, nil
  M.page = nil
  if not canSave then say(saveWhy) end
end

function M.close() M.isOpen, M.confirm = false, nil end
function M.toggle() if M.isOpen then M.close() else M.open() end end

function M.move(dir)
  if M.confirm or M.page then return end
  M.sel = M.sel + (dir > 0 and 1 or -1)
  if M.sel < 1 then M.sel = #rows elseif M.sel > #rows then M.sel = 1 end
  M.msg = nil
end

local function doSave(slot)
  local ok, text = SG.save(slot)
  say(text)
  if ok then
    infos[slot] = SG.info(slot) or infos[slot]
    canSave, saveWhy = SG.canSave()
  end
end

local function doLoad(slot)
  local ok, text = SG.load(slot)
  if ok then M.close() else say(text) end
end

function M.press()
  if M.page then M.page = nil; return end
  if M.confirm then
    local act = M.confirm.run
    M.confirm = nil
    act()
    return
  end
  local row = rows[M.sel]
  if row.kind == "debug" then
    M.debug = not M.debug
  elseif row.kind == "medals" then
    M.page = "medals"
  elseif row.kind == "music" then
    if musicOff() then game().f_MusicOn() else game().f_MusicOff() end
  elseif row.kind == "resume" then
    M.close()
  elseif row.kind == "quit" then
    M.confirm = { text = "Quit the game? Unsaved progress is lost.", run = function() love.event.quit() end }
  elseif row.kind == "save" then
    if not canSave then say(saveWhy); return end
    local slot = row.slot
    if reread(slot) then            -- never overwrite a save just because one read failed
      M.confirm = { text = "Overwrite save " .. slot .. "?", run = function() doSave(slot) end }
    else
      doSave(slot)
    end
  elseif row.kind == "load" then
    local slot = row.slot
    if not reread(slot) then say("Slot " .. slot .. " is empty."); return end
    M.confirm = { text = "Load save " .. slot .. "? Unsaved progress is lost.", run = function() doLoad(slot) end }
  end
end

function M.back()
  if M.confirm then M.confirm = nil elseif M.page then M.page = nil else M.close() end
end

-- called once per frame while open (game time is stopped)
function M.update()
  rereadWait = rereadWait + 1
  if rereadWait >= REREAD then
    rereadWait = 0
    for i = 1, SG.SLOTS do reread(i) end
  end
  if M.msgTime > 0 then
    M.msgTime = M.msgTime - 1
    if M.msgTime == 0 then M.msg = nil end
  end
end

-- what to draw: { title, rows = { {text, enabled, selected} }, confirm, msg, footer }
function M.view()
  local out = { title = "MENU", rows = {}, confirm = M.confirm and M.confirm.text, msg = M.msg }
  if M.page == "medals" then
    out.title = "MEDALS  " .. medals.count() .. "/" .. #medals.NAMES
    out.grid = {}
    for i, name in ipairs(medals.NAMES) do out.grid[i] = { text = name, enabled = medals.got[name] == true } end
    out.footer = "B: back"
    return out
  end
  for i, row in ipairs(rows) do
    local text, enabled
    if row.kind == "save" then
      text, enabled = "Save " .. row.slot .. ":  " .. summary(infos[row.slot]), canSave
    elseif row.kind == "load" then
      text, enabled = "Load " .. row.slot .. ":  " .. summary(infos[row.slot]), infos[row.slot] ~= nil
    elseif row.kind == "medals" then
      text, enabled = "Medals  " .. medals.count() .. "/" .. #medals.NAMES, true
    elseif row.kind == "music" then
      text, enabled = "Music: " .. (musicOff() and "off" or "on"), true
    elseif row.kind == "debug" then
      text, enabled = "Debug info: " .. (M.debug and "on" or "off"), true
    elseif row.kind == "resume" then
      text, enabled = "Resume", true
    else
      text, enabled = "Quit game", true
    end
    out.rows[i] = { text = text, enabled = enabled, selected = (i == M.sel) }
  end
  out.footer = M.confirm and "A: yes    B: no" or "D-pad: move    A: choose    B / Start: back"
  return out
end

return M
