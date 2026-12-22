-- engine/swapfix.lua: when a Flash frame swaps the picture at a depth without giving a position, the
-- new picture keeps the old one's place. The converter wrote "position 0, 0, size 100%" for those
-- swaps, so walking and acting figures jumped off screen (the car burglar, among others). This puts
-- the previous placement back, in memory, once at startup.
-- ops: {depth} = remove; {depth, clip (0 = only move), name, x, y, xscale, yscale, r0, r1, colour}
local T = require("data.timelines")

local function identity(o) return o[4] == 0 and o[5] == 0 and o[6] == 100 and o[7] == 100 and o[8] == 0 and o[9] == 0 end

local fixed = 0
for _, frames in pairs(T.sprites) do
  local order = {}
  for f in pairs(frames) do order[#order + 1] = f end
  table.sort(order)
  local at = {}                             -- depth -> the op that last placed or moved it
  for _, f in ipairs(order) do
    for _, o in ipairs(frames[f]) do
      local d, clip = o[1], o[2]
      if clip == nil then
        at[d] = nil
      else
        local prev = at[d]
        if clip ~= 0 and prev and identity(o) and not identity(prev) then
          for i = 4, 9 do o[i] = prev[i] end
          fixed = fixed + 1
        end
        at[d] = o
      end
    end
  end
end

return fixed
