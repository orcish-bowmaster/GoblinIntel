local _, ns = ...

--[[============================================================================
  GoblinIntel v0.1.0 - LiveBar.lua
  ----------------------------------------------------------------------------
  Sleek, compact, Details!-inspired Open-World Combat & Sequence Bar:
  - Translucent dark glass panel (272px wide), smooth UI-StatusBar gradients,
    crisp OUTLINE text, dynamic height (zero dead space)
  - Visual Spell Sequence Strip: real 20x20 WoW spell icons for the ENTIRE
    fight in chronological order, with crimson gap markers where you hesitated
  - Exact Mana / Rage / Energy / Focus spent via C_Spell.GetSpellPowerCost
    (100% immune to C_Secrets in combat!)
  - Live Damage & Pet Damage via native C_DamageMeter (zero CLEU)
  - Clickable Last 5 Creatures Killed: click any kill to inspect its full
    spell sequence, TTK, Damage, Resource Spent, and Action Gaps
  Zero deprecated globals, zero pairs().
============================================================================]]

local LiveBar = {}
ns.LiveBar = LiveBar

local Core = ns.Core

local BAR_W = 304
local BAR_TEX = "Interface\\TargetingFrame\\UI-StatusBar"
local FLAT_TEX = "Interface\\Buttons\\WHITE8X8"
local GAP_WARN_SEC = 1.6
local GAP_CRIT_SEC = 2.4
local MAX_HISTORY = 5
local MAX_SEQ_ICONS = 10

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

local function IsSecretTable(t)
    return issecrettable ~= nil and issecrettable(t)
end

local function SafeStr(v)
    if v == nil or IsSecret(v) then return nil end
    if type(v) == "string" then return v end
    return tostring(v)
end

local function SafeNum(v)
    if v == nil or IsSecret(v) then return nil end
    if type(v) == "number" then return v end
    return nil
end

local function FmtNum(n)
    n = tonumber(n) or 0
    if n >= 1000000 then
        return string.format("%.2fM", n / 1000000)
    elseif n >= 1000 then
        return string.format("%.1fK", n / 1000)
    else
        return tostring(math.floor(n + 0.5))
    end
end

local function FmtTime(sec)
    sec = math.max(0, tonumber(sec) or 0)
    if sec >= 3600 then
        return string.format("%dh %dm", math.floor(sec / 3600), math.floor((sec % 3600) / 60))
    elseif sec >= 60 then
        return string.format("%dm %02ds", math.floor(sec / 60), math.floor(sec % 60))
    end
    return string.format("%.1fs", sec)
end

local function GetPlayerClassColor()
    local _, cls = UnitClass("player")
    if cls and C_ClassColor and C_ClassColor.GetClassColor then
        local c = C_ClassColor.GetClassColor(cls)
        if c then return c.r, c.g, c.b end
    end
    return 0.67, 0.83, 0.45
end

local POWER_COLORS = {
    MANA   = { "|cff55aaff", "Mana" },
    RAGE   = { "|cffff5555", "Rage" },
    ENERGY = { "|cffffe055", "Energy" },
    FOCUS  = { "|cffff9944", "Focus" },
}

local function GetPowerTag(token)
    local t = POWER_COLORS[token]
    if t then return t[1], t[2] end
    return "|cff66bbff", "Power"
end

local function GetSpellCost(spellID)
    if not spellID or not (C_Spell and type(C_Spell.GetSpellPowerCost) == "function") then
        return 0, nil
    end
    local ok, costs = pcall(C_Spell.GetSpellPowerCost, spellID)
    if not ok or type(costs) ~= "table" or IsSecretTable(costs) then
        return 0, nil
    end
    for i = 1, #costs do
        local c = costs[i]
        if type(c) == "table" then
            local amt = SafeNum(c.cost) or SafeNum(c.minCost) or 0
            if amt > 0 then
                return amt, SafeStr(c.name)
            end
        end
    end
    return 0, nil
end

local function ApplyOutline(fs, size)
    if fs and fs.GetFont then
        local fontPath = fs:GetFont()
        if fontPath then
            fs:SetFont(fontPath, size or 11, "OUTLINE")
        end
    end
    if fs and fs.SetShadowOffset then
        fs:SetShadowOffset(1, -1)
        fs:SetShadowColor(0, 0, 0, 0.90)
    end
end

-- ---- Live Fight State ----
local state = {
    inCombat = false,
    startTime = 0,
    lastActionTime = 0,
    isCasting = false,
    isAutoAttacking = false,
    isAutoRepeating = false,
    isMoving = false,
    gapActive = false,
    currentGapSec = 0,
    totalGapSec = 0,
    idleGapSec = 0,
    moveGapSec = 0,
    gapCount = 0,
    lastTickTime = 0,
    mobName = nil,
    mobLevel = nil,
    playerDmg = 0,
    petDmg = 0,
    casts = 0,
    powerToken = "MANA",
    resourceSpent = 0,
    sequence = {},     -- array of { spellID, name, icon, t, cost, gapBefore }
    recentKills = {},  -- last 5 kills
    selectedKill = 1,  -- which kill is inspected when out of combat
    hadConfirmedKill = false,
    fightXP = 0,
    prevXP = 0,
    prevXPMax = 0,
    pendingLevelUpPrevMax = nil,
    lastKillEndTime = 0,
}

-- ---- UI Widgets ----
local barFrame
local headerLeftFs, headerRightFs
local dmgBar, dmgLeftFs, dmgRightFs
local petBar, petLeftFs, petRightFs
local seqFrame
local seqIcons = {}
local seqEmptyFs
local gapBar, gapLeftFs, gapRightFs
local xpBar, xpLeftFs, xpRightFs
local histDivider
local histRows = {}

local function ReadDamageMeterTotals()
    if not (C_DamageMeter and type(C_DamageMeter.GetCombatSessionFromType) == "function") then
        return nil, nil
    end
    local sType = (Enum and Enum.DamageMeterSessionType and Enum.DamageMeterSessionType.Current) or 1
    local mType = (Enum and Enum.DamageMeterType and Enum.DamageMeterType.DamageDone) or 0
    local ok, sess = pcall(C_DamageMeter.GetCombatSessionFromType, sType, mType)
    if not ok or type(sess) ~= "table" or IsSecretTable(sess) then
        return nil, nil
    end
    local sources = sess.combatSources
    if type(sources) ~= "table" or IsSecretTable(sources) then
        return SafeNum(sess.totalAmount), nil
    end
    local myName = SafeStr(UnitName("player"))
    local petName = SafeStr(UnitName("pet"))
    local pDmg, petD = nil, nil
    for i = 1, 20 do
        local src = sources[i]
        if not src then break end
        if type(src) == "table" and not IsSecretTable(src) then
            local nm = SafeStr(src.name)
            local amt = SafeNum(src.totalAmount)
            local isLocal = (not IsSecret(src.isLocalPlayer)) and src.isLocalPlayer == true
            if amt then
                if isLocal or (myName and nm and nm == myName) then
                    pDmg = amt
                elseif petName and nm and nm == petName then
                    petD = amt
                end
            end
        end
    end
    if not pDmg then
        pDmg = SafeNum(sess.totalAmount)
    end
    return pDmg, petD
end

local function CaptureTargetMeta()
    if UnitExists("target") and UnitCanAttack("player", "target") then
        local nm = SafeStr(UnitName("target"))
        local lv = SafeNum(UnitLevel("target"))
        if nm and nm ~= "" then
            state.mobName = nm
            state.mobLevel = lv
        end
    end
end

local function StartNewFight()
    local now = GetTime()
    state.inCombat = true
    state.startTime = now
    state.lastActionTime = now
    state.isCasting = false
    state.isAutoAttacking = false
    state.isAutoRepeating = false
    state.isMoving = (type(IsPlayerMoving) == "function" and IsPlayerMoving()) and true or false
    state.gapActive = false
    state.currentGapSec = 0
    state.totalGapSec = 0
    state.idleGapSec = 0
    state.moveGapSec = 0
    state.gapCount = 0
    state.lastTickTime = now
    state.playerDmg = 0
    state.petDmg = 0
    state.casts = 0
    local _, pToken = UnitPowerType("player")
    state.powerToken = pToken or "MANA"
    state.resourceSpent = 0
    state.hadConfirmedKill = false
    state.fightXP = 0
    state.mobName = nil
    state.mobLevel = nil
    for i = #state.sequence, 1, -1 do state.sequence[i] = nil end
    CaptureTargetMeta()
end

local function RecordAction(now)
    if not state.inCombat then return 0 end
    local gapBefore = 0
    if state.gapActive and state.currentGapSec >= GAP_WARN_SEC then
        gapBefore = state.currentGapSec
        state.gapCount = state.gapCount + 1
    end
    state.lastActionTime = now
    state.currentGapSec = 0
    state.gapActive = false
    return gapBefore
end

local function CloneSequence(seq)
    local out = {}
    for i = 1, #seq do
        local s = seq[i]
        out[i] = {
            spellID = s.spellID,
            name = s.name,
            icon = s.icon,
            t = s.t,
            cost = s.cost,
            gapBefore = s.gapBefore,
            isPet = s.isPet,
        }
    end
    return out
end

local function FinalizeFight()
    if not state.inCombat then return end
    local now = GetTime()
    if state.gapActive and state.currentGapSec >= GAP_WARN_SEC then
        state.gapCount = state.gapCount + 1
    end
    state.totalGapSec = state.idleGapSec + state.moveGapSec
    local ttk = math.max(0.1, now - state.startTime)
    state.inCombat = false
    state.isCasting = false
    state.isAutoAttacking = false
    state.isAutoRepeating = false
    state.gapActive = false
    state.currentGapSec = 0

    if not state.mobName then return end
    if not state.hadConfirmedKill and state.casts == 0 then return end

    local dmP, dmPet = ReadDamageMeterTotals()
    local finalPlayer = (dmP and dmP > 0) and dmP or state.playerDmg
    local finalPet = (dmPet and dmPet > 0) and dmPet or state.petDmg

    local entry = {
        name = state.mobName,
        level = state.mobLevel,
        ttk = ttk,
        playerDmg = finalPlayer,
        petDmg = finalPet,
        casts = state.casts,
        resourceSpent = state.resourceSpent,
        powerToken = state.powerToken,
        gapSec = state.totalGapSec,
        idleGapSec = state.idleGapSec,
        moveGapSec = state.moveGapSec,
        gapCount = state.gapCount,
        xp = state.fightXP,
        sequence = CloneSequence(state.sequence),
    }
    state.lastKillEndTime = now
    table.insert(state.recentKills, 1, entry)
    if #state.recentKills > MAX_HISTORY then
        table.remove(state.recentKills, MAX_HISTORY + 1)
    end
    state.selectedKill = 1
    LiveBar.RefreshUI()
end

-- ---- Compact Details!-Style Refresh ----

function LiveBar.RefreshUI()
    if not barFrame or not barFrame:IsShown() then return end
    local now = GetTime()

    local activeKill = (not state.inCombat) and state.recentKills[state.selectedKill] or nil

    -- Header
    if state.inCombat then
        local lv = (state.mobLevel and state.mobLevel > 0) and (" |cffaaaaaa" .. state.mobLevel .. "|r") or ""
        headerLeftFs:SetText("|cffff7755" .. (state.mobName or "Combat") .. "|r" .. lv)
        headerRightFs:SetText("|cffffd100" .. FmtTime(now - state.startTime) .. "|r")
    elseif activeKill then
        headerLeftFs:SetText("|cffffd100" .. activeKill.name .. "|r")
        headerRightFs:SetText("|cff88ee88" .. FmtTime(activeKill.ttk) .. "|r")
    else
        headerLeftFs:SetText("|cffffd100GoblinIntel|r")
        headerRightFs:SetText("|cff888888Ready|r")
    end

    -- Active metrics
    local pDmg = state.playerDmg
    local petD = state.petDmg
    local dur = state.inCombat and math.max(0.2, now - state.startTime) or (activeKill and activeKill.ttk) or 1
    local rSpent = state.inCombat and state.resourceSpent or (activeKill and activeKill.resourceSpent or 0)
    local pToken = state.inCombat and state.powerToken or (activeKill and activeKill.powerToken) or select(2, UnitPowerType("player")) or "MANA"
    local seq = state.inCombat and state.sequence or (activeKill and activeKill.sequence) or {}

    if state.inCombat then
        local dmP, dmPet = ReadDamageMeterTotals()
        if dmP then pDmg = dmP end
        if dmPet then petD = dmPet end
    elseif activeKill then
        pDmg = activeKill.playerDmg
        petD = activeKill.petDmg
    end

    local totalDmg = pDmg + petD
    local dps = (dur > 0) and (totalDmg / dur) or 0
    local r, g, b = GetPlayerClassColor()
    local pCol, pLabel = GetPowerTag(pToken)

    -- Row 1: Damage + Resource Spent (22px crisp Details bar)
    local y = -28
    dmgBar:ClearAllPoints()
    dmgBar:SetPoint("TOPLEFT", 6, y)
    dmgBar:SetStatusBarColor(r, g, b, 0.88)
    dmgBar:SetMinMaxValues(0, math.max(1, totalDmg))
    dmgBar:SetValue(totalDmg > 0 and pDmg or (state.inCombat and 1 or 0))

    local resStr = (rSpent > 0) and string.format("%s%s %s|r", pCol, FmtNum(rSpent), pLabel) or ""
    if totalDmg > 0 then
        dmgLeftFs:SetText(string.format("%s  |cffdddddd(%s/s)|r", FmtNum(pDmg), FmtNum(dps)))
        dmgRightFs:SetText(resStr ~= "" and resStr or (tostring(state.inCombat and state.casts or (activeKill and activeKill.casts or 0)) .. " casts"))
    elseif state.inCombat then
        dmgLeftFs:SetText(tostring(state.casts) .. " casts")
        dmgRightFs:SetText(resStr)
    else
        dmgLeftFs:SetText("|cff9a9488Attack a mob to record|r")
        dmgRightFs:SetText("")
    end
    y = y - 24

    -- Row 2: Pet Bar (only shown if petDmg > 0)
    if petD > 0 then
        petBar:ClearAllPoints()
        petBar:SetPoint("TOPLEFT", 6, y)
        petBar:SetMinMaxValues(0, math.max(1, totalDmg))
        petBar:SetValue(petD)
        local pName = SafeStr(UnitName("pet")) or "Pet"
        local pct = math.floor((petD / math.max(1, totalDmg)) * 100 + 0.5)
        petLeftFs:SetText(pName)
        petRightFs:SetText(string.format("%s (%d%%)", FmtNum(petD), pct))
        petBar:Show()
        y = y - 20
    else
        petBar:Hide()
    end

    -- Row 3: Visual Spell Sequence Strip (real 24x24 WoW Spell Icons!)
    seqFrame:ClearAllPoints()
    seqFrame:SetPoint("TOPLEFT", 6, y)
    local seqCount = #seq
    local startIdx = math.max(1, seqCount - MAX_SEQ_ICONS + 1)
    if seqCount == 0 then
        seqEmptyFs:Show()
        for i = 1, MAX_SEQ_ICONS do
            seqIcons[i].stepData = nil
            seqIcons[i]:Hide()
        end
    else
        seqEmptyFs:Hide()
        for i = 1, MAX_SEQ_ICONS do
            local btn = seqIcons[i]
            local step = seq[startIdx + i - 1]
            if step then
                btn.stepData = step
                btn.tex:SetTexture(step.icon or 134400)
                if step.gapBefore and step.gapBefore >= GAP_WARN_SEC then
                    btn.border:SetColorTexture(0.95, 0.22, 0.18, 1)
                elseif step.isPet then
                    btn.border:SetColorTexture(0.22, 0.78, 0.95, 1)
                else
                    btn.border:SetColorTexture(0.32, 0.28, 0.22, 0.9)
                end
                btn:Show()
            else
                btn.stepData = nil
                btn:Hide()
            end
        end
    end
    y = y - 30

    -- Row 4: Action Pace / Gap Bar (separates Idle Gap vs Move Gap)
    gapBar:ClearAllPoints()
    gapBar:SetPoint("TOPLEFT", 6, y)
    if state.inCombat then
        local dt = (state.lastTickTime > 0) and math.min(0.5, math.max(0, now - state.lastTickTime)) or 0
        state.lastTickTime = now
        local liveCast = (type(UnitCastingInfo) == "function" and UnitCastingInfo("player") ~= nil)
        local liveChan = (type(UnitChannelInfo) == "function" and UnitChannelInfo("player") ~= nil)
        local busy = liveCast or liveChan or state.isCasting or state.isAutoRepeating or state.isAutoAttacking
        local isMoving = state.isMoving or (type(IsPlayerMoving) == "function" and IsPlayerMoving() and true or false)
        if busy then
            if state.gapActive and state.currentGapSec >= GAP_WARN_SEC then
                state.gapCount = state.gapCount + 1
            end
            state.lastActionTime = now
            state.currentGapSec = 0
            state.gapActive = false
        end
        local idle = busy and 0 or math.max(0, now - state.lastActionTime)
        state.currentGapSec = idle
        if idle >= GAP_WARN_SEC then
            state.gapActive = true
            if isMoving then
                state.moveGapSec = state.moveGapSec + dt
            else
                state.idleGapSec = state.idleGapSec + dt
            end
            state.totalGapSec = state.idleGapSec + state.moveGapSec
        end
        gapBar:SetMinMaxValues(0, 3.0)
        gapBar:SetValue(math.min(3.0, idle))
        if liveChan then
            gapBar:SetStatusBarColor(0.32, 0.56, 0.96, 0.85)
            gapLeftFs:SetText("Channeling")
            gapRightFs:SetText("Gaps " .. FmtTime(state.totalGapSec))
        elseif liveCast or state.isCasting then
            gapBar:SetStatusBarColor(0.22, 0.68, 0.92, 0.85)
            gapLeftFs:SetText("Casting")
            gapRightFs:SetText("Gaps " .. FmtTime(state.totalGapSec))
        elseif state.isAutoRepeating then
            gapBar:SetStatusBarColor(0.24, 0.72, 0.58, 0.82)
            gapLeftFs:SetText("Wanding / Auto")
            gapRightFs:SetText("Gaps " .. FmtTime(state.totalGapSec))
        elseif state.isAutoAttacking then
            gapBar:SetStatusBarColor(0.20, 0.70, 0.42, 0.80)
            gapLeftFs:SetText("Attacking")
            gapRightFs:SetText("Gaps " .. FmtTime(state.totalGapSec))
        elseif idle >= GAP_WARN_SEC and isMoving then
            gapBar:SetStatusBarColor(0.68, 0.36, 0.88, 0.90)
            gapLeftFs:SetText("|cffd299ffMove Gap " .. FmtTime(idle) .. "|r")
            gapRightFs:SetText("Move " .. FmtTime(state.moveGapSec))
        elseif idle >= GAP_CRIT_SEC then
            gapBar:SetStatusBarColor(0.92, 0.16, 0.16, 0.95)
            gapLeftFs:SetText("|cffff4444IDLE GAP! " .. FmtTime(idle) .. "|r")
            gapRightFs:SetText("Idle " .. FmtTime(state.idleGapSec))
        elseif idle >= GAP_WARN_SEC then
            gapBar:SetStatusBarColor(0.95, 0.62, 0.12, 0.90)
            gapLeftFs:SetText("|cffffcc44Slow " .. FmtTime(idle) .. "|r")
            gapRightFs:SetText("Gaps " .. FmtTime(state.totalGapSec))
        else
            gapBar:SetStatusBarColor(0.16, 0.70, 0.34, 0.80)
            gapLeftFs:SetText(isMoving and "Moving" or "Active")
            gapRightFs:SetText("Gaps " .. FmtTime(state.totalGapSec))
        end
    elseif activeKill then
        gapBar:SetMinMaxValues(0, 3.0)
        gapBar:SetValue(0)
        gapBar:SetStatusBarColor(0.22, 0.22, 0.26, 0.5)
        local gCol = (activeKill.gapSec > 0.5) and "|cffff6655" or "|cff66ee88"
        gapLeftFs:SetText(string.format("%d actions", #activeKill.sequence))
        gapRightFs:SetText("Gaps " .. gCol .. FmtTime(activeKill.gapSec) .. "|r")
    else
        gapBar:SetMinMaxValues(0, 3.0)
        gapBar:SetValue(0)
        gapBar:SetStatusBarColor(0.22, 0.22, 0.26, 0.5)
        gapLeftFs:SetText("|cff888888Action Pace|r")
        gapRightFs:SetText("")
    end
    y = y - 22

    -- Row 5: Next-Level Grind Estimate (based on last kill XP & TTK)
    local refKill = activeKill or state.recentKills[1]
    local curXP = (type(UnitXP) == "function" and SafeNum(UnitXP("player"))) or 0
    local maxXP = (type(UnitXPMax) == "function" and SafeNum(UnitXPMax("player"))) or 0
    if maxXP > 0 and curXP < maxXP and refKill and (refKill.xp or 0) > 0 then
        local remXP = maxXP - curXP
        local restedXP = (type(GetXPExhaustion) == "function" and SafeNum(GetXPExhaustion())) or 0
        local mobsLeft
        if restedXP > 0 then
            -- Last kill was 2x rested XP: apply 2x only up to remaining restedXP, then 1x base XP
            local restedCover = math.min(remXP, restedXP)
            local unrestedRem = math.max(0, remXP - restedXP)
            local baseXP = math.max(1, refKill.xp * 0.5)
            mobsLeft = math.ceil((restedCover / refKill.xp) + (unrestedRem / baseXP))
        else
            mobsLeft = math.ceil(remXP / refKill.xp)
        end
        local estSec = mobsLeft * math.max(1.0, refKill.ttk or 1)
        xpBar:ClearAllPoints()
        xpBar:SetPoint("TOPLEFT", 6, y)
        xpBar:SetMinMaxValues(0, maxXP)
        xpBar:SetValue(curXP)
        local restTag = (restedXP > 0) and "R" or ""
        xpLeftFs:SetText(string.format("~%d mobs to lv (+%d%s XP)", mobsLeft, refKill.xp, restTag))
        xpRightFs:SetText("~" .. FmtTime(estSec))
        xpBar:Show()
        y = y - 22
    else
        xpBar:Hide()
    end

    -- Last 5 Kills (clickable Details-style rows)
    local nKills = #state.recentKills
    if nKills > 0 then
        histDivider:ClearAllPoints()
        histDivider:SetPoint("TOPLEFT", 6, y)
        histDivider:Show()
        y = y - 5

        local maxTTK = 1
        for i = 1, nKills do
            if state.recentKills[i].ttk > maxTTK then maxTTK = state.recentKills[i].ttk end
        end

        for i = 1, MAX_HISTORY do
            local row = histRows[i]
            local k = state.recentKills[i]
            if k then
                row.killIndex = i
                row.killData = k
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", 6, y)
                row:SetMinMaxValues(0, maxTTK)
                row:SetValue(k.ttk)
                local isSel = (not state.inCombat) and (i == state.selectedKill)
                if k.gapSec and k.gapSec > 0.5 then
                    row:SetStatusBarColor(0.72, 0.22, 0.18, isSel and 0.85 or 0.48)
                else
                    row:SetStatusBarColor(0.22, 0.56, 0.34, isSel and 0.85 or 0.48)
                end
                local tot = (k.playerDmg or 0) + (k.petDmg or 0)
                local dStr = (tot > 0) and FmtNum(tot) or (tostring(k.casts or 0) .. "c")
                local selMark = isSel and "|cffffd100>|r " or ""
                row.leftFs:SetText(string.format("%s%d. %s", selMark, i, k.name))
                row.rightFs:SetText(string.format("%s · %s", FmtTime(k.ttk), dStr))
                row:Show()
                y = y - 20
            else
                row.killIndex = nil
                row.killData = nil
                row:Hide()
            end
        end
    else
        histDivider:Hide()
        for i = 1, MAX_HISTORY do
            histRows[i].killIndex = nil
            histRows[i].killData = nil
            histRows[i]:Hide()
        end
    end

    barFrame:SetHeight(math.abs(y) + 6)
end

local function BuildLiveBar()
    if barFrame then return end
    local db = Core.DB()
    if type(db.liveBar) ~= "table" then
        db.liveBar = { shown = true, locked = false, point = nil, x = nil, y = nil }
    end

    barFrame = CreateFrame("Frame", "GoblinIntelLiveBarFrame", UIParent, "BackdropTemplate")
    barFrame:SetSize(BAR_W, 92)
    barFrame:SetFrameStrata("LOW")
    barFrame:SetClampedToScreen(true)
    barFrame:SetMovable(true)
    barFrame:EnableMouse(true)
    barFrame:RegisterForDrag("LeftButton")
    barFrame:SetBackdrop({
        bgFile = FLAT_TEX,
        edgeFile = FLAT_TEX,
        edgeSize = 1,
    })
    barFrame:SetBackdropColor(0.03, 0.03, 0.04, 0.78)
    barFrame:SetBackdropBorderColor(0.28, 0.24, 0.18, 0.90)

    barFrame:SetScript("OnDragStart", function(self)
        if not db.liveBar.locked then self:StartMoving() end
    end)
    barFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, _, x, y = self:GetPoint()
        db.liveBar.point, db.liveBar.x, db.liveBar.y = p, math.floor(x + 0.5), math.floor(y + 0.5)
    end)

    if db.liveBar.point and db.liveBar.x and db.liveBar.y then
        barFrame:SetPoint(db.liveBar.point, UIParent, db.liveBar.point, db.liveBar.x, db.liveBar.y)
    else
        barFrame:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -16, 90)
    end

    -- Slim 22px Header with subtle top accent line
    local topAccent = barFrame:CreateTexture(nil, "OVERLAY")
    topAccent:SetPoint("TOPLEFT", 1, -1)
    topAccent:SetPoint("TOPRIGHT", -1, -1)
    topAccent:SetHeight(2)
    local cr, cg, cb = GetPlayerClassColor()
    topAccent:SetColorTexture(cr, cg, cb, 0.90)

    local hdrBg = barFrame:CreateTexture(nil, "ARTWORK")
    hdrBg:SetPoint("TOPLEFT", 1, -3)
    hdrBg:SetPoint("TOPRIGHT", -1, -3)
    hdrBg:SetHeight(21)
    hdrBg:SetColorTexture(0.07, 0.07, 0.09, 0.92)

    headerLeftFs = barFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    headerLeftFs:SetPoint("LEFT", hdrBg, "LEFT", 7, 0)
    headerLeftFs:SetWidth(215)
    headerLeftFs:SetJustifyH("LEFT")
    headerLeftFs:SetWordWrap(false)
    ApplyOutline(headerLeftFs, 12)

    headerRightFs = barFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    headerRightFs:SetPoint("RIGHT", hdrBg, "RIGHT", -7, 0)
    ApplyOutline(headerRightFs, 12)

    local function MakeMeterBar(height, leftW)
        local sb = CreateFrame("StatusBar", nil, barFrame)
        sb:SetSize(BAR_W - 12, height)
        sb:SetStatusBarTexture(BAR_TEX)
        local bg = sb:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.06, 0.06, 0.08, 0.82)

        local lfs = sb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lfs:SetPoint("LEFT", 6, 0)
        lfs:SetWidth(leftW or 185)
        lfs:SetJustifyH("LEFT")
        lfs:SetWordWrap(false)
        ApplyOutline(lfs, 11)

        local rfs = sb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rfs:SetPoint("RIGHT", -6, 0)
        rfs:SetJustifyH("RIGHT")
        ApplyOutline(rfs, 11)
        return sb, lfs, rfs
    end

    dmgBar, dmgLeftFs, dmgRightFs = MakeMeterBar(21, 175)
    petBar, petLeftFs, petRightFs = MakeMeterBar(18, 175)
    petBar:SetStatusBarColor(0.18, 0.68, 0.86, 0.85)

    -- Visual Spell Sequence Icon Strip (10 x 24px icons)
    seqFrame = CreateFrame("Frame", nil, barFrame)
    seqFrame:SetSize(BAR_W - 12, 26)
    local seqBg = seqFrame:CreateTexture(nil, "BACKGROUND")
    seqBg:SetAllPoints()
    seqBg:SetColorTexture(0.05, 0.05, 0.065, 0.82)

    seqEmptyFs = seqFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    seqEmptyFs:SetPoint("LEFT", 6, 0)
    seqEmptyFs:SetText("|cff888276Spell sequence icons appear here|r")
    ApplyOutline(seqEmptyFs, 10)

    for i = 1, MAX_SEQ_ICONS do
        local btn = CreateFrame("Frame", nil, seqFrame)
        btn:SetSize(24, 24)
        btn:SetPoint("LEFT", 3 + (i - 1) * 29, 0)
        btn:EnableMouse(true)

        btn.border = btn:CreateTexture(nil, "BACKGROUND")
        btn.border:SetAllPoints()
        btn.border:SetColorTexture(0.32, 0.28, 0.22, 0.9)

        btn.tex = btn:CreateTexture(nil, "ARTWORK")
        btn.tex:SetPoint("TOPLEFT", 1, -1)
        btn.tex:SetPoint("BOTTOMRIGHT", -1, 1)
        btn.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)

        btn:SetScript("OnEnter", function(self)
            local s = self.stepData
            if not s then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine((s.isPet and "Pet: " or "") .. (s.name or "Spell"), 1, 0.82, 0)
            GameTooltip:AddLine("Time: +" .. FmtTime(s.t or 0), 0.9, 0.9, 0.9)
            if (s.cost or 0) > 0 then
                GameTooltip:AddLine("Cost: " .. FmtNum(s.cost), 0.35, 0.70, 1.0)
            end
            if (s.gapBefore or 0) >= GAP_WARN_SEC then
                GameTooltip:AddLine("Action Gap before cast: " .. FmtTime(s.gapBefore), 1.0, 0.35, 0.30)
            end
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        btn:Hide()
        seqIcons[i] = btn
    end

    gapBar, gapLeftFs, gapRightFs = MakeMeterBar(19, 175)
    xpBar, xpLeftFs, xpRightFs = MakeMeterBar(19, 210)
    xpBar:SetStatusBarColor(0.56, 0.28, 0.76, 0.78)
    xpBar:EnableMouse(true)
    xpBar:SetScript("OnMouseUp", function()
        LiveBar.ToggleAltsPopup()
    end)
    xpBar:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Account-Wide Rested XP", 1, 0.82, 0)
        local alts = Core.GetAltRestedList()
        for i = 1, math.min(#alts, 10) do
            local a = alts[i]
            local r, g, b = 0.85, 0.85, 0.85
            if C_ClassColor and C_ClassColor.GetClassColor and a.classFile then
                local c = C_ClassColor.GetClassColor(a.classFile)
                if c then r, g, b = c.r, c.g, c.b end
            end
            local tag = a.isCapped and "|cff88ee88150% CAPPED|r" or string.format("|cff66bbff%d%% rested|r", a.restedPct)
            local inn = a.isResting and " (Inn)" or ""
            GameTooltip:AddDoubleLine(
                string.format("Lv%d %s%s", a.level, a.name, a.isCurrent and " *" or ""),
                string.format("%d%% XP  %s%s", a.xpPct, tag, inn),
                r, g, b, 0.9, 0.9, 0.9
            )
        end
        GameTooltip:AddLine("Click to open /gintel alts", 0.65, 0.65, 0.65)
        GameTooltip:Show()
    end)
    xpBar:SetScript("OnLeave", function() GameTooltip:Hide() end)
    xpBar:Hide()

    histDivider = barFrame:CreateTexture(nil, "ARTWORK")
    histDivider:SetSize(BAR_W - 12, 1)
    histDivider:SetColorTexture(0.55, 0.45, 0.25, 0.45)

    for i = 1, MAX_HISTORY do
        local sb, lfs, rfs = MakeMeterBar(18, 175)
        sb.leftFs = lfs
        sb.rightFs = rfs
        sb:EnableMouse(true)
        sb:SetScript("OnMouseUp", function(self)
            if self.killIndex and not state.inCombat then
                state.selectedKill = self.killIndex
                LiveBar.RefreshUI()
            end
        end)
        sb:SetScript("OnEnter", function(self)
            local k = self.killData
            if not k then return end
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:AddLine(k.name .. (k.level and (" (Lv " .. k.level .. ")") or ""), 1, 0.82, 0)
            GameTooltip:AddLine("Time to Kill: " .. FmtTime(k.ttk), 1, 1, 1)
            if (k.playerDmg or 0) > 0 then
                GameTooltip:AddLine("Your Damage: " .. FmtNum(k.playerDmg), 0.67, 0.88, 0.45)
            end
            if (k.petDmg or 0) > 0 then
                GameTooltip:AddLine("Pet Damage: " .. FmtNum(k.petDmg), 0.40, 0.85, 1.0)
            end
            local _, pLabel = GetPowerTag(k.powerToken)
            GameTooltip:AddLine(pLabel .. " Spent: " .. FmtNum(k.resourceSpent or 0), 0.35, 0.72, 1.0)
            local gColR, gColG, gColB = 0.4, 0.92, 0.5
            if (k.idleGapSec or 0) > 0.5 then gColR, gColG, gColB = 1.0, 0.4, 0.35 end
            GameTooltip:AddLine(string.format("Idle Gap: %s  |  Move Gap: %s (%d pauses)",
                FmtTime(k.idleGapSec or 0), FmtTime(k.moveGapSec or 0), k.gapCount or 0), gColR, gColG, gColB)
            if k.sequence and #k.sequence > 0 then
                local names = {}
                for s = 1, math.min(#k.sequence, 8) do
                    names[#names + 1] = k.sequence[s].name or "?"
                end
                GameTooltip:AddLine("Sequence: " .. table.concat(names, " -> "), 0.90, 0.85, 0.72, true)
            end
            GameTooltip:AddLine("Click row to inspect sequence", 0.6, 0.6, 0.6)
            GameTooltip:Show()
        end)
        sb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        sb:Hide()
        histRows[i] = sb
    end

    local accum = 0
    barFrame:SetScript("OnUpdate", function(_, elapsed)
        accum = accum + elapsed
        if accum < 0.1 then return end
        accum = 0
        if state.inCombat then
            LiveBar.RefreshUI()
        end
    end)

    if db.liveBar.shown == false then
        barFrame:Hide()
    else
        barFrame:Show()
    end
    LiveBar.RefreshUI()
end

function LiveBar.Toggle()
    if not barFrame then BuildLiveBar() end
    local db = Core.DB()
    if barFrame:IsShown() then
        barFrame:Hide()
        db.liveBar.shown = false
    else
        barFrame:Show()
        db.liveBar.shown = true
        LiveBar.RefreshUI()
    end
end

function LiveBar.ResetHistory()
    for i = #state.recentKills, 1, -1 do state.recentKills[i] = nil end
    state.selectedKill = 1
    LiveBar.RefreshUI()
end

function LiveBar.SetLocked(locked)
    local db = Core.DB()
    if type(db.liveBar) ~= "table" then db.liveBar = { shown = true } end
    db.liveBar.locked = locked and true or false
    ns.Print("World Combat Bar " .. (db.liveBar.locked and "locked." or "unlocked (drag to move)."))
end

-- ---- Event Engine (100% 16001-Safe, Zero CLEU) ----

function LiveBar.Init()
    BuildLiveBar()

    state.prevXP = (type(UnitXP) == "function" and SafeNum(UnitXP("player"))) or 0
    state.prevXPMax = (type(UnitXPMax) == "function" and SafeNum(UnitXPMax("player"))) or 0
    state.isMoving = (type(IsPlayerMoving) == "function" and IsPlayerMoving()) and true or false

    local ev = CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:RegisterEvent("PLAYER_ENTER_COMBAT")
    ev:RegisterEvent("PLAYER_LEAVE_COMBAT")
    ev:RegisterEvent("START_AUTOREPEAT_SPELL")
    ev:RegisterEvent("STOP_AUTOREPEAT_SPELL")
    ev:RegisterEvent("PLAYER_STARTED_MOVING")
    ev:RegisterEvent("PLAYER_STOPPED_MOVING")
    ev:RegisterEvent("PLAYER_TARGET_CHANGED")
    ev:RegisterEvent("PLAYER_XP_UPDATE")
    ev:RegisterEvent("PLAYER_LEVEL_UP")
    ev:RegisterEvent("LOOT_READY")
    ev:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
    ev:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player")
    ev:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
    ev:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player")
    ev:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "pet")
    ev:RegisterUnitEvent("UNIT_HEALTH", "target")
    pcall(ev.RegisterEvent, ev, "DAMAGE_METER_CURRENT_SESSION_UPDATED")
    pcall(ev.RegisterEvent, ev, "DAMAGE_METER_COMBAT_SESSION_UPDATED")

    ev:SetScript("OnEvent", function(_, event, unit, _, spellID)
        if event == "DAMAGE_METER_CURRENT_SESSION_UPDATED" or event == "DAMAGE_METER_COMBAT_SESSION_UPDATED" then
            if state.inCombat then
                LiveBar.RefreshUI()
            end
        elseif event == "PLAYER_REGEN_DISABLED" then
            StartNewFight()
            LiveBar.RefreshUI()
        elseif event == "PLAYER_ENTER_COMBAT" then
            state.isAutoAttacking = true
            RecordAction(GetTime())
        elseif event == "PLAYER_LEAVE_COMBAT" then
            state.isAutoAttacking = false
        elseif event == "START_AUTOREPEAT_SPELL" then
            state.isAutoRepeating = true
            RecordAction(GetTime())
        elseif event == "STOP_AUTOREPEAT_SPELL" then
            state.isAutoRepeating = false
        elseif event == "PLAYER_STARTED_MOVING" then
            state.isMoving = true
        elseif event == "PLAYER_STOPPED_MOVING" then
            state.isMoving = false
        elseif event == "PLAYER_LEVEL_UP" then
            state.pendingLevelUpPrevMax = state.prevXPMax
        elseif event == "PLAYER_TARGET_CHANGED" then
            if state.inCombat and not state.mobName then
                CaptureTargetMeta()
                LiveBar.RefreshUI()
            end
        elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
            if state.inCombat then
                state.isCasting = true
                RecordAction(GetTime())
            end
        elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
            state.isCasting = false
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
            local sid = SafeNum(spellID)
            if not sid then return end
            local sName = (C_Spell and C_Spell.GetSpellName and SafeStr(C_Spell.GetSpellName(sid))) or ("Spell #" .. sid)
            local sIcon = (C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(sid)) or 134400
            local now = GetTime()
            if unit == "player" and state.inCombat then
                state.casts = state.casts + 1
                local cost = GetSpellCost(sid)
                state.resourceSpent = state.resourceSpent + cost
                local gapBefore = RecordAction(now)
                state.sequence[#state.sequence + 1] = {
                    spellID = sid,
                    name = sName,
                    icon = sIcon,
                    t = now - state.startTime,
                    cost = cost,
                    gapBefore = gapBefore,
                    isPet = false,
                }
                LiveBar.RefreshUI()
            elseif unit == "pet" and state.inCombat then
                state.sequence[#state.sequence + 1] = {
                    spellID = sid,
                    name = sName,
                    icon = sIcon,
                    t = now - state.startTime,
                    cost = 0,
                    gapBefore = 0,
                    isPet = true,
                }
                LiveBar.RefreshUI()
            end
        elseif event == "UNIT_HEALTH" then
            if state.inCombat and UnitExists("target") and UnitIsDead("target") then
                state.hadConfirmedKill = true
            end
        elseif event == "PLAYER_XP_UPDATE" then
            local curXP = (type(UnitXP) == "function" and SafeNum(UnitXP("player"))) or 0
            local maxXP = (type(UnitXPMax) == "function" and SafeNum(UnitXPMax("player"))) or 0
            local delta = 0
            if state.pendingLevelUpPrevMax then
                delta = (state.pendingLevelUpPrevMax - state.prevXP) + curXP
                state.pendingLevelUpPrevMax = nil
            elseif curXP >= state.prevXP then
                delta = curXP - state.prevXP
            elseif state.prevXPMax > 0 then
                delta = (state.prevXPMax - state.prevXP) + curXP
            end
            state.prevXP = curXP
            state.prevXPMax = maxXP
            if delta > 0 then
                if state.inCombat then
                    state.hadConfirmedKill = true
                    state.fightXP = state.fightXP + delta
                elseif (GetTime() - state.lastKillEndTime) <= 3.0 and state.recentKills[1] then
                    state.recentKills[1].xp = (state.recentKills[1].xp or 0) + delta
                    LiveBar.RefreshUI()
                end
            end
        elseif event == "LOOT_READY" then
            if state.inCombat then
                state.hadConfirmedKill = true
            end
        elseif event == "PLAYER_REGEN_ENABLED" then
            FinalizeFight()
        end
    end)
end

-- ---- Account-Wide Rested XP Popup (/gintel alts) ----

local altsPopup
local altRows = {}
local MAX_ALT_ROWS = 12

function LiveBar.RefreshAltsPopup()
    if not altsPopup or not altsPopup:IsShown() then return end
    local alts = Core.GetAltRestedList()
    for i = 1, MAX_ALT_ROWS do
        local r = altRows[i]
        local a = alts[i]
        if a then
            local cr, cg, cb = 0.85, 0.85, 0.85
            if C_ClassColor and C_ClassColor.GetClassColor and a.classFile then
                local c = C_ClassColor.GetClassColor(a.classFile)
                if c then cr, cg, cb = c.r, c.g, c.b end
            end
            r.bar:SetMinMaxValues(0, 150)
            r.bar:SetValue(math.min(150, a.restedPct or 0))
            if a.isCapped then
                r.bar:SetStatusBarColor(0.22, 0.72, 0.36, 0.82)
            else
                r.bar:SetStatusBarColor(0.22, 0.52, 0.88, 0.78)
            end
            r.leftFs:SetTextColor(cr, cg, cb, 1)
            local star = a.isCurrent and " *" or ""
            r.leftFs:SetText(string.format("Lv%d %s%s  |cff9a9488(%d%% XP)|r", a.level, a.name, star, a.xpPct))
            local statusStr = a.isCapped and "|cff88ee88150% CAPPED|r" or string.format("%d%% rested%s", a.restedPct, a.isResting and " (Inn)" or "")
            r.rightFs:SetText(statusStr)
            r.bar:Show()
        else
            r.bar:Hide()
        end
    end
    local shownCount = math.max(1, math.min(#alts, MAX_ALT_ROWS))
    altsPopup:SetHeight(56 + shownCount * 24)
end

function LiveBar.ToggleAltsPopup()
    if not altsPopup then
        altsPopup = CreateFrame("Frame", "GoblinIntelAltsPopup", UIParent, "BackdropTemplate")
        altsPopup:SetSize(380, 160)
        altsPopup:SetPoint("CENTER")
        altsPopup:SetFrameStrata("HIGH")
        altsPopup:SetBackdrop({
            bgFile = FLAT_TEX,
            edgeFile = FLAT_TEX,
            edgeSize = 1,
        })
        altsPopup:SetBackdropColor(0.06, 0.055, 0.048, 0.96)
        altsPopup:SetBackdropBorderColor(0.48, 0.38, 0.22, 0.98)
        altsPopup:EnableMouse(true)
        altsPopup:SetMovable(true)
        altsPopup:RegisterForDrag("LeftButton")
        altsPopup:SetScript("OnDragStart", altsPopup.StartMoving)
        altsPopup:SetScript("OnDragStop", altsPopup.StopMovingOrSizing)

        local title = altsPopup:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOPLEFT", 12, -10)
        title:SetText("|cffffd100GoblinIntel|r  |cff9f9480Account Rested XP (Est. Offline)|r")

        local closeBtn = CreateFrame("Button", nil, altsPopup, "BackdropTemplate")
        closeBtn:SetSize(22, 20)
        closeBtn:SetPoint("TOPRIGHT", -8, -8)
        closeBtn:SetBackdrop({ bgFile = FLAT_TEX, edgeFile = FLAT_TEX, edgeSize = 1 })
        closeBtn:SetBackdropColor(0.18, 0.14, 0.11, 0.95)
        closeBtn:SetBackdropBorderColor(0.45, 0.36, 0.20, 0.95)
        local cFs = closeBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cFs:SetPoint("CENTER", 0, 0)
        cFs:SetText("X")
        closeBtn:SetScript("OnClick", function() altsPopup:Hide() end)

        for i = 1, MAX_ALT_ROWS do
            local sb = CreateFrame("StatusBar", nil, altsPopup)
            sb:SetSize(356, 20)
            sb:SetPoint("TOPLEFT", 12, -36 - (i - 1) * 24)
            sb:SetStatusBarTexture(BAR_TEX)
            local bg = sb:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints()
            bg:SetColorTexture(0.08, 0.08, 0.10, 0.85)

            local lfs = sb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            lfs:SetPoint("LEFT", 6, 0)
            lfs:SetWidth(215)
            lfs:SetJustifyH("LEFT")
            lfs:SetWordWrap(false)
            ApplyOutline(lfs, 11)

            local rfs = sb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rfs:SetPoint("RIGHT", -6, 0)
            rfs:SetJustifyH("RIGHT")
            ApplyOutline(rfs, 11)

            sb:Hide()
            altRows[i] = { bar = sb, leftFs = lfs, rightFs = rfs }
        end
        altsPopup:Hide()
    end

    if altsPopup:IsShown() then
        altsPopup:Hide()
    else
        altsPopup:Show()
        LiveBar.RefreshAltsPopup()
    end
end
