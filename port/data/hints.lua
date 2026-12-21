-- data/hints.lua: optional hints for the top screen (a port feature, not in
-- the original). Written from the game's code; the function or clip that
-- decides each answer is noted beside it. Keep each hint under ~110
-- characters: two lines of the top screen.
local H = {}

-- Current mission (G.mission, set by f_Mission) -> how to finish it
H.missions = {
  ["Take a shower!"]            = "Go to the bedroom and use the shower.",                                  -- f_TakeShower (bedroom)
  ["Buy dress for Lisa."]       = "The dress shop is on the street. Go inside and talk to the clerk.",      -- f_DressClerk (dressinterior)
  ["Buy a dress for Lisa."]     = "The dress shop is on the street. Go inside and talk to the clerk.",
  ["Give dress to Lisa."]       = "Go home, pick the dress in your inventory, then tap Lisa.",               -- f_UseDress (theroom)
  ["Join Lisa for naptime."]    = "Go to the bedroom and tap Lisa.",                                         -- f_LisaBed2 (bedroom)
  ["Go to work."]               = "Go to the bank and walk inside.",                                         -- root frame 27 (bankinterior)
  ["Buy roses for Lisa."]       = "The flower shop is on the street. Go inside and talk to the florist.",   -- f_Flower2 (flowerinterior)
  ["Give flowers to Lisa."]     = "Go home, pick the flowers in your inventory, then tap Lisa.",             -- f_UseFlowers (theroom)
  ["Take Chris R to Police."]   = "Chris R follows you. Walk into the police station.",                      -- f_DropOffChris (policeinterior)
  ["Check on Denny."]           = "Denny is up on the roof of your building.",                               -- f_DrugTalk (roof)
  ["Take Denny home."]          = "Walk Denny back into your building and up to his door in the hall.",      -- f_DennyHome2 (foyer2)
  ["Go home."]                  = "Go back to your apartment.",                                              -- root frame 6, f_HomeFromDrugs
  ["Cool off on the roof."]     = "Go up to the roof.",                                                      -- f_Roof0 (roof)
  ["Take Denny to Coffee Shop."] = "Walk to the coffee shop on the street with Denny and go in.",             -- f_DennyCoffee1
  ["Record everything!"]        = "Buy a recorder at the electronics store, go home, pick it in your inventory and tap the phone.", -- f_UseRecorder (theroom, phone)
  ["Make sandwiches."]          = "Slice the bread and fillings with the knife. Each sandwich: bread, three fillings, bread. One for Mark, one for Peter.", -- f_SetTopping, f_SandwichesDone
  ["Pick up your tux."]         = "Your tux is at the dress shop. Talk to the clerk.",                       -- f_DressClerk (tuxready)
  ["Go to electronics store."]  = "Lead the guys to the street in front of the electronics store.",          -- f_TuxFootball (electronicexterior)
  ["Meet Mark at the park."]    = "Go to the park.",                                                         -- f_Park2 (park1)
  ["Check on Lisa."]            = "Try your apartment.",                                                     -- not traced to one room
  ["Return to party."]          = "Go back to your apartment.",                                              -- f_PartyLisaSteve (theroom)
  ["Cool off."]                 = "Go to the kitchen and stand at the freezer.",                             -- f_Freezer (kitchen fridgespot)
  ["Answer phone."]             = "Tap the phone in your apartment.",                                        -- f_Phone (theroom, button 1097)
  ["Coffee with Mark."]         = "Meet Mark outside the coffee shop on the street.",                        -- f_CoffeeMark3 (coffeeexterior)
}
H.noMission = "No mission right now. Tap people and things, and try the doors."

-- Extra tips shown with a mission's hint
H.extra = {
  ["Record everything!"] = "Already used the recorder? Tap the phone with nobody else in the room to get the tape.", -- f_UseTape
  ["Make sandwiches."] = "Secret: a mouse, a sponge and drain cleaner in the middle make a very special sandwich.", -- f_SetTopping
}

-- The ten spoons: spoon_type -> name, room label, where to look.
-- Rooms and positions from each room's f_SetSpoon(this, n) placement.
H.spoons = {
  [1]  = { name = "Sinister Spoon",    room = "alley",              where = "Alley, lower right, on the skeleton" },
  [2]  = { name = "Rock Spoon",        room = "bridge1",            where = "Bridge, low and left of centre, by the broken edge" },
  [3]  = { name = "Shank Spoon",       room = "policeinterior",     where = "Police station, upper right, in the cell" },
  [4]  = { name = "Cholorphyll Spoon", room = "park2",              where = "Park (second screen), right side, in the bushes" },
  [5]  = { name = "Kitchen Spoon",     room = "kitchen",            where = "Your kitchen, low in the middle" },
  [6]  = { name = "Flower Spoon",      room = "flowerexterior",     where = "Outside the flower shop, far left" },
  [7]  = { name = "AI Spoon",          room = "electronicinterior", where = "Inside the electronics store, top, left of centre" },
  [8]  = { name = "Time Spoon",        room = "coffeeexterior",     where = "Outside the coffee shop, upper left" },
  [9]  = { name = "Tree Spoon",        room = "park1",              where = "Park (first screen), far left" },
  [10] = { name = "Fire Spoon",        room = "markroom",           where = "Mark's place, left side, up high" },
}
H.spoonsNote = "All ten spoons change the ending."  -- clip 4944 (ending2) checks a_spoons

-- Things you wish you could unsee: flag -> where (f_Unsee)
H.unsee = {
  unsee_balloon = "Your apartment (a balloon)",
  unsee_couch   = "Your apartment (the couch)",
  unsee_vandal  = "Inside the coffee shop, later in the story",
  unsee_crap    = "Denny's room",
  unsee_hottub  = "Mark's place (the hot tub)",
  unsee_worship = "Mark's place",
}

H.secretRoom = "In rage mode, smash the crack in the wall of your building's upstairs hall, then use that door."
-- clip 2981 in foyer2 (smashable only in smashmode); door event in foyer2 checks smashed.crack

return H
