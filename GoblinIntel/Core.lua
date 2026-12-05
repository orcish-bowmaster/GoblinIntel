local addonName, ns = ...

--[[============================================================================
  GoblinIntel v0.1.0 - Core.lua
  ----------------------------------------------------------------------------
  Open-World Bestiary & TTK / Opener Log for WoW Forever (16001).
  - Keys mobs by NPC ID parsed from UnitGUID (guarded by issecretvalue).
  - Groups kills by opener + canonical sorted unique spell set.
  - Stores capped running aggregates (count, avgTTK, minTTK, maxTTK, avgMana,
    avgHpLost) instead of raw kill logs.
  - Zero pairs() usage; deterministic indexed order lists only.
============================================================================]]

local Core = {}
ns.Core = Core

local MAX_MOBS = 500
local MAX_COMBOS_PER_MOB = 20

local DEFAULTS = {
    showMiniCard = true,
    currentEpochOnly = false,
    announceNewMob = false,
    miniCardLocked = false,
    miniPoint = "TOP",
    miniX = 0,
    miniY = -140,
}

local DEFAULT_KEYS = {
    "showMiniCard", "currentEpochOnly", "announceNewMob",
    "miniCardLocked", "miniPoint", "miniX", "miniY",
}

function ns.Print(msg)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cffffd100GoblinIntel:|r " .. tostring(msg))
    end
end

function ns.IsSecret(val)
    if issecretvalue then
        return issecretvalue(val) == true
    end
    return false
end

function ns.IsSecretTable(tbl)
    if issecrettable then
        return issecrettable(tbl) == true
    end
    return false
end

function Core.DB()
    if type(GoblinIntelDB) ~= "table" then
        GoblinIntelDB = {}
    end
    if type(GoblinIntelDB.settings) ~= "table" then
        GoblinIntelDB.settings = {}
    end
    for i = 1, #DEFAULT_KEYS do
        local k = DEFAULT_KEYS[i]
        if GoblinIntelDB.settings[k] == nil then
            GoblinIntelDB.settings[k] = DEFAULTS[k]
        end
    end
    if type(GoblinIntelDB.mobs) ~= "table" then
        GoblinIntelDB.mobs = {}
    end
    if type(GoblinIntelDB.mobOrder) ~= "table" then
        GoblinIntelDB.mobOrder = {}
    end
    if type(GoblinIntelDB.altsRested) ~= "table" then
        GoblinIntelDB.altsRested = {}
    end
    if type(GoblinIntelDB.altsRestedOrder) ~= "table" then
        GoblinIntelDB.altsRestedOrder = {}
    end
    return GoblinIntelDB
end

function Core.GetCurrentCharKey()
    local nm = (type(UnitName) == "function" and UnitName("player")) or "Player"
    if ns.IsSecret(nm) or type(nm) ~= "string" then nm = "Player" end
    local realm = (type(GetNormalizedRealmName) == "function" and GetNormalizedRealmName())
        or (type(GetRealmName) == "function" and GetRealmName()) or "Realm"
    if ns.IsSecret(realm) or type(realm) ~= "string" then realm = "Realm" end
    return nm .. "-" .. realm, nm, realm
end

function Core.UpdateCurrentAltRested()
    local db = Core.DB()
    local key, nm, realm = Core.GetCurrentCharKey()
    local lv = (type(UnitLevel) == "function" and UnitLevel("player")) or 0
    local curXP = (type(UnitXP) == "function" and UnitXP("player")) or 0
    local maxXP = (type(UnitXPMax) == "function" and UnitXPMax("player")) or 0
    local restedXP = (type(GetXPExhaustion) == "function" and GetXPExhaustion()) or 0
    local isResting = (type(IsResting) == "function" and IsResting()) and true or false
    local _, cls = UnitClass("player")
    if ns.IsSecret(lv) or type(lv) ~= "number" then lv = 0 end
    if ns.IsSecret(curXP) or type(curXP) ~= "number" then curXP = 0 end
    if ns.IsSecret(maxXP) or type(maxXP) ~= "number" then maxXP = 0 end
    if ns.IsSecret(restedXP) or type(restedXP) ~= "number" then restedXP = 0 end
    if ns.IsSecret(cls) or type(cls) ~= "string" then cls = "WARRIOR" end

    if not db.altsRested[key] then
        db.altsRestedOrder[#db.altsRestedOrder + 1] = key
    end
    db.altsRested[key] = {
        key = key,
        name = nm,
        realm = realm,
        classFile = cls,
        level = lv,
        curXP = curXP,
        maxXP = maxXP,
        restedXP = restedXP,
        isResting = isResting,
        ts = (type(GetServerTime) == "function" and GetServerTime()) or time(),
    }
end

function Core.GetAltRestedList()
    Core.UpdateCurrentAltRested()
    local db = Core.DB()
    local curKey = Core.GetCurrentCharKey()
    local now = (type(GetServerTime) == "function" and GetServerTime()) or time()
    local out = {}
    for i = 1, #db.altsRestedOrder do
        local k = db.altsRestedOrder[i]
        local r = db.altsRested[k]
        if r and type(r) == "table" then
            local maxXP = math.max(0, tonumber(r.maxXP) or 0)
            local curXP = math.max(0, tonumber(r.curXP) or 0)
            local baseRest = math.max(0, tonumber(r.restedXP) or 0)
            local estRest = baseRest
            if k ~= curKey and maxXP > 0 and (r.ts or 0) > 0 and now > r.ts then
                local hrs = (now - r.ts) / 3600
                local ratePerHr = r.isResting and (0.05 / 8) or (0.0125 / 8)
                estRest = math.min(maxXP * 1.5, baseRest + (maxXP * ratePerHr * hrs))
            end
            local restPct = (maxXP > 0) and math.min(150, math.floor((estRest / maxXP) * 100 + 0.5)) or 0
            local xpPct = (maxXP > 0) and math.min(100, math.floor((curXP / maxXP) * 100 + 0.5)) or 0
            out[#out + 1] = {
                key = k,
                name = r.name or k,
                realm = r.realm or "",
                classFile = r.classFile or "WARRIOR",
                level = r.level or 0,
                curXP = curXP,
                maxXP = maxXP,
                xpPct = xpPct,
                estRestedXP = math.floor(estRest + 0.5),
                restedPct = restPct,
                isResting = r.isResting and true or false,
                isCurrent = (k == curKey),
                isCapped = (restPct >= 150),
            }
        end
    end
    table.sort(out, function(a, b)
        if a.restedPct ~= b.restedPct then
            return a.restedPct > b.restedPct
        end
        return (a.level or 0) > (b.level or 0)
    end)
    return out
end

-- Parse NPC ID from Creature/Vehicle GUID safely (guarded against secret values)
function Core.ParseNpcID(guid)
    if guid == nil or ns.IsSecret(guid) or type(guid) ~= "string" then
        return nil
    end
    local unitType, _, _, _, _, npcIdStr = strsplit("-", guid)
    if unitType == "Creature" or unitType == "Vehicle" then
        local id = tonumber(npcIdStr)
        if id and id > 0 then
            return id
        end
    end
    return nil
end

-- Current character level + equipped weapon IDs epoch key
function Core.GetCurrentEpoch()
    local lv = UnitLevel("player")
    if ns.IsSecret(lv) or type(lv) ~= "number" then lv = 0 end
    local mh = GetInventoryItemID and GetInventoryItemID("player", 16) or 0
    local oh = GetInventoryItemID and GetInventoryItemID("player", 17) or 0
    local rng = GetInventoryItemID and GetInventoryItemID("player", 18) or 0
    if ns.IsSecret(mh) then mh = 0 end
    if ns.IsSecret(oh) then oh = 0 end
    if ns.IsSecret(rng) then rng = 0 end
    return string.format("L%d:%d:%d:%d", lv, mh or 0, oh or 0, rng or 0)
end

function Core.GetCurrentZoneName()
    if C_Map and C_Map.GetBestMapForUnit and C_Map.GetMapInfo then
        local mapID = C_Map.GetBestMapForUnit("player")
        if mapID and not ns.IsSecret(mapID) then
            local info = C_Map.GetMapInfo(mapID)
            if info and info.name and not ns.IsSecret(info.name) then
                return info.name
            end
        end
    end
    local z = GetRealZoneText and GetRealZoneText() or "Unknown Zone"
    if ns.IsSecret(z) or not z or z == "" then return "Unknown Zone" end
    return z
end

function Core.GetSpellLabel(spellID)
    if not spellID or ns.IsSecret(spellID) or spellID == 0 then
        return "Auto / Other"
    end
    if C_Spell and C_Spell.GetSpellName then
        local ok, name = pcall(C_Spell.GetSpellName, spellID)
        if ok and name and not ns.IsSecret(name) and name ~= "" then
            return name
        end
    end
    return "Spell #" .. tostring(spellID)
end

function Core.GetSpellIcon(spellID)
    if spellID and not ns.IsSecret(spellID) and spellID > 0 and C_Spell and C_Spell.GetSpellTexture then
        local ok, tex = pcall(C_Spell.GetSpellTexture, spellID)
        if ok and tex then return tex end
    end
    return 134400
end

-- Build canonical key: openerID|sortedUniqueSpellID1,sortedUniqueSpellID2,...
function Core.BuildComboKey(openerID, uniqueSpellIDs)
    local sorted = {}
    for i = 1, #uniqueSpellIDs do
        sorted[i] = uniqueSpellIDs[i]
    end
    table.sort(sorted)
    local parts = {}
    for i = 1, #sorted do
        parts[i] = tostring(sorted[i])
    end
    local op = tonumber(openerID) or 0
    return tostring(op) .. "|" .. table.concat(parts, ","), sorted
end

-- Record a completed kill into capped running aggregates
function Core.RecordKill(info)
    if not info or not info.npcID then return end
    local db = Core.DB()
    local npcKey = tostring(info.npcID)
    local mob = db.mobs[npcKey]

    if not mob then
        -- Evict oldest mob if cap reached
        if #db.mobOrder >= MAX_MOBS then
            local oldestKey = table.remove(db.mobOrder, 1)
            if oldestKey then
                db.mobs[oldestKey] = nil
            end
        end
        mob = {
            npcID = info.npcID,
            name = info.name or ("NPC " .. npcKey),
            level = info.level or 0,
            maxHP = info.maxHP or 0,
            zone = info.zone or Core.GetCurrentZoneName(),
            totalKills = 0,
            cleanKills = 0,
            combos = {},
            comboOrder = {},
            lastSeen = time(),
        }
        db.mobs[npcKey] = mob
        db.mobOrder[#db.mobOrder + 1] = npcKey
        if db.settings.announceNewMob then
            ns.Print(string.format("Logged new mob: %s (Lv %d)", mob.name, mob.level))
        end
    else
        if info.name and info.name ~= "" then mob.name = info.name end
        if info.level and info.level > 0 then mob.level = info.level end
        if info.maxHP and info.maxHP > 0 then mob.maxHP = info.maxHP end
        if info.zone and info.zone ~= "" then mob.zone = info.zone end
        mob.lastSeen = time()
    end

    mob.totalKills = (mob.totalKills or 0) + 1

    if info.isClean and info.ttk and info.ttk > 0.05 then
        mob.cleanKills = (mob.cleanKills or 0) + 1
        local comboKey, sortedSet = Core.BuildComboKey(info.openerID, info.uniqueSpells or {})
        local epoch = info.epoch or Core.GetCurrentEpoch()
        local bucketKey = comboKey .. "@" .. epoch

        local rec = mob.combos[bucketKey]
        if not rec then
            -- Cap buckets per mob: evict bucket with lowest count / oldest
            if #mob.comboOrder >= MAX_COMBOS_PER_MOB then
                local evictIdx = 1
                local lowestCnt = 999999
                for i = 1, #mob.comboOrder do
                    local c = mob.combos[mob.comboOrder[i]]
                    if c and (c.count or 0) < lowestCnt then
                        lowestCnt = c.count or 0
                        evictIdx = i
                    end
                end
                local evictKey = table.remove(mob.comboOrder, evictIdx)
                if evictKey then
                    mob.combos[evictKey] = nil
                end
            end
            rec = {
                key = bucketKey,
                comboKey = comboKey,
                openerID = info.openerID or 0,
                spellSet = sortedSet,
                epoch = epoch,
                count = 0,
                avgTTK = 0,
                minTTK = info.ttk,
                maxTTK = info.ttk,
                avgMana = 0,
                manaSamples = 0,
                avgHpLost = 0,
                hpSamples = 0,
            }
            mob.combos[bucketKey] = rec
            mob.comboOrder[#mob.comboOrder + 1] = bucketKey
        end

        local n = rec.count + 1
        rec.count = n
        rec.avgTTK = rec.avgTTK + (info.ttk - rec.avgTTK) / n
        if info.ttk < rec.minTTK then rec.minTTK = info.ttk end
        if info.ttk > rec.maxTTK then rec.maxTTK = info.ttk end

        if type(info.manaSpent) == "number" then
            local mana = math.max(0, info.manaSpent)
            local ms = (rec.manaSamples or 0) + 1
            rec.manaSamples = ms
            rec.avgMana = (rec.avgMana or 0) + (mana - (rec.avgMana or 0)) / ms
        end
        if type(info.hpLost) == "number" then
            local hpLost = math.max(0, info.hpLost)
            local hs = (rec.hpSamples or 0) + 1
            rec.hpSamples = hs
            rec.avgHpLost = (rec.avgHpLost or 0) + (hpLost - (rec.avgHpLost or 0)) / hs
        end
    end

    if ns.UI then
        if ns.UI.RefreshMiniCard then ns.UI.RefreshMiniCard() end
        if ns.UI.RefreshBestiary then ns.UI.RefreshBestiary() end
    end
end

-- Return sorted list of combo aggregates for a mob (optionally filtered to current epoch)
function Core.GetMobCombos(mob, currentEpochOnly)
    local out = {}
    if not mob or not mob.comboOrder then return out end
    local curEpoch = currentEpochOnly and Core.GetCurrentEpoch() or nil
    for i = 1, #mob.comboOrder do
        local rec = mob.combos[mob.comboOrder[i]]
        if rec and (not curEpoch or rec.epoch == curEpoch) then
            out[#out + 1] = rec
        end
    end
    table.sort(out, function(a, b)
        return (a.avgTTK or 999) < (b.avgTTK or 999)
    end)
    return out
end

function Core.DeleteMob(npcKey)
    local db = Core.DB()
    db.mobs[npcKey] = nil
    for i = #db.mobOrder, 1, -1 do
        if db.mobOrder[i] == npcKey then
            table.remove(db.mobOrder, i)
            break
        end
    end
end

function Core.ClearAllData()
    local db = Core.DB()
    db.mobs = {}
    db.mobOrder = {}
end

-- ---- Initialization ----

local ef = CreateFrame("Frame")
ef:RegisterEvent("ADDON_LOADED")
ef:RegisterEvent("PLAYER_LOGIN")
ef:RegisterEvent("PLAYER_XP_UPDATE")
ef:RegisterEvent("UPDATE_EXHAUSTION")
ef:RegisterEvent("PLAYER_UPDATE_RESTING")
ef:RegisterEvent("PLAYER_LEVEL_UP")
ef:RegisterEvent("PLAYER_LOGOUT")
ef:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        Core.DB()
    elseif event == "PLAYER_LOGIN" then
        Core.UpdateCurrentAltRested()
        if ns.Tracker and ns.Tracker.Init then ns.Tracker.Init() end
        if ns.UI and ns.UI.Init then ns.UI.Init() end
        if ns.LiveBar and ns.LiveBar.Init then ns.LiveBar.Init() end
    else
        Core.UpdateCurrentAltRested()
    end
end)

-- ---- Slash Commands & Addon Compartment ----

SLASH_GOBLININTEL1 = "/gintel"
SLASH_GOBLININTEL2 = "/goblinintel"
SlashCmdList.GOBLININTEL = function(msg)
    local raw = (msg or ""):match("^%s*(.-)%s*$")
    local cmd = (raw:match("^(%S*)") or ""):lower()
    if cmd == "" or cmd == "bar" then
        if ns.LiveBar and ns.LiveBar.Toggle then ns.LiveBar.Toggle() end
    elseif cmd == "bestiary" or cmd == "ui" then
        if ns.UI and ns.UI.ToggleBestiary then ns.UI.ToggleBestiary() end
    elseif cmd == "alts" or cmd == "rested" then
        if ns.LiveBar and ns.LiveBar.ToggleAltsPopup then ns.LiveBar.ToggleAltsPopup() end
    elseif cmd == "lock" then
        if ns.LiveBar and ns.LiveBar.SetLocked then ns.LiveBar.SetLocked(true) end
    elseif cmd == "unlock" then
        if ns.LiveBar and ns.LiveBar.SetLocked then ns.LiveBar.SetLocked(false) end
    elseif cmd == "reset" then
        if ns.LiveBar and ns.LiveBar.ResetHistory then ns.LiveBar.ResetHistory() end
        ns.Print("Last 5 kills cleared.")
    elseif cmd == "card" then
        local s = Core.DB().settings
        s.showMiniCard = not s.showMiniCard
        if ns.UI and ns.UI.RefreshMiniCard then ns.UI.RefreshMiniCard() end
        ns.Print("Target Mini-Card " .. (s.showMiniCard and "enabled." or "disabled."))
    elseif cmd == "epoch" then
        local s = Core.DB().settings
        s.currentEpochOnly = not s.currentEpochOnly
        if ns.UI then
            if ns.UI.RefreshMiniCard then ns.UI.RefreshMiniCard() end
            if ns.UI.RefreshBestiary then ns.UI.RefreshBestiary() end
        end
        ns.Print("Filter: " .. (s.currentEpochOnly and "Current Gear/Level only." or "All history."))
    elseif cmd == "clear" then
        Core.ClearAllData()
        if ns.LiveBar and ns.LiveBar.ResetHistory then ns.LiveBar.ResetHistory() end
        if ns.UI then
            if ns.UI.RefreshMiniCard then ns.UI.RefreshMiniCard() end
            if ns.UI.RefreshBestiary then ns.UI.RefreshBestiary() end
        end
        ns.Print("Bestiary and combat bar history cleared.")
    else
        ns.Print("Commands: /gintel (bar), /gintel bestiary, /gintel alts, /gintel lock, /gintel unlock, /gintel reset, /gintel clear")
    end
end

function GoblinIntel_OnAddonCompartmentClick()
    if ns.LiveBar and ns.LiveBar.Toggle then
        ns.LiveBar.Toggle()
    end
end
