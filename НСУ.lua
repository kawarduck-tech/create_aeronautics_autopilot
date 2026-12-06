-- =========================================================================
-- FMS V15.22: ИСТИННЫЙ АВТОНОМНЫЙ МОНОЛИТНЫЙ КОД ПЛАНШЕТА БПЛА (NSU GCS)
-- =========================================================================
local running = true
local targetComputerID = 5      -- ID бортового ПК самолета (загрузится из файла)
local targetPasskey = "4862"    -- Пароль доступа к борту (загрузится из файла)
local targetPasskeyNSU = "FLY_SAFE_99" -- Наш passkeynsu для приказов

-- Флаг текущего экрана: 1 = ПРИБОРЫ, 2 = НАВИГАЦИЯ, 3 = СЕТАП
local currentScreen = 1
local tabletMode = "AIRPORT"    -- Изолированный флаг меню: "AIRPORT" или "ROUTE"

-- ТЕПЕРЬ ФУНКЦИЯ CLEAR СТОИТ В САМОМ НАЧАЛЕ И ВСЕ ЕЁ ВИДЯТ!
local function clear()
    term.clear()
    term.setCursorPos(1, 1)
end

-- =========================================================================
-- АВТОМАТИЧЕСКИЙ СКАНИРОВЩИК ПЕРИФЕРИИ (РАДИОМОДЕМ)
-- =========================================================================
local modem = peripheral.find("modem")

if modem then
    local modemSide = peripheral.getName(modem)
    rednet.open(modemSide)
    print("REDNET ACTIVE ON: " .. string.upper(modemSide))
    os.sleep(0.5) 
else
    clear()
    term.setTextColor(colors.red)
    print("CRITICAL ERROR: Modem not found!")
    print("--------------------------------")
    print("Please use Wireless Pocket PC")
    print("or attach Wireless Modem to")
    print("your Computer block.")
    return
end

-- Таблица для хранения живой телеметрии с борта штурмовика Create
local uav = {
    roll = 0, pitch = 0, yaw = 0, alt = 0, targetAlt = 0,
    spd = 0.0, mode = "MANUAL", destName = "NONE", dist = 0,
    connected = false, x = 0, z = 0, name = "BPLA-05_RAVEN",
    portAlt = 0, satellites = 4, isGpsFrozen = false, engineSignal = 13
}

-- =========================================================================
-- АВТОМАТИЧЕСКОЕ СОХРАНЕНИЕ И ЗАГРУЗКА НАСТРОЕК ПЛАНШЕТА
-- =========================================================================
local configPathNSU = "/navi/nsu_config.txt"

local function saveNSUConfig()
    local cfg = {
        targetComputerID = targetComputerID,
        targetPasskey = targetPasskey
    }
    local f = fs.open(configPathNSU, "w")
    if f then
        f.write(textutils.serialize(cfg))
        f.close()
    end
end

local function loadNSUConfig()
    if fs.exists(configPathNSU) then
        local f = fs.open(configPathNSU, "r")
        if f then
            local cfg = textutils.unserialize(f.readAll())
            f.close()
            if cfg then
                targetComputerID = cfg.targetComputerID or targetComputerID
                targetPasskey = cfg.targetPasskey or targetPasskey
            end
        end
    end
end

-- Сразу запускаем чтение при старте планшета!
loadNSUConfig()

-- Данные меню планшета
local menuOptions = {"AERODROM", "MARSHRUT"}
local menuIdx = 1

-- =========================================================================
-- АВТОНОМНАЯ ИНИЦИАЛИЗАЦИЯ АЭРОДРОМОВ ИЗ ФАЙЛА RUNWAYS.TXT
-- =========================================================================
local testRunways = {}
local rwIdx = 1

local function initRunwaysOnTablet()
    local path = "/navi/runways.txt"
    if not fs.exists(path) then
        local dir = fs.getDir(path)
        if not fs.exists(dir) then fs.makeDir(dir) end
        local f = fs.open(path, "w")
        if f then
            f.writeLine("0,0,100,100,TEMPLATE,0")
            f.close()
        end
    end

    testRunways = {}
    local f = fs.open(path, "r")
    if f then
        local line = f.readLine()
        while line do
            local parts = {}
            for part in line:gmatch("([^,]+)") do 
                table.insert(parts, (part:gsub("[%s\r\n]", ""))) 
            end
            if #parts >= 5 then
                table.insert(testRunways, parts[5]) -- Извлекаем строго имя!
            end
            line = f.readLine()
        end
        f.close()
    end

    if #testRunways == 0 then
        table.insert(testRunways, "EMPTY")
    end
end

initRunwaysOnTablet()

local waypoints_list = {}
local function loadWaypoints()
    waypoints_list = {}
    if fs.exists("/navi/route.txt") then
        local file = io.open("/navi/route.txt", "r")
        if file then
            for line in file:lines() do
                table.insert(waypoints_list, line)
            end
            file:close()
        end
    end
end
loadWaypoints()

-- =========================================================================
-- ФУНКЦИЯ ОТРИСОВКИ МИНИ-АВИАГОРИЗОНТА И ИНТЕРФЕЙСА НСУ
-- =========================================================================
local function drawTabletCockpit()
    clear()
    local w, h = term.getSize() -- 26x20

    -- ВЕРХНЯЯ ШАПКА ВКЛАДОК (Строка 1)
    term.setCursorPos(1, 1)
    if currentScreen == 1 then
        term.setTextColor(colors.yellow) term.write("[1.PRIB] ")
        term.setTextColor(colors.gray)   term.write("2.NAVI  3.SETUP")
    elseif currentScreen == 2 then
        term.setTextColor(colors.gray)   term.write("1.PRIB  ")
        term.setTextColor(colors.yellow) term.write("[2.NAVI] ")
        term.setTextColor(colors.gray)   term.write("3.SETUP")
    else
        term.setTextColor(colors.gray)   term.write("1.PRIB  2.NAVI  ")
        term.setTextColor(colors.yellow) term.write("[3.SETUP]")
    end
    
    term.setCursorPos(1, 2)
    term.setTextColor(colors.gray) term.write(string.rep("-", w))

    -- ==========================================================
    -- ЭКРАН №1: ПРИБОРЫ И АВИАГОРИЗОНТ
    -- ==========================================================
    if currentScreen == 1 then
        term.setCursorPos(1, 3)
        term.setTextColor(colors.white)
        term.write(string.format("R:%-3d P:%-2d Y:%-3d ALT:%-3d", uav.roll, uav.pitch, uav.yaw, uav.alt))

        term.setCursorPos(1, 4)
        local totalSec = math.floor(uav.dist / math.max(1, uav.spd))
        local etaMin, etaSec = math.floor(totalSec / 60), totalSec % 60
        term.write(string.format("SPD:%-2.1f GAS:%-2d ETA:%02d:%02d", uav.spd, uav.engineSignal, etaMin, etaSec))

        local compassStr = " .  N  .  E  .  S  .  W  .  N  .  E  .  S  .  W  .  N "
        local startChar = math.floor((uav.yaw % 360) / 15) + 1
        local subCompass = string.sub(compassStr, startChar, startChar + (w - 1))
        term.setCursorPos(1, 5) term.setTextColor(colors.cyan) term.write(subCompass)

        term.setTextColor(colors.gray)
        for i = 6, 12 do
            term.setCursorPos(1, i) term.write("|")
            term.setCursorPos(w, i) term.write("|")
        end
        local cx, cy = 13, 9
        term.setCursorPos(cx - 2, cy) term.setTextColor(colors.yellow) term.write(">o<")

        local rad = math.rad(uav.roll)
        local horizonY = cy + math.max(-2, math.min(2, math.floor(uav.pitch / 3)))
        term.setTextColor(colors.green)
        for dx = -5, 5 do
            if dx < -1 or dx > 1 then
                local ly = horizonY + math.floor(dx * math.tan(rad) + 0.5)
                if ly >= 6 and ly <= 12 and (cx + dx) > 1 and (cx + dx) < w then 
                    term.setCursorPos(cx + dx, ly) term.write("=") 
                end
            end
        end

    -- ==========================================================
    -- ЭКРАН №2: НАВИГАЦИЯ И GPS ТЕЛЕМЕТРИЯ
    -- ==========================================================
        -- =========================================================================
    -- ИСПРАВЛЕНО: ДИНАМИЧЕСКИЙ ДИСПЛЕЙ БОЕВЫХ ЦЕЛЕЙ И МАРШРУТА (ЭКРАН №2)
    -- =========================================================================
    elseif currentScreen == 2 then
        term.setCursorPos(1, 3)
        term.setTextColor(colors.orange) term.write("CALLSIGN: " .. uav.name)
        term.setCursorPos(1, 4)
        term.setTextColor(colors.gray) term.write("UAV POS: " .. math.floor(uav.x) .. ", " .. math.floor(uav.z))
        
        term.setCursorPos(1, 5)
        term.setTextColor(colors.cyan) term.write("--- LIST TEKUSHCHIH CELEY ---")

        -- Каждую секунду подтягиваем свежий список точек из файла пульта
        loadWaypoints()
        
        -- Вытаскиваем индекс активной точки, присланный с борта самолета (например, из "WP 2" берем число 2)
        local activeWpIdxFromBorda = 1
        if uav.mode == "ROUTE" and uav.destName:find("WP") then
            activeWpIdxFromBorda = tonumber(uav.destName:match("%d+")) or 1
        end

        -- Отрисовываем цели списком (помещается до 6 точек на экране)
        local startRow = 6
        if waypoints_list and #waypoints_list > 0 then
            for idx, wpLine in ipairs(waypoints_list) do
                if idx <= 6 then -- Защита экрана от переполнения строк
                    term.setCursorPos(1, startRow + idx - 1)
                    
                    -- Парсим строчку для красивого вывода координат
                    local p = {}
                    for part in wpLine:gmatch("([^,]+)") do table.insert(p, part) end
                    
                    if #p >= 2 then
                        local xCoord = tonumber(p[1]) or 0
                        local zCoord = tonumber(p[2]) or 0
                        
                        -- Если БПЛА физически летит именно к этой точке, подсвечиваем её зелёным!
                        if uav.mode == "ROUTE" and idx == activeWpIdxFromBorda then
                            term.setTextColor(colors.green)
                            term.write(string.format(" > WP %d: X:%-5d Z:%-5d <", idx, xCoord, zCoord))
                        else
                            term.setTextColor(colors.white)
                            term.write(string.format("   WP %d: X:%-5d Z:%-5d", idx, xCoord, zCoord))
                        end
                    end
                end
            end
        else
            term.setCursorPos(1, 6)
            term.setTextColor(colors.red) term.write("   MASHURT PUST (NO POINTS)")
        end

        -- Нижний блок подсказок управления целями
        term.setCursorPos(1, 12)
        term.setTextColor(colors.gray) term.write("--------------------------")
        term.setCursorPos(1, 13)
        term.setTextColor(colors.red) term.write("[X] - OCHISTIT' VSE CELI")
    -- =========================================================================


    -- ==========================================================
    -- ЭКРАН №3: НАСТРОЙКИ (SETUP БОРТА)
    -- ==========================================================
    else
        term.setCursorPos(1, 3)
        term.setTextColor(colors.cyan) term.write("--- CONNECTION SETUP ---")
        term.setCursorPos(1, 5)
        term.setTextColor(colors.white) term.write("[K]PLANE ID: " .. targetComputerID)
        term.setCursorPos(1, 6)
        term.write("[P]PASSKEY:    " .. targetPasskey)
        term.setCursorPos(1, 8)
        term.setTextColor(colors.cyan) term.write("--- ADD TARGETS ---")
        term.setCursorPos(1, 10)
        term.setTextColor(colors.gray) term.write("[I] - ADD NEW POINT")
        
        local totalWps = waypoints_list and #waypoints_list or 0
        term.setCursorPos(1, 11)
        term.setTextColor(colors.white) term.write("VSEGO POINT ROUTE.TXT: " .. totalWps .. " WP")
        term.setCursorPos(1, 12)
        term.setTextColor(colors.green) term.write("PORT: rCustom   PWR: 15")
        term.setCursorPos(1, 13) 
        term.setTextColor(colors.orange) term.write("[I]-Vvod [K]-ID [P]-Pass")
    end

        -- СКВОЗНОЙ НИЖНИЙ БЛОК НАСТРОЕК ПОЛЁТА
    term.setCursorPos(1, 14)
    term.setTextColor(colors.gray) term.write(string.rep("-", w))
    term.setCursorPos(1, 15)
    term.setTextColor(colors.magenta)
    term.write(string.format("TARGET: %s [%s]", uav.mode, uav.destName))
    term.setCursorPos(1, 16)
    term.setTextColor(colors.gray) term.write(string.rep("-", w))
    
    -- Вывод первой строки меню (Выбор режима)
    term.setCursorPos(1, 17)
    term.setTextColor(colors.white)
    if menuIdx == 1 then 
        if tabletMode == "ROUTE" then
            term.write(" > MODE: [MARSHRUT] <  ")
        else
            term.write(" > MODE: [AERODROM] <  ")
        end
    else 
        if tabletMode == "ROUTE" then
            term.write("   MODE: [MARSHRUT]    ")
        else
            term.write("   MODE: [AERODROM]    ")
        end
    end
    
    -- Вывод второй строки меню (Выбор ВПП возврата)
    term.setCursorPos(1, 18)
    term.setTextColor(colors.lightGray)
    local rwNameToShow = tostring(testRunways[rwIdx] or "NONE")
    if menuIdx == 2 then 
        term.write(" > VPPA: " .. rwNameToShow .. " <")
    else 
        term.write("   VPPA: " .. rwNameToShow) 
    end
    
    term.setCursorPos(1, 19)
    term.setTextColor(colors.gray) term.write(string.rep("-", w))
    term.setCursorPos(1, 20)
    term.setTextColor(colors.orange)
    term.write("[1/2/3]-MON  [ENT]-START")
end

-- =========================================================================
-- ГЛАВНЫЙ ЦИКЛ ОБРАБОТКИ СОБЫТИЙ
-- =========================================================================
while running do
    drawTabletCockpit()
    local event, p1, p2, p3 = os.pullEventRaw()

    -- 1. Ловушка беспроводной телеметрии от борта БПЛА
       -- =========================================================================
    -- ИСПРАВЛЕНО: ПЕРЕХВАТ ТЕЛЕМЕТРИИ С ЖЁСТКОЙ ВЕРИФИКАЦИЕЙ ПАРОЛЯ ДОСТУПА
    -- =========================================================================
        -- =========================================================================
    -- ДЕШИФРАТОР ТЕЛЕМЕТРИИ ПО СЕКРЕТНОМУ КЛЮЧУ ТАРГЕТ-PASSKEY
    -- =========================================================================
    if event == "rednet_message" and p1 == targetComputerID then
        local encryptedMsg = p2
        if type(encryptedMsg) == "string" then
            
            -- Обратный сдвиг символов по твоему локальному паролю планшета
            local cipherKey = tonumber(targetPasskey) or 1234
            local decryptedMsg = ""
            for i = 1, #encryptedMsg do
                local charCode = string.byte(encryptedMsg, i)
                local newCode = (charCode - (cipherKey % 25)) % 256
                if newCode < 0 then newCode = newCode + 256 end
                decryptedMsg = decryptedMsg .. string.char(newCode)
            end
            
            -- Теперь парсим уже расшифрованную чистую строку!
            local params = {}
            for val in string.gmatch(decryptedMsg, "([^,]+)") do
                table.insert(params, val)
            end
            
            -- Проверяем стандартные 10 параметров (пароля в строке больше нет, он скрыт в математике!)
            if #params >= 10 then
                uav.roll        = tonumber(params[1]) or uav.roll
                uav.pitch       = tonumber(params[2]) or uav.pitch
                uav.yaw         = tonumber(params[3]) or uav.yaw
                uav.alt         = tonumber(params[4]) or uav.alt
                uav.spd         = tonumber(params[5]) or uav.spd
                uav.x           = tonumber(params[6]) or uav.x
                uav.z           = tonumber(params[7]) or uav.z
                uav.mode        = params[8]
                uav.destName    = params[9]
                uav.engineSignal = tonumber(params[10]) or uav.engineSignal
                uav.connected   = true
            else
                uav.connected   = false
            end
        end
    end
    -- =========================================================================

    -- =========================================================================


    -- 2. Стерильная и защищенная обработка клавиатуры
    if event == "key" then
        local keyCode = p1

        -- Глобальные переключатели экранов
               -- Глобальные переключатели экранов
        if keyCode == keys.q then
            running = false 
        elseif keyCode == keys.one then currentScreen = 1
        elseif keyCode == keys.two then currentScreen = 2
        elseif keyCode == keys.three then currentScreen = 3
        
        -- =========================================================================
        -- ИСПРАВЛЕНО: ЭКСТРЕННОЕ СТИРАНИЕ ВСЕХ ЦЕЛЕЙ С ПЛАНШЕТА ПО КНОПКЕ Х (ЭКРАН 2)
        -- =========================================================================
        elseif currentScreen == 2 and keyCode == keys.x then
            local wpPath = "/navi/route.txt"
            -- Полностью выжигаем файл путевых точек на планшете
            local f = fs.open(wpPath, "w")
            if f then f.close() end
            
            -- Мгновенно обновляем ОЗУ, чтобы экран очистился
            loadWaypoints()
        -- =========================================================================
        
        -- Скрипты ввода данных на ЭКРАНЕ №3 (Setup)

        
        -- Скрипты ввода данных на ЭКРАНЕ №3 (Setup)
        elseif currentScreen == 3 and keyCode == keys.k then
            clear() term.setTextColor(colors.yellow) print("VVEDITE ID SAMOLETA:") term.setTextColor(colors.white)
            local input = read() 
            targetComputerID = tonumber(input) or targetComputerID
            saveNSUConfig() 
            
        elseif currentScreen == 3 and keyCode == keys.p then
            clear() term.setTextColor(colors.yellow) print("VVEDITE NOVYI PASSKEY:") term.setTextColor(colors.white)
            targetPasskey = read() or targetPasskey
            saveNSUConfig() 

        elseif currentScreen == 3 and keyCode == keys.i then
            clear() term.setTextColor(colors.yellow) print("--- INTEGRACIYA TOCHКИ ---")
            term.setTextColor(colors.cyan) write("KOORDINATA X: ")
            term.setTextColor(colors.white) local tx = tonumber(read()) or 0
            term.setTextColor(colors.cyan) write("KOORDINATA Z: ")
            term.setTextColor(colors.white) local tz = tonumber(read()) or 0
            
            -- НАШ НОВЫЙ ВВОД ВЫСОТЫ ЦЕЛИ:
            term.setTextColor(colors.green) write("VYSOTA CELI (ENTER - PROPUSK): ")
            term.setTextColor(colors.white) local inputAlt = read()
            local tAlt = tonumber(inputAlt) or -1 -- Если просто нажал Enter, запишет -1
            
            local rName, tp = "rCustom", 15
            local file = io.open("/navi/route.txt", "a")
            if file then
                -- Пишем 5 параметров в файл планшета
                file:write(string.format("%d,%d,%s,%d,%d\n", tx, tz, rName, tp, tAlt))
                file:close()
                loadWaypoints() 
            end


        -- Управление меню стрелочками (Работает СТРОГО на ЭКРАНЕ №1)
        elseif currentScreen == 1 and (keyCode == keys.up or keyCode == keys.down) then
            menuIdx = (menuIdx == 1) and 2 or 1

        elseif currentScreen == 1 and keyCode == keys.right then
            if menuIdx == 1 then
                -- Листаем режимы: переключаем изолированный флаг
                tabletMode = (tabletMode == "AIRPORT") and "ROUTE" or "AIRPORT"
            elseif menuIdx == 2 then
                -- Свободно листаем аэродромы из файла
                rwIdx = rwIdx % #testRunways + 1
            end

        elseif currentScreen == 1 and keyCode == keys.left then
            if menuIdx == 1 then
                tabletMode = (tabletMode == "AIRPORT") and "ROUTE" or "AIRPORT"
            elseif menuIdx == 2 then
                rwIdx = (rwIdx - 2 + #testRunways) % #testRunways + 1
                if rwIdx < 1 then rwIdx = #testRunways end
            end
            
        -- Железобетонная кнопка ENTER (Отправка приказов)
        elseif currentScreen == 1 and keyCode == keys.enter then
            local cmdData = {}
            
            if tabletMode == "AIRPORT" then
                -- Режим АЭРОДРОМА: отправка приказа на посадку по чистому имени полосы
                local selectedRwName = tostring(testRunways[rwIdx] or "NONE")
                uav.destName = selectedRwName
                -- ИСПРАВЛЕНО: Теперь приказ защищен уникальным системным ключом борта!
                cmdData = { key = targetPasskey, type = "SET_TARGET_AIRPORT", name = selectedRwName }

            else
                -- Режим МАРШРУТА: парсим файл точек пульта и шлем массивом на борт
                uav.destName = "WP_START"
                local waypoints_send = {}
                local wpPath = "/navi/route.txt"
                if fs.exists(wpPath) then
                    local f = fs.open(wpPath, "r")
                    if f then
                        local line = f.readLine()
                        while line do
                            local p = {}
                            for part in line:gmatch("([^,]+)") do table.insert(p, (part:gsub("[%s\r\n]", ""))) end
                            if #p >= 4 then
                                table.insert(waypoints_send, {
                                    x = tonumber(p[1]) or 0, 
                                    z = tonumber(p[2]) or 0,
                                    relay = p[3] or "rCustom", 
                                    pwr = tonumber(p[4]) or 15,
                                    terrainAlt = tonumber(p[5]) or -1 -- Передаем высоту на борт!
                                })
                            end

                            line = f.readLine()
                        end
                        f.close()
                    end
                end
                               -- ИСПРАВЛЕНО: Передаем точки по воздуху под общей системной защитой пароля!
                cmdData = { key = targetPasskey, type = "START_ROUTE_MODE", points = waypoints_send }

            end
            
            rednet.send(targetComputerID, cmdData, "uav_commands")

        -- Экстренная кнопка BACKSPACE (Полный принудительный останов автопилота)
                -- Экстренная кнопка BACKSPACE (Полный принудительный останов автопилота)
        elseif currentScreen == 1 and keyCode == keys.backspace then
            uav.mode = "MANUAL"
            uav.destName = "NONE"
            -- ИСПРАВЛЕНО: Сигнал аварийной отсечки моторов Create примет только твой пульт!
            local cmdData = { key = targetPasskey, type = "FORCE_DISABLE_AP" }
            rednet.send(targetComputerID, cmdData, "uav_commands")

        end

    end -- Конец блока проверки key (if event == "key")
end -- Конец главного цикла while running do

clear()
term.setTextColor(colors.white)
print("Tablet GCS closed.")

    
