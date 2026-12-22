-- engine/init.lua: load the ported game.
--   local engine = require("engine")
--   engine.start()        -- root frame 3: build the stage, run frame_3's top-level code
--   engine.tick()         -- once per 60 Hz step
--   engine.pointerDown/Move/Up(x, y) in Flash stage coordinates (0..640, 0..480)
local as2 = require("as2")
local engine = require("engine.core")

for _, m in ipairs({ "text", "movement", "collision", "items", "missions", "fades",
                     "audio", "level", "minigames", "story_shared" }) do
  require("engine." .. m)
end
require("story")             -- every room's story code; engine code calls into it
local player = require("engine.player")
require("engine.ui")               -- top-screen UI, hints, fast-forward (option B)
require("engine.map")              -- top-screen map (Y)

function engine.start()
  local G = as2.G
  G._currentframe = 3
  player.rootGoto(3, nil, false)   -- frame 3's script is the engine itself (boot.lua)
  player.flush()
  require("engine.boot")()
  player.flush()
end

return engine
