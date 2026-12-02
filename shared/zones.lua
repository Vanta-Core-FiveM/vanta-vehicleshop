-- Shop areas, used on both sides: the client to show prompts, the server to check that a player really is
-- in the shop before anything is bought, sold or test driven. Replaces PolyZone.

ShopZones = {}

--- Whether (x, y) is inside a polygon of vector2 points (ray casting).
function ShopZones.InPolygon(x, y, shape)
    local inside = false
    local j = #shape
    for i = 1, #shape do
        local a, b = shape[i], shape[j]
        if (a.y > y) ~= (b.y > y) and x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x then
            inside = not inside
        end
        j = i
    end
    return inside
end

--- Whether a point is inside a shop's area. `margin` widens the height range (the server allows a little
--- slack for ped coords on stairs and ramps).
function ShopZones.InShop(shop, p, margin)
    local zone = shop and shop['Zone']
    if not zone or not p then return false end
    margin = margin or 0.0
    if zone['minZ'] and p.z < zone['minZ'] - margin then return false end
    if zone['maxZ'] and p.z > zone['maxZ'] + margin then return false end
    return ShopZones.InPolygon(p.x, p.y, zone['Shape'])
end

--- The name of the shop a point is in, or nil.
function ShopZones.ShopAt(p, margin)
    for name, shop in pairs(Config.Shops) do
        if ShopZones.InShop(shop, p, margin) then return name end
    end
end
