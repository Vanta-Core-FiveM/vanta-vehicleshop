-- Test drives: the vehicle is spawned here, with a test plate and keys for that plate only, and deleted
-- here when the time is up, when the driver stays out of it, when it's handed back, or when they leave.
-- One test drive per player at a time.

local Drives = {} -- [src] = { veh, plate, shop, endsAt, from, outSince }
Shop.Drives = Drives

local function testPlate()
    for _ = 1, 50 do
        local plate = Config.TestDrivePlatePrefix .. tostring(math.random(1000, 9999))
        local used = false
        for _, d in pairs(Drives) do if d.plate == plate then used = true end end
        if not used then return plate end
    end
end

--- Starts a test drive of `model` from `shopName` for src. Callers check who may ask (a free-use shop's
--- customer, or a customer who accepted a dealer's offer); this checks the shop, the model and the player.
function Shop.StartTestDrive(src, shopName, model)
    if not Core.Functions.GetPlayer(src) then return Shop.Fail('failed') end
    if Drives[src] then return Shop.Fail('testdrive_alreadyin') end
    local shop = Config.Shops[shopName]
    if not shop then return Shop.Fail('not_in_shop') end
    if not Shop.InShop(src, shopName) then return Shop.Fail('not_in_shop') end
    if not Shop.Sells(shopName, model) then return Shop.Fail('not_sold_here') end

    local plate = testPlate()
    local from = Shop.Coords(src)
    Drives[src] = { pending = true, plate = plate } -- held while spawning
    local veh = Core.Functions.SpawnVehicle(src, model, shop['TestDriveSpawn'], true)
    if not veh or veh == 0 or not DoesEntityExist(veh) then
        Drives[src] = nil
        return Shop.Fail('no_spawn')
    end
    SetVehicleNumberPlateText(veh, plate)
    Entity(veh).state:set('vantaTestDrive', true, true) -- garages and others can tell it isn't a real car
    Shop.GiveKeys(src, plate)
    local seconds = math.max(10, math.floor((shop['TestDriveTimeLimit'] or 0.5) * 60))
    Drives[src] = { veh = veh, plate = plate, shop = shopName, endsAt = Shop.Now() + seconds * 1000, from = from }
    TriggerClientEvent('vanta-vehicleshop:client:TestDrive', src, NetworkGetNetworkIdFromEntity(veh), seconds, shop['ReturnLocation'])
    Shop.Notify(src, 'general.testdrive_timenoti', 'success', { testdrivetime = shop['TestDriveTimeLimit'] })
    return { ok = true, seconds = seconds }
end

--- Ends a test drive: deletes the vehicle, takes the keys back and (if they're still here) puts the
--- player back where they started.
function Shop.EndTestDrive(src, sendBack)
    local d = Drives[src]
    if not d or d.pending then return false end
    Drives[src] = nil
    if d.veh and DoesEntityExist(d.veh) then DeleteEntity(d.veh) end
    if GetPlayerPed(src) ~= 0 then
        Shop.RemoveKeys(src, d.plate)
        if sendBack and d.from then SetEntityCoords(GetPlayerPed(src), d.from.x, d.from.y, d.from.z, false, false, false, false) end
        TriggerClientEvent('vanta-vehicleshop:client:TestDriveEnded', src)
        Shop.Notify(src, 'general.testdrive_complete')
    end
    return true
end

--- Run every second: ends test drives that are over.
function Shop.TickTestDrives()
    local t = Shop.Now()
    for src, d in pairs(Drives) do
        if not d.pending then
            local ped = GetPlayerPed(src)
            if ped == 0 then
                Shop.EndTestDrive(src, false)
            elseif t >= d.endsAt or not DoesEntityExist(d.veh) then
                Shop.EndTestDrive(src, true)
            elseif GetVehiclePedIsIn(ped, false) ~= d.veh then
                d.outSince = d.outSince or t
                if t - d.outSince >= Config.TestDriveLeaveGrace * 1000 then Shop.EndTestDrive(src, true) end
            else
                d.outSince = nil
            end
        end
    end
end

-- A free-use shop's customer asks for a test drive of a model on sale there
function Shop.SelfTestDrive(src, shopName, model)
    if not Shop.RateLimit(src, 'testdrive', 3000) then return Shop.Fail('too_fast') end
    local shop = Config.Shops[shopName]
    if not shop then return Shop.Fail('not_in_shop') end
    if shop['Type'] ~= 'free-use' then return Shop.Fail('dealer_only') end
    return Shop.Locked(src, function() return Shop.StartTestDrive(src, shopName, model) end)
end

--- Handing the vehicle back early, at the shop's return spot.
function Shop.ReturnTestDrive(src)
    local d = Drives[src]
    if not d or d.pending then return false end
    local spot = Config.Shops[d.shop]['ReturnLocation']
    local here = DoesEntityExist(d.veh) and GetEntityCoords(d.veh) or Shop.Coords(src)
    if spot and here and #(here - vector3(spot.x, spot.y, spot.z)) > 15.0 then return false end
    return Shop.EndTestDrive(src, true)
end

Core.Functions.CreateCallback('vanta-vehicleshop:server:TestDrive', function(source, cb, shopName, model)
    cb(Shop.SelfTestDrive(source, shopName, model))
end)

RegisterNetEvent('vanta-vehicleshop:server:ReturnTestDrive', function()
    Shop.ReturnTestDrive(source)
end)

CreateThread(function()
    while true do
        Wait(1000)
        Shop.TickTestDrives()
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, d in pairs(Drives) do
        if d.veh and DoesEntityExist(d.veh) then DeleteEntity(d.veh) end
    end
end)
