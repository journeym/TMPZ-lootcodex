-- Dungeon quests: a panel beside the window's Dungeons tab listing the quests that belong to the picked
-- dungeon (QuestData.lua, built offline from pfQuest + pfQuest-epoch by tools/build_dungeon_quests.py).
-- Your faction's and neutral quests, sorted by level, with done / in your log marks. Click a quest to see
-- it on the map (needs pfQuest), shift-click to link it in chat.

LootCodex = LootCodex or {}
local LC = LootCodex

local ROWS, ROW_H, W = 22, 26, 330
local panel, scroll, rows, title, note, otherSide
local shown = {}                -- the rows on screen: { id, title, lvl, min, side, giver, zone, flags }
local current                   -- the dungeon being listed
local done, doneAsked = {}, false

local function Print(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffTMPZ-LootCodex:|r " .. msg) end

local function MySide()
    local f = UnitFactionGroup("player")
    return f == "Horde" and "H" or "A"
end

local function List(dungeon)
    return dungeon and LootCodexQuests and LootCodexQuests[dungeon] or nil
end

-- quests in the dungeon for this faction (or every one, with "show the other faction" ticked)
local function Visible(dungeon)
    local out = {}
    local side = MySide()
    local all = LootCodexDB and LootCodexDB.dqOtherSide
    for _, q in ipairs(List(dungeon) or {}) do
        if all or q[5] == "B" or q[5] == side then out[#out + 1] = q end
    end
    table.sort(out, function(a, b)
        if a[3] ~= b[3] then return a[3] < b[3] end
        return a[2] < b[2]
    end)
    return out
end

function LC.DungeonQuestCount(dungeon)
    return #Visible(dungeon)
end

local function InLog()
    local t = {}
    for i = 1, GetNumQuestLogEntries() do
        local link = GetQuestLink(i)
        local id = link and tonumber(link:match("quest:(%d+)"))
        if id then t[id] = true end
    end
    return t
end

local function Color(lvl)
    local c = GetQuestDifficultyColor and GetQuestDifficultyColor(lvl) or { r = 1, g = 0.82, b = 0 }
    return string.format("|cff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255)
end

local SIDE_TEXT = { A = "|cff3399ffAlliance|r", H = "|cffff3333Horde|r", B = "both factions" }

local function Update()
    if not panel or not panel:IsShown() then return end
    shown = Visible(current)
    local log = InLog()
    title:SetText(current and (current .. " quests") or "Dungeon quests")
    if not current then
        note:SetText("Pick a dungeon on the left.")
    elseif #shown == 0 then
        note:SetText("No quests known for this dungeon.")
    else
        local n = 0
        for _, q in ipairs(shown) do if done[q[1]] then n = n + 1 end end
        note:SetText(string.format("%d quests, %d done.  |cffff9933*|r = Epoch quest", #shown, n))
    end
    FauxScrollFrame_Update(scroll, #shown, ROWS, ROW_H)
    local offset = FauxScrollFrame_GetOffset(scroll)
    for i = 1, ROWS do
        local row, q = rows[i], shown[offset + i]
        if q then
            local mark = done[q[1]] and "  |cff20ff20(done)|r" or log[q[1]] and "  |cffffd100(in your log)|r" or ""
            row.top:SetText(string.format("%s[%d]|r %s%s%s", Color(q[3]), q[3], q[2],
                q[8] == 1 and " |cffff9933*|r" or "", mark))
            local giver = q[6] ~= "" and q[6] or "?"
            row.bottom:SetText(giver .. (q[7] ~= "" and (", " .. q[7]) or "")
                .. (q[5] ~= MySide() and q[5] ~= "B" and ("  " .. SIDE_TEXT[q[5]]) or ""))
            if done[q[1]] then row.top:SetAlpha(0.55) else row.top:SetAlpha(1) end
            row.q = q
            row:Show()
        else
            row.q = nil
            row:Hide()
        end
    end
end

local function ShowOnMap(q)
    if not (pfDatabase and pfDatabase.SearchQuestID and pfMap) then
        Print("install pfQuest to see quests on the map.")
        return
    end
    local ok, maps = pcall(pfDatabase.SearchQuestID, pfDatabase, q[1], { addon = "PFDB" })
    if not ok or not maps then
        Print("pfQuest doesn't know where \"" .. q[2] .. "\" is.")
        return
    end
    pcall(pfMap.UpdateNodes, pfMap)
    if pfDatabase.GetBestMap and pfMap.ShowMapID then pcall(pfMap.ShowMapID, pfMap, pfDatabase:GetBestMap(maps)) end
end

local function Build()
    panel = CreateFrame("Frame", "LootCodexDungeonQuests", LootCodexFrame)
    panel:SetSize(W, 660)
    panel:SetPoint("TOPLEFT", LootCodexFrame, "TOPRIGHT", -4, 0)
    panel:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 } })
    panel:EnableMouse(true)
    panel:SetClampedToScreen(true)

    title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 18, -18)
    title:SetPoint("RIGHT", -36, 0)
    title:SetJustifyH("LEFT")
    note = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    note:SetPoint("RIGHT", -18, 0)
    note:SetJustifyH("LEFT")

    local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)

    otherSide = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    otherSide:SetSize(22, 22)
    otherSide:SetPoint("BOTTOMLEFT", 14, 14)
    local t = otherSide:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    t:SetPoint("LEFT", otherSide, "RIGHT", 1, 1)
    t:SetText("Show the other faction's quests too")
    otherSide:SetScript("OnClick", function(self)
        LootCodexDB.dqOtherSide = self:GetChecked() and true or nil
        Update()
        if LC.SyncControls then LC.SyncControls() end     -- the count on the button
    end)
    local hint = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("BOTTOMRIGHT", -18, 20)
    hint:SetText("Click: map   Shift-click: link")

    scroll = CreateFrame("ScrollFrame", "LootCodexDungeonQuestsScroll", panel, "FauxScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 14, -56)
    scroll:SetPoint("BOTTOMRIGHT", -36, 42)
    scroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, Update)
    end)

    rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, panel)
        row:SetSize(W - 50, ROW_H)
        row:SetPoint("TOPLEFT", 18, -56 - (i - 1) * ROW_H)
        row:SetFrameLevel(scroll:GetFrameLevel() + 2)     -- above the scroll frame, or it eats the clicks
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        row:GetHighlightTexture():SetBlendMode("ADD")
        row.top = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.top:SetPoint("TOPLEFT", 2, -2)
        row.top:SetPoint("RIGHT", -2, 0)
        row.top:SetJustifyH("LEFT")
        row.bottom = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        row.bottom:SetPoint("TOPLEFT", row.top, "BOTTOMLEFT", 8, -1)
        row.bottom:SetPoint("RIGHT", -2, 0)
        row.bottom:SetJustifyH("LEFT")
        row:SetScript("OnClick", function(self)
            local q = self.q
            if not q then return end
            if IsShiftKeyDown() then
                local link = string.format("|cffffff00|Hquest:%d:%d|h[%s]|h|r", q[1], q[3], q[2])
                if ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
            else
                ShowOnMap(q)
            end
        end)
        row:SetScript("OnEnter", function(self)
            local q = self.q
            if not q then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(q[2], 1, 0.82, 0)
            GameTooltip:AddDoubleLine("Quest level", q[3], 1, 1, 1, 1, 1, 1)
            if q[4] > 0 then GameTooltip:AddDoubleLine("Can start at", q[4], 1, 1, 1, 1, 1, 1) end
            if q[6] ~= "" then
                GameTooltip:AddDoubleLine("From", q[6] .. (q[7] ~= "" and (", " .. q[7]) or ""), 1, 1, 1, 1, 1, 1)
            end
            GameTooltip:AddDoubleLine("For", SIDE_TEXT[q[5]] or "?", 1, 1, 1, 1, 1, 1)
            if q[8] == 1 then GameTooltip:AddLine("An Epoch quest (not in standard WoW)", 1, 0.6, 0.2) end
            if done[q[1]] then GameTooltip:AddLine("You've done this one", 0.2, 1, 0.2) end
            GameTooltip:AddLine("Quest " .. q[1], 0.5, 0.5, 0.5)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        rows[i] = row
    end
    panel:SetScript("OnShow", Update)
end

-- which quests this character has finished: asked once per session, the server answers by event
local ev = CreateFrame("Frame")
ev:RegisterEvent("QUEST_QUERY_COMPLETE")
ev:RegisterEvent("QUEST_LOG_UPDATE")
ev:SetScript("OnEvent", function(_, event)
    if event == "QUEST_QUERY_COMPLETE" and GetQuestsCompleted then
        wipe(done)
        GetQuestsCompleted(done)
    end
    Update()
end)

local function AskDone()
    if doneAsked or not QueryQuestsCompleted then return end
    doneAsked = true
    QueryQuestsCompleted()
end

-- the window calls this with the picked dungeon (nil = none) whenever the filters change
function LC.DungeonQuestsFor(dungeon)
    current = dungeon
    Update()
end

function LC.ToggleDungeonQuests(dungeon)
    if not LootCodexFrame then return end
    if not panel then Build() end
    current = dungeon
    if panel:IsShown() then panel:Hide() return end
    if LC.HideFarm then LC.HideFarm() end              -- same spot beside the window
    AskDone()
    otherSide:SetChecked(LootCodexDB and LootCodexDB.dqOtherSide)
    panel:Show()
end

function LC.HideDungeonQuests()
    if panel then panel:Hide() end
end
