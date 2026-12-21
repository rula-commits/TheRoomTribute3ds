-- conf.lua: LÖVE 11.x (desktop) & LÖVE Potion (Old 3DS) configuration.
function love.conf(t)
  t.identity = "theroom_3ds"       -- deterministic save dir for as2.SharedObject
  t.version = "11.5"
  t.console = false

  -- Desktop preview window matches dual-screen 3DS layout (top 400x240, bottom 320x240)
  if not love._console then
    t.window.title = "The Room (3DS Port)"
    t.window.width = 400
    t.window.height = 480
    t.window.resizable = false
    t.window.vsync = 1
  end

  -- Disable unused modules to save RAM on Old 3DS
  t.modules.physics = false
  t.modules.video = false
  t.modules.thread = false
  t.modules.joystick = true
  t.modules.touch = true
  t.modules.audio = true
  t.modules.sound = true
end
