-- Upgrade finder: scores items for your class and spec with simple stat weights and compares
-- them to what you're wearing. Also "can my class use this?", and the best quest reward marker.
-- Toggles: LootCodexDB.upgrades, LootCodexDB.questBest; spec: LootCodexDB.upgradeSpec ("auto" or "CLASS:n").

LootCodex = LootCodex or {}
local LC = LootCodex

-- record fields (see build_data_addon.py)
local NAME, QUALITY, ILVL, REQ, CLASS, SUBCLASS, SLOT, ICON, STATS, TEXT = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10

-- Classic-style weights, per point (the % stats per 1%). Rough on purpose: they rank items, they
-- don't simulate. dps only counts on weapons.
local SPECS = {
    WARRIOR = {
        { "Arms / Fury", { str = 1, agi = 0.6, ap = 0.5, crit = 14, hit = 16, sta = 0.3, dps = 3 } },
        { "Arms / Fury", { str = 1, agi = 0.6, ap = 0.5, crit = 14, hit = 16, sta = 0.3, dps = 3 } },
        { "Protection", { sta = 1, def = 1.5, armor = 0.05, dodge = 12, parry = 12, block = 8, bv = 0.4,
            str = 0.5, agi = 0.5, hit = 8, dps = 1 } },
    },
    PALADIN = {
        { "Holy", { int = 1, heal = 0.6, sp = 0.6, mp5 = 2, scrit = 10, spi = 0.25, sta = 0.2 } },
        { "Protection", { sta = 1, def = 1.5, sp = 0.5, armor = 0.05, block = 8, bv = 0.5, str = 0.4,
            agi = 0.4, dodge = 10, parry = 10, int = 0.3 } },
        { "Retribution", { str = 1, agi = 0.6, ap = 0.5, crit = 14, hit = 14, sp = 0.3, int = 0.3, sta = 0.3, dps = 3 } },
    },
    HUNTER = {
        { "Hunter", { agi = 1, rap = 0.5, ap = 0.45, crit = 14, hit = 16, int = 0.4, sta = 0.3, mp5 = 1, dps = 2 } },
    },
    ROGUE = {
        { "Rogue", { agi = 1, str = 0.5, ap = 0.5, crit = 14, hit = 16, sta = 0.3, dps = 3 } },
    },
    PRIEST = {
        { "Discipline / Holy", { heal = 0.6, sp = 0.6, int = 1, spi = 0.8, mp5 = 2, scrit = 8, sta = 0.2 } },
        { "Discipline / Holy", { heal = 0.6, sp = 0.6, int = 1, spi = 0.8, mp5 = 2, scrit = 8, sta = 0.2 } },
        { "Shadow", { sp = 1, sdmg = 1, sshadow = 1, int = 0.4, spi = 0.3, shit = 12, scrit = 8, sta = 0.3 } },
    },
    SHAMAN = {
        { "Elemental", { sp = 1, sdmg = 1, snature = 1, sfire = 0.6, sfrost = 0.4, int = 0.5, scrit = 12,
            shit = 12, mp5 = 1.5, sta = 0.2 } },
        { "Enhancement", { str = 1, agi = 0.7, ap = 0.5, crit = 14, hit = 14, int = 0.3, sta = 0.3, dps = 3 } },
        { "Restoration", { heal = 0.6, sp = 0.6, int = 1, mp5 = 2.2, spi = 0.3, scrit = 8, sta = 0.2 } },
    },
    MAGE = {
        { "Mage", { sp = 1, sdmg = 1, sfire = 0.8, sfrost = 0.8, sarcane = 0.8, int = 0.5, spi = 0.3,
            scrit = 10, shit = 14, sta = 0.2 } },
    },
    WARLOCK = {
        { "Warlock", { sp = 1, sdmg = 1, sshadow = 0.9, sfire = 0.4, int = 0.4, sta = 0.4, spi = 0.2,
            scrit = 8, shit = 14 } },
    },
    DRUID = {
        { "Balance", { sp = 1, sdmg = 1, snature = 0.9, sarcane = 0.6, int = 0.5, spi = 0.3, scrit = 10,
            shit = 12, mp5 = 1 } },
        { "Feral", { agi = 1, str = 1, ap = 0.5, crit = 14, hit = 14, sta = 0.6, armor = 0.05, def = 0.5, dodge = 8 } },
        { "Restoration", { heal = 0.6, sp = 0.6, int = 1, spi = 0.6, mp5 = 2, sta = 0.2 } },
    },
}
-- used before a character has talent points
local DEFAULT_TAB = { WARRIOR = 1, PALADIN = 3, HUNTER = 1, ROGUE = 1, PRIEST = 2, SHAMAN = 2, MAGE = 1,
    WARLOCK = 1, DRUID = 2 }

------------------------------------------------------------------------
-- what a class can use (classic proficiencies)
------------------------------------------------------------------------
local WEAPONS = {
    WARRIOR = "Daggers,Fist Weapons,One-Handed Axes,Two-Handed Axes,One-Handed Maces,Two-Handed Maces,"
        .. "One-Handed Swords,Two-Handed Swords,Polearms,Staves,Bows,Crossbows,Guns,Thrown",
    PALADIN = "One-Handed Axes,Two-Handed Axes,One-Handed Maces,Two-Handed Maces,One-Handed Swords,"
        .. "Two-Handed Swords,Polearms",
    HUNTER = "Daggers,Fist Weapons,One-Handed Axes,Two-Handed Axes,One-Handed Swords,Two-Handed Swords,"
        .. "Polearms,Staves,Bows,Crossbows,Guns,Thrown",
    ROGUE = "Daggers,Fist Weapons,One-Handed Maces,One-Handed Swords,Bows,Crossbows,Guns,Thrown",
    PRIEST = "Daggers,One-Handed Maces,Staves,Wands",
    SHAMAN = "Daggers,Fist Weapons,One-Handed Axes,Two-Handed Axes,One-Handed Maces,Two-Handed Maces,Staves",
    MAGE = "Daggers,One-Handed Swords,Staves,Wands",
    WARLOCK = "Daggers,One-Handed Swords,Staves,Wands",
    DRUID = "Daggers,Fist Weapons,One-Handed Maces,Two-Handed Maces,Polearms,Staves",   -- Epoch druids get polearms
}
local ARMOR = {   -- best armor type now, and from level 40
    WARRIOR = { "Mail", "Plate" }, PALADIN = { "Mail", "Plate" }, HUNTER = { "Leather", "Mail" },
    SHAMAN = { "Leather", "Mail" }, ROGUE = { "Leather", "Leather" }, DRUID = { "Leather", "Leather" },
    PRIEST = { "Cloth", "Cloth" }, MAGE = { "Cloth", "Cloth" }, WARLOCK = { "Cloth", "Cloth" },
}
local ARMOR_RANK = { Cloth = 1, Leather = 2, Mail = 3, Plate = 4 }
local SHIELDS = { WARRIOR = true, PALADIN = true, SHAMAN = true }
local RELICS = { Librams = "PALADIN", Idols = "DRUID", Totems = "SHAMAN" }

local weaponSet = {}
for class, list in pairs(WEAPONS) do
    weaponSet[class] = {}
    for w in list:gmatch("[^,]+") do weaponSet[class][w] = true end
end

local function PlayerClass()
    local localized, token = UnitClass("player")
    return token, localized
end

-- can the player's class use this item (ignoring level, except for the level-40 armor upgrade)?
function LC.CanUse(r)
    local class, localized = PlayerClass()
    local text = r[TEXT]
    local classes = text:match("Classes: ([^\n]+)")
    if classes and localized and not classes:find(localized, 1, true) then return false end
    local enum = LootCodexData and LootCodexData.enum
    if not enum then return true end
    local cls = enum.class[r[CLASS]]
    local sub = enum.subclass[r[SUBCLASS]]
    if cls == "Weapon" then
        if sub == "Fishing Poles" or sub == "Miscellaneous" then return true end
        return weaponSet[class] and weaponSet[class][sub] or false
    end
    if cls == "Armor" then
        if sub == "Shields" then return SHIELDS[class] or false end
        if RELICS[sub] then return RELICS[sub] == class end
        local rank = ARMOR_RANK[sub]
        if not rank then return true end
        local level = math.max(UnitLevel("player"), r[REQ])
        local best = ARMOR[class] and ARMOR[class][level >= 40 and 2 or 1] or "Plate"
        return rank <= ARMOR_RANK[best]
    end
    return true
end

------------------------------------------------------------------------
-- spec and scoring
------------------------------------------------------------------------
function LC.SpecChoices()
    local out = {}
    for class, list in pairs(SPECS) do
        local seen = {}
        for i, s in ipairs(list) do
            if not seen[s[1]] then              -- two talent trees can share one set of weights
                seen[s[1]] = true
                out[#out + 1] = { class .. ":" .. i, s[1] .. " (" .. class:sub(1, 1) .. class:sub(2):lower() .. ")" }
            end
        end
    end
    table.sort(out, function(a, b) return a[2] < b[2] end)
    return out
end

local function CurrentSpec()
    local class = PlayerClass()
    local choice = LootCodexDB and LootCodexDB.upgradeSpec
    if choice and choice ~= "auto" then
        local c, i = choice:match("^(%u+):(%d+)$")
        if SPECS[c] and SPECS[c][tonumber(i)] then return c, tonumber(i) end
    end
    if not SPECS[class] then return nil end
    local best, bestPoints = DEFAULT_TAB[class], 0
    for tab = 1, (GetNumTalentTabs and GetNumTalentTabs() or 0) do
        local _, _, points = GetTalentTabInfo(tab)
        if (points or 0) > bestPoints then best, bestPoints = tab, points end
    end
    if not SPECS[class][best] then best = 1 end
    return class, best
end

function LC.SpecName()
    local class, i = CurrentSpec()
    if not class then return "?" end
    local name = SPECS[class][i][1]
    if #SPECS[class] == 1 then return name end
    return name .. " " .. class:sub(1, 1) .. class:sub(2):lower()
end

local WEAPON_SLOTS = { INVTYPE_WEAPON = true, INVTYPE_2HWEAPON = true, INVTYPE_WEAPONMAINHAND = true,
    INVTYPE_WEAPONOFFHAND = true, INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true }

local function SlotName(r)
    local enum = LootCodexData and LootCodexData.enum
    return enum and r[SLOT] > 0 and enum.slot[r[SLOT]] or nil
end

local RANGED_SLOTS = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true }
local SCHOOL_CODES = { "sfire", "sfrost", "sshadow", "snature", "sarcane", "sholy" }

-- 3.3.5 combat ratings (a few Epoch items carry them) -> the classic % stats the weights use.
-- Rating per 1% (per point for defense) at level 60 and the level scaling are the 3.3.5 client's
-- own, as measured by LibStatLogic (RatingBuster): dodge/parry went to 13.8 in 3.2, and the
-- defensive ratings convert at the level-34 rate below 34. [4] = uses the level-34 floor.
local RATINGS = { critr = { 14, "crit", "scrit" }, hitr = { 10, "hit" }, defr = { 1.5, "def", true },
    dodger = { 13.8, "dodge", true }, parryr = { 13.8, "parry", true }, blockr = { 5, "block", true } }
local SPELL_HIT_RATING = 8

local function RatingScale(defensive)
    local level = UnitLevel("player") or 60
    if defensive and level < 34 then level = 34 end
    if level <= 10 then return 2 / 52 end
    if level >= 60 then return 1 end
    return (level - 8) / 52
end

-- how much weapon dps is worth: hunters live on the ranged weapon, everyone else on the melee
-- one(s); casters get a little for wands (they're a real leveling upgrade)
local function DpsWeight(class, w, r)
    local slot = SlotName(r)
    if not WEAPON_SLOTS[slot] then return 0 end
    local enum = LootCodexData and LootCodexData.enum
    local sub = enum and enum.subclass[r[SUBCLASS]]
    if sub == "Wands" then return w.dps or 1 end
    local base = w.dps or 0
    if class == "HUNTER" then return RANGED_SLOTS[slot] and base or base * 0.25 end
    return RANGED_SLOTS[slot] and base * 0.2 or base
end

function LC.Score(r)
    local class, i = CurrentSpec()
    if not class then return 0 end
    local w = SPECS[class][i][2]
    local stats = r[STATS]
    local score = 0
    -- "+N Fire spell damage" items list the same N under sdmg too: only the rest of sdmg is generic
    local schools = 0
    for _, code in ipairs(SCHOOL_CODES) do schools = schools + (stats[code] or 0) end
    for code, v in pairs(stats) do
        if code == "dps" then
            score = score + DpsWeight(class, w, r) * v
        elseif code == "sdmg" then
            score = score + (w.sdmg or 0) * math.max(0, v - schools)
        elseif RATINGS[code] then
            local rt = RATINGS[code]
            local defensive = rt[#rt] == true
            local scale = RatingScale(defensive)
            local pct = v / (rt[1] * scale)
            for k = 2, #rt do
                if type(rt[k]) == "string" then score = score + (w[rt[k]] or 0) * pct end
            end
            if code == "hitr" then score = score + (w.shit or 0) * v / (SPELL_HIT_RATING * scale) end
        else
            score = score + (w[code] or 0) * v
        end
    end
    return score
end

-- inventory slots an item would go in; two entries = pick the weaker one to replace
local INV = {
    INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 },
    INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 },
    INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 },
    INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16 }, INVTYPE_2HWEAPON = { 16 },
    INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 },
    INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 },
    INVTYPE_RELIC = { 18 },
}

local equippedCache = {}
local function EquippedScore(slot)
    local link = GetInventoryItemLink("player", slot)
    local id = link and tonumber(link:match("item:(%d+)"))
    if not id then return nil, nil end
    if equippedCache[slot] and equippedCache[slot].id == id then return equippedCache[slot].score, id end
    local r = LC.Item(id)
    local score = r and LC.Score(r) or 0
    equippedCache[slot] = { id = id, score = score }
    return score, id
end

local OFFHAND_SLOTS = { INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }

------------------------------------------------------------------------
-- set bonuses: a piece that completes (or keeps) a bonus is worth that bonus too, and swapping out a
-- worn piece that was holding one up costs it. Only bonuses that are plain stats are scored; procs
-- and "reduces the cooldown of..." can't be weighed and count as nothing.
------------------------------------------------------------------------
local BONUS_STATS = {
    { "^%+(%d+) Stamina", "sta" }, { "^%+(%d+) Strength", "str" }, { "^%+(%d+) Agility", "agi" },
    { "^%+(%d+) Intellect", "int" }, { "^%+(%d+) Spirit", "spi" }, { "^%+(%d+) Armor", "armor" },
    { "^%+(%d+) Attack Power%.", "ap" }, { "^%+(%d+) ranged Attack Power", "rap" },
    { "damage and healing done by magical spells and effects by up to (%d+)", "sp" },
    { "Increases healing done by up to (%d+)", "heal" },
    { "healing done by up to %d+ and damage done by up to (%d+)", "sdmg" },
    { "Restores (%d+) mana per 5 sec", "mp5" },
    { "critical strike with melee and ranged attacks by (%d+)%%", "crit" },
    { "critical strike with spells by (%d+)%%", "scrit" },
    { "chance to hit with melee and ranged attacks by (%d+)%%", "hit" },
    { "chance to hit with spells by (%d+)%%", "shit" },
    { "Increased Defense %+(%d+)", "def" },
    { "chance to dodge an attack by (%d+)%%", "dodge" },
    { "chance to parry an attack by (%d+)%%", "parry" },
    { "chance to block attacks with a shield by (%d+)%%", "block" },
    { "your hit rating by (%d+)", "hitr" }, { "your critical strike rating by (%d+)", "critr" },
    { "your parry rating by (%d+)", "parryr" }, { "your dodge rating by (%d+)", "dodger" },
    { "your defense rating by (%d+)", "defr" },
}

local setOf                     -- item id -> { { pieces needed, stats }, ... } (shared by a set's pieces)
local setKey = {}               -- item id -> set id
local setBonus = {}             -- set id -> its bonuses

local function SetBonuses()
    if setOf then return setOf end
    setOf = {}
    for setId, st in pairs(LootCodexSources and LootCodexSources.sets or {}) do
        local bonuses = {}
        for n, text in (st[3] or ""):gmatch("(%d+)|([^\n]+)") do
            local stats, any = {}, false
            for _, b in ipairs(BONUS_STATS) do
                local v = text:match(b[1])
                if v then stats[b[2]] = (stats[b[2]] or 0) + tonumber(v); any = true end
            end
            if any then bonuses[#bonuses + 1] = { tonumber(n), stats } end
        end
        if #bonuses > 0 then
            setBonus[setId] = bonuses
            for pid in (st[2] or ""):gmatch("%d+") do
                setOf[tonumber(pid)] = bonuses
                setKey[tonumber(pid)] = setId
            end
        end
    end
    return setOf
end

local wornSets                  -- set id -> pieces worn (cached until gear changes)

local function WornSets()
    if wornSets then return wornSets end
    wornSets = {}
    local sets = SetBonuses()
    for slot = 1, 19 do
        local link = GetInventoryItemLink("player", slot)
        local id = link and tonumber(link:match("item:(%d+)"))
        if id and sets[id] then wornSets[setKey[id]] = (wornSets[setKey[id]] or 0) + 1 end
    end
    return wornSets
end

-- score of the bonuses one set gives at `count` pieces
local function BonusScore(bonuses, count)
    local total = 0
    for _, b in ipairs(bonuses) do
        if count >= b[1] then total = total + LC.Score({ [STATS] = b[2], [SLOT] = 0, [SUBCLASS] = 0 }) end
    end
    return total
end

-- how much wearing `id` instead of the items in `replaced` (equipped ids) changes set bonuses
local function SetDelta(id, replaced)
    local sets = SetBonuses()
    local worn = WornSets()
    local change = {}
    for _, rid in ipairs(replaced) do
        if sets[rid] then change[setKey[rid]] = (change[setKey[rid]] or 0) - 1 end
    end
    if sets[id] then change[setKey[id]] = (change[setKey[id]] or 0) + 1 end
    local delta = 0
    for sid, d in pairs(change) do
        if d ~= 0 then
            local bonuses = setBonus[sid]
            local have = worn[sid] or 0
            delta = delta + BonusScore(bonuses, have + d) - BonusScore(bonuses, have)
        end
    end
    return delta
end
LC.SetBonusDelta = SetDelta

local function EquippedSlotName(slot)
    local _, eid = EquippedScore(slot)
    local er = eid and LC.Item(eid)
    return er and SlotName(er)
end

-- difference against what's equipped, and the equipped score it was measured against:
--   delta, current     (current 0 = that slot is empty)
--   nil, reason        (can't compare: not gear, can't use it, no stats we weigh, "2h" = off-hand
--                       item while a two-hander is equipped)
function LC.UpgradeDelta(id)
    local r = LC.Item(id)
    if not r then return nil end
    local slotName = SlotName(r)
    local slots = slotName and INV[slotName]
    if not slots or slotName == "INVTYPE_BODY" then return nil end
    if not LC.CanUse(r) then return nil end
    local new = LC.Score(r)
    local sets = SetBonuses()
    if new <= 0 and not sets[id] then return nil end
    local twoHanderOn = EquippedSlotName(16) == "INVTYPE_2HWEAPON"
    if OFFHAND_SLOTS[slotName] and twoHanderOn then return nil, "2h" end
    -- a one-hander can go in either hand when you're already dual-wielding: replace the weaker one
    if slotName == "INVTYPE_WEAPON" then
        local oh = EquippedSlotName(17)
        if oh == "INVTYPE_WEAPON" or oh == "INVTYPE_WEAPONOFFHAND" then slots = { 16, 17 } end
    end
    local current, replaced
    for _, slot in ipairs(slots) do
        local s, eid = EquippedScore(slot)
        if eid == id then return 0, s, true end             -- already wearing it
        s = s or 0
        if not current or s < current then current, replaced = s, { eid } end
    end
    if slotName == "INVTYPE_2HWEAPON" and not twoHanderOn then   -- replaces main hand AND off-hand
        local s, eid = EquippedScore(17)
        current = current + (s or 0)
        replaced[#replaced + 1] = eid
    end
    local bonus = SetDelta(id, replaced)
    if new + bonus <= 0 and current <= 0 then return nil end
    return new + bonus - current, current, nil, bonus
end

local UP = "|TInterface\\Buttons\\Arrow-Up-Up:12:12:0:2|t"
local DOWN = "|TInterface\\Buttons\\Arrow-Down-Up:12:12:0:-2|t"

-- short form for the window's rows ("+12%"), long form for tooltips ("12% better")
function LC.UpgradeText(delta, current, long)
    if not delta then return nil end
    if type(current) ~= "number" then current = nil end
    if current and current <= 0.05 and delta > 0.05 then
        return UP .. (long and "|cff20ff20better (that slot is empty)|r" or "|cff20ff20new|r")
    end
    local pct = current and current > 0 and 100 * delta / current
    if not pct then                                          -- no baseline: fall back to points
        if delta > 0.05 then return string.format("%s|cff20ff20+%.1f|r", UP, delta) end
        if delta < -0.05 then return string.format("%s|cffff4040%.1f|r", DOWN, delta) end
        return "|cffaaaaaa=|r"
    end
    if pct >= 1 then
        return string.format(long and "%s|cff20ff20%d%% better|r" or "%s|cff20ff20+%d%%|r", UP, math.floor(pct + 0.5))
    end
    if pct <= -1 then
        return string.format(long and "%s|cffff4040%d%% worse|r" or "%s|cffff4040-%d%%|r", DOWN, math.floor(-pct + 0.5))
    end
    return long and "|cffaaaaaaabout the same|r" or "|cffaaaaaa=|r"
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
frame:RegisterEvent("PLAYER_TALENT_UPDATE")
frame:SetScript("OnEvent", function()
    wipe(equippedCache)
    wornSets = nil
    if LC.RefreshIfOpen then LC.RefreshIfOpen() end    -- the window's upgrade arrows
end)

-- one tooltip line for item tooltips
function LC.AddUpgradeLine(tip, id)
    if not (LootCodexDB and LootCodexDB.upgrades) or not LC.Item(id) then return end
    local r = LC.Item(id)
    local delta, current, worn, bonus = LC.UpgradeDelta(id)
    if delta == nil then
        if SlotName(r) and INV[SlotName(r)] and not LC.CanUse(r) then
            tip:AddLine("Your class can't use this", 0.6, 0.6, 0.6)
        elseif current == "2h" then
            tip:AddLine("You're using a two-handed weapon", 0.6, 0.6, 0.6)
        end
        return
    end
    local lvl = LC.EffReq and LC.EffReq(r) or r[REQ]
    local note = lvl > UnitLevel("player") and ("  |cff888888(level " .. lvl .. ")|r") or ""
    local text = worn and "|cffaaaaaayou're wearing it|r" or LC.UpgradeText(delta, current, true)
    tip:AddDoubleLine("For your " .. LC.SpecName() .. ":", text .. note, 0.2, 0.8, 1, 1, 1, 1)
    if bonus and math.abs(bonus) > 0.05 then
        tip:AddLine(bonus > 0 and "  includes the set bonus it would complete" or "  includes a set bonus you'd lose",
            0.6, 0.6, 0.6)
    end
end

------------------------------------------------------------------------
-- best quest reward: marks the best upgrade among the choices, or the best sell price if none
------------------------------------------------------------------------
local marks = {}

local function Mark(button, kind)
    local m = marks[button]
    if not m then
        m = button:CreateTexture(nil, "OVERLAY")
        marks[button] = m
    end
    m:ClearAllPoints()
    if kind == "up" then
        m:SetSize(18, 18)
        m:SetPoint("TOPLEFT", button, "TOPLEFT", -4, 4)
        m:SetTexture("Interface\\Buttons\\Arrow-Up-Up")
    else
        m:SetSize(28, 28)              -- the coin art is small inside its texture: bigger so it reads
        m:SetPoint("TOPLEFT", button, "TOPLEFT", -8, 8)
        m:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon")
    end
    m:Show()
end

local function MarkQuestRewards()
    for _, m in pairs(marks) do m:Hide() end
    if not (LootCodexDB and LootCodexDB.questBest) then return end
    local bestUp, bestUpDelta, bestSell, bestSellPrice
    for i = 1, 10 do
        local b = _G["QuestInfoItem" .. i]
        if b and b:IsShown() and b.type == "choice" then
            local link = GetQuestItemLink("choice", b:GetID())
            local id = link and tonumber(link:match("item:(%d+)"))
            if id then
                local delta = LC.UpgradeDelta(id)
                if delta and delta > 0.05 and (not bestUpDelta or delta > bestUpDelta) then
                    bestUp, bestUpDelta = b, delta
                end
                local price = select(11, GetItemInfo(link)) or 0
                if price > 0 and (not bestSellPrice or price > bestSellPrice) then bestSell, bestSellPrice = b, price end
            end
        end
    end
    if bestUp then
        Mark(bestUp, "up")
    elseif bestSell then
        Mark(bestSell, "sell")
    end
end

if QuestInfo_Display then
    hooksecurefunc("QuestInfo_Display", function() MarkQuestRewards() end)
end
local q = CreateFrame("Frame")
q:RegisterEvent("QUEST_COMPLETE")
q:RegisterEvent("QUEST_DETAIL")
q:SetScript("OnEvent", function() MarkQuestRewards() end)
