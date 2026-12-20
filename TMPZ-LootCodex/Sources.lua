-- Where an item comes from. Four places are combined:
--   pfQuest's database (pfDB), read live when pfQuest is installed -- mob drops, objects, vendors
--   LootCodexSources (SourcesData.lua, generated) -- crafting, AtlasLoot bosses/reputation/events,
--     stock TrinityCore quest rewards, and which dungeon a mob lives in
--   LootCodexLog (Recorder.lua) -- what this account has actually seen drop, sold or rewarded
-- Nothing is copied out of pfQuest, so Loot Codex works (with fewer sources) without it.

LootCodex = LootCodex or {}
local LC = LootCodex

local RANK = { ["1"] = "Elite", ["2"] = "Rare Elite", ["3"] = "Boss", ["4"] = "Rare" }
local WORLD_DROP_UNITS = 30   -- a reference table this big is a world drop, not a named mob
local TIP_LINES, TIP_LINES_FULL = 6, 15
local BOSS_PREFIX = { [2] = "World boss: ", [3] = "Reputation: ", [4] = "Event: ", [5] = "PvP: " }

-- display order: drops, then crafting, quests, vendors, reputation/events/PvP
local GROUP = { U = 1, O = 1, W = 1, B = 1, L = 1, C = 2, Q = 3, V = 4, R = 5 }

local cache = {}

-- the key held for the longer lists (and, with the mouse wheel, to scroll creature drops); set in Settings
local MORE_KEYS = {
    CTRL = { "Ctrl", function() return IsControlKeyDown() end },
    ALT = { "Alt", function() return IsAltKeyDown() end },
}
function LC.MoreKey()
    local k = LootCodexDB and LootCodexDB.moreKey
    return MORE_KEYS[k] and k or "CTRL"
end
function LC.MoreKeyDown() return MORE_KEYS[LC.MoreKey()][2]() end
function LC.MoreKeyName() return MORE_KEYS[LC.MoreKey()][1] end

local function Static() return LootCodexSources or {} end

local function HasPf()
    return pfDB and pfDB.items and pfDB.items.data and pfDB.units and pfDB.units.data and true or false
end
LC.HasPfQuest = HasPf

function LC.ForgetSources(id)
    if id then cache[id] = nil else wipe(cache) end
end

local function Name(db, id)
    local t = pfDB[db]
    if not t then return nil end
    local names = t.loc or t[GetLocale()] or t.enUS
    return names and names[id]
end

------------------------------------------------------------------------
-- Project Epoch is vanilla only: no Outland, Northrend, Blood Elf or Draenei zones, and none of their
-- dungeons. pfQuest-wotlk merges in its TBC data (~45,000 Outland / Quel'Thalas / Azuremyst spawns),
-- so every mob, vendor and object there is left out of tooltips, farm spots and the map. pfQuest
-- numbers dungeon floors N*10000 + zone. Epoch reuses some later zone IDs for its own places
-- (3820 is Gillijim's Isle, 5014 Baradin Hold, 5016 Tol Barad), so this is a list of what's gone,
-- not of what's left.
------------------------------------------------------------------------
local NOT_ON_SERVER = {
    -- Outland
    [3483] = true, [3518] = true, [3519] = true, [3520] = true, [3521] = true, [3522] = true, [3523] = true,
    [3703] = true, [3679] = true,
    -- Quel'Thalas and the Draenei isles
    [3430] = true, [3433] = true, [3487] = true, [4080] = true, [3524] = true, [3525] = true, [3557] = true,
    -- Northrend and the Death Knight start
    [3537] = true, [495] = true, [65] = true, [394] = true, [66] = true, [3711] = true, [67] = true, [210] = true,
    [2817] = true, [4395] = true, [4197] = true, [4742] = true, [4298] = true,
    -- Burning Crusade dungeons and raids
    [3562] = true, [3713] = true, [3714] = true, [3836] = true, [3717] = true, [3716] = true, [3715] = true,
    [3607] = true, [3792] = true, [3790] = true, [3791] = true, [3789] = true, [3848] = true, [3847] = true,
    [3849] = true, [3845] = true, [3923] = true, [3457] = true, [3606] = true, [2367] = true, [2366] = true,
    [3959] = true, [3805] = true, [4075] = true, [4131] = true,
    -- Wrath dungeons and raids
    [206] = true, [1196] = true, [4265] = true, [4228] = true, [4415] = true, [3477] = true, [4494] = true,
    [4196] = true, [4416] = true, [4264] = true, [4272] = true, [4100] = true, [4723] = true, [4809] = true,
    [4813] = true, [4820] = true, [4500] = true, [4493] = true, [4603] = true, [4273] = true, [4722] = true,
    [4812] = true, [4987] = true,
    -- later battlegrounds and arenas
    [4384] = true, [4710] = true, [3698] = true, [3702] = true, [3968] = true, [4378] = true, [4406] = true,
}

-- the dungeons a mob with no map position (LootCodexSources.unitzone) can be in on Epoch
local SERVER_INSTANCES = {}
for _, n in ipairs({ "Ragefire Chasm", "Wailing Caverns", "The Deadmines", "Deadmines", "Shadowfang Keep",
    "Blackfathom Deeps", "The Stockade", "Stormwind Stockade", "Gnomeregan", "Razorfen Kraul", "Razorfen Downs",
    "Scarlet Monastery", "Scarlet Monestery", "Uldaman", "Zul'Farrak", "Maraudon", "Sunken Temple",
    "The Temple of Atal'Hakkar", "Blackrock Depths", "Blackrock Mountain", "Molten Core", "Blackrock Spire",
    "Lower Blackrock Spire", "Upper Blackrock Spire", "Blackwing Lair", "Dire Maul", "Scholomance", "Stratholme",
    "Naxxramas", "Onyxia's Lair", "Zul'Gurub", "Ruins of Ahn'Qiraj", "Ahn'Qiraj Temple", "Glittermurk Mines",
    "Baradin Hold", "World Bosses", "Blasted Fortress" }) do SERVER_INSTANCES[n] = true end

function LC.ZoneOnServer(z)
    if type(z) ~= "number" then return true end
    if z >= 10000 then z = z % 10000 end
    return not NOT_ON_SERVER[z]
end
local ZoneOnServer = LC.ZoneOnServer

function LC.InstanceOnServer(name) return name == nil or SERVER_INSTANCES[name] == true end

-- can players on Epoch reach this creature (or object)? Yes when any spawn is in a zone the server has;
-- for one with no spawns, when its dungeon is one the server has (or nobody knows where it is)
local function SpawnsOnServer(coords)
    if not coords or not next(coords) then return nil end
    for _, c in pairs(coords) do
        if c[3] and ZoneOnServer(c[3]) then return true end
    end
    return false
end

function LC.UnitOnServer(uid)
    local u = pfDB and pfDB.units and pfDB.units.data and pfDB.units.data[uid]
    local ok = SpawnsOnServer(u and u.coords)
    if ok ~= nil then return ok end
    local inst = LootCodexSources and LootCodexSources.unitzone and LootCodexSources.unitzone[uid]
    return inst == nil or SERVER_INSTANCES[inst] == true
end

function LC.ObjectOnServer(oid)
    local o = pfDB and pfDB.objects and pfDB.objects.data and pfDB.objects.data[oid]
    local ok = SpawnsOnServer(o and o.coords)
    return ok ~= false
end

-- the zone most of a unit's or object's spawns are in (only zones the server has)
local function MainZone(coords)
    if not coords then return nil end
    local count, best, bestN = {}, nil, 0
    for _, c in pairs(coords) do
        local z = c[3]
        if z and ZoneOnServer(z) then
            count[z] = (count[z] or 0) + 1
            if count[z] > bestN then best, bestN = z, count[z] end
        end
    end
    return best and Name("zones", best)
end

local function ItemName(id)
    local name = GetItemInfo(id)
    if name then return name end
    local r = LootCodexData and LootCodexData.items[id]
    return r and r[1] or ("item " .. id)
end

function LC.GetSources(id)
    if cache[id] then return cache[id] end

    local list, seen, names = {}, {}, {}
    local S = Static()

    local function add(key, entry)
        local old = seen[key]
        if old then
            if (entry.chance or 0) > (old.chance or 0) then old.chance = entry.chance end
            return old
        end
        seen[key] = entry
        list[#list + 1] = entry
        if entry.name then names[entry.name:lower()] = entry end
        return entry
    end

    -- pfQuest
    if HasPf() then
        local item = pfDB.items.data[id]
        local function addUnit(uid, chance, kind)
            local name = Name("units", uid)
            if not name or not LC.UnitOnServer(uid) then return end
            local u = pfDB.units.data[uid]
            local zone = u and MainZone(u.coords) or (S.unitzone and S.unitzone[uid])
            add((kind or "U") .. uid, { kind = kind or "U", npc = uid, name = name, chance = chance,
                zone = zone, lvl = u and u.lvl, rank = u and RANK[u.rnk] })
        end
        local function addObject(oid, chance)
            local name = Name("objects", oid)
            if not name or not LC.ObjectOnServer(oid) then return end
            local o = pfDB.objects and pfDB.objects.data[oid]
            add("O" .. oid, { kind = "O", name = name, chance = chance, zone = o and MainZone(o.coords) })
        end
        if item then
            if item.U then
                for uid, chance in pairs(item.U) do
                    if chance > 0 then addUnit(uid, chance) end
                end
            end
            if item.O then
                for oid, chance in pairs(item.O) do
                    if chance > 0 then addObject(oid, chance) end
                end
            end
            if item.R and pfDB.refloot and pfDB.refloot.data then
                for ref, chance in pairs(item.R) do
                    local r = pfDB.refloot.data[ref]
                    local c = chance > 0 and chance or nil
                    if r and r.U then
                        local n = 0
                        for uid in pairs(r.U) do if LC.UnitOnServer(uid) then n = n + 1 end end
                        if n > WORLD_DROP_UNITS then
                            add("W" .. ref, { kind = "W", name = "World drop", count = n, chance = c })
                        else
                            for uid in pairs(r.U) do addUnit(uid, c) end
                        end
                    end
                    if r and r.O then
                        for oid in pairs(r.O) do addObject(oid, c) end
                    end
                end
            end
            if item.V then
                for uid in pairs(item.V) do addUnit(uid, nil, "V") end
            end
        end
    end

    -- AtlasLoot: bosses (skipped when pfQuest already named the same mob), reputation, events, PvP
    for _, b in ipairs(S.boss and S.boss[id] or {}) do
        local who, where, chance, kind = b[1], b[2], b[3], b[4]
        if kind == 1 then
            local existing = who ~= "" and names[who:lower()]
            if existing then
                existing.zone = existing.zone or where
                if (existing.chance or 0) == 0 and chance > 0 then existing.chance = chance end
            else
                add("B" .. who .. where, { kind = "B", name = who ~= "" and who or where,
                    zone = who ~= "" and where or nil, chance = chance > 0 and chance or nil })
            end
        else
            add("R" .. kind .. where, { kind = kind == 2 and "B" or "R", name = BOSS_PREFIX[kind] .. where,
                chance = chance > 0 and chance or nil })
        end
    end

    -- crafting
    for _, c in ipairs(S.craft and S.craft[id] or {}) do
        -- c = {profession, learn rank (0 = unknown), recipe item, reagents, yellow, grey}
        -- the real level comes from the recipe item or from a trainer seen in game; the client's
        -- files only know when it turns yellow, which Epoch's trainers don't always follow
        local learn = c[2] > 0 and c[2] or (LC.TrainerReq and LC.TrainerReq(c[1], id))
        add("C" .. c[1], { kind = "C", name = c[1], learn = learn, yellow = c[5],
            recipe = c[3] ~= 0 and c[3] or nil, reagents = c[4] })
    end

    -- quests: stock TrinityCore data first, then anything this account has seen (which overrides it)
    for _, q in ipairs(S.quest and S.quest[id] or {}) do
        add("Q" .. q[1], { kind = "Q", name = q[1], lvl = q[2], zone = q[3] ~= "" and q[3] or nil,
            choice = q[4] == 1, stock = true })
    end

    -- what this account has seen
    local log = LC.LearnedFor and LC.LearnedFor(id)
    if log then
        for _, e in ipairs(log) do
            if e.kind == "Q" then
                local q = add("Q" .. e.name, { kind = "Q", name = e.name, zone = e.zone, choice = e.choice })
                q.stock, q.seen, q.shared = nil, true, e.shared
            elseif e.kind == "V" then
                local existing = names[e.name:lower()]
                if not (existing and existing.kind == "V") then
                    add("LV" .. e.name, { kind = "V", name = e.name, zone = e.zone, seen = true, shared = e.shared })
                end
            else
                local existing = names[e.name:lower()]
                local entry = existing or add("L" .. e.name, { kind = "L", name = e.name, zone = e.zone })
                entry.seen, entry.shared = true, e.shared
                entry.looted, entry.kills = e.count, e.kills
                if not existing or not existing.chance then entry.chance = 100 * e.count / e.kills end
            end
        end
    end

    table.sort(list, function(a, b)
        local ga, gb = GROUP[a.kind] or 9, GROUP[b.kind] or 9
        if ga ~= gb then return ga < gb end
        if (a.chance or 0) ~= (b.chance or 0) then return (a.chance or 0) > (b.chance or 0) end
        return a.name < b.name
    end)

    cache[id] = list
    return list
end

-- for the browser's "Source" filter: cheap checks that don't build the full list
function LC.HasSourceKind(id, want)
    local S = Static()
    if want == "craft" then return S.craft and S.craft[id] ~= nil end
    if want == "quest" then return (S.quest and S.quest[id] ~= nil) or (LC.LearnedHas and LC.LearnedHas(id, "Q")) end
    if want == "boss" or want == "rep" or want == "event" or want == "pvp" then
        local kinds = want == "boss" and { [1] = true, [2] = true } or
            { [want == "rep" and 3 or want == "event" and 4 or 5] = true }
        for _, b in ipairs(S.boss and S.boss[id] or {}) do
            if kinds[b[4]] then return true end
        end
        return false
    end
    local pf = HasPf() and pfDB.items.data[id]
    if want == "vendor" then return (pf and pf.V ~= nil) or (LC.LearnedHas and LC.LearnedHas(id, "V")) end
    if want == "drop" then
        if pf and (pf.U or pf.O or pf.R) then return true end
        for _, b in ipairs(S.boss and S.boss[id] or {}) do
            if b[4] <= 2 then return true end
        end
        return LC.LearnedHas and LC.LearnedHas(id, "L") or false
    end
    if want == "none" then
        return #LC.GetSources(id) == 0
    end
    return true
end

local function Chance(c)
    if not c then return "" end
    if c >= 10 then return string.format("%d%%", c + 0.5) end
    if c >= 1 then return string.format("%.1f%%", c) end
    return string.format("%.2f%%", c)
end

-- quests the original Project Epoch data (pfQuest + pfQuest-epoch) doesn't know: likely Reborn's
local questTitles
local function IsRebornQuest(title)
    if not (pfDB and pfDB.quests and pfDB.quests.loc) then return false end
    if not questTitles then
        questTitles = {}
        for _, q in pairs(pfDB.quests.loc) do
            if type(q) == "table" and q.T then questTitles[q.T] = true end
        end
    end
    return not questTitles[title]
end
LC.IsRebornQuest = IsRebornQuest

local function Describe(s)
    local bits = {}
    local left, right = s.name, Chance(s.chance)
    if s.kind == "W" then
        return "World drop", s.count .. " creatures" .. (s.chance and (", " .. Chance(s.chance)) or "")
    elseif s.kind == "V" then
        left, right = "Vendor: " .. s.name, ""
    elseif s.kind == "O" then
        left = s.name .. " (object)"
    elseif s.kind == "C" then
        if s.learn then
            left = "Crafted: " .. s.name .. " (skill " .. s.learn .. ")"
        else
            left = "Crafted: " .. s.name .. " (trainer" .. (s.yellow and (", yellow at " .. s.yellow) or "") .. ")"
        end
        right = ""
        if s.recipe then bits[#bits + 1] = "needs " .. ItemName(s.recipe) end
    elseif s.kind == "Q" then
        left = "Quest: " .. s.name
        if s.seen and not s.stock and IsRebornQuest(s.name) then left = left .. " |cffff9933(Reborn)|r" end
        right = s.choice and "choice" or "reward"
        if s.stock then right = right .. "*" end
    end
    if s.kind ~= "C" then
        if s.lvl then bits[#bits + 1] = "Lv " .. s.lvl end
        if s.rank then bits[#bits + 1] = s.rank end
        if s.zone then bits[#bits + 1] = s.zone end
    end
    -- green: seen by you; blue: includes what guild/group members' Loot Codex shared
    local seenColor = s.shared and "|cff66ccff" or "|cff88ff88"
    if s.looted then
        right = right .. string.format(" %s(%d/%d)|r", seenColor, s.looted, s.kills)
    elseif s.seen and s.kind ~= "Q" then
        right = right .. " " .. seenColor .. (s.shared and "shared" or "seen") .. "|r"
    end
    if #bits > 0 then left = left .. "  |cff888888" .. table.concat(bits, ", ") .. "|r" end
    return left, right
end

-- one source as a single line of text (the window's Wishlist tab)
function LC.DescribeSource(s)
    local left, right = Describe(s)
    return right ~= "" and (left .. "  " .. right) or left
end

local function Reagents(s)
    if not s.reagents or s.reagents == "" then return nil end
    local parts = {}
    for rid, n in s.reagents:gmatch("(%d+):(%d+)") do
        parts[#parts + 1] = n .. "x " .. ItemName(tonumber(rid))
    end
    return "    " .. table.concat(parts, ", ")
end

-- "Kills until likely": for the best drop, how many kills it takes on average and for 90% odds, and
-- how your own (and your guild's shared) kills of that creature have gone. Not shown when a vendor
-- sells it or it's crafted: then farming isn't the way to get it.
local function KillsFor(p, odds)                 -- kills for `odds` chance of at least one drop
    if p >= 1 then return 1 end
    return math.ceil(math.log(1 - odds) / math.log(1 - p))
end

local function KillOddsLines(tip, list)
    if LootCodexDB and LootCodexDB.killOdds == false then return end
    local best
    for _, s in ipairs(list) do
        if s.kind == "V" or s.kind == "C" then return end
        if (s.kind == "U" or s.kind == "B" or s.kind == "L" or s.kind == "O") and s.chance and s.chance > 0
            and s.chance < 100 and (not best or s.chance > best.chance) then
            best = s
        end
    end
    if not best then return end
    local p = best.chance / 100
    tip:AddLine(string.format("Odds: %s from %s - ~%d kills on average, %d for 90%%",
        best.chance >= 1 and string.format("%.1f%%", best.chance) or string.format("%.2f%%", best.chance),
        best.name, math.max(1, math.floor(1 / p + 0.5)), KillsFor(p, 0.9)), 0.6, 0.8, 1)
    -- your kills of that creature: the learned record has them even when the item never dropped
    -- (only this account's own unless "Count shared kills" is ticked)
    local m = best.npc and LC.LearnedMob and LC.LearnedMob(best.npc)
    local kills, got = LC.ShownKills(m, tip.lcItem)
    local label = LC.ShownKillsLabel()
    if kills and kills > 0 then
        if got > 0 then
            tip:AddLine(string.format("%s: %d, it dropped %d time%s", label, kills, got, got == 1 and "" or "s"),
                0.6, 0.6, 0.6)
        else
            local lucky = 100 * (1 - (1 - p) ^ kills)
            tip:AddLine(string.format("%s: %d, no drop yet (%d%% would have it by now)", label, kills,
                math.floor(lucky + 0.5)), lucky >= 75 and 1 or 0.6, lucky >= 75 and 0.5 or 0.6, lucky >= 75 and 0.4 or 0.6)
        end
    end
end
LC.KillsFor = KillsFor

-- Appends "Where to get it" lines to any tooltip. full = show more.
-- Appends "Where to get it" lines to any tooltip. full = the longer list (the "more" key is held,
-- or it's the pinned chat-link tooltip). A longer list than fits is scrollable: tip.lcScroll
-- remembers where its lines are so LC.ScrollItemTip can rewrite them in place.
local scrollPos = {}            -- tooltip -> { id, offset }

-- formula item -> its enchant (EnchantData.lua), built on first use
local enchantOf, enchantBySpell, enchantByName
local function EnchantIndex()
    if enchantOf then return end
    enchantOf, enchantBySpell, enchantByName = {}, {}, {}
    for _, e in ipairs(LootCodexSources and LootCodexSources.enchant or {}) do
        if e[5] > 0 then enchantOf[e[5]] = e end
        enchantBySpell[e[1]] = e
        enchantByName[e[2]:lower()] = e
    end
end

-- an enchant's reagents, one per line, green where you carry enough
local function EnchantReagentLines(tip, e)
    tip:AddLine("Reagents:", 1, 0.82, 0)
    for rid, n in e[6]:gmatch("(%d+):(%d+)") do
        rid, n = tonumber(rid), tonumber(n)
        local have = GetItemCount(rid, true) or 0
        local ok = have >= n
        tip:AddDoubleLine("  " .. n .. "x " .. ItemName(rid), have > 0 and ("have " .. have) or "",
            1, 1, 1, ok and 0.25 or 0.6, ok and 1 or 0.6, ok and 0.25 or 0.6)
    end
end

-- an enchant's own tooltip (trade skill window, trainer, spell links): add its reagents
local function EnchantSpellTip(tip, e)
    if not e or tip.lcSpellDone or not LootCodexDB or LootCodexDB.itemTooltip == false then return end
    tip.lcSpellDone = true
    tip:AddLine(" ")
    EnchantReagentLines(tip, e)
    tip:Show()
end

local function EnchantLines(tip, id)
    EnchantIndex()
    local e = enchantOf[id]
    if not e then return end
    tip:AddLine(" ")
    tip:AddLine("Enchant: " .. e[3], 0, 1, 0, true)
    local parts = {}
    for rid, n in e[6]:gmatch("(%d+):(%d+)") do parts[#parts + 1] = n .. "x " .. ItemName(tonumber(rid)) end
    tip:AddLine("Reagents: " .. table.concat(parts, ", "), 1, 1, 1, true)
end

function LC.AddSourceLines(tip, id, full)
    tip.lcScroll = nil
    EnchantLines(tip, id)
    local list = LC.GetSources(id)
    if not list or #list == 0 then return end
    full = full or LC.MoreKeyDown()
    local max = full and TIP_LINES_FULL or TIP_LINES
    local scrolling = full and #list > max
    local pos = scrollPos[tip]
    if not pos or pos.id ~= id then
        pos = { id = id, offset = 0 }
        scrollPos[tip] = pos
    end
    local first = 1
    if scrolling then
        pos.offset = math.max(0, math.min(pos.offset, #list - max))
        first = pos.offset + 1
    end
    local last = math.min(#list, first + max - 1)

    tip:AddLine(" ")
    if scrolling then
        tip:AddLine(string.format("Where to get it (%d-%d of %d):", first, last, #list), 0.2, 0.8, 1)
        tip.lcScroll = { list = list, header = tip:NumLines(), max = max, pos = pos }
    else
        tip:AddLine("Where to get it:", 0.2, 0.8, 1)
    end
    local stock = false
    for i = first, last do
        local s = list[i]
        local left, right = Describe(s)
        tip:AddDoubleLine(left, right, 1, 1, 1, 1, 0.82, 0)
        -- reagents get their own line, except while scrolling, where every entry must be one line
        if (full or s.name == "Enchanting") and not scrolling and s.kind == "C" then
            local r = Reagents(s)
            if r then tip:AddLine(r, 0.6, 0.6, 0.6) end
        end
    end
    for _, s in ipairs(list) do
        if s.stock then stock = true end
    end
    if #list > max then
        if not full then
            tip:AddLine(string.format("+%d more (hold %s)", #list - max, LC.MoreKeyName()), 0.6, 0.6, 0.6)
        elseif LC.WheelBound and LC.WheelBound() then
            tip:AddLine(LC.MoreKeyName() .. " + mouse wheel to scroll", 0.6, 0.6, 0.6)
        end
    end
    tip.lcItem = id
    KillOddsLines(tip, list)
    if stock then
        tip:AddLine("* quest data from standard WoW; Epoch may differ", 0.5, 0.5, 0.5)
    end
end

-- moves a scrollable "Where to get it" list by delta lines, rewriting the lines already shown
function LC.ScrollItemTip(tip, delta)
    local sc = tip.lcScroll
    if not sc or not tip:IsShown() then return false end
    local list, max, pos = sc.list, sc.max, sc.pos
    local new = math.max(0, math.min(pos.offset + delta, #list - max))
    if new == pos.offset then return true end
    pos.offset = new
    local first = new + 1
    local last = math.min(#list, first + max - 1)
    local name = tip:GetName()
    _G[name .. "TextLeft" .. sc.header]:SetText(string.format("Where to get it (%d-%d of %d):", first, last, #list))
    for i = first, last do
        local line = sc.header + (i - first) + 1
        local left, right = Describe(list[i])
        _G[name .. "TextLeft" .. line]:SetText(left)
        _G[name .. "TextRight" .. line]:SetText(right)
    end
    tip:Show()                  -- re-fits the width; it's already up, so no flicker
    return true
end

-- every item tooltip in the game gets the source lines, once per showing
local function Hook(tip)
    tip:HookScript("OnTooltipSetItem", function(self)
        if self.lootCodexDone or not LootCodexDB then return end
        local _, link = self:GetItem()
        local id = link and tonumber(link:match("item:(%d+)"))
        if not id then return end
        self.lootCodexDone = true
        if LC.LearnFromTooltip then LC.LearnFromTooltip(self, id, link) end
        if self == ItemRefTooltip and LC.NoteRecent then LC.NoteRecent(id) end
        -- the master switch (Settings > Tooltips): learning and Recent above still run, nothing is shown
        if LootCodexDB.itemTooltip == false then return end
        if LC.IsWished and LC.IsWished(id) then self:AddLine(LC.STAR .. " On your wishlist", 1, 0.82, 0) end
        local rec = LC.Item and LC.Item(id)
        if rec and LC.IsRebornItem(rec) then self:AddLine("Epoch Reborn addition", 1, 0.6, 0.2) end
        if LC.AddUpgradeLine then LC.AddUpgradeLine(self, id) end
        if LootCodexDB.tooltip then LC.AddSourceLines(self, id, self == ItemRefTooltip) end
        self:Show()
    end)
    tip:HookScript("OnTooltipSetSpell", function(self)
        local _, _, sid = self:GetSpell()
        EnchantIndex()
        EnchantSpellTip(self, sid and enchantBySpell[sid])
    end)
    -- the trade skill window's recipe icon (an enchant has no item, so this is the only way in)
    if tip.SetTradeSkillItem then
        hooksecurefunc(tip, "SetTradeSkillItem", function(self, index, reagent)
            if reagent or not GetTradeSkillInfo then return end
            local name = GetTradeSkillInfo(index)
            EnchantIndex()
            EnchantSpellTip(self, name and enchantByName[name:lower()])
        end)
    end
    tip:HookScript("OnTooltipCleared", function(self)
        self.lootCodexDone = nil
        self.lcSpellDone = nil
        self.lcScroll = nil
    end)
end

function LC.HookTooltips()
    Hook(GameTooltip)
    Hook(ItemRefTooltip)
    -- the pinned chat-link tooltip sits still under the mouse, so the plain wheel scrolls it too
    ItemRefTooltip:EnableMouseWheel(true)
    ItemRefTooltip:HookScript("OnMouseWheel", function(self, delta) LC.ScrollItemTip(self, -delta) end)
end
