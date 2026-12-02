-- Offers a player must accept: a dealer selling (cash or finance) or lending a test drive to a customer
-- in a managed shop, and /transfervehicle between players. Nothing changes hands until the other player
-- accepts, and everything is checked again at that moment (both still there and close, the dealer still
-- on duty, the seller still owning the car, the price from the server).

local Offers = {} -- [receiving src] = offer
Shop.Offers = Offers

local function pending(target)
    local o = Offers[target]
    return o and Shop.Now() < o.expires
end

--- What the receiving player's page shows.
local function describe(o)
    local v = Core.Shared.Vehicles[o.model] or {}
    local sender = Core.Functions.GetPlayer(o.from)
    return {
        kind = o.kind,
        vehicle = v.name or o.model,
        brand = v.brand or '',
        price = o.price,
        plate = o.plate,
        terms = o.terms,
        from = sender and Shop.Name(sender) or '?',
        seconds = Config.OfferTimeout,
    }
end

local function send(target, o)
    Offers[target] = o
    TriggerClientEvent('vanta-vehicleshop:client:Offer', target, describe(o))
end

-- ── Dealers (managed shops) ────────────────────────────────────────────────

--- kind: 'sale', 'finance' or 'testdrive'. The model must be sold at the dealer's shop; the price is the
--- server's; the customer must be next to the dealer.
function Shop.DealerOffer(src, shopName, kind, model, target, down, payments)
    local Dealer = Core.Functions.GetPlayer(src)
    if not Dealer then return Shop.Fail('failed') end
    if not Shop.RateLimit(src, 'offer', 3000) then return Shop.Fail('too_fast') end
    local shop = Config.Shops[shopName]
    if not shop or shop['Type'] ~= 'managed' then return Shop.Fail('not_dealer') end
    local ok, err = Shop.IsDealer(Dealer, shop)
    if not ok then return Shop.Fail(err) end
    if not Shop.InShop(src, shopName) then return Shop.Fail('not_in_shop') end
    if kind ~= 'sale' and kind ~= 'finance' and kind ~= 'testdrive' then return Shop.Fail('failed') end

    target = tonumber(target)
    if not target or not Core.Functions.GetPlayer(target) then return Shop.Fail('Invalid_ID') end
    if target == src then return Shop.Fail('self') end
    if Shop.Distance(src, target) > Config.SaleDistance then return Shop.Fail('playertoofar') end
    local info = Shop.Sells(shopName, model)
    if not info then return Shop.Fail('not_sold_here') end

    local terms
    if kind == 'finance' then
        local e, subs
        terms, e, subs = Shop.Terms(info.price, down, payments)
        if not terms then return Shop.Fail(e, subs) end
    end
    if pending(target) then return Shop.Fail('offer_pending') end

    send(target, {
        kind = kind, from = src, fromCid = Dealer.PlayerData.citizenid, shop = shopName, model = model,
        price = info.price, terms = terms, expires = Shop.Now() + Config.OfferTimeout * 1000,
    })
    return { ok = true }
end

local function completeDealerOffer(src, o)
    local Customer = Core.Functions.GetPlayer(src)
    local Dealer = Core.Functions.GetPlayer(o.from)
    local shop = Config.Shops[o.shop]
    if not Customer then return Shop.Fail('failed') end
    -- the dealer is still the same character, still on duty in the shop, and the customer next to them
    if not Dealer or Dealer.PlayerData.citizenid ~= o.fromCid then return Shop.Fail('offer_expired') end
    local ok, err = Shop.IsDealer(Dealer, shop)
    if not ok then return Shop.Fail(err) end
    if not Shop.InShop(o.from, o.shop) then return Shop.Fail('not_in_shop') end
    if Shop.Distance(src, o.from) > Config.SaleDistance then return Shop.Fail('playertoofar') end
    local info = Shop.Sells(o.shop, o.model)
    if not info or info.price ~= o.price then return Shop.Fail('offer_expired') end

    if o.kind == 'testdrive' then return Shop.StartTestDrive(src, o.shop, o.model) end

    local amount = o.terms and o.terms.down or o.price
    local paidWith = Shop.Charge(Customer, amount, 'vehicle-bought-in-showroom')
    if not paidWith then
        Shop.Notify(o.from, 'error.buyertoopoor', 'error')
        return Shop.Fail('notenoughmoney')
    end
    local plate = Shop.Deliver(src, Customer, o.shop, o.model, o.terms)
    if not plate then
        Shop.Refund(Customer, paidWith, amount, 'vehicle-purchase-refund')
        return Shop.Fail('failed')
    end

    -- The commission (server config) goes to the dealer, the rest of what the customer paid to the
    -- dealership's account. Nothing is paid out that the customer didn't pay in.
    local rate = o.terms and Config.FinanceCommission or Config.Commission
    local commission = math.min(amount, math.floor(o.price * rate + 0.5))
    if commission > 0 then
        Dealer.Functions.AddMoney('bank', commission, 'vehicle-sale-commission')
        Shop.Notify(o.from, 'success.earned_commission', 'success', { amount = commission })
    end
    local rest = amount - commission
    if rest > 0 and GetResourceState('vanta-banking') == 'started' then
        pcall(function() exports['vanta-banking']:AddMoney(shop['Job'], rest, 'Vehicle sale') end)
    end
    Shop.Notify(src, 'success.purchased', 'success')
    return { ok = true, plate = plate }
end

-- ── /transfervehicle ───────────────────────────────────────────────────────

--- The seller, sitting in their car, offers it to a player close by, as a gift or for a price.
function Shop.OfferTransfer(src, buyerArg, priceArg)
    local Seller = Core.Functions.GetPlayer(src)
    if not Seller then return Shop.Fail('failed') end
    if not Shop.RateLimit(src, 'transfer', 3000) then return Shop.Fail('too_fast') end
    local buyer = tonumber(buyerArg)
    if not buyer or buyer == 0 then return Shop.Fail('Invalid_ID') end
    if buyer == src then return Shop.Fail('self') end
    if not Core.Functions.GetPlayer(buyer) then return Shop.Fail('buyerinfo') end

    local price = 0
    if priceArg ~= nil and priceArg ~= '' then
        price = tonumber(priceArg)
        if not price or price ~= price or price < 0 or price ~= math.floor(price) or price > Config.MaxTransferPrice then
            return Shop.Fail('amount_invalid')
        end
    end

    local veh = GetVehiclePedIsIn(GetPlayerPed(src), false)
    if not veh or veh == 0 then return Shop.Fail('notinveh') end
    local plate = Shop.TrimPlate(GetVehicleNumberPlateText(veh))
    if not plate then return Shop.Fail('vehinfo') end
    local row = MySQL.single.await('SELECT citizenid, vehicle, balance FROM player_vehicles WHERE plate = ?', { plate })
    if not row or row.citizenid ~= Seller.PlayerData.citizenid then return Shop.Fail('notown') end
    if Config.PreventFinanceSelling and (row.balance or 0) > 0 then return Shop.Fail('financed') end
    if Shop.Distance(src, buyer) > Config.TransferDistance then return Shop.Fail('playertoofar') end
    if pending(buyer) then return Shop.Fail('offer_pending') end

    send(buyer, {
        kind = 'transfer', from = src, fromCid = Seller.PlayerData.citizenid, model = row.vehicle, plate = plate,
        price = price, balance = row.balance, expires = Shop.Now() + Config.OfferTimeout * 1000,
    })
    Shop.Notify(src, 'success.offer_sent', 'success')
    return { ok = true }
end

local function completeTransfer(src, o)
    local Buyer = Core.Functions.GetPlayer(src)
    local Seller = Core.Functions.GetPlayer(o.from)
    if not Buyer or not Seller or Seller.PlayerData.citizenid ~= o.fromCid then return Shop.Fail('offer_expired') end
    if Shop.Distance(src, o.from) > Config.TransferDistance then return Shop.Fail('playertoofar') end

    local paidWith = Shop.Charge(Buyer, o.price, 'transferred vehicle')
    if not paidWith then
        Shop.Notify(o.from, 'error.buyertoopoor', 'error')
        return Shop.Fail('notenoughmoney')
    end
    -- the ownership check and the change are one statement: the seller must still own it right now
    local changed = MySQL.update.await('UPDATE player_vehicles SET citizenid = ?, license = ? WHERE plate = ? AND citizenid = ?', {
        Buyer.PlayerData.citizenid, Buyer.PlayerData.license, o.plate, o.fromCid,
    })
    if not changed or changed < 1 then
        Shop.Refund(Buyer, paidWith, o.price, 'transferred vehicle refund')
        return Shop.Fail('notown')
    end
    if o.price > 0 then Seller.Functions.AddMoney(paidWith, o.price, 'transferred vehicle') end
    Shop.RemoveKeys(o.from, o.plate)
    Shop.GiveKeys(src, o.plate)
    if o.price > 0 then
        Shop.Notify(o.from, 'success.soldfor', 'success', { amount = o.price })
        Shop.Notify(src, 'success.boughtfor', 'success', { amount = o.price })
    else
        Shop.Notify(o.from, 'success.gifted', 'success')
        Shop.Notify(src, 'success.received_gift', 'success')
    end
    TriggerEvent('qb-log:server:CreateLog', 'vehicleshop', 'Vehicle transferred', 'blue',
        ('%s -> %s: %s for $%d'):format(o.fromCid, Buyer.PlayerData.citizenid, o.plate, o.price))
    return { ok = true, plate = o.plate }
end

-- ── Answering ──────────────────────────────────────────────────────────────

function Shop.Answer(src, accept)
    local o = Offers[src]
    Offers[src] = nil
    if not o then return Shop.Fail('no_offer') end
    if Shop.Now() > o.expires then return Shop.Fail('offer_expired') end
    if accept ~= true then
        Shop.Notify(o.from, 'error.offer_declined', 'error')
        return { ok = true, declined = true }
    end
    return Shop.Locked(src, function()
        if o.kind == 'transfer' then return completeTransfer(src, o) end
        return completeDealerOffer(src, o)
    end)
end

function Shop.DropOffers(src)
    Offers[src] = nil
    for target, o in pairs(Offers) do
        if o.from == src then Offers[target] = nil end
    end
end

Core.Functions.CreateCallback('vanta-vehicleshop:server:Offer', function(source, cb, shopName, kind, model, target, down, payments)
    cb(Shop.DealerOffer(source, shopName, kind, model, target, down, payments))
end)

Core.Functions.CreateCallback('vanta-vehicleshop:server:Answer', function(source, cb, accept)
    cb(Shop.Answer(source, accept == true))
end)

Core.Commands.Add('transfervehicle', Lang:t('general.command_transfervehicle'), {
    { name = 'ID', help = Lang:t('general.command_transfervehicle_help') },
    { name = 'amount', help = Lang:t('general.command_transfervehicle_amount') },
}, false, function(source, args)
    local result = Shop.OfferTransfer(source, args[1], args[2])
    if result.error then Shop.Notify(source, 'error.' .. result.error, 'error', result.subs) end
end, 'user')

-- Leaving ends a test drive (the vehicle is deleted) and drops offers to and from the player
function Shop.Dropped(src)
    Shop.EndTestDrive(src, false)
    Shop.DropOffers(src)
end
