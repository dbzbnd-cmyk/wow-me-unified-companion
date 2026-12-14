-- A single data-only record in the player's own SavedVariables file.
local function accessible(value)
    return not (issecretvalue and issecretvalue(value))
end

local function hex(value)
    if not accessible(value) or type(value) ~= "string" or #value > 160 then return "" end
    return (value:gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
end

local function number(value)
    return accessible(value) and type(value) == "number" and value == value
end

local function coord(value)
    if number(value) and value >= 0 and value <= 1 then
        return math.floor(value * 10000 + 0.5)
    end
end

local function mapPoint(id)
    if not number(id) or id <= 0 then return end
    local position = C_Map.GetPlayerMapPosition(id, "player")
    if not accessible(position) or not position then return end
    local x, y = position:GetXY()
    return coord(x), coord(y)
end

local function regions(parentID)
    if not C_Map.GetMapChildrenInfo or not C_Map.GetMapRectOnMap or not Enum or not Enum.UIMapType then return "" end
    local children = C_Map.GetMapChildrenInfo(parentID, Enum.UIMapType.Zone, false)
    if not accessible(children) or type(children) ~= "table" then return "" end
    local result = {}
    for _, child in ipairs(children) do
        if #result >= 64 then break end
        if accessible(child) and number(child.mapID) then
            local left, right, top, bottom = C_Map.GetMapRectOnMap(child.mapID, parentID)
            left, right, top, bottom = coord(left), coord(right), coord(top), coord(bottom)
            local name = hex(child.name)
            if left and right and top and bottom and left < right and top < bottom and name ~= "" then
                result[#result + 1] = table.concat({child.mapID, name, left, top, right, bottom}, ":")
            end
        end
    end
    return table.concat(result, ";")
end

local function capture()
    local fields = {"WMAP1", GetServerTime(), hex(UnitName("player")), hex(GetRealmName()),
        "", "", "", "", "", "", "", "", "", ""}
    local level = UnitLevel("player")
    if number(level) and level > 0 then fields[5] = level end
    -- Invalidate any older location before a restricted or unavailable read.
    WowMeCompanionRecord = table.concat(fields, "|")
    if InCombatLockdown() or IsInInstance() or not C_Map then return end
    local id = C_Map.GetBestMapForUnit("player")
    local x, y = mapPoint(id)
    if not x or not y then return end
    local info = C_Map.GetMapInfo(id)
    if not accessible(info) or not info then return end
    fields[6], fields[7], fields[8], fields[9] = id, hex(info.name), x, y
    WowMeCompanionRecord = table.concat(fields, "|")
    local parent = info.parentMapID
    local px, py = mapPoint(parent)
    if not px or not py or parent == id then return end
    local area = C_Map.GetMapInfo(parent)
    if not accessible(area) or not area then return end
    fields[10], fields[11], fields[12], fields[13] = parent, hex(area.name), px, py
    WowMeCompanionRecord = table.concat(fields, "|")
    fields[14] = regions(parent)
    WowMeCompanionRecord = table.concat(fields, "|")
end

local function snapshot()
    WowMeCompanionRecord = nil
    WowMeCompanionMetadata = nil
    -- Client versions may decline a read. Keep only data obtained on this attempt.
    pcall(capture)
end

local events = CreateFrame("Frame")
for _, event in ipairs({"PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_LOGOUT",
                       "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED"}) do
    events:RegisterEvent(event)
end

local function observed(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, first, second = pcall(fn, ...)
    if ok then
        if not accessible(first) then first = nil end
        if not accessible(second) then second = nil end
        return first, second
    end
end

local function exportMetadata(includeEquipment)
    if InCombatLockdown() or IsInInstance() then return end
    local faction = observed(UnitFactionGroup, "player")
    if faction ~= "Horde" and faction ~= "Alliance" and faction ~= "Neutral" then faction = "" end
    local _, class = observed(UnitClass, "player")
    if type(class) ~= "string" or #class > 24 or not class:match("^[A-Z]+$") then class = "" end
    local angle = observed(GetPlayerFacing)
    local heading = number(angle) and angle >= 0 and angle <= 2 * math.pi
        and math.floor((-angle * 1800 / math.pi) % 3600 + 0.5) % 3600 or ""
    local speed = observed(GetUnitSpeed, "player")
    local moving = number(speed) and speed >= 0 and speed < 1000 and (speed > 0 and "1" or "0") or ""
    local taxi = observed(UnitOnTaxi, "player")
    local flight = type(taxi) == "boolean" and (taxi and "1" or "0") or ""
    local equipped = {}
    if includeEquipment ~= false and type(GetInventoryItemID) == "function" then
        for slot = 1, 19 do
            local item = observed(GetInventoryItemID, "player", slot)
            if number(item) and item >= 1 and item <= 2147483647 and item % 1 == 0 then
                equipped[#equipped + 1] = slot .. ":" .. item
            end
        end
    end
    local metadata = table.concat({faction, class, heading, moving, flight, table.concat(equipped, ";")}, "/")
    if metadata ~= "/////" then return metadata end
end

local function readMetadata(includeEquipment)
    local ok, metadata = pcall(exportMetadata, includeEquipment)
    if ok then return metadata end
end

events:SetScript("OnEvent", function(_, event)
    snapshot()
    if event == "PLAYER_LOGOUT" and WowMeCompanionRecord then
        WowMeCompanionMetadata = readMetadata()
    end
end)

local copyWindow, lastExport
local function showExport(equipment)
    snapshot()
    if not WowMeCompanionRecord then print("WOW ME: snapshot unavailable.") return end
    if not copyWindow then
        copyWindow = CreateFrame("EditBox", nil, UIParent, "InputBoxTemplate")
        copyWindow:SetSize(510, 36)
        copyWindow:SetPoint("CENTER")
        copyWindow:SetAutoFocus(false)
        copyWindow:SetMaxLetters(0)
        copyWindow:SetMaxBytes(0)
        copyWindow:SetScript("OnHide", function(self) self:ClearFocus() end)
        copyWindow:SetScript("OnEscapePressed", function(self) self:Hide() end)
        copyWindow:SetScript("OnEnterPressed", function(self) self:Hide() end)
    end
    local metadata = readMetadata(equipment)
    local export = WowMeCompanionRecord:gsub("^WMAP1", metadata and "WMAP3" or "WMAP2")
    export = export .. "||" .. (metadata and ("|" .. metadata) or "")
    copyWindow:Show()
    copyWindow:SetText("WMEX1~" .. export:gsub("|", "~"))
    copyWindow:SetFocus()
    copyWindow:HighlightText()
    lastExport = GetServerTime()
    print("WOW ME: press Ctrl+C to copy the snapshot. Escape closes the export.")
end

SLASH_WOWMECOMPANION1 = "/wowmepos"
SlashCmdList.WOWMECOMPANION = function() showExport(false) end
SLASH_WOWMECOMPANIONGEAR1 = "/wowmegear"
SlashCmdList.WOWMECOMPANIONGEAR = function() showExport(true) end
SLASH_WOWMECOMPANIONHELP1 = "/wowme"
SlashCmdList.WOWMECOMPANIONHELP = function()
    print("WOW ME: /wowmepos copies position and facing. /wowmegear also includes equipped items.")
    print("WOW ME: full bags, bank and currency are written to SavedVariables with the normal game UI save.")
    print("WOW ME: /wowmestatus checks whether an outdoor position is currently readable.")
end
SLASH_WOWMECOMPANIONSTATUS1 = "/wowmestatus"
SlashCmdList.WOWMECOMPANIONSTATUS = function()
    local ok, x, y = pcall(function()
        if InCombatLockdown() or IsInInstance() or not C_Map then return end
        return mapPoint(C_Map.GetBestMapForUnit("player"))
    end)
    print(ok and x and y and "WOW ME: outdoor position is available to copy." or
        "WOW ME: outdoor position is unavailable here.")
    if lastExport then
        print("WOW ME: last copy window opened " .. math.max(0, GetServerTime()-lastExport) .. " seconds ago.")
    end
    print("WOW ME: check the desktop or Atlas for the last position received. Automatic transfer waits for a normal game save.")
end


do
-- Independent per-character save. The main WOW ME Companion file stays compatible.
local function readable(value)
    return not issecretvalue or not issecretvalue(value)
end

local function safeCall(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, a, b, c = pcall(fn, ...)
    if not ok then return end
    if not readable(a) then a = nil end
    if not readable(b) then b = nil end
    if not readable(c) then c = nil end
    return a, b, c
end

local function finite(v)
    return type(v) == "number" and v == v and math.abs(v) < 1e9
end

local function hex(value)
    if type(value) ~= "string" or #value > 80 then return "" end
    return (value:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

local function capture()
    if InCombatLockdown() or IsInInstance() then return nil, "Capture outside combat and instances." end
    local name = hex(safeCall(UnitName,"player"))
    local stamp = safeCall(GetServerTime)
    if name == "" or type(stamp) ~= "number" or stamp ~= math.floor(stamp) or stamp < 1 or stamp > 9999999999 then
        return nil, "Character identity or observation time is unreadable."
    end
    local values = {}
    local count = 0
    local function add(key, value)
        if not finite(value) then return end
        count = count + 1
        values[count] = key .. "=" .. string.format("%.3f", value)
    end
    add("health", safeCall(UnitHealth,"player"))
    add("health_max", safeCall(UnitHealthMax,"player"))
    local manaType = Enum and Enum.PowerType and Enum.PowerType.Mana or 0
    local manaMax = safeCall(UnitPowerMax,"player",manaType)
    if finite(manaMax) and manaMax > 0 then
        add("mana", safeCall(UnitPower,"player",manaType))
        add("mana_max", manaMax)
        local idle, casting = safeCall(GetManaRegen)
        add("mana_regen", idle)
        add("mana_regen_combat", casting)
    end
    for i, key in ipairs({"strength","agility","stamina","intellect","spirit"}) do
        local base, effective = safeCall(UnitStat,"player",i)
        add(key .. "_base", base)
        add(key, effective)
    end
    local base, effective = safeCall(UnitArmor,"player")
    add("armor_base", base)
    add("armor", effective)
    for _, row in ipairs({{"attack_power",UnitAttackPower},{"ranged_attack_power",UnitRangedAttackPower}}) do
        local a, b, c = safeCall(row[2],"player")
        if finite(a) and finite(b) and finite(c) then add(row[1], math.max(0,a+b+c)) end
    end
    local defense, bonus = safeCall(UnitDefenseSkill,"player")
    if finite(defense) and finite(bonus) then add("defense", math.max(0,defense+bonus)) end
    for _, row in ipairs({
        {"health_regen",GetHealthRegen},{"melee_crit",GetCritChance},{"ranged_crit",GetRangedCritChance},
        {"spell_crit",GetSpellCritChance},{"spell_healing",GetSpellBonusHealing},
        {"dodge",GetDodgeChance},{"parry",GetParryChance},{"block",GetBlockChance}
    }) do
        add(row[1], safeCall(row[2]))
    end
    for _, row in ipairs({
        {"melee_hit",CR_HIT_MELEE,GetHitModifier},
        {"ranged_hit",CR_HIT_RANGED,GetRangedHitModifier},
        {"spell_hit",CR_HIT_SPELL,GetSpellHitModifier}
    }) do
        if finite(row[2]) then
            local rating, modifier = safeCall(GetCombatRatingBonus,row[2]), safeCall(row[3])
            if finite(rating) and finite(modifier) then add(row[1],rating+modifier) end
        end
    end
    for i, school in ipairs({"holy","fire","nature","frost","shadow","arcane"}) do
        add("damage_" .. school, safeCall(GetSpellBonusDamage,i+1))
    end
    if count == 0 then return nil, "No supported combat values were available." end
    local realm = hex(safeCall(GetRealmName))
    local wire = table.concat({"WMCS1",stamp,name,realm,table.concat(values,";")},"|")
    return wire, count
end

SLASH_WOWMECOMBATSHEET1 = "/wowmecombat"
SlashCmdList.WOWMECOMBATSHEET = function()
    local ok, wire, result = pcall(capture)
    if not ok or not wire then
        print("WOW ME: " .. (ok and result or "The combat sheet could not be read.") .. " Prior capture retained.")
        return
    end
    WowMeCombatSheetRecord = wire
    print("WOW ME: recorded " .. result .. " values. Log out or /reload, then import WowMeCompanion.lua in the browser.")
end

end
