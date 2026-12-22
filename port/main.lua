-- main.lua: desktop LÖVE 11.x / LÖVE Potion harness for the ported game.
-- Draws the bottom screen (320x240) directly from the timeline player's clip
-- tree using per-room 0.5x atlases (engine/renderer.lua), and adds the full
-- buttons-only fallback (Option A inside Option B) so control-coverage passes:
--   * Hold L / Left Shift  outline every hotspot on the bottom screen
--   * L / R (Q / E)        snap virtual cursor to previous/next hotspot (the cursor no longer follows the Circle Pad)
--   * Circle Pad (WASD)    walk the character, like the D-pad (it also moves dialogue-menu / top-screen focus)
--   * A / Enter            click hovered hotspot (when cursor active) or advance text; hold to fast-forward.
--                          With no cursor, no text and nothing focused: use what Johnny is facing,
--                          else the hotspot nearest him (floor buttons are never picked)
--   * B / Backspace        skip (the game's "s" key: intro, whole conversation)
--   * D-pad / Arrows       walk the character (hold to keep walking). When a dialogue menu or a
--                          top-screen button is focused, the D-pad moves that focus instead.
--   * X                    toggle top-screen focus (items, HUD buttons); A presses the focused one
--   * Select / Tab         cycle hints: mission, spoons, unseeable things, secret room, off
--   * Y / M                map of the town on the top screen (D-pad moves, B / Y closes; game pauses)
--   * L + Y / F1           status panel on the top screen (tick counter, fade, renderer)
--   * H                    toggle full debug overlay (walls, doors, hotspots, rigs)
--   * Start / Esc          pause menu: save (3 slots) / load / resume / quit
-- Headless frame dump: `love . --dump-frame theroom out.png`
package.path = "./?.lua;./?/init.lua;" .. package.path
-- The heavy modules are NOT required here any more: that blocked startup on a black screen.
-- They are required one at a time by the loader below (see "Staged loader"), so a loading
-- screen can be drawn between steps. Every function further down sees them as upvalues.
local as2, engine, renderer, pausemenu, loadmenu, map, D, T, G
local P, ui
local aHeld = false
local lHeld = false
local showDebug = false
local showStatus = false   -- L+Y / F1: tick, room, fade and renderer status on the top screen
local lastDt = 0
local lastClick = ""

local STEP, acc = 1 / 60, 0
local SCALE = 0.5            -- Flash stage 640x480 -> 320x240 bottom screen
local BX, BY = 40, 240       -- desktop: where the bottom screen is drawn
local font
local mapFont                   -- small font for the map boxes

-- The player's error screen loads a new 3 MB font, which can crash the console and hide the error.
-- Write the error to the SD card first, then show the screen with the font already in memory.
do
  local stock = love.errorhandler or love.errhand
  function love.errorhandler(msg)
    local report = debug.traceback(tostring(msg), 2) .. string.format("\nlua %dK\n", math.floor(collectgarbage("count")))
    for _, path in ipairs({ "sdmc:/errorlog.txt", "errorlog.txt" }) do
      local f = io.open(path, "w")
      if f then f:write(report); f:close(); break end
    end
    if font then love.graphics.newFont = function() return font end end
    if stock then return stock(msg) end
  end
end
local START = "intro"
local dumpPath = nil
local dumpFramesLeft = 0

-- Virtual cursor (buttons-only fallback for Old 3DS / controller play)
local vcursor = { active = false, x = 320, y = 240, speed = 0, snapIdx = 0 }
local musicHeld = false   -- the pause menu has stopped the music
-- Set to false to leave the music alone when Start opens the pause menu (use it to test a freeze on Start).
local PAUSE_MUSIC = true

local function currentRoomName()
  local cur = G._currentframe
  for label, n in pairs(D.labels or {}) do
    if n == cur then return label end
  end
  return "frame_" .. tostring(cur)
end

-- local rectangle of clip c -> stage rectangle (translation and scale only)
local function toStage(c, x0, y0, x1, y1)
  while c and c ~= P.root do
    local sx, sy = c._xscale / 100, c._yscale / 100
    x0, x1 = c._x + x0 * sx, c._x + x1 * sx
    y0, y1 = c._y + y0 * sy, c._y + y1 * sy
    c = rawget(c, "__parent")
  end
  return math.min(x0, x1), math.min(y0, y1), math.abs(x1 - x0), math.abs(y1 - y0)
end

local function visibleHotspots()
  local list = {}
  for _, b in ipairs(P.buttons) do
    local hb = T.buttons[rawget(b, "__button")]
    if hb and not rawget(b, "__removed") and P.visible(b) and (not P.filter or P.filter(b)) then
      local x, y, w, h = toStage(b, hb[1], hb[2], hb[3], hb[4])
      -- Ignore the full-stage dialogue click catcher when snapping
      if rawget(b, "__button") ~= (ui and ui.CLICK_CATCHER) and w > 0 and h > 0 then
        list[#list + 1] = { b = b, x = x, y = y, w = w, h = h, cx = x + w * 0.5, cy = y + h * 0.5 }
      end
    end
  end
  table.sort(list, function(a, b)
    if math.abs(a.cx - b.cx) > 12 then return a.cx < b.cx end
    return a.cy < b.cy
  end)
  return list
end

local function snapHotspot(dir)
  local list = visibleHotspots()
  if #list == 0 then return end
  vcursor.active = true
  vcursor.snapIdx = ((vcursor.snapIdx + dir - 1) % #list) + 1
  local h = list[vcursor.snapIdx]
  vcursor.x, vcursor.y = h.cx, h.cy
  P.pointerMove(vcursor.x, vcursor.y)
end


-- A with no cursor: interact with what Johnny is facing, else the hotspot nearest him
-- BEGIN nearest hotspot
local MAX_HOTSPOT_AREA = 0.5 * 640 * 480   -- anything bigger is a room-wide catcher, not an object
local FACE_REACH = 100                      -- how far ahead "facing" looks, in stage units (50 px on screen)
local BODY_HEIGHT = 70                      -- Johnny's body above his collision box (as in the debug overlay)
local floorSet = {}                         -- floor buttons, never picked by A (set after the D-pad block)
local facing = nil                          -- "left" / "right" / "up" / "down"; nil until he walks or turns
local pick = nil                            -- brief outline drawn on the hotspot A just used

-- the strip in front of Johnny (stage coordinates): x0, y0, x1, y1
local function frontArea(p1, px, py)
  local z = p1.zone or {}
  local l, r = px + as2.num(z.left or -15), px + as2.num(z.right or 15)
  local t, b = py + as2.num(z.top or -10) - BODY_HEIGHT, py + as2.num(z.bottom or 0)
  if facing == "left"  then return l - FACE_REACH, t, px, b end
  if facing == "right" then return px, t, r + FACE_REACH, b end
  if facing == "up"    then return l, t - FACE_REACH, r, py end
  return l, py, r, b + FACE_REACH
end

-- does hotspot h reach into that strip, with its centre on the side he is looking at?
local function inFront(h, px, py, x0, y0, x1, y1)
  if facing == "left"  and h.cx >= px then return false end
  if facing == "right" and h.cx <= px then return false end
  if facing == "up"    and h.cy >= py then return false end
  if facing == "down"  and h.cy <= py then return false end
  return h.x <= x1 and h.x + h.w >= x0 and h.y <= y1 and h.y + h.h >= y0
end

local function nearestHotspot()
  local p1, game = G.p1, G.game
  if not p1 then return nil end
  local px = as2.num(p1._x) + (game and as2.num(game._x) or 0)   -- Johnny in stage coordinates
  local py = as2.num(p1._y) + (game and as2.num(game._y) or 0)
  local x0, y0, x1, y1
  if facing then x0, y0, x1, y1 = frontArea(p1, px, py) end
  local best, bestD, front, frontD
  local list = {}
  for _, h in ipairs(visibleHotspots()) do
    if h.w * h.h <= MAX_HOTSPOT_AREA and not floorSet[rawget(h.b, "__button")] then list[#list + 1] = h end
  end
  -- a big area he is standing in or next to (the closet blocker) gives way to the smaller objects inside it
  local function isContainer(h)
    if px < h.x - 50 or px > h.x + h.w + 50 or py < h.y - 50 or py > h.y + h.h + 50 then return false end
    for _, o in ipairs(list) do
      if o ~= h and o.w * o.h * 2 < h.w * h.h
         and o.cx >= h.x and o.cx <= h.x + h.w and o.cy >= h.y and o.cy <= h.y + h.h then return true end
    end
    return false
  end
  for _, h in ipairs(list) do
    if not isContainer(h) then
      -- distance to the hotspot's rectangle (0 when Johnny stands inside it); centre breaks ties
      local dx = math.max(h.x - px, 0, px - (h.x + h.w))
      local dy = math.max(h.y - py, 0, py - (h.y + h.h))
      local d = dx * dx + dy * dy + ((h.cx - px) ^ 2 + (h.cy - py) ^ 2) * 1e-6
      if not bestD or d < bestD then best, bestD = h, d end
      if facing and (not frontD or d < frontD) and inFront(h, px, py, x0, y0, x1, y1) then front, frontD = h, d end
    end
  end
  return front or best
end
-- END nearest hotspot

-- ---------------------------------------------------------------------------------------
-- D-pad: walk the character (alternate to tapping the floor with the stylus)
-- Walking goes through the game's own tap-to-walk (G.f_WalktoXY sets a goal; G.f_Controls then
-- does speed, wall collision, animation, party trail and door/event checks). While a direction
-- is held, the goal is kept a short distance ahead of the character; on release the goal is
-- set to where the character stands, so it stops and the engine runs its usual stop handling.
-- Blocked axes are dropped (probed with the engine's own G.f_WH / G.f_WV), so walking straight
-- into a wall stops instead of sliding along it.
-- ---------------------------------------------------------------------------------------
local DPAD_DIR = { dpup = "up", dpdown = "down", dpleft = "left", dpright = "right" }
local KEY_DIR = { up = "up", down = "down", left = "left", right = "right" }
local MOVE = { up = -1, left = -1, down = 1, right = 1 }
local dpad = { up = false, down = false, left = false, right = false }
local stick = { up = false, down = false, left = false, right = false }       -- Circle Pad / WASD: walking
local stickHeld = { up = false, down = false, left = false, right = false }   -- Circle Pad past its threshold

-- BEGIN dpad walk
local WALK_STEP, WALK_AHEAD = 3, 40   -- engine speed per axis per tick; how far ahead the goal sits
local walking = false
local DASH = 1.5                      -- Circle Pad walks this much faster; the D-pad stays normal
local boosted = nil                   -- Johnny's own speed, to put back after the tick
local snap = nil                      -- where Johnny stood before the engine tick (for the wall guard)
local dpadWalkError = false

-- A scripted scene is running (same test as SG.canSave): the dialogue clip is not at rest, or a
-- text callback is pending. The D-pad and A must not move Johnny out of it.
local function sceneRunning()
  if as2.t(G.textComplete) then return true end
  local talk = rawget(G, "talk")
  local off = talk and talk.__labels and talk.__labels.off
  return (off and talk._currentframe ~= off) or false
end

local function charReady()
  local p1 = G.p1
  return p1 and as2.t(p1.num) and as2.t(p1.init) and not as2.t(G.textbox) and not as2.t(G.pause)
     and not sceneRunning()
end

-- Johnny's collision box edges from his position (same offsets the engine uses). f_SetXY moves
-- him without refreshing p1.left/right/top/bottom, so rebuild them before probing walls.
local function refreshBounds(p1)
  local z = p1.zone
  p1.left = as2.num(p1._x) + as2.num(z.left); p1.right = as2.num(p1._x) + as2.num(z.right)
  p1.top = as2.num(p1._y) + as2.num(z.top);   p1.bottom = as2.num(p1._y) + as2.num(z.bottom)
end

-- Walk the wall list the same way the debug overlay does (index 0..len-1); fall back to keys.
local function eachWall(fn)
  local walls = G.a_Walls
  if not walls then return false end
  local n = as2.len(walls) or 0
  if n > 0 then
    for i = 0, n - 1 do
      local w = walls[i]
      if w and w.left ~= nil and fn(w) then return true end
    end
    return false
  end
  for _, k in ipairs(as2.keys(walls)) do
    local w = walls[k]
    if w and w.left ~= nil and fn(w) then return true end
  end
  return false
end

-- Would Johnny's collision box, standing at (x, y), overlap any wall?
local function hitsWallAt(p1, x, y)
  local z = p1.zone
  local l, r = x + as2.num(z.left), x + as2.num(z.right)
  local t, b = y + as2.num(z.top),  y + as2.num(z.bottom)
  return eachWall(function(w)
    return r - as2.num(w.left) > 0.01 and as2.num(w.right) - l > 0.01
       and b - as2.num(w.top) > 0.01 and as2.num(w.bottom) - t > 0.01
  end)
end

local function overlapsWall(p1)
  refreshBounds(p1)
  return hitsWallAt(p1, as2.num(p1._x), as2.num(p1._y))
end

local function stopWalking(p1)
  walking = false
  snap = { x = as2.num(p1._x), y = as2.num(p1._y), inside = overlapsWall(p1), frame = G._currentframe, p1 = p1 }
  G.f_WalktoXY(p1, p1._x, p1._y)
end

-- A step is free only if the engine's own wall check lets a full, same-direction step through.
-- (A larger or reversed value is the engine's wall-corner quirk that can shove Johnny through.)
local function stepFree(v, dir, max)
  v = as2.num(v) * dir
  return v > 0.02 and v <= max + 0.01
end

-- Floor limit. In the original game you can only walk by tapping a "floor" button (each calls
-- G.f_WalktoMouse); G.a_Walls only holds furniture and partitions, NOT the outline of the room, so
-- the D-pad could walk off the floor and straight over the room's own walls. Keep Johnny inside the
-- visible floor buttons (what a tap could reach) plus the exit/event zones, which sit just off the
-- floor in a few rooms. These button ids come from scanning scripts/clips.lua for f_WalktoMouse;
-- re-scan if the generated story changes.
local FLOOR_BTN = {}
for id in ("1085,2918,2919,2944,2946,2947,2962,2964,2965,2989,3013,3014,3039,3116,3118,3159,3178,3179,3226,3291,3298,3328,3330,3403,3407,3423,3429,3454,3485,3550,3572,3609,3649,3683,3743,3764,3818,3879,3906,4024,4042"):gmatch("%d+") do FLOOR_BTN[tonumber(id)] = true end

-- Rooms whose original floor button reaches up the wall: the floor's real top edge (stage y), and
-- the strip left open over the steps to the door. Taps on the wall walk to the edge instead.
local FLOOR_TOP = { police = 350 }
local FLOOR_STEPS = { police = { 296, 300, 346, 352 } }
local function limitTaps()          -- called once the engine has loaded
  local tapWalk = G.f_WalktoMouse
  G.f_WalktoMouse = as2.fn(function(...)
    local floor = FLOOR_TOP[currentRoomName()]
    local game, p1 = G.game, G.p1
    if not (floor and game and p1) then return tapWalk(...) end
    local x, y = as2.num(G._xmouse), as2.num(G._ymouse)
    local steps = FLOOR_STEPS[currentRoomName()]          -- taps on the door itself still reach it
    if steps and x >= steps[1] and x <= steps[3] then floor = steps[2] end
    G.f_WalktoXY(p1, x - as2.num(game._x), math.max(y, floor) - as2.num(game._y))
  end)
end

-- Walkable rectangles in game-local coordinates, or nil when the room has no floor button
-- (then nothing is limited).
local function walkRects()
  local game = G.game
  if not game then return nil end
  local gx, gy = as2.num(game._x), as2.num(game._y)
  local rects
  for _, b in ipairs(P.buttons) do
    local id = rawget(b, "__button")
    if FLOOR_BTN[id] and not rawget(b, "__removed") and P.visible(b) then
      local hb = T.buttons[id]
      if hb then
        local x, y, w, h = toStage(b, hb[1], hb[2], hb[3], hb[4])
        rects = rects or {}
        local top, floor = y, FLOOR_TOP[currentRoomName()]
        if floor then top = math.max(y, floor) end
        rects[#rects + 1] = { x - gx, top - gy, x - gx + w, y - gy + h }
      end
    end
  end
  if not rects then return nil end
  for i = 0, (as2.len(G.a_Events) or 0) - 1 do
    local ev = G.a_Events[i]
    if ev and ev.x ~= nil and ev.w ~= nil then
      local ex, ey, ew, eh = as2.num(ev.x), as2.num(ev.y), as2.num(ev.w), as2.num(ev.h)
      rects[#rects + 1] = { ex - ew, ey - eh, ex + ew, ey + eh }
    end
  end
  local steps = FLOOR_STEPS[currentRoomName()]          -- the way up to the door
  if steps then rects[#rects + 1] = { steps[1] - gx, steps[2] - gy, steps[3] - gx, steps[4] - gy } end
  return rects
end

-- Squared distance from (x, y) to the nearest walkable rectangle (0 = inside one).
local function outsideDist(rects, x, y)
  local best = math.huge
  for _, r in ipairs(rects) do
    local dx = math.max(r[1] - x, 0, x - r[3])
    local dy = math.max(r[2] - y, 0, y - r[4])
    local d = dx * dx + dy * dy
    if d < best then best = d; if d == 0 then return 0 end end
  end
  return best
end

-- After a door (or any room change) a direction that is still held does nothing until the D-pad and
-- Circle Pad are let go: otherwise Johnny walked straight on into the next door, often back again.
local stale, padFrame = {}, nil    -- "dup".."sright": held since before a room change, ignored until let go
local PAD_DIRS = { "up", "down", "left", "right" }
local function holdOff()
  for _, d in ipairs(PAD_DIRS) do
    if dpad[d] then stale["d" .. d] = true end
    if stick[d] then stale["s" .. d] = true end
  end
end

local function dpadWalkStep()
  if stale.poll then stale.poll() end
  if G._currentframe ~= padFrame then
    padFrame = G._currentframe
    walking = false                  -- never cancel the new room's own entrance walk
    holdOff()
  end
  -- only the control that was held is ignored: a release the console lost cannot block the others
  local live = {}
  for _, d in ipairs(PAD_DIRS) do
    if not dpad[d] then stale["d" .. d] = nil end
    if not stick[d] then stale["s" .. d] = nil end
    live["d" .. d] = dpad[d] and not stale["d" .. d]
    live["s" .. d] = stick[d] and not stale["s" .. d]
  end
  local dx = ((live.dright or live.sright) and 1 or 0) - ((live.dleft or live.sleft) and 1 or 0)
  local dy = ((live.ddown or live.sdown) and 1 or 0) - ((live.dup or live.sup) and 1 or 0)
  local p1 = G.p1
  if (dx == 0 and dy == 0) or not charReady() then
    if walking and p1 then stopWalking(p1) end
    return
  end
  refreshBounds(p1)
  local dash = not (live.dup or live.ddown or live.dleft or live.dright)   -- Circle Pad only
  local step = dash and WALK_STEP * DASH or WALK_STEP
  local sx, sy = 0, 0
  local px, py = as2.num(p1._x), as2.num(p1._y)
  local inside = hitsWallAt(p1, px, py)      -- already stuck in a wall: let the engine walk him out
  if dx ~= 0 and stepFree(G.f_WH(p1, dx * step), dx, step)
     and (inside or not hitsWallAt(p1, px + dx * step, py)) then sx = dx end
  if dy ~= 0 and stepFree(G.f_WV(p1, dy * step), dy, step)
     and (inside or not hitsWallAt(p1, px, py + dy * step)) then sy = dy end
  -- both axes are free on their own but the diagonal clips a wall corner: don't cut the corner
  if sx ~= 0 and sy ~= 0 and not inside
     and hitsWallAt(p1, px + sx * step, py + sy * step) then sy = 0 end
  -- stay on the floor: a step may not take him further outside the walkable area than he already is
  local okRects, rects = pcall(walkRects)     -- a failure here must never disable D-pad walking
  if not okRects then rects = nil end
  if rects and (sx ~= 0 or sy ~= 0) then
    local cur = outsideDist(rects, px, py)
    if sx ~= 0 and outsideDist(rects, px + sx * step, py) > cur then sx = 0 end
    if sy ~= 0 and outsideDist(rects, px, py + sy * step) > cur then sy = 0 end
    if sx ~= 0 and sy ~= 0 and outsideDist(rects, px + sx * step, py + sy * step) > cur then sy = 0 end
  end
  if sx == 0 and sy == 0 then          -- blocked: stop, and turn to face the pressed direction
    if walking then stopWalking(p1) end
    local look = dx < 0 and G.f_LookLeft or dx > 0 and G.f_LookRight or dy < 0 and G.f_LookUp or G.f_LookDown
    look(p1)
    return
  end
  if not walking then p1.f_Destin = nil end   -- walking by hand cancels a pending "walk there, then act"
  walking = true
  snap = { x = px, y = py, inside = inside, frame = G._currentframe, p1 = p1 }
  if dash and p1.speed_x and p1.speed_y then
    boosted = boosted or { p1 = p1, x = p1.speed_x, y = p1.speed_y }
    p1.speed_x, p1.speed_y = as2.num(boosted.x) * DASH, as2.num(boosted.y) * DASH
  end
  G.f_WalktoXY(p1, snap.x + sx * WALK_AHEAD, snap.y + sy * WALK_AHEAD)
end

-- Safety net, run right after engine.tick(): if the engine's step left Johnny inside a wall he
-- was not inside before, put him back where he stood and stop him.
local function dpadWallGuardStep()
  local s = snap
  snap = nil
  local p1 = G.p1
  if not s or not p1 or s.inside or as2.t(p1.ghost) then return end
  if s.p1 ~= p1 or s.frame ~= G._currentframe then return end   -- door / room change: not a walk step
  local nx, ny = as2.num(p1._x), as2.num(p1._y)
  local bad = overlapsWall(p1)
  local dist = math.max(math.abs(nx - s.x), math.abs(ny - s.y))
  if not bad and dist > 1.5 and dist <= 12 then
    -- the engine moved him further than one step: make sure he did not hop over a thin wall
    local n = math.ceil(dist)
    for i = 1, n - 1 do
      local t = i / n
      if hitsWallAt(p1, s.x + (nx - s.x) * t, s.y + (ny - s.y) * t) then bad = true; break end
    end
  end
  if bad then
    print(string.format("[dpad walk] wall guard: (%.1f,%.1f) -> (%.1f,%.1f) undone", s.x, s.y, nx, ny))
    p1._x, p1._y, p1.x, p1.y = s.x, s.y, s.x, s.y
    refreshBounds(p1)
    p1.goal_x, p1.goal_y = s.x, s.y
    G.f_Depth(p1, p1._y)
  end
end
-- Doors and other event spots only react when Johnny stops inside them (the original game is played
-- by tapping). Holding a direction carried him past, so walking by hand also fires them on entry.
-- Some doors have story checks in the door button itself ("I should take a shower first", the next
-- scene after the sandwiches). button id -> the event spot that button walks Johnny to.
local DOOR_GATES = {
  [1086] = "event1", [1087] = "event2", [1098] = "event3", [2945] = "event1", [2948] = "event2",
  [2963] = "event1", [2988] = "event1", [2990] = "event2", [3040] = "event1", [3177] = "event1",
  [3227] = "event1", [3316] = "event1", [3329] = "event1", [3551] = "event1", [4010] = "event1",
}
local function gatedDoor(ex, ey, ew, eh)
  for _, b in ipairs(P.buttons) do
    local name = DOOR_GATES[rawget(b, "__button")]
    if name and not rawget(b, "__removed") and P.visible(b) then
      local owner = rawget(b, "__parent")
      if owner == P.root then owner = G end
      local spot = owner and owner[name]
      if spot and spot._x and math.abs(as2.num(spot._x) - ex) <= ew and math.abs(as2.num(spot._y) - ey) <= eh then
        return b
      end
    end
  end
end
local function doorStep(s)
  local p1 = G.p1
  if not s or not p1 or s.p1 ~= p1 or s.frame ~= G._currentframe or as2.t(G.noexit) then return end
  local x, y, entered, door = as2.num(p1._x), as2.num(p1._y), false, nil
  for i = 0, (as2.len(G.a_Events) or 0) - 1 do
    local ev = G.a_Events[i]
    if ev and ev.x ~= nil and ev.w ~= nil then
      local ex, ey, ew, eh = as2.num(ev.x), as2.num(ev.y), as2.num(ev.w), as2.num(ev.h)
      if math.abs(x - ex) <= ew and math.abs(y - ey) <= eh
         and not (math.abs(s.x - ex) <= ew and math.abs(s.y - ey) <= eh) then
        entered = true
        door = door or gatedDoor(ex, ey, ew, eh)
      end
    end
  end
  if not entered then return end
  local fader = rawget(G, "fader")
  local fade, text = fader and fader._currentframe, G.textbox
  stopWalking(p1)
  p1.moving = false
  if door then
    -- same as tapping the door: step back out of the spot, then let the button decide
    p1._x, p1._y, p1.x, p1.y = s.x, s.y, s.x, s.y
    p1.goal_x, p1.goal_y = s.x, s.y
    refreshBounds(p1)
    walking = false
    holdOff()
    P.fire(door, "release")
    return
  end
  G.f_HitEvent(p1)
  if (fader and fader._currentframe ~= fade) or G.textbox ~= text or sceneRunning() then
    holdOff()                           -- something happened: wait for the pad to be let go
  end
end
-- END dpad walk
floorSet = FLOOR_BTN

-- Which way Johnny faces: the held D-pad / Circle Pad direction (also when a wall blocks him),
-- otherwise the way the last engine tick moved him (stylus walking). A new room forgets it.
-- Sideways wins on a diagonal, as when the D-pad walk turns him at a wall.
local faceFrame = nil

local function dirOf(dx, dy)
  if dx == 0 and dy == 0 then return nil end
  if math.abs(dx) >= math.abs(dy) then return dx < 0 and "left" or "right" end
  return dy < 0 and "up" or "down"
end

local function facePosition()
  local p1 = G.p1
  if not p1 then return nil end
  return { p1 = p1, x = as2.num(p1._x), y = as2.num(p1._y), frame = G._currentframe }
end

local function trackFacing(before)
  if G._currentframe ~= faceFrame then faceFrame, facing = G._currentframe, nil end
  local dx = ((dpad.right or stick.right) and 1 or 0) - ((dpad.left or stick.left) and 1 or 0)
  local dy = ((dpad.down or stick.down) and 1 or 0) - ((dpad.up or stick.up) and 1 or 0)
  if (dx ~= 0 or dy ~= 0) and charReady() then facing = dirOf(dx, dy); return end
  local p1 = G.p1
  if not before or p1 ~= before.p1 or G._currentframe ~= before.frame then return end
  local mx, my = as2.num(p1._x) - before.x, as2.num(p1._y) - before.y
  if math.max(math.abs(mx), math.abs(my)) > 12 then return end   -- placed by a script, not a step
  facing = dirOf(mx, my) or facing
end

local function updateDpadWalk()
  if dpadWalkError then return end
  local ok, err = pcall(dpadWalkStep)
  if not ok then dpadWalkError = true; print("[dpad walk] disabled: " .. tostring(err)) end
end

local function dpadWallGuard()
  if boosted then                       -- scripted walking keeps the normal speed
    boosted.p1.speed_x, boosted.p1.speed_y = boosted.x, boosted.y
    boosted = nil
  end
  if dpadWalkError then return end
  local s = snap
  local ok, err = pcall(dpadWallGuardStep)
  if ok then ok, err = pcall(doorStep, s) end
  if not ok then dpadWalkError = true; print("[dpad walk] disabled: " .. tostring(err)) end
end

-- a top-screen button (inventory item, HUD button) is focused, and still there
local function focusActive()
  local f = ui.focus
  if not f then return false end
  if rawget(f, "__removed") or not P.visible(f) then ui.focus = nil; return false end
  return true
end

-- D-pad pressed. Top screen when a button is focused or a dialogue menu is up; otherwise walk.
local function dpadPress(dir)
  stale["d" .. dir] = nil                   -- a new press is never stale
  if focusActive() or #ui.menuChoices() > 0 then ui.move(MOVE[dir]); return end
  if as2.t(G.textbox) then return end       -- plain dialogue text: nothing to walk or focus
  dpad[dir] = true
  vcursor.active = false                    -- A should not tap a stale cursor position
end

-- Circle Pad direction crossing its threshold: like a D-pad press (focus / menu move, or walk)
local function stickSet(dir, on)
  if stickHeld[dir] == on then return end
  stickHeld[dir] = on
  if not on then stick[dir] = false; return end
  stale["s" .. dir] = nil
  if focusActive() or #ui.menuChoices() > 0 then ui.move(MOVE[dir]); return end
  if as2.t(G.textbox) then return end
  stick[dir] = true
  vcursor.active = false
end
-- one stick axis: on past 0.4, off below 0.2 (no flicker around a single threshold)
local function stickAxis(negDir, posDir, v)
  if v <= -0.4 then stickSet(negDir, true); stickSet(posDir, false)
  elseif v >= 0.4 then stickSet(posDir, true); stickSet(negDir, false)
  elseif v > -0.35 and v < 0.35 then stickSet(negDir, false); stickSet(posDir, false) end
end

-- The console can lose a "released" event: also ask the pads where they are, and only ever use the
-- answer to let go. Trusted once it has reported a real push (else it might always say "nothing").
local function pollStick()
  for _, d in ipairs(PAD_DIRS) do
    local ok, down = pcall(function() return love.joystick.getJoysticks()[1]:isGamepadDown("dp" .. d) end)
    if ok and down == true then stale.dproven = true
    elseif ok and down == false and stale.dproven then dpad[d] = false end
  end
  local ok, x, y = pcall(function()
    local j = love.joystick.getJoysticks()[1]
    return j:getGamepadAxis("leftx"), j:getGamepadAxis("lefty")
  end)
  if not ok or type(x) ~= "number" or type(y) ~= "number" then return end
  if math.abs(x) >= 0.4 or math.abs(y) >= 0.4 then stale.proven = true end
  if not stale.proven then return end
  if math.abs(x) < 0.35 then stickSet("left", false); stickSet("right", false) end
  if math.abs(y) < 0.35 then stickSet("up", false); stickSet("down", false) end
end
stale.poll = pollStick

-- X: enter / leave top-screen focus (inventory items, HUD buttons)
local function toggleTopFocus()
  if focusActive() then
    P.fire(ui.focus, "rollOut"); ui.focus = nil
  else
    ui.focusFirst()
  end
end

-- ---------------------------------------------------------------------------------------
-- Staged loader + loading screen
-- Each step runs in its own love.update, and a frame is drawn between steps, so the screens
-- show progress instead of freezing. Weights are measured seconds on a real 3DS (from a video
-- of startup: Game engine ~7 s, Starting game ~18 s, the rest ~3 s). Re-measure if steps change.
-- ---------------------------------------------------------------------------------------
local loader = { done = false, i = 1, frames = 0, doneW = 0, totalW = 0, shown = 0, sync = false,
                 label = "Starting up", roomT0 = nil }

local loadSteps = {
  { "Script runtime", 0.4, function() as2 = require("as2"); G = as2.G end },
  { "Game engine",    7, function() engine = require("engine"); limitTaps() end },
  { "Renderer",       1, function() renderer = require("engine.renderer") end },
  { "Menus",          0.4, function() pausemenu = require("engine.pausemenu"); loadmenu = require("engine.loadmenu") end },
  { "Patches",        0.4, function() require("engine.fixes"); require("engine.bugfixes"); require("engine.swapfix"); require("engine.dinofight"); require("engine.combat"); require("engine.framesounds") end },
  { "Clip data",      0.5, function() D = require("data.clips") end },
  { "Timelines",      0.5, function() T = require("data.timelines") end },
  { "Audio",          0.4, function() require("engine.sound_backend").install() end },
  { "Starting game",  18, function()
      engine.start()
      P = engine.player
      ui = engine.ui
      map = engine.map
      if START ~= "intro" then
        G.door = 1
        G.gotoAndStop(START)
        P.flush()
      end
    end },
  -- Load the first room's atlas now, behind this loading screen. After that, room changes
  -- load incrementally (one page per frame) behind a small "Loading" bar instead of freezing.
  { "Room graphics",  1.5, function()
      if renderer.loadRoom then pcall(renderer.loadRoom, currentRoomName()) end
      if not loader.sync then renderer.incremental = true end
    end },
}
for _, s in ipairs(loadSteps) do loader.totalW = loader.totalW + s[2] end
loader.label = loadSteps[1][1]

-- Where the bar should be while the current step runs: 85% of the way through it. Steps block
-- the whole machine (nothing can draw while one runs), so the bar is eased there BEFORE the step
-- starts; the stall then happens with the bar nearly at the end of that step's share, and the
-- leap when the step finishes is small.
loader.wait = 0
local function loadTarget()
  local nxt = loadSteps[loader.i]
  if not nxt then return 1 end
  return (loader.doneW + nxt[2] * 0.85) / loader.totalW
end
loader.target = loadTarget()

local function stepLoader()
  local s = loadSteps[loader.i]
  local res = s[3]()                 -- errors propagate to LÖVE's normal error screen
  if res == false then return end    -- same step again next frame
  loader.doneW = loader.doneW + s[2]
  loader.i = loader.i + 1
  local nxt = loadSteps[loader.i]
  loader.target = loadTarget()
  if nxt then
    loader.label = nxt[1]
  else
    loader.label = "Ready"
    if loader.sync then
      loader.done = true
      acc = 0                        -- don't let the game "catch up" on the time spent loading
    else
      loader.finishing, loader.hold = true, 0   -- love.update glides the bar to full, then ends
    end
  end
end

local function drawLoadPanel(w, h, big)
  -- (bar easing happens once per frame in love.update, not here: this runs once per screen)
  local t = love.timer.getTime()
  love.graphics.setColor(0.08, 0.08, 0.11)
  love.graphics.rectangle("fill", 0, 0, w, h)
  love.graphics.setFont(font)
  local barW, barH = w - 80, 10
  local bx, by = 40, h * 0.5 + (big and 10 or 0)
  if big then
    love.graphics.setColor(0.95, 0.85, 0.5)
    love.graphics.printf("Loading", 0, by - 44, w, "center")
  end
  love.graphics.setColor(0.2, 0.22, 0.3)
  love.graphics.rectangle("fill", bx, by, barW, barH, 3, 3)
  love.graphics.setColor(0.35, 0.6, 0.95)
  love.graphics.rectangle("fill", bx, by, math.max(barH, barW * loader.shown), barH, 3, 3)
  love.graphics.setColor(0.32, 0.36, 0.48)
  love.graphics.rectangle("line", bx, by, barW, barH, 3, 3)
  -- label with animated dots
  local dots = string.rep(".", math.floor(t * 3) % 4)
  love.graphics.setColor(0.75, 0.8, 0.95)
  love.graphics.printf(loader.label .. dots, 0, by + 18, w, "center")
  love.graphics.setColor(1, 1, 1)
end

local function drawLoading(screen)
  if screen == "top" or screen == "left" or screen == "right" then
    drawLoadPanel(400, 240, true); return
  elseif screen == "bottom" then
    drawLoadPanel(320, 240, false); return
  end
  drawLoadPanel(400, 240, true)           -- desktop: both screens in one window
  love.graphics.push()
  love.graphics.translate(BX, BY)
  love.graphics.setScissor(BX, BY, 320, 240)
  drawLoadPanel(320, 240, false)
  love.graphics.setScissor()
  love.graphics.pop()
end

-- Input is ignored during startup and while a room atlas is loading (the game is frozen then).
-- Right after launch the console can fail to see files that are on the card. Until a known file
-- can be found, ignore all input and say "Loading..." (give up after about 30 s, never lock up).
local CARD_PROBE, CARD_EVERY, CARD_MAX = "assets/atlases/intro_1.t3x", 30, 1800
local card = { ready = false, ticks = 0 }

local function cardReadable()
  if not (love.filesystem and love.filesystem.getInfo) then return true end
  local ok, info = pcall(love.filesystem.getInfo, CARD_PROBE)
  return ok and info ~= nil and info ~= false
end

-- Saves can still read as missing for a few seconds after the card answers. While the intro is up,
-- keep looking for WATCH_FOR seconds and switch to the Continue screen as soon as one is found.
local WATCH_FOR, WATCH_EVERY = 10, 0.5
local watch = { time = 0, next = 0, done = false }

local function anySave()
  if as2.t(G.f_SavedGame()) then return true end
  local SG = require("engine.savegame")
  for slot = 1, SG.SLOTS do
    if SG.info(slot) then return true end
  end
  return false
end

local function watchForSaves(dt)
  if watch.done then return end
  if START ~= "intro" or currentRoomName() ~= "intro" or watch.time > WATCH_FOR then
    watch.done = true          -- once the intro is left (New Game comes back to it) never switch again
    return
  end
  watch.time = watch.time + math.min(dt or 0, 0.1)
  if watch.time < watch.next then return end
  watch.next = watch.time + WATCH_EVERY
  if anySave() then
    watch.done = true
    G.f_GoTime(); P.flush()
  end
end

local function inputBlocked()
  return not loader.done or not card.ready or (renderer.isLoading ~= nil and renderer.isLoading())
end

-- Bar on the bottom screen while a room change loads its atlas
local function drawRoomLoading()
  local p = renderer.loadProgress and renderer.loadProgress() or 0
  local dots = string.rep(".", math.floor(love.timer.getTime() * 3) % 4)
  local bw, bh, bx, by = 160, 8, 80, 126
  love.graphics.setFont(font)
  love.graphics.setColor(0.2, 0.22, 0.3)
  love.graphics.rectangle("fill", bx, by, bw, bh, 3, 3)
  love.graphics.setColor(0.35, 0.6, 0.95)
  love.graphics.rectangle("fill", bx, by, math.max(bh, bw * p), bh, 3, 3)
  love.graphics.setColor(0.32, 0.36, 0.48)
  love.graphics.rectangle("line", bx, by, bw, bh, 3, 3)
  love.graphics.setColor(0.75, 0.8, 0.95)
  love.graphics.printf("Loading" .. dots, 0, by - 22, 320, "center")
  love.graphics.setColor(1, 1, 1)
end

function love.load(args)
  if type(args) == "table" then
    if args[1] == "--dump-frame" then
      START = args[2] or "theroom"
      dumpPath = args[3] or "frame_dump.png"
      dumpFramesLeft = tonumber(args[4]) or 2
    elseif args[1] then
      START = args[1]
    end
  end
  if love.window and love.window.setMode and not love._console then love.window.setMode(400, 480) end
  font = love.graphics.newFont(12)
  mapFont = love.graphics.newFont(9)     -- room boxes on the map (38 px wide)
  if dumpPath then
    -- headless frame dump: nothing to show, load everything right now
    loader.sync = true
    while not loader.done do stepLoader() end
  end
end

-- Fight menu (Throw football / Glamour / Run ...): an arrow on the bottom screen marks the choice.
-- The first option is selected as soon as the menu opens, so A works straight away.
-- Also the coffee shop menu: returns its list and the menu clip, whose art is drawn below.
local function battleChoices()
  if not ui then return nil end
  local list = ui.menuChoices()
  if #list == 0 then return nil end
  if list[1].root == "battle" then return list end
  local c = rawget(list[1].button, "__parent")
  while c do
    if rawget(c, "__name") == "coffeemenu" then return list, c end
    c = rawget(c, "__parent")
  end
  return nil
end

local function updateBattleFocus()
  local list = battleChoices()
  if not list then return end
  for _, c in ipairs(list) do if c.button == ui.focus then return end end
  ui.focus = list[1].button
  P.fire(ui.focus, "rollOver")
end

local function drawBattleArrow()
  local list, menu = battleChoices()
  if not list then return end
  if menu then
    local mx, my = P.toStage(menu, 0, 0)
    renderer.drawClipAt(P, currentRoomName(), menu, mx * SCALE, my * SCALE, SCALE)
  end
  for _, c in ipairs(list) do
    local hb = c.button == ui.focus and T.buttons[rawget(c.button, "__button")]
    if hb then
      local x, y, _, h = toStage(c.button, hb[1], hb[2], hb[3], hb[4])
      local ax, ay = math.max(x * SCALE - 2, 9), (y + h * 0.5) * SCALE
      love.graphics.setColor(0, 0, 0, 1)
      love.graphics.polygon("fill", ax - 10, ay - 7, ax + 2, ay, ax - 10, ay + 7)
      love.graphics.setColor(1, 0.9, 0.2, 1)
      love.graphics.polygon("fill", ax - 8, ay - 4, ax - 1, ay, ax - 8, ay + 4)
      love.graphics.setColor(1, 1, 1, 1)
    end
  end
end

function love.update(dt)
  lastDt = dt
  if not loader.done then
    -- let one frame draw before the first (blocking) step so the loading screen is visible,
    -- and let the bar glide to its mark (at most 12 frames) before each blocking step
    local ready = loader.frames >= 1
    loader.frames = loader.frames + 1
    loader.shown = loader.shown + (loader.target - loader.shown) * 0.25
    if loader.finishing then
      -- last step is done: let the bar slide to full and rest there a moment before the game starts
      loader.hold = loader.hold + 1
      if (loader.shown > 0.995 and loader.hold >= 12) or loader.hold >= 40 then
        loader.done = true
        acc = 0                      -- don't let the game "catch up" on the time spent loading
      end
      return
    end
    if ready then
      if loader.target - loader.shown < 0.01 or loader.wait >= 12 then
        loader.wait = 0
        stepLoader()
      else
        loader.wait = loader.wait + 1
      end
    end
    return
  end
  if renderer.flushReleases then renderer.flushReleases() end
  if renderer.update then renderer.update() end              -- one room-load step per frame
  updateBattleFocus()
  retryFailedTextures()
  if not card.ready then
    if card.ticks % CARD_EVERY == 0 and (cardReadable() or card.ticks >= CARD_MAX) then
      card.ready = true
      -- textures that failed meanwhile: load the room again now
      if renderer.failedPages and #renderer.failedPages > 0 then renderer.loadRoom("__retry__") end
    end
    card.ticks = card.ticks + 1
    if not card.ready then return end
  end
  map.update()                                               -- remember visited rooms
  if pausemenu.isOpen ~= musicHeld then                      -- music stops while the pause menu is up
    musicHeld = pausemenu.isOpen and true or false
    local ok, sb = pcall(require, "engine.sound_backend")
    if ok and PAUSE_MUSIC then if musicHeld then sb.pauseAll() else sb.resumeAll() end end
  end
  if pausemenu.isOpen then pausemenu.update(); return end
  if loadmenu.isOpen then loadmenu.update(); return end      -- ...and while the title screen asks which save
  if map.isOpen then return end                              -- ...and while the map is open
  watchForSaves(dt)
  if renderer.isLoading and renderer.isLoading() then return end   -- ...and while a room loads
  require("engine.medals").tick()   -- game time: stops while paused or loading
  if dumpPath then
    if dumpFramesLeft > 0 then
      engine.tick()
      dumpFramesLeft = dumpFramesLeft - 1
    end
    return
  end
  acc = acc + math.min(dt, 0.25)
  while acc >= STEP do
    updateDpadWalk()
    if aHeld then ui.holdingA() end
    local before = facePosition()
    engine.tick(); dpadWallGuard(); trackFacing(before); acc = acc - STEP
  end
end

local function rect(mode, x, y, w, h) love.graphics.rectangle(mode, x * SCALE, y * SCALE, w * SCALE, h * SCALE) end

local function drawHotspotOutlines()
  for _, h in ipairs(visibleHotspots()) do
    local hovered = (h.b == P.hover)
    love.graphics.setColor(hovered and 1 or 0.35, hovered and 0.9 or 0.75, hovered and 0.2 or 1, hovered and 0.95 or 0.7)
    rect("line", h.x, h.y, h.w, h.h)
  end
end

local function drawDebugOverlay()
  local game = G.game
  local gx, gy = game and game._x or 0, game and game._y or 0
  love.graphics.setColor(0.85, 0.3, 0.3)
  for i = 0, (as2.len(G.a_Walls) or 0) - 1 do
    local w = G.a_Walls[i]
    if w and w.left then rect("line", gx + w.left, gy + w.top, w.right - w.left, w.bottom - w.top) end
  end
  love.graphics.setColor(0.3, 0.8, 0.9)
  for i = 0, (as2.len(G.a_Events) or 0) - 1 do
    local e = G.a_Events[i]
    if e and e.left then rect("line", gx + e.left, gy + e.top, e.right - e.left, e.bottom - e.top) end
  end
  for _, b in ipairs(P.buttons) do
    local hb = T.buttons[rawget(b, "__button")]
    if hb and not rawget(b, "__removed") then
      local x, y, w, h = toStage(b, hb[1], hb[2], hb[3], hb[4])
      love.graphics.setColor(0.4, 0.55, 1, b == P.hover and 0.5 or 0.15)
      rect("fill", x, y, w, h)
    end
  end
  if game and rawget(game, "__disp") then
    for _, c in pairs(game.__disp) do
      if rawget(c, "__sid") == 2630 and as2.t(c.num) and c.left then
        love.graphics.setColor(c == G.p1 and 1 or 0.9, c == G.p1 and 0.9 or 0.7, 0.2)
        rect("fill", gx + c.left, gy + c.top - 70, c.right - c.left, c.bottom - c.top + 70)
      end
    end
  end
end

-- fights: the dodge cue and result, over the bottom screen
local function drawCombatCue()
  local c = package.loaded["engine.combat"]
  local text = c and c.prompt()
  if not text then return end
  love.graphics.setColor(0, 0, 0, 0.7)
  love.graphics.rectangle("fill", 60, 218, 200, 18, 3, 3)
  love.graphics.setColor(1, 0.9, 0.5)
  love.graphics.printf(text, 60, 220, 200, "center")
  love.graphics.setColor(1, 1, 1)
end

local function drawBottom()
  love.graphics.setColor(0.16, 0.16, 0.18)
  love.graphics.rectangle("fill", 0, 0, 320, 240)
  love.graphics.setColor(1, 1, 1, 1)

  local drawn = renderer.drawBottom(P, currentRoomName(), SCALE)
  local loadingRoom = renderer.isLoading and renderer.isLoading()
  if loadingRoom then drawRoomLoading() else drawBattleArrow() end
  if not card.ready then
    love.graphics.setColor(0, 0, 0, 1)
    love.graphics.rectangle("fill", 0, 0, 320, 240)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.printf("Loading...", 0, 112, 320, "center")
  end
  if pick then
    love.graphics.setColor(1, 0.9, 0.2, math.min(1, pick.t / 12))
    rect("line", pick.x, pick.y, pick.w, pick.h)
    pick.t = pick.t - 1
    if pick.t <= 0 then pick = nil end
    love.graphics.setColor(1, 1, 1, 1)
  end
  -- Continue menu: its two buttons (329 New Game, 332 Continue) have no clip art, only the
  -- button graphic, which is the atlas shape numbered one below the button id (328 / 331).
  -- Draw it on each button; if a shape is missing, outline that button instead.
  do
    local room = currentRoomName()
    if room == "continue" then
      for _, h in ipairs(visibleHotspots()) do
        local id = tonumber(rawget(h.b, "__button"))
        local ok = id and renderer.drawShapeAt and renderer.drawShapeAt(room, id - 1, h.x * SCALE, h.y * SCALE)
        if not ok then
          love.graphics.setColor(0.35, 0.75, 1, 0.9)
          rect("line", h.x, h.y, h.w, h.h)
        end
      end
      love.graphics.setColor(1, 1, 1, 1)
    end
  end
  if showDebug or (drawn == 0 and not loadingRoom) then
    drawDebugOverlay()
    if lastClick ~= "" then
      love.graphics.setColor(0, 0, 0, 0.7)
      love.graphics.rectangle("fill", 2, 2, 220, 16)
      love.graphics.setColor(1, 1, 0.4)
      love.graphics.print(lastClick, 6, 3)
    end
  elseif lHeld then
    drawHotspotOutlines()
  end

  -- Virtual cursor reticle (buttons-only fallback)
  if vcursor.active then
    local cx, cy = vcursor.x * SCALE, vcursor.y * SCALE
    love.graphics.setColor(1, 0.95, 0.3, 0.95)
    love.graphics.circle("line", cx, cy, 5)
    love.graphics.line(cx - 8, cy, cx + 8, cy)
    love.graphics.line(cx, cy - 8, cx, cy + 8)
  end

  -- dither fade: band i covers 1/16 of the height, steps[i]/16 filled
  local steps = G.ditherGradientSteps
  if steps and G.fadeColor ~= nil then
    local opaque = as2.num(G.fadeColor) >= 4278190080
    for i = 0, 15 do
      local k = steps[i] or 0
      local a = opaque and (k / 16) or (1 - k / 16)
      if a > 0 then love.graphics.setColor(0, 0, 0, a); love.graphics.rectangle("fill", 0, i * 15, 320, 15) end
    end
  end
  if pausemenu.isOpen then
    love.graphics.setColor(0, 0, 0, 0.65)
    love.graphics.rectangle("fill", 0, 0, 320, 240)
    love.graphics.setColor(1, 1, 1)
    love.graphics.setFont(font)
    love.graphics.printf("PAUSED", 0, 112, 320, "center")
  end
  love.graphics.setColor(1, 1, 1)
end

-- The original game has no speaker names: G.chat(id, text) only picks a portrait
-- (talk.face frame `id`). An id with no frame of its own keeps showing the closest earlier
-- portrait, so ids are first resolved to a portrait frame and the name belongs to that
-- portrait. Names come from what the dialogue calls each character (and the roles
-- when it doesn't); "" shows only the portrait.
local FACE_FRAMES = { 1, 7, 9, 10, 13, 14, 20, 27, 30, 35, 40, 50, 54, 55, 60, 65, 66, 70,
                      80, 81, 85, 86, 87, 90, 95, 99, 100, 101, 105, 106, 107, 110, 111 }
local PORTRAIT_NAMES = {
  [1] = "Johnny", [9] = "Johnny",
  [10] = "Lisa", [14] = "Lisa",
  [20] = "Denny",
  [30] = "Mark", [35] = "Mark",
  [40] = "Claudette",
  [50] = "Shopkeeper",
  [54] = "Doggy",
  [55] = "Chris R",
  [60] = "Michelle",
  [65] = "Mike",
  [70] = "Peter",
  [80] = "Barista", [81] = "Barista",
  [99] = "Boss", [100] = "Boss",
  [101] = "Police",
  [105] = "Marty", [106] = "Doc",
  [110] = "Pizza Place",
}

local function speakerLabel(id)
  local n = tonumber(id)
  if not n then return "" end
  local frame
  for _, f in ipairs(FACE_FRAMES) do
    if f <= n then frame = f else break end
  end
  return PORTRAIT_NAMES[frame] or ""
end

local function stereoShift(eye, px)
  if eye == 0 or not (love.graphics and love.graphics.getDepth) then return 0 end
  return eye * (love.graphics.getDepth() or 0) * px
end

-- Stereo layers: pixels of shift per eye at the full 3D slider. A bigger number pops
-- further forward (same convention as before). The item strip is the frontmost layer.
-- If the effect looks reversed on your console, negate all four values.
local DEPTH = { card = 1.5, hint = 2.5, dialogue = 3.5, items = 5.0, menu = 4.0, map = 4.0 }

-- Thin glyphs (l, i, !, 1-px strokes) drop out through the parallax barrier once the
-- two eye images are far apart, so in stereo every string is drawn twice, 1 px apart
-- (faux bold). Set per drawTop call.
local boldText = false
local function tprint(s, x, y)
  love.graphics.print(s, x, y)
  if boldText then love.graphics.print(s, x + 1, y) end
end
local function tprintf(s, x, y, w, align)
  love.graphics.printf(s, x, y, w, align)
  if boldText then love.graphics.printf(s, x + 1, y, w, align) end
end

-- Pause menu (engine/pausemenu.lua): dims the top screen and draws one panel on its own
-- depth layer.
local function drawPauseMenu(eye, v)
  v = v or pausemenu.view()
  love.graphics.setColor(0, 0, 0, 0.8)
  love.graphics.rectangle("fill", 0, 0, 400, 240)
  love.graphics.push(); love.graphics.translate(stereoShift(eye, DEPTH.menu), 0)
  love.graphics.setColor(0.14, 0.15, 0.2)
  love.graphics.rectangle("fill", 6, 6, 388, 228, 4, 4)
  love.graphics.setColor(0.32, 0.36, 0.48)
  love.graphics.rectangle("line", 6, 6, 388, 228, 4, 4)
  love.graphics.setColor(0.95, 0.85, 0.5)
  tprint(v.title, 14, 12)
  for i, m in ipairs(v.grid or {}) do        -- medals: two columns, earned ones bright
    local x, y = i > 8 and 204 or 14, 34 + ((i - 1) % 8) * 20
    if m.enabled then love.graphics.setColor(1, 0.85, 0.35) else love.graphics.setColor(0.45, 0.47, 0.55) end
    tprint((m.enabled and "* " or "- ") .. m.text, x, y)
  end
  local step = #v.rows > 10 and 15 or #v.rows > 9 and 16 or #v.rows > 8 and 18 or 20
  for i, row in ipairs(v.rows) do
    local y = 32 + (i - 1) * step
    if row.selected then
      love.graphics.setColor(0.28, 0.32, 0.5)
      love.graphics.rectangle("fill", 10, y - 2, 380, math.min(step, 18), 3, 3)
    end
    if row.enabled then love.graphics.setColor(0.95, 0.95, 1) else love.graphics.setColor(0.5, 0.52, 0.6) end
    tprint((row.selected and "> " or "  ") .. row.text, 14, y)
  end
  if v.msg then
    love.graphics.setColor(1, 0.8, 0.4)
    tprint(v.msg, 14, 196)
  end
  love.graphics.setColor(0.6, 0.64, 0.76)
  tprint(v.footer, 14, 216)
  if v.confirm then
    love.graphics.setColor(0.08, 0.09, 0.13)
    love.graphics.rectangle("fill", 30, 84, 340, 72, 4, 4)
    love.graphics.setColor(0.8, 0.85, 1)
    love.graphics.rectangle("line", 30, 84, 340, 72, 4, 4)
    love.graphics.setColor(1, 1, 1)
    tprintf(v.confirm, 40, 98, 320, "center")
    love.graphics.setColor(0.95, 0.85, 0.5)
    tprintf("A: yes     B: no", 40, 128, 320, "center")
  end
  love.graphics.pop()
end

-- Map (Y): dims the top screen and draws the town on its own depth layer. Shapes and text
-- only, no textures. Rooms: selected = yellow outline, current = filled blue with a dot,
-- visited = normal, not visited yet = dim.
local function drawMap(eye)
  local v = map.view()
  love.graphics.setColor(0, 0, 0, 0.85)
  love.graphics.rectangle("fill", 0, 0, 400, 240)
  love.graphics.push(); love.graphics.translate(stereoShift(eye, DEPTH.map), 0)
  love.graphics.setFont(font)
  love.graphics.setColor(0.95, 0.85, 0.5)
  tprint(v.title .. "   " .. v.counts.visited .. "/" .. v.counts.total .. " places visited", 8, 4)
  -- links first, so boxes sit on top of them
  for _, l in ipairs(v.links) do
    if l.known then love.graphics.setColor(0.55, 0.6, 0.75) else love.graphics.setColor(0.3, 0.32, 0.4) end
    love.graphics.line(l[1], l[2], l[3], l[4])
  end
  for _, r in ipairs(v.rooms) do
    if r.current then love.graphics.setColor(0.2, 0.36, 0.62)
    elseif r.visited then love.graphics.setColor(0.18, 0.2, 0.27)
    else love.graphics.setColor(0.1, 0.11, 0.14) end
    love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 3, 3)
    if r.selected then
      love.graphics.setColor(1, 0.9, 0.2); love.graphics.setLineWidth(2)
      love.graphics.rectangle("line", r.x, r.y, r.w, r.h, 3, 3); love.graphics.setLineWidth(1)
    else
      if r.visited or r.current then love.graphics.setColor(0.45, 0.5, 0.65) else love.graphics.setColor(0.25, 0.27, 0.34) end
      love.graphics.rectangle("line", r.x, r.y, r.w, r.h, 3, 3)
    end
    if r.visited or r.current then love.graphics.setColor(0.95, 0.95, 1) else love.graphics.setColor(0.45, 0.47, 0.55) end
    love.graphics.setFont(mapFont)
    tprintf(r.short, r.x, r.y + math.floor((r.h - mapFont:getHeight()) / 2), r.w, "center")
    love.graphics.setFont(font)
    if r.current then
      love.graphics.setColor(1, 0.9, 0.2)
      love.graphics.circle("fill", r.x + r.w - 4, r.y + 4, 2)
    end
  end
  if v.selected then
    local sel = v.selected
    love.graphics.setColor(1, 1, 1)
    tprint(sel.name .. (sel.current and "  (you are here)" or ""), 8, 196)
    love.graphics.setColor(0.6, 0.64, 0.76)
    tprint(sel.region .. (sel.visited and "" or "  -  not visited yet"), 8, 210)
  end
  love.graphics.setColor(0.6, 0.64, 0.76)
  tprintf(v.footer, 8, 224, 384, "right")
  love.graphics.pop()
  love.graphics.setColor(1, 1, 1)
end

-- Status panel (L+Y / F1): shows whether the game is ticking and what the bottom screen
-- is doing, for diagnosing a black bottom screen / unresponsive stylus.
local function drawStatus()
  local rs = renderer.status and renderer.status() or {}
  local steps = G.ditherGradientSteps
  local s0, s15 = steps and steps[0], steps and steps[15]
  local fade = G.fadeMc and rawget(G.fadeMc, "onEnterFrame") ~= nil
  local lines = {
    string.format("tick=%d  dt=%.3f  frame=%s  room=%s  menu=%s",
      engine.frameCount or -1, lastDt, tostring(G._currentframe), tostring(currentRoomName()), tostring(pausemenu.isOpen)),
    string.format("fade: running=%s color=%s steps0=%s steps15=%s   text=%s talk=%s",
      tostring(fade), tostring(G.fadeColor), tostring(s0), tostring(s15),
      tostring(G.textbox ~= nil), tostring(G.talk and G.talk._currentframe)),
    string.format("gfx: drawn=%s atlas=%s(%s) wait=%s pend=%s stale=%s fail=%s pages=%s",
      tostring(rs.drawn), tostring(rs.room), rs.loaded and "ok" or "none", tostring(rs.waiting),
      tostring(rs.pending), tostring(rs.stale), tostring(rs.failed), tostring(rs.pages)),
  }
  -- 4th line: tappable buttons on this frame (count + first one's id and stage bounds)
  local okH, hs = pcall(visibleHotspots)
  if okH and hs then
    local f = hs[1]
    lines[#lines + 1] = string.format("btns=%d first=%s %s", #hs,
      f and tostring(rawget(f.b, "__button")) or "-",
      f and string.format("x=%d y=%d w=%d h=%d", f.x, f.y, f.w, f.h) or "")
  else
    lines[#lines + 1] = "btns=? (visibleHotspots failed)"
  end
  love.graphics.setColor(0, 0, 0, 0.88)
  love.graphics.rectangle("fill", 0, 175, 400, 65)
  love.graphics.setColor(0.6, 1, 0.7)
  love.graphics.setFont(font)
  for i, l in ipairs(lines) do love.graphics.print(l, 3, 177 + (i - 1) * 15) end
end

local invSnapshot = nil     -- last inventory names shown in the top strip
local invEmptyFrames = 0    -- frames the inventory has read empty while a snapshot exists
local iconSeen = {}         -- item name -> an icon was drawn for it before (keeps the layout steady)

-- Battery (right end of the "Items:" line). Read every 5 s; hidden when the console reports
-- no percentage or love.system.getPowerInfo is missing.
-- BEGIN asset check (temporary): shows what the console sees when a texture fails
local assetReport
local function buildAssetReport()
  local fs = love.filesystem
  local function call(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
  end
  local function list(dir)
    local items = call(fs.getDirectoryItems, dir) or {}
    table.sort(items)
    local shown = {}
    for i = 1, math.min(#items, 5) do shown[i] = items[i] end
    return #items .. ": " .. table.concat(shown, ", ")
  end
  return {
    "game: " .. tostring(call(fs.getSource)),
    "root " .. list(""),
    "assets " .. list("assets"),
    "atlases " .. list("assets/atlases"),
    "intro_1.t3x: " .. (call(fs.getInfo, "assets/atlases/intro_1.t3x") and "found" or "NOT found"),
  }
end
function drawAssetCheck()
  assetReport = assetReport or buildAssetReport()
  for i, line in ipairs(assetReport) do
    love.graphics.print(line, 12, 110 + (i - 1) * 16)
  end
end

-- The first room is loaded during startup, and on the console its pages can fail with "Does not
-- exist" although the files are there. Try again a few times once the game is running.
local RETRY_EVERY, RETRY_MAX = 120, 5     -- ticks between tries (about 2 s), number of tries
local retryWait, retries, retryRoom = 0, 0, nil
function retryFailedTextures()
  if renderer.isLoading and renderer.isLoading() then return end
  -- count the tries per room: a reload empties the failed list, which must not restart the count
  local room = currentRoomName()
  if room ~= retryRoom then retryRoom, retryWait, retries = room, 0, 0 end
  local failed = renderer.failedPages
  if not failed or #failed == 0 then retryWait = 0 return end
  if retries >= RETRY_MAX then return end
  retryWait = retryWait + 1
  if retryWait < RETRY_EVERY then return end
  retryWait, retries = 0, retries + 1
  assetReport = nil                        -- look at the folders again
  -- asking for a room with no atlas releases the current one; drawTop then loads it again
  renderer.loadRoom("__retry__")
end
-- END asset check

-- BEGIN battery
local battery = { at = nil, percent = nil, charging = false }

local function readBattery()
  local now = love.timer.getTime()
  if battery.at and now - battery.at < 5 then return end
  battery.at = now
  local ok, state, percent = pcall(function() return love.system.getPowerInfo() end)
  if ok and type(percent) == "number" and state ~= "nobattery" then
    battery.percent = math.max(0, math.min(100, math.floor(percent + 0.5)))
    battery.charging = state == "charging"
  else
    battery.percent = nil
  end
end

local function drawBattery(x, y)
  readBattery()
  local p = battery.percent
  if not p then return end
  local low = p <= 20 and not battery.charging
  love.graphics.setColor(0.6, 0.64, 0.76)
  love.graphics.rectangle("line", x, y + 3, 18, 9)
  love.graphics.rectangle("fill", x + 18, y + 5, 2, 5)          -- the terminal nub
  if low then love.graphics.setColor(1, 0.35, 0.35) else love.graphics.setColor(0.65, 0.9, 0.65) end
  if p > 0 then love.graphics.rectangle("fill", x + 2, y + 5, math.max(1, 14 * p / 100), 5) end
  tprint((battery.charging and "+" or "") .. p .. "%", x + 24, y)
  love.graphics.setColor(1, 1, 1)
end
-- END battery

-- The game's own panel art on the top screen: a root clip drawn with its origin at (x, y).
-- Returns how many pieces were drawn (0: idle, or not in this room's textures).
local function drawArt(room, clip, x, y, sx, sy)
  if not clip then return 0 end
  local ok, _, n = pcall(renderer.drawClipAt, P, room, clip, x, y, 0.5, sx, sy)
  love.graphics.setColor(1, 1, 1)
  return ok and n or 0
end
local medalArt = nil          -- the medal whose original art has been on screen

local function roomLoading() return renderer.isLoading ~= nil and renderer.isLoading() end

local function drawPopups(room)
  if roomLoading() then return end        -- wait for the new room's art instead of drawing without it
  drawArt(room, rawget(G, "spoonfind"), 200, 120)          -- "You found: ..." card, animated by the game
  local medals = require("engine.medals")
  local name = medals.banner
  if not name then medalArt = nil; return end
  -- the box's picture cannot be switched (its frame names were lost), and frame 1 is Runner's
  if name == "Runner" and drawArt(room, rawget(G, "medalbox"), 137, 128) >= 2 then
    medalArt = name
    love.graphics.setColor(1, 1, 1)
    local body = rawget(G.medalbox, "body")                  -- the box slides in: the name goes with it
    tprintf(name, 158 + (body and rawget(body, "_x") or 0) * 0.5, 140, 116, "center")
  elseif medalArt ~= name then                              -- no art in this room: plain banner
    love.graphics.setColor(0.12, 0.1, 0.03)
    love.graphics.rectangle("fill", 90, 112, 220, 40, 4, 4)
    love.graphics.setColor(1, 0.85, 0.35)
    love.graphics.rectangle("line", 90, 112, 220, 40, 4, 4)
    tprintf("MEDAL EARNED", 90, 117, 220, "center")
    love.graphics.setColor(1, 1, 1)
    tprintf(name, 90, 133, 220, "center")
  end
end

local function drawTop(eye)
  eye = eye or 0
  boldText = eye ~= 0
  local st = ui.state()
  local room = currentRoomName()
  -- The top screen is drawn before the bottom one, which is what loads the room atlas.
  -- Load it here first, so right after a door the icons are drawn in the same frame the
  -- atlas appears instead of one (slow, blocking) frame later.
  if renderer.loadRoom then pcall(renderer.loadRoom, room) end

  love.graphics.setColor(0.08, 0.08, 0.11)
  love.graphics.rectangle("fill", 0, 0, 400, 240)

  -- Top status bar card (depth layer 1)
  love.graphics.push(); love.graphics.translate(stereoShift(eye, DEPTH.card), 0)
  love.graphics.setColor(0.14, 0.15, 0.2)
  love.graphics.rectangle("fill", 6, 6, 388, 52, 4, 4)
  love.graphics.setColor(0.32, 0.36, 0.48)
  love.graphics.rectangle("line", 6, 6, 388, 52, 4, 4)

  drawArt(room, rawget(G, "missionhud"), -5.5, 7.9, 1.69, 1.1)      -- mission bar
  love.graphics.setColor(1, 1, 1)
  love.graphics.setFont(font)
  tprint(st.mission and ("Mission: " .. st.mission) or "No mission", 12, 10)
  love.graphics.setColor(0.65, 0.9, 0.65)
  tprint("$" .. as2.str(st.money), 12, 26)
  local rageArt = drawArt(room, rawget(G, "ragemeter"), 95.6, 27, 0.6) > 0
  love.graphics.setColor(st.rage and as2.num(st.rage) > 0 and 1 or 0.75, 0.45, 0.45)
  tprint(rageArt and as2.str(st.rage) or ("Rage: " .. as2.str(st.rage)), rageArt and 130 or 92, 26)
  love.graphics.setColor(0.75, 0.8, 0.95)
  local roomName = require("engine.savegame").ROOMS[st.room or ""]    -- no internal frame names
  tprint(roomName or (pausemenu.debug and tostring(st.room or "")) or "", 172, 26)

  -- Verb / held-item badge
  local badge = st.held and ("HOLDING: " .. st.held:upper()) or (st.verb and st.verb:upper() or nil)
  if badge then
    love.graphics.setColor(st.held and 0.95 or 0.35, st.held and 0.75 or 0.6, st.held and 0.2 or 0.95)
    love.graphics.rectangle("fill", 268, 10, 120, 20, 3, 3)
    local cur, icon = st.held and rawget(G, "cursor"), false
    if cur then                                             -- picture of the held item
      local ok, res = pcall(renderer.drawClipFit, P, room, cur, 270, 11, 18, 18)
      icon = ok and res or false
    end
    love.graphics.setColor(0.05, 0.05, 0.07)
    if icon then tprintf(st.held:upper(), 290, 13, 96, "center")
    else tprintf(badge, 268, 13, 120, "center") end
  end
  love.graphics.pop()

  -- Hint panel (depth layer 2). It sits below the item strip so the two never overlap.
  love.graphics.push(); love.graphics.translate(stereoShift(eye, DEPTH.hint), 0)
  if st.hint then
    -- wrap by hand, so a long sentence pushes the next one down instead of being drawn over it
    local font, rows = love.graphics.getFont(), {}
    for i = 1, math.min(#st.hint.lines, 3) do
      local row = ""
      for word in tostring(st.hint.lines[i]):gmatch("%S+") do
        local try = row == "" and word or (row .. " " .. word)
        local w = font and font.getWidth and font:getWidth(try) or #try * 7
        if w > 366 and row ~= "" then rows[#rows + 1] = row; row = word else row = try end
      end
      if row ~= "" then rows[#rows + 1] = row end
    end
    local n = math.min(#rows, 5)
    local y = 110
    love.graphics.setColor(0.18, 0.16, 0.1)
    love.graphics.rectangle("fill", 6, 106, 388, 14 + 16 * (n + 1), 4, 4)
    love.graphics.setColor(1, 0.85, 0.4)
    tprint(st.hint.title .. "  (Select: next)", 12, y); y = y + 16
    for i = 1, n do
      tprint(rows[i], 14, y); y = y + 16
    end
    love.graphics.setColor(1, 1, 1)
  end
  love.graphics.pop()

  -- Dialogue box (depth layer 3)
  love.graphics.push(); love.graphics.translate(stereoShift(eye, DEPTH.dialogue), 0)
  if st.text and not roomLoading() then
    love.graphics.setColor(0.12, 0.13, 0.18)
    love.graphics.rectangle("fill", 6, 148, 388, 86, 4, 4)
    -- the game's own box and portrait (not while it holds a menu: that is drawn further down)
    local art = #st.menu == 0 and drawArt(room, rawget(G, "talk"), 200.7, 438, 1.475) >= 2
    local face = not art and G.talk and rawget(G.talk, "face")
    local hasFace = face and renderer.drawClipFit(P, room, face, 14, 156, 64, 64)
    local tx = art and 72 or hasFace and 88 or 12
    love.graphics.setColor(0.95, 0.85, 0.5)
    if not art then
      love.graphics.setColor(0.8, 0.85, 1)
      love.graphics.rectangle("line", 6, 148, 388, 86, 4, 4)
      love.graphics.setColor(0.95, 0.85, 0.5)
    end
    tprint(speakerLabel(st.speaker) .. (st.fastForward and "  >>" or ""), tx, art and 162 or 152)
    love.graphics.setColor(1, 1, 1)
    tprintf(st.text, tx, art and 178 or 170, 388 - tx)
  end
  love.graphics.pop()

  -- Inventory strip (frontmost depth layer): item icons (the same clips the bottom-screen
  -- slots show) and names.
  love.graphics.push(); love.graphics.translate(stereoShift(eye, DEPTH.items), 0)
  love.graphics.setColor(0.85, 0.85, 0.9)
  tprint("Items:", 12, 41)
  drawBattery(326, 41)
  love.graphics.setColor(0.85, 0.85, 0.9)
  -- Icons can be drawn while any atlas is in memory (the room's, or the old room's until
  -- it is freed), or when the room has no atlas at all (nothing to wait for).
  local ready = (renderer.iconsReady == nil) or renderer.iconsReady()
                or not (renderer.hasRoom and renderer.hasRoom(room))
  -- Snapshot of the inventory names, refreshed only while `ready`. An inventory that reads
  -- empty for a moment during a map change is not believed at once.
  if ready or not invSnapshot then
    local list = {}
    local inv = st.inventory
    local nInv = inv and as2.len(inv) or 0
    for n = 0, math.min(nInv, 3) - 1 do
      list[#list + 1] = { slot = n, name = as2.str(inv[n]) }
    end
    if #list == 0 and invSnapshot and #invSnapshot > 0 and invEmptyFrames < 12 then
      invEmptyFrames = invEmptyFrames + 1
    else
      invSnapshot, invEmptyFrames = list, 0
    end
  end
  -- the held item is shown in the badge: hide it from the strip (first match only)
  local shown, skipped = {}, false
  for _, it in ipairs(invSnapshot) do
    if st.held and not skipped and it.name == st.held then
      skipped = true
    else
      shown[#shown + 1] = it
    end
  end
  if #shown == 0 then
    tprint("\226\128\148", 56, 41)
  else
    for k, it in ipairs(shown) do
      local ix = 56 + (k - 1) * 112
      love.graphics.setColor(0.2, 0.22, 0.3)
      love.graphics.rectangle("fill", ix, 62, 106, 40, 4, 4)
      if st.focusSlot == "i" .. it.slot then
        love.graphics.setColor(1, 0.9, 0.2)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", ix, 62, 106, 40, 4, 4)
        love.graphics.setLineWidth(1)
      end
      local drewIcon = false
      if ready then
        local slot = rawget(G, "i" .. it.slot)
        if slot then
          local okIcon, res = pcall(renderer.drawClipFit, P, room, slot, ix + 2, 64, 36, 36)
          drewIcon = okIcon and res or false
        end
      end
      if drewIcon then
        iconSeen[it.name] = true
      elseif iconSeen[it.name] then
        -- the icon's atlas is not in memory (door transition): hold its place so it does not vanish
        love.graphics.setColor(0.3, 0.32, 0.44)
        love.graphics.rectangle("fill", ix + 2, 64, 36, 36, 3, 3)
        love.graphics.setColor(0.55, 0.58, 0.7)
        tprint(it.name:sub(1, 1):upper(), ix + 16, 74)
      end
      love.graphics.setColor(0.95, 0.9, 0.7)
      tprint(it.name, ix + ((drewIcon or iconSeen[it.name]) and 42 or 6), 76)
    end
  end
  love.graphics.setColor(1, 1, 1)
  love.graphics.pop()

  -- Menu / HUD button focus
  if #st.menu > 0 and not battleChoices() then
    for i, m in ipairs(st.menu) do
      love.graphics.setColor(m.focused and 1 or 0.6, m.focused and 1 or 0.6, m.focused and 0.3 or 0.6)
      tprint((m.focused and "> " or "  ") .. "choice " .. i, 300, 66 + i * 14)
    end
    love.graphics.setColor(1, 1, 1)
  elseif st.focus and not battleChoices() then
    love.graphics.setColor(1, 0.9, 0.4)
    tprint("> " .. (st.focusName or ("button " .. st.focus)), 290, 66)
    love.graphics.setColor(1, 1, 1)
  end

  -- memory read-out: Lua heap, cached sound effects (size / how many / how many released so far),
  -- atlas pages of this room, and the texture memory LOVE reports (if it does)
  do
    local ok, sb = pcall(require, "engine.sound_backend")
    local snd = ok and sb.bytes and string.format("  snd %dK/%d out %d", math.floor(sb.bytes / 1024), sb.count, sb.evicted) or ""
    local rs = renderer.status and renderer.status() or {}
    local tex = ""
    local okS, stats = pcall(function() return love.graphics.getStats() end)
    if okS and type(stats) == "table" and type(stats.texturememory) == "number" then
      tex = "  tex " .. math.floor(stats.texturememory / 1024) .. "K"
    end
    love.graphics.setColor(0.55, 0.6, 0.7)
    if pausemenu.debug and not st.text then                  -- pause menu switch; never over dialogue
      love.graphics.printf("v32 lua " .. math.floor(collectgarbage("count")) .. "K" .. snd ..
        "  pg " .. tostring(rs.pages or "?") .. tex, 0, 208, 396, "right")
      if ok and sb.musicStatus then
        local song = rawget(G, "song")
        love.graphics.printf("music: " .. sb.musicStatus(type(song) == "table" and song.id or nil), 0, 194, 396, "right")
      end
    end
    love.graphics.setColor(1, 1, 1)
  end

  -- a picture that fails at startup usually loads on a retry: only report it once the retries are
  -- used up (or at once with the debug switch on)
  if renderer.failedPages and #renderer.failedPages > 0 and (retries >= RETRY_MAX or pausemenu.debug) then
    love.graphics.setColor(1, 0.45, 0.45)
    drawAssetCheck()
    tprint("TEX FAIL (" .. #renderer.failedPages .. "): " .. renderer.failedPages[1], 12, 62)
    -- the reason love gave (missing file, bad format, out of memory), so a card photo says which
    tprint(tostring(renderer.failedReason or ""):sub(1, 60), 12, 76)
  elseif showDebug then
    love.graphics.setColor(0.6, 0.9, 1)
    tprint(
      "dlg=" .. tostring(G.a_Dialog and as2.len(G.a_Dialog) or 0) ..
      " tb=" .. tostring(G.textbox ~= nil and #tostring(G.textbox) or -1) ..
      " talk=" .. tostring(G.talk and G.talk._currentframe or "-") ..
      " hover=" .. tostring(P.hover and rawget(P.hover, "__button") or "-"),
      12, 62
    )
  end

  -- Compact control strip at bottom if dialogue box is closed
  if not st.text then
    love.graphics.setColor(0.55, 0.58, 0.68)
    tprint("Pad walk  A act  X items  L/R pick  Y map  Select hints", 10, 222)
  end

  drawPopups(room)

  if map.isOpen then drawMap(eye) end
  if pausemenu.isOpen then drawPauseMenu(eye)
  elseif loadmenu.isOpen then drawPauseMenu(eye, loadmenu.view()) end   -- same panel, title screen's save list
  if showStatus then drawStatus() end
end

function love.draw(screen)
  if not loader.done then drawLoading(screen); return end
  if screen == "top" then drawTop(0); return end
  if screen == "left" then drawTop(-1); return end
  if screen == "right" then drawTop(1); return end
  if screen == "bottom" then
    drawBottom()
    drawCombatCue()
    return
  end
  drawTop(0)
  love.graphics.push()
  love.graphics.translate(BX, BY)
  love.graphics.setScissor(BX, BY, 320, 240)
  drawBottom()
  drawCombatCue()
  love.graphics.setScissor()
  love.graphics.pop()

  if dumpPath and dumpFramesLeft <= 0 and love.graphics.captureScreenshot then
    love.graphics.captureScreenshot(function(imgData)
      local bottom = love.image.newImageData(320, 240)
      bottom:paste(imgData, 0, 0, BX, BY, 320, 240)
      bottom:encode("png", dumpPath)
      dumpPath = nil
      love.event.quit()
    end)
  end
end

-- input: bottom-screen pixels -> Flash stage (x2)
local down = false
local function inBottom(x, y) return x >= BX and y >= BY and x < BX + 320 and y < BY + 240 end
function love.mousepressed(x, y, button)
  if inputBlocked() then return end
  if pausemenu.isOpen or loadmenu.isOpen or map.isOpen or button ~= 1 or not inBottom(x, y) then return end
  vcursor.active = false
  local sx, sy = (x - BX) / SCALE, (y - BY) / SCALE
  down = true; P.pointerDown(sx, sy)
  local bid = P.hover and rawget(P.hover, "__button") or "nil"
  lastClick = string.format("click(%.0f,%.0f) btn=%s", sx, sy, tostring(bid))
  print(lastClick, "dlg=", G.a_Dialog and as2.len(G.a_Dialog) or 0, "tb=", G.textbox ~= nil and #tostring(G.textbox) or -1)
end
function love.mousemoved(x, y)
  if inputBlocked() then return end
  if down then P.pointerMove((x - BX) / SCALE, (y - BY) / SCALE) end
end
function love.mousereleased(x, y, button)
  if not loader.done then return end
  if button ~= 1 or not down then return end
  down = false; P.pointerUp((x - BX) / SCALE, (y - BY) / SCALE)
end
-- Title screen, save list open: tapping Continue again loads the highlighted save.
local function onContinue(x, y)
  local sx, sy = x / SCALE, y / SCALE
  for _, h in ipairs(visibleHotspots()) do
    if tonumber(rawget(h.b, "__button")) == 332 then
      return sx >= h.x and sx <= h.x + h.w and sy >= h.y and sy <= h.y + h.h
    end
  end
  return false
end
function love.touchpressed(_, x, y) if loadmenu and loadmenu.isOpen then loadmenu.tap = not inputBlocked() and onContinue(x, y); return end if inputBlocked() or pausemenu.isOpen or loadmenu.isOpen or map.isOpen then return end vcursor.active = false; local c = package.loaded["engine.combat"]; if c then c.press() end; P.pointerDown(x / SCALE, y / SCALE) end
function love.touchmoved(_, x, y) if inputBlocked() or pausemenu.isOpen or loadmenu.isOpen or map.isOpen then return end P.pointerMove(x / SCALE, y / SCALE) end
function love.touchreleased(_, x, y) if not loader.done then return end if loadmenu.isOpen and loadmenu.tap then loadmenu.tap = false; loadmenu.press(); return end P.pointerUp(x / SCALE, y / SCALE) end

-- Football throw: while the meter is moving, A stops it (the same button a tap would press)
local function throwWithA()
  for _, b in ipairs(P.buttons) do
    if rawget(b, "__button") == 650 and not rawget(b, "__removed") and P.visible(b) then
      local meter = rawget(b, "__parent")
      if meter and not as2.t(meter.thrown) then
        P.fire(b, "press")
        return true
      end
    end
  end
  return false
end

-- The race: A is the mouse button (held = higher jump), pressed on an empty spot of the stage
local aJump = false
-- Wrestling Mark reads the mouse button too: each press of A is one tap
local function jumpWithA()
  local room = engine.rootLog[#engine.rootLog]
  if as2.t(G.textbox) or (room ~= "race" and room ~= "wrestle") then return false end
  aJump = true
  P.pointerDown(320, 400)
  return true
end

-- Bank boss: one button on screen, so A presses it
local function bossWithA()
  if as2.t(G.textbox) or engine.rootLog[#engine.rootLog] ~= "bankrpg" then return false end
  for _, b in ipairs(P.buttons) do
    if rawget(b, "__button") == 4545 and not rawget(b, "__removed") and P.visible(b) then
      P.fire(b, "release")
      return true
    end
  end
  return false
end

local function combatPress()
  local c = package.loaded["engine.combat"]
  if c then c.press() end
end

local function pressA()
  aHeld = true
  combatPress()
  if throwWithA() or jumpWithA() or bossWithA() then return end
  if vcursor.active and not (as2.t(G.textbox)) and not ui.focus then
    P.tap(vcursor.x, vcursor.y)
    return
  end
  -- no cursor, no text, no menu, nothing focused: what Johnny faces, else the nearest hotspot
  if not as2.t(G.textbox) and not sceneRunning() and not focusActive() and #ui.menuChoices() == 0 then
    local h = nearestHotspot()
    if h then
      pick = { x = h.x, y = h.y, w = h.w, h = h.h, t = 24 }
      P.tap(h.cx, h.cy)
      return
    end
  end
  ui.a()
end
local function releaseA()
  aHeld = false
  if aJump then aJump = false; P.pointerUp(320, 400) end
  ui.releaseA()
end

local function clearHeld()
  aHeld = false; lHeld = false
  for k in pairs(dpad) do dpad[k] = false end
  for k in pairs(stick) do stick[k] = false; stickHeld[k] = false end
end

local function openMenuToggle()
  if map.isOpen then map.close() end
  pausemenu.toggle()
  clearHeld()
end

local function mapToggle()
  map.toggle()
  clearHeld()
end

function love.gamepadpressed(_, button)
  if inputBlocked() then return end
  if loadmenu.isOpen then                       -- title screen: which save to load
    if button == "dpup" then loadmenu.move(-1)
    elseif button == "dpdown" then loadmenu.move(1)
    elseif button == "a" then loadmenu.press()
    elseif button == "b" then loadmenu.back() end
    return
  end
  if button == "start" then openMenuToggle(); return end
  if pausemenu.isOpen then
    if button == "dpup" then pausemenu.move(-1)
    elseif button == "dpdown" then pausemenu.move(1)
    elseif button == "a" then pausemenu.press()
    elseif button == "b" then pausemenu.back() end
    return
  end
  if map.isOpen then
    if DPAD_DIR[button] then map.move(DPAD_DIR[button])
    elseif button == "b" or button == "y" then mapToggle() end
    return
  end
  if button == "a" then pressA()
  elseif button == "b" then ui.b()
  elseif button == "y" then
    if lHeld then showStatus = not showStatus else mapToggle() end
  elseif button == "back" then ui.select()
  elseif button == "leftshoulder" then lHeld = true; snapHotspot(-1)
  elseif button == "rightshoulder" then snapHotspot(1)
  elseif button == "x" then toggleTopFocus()
  elseif DPAD_DIR[button] then dpadPress(DPAD_DIR[button]) end
end
function love.gamepadreleased(_, button)
  if not loader.done then return end
  if button == "a" then releaseA()
  elseif button == "leftshoulder" then lHeld = false
  elseif DPAD_DIR[button] then dpad[DPAD_DIR[button]] = false end
end
-- The 3DS reports Circle Pad up as a positive value (LÖVE expects negative), so up/down came out
-- inverted on the console. Flip an axis here if it is ever wrong again on hardware.
local PAD_INVERT_X, PAD_INVERT_Y = false, true
function love.gamepadaxis(_, axis, value)
  if axis == "leftx" then
    if PAD_INVERT_X then value = -value end
    stickAxis("left", "right", value)
  elseif axis == "lefty" then
    if PAD_INVERT_Y then value = -value end
    stickAxis("up", "down", value)
  end
end

function love.keypressed(key)
  if inputBlocked() then return end
  if loadmenu.isOpen then
    if key == "up" then loadmenu.move(-1)
    elseif key == "down" then loadmenu.move(1)
    elseif key == "return" then loadmenu.press()
    elseif key == "backspace" or key == "escape" then loadmenu.back() end
    return
  end
  if key == "escape" then openMenuToggle(); return end
  if pausemenu.isOpen then
    if key == "up" then pausemenu.move(-1)
    elseif key == "down" then pausemenu.move(1)
    elseif key == "return" then pausemenu.press()
    elseif key == "backspace" then pausemenu.back() end
    return
  end
  if map.isOpen then
    if KEY_DIR[key] then map.move(KEY_DIR[key])
    elseif key == "backspace" or key == "m" or key == "y" then mapToggle() end
    return
  end
  if key == "m" or key == "y" then mapToggle(); return end
  if key == "return" then pressA()
  elseif key == "backspace" then ui.b()
  elseif key == "tab" then ui.select()
  elseif key == "h" then showDebug = not showDebug
  elseif key == "f1" then showStatus = not showStatus
  elseif key == "lshift" or key == "rshift" then lHeld = true
  elseif key == "q" then snapHotspot(-1)
  elseif key == "e" then snapHotspot(1)
  elseif key == "a" then stickSet("left", true)
  elseif key == "d" then stickSet("right", true)
  elseif key == "w" then stickSet("up", true)
  elseif key == "s" then stickSet("down", true)
  elseif key == "x" then toggleTopFocus()
  elseif KEY_DIR[key] then dpadPress(KEY_DIR[key]) end
end
function love.keyreleased(key)
  if not loader.done then return end
  if key == "return" then releaseA()
  elseif key == "lshift" or key == "rshift" then lHeld = false
  elseif key == "a" then stickSet("left", false)
  elseif key == "d" then stickSet("right", false)
  elseif key == "w" then stickSet("up", false)
  elseif key == "s" then stickSet("down", false)
  elseif KEY_DIR[key] then dpad[key] = false end
end
