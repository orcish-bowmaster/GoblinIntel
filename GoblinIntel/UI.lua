local _, ns = ...

--[[============================================================================
  GoblinIntel v0.1.0 - UI.lua
  ----------------------------------------------------------------------------
  - Bestiary & TTK / Opener Log Window (/gintel) with dark-obsidian /
    tarnished-gold / crimson-accent styling.
  - Draggable Target Mini-Card showing recorded mob stats, fastest Opener +
    Spell Set avg TTK, and most mana-efficient opener.
  - Blizzard Settings panel registration.
  - Zero pairs() usage.
============================================================================]]

local UI = {}
ns.UI = UI

local Core = ns.Core

local FLAT_TEX = "Interface\\Buttons\\WHITE8X8"
local MAIN_W, MAIN_H = 660, 470
local MOB_LIST_ROWS = 14
local COMBO_LIST_ROWS = 9

local mainFrame
local searchBox
local epochBtn
local mobRows = {}
local comboRows = {}
local detailTitle
local detailMeta
local detailEmpty
local deleteMobBtn
local filteredMobKeys = {}
local selectedNpcKey = nil
local mobScrollOffset = 0
local comboScrollOffset = 0
local currentComboCount = 0

local miniCard
local miniTitle
local miniLine1
local miniLine2

local function MakeCard(parent, width, height)
    local card = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    card:SetSize(width, height)
    card:SetBackdrop({
        bgFile = FLAT_TEX,
        edgeFile = FLAT_TEX,
        edgeSize = 1,
    })
    card:SetBackdropColor(0.10, 0.088, 0.070, 0.90)
    card:SetBackdropBorderColor(0.32, 0.26, 0.16, 0.95)
    return card
end

local function MakeButton(parent, width, height, text, onClick, isPrimary)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(width, height)
    b:SetBackdrop({
        bgFile = FLAT_TEX,
        edgeFile = FLAT_TEX,
        edgeSize = 1,
    })
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("CENTER", 0, 0)
    b.fs = fs
    b.isPrimary = isPrimary and true or false

    local function Style(self, hovered)
        if self.isPrimary then
            self:SetBackdropColor(hovered and 0.46 or 0.36, hovered and 0.14 or 0.10, hovered and 0.11 or 0.08, 0.96)
            self:SetBackdropBorderColor(hovered and 0.86 or 0.68, hovered and 0.68 or 0.50, hovered and 0.30 or 0.22, 1)
            self.fs:SetTextColor(1.0, 0.85, 0.28, 1)
        else
            self:SetBackdropColor(hovered and 0.20 or 0.14, hovered and 0.17 or 0.12, hovered and 0.13 or 0.095, 0.95)
            self:SetBackdropBorderColor(hovered and 0.72 or 0.38, hovered and 0.58 or 0.31, hovered and 0.30 or 0.19, 0.95)
            self.fs:SetTextColor(0.92, 0.89, 0.82, 1)
        end
    end
    function b:SetText(s) self.fs:SetText(s or "") end
    b:SetScript("OnEnter", function(self) Style(self, true) end)
    b:SetScript("OnLeave", function(self) Style(self, false) end)
    b:SetScript("OnClick", onClick)
    b:SetText(text)
    Style(b, false)
    return b
end

local function FormatSpellSetText(openerID, spellSet)
    local openerName = Core.GetSpellLabel(openerID)
    if not spellSet or #spellSet <= 1 then
        return openerName
    end
    local extras = {}
    for i = 1, #spellSet do
        if spellSet[i] ~= openerID then
            extras[#extras + 1] = Core.GetSpellLabel(spellSet[i])
        end
        if #extras >= 3 then break end
    end
    if #extras == 0 then
        return openerName
    end
    local suffix = (#spellSet - 1 > 3) and ", ..." or ""
    return openerName .. " + " .. table.concat(extras, ", ") .. suffix
end

-- ---- Target Mini-Card ----

function UI.RefreshMiniCard()
    if not miniCard then return end
    local db = Core.DB()
    if not db.settings.showMiniCard or not UnitExists("target") then
        miniCard:Hide()
        return
    end
    local guid = UnitGUID("target")
    local npcID = Core.ParseNpcID(guid)
    if not npcID then
        miniCard:Hide()
        return
    end
    local mob = db.mobs[tostring(npcID)]
    if not mob then
        miniCard:Hide()
        return
    end

    local hpStr = (mob.maxHP and mob.maxHP > 0) and (tostring(mob.maxHP) .. " HP") or "HP ?"
    miniTitle:SetText(string.format("|cffffd100%s|r |cff9f9480(Lv %d | %s) [%d kills]|r",
        mob.name or "Mob", mob.level or 0, hpStr, mob.totalKills or 0))

    local combos = Core.GetMobCombos(mob, db.settings.currentEpochOnly)
    if #combos == 0 then
        miniLine1:SetText("|cff9f9480No clean 1v1 opener logs for current filter yet.|r")
        miniLine2:SetText("")
    else
        local fastest = combos[1]
        local fastManaStr = (fastest.manaSamples and fastest.manaSamples > 0)
            and string.format("%.0f Net Mana", fastest.avgMana or 0) or "Net Mana n/a"
        miniLine1:SetText(string.format("|cff6ee78aFastest:|r %s  |cffffd100%.1fs|r (n=%d, %s)",
            FormatSpellSetText(fastest.openerID, fastest.spellSet),
            fastest.avgTTK or 0, fastest.count or 0, fastManaStr))

        local bestMana = nil
        for i = 1, #combos do
            if combos[i].manaSamples and combos[i].manaSamples > 0 then
                if not bestMana or (combos[i].avgMana or 999999) < (bestMana.avgMana or 999999) then
                    bestMana = combos[i]
                end
            end
        end
        if bestMana and bestMana ~= fastest then
            miniLine2:SetText(string.format("|cff66b2ffLow Net Mana:|r %s  |cffffd100%.1fs|r (%.0f Net Mana)",
                FormatSpellSetText(bestMana.openerID, bestMana.spellSet),
                bestMana.avgTTK or 0, bestMana.avgMana or 0))
        else
            local hpStr2 = (fastest.hpSamples and fastest.hpSamples > 0)
                and string.format("%.0f", fastest.avgHpLost or 0) or "n/a"
            miniLine2:SetText(string.format("|cff9f9480Range: %.1fs - %.1fs | Avg HP Lost: %s|r",
                fastest.minTTK or 0, fastest.maxTTK or 0, hpStr2))
        end
    end

    miniCard:Show()
end

local function BuildMiniCard()
    if miniCard then return end
    local s = Core.DB().settings

    miniCard = CreateFrame("Frame", "GoblinIntelMiniCard", UIParent, "BackdropTemplate")
    miniCard:SetSize(330, 62)
    miniCard:SetPoint(s.miniPoint or "TOP", UIParent, s.miniPoint or "TOP", s.miniX or 0, s.miniY or -140)
    miniCard:SetClampedToScreen(true)
    miniCard:SetMovable(true)
    miniCard:EnableMouse(true)
    miniCard:RegisterForDrag("LeftButton")
    miniCard:SetScript("OnDragStart", function(self)
        if not Core.DB().settings.miniCardLocked then self:StartMoving() end
    end)
    miniCard:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, _, x, y = self:GetPoint()
        local st = Core.DB().settings
        st.miniPoint = point or "TOP"
        st.miniX = math.floor((x or 0) + 0.5)
        st.miniY = math.floor((y or 0) + 0.5)
    end)
    miniCard:SetBackdrop({
        bgFile = FLAT_TEX,
        edgeFile = FLAT_TEX,
        edgeSize = 1,
    })
    miniCard:SetBackdropColor(0.06, 0.055, 0.045, 0.92)
    miniCard:SetBackdropBorderColor(0.58, 0.44, 0.20, 0.96)
    miniCard:Hide()

    miniTitle = miniCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    miniTitle:SetPoint("TOPLEFT", 8, -7)
    miniTitle:SetPoint("RIGHT", -8, 0)
    miniTitle:SetJustifyH("LEFT")
    miniTitle:SetWordWrap(false)

    miniLine1 = miniCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    miniLine1:SetPoint("TOPLEFT", 8, -24)
    miniLine1:SetPoint("RIGHT", -8, 0)
    miniLine1:SetJustifyH("LEFT")
    miniLine1:SetWordWrap(false)

    miniLine2 = miniCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    miniLine2:SetPoint("TOPLEFT", 8, -41)
    miniLine2:SetPoint("RIGHT", -8, 0)
    miniLine2:SetJustifyH("LEFT")
    miniLine2:SetWordWrap(false)
end

-- ---- Bestiary Window (/gintel) ----

local function RefreshDetails()
    local db = Core.DB()
    local mob = selectedNpcKey and db.mobs[selectedNpcKey] or nil
    if not mob then
        detailTitle:SetText("|cffffd100Select a Mob|r")
        detailMeta:SetText("Kill open-world mobs solo to record TTK and Opener + Spell-Set aggregates.")
        deleteMobBtn:Hide()
        for i = 1, COMBO_LIST_ROWS do comboRows[i]:Hide() end
        detailEmpty:SetText("No mob selected.")
        detailEmpty:Show()
        return
    end

    deleteMobBtn:Show()
    detailTitle:SetText(string.format("|cffffd100%s|r |cff9f9480(NPC #%d)|r", mob.name or "Unknown", mob.npcID or 0))
    detailMeta:SetText(string.format("Zone: %s | Lv %d | Max HP: %s | Total Kills: %d (%d clean 1v1)",
        mob.zone or "Unknown", mob.level or 0,
        (mob.maxHP and mob.maxHP > 0) and tostring(mob.maxHP) or "?",
        mob.totalKills or 0, mob.cleanKills or 0))

    local combos = Core.GetMobCombos(mob, db.settings.currentEpochOnly)
    currentComboCount = #combos
    local maxComboOff = math.max(0, currentComboCount - COMBO_LIST_ROWS)
    if comboScrollOffset > maxComboOff then comboScrollOffset = maxComboOff end
    if comboScrollOffset < 0 then comboScrollOffset = 0 end

    local shown = 0
    for i = 1, COMBO_LIST_ROWS do
        local rec = combos[i + comboScrollOffset]
        local row = comboRows[i]
        if rec then
            row.icon:SetTexture(Core.GetSpellIcon(rec.openerID))
            row.nameFs:SetText(FormatSpellSetText(rec.openerID, rec.spellSet))
            local manaTxt = (rec.manaSamples and rec.manaSamples > 0)
                and string.format("%.0f Net Mana", rec.avgMana or 0) or "Net Mana n/a"
            local hpTxt = (rec.hpSamples and rec.hpSamples > 0)
                and string.format("%.0f HP", rec.avgHpLost or 0) or "HP n/a"
            row.statsFs:SetText(string.format("|cffffd100%.1fs|r (%.1f-%.1f) | n=%d | %s | %s",
                rec.avgTTK or 0, rec.minTTK or 0, rec.maxTTK or 0,
                rec.count or 0, manaTxt, hpTxt))
            row:Show()
            shown = i
        else
            row:Hide()
        end
    end

    if shown == 0 then
        detailEmpty:SetText("No clean 1v1 opener records match the current filter.")
        detailEmpty:Show()
    else
        detailEmpty:Hide()
    end
end

function UI.RefreshBestiary()
    if not mainFrame or not mainFrame:IsShown() then return end
    local db = Core.DB()
    local q = (searchBox and searchBox:GetText() or ""):lower()

    if epochBtn then
        epochBtn:SetText(db.settings.currentEpochOnly and "Filter: Current Gear" or "Filter: All History")
    end

    for i = #filteredMobKeys, 1, -1 do filteredMobKeys[i] = nil end
    for i = #db.mobOrder, 1, -1 do
        local key = db.mobOrder[i]
        local mob = db.mobs[key]
        if mob then
            local nameL = (mob.name or ""):lower()
            local zoneL = (mob.zone or ""):lower()
            if q == "" or nameL:find(q, 1, true) or zoneL:find(q, 1, true) then
                filteredMobKeys[#filteredMobKeys + 1] = key
            end
        end
    end

    local maxMobOff = math.max(0, #filteredMobKeys - MOB_LIST_ROWS)
    if mobScrollOffset > maxMobOff then mobScrollOffset = maxMobOff end
    if mobScrollOffset < 0 then mobScrollOffset = 0 end

    if not selectedNpcKey or not db.mobs[selectedNpcKey] then
        selectedNpcKey = filteredMobKeys[1]
        comboScrollOffset = 0
    end

    for i = 1, MOB_LIST_ROWS do
        local key = filteredMobKeys[i + mobScrollOffset]
        local row = mobRows[i]
        if key and db.mobs[key] then
            local mob = db.mobs[key]
            row.npcKey = key
            local combos = Core.GetMobCombos(mob, db.settings.currentEpochOnly)
            local bestStr = (#combos > 0) and string.format("%.1fs", combos[1].avgTTK or 0) or "-"
            row.nameFs:SetText(mob.name or "Mob")
            row.subFs:SetText(string.format("Lv %d | %s | %dk | %s", mob.level or 0, mob.zone or "", mob.totalKills or 0, bestStr))
            if key == selectedNpcKey then
                row:SetBackdropColor(0.32, 0.12, 0.09, 0.92)
                row:SetBackdropBorderColor(0.82, 0.65, 0.28, 1)
            else
                row:SetBackdropColor(0.11, 0.095, 0.075, 0.85)
                row:SetBackdropBorderColor(0.28, 0.22, 0.14, 0.85)
            end
            row:Show()
        else
            row.npcKey = nil
            row:Hide()
        end
    end

    RefreshDetails()
end

local function BuildBestiaryWindow()
    if mainFrame then return end

    mainFrame = CreateFrame("Frame", "GoblinIntelFrame", UIParent, "BackdropTemplate")
    mainFrame:SetSize(MAIN_W, MAIN_H)
    mainFrame:SetPoint("CENTER", 0, 20)
    mainFrame:SetFrameStrata("DIALOG")
    mainFrame:SetMovable(true)
    mainFrame:EnableMouse(true)
    mainFrame:SetClampedToScreen(true)
    mainFrame:RegisterForDrag("LeftButton")
    mainFrame:SetScript("OnDragStart", mainFrame.StartMoving)
    mainFrame:SetScript("OnDragStop", mainFrame.StopMovingOrSizing)
    mainFrame:SetBackdrop({
        bgFile = FLAT_TEX,
        edgeFile = FLAT_TEX,
        edgeSize = 1,
    })
    mainFrame:SetBackdropColor(0.06, 0.055, 0.045, 0.96)
    mainFrame:SetBackdropBorderColor(0.58, 0.44, 0.20, 1)
    mainFrame:Hide()

    if UISpecialFrames then
        UISpecialFrames[#UISpecialFrames + 1] = "GoblinIntelFrame"
    end

    local title = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -12)
    title:SetText("|cffffd100GoblinIntel|r |cff9f9480v0.1.0|r")

    local sub = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -2)
    sub:SetTextColor(0.70, 0.65, 0.56, 1)
    sub:SetText("Open-World Bestiary & TTK / Opener Log (grouped by opener + spell set)")

    local closeBtn = MakeButton(mainFrame, 24, 24, "X", function() mainFrame:Hide() end, false)
    closeBtn:SetPoint("TOPRIGHT", -12, -12)

    -- Left Pane: Searchable Mob List
    local leftCard = MakeCard(mainFrame, 224, MAIN_H - 96)
    leftCard:SetPoint("TOPLEFT", 16, -52)
    leftCard:EnableMouseWheel(true)
    leftCard:SetScript("OnMouseWheel", function(_, delta)
        local maxOff = math.max(0, #filteredMobKeys - MOB_LIST_ROWS)
        mobScrollOffset = math.min(maxOff, math.max(0, mobScrollOffset - delta))
        UI.RefreshBestiary()
    end)

    searchBox = CreateFrame("EditBox", nil, leftCard, "InputBoxTemplate")
    searchBox:SetSize(198, 22)
    searchBox:SetPoint("TOPLEFT", 14, -8)
    searchBox:SetAutoFocus(false)
    searchBox:SetScript("OnTextChanged", function()
        mobScrollOffset = 0
        UI.RefreshBestiary()
    end)

    for i = 1, MOB_LIST_ROWS do
        local row = CreateFrame("Button", nil, leftCard, "BackdropTemplate")
        row:SetSize(208, 23)
        row:SetPoint("TOPLEFT", 8, -36 - (i - 1) * 24)
        row:SetBackdrop({
            bgFile = FLAT_TEX,
            edgeFile = FLAT_TEX,
            edgeSize = 1,
        })
        local nFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        nFs:SetPoint("TOPLEFT", 6, -2)
        nFs:SetPoint("RIGHT", -6, 0)
        nFs:SetJustifyH("LEFT")
        nFs:SetWordWrap(false)
        row.nameFs = nFs

        local sFs = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        sFs:SetPoint("BOTTOMLEFT", 6, 1)
        sFs:SetPoint("RIGHT", -6, 0)
        sFs:SetJustifyH("LEFT")
        sFs:SetWordWrap(false)
        row.subFs = sFs

        row:SetScript("OnClick", function(self)
            if self.npcKey then
                selectedNpcKey = self.npcKey
                comboScrollOffset = 0
                UI.RefreshBestiary()
            end
        end)
        row:Hide()
        mobRows[i] = row
    end

    -- Right Pane: Mob Opener & Spell-Set Leaderboard
    local rightCard = MakeCard(mainFrame, MAIN_W - 266, MAIN_H - 96)
    rightCard:SetPoint("TOPLEFT", leftCard, "TOPRIGHT", 10, 0)
    rightCard:EnableMouseWheel(true)
    rightCard:SetScript("OnMouseWheel", function(_, delta)
        local maxOff = math.max(0, currentComboCount - COMBO_LIST_ROWS)
        comboScrollOffset = math.min(maxOff, math.max(0, comboScrollOffset - delta))
        RefreshDetails()
    end)

    detailTitle = rightCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    detailTitle:SetPoint("TOPLEFT", 12, -10)

    deleteMobBtn = MakeButton(rightCard, 66, 20, "Delete", function()
        if selectedNpcKey then
            Core.DeleteMob(selectedNpcKey)
            selectedNpcKey = nil
            UI.RefreshBestiary()
            UI.RefreshMiniCard()
        end
    end, false)
    deleteMobBtn:SetPoint("TOPRIGHT", -10, -8)

    detailMeta = rightCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    detailMeta:SetPoint("TOPLEFT", 12, -28)
    detailMeta:SetPoint("RIGHT", -12, 0)
    detailMeta:SetJustifyH("LEFT")
    detailMeta:SetTextColor(0.75, 0.70, 0.60, 1)

    for i = 1, COMBO_LIST_ROWS do
        local row = CreateFrame("Frame", nil, rightCard, "BackdropTemplate")
        row:SetSize(MAIN_W - 290, 32)
        row:SetPoint("TOPLEFT", 12, -52 - (i - 1) * 35)
        row:SetBackdrop({
            bgFile = FLAT_TEX,
            edgeFile = FLAT_TEX,
            edgeSize = 1,
        })
        row:SetBackdropColor(0.08, 0.072, 0.058, 0.90)
        row:SetBackdropBorderColor(0.28, 0.22, 0.14, 0.90)

        local icon = row:CreateTexture(nil, "ARTWORK")
        icon:SetSize(24, 24)
        icon:SetPoint("LEFT", 4, 0)
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.icon = icon

        local nameFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        nameFs:SetPoint("TOPLEFT", icon, "TOPRIGHT", 6, -1)
        nameFs:SetPoint("RIGHT", -6, 0)
        nameFs:SetJustifyH("LEFT")
        nameFs:SetWordWrap(false)
        row.nameFs = nameFs

        local statsFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        statsFs:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 6, 1)
        statsFs:SetPoint("RIGHT", -6, 0)
        statsFs:SetJustifyH("LEFT")
        statsFs:SetWordWrap(false)
        statsFs:SetTextColor(0.78, 0.74, 0.66, 1)
        row.statsFs = statsFs

        row:Hide()
        comboRows[i] = row
    end

    detailEmpty = rightCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    detailEmpty:SetPoint("CENTER", rightCard, "CENTER", 0, -10)
    detailEmpty:SetTextColor(0.66, 0.60, 0.50, 1)

    -- Footer Bar
    epochBtn = MakeButton(mainFrame, 146, 24, "Filter: All History", function()
        local s = Core.DB().settings
        s.currentEpochOnly = not s.currentEpochOnly
        UI.RefreshBestiary()
        UI.RefreshMiniCard()
    end, true)
    epochBtn:SetPoint("BOTTOMLEFT", 16, 12)

    local cardBtn = MakeButton(mainFrame, 130, 24, "Toggle Mini-Card", function()
        local s = Core.DB().settings
        s.showMiniCard = not s.showMiniCard
        UI.RefreshMiniCard()
        ns.Print("Target Mini-Card " .. (s.showMiniCard and "enabled." or "disabled."))
    end, false)
    cardBtn:SetPoint("LEFT", epochBtn, "RIGHT", 8, 0)

    local clearBtn = MakeButton(mainFrame, 100, 24, "Clear All", function()
        Core.ClearAllData()
        selectedNpcKey = nil
        UI.RefreshBestiary()
        UI.RefreshMiniCard()
        ns.Print("Bestiary cleared.")
    end, false)
    clearBtn:SetPoint("BOTTOMRIGHT", -16, 12)
end

function UI.ToggleBestiary()
    BuildBestiaryWindow()
    if mainFrame:IsShown() then
        mainFrame:Hide()
    else
        mainFrame:Show()
        UI.RefreshBestiary()
    end
end

function UI.RegisterSettings()
    if not Settings or not Settings.RegisterCanvasLayoutCategory then return end
    local panel = CreateFrame("Frame")
    panel.name = "GoblinIntel"

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText("|cffffd100GoblinIntel|r")

    local desc = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    desc:SetText("Open-World Bestiary & TTK / Opener Log for WoW Forever. Use /gintel to open.")

    local openBtn = MakeButton(panel, 160, 28, "Open Bestiary (/gintel)", function()
        if SettingsPanel and SettingsPanel:IsShown() then
            HideUIPanel(SettingsPanel)
        end
        UI.ToggleBestiary()
    end, true)
    openBtn:SetPoint("TOPLEFT", desc, "BOTTOMLEFT", 0, -14)

    local ok, category = pcall(Settings.RegisterCanvasLayoutCategory, panel, "GoblinIntel")
    if ok and category then
        pcall(Settings.RegisterAddOnCategory, category)
    end
end

function UI.Init()
    BuildMiniCard()
    UI.RegisterSettings()
    UI.RefreshMiniCard()
end
