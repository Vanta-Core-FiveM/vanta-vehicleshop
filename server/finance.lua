-- Financed vehicles. The terms are set by the server when the vehicle is bought (Shop.Terms) and stored on
-- the player_vehicles row: balance, paymentamount, paymentsleft, and financetime = minutes until the next
-- payment. Once a payment is due, financetime counts the minutes it is overdue as a negative number.
--
-- Every minute the server counts the time down (only for online owners with Config.FinanceClock
-- 'playtime', as qb did; for everyone with 'realtime'), takes due payments from the owner's money
-- (Config.AutoPay, online or offline), and repossesses (deletes) a vehicle whose payment is
-- Config.PaymentWarning minutes overdue. Owners can also pay early, or pay off, at a finance desk.

function Shop.IntervalMinutes() return math.floor(Config.PaymentInterval * 60) end

--- Is the player at one of the shops' finance desks?
function Shop.AtDesk(src)
    local here = Shop.Coords(src)
    if not here then return false end
    for _, shop in pairs(Config.Shops) do
        local desk = shop['FinanceZone']
        if desk and #(here - vector3(desk.x, desk.y, desk.z)) <= Config.FinanceZoneDistance + 1.0 then return true end
    end
    return false
end

--- Records a payment of `amount` on a row (as read before the money was taken). The update only applies if
--- the balance hasn't changed since, so the same payment can't be counted twice.
local function applyPayment(row, amount)
    local balance = row.balance - amount
    local left, each, time = 0, 0, 0
    if balance > 0 then
        left = math.max((row.paymentsleft or 1) - 1, 1)
        each = math.ceil(balance / left)
        time = Shop.IntervalMinutes()
    else
        balance = 0
    end
    local changed = MySQL.update.await([[UPDATE player_vehicles SET balance = ?, paymentamount = ?, paymentsleft = ?, financetime = ?
        WHERE plate = ? AND citizenid = ? AND balance = ?]], { balance, each, left, time, row.plate, row.citizenid, row.balance })
    return changed and changed > 0, balance
end

local function vehicleName(model)
    local v = Core.Shared.Vehicles[model]
    return v and v.name or model
end

-- ── At the finance desk ────────────────────────────────────────────────────

function Shop.Financed(src)
    local Player = Core.Functions.GetPlayer(src)
    if not Player then return Shop.Fail('failed') end
    if not Shop.AtDesk(src) then return Shop.Fail('not_at_desk') end
    local rows = MySQL.query.await([[SELECT plate, vehicle, balance, paymentamount, paymentsleft, financetime
        FROM player_vehicles WHERE citizenid = ? AND balance > 0]], { Player.PlayerData.citizenid }) or {}
    local list = {}
    for _, r in ipairs(rows) do
        list[#list + 1] = {
            plate = r.plate, name = vehicleName(r.vehicle), balance = r.balance, payment = r.paymentamount,
            left = r.paymentsleft, due = r.financetime, -- minutes (negative: overdue)
        }
    end
    return { vehicles = list, warning = Config.PaymentWarning, clock = Config.FinanceClock,
        money = { cash = Player.PlayerData.money.cash or 0, bank = Player.PlayerData.money.bank or 0 } }
end

--- A payment of `amount` (at least the scheduled payment, at most the balance), or the whole balance.
function Shop.Pay(src, plate, amount, payOff)
    local Player = Core.Functions.GetPlayer(src)
    if not Player then return Shop.Fail('failed') end
    if not Shop.RateLimit(src, 'pay', 1000) then return Shop.Fail('too_fast') end
    if not Shop.AtDesk(src) then return Shop.Fail('not_at_desk') end
    plate = Shop.TrimPlate(plate)
    if not plate then return Shop.Fail('notown') end
    if not payOff then
        amount = tonumber(amount)
        if not amount or amount ~= amount or amount <= 0 or amount ~= math.floor(amount) then return Shop.Fail('amount_invalid') end
    end

    return Shop.Locked(src, function()
        local cid = Player.PlayerData.citizenid
        local row = MySQL.single.await('SELECT plate, citizenid, balance, paymentamount, paymentsleft FROM player_vehicles WHERE plate = ? AND citizenid = ?', { plate, cid })
        if not row then return Shop.Fail('notown') end
        if (row.balance or 0) <= 0 then return Shop.Fail('alreadypaid') end
        if payOff then amount = row.balance end
        local minimum = math.min(row.paymentamount > 0 and row.paymentamount or row.balance, row.balance)
        if amount < minimum then return Shop.Fail('min_payment', { amount = minimum }) end
        if amount > row.balance then return Shop.Fail('overpaid') end

        local paidWith = Shop.Charge(Player, amount, amount == row.balance and 'paid off vehicle' or 'financed vehicle')
        if not paidWith then return Shop.Fail('notenoughmoney') end
        local ok, balance = applyPayment(row, amount)
        if not ok then
            Shop.Refund(Player, paidWith, amount, 'financed vehicle refund')
            return Shop.Fail('failed')
        end
        if balance == 0 then Shop.Notify(src, 'success.paidoff', 'success') else Shop.Notify(src, 'success.paid', 'success', { amount = amount }) end
        return { ok = true, balance = balance }
    end)
end

-- ── The schedule ───────────────────────────────────────────────────────────

--- Takes a due payment from the owner: bank then cash when online, the bank when offline (saved at once).
local function collect(citizenid, amount)
    local online = Core.Functions.GetPlayerByCitizenId(citizenid)
    if online then
        local kind = Shop.Charge(online, amount, 'financed vehicle', { 'bank', 'cash' })
        if kind then return function() Shop.Refund(online, kind, amount, 'financed vehicle refund') end end
        return nil
    end
    local offline = Core.Functions.GetOfflinePlayerByCitizenId and Core.Functions.GetOfflinePlayerByCitizenId(citizenid)
    if not offline or (offline.PlayerData.money.bank or 0) < amount then return nil end
    if offline.Functions.RemoveMoney('bank', amount, 'financed vehicle') == false then return nil end
    offline.Functions.Save()
    return function()
        local again = Core.Functions.GetPlayerByCitizenId(citizenid) or Core.Functions.GetOfflinePlayerByCitizenId(citizenid)
        if again then
            again.Functions.AddMoney('bank', amount, 'financed vehicle refund')
            if not Core.Functions.GetPlayerByCitizenId(citizenid) then again.Functions.Save() end
        end
    end
end

local function ownerSrc(citizenid)
    local P = Core.Functions.GetPlayerByCitizenId(citizenid)
    return P and P.PlayerData.source or nil
end

--- Takes the vehicle back: the row is deleted (as qb did), the car removed from the map, the keys taken.
function Shop.Repossess(row)
    local deleted = MySQL.update.await('DELETE FROM player_vehicles WHERE plate = ? AND citizenid = ? AND balance > 0', { row.plate, row.citizenid })
    if not deleted or deleted < 1 then return false end
    for _, veh in ipairs(GetAllVehicles()) do
        if Shop.TrimPlate(GetVehicleNumberPlateText(veh)) == row.plate then DeleteEntity(veh) end
    end
    local src = ownerSrc(row.citizenid)
    if src then
        Shop.RemoveKeys(src, row.plate)
        Shop.Notify(src, 'error.repossessed', 'error', { plate = row.plate })
    end
    TriggerEvent('vanta-vehicleshop:server:Repossessed', row.citizenid, row.plate, row.vehicle)
    TriggerEvent('qb-log:server:CreateLog', 'vehicleshop', 'Vehicle repossessed', 'red', ('%s: %s (%s)'):format(row.citizenid, row.plate, row.vehicle or '?'))
    return true
end

--- One due (or overdue) row: collect the payment, or count it overdue, or repossess.
function Shop.CollectDue(row, minutes)
    local amount = math.min(row.paymentamount > 0 and row.paymentamount or row.balance, row.balance)
    if Config.AutoPay then
        local undo = collect(row.citizenid, amount)
        if undo then
            if applyPayment(row, amount) then
                local src = ownerSrc(row.citizenid)
                if src then Shop.Notify(src, 'success.autopaid', 'success', { amount = amount, plate = row.plate }) end
                return 'paid'
            end
            undo()
        end
    end
    local overdue = -(row.financetime or 0)
    if overdue >= Config.PaymentWarning then
        return Shop.Repossess(row) and 'repossessed' or 'kept'
    end
    local src = ownerSrc(row.citizenid)
    if src and overdue % 5 == 0 then
        Shop.Notify(src, 'general.payment_missed', 'error', { plate = row.plate, time = Config.PaymentWarning - overdue })
    end
    MySQL.update.await('UPDATE player_vehicles SET financetime = financetime - ? WHERE plate = ? AND balance > 0 AND financetime <= 0', { minutes, row.plate })
    return 'overdue'
end

--- Runs every minute.
function Shop.FinanceTick(minutes)
    minutes = minutes or 1
    if Config.FinanceClock == 'realtime' then
        MySQL.update.await('UPDATE player_vehicles SET financetime = GREATEST(financetime - ?, 0) WHERE balance > 0 AND financetime > 0', { minutes })
    else
        local cids = {}
        for _, id in ipairs(GetPlayers()) do
            local P = Core.Functions.GetPlayer(tonumber(id))
            if P then cids[#cids + 1] = P.PlayerData.citizenid end
        end
        if #cids > 0 then
            local marks = ('?,'):rep(#cids):sub(1, -2)
            local params = { minutes }
            for _, cid in ipairs(cids) do params[#params + 1] = cid end
            MySQL.update.await('UPDATE player_vehicles SET financetime = GREATEST(financetime - ?, 0) WHERE balance > 0 AND financetime > 0 AND citizenid IN (' .. marks .. ')', params)
        end
    end

    local due = MySQL.query.await([[SELECT plate, citizenid, vehicle, balance, paymentamount, paymentsleft, financetime
        FROM player_vehicles WHERE balance > 0 AND financetime <= 0]]) or {}
    for _, row in ipairs(due) do Shop.CollectDue(row, minutes) end
end

Core.Functions.CreateCallback('vanta-vehicleshop:server:Financed', function(source, cb) cb(Shop.Financed(source)) end)
Core.Functions.CreateCallback('vanta-vehicleshop:server:Pay', function(source, cb, plate, amount) cb(Shop.Pay(source, plate, amount, false)) end)
Core.Functions.CreateCallback('vanta-vehicleshop:server:PayOff', function(source, cb, plate) cb(Shop.Pay(source, plate, nil, true)) end)

CreateThread(function()
    while true do
        Wait(60000)
        local ok, err = pcall(Shop.FinanceTick, 1)
        if not ok then print(('[vanta-vehicleshop] finance: %s'):format(err)) end
    end
end)
