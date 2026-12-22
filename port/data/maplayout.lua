-- data/maplayout.lua: the top-screen map (a port feature; the original game has no map).
-- Rooms are placed by hand on the 400x240 top screen: x, y = box centre in pixels.
-- Links are the doors between rooms, taken from the game's own door code (`fader.destin`
-- in clip and root scripts) by tools/roomgraph.lua; story-only jumps (after a scene) are left
-- out. tests/test_map.lua checks every link against the game data.
-- Left and right follow the game: each door's x position in its room decides which side
-- the next room is on. A door at the back of a room puts that place above it; shop insides
-- go under their shop. The street is one row, as in the game.
local M = { boxW = 38, boxH = 16 }

M.regions = {
  home = { name = "Apartment building" },
  town = { name = "Town" },
}

-- label = room label from the game (root frame label)
-- short = text in the box (fits 38 px in the map font), name = shown when selected
M.rooms = {}
local function room(label, short, name, region, x, y, opts)
  local e = { label = label, short = short, name = name, region = region, x = x, y = y }
  for k, v in pairs(opts or {}) do e[k] = v end
  M.rooms[label] = e
end

-- the street, y = 150
room("bridge1",            "Bridge",   "Bridge",                  "town", 24, 150)
room("bankexterior",       "Bank",     "Bank",                    "town", 68, 150)
room("dressexterior",      "Dress",    "Dress shop",              "town", 112, 150)
room("aptexterior",        "Street",   "Outside your building",   "town", 156, 150)
room("flowerexterior",     "Flowers",  "Flower shop",             "town", 200, 150)
room("coffeeexterior",     "Coffee",   "Coffee shop",             "town", 244, 150)
room("police",             "Police",   "Police station",          "town", 288, 150)
room("park1",              "Park",     "Park",                    "town", 332, 150)
room("bridge2",            "Bridge 2", "Bridge (park side)",      "town", 376, 150)
-- shop insides, y = 176
room("bankinterior",       "Bank in",  "Bank (inside)",           "town", 68, 176)
room("dressinterior",      "Dress in", "Dress shop (inside)",     "town", 112, 176)
room("flowerinterior",     "Flwr in",  "Flower shop (inside)",    "town", 200, 176)
room("coffeeinterior",     "Cafe in",  "Coffee shop (inside)",    "town", 244, 176)
room("policeinterior",     "Cell",     "Police station (inside)", "town", 288, 176)
-- behind the street, y = 124
room("roof",               "Roof",     "Roof",                    "home", 24, 124)
room("foyer2",             "Hall 2",   "Upstairs hall",           "home", 68, 124)
room("foyer1",             "Lobby",    "Building lobby",          "home", 112, 124)
room("foyer3",             "Hall 3",   "Hallway to Mark's place", "home", 156, 124)
room("alley",              "Alley",    "Alley",                   "town", 200, 124)
room("sidestreet",         "Side st",  "Side street",             "town", 244, 124)
room("electronicexterior", "Electro",  "Electronics store",       "town", 288, 124)
room("park2",              "Park 2",   "Park (far side)",         "town", 332, 124)
-- y = 98
room("dennyroom",          "Denny",    "Denny's room",            "home", 46, 98)
room("secretroom",         "Secret",   "Secret room",             "home", 90, 98, { secret = true })
room("theroom",            "Home",     "Your apartment",          "home", 134, 98)
room("bedroom",            "Bedroom",  "Bedroom",                 "home", 178, 98)
room("markroom",           "Mark's",   "Mark's place",            "home", 222, 98)
room("electronicinterior", "Elec in",  "Electronics (inside)",    "town", 288, 98)
-- y = 72
room("kitchen",            "Kitchen",  "Kitchen",                 "home", 90, 72)

-- doors (undirected)
M.links = {
  { "secretroom", "foyer2" }, { "secretroom", "dennyroom" }, { "roof", "foyer2" },
  { "markroom", "foyer3" }, { "dennyroom", "foyer2" }, { "foyer2", "foyer1" },
  { "foyer3", "foyer1" }, { "theroom", "foyer1" }, { "theroom", "kitchen" },
  { "theroom", "bedroom" }, { "foyer1", "aptexterior" },
  { "aptexterior", "alley" }, { "aptexterior", "dressexterior" }, { "aptexterior", "flowerexterior" },
  { "dressexterior", "dressinterior" }, { "dressexterior", "bankexterior" },
  { "bankexterior", "bankinterior" }, { "bankexterior", "bridge1" },
  { "flowerexterior", "flowerinterior" }, { "flowerexterior", "coffeeexterior" },
  { "flowerexterior", "sidestreet" }, { "sidestreet", "electronicexterior" },
  { "electronicexterior", "electronicinterior" },
  { "coffeeexterior", "coffeeinterior" }, { "coffeeexterior", "police" },
  { "police", "policeinterior" }, { "police", "park1" },
  { "park1", "park2" }, { "park1", "bridge2" },
}

return M
