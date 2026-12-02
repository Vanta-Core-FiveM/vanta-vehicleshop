-- vanta-vehicleshop server: shared helpers, the catalog, the showroom displays and buying.
-- Clients only ask. The server checks where the player stands (the shop's floor), which shop sells the
-- model, the price (vanta-core's shared vehicles), the money, the plate and who gets the keys.
-- server/testdrive.lua, server/offers.lua (dealer sales, /transfervehicle) and server/finance.lua use Shop.

Core = exports['vanta-core']:GetCoreObject()
AddEventHandler('Vanta:Server:UpdateObject', function() Core = exports['vanta-core']:GetCoreObject() end)

Shop = {}
VehicleShop = Shop -- for the tests

local function now() return GetGameTimer() end
Shop.Now = now

--- A failed answer for the page: the client shows Lang 'error.<key>'.
function Shop.Fail(key, subs) return { error = key, subs = subs } end
local fail = Shop.Fail

function Shop.Notify(src, key, kind, subs)
    if not src or src <= 0 then return end
    Core.Functions.Notify(src, Lang:t(key, subs), kind or 'primary')
end

-- ── Guards ─────────────────────────────────────────────────────────────────

local lastAt = {} -- [src] = { [kind] = ms }

--- True at most once every `ms` per player and kind.
function Shop.RateLimit(src, kind, ms)
    lastAt[src] = lastAt[src] or {}
    local t = now()
    if lastAt[src][kind] and t - lastAt[src][kind] < ms then return false end
    lastAt[src][kind] = t
    return true
end

local locks = {}

--- Runs fn while holding the player's lock. Money is checked and the row written across database waits,
--- so a second request sent at the same time must not run alongside the first (it would pass the same
--- money check).
function Shop.Locked(src, fn)
    if locks[src] then return fail('busy') end
    locks[src] = true
    local ok, result = pcall(fn)
    locks[src] = nil
    if not ok then
        print(('[vanta-vehicleshop] %s'):format(result))
        return fail('failed')
    end
    return result
end

function Shop.Coords(src)
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return nil end
    return GetEntityCoords(ped)
end

function Shop.Distance(a, b)
    local pa, pb = Shop.Coords(a), Shop.Coords(b)
    if not pa or not pb then return math.huge end
    return #(pa - pb)
end

--- Is the player standing on this shop's floor? (2 m of height slack for ped coords on ramps.)
function Shop.InShop(src, shopName)
    return ShopZones.InShop(Config.Shops[shopName], Shop.Coords(src), 2.0)
end

-- ── What a shop sells ──────────────────────────────────────────────────────

local function soldAt(vehicle, shopName)
    local shops = vehicle.shop
    if type(shops) == 'table' then
        for _, s in pairs(shops) do if s == shopName then return true end end
        return false
    end
    return shops == shopName
end

--- The shared vehicle entry if `shopName` sells `model` (with a usable price), else nil.
function Shop.Sells(shopName, model)
    if type(model) ~= 'string' or not Config.Shops[shopName] then return nil end
    local v = Core.Shared.Vehicles[model]
    if not v or type(v.price) ~= 'number' or v.price < 0 or v.price ~= math.floor(v.price) then return nil end
    if not soldAt(v, shopName) then return nil end
    return v
end

--- Every vehicle a shop sells, for the menu.
function Shop.Stock(shopName)
    local list = {}
    for model, v in pairs(Core.Shared.Vehicles) do
        if Shop.Sells(shopName, model) then
            list[#list + 1] = { model = model, name = v.name or model, brand = v.brand or '', price = v.price, category = v.category or 'other' }
        end
    end
    table.sort(list, function(a, b) return a.model < b.model end)
    return list
end

--- Is this player one of the shop's dealers (and on duty, when that's required)?
function Shop.IsDealer(Player, shop, ignoreDuty)
    local job = Player and Player.PlayerData.job
    if not shop or not job or shop['Job'] == 'none' or job.name ~= shop['Job'] then return false, 'not_dealer' end
    if Config.DealerNeedsDuty and not ignoreDuty and not job.onduty then return false, 'off_duty' end
    return true
end

-- ── Money ──────────────────────────────────────────────────────────────────

--- Takes `amount` from the player's cash, or the bank when cash isn't enough (order can be given).
--- Returns the money type used, or nil (and nothing taken).
function Shop.Charge(Player, amount, reason, order)
    if amount <= 0 then return 'cash' end
    for _, kind in ipairs(order or { 'cash', 'bank' }) do
        if (Player.PlayerData.money[kind] or 0) >= amount and Player.Functions.RemoveMoney(kind, amount, reason) ~= false then
            return kind
        end
    end
    return nil
end

function Shop.Refund(Player, kind, amount, reason)
    if Player and kind and amount > 0 then Player.Functions.AddMoney(kind, amount, reason) end
end

--- Finance terms for a price, checked against the config. Returns the terms or nil and an error key.
function Shop.Terms(price, down, payments)
    down, payments = tonumber(down), tonumber(payments)
    if not down or not payments or down ~= down or payments ~= payments then return nil, 'amount_invalid' end
    if down ~= math.floor(down) or payments ~= math.floor(payments) then return nil, 'amount_invalid' end
    if payments < 1 or payments > Config.MaximumPayments then return nil, 'payments_invalid', { max = Config.MaximumPayments } end
    if down >= price then return nil, 'notworth' end
    if down < math.ceil(price * Config.MinimumDown / 100) then return nil, 'downtoosmall' end
    local balance = math.floor(price - down)
    return { down = math.floor(down), balance = balance, paymentsleft = math.floor(payments), paymentamount = math.ceil(balance / payments) }
end

-- ── Plates ─────────────────────────────────────────────────────────────────

local reserved = {} -- plates handed out but not written yet
local LETTERS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'

local function letter()
    local i = math.random(1, #LETTERS)
    return LETTERS:sub(i, i)
end
local function digit() return tostring(math.random(0, 9)) end

function Shop.PlateTaken(plate)
    if reserved[plate] then return true end
    return MySQL.scalar.await('SELECT 1 FROM player_vehicles WHERE plate = ? LIMIT 1', { plate }) ~= nil
end

--- A new plate in qb's format (1AB234CD), not used by any vehicle. Reserved until Shop.ReleasePlate.
function Shop.GeneratePlate()
    for _ = 1, 100 do
        local plate = digit() .. letter() .. letter() .. digit() .. digit() .. digit() .. letter() .. letter()
        if not Shop.PlateTaken(plate) then
            reserved[plate] = true
            return plate
        end
    end
    return nil
end

function Shop.ReleasePlate(plate) reserved[plate] = nil end

function Shop.TrimPlate(plate)
    if type(plate) ~= 'string' then return nil end
    plate = plate:gsub('^%s+', ''):gsub('%s+$', ''):upper()
    return plate ~= '' and plate or nil
end

-- ── Vehicles ───────────────────────────────────────────────────────────────

local function keysResource()
    for _, name in ipairs({ 'vanta-vehiclekeys', 'qb-vehiclekeys' }) do
        if GetResourceState(name) == 'started' then return name end
    end
end

-- Keys are always given from here (vanta-vehiclekeys refuses keys a client asks for itself)
function Shop.GiveKeys(src, plate)
    local res = keysResource()
    if res then pcall(function() exports[res]:GiveKeys(src, plate) end) end
end

function Shop.RemoveKeys(src, plate)
    local res = keysResource()
    if res and src and src > 0 then pcall(function() exports[res]:RemoveKeys(src, plate) end) end
end

--- Nothing parked on this spot?
function Shop.SpotFree(spot)
    local here = vector3(spot.x, spot.y, spot.z)
    for _, veh in ipairs(GetAllVehicles()) do
        if #(GetEntityCoords(veh) - here) < 3.0 then return false end
    end
    return true
end

--- Spawns a vehicle on the server with the player in the driver's seat, sets the plate, gives the keys.
function Shop.SpawnFor(src, model, spot, plate)
    local veh = Core.Functions.SpawnVehicle(src, model, spot, true)
    if not veh or veh == 0 or not DoesEntityExist(veh) then return nil end
    SetVehicleNumberPlateText(veh, plate)
    Shop.GiveKeys(src, plate)
    return veh
end

--- Writes a newly bought vehicle to player_vehicles (vanta-garages' table) and hands it over: spawned at
--- the shop with state 0 (out), as qb did, or parked in the shop's garage with state 1 when spawning out
--- is off or the spot is taken. finance: Shop.Terms(...) or nil.
--- Returns the plate, or nil when nothing was written (the caller refunds).
function Shop.Deliver(src, Player, shopName, model, finance)
    local shop = Config.Shops[shopName]
    local plate = Shop.GeneratePlate()
    if not plate then return nil end
    local out = Config.DeliverOut and Shop.SpotFree(shop['VehicleSpawn'])
    local garage = shop['Garage'] or 'pillboxgarage'
    local f = finance or {}
    local id = MySQL.insert.await([[INSERT INTO player_vehicles
        (license, citizenid, vehicle, hash, mods, plate, garage, state, balance, paymentamount, paymentsleft, financetime)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)]], {
        Player.PlayerData.license, Player.PlayerData.citizenid, model, GetHashKey(model), '{}', plate, garage,
        out and 0 or 1, f.balance or 0, f.paymentamount or 0, f.paymentsleft or 0, finance and Shop.IntervalMinutes() or 0,
    })
    Shop.ReleasePlate(plate)
    if not id then return nil end

    if out then
        local veh = Shop.SpawnFor(src, model, shop['VehicleSpawn'], plate)
        if veh then
            TriggerClientEvent('vanta-vehicleshop:client:Delivered', src, NetworkGetNetworkIdFromEntity(veh), plate)
        else
            MySQL.update.await('UPDATE player_vehicles SET state = 1 WHERE plate = ?', { plate })
            out = false
        end
    end
    if not out then Shop.Notify(src, 'success.delivered_garage', 'success', { plate = plate, garage = garage }) end

    local cid = Player.PlayerData.citizenid
    TriggerEvent('qb-vehicleshop:server:onVehiclePurchased', cid, model, plate)
    TriggerEvent('vanta-vehicleshop:server:VehiclePurchased', src, cid, model, plate, shopName)
    TriggerEvent('qb-log:server:CreateLog', 'vehicleshop', 'Vehicle bought', 'green',
        ('%s (%s) got a %s (%s) at %s'):format(GetPlayerName(src) or '?', cid, model, plate, shopName))
    return plate
end

-- ── Buying (free-use shops) ────────────────────────────────────────────────

function Shop.Buy(src, shopName, model, down, payments)
    local Player = Core.Functions.GetPlayer(src)
    if not Player then return fail('failed') end
    if not Shop.RateLimit(src, 'buy', 2000) then return fail('too_fast') end
    local shop = Config.Shops[shopName]
    if not shop then return fail('not_in_shop') end
    if shop['Type'] ~= 'free-use' then return fail('dealer_only') end
    if not Shop.InShop(src, shopName) then return fail('not_in_shop') end
    local info = Shop.Sells(shopName, model)
    if not info then return fail('not_sold_here') end

    local terms
    if down ~= nil or payments ~= nil then
        local err, subs
        terms, err, subs = Shop.Terms(info.price, down, payments)
        if not terms then return fail(err, subs) end
    end
    local amount = terms and terms.down or info.price

    return Shop.Locked(src, function()
        local paidWith = Shop.Charge(Player, amount, 'vehicle-bought-in-showroom')
        if not paidWith then return fail('notenoughmoney') end
        local plate = Shop.Deliver(src, Player, shopName, model, terms)
        if not plate then
            Shop.Refund(Player, paidWith, amount, 'vehicle-purchase-refund')
            return fail('failed')
        end
        Shop.Notify(src, 'success.purchased', 'success')
        return { ok = true, plate = plate }
    end)
end

-- ── Showroom displays ──────────────────────────────────────────────────────
-- The display cars are spawned by each client, but which model stands on which spot is kept here, and
-- only someone in the shop (a dealer, in a managed shop) can change it to a model that shop sells.

local Showroom = {}
Shop.Showroom = Showroom

local function replacementFor(shopName, category, except)
    local same, any = {}, {}
    for _, v in ipairs(Shop.Stock(shopName)) do
        if v.model ~= except then
            any[#any + 1] = v.model
            if v.category == category then same[#same + 1] = v.model end
        end
    end
    local pool = #same > 0 and same or any
    return pool[1] and pool[math.random(1, #pool)] or nil
end

function Shop.InitShowroom()
    for name, shop in pairs(Config.Shops) do
        Showroom[name] = {}
        for i, spot in ipairs(shop['ShowroomVehicles'] or {}) do
            local model = spot.defaultVehicle
            if not Core.Shared.Vehicles[model] then model = replacementFor(name, nil, model) end
            Showroom[name][i] = model
        end
    end
end

function Shop.SetDisplay(src, shopName, slot, model)
    local Player = Core.Functions.GetPlayer(src)
    if not Player then return fail('failed') end
    if not Shop.RateLimit(src, 'display', 1000) then return fail('too_fast') end
    local shop = Config.Shops[shopName]
    slot = tonumber(slot)
    if not shop or not slot or not (Showroom[shopName] and Showroom[shopName][slot]) then return fail('not_in_shop') end
    if not Shop.InShop(src, shopName) then return fail('not_in_shop') end
    if not Shop.Sells(shopName, model) then return fail('not_sold_here') end
    if shop['Type'] == 'managed' then
        local ok, err = Shop.IsDealer(Player, shop)
        if not ok then return fail(err) end
    end
    if Showroom[shopName][slot] ~= model then
        Showroom[shopName][slot] = model
        TriggerClientEvent('vanta-vehicleshop:client:SetDisplay', -1, shopName, slot, model)
    end
    return { ok = true }
end

-- A vehicle removed from the shared list at runtime is swapped out of the displays (server-side event only)
local function onVehicleDeleted(deletedModel, deletedCategory)
    for shopName, spots in pairs(Showroom) do
        for slot, model in pairs(spots) do
            if model == deletedModel then
                local replacement = replacementFor(shopName, deletedCategory, deletedModel)
                if replacement then
                    spots[slot] = replacement
                    TriggerClientEvent('vanta-vehicleshop:client:SetDisplay', -1, shopName, slot, replacement)
                end
            end
        end
    end
end
AddEventHandler('vanta-vehicleshop:server:UpdateShowroomAfterDeletion', onVehicleDeleted)
AddEventHandler('qb-vehicleshop:server:UpdateShowroomAfterDeletion', onVehicleDeleted)

-- ── The menu ───────────────────────────────────────────────────────────────

local function charName(Player)
    local info = Player.PlayerData.charinfo or {}
    local name = ((info.firstname or '') .. ' ' .. (info.lastname or '')):gsub('^%s+', ''):gsub('%s+$', '')
    return name ~= '' and name or ('#' .. tostring(Player.PlayerData.source))
end
Shop.Name = charName

--- Players a dealer could sell to: close by, not the dealer.
function Shop.Customers(src)
    local list = {}
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        local P = id ~= src and Core.Functions.GetPlayer(id)
        if P and Shop.Distance(src, id) <= Config.SaleDistance then
            list[#list + 1] = { id = id, name = charName(P) }
        end
    end
    return list
end

function Shop.Catalog(src, shopName)
    local Player = Core.Functions.GetPlayer(src)
    local shop = Config.Shops[shopName]
    if not Player or not shop then return fail('not_in_shop') end
    if not Shop.InShop(src, shopName) then return fail('not_in_shop') end
    local isStaff = Shop.IsDealer(Player, shop, true)
    local onDuty = Shop.IsDealer(Player, shop)
    return {
        shop = shopName,
        label = shop['ShopLabel'],
        type = shop['Type'],
        staff = isStaff,
        dealer = onDuty,
        onduty = Player.PlayerData.job.onduty == true,
        vehicles = Shop.Stock(shopName),
        finance = { minDown = Config.MinimumDown, maxPayments = Config.MaximumPayments, intervalHours = Config.PaymentInterval },
        testDriveMinutes = shop['TestDriveTimeLimit'],
        customers = onDuty and Shop.Customers(src) or {},
        money = { cash = Player.PlayerData.money.cash or 0, bank = Player.PlayerData.money.bank or 0 },
        options = { filterByMake = Config.FilterByMake, sortByName = Config.SortAlphabetically, hideOneCategory = Config.HideCategorySelectForOne },
    }
end

-- Dealers clock in and out at the shop
function Shop.ToggleDuty(src, shopName)
    local Player = Core.Functions.GetPlayer(src)
    local shop = Config.Shops[shopName]
    if not Player or not shop or not Shop.InShop(src, shopName) then return fail('not_in_shop') end
    if not Shop.IsDealer(Player, shop, true) then return fail('not_dealer') end
    if not Shop.RateLimit(src, 'duty', 2000) then return fail('too_fast') end
    local duty = not Player.PlayerData.job.onduty
    Player.Functions.SetJobDuty(duty)
    TriggerClientEvent('Vanta:Client:SetDuty', src, duty)
    TriggerEvent('Vanta:Server:SetDuty', src, duty)
    Shop.Notify(src, duty and 'success.duty_on' or 'success.duty_off', 'success')
    return { ok = true, onduty = duty }
end

-- ── Requests from clients ──────────────────────────────────────────────────

Core.Functions.CreateCallback('vanta-vehicleshop:server:Showroom', function(_, cb) cb(Showroom) end)
Core.Functions.CreateCallback('vanta-vehicleshop:server:Catalog', function(source, cb, shopName) cb(Shop.Catalog(source, shopName)) end)
Core.Functions.CreateCallback('vanta-vehicleshop:server:Buy', function(source, cb, shopName, model) cb(Shop.Buy(source, shopName, model)) end)
Core.Functions.CreateCallback('vanta-vehicleshop:server:Finance', function(source, cb, shopName, model, down, payments)
    if down == nil or payments == nil then return cb(fail('amount_invalid')) end
    cb(Shop.Buy(source, shopName, model, down, payments))
end)
Core.Functions.CreateCallback('vanta-vehicleshop:server:Display', function(source, cb, shopName, slot, model) cb(Shop.SetDisplay(source, shopName, slot, model)) end)
Core.Functions.CreateCallback('vanta-vehicleshop:server:Duty', function(source, cb, shopName) cb(Shop.ToggleDuty(source, shopName)) end)

AddEventHandler('playerDropped', function()
    local src = source
    if Shop.Dropped then Shop.Dropped(src) end
    lastAt[src], locks[src] = nil, nil
end)

CreateThread(function()
    Wait(0)
    Shop.InitShowroom()
end)
