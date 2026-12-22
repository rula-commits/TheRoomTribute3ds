-- engine/medals.lua: local achievements (the Flash game reported these to Newgrounds).
-- Kept in medals.sav, shared by all save slots. main.lua draws the banner, pausemenu lists them.
local M = { got = {}, banner = nil, timer = 0 }

M.NAMES = { "Best Friend", "Bookworm", "Bugged", "Destroyer", "Nastwich", "Payback", "Perfect Drug", "Pusher",
            "Quarterback", "Rainmaker", "Receiver", "Runner", "The Johnny", "The Machine", "The Room", "Unsee" }

local FILE, FRAMES = "medals.sav", 240
local queue = {}

-- merge what is on the card into memory; false if the file is there but cannot be read right now
local function read()
  if not (love and love.filesystem and love.filesystem.read) then return true end
  local ok, data = pcall(love.filesystem.read, FILE)
  if ok and type(data) == "string" and data ~= "" then
    for name in data:gmatch("[^\r\n]+") do M.got[name] = true end
    return true
  end
  return not (love.filesystem.getInfo and love.filesystem.getInfo(FILE))
end

local function write()
  if not (love and love.filesystem and love.filesystem.write) then return end
  if not read() then return end        -- never overwrite medals that could not be read
  local list = {}
  for name in pairs(M.got) do list[#list + 1] = name end
  table.sort(list)
  pcall(love.filesystem.write, FILE, table.concat(list, "\n"))
end

function M.award(name)
  read()
  if M.got[name] then return end
  M.got[name] = true
  write()
  queue[#queue + 1] = name
end

-- once per frame
function M.tick()
  if M.timer > 0 then M.timer = M.timer - 1 end
  if M.timer == 0 then
    M.banner = table.remove(queue, 1)
    if M.banner then M.timer = FRAMES end
  end
end

function M.count()
  read()
  local n = 0
  for _, name in ipairs(M.NAMES) do if M.got[name] then n = n + 1 end end
  return n
end

return M
