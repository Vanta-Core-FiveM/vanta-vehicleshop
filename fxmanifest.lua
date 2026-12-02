fx_version 'cerulean'
game 'gta5'
lua54 'yes'
name 'vanta-vehicleshop'
author 'Vanta Core (based on qb-vehicleshop by Kakarot)'
description 'Vehicle shops for Vanta Core: showrooms, buying and financing, test drives, dealers and vehicle transfers, all checked by the server'
version '3.0.0'
repository 'https://github.com/Vanta-Core-FiveM/vanta-vehicleshop'

-- Resources that depend on qb-vehicleshop (or listen for its purchase event) keep working.
provide 'qb-vehicleshop'

shared_scripts {
    '@vanta-core/shared/locale.lua',
    'locales/en.lua',
    'locales/*.lua',
    'config.lua',
    'shared/zones.lua',
}

-- No PolyZone, qb-menu or qb-input: shared/zones.lua does the shop areas and the menus are in the page.
client_script 'client/main.lua'

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua', -- first: the Shop helpers the others use
    'server/testdrive.lua',
    'server/offers.lua',
    'server/finance.lua',
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/vanta.css',
    'html/shop.css',
    'html/app.js',
}

dependencies {
    'vanta-core',
    'oxmysql',
    'vanta-garages', -- creates player_vehicles
}
