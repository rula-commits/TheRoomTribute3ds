"""Hand edits to translated files: (file, text to find once, replacement)."""
RACE = 'G.f_RaceControls = as2.fn(function(zone)\n  local _loc3_, _loc2_, _loc4_, _loc5_\n  if not as2.t(((G.game or NIL).johnny or NIL).finished) then\n'   # start of the function, so the second look-alike is not touched
PATCHES = [
    # medal pop-up and list
    ("engine/missions.lua",
     "G.f_Medal = as2.fn(function(medal)\n",
     "G.f_Medal = as2.fn(function(medal)\n  require(\"engine.medals\").award(as2.str(medal))\n"),
    # the race ended early: Flash treats "unset <= 0" as true, as2.le does not
    ("story/race.lua",
     RACE + "    if as2.le((zone or NIL).fall_timer, 0) then\n",
     RACE + "    -- v13: fall_timer is unset until the first hit. Flash treats \"unset <= 0\" as true, as2.le does not.\n"
     "    if not as2.gt((zone or NIL).fall_timer, 0) then\n"),
]
