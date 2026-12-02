-- Tests for vanta-vehicleshop's server, run with stock Lua 5.4 against fake natives, a fake Vanta Core and
-- a fake player_vehicles table (vanta-garages creates the real one).
-- Usage (from the repo root): lua tools/test_server.lua
local failures, passes = 0, 0
local realPrint = print
local function check(name, cond, detail)
    if cond then passes = passes + 1 else
        failures = failures + 1
        realPrint('FAIL ' .. name .. (detail ~= nil and (': ' .. tostring(detail)) or ''))
    end
end
print = function() end

local function loadFile(path)
    local f = assert(io.open(path, 'rb'))
    local src = f:read('a'):gsub('`([^`\n]*)`', "joaat('%1')"):gsub('([%w_%.%[%]\'"]+)%s*([%+%-%*/])=%s*', '%1 = %1 %2 ')
    f:close()
    assert(load(src, '@' .. path, 't', _G))()
end

-- ── natives ──
local V = {}
V.__index = V
V.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = (a.z or 0) - (b.z or 0) }, V) end
V.__len = function(v) return math.sqrt(v.x * v.x + v.y * v.y + (v.z or 0) * (v.z or 0)) end
function vector2(x, y) return setmetatable({ x = x, y = y }, V) end
function vector3(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
function vector4(x, y, z, w) return setmetatable({ x = x, y = y, z = z, w = w }, V) end
function joaat(s) local h = 0 for i = 1, #s do h = (h * 31 + s:lower():byte(i)) % 4294967296 end return h end
GetHashKey = joaat
local now = 100000
function GetGameTimer() return now end
function CreateThread() end
function Wait() end
function SetTimeout(_, fn) fn() end
function GetConvar(_, d) return d end
function GetCurrentResourceName() return 'vanta-vehicleshop' end
local rolls, seq = {}, 0
math.random = function(a, b)
    local r = table.remove(rolls, 1)
    if r then return r end
    seq = seq + 7
    if a and b then return a + seq % (b - a + 1) end
    return 0.0
end

local ents, nextEnt = {}, 5000
function DoesEntityExist(e) return ents[e] ~= nil end
function GetEntityCoords(e) return ents[e].coords end
function SetEntityCoords(e, x, y, z) ents[e].coords = vector3(x, y, z) end
function GetVehicleNumberPlateText(e) return ents[e].plate end
function SetVehicleNumberPlateText(e, p) ents[e].plate = p end
function NetworkGetNetworkIdFromEntity(e) return e end
function DeleteEntity(e) ents[e] = nil end
function GetAllVehicles() local l = {} for id, e in pairs(ents) do if e.type == 2 then l[#l + 1] = id end end return l end
function GetVehiclePedIsIn(ped)
    for id, e in pairs(ents) do if e.type == 2 and e.driver == ped then return id end end
    return 0
end
local states = {}
function Entity(e)
    states[e] = states[e] or {}
    local s = states[e]
    return { state = setmetatable({ set = function(_, k, v) s[k] = v end }, { __index = s }) }
end

local online = {}
function GetPlayers() local l = {} for id in pairs(online) do l[#l + 1] = tostring(id) end return l end
function GetPlayerPed(id) id = tonumber(id) return online[id] and (1000 + id) or 0 end
function GetPlayerName(id) return 'player' .. tostring(id) end

local sent, events = {}, {}
function TriggerClientEvent(name, target, ...) sent[#sent + 1] = { name = name, target = target, args = { ... } } end
function TriggerEvent(name, ...) events[#events + 1] = { name = name, args = { ... } } end
local net, handlers = {}, {}
function RegisterNetEvent(name, fn) net[name] = fn end
function AddEventHandler(name, fn) handlers[name] = handlers[name] or {} table.insert(handlers[name], fn) end
local resources = { ['vanta-vehiclekeys'] = 'started', ['vanta-banking'] = 'started' }
function GetResourceState(name) return resources[name] or 'missing' end

-- ── fake player_vehicles ──
local rows = {}         -- plate -> row
local failInsert = false
local function sqlHas(q, s) return q:find(s, 1, true) ~= nil end
local function rowsWhere(fn) local l = {} for _, r in pairs(rows) do if fn(r) then l[#l + 1] = r end end return l end
local function copy(r) local c = {} for k, v in pairs(r) do c[k] = v end return c end
local function exec(q, p)
    q = q:gsub('%s+', ' ')
    if sqlHas(q, 'SELECT 1 FROM player_vehicles WHERE plate = ?') then return rows[p[1]] and 1 or nil end
    if sqlHas(q, 'INSERT INTO player_vehicles') then
        if failInsert or rows[p[6]] then return nil end
        local cols = { 'license', 'citizenid', 'vehicle', 'hash', 'mods', 'plate', 'garage', 'state', 'balance', 'paymentamount', 'paymentsleft', 'financetime' }
        local r = {}
        for i, c in ipairs(cols) do r[c] = p[i] end
        rows[r.plate] = r
        return 1
    end
    if sqlHas(q, 'UPDATE player_vehicles SET state = 1 WHERE plate = ?') then rows[p[1]].state = 1 return 1 end
    if sqlHas(q, 'SELECT citizenid, vehicle, balance FROM player_vehicles WHERE plate = ?') then return rows[p[1]] and copy(rows[p[1]]) end
    if sqlHas(q, 'SET citizenid = ?, license = ? WHERE plate = ? AND citizenid = ?') then
        local r = rows[p[3]]
        if not r or r.citizenid ~= p[4] then return 0 end
        r.citizenid, r.license = p[1], p[2]
        return 1
    end
    if sqlHas(q, 'WHERE citizenid = ? AND balance > 0') then
        return rowsWhere(function(r) return r.citizenid == p[1] and r.balance > 0 end)
    end
    if sqlHas(q, 'SELECT plate, citizenid, balance, paymentamount, paymentsleft FROM player_vehicles WHERE plate = ? AND citizenid = ?') then
        local r = rows[p[1]]
        return r and r.citizenid == p[2] and copy(r) or nil
    end
    if sqlHas(q, 'WHERE plate = ? AND citizenid = ? AND balance = ?') then
        local r = rows[p[5]]
        if not r or r.citizenid ~= p[6] or r.balance ~= p[7] then return 0 end
        r.balance, r.paymentamount, r.paymentsleft, r.financetime = p[1], p[2], p[3], p[4]
        return 1
    end
    if sqlHas(q, 'DELETE FROM player_vehicles WHERE plate = ? AND citizenid = ? AND balance > 0') then
        local r = rows[p[1]]
        if not r or r.citizenid ~= p[2] or r.balance <= 0 then return 0 end
        rows[p[1]] = nil
        return 1
    end
    if sqlHas(q, 'SET financetime = financetime - ? WHERE plate = ?') then
        local r = rows[p[2]]
        if r and r.balance > 0 and r.financetime <= 0 then r.financetime = r.financetime - p[1] return 1 end
        return 0
    end
    if sqlHas(q, 'SET financetime = GREATEST(financetime - ?, 0) WHERE balance > 0 AND financetime > 0') then
        local cids = nil
        if sqlHas(q, 'citizenid IN') then cids = {} for i = 2, #p do cids[p[i]] = true end end
        local n = 0
        for _, r in pairs(rows) do
            if r.balance > 0 and r.financetime > 0 and (not cids or cids[r.citizenid]) then
                r.financetime = math.max(r.financetime - p[1], 0)
                n = n + 1
            end
        end
        return n
    end
    if sqlHas(q, 'WHERE balance > 0 AND financetime <= 0') then
        local l = {}
        for _, r in pairs(rows) do if r.balance > 0 and r.financetime <= 0 then l[#l + 1] = copy(r) end end
        return l
    end
    error('unexpected query: ' .. q)
end
local function single(q, p) local r = exec(q, p) if type(r) == 'table' and r[1] then return r[1] end return r end
MySQL = {
    scalar = { await = exec }, insert = { await = exec }, update = { await = exec },
    query = { await = exec }, single = { await = single },
}

-- ── fake core ──
local players, callbacks, commands, notes, society = {}, {}, {}, {}, {}
local offlineSaved = {}
local Vehicles = {
    sultan = { name = 'Sultan', brand = 'Karin', price = 12000, category = 'sports', shop = 'pdm' },
    blista = { name = 'Blista', brand = 'Dinka', price = 13000, category = 'compacts', shop = { 'pdm', 'luxury' } },
    adder = { name = 'Adder', brand = 'Truffade', price = 280000, category = 'super', shop = 'luxury' },
    police = { name = 'Police Cruiser', brand = 'Vapid', price = 1, category = 'emergency', shop = 'none' },
    hauler = { name = 'Hauler', brand = 'JoBuilt', price = 100000, category = 'commercial', shop = 'truck' },
    ardent = { name = 'Ardent', brand = 'Ocelot', price = 1150000, category = 'sportsclassics', shop = 'pdm' },
}
local Core = { Functions = {}, Commands = {}, Shared = { Vehicles = Vehicles } }
function Core.Functions.GetPlayer(id) return players[tonumber(id) or -1] end
function Core.Functions.GetPlayerByCitizenId(cid) for _, p in pairs(players) do if p.PlayerData.citizenid == cid then return p end end end
local offline = {}
function Core.Functions.GetOfflinePlayerByCitizenId(cid) return offline[cid] end
function Core.Functions.Notify(id, text, kind) notes[#notes + 1] = { id = id, text = text, kind = kind } end
function Core.Functions.CreateCallback(name, fn) callbacks[name] = fn end
local spawnFails = false
function Core.Functions.SpawnVehicle(src, model, coords, warp)
    if spawnFails then return 0 end
    nextEnt = nextEnt + 1
    ents[nextEnt] = { type = 2, model = model, coords = vector3(coords.x, coords.y, coords.z), driver = warp and (1000 + src) or nil }
    return nextEnt
end
function Core.Commands.Add(name, _, _, _, fn, perm) commands[name] = { fn = fn, perm = perm } end

local keys = {}
local keysExport = {
    GiveKeys = function(_, src, plate) keys[src] = keys[src] or {} keys[src][plate] = true end,
    RemoveKeys = function(_, src, plate) if keys[src] then keys[src][plate] = nil end end,
}
local banking = { AddMoney = function(_, account, amount) society[account] = (society[account] or 0) + amount return true end }
exports = setmetatable({}, {
    __call = function(_, name, fn) _G['export_' .. name] = fn end,
    __index = function(_, name)
        if name == 'vanta-core' then return { GetCoreObject = function() return Core end } end
        if name == 'vanta-vehiclekeys' then return keysExport end
        if name == 'vanta-banking' then return banking end
    end,
})

local function newPlayer(id, cid, job, cash, bank)
    local p = { PlayerData = { source = id, citizenid = cid, license = 'license:' .. cid, charinfo = { firstname = 'P', lastname = tostring(id) },
        money = { cash = cash or 0, bank = bank or 0 }, job = job or { name = 'unemployed', onduty = false }, metadata = {} }, Functions = {}, saved = 0 }
    function p.Functions.AddMoney(kind, n) p.PlayerData.money[kind] = p.PlayerData.money[kind] + n return true end
    function p.Functions.RemoveMoney(kind, n)
        if p.PlayerData.money[kind] < n then return false end
        p.PlayerData.money[kind] = p.PlayerData.money[kind] - n
        return true
    end
    function p.Functions.SetJobDuty(d) p.PlayerData.job.onduty = d end
    function p.Functions.Save() p.saved = p.saved + 1 offlineSaved[cid] = true end
    return p
end

local function join(id, pos, opts)
    opts = opts or {}
    online[id] = true
    players[id] = newPlayer(id, 'C' .. id, opts.job, opts.cash, opts.bank)
    ents[1000 + id] = { type = 1, coords = pos }
    return players[id]
end
local function leave(id)
    online[id], players[id] = nil, nil
    ents[1000 + id] = nil
    for _, fn in ipairs(handlers.playerDropped or {}) do _G.source = id fn() _G.source = nil end
end
local function moveTo(id, pos) ents[1000 + id].coords = pos end
local function call(src, name, ...)
    local r
    callbacks['vanta-vehicleshop:server:' .. name](src, function(v) r = v end, ...)
    return r
end
local function from(src, name, ...) _G.source = src net[name](...) _G.source = nil end
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
local function lastNote(id) for i = #notes, 1, -1 do if notes[i].id == id then return notes[i].text end end end
local function noted(id, text) for _, n in ipairs(notes) do if n.id == id and n.text == text then return true end end return false end
local function sentTo(id, name) for i = #sent, 1, -1 do if sent[i].target == id and sent[i].name == name then return sent[i] end end end

loadFile('../vanta-core/shared/locale.lua')
loadFile('locales/en.lua')
loadFile('config.lua')
loadFile('shared/zones.lua')
loadFile('server/main.lua')
loadFile('server/testdrive.lua')
loadFile('server/offers.lua')
loadFile('server/finance.lua')
local Shop = VehicleShop
Shop.InitShowroom()
Config.DeliverOut = true
Config.FinanceClock = 'playtime'
Config.AutoPay = true

local PDM = vector3(-45.67, -1098.34, 26.42)
local PDM_DESK = vector3(-29.53, -1103.67, 26.42)
local LUX = vector3(-1255.6, -361.16, 36.91)
local FAR = vector3(500, 500, 30)
local function tick(ms) now = now + (ms or 5000) end

check('the shop floor check works', ShopZones.InShop(Config.Shops.pdm, PDM, 2.0) and not ShopZones.InShop(Config.Shops.pdm, FAR, 2.0))
check('the luxury floor check works', ShopZones.InShop(Config.Shops.luxury, LUX, 2.0))

-- ══ Buying ═════════════════════════════════════════════════════════════════
local A = join(1, FAR, { cash = 20000, bank = 2000000 })

local r = call(1, 'Buy', 'pdm', 'sultan')
check('buying from across the map is refused (qb sold from anywhere)', r.error == 'not_in_shop' and count(rows) == 0 and A.PlayerData.money.cash == 20000)
moveTo(1, PDM)
tick()
r = call(1, 'Buy', 'pdm', 'police')
check('a vehicle the shop doesn\'t sell is refused (qb sold any shared vehicle at its price)', r.error == 'not_sold_here' and count(rows) == 0)
tick()
r = call(1, 'Buy', 'pdm', 'adder')
check('a model from another shop is refused', r.error == 'not_sold_here')
tick()
r = call(1, 'Buy', 'truck', 'hauler')
check('the shop must be the one you stand in', r.error == 'not_in_shop')
tick()
r = call(1, 'Buy', 'luxury', 'adder')
check('a dealership sells through its dealers only', r.error == 'dealer_only')
tick()
r = call(1, 'Buy', 'pdm', 'nonexistent')
check('an unknown model is refused', r.error == 'not_sold_here')

tick()
rolls = { 1, 1, 1, 2, 3, 4, 1, 1 } -- the first plate: 1AA234AA
rows['1AA234AA'] = { plate = '1AA234AA', citizenid = 'OTHER', balance = 0, financetime = 0 }
A.PlayerData.money.cash = 12000
r = call(1, 'Buy', 'pdm', 'sultan')
local plate = r.plate
check('buying works with exactly enough cash (qb needed more than the price)', r.ok and A.PlayerData.money.cash == 0, r.error)
check('the price is the server\'s (Shared.Vehicles)', A.PlayerData.money.bank == 2000000)
check('the plate is in qb\'s format', plate and plate:match('^%d%u%u%d%d%d%u%u$') ~= nil, plate)
check('a plate already in player_vehicles is never reused', plate ~= '1AA234AA' and rows['1AA234AA'].citizenid == 'OTHER')
local row = rows[plate]
check('the row is written for the buyer', row and row.citizenid == 'C1' and row.license == 'license:C1' and row.vehicle == 'sultan' and row.mods == '{}')
check('it is out (state 0) and registered to the shop\'s garage', row.state == 0 and row.garage == 'pillboxgarage')
check('no finance on a cash purchase', row.balance == 0 and row.paymentsleft == 0 and row.financetime == 0)
local veh = GetVehiclePedIsIn(1001)
check('the server spawned it with the buyer inside and the plate set', veh ~= 0 and ents[veh].plate == plate and ents[veh].model == 'sultan')
check('keys come from the server, for that plate', keys[1] and keys[1][plate])
check('the client is told which vehicle to fuel', sentTo(1, 'vanta-vehicleshop:client:Delivered') ~= nil)
local purchased = false
for _, e in ipairs(events) do if e.name == 'qb-vehicleshop:server:onVehiclePurchased' and e.args[3] == plate then purchased = true end end
check('qb\'s onVehiclePurchased event still fires', purchased)

r = call(1, 'Buy', 'pdm', 'sultan')
check('buying again straight away is rate limited', r.error == 'too_fast')
tick()
A.PlayerData.money.cash, A.PlayerData.money.bank = 0, 100
local before = count(rows)
r = call(1, 'Buy', 'pdm', 'sultan')
check('not enough money: nothing is written (qb wrote the row first)', r.error == 'notenoughmoney' and count(rows) == before)

tick()
A.PlayerData.money.bank = 50000
failInsert = true
r = call(1, 'Buy', 'pdm', 'sultan')
failInsert = false
check('if the row can\'t be written the money is given back', r.error == 'failed' and A.PlayerData.money.bank == 50000 and count(rows) == before)

tick()
ents[veh].driver = nil -- the first car is still parked on the spawn point
r = call(1, 'Buy', 'pdm', 'sultan')
check('with the spawn point taken, the car goes to the garage (state 1)', r.ok and rows[r.plate].state == 1 and A.PlayerData.money.bank == 38000)
check('and the buyer is told where', noted(1, Lang:t('success.delivered_garage', { plate = r.plate, garage = 'pillboxgarage' })))
DeleteEntity(veh)

-- requests that arrive together can't both pass the money check
local inner
Shop.Locked(1, function() tick() inner = call(1, 'Buy', 'pdm', 'sultan') return {} end)
check('a second purchase while the first is still running is refused', inner.error == 'busy')

-- ══ Financing ══════════════════════════════════════════════════════════════
local B = join(2, PDM, { cash = 0, bank = 500000 })
local function fin(down, payments) tick() return call(2, 'Finance', 'pdm', 'ardent', down, payments) end
check('down payment under the minimum is refused', fin(100, 12).error == 'downtoosmall')
check('0 payments are refused (qb divided by zero)', fin(115000, 0).error == 'payments_invalid')
check('negative payments are refused (qb made the payment negative)', fin(115000, -5).error == 'payments_invalid')
check('fractional payments are refused', fin(115000, 1.5).error == 'amount_invalid')
check('more than the maximum is refused', fin(115000, Config.MaximumPayments + 1).error == 'payments_invalid')
check('a down payment of the full price or more is refused', fin(1150000, 12).error == 'notworth')
check('a down payment that isn\'t a number is refused', fin(0 / 0, 12).error == 'amount_invalid' and fin('lots', 12).error == 'amount_invalid')
check('nothing was charged for refused terms', B.PlayerData.money.bank == 500000 and count(rows) == before + 1)
r = fin(115000, 10)
local fplate = r.plate
local frow = rows[fplate]
check('financing takes only the down payment', r.ok and B.PlayerData.money.bank == 500000 - 115000, r.error)
check('the balance and payments are worked out on the server', frow.balance == 1035000 and frow.paymentsleft == 10 and frow.paymentamount == 103500)
check('the first payment is due after the interval', frow.financetime == Config.PaymentInterval * 60)

-- paying at the desk
tick()
r = call(2, 'Pay', fplate, 103500)
check('payments are made at a finance desk', r.error == 'not_at_desk')
moveTo(2, PDM_DESK)
tick()
r = call(2, 'Pay', fplate, 100)
check('less than the scheduled payment is refused', r.error == 'min_payment')
tick()
r = call(2, 'Pay', fplate, 2000000)
check('more than the balance is refused', r.error == 'overpaid')
tick()
r = call(2, 'Pay', fplate, 103500.5)
check('fractions are refused', r.error == 'amount_invalid')
tick()
r = call(2, 'Pay', plate, 5000)
check('you can\'t pay on someone else\'s vehicle', r.error == 'notown')
tick()
frow.financetime = 30
r = call(2, 'Pay', fplate, 103500)
check('a payment lowers the balance and the count', r.ok and frow.balance == 931500 and frow.paymentsleft == 9 and frow.paymentamount == 103500)
check('and resets the time to the next one', frow.financetime == Config.PaymentInterval * 60 and B.PlayerData.money.bank == 385000 - 103500)
tick()
frow.balance, frow.paymentsleft, frow.paymentamount = 5000, 1, 5000
r = call(2, 'Pay', fplate, 5000)
check('the last payment can be exactly the balance (qb called it overpaid)', r.ok and frow.balance == 0 and frow.paymentsleft == 0 and frow.financetime == 0)
tick()
r = call(2, 'Pay', fplate, 5000)
check('a paid-off vehicle takes no more payments', r.error == 'alreadypaid')
frow.balance, frow.paymentsleft, frow.paymentamount, frow.financetime = 40000, 4, 10000, 500
tick()
local bank = B.PlayerData.money.bank
r = call(2, 'PayOff', fplate)
check('paying off takes the whole balance', r.ok and frow.balance == 0 and B.PlayerData.money.bank == bank - 40000)

check('the client no longer runs the finance clock (qb\'s addPlayer/removePlayer/checkFinance)',
    net['qb-vehicleshop:server:addPlayer'] == nil and net['qb-vehicleshop:server:removePlayer'] == nil and net['qb-vehicleshop:server:checkFinance'] == nil)
check('nor the old payment events', net['qb-vehicleshop:server:financePayment'] == nil and net['qb-vehicleshop:server:financePaymentFull'] == nil)

-- the schedule
local function financed(p, cid, balance, time, payment)
    rows[p] = { plate = p, citizenid = cid, license = 'license:' .. cid, vehicle = 'sultan', balance = balance, paymentamount = payment or 1000, paymentsleft = 5, financetime = time, state = 1 }
    return rows[p]
end
local onlineRow = financed('ON1', 'C2', 5000, 5)
local offlineRow = financed('OFF1', 'C99', 5000, 5)
Shop.FinanceTick(1)
check('play time: an online owner\'s clock runs', onlineRow.financetime == 4)
check('an offline owner\'s does not', offlineRow.financetime == 5)
onlineRow.financetime = 1
B.PlayerData.money.bank, B.PlayerData.money.cash = 1500, 0
Shop.FinanceTick(1)
check('a due payment is taken by the server (online)', onlineRow.balance == 4000 and B.PlayerData.money.bank == 500 and onlineRow.financetime == Config.PaymentInterval * 60)

Config.FinanceClock = 'realtime'
offlineRow.financetime = 1
offline.C99 = newPlayer(nil, 'C99', nil, 0, 3000)
Shop.FinanceTick(1)
check('real time: an offline owner\'s payment is taken from their bank and saved', offlineRow.balance == 4000 and offline.C99.PlayerData.money.bank == 2000 and offline.C99.saved == 1)
Config.FinanceClock = 'playtime'

-- missing payments
local poorRow = financed('POOR1', 'C2', 9000, 0, 3000)
B.PlayerData.money.bank, B.PlayerData.money.cash = 0, 0
nextEnt = nextEnt + 1
ents[nextEnt] = { type = 2, plate = 'POOR1', coords = PDM }
local poorVeh = nextEnt
keys[2] = keys[2] or {}
keys[2].POOR1 = true
Shop.FinanceTick(1)
check('an unpaid payment starts counting overdue', poorRow.financetime == -1 and rows.POOR1 ~= nil)
check('the owner is warned', lastNote(2) == Lang:t('general.payment_missed', { plate = 'POOR1', time = Config.PaymentWarning }))
for _ = 1, Config.PaymentWarning - 1 do Shop.FinanceTick(1) end
check('still theirs until the warning time is up', rows.POOR1 ~= nil and poorRow.financetime == -Config.PaymentWarning)
Shop.FinanceTick(1)
check('then it is repossessed', rows.POOR1 == nil)
check('the car is taken off the map and the keys taken back', ents[poorVeh] == nil and not keys[2].POOR1)
check('and the owner told', lastNote(2) == Lang:t('error.repossessed', { plate = 'POOR1' }))
local late = financed('LATE1', 'C2', 9000, -3, 3000)
B.PlayerData.money.bank = 3000
Shop.FinanceTick(1)
check('an overdue payment is still collected once there is money', late.balance == 6000 and late.financetime == Config.PaymentInterval * 60)
rows.ON1, rows.OFF1, rows.LATE1 = nil, nil, nil

-- ══ Test drives ════════════════════════════════════════════════════════════
local C = join(3, FAR, { cash = 0 })
tick()
r = call(3, 'TestDrive', 'pdm', 'sultan')
check('no test drive from outside the shop', r.error == 'not_in_shop')
moveTo(3, PDM)
tick()
r = call(3, 'TestDrive', 'pdm', 'police')
check('no test drive of a vehicle the shop doesn\'t sell', r.error == 'not_sold_here')
tick()
r = call(3, 'TestDrive', 'luxury', 'adder')
check('a dealership\'s test drives come from a dealer', r.error == 'dealer_only')
tick()
r = call(3, 'TestDrive', 'pdm', 'sultan')
local d = Shop.Drives[3]
check('a test drive spawns on the server', r.ok and d and ents[d.veh] and ents[d.veh].model == 'sultan', r.error)
check('with a test plate and keys for that plate only', d.plate:match('^TEST%d%d%d%d$') and keys[3][d.plate] and count(keys[3]) == 1)
check('marked as a test vehicle', states[d.veh].vantaTestDrive == true)
check('the client gets the timer', sentTo(3, 'vanta-vehicleshop:client:TestDrive').args[2] == 30)
tick()
r = call(3, 'TestDrive', 'pdm', 'blista')
check('one test drive at a time', r.error == 'testdrive_alreadyin' and count(keys[3]) == 1)
local tveh = d.veh
SetEntityCoords(1003, 900, 900, 30)
Shop.TickTestDrives()
check('still running inside the time', Shop.Drives[3] ~= nil)
now = d.endsAt
Shop.TickTestDrives()
check('when the time is up the server deletes the vehicle', Shop.Drives[3] == nil and ents[tveh] == nil)
check('takes the keys back and returns the player', not keys[3][d.plate] and #(GetEntityCoords(1003) - PDM) < 0.01)
check('and the client hides the timer', sentTo(3, 'vanta-vehicleshop:client:TestDriveEnded') ~= nil)

tick()
call(3, 'TestDrive', 'pdm', 'sultan')
d = Shop.Drives[3]
ents[d.veh].driver = nil
Shop.TickTestDrives()
tick((Config.TestDriveLeaveGrace - 1) * 1000)
Shop.TickTestDrives()
check('getting out briefly is fine', Shop.Drives[3] ~= nil)
tick(2000)
Shop.TickTestDrives()
check('staying out of it ends the test drive', Shop.Drives[3] == nil and ents[d.veh] == nil)

tick()
call(3, 'TestDrive', 'pdm', 'sultan')
d = Shop.Drives[3]
ents[d.veh].coords = vector3(800, 800, 30)
from(3, 'vanta-vehicleshop:server:ReturnTestDrive')
check('it can\'t be handed back far from the shop (a free teleport)', Shop.Drives[3] ~= nil)
ents[d.veh].coords = vector3(-44.74, -1082.58, 26.68)
from(3, 'vanta-vehicleshop:server:ReturnTestDrive')
check('it can at the return spot', Shop.Drives[3] == nil and ents[d.veh] == nil)

tick()
call(3, 'TestDrive', 'pdm', 'sultan')
d = Shop.Drives[3]
leave(3)
check('leaving the server deletes the test vehicle', Shop.Drives[3] == nil and ents[d.veh] == nil)
check('qb\'s client-side spawn and delete events are gone', callbacks['qb-vehicleshop:server:spawnvehicle'] == nil and net['qb-vehicleshop:server:deleteVehicle'] == nil)

-- ══ Showroom ═══════════════════════════════════════════════════════════════
local E = join(5, FAR, { cash = 0 })
tick()
r = call(5, 'Display', 'pdm', 1, 'sultan')
check('display swaps need you in the shop (qb sent anyone\'s swap to everyone)', r.error == 'not_in_shop' and Shop.Showroom.pdm[1] == 'ardent')
moveTo(5, PDM)
tick()
r = call(5, 'Display', 'pdm', 1, 'police')
check('only models the shop sells go on display', r.error == 'not_sold_here')
tick()
r = call(5, 'Display', 'pdm', 99, 'sultan')
check('only real display spots', r.error == 'not_in_shop')
tick()
r = call(5, 'Display', 'pdm', 1, 'sultan')
check('a customer can change a free-use shop\'s display', r.ok and Shop.Showroom.pdm[1] == 'sultan' and sentTo(-1, 'vanta-vehicleshop:client:SetDisplay').args[3] == 'sultan')
check('qb\'s swapVehicle relay is gone', net['qb-vehicleshop:server:swapVehicle'] == nil)
for _, fn in ipairs(handlers['qb-vehicleshop:server:UpdateShowroomAfterDeletion']) do fn('sultan', 'sports') end
check('a vehicle deleted from the shared list leaves the displays', Shop.Showroom.pdm[1] ~= 'sultan' and Shop.Showroom.pdm[1] ~= nil)
local cat = call(5, 'Catalog', 'pdm')
check('the catalog only lists what the shop sells, with server prices', #cat.vehicles == 3 and cat.vehicles[1].price ~= nil and not cat.dealer)

-- ══ Dealers ════════════════════════════════════════════════════════════════
local dealerJob = { name = 'cardealer', onduty = true, grade = { level = 1 } }
local D = join(6, LUX, { cash = 0, bank = 0, job = dealerJob })
local Cu = join(7, vector3(LUX.x + 1, LUX.y, LUX.z), { cash = 0, bank = 300000 })
local Rando = join(8, vector3(LUX.x, LUX.y + 1, LUX.z), { cash = 0, bank = 1000 })

tick()
r = call(8, 'Offer', 'luxury', 'sale', 'adder', 7)
check('only the dealership\'s staff can sell (qb let any player)', r.error == 'not_dealer' and Shop.Offers[7] == nil)
tick()
r = call(5, 'Display', 'luxury', 1, 'adder')
check('a dealership\'s displays are changed by its staff', r.error == 'not_in_shop' or r.error == 'not_dealer')
dealerJob.onduty = false
tick()
r = call(6, 'Offer', 'luxury', 'sale', 'adder', 7)
check('dealers must be on duty', r.error == 'off_duty')
dealerJob.onduty = true
tick()
r = call(6, 'Offer', 'luxury', 'sale', 'adder', 6)
check('a dealer can\'t sell to themselves (for the commission)', r.error == 'self')
moveTo(7, vector3(LUX.x + 10, LUX.y, LUX.z))
tick()
r = call(6, 'Offer', 'luxury', 'sale', 'adder', 7)
check('the customer must be next to the dealer', r.error == 'playertoofar')
moveTo(7, vector3(LUX.x + 1, LUX.y, LUX.z))
tick()
r = call(6, 'Offer', 'luxury', 'sale', 'sultan', 7)
check('the dealer can only sell the shop\'s models', r.error == 'not_sold_here')
tick()
r = call(6, 'Offer', 'luxury', 'sale', 'adder', 7)
check('a valid offer goes to the customer', r.ok and sentTo(7, 'vanta-vehicleshop:client:Offer').args[1].price == 280000)
check('nothing is charged before they accept (qb took their money straight away)', Cu.PlayerData.money.bank == 300000 and count(rowsWhere(function(x) return x.citizenid == 'C7' end)) == 0)
tick()
r = call(6, 'Offer', 'luxury', 'testdrive', 'adder', 7)
check('one offer at a time per customer', r.error == 'offer_pending')
r = call(7, 'Answer', true)
local sold = rowsWhere(function(x) return x.citizenid == 'C7' end)[1]
check('accepting pays the server price and registers the car to the customer', r.ok and Cu.PlayerData.money.bank == 20000 and sold and sold.vehicle == 'adder', r.error)
check('the dealer earns the configured commission', D.PlayerData.money.bank == 28000)
check('the dealership gets the rest; no money is made up (qb paid the full price on top)', society.cardealer == 252000)
check('the customer gets the keys', keys[7] and keys[7][sold.plate])

tick()
call(6, 'Offer', 'luxury', 'finance', 'adder', 8, 28000, 12)
moveTo(6, FAR)
r = call(8, 'Answer', true)
check('if the dealer walks off before the answer, nothing happens', r.error and Rando.PlayerData.money.bank == 1000)
moveTo(6, LUX)
tick()
call(6, 'Offer', 'luxury', 'finance', 'adder', 8, 28000, 12)
moveTo(8, vector3(LUX.x + 30, LUX.y, LUX.z))
r = call(8, 'Answer', true)
check('nor if the customer walked off', r.error == 'playertoofar' and Rando.PlayerData.money.bank == 1000)
moveTo(8, vector3(LUX.x, LUX.y + 1, LUX.z))
tick()
Rando.PlayerData.money.bank = 30000
call(6, 'Offer', 'luxury', 'finance', 'adder', 8, 28000, 12)
r = call(8, 'Answer', true)
local frow8 = rowsWhere(function(x) return x.citizenid == 'C8' end)[1]
check('a financed sale takes the down payment', r.ok and Rando.PlayerData.money.bank == 2000 and frow8.balance == 252000 and frow8.paymentsleft == 12)
check('with the finance commission (qb used the cash rate)', D.PlayerData.money.bank == 28000 + 14000 and society.cardealer == 252000 + 14000)

tick()
call(6, 'Offer', 'luxury', 'sale', 'blista', 7)
r = call(7, 'Answer', false)
check('declining changes nothing', r.declined and Cu.PlayerData.money.bank == 20000 and lastNote(6) == Lang:t('error.offer_declined'))
tick()
call(6, 'Offer', 'luxury', 'sale', 'blista', 7)
tick(Config.OfferTimeout * 1000 + 1)
r = call(7, 'Answer', true)
check('an expired offer can\'t be accepted', r.error == 'offer_expired' and Cu.PlayerData.money.bank == 20000)
r = call(7, 'Answer', true)
check('nor accepted twice', r.error == 'no_offer')

tick()
call(6, 'Offer', 'luxury', 'testdrive', 'adder', 7)
r = call(7, 'Answer', true)
check('a dealer\'s test drive offer gives the customer a test drive', r.ok and Shop.Drives[7] ~= nil, r.error)
Shop.EndTestDrive(7, false)
tick()
r = call(6, 'Duty', 'luxury')
check('dealers clock out at the shop', r.ok and dealerJob.onduty == false)
r = call(8, 'Duty', 'luxury')
check('others can\'t', r.error == 'not_dealer')
dealerJob.onduty = true

-- ══ /transfervehicle ═══════════════════════════════════════════════════════
local seller = join(10, vector3(0, 0, 0), { cash = 0, bank = 0 })
local buyer = join(11, vector3(2, 0, 0), { cash = 5000, bank = 0 })
local stranger = join(12, vector3(200, 0, 0), { cash = 0, bank = 0 })
rows.SELL1 = { plate = 'SELL1', citizenid = 'C10', license = 'license:C10', vehicle = 'sultan', balance = 0, financetime = 0 }
nextEnt = nextEnt + 1
ents[nextEnt] = { type = 2, plate = 'SELL1 ', coords = vector3(0, 0, 0) }
local sveh = nextEnt
local function transfer(src, ...) tick() commands.transfervehicle.fn(src, { ... }) return lastNote(src) end
check('/transfervehicle is for everyone', commands.transfervehicle.perm == 'user')
check('you must be in the car', transfer(10, '11', '4000') == Lang:t('error.notinveh'))
ents[sveh].driver = 1010
check('the buyer must be close', transfer(10, '12', '4000') == Lang:t('error.playertoofar'))
check('negative prices are refused', transfer(10, '11', '-500') == Lang:t('error.amount_invalid'))
check('fractional prices are refused', transfer(10, '11', '10.5') == Lang:t('error.amount_invalid'))
check('not to yourself', transfer(10, '10', '1') == Lang:t('error.self'))
ents[sveh].driver = 1012
ents[sveh].coords = vector3(200, 0, 0)
moveTo(11, vector3(201, 0, 0))
check('you can\'t sell a car you don\'t own', transfer(12, '11', '4000') == Lang:t('error.notown'))
moveTo(11, vector3(2, 0, 0))
ents[sveh].driver = 1010
check('a valid offer is sent', transfer(10, '11', '4000') == Lang:t('success.offer_sent'))
check('the car and money don\'t move until the buyer accepts (qb sold without asking)', rows.SELL1.citizenid == 'C10' and buyer.PlayerData.money.cash == 5000)
r = call(11, 'Answer', true)
check('accepting moves the money and the car', r.ok and rows.SELL1.citizenid == 'C11' and rows.SELL1.license == 'license:C11' and buyer.PlayerData.money.cash == 1000 and seller.PlayerData.money.cash == 4000)
check('the keys change hands', keys[11].SELL1 and not (keys[10] and keys[10].SELL1))

ents[sveh].driver = 1011
transfer(11, '10', '500')
rows.SELL1.citizenid = 'SOMEONE' -- sold elsewhere in the meantime
seller.PlayerData.money.cash = 600
r = call(10, 'Answer', true)
check('if the seller no longer owns it, the buyer is refunded', r.error == 'notown' and seller.PlayerData.money.cash == 600)
rows.SELL1.citizenid = 'C11'
transfer(11, '10')
r = call(10, 'Answer', true)
check('a gift (no price) needs accepting too, then transfers', r.ok and rows.SELL1.citizenid == 'C10')
Config.PreventFinanceSelling = true
rows.SELL1.balance = 100
ents[sveh].driver = 1010
check('financed cars can be blocked from sale', transfer(10, '11', '1') == Lang:t('error.financed'))
Config.PreventFinanceSelling = false

-- ══ the client files at least load ══
for _, file in ipairs({ 'client/main.lua', 'config.lua', 'shared/zones.lua', 'locales/cs.lua', 'locales/de.lua', 'locales/es.lua', 'locales/fr.lua', 'locales/nl.lua', 'locales/pt-br.lua', 'locales/pt.lua', 'locales/ro.lua' }) do
    local f = assert(io.open(file, 'rb'))
    local ok, err = load(f:read('a'), '@' .. file)
    f:close()
    check(file .. ' is valid Lua', ok ~= nil, err)
end

-- ══ every text key exists ══
for _, file in ipairs({ 'server/main.lua', 'server/testdrive.lua', 'server/offers.lua', 'server/finance.lua', 'client/main.lua' }) do
    local f = assert(io.open(file, 'rb'))
    local src = f:read('a')
    f:close()
    for key in src:gmatch("Lang:t%('([%w_%.]+)'") do
        if key:sub(-1) ~= '.' then check('English has ' .. key, Lang:t(key) ~= key) end
    end
    for key in src:gmatch("fail%('([%w_]+)'") do check('English has error.' .. key, Lang:t('error.' .. key) ~= 'error.' .. key) end
    for key in src:gmatch("Shop%.Fail%('([%w_]+)'") do check('English has error.' .. key, Lang:t('error.' .. key) ~= 'error.' .. key) end
end

realPrint(('%d passed, %d failed'):format(passes, failures))
os.exit(failures == 0 and 0 or 1)
