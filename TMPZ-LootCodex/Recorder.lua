-- Learn as you play: records what this account sees drop, what vendors sell and what quests
-- reward, into LootCodexLog (account-wide SavedVariables). Sync.lua shares the same records
-- with guild and group members running Loot Codex.
--
-- Everything is one record per fact, keyed so the same fact from two people is stored once:
--   "K"..corpseGUID.."@"..lootTime   a looted corpse  {t="K", npc, name, zone, items="id,id,...", inst, cls}
--                            (older versions keyed "K"..corpseGUID alone, which repeats every dungeon
--                            run -- see SAME_CORPSE; those keys are still read)
--                            inst = the instance it died in, cls = w world boss, s skull, r rare, e elite, n normal
--   "E"..player..":"..npc..":"..time   n corpses of one mob that had no items (money only), counted
--                            together and saved every few minutes  {t="E", npc, name, zone, n, inst, cls}.
--                            They only add kills, which keeps learned drop chances right without
--                            one stored and shared record per empty corpse. Older versions ignore them.
--   "V"..npc..":"..item      a vendor sells   {t="V", npc, name, zone, item}
--   "Q"..title..":"..item    a quest rewards  {t="Q", title, zone, item, how}  how 1 reward, 2 choice
--   "T"..item..":"..prof     a trainer teaches the recipe for item at that skill  {t="T", prof, item, rank}
-- rt = when this client learned it (drives catch-up sync); src = who sent it (nil = recorded here).

LootCodex = LootCodex or {}
local LC = LootCodex

local log                       -- LootCodexLog
local shared                    -- LootCodexShared.rec (SharedLog.lua, merged offline)
local mobs, itemMobs, itemVendors, itemQuests = {}, {}, {}, {}
local trainerReq = {}           -- profession -> { crafted item -> skill a trainer asks for }
local counts = { mobs = 0, vendors = 0, quests = 0, records = 0, received = 0, senders = 0 }
local senders = {}
local finds, findsDirty = nil, true   -- New Finds (LC.Discoveries), rebuilt after new kills
local fishCounter = 0
local EMPTY_FLUSH = 300         -- seconds between saving/sharing the counted empty corpses
local emptyPending = {}         -- npc -> the "E" record being counted
local emptySeen = {}            -- guid -> time(): empty corpses already counted (see SAME_CORPSE)

local function ItemId(link)
    return link and tonumber(link:match("item:(%d+)"))
end

-- creature GUIDs in 3.3.5 are 0xF130 + 6-digit entry + 6-digit spawn counter (0xF150 for vehicles)
local function NpcId(guid)
    if not guid then return nil end
    local kind = guid:sub(3, 5)
    if kind ~= "F13" and kind ~= "F15" then return nil end
    return tonumber(guid:sub(7, 12), 16)
end

local function Zone() return GetRealZoneText() or "" end

------------------------------------------------------------------------
-- Skinning, herb gathering and mining a corpse open a loot window on it just like looting it does,
-- and so do herb/ore nodes, chests, disenchanting or pickpocketing while a corpse is still targeted:
-- before 2.0 all of that was recorded as the mob's drops (Thick Leather "dropped" by yetis). A loot
-- window that follows one of these casts by the player isn't a kill.
------------------------------------------------------------------------
local GATHER_SPELLS = { 8613, 2366, 2575, 3365, 13262, 31252, 51005, 921 }  -- Skinning, Herb Gathering, Mining,
local gatherNames                                                           -- Opening, Disenchant, Prospecting,
local function GatherNames()                                                -- Milling, Pick Pocket
    if not gatherNames then
        gatherNames = {}
        for _, id in ipairs(GATHER_SPELLS) do
            local name = GetSpellInfo and GetSpellInfo(id)
            if name then gatherNames[name] = true end
        end
    end
    return gatherNames
end
local gatherAt                  -- GetTime() of the player's last gathering cast, until its loot opens
local GATHER_WINDOW = 10        -- seconds from sending the cast to the loot window (long casts at low skill)

-- Records from before 2.0 (and from older clients) can't say how the window was opened. One whose
-- items are ALL gathering materials (leather, hides, scales, herbs, ore, stone, and gems with ore) is
-- taken to be gathering; these materials also drop from mobs often enough that a record holding one
-- of them is kept (Epoch's loot tables, 2026-12-10: removes ~1,600 of 37,800 kills, ~60 of them real).
local ALSO_DROPS = { [765] = true, [785] = true, [2447] = true, [2449] = true, [2450] = true, [2452] = true, [2453] = true, [2771] = true, [2772] = true, [2835] = true, [2836] = true, [2838] = true, [3356] = true, [3357] = true, [3358] = true, [3818] = true, [3857] = true, [4461] = true, [5082] = true, [5784] = true, [5785] = true, [6987] = true, [7912] = true, [8150] = true, [8153] = true, [8167] = true, [8169] = true, [11370] = true, [12809] = true, [18562] = true, [19726] = true, [19767] = true, [19768] = true, [22202] = true, [64918] = true, [64937] = true, [90104] = true }
local GATHER_SUBCLASS = { Leather = true, Herb = true, ["Metal & Stone"] = true }

local function GatherKind(id)
    local data = LootCodexData
    local r = data and data.items and data.items[id]
    if not r or not data.enum then return nil end
    local class, sub = data.enum.class[r[5]], data.enum.subclass[r[6]]
    if class == "Trade Goods" and GATHER_SUBCLASS[sub] then return sub end
    if class == "Gem" then return "Gem" end
end

-- nil when the item data isn't loaded yet (then nothing is judged)
local function GatherOnly(r)
    if r.t ~= "K" or not (LootCodexData and LootCodexData.items) then return nil end
    local any, gem, ore = false, false, false
    for id in (r.items or ""):gmatch("%d+") do
        id = tonumber(id)
        local kind = GatherKind(id)
        if not kind or ALSO_DROPS[id] then return false end
        any = true
        if kind == "Gem" then gem = true elseif kind == "Metal & Stone" then ore = true end
    end
    return any and (not gem or ore)
end

local CLS_RANK = { n = 1, e = 2, r = 3, s = 4, w = 5 }

-- the dungeon or raid you are in (its map name), nil outside instances
local function Instance()
    local name, kind = GetInstanceInfo()
    if kind == "party" or kind == "raid" then return name end
end

local function Classify(unit)
    local c = UnitClassification(unit)
    if c == "worldboss" then return "w" end
    if UnitLevel(unit) == -1 then return "s" end
    if c == "rare" or c == "rareelite" then return "r" end
    if c == "elite" then return "e" end
    return "n"
end

-- "^", "~" and "|" separate fields on the wire and in chat escapes; names never need them
function LC.Clean(s) return (tostring(s or ""):gsub("[%^~|]", "")) end

------------------------------------------------------------------------
-- index: what the tooltip asks for, kept up to date record by record
------------------------------------------------------------------------
local function Index(r)
    counts.records = counts.records + 1
    if r.src then
        counts.received = counts.received + 1
        if not senders[r.src] then senders[r.src] = true; counts.senders = counts.senders + 1 end
    end
    if r.t == "K" or r.t == "E" then
        local m = mobs[r.npc]
        if not m then
            m = { name = r.name, zone = r.zone, kills = 0, items = {}, myKills = 0, myItems = {} }
            mobs[r.npc] = m
            counts.mobs = counts.mobs + 1
        end
        local n = r.t == "E" and (tonumber(r.n) or 1) or 1
        m.kills = m.kills + n
        if not r.src then m.myKills = m.myKills + n end       -- this account's own, for the kill counts shown
        m.inst = m.inst or r.inst
        if r.cls and (CLS_RANK[r.cls] or 0) > (CLS_RANK[m.cls] or 0) then m.cls = r.cls end
        if r.src then m.shared = true end
        for id in (r.items or ""):gmatch("%d+") do
            id = tonumber(id)
            m.items[id] = (m.items[id] or 0) + 1
            if not r.src then m.myItems[id] = (m.myItems[id] or 0) + 1 end
            itemMobs[id] = itemMobs[id] or {}
            itemMobs[id][r.npc] = true
        end
        for id in pairs(m.items) do LC.ForgetSources(id) end   -- the kill count changed every chance
        findsDirty = true
        if LC.ForgetUnitDrops then LC.ForgetUnitDrops() end
        if LC.ForgetLearnedBosses then LC.ForgetLearnedBosses() end
    elseif r.t == "V" then
        local t = itemVendors[r.item] or {}
        itemVendors[r.item] = t
        if not t[r.npc] then counts.vendors = counts.vendors + 1 end
        t[r.npc] = { name = r.name, zone = r.zone, shared = r.src ~= nil }
        LC.ForgetSources(r.item)
    elseif r.t == "Q" then
        local t = itemQuests[r.item] or {}
        itemQuests[r.item] = t
        if not t[r.title] then counts.quests = counts.quests + 1 end
        t[r.title] = { zone = r.zone, choice = r.how == 2, shared = r.src ~= nil }
        LC.ForgetSources(r.item)
    elseif r.t == "T" then
        trainerReq[r.prof] = trainerReq[r.prof] or {}
        trainerReq[r.prof][r.item] = r.rank
        LC.ForgetSources(r.item)
    end
end

-- the skill a trainer asks for to learn the recipe that makes item (nil = no trainer seen yet)
function LC.TrainerReq(prof, item) return trainerReq[prof] and trainerReq[prof][item] end

------------------------------------------------------------------------
-- telling corpses apart. A creature's GUID is NOT unique over time on TrinityCore: every dungeon run
-- is a new map that numbers its creatures from 1 again (Map::GetGuidSequenceGenerator is per map), so
-- a boss gets the same GUID every run, and continents start over after a server restart. Keyed by
-- GUID alone, every later run of a dungeon looked like the first one and was thrown away.
-- So a corpse is its GUID plus when it was looted ("K"..guid.."@"..time), and the same GUID looted
-- again within SAME_CORPSE seconds (a second group member opening it, re-opening a loot window, the
-- same record arriving twice) is the same corpse. Runs of a dungeon are much further apart than that.
------------------------------------------------------------------------
local SAME_CORPSE = 1200
local corpses = {}              -- guid -> { loot time, ... } for every kill record known

-- the GUID and loot time a corpse key stands for; old keys ("K"..guid) carry no time, so the
-- record's own time stands in
local function CorpseOf(key, r)
    local guid, kt = key:match("^K(0x%x+)@(%d+)$")
    if guid then return guid, tonumber(kt) end
    guid = key:match("^K(0x%x+)$")
    if guid then return guid, r and r.rt or 0 end
end

local function NoteCorpse(key, r)
    local guid, kt = CorpseOf(key, r)
    if not guid then return end
    corpses[guid] = corpses[guid] or {}
    table.insert(corpses[guid], kt)
end

local function SameCorpse(guid, kt)
    for _, t in ipairs(corpses[guid] or {}) do
        if math.abs(t - kt) < SAME_CORPSE then return true end
    end
    return false
end

local function Reindex()
    wipe(mobs); wipe(itemMobs); wipe(itemVendors); wipe(itemQuests); wipe(senders); wipe(trainerReq)
    wipe(corpses)
    for k in pairs(counts) do counts[k] = 0 end
    for key, r in pairs(shared) do
        if not log.rec[key] then
            r.src = r.src or "shared file"
            Index(r)
            NoteCorpse(key, r)
        end
    end
    for key, r in pairs(log.rec) do
        Index(r)
        NoteCorpse(key, r)
    end
    LC.ForgetSources()
end

-- GM-only places: loot there is GMs testing (spawning bosses to check their drops), not real data.
-- Never recorded, never accepted from others, and cleared out of the saved log at load.
local IGNORED_ZONES = { ["GM Island"] = true }

-- What a shared record teaches that wasn't known, for the minimap badge's list of finds -- or nil.
-- Every record still counts (kills, drop chances); only real news is listed:
--   a kill: just the items nobody had recorded from that mob and pfQuest doesn't list for it, so the
--           tenth "Defias Pillager dropped Linen Cloth" (and every kill with no items) stays quiet
--   a vendor item pfQuest already lists for that vendor: quiet
--   quest rewards and trainer recipes are keyed one per fact already, so a new one is always news
local function NewFind(r)
    if r.t == "E" then return nil end
    if r.t == "K" then
        local m = mobs[r.npc]
        local pf = LC.UnitDropIndex and type(r.npc) == "number" and LC.UnitDropIndex()[r.npc]
        local new = {}
        for id in (r.items or ""):gmatch("%d+") do
            local n = tonumber(id)
            if not (m and m.items[n]) and not (pf and pf[n]) then new[#new + 1] = id end
        end
        if #new == 0 then return nil end
        local copy = {}
        for k, v in pairs(r) do copy[k] = v end
        copy.items = table.concat(new, ",")
        return copy
    end
    if r.t == "V" then
        local d = pfDB and pfDB.items and pfDB.items.data and pfDB.items.data[r.item]
        if type(d) == "table" and d.V and d.V[r.npc] then return nil end
    end
    return r
end

-- Adds a record unless it is already known. src = sender's name, nil when recorded here.
-- live = it arrived as a live share (guild/group broadcast), not a whispered catch-up.
function LC.AddRecord(key, r, src, live)
    if r.zone and IGNORED_ZONES[r.zone] then return false end
    -- Clients older than 1.5.7 key a kill by the corpse GUID alone ("K0x..."), and a dungeon boss has
    -- the same GUID every run, so a live share of today's kill collided with an old run's record and
    -- was dropped (Melisandre Scourgebane, 2026-11-15). A live share is a kill that just happened:
    -- give it the arrival time like our own keys. Catch-ups (whispered) keep the old key, because those
    -- resend whole logs and re-timing them would count the same old kill again on every sync.
    if live and src and r.t == "K" then
        local g = key:match("^K(0x%x+)$")
        if g then key = "K" .. g .. "@" .. time() end
    end
    if log.rec[key] or shared[key] then return false end
    if src and log.ignore[src] then return false end
    if src and LC.Retracted and LC.Retracted(key, src) then return false end   -- GM / test data (Retract.lua)
    if src and GatherOnly(r) then return false end      -- an older client's skinning/gathering "drop"
    local guid, kt = CorpseOf(key, { rt = time() })
    if guid and SameCorpse(guid, kt) then return false end
    r.rt, r.src = time(), src
    log.rec[key] = r
    local find = src and LC.NoteShared and NewFind(r)     -- decided before Index adds it
    Index(r)
    NoteCorpse(key, r)
    if find then LC.NoteShared(find, src) end
    return true
end

------------------------------------------------------------------------
-- what other players' TMPZ-LootCodex has sent since you last looked (the minimap button's badge)
------------------------------------------------------------------------
local SHARED_RECENT = 6

local function ItemName(id)
    local name = GetItemInfo(id)
    local r = not name and LC.Item and LC.Item(id)
    return name or (r and r[1]) or ("item " .. id)
end

local function DescribeRecord(r)
    if r.t == "K" then
        local names = {}
        for id in (r.items or ""):gmatch("%d+") do
            if #names < 2 then names[#names + 1] = ItemName(tonumber(id)) end
        end
        return (r.name or "?") .. " dropped " .. (#names > 0 and table.concat(names, ", ") or "nothing")
    elseif r.t == "E" then
        return (r.name or "?") .. ": " .. (r.n or 1) .. " more kill" .. ((r.n or 1) == 1 and "" or "s") .. " with no items"
    elseif r.t == "V" then
        return (r.name or "?") .. " sells " .. ItemName(r.item)
    elseif r.t == "Q" then
        return "\"" .. (r.title or "?") .. "\" rewards " .. ItemName(r.item)
    elseif r.t == "T" then
        return (r.prof or "?") .. " trainer: " .. ItemName(r.item) .. " at " .. (r.rank or "?")
    end
    return r.text or "?"
end

-- r: a record, or { text = "..." } for anything else; from: the sender's name
function LC.NoteShared(r, from)
    local db = LootCodexDB
    if not db then return end
    db.sharedUnseen = (db.sharedUnseen or 0) + 1
    db.sharedRecent = db.sharedRecent or {}
    table.insert(db.sharedRecent, 1, { text = DescribeRecord(r), from = from, t = time() })
    while #db.sharedRecent > SHARED_RECENT do table.remove(db.sharedRecent) end
    if LC.UpdateSharedBadge then LC.UpdateSharedBadge() end
end

function LC.SharedUnseen() return LootCodexDB and LootCodexDB.sharedUnseen or 0 end
function LC.SharedRecent() return LootCodexDB and LootCodexDB.sharedRecent or {} end

function LC.MarkSharedSeen()
    if LootCodexDB then LootCodexDB.sharedUnseen = 0 end
    if LC.UpdateSharedBadge then LC.UpdateSharedBadge() end
end

function LC.Records() return log and log.rec or {} end

------------------------------------------------------------------------
-- wire format, shared with Sync.lua
------------------------------------------------------------------------
function LC.Encode(key, r)
    local C = LC.Clean
    if r.t == "K" then
        -- inst and cls ride at the end: older versions read the first six fields and ignore the rest
        return table.concat({ "K", key:sub(2), r.npc, C(r.name), C(r.zone), r.items or "", C(r.inst), r.cls or "" }, "^")
    elseif r.t == "E" then
        return table.concat({ "E", key:sub(2), r.npc, C(r.name), C(r.zone), r.n or 1, C(r.inst), r.cls or "" }, "^")
    elseif r.t == "V" then
        return table.concat({ "V", r.npc, C(r.name), C(r.zone), r.item }, "^")
    elseif r.t == "Q" then
        return table.concat({ "Q", C(r.title), C(r.zone), r.item, r.how }, "^")
    elseif r.t == "T" then
        return table.concat({ "T", C(r.prof), r.item, r.rank }, "^")
    end
end

function LC.Decode(s)
    local f = {}
    for part in (s .. "^"):gmatch("([^%^]*)%^") do f[#f + 1] = part end
    local t = f[1]
    if t == "K" and #f >= 6 and f[2] ~= "" then
        return "K" .. f[2], { t = "K", npc = tonumber(f[3]) or f[3], name = f[4], zone = f[5], items = f[6],
            inst = f[7] ~= "" and f[7] or nil, cls = CLS_RANK[f[8] or ""] and f[8] or nil }
    elseif t == "E" and #f >= 6 and f[2] ~= "" and tonumber(f[3]) then
        local n = tonumber(f[6])
        if not n or n < 1 or n > 500 then return nil end
        return "E" .. f[2], { t = "E", npc = tonumber(f[3]), name = f[4], zone = f[5], n = math.floor(n),
            inst = f[7] ~= "" and f[7] or nil, cls = CLS_RANK[f[8] or ""] and f[8] or nil }
    elseif t == "V" and #f >= 5 and tonumber(f[5]) then
        local npc = tonumber(f[2]) or f[2]
        return "V" .. npc .. ":" .. f[5], { t = "V", npc = npc, name = f[3], zone = f[4], item = tonumber(f[5]) }
    elseif t == "Q" and #f >= 5 and tonumber(f[4]) and f[2] ~= "" then
        return "Q" .. f[2] .. ":" .. f[4], { t = "Q", title = f[2], zone = f[3], item = tonumber(f[4]), how = tonumber(f[5]) or 1 }
    elseif t == "T" and #f >= 4 and tonumber(f[3]) and tonumber(f[4]) and f[2] ~= "" then
        return "T" .. f[3] .. ":" .. f[2], { t = "T", prof = f[2], item = tonumber(f[3]), rank = tonumber(f[4]) }
    end
end

------------------------------------------------------------------------
-- recording
------------------------------------------------------------------------
local function Learned(key, r)
    if LC.AddRecord(key, r) and LC.ShareLive then LC.ShareLive(LC.Encode(key, r)) end
end

local function CorpseUnit()
    for _, unit in ipairs({ "mouseover", "target" }) do
        if UnitExists(unit) and UnitIsDead(unit) and not UnitIsPlayer(unit) then return unit end
    end
end

-- The last dead creature under the mouse or targeted. The loot window opens a moment after the click
-- (the server answers first), and by then the mouse has often moved off the corpse; with a player
-- targeted (a healer on the tank) neither unit is the corpse any more and the loot went unrecorded
-- (Melisandre Scourgebane's Scarlet Chestpiece, 2026-11-15). So the corpse is remembered here.
local CORPSE_MEMORY = 5          -- seconds between seeing the corpse and its loot window opening
local recentCorpse
local function NoteCorpseUnit(unit)
    if UnitExists(unit) and UnitIsDead(unit) and not UnitIsPlayer(unit) then
        local g = UnitGUID(unit)
        if NpcId(g) then
            recentCorpse = { guid = g, name = UnitName(unit), cls = Classify(unit), at = GetTime() }
        end
    end
end

local function OnLoot()
    local key, npc, name, cls, guid
    local now = time()
    if gatherAt then
        local recent = GetTime() - gatherAt <= GATHER_WINDOW
        gatherAt = nil
        if recent then return end                     -- skinning, a node, a chest...: not a kill
    end
    if IsFishingLoot() then
        fishCounter = fishCounter + 1
        npc, name = "fishing:" .. Zone(), "Fishing"
        key = "K" .. "F" .. LC.Clean(UnitName("player")) .. now .. fishCounter
    else
        local unit = CorpseUnit()
        if unit and NpcId(UnitGUID(unit)) then
            guid, name, cls = UnitGUID(unit), UnitName(unit), Classify(unit)
        elseif recentCorpse and GetTime() - recentCorpse.at <= CORPSE_MEMORY then
            guid, name, cls = recentCorpse.guid, recentCorpse.name, recentCorpse.cls
        end
        npc = NpcId(guid)
        if not npc then return end
        -- GUID + loot time: the GUID alone repeats every dungeon run (see SAME_CORPSE)
        key = "K" .. guid .. "@" .. now
        if SameCorpse(guid, now) then return end      -- this corpse is already recorded
    end
    local ids = {}
    for slot = 1, GetNumLootItems() do
        if LootSlotIsItem(slot) then
            local id = ItemId(GetLootSlotLink(slot))
            if id then ids[#ids + 1] = id end
        end
    end
    if #ids == 0 and key:sub(2, 2) ~= "F" then
        -- money only: counted with the mob's other empty corpses (see FlushEmpty), unless this corpse was
        -- already recorded with items (it's been opened before and the items taken)
        if emptySeen[guid] and now - emptySeen[guid] < SAME_CORPSE then return end
        emptySeen[guid] = now
        local p = emptyPending[npc]
        if not p then
            p = { t = "E", npc = npc, name = name, zone = Zone(), n = 0, inst = cls and Instance(), cls = cls }
            emptyPending[npc] = p
        end
        p.n = p.n + 1
        if cls and (CLS_RANK[cls] or 0) > (CLS_RANK[p.cls] or 0) then p.cls = cls end
        return
    end
    Learned(key, { t = "K", npc = npc, name = name, zone = Zone(), items = table.concat(ids, ","),
        inst = cls and Instance(), cls = cls })
end

-- saves (and shares) the empty corpses counted since the last call: one record per mob
local function FlushEmpty()
    if not next(emptyPending) then return end
    local me, now = LC.Clean(UnitName("player")), time()
    for npc, p in pairs(emptyPending) do
        Learned("E" .. me .. ":" .. npc .. ":" .. now, p)
    end
    wipe(emptyPending)
end

local function OnMerchant()
    local npc = NpcId(UnitGUID("npc"))
    if not npc then return end
    local name, zone = UnitName("npc"), Zone()
    for i = 1, GetMerchantNumItems() do
        local id = ItemId(GetMerchantItemLink(i))
        if id then Learned("V" .. npc .. ":" .. id, { t = "V", npc = npc, name = name, zone = zone, item = id }) end
    end
end

-- a profession trainer lists every recipe with the skill it needs; the trainer window's filters are
-- opened up for the read and put back afterwards
local function OnTrainer()
    if not GetNumTrainerServices or not GetTrainerServiceSkillReq then return end
    local saved = {}
    for _, kind in ipairs({ "available", "unavailable", "used" }) do
        saved[kind] = GetTrainerServiceTypeFilter(kind) and true or false   -- (nil would vanish from pairs)
        if not saved[kind] then SetTrainerServiceTypeFilter(kind, 1) end
    end
    for i = 1, GetNumTrainerServices() do
        local prof, rank = GetTrainerServiceSkillReq(i)
        local link = GetTrainerServiceItemLink and GetTrainerServiceItemLink(i)
        local id = link and ItemId(link)
        rank = tonumber(rank)
        if prof and rank and id then
            local key = "T" .. id .. ":" .. LC.Clean(prof)
            local old = log.rec[key]
            if old and old.rank ~= rank then log.rec[key] = nil end      -- the trainer changed it: replace
            Learned(key, { t = "T", prof = LC.Clean(prof), item = id, rank = rank })
        end
    end
    for kind, was in pairs(saved) do
        if not was then SetTrainerServiceTypeFilter(kind, 0) end
    end
end

local function OnQuest()
    local title = LC.Clean(GetTitleText())
    if title == "" then return end
    local zone = Zone()
    for _, kind in ipairs({ "reward", "choice" }) do
        local n = kind == "reward" and GetNumQuestRewards() or GetNumQuestChoices()
        for i = 1, n do
            local id = ItemId(GetQuestItemLink(kind, i))
            if id then
                Learned("Q" .. title .. ":" .. id,
                    { t = "Q", title = title, zone = zone, item = id, how = kind == "reward" and 1 or 2 })
            end
        end
    end
end

------------------------------------------------------------------------
-- lookups used by Sources.lua and the window
------------------------------------------------------------------------
function LC.LearnedFor(id)
    local list
    local function put(e) list = list or {}; list[#list + 1] = e end
    for npc in pairs(itemMobs[id] or {}) do
        local m = mobs[npc]
        put({ kind = "L", npc = npc, name = m.name, zone = m.zone, count = m.items[id], kills = m.kills, shared = m.shared })
    end
    for _, v in pairs(itemVendors[id] or {}) do
        put({ kind = "V", name = v.name, zone = v.zone, shared = v.shared })
    end
    for title, q in pairs(itemQuests[id] or {}) do
        put({ kind = "Q", name = title, zone = q.zone, choice = q.choice, shared = q.shared })
    end
    return list
end

-- Bosses learned from kills, for the Dungeons tab: mobs looted inside a dungeon that are a world boss,
-- skull level, a rare that's new to pfQuest or drops a blue (Reborn's Dootch in the Stockade), or that
-- pfQuest ranks Boss and drops a blue. Plain elites never count on their own, however good their loot:
-- /codex boss adds (or removes) one by hand (LootCodexDB.bossMarks, npc -> true in / false out).
-- Records from before 1.6 have no instance: their zone stands in.
--
-- BOSSES ships Reborn bosses confirmed by hand that none of the rules above can spot (a new boss the
-- game calls a plain elite, unknown to pfQuest). They count as marked for everyone, show under their
-- dungeon even before anyone has looted them, and /codex boss still takes one off a player's own list.
local BOSSES = {
    [50150] = { name = "Melisandre Scourgebane", inst = "Scarlet Monastery" },   -- 2026-11-08
    [45124] = { name = "Magmaw", inst = "Molten Core" },                         -- 2026-11-08
    [45134] = { name = "Moltara", inst = "Molten Core" },                        -- 2026-11-08, replaces Gehennas
    -- real bosses Epoch's AtlasLoot has no table for (found auditing the guild's kills, 2026-11-11)
    [9502]  = { name = "Phalanx", inst = "Blackrock Depths" },
    [9499]  = { name = "Plugger Spazzring", inst = "Blackrock Depths" },
    [9537]  = { name = "Hurley Blackbreath", inst = "Blackrock Depths" },
    [49010] = { name = "Dootch", inst = "Stormwind Stockade" },                  -- Reborn
}
LC.BUILTIN_BOSSES = BOSSES

-- Bosses Reborn took out, by NPC id: left off the Dungeons tab even where pfQuest's classic data
-- still has them.
LC.REMOVED_BOSSES = {
    [12259] = true,     -- Gehennas (Molten Core), replaced by Moltara
}

function LC.LearnedBosses()
    local out = {}
    local units = pfDB and pfDB.units and pfDB.units.data
    local marks = {}
    for npc in pairs(BOSSES) do marks[npc] = true end
    for npc, v in pairs(LootCodexDB and LootCodexDB.bossMarks or {}) do marks[npc] = v end
    for npc, b in pairs(BOSSES) do
        if not mobs[npc] and marks[npc] then
            out[#out + 1] = { npc = npc, name = b.name, inst = b.inst, inInstance = true, marked = true,
                kills = 0, items = {}, new = true }
        end
    end
    -- where a boss is filed: the dungeon it was marked in with /codex boss, else the built-in list's,
    -- else where it was looted. Kills recorded somewhere else (a GM spawning it on GM Island to test
    -- its loot) then still count towards its drops without moving it out of its dungeon.
    local homes = LootCodexDB and LootCodexDB.bossInst or {}
    for npc, m in pairs(mobs) do
        local home = homes[npc] or (BOSSES[npc] and BOSSES[npc].inst)
        local where = home or m.inst or m.zone
        if type(npc) == "number" and where and where ~= "" and marks[npc] ~= false then
            local blue = false
            for id in pairs(m.items) do
                local r = LC.Item and LC.Item(id)
                local q, slot
                if r then q, slot = r[2], r[7] else
                    local _, _, iq, _, _, _, _, _, equip = GetItemInfo(id)
                    q, slot = iq, equip and equip ~= "" and 1 or 0
                end
                if (q or 0) >= 3 and (slot or 0) ~= 0 then blue = true end
            end
            local u = units and units[npc]
            -- a rare spawn counts when it's new to pfQuest (Reborn's, like Dootch) or drops a blue
            local boss = marks[npc] or m.cls == "w" or m.cls == "s"
                or (m.cls == "r" and (blue or (units and not u)))
                or (blue and u and u.rnk == "3")
            if boss then
                out[#out + 1] = { npc = npc, name = m.name, inst = where, inInstance = home ~= nil or m.inst ~= nil,
                    rare = m.cls == "r",
                    marked = marks[npc],
                    kills = m.kills, items = m.items,
                    shared = m.shared, new = units ~= nil and not u }
            end
        end
    end
    return out
end

-- /codex boss: flips whether npc is listed as a boss. Returns the new state, the mob's name and where
-- it was looted (nil when nobody has looted it yet: it shows up after the first kill).
function LC.ToggleBossMark(npc, name)
    LootCodexDB.bossMarks = LootCodexDB.bossMarks or {}
    local listed = false
    for _, b in ipairs(LC.LearnedBosses()) do if b.npc == npc then listed = true end end
    LootCodexDB.bossMarks[npc] = not listed
    if LC.ForgetLearnedBosses then LC.ForgetLearnedBosses() end
    local m, b = mobs[npc], BOSSES[npc]
    return not listed, m and m.name or name, m and (m.inst or m.zone) or (b and b.inst)
end

LC.NpcId = NpcId

-- what this account (and anyone sharing) has looted from one creature: {name, zone, kills, items={id=count}}
function LC.LearnedMob(npc) return mobs[npc] end

-- drops the skinning/gathering loot older versions recorded as kills (see GatherOnly). Runs once the
-- item data has loaded (LootCodex.lua's EnsureData), every session: shared records from older clients
-- keep arriving until everyone has updated.
function LC.PurgeGatherRecords()
    if not log or not (LootCodexData and LootCodexData.items) then return 0 end
    local n = 0
    for key, r in pairs(log.rec) do
        if GatherOnly(r) then log.rec[key] = nil; n = n + 1 end
    end
    if n > 0 then
        Reindex()
        if LC.Activity then LC.Activity(string.format("left out %d skinning/gathering loots that were recorded as drops.", n)) end
    end
    return n
end
LC.GatherOnly = GatherOnly

-- the kill count tooltips SHOW for a creature (drop chances always use everyone's kills):
-- this account's own, or with "Count shared kills" ticked, everyone's. Returns kills, times item dropped.
function LC.ShownKills(m, item)
    if not m then return 0, 0 end
    if LootCodexDB and LootCodexDB.sharedKills then return m.kills or 0, item and m.items[item] or 0 end
    return m.myKills or 0, item and m.myItems and m.myItems[item] or 0
end
function LC.ShownKillsLabel()
    return LootCodexDB and LootCodexDB.sharedKills and "Kills (yours + shared)" or "Your kills"
end
function LC.LearnedMobs() return mobs end

function LC.LearnedHas(id, kind)
    if kind == "L" then return itemMobs[id] ~= nil end
    if kind == "V" then return itemVendors[id] ~= nil end
    if kind == "Q" then return itemQuests[id] ~= nil end
    return false
end

function LC.LearnedCounts() return counts end

------------------------------------------------------------------------
-- New Finds: drops that you or your guild looted which neither pfQuest nor AtlasLoot lists for that
-- creature -- Epoch's own loot. item -> { first = time, by = name or nil (you), count, kills, npc, mob,
-- zone, mobs = number of creatures, newItem = no database lists the item at all }
------------------------------------------------------------------------
function LC.ForgetFinds() findsDirty = true end

local MATERIALS = { Leather = true, Cloth = true, Meat = true, Herb = true, ["Metal & Stone"] = true }

function LC.Discoveries()
    if finds and not findsDirty then return finds end
    if not (LC.KnownDrop and pfDB and pfDB.units and pfDB.units.data) then return nil end   -- needs pfQuest
    finds, findsDirty = {}, false
    local bossData = LootCodexSources and LootCodexSources.boss or {}
    local pfItems = pfDB.items and pfDB.items.data or {}
    local enum = LootCodexData and LootCodexData.enum
    -- not news: junk, gathering materials (skinning loot is recorded like a kill), and anything pfQuest
    -- already lists from many creatures (cloth, common world drops turning up on one more mob)
    local verdict = {}
    local function Boring(id)
        if verdict[id] ~= nil then return verdict[id] end
        local boring = false
        local r = LC.Item and LC.Item(id)
        if r and r[2] == 0 then boring = true end
        if r and enum and MATERIALS[enum.subclass[r[6]] or ""] and enum.class[r[5]] == "Trade Goods" then boring = true end
        local pf = pfItems[id]
        if not boring and type(pf) == "table" then
            if pf.R then boring = true end
            local n = 0
            for _ in pairs(pf.U or {}) do n = n + 1 end
            if n >= 25 then boring = true end
        end
        verdict[id] = boring
        return boring
    end
    local function scan(rec)
        for _, r in pairs(rec) do
            if r.t == "K" and type(r.npc) == "number" and r.items and r.items ~= "" then   -- not fishing
                for id in r.items:gmatch("%d+") do
                    id = tonumber(id)
                    if not Boring(id) and LC.KnownDrop(r.npc, r.name, id) == false then
                        local f = finds[id]
                        if not f then
                            f = { first = r.rt or 0, by = r.src, count = 0, npcs = {}, mobs = 0,
                                newItem = pfItems[id] == nil and bossData[id] == nil }
                            finds[id] = f
                        end
                        f.count = f.count + 1
                        if not f.npcs[r.npc] then f.npcs[r.npc] = true; f.mobs = f.mobs + 1 end
                        if (r.rt or 0) < f.first then f.first, f.by = r.rt or 0, r.src end
                        -- the creature it came from most
                        local m = mobs[r.npc]
                        local n = m and m.items[id] or 0
                        if n > (f.best or 0) then
                            f.best, f.npc, f.mob, f.zone, f.kills = n, r.npc, m.name or r.name, m.zone or r.zone, m.kills
                        end
                    end
                end
            end
        end
    end
    scan(shared)
    scan(log.rec)
    return finds
end

-- drop everything other players sent (optionally only one of them), and stop listening to them
function LC.ForgetShared(who)
    for key, r in pairs(log.rec) do
        if r.src and (not who or r.src:lower() == who:lower()) then log.rec[key] = nil end
    end
    if who then log.ignore[who] = true end
    Reindex()
end

------------------------------------------------------------------------
-- startup
------------------------------------------------------------------------
-- version 1 logs kept totals per mob, which can't be merged without double counting;
-- turn them into one record per kill so nothing already recorded is lost
local function Upgrade()
    if log.version == 2 then return end
    local rec = {}
    local now = time()
    for npc, m in pairs(log.mobs or {}) do
        local per = {}
        for i = 1, m.kills or 0 do per[i] = {} end
        for id, n in pairs(m.items or {}) do
            for i = 1, math.min(n, #per) do table.insert(per[i], id) end
        end
        for i, ids in ipairs(per) do
            rec["Kold:" .. npc .. ":" .. i] = { t = "K", npc = npc, name = m.name, zone = m.zone,
                items = table.concat(ids, ","), rt = now }
        end
    end
    for npc, v in pairs(log.vendors or {}) do
        for id in pairs(v.items or {}) do
            rec["V" .. npc .. ":" .. id] = { t = "V", npc = npc, name = v.name, zone = v.zone, item = id, rt = now }
        end
    end
    for title, q in pairs(log.quests or {}) do
        for id, how in pairs(q.items or {}) do
            rec["Q" .. title .. ":" .. id] = { t = "Q", title = title, zone = q.zone, item = id, how = how, rt = now }
        end
    end
    log.mobs, log.vendors, log.quests = nil, nil, nil
    log.rec = rec
    log.version = 2
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(self, event, ...)
    local arg = ...      -- (a parameter named "arg" next to "..." is hidden by Lua 5.1's implicit arg table)
    if event == "ADDON_LOADED" then
        if arg ~= "TMPZ-LootCodex" then return end
        LootCodexLog = LootCodexLog or { version = 2 }
        log = LootCodexLog
        Upgrade()
        log.realm = log.realm or GetRealmName()
        log.rec = log.rec or {}
        log.ignore = log.ignore or {}
        shared = LootCodexShared and LootCodexShared.rec or {}
        if LC.ApplyRetract then LC.ApplyRetract(log) end       -- drop what a GM account shared by mistake
        for key, r in pairs(log.rec) do
            if r.zone and IGNORED_ZONES[r.zone] then log.rec[key] = nil end
        end
        Reindex()
        self:RegisterEvent("LOOT_OPENED")
        self:RegisterEvent("MERCHANT_SHOW")
        self:RegisterEvent("QUEST_DETAIL")
        self:RegisterEvent("QUEST_COMPLETE")
        self:RegisterEvent("TRAINER_SHOW")
        self:RegisterEvent("PLAYER_LOGOUT")          -- also fires on /reload
        self:RegisterEvent("UPDATE_MOUSEOVER_UNIT")  -- remember corpses (see NoteCorpseUnit)
        self:RegisterEvent("PLAYER_TARGET_CHANGED")
        self:RegisterEvent("UNIT_SPELLCAST_SENT")      -- gathering casts (see GATHER_SPELLS)
        self:RegisterEvent("UNIT_SPELLCAST_FAILED")
        self:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
        if LC.SyncStart then LC.SyncStart(log) end
        return
    end
    if event == "UPDATE_MOUSEOVER_UNIT" then NoteCorpseUnit("mouseover") return end
    if event == "PLAYER_TARGET_CHANGED" then NoteCorpseUnit("target") return end
    if event == "UNIT_SPELLCAST_SENT" or event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        local unit, spell = ...
        if unit == "player" and spell and GatherNames()[spell] then
            gatherAt = event == "UNIT_SPELLCAST_SENT" and GetTime() or nil
        end
        return
    end
    if event == "PLAYER_LOGOUT" then
        FlushEmpty()     -- saved now, shared at the next login's catch-up
        return
    end
    if LootCodexDB and LootCodexDB.record == false then return end
    if event == "LOOT_OPENED" then
        OnLoot()
    elseif event == "MERCHANT_SHOW" then
        OnMerchant()
    elseif event == "TRAINER_SHOW" then
        OnTrainer()
    else
        OnQuest()
    end
end)

local flushWait = EMPTY_FLUSH
ev:SetScript("OnUpdate", function(_, elapsed)
    flushWait = flushWait - elapsed
    if flushWait > 0 then return end
    flushWait = EMPTY_FLUSH
    if log then FlushEmpty() end
end)
LC.FlushEmptyKills = FlushEmpty
