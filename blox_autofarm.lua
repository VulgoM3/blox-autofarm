--[[
    Blox Fruits Auto Farm — single-file script with GUI
    Version: 1.0.0 (2026-12-23)
    Place: 2753915549 (universe 994732206)

    Contract evidence (2026-12-23, from blox-fruits-scripting skill snapshot
    2026-12-22 + public source Sankeurr/OpenSource-Blox-Fruits-Script @ aa07546):
      ReplicatedStorage.Remotes.CommF_            RemoteFunction
        InvokeServer("StartQuest", questId, tier)
        InvokeServer("AddPoint", stat, amount)
        InvokeServer("Buso")
        InvokeServer("GetFruits", false) -> map { OnSale, ColorName, Price }
        InvokeServer("PurchaseRawFruit", name, false)
      ReplicatedStorage.Remotes.CommE             RemoteEvent  :FireServer("Ken", bool)
      ReplicatedStorage.Modules.Net["RE/RegisterAttack"] :FireServer(0.4, combo)
      ReplicatedStorage.Modules.Net["RE/RegisterHit"]    :FireServer(part, {}, nil, hitId)
      ReplicatedStorage.Util.Realm.getCurrentSeaAsync() -> "Sea1"|"Sea2"|"Sea3"
      workspace.Enemies (folder of Model with Humanoid/HumanoidRootPart)
      workspace.Chest1.. / SilverChest (Models)
      LP.Data.Level / Beli / Fragments (Value objects, read via pcall)

    Every remote call is pcall-wrapped and logged. Every loop yields.
    Every executor global is feature-detected.
]]

local VERSION = "1.0.0"
local BUILD_DATE = "2026-12-23"

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")
local VirtualUser = game:GetService("VirtualUser")
local LP = Players.LocalPlayer

--=====================================================================
-- Feature detection (executor globals differ per executor / mobile)
--=====================================================================
local ENV = nil
do
    if type(getgenv) == "function" then
        local ok, env = pcall(getgenv)
        if ok and type(env) == "table" then ENV = env end
    end
    ENV = ENV or _G
end

local function hasGlobal(name)
    if rawget(ENV, name) ~= nil then return true end
    local ok, v = pcall(function()
        return type(getfenv) == "function" and getfenv()[name] or nil
    end)
    return ok and v ~= nil
end

local EXEC = {}
do
    local names = {
        "writefile", "readfile", "isfile", "listfiles", "delfile", "appendfile",
        "makefolder", "isfolder", "queue_on_teleport", "queueonteleport",
        "hookmetamethod", "hookfunction", "getnamecallmethod", "newcclosure",
        "clonefunction", "getreg", "checkcaller", "identifyexecutor",
        "getexecutorname", "gethui", "protectgui", "Drawing",
        "request", "http_request", "syn", "http", "fireproximityprompt",
        "fireclickdetector", "firesignal", "firetouchinterest",
        "rconsolecreate", "rconsoleprint", "rconsoleclear", "rconsoledestroy",
        "rconsoleinfo", "rconsolewarn", "rconsoleerr", "rconsoleinput",
        "rconsolename", "rconsoletitle", "rconsolesettitle",
        "loadstring", "setclipboard", "saveinstance", "decompile",
        "getgenv", "getrenv", "getgc", "getloadedmodules", "getscripts",
        "getinstances", "getnilinstances", "getrawmetatable", "setreadonly",
        "isreadonly", "getupvalue", "setupvalue", "getupvalues", "islclosure",
        "getcallingscript", "getthreadcontext", "setthreadcontext", "getsenv",
        "gettenv", "sethiddenproperty", "gethiddenproperty", "setsimulationradius",
        "getconnections", "getcustomasset", "iscustomasset", "setfpscap",
        "setthreadidentity", "getthreadidentity",
    }
    for _, n in ipairs(names) do EXEC[n] = hasGlobal(n) end
    local ok = pcall(function() EXEC.HttpGet = type(game.HttpGet) == "function" end)
    if not ok then EXEC.HttpGet = false end
end

--=====================================================================
-- Core: logging, connections, threads, cleanups
--=====================================================================
local Core = { logs = {}, conns = {}, threads = {}, cleanups = {}, modules = {}, state = {} }

local function nowStr()
    return ("%02d:%02d:%02d"):format(
        math.floor(os.clock() % 86400 / 3600),
        math.floor(os.clock() % 3600 / 60),
        math.floor(os.clock() % 60))
end

function Core.log(level, ...)
    local args = table.pack(...)
    for i = 1, args.n do args[i] = tostring(args[i]) end
    local line = ("%s [%s] %s"):format(nowStr(), level, table.concat(args, " ", 1, args.n))
    Core.logs[#Core.logs + 1] = line
    if #Core.logs > 400 then table.remove(Core.logs, 1) end
    print("[BF-AF] " .. line)
    if Core.onLog then pcall(Core.onLog, line) end
end

function Core.track(conn)
    Core.conns[#Core.conns + 1] = conn
    return conn
end

function Core.untrack(conn)
    for i = #Core.conns, 1, -1 do
        if Core.conns[i] == conn then table.remove(Core.conns, i) end
    end
end

function Core.spawn(fn, ...)
    for i = #Core.threads, 1, -1 do
        if coroutine.status(Core.threads[i]) == "dead" then table.remove(Core.threads, i) end
    end
    local th = task.spawn(fn, ...)
    Core.threads[#Core.threads + 1] = th
    return th
end

function Core.onCleanup(fn)
    Core.cleanups[#Core.cleanups + 1] = fn
end

function Core.register(name, mod)
    Core.modules[name] = mod
    return mod
end

local unloading = false
function Core.unload()
    if unloading then return end
    unloading = true
    for _, mod in pairs(Core.modules) do
        if type(mod) == "table" and type(mod.stop) == "function" then
            pcall(mod.stop)
        end
    end
    for i = #Core.cleanups, 1, -1 do pcall(Core.cleanups[i]) end
    for _, conn in ipairs(Core.conns) do pcall(function() conn:Disconnect() end) end
    for _, th in ipairs(Core.threads) do pcall(task.cancel, th) end
    Core.conns, Core.threads, Core.cleanups, Core.modules = {}, {}, {}, {}
    Core.state = {}
    Core.log("INFO", "unloaded")
    unloading = false
end

--=====================================================================
-- Config store (validated, clamped, persisted when executor allows)
--=====================================================================
local DEFAULT_CONFIG = {
    farmMode = "Quest (maior disponivel)",
    weaponType = "Melee (Soco)",
    weaponTool = "Auto",
    specificMob = "Bandit",
    attackInterval = 0.18,
    hoverHeight = 8,
    flySpeed = 200,
    attackRange = 24,
    snipeFruit = "Rumble",
    snipePoll = 3,
    snipeOn = false,
    chestCooldown = 3.5,
    statName = "Melee",
    statAmount = 1,
    antiAfk = true,
    espMobs = false,
    espPlayers = false,
    espFruits = false,
}

local CONFIG_FILE = "BF_AutoFarm_config.json"
local Config = { data = {}, controls = {}, dirty = false }

for k, v in pairs(DEFAULT_CONFIG) do Config.data[k] = v end

local function clampNumber(v, lo, hi, fallback)
    if type(v) ~= "number" then return fallback end
    if v ~= v then return fallback end
    return math.clamp(v, lo, hi)
end

local LIMITS = {
    attackInterval = { 0.1, 0.5 },
    hoverHeight = { 0, 30 },
    flySpeed = { 50, 300 },
    attackRange = { 8, 60 },
    snipePoll = { 3, 60 },
    chestCooldown = { 1, 30 },
    statAmount = { 1, 100 },
}

local function sanitize(key, value)
    local def = DEFAULT_CONFIG[key]
    if def == nil then return nil end
    if type(def) == "number" then
        local lim = LIMITS[key]
        return clampNumber(value, lim and lim[1] or 0, lim and lim[2] or 1e6, def)
    elseif type(def) == "boolean" then
        if type(value) == "boolean" then return value end
        return def
    elseif type(def) == "string" then
        if type(value) == "string" and #value <= 120 then return value end
        return def
    end
    return def
end

function Config.set(key, value)
    local v = sanitize(key, value)
    if v == nil then return false end
    Config.data[key] = v
    Config.dirty = true
    return true
end

function Config.get(key)
    return Config.data[key]
end

function Config.save()
    if not (EXEC.writefile and type(writefile) == "function") then
        return false, "writefile unavailable"
    end
    local ok, encoded = pcall(function() return HttpService:JSONEncode(Config.data) end)
    if not ok or type(encoded) ~= "string" then return false, "encode failed" end
    local wok = pcall(writefile, CONFIG_FILE, encoded)
    if wok then Config.dirty = false end
    return wok
end

function Config.load(skip)
    if not (EXEC.isfile and EXEC.readfile and type(isfile) == "function"
        and type(readfile) == "function") then
        return false, "filesystem unavailable"
    end
    local existsOk, exists = pcall(isfile, CONFIG_FILE)
    if not (existsOk and exists) then return false, "no saved config" end
    local ok, text = pcall(readfile, CONFIG_FILE)
    if not ok or type(text) ~= "string" then return false, "read failed" end
    local decodedOk, data = pcall(function() return HttpService:JSONDecode(text) end)
    if not (decodedOk and type(data) == "table") then return false, "decode failed" end
    local applied = {}
    for k, v in pairs(data) do
        if DEFAULT_CONFIG[k] ~= nil then
            Config.set(k, v)
            if not (skip and skip[k]) then
                applied[k] = Config.data[k]
            end
        end
    end
    for k, v in pairs(applied) do
        local ctrl = Config.controls[k]
        if ctrl and type(ctrl.Set) == "function" then
            pcall(ctrl.Set, v, true)
        end
    end
    return true
end
--=====================================================================
-- Game data (dated 2026-12-23; source: public source + skill snapshot)
-- Re-verify after a game update; tables live here, not in logic.
--=====================================================================
local Data = {}

-- Main quest chains, sorted by level (side quest Bartilo excluded from auto).
Data.sea1 = {
    { id = "BanditQuest1", tier = 1, level = 1,   mob = "Bandit" },
    { id = "JungleQuest",  tier = 1, level = 10,  mob = "Monkey" },
    { id = "JungleQuest",  tier = 2, level = 15,  mob = "Gorilla" },
    { id = "BuggyQuest1",  tier = 1, level = 30,  mob = "Pirate" },
    { id = "BuggyQuest1",  tier = 2, level = 40,  mob = "Brute" },
    { id = "DesertQuest",  tier = 1, level = 60,  mob = "Desert Bandit" },
    { id = "DesertQuest",  tier = 2, level = 75,  mob = "Desert Officer" },
    { id = "SnowQuest",    tier = 1, level = 90,  mob = "Snow Bandit" },
    { id = "SnowQuest",    tier = 2, level = 100, mob = "Snowman" },
    { id = "MarineQuest2", tier = 1, level = 120, mob = "Chief Petty Officer" },
    { id = "MarineQuest2", tier = 2, level = 130, mob = "Vice Admiral" },
    { id = "SkyQuest",     tier = 1, level = 150, mob = "Sky Bandit" },
    { id = "SkyQuest",     tier = 2, level = 175, mob = "Dark Master" },
    { id = "PrisonerQuest", tier = 1, level = 190, mob = "Prisoner" },
    { id = "PrisonerQuest", tier = 2, level = 210, mob = "Dangerous Prisoner" },
    { id = "ColosseumQuest", tier = 1, level = 250, mob = "Toga Warrior" },
    { id = "ColosseumQuest", tier = 2, level = 275, mob = "Gladiator" },
    { id = "MagmaQuest",   tier = 1, level = 300, mob = "Military Soldier" },
    { id = "MagmaQuest",   tier = 2, level = 325, mob = "Military Spy" },
    { id = "FishmanQuest", tier = 1, level = 375, mob = "Fishman Warrior" },
    { id = "FishmanQuest", tier = 2, level = 400, mob = "Fishman Commando" },
    { id = "SkyExp1Quest", tier = 1, level = 450, mob = "God's Guard" },
    { id = "SkyExp1Quest", tier = 2, level = 475, mob = "Shanda" },
    { id = "SkyExp2Quest", tier = 1, level = 525, mob = "Royal Squad" },
    { id = "SkyExp2Quest", tier = 2, level = 550, mob = "Royal Soldier" },
    { id = "FountainQuest", tier = 1, level = 625, mob = "Galley Pirate" },
    { id = "FountainQuest", tier = 2, level = 650, mob = "Galley Captain" },
}

Data.sea2 = {
    { id = "Area1Quest",       tier = 1, level = 700,  mob = "Raider" },
    { id = "Area1Quest",       tier = 2, level = 725,  mob = "Mercenary" },
    { id = "Area2Quest",       tier = 1, level = 775,  mob = "Swan Pirate" },
    { id = "Area2Quest",       tier = 2, level = 800,  mob = "Factory Staff" },
    { id = "MarineQuest3",     tier = 1, level = 875,  mob = "Marine Lieutenant" },
    { id = "MarineQuest3",     tier = 2, level = 900,  mob = "Marine Captain" },
    { id = "ZombieQuest",      tier = 1, level = 950,  mob = "Zombie" },
    { id = "ZombieQuest",      tier = 2, level = 975,  mob = "Vampire" },
    { id = "SnowMountainQuest", tier = 1, level = 1000, mob = "Snow Trooper" },
    { id = "SnowMountainQuest", tier = 2, level = 1050, mob = "Winter Warrior" },
    { id = "IceSideQuest",     tier = 1, level = 1100, mob = "Lab Subordinate" },
    { id = "IceSideQuest",     tier = 2, level = 1125, mob = "Horned Warrior" },
    { id = "FireSideQuest",    tier = 1, level = 1175, mob = "Magma Ninja" },
    { id = "FireSideQuest",    tier = 2, level = 1200, mob = "Lava Pirate" },
    { id = "ShipQuest1",       tier = 1, level = 1250, mob = "Ship Deckhand" },
    { id = "ShipQuest1",       tier = 2, level = 1275, mob = "Ship Engineer" },
    { id = "ShipQuest2",       tier = 1, level = 1300, mob = "Ship Steward" },
    { id = "ShipQuest2",       tier = 2, level = 1325, mob = "Ship Officer" },
    { id = "FrostQuest",       tier = 1, level = 1350, mob = "Arctic Warrior" },
    { id = "FrostQuest",       tier = 2, level = 1375, mob = "Snow Lurker" },
    { id = "ForgottenQuest",   tier = 1, level = 1425, mob = "Sea Soldier" },
    { id = "ForgottenQuest",   tier = 2, level = 1450, mob = "Water Fighter" },
}

Data.sea3 = {
    { id = "PiratePortQuest",     tier = 1, level = 1500, mob = "Pirate Millionaire" },
    { id = "PiratePortQuest",     tier = 2, level = 1525, mob = "Pistol Billionaire" },
    { id = "DragonCrewQuest",     tier = 1, level = 1575, mob = "Dragon Crew Warrior" },
    { id = "VenomCrewQuest",      tier = 4, level = 1700, mob = "Marine Commodore" },
    { id = "VenomCrewQuest",      tier = 5, level = 1725, mob = "Marine Rear Admiral" },
    { id = "VenomCrewQuest",      tier = 7, level = 1775, mob = "Fishman Raider" },
    { id = "VenomCrewQuest",      tier = 8, level = 1800, mob = "Fishman Captain" },
    { id = "VenomCrewQuest",      tier = 9, level = 1825, mob = "Forest Pirate" },
    { id = "VenomCrewQuest",      tier = 10, level = 1850, mob = "Mythological Pirate" },
    { id = "VenomCrewQuest",      tier = 12, level = 1900, mob = "Jungle Pirate" },
    { id = "VenomCrewQuest",      tier = 13, level = 1925, mob = "Musketeer Pirate" },
    { id = "HauntedQuest1",       tier = 1, level = 1975, mob = "Reborn Skeleton" },
    { id = "HauntedQuest1",       tier = 2, level = 2000, mob = "Living Zombie" },
    { id = "HauntedQuest2",       tier = 2, level = 2050, mob = "Posessed Mummy" },
    { id = "NutsIslandQuest",     tier = 1, level = 2075, mob = "Peanut Scout" },
    { id = "NutsIslandQuest",     tier = 2, level = 2100, mob = "Peanut President" },
    { id = "IceCreamIslandQuest", tier = 1, level = 2125, mob = "Ice Cream Chef" },
    { id = "IceCreamIslandQuest", tier = 2, level = 2150, mob = "Ice Cream Commander" },
    { id = "CakeQuest2",          tier = 1, level = 2250, mob = "Baking Staff" },
    { id = "CakeQuest2",          tier = 2, level = 2275, mob = "Head Baker" },
    { id = "ChocQuest1",          tier = 1, level = 2300, mob = "Cocoa Warrior" },
    { id = "ChocQuest1",          tier = 2, level = 2325, mob = "Chocolate Bar Battler" },
    { id = "ChocQuest2",          tier = 1, level = 2350, mob = "Sweet Thief" },
    { id = "ChocQuest2",          tier = 2, level = 2375, mob = "Candy Rebel" },
    { id = "CandyQuest1",         tier = 1, level = 2400, mob = "Candy Pirate" },
    { id = "CandyQuest1",         tier = 2, level = 2425, mob = "Snow Demon" },
    { id = "TikiQuest1",          tier = 1, level = 2450, mob = "Isle Outlaw" },
    { id = "TikiQuest1",          tier = 2, level = 2475, mob = "Island Boy" },
    { id = "TikiQuest2",          tier = 1, level = 2500, mob = "Sun-kissed Warrior" },
    { id = "TikiQuest2",          tier = 2, level = 2525, mob = "Isle Champion" },
    { id = "TikiQuest3",          tier = 1, level = 2550, mob = "Serpent Hunter" },
    { id = "TikiQuest3",          tier = 2, level = 2575, mob = "Skull Slayer" },
    { id = "SubmergedQuest1",     tier = 1, level = 2600, mob = "Reef Bandit" },
    { id = "SubmergedQuest1",     tier = 2, level = 2625, mob = "Coral Pirate" },
    { id = "SubmergedQuest2",     tier = 1, level = 2650, mob = "Sea Chanter" },
    { id = "SubmergedQuest2",     tier = 2, level = 2675, mob = "Ocean Prophet" },
    { id = "SubmergedQuest3",     tier = 2, level = 2700, mob = "Grand Devotee" },
}

Data.kills = {
    Bandit = 5, Monkey = 6, Gorilla = 8, Pirate = 8, Brute = 8,
    ["Desert Bandit"] = 8, ["Desert Officer"] = 6, ["Snow Bandit"] = 7, Snowman = 8,
    ["Chief Petty Officer"] = 8, ["Vice Admiral"] = 1, ["Sky Bandit"] = 7, ["Dark Master"] = 8,
    Prisoner = 8, ["Dangerous Prisoner"] = 8, ["Toga Warrior"] = 7, Gladiator = 8,
    ["Military Soldier"] = 7, ["Military Spy"] = 8, ["Fishman Warrior"] = 8, ["Fishman Commando"] = 7,
    ["God's Guard"] = 8, Shanda = 9, ["Royal Squad"] = 8, ["Royal Soldier"] = 8,
    ["Galley Pirate"] = 8, ["Galley Captain"] = 9,
    Raider = 8, Mercenary = 8, ["Swan Pirate"] = 8, ["Factory Staff"] = 8,
    ["Marine Lieutenant"] = 8, ["Marine Captain"] = 9, Zombie = 8, Vampire = 8,
    ["Snow Trooper"] = 8, ["Winter Warrior"] = 9, ["Lab Subordinate"] = 8, ["Horned Warrior"] = 9,
    ["Magma Ninja"] = 8, ["Lava Pirate"] = 8, ["Ship Deckhand"] = 8, ["Ship Engineer"] = 8,
    ["Ship Steward"] = 8, ["Ship Officer"] = 8, ["Arctic Warrior"] = 8, ["Snow Lurker"] = 8,
    ["Sea Soldier"] = 8, ["Water Fighter"] = 8,
    ["Pirate Millionaire"] = 8, ["Pistol Billionaire"] = 8, ["Dragon Crew Warrior"] = 8,
    ["Marine Commodore"] = 8, ["Marine Rear Admiral"] = 8, ["Fishman Raider"] = 8, ["Fishman Captain"] = 8,
    ["Forest Pirate"] = 8, ["Mythological Pirate"] = 8, ["Jungle Pirate"] = 8, ["Musketeer Pirate"] = 8,
    ["Reborn Skeleton"] = 8, ["Living Zombie"] = 8, ["Posessed Mummy"] = 8, ["Peanut Scout"] = 8,
    ["Peanut President"] = 8, ["Ice Cream Chef"] = 8, ["Ice Cream Commander"] = 8, ["Baking Staff"] = 8,
    ["Head Baker"] = 8, ["Cocoa Warrior"] = 8, ["Chocolate Bar Battler"] = 8, ["Sweet Thief"] = 8,
    ["Candy Rebel"] = 8, ["Candy Pirate"] = 8, ["Snow Demon"] = 8, ["Isle Outlaw"] = 8, ["Island Boy"] = 8,
    ["Sun-kissed Warrior"] = 8, ["Isle Champion"] = 8, ["Serpent Hunter"] = 8, ["Skull Slayer"] = 8,
    ["Reef Bandit"] = 8, ["Coral Pirate"] = 8, ["Sea Chanter"] = 8, ["Ocean Prophet"] = 8, ["Grand Devotee"] = 8,
}

-- Spawn points (fallback when no living mob of that name is inside the scan).
Data.spawns = {
    ["Bandit"] = Vector3.new(-1160, 30, 1650),
    ["Monkey"] = Vector3.new(-1866.3, 29.9, 21.6),
    ["Gorilla"] = Vector3.new(-1266.6, 14.5, -462.0),
    ["Pirate"] = Vector3.new(-981.0, 30.4, 3966.8),
    ["Brute"] = Vector3.new(-1085.9, 28.1, 4342.7),
    ["Desert Bandit"] = Vector3.new(999.9, 7.6, 4490.3),
    ["Desert Officer"] = Vector3.new(1523.8, 15.3, 4095.4),
    ["Snow Bandit"] = Vector3.new(1519.5, 78.0, -1510.9),
    ["Snowman"] = Vector3.new(1121.5, 98.2, -1669.0),
    ["Chief Petty Officer"] = Vector3.new(-4763.7, 13.4, 4288.8),
    ["Vice Admiral"] = Vector3.new(-4740, 20, 4260),
    ["Sky Bandit"] = Vector3.new(-4973.7, 280.7, -1119.4),
    ["Dark Master"] = Vector3.new(-5283.2, 505.1, -221.0),
    ["Prisoner"] = Vector3.new(5278.6, 7.1, 391.6),
    ["Dangerous Prisoner"] = Vector3.new(5058.3, 9.1, 900.9),
    ["Toga Warrior"] = Vector3.new(-1973.1, 9.0, -2744.9),
    ["Gladiator"] = Vector3.new(-1161.9, 11.6, -3097.2),
    ["Military Soldier"] = Vector3.new(-5623.8, 17.0, 8314.1),
    ["Military Spy"] = Vector3.new(-5952.5, 76.9, 8742.4),
    ["Fishman Warrior"] = Vector3.new(60736.8, 23.8, 1396.3),
    ["Fishman Commando"] = Vector3.new(61808.1, 24.6, 1328.6),
    ["God's Guard"] = Vector3.new(-4082.9, 1087.3, -414.1),
    ["Shanda"] = Vector3.new(-6040.2, 5468.0, 1734.2),
    ["Royal Squad"] = Vector3.new(-6706.9, 5551.4, 1155.4),
    ["Royal Soldier"] = Vector3.new(-7138.5, 5541.1, 1050.8),
    ["Galley Pirate"] = Vector3.new(5430.4, 78.0, 3953.6),
    ["Galley Captain"] = Vector3.new(5409.5, 77.7, 4687.0),
    ["Raider"] = Vector3.new(-612.4, 40.0, 2557.4),
    ["Mercenary"] = Vector3.new(-1135.9, 72.9, 1248.3),
    ["Swan Pirate"] = Vector3.new(1067.0, 72.8, 1080.9),
    ["Factory Staff"] = Vector3.new(386.1, 72.8, 91.8),
    ["Marine Lieutenant"] = Vector3.new(-2583.9, 71.0, -3039.6),
    ["Marine Captain"] = Vector3.new(-2103.9, 73.0, -3259.3),
    ["Zombie"] = Vector3.new(-5615.0, 49.3, -938.5),
    ["Vampire"] = Vector3.new(-6132.4, 9.0, -1466.2),
    ["Snow Trooper"] = Vector3.new(484.3, 400.8, -5472.4),
    ["Winter Warrior"] = Vector3.new(1226.3, 428.8, -5216.0),
    ["Lab Subordinate"] = Vector3.new(-5998.3, 90.0, -4386.5),
    ["Horned Warrior"] = Vector3.new(-6540.0, 29.2, -5718.0),
    ["Magma Ninja"] = Vector3.new(-5711.4, 47.4, -5658.5),
    ["Lava Pirate"] = Vector3.new(-5111.3, 32.2, -5115.9),
    ["Ship Deckhand"] = Vector3.new(1157.3, 125.6, 32930.1),
    ["Ship Engineer"] = Vector3.new(834.8, 43.7, 32720.9),
    ["Ship Steward"] = Vector3.new(801.4, 125.8, 33505.2),
    ["Ship Officer"] = Vector3.new(694.5, 179.9, 33112.6),
    ["Arctic Warrior"] = Vector3.new(6271.3, 27.6, -6151.5),
    ["Snow Lurker"] = Vector3.new(5524.2, 27.6, -6583.8),
    ["Sea Soldier"] = Vector3.new(-2550.9, 28.5, -9840.0),
    ["Water Fighter"] = Vector3.new(-3331.7, 239.1, -10553.4),
    ["Pirate Millionaire"] = Vector3.new(-232.9, 57.0, 5757.8),
    ["Pistol Billionaire"] = Vector3.new(-54.8, 83.8, 5947.8),
    ["Dragon Crew Warrior"] = Vector3.new(7217.8, 56.6, -680.8),
    ["Marine Commodore"] = Vector3.new(2577.3, 75.6, -7739.9),
    ["Marine Rear Admiral"] = Vector3.new(3920.1, 146.2, -7175.2),
    ["Fishman Raider"] = Vector3.new(-10223.1, 332.6, -8482.5),
    ["Fishman Captain"] = Vector3.new(-10736.7, 331.8, -8807.6),
    ["Forest Pirate"] = Vector3.new(-13105.5, 332.2, -7705.8),
    ["Mythological Pirate"] = Vector3.new(-13221.0, 519.1, -6689.0),
    ["Jungle Pirate"] = Vector3.new(-12321.3, 331.4, -10669.3),
    ["Musketeer Pirate"] = Vector3.new(-13556.1, 391.4, -9735.9),
    ["Reborn Skeleton"] = Vector3.new(-8710.1, 141.0, 6112.9),
    ["Living Zombie"] = Vector3.new(-10170.9, 141.2, 6159.6),
    ["Posessed Mummy"] = Vector3.new(-9399.6, 12.2, 6118.8),
    ["Peanut Scout"] = Vector3.new(-1924.0, 37.3, -10199.7),
    ["Peanut President"] = Vector3.new(-1993.4, 37.2, -10682.9),
    ["Ice Cream Chef"] = Vector3.new(-502.4, 64.6, -10873.8),
    ["Ice Cream Commander"] = Vector3.new(-366.8, 64.7, -11094.4),
    ["Baking Staff"] = Vector3.new(-1774.1, 34.7, -12850.5),
    ["Head Baker"] = Vector3.new(-2389.2, 51.0, -13018.3),
    ["Cocoa Warrior"] = Vector3.new(-128.7, 26.2, -12249.8),
    ["Chocolate Bar Battler"] = Vector3.new(598.8, 25.6, -12395.1),
    ["Sweet Thief"] = Vector3.new(-77.6, 25.6, -12765.6),
    ["Candy Rebel"] = Vector3.new(166.8, 25.6, -13035.3),
    ["Candy Pirate"] = Vector3.new(-1226.8, 36.3, -14777.6),
    ["Snow Demon"] = Vector3.new(-936.2, 14.0, -14552.5),
    ["Isle Outlaw"] = Vector3.new(-16351.8, 23.5, -282.5),
    ["Island Boy"] = Vector3.new(-16736.2, 22.2, -131.7),
    ["Sun-kissed Warrior"] = Vector3.new(-16413.5, 56.7, 1054.4),
    ["Isle Champion"] = Vector3.new(-16735.7, 23.3, 1110.6),
    ["Serpent Hunter"] = Vector3.new(-16536.0, 106.9, 1347.1),
    ["Skull Slayer"] = Vector3.new(-16829.4, 193.2, 1753.4),
    ["Reef Bandit"] = Vector3.new(10899.9, -2145.2, 9279.3),
    ["Coral Pirate"] = Vector3.new(10703.7, -2087.3, 9255.4),
    ["Sea Chanter"] = Vector3.new(10680.1, -2056.7, 9933.9),
    ["Ocean Prophet"] = Vector3.new(11129.8, -2007.8, 10051.5),
    ["Grand Devotee"] = Vector3.new(9559.2, -1994.4, 9798.7),
}

-- All known mob names for the "specific mob" dropdown.
Data.mobList = {}
do
    local seen = {}
    for _, list in ipairs({ Data.sea1, Data.sea2, Data.sea3 }) do
        for _, q in ipairs(list) do
            if not seen[q.mob] then
                seen[q.mob] = true
                Data.mobList[#Data.mobList + 1] = q.mob
            end
        end
    end
    for name in pairs(Data.spawns) do
        if not seen[name] then
            seen[name] = true
            Data.mobList[#Data.mobList + 1] = name
        end
    end
    table.sort(Data.mobList)
end

Data.fruits = {
    "Barrier", "Blade", "Blizzard", "Bomb", "Buddha", "Chop", "Control", "Creation", "Dark",
    "Diamond", "Door", "Dough", "Dragon", "Eagle", "Falcon", "Flame", "Gas", "Ghost", "Gravity",
    "Ice", "Kilo", "Kitsune", "Leopard", "Light", "Lightning", "Love", "Magma", "Mammoth",
    "Mochi", "Pain", "Paw", "Phoenix", "Portal", "Quake", "Revive", "Rocket", "Rubber", "Rumble",
    "Sand", "Shadow", "Smoke", "Sound", "Spider", "Spike", "Spin", "Spirit", "Spring", "String",
    "T-Rex", "Venom", "Yeti",
}

function Data.listForSea(sea)
    if sea == "Sea2" then return Data.sea2 end
    if sea == "Sea3" then return Data.sea3 end
    return Data.sea1
end

--=====================================================================
-- Player data helpers (always pcall — LP.Data can be absent early)
--=====================================================================
local function dataValue(key)
    local ok, v = pcall(function()
        return LP.Data[key].Value
    end)
    if ok then return v end
    return nil
end

local function playerLevel()
    local lv = dataValue("Level")
    return (type(lv) == "number" and lv) or 1
end

local function playerBeli()
    local b = dataValue("Beli")
    return (type(b) == "number" and b) or 0
end

local function getCharacter()
    return LP.Character
end

local function getHRP()
    local ch = LP.Character
    return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function getHumanoid()
    local ch = LP.Character
    return ch and ch:FindFirstChildOfClass("Humanoid")
end

--=====================================================================
-- Remote access (cached, re-resolved on demand)
--=====================================================================
local Remotes = { CommF = nil, CommE = nil, RegisterAttack = nil, RegisterHit = nil }
local lastResolve = -math.huge

local function resolveRemotes(force)
    local now = os.clock()
    if not force and now - lastResolve < 2 and Remotes.CommF and Remotes.RegisterAttack
        and Remotes.RegisterHit then
        return Remotes
    end
    lastResolve = now
    local rf = RS:FindFirstChild("Remotes")
    if not rf then
        local okW, w = pcall(function() return RS:WaitForChild("Remotes", 2) end)
        if okW then rf = w end
    end
    if rf then
        if not Remotes.CommF then
            Remotes.CommF = rf:FindFirstChild("CommF_") or rf:WaitForChild("CommF_", 5)
        end
        if not Remotes.CommE then
            Remotes.CommE = rf:FindFirstChild("CommE") or rf:WaitForChild("CommE", 1)
        end
    end
    if not (Remotes.RegisterAttack and Remotes.RegisterHit) then
        local mods = RS:FindFirstChild("Modules") or RS:WaitForChild("Modules", 5)
        local net = mods and (mods:FindFirstChild("Net") or mods:WaitForChild("Net", 5))
        if net then
            Remotes.RegisterAttack = net:FindFirstChild("RE/RegisterAttack")
                or net:WaitForChild("RE/RegisterAttack", 5)
            Remotes.RegisterHit = net:FindFirstChild("RE/RegisterHit")
                or net:WaitForChild("RE/RegisterHit", 5)
        end
    end
    return Remotes
end

local function invoke(remote, ...)
    if not remote then return false, "missing remote" end
    local args = table.pack(...)
    local ok, res = pcall(function()
        return remote:InvokeServer(table.unpack(args, 1, args.n))
    end)
    local shown = {}
    for i = 1, args.n do shown[i] = tostring(args[i]) end
    Core.log(ok and "INFO" or "WARN", "invoke", table.concat(shown, ", "),
        "->", tostring(ok), tostring(res))
    return ok, res
end

--=====================================================================
-- Sea detection
--=====================================================================
local Sea = { current = "Sea1", lastCheck = -math.huge }

function Sea.refresh()
    local now = os.clock()
    if now - Sea.lastCheck < 3 then return Sea.current end
    Sea.lastCheck = now
    local ok, realm = pcall(function()
        local rs = game:GetService("ReplicatedStorage")
        local util = rs:FindFirstChild("Util")
        local mod = util and util:FindFirstChild("Realm")
        if not mod then return nil end
        local lib = require(mod)
        if type(lib) ~= "table" or type(lib.getCurrentSeaAsync) ~= "function" then return nil end
        return lib.getCurrentSeaAsync()
    end)
    if ok and (realm == "Sea1" or realm == "Sea2" or realm == "Sea3") then
        if realm ~= Sea.current then Core.log("INFO", "sea ->", realm) end
        Sea.current = realm
    end
    return Sea.current
end

function Sea.get()
    return Sea.current
end
--=====================================================================
-- Teleport by tween (never anchor, never raw CFrame snap)
--=====================================================================
local Teleport = { flying = nil, flyingHrp = nil, flyingConn = nil, touched = {} }

local function restoreCollisions()
    for part, was in pairs(Teleport.touched) do
        if part.Parent then pcall(function() part.CanCollide = was end) end
    end
    Teleport.touched = {}
end

local function clearFlightConn()
    if Teleport.flyingConn then
        local conn = Teleport.flyingConn
        Teleport.flyingConn = nil
        pcall(function() conn:Disconnect() end)
        Core.untrack(conn)
    end
end

function Teleport.cancel()
    if Teleport.flying then
        local tw = Teleport.flying
        Teleport.flying, Teleport.flyingHrp = nil, nil
        pcall(function() tw:Cancel() end)
    end
    clearFlightConn()
    restoreCollisions()
end

function Teleport.go(pos, speed)
    local ch = getCharacter()
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if not hrp then return nil, 0 end
    Teleport.cancel()
    local dist = (hrp.Position - pos).Magnitude
    local sp = math.clamp(speed or 200, 50, 300)
    local t = math.max(0.05, dist / sp)
    local tw = TweenService:Create(hrp, TweenInfo.new(t, Enum.EasingStyle.Linear),
        { CFrame = CFrame.new(pos) })
    Teleport.flying, Teleport.flyingHrp = tw, hrp
    for _, part in ipairs(ch:GetDescendants()) do
        if part:IsA("BasePart") and part.CanCollide then
            Teleport.touched[part] = part.CanCollide
            part.CanCollide = false
        end
    end
    local conn = tw.Completed:Connect(function()
        if Teleport.flying ~= tw then return end
        Teleport.flying, Teleport.flyingHrp = nil, nil
        clearFlightConn()
        restoreCollisions()
    end)
    Teleport.flyingConn = conn
    Core.track(conn)
    tw:Play()
    return tw, t
end

function Teleport.isFlying()
    return Teleport.flying ~= nil
end

Core.track(LP.CharacterRemoving:Connect(function() Teleport.cancel() end))
Core.track(LP.CharacterAdded:Connect(function() Teleport.cancel() end))
Core.onCleanup(function() Teleport.cancel() end)

Core.track(RunService.Heartbeat:Connect(function()
    if not (Teleport.flying and Teleport.flyingHrp and Teleport.flyingHrp.Parent) then return end
    local ch = getCharacter()
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if hrp == Teleport.flyingHrp then
        Teleport.flyingHrp.AssemblyLinearVelocity = Vector3.zero
    end
end))

--=====================================================================
-- Combat: hitId capture, attack remotes, weapon selection
--=====================================================================
local Combat = {}
local lastHitId, combo = nil, 0
local hooked, oldNamecall, hookDead = false, nil, false
local bootstrapping = false

local function isBlockingTool(tool)
    if not tool then return false end
    local tip = tostring(tool.ToolTip or "")
    local name = tostring(tool.Name or "")
    local orig = tostring(tool:GetAttribute("OriginalName") or "")
    return tip:find("Fishing") ~= nil or tip:find("Rod") ~= nil
        or name:find("Rod") ~= nil or name:find("Microchip") ~= nil
        or orig:find("Microchip") ~= nil
end

local function isFruitTool(tool)
    if not tool then return false end
    local orig = tool:GetAttribute("OriginalName")
    return (orig ~= nil and tostring(orig):find("-") ~= nil)
        or tostring(tool.ToolTip or "") == "Blox Fruit"
end

-- Returns "Melee"|"Sword"|"Gun"|"Fruit"|"Blocking"|"Other"
local function toolKind(tool)
    if not tool or not tool:IsA("Tool") then return nil end
    if isBlockingTool(tool) then return "Blocking" end
    if isFruitTool(tool) then return "Fruit" end
    local tip = tostring(tool.ToolTip or "")
    if tip == "Sword" or tip == "Gun" or tip == "Melee" then return tip end
    return "Other"
end

local Equip = { kind = "Melee", toolName = "Auto" }
local lastWarnKey, lastWarnAt = nil, -math.huge

local function warnOnce(key, msg)
    local now = os.clock()
    if lastWarnKey == key and now - lastWarnAt < 8 then return end
    lastWarnKey, lastWarnAt = key, now
    Core.log("WARN", msg)
end

local function unequipBlockingTools()
    local ch = getCharacter()
    local tool = ch and ch:FindFirstChildOfClass("Tool")
    if tool and isBlockingTool(tool) then
        local hum = ch:FindFirstChildOfClass("Humanoid")
        if hum then pcall(function() hum:UnequipTools() end) end
    end
end

local function toolSlots(ch)
    local slots = {}
    if ch then slots[#slots + 1] = ch end
    local bp = LP:FindFirstChild("Backpack")
    if bp then slots[#slots + 1] = bp end
    return slots
end

local function findTool(slots, kind, specific)
    if specific ~= "Auto" then
        for _, pool in ipairs(slots) do
            if pool then
                for _, t in ipairs(pool:GetChildren()) do
                    if t:IsA("Tool") and t.Name == specific and toolKind(t) == kind then
                        return t
                    end
                end
            end
        end
    end
    for _, pool in ipairs(slots) do
        if pool then
            for _, t in ipairs(pool:GetChildren()) do
                if t:IsA("Tool") and toolKind(t) == kind then return t end
            end
        end
    end
    return nil
end

-- Applies the selected farm item: Melee unequips everything (fists),
-- Sword/Gun/Fruit equip a matching tool. Yields briefly only when switching.
function Equip.apply()
    local ch = getCharacter()
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    if not (ch and hum) then return false end
    local kind = Equip.kind
    if kind == "Melee" then
        if ch:FindFirstChildOfClass("Tool") then
            pcall(function() hum:UnequipTools() end)
            task.wait(0.1)
        end
        return true
    end
    local slots = toolSlots(ch)
    local chosen = findTool(slots, kind, Equip.toolName)
    if not chosen then
        warnOnce(kind .. "|" .. Equip.toolName,
            ("nenhum item do tipo %s encontrado no inventario"):format(kind))
        return false
    end
    local current = ch:FindFirstChildOfClass("Tool")
    if current == chosen then return true end
    pcall(function() hum:UnequipTools() end)
    task.wait(0.12)
    if chosen.Parent then pcall(function() hum:EquipTool(chosen) end) end
    return true
end

-- Used by setupHitId: guarantees some usable (non-blocking) weapon before the handshake.
local function reequipWeapon()
    local ch = getCharacter()
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    if not (ch and hum) then return end
    local tool = ch:FindFirstChildOfClass("Tool")
    if tool and isBlockingTool(tool) then tool = nil end
    if not tool then
        local slots = toolSlots(ch)
        tool = findTool(slots, Equip.kind, Equip.toolName)
            or findTool(slots, "Sword", "Auto")
            or findTool(slots, "Gun", "Auto")
            or findTool(slots, "Fruit", "Auto")
    end
    if tool then
        local current = ch:FindFirstChildOfClass("Tool")
        if current ~= tool then
            pcall(function() hum:UnequipTools() end)
            task.wait(0.15)
            if tool.Parent then pcall(function() hum:EquipTool(tool) end) end
        end
    end
end

local function losClear(fromPos, targetPart)
    local ch = getCharacter()
    if not ch then return false end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { ch, targetPart.Parent }
    return workspace:Raycast(fromPos, targetPart.Position - fromPos, params) == nil
end

local function installHitCapture()
    if hooked then return true end
    if hookDead then return false end
    resolveRemotes()
    local hitRemote = Remotes.RegisterHit
    if not hitRemote then
        Core.log("WARN", "RegisterHit not found yet — hit capture pending")
        return false
    end
    if not (type(hookmetamethod) == "function"
        and type(newcclosure) == "function"
        and type(getnamecallmethod) == "function"
        and type(checkcaller) == "function") then
        hookDead = true
        Core.log("WARN", "hook API missing — hit capture disabled; handshake only")
        return false
    end
    local original
    local ok, err = pcall(function()
        original = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
            local method = getnamecallmethod()
            if not checkcaller() and method == "FireServer" and self == Remotes.RegisterHit then
                local a = table.pack(...)
                if a[4] ~= nil then
                    lastHitId = a[4]
                elseif a.n == 1 and type(a[1]) == "string" then
                    lastHitId = a[1]
                end
            end
            if type(original) == "function" then
                return original(self, ...)
            end
        end))
    end)
    if not ok then
        hookDead = true
        Core.log("WARN", "hookmetamethod failed — hit capture disabled: " .. tostring(err))
        return false
    end
    if type(original) ~= "function" then
        hookDead = true
        Core.log("WARN", "hookmetamethod returned " .. type(original)
            .. ", expected function — hit capture disabled (namecalls may be affected)")
        return false
    end
    oldNamecall, hooked = original, true
    return true
end

Core.onCleanup(function()
    if not hooked then return end
    if type(hookmetamethod) ~= "function" then
        Core.log("WARN", "hit capture restore skipped: hookmetamethod unavailable; saved namecall kept")
        return
    end
    local ok, err = pcall(hookmetamethod, game, "__namecall", oldNamecall)
    if ok then
        hooked, oldNamecall = false, nil
    else
        Core.log("WARN", "hit capture restore failed: " .. tostring(err) .. " — saved namecall kept")
    end
end)

function Combat.setupHitId()
    if bootstrapping then return end
    bootstrapping = true
    Core.spawn(function()
        local ok, err = pcall(function()
            resolveRemotes(true)
            installHitCapture()
            local ch = getCharacter()
            if not ch then ch = LP.CharacterAdded:Wait() end
            local hum = ch:FindFirstChildOfClass("Humanoid")
                or ch:WaitForChild("Humanoid", 5)
            if not hum then return end
            unequipBlockingTools()
            task.wait(0.1)
            reequipWeapon()
            task.wait(0.5)
            if lastHitId then return end
            -- remotes may have streamed in while we waited; resolve and retry the hook once more
            resolveRemotes(true)
            installHitCapture()
            if lastHitId then return end
            local hit = Remotes.RegisterHit
            if not hit then
                Core.log("WARN", "RegisterHit ausente — hitId indisponivel")
                return
            end
            local id = tostring(LP.UserId):sub(2, 4)
                .. tostring(os.clock()):gsub("%D", ""):sub(1, 5)
            local sent, sendErr = pcall(function() hit:FireServer(id) end)
            if sent then
                lastHitId = id
                Core.log("INFO", "hitId bootstrapped")
            else
                Core.log("WARN", "hitId handshake failed: " .. tostring(sendErr))
            end
        end)
        if not ok then Core.log("WARN", "setupHitId failed: " .. tostring(err)) end
        bootstrapping = false
    end)
end

Core.track(LP.CharacterAdded:Connect(function()
    lastHitId = nil
    task.wait(0.5)
    Combat.setupHitId()
end))

function Combat.attack(target)
    if not (target and target:IsA("Model")) then return false, "alvo invalido" end
    if not lastHitId then
        Combat.setupHitId()
        return false, "hitId pendente"
    end
    resolveRemotes()
    local atk, hit = Remotes.RegisterAttack, Remotes.RegisterHit
    if not (atk and hit) then return false, "remotes ausentes" end
    local part = target:FindFirstChild("HumanoidRootPart") or target.PrimaryPart
    if not part then return false, "alvo sem parte" end
    local ch = getCharacter()
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if not hrp then return false, "sem personagem" end
    if not losClear(hrp.Position, part) then return false, "los" end
    unequipBlockingTools()
    combo = (combo % 4) + 1
    local ok, err = pcall(function()
        atk:FireServer(0.4, combo)
        hit:FireServer(part, {}, nil, lastHitId)
    end)
    if not ok then
        Core.log("WARN", "attack remotes failed: " .. tostring(err))
        return false, "falha no remote"
    end
    return true
end

function Combat.hasHitId()
    return lastHitId ~= nil
end

Combat.isBlockingTool = isBlockingTool
Combat.isFruitTool = isFruitTool
Combat.toolKind = toolKind
Combat.unequipBlockingTools = unequipBlockingTools
Combat.reequipWeapon = reequipWeapon
Combat.Equip = Equip
Combat.init = function()
    resolveRemotes()
    Combat.setupHitId()
end
--=====================================================================
-- GUI library (instances only; works with or without gethui/protectgui)
--=====================================================================
local UI = { tabs = {}, controls = {}, pages = {}, gui = nil }

local C = {
    bg     = Color3.fromRGB(18, 18, 22),
    side   = Color3.fromRGB(25, 25, 31),
    panel  = Color3.fromRGB(35, 35, 43),
    row    = Color3.fromRGB(29, 29, 36),
    line   = Color3.fromRGB(54, 54, 66),
    accent = Color3.fromRGB(235, 64, 82),
    text   = Color3.fromRGB(238, 238, 242),
    dim    = Color3.fromRGB(150, 150, 162),
    good   = Color3.fromRGB(96, 214, 130),
    warn   = Color3.fromRGB(240, 190, 80),
}

local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props or {}) do o[k] = v end
    if parent then o.Parent = parent end
    return o
end

local function corner(o, r)
    return new("UICorner", { CornerRadius = UDim.new(0, r or 6) }, o)
end

local function stroke(o, color, thickness)
    return new("UIStroke", {
        Color = color or C.line, Thickness = thickness or 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, o)
end

UI.C = C

local function guiParent()
    local parent
    if type(gethui) == "function" then
        local ok, hidden = pcall(gethui)
        if ok and typeof(hidden) == "Instance" then parent = hidden end
    end
    return parent or LP:WaitForChild("PlayerGui")
end

function UI.build()
    -- Re-running the script must not duplicate the window.
    for _, container in ipairs({ guiParent(), game:GetService("CoreGui"), LP:FindFirstChild("PlayerGui") }) do
        local old = container and container:FindFirstChild("BloxFruitsAutoFarm")
        if old then pcall(function() old:Destroy() end) end
    end

    local gui = new("ScreenGui", {
        Name = "BloxFruitsAutoFarm", ResetOnSpawn = false, IgnoreGuiInset = true,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 999,
    }, guiParent())
    UI.gui = gui
    if type(protectgui) == "function" then pcall(protectgui, gui) end
    Core.onCleanup(function()
        if UI.gui then pcall(function() UI.gui:Destroy() end) end
        UI.gui = nil
    end)

    local root = new("Frame", {
        Name = "Root", Size = UDim2.fromOffset(640, 440),
        Position = UDim2.new(0.5, 0, 0.5, 0), AnchorPoint = Vector2.new(0.5, 0.5),
        BackgroundColor3 = C.bg, BorderSizePixel = 0, ClipsDescendants = true,
    }, gui)
    corner(root, 12)
    stroke(root, C.line, 1)
    UI.root = root

    -- Header
    local header = new("Frame", {
        Name = "Header", Size = UDim2.new(1, 0, 0, 50), BackgroundColor3 = C.side,
        BorderSizePixel = 0, Active = true,
    }, root)
    corner(header, 12)
    new("Frame", { Size = UDim2.new(1, 0, 0, 14), Position = UDim2.new(0, 0, 1, -14),
        BackgroundColor3 = C.side, BorderSizePixel = 0 }, header)
    local dot = new("Frame", { Size = UDim2.fromOffset(10, 10), Position = UDim2.fromOffset(16, 20),
        BackgroundColor3 = C.accent, BorderSizePixel = 0 }, header)
    corner(dot, 5)
    new("TextLabel", {
        Text = "NYX FARM", Font = Enum.Font.GothamBlack, TextSize = 17, TextColor3 = C.text,
        TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
        Size = UDim2.fromOffset(140, 20), Position = UDim2.fromOffset(34, 9),
    }, header)
    new("TextLabel", {
        Text = "Blox Fruits · v" .. VERSION, Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = C.dim,
        TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
        Size = UDim2.fromOffset(240, 14), Position = UDim2.fromOffset(34, 28),
    }, header)
    local headerStatus = new("TextLabel", {
        Name = "Status", Text = "pronto", Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = C.dim,
        TextXAlignment = Enum.TextXAlignment.Right, BackgroundTransparency = 1, TextTruncate = Enum.TextTruncate.AtEnd,
        Size = UDim2.new(1, -220, 0, 20), Position = UDim2.new(0, 150, 0, 15),
    }, header)
    UI.headerStatus = headerStatus

    local function headerBtn(txt, x, color, cb)
        local b = new("TextButton", {
            Text = txt, Font = Enum.Font.GothamBold, TextSize = 16, TextColor3 = color,
            BackgroundColor3 = C.panel, BorderSizePixel = 0, AutoButtonColor = true,
            Size = UDim2.fromOffset(26, 26), Position = UDim2.new(1, x, 0.5, -13),
        }, header)
        corner(b, 7)
        b.MouseButton1Click:Connect(cb)
        return b
    end
    local minBtn = headerBtn("–", -66, C.text, function() end)
    local closeBtn = headerBtn("×", -34, C.warn, function() Core.unload() end)

    -- Floating button to restore a minimized window
    local floatBtn = new("TextButton", {
        Name = "FloatBtn", Text = "BF", Font = Enum.Font.GothamBlack, TextSize = 15,
        TextColor3 = C.text, BackgroundColor3 = C.accent, BorderSizePixel = 0,
        Size = UDim2.fromOffset(46, 46), Position = UDim2.fromOffset(14, 14),
        Visible = false, AutoButtonColor = true,
    }, gui)
    corner(floatBtn, 23)

    -- Body
    local body = new("Frame", {
        Name = "Body", Size = UDim2.new(1, 0, 1, -72), Position = UDim2.fromOffset(0, 50),
        BackgroundTransparency = 1,
    }, root)
    UI.body = body

    local side = new("Frame", {
        Name = "Side", Size = UDim2.new(0, 156, 1, 0), BackgroundColor3 = C.side, BorderSizePixel = 0,
    }, body)
    local tabList = new("ScrollingFrame", {
        Name = "Tabs", BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 2,
        Size = UDim2.new(1, 0, 1, 0), CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, side)
    new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, tabList)
    new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8),
        PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }, tabList)
    UI._tabList = tabList

    local content = new("Frame", {
        Name = "Content", Size = UDim2.new(1, -156, 1, 0), Position = UDim2.fromOffset(156, 0),
        BackgroundTransparency = 1,
    }, body)
    UI._content = content

    -- Status bar
    local statusBar = new("Frame", {
        Name = "StatusBar", Size = UDim2.new(1, 0, 0, 22), Position = UDim2.new(0, 0, 1, -22),
        BackgroundColor3 = C.side, BorderSizePixel = 0,
    }, root)
    local statusLbl = new("TextLabel", {
        Name = "StatusText", Text = "Iniciando...", Font = Enum.Font.Gotham, TextSize = 11,
        TextColor3 = C.dim, TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
        Size = UDim2.new(1, -16, 1, 0), Position = UDim2.fromOffset(8, 0), TextTruncate = Enum.TextTruncate.AtEnd,
    }, statusBar)
    UI.statusLbl = statusLbl

    -- Toast host
    local toastHost = new("Frame", {
        Name = "Toasts", BackgroundTransparency = 1, Size = UDim2.new(1, -24, 0, 140),
        Position = UDim2.new(0, 12, 0, 58), ZIndex = 100,
    }, gui)
    new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, toastHost)
    UI._toastHost = toastHost

    -- Popup host for dropdown lists (overlay; positioned in root coordinates)
    UI._popup = new("Frame", {
        Name = "Popup", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1),
        ZIndex = 80, Visible = false,
    }, gui)

    -- Dragging the header (ignores clicks that land on the header buttons)
    local dragging, dragStart, startPos = false, nil, nil
    Core.track(header.InputBegan:Connect(function(input)
        if input.UserInputType ~= Enum.UserInputType.MouseButton1
            and input.UserInputType ~= Enum.UserInputType.Touch then return end
        local target = input.Target
        if target and (target:IsA("TextButton")
            or (target.Parent and target.Parent:IsA("TextButton"))) then return end
        dragging, dragStart, startPos = true, input.Position, root.Position
    end))
    Core.track(UserInputService.InputChanged:Connect(function(input)
        if not dragging then return end
        if input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch then
            local d = input.Position - dragStart
            root.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X,
                startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end))
    Core.track(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))

    -- Minimize / restore
    local minimized = false
    Core.track(minBtn.MouseButton1Click:Connect(function()
        minimized = not minimized
        root.Visible = not minimized
        floatBtn.Visible = minimized
    end))
    Core.track(floatBtn.MouseButton1Click:Connect(function()
        minimized = false
        root.Visible = true
        floatBtn.Visible = false
    end))

    -- RightShift hides/shows the whole UI
    Core.track(UserInputService.InputBegan:Connect(function(input, gpe)
        if gpe then return end
        if input.KeyCode == Enum.KeyCode.RightShift then
            gui.Enabled = not gui.Enabled
        end
    end))

    return UI
end

--=====================================================================
-- Tabs and layout
--=====================================================================
local orderCounter = 0
local function nextOrder()
    orderCounter = orderCounter + 1
    return orderCounter
end

function UI.addTab(name, desc)
    local btn = new("TextButton", {
        Name = "Tab_" .. name, Text = "", AutoButtonColor = false, BackgroundColor3 = C.side,
        BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 40), LayoutOrder = nextOrder(),
    }, UI._tabList)
    corner(btn, 8)
    local title = new("TextLabel", {
        Name = "Title", Text = name, Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = C.text,
        TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
        Size = UDim2.new(1, -16, 0, 18), Position = UDim2.fromOffset(10, 4),
    }, btn)
    new("TextLabel", {
        Name = "Desc", Text = desc or "", Font = Enum.Font.Gotham, TextSize = 10, TextColor3 = C.dim,
        TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Size = UDim2.new(1, -16, 0, 13), Position = UDim2.fromOffset(10, 22),
    }, btn)
    local accent = new("Frame", {
        Name = "Accent", Size = UDim2.new(0, 3, 0, 22), Position = UDim2.new(0, 0, 0.5, -11),
        BackgroundColor3 = C.accent, BorderSizePixel = 0, Visible = false,
    }, btn)
    corner(accent, 2)

    local page = new("ScrollingFrame", {
        Name = "Page_" .. name, Visible = false, BackgroundTransparency = 1, BorderSizePixel = 0,
        Size = UDim2.fromScale(1, 1), CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 3,
        ScrollBarImageColor3 = C.line,
    }, UI._content)
    new("UIListLayout", { Padding = UDim.new(0, 0), SortOrder = Enum.SortOrder.LayoutOrder }, page)
    new("UIPadding", {
        PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 14),
        PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 10),
    }, page)

    UI.tabs[name] = { button = btn, page = page, title = title, accent = accent }
    UI.pages[name] = page
    btn.MouseButton1Click:Connect(function() UI.select(name) end)
    if not UI.current then UI.select(name) end
    return page
end

function UI.page(name)
    local t = UI.tabs[name]
    return t and t.page
end

function UI.select(name)
    for n, t in pairs(UI.tabs) do
        local on = (n == name)
        t.page.Visible = on
        t.button.BackgroundColor3 = on and C.panel or C.side
        t.title.TextColor3 = on and C.accent or C.text
        t.accent.Visible = on
    end
    UI.current = name
    UI.closePopup()
end

function UI.closePopup()
    if UI._popup then
        UI._popup.Visible = false
        UI._openList = nil
        for _, child in ipairs(UI._popup:GetChildren()) do
            if child:IsA("Frame") or child:IsA("ScrollingFrame") then child:Destroy() end
        end
    end
end

--=====================================================================
-- Widgets
--=====================================================================
local function row(page, height, title, desc)
    local f = new("Frame", {
        Name = "Row_" .. title, BackgroundColor3 = C.row, BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, height), LayoutOrder = nextOrder(),
    }, page)
    corner(f, 8)
    new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 4), LayoutOrder = nextOrder() }, page)
    local ty = desc and 8 or (height / 2 - 9)
    new("TextLabel", {
        Name = "Title", Text = title, Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = C.text,
        TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
        Size = UDim2.new(1, -190, 0, 18), Position = UDim2.fromOffset(12, ty),
    }, f)
    if desc then
        new("TextLabel", {
            Name = "Desc", Text = desc, Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = C.dim,
            TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
            TextTruncate = Enum.TextTruncate.AtEnd, TextWrapped = false,
            Size = UDim2.new(1, -190, 0, 15), Position = UDim2.fromOffset(12, 27),
        }, f)
    end
    return f
end

function UI.section(page, title)
    local f = new("Frame", {
        Name = "Section_" .. title, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 26),
        LayoutOrder = nextOrder(),
    }, page)
    new("TextLabel", {
        Text = title, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = C.dim,
        TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 1, -4), Position = UDim2.fromOffset(2, 6),
    }, f)
    return f
end

function UI.status(text)
    if UI.statusLbl then UI.statusLbl.Text = tostring(text) end
end

function UI.header(text)
    if UI.headerStatus then UI.headerStatus.Text = tostring(text) end
end

function UI.notify(text)
    if not UI.gui or not UI._toastHost then return end
    local host = UI._toastHost
    local t = new("TextLabel", {
        Text = "  " .. tostring(text), Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = C.text,
        TextXAlignment = Enum.TextXAlignment.Left, BackgroundColor3 = C.panel, BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 26), TextTruncate = Enum.TextTruncate.AtEnd, LayoutOrder = -1,
    }, host)
    corner(t, 6)
    stroke(t, C.line, 1)
    -- newest on top; keep at most 4 toasts alive
    local kids = host:GetChildren()
    if #kids > 4 then
        for i = 1, #kids - 4 do
            if kids[i]:IsA("TextLabel") then pcall(function() kids[i]:Destroy() end) end
        end
    end
    task.delay(3.2, function()
        if t and t.Parent then pcall(function() t:Destroy() end) end
    end)
    return t
end

local function bindControl(key, api)
    if key and key ~= "" then
        Config.controls[key] = api
    end
end

function UI.button(page, title, desc, cb)
    local f = row(page, 44, title, desc)
    local hit = new("TextButton", {
        Text = "", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), ZIndex = 5,
    }, f)
    new("TextLabel", {
        Text = "›", Font = Enum.Font.GothamBold, TextSize = 20, TextColor3 = C.dim,
        BackgroundTransparency = 1, Size = UDim2.fromOffset(18, 44), Position = UDim2.new(1, -26, 0, 0),
    }, f)
    hit.MouseButton1Click:Connect(function()
        if cb then pcall(cb) end
    end)
    return hit
end

function UI.toggle(page, key, title, desc, default, cb)
    local f = row(page, 50, title, desc)
    local track = new("TextButton", {
        Text = "", AutoButtonColor = false, BackgroundColor3 = C.panel, BorderSizePixel = 0,
        Size = UDim2.fromOffset(42, 22), Position = UDim2.new(1, -54, 0.5, -11),
    }, f)
    corner(track, 11)
    local dot = new("Frame", {
        BackgroundColor3 = C.dim, BorderSizePixel = 0, Size = UDim2.fromOffset(16, 16),
        Position = UDim2.fromOffset(3, 3),
    }, track)
    corner(dot, 8)

    local api = {}
    local state = false
    function api.Set(v, silent)
        state = v and true or false
        dot.Position = state and UDim2.new(1, -19, 0, 3) or UDim2.fromOffset(3, 3)
        dot.BackgroundColor3 = state and Color3.new(1, 1, 1) or C.dim
        track.BackgroundColor3 = state and C.accent or C.panel
        if key then Config.set(key, state) end
        if not silent and cb then pcall(cb, state) end
    end
    function api.Get() return state end
    track.MouseButton1Click:Connect(function() api.Set(not state) end)
    bindControl(key, api)
    local initial = default
    if key and Config.data[key] ~= nil then initial = Config.data[key] end
    -- silent: build-time init must not fire module callbacks (e.g. turning Haki off on load)
    api.Set(initial and true or false, true)
    return api
end

function UI.slider(page, key, title, desc, min, max, default, step, cb)
    local f = row(page, 62, title, desc)
    local val = new("TextLabel", {
        Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = C.accent,
        TextXAlignment = Enum.TextXAlignment.Right, BackgroundTransparency = 1,
        Size = UDim2.fromOffset(70, 18), Position = UDim2.new(1, -82, 0, 8),
    }, f)
    local track = new("Frame", {
        BackgroundColor3 = C.panel, BorderSizePixel = 0,
        Size = UDim2.new(1, -24, 0, 6), Position = UDim2.new(0, 12, 1, -14),
    }, f)
    corner(track, 3)
    local fill = new("Frame", { BackgroundColor3 = C.accent, BorderSizePixel = 0, Size = UDim2.new(0, 0, 1, 0) }, track)
    corner(fill, 3)

    local api = {}
    local value = min
    local stepSize = (type(step) == "number" and step > 0) and step or 1
    local dec = 0
    if stepSize < 1 then
        local s = ("%.4f"):format(stepSize):gsub("0+$", "")
        local frac = s:match("%.(%d+)$")
        dec = frac and #frac or 0
    end
    local function fmt(v)
        if dec == 0 then return tostring(math.floor(v + 0.5)) end
        return ("%." .. dec .. "f"):format(v)
    end
    function api.Set(v, silent)
        local n = tonumber(v) or default or min
        n = math.clamp(n, min, max)
        local steps = math.floor((n - min) / stepSize + 0.5)
        value = math.clamp(min + steps * stepSize, min, max)
        local a = (max > min) and (value - min) / (max - min) or 0
        fill.Size = UDim2.new(a, 0, 1, 0)
        val.Text = fmt(value)
        if key then Config.set(key, value) end
        if not silent and cb then pcall(cb, value) end
    end
    function api.Get() return value end
    local dragging = false
    local function setFromX(x)
        local ap = track.AbsolutePosition
        local as = track.AbsoluteSize
        if as.X <= 0 then return end
        local a = math.clamp((x - ap.X) / as.X, 0, 1)
        api.Set(min + a * (max - min))
    end
    -- full-row invisible button so the 6px track is easy to grab on desktop and touch
    local hit = new("TextButton", {
        Text = "", BackgroundTransparency = 1, AutoButtonColor = false, ZIndex = 3,
        Size = UDim2.new(1, 0, 1, 0),
    }, f)
    Core.track(hit.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            setFromX(input.Position.X)
        end
    end))
    Core.track(UserInputService.InputChanged:Connect(function(input)
        if not dragging then return end
        if input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch then
            setFromX(input.Position.X)
        end
    end))
    Core.track(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))
    bindControl(key, api)
    local initial = default
    if key and Config.data[key] ~= nil then initial = Config.data[key] end
    api.Set(initial)
    return api
end

function UI.dropdown(page, key, title, desc, options, default, cb)
    local f = row(page, 50, title, desc)
    local btn = new("TextButton", {
        Text = "", Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = C.text,
        TextXAlignment = Enum.TextXAlignment.Right, BackgroundColor3 = C.panel, BorderSizePixel = 0,
        AutoButtonColor = true, Size = UDim2.fromOffset(168, 30), Position = UDim2.new(1, -178, 0.5, -15),
    }, f)
    corner(btn, 6)

    local api = { options = {} }
    local current = nil
    local function closeList()
        if UI._openList then
            local fn = UI._openList
            UI._openList = nil
            pcall(fn)
        end
    end
    local function showList()
        closeList()
        local popup = UI._popup
        if not popup then return end
        for _, ch in ipairs(popup:GetChildren()) do
            if ch:IsA("Frame") or ch:IsA("ScrollingFrame") then ch:Destroy() end
        end
        local itemH = 26
        local count = math.max(#api.options, 1)
        local listH = math.min(count, 7) * itemH
        local list = new("ScrollingFrame", {
            BackgroundColor3 = C.panel, BorderSizePixel = 0, ZIndex = 85,
            Size = UDim2.fromOffset(190, listH),
            CanvasSize = UDim2.new(0, 0, 0, count * itemH),
            ScrollBarThickness = 3, ScrollBarImageColor3 = C.line,
        }, popup)
        corner(list, 6)
        stroke(list, C.line, 1)
        local absBtn = btn.AbsolutePosition
        local absSize = btn.AbsoluteSize
        local popupAbs = popup.AbsolutePosition
        local rootAbs = UI.root.AbsolutePosition
        local rootSize = UI.root.AbsoluteSize
        -- anchor the list inside the root so it follows the window if dragged, then convert to popup (screen) coords
        local rx = math.clamp(absBtn.X - rootAbs.X - 22, 4, math.max(4, rootSize.X - 194))
        local ry = math.clamp(absBtn.Y - rootAbs.Y + absSize.Y + 2, 4, math.max(4, rootSize.Y - listH - 4))
        list.Position = UDim2.fromOffset(rootAbs.X - popupAbs.X + rx, rootAbs.Y - popupAbs.Y + ry)
        popup.Visible = true
        new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }, list)
        for i, opt in ipairs(api.options) do
            local o = new("TextButton", {
                Text = tostring(opt), Font = Enum.Font.Gotham, TextSize = 12,
                TextColor3 = (opt == current) and C.accent or C.text,
                TextXAlignment = Enum.TextXAlignment.Left, BackgroundColor3 = C.panel,
                BorderSizePixel = 0, AutoButtonColor = true, LayoutOrder = i,
                Size = UDim2.new(1, 0, 0, itemH),
            }, list)
            new("UIPadding", { PaddingLeft = UDim.new(0, 10) }, o)
            o.MouseButton1Click:Connect(function()
                closeList()
                api.Set(opt)
            end)
        end
        UI._openList = function()
            if list and list.Parent then list:Destroy() end
            popup.Visible = false
        end
    end

    function api.Set(v, silent)
        if #api.options > 0 and not table.find(api.options, v) then
            v = api.options[1]
        end
        current = v
        btn.Text = tostring(v or "-") .. "  ▾"
        if key then Config.set(key, current) end
        if not silent and cb then pcall(cb, current) end
    end
    function api.Get() return current end
    function api.setOptions(opts, keepCurrent)
        local list = {}
        for _, o in ipairs(opts or {}) do
            if tostring(o) ~= "" then list[#list + 1] = tostring(o) end
        end
        if #list == 0 then list = { "-" } end
        api.options = list
        if keepCurrent and current and table.find(list, current) then
            api.Set(current, true)
        else
            api.Set(list[1], true)
            if cb then pcall(cb, current) end
        end
    end
    btn.MouseButton1Click:Connect(function()
        if UI._openList then
            closeList()
        else
            showList()
        end
    end)
    bindControl(key, api)

    local opts = {}
    for _, o in ipairs(options or {}) do opts[#opts + 1] = o end
    if #opts == 0 then opts = { "-" } end
    api.options = opts
    local initial = default
    if key and Config.data[key] ~= nil then initial = Config.data[key] end
    if initial and table.find(opts, initial) then
        api.Set(initial)
    else
        api.Set(opts[1])
    end
    return api
end

function UI.stat(page, label)
    local f = new("Frame", {
        BackgroundColor3 = C.row, BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 30),
        LayoutOrder = nextOrder(),
    }, page)
    corner(f, 6)
    new("TextLabel", {
        Text = label, Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = C.dim,
        TextXAlignment = Enum.TextXAlignment.Left, BackgroundTransparency = 1,
        Size = UDim2.new(0.45, -12, 1, 0), Position = UDim2.fromOffset(12, 0),
    }, f)
    local v = new("TextLabel", {
        Text = "-", Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = C.text,
        TextXAlignment = Enum.TextXAlignment.Right, BackgroundTransparency = 1,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Size = UDim2.new(0.55, -12, 1, 0), Position = UDim2.new(0.45, 0, 0, 0),
    }, f)
    new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 4), LayoutOrder = nextOrder() }, page)
    return v
end

function UI.output(page)
    local f = new("Frame", {
        BackgroundColor3 = C.side, BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 230),
        LayoutOrder = nextOrder(),
    }, page)
    corner(f, 6)
    local lbl = new("TextLabel", {
        Text = "", Font = Enum.Font.Code, TextSize = 10, TextColor3 = C.text,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
        TextWrapped = true, BackgroundTransparency = 1,
        Size = UDim2.new(1, -12, 1, -12), Position = UDim2.fromOffset(6, 6),
    }, f)
    return lbl
end
--=====================================================================
-- Farm module: nearest mob / specific mob / best available quest
--=====================================================================
local Farm = { on = false, gen = 0 }
local QS = { key = nil, started = false, retryAt = nil, prev = nil, kills = 0, need = 8 }

local WEAPON_KINDS = {
    ["Melee (Soco)"] = "Melee",
    ["Sword (Espada)"] = "Sword",
    ["Gun (Arma)"] = "Gun",
    ["Fruit (Fruta)"] = "Fruit",
}

local MODE_NEAREST = "Mob mais proximo"
local MODE_MOB = "Mob especifico"
local MODE_QUEST = "Quest (maior disponivel)"

local function enemiesFolder()
    return workspace:FindFirstChild("Enemies")
end

local function aliveMobs(mobName)
    local folder = enemiesFolder()
    local list = {}
    if not folder then return list end
    for _, e in ipairs(folder:GetChildren()) do
        if e:IsA("Model") and (mobName == nil or e.Name:lower() == mobName:lower()) then
            local hum = e:FindFirstChildOfClass("Humanoid")
            if hum and hum.Health > 0 then list[#list + 1] = e end
        end
    end
    return list
end

local function nearestMob(mobName, maxDist)
    local hrp = getHRP()
    local folder = enemiesFolder()
    if not (hrp and folder) then return nil, nil, math.huge end
    local best, bestPart, bestD = nil, nil, maxDist or 1e9
    for _, e in ipairs(folder:GetChildren()) do
        if e:IsA("Model") and (mobName == nil or e.Name:lower() == mobName:lower()) then
            local hum = e:FindFirstChildOfClass("Humanoid")
            local part = e:FindFirstChild("HumanoidRootPart") or e.PrimaryPart
            if hum and hum.Health > 0 and part then
                local d = (part.Position - hrp.Position).Magnitude
                if d < bestD then best, bestPart, bestD = e, part, d end
            end
        end
    end
    return best, bestPart, bestD
end

function Farm.snapshot(mobName)
    local set = {}
    for _, e in ipairs(aliveMobs(mobName)) do set[e] = true end
    return set
end

local function resetQuest()
    QS.key, QS.started, QS.retryAt, QS.prev, QS.kills = nil, false, nil, nil, 0
end

local function bestQuestForLevel(sea, level)
    local list = Data.listForSea(sea)
    local best = list[1]
    for _, q in ipairs(list) do
        if q.level <= level then best = q end
    end
    return best
end

local function poolStatus()
    local sea = Sea.refresh()
    local q = bestQuestForLevel(sea, playerLevel())
    return sea, q
end

local function doEquipAndAttack(target, part, range, hover)
    local hrp = getHRP()
    if not hrp then return "aguardando personagem" end
    local delta = part.Position - hrp.Position
    local horiz = Vector3.new(delta.X, 0, delta.Z).Magnitude
    local vert = math.abs(delta.Y)
    -- hovering puts us `hover` above the mob: count vertical offset separately so a high
    -- hoverHeight with a small attackRange never loops "viajando" forever
    local inRange = horiz <= range and vert <= math.max(hover + 4, 12)
    local kindLabel = Config.get("weaponType")
    Equip.kind = WEAPON_KINDS[kindLabel] or "Melee"
    Equip.toolName = Config.get("weaponTool")
    if not inRange then
        if not Teleport.isFlying() then
            Teleport.go(part.Position + Vector3.new(0, hover, 0), Config.get("flySpeed"))
        end
        return "viajando"
    end
    if not Equip.apply() then
        return "sem item: " .. kindLabel
    end
    if not Combat.hasHitId() then
        Combat.setupHitId()
        return "aguardando hitId"
    end
    local ok, reason = Combat.attack(target)
    if ok then return "atacando" end
    if reason == "los" and not Teleport.isFlying() then
        -- sem linha de visao: chega mais perto/por cima e tenta de novo
        Teleport.go(part.Position + Vector3.new(0, math.max(hover, 4), 0), Config.get("flySpeed"))
        return "reposicionando (sem visao)"
    end
    return "ataque falhou: " .. tostring(reason)
end

local function stepNearest(range, hover)
    local target, part = nearestMob(nil)
    if not (target and part) then
        return "nenhum mob por perto"
    end
    local state = doEquipAndAttack(target, part, range, hover)
    return state .. " | " .. target.Name
end

local function stepSpecific(range, hover)
    local mob = Config.get("specificMob")
    if type(mob) ~= "string" or mob == "" then return "escolha um mob" end
    local target, part = nearestMob(mob)
    if target and part then
        local state = doEquipAndAttack(target, part, range, hover)
        return state .. " | " .. mob
    end
    local spot = Data.spawns[mob]
    local hrp = getHRP()
    if spot and hrp then
        if (spot - hrp.Position).Magnitude > 30 and not Teleport.isFlying() then
            Teleport.go(spot + Vector3.new(0, hover, 0), Config.get("flySpeed"))
        end
        return "procurando " .. mob .. " (spawn)"
    end
    return "mob " .. mob .. " nao encontrado"
end

local function stepQuest(range, hover)
    local sea = Sea.refresh()
    local level = playerLevel()
    local q = bestQuestForLevel(sea, level)
    if not q then return "sem quest para o seu nivel" end
    local need = Data.kills[q.mob]
    if type(need) ~= "number" or need <= 0 then need = 8 end
    local key = q.id .. "#" .. q.tier
    local now = os.clock()

    if QS.key ~= key then
        QS.key, QS.started, QS.retryAt, QS.prev, QS.kills, QS.need = key, false, nil, nil, 0, need
    end
    QS.need = need

    if not QS.started then
        if QS.retryAt and now < QS.retryAt then
            return ("aguardando quest %s"):format(q.mob)
        end
        local CommF = resolveRemotes().CommF
        if not CommF then
            QS.retryAt = now + 3
            return "CommF_ ausente"
        end
        local ok, res = invoke(CommF, "StartQuest", q.id, q.tier)
        if not ok or res == false then
            QS.retryAt = now + 3
            return ("StartQuest falhou (%s %s)"):format(q.id, tostring(q.tier))
        end
        QS.started, QS.retryAt = true, nil
        QS.kills, QS.prev = 0, Farm.snapshot(q.mob)
        return ("quest %s 0/%d"):format(q.mob, need)
    end

    local current = Farm.snapshot(q.mob)
    for e in pairs(QS.prev or {}) do
        if not current[e] then QS.kills = QS.kills + 1 end
    end
    QS.prev = current
    if QS.kills >= need then
        QS.started, QS.prev, QS.kills = false, nil, 0
        return ("quest %s concluida (%d/%d)"):format(q.mob, need, need)
    end

    local target, part = nearestMob(q.mob)
    if target and part then
        local state = doEquipAndAttack(target, part, range, hover)
        return ("%s | %s %d/%d"):format(state, q.mob, QS.kills, need)
    end
    local spot = Data.spawns[q.mob]
    local hrp = getHRP()
    if spot and hrp then
        if (spot - hrp.Position).Magnitude > 30 and not Teleport.isFlying() then
            Teleport.go(spot + Vector3.new(0, hover, 0), Config.get("flySpeed"))
        end
        return ("%s %d/%d | indo ao spawn"):format(q.mob, QS.kills, need)
    end
    return ("%s %d/%d | sem mobs"):format(q.mob, QS.kills, need)
end

function Farm.step()
    if not getHRP() then return "aguardando personagem" end
    local range = math.clamp(Config.get("attackRange"), 8, 60)
    local hover = math.clamp(Config.get("hoverHeight"), 0, 30)
    local mode = Config.get("farmMode")
    if mode == MODE_NEAREST then
        return stepNearest(range, hover)
    elseif mode == MODE_MOB then
        return stepSpecific(range, hover)
    else
        return stepQuest(range, hover)
    end
end

local lastStatusAt, lastStatusText = 0, ""
function Farm.publish(text)
    local now = os.clock()
    if text ~= lastStatusText or now - lastStatusAt > 0.4 then
        lastStatusAt, lastStatusText = now, text
        UI.status("Farm: " .. text)
        UI.header("farm on")
    end
end

function Farm.stop()
    Farm.on = false
    Farm.gen = Farm.gen + 1
    resetQuest()
    Teleport.cancel()
    if UI.header then UI.header("parado") end
    if UI.status then UI.status("Farm desligado") end
end

function Farm.start()
    if Farm.on then return end
    Farm.on = true
    Farm.gen = Farm.gen + 1
    local gen = Farm.gen
    resetQuest()
    local modeLabel = Config.get("farmMode")
    Core.log("INFO", "farm ON —", modeLabel,
        "| item:", tostring(Config.get("weaponType")), tostring(Config.get("weaponTool")))
    UI.notify("Farm ligado: " .. tostring(modeLabel))
    Core.spawn(function()
        Combat.setupHitId()
        while Farm.on and Farm.gen == gen do
            local ok, res = pcall(Farm.step)
            if ok then
                Farm.publish(tostring(res))
            else
                Core.log("WARN", "farm step:", tostring(res))
                UI.status("Farm erro: " .. tostring(res))
            end
            task.wait(math.clamp(Config.get("attackInterval"), 0.1, 0.5))
        end
        if Farm.gen == gen then
            Farm.on = false
        end
    end)
end

function Farm.toggle(on)
    if on then Farm.start() else Farm.stop() end
end
--=====================================================================
-- Extra modules: fruit sniper, chest farm, stats, haki, ESP, anti-AFK
--=====================================================================

-- Inventory tool list for the weapon dropdown -------------------------
function Equip.listTools(kind)
    local names, seen = {}, {}
    local slots = toolSlots(LP.Character)
    for _, pool in ipairs(slots) do
        if pool then
            for _, t in ipairs(pool:GetChildren()) do
                if t:IsA("Tool") and Combat.toolKind(t) == kind and not seen[t.Name] then
                    seen[t.Name] = true
                    names[#names + 1] = t.Name
                end
            end
        end
    end
    table.sort(names)
    return names
end

-- Fruit sniper ---------------------------------------------------------
local Sniper = { on = false, gen = 0, lastPoll = -math.huge, boughtAt = -math.huge }

function Sniper.step()
    local selected = Config.get("snipeFruit")
    if type(selected) ~= "string" or selected == "" then return "escolha uma fruta" end
    local pollSec = math.clamp(Config.get("snipePoll"), 3, 60)
    local now = os.clock()
    if now - Sniper.lastPoll < pollSec then return nil end
    local CommF = resolveRemotes().CommF
    if not CommF then return "CommF_ ausente" end
    local ok, stock = pcall(function()
        return CommF:InvokeServer("GetFruits", false)
    end)
    Sniper.lastPoll = os.clock()
    if not (ok and type(stock) == "table") then return "estoque indisponivel" end
    for _, entry in pairs(stock) do
        if type(entry) == "table" and entry.OnSale and entry.ColorName == selected then
            if os.clock() - Sniper.boughtAt < 15 then return "cooldown de compra" end
            local price = tonumber(entry.Price) or math.huge
            if price > playerBeli() then
                return ("%s na loja por %s (sem Beli)"):format(selected, tostring(entry.Price))
            end
            local buyOk, res = pcall(function()
                return CommF:InvokeServer("PurchaseRawFruit", selected, false)
            end)
            if buyOk then
                -- Some servers return nil on success: always cool down 15s after an accepted call
                Sniper.boughtAt = os.clock()
                Core.log("INFO", "PurchaseRawFruit", selected, "->", tostring(res))
                if res == false then
                    return "compra recusada pelo servidor"
                end
                UI.notify("Comprou fruta: " .. selected)
                return "comprou " .. selected
            end
            Core.log("WARN", "PurchaseRawFruit", selected, "erro:", tostring(res))
            return "erro na compra"
        end
    end
    return "monitorando " .. selected
end

function Sniper.stop()
    Sniper.on = false
    Sniper.gen = Sniper.gen + 1
    UI.status("Sniper desligado")
end

function Sniper.start()
    if Sniper.on then return end
    Sniper.on = true
    Sniper.gen = Sniper.gen + 1
    local gen = Sniper.gen
    Sniper.lastPoll = -math.huge
    Core.log("INFO", "fruit sniper ON —", tostring(Config.get("snipeFruit")))
    UI.notify("Sniper ligado: " .. tostring(Config.get("snipeFruit")))
    Core.spawn(function()
        while Sniper.on and Sniper.gen == gen do
            local ok, res = pcall(Sniper.step)
            if ok and res then
                UI.status("Sniper: " .. tostring(res))
            elseif not ok then
                Core.log("WARN", "sniper:", tostring(res))
                UI.status("Sniper erro: " .. tostring(res))
            end
            task.wait(0.5)
        end
        if Sniper.gen == gen then Sniper.on = false end
    end)
end

function Sniper.toggle(on)
    if on then Sniper.start() else Sniper.stop() end
end

-- Chest farm -----------------------------------------------------------
local Chest = { on = false, gen = 0, collected = {}, cache = {}, cacheAt = -math.huge }

local function refreshChests(now)
    if now - Chest.cacheAt < 5 then return Chest.cache end
    Chest.cacheAt = now
    local out = {}
    local ok, desc = pcall(function() return workspace:GetDescendants() end)
    if not ok or type(desc) ~= "table" then return out end
    for _, d in ipairs(desc) do
        if d:IsA("Model") and (d.Name:match("^Chest%d*$") ~= nil or d.Name == "SilverChest") then
            local pok, piv = pcall(function() return d:GetPivot().Position end)
            if pok and typeof(piv) == "Vector3" then
                out[#out + 1] = { model = d, pos = piv }
            end
        end
    end
    Chest.cache = out
    return out
end

local function chestStep()
    if Farm.on then return "desligue o Auto Farm antes" end
    local hrp = getHRP()
    if not hrp then return "aguardando personagem" end
    local pending = {}
    for _, c in ipairs(refreshChests(os.clock())) do
        if c.model.Parent and not Chest.collected[c.model] then
            pending[#pending + 1] = c
        end
    end
    if #pending == 0 then
        Chest.collected = {}
        task.wait(3)
        return "sem baus; repetindo"
    end
    table.sort(pending, function(a, b)
        return (a.pos - hrp.Position).Magnitude < (b.pos - hrp.Position).Magnitude
    end)
    local c = pending[1]
    local dist = (c.pos - hrp.Position).Magnitude
    local sp = math.clamp(Config.get("flySpeed"), 50, 300)
    local tw, duration = Teleport.go(c.pos + Vector3.new(0, 3, 0), sp)
    if not tw then return "voo indisponivel" end
    task.wait((type(duration) == "number" and duration or dist / sp) + 0.3)
    if tw.PlaybackState ~= Enum.PlaybackState.Completed then
        return "voo cancelado; tentando de novo"
    end
    Chest.collected[c.model] = true
    if Core.modules.esp and Config.get("espMobs") then
        -- chest highlight is optional; skip
    end
    local cd = math.clamp(Config.get("chestCooldown"), 1, 30)
    task.wait(cd)
    return "bau: " .. c.model.Name
end

function Chest.stop()
    Chest.on = false
    Chest.gen = Chest.gen + 1
    Chest.collected = {}
    Teleport.cancel()
    UI.status("Baus desligado")
end

function Chest.start()
    if Chest.on then return end
    Chest.on = true
    Chest.gen = Chest.gen + 1
    local gen = Chest.gen
    Chest.collected = {}
    Core.log("INFO", "chest farm ON")
    UI.notify("Farm de baus ligado")
    Core.spawn(function()
        while Chest.on and Chest.gen == gen do
            local ok, res = pcall(chestStep)
            if ok then
                if res then UI.status("Baus: " .. tostring(res)) end
            else
                Core.log("WARN", "chest:", tostring(res))
                UI.status("Baus erro: " .. tostring(res))
            end
            task.wait(0.2)
        end
        if Chest.gen == gen then Chest.on = false end
    end)
end

function Chest.toggle(on)
    if on then Chest.start() else Chest.stop() end
end

-- Auto stats (AddPoint) ------------------------------------------------
local Stats = { on = false, gen = 0, lastResult = nil }

function Stats.stop()
    Stats.on = false
    Stats.gen = Stats.gen + 1
    UI.status("Auto stats desligado")
end

function Stats.start()
    if Stats.on then return end
    Stats.on = true
    Stats.gen = Stats.gen + 1
    local gen = Stats.gen
    Core.log("INFO", "auto stats ON —", tostring(Config.get("statName")))
    UI.notify("Auto stat: " .. tostring(Config.get("statName")))
    Core.spawn(function()
        while Stats.on and Stats.gen == gen do
            local CommF = resolveRemotes().CommF
            if CommF then
                local stat = Config.get("statName")
                local amount = math.clamp(Config.get("statAmount"), 1, 100)
                local ok, res = pcall(function()
                    return CommF:InvokeServer("AddPoint", stat, amount)
                end)
                if ok then
                    if res ~= Stats.lastResult then
                        Stats.lastResult = res
                        Core.log("INFO", "AddPoint", tostring(stat), tostring(amount), "->", tostring(res))
                    end
                    UI.status("Stats: " .. tostring(stat) .. " (" .. tostring(res) .. ")")
                else
                    Core.log("WARN", "AddPoint falhou:", tostring(res))
                    UI.status("Stats erro: " .. tostring(res))
                end
            end
            task.wait(1)
        end
        if Stats.gen == gen then Stats.on = false end
    end)
end

function Stats.toggle(on)
    if on then Stats.start() else Stats.stop() end
end

-- Haki keep-on (Ken / Buso) --------------------------------------------
local Haki = { ken = false, buso = false, running = false }

local function hakiTick()
    local ch = getCharacter()
    local r = RS:FindFirstChild("Remotes")
    if not (ch and r) then return end
    if Haki.ken then
        local okA, active = pcall(function()
            return ch:GetAttribute("KenActive") or LP:GetAttribute("KenActive")
        end)
        if not (okA and active) then
            local ce = r:FindFirstChild("CommE")
            if ce then
                local okF = pcall(function() ce:FireServer("Ken", true) end)
                if not okF then Core.log("WARN", "Ken FireServer falhou") end
            end
        end
    end
    if Haki.buso then
        local okA, active = pcall(function()
            return ch:GetAttribute("BusoEnabled") or LP:GetAttribute("BusoEnabled")
        end)
        if not (okA and active) then
            local cf = r:FindFirstChild("CommF_")
            if cf then
                local okI = pcall(function() cf:InvokeServer("Buso") end)
                if not okI then Core.log("WARN", "Buso InvokeServer falhou") end
            end
        end
    end
end

local function ensureHakiLoop()
    if Haki.running then return end
    if not (Haki.ken or Haki.buso) then return end
    Haki.running = true
    Core.spawn(function()
        while Haki.ken or Haki.buso do
            local ok, err = pcall(hakiTick)
            if not ok then Core.log("WARN", "haki:", tostring(err)) end
            task.wait(0.75)
        end
        Haki.running = false
    end)
end

function Haki.setKen(on)
    Haki.ken = on and true or false
    if Haki.ken then
        ensureHakiLoop()
    else
        local ch = getCharacter()
        local r = RS:FindFirstChild("Remotes")
        local ce = r and r:FindFirstChild("CommE")
        if ch and ce then
            local okA, active = pcall(function()
                return ch:GetAttribute("KenActive") or LP:GetAttribute("KenActive")
            end)
            if okA and active then
                pcall(function() ce:FireServer("Ken", false) end)
            end
        end
    end
end

function Haki.setBuso(on)
    Haki.buso = on and true or false
    if Haki.buso then
        ensureHakiLoop()
    else
        local ch = getCharacter()
        local CommF = resolveRemotes().CommF
        if ch and CommF then
            local okA, active = pcall(function()
                return ch:GetAttribute("BusoEnabled") or LP:GetAttribute("BusoEnabled")
            end)
            if okA and active then
                pcall(function() CommF:InvokeServer("Buso") end)
            end
        end
    end
end

function Haki.stop()
    -- unload/stop only stops maintaining Haki; it does not toggle the player's Haki off
    Haki.ken, Haki.buso = false, false
end

-- ESP (mobs / players / ground fruits) ---------------------------------
local ESP = { maps = { mobs = {}, players = {}, fruits = {} } }
local ESP_COLORS = {
    mobs = Color3.fromRGB(255, 84, 84),
    players = Color3.fromRGB(96, 160, 255),
    fruits = Color3.fromRGB(120, 220, 255),
}

local function destroyEspEntry(e)
    pcall(function()
        if e.hl then e.hl:Destroy() end
        if e.bb then e.bb:Destroy() end
    end)
end

local function clearEspGroup(group)
    local map = ESP.maps[group]
    for key, e in pairs(map) do
        destroyEspEntry(e)
        map[key] = nil
    end
end

local function syncEspGroup(group, targets)
    local map = ESP.maps[group]
    local color = ESP_COLORS[group]
    local live = {}
    for _, t in ipairs(targets) do
        local key, part, text = t[1], t[2], t[3]
        if part and part.Parent then
            live[key] = true
            local e = map[key]
            if not (e and e.part == part and e.hl.Parent and e.bb.Parent) then
                if e then destroyEspEntry(e) end
                local hl = Instance.new("Highlight")
                hl.FillColor = color
                hl.OutlineColor = Color3.new(1, 1, 1)
                hl.FillTransparency = 0.65
                hl.Adornee = part
                hl.Parent = part
                local bb = Instance.new("BillboardGui")
                bb.Size = UDim2.fromOffset(150, 20)
                bb.StudsOffset = Vector3.new(0, 2.5, 0)
                bb.AlwaysOnTop = true
                bb.Adornee = part
                bb.Parent = part
                local lbl = Instance.new("TextLabel")
                lbl.Size = UDim2.fromScale(1, 1)
                lbl.BackgroundTransparency = 1
                lbl.Font = Enum.Font.GothamBold
                lbl.TextSize = 12
                lbl.TextColor3 = color
                lbl.TextStrokeTransparency = 0.4
                lbl.Parent = bb
                e = { hl = hl, bb = bb, lbl = lbl, part = part }
                map[key] = e
            end
            e.lbl.Text = text
        end
    end
    for key, e in pairs(map) do
        if not live[key] then
            destroyEspEntry(e)
            map[key] = nil
        end
    end
end

local function espMobTargets()
    local out = {}
    local folder = workspace:FindFirstChild("Enemies")
    local hrp = getHRP()
    if not folder then return out end
    for _, m in ipairs(folder:GetChildren()) do
        if m:IsA("Model") then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local part = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart
            if hum and hum.Health > 0 and part then
                local d = hrp and math.floor((part.Position - hrp.Position).Magnitude) or 0
                out[#out + 1] = { m, part, m.Name .. "  " .. d .. "m" }
            end
        end
    end
    return out
end

local function espPlayerTargets()
    local out = {}
    local hrp = getHRP()
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP then
            local ch = p.Character
            local hum = ch and ch:FindFirstChildOfClass("Humanoid")
            local part = ch and ch:FindFirstChild("HumanoidRootPart")
            if hum and hum.Health > 0 and part then
                local d = hrp and math.floor((part.Position - hrp.Position).Magnitude) or 0
                out[#out + 1] = { p, part, p.Name .. "  " .. d .. "m" }
            end
        end
    end
    return out
end

local function espFruitTargets()
    local out = {}
    local hrp = getHRP()
    for _, c in ipairs(workspace:GetChildren()) do
        if c:IsA("Tool") and Combat.isFruitTool(c) then
            local part = c:FindFirstChild("Handle")
            if part and part:IsA("BasePart") then
                local d = hrp and math.floor((part.Position - hrp.Position).Magnitude) or 0
                out[#out + 1] = { c, part, c.Name .. "  " .. d .. "m" }
            end
        end
    end
    return out
end

function ESP.stop()
    clearEspGroup("mobs")
    clearEspGroup("players")
    clearEspGroup("fruits")
end

function ESP.startLoop()
    Core.spawn(function()
        while true do
            local ok, err = pcall(function()
                if Config.get("espMobs") then
                    syncEspGroup("mobs", espMobTargets())
                else
                    clearEspGroup("mobs")
                end
                if Config.get("espPlayers") then
                    syncEspGroup("players", espPlayerTargets())
                else
                    clearEspGroup("players")
                end
                if Config.get("espFruits") then
                    syncEspGroup("fruits", espFruitTargets())
                else
                    clearEspGroup("fruits")
                end
            end)
            if not ok then Core.log("WARN", "esp:", tostring(err)) end
            task.wait(0.8)
        end
    end)
end

-- Anti-AFK -------------------------------------------------------------
Core.track(LP.Idled:Connect(function()
    if not Config.get("antiAfk") then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end))

-- Auto-save dirty config -------------------------------------------------
Core.spawn(function()
    while true do
        if Config.dirty and os.clock() - (Core.lastConfigSave or 0) > 2 then
            Core.lastConfigSave = os.clock()
            Config.save()
        end
        task.wait(2)
    end
end)

Core.onCleanup(function()
    pcall(ESP.stop)
    pcall(Haki.stop)
    Config.save()
end)

local Extras = {
    Sniper = Sniper,
    Chest = Chest,
    Stats = Stats,
    Haki = Haki,
    ESP = ESP,
}
--=====================================================================
-- Main: build UI, wire modules, status loop
--=====================================================================
if type(ENV.BloxFruitsAutoFarm) == "table" and type(ENV.BloxFruitsAutoFarm.unload) == "function" then
    pcall(ENV.BloxFruitsAutoFarm.unload)
end

UI.build()

local farmPage = UI.addTab("Farm", "Auto farm e alvos")
local fruitPage = UI.addTab("Frutas", "Sniper de frutas")
local chestPage = UI.addTab("Baus", "Auto collect de baus")
local extrasPage = UI.addTab("Extras", "Stats, Haki, ESP")
local infoPage = UI.addTab("Info", "Status e logs")
local cfgPage = UI.addTab("Config", "Salvar / carregar")

local MODE_OPTIONS = { "Mob mais proximo", "Mob especifico", "Quest (maior disponivel)" }
local WEAPON_OPTIONS = { "Melee (Soco)", "Sword (Espada)", "Gun (Arma)", "Fruit (Fruta)" }
local STAT_OPTIONS = { "Melee", "Defense", "Sword", "Gun", "Blox Fruit" }

--====== FARM ===========================================================
UI.section(farmPage, "ALVO DO FARM")
UI.dropdown(farmPage, "farmMode", "Modo de alvo", "O que o script deve procurar e atacar",
    MODE_OPTIONS, MODE_OPTIONS[3], function() end)
UI.dropdown(farmPage, "specificMob", "Mob especifico", "Usado no modo 'Mob especifico'",
    Data.mobList, "Bandit", function() end)
local farmToggle = UI.toggle(farmPage, nil, "Ligar Auto Farm", "Alterna o farm com as opcoes acima",
    false, function(on) Farm.toggle(on) end)

UI.section(farmPage, "ITEM PARA ATACAR")
local toolDD
local function refreshTools(keepCurrent)
    local map = { ["Melee (Soco)"] = "Melee", ["Sword (Espada)"] = "Sword",
        ["Gun (Arma)"] = "Gun", ["Fruit (Fruta)"] = "Fruit" }
    local kind = map[Config.get("weaponType")] or "Melee"
    local list = { "Auto" }
    if kind ~= "Melee" then
        for _, name in ipairs(Equip.listTools(kind)) do list[#list + 1] = name end
    end
    if toolDD then toolDD.setOptions(list, keepCurrent) end
    UI.status(("%s | itens: %d"):format(Config.get("weaponType"), #list - 1))
end
UI.dropdown(farmPage, "weaponType", "Tipo de item", "Soco (sem arma), espada, arma ou fruta",
    WEAPON_OPTIONS, WEAPON_OPTIONS[1], function()
        if toolDD then refreshTools(true) end
    end)
toolDD = UI.dropdown(farmPage, "weaponTool", "Item especifico", "Auto = usa o primeiro do tipo",
    { "Auto" }, "Auto", function() end)
UI.button(farmPage, "Atualizar lista de itens", "Relê mochila e arma equipada",
    function() refreshTools(false) end)
refreshTools(true)

UI.section(farmPage, "AJUSTES")
UI.slider(farmPage, "attackInterval", "Intervalo de ataque (s)", "Tempo entre golpes (0.10 a 0.50)",
    0.1, 0.5, 0.18, 0.02, function() end)
UI.slider(farmPage, "attackRange", "Alcance de ataque (studs)", "Distancia para atacar sem voar",
    8, 60, 24, 1, function() end)
UI.slider(farmPage, "hoverHeight", "Altura de voo (studs)", "Altura acima do alvo ao voar",
    0, 30, 8, 1, function() end)
UI.slider(farmPage, "flySpeed", "Velocidade de voo (studs/s)", "Tween de movimento (50 a 300)",
    50, 300, 200, 5, function() end)

--====== FRUTAS =========================================================
UI.section(fruitPage, "FRUIT SNIPER")
local fruitNames = {}
for _, f in ipairs(Data.fruits) do fruitNames[#fruitNames + 1] = f end
table.sort(fruitNames)
UI.dropdown(fruitPage, "snipeFruit", "Fruta", "Fruta para comprar quando estiver na loja",
    fruitNames, "Rumble", function() end)
UI.toggle(fruitPage, nil, "Ligar Sniper", "Verifica a loja e compra a fruta escolhida",
    false, function(on) Sniper.toggle(on) end)
UI.slider(fruitPage, "snipePoll", "Intervalo de consulta (s)", "Tempo minimo entre consultas (3 a 60)",
    3, 60, 3, 1, function() end)
UI.section(fruitPage, "OBSERVACOES")
local fruitNote = UI.stat(fruitPage, "Regra")
fruitNote.Text = "15s cooldown apos compra; exige Beli"

--====== BAUS ===========================================================
UI.section(chestPage, "CHEST FARM")
UI.toggle(chestPage, nil, "Auto coletar baus", "Vai no bau mais proximo e coleta (desligue o farm antes)",
    false, function(on) Chest.toggle(on) end)
UI.slider(chestPage, "chestCooldown", "Espera entre baus (s)", "Cooldown apos cada bau",
    1, 10, 3.5, 0.5, function() end)

--====== EXTRAS =========================================================
UI.section(extrasPage, "STATS")
UI.dropdown(extrasPage, "statName", "Stat", "Atributo para gastar pontos",
    STAT_OPTIONS, "Melee", function() end)
UI.slider(extrasPage, "statAmount", "Pontos por vez", "Quantidade enviada por AddPoint",
    1, 100, 1, 1, function() end)
UI.toggle(extrasPage, nil, "Auto distribuir pontos", "Envia AddPoint a cada 1s",
    false, function(on) Stats.toggle(on) end)

UI.section(extrasPage, "HAKI")
UI.toggle(extrasPage, nil, "Auto Ken (Observacao)", "Mantem Observation Haki ligado",
    false, function(on) Haki.setKen(on) end)
UI.toggle(extrasPage, nil, "Auto Buso (Armamento)", "Mantem Armament Haki ligado",
    false, function(on) Haki.setBuso(on) end)

UI.section(extrasPage, "ESP")
UI.toggle(extrasPage, "espMobs", "ESP de mobs", "Destaca inimigos com nome e distancia", false)
UI.toggle(extrasPage, "espPlayers", "ESP de jogadores", "Destaca jogadores com nome e distancia", false)
UI.toggle(extrasPage, "espFruits", "ESP de frutas no chao", "Destaca frutas dropadas no mapa", false)

UI.section(extrasPage, "OUTROS")
UI.toggle(extrasPage, "antiAfk", "Anti-AFK", "Evita kick por inatividade (20 min)", true)

--====== INFO / LOGS ====================================================
UI.section(infoPage, "STATUS")
local stExecutor = UI.stat(infoPage, "Executor")
local stSea = UI.stat(infoPage, "Mar")
local stLevel = UI.stat(infoPage, "Nivel")
local stBeli = UI.stat(infoPage, "Beli")
local stFrag = UI.stat(infoPage, "Fragmentos")
local stRace = UI.stat(infoPage, "Raca")
local stFruit = UI.stat(infoPage, "Fruta equipada")
local stHitId = UI.stat(infoPage, "HitId")
local stVersion = UI.stat(infoPage, "Versao")
stVersion.Text = VERSION .. " (" .. BUILD_DATE .. ")"

UI.section(infoPage, "LOGS")
local logBox = UI.output(infoPage)
UI.button(infoPage, "Limpar logs", "Esvazia o buffer de log", function()
    Core.logs = {}
    logBox.Text = ""
end)

--====== CONFIG =========================================================
UI.section(cfgPage, "CONFIGURACAO")
UI.button(cfgPage, "Salvar configuracao", "Grava as opcoes atuais no executor", function()
    local ok, err = Config.save()
    UI.notify(ok and "Config salva" or ("Falha ao salvar: " .. tostring(err)))
end)
UI.button(cfgPage, "Carregar configuracao", "Aplica a configuracao salva", function()
    local ok, err = Config.load()
    UI.notify(ok and "Config carregada" or ("Sem config salva: " .. tostring(err)))
end)
UI.button(cfgPage, "Desligar script (Unload)", "Para tudo, fecha a GUI e limpa conexoes", function()
    Core.unload()
end)
UI.section(cfgPage, "ATALHOS")
local keyNote = UI.stat(cfgPage, "Tecla")
keyNote.Text = "RightShift esconde/mostra a GUI"

-- Restore saved config (controls already exist, so Set() applies to modules)
local loadedOk = Config.load({ weaponTool = true })
if loadedOk then Core.log("INFO", "config restaurada") end
local savedTool = Config.get("weaponTool")
refreshTools(true)
if toolDD and type(savedTool) == "string" then
    toolDD.Set(savedTool, true)
end

--====== INFO LOOP ======================================================
local function comma(n)
    if type(n) ~= "number" then return "?" end
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

local function executorName()
    if type(identifyexecutor) == "function" then
        local ok, name, ver = pcall(identifyexecutor)
        if ok and name then
            return tostring(name) .. (ver and ver ~= "" and (" " .. tostring(ver)) or "")
        end
    end
    if type(getexecutorname) == "function" then
        local ok, name = pcall(getexecutorname)
        if ok and name then return tostring(name) end
    end
    return "Desconhecido"
end

Core.spawn(function()
    local exec = executorName()
    while true do
        local ok, err = pcall(function()
            Sea.refresh()
            stExecutor.Text = exec
            stSea.Text = Sea.get()
            stLevel.Text = tostring(playerLevel())
            stBeli.Text = comma(playerBeli())
            local frag = dataValue("Fragments")
            stFrag.Text = comma(type(frag) == "number" and frag or 0)
            stRace.Text = tostring(dataValue("Race") or "-")
            stFruit.Text = tostring(dataValue("DevilFruit") or "Nenhuma")
            stHitId.Text = Combat.hasHitId() and "ok" or "aguardando"
            local tail = {}
            local first = math.max(1, #Core.logs - 12)
            for i = first, #Core.logs do tail[#tail + 1] = Core.logs[i] end
            logBox.Text = table.concat(tail, "\n")
        end)
        if not ok then
            Core.log("WARN", "info loop:", tostring(err))
        end
        task.wait(1.5)
    end
end)

Combat.init()
ESP.startLoop()
Core.register("farm", Farm)
Core.register("sniper", Sniper)
Core.register("chest", Chest)
Core.register("stats", Stats)
Core.register("haki", Haki)
Core.register("esp", ESP)

ENV.BloxFruitsAutoFarm = { version = VERSION, unload = Core.unload }

UI.status("Pronto. Ligue o Auto Farm na aba Farm.")
Core.log("INFO", ("carregado v%s (%s)"):format(VERSION, BUILD_DATE))
