-- engine/renderer.lua: draws the bottom screen (320x240) directly from the
-- timeline player's clip tree using per-room 0.5x atlases (data/atlases.lua).
-- Uses a 1-frame gap on room transitions so the old room's C3D_Tex memory is
-- fully released before the next room allocates in 3DS VRAM.
local R = { failedPages = {}, failedReason = "", loadedCount = 0 }

-- The .t3x atlas pages are sampled vertically flipped on the console (rows are read
-- bottom-up). With pageFlip on, every quad is taken from the mirrored rows and drawn
-- with a vertical flip, which cancels that out. Set to false once the .t3x files are
-- regenerated with the correct orientation.
R.pageFlip = true

local ok, A = pcall(require, "data.atlases")
if not ok then A = { scale = 0.5, pageSize = 1024, rooms = {} } end

-- UI clips drawn on the top screen in input model option B (plan: UI layer).
-- The inventory slots (i0..i2) are top-screen buttons too: picked with the D-pad and A,
-- not tapped, so the bottom screen no longer draws them.
R.SKIP_NAMES = {
  i0 = true,
  i1 = true,
  i2 = true,
  talk = true,
  moneyhud = true,
  timer = true,
  missionhud = true,
  ragemeter = true,
  spooninv = true,
  hudmusic = true,
  spoonfind = true,
  medalbox = true,
  cursor = true,
  formatTextField = true,
  progressbar = true,
  buttonhelp = true,
  music = true,
}

-- Loaded atlas cache: roomName -> { images = {Image...}, quads = {shapeId -> {img, quad, ox, oy}} }
local cache = {}
local currentRoom = nil
local pendingRelease = {}
local waitOneFrame = false
-- Atlas that was just queued for release: its images are still alive until the next
-- R.flushReleases(), so the top screen can keep drawing item icons / portraits from it.
local stale = nil

local function queueRelease(roomName)
  local old = cache[roomName]
  if not old then return end
  pendingRelease[#pendingRelease + 1] = old
  stale = old
  cache[roomName] = nil
  waitOneFrame = true
end

function R.flushReleases()
  if #pendingRelease == 0 then
    waitOneFrame = false
    return
  end
  local list = pendingRelease
  pendingRelease = {}
  for _, old in ipairs(list) do
    for _, q in pairs(old.quads or {}) do
      if q.quad and q.quad.release then pcall(q.quad.release, q.quad) end
    end
    for _, img in ipairs(old.images or {}) do
      if img and img.release then pcall(img.release, img) end
    end
  end
  stale = nil
  collectgarbage("collect")
  waitOneFrame = false
end

-- ---------------------------------------------------------------------------------------
-- Room loading
-- Startup (R.incremental == false): the first atlas is loaded in one go, behind main.lua's
-- loading screen.
-- Afterwards (R.incremental == true, set by main.lua): a room change no longer freezes the
-- game in one long newImage call. loadRoom returns nil while a "job" loads ONE atlas page (or
-- one chunk of quads) per R.update() call, one per frame, so the bottom screen can show a
-- "Loading" bar. The old room is still released first and the 1-frame gap is kept, so old and
-- new atlases never overlap in 3DS VRAM.
-- ---------------------------------------------------------------------------------------
R.incremental = false
local job = nil      -- { room, entry, n, i, images, quads, key }
local target = nil   -- room being (re)loaded; non-nil = "loading" (see R.isLoading)
local QUAD_CHUNK = 200

local function loadPage(images, i, path)
  -- The room data names .png pages; on the console the pages are .t3x files with the same name.
  -- Try .t3x first, then fall back to the .png (desktop LOVE, or a card that has only pngs).
  local okImg, img = false, nil
  local t3x = type(path) == "string" and path:match("%.png$") and (path:gsub("%.png$", ".t3x"))
  if t3x then okImg, img = pcall(love.graphics.newImage, t3x) end
  if not (okImg and img) then okImg, img = pcall(love.graphics.newImage, path) end
  if okImg and img then
    if img.setFilter then img:setFilter("linear", "linear") end
    images[i] = img
    R.loadedCount = R.loadedCount + 1
  else
    R.failedPages[#R.failedPages + 1] = tostring(path)
    if R.failedReason == "" then R.failedReason = tostring(img) end
    print("[renderer] Failed to load texture:", path, img)
  end
end

local function makeQuad(images, q)
  local img = images[q[1]]
  if not img then return nil end
  local iw, ih = img:getDimensions()
  local qy = q[3]
  if R.pageFlip then qy = ih - q[3] - q[5] end
  return {
    img = img,
    quad = love.graphics.newQuad(q[2], qy, q[4], q[5], iw, ih),
    ox = q[6] or 0,
    oy = q[7] or 0,
    vx = q[2], vy = q[3], w = q[4], h = q[5], ih = ih,
  }
end

local function cancelJob()
  if not job then return end
  for _, img in pairs(job.images) do
    if img and img.release then pcall(img.release, img) end
  end
  job = nil
end

local function finishJob()
  cache[job.room] = { images = job.images, quads = job.quads }
  currentRoom = job.room
  target = nil
  job = nil
end

function R.loadRoom(roomName)
  if currentRoom == roomName and cache[roomName] then return cache[roomName] end
  -- If switching rooms, queue old room for release and skip allocating for 1 frame
  -- so old and new rooms never overlap in 3DS VRAM.
  if currentRoom and currentRoom ~= roomName then
    if cache[currentRoom] then
      queueRelease(currentRoom)
      currentRoom = nil
      if R.incremental then target = roomName end
      return nil
    end
  end
  if waitOneFrame then
    return nil
  end

  local entry = A.rooms and A.rooms[roomName]
  if not entry then
    cancelJob()
    target = nil
    currentRoom = roomName
    return nil
  end

  if R.incremental then
    if job and job.room ~= roomName then cancelJob() end   -- room changed again mid-load
    if not job then
      if R.beforeLoad then pcall(R.beforeLoad) end
      R.failedPages = {}
      R.failedReason = ""
      R.loadedCount = 0
      job = { room = roomName, entry = entry, n = #(entry.pages or {}), i = 0,
              images = {}, quads = {}, key = nil }
    end
    target = roomName
    return nil          -- R.update() does the work, one step per frame
  end

  -- synchronous path (startup, headless dump)
  R.failedPages = {}
  R.failedReason = ""
  R.loadedCount = 0
  local images = {}
  for i, path in ipairs(entry.pages or {}) do loadPage(images, i, path) end
  local quads = {}
  for sid, q in pairs(entry.shapes or {}) do
    local mq = makeQuad(images, q)
    if mq then quads[sid] = mq end
  end
  local res = { images = images, quads = quads }
  cache[roomName] = res
  currentRoom = roomName
  target = nil
  return res
end

-- Advance the room load by one step (one atlas page, then the quads in chunks).
-- Call once per frame from love.update, after R.flushReleases().
function R.update()
  local j = job
  if not j then return end
  if j.i < j.n then
    j.i = j.i + 1
    loadPage(j.images, j.i, j.entry.pages[j.i])
    return
  end
  local shapes = j.entry.shapes or {}
  local count = 0
  while true do
    local sid, q = next(shapes, j.key)
    if sid == nil then finishJob(); return end
    j.key = sid
    local mq = makeQuad(j.images, q)
    if mq then j.quads[sid] = mq end
    count = count + 1
    if count >= QUAD_CHUNK then return end
  end
end

-- true from the moment a room change starts until the new atlas is ready
function R.isLoading() return target ~= nil end

-- 0..1 progress of the current room load (nil when not loading)
function R.loadProgress()
  if not target then return nil end
  if not job then return 0 end
  return job.i / (job.n + 1)
end

function R.hasRoom(roomName)
  return A.rooms and A.rooms[roomName] ~= nil
end

-- true when the room's atlas is loaded, or the room has none (nothing to wait for).
-- false during the 1-frame gap / reload on a room change, when icons can't be drawn.
function R.ready(roomName)
  if not R.hasRoom(roomName) then return true end
  return cache[roomName] ~= nil
end

-- The atlas the top screen may draw icons / portraits from: the current room's, or the old
-- room's until it is really freed. Item and face shapes are duplicated in every room atlas,
-- so any loaded atlas will do; this keeps them on screen while a door / map change reloads.
function R.iconAtlas()
  return (currentRoom and cache[currentRoom]) or stale
end

function R.iconsReady()
  return R.iconAtlas() ~= nil
end

-- Push a clip's 2D affine SWF transform (scale + rotateSkew + translate).
local function pushClipTransform(c, scale)
  local tx = (rawget(c, "_x") or 0) * scale
  local ty = (rawget(c, "_y") or 0) * scale
  local sx = (rawget(c, "_xscale") or 100) / 100
  local sy = (rawget(c, "_yscale") or 100) / 100
  local r0 = rawget(c, "__r0") or 0
  local r1 = rawget(c, "__r1") or 0
  local rot = rawget(c, "_rotation") or 0

  love.graphics.push()
  if r0 ~= 0 or r1 ~= 0 then
    -- SWF matrix: [sx, r1, tx; r0, sy, ty]
    local m = love.math.newTransform()
    m:setMatrix(
      sx, r1, 0, tx,
      r0, sy, 0, ty,
      0,  0,  1, 0,
      0,  0,  0, 1
    )
    love.graphics.applyTransform(m)
  else
    love.graphics.translate(tx, ty)
    if rot ~= 0 then love.graphics.rotate(math.rad(rot)) end
    if sx ~= 1 or sy ~= 1 then love.graphics.scale(sx, sy) end
  end
end

-- ---------------------------------------------------------------------------
-- SWF masks (clipDepth). This LÖVE Potion build has no stencil API, so a mask
-- is applied by cropping each masked shape's quad against the mask's bounding
-- rectangle. Exact for axis-aligned rectangular masks (what the game uses);
-- masked shapes under a rotated/skewed transform are drawn uncropped.
-- Set R.masks = false to turn it off.
-- ---------------------------------------------------------------------------
R.masks = true

-- Affine matrix stack kept in parallel with love.graphics.push():
--   x' = a*x + c*y + tx ;  y' = b*x + d*y + ty   (index 0 = identity)
local MA, MB, MC, MD, MX, MY = { [0] = 1 }, { [0] = 0 }, { [0] = 0 }, { [0] = 1 }, { [0] = 0 }, { [0] = 0 }
local mi = 0
local masks = {}   -- active masks: { parent, last, x0, y0, x1, y1 } in drawBottom space

-- Same transform pushClipTransform builds, as numbers: a, b, c, d, tx, ty
local function matrixOf(c, scale)
  local tx = (rawget(c, "_x") or 0) * scale
  local ty = (rawget(c, "_y") or 0) * scale
  local sx = (rawget(c, "_xscale") or 100) / 100
  local sy = (rawget(c, "_yscale") or 100) / 100
  local r0 = rawget(c, "__r0") or 0
  local r1 = rawget(c, "__r1") or 0
  local rot = rawget(c, "_rotation") or 0
  if r0 ~= 0 or r1 ~= 0 then
    return sx, r0, r1, sy, tx, ty
  end
  if rot ~= 0 then
    local th = math.rad(rot)
    local co, si = math.cos(th), math.sin(th)
    return co * sx, si * sx, -si * sy, co * sy, tx, ty
  end
  return sx, 0, 0, sy, tx, ty
end

local function pushMatrix(c, scale)
  local la, lb, lc, ld, ltx, lty = matrixOf(c, scale)
  local pa, pb, pc, pd, ptx, pty = MA[mi], MB[mi], MC[mi], MD[mi], MX[mi], MY[mi]
  mi = mi + 1
  MA[mi] = pa * la + pc * lb
  MB[mi] = pb * la + pd * lb
  MC[mi] = pa * lc + pc * ld
  MD[mi] = pb * lc + pd * ld
  MX[mi] = pa * ltx + pc * lty + ptx
  MY[mi] = pb * ltx + pd * lty + pty
end

-- Bounding box accumulator
local bbx0, bby0, bbx1, bby1, bbHas = 0, 0, 0, 0, false

local function accPoint(a, b, c, d, tx, ty, x, y)
  local wx = a * x + c * y + tx
  local wy = b * x + d * y + ty
  if not bbHas then
    bbx0, bby0, bbx1, bby1, bbHas = wx, wy, wx, wy, true
  else
    if wx < bbx0 then bbx0 = wx end
    if wx > bbx1 then bbx1 = wx end
    if wy < bby0 then bby0 = wy end
    if wy > bby1 then bby1 = wy end
  end
end

-- Add clip c (and its visible children) to the bounding box; pa..pty = parent matrix.
local function accClip(c, atlas, scale, pa, pb, pc, pd, ptx, pty)
  local la, lb, lc, ld, ltx, lty = matrixOf(c, scale)
  local a = pa * la + pc * lb
  local b = pb * la + pd * lb
  local cc = pa * lc + pc * ld
  local d = pb * lc + pd * ld
  local tx = pa * ltx + pc * lty + ptx
  local ty = pb * ltx + pd * lty + pty
  local sid = rawget(c, "__shapeId")
  local q = sid and atlas.quads[sid]
  if q then
    local x0, y0, x1, y1 = q.ox, q.oy, q.ox + q.w, q.oy + q.h
    accPoint(a, b, cc, d, tx, ty, x0, y0)
    accPoint(a, b, cc, d, tx, ty, x1, y0)
    accPoint(a, b, cc, d, tx, ty, x1, y1)
    accPoint(a, b, cc, d, tx, ty, x0, y1)
  end
  local disp = rawget(c, "__disp")
  if disp then
    for _, ch in pairs(disp) do
      if not rawget(ch, "__removed") and rawget(ch, "_visible") ~= false then
        accClip(ch, atlas, scale, a, b, cc, d, tx, ty)
      end
    end
  end
end

local function startMask(c, par, last, atlas, scale)
  bbHas = false
  accClip(c, atlas, scale, MA[mi], MB[mi], MC[mi], MD[mi], MX[mi], MY[mi])
  if bbHas then
    masks[#masks + 1] = { parent = par, last = last, x0 = bbx0, y0 = bby0, x1 = bbx1, y1 = bby1 }
  end
end

local function findDepth(par, c)
  local disp = par and rawget(par, "__disp")
  if disp then
    for d, ch in pairs(disp) do
      if ch == c then return rawget(c, "__depth") or d end   -- live depth, as walkTree sorts by it
    end
  end
  return nil
end

-- Draw a quad whose top-left should land at (x, y); h is its height in pixels.
local function drawQuad(img, quad, x, y, h)
  if R.pageFlip then
    love.graphics.draw(img, quad, x, y + h, 0, 1, -1)
  else
    love.graphics.draw(img, quad, x, y)
  end
end

-- Draw one shape quad, cropped by every active mask (when its transform is axis-aligned).
local function drawShape(q)
  local n = #masks
  local a, b, c, d, tx, ty = MA[mi], MB[mi], MC[mi], MD[mi], MX[mi], MY[mi]
  if n == 0 or math.abs(b) > 1e-4 or math.abs(c) > 1e-4 or a == 0 or d == 0 then
    drawQuad(q.img, q.quad, q.ox, q.oy, q.h)
    return true
  end
  local fx0, fy0, fx1, fy1 = q.ox, q.oy, q.ox + q.w, q.oy + q.h
  local lx0, ly0, lx1, ly1 = fx0, fy0, fx1, fy1
  for i = 1, n do
    local m = masks[i]
    local mx0, mx1 = (m.x0 - tx) / a, (m.x1 - tx) / a
    if mx0 > mx1 then mx0, mx1 = mx1, mx0 end
    local my0, my1 = (m.y0 - ty) / d, (m.y1 - ty) / d
    if my0 > my1 then my0, my1 = my1, my0 end
    if mx0 > lx0 then lx0 = mx0 end
    if my0 > ly0 then ly0 = my0 end
    if mx1 < lx1 then lx1 = mx1 end
    if my1 < ly1 then ly1 = my1 end
  end
  if lx1 <= lx0 or ly1 <= ly0 then return false end   -- fully masked out
  if lx0 == fx0 and ly0 == fy0 and lx1 == fx1 and ly1 == fy1 then
    drawQuad(q.img, q.quad, q.ox, q.oy, q.h)
    return true
  end
  local iw, ih = q.img:getDimensions()
  local cw, ch = lx1 - lx0, ly1 - ly0
  local cvy = q.vy + (ly0 - fy0)
  if R.pageFlip then cvy = ih - cvy - ch end
  local cq = love.graphics.newQuad(q.vx + (lx0 - fx0), cvy, cw, ch, iw, ih)
  drawQuad(q.img, cq, lx0, ly0, ch)
  return true
end

local METER_FIRST, METER_LAST, BALL, BOTTLE = 635, 647, 193, 195

-- Draw the clip tree under startClip (its children) using the atlas of the current room.
-- The caller sets the love transform and the base matrix MA[0]..MY[0] beforehand.
-- skip = true applies R.SKIP_NAMES (the bottom screen leaves the UI clips to the top screen).
local function drawTree(P, startClip, atlas, scale, skip)
  local drawn = 0
  mi = 0
  for i = #masks, 1, -1 do masks[i] = nil end

  local function onEnter(c, ct)
    local name = rawget(c, "__name")
    if skip and name and R.SKIP_NAMES[name] then return false end
    -- Also skip sound holders (song1..song12)
    if skip and name and name:match("^song%d+$") then return false end

    if R.masks then
      local par = rawget(c, "__parent")
      -- A mask covers the siblings above it up to its clipDepth; drop it once we pass that depth.
      local top = masks[#masks]
      while top and top.parent == par do
        local d = findDepth(par, c)
        if d and d > top.last then
          masks[#masks] = nil
          top = masks[#masks]
        else
          break
        end
      end
      local last = rawget(c, "__clipDepth")
      if last then
        -- This clip is a mask: it is never drawn itself.
        local okm = pcall(startMask, c, par, last, atlas, scale)
        if not okm then R.masks = false end
        return false
      end
    end

    pushClipTransform(c, scale)
    pushMatrix(c, scale)

    local sid = rawget(c, "__shapeId")
    if sid then
      local q = atlas.quads[sid]
      if q then
        -- Multiplicative color tint from composed CXFORM
        local rm = math.max(0, math.min(1, ct[1]))
        local gm = math.max(0, math.min(1, ct[2]))
        local bm = math.max(0, math.min(1, ct[3]))
        local am = math.max(0, math.min(1, ct[4]))
        love.graphics.setColor(rm, gm, bm, am)
        -- Quad is already pre-scaled to `scale`; draw at shape origin (ox, oy)
        if drawShape(q) then drawn = drawn + 1 end
        -- The throw meter's art (shapes 635..647) has an empty circle in the middle: put the
        -- game's own football (shape 193) in it, or the bottle (195) in the bottle throw: the game
        -- marks that meter with `bottle` on a clip above this one.
        if sid >= METER_FIRST and sid <= METER_LAST and atlas.quads[BALL] then
          local icon, up = BALL, c
          while up do
            if rawget(up, "bottle") and atlas.quads[BOTTLE] then icon = BOTTLE break end
            up = rawget(up, "__parent")
          end
          local ball = atlas.quads[icon]
          drawShape({ img = ball.img, quad = ball.quad, vx = ball.vx, vy = ball.vy,
            w = ball.w, h = ball.h, ih = ball.ih,
            ox = q.ox + math.floor((q.w - ball.w) / 2), oy = q.oy + math.floor((q.h - ball.h) / 2) })
        end
      end
    end
    return true
  end

  local function onExit(c)
    -- masks created among this clip's children end with it
    local n = #masks
    while n > 0 and masks[n].parent == c do
      masks[n] = nil
      n = n - 1
    end
    love.graphics.pop()
    mi = mi - 1
  end

  P.walkTree(startClip, function(c, ct)
    return onEnter(c, ct)
  end, onExit)

  love.graphics.setColor(1, 1, 1, 1)
  return drawn
end

-- Draw the bottom screen from P.root's clip tree.
-- Returns the number of shape quads drawn (0 if no atlas exists for roomName).
-- snapshot for the on-console status panel (Y button in main.lua)
function R.status()
  return {
    room = currentRoom, loaded = currentRoom ~= nil and cache[currentRoom] ~= nil,
    waiting = waitOneFrame, pending = #pendingRelease, stale = stale ~= nil,
    drawn = R.lastDrawn or 0, failed = R.failedPages and #R.failedPages or 0,
    pages = R.loadedCount or 0, loading = target,
  }
end

-- Draw one atlas shape of roomName with its top-left reference point at (x, y) in bottom-screen
-- pixels (the shape's own offset is applied). Used for button graphics: buttons are only hit
-- areas in the clip data, so a screen made only of buttons (the Continue menu) would be blank.
-- Returns true when the shape was drawn.
function R.drawShapeAt(roomName, sid, x, y)
  local atlas = cache[roomName]
  local q = atlas and atlas.quads and atlas.quads[sid]
  if not q then return false end
  love.graphics.setColor(1, 1, 1, 1)
  drawQuad(q.img, q.quad, x + q.ox, y + q.oy, q.h)
  return true
end

-- Draw what `clip` shows with its origin at (x, y) in bottom-screen pixels: a menu that lives in a
-- clip the bottom screen normally leaves out (the coffee shop menu, inside `talk`).
-- sx, sy stretch the result (the top screen's panels). Returns true, and the number of quads drawn.
function R.drawClipAt(P, roomName, clip, x, y, scale, sx, sy)
  local atlas = cache[roomName] or R.iconAtlas()
  if not atlas or not clip then return false, 0 end
  sx, sy = sx or 1, sy or sx or 1
  love.graphics.push()
  love.graphics.translate(x, y)
  if sx ~= 1 or sy ~= 1 then love.graphics.scale(sx, sy) end
  MA[0], MB[0], MC[0], MD[0], MX[0], MY[0] = sx, 0, 0, sy, x, y
  local n = drawTree(P, clip, atlas, scale, false)
  love.graphics.pop()
  MA[0], MB[0], MC[0], MD[0], MX[0], MY[0] = 1, 0, 0, 1, 0, 0
  return true, n or 0
end

function R.drawBottom(P, roomName, scale)
  scale = scale or A.scale or 0.5
  local atlas = R.loadRoom(roomName)
  if not atlas then R.lastDrawn = 0; return 0 end
  MA[0], MB[0], MC[0], MD[0], MX[0], MY[0] = 1, 0, 0, 1, 0, 0
  local drawn = drawTree(P, P.root, atlas, scale, true)
  R.lastDrawn = drawn
  return drawn
end

-- Draw what `clip` currently shows (its children, not its own placement) scaled to fit the
-- box (bx, by, bw, bh) of the current screen: a speaker portrait or an item icon for the
-- top screen. Uses the atlas the bottom screen loaded for roomName, or (during a room change)
-- any atlas that is still in memory.
-- Returns true when something was drawn.
function R.drawClipFit(P, roomName, clip, bx, by, bw, bh, scale)
  scale = scale or A.scale or 0.5
  local atlas = cache[roomName] or R.iconAtlas()
  local disp = clip and rawget(clip, "__disp")
  if not atlas or not disp then return false end
  bbHas = false
  for _, ch in pairs(disp) do
    if not rawget(ch, "__removed") and rawget(ch, "_visible") ~= false then
      accClip(ch, atlas, scale, 1, 0, 0, 1, 0, 0)
    end
  end
  if not bbHas then return false end
  local w, h = bbx1 - bbx0, bby1 - bby0
  if w <= 0 or h <= 0 then return false end
  local s = math.min(bw / w, bh / h)
  local tx = bx + (bw - w * s) / 2 - bbx0 * s
  local ty = by + (bh - h * s) / 2 - bby0 * s
  love.graphics.push()
  love.graphics.translate(tx, ty)
  love.graphics.scale(s, s)
  MA[0], MB[0], MC[0], MD[0], MX[0], MY[0] = s, 0, 0, s, tx, ty
  drawTree(P, clip, atlas, scale, false)
  love.graphics.pop()
  MA[0], MB[0], MC[0], MD[0], MX[0], MY[0] = 1, 0, 0, 1, 0, 0
  return true
end

return R
