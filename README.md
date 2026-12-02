# vanta-vehicleshop

Vehicle shops for [Vanta Core](https://github.com/Vanta-Core-FiveM/vanta-core). Forked from qb-vehicleshop.

- **Showrooms:** display vehicles on the shop floor. Walk up to one (vanta-target, or `[E]`) to open the catalog: a
  Vanta UI page with categories, a make filter, search, prices, a finance calculator, test drive and buy buttons.
  "Put on display" swaps the closest display car for everyone.
- **Buying:** pay from cash, or the bank when cash isn't enough. The car is spawned at the shop with you in it and
  the keys in your pocket (or parked in the shop's garage if the spot is taken).
- **Financing:** a down payment (`Config.MinimumDown` % or more) and up to `Config.MaximumPayments` payments, one
  every `Config.PaymentInterval` hours. The server takes due payments from your bank (or cash) by itself, online or
  offline; pay early or pay off at a finance desk. A payment `Config.PaymentWarning` minutes overdue gets the car
  repossessed.
- **Test drives:** a timed drive of any car on sale (free-use shops), with a timer on screen. Hand it back at the
  return spot, or it's taken back when the time is up, when you leave it, or when you log off.
- **Dealerships** (`Type = 'managed'`, job `cardealer`): on-duty staff sell, finance or lend a test drive to the
  customer next to them. The customer accepts or declines on their screen; the dealer earns a commission and the
  rest goes to the dealership's account in vanta-banking. Staff clock in and out from the catalog.
- **`/transfervehicle [id] [price]`:** sell or gift the car you're sitting in to someone next to you. They accept
  or decline the offer first.

## Requirements

- [vanta-core](https://github.com/Vanta-Core-FiveM/vanta-core) and [oxmysql](https://github.com/overextended/oxmysql)
- [vanta-garages](https://github.com/Vanta-Core-FiveM/vanta-garages), which creates the `player_vehicles` table
- [vanta-vehiclekeys](https://github.com/Vanta-Core-FiveM/vanta-vehiclekeys) for keys,
  [vanta-banking](https://github.com/Vanta-Core-FiveM/vanta-banking) for the dealership's account, and
  [vanta-target](https://github.com/Vanta-Core-FiveM/vanta-target) (optional: `[E]` prompts without it)

## Installation

Put this folder in your `resources` directory and add, after `vanta-core` and `vanta-garages`:

```cfg
ensure vanta-vehicleshop
```

It also answers to the `qb-vehicleshop` name. There is no SQL to run: vanta-garages owns `player_vehicles`.
Settings are in `config.lua`; shops keep qb's layout, with a `Garage` per shop (the garage bought cars are
registered to). Which shop sells a vehicle, and its price, come from `shop` and `price` in vanta-core's
`shared/vehicles.lua`.

### For other resources

```lua
-- server: fires after every sale (also the old qb event, with the same arguments)
AddEventHandler('vanta-vehicleshop:server:VehiclePurchased', function(src, citizenid, model, plate, shop) end)
AddEventHandler('qb-vehicleshop:server:onVehiclePurchased', function(citizenid, model, plate) end)
AddEventHandler('vanta-vehicleshop:server:Repossessed', function(citizenid, plate, model) end)

-- server-side only: replace a deleted model on the displays
TriggerEvent('vanta-vehicleshop:server:UpdateShowroomAfterDeletion', model, category)
```

Test drive vehicles carry the entity state bag `vantaTestDrive = true` and a `TEST####` plate.

## Security

Clients only ask; the server decides.

- **Buying:** the shop must be the one you stand in (the server checks your position against the shop floor),
  the model must be one that shop sells, the price is vanta-core's, the money is taken before the row is written
  (and given back if the write fails), and the plate is made on the server and checked unused. One purchase at a
  time per player, rate limited.
- **Financing:** the down payment and number of payments are checked against the config; the balance and each
  payment are worked out on the server. The payment clock and collection run on the server every minute.
- **Test drives:** spawned and deleted on the server, keys only for the test plate, one at a time.
- **Dealers:** job, duty and shop are checked; the customer must stand next to the dealer and accept; the
  commission comes from the config; everything is checked again when the customer accepts.
- **Transfers:** the seller must own the car (in the database), the buyer must be close and accept the price;
  the ownership change only applies if the seller still owns it at that moment.
- **Displays:** only models the shop sells, by someone in the shop (staff, at a dealership).

### Changes from qb-vehicleshop

- **Buy any vehicle from anywhere:** `buyShowroomVehicle` took the model from the client with no shop or
  distance check, so any vehicle in the shared list (including ones no shop sells) could be bought from anywhere.
- **Anyone could sell cars as a dealer:** `sellShowroomVehicle` and `sellfinanceVehicle` had no job or duty check.
  Anyone could "sell" a car to the player next to them and take their money without asking, or sell to
  themselves for a commission (a 10% discount on every car).
- **Free financed cars:** the client sent the events that started and stopped the payment clock
  (`addPlayer`, `removePlayer`) and checked for due payments (`checkFinance`). Blocking them meant payments never
  came due; sending them with someone else's citizen id ran down their clock and got their car repossessed.
- **Broken finance terms:** the number of payments wasn't checked: 0 divided by zero, a negative number made
  the payments negative, a fraction made them huge.
- **Selling your car to someone without asking:** `/transfervehicle id price` took the price from the nearby
  player's money and gave them the car with no confirmation.
- **Free car on a double click:** the row was written before the money was taken, and the money check could be
  passed twice by two requests sent together (the plate lookup in between let the second one in): paid
  in cash, the second car was free.
- **Anyone could force test drives:** `customTestDrive` had no job check and put any nearby player into a test
  drive of any model.
- **Anyone could change every client's showroom:** `swapVehicle` relayed whatever the client sent to everyone
  (any model, any shop, broken data that errored on every client).
- **Money out of nothing at dealerships:** the dealership got the full price on top of the dealer's commission,
  and on financed sales the full price although only the down payment was paid. Financed sales also paid the cash
  commission (`FinanceCommission` was unused).
- `deleteVehicle` let a client delete any vehicle it controlled.
- Bugs fixed: test drives didn't work (the spawn callback's ownership check refused the `TESTDRIVE` plate);
  buying with exactly the price in cash failed; the last finance payment was refused as "overpaid"; boats and
  aircraft were registered to a car garage;
  `/transfervehicle` errored on a plate not in the database.
- Replaced: PolyZone (shop floors are checked in `shared/zones.lua`, the same code on both sides), qb-menu and
  qb-input (the Vanta UI page), and the client-side test drive timer and vehicle spawns.

## Testing

```sh
lua tools/test_server.lua
node --check html/app.js
```

Runs the server code against fake natives, a fake Vanta Core and a fake `player_vehicles` table (220 checks: every
hole above, buying and plates, refunds, garage delivery, finance terms, desk payments, the payment schedule online
and offline, overdue warnings and repossession, test drives and their end conditions, displays, dealer offers and
commissions, transfers, and that every text key exists and the client files load). Open `html/index.html` in a
browser for a preview with sample data (`?dealer`, `?offer`, `?finance`, `?testdrive`).

## Credits

Based on qb-vehicleshop by Kakarot and the QBCore Framework team; their history is kept in this repository's git log.

## License

GPL-3.0, like qb-vehicleshop (see LICENSE).
