-- vanta-vehicleshop client: blips, the display vehicles, prompts (or vanta-target options), the test
-- drive timer, and passing the page's requests to the server. The server checks every one of them.

local Core = exports['vanta-core']:GetCoreObject()
RegisterNetEvent('Vanta:Client:UpdateObject', function() Core = exports['vanta-core']:GetCoreObject() end)

local displays = {}      -- [shop][slot] = { entity, model }
local initialized = false
local uiOpen = false
local insideShop = nil
local testDrive = nil    -- { netId, endsAt, ret }

local function notify(text, kind) Core.Functions.Notify(text, kind) end

--- Server answers come back with an error key; the page gets a readable message.
local function translate(result)
    if type(result) ~= 'table' then return { error = 'failed', message = Lang:t('error.failed') } end
    if result.error then result.message = Lang:t('error.' .. result.error, result.subs) end
    return result
end

local function ask(name, ...)
    return translate(Core.Functions.TriggerCallback('vanta-vehicleshop:server:' .. name, ...))
end

local function loadModel(model)
    model = type(model) == 'string' and joaat(model) or model
    if not IsModelInCdimage(model) then return nil end
    RequestModel(model)
    local timeout = GetGameTimer() + 5000
    while not HasModelLoaded(model) do
        if GetGameTimer() > timeout then return nil end
        Wait(10)
    end
    return model
end

-- ── The page ───────────────────────────────────────────────────────────────

local function openUi(screen, data)
    uiOpen = true
    exports['vanta-core']:HideText()
    SetNuiFocus(true, true)
    SendNUIMessage({ action = 'open', screen = screen, data = data })
end

local function closeUi()
    uiOpen = false
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'close' })
end

local currentSlot = nil

local function closestSlot(shopName)
    local shop = Config.Shops[shopName]
    local here = GetEntityCoords(PlayerPedId())
    local best, bestDist
    for i, spot in ipairs(shop['ShowroomVehicles']) do
        local d = #(here - vector3(spot.coords.x, spot.coords.y, spot.coords.z))
        if not bestDist or d < bestDist then best, bestDist = i, d end
    end
    return best, bestDist
end

local function openCatalog(shopName, slot)
    local data = ask('Catalog', shopName)
    if data.error then return notify(data.message, 'error') end
    currentSlot = slot or closestSlot(shopName)
    data.slot = currentSlot
    data.display = displays[shopName] and displays[shopName][currentSlot] and displays[shopName][currentSlot].model
    openUi('shop', data)
end

local function openFinance()
    local data = ask('Financed')
    if data.error then return notify(data.message, 'error') end
    if #data.vehicles == 0 then return notify(Lang:t('error.nofinanced'), 'error') end
    openUi('finance', data)
end

RegisterNUICallback('close', function(_, cb)
    closeUi()
    cb('ok')
end)

RegisterNUICallback('vantaAccent', function(_, cb)
    cb({ accent = exports['vanta-core']:GetUIAccent() })
end)

-- Each request names the shop the player is in; the server checks it against where they stand.
RegisterNUICallback('buy', function(data, cb)
    local res = ask('Buy', data.shop, data.model)
    if res.ok then closeUi() end
    cb(res)
end)

RegisterNUICallback('finance', function(data, cb)
    local res = ask('Finance', data.shop, data.model, data.down, data.payments)
    if res.ok then closeUi() end
    cb(res)
end)

RegisterNUICallback('testDrive', function(data, cb)
    local res = ask('TestDrive', data.shop, data.model)
    if res.ok then closeUi() end
    cb(res)
end)

RegisterNUICallback('display', function(data, cb)
    cb(ask('Display', data.shop, currentSlot, data.model))
end)

RegisterNUICallback('offer', function(data, cb)
    cb(ask('Offer', data.shop, data.kind, data.model, data.customer, data.down, data.payments))
end)

RegisterNUICallback('customers', function(data, cb)
    local res = ask('Catalog', data.shop)
    cb({ customers = res.customers or {} })
end)

RegisterNUICallback('duty', function(data, cb)
    cb(ask('Duty', data.shop))
end)

RegisterNUICallback('answer', function(data, cb)
    local res = ask('Answer', data.accept == true)
    closeUi()
    if res.error then notify(res.message, 'error') end
    cb(res)
end)

RegisterNUICallback('pay', function(data, cb)
    cb(ask('Pay', data.plate, data.amount))
end)

RegisterNUICallback('payoff', function(data, cb)
    cb(ask('PayOff', data.plate))
end)

RegisterNUICallback('financed', function(_, cb)
    cb(ask('Financed'))
end)

-- An offer from a dealer or another player
RegisterNetEvent('vanta-vehicleshop:client:Offer', function(offer)
    openUi('offer', offer)
end)

-- ── Display vehicles ───────────────────────────────────────────────────────

local function addDisplayTarget(shopName, slot, entity)
    if not Config.UseTarget then return end
    exports['vanta-target']:AddTargetEntity(entity, {
        options = {
            {
                icon = 'fas fa-car',
                label = Lang:t('general.vehinteraction'),
                canInteract = function() return insideShop == shopName end,
                action = function() CreateThread(function() openCatalog(shopName, slot) end) end,
            },
        },
        distance = 3.0,
    })
end

local function setDisplay(shopName, slot, model)
    local shop = Config.Shops[shopName]
    local spot = shop and shop['ShowroomVehicles'][slot]
    if not spot or not model then return end
    displays[shopName] = displays[shopName] or {}
    local current = displays[shopName][slot]
    if current and current.model == model and DoesEntityExist(current.entity) then return end
    if current and DoesEntityExist(current.entity) then DeleteEntity(current.entity) end
    displays[shopName][slot] = { model = model }
    local hash = loadModel(model)
    if not hash then return end
    local veh = CreateVehicle(hash, spot.coords.x, spot.coords.y, spot.coords.z, spot.coords.w, false, false)
    SetModelAsNoLongerNeeded(hash)
    SetVehicleOnGroundProperly(veh)
    SetEntityInvincible(veh, true)
    SetVehicleDirtLevel(veh, 0.0)
    SetVehicleDoorsLocked(veh, 3)
    FreezeEntityPosition(veh, true)
    SetVehicleNumberPlateText(veh, 'BUY ME')
    displays[shopName][slot] = { model = model, entity = veh }
    addDisplayTarget(shopName, slot, veh)
end

RegisterNetEvent('vanta-vehicleshop:client:SetDisplay', function(shopName, slot, model)
    if initialized then CreateThread(function() setDisplay(shopName, slot, model) end) end
end)

local function init()
    if initialized then return end
    initialized = true
    if Config.UseTarget then while GetResourceState('vanta-target') ~= 'started' do Wait(100) end end
    local showroom = Core.Functions.TriggerCallback('vanta-vehicleshop:server:Showroom') or {}
    for shopName, spots in pairs(showroom) do
        for slot, model in pairs(spots) do setDisplay(shopName, tonumber(slot) or slot, model) end
    end
    if Config.UseTarget then
        for name, shop in pairs(Config.Shops) do
            local desk = shop['FinanceZone']
            if desk then
                exports['vanta-target']:AddBoxZone('vanta_vehshop_finance_' .. name, desk, 2.0, 2.0, { name = 'vanta_vehshop_finance_' .. name, minZ = desk.z - 1.0, maxZ = desk.z + 1.0 }, {
                    options = { { icon = 'fas fa-coins', label = Lang:t('general.finance_target'), action = function() CreateThread(openFinance) end } },
                    distance = 2.0,
                })
            end
        end
    end
end

RegisterNetEvent('Vanta:Client:OnPlayerLoaded', function() CreateThread(init) end)
AddEventHandler('onResourceStart', function(resource)
    if resource == GetCurrentResourceName() and LocalPlayer.state.isLoggedIn then CreateThread(init) end
end)

-- ── Bought vehicles and test drives ────────────────────────────────────────

local function fuelUp(veh)
    for _, res in ipairs({ 'vanta-fuel', 'LegacyFuel', 'cdn-fuel', 'ps-fuel', 'lj-fuel' }) do
        if GetResourceState(res) == 'started' then
            pcall(function() exports[res]:SetFuel(veh, 100.0) end)
            return
        end
    end
    SetVehicleFuelLevel(veh, 100.0)
end

local function whenExists(netId, fn)
    CreateThread(function()
        local timeout = GetGameTimer() + 5000
        while not NetworkDoesNetworkIdExist(netId) or not DoesEntityExist(NetToVeh(netId)) do
            if GetGameTimer() > timeout then return end
            Wait(10)
        end
        fn(NetToVeh(netId))
    end)
end

-- The server spawned the bought vehicle (and gave the keys); just fill the tank and start it
RegisterNetEvent('vanta-vehicleshop:client:Delivered', function(netId)
    whenExists(netId, function(veh)
        fuelUp(veh)
        SetVehicleEngineOn(veh, true, true, false)
    end)
end)

RegisterNetEvent('vanta-vehicleshop:client:TestDrive', function(netId, seconds, returnAt)
    testDrive = { netId = netId, endsAt = GetGameTimer() + seconds * 1000, ret = returnAt }
    SendNUIMessage({ action = 'testdrive', seconds = seconds })
    whenExists(netId, function(veh)
        fuelUp(veh)
        SetVehicleEngineOn(veh, true, true, false)
    end)
end)

RegisterNetEvent('vanta-vehicleshop:client:TestDriveEnded', function()
    testDrive = nil
    SendNUIMessage({ action = 'testdriveEnd' })
end)

-- ── Blips ──────────────────────────────────────────────────────────────────

CreateThread(function()
    for _, shop in pairs(Config.Shops) do
        if shop['showBlip'] then
            local blip = AddBlipForCoord(shop['Location'].x, shop['Location'].y, shop['Location'].z)
            SetBlipSprite(blip, shop['blipSprite'])
            SetBlipDisplay(blip, 4)
            SetBlipScale(blip, 0.70)
            SetBlipAsShortRange(blip, true)
            SetBlipColour(blip, shop['blipColor'])
            BeginTextCommandSetBlipName('STRING')
            AddTextComponentSubstringPlayerName(shop['ShopLabel'])
            EndTextCommandSetBlipName(blip)
        end
    end
end)

-- ── Where the player is, and [E] prompts ───────────────────────────────────

local function nearDesk(here)
    for _, shop in pairs(Config.Shops) do
        local desk = shop['FinanceZone']
        if desk and #(here - vector3(desk.x, desk.y, desk.z)) <= Config.FinanceZoneDistance then return true end
    end
    return false
end

CreateThread(function()
    local shown = nil
    while true do
        local wait = 500
        local here = GetEntityCoords(PlayerPedId())
        insideShop = ShopZones.ShopAt(here, 1.0)

        local prompt, slot = nil, nil
        if not uiOpen and LocalPlayer.state.isLoggedIn then
            if testDrive and testDrive.ret and #(here - vector3(testDrive.ret.x, testDrive.ret.y, testDrive.ret.z)) <= 10.0 then
                prompt = 'return'
            elseif not testDrive and not Config.UseTarget then
                if insideShop and not IsPedInAnyVehicle(PlayerPedId(), false) then
                    local s, d = closestSlot(insideShop)
                    if d and d <= (Config.Shops[insideShop]['Zone']['size'] or 2.75) + 1.0 then prompt, slot = 'browse', s end
                end
                if not prompt and nearDesk(here) then prompt = 'finance' end
            end
        end

        if prompt ~= shown then
            shown = prompt
            if prompt == 'return' then
                exports['vanta-core']:DrawText(Lang:t('general.testdrive_return'), 'left')
            elseif prompt == 'browse' then
                exports['vanta-core']:DrawText(Lang:t('general.browse'), 'left')
            elseif prompt == 'finance' then
                exports['vanta-core']:DrawText(Lang:t('general.finance_desk'), 'left')
            else
                exports['vanta-core']:HideText()
            end
        end
        if prompt then
            wait = 0
            if IsControlJustPressed(0, 38) then
                exports['vanta-core']:HideText()
                shown = nil
                if prompt == 'return' then
                    TriggerServerEvent('vanta-vehicleshop:server:ReturnTestDrive')
                elseif prompt == 'browse' then
                    local shopName = insideShop
                    CreateThread(function() openCatalog(shopName, slot) end)
                else
                    CreateThread(openFinance)
                end
                Wait(500)
            end
        end
        Wait(wait)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    if uiOpen then SetNuiFocus(false, false) end
    for _, spots in pairs(displays) do
        for _, d in pairs(spots) do
            if d.entity and DoesEntityExist(d.entity) then DeleteEntity(d.entity) end
        end
    end
end)
