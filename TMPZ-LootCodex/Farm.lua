-- "Where to farm this": a panel listing the places an item comes from, best first (LC.FarmSpots in
-- Wishlist.lua). Opened from an item row's right-click menu, or /codex farm <item link or name>.
-- Click a place to see it on the map (pfQuest), shift-click to link the item.

LootCodex = LootCodex or {}
local LC = LootCodex

local ROWS, ROW_H, W = 16, 30, 360
local panel, scroll, rows, title, note, hint
local spots, itemId = {}, nil

local function Print(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffTMPZ-LootCodex:|r " .. msg) end

local function ItemText(id)
    local name, link = GetItemInfo(id)
    if link then return link end
    local r = LC.Item and LC.Item(id)
    return r and r[1] or ("item " .. id)
end

local function ChanceText(c)
    if not c or c <= 0 then return "?" end
    if c >= 100 then return "100%" end
    return string.format(c >= 1 and "%.1f%%" or "%.2f%%", c)
end

local function LevelColor(lo)
    if not lo or lo == 0 then return "|cffaaaaaa" end
    local c = GetQuestDifficultyColor and GetQuestDifficultyColor(lo) or { r = 1, g = 0.82, b = 0 }
    return string.format("|cff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255)
end

local function Describe(s)
    local top
    if s.kind == "vendor" then
        top = "|cff20ff20Buy:|r " .. (s.who or "?")
    elseif s.kind == "object" then
        top = (s.who or "?") .. " |cff888888(object)|r"
    else
        local lvl = s.lo and s.lo > 0 and ((s.hi and s.hi ~= s.lo) and (s.lo .. "-" .. s.hi) or tostring(s.lo)) or "??"
        top = LevelColor(s.lo) .. "[" .. lvl .. "]|r " .. (s.who or "?")
        if s.rankName then top = top .. " |cffffaa33" .. s.rankName .. "|r" end
    end
    local bits = {}
    if s.kind ~= "vendor" then
        bits[#bits + 1] = ChanceText(s.chance) .. (s.seen and " |cff88ff88(your kills)|r" or "")
    end
    if s.dungeon then
        bits[#bits + 1] = "inside " .. s.dungeon
    elseif s.zoneName then
        bits[#bits + 1] = s.zoneName
    end
    if (s.spawns or 0) > 1 then bits[#bits + 1] = s.spawns .. " spawns" end
    return top, table.concat(bits, ",  ")
end

local function Update()
    if not panel or not panel:IsShown() then return end
    title:SetText(itemId and ("Where to farm " .. ItemText(itemId)) or "Where to farm")
    FauxScrollFrame_Update(scroll, #spots, math.min(ROWS, #spots), ROW_H)
    local offset = FauxScrollFrame_GetOffset(scroll)
    for i = 1, ROWS do
        local row, s = rows[i], spots[offset + i]
        if s then
            local top, bottom = Describe(s)
            row.top:SetText((offset + i == 1 and "|cffffd100Best:|r " or "") .. top)
            row.bottom:SetText(bottom)
            row.s = s
            row:Show()
        else
            row.s = nil
            row:Hide()
        end
    end
end

local function Build()
    panel = CreateFrame("Frame", "LootCodexFarm", UIParent)
    panel:SetSize(W, 120 + ROWS * ROW_H)
    panel:SetFrameStrata("DIALOG")
    panel:SetClampedToScreen(true)
    panel:SetMovable(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    panel:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 } })
    tinsert(UISpecialFrames, "LootCodexFarm")    -- Escape closes it

    title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 18, -18)
    title:SetWidth(W - 54)
    title:SetJustifyV("TOP")
    title:SetJustifyH("LEFT")
    note = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    note:SetWidth(W - 36)
    note:SetJustifyV("TOP")
    note:SetJustifyH("LEFT")

    local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)

    hint = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("BOTTOMLEFT", 18, 16)
    hint:SetWidth(W - 36)
    hint:SetJustifyH("LEFT")
    hint:SetText("Best first: drop chance, how many spawn, their level against yours, elites and dungeons"
        .. " count for less.  Click: show on map.")

    scroll = CreateFrame("ScrollFrame", "LootCodexFarmScroll", panel, "FauxScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 14, -56)
    scroll:SetPoint("BOTTOMRIGHT", -36, 20)
    scroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, Update)
    end)

    rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, panel)
        row:SetSize(W - 54, ROW_H)
        row:SetPoint("TOPLEFT", 18, -56 - (i - 1) * ROW_H)
        row:SetFrameLevel(scroll:GetFrameLevel() + 2)     -- above the scroll frame, or it eats the clicks
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        row:GetHighlightTexture():SetBlendMode("ADD")
        row.top = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.top:SetPoint("TOPLEFT", 2, -3)
        row.top:SetPoint("RIGHT", -2, 0)
        row.top:SetJustifyH("LEFT")
        row.bottom = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        row.bottom:SetPoint("TOPLEFT", row.top, "BOTTOMLEFT", 8, -2)
        row.bottom:SetPoint("RIGHT", -2, 0)
        row.bottom:SetJustifyH("LEFT")
        row:SetScript("OnClick", function(self)
            if not self.s then return end
            if IsShiftKeyDown() and itemId then
                local _, link = GetItemInfo(itemId)
                if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
                return
            end
            LC.ShowFarmSpot(self.s)
        end)
        rows[i] = row
    end
    panel:SetScript("OnShow", Update)
end

-- fits the panel to its texts: a long item name or note wraps and pushes the list down, and the panel
-- is only as tall as the places it lists (just the note when there are none)
local function Fit()
    local top = 18 + title:GetHeight() + 4 + note:GetHeight() + 8
    local shown = math.min(ROWS, #spots)
    local bottom = 16 + hint:GetHeight() + 8
    scroll:SetPoint("TOPLEFT", 14, -top)
    scroll:SetPoint("BOTTOMRIGHT", -36, bottom)
    for i, row in ipairs(rows) do row:SetPoint("TOPLEFT", 18, -top - (i - 1) * ROW_H) end
    if shown > 0 then scroll:Show() else scroll:Hide() end
    panel:SetHeight(top + shown * ROW_H + bottom)
end

function LC.ShowFarm(id)
    if not id then return end
    if not panel then Build() end
    itemId = id
    local hasPf
    spots, hasPf = LC.FarmSpots(id)
    panel:ClearAllPoints()
    if LootCodexFrame and LootCodexFrame:IsShown() then
        panel:SetPoint("TOPLEFT", LootCodexFrame, "TOPRIGHT", -4, 0)
    else
        panel:SetPoint("CENTER")
    end
    hint:SetText(#spots == 0 and "" or ("Best first: drop chance, how many spawn, their level against yours,"
        .. " elites and dungeons count for less.  Click: show on map."))
    if #spots == 0 then
        note:SetText(hasPf and "No known drop source: it may be crafted, a quest reward, or not drop at all."
            or "Nothing learned yet. Install pfQuest for every known drop source.")
    else
        note:SetText(string.format("%d place%s", #spots, #spots == 1 and "" or "s")
            .. (hasPf and "" or "  |cff888888(only what you've looted: install pfQuest for more)|r"))
    end
    if LC.HideDungeonQuests then LC.HideDungeonQuests() end   -- same spot beside the window
    title:SetText("Where to farm " .. ItemText(id))
    Fit()
    panel:Show()
    Update()
end

function LC.HideFarm() if panel then panel:Hide() end end
