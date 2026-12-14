-- Only inventory that the character can currently read is sampled.
local bankOpen = false
local function readable(v)
    return not (issecretvalue and issecretvalue(v))
end

local function collect(ids, copper)
    if not C_Container or InCombatLockdown() or #ids == 0 then return end
    local counts, itemIDs, containers, slots = {}, {}, {}, 0
    for _, bag in ipairs(ids) do
        if not readable(bag) or type(bag) ~= "number" or bag % 1 ~= 0 or bag < -128 or bag > 127 then return end
        local size = C_Container.GetContainerNumSlots(bag)
        if not readable(size) or type(size) ~= "number" or size % 1 ~= 0 or size < 0 or size > 256 then return end
        slots = slots + size
        if slots > 2048 then return end
        local stacks = {}
        for i = 1, size do
            local info = C_Container.GetContainerItemInfo(bag, i)
            if not readable(info) then return end
            if info then
                local id, count = info.itemID, info.stackCount
                if not readable(id) or not readable(count) or type(id) ~= "number"
                    or type(count) ~= "number" or id % 1 ~= 0 or count % 1 ~= 0
                    or id < 1 or id > 2147483647 or count < 1 or count > 2147483647 then return end
                stacks[#stacks+1] = i .. "." .. id .. "." .. count
                if not counts[id] then itemIDs[#itemIDs+1] = id end
                counts[id] = (counts[id] or 0) + count
            end
        end
        if size > 0 then containers[#containers+1] = bag .. ":" .. size .. ":" .. table.concat(stacks, "/") end
    end
    if slots == 0 then return end
    table.sort(itemIDs)
    local entries = {}
    for _, id in ipairs(itemIDs) do entries[#entries+1] = id .. ":" .. counts[id] end
    local stamp = GetServerTime()
    local aggregate = stamp .. "," .. table.concat(entries, ";")
    local layout = stamp .. "," .. (copper or "") .. ";" .. table.concat(containers, ";")
    if #layout > 16000 then return aggregate end
    return aggregate, layout
end

local function bags()
    local index = Enum and Enum.BagIndex
    if not index or index.Backpack == nil then return end
    local ids = {index.Backpack}
    for _, key in ipairs({"Bag_1","Bag_2","Bag_3","Bag_4","ReagentBag"}) do
        if index[key] then ids[#ids+1] = index[key] end
    end
    local copper
    if type(GetMoney) == "function" then
        local ok, amount = pcall(GetMoney)
        if ok and readable(amount) and type(amount) == "number" and amount >= 0
            and amount <= 999999999999 and amount % 1 == 0 then copper = amount end
    end
    return collect(ids, copper)
end

local function bank()
    if not bankOpen or not C_Bank or not C_Bank.FetchPurchasedBankTabIDs
        or not Enum or not Enum.BankType or Enum.BankType.Character == nil then return end
    if C_Bank.CanViewBank then
        local visible = C_Bank.CanViewBank(Enum.BankType.Character)
        if not readable(visible) or not visible then return end
    end
    local ids = C_Bank.FetchPurchasedBankTabIDs(Enum.BankType.Character)
    if readable(ids) and type(ids) == "table" then return collect(ids) end
end

local events = CreateFrame("Frame")
for _,e in ipairs({"PLAYER_ENTERING_WORLD","BAG_UPDATE_DELAYED","BANKFRAME_OPENED","BANKFRAME_CLOSED","PLAYER_REGEN_ENABLED","PLAYER_MONEY","PLAYER_LOGOUT"}) do events:RegisterEvent(e) end
events:SetScript("OnEvent",function(_,event)
    if event == "BANKFRAME_CLOSED" then bankOpen = false; return end
    if event == "BANKFRAME_OPENED" then bankOpen = true end
    if InCombatLockdown() then return end
    local ok, record, layout = pcall(bags)
    if ok and record then
        WowMeCompanionBags = record
        if layout then WowMeCompanionBagLayout = layout end
    end
    if bankOpen then
        ok, record, layout = pcall(bank)
        if ok and record then
            WowMeCompanionBank = record
            if layout then WowMeCompanionBankLayout = layout end
        end
    end
end)
