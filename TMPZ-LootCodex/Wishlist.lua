-- Wishlist (per character), alerts when a wishlisted item drops, recently viewed items, and
-- "Show on map" through pfQuest, and alerts for creatures that drop a wishlisted item.
-- Toggles: LootCodexDB.wishAlerts, .wishMobAlerts, .wishAlertStyle, .trackRecent, .mapPins.

LootCodex = LootCodex or {}
local LC = LootCodex

local RECENT_MAX = 60
local STAR = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:14:14|t"
LC.STAR = STAR

local function CharKey() return (GetRealmName() or "") .. "-" .. (UnitName("player") or "") end

------------------------------------------------------------------------
-- Each character's lists (wishlist, recently viewed, map tracking) are kept twice since 2.0: in the
-- character's own saved file (LootCodexChar) and, as before, in the account file under realm-name.
-- Both are the SAME table, so WoW writes a full copy into each file. Players reported wishlists
-- emptying after updates and talent changes; the account file holds the whole shared log (10+ MB) and
-- is the one that gets lost when the game doesn't save it. Whichever file survives, Reconcile puts
-- the list back at the next login. A realm that was renamed keeps the character's list too.
------------------------------------------------------------------------
local LISTS = { "wish", "recent", "mapTrack" }

local function Store(key)
    LootCodexChar = LootCodexChar or {}
    local per = LootCodexChar[key]
    if not per then
        per = {}
        LootCodexChar[key] = per
    end
    return per
end

-- the account file's copy for this character; if there is none, this character's list from a realm
-- with another name (only when exactly one realm has one)
local function AccountCopy(key)
    local all = LootCodexDB[key]
    local own = all[CharKey()]
    if own and next(own) then return own end
    local name, found, n = UnitName("player") or "", nil, 0
    for k, t in pairs(all) do
        if type(t) == "table" and next(t) and k:sub(-(#name + 1)) == "-" .. name then found, n = t, n + 1 end
    end
    return n == 1 and found or own
end

local function Reconcile()
    if not LootCodexDB or not UnitName("player") then return end
    LootCodexChar = LootCodexChar or {}
    for _, key in ipairs(LISTS) do
        LootCodexDB[key] = LootCodexDB[key] or {}
        local acc, char = AccountCopy(key), LootCodexChar[key] or {}
        if acc and acc ~= char then
            if key == "wish" then
                for id, t in pairs(acc) do if char[id] == nil then char[id] = t end end   -- union
            elseif not next(char) then
                char = acc                                -- an ordered list: keep whichever copy has one
            end
        end
        LootCodexChar[key] = char
        LootCodexDB[key][CharKey()] = char                -- one table, saved in both files
    end
end
LC.ReconcileLists = Reconcile

local reconcile = CreateFrame("Frame")
reconcile:RegisterEvent("PLAYER_LOGIN")
reconcile:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    Reconcile()
end)

local function Print(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffTMPZ-LootCodex:|r " .. msg) end

local function ItemLinkOrName(id)
    local _, link = GetItemInfo(id)
    if link then return link end
    local r = LC.Item(id)
    return r and ("[" .. r[1] .. "]") or ("item " .. id)
end

------------------------------------------------------------------------
-- wishlist
------------------------------------------------------------------------
function LC.Wishlist() return Store("wish") end
function LC.IsWished(id) return LootCodexDB and LootCodexDB.wish and Store("wish")[id] ~= nil end

function LC.ToggleWish(id)
    local w = Store("wish")
    if w[id] then
        w[id] = nil
        Print(ItemLinkOrName(id) .. " removed from your wishlist.")
    else
        w[id] = time()
        Print(ItemLinkOrName(id) .. " added to your wishlist.")
    end
    if LC.ForgetUnitDrops then LC.ForgetUnitDrops() end
    if LC.ForgetMobAlerts then LC.ForgetMobAlerts() end
    if LC.RefreshIfOpen then LC.RefreshIfOpen() end
end

-- How wishlist alerts (item drops and creature alerts alike) are shown: LootCodexDB.wishAlertStyle
--   "sound" = raid-warning text on screen + the raid-warning sound + a chat line (the default)
--   "text"  = on-screen text and a chat line, no sound
--   "chat"  = a chat line only
--   "off"   = nothing at all
LC.ALERT_STYLES = { { "sound", "On screen + sound" }, { "text", "On screen, no sound" },
    { "chat", "Chat line only" }, { "off", "Off (silent)" } }
local function AlertStyle()
    local s = LootCodexDB and LootCodexDB.wishAlertStyle
    if s then return s end
    -- before the style choice there was only "Play a sound" for creature alerts: keep a "no" quiet
    return (LootCodexDB and LootCodexDB.wishMobSound == false) and "text" or "sound"
end
LC.WishAlertStyle = AlertStyle

local function Announce(msg)
    local style = AlertStyle()
    if style == "off" then return end
    if style ~= "chat" then RaidNotice_AddMessage(RaidWarningFrame, msg, ChatTypeInfo["RAID_WARNING"]) end
    if style == "sound" then PlaySound("RaidWarning") end
    Print(msg)
end

local function Alert(id, where)
    if not (LootCodexDB and LootCodexDB.wishAlerts) then return end
    Announce(STAR .. " Wishlist item " .. where .. ": " .. ItemLinkOrName(id))
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("LOOT_OPENED")
ev:RegisterEvent("START_LOOT_ROLL")
ev:SetScript("OnEvent", function(self, event, arg)
    if not LootCodexDB or not LootCodexDB.wish then return end
    if event == "LOOT_OPENED" then
        for slot = 1, GetNumLootItems() do
            local link = LootSlotIsItem(slot) and GetLootSlotLink(slot)
            local id = link and tonumber(link:match("item:(%d+)"))
            if id and LC.IsWished(id) then Alert(id, "in this loot") end
        end
    elseif event == "START_LOOT_ROLL" then
        local link = GetLootRollItemLink(arg)
        local id = link and tonumber(link:match("item:(%d+)"))
        if id and LC.IsWished(id) then Alert(id, "up for roll") end
    end
end)

------------------------------------------------------------------------
-- recently viewed: items opened from chat links and items looked at in the Loot Codex window
------------------------------------------------------------------------
function LC.Recent() return Store("recent") end

function LC.NoteRecent(id)
    if not (LootCodexDB and LootCodexDB.trackRecent) or not id then return end
    local list = Store("recent")
    for i = #list, 1, -1 do
        if list[i] == id then table.remove(list, i) end
    end
    table.insert(list, 1, id)
    while #list > RECENT_MAX do table.remove(list) end
end

function LC.ClearRecent()
    wipe(Store("recent"))
    if LC.RefreshIfOpen then LC.RefreshIfOpen() end
end

------------------------------------------------------------------------
-- show on map (pfQuest draws the pins; ours are tagged so they can be cleared on their own)
------------------------------------------------------------------------
local PIN_TAG = "TMPZ-LootCodex"

function LC.CanShowOnMap()
    return LootCodexDB and LootCodexDB.mapPins and pfMap and pfDatabase and pfDatabase.SearchItemID and true or false
end

-- pfQuest opens a zone by finding its name in the world map's zone list, so a zone that isn't on
-- the world map (dungeon interiors, sub-zones) silently leaves the map where it was. Only zones
-- the world map can open are picked here.
local worldMapZones
local function OnWorldMap(zone)
    if not worldMapZones then
        worldMapZones = {}
        for cid in pairs({ GetMapContinents() }) do
            for _, name in pairs({ GetMapZones(cid) }) do worldMapZones[name] = true end
        end
    end
    local name = pfDB.zones and pfDB.zones.loc and pfDB.zones.loc[zone]
    return name and worldMapZones[name] and true or false
end

local function UnitName_(uid) return pfDB.units.loc and pfDB.units.loc[uid] or "?" end
local function ObjectName(oid) return pfDB.objects and pfDB.objects.loc and pfDB.objects.loc[oid] or "?" end

-- every place a source spawns, as { zone, chance, spawns, who }
local function AddSpawns(out, coords, chance, who)
    local per = {}
    for _, c in pairs(coords or {}) do
        if c[3] and LC.ZoneOnServer(c[3]) then per[c[3]] = (per[c[3]] or 0) + 1 end   -- vanilla zones only
    end
    for zone, n in pairs(per) do out[#out + 1] = { zone = zone, chance = chance, spawns = n, who = who } end
end

-- Mobs inside dungeons have no world-map position, so a dungeon drop points at the zone with the
-- dungeon's entrance. Names as AtlasLoot and the client's Map.dbc spell them (both are used).
local ENTRANCES = {
    ["Ragefire Chasm"] = "Orgrimmar", ["Wailing Caverns"] = "The Barrens", ["The Deadmines"] = "Westfall",
    ["Deadmines"] = "Westfall", ["Shadowfang Keep"] = "Silverpine Forest", ["Blackfathom Deeps"] = "Ashenvale",
    ["The Stockade"] = "Stormwind City", ["Stormwind Stockade"] = "Stormwind City", ["Gnomeregan"] = "Dun Morogh",
    ["Razorfen Kraul"] = "The Barrens", ["Razorfen Downs"] = "The Barrens", ["Scarlet Monastery"] = "Tirisfal Glades",
    ["Scarlet Monestery"] = "Tirisfal Glades", ["Uldaman"] = "Badlands", ["Zul'Farrak"] = "Tanaris",
    ["Maraudon"] = "Desolace", ["Sunken Temple"] = "Swamp of Sorrows", ["The Temple of Atal'Hakkar"] = "Swamp of Sorrows",
    ["Blackrock Depths"] = "Searing Gorge", ["Blackrock Mountain"] = "Searing Gorge", ["Molten Core"] = "Searing Gorge",
    ["Blackrock Spire"] = "Burning Steppes", ["Lower Blackrock Spire"] = "Burning Steppes",
    ["Upper Blackrock Spire"] = "Burning Steppes", ["Blackwing Lair"] = "Burning Steppes", ["Dire Maul"] = "Feralas",
    ["Scholomance"] = "Western Plaguelands", ["Stratholme"] = "Eastern Plaguelands", ["Naxxramas"] = "Eastern Plaguelands",
    ["Onyxia's Lair"] = "Dustwallow Marsh", ["Onyxia (Level 80)"] = "Dustwallow Marsh", ["Zul'Gurub"] = "Stranglethorn Vale",
    ["Ruins of Ahn'Qiraj"] = "Silithus", ["Ahn'Qiraj Temple"] = "Silithus", ["Blasted Fortress"] = "Blasted Lands",
}

local function EntranceZone(dungeon)
    local zoneName = dungeon and ENTRANCES[dungeon]
    return zoneName and pfMap:GetMapIDByName(zoneName)
end

local function AddDungeon(out, dungeon, chance, who)
    if not LC.InstanceOnServer(dungeon) then return end      -- Karazhan, Utgarde Keep...: not on Epoch
    local zone = EntranceZone(dungeon)
    if zone then
        out[#out + 1] = { zone = zone, chance = chance, spawns = 0, who = who, dungeon = dungeon }
    end
end

-- where to look for an item, best first: highest drop chance (vendors count as certain), then most spawns
local function ItemPlaces(id)
    local out = {}
    local unitzone = LootCodexSources and LootCodexSources.unitzone or {}
    -- Epoch's AtlasLoot bosses, including custom drops pfQuest doesn't know
    for _, b in ipairs(LootCodexSources and LootCodexSources.boss and LootCodexSources.boss[id] or {}) do
        if b[4] == 1 then AddDungeon(out, b[2], b[3], b[1] ~= "" and b[1] or b[2]) end
    end
    local item = pfDB.items.data[id]
    if not item then
        table.sort(out, function(a, b) return a.chance > b.chance end)
        return out
    end
    local units, objects = pfDB.units.data, pfDB.objects and pfDB.objects.data or {}
    for uid, chance in pairs(item.U or {}) do
        local u = units[uid]
        if u and u.coords and next(u.coords) then
            AddSpawns(out, u.coords, chance, UnitName_(uid))
        elseif unitzone[uid] then
            AddDungeon(out, unitzone[uid], chance, UnitName_(uid))
        end
    end
    for oid, chance in pairs(item.O or {}) do
        if objects[oid] then AddSpawns(out, objects[oid].coords, chance, ObjectName(oid)) end
    end
    for ref, chance in pairs(item.R or {}) do
        local r = pfDB.refloot and pfDB.refloot.data[ref]
        for uid in pairs(r and r.U or {}) do
            local u = units[uid]
            if u and u.coords and next(u.coords) then
                AddSpawns(out, u.coords, chance, UnitName_(uid))
            elseif unitzone[uid] then
                AddDungeon(out, unitzone[uid], chance, UnitName_(uid))
            end
        end
        for oid in pairs(r and r.O or {}) do
            if objects[oid] then AddSpawns(out, objects[oid].coords, chance, ObjectName(oid)) end
        end
    end
    for uid in pairs(item.V or {}) do
        if units[uid] then AddSpawns(out, units[uid].coords, 100, "Vendor: " .. UnitName_(uid)) end
    end
    table.sort(out, function(a, b)
        if a.chance ~= b.chance then return a.chance > b.chance end
        return a.spawns > b.spawns
    end)
    return out
end

local function Chance(c)
    if c >= 100 then return "" end
    if c <= 0 then return "" end
    return string.format(" (%s%%)", c >= 1 and string.format("%.1f", c) or string.format("%.2f", c))
end

-- opens the world map on the first place that can be shown; says in chat what it's showing
local function ShowBest(places, what)
    pfMap:UpdateNodes()
    for _, p in ipairs(places) do
        if OnWorldMap(p.zone) then
            pfMap:ShowMapID(p.zone)
            if p.dungeon then
                Print(string.format("%s%s is inside %s: showing %s, where the entrance is.", p.who, Chance(p.chance),
                    p.dungeon, pfDB.zones.loc[p.zone]))
            else
                Print("Showing " .. pfDB.zones.loc[p.zone] .. ": " .. p.who .. Chance(p.chance) .. ".")
            end
            return true
        end
    end
    if places[1] then
        Print(what .. " only comes from places the world map can't show (inside dungeons): "
            .. (places[1].who or "?") .. ".")
    else
        Print("pfQuest doesn't know where " .. what .. " comes from.")
    end
end


------------------------------------------------------------------------
-- what is being tracked on the map, per character, in the order it was added: { k = "i" or "m", id,
-- name }. Tracker.lua shows it as a list; clicking an entry opens the map where it's found.
------------------------------------------------------------------------
local function Tracked()
    local t = Store("mapTrack")
    t.list = t.list or {}
    return t.list
end
function LC.Tracked() return LootCodexDB and Tracked() or {} end

local function TrackChanged() if LC.TrackerChanged then LC.TrackerChanged() end end

local function Track(k, id, name)
    local list = Tracked()
    for _, e in ipairs(list) do if e.k == k and e.id == id then return end end
    list[#list + 1] = { k = k, id = id, name = name }
end

local function MobPlaces(npc, name)
    local places = {}
    AddSpawns(places, pfDB.units.data[npc] and pfDB.units.data[npc].coords, 100, name or UnitName_(npc))
    table.sort(places, function(a, b) return a.spawns > b.spawns end)
    return places
end

-- the places an entry is found, best first (see ItemPlaces), and the first one the world map can open
function LC.TrackedPlaces(e)
    if not LC.CanShowOnMap() then return {} end
    return e.k == "m" and MobPlaces(e.id, e.name) or ItemPlaces(e.id)
end
function LC.TrackedBestZone(e)
    for _, p in ipairs(LC.TrackedPlaces(e)) do
        if OnWorldMap(p.zone) then return pfDB.zones.loc[p.zone], p end
    end
end

-- opens the world map where a tracked entry is best found
function LC.GoToTracked(e)
    if not LC.CanShowOnMap() then return end
    local what = e.k == "m" and (e.name or "that creature") or ItemLinkOrName(e.id)
    ShowBest(LC.TrackedPlaces(e), what)
end

-- puts every tracked entry's pins back (after removing one, and after a /reload: pfQuest keeps none)
local function Repin()
    pfMap:DeleteNode(PIN_TAG)
    for _, e in ipairs(Tracked()) do
        if e.k == "m" then pfDatabase:SearchMobID(e.id, { addon = PIN_TAG })
        else pfDatabase:SearchItemID(e.id, { addon = PIN_TAG }) end
    end
    pfMap:UpdateNodes()
end

function LC.UntrackOnMap(index)
    local list = Tracked()
    if not list[index] then return end
    table.remove(list, index)
    if LC.CanShowOnMap() then Repin() end
    TrackChanged()
end

-- keep = add to what is already tracked (the window's list); without it, this replaces it
function LC.ShowItemOnMap(id, keep)
    if not LC.CanShowOnMap() then return end
    if not keep then pfMap:DeleteNode(PIN_TAG); wipe(Tracked()) end
    pfDatabase:SearchItemID(id, { addon = PIN_TAG })      -- pins for every source
    Track("i", id)
    TrackChanged()
    ShowBest(ItemPlaces(id), ItemLinkOrName(id))
end

function LC.ShowMobOnMap(npc, name, keep)
    if not LC.CanShowOnMap() then return end
    if not keep then pfMap:DeleteNode(PIN_TAG); wipe(Tracked()) end
    pfDatabase:SearchMobID(npc, { addon = PIN_TAG })
    Track("m", npc, name or UnitName_(npc))
    TrackChanged()
    ShowBest(MobPlaces(npc, name), name or "that creature")
end

------------------------------------------------------------------------
-- where to farm an item: every mob (or object, or vendor) it comes from, scored for how fast you'd
-- get it, best first (Farm.lua shows the list). Per source and zone:
--   chance   your own kills' rate when you've looted it 5+ times, else pfQuest's / AtlasLoot's
--   spawns   how many of it pfQuest knows in that zone (capped: past ~25 you can't kill them faster)
--   level    mobs well above you are slow and dangerous, far below you give nothing else for the time
--   elite / boss / dungeon: fewer of them, longer per kill, a run to get in
-- score ~ expected drops per "unit of farming time", only good for ranking.
------------------------------------------------------------------------
local RANK_NAME = { ["1"] = "elite", ["2"] = "rare elite", ["3"] = "boss", ["4"] = "rare" }
local RANK_MULT = { ["1"] = 0.45, ["2"] = 0.05, ["3"] = 0.15, ["4"] = 0.05 }

local function LevelRange(lvl)
    if type(lvl) == "number" then return lvl, lvl end
    local a, b = tostring(lvl or ""):match("^(%d+)%-?(%d*)$")
    a = tonumber(a)
    return a, tonumber(b) or a
end

local function LevelMult(lo, hi)
    local me = UnitLevel("player") or 60
    if not lo then return 1 end
    if lo == 0 then return 1 end                  -- pfQuest's "??" / unknown
    if lo > me + 5 then return 0.1 end
    if lo > me + 2 then return 0.5 end
    if hi < me - 15 then return 0.9 end           -- trivial, but still fine to farm
    return 1
end

-- pfQuest numbers a dungeon's floors N*10000 + its zone (Stratholme 2017 and 12017)
local function ZoneName(zone)
    local loc = pfDB and pfDB.zones and pfDB.zones.loc
    if not loc or not zone then return nil end
    return loc[zone] or (zone >= 10000 and loc[zone % 10000]) or nil
end

function LC.FarmSpots(id)
    local spots, byKey = {}, {}
    local function spot(key, s)
        local old = byKey[key]
        if old then
            if s.chance > old.chance then old.chance = s.chance end
            return old
        end
        byKey[key] = s
        spots[#spots + 1] = s
        return s
    end
    local learned = {}                            -- npc -> { count, kills } from this account + shared
    for _, e in ipairs(LC.LearnedFor and LC.LearnedFor(id) or {}) do
        if e.kind == "L" and e.npc then learned[e.npc] = e end
    end
    local unitzone = LootCodexSources and LootCodexSources.unitzone or {}
    local hasPf = pfDB and pfDB.units and pfDB.units.data and pfDB.items and pfDB.items.data
    local units = hasPf and pfDB.units.data or {}
    local function addUnit(uid, chance, how)
        local u = units[uid]
        local l = learned[uid]
        local seen
        if l and l.kills >= 5 then chance, seen = 100 * l.count / l.kills, true end
        local lo, hi = LevelRange(u and u.lvl)
        local rank = u and u.rnk
        local base = { uid = uid, who = UnitName_(uid), chance = chance, lo = lo, hi = hi, rank = rank,
            seen = seen, kind = how or "mob" }
        local per, anywhere = {}, false
        for _, c in pairs(u and u.coords or {}) do
            if c[3] then
                anywhere = true
                if LC.ZoneOnServer(c[3]) then per[c[3]] = (per[c[3]] or 0) + 1 end
            end
        end
        if anywhere and not next(per) then return end        -- only in Outland / Northrend
        if next(per) then
            for zone, n in pairs(per) do
                local s = spot("u" .. uid .. ":" .. zone, setmetatable({ zone = zone, spawns = n }, { __index = base }))
                s.zoneName = ZoneName(zone)
                if s.zoneName and ENTRANCES[s.zoneName] then s.dungeon = s.zoneName end
            end
        elseif unitzone[uid] and LC.InstanceOnServer(unitzone[uid]) then
            local s = spot("u" .. uid, setmetatable({ dungeon = unitzone[uid], spawns = 1 }, { __index = base }))
            s.zoneName = unitzone[uid]
        end
    end
    if hasPf then
        local item = pfDB.items.data[id]
        if item then
            for uid, chance in pairs(item.U or {}) do addUnit(uid, chance) end
            for ref, chance in pairs(item.R or {}) do
                local r = pfDB.refloot and pfDB.refloot.data[ref]
                for uid in pairs(r and r.U or {}) do addUnit(uid, chance) end
            end
            local objects = pfDB.objects and pfDB.objects.data or {}
            for oid, chance in pairs(item.O or {}) do
                local per = {}
                for _, c in pairs(objects[oid] and objects[oid].coords or {}) do
                    if c[3] and LC.ZoneOnServer(c[3]) then per[c[3]] = (per[c[3]] or 0) + 1 end
                end
                for zone, n in pairs(per) do
                    spot("o" .. oid .. ":" .. zone, { oid = oid, who = ObjectName(oid), chance = chance, zone = zone,
                        zoneName = ZoneName(zone), spawns = n, kind = "object" })
                end
            end
            for uid in pairs(item.V or {}) do
                local u = units[uid]
                for _, c in pairs(u and u.coords or {}) do
                    if c[3] and LC.ZoneOnServer(c[3]) then
                        spot("v" .. uid, { uid = uid, who = UnitName_(uid), chance = 100, zone = c[3],
                            zoneName = ZoneName(c[3]), spawns = 1, kind = "vendor" })
                        break
                    end
                end
            end
        end
    end
    -- mobs looted here (or shared) that pfQuest doesn't list for this item: Epoch's own drops
    for npc, l in pairs(learned) do
        local known = false
        for _, s in ipairs(spots) do if s.uid == npc then known = true end end
        if not known and l.kills > 0 then
            if units[npc] then
                addUnit(npc, 100 * l.count / l.kills)
            else
                spot("l" .. npc, { uid = npc, who = l.name, chance = 100 * l.count / l.kills, zoneName = l.zone,
                    spawns = 1, est = l.kills, seen = true, kind = "mob", noMap = true })
            end
        end
    end
    -- AtlasLoot bosses pfQuest doesn't know
    for _, b in ipairs(LootCodexSources and LootCodexSources.boss and LootCodexSources.boss[id] or {}) do
        local who = b[1] ~= "" and b[1] or b[2]
        local dup = false
        for _, s in ipairs(spots) do if s.who == who then dup = true end end
        if not dup and not who:find("^Trash") and LC.InstanceOnServer(b[2]) then
            spot("b" .. who, { who = who, chance = b[3] or 0, dungeon = b[2], zoneName = b[2], spawns = 1,
                rank = "3", kind = "mob", noMap = true })
        end
    end
    for _, s in ipairs(spots) do
        -- (a mob only known from kills: how often it was killed stands in for how many there are)
        local n = math.min(math.max(s.spawns or 1, s.est or 0), 25)
        local mult = (s.kind == "mob" and LevelMult(s.lo, s.hi) or 1) * (RANK_MULT[s.rank] or 1)
        if s.dungeon then mult = mult * 0.35 end
        if s.kind == "object" then mult = mult * 0.3 end      -- chests: slow respawns, often locked
        if s.kind == "vendor" then
            s.score = 1e6                         -- buying it beats farming it
        else
            s.score = math.max(s.chance or 0, 0.01) * (1 + math.sqrt(n)) * mult
        end
        s.rankName = RANK_NAME[s.rank]
    end
    table.sort(spots, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return (a.who or "") < (b.who or "")
    end)
    return spots, hasPf and true or false
end

-- pins one farm spot's mob (or object) and opens the map on its zone
function LC.ShowFarmSpot(s)
    if not LC.CanShowOnMap() then
        Print("turn on map pins in /codex settings (needs pfQuest) to see farm spots on the map.")
        return
    end
    if s.noMap or not (s.uid or s.oid) then
        Print((s.who or "?") .. ": pfQuest has no map position for it" .. (s.zoneName and (" (" .. s.zoneName .. ")") or "") .. ".")
        return
    end
    if s.oid then
        pfMap:DeleteNode(PIN_TAG)
        pfDatabase:SearchObjectID(s.oid, { addon = PIN_TAG })
        pfMap:UpdateNodes()
        if s.zone and OnWorldMap(s.zone) then pfMap:ShowMapID(s.zone) end
        return
    end
    LC.ShowMobOnMap(s.uid, s.who)
    if s.zone and OnWorldMap(s.zone) then pfMap:ShowMapID(s.zone)
    elseif s.dungeon then
        local z = EntranceZone(s.dungeon)
        if z then pfMap:ShowMapID(z) end
    end
end

-- pins every wishlist item, then opens the zone where the most of them are best found
function LC.ShowWishlistOnMap()
    if not LC.CanShowOnMap() then return end
    pfMap:DeleteNode(PIN_TAG)
    wipe(Tracked())
    for id in pairs(Store("wish")) do Track("i", id) end
    TrackChanged()
    local votes, first = {}, {}
    for id in pairs(Store("wish")) do
        pfDatabase:SearchItemID(id, { addon = PIN_TAG })
        for _, p in ipairs(ItemPlaces(id)) do
            if OnWorldMap(p.zone) then
                votes[p.zone] = (votes[p.zone] or 0) + 1
                first[p.zone] = first[p.zone] or p
                break
            end
        end
    end
    local best, n = nil, 0
    for zone, v in pairs(votes) do if v > n then best, n = zone, v end end
    if best then
        pfMap:UpdateNodes()
        pfMap:ShowMapID(best)
        Print(string.format("Showing %s: the best place for %d of your wishlist items.", pfDB.zones.loc[best], n))
    else
        Print("pfQuest can't show anything on your wishlist on the world map.")
    end
end

function LC.ClearMapPins()
    if LootCodexDB then wipe(Tracked()) end
    if pfMap then
        pfMap:DeleteNode(PIN_TAG)
        pfMap:UpdateNodes()
    end
    TrackChanged()
end

-- after a /reload or login pfQuest has none of our pins: put the tracked ones back
local repin = CreateFrame("Frame")
repin:RegisterEvent("PLAYER_ENTERING_WORLD")
repin:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_ENTERING_WORLD")
    if LC.CanShowOnMap() and #Tracked() > 0 then Repin() end
    TrackChanged()
end)

------------------------------------------------------------------------
-- creature alerts: targeting or fighting a mob that drops something on the wishlist puts a
-- raid-warning line on screen ("<mob> drops: [item] (chance)"), a chat line and a sound, and a
-- star on the target frame's portrait for as long as it's targeted.
--
-- Not spammy: each mob (by GUID) is looked at once, and the same kind of mob (NPC id) is announced
-- at most once every MOB_COOLDOWN seconds, so pulling a pack of six Defias only alerts once.
-- Changing the wishlist clears both, so a newly added item is announced straight away.
------------------------------------------------------------------------
local MOB_COOLDOWN = 300
local MOB_SHOWN = 3                -- items named in the alert; the rest are counted
local OURS = 0x3                   -- COMBATLOG_OBJECT_AFFILIATION_MINE | _PARTY: me, my pet, my party
local NPC = 0x800                  -- COMBATLOG_OBJECT_TYPE_NPC
local FRIENDLY = 0x10              -- COMBATLOG_OBJECT_REACTION_FRIENDLY

local lookedAt, lookedCount = {}, 0   -- GUID -> true
local announced = {}                  -- NPC id -> GetTime() of the last alert
local marker

local function DropsText(list)
    local parts = {}
    for i = 1, math.min(#list, MOB_SHOWN) do
        parts[i] = ItemLinkOrName(list[i].id) .. Chance(list[i].chance)
    end
    local s = table.concat(parts, ", ")
    if #list > MOB_SHOWN then s = s .. string.format(" and %d more", #list - MOB_SHOWN) end
    return s
end

-- returns the wished drops (or nil); announces them unless this mob or its kind was done recently
local function CheckMob(guid, name, force)
    if not guid or not LootCodexDB then return nil end
    if not force then
        if not LootCodexDB.wishMobAlerts or lookedAt[guid] then return nil end
        lookedAt[guid] = true
        lookedCount = lookedCount + 1
        if lookedCount > 3000 then wipe(lookedAt); lookedCount = 0 end
    end
    local npc = LC.NpcId and LC.NpcId(guid)
    local list = npc and LC.WishedDrops and LC.WishedDrops(npc, name)
    if not list then return nil end
    local now = GetTime()
    if not force and announced[npc] and now - announced[npc] < MOB_COOLDOWN then return list end
    announced[npc] = now
    local msg = STAR .. " " .. (name or "This creature") .. " drops " .. DropsText(list)
    if force then
        Print(msg)          -- /codex wishcheck: you asked, so always answer (in chat, quietly)
    else
        Announce(msg)
    end
    return list
end

-- the star on the target frame: shown while the target drops something wished, no cooldown
local function UpdateMarker()
    if not marker then
        if not TargetFrame then return end
        marker = CreateFrame("Frame", "LootCodexWishMarker", TargetFrame)   -- no mouse: never blocks clicks
        marker:SetFrameLevel(TargetFrame:GetFrameLevel() + 5)
        marker:SetSize(20, 20)
        marker:SetPoint("CENTER", TargetFramePortrait or TargetFrame, "BOTTOMLEFT", 6, 6)
        local t = marker:CreateTexture(nil, "OVERLAY")
        t:SetAllPoints()
        t:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1")
    end
    local show = LootCodexDB and LootCodexDB.wishMobAlerts and UnitExists("target") and not UnitIsPlayer("target")
        and LC.NpcId and LC.WishedDrops and LC.WishedDrops(LC.NpcId(UnitGUID("target")), UnitName("target"))
    if show then marker:Show() else marker:Hide() end
end
LC.UpdateWishMarker = UpdateMarker

function LC.ForgetMobAlerts()
    wipe(lookedAt)
    lookedCount = 0
    wipe(announced)
    UpdateMarker()
end

-- /codex wishcheck: what the current target drops from the wishlist, announced even if it just was
function LC.WishCheckTarget()
    if not UnitExists("target") or UnitIsPlayer("target") or not LC.NpcId(UnitGUID("target")) then
        Print("target a creature first, then /codex wishcheck.")
        return
    end
    if not CheckMob(UnitGUID("target"), UnitName("target"), true) then
        local n = 0
        for _ in pairs(Store("wish")) do n = n + 1 end
        Print(UnitName("target") .. " (NPC " .. LC.NpcId(UnitGUID("target")) .. ") drops nothing from your wishlist ("
            .. n .. " item" .. (n == 1 and "" or "s") .. ") as far as pfQuest, AtlasLoot and your loot records know.")
    end
end

local mob = CreateFrame("Frame")
mob:RegisterEvent("PLAYER_LOGIN")
mob:RegisterEvent("PLAYER_TARGET_CHANGED")
mob:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
mob:SetScript("OnEvent", function(self, event, ...)
    if event == "COMBAT_LOG_EVENT_UNFILTERED" then
        -- 3.3.5 layout: timestamp, subevent, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags
        local _, _, sGUID, sName, sFlags, dGUID, dName, dFlags = ...
        sFlags, dFlags = sFlags or 0, dFlags or 0
        if bit.band(sFlags, OURS) > 0 and bit.band(dFlags, NPC) > 0 and bit.band(dFlags, FRIENDLY) == 0 then
            if not lookedAt[dGUID] then CheckMob(dGUID, dName) end
        elseif bit.band(dFlags, OURS) > 0 and bit.band(sFlags, NPC) > 0 and bit.band(sFlags, FRIENDLY) == 0 then
            if not lookedAt[sGUID] then CheckMob(sGUID, sName) end
        end
    elseif event == "PLAYER_TARGET_CHANGED" then
        if UnitExists("target") and not UnitIsPlayer("target") and not UnitIsDead("target") then
            CheckMob(UnitGUID("target"), UnitName("target"))
        end
        UpdateMarker()
    elseif event == "PLAYER_LOGIN" then
        -- makes the star frame and builds the creature drop index now, behind the loading screen,
        -- so the first target or pull doesn't stutter
        UpdateMarker()
        if LootCodexDB and LootCodexDB.wishMobAlerts and next(Store("wish")) and LC.UnitDropIndex then
            LC.UnitDropIndex()
        end
    end
end)
