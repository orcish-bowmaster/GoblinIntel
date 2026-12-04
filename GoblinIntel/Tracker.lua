local _, ns = ...

--[[============================================================================
  GoblinIntel v0.1.0 - Tracker.lua
  ----------------------------------------------------------------------------
  16001-safe open-world 1v1 TTK & Opener / Spell-Set recorder:
  - Captures target metadata (NPC ID, Name, Level, Max HP) out of combat when
    target values are readable and non-secret.
  - Starts TTK clock on first player spell cast (UNIT_SPELLCAST_SUCCEEDED on
    "player"), or on PLAYER_REGEN_DISABLED if combat began without a cast.
  - Finishes TTK clock on GUID-matched UnitIsDead("target"), with a
    PLAYER_REGEN_ENABLED fallback if target was cleared right at death.
  - Groups by opener spellID + unique spellID set.
  - Guards all unit / combat / C_DamageMeter reads with ns.IsSecret.
============================================================================]]

local Tracker = {}
ns.Tracker = Tracker

local Core = ns.Core

local fight = nil
local preTarget = nil

local function IsValidOpenWorldSolo()
    if IsInGroup and IsInGroup() then return false end
    if IsInInstance then
        local inInst = IsInInstance()
        if inInst then return false end
    end
    return true
end

local function CaptureTargetSnapshot()
    if not UnitExists("target") then return nil end
    local isPlayer = UnitIsPlayer("target")
    if ns.IsSecret(isPlayer) or isPlayer then return nil end
    local canAttack = UnitCanAttack("player", "target")
    if ns.IsSecret(canAttack) or not canAttack then return nil end
    local isDead = UnitIsDead("target")
    if ns.IsSecret(isDead) or isDead then return nil end

    local guid = UnitGUID("target")
    local npcID = Core.ParseNpcID(guid)
    if not npcID then return nil end

    local name = UnitName("target")
    if ns.IsSecret(name) or type(name) ~= "string" then name = "NPC " .. tostring(npcID) end
    local lv = UnitLevel("target")
    if ns.IsSecret(lv) or type(lv) ~= "number" then lv = 0 end
    local hp = UnitHealth("target")
    local hpMax = UnitHealthMax("target")
    -- On 16001, hostile UnitHealth may be secret: only mark startedDamaged=true if readable AND < hpMax
    local startedDamaged = false
    local safeMaxHP = 0
    if not ns.IsSecret(hpMax) and type(hpMax) == "number" and hpMax > 0 then
        safeMaxHP = hpMax
        if not ns.IsSecret(hp) and type(hp) == "number" and hp < hpMax then
            startedDamaged = true
        end
    end

    return {
        guid = guid,
        npcID = npcID,
        name = name,
        level = lv,
        maxHP = safeMaxHP,
        startedFullHP = not startedDamaged,
        zone = Core.GetCurrentZoneName(),
    }
end

local function IsHarmfulSpellID(spellID)
    if not spellID or ns.IsSecret(spellID) then return false end
    if C_Spell and C_Spell.IsSpellHarmful then
        local ok, res = pcall(C_Spell.IsSpellHarmful, spellID)
        if ok and not ns.IsSecret(res) then
            return res == true
        end
    end
    return false
end

local function ReadPlayerResources()
    local hp = UnitHealth("player")
    local mana = UnitPower("player", 0)
    local safeHP = (not ns.IsSecret(hp) and type(hp) == "number") and hp or nil
    local safeMana = (not ns.IsSecret(mana) and type(mana) == "number") and mana or nil
    return safeHP, safeMana
end

local function GetSpellManaCost(spellID)
    if not spellID or ns.IsSecret(spellID) then return 0 end
    if C_Spell and type(C_Spell.GetSpellPowerCost) == "function" then
        local ok, costs = pcall(C_Spell.GetSpellPowerCost, spellID)
        if ok and type(costs) == "table" and not ns.IsSecretTable(costs) then
            for i = 1, #costs do
                local c = costs[i]
                if type(c) == "table" then
                    local amt = (not ns.IsSecret(c.cost) and type(c.cost) == "number" and c.cost)
                        or (not ns.IsSecret(c.minCost) and type(c.minCost) == "number" and c.minCost)
                        or 0
                    if amt > 0 then return amt end
                end
            end
        end
    end
    return 0
end

local function BeginFight(snap, startTime)
    if not snap then return end
    local startHP, startMana = ReadPlayerResources()
    fight = {
        guid = snap.guid,
        npcID = snap.npcID,
        name = snap.name,
        level = snap.level,
        maxHP = snap.maxHP,
        zone = snap.zone,
        epoch = Core.GetCurrentEpoch(),
        startTime = startTime or GetTime(),
        openerID = 0,
        uniqueSpells = {},
        seenSpells = {},
        startHP = startHP,
        startMana = startMana,
        castPowerSpent = 0,
        isClean = IsValidOpenWorldSolo() and snap.startedFullHP,
        incomplete = false,
        targetSwitched = false,
        sawKillSignal = false,
        playerDied = false,
        completed = false,
    }
end

local function FinalizeFight(endTime, confirmedKill)
    if not fight or fight.completed then return end
    fight.completed = true

    if not confirmedKill or fight.playerDied then
        fight = nil
        return
    end

    local ttk = math.max(0.1, (endTime or GetTime()) - (fight.startTime or GetTime()))
    local endHP, endMana = ReadPlayerResources()
    local hpLost = nil
    local manaSpent = nil
    if fight.startHP ~= nil and endHP ~= nil then
        hpLost = math.max(0, fight.startHP - endHP)
    end
    if fight.castPowerSpent and fight.castPowerSpent > 0 then
        manaSpent = fight.castPowerSpent
    elseif fight.startMana ~= nil and endMana ~= nil then
        manaSpent = math.max(0, fight.startMana - endMana)
    end

    local isClean = fight.isClean
        and (not fight.incomplete)
        and (not fight.targetSwitched)
        and IsValidOpenWorldSolo()

    Core.RecordKill({
        npcID = fight.npcID,
        name = fight.name,
        level = fight.level,
        maxHP = fight.maxHP,
        zone = fight.zone,
        epoch = fight.epoch,
        isClean = isClean,
        ttk = ttk,
        openerID = fight.openerID,
        uniqueSpells = fight.uniqueSpells,
        manaSpent = manaSpent,
        hpLost = hpLost,
    })

    fight = nil
end

function Tracker.Init()
    local ef = CreateFrame("Frame")
    ef:RegisterEvent("PLAYER_TARGET_CHANGED")
    ef:RegisterEvent("PLAYER_REGEN_DISABLED")
    ef:RegisterEvent("PLAYER_REGEN_ENABLED")
    ef:RegisterEvent("PLAYER_DEAD")
    ef:RegisterEvent("PLAYER_XP_UPDATE")
    ef:RegisterEvent("LOOT_READY")
    ef:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    ef:RegisterUnitEvent("UNIT_HEALTH", "target")

    ef:SetScript("OnEvent", function(_, event, unit, _, spellID)
        if event == "PLAYER_TARGET_CHANGED" then
            if ns.UI and ns.UI.RefreshMiniCard then
                ns.UI.RefreshMiniCard()
            end
            local inCombat = InCombatLockdown and InCombatLockdown()
            if not inCombat then
                preTarget = CaptureTargetSnapshot()
            elseif fight and not fight.completed then
                local g = UnitGUID("target")
                if g and not ns.IsSecret(g) and g ~= fight.guid then
                    local canAtk = UnitCanAttack("player", "target")
                    if not ns.IsSecret(canAtk) and canAtk then
                        fight.targetSwitched = true
                    end
                end
            end
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" and unit == "player" then
            local inCombat = (InCombatLockdown and InCombatLockdown()) == true
            local isSecretSpell = ns.IsSecret(spellID)
            local sid = (not isSecretSpell and type(spellID) == "number") and spellID or nil

            -- Only start timing out of combat on a verified harmful spell (never on self-buffs)
            if not fight then
                if inCombat or IsHarmfulSpellID(sid) then
                    local curGuid = UnitExists("target") and UnitGUID("target")
                    local usePre = preTarget and curGuid and not ns.IsSecret(curGuid) and preTarget.guid == curGuid
                    local snap = (usePre and preTarget) or CaptureTargetSnapshot() or preTarget
                    if snap then
                        BeginFight(snap, GetTime())
                    end
                end
            end

            if fight and not fight.completed then
                if isSecretSpell then
                    fight.incomplete = true
                elseif sid then
                    -- Never overwrite fight.startTime once combat/sample has begun
                    if fight.openerID == 0 then
                        fight.openerID = sid
                    end
                    fight.castPowerSpent = (fight.castPowerSpent or 0) + GetSpellManaCost(sid)
                    if not fight.seenSpells[sid] then
                        fight.seenSpells[sid] = true
                        fight.uniqueSpells[#fight.uniqueSpells + 1] = sid
                    end
                end
            end
        elseif event == "PLAYER_REGEN_DISABLED" then
            if not fight then
                local curGuid = UnitExists("target") and UnitGUID("target")
                local usePre = preTarget and curGuid and not ns.IsSecret(curGuid) and preTarget.guid == curGuid
                local snap = (usePre and preTarget) or CaptureTargetSnapshot() or preTarget
                if snap then
                    BeginFight(snap, GetTime())
                end
            end
        elseif event == "PLAYER_XP_UPDATE" or event == "LOOT_READY" then
            if fight and not fight.completed and not fight.playerDied then
                fight.sawKillSignal = true
            end
        elseif event == "UNIT_HEALTH" and unit == "target" then
            if fight and not fight.completed then
                local g = UnitGUID("target")
                if g and not ns.IsSecret(g) and g == fight.guid then
                    local dead = UnitIsDead("target")
                    if not ns.IsSecret(dead) and dead == true then
                        FinalizeFight(GetTime(), true)
                    end
                end
            end
        elseif event == "PLAYER_DEAD" then
            if fight then
                fight.playerDied = true
                fight = nil
            end
        elseif event == "PLAYER_REGEN_ENABLED" then
            -- Require verified death (GUID-matched UnitIsDead) or kill signal (XP/loot); discard leashed pulls cleanly
            if fight and not fight.completed then
                local confirmed = false
                if UnitExists("target") then
                    local g = UnitGUID("target")
                    local dead = UnitIsDead("target")
                    if g and not ns.IsSecret(g) and g == fight.guid and not ns.IsSecret(dead) and dead == true then
                        confirmed = true
                    end
                end
                if not confirmed and fight.sawKillSignal and not fight.playerDied then
                    confirmed = true
                end
                FinalizeFight(GetTime(), confirmed)
            end
            preTarget = CaptureTargetSnapshot()
        end
    end)
end
