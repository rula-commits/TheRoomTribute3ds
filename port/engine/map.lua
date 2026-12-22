-- engine/map.lua: the top-screen map (a port feature; the original game has no map).
-- Logic and input only; main.lua draws it with M.view().
--   M.update()     once per frame: marks the current room as visited
--   M.toggle()     Y opens / closes        M.move(dir)  D-pad: "up", "down", "left", "right"
--   M.close()      B or Y
-- While the map is open the game is paused (main.lua stops ticking the engine).
-- Visited rooms are kept in map_visited.sav (all play, so Continue keeps them) and in each
-- manual save slot (engine/savegame.lua calls M.snapshot / M.restore).
local as2 = require("as2")
local engine = require("engine.core")
local D = require("data.clips")
local L = require("data.maplayout")
local G = as2.G

local M = { isOpen = false, sel = nil, visited = {}, layout = L, FILE = "map_visited.sav" }
engine.map = M

-- the secret room stays off the map until it has been found (port choice: the map should
-- not give away the secret; the hints page still does if asked)
M.HIDE_SECRET_UNTIL_VISITED = true

local labelOfFrame = {}
for label, n in pairs(D.labels or {}) do labelOfFrame[n] = label end

function M.currentRoom()
  return labelOfFrame[G._currentframe]
end

-- persistence ------------------------------------------------------------------------------
local function fsRead(p)
  if not (love and love.filesystem and love.filesystem.read) then return M.mem end
  local ok, data = pcall(love.filesystem.read, p)
  if ok and type(data) == "string" then return data end
  return nil
end
local function fsWrite(p, data)
  if not (love and love.filesystem and love.filesystem.write) then M.mem = data; return end
  pcall(love.filesystem.write, p, data)
end

function M.snapshot()
  local list = {}
  for label in pairs(M.visited) do list[#list + 1] = label end
  table.sort(list)
  return list
end

local function persist() fsWrite(M.FILE, table.concat(M.snapshot(), "\n")) end

-- list of labels (from a save slot or the file) -> visited set; unknown labels are ignored
function M.restore(list, keepCurrent)
  M.visited = {}
  if type(list) == "table" then
    for k, v in pairs(list) do
      local label = type(v) == "string" and v or (type(k) == "string" and v == true and k) or nil
      if label and L.rooms[label] then M.visited[label] = true end
    end
  end
  if keepCurrent then
    local cur = M.currentRoom()
    if cur and L.rooms[cur] then M.visited[cur] = true end
  end
  persist()
end

function M.loadFile()
  local text = fsRead(M.FILE)
  if not text then return end
  for label in text:gmatch("[%w_]+") do
    if L.rooms[label] then M.visited[label] = true end
  end
end

-- per frame: remember where the player has been
local lastRoom
function M.update()
  local room = M.currentRoom()
  if room == lastRoom then return end
  lastRoom = room
  if room and L.rooms[room] and not M.visited[room] then
    M.visited[room] = true
    persist()
  end
end

-- open / close / select ----------------------------------------------------------------------
local function shown(label)
  local r = L.rooms[label]
  if not r then return false end
  if r.secret and M.HIDE_SECRET_UNTIL_VISITED and not M.visited[label] then return false end
  return true
end
M.shown = shown

function M.open()
  M.isOpen = true
  local cur = M.currentRoom()
  if cur and shown(cur) then M.sel = cur
  elseif not (M.sel and shown(M.sel)) then M.sel = "theroom" end
end
function M.close() M.isOpen = false end
function M.toggle() if M.isOpen then M.close() else M.open() end end

local DIRS = { left = { -1, 0 }, right = { 1, 0 }, up = { 0, -1 }, down = { 0, 1 } }

-- rooms joined by a door (for the D-pad: a linked room wins over one just as near)
local linked = {}
for _, l in ipairs(L.links) do
  linked[l[1] .. ">" .. l[2]] = true; linked[l[2] .. ">" .. l[1]] = true
end

-- move the selection to the nearest shown room in that direction
function M.move(dir)
  local d = DIRS[dir]
  local from = L.rooms[M.sel or ""]
  if not d or not from then return end
  local best, bestScore
  for label, r in pairs(L.rooms) do
    if label ~= M.sel and shown(label) then
      local dx, dy = r.x - from.x, r.y - from.y
      local along = dx * d[1] + dy * d[2]          -- distance in the pressed direction
      local across = math.abs(dx * d[2] - dy * d[1]) -- sideways distance
      if along > 0 then
        local score = along + across * 2
        if linked[M.sel .. ">" .. label] then score = score * 0.5 end
        if not bestScore or score < bestScore or (score == bestScore and label < best) then
          best, bestScore = label, score
        end
      end
    end
  end
  if best then M.sel = best end
end

-- what to draw ----------------------------------------------------------------------------
-- { title, rooms = { {label, short, x, y, w, h, current, visited, selected} },
--   links = { {x1, y1, x2, y2, known} }, selected = {name, region, visited, current},
--   counts = {visited, total}, footer }
function M.view()
  local cur = M.currentRoom()
  local out = { title = "MAP", rooms = {}, links = {}, footer = "D-pad: move   B / Y: close" }
  local w, h = L.boxW, L.boxH
  local total, seen = 0, 0
  for label, r in pairs(L.rooms) do
    if shown(label) then
      total = total + 1
      if M.visited[label] then seen = seen + 1 end
      out.rooms[#out.rooms + 1] = {
        label = label, short = r.short, x = r.x - w / 2, y = r.y - h / 2, w = w, h = h,
        current = label == cur, visited = M.visited[label] == true, selected = label == M.sel,
      }
    end
  end
  table.sort(out.rooms, function(a, b) if a.y ~= b.y then return a.y < b.y end return a.x < b.x end)
  for _, l in ipairs(L.links) do
    local a, b = L.rooms[l[1]], L.rooms[l[2]]
    if shown(l[1]) and shown(l[2]) then
      out.links[#out.links + 1] = { a.x, a.y, b.x, b.y, known = M.visited[l[1]] == true or M.visited[l[2]] == true }
    end
  end
  local s = L.rooms[M.sel or ""]
  if s then
    out.selected = {
      name = s.name, region = L.regions[s.region] and L.regions[s.region].name or "",
      visited = M.visited[M.sel] == true, current = M.sel == cur,
    }
  end
  out.counts = { visited = seen, total = total }
  out.here = cur and L.rooms[cur] and shown(cur) and cur or nil
  return out
end

M.loadFile()
return M
