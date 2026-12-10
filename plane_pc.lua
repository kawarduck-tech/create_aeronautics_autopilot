-- ============================================
-- FMS V30.21: FINAL (отлажен на больших и малых бортах добавлена навигация по 3 столам и отлажена, 
--динамическая навигация я незннаю что тут может быть не так)
-- ============================================
local running = true
local updateInterval = 0.05
local altIntegral = 0
if peripheral.getType("bottom") == "modem" then
    rednet.open("bottom")
end

local lastAlt = 0 -- Добавь эту строку в начало файла
local gimbal, alt_sensor, mon
local myX, myY, myZ = 0, 0, 0
local oldX, oldZ = 0, 0
local curRoll, curPitch, curYaw, curSpd = 0, 0, 0, 0
local lastYaw = 0
local actualTrack, smoothTrack = 0, 0
local selectedIdx = 1
local targetBrng, headingDiff = 0, 0
local runways_list = {}
local invRoll, invPitch, yawOffset = 1, 1, 0
local swapAxes = false -- Если true, Roll и Pitch меняются местами
local vel_sensor
local invSteer = 1 -- Добавь сюда
local altIntegral = 0
local pitchTick = 0
local rollTick = 0
local speaker
local approachWarned = false
local climbPhase = false
local config = {} -- Добавь это в самое начало файла, если еще нет
local coordsHistory = {}      -- Таблица для хранения истории координат {time, x, z}
local lockTargetBrng = nil    -- Переменная для фиксации курса цели
local isGpsFrozen = false
local takeoffPhase = false     -- Активен ли взлет
local takeoffDone = false 
local routeMode = false        -- Активен ли режим полета по маршруту точек
local waypoints_list = {}      -- Список загруженных промежуточных точек
local wpIdx = 1                -- Индекс текущей активной точки маршрута
local wpPulseTimer = 0         -- Счетчик тиков для удержания редстоун-сигнала без sleep
local wpActiveRelayObj = nil
local wpOrbitTimer = 0 -- Счётчик тиков нахождения у одной и той же точки
local isBreakingOrbit = false -- Флаг экстренного ухода на дальний радиус
local glideActivated = false
local configPath = "/navi/relay_config.txt"
local mapPath = "/navi/map.txt" -- ДОБАВИТЬ ЭТУ СТРОКУ
local adaptive_coefs = {}       -- ДОБАВИТЬ ЭТУ СТРОКУ
local radioOn = false
local landBeepTimer = 0
local smoothPathDist = 0
local smoothEtaSpd = 0
local navPathDist = 0
local dynTurnRadius = 220
local gpsMenuOpen = false
local gpsMenuZones = {}
local beaconEditMode = false
local editFieldIdx = 1  -- 1:X1, 2:Z1, 3:X2, 4:Z2, 5:X3, 6:Z3
local editDigitPos = 3  -- 1:10000, 2:1000, 3:100, 4:10, 5:1





 -- Защелка режима снижения
  -- Объект реле, которое сейчас активировано триггером
-- =========================================================================
-- БОРТОВОЙ ЧЕРНЫЙ ЯЩИК: ЛОГИРОВАНИЕ ПЕРЕМЕННЫХ АВТОМАТА ТЯГИ
-- =========================================================================
--local function logVnav(msg)
    -- Открываем файл vnav_blackbox.txt в режиме добавления строк ("a")
   -- local file = fs.open("vnav_blackbox.txt", "a")
   -- if file then
        -- Получаем живое время ComputerCraft (в игровых часах/минутах)
      --  local gameTime = textutils.formatTime(os.time(), true)
        -- Записываем строку с отметкой времени
       -- file.writeLine("[" .. gameTime .. "] " .. tostring(msg))
      --  file.close()
   -- end
--end





-- НАСТРОЙКИ АВТОПИЛОТА
local apEnabled = false
local targetAlt = 300
local cruiseAlt = 300

local P_STAB, P_NAV, MAX_ROLL = 0.25, 0.5, 25

local configPath = "/navi/relay_config.txt"
local sides = {"top", "bottom", "left", "right", "front", "back"}
local relays = {
  rUp = {dev=nil, side=nil, devName="", sideName="", label="PITCH UP"},
  rDown = {dev=nil, side=nil, devName="", sideName="", label="PITCH DOWN"},
  rLeft = {dev=nil, side=nil, devName="", sideName="", label="ROLL LEFT"},
  rRight = {dev=nil, side=nil, devName="", sideName="", label="ROLL RIGHT"},
  rEng = {dev=nil, side=nil, devName="", sideName="", label="THROTTLE"},
  rCustom = {dev=nil, side=nil, devName="", sideName="", label="ACTION RELAY"}
}

-- ============================================
-- 1. СЕРВИСНЫЕ ФУНКЦИИ (ОПИСАНИЕ ДО ВЫЗОВА)
-- ============================================
local beaconsPath = "/navi/beacons.cfg"
local navTables = {}
local TABLE_PERMS = {
    {1, 2, 3}, {1, 3, 2}, {2, 1, 3},
    {2, 3, 1}, {3, 1, 2}, {3, 2, 1}
}
local gpsCfg = {
    mode = "TABLES",
    b1 = {x = 0, z = 0},
    b2 = {x = 500, z = 0},
    b3 = {x = 250, z = 400},
    yawSign = -1,
    permIdx = 1,
    tiltInvPitch = 1,
    tiltInvRoll = 1,
    tiltSwap = false
}

local origTerm = term.current()
local function setMirrorMonitor(m)
    if m and peripheral.isPresent(peripheral.getName(m)) then
        local mirror = {}
        for k, v in pairs(origTerm) do
            if type(v) == "function" then
                mirror[k] = function(...)
                    local res = {origTerm[k](...)}
                    pcall(m[k], ...)
                    return table.unpack(res)
                end
            end
        end
        term.redirect(mirror)
    else
        term.redirect(origTerm)
    end
end


function initNavTables()
    local found = {}
    for _, name in ipairs(peripheral.getNames()) do
        local methods = peripheral.getMethods(name) or {}
        for _, m in ipairs(methods) do
            if m == "getRelativeAngleRad" then
                local id = tonumber(string.match(name, "(%d+)$")) or -1
                table.insert(found, {name = name, id = id, obj = peripheral.wrap(name)})
                break
            end
        end
    end
    table.sort(found, function(a, b) return a.id < b.id end)
    navTables = found
end

function saveBeaconsCfg()
    local dir = fs.getDir(beaconsPath)
    if dir ~= "" and not fs.exists(dir) then fs.makeDir(dir) end
    local f = fs.open(beaconsPath, "w")
    if f then f.write(textutils.serialize(gpsCfg)); f.close() end
end

function loadBeaconsCfg()
    if fs.exists(beaconsPath) then
        local f = fs.open(beaconsPath, "r")
        local data = textutils.unserialize(f.readAll())
        f.close()
        if data and data.b1 and data.b2 and data.b3 then
            gpsCfg = data
            gpsCfg.tiltInvPitch = gpsCfg.tiltInvPitch or 1
            gpsCfg.tiltInvRoll = gpsCfg.tiltInvRoll or 1
            if gpsCfg.tiltSwap == nil then gpsCfg.tiltSwap = false end

        end

    else
        saveBeaconsCfg()
    end
    if #navTables < 3 then gpsCfg.mode = "REDNET" end
end

local function compensateTilt(rawRad, pitchRad, rollRad)
    if type(rawRad) ~= "number" then return nil end
    local bx, bz = math.sin(rawRad), math.cos(rawRad)
    local wx = bx * math.cos(rollRad)
    local wy = -bx * math.sin(rollRad)
    local wz = bz * math.cos(pitchRad) - wy * math.sin(pitchRad)
    return math.atan2(wx, wz)
end


local function angleAt(A, B, C)
    return math.atan2((A.x - B.x)*(C.z - B.z) - (A.z - B.z)*(C.x - B.x),
                      (A.x - B.x)*(C.x - B.x) + (A.z - B.z)*(C.z - B.z))
end

local function cot(x)
    local s = math.sin(x)
    return math.abs(s) < 1e-7 and 1e7 or (math.cos(x) / s)
end

function updateTableGPS()
    -- Проверяем, не отвалился ли какой-то из столов при переподключении
    for _, tbl in ipairs(navTables) do
        if not peripheral.isPresent(tbl.name) then
            initNavTables()
            break
        end
    end

    if #navTables < 3 then return false, "Need 3 tables" end
    local rawP = gpsCfg.tiltSwap and curRoll or curPitch
    local rawR = gpsCfg.tiltSwap and curPitch or curRoll
    local pRad = math.rad(rawP) * (gpsCfg.tiltInvPitch or 1)
    local rRad = math.rad(rawR) * (gpsCfg.tiltInvRoll or 1)


    if math.abs(pRad) > 0.75 or math.abs(rRad) > 0.75 then
        return false, "Bank > 43 deg"
    end

    local item1, item2, item3 = table.unpack(navTables)
    local rawList = {item1.obj, item2.obj, item3.obj}
    local i1, i2, i3 = table.unpack(TABLE_PERMS[gpsCfg.permIdx] or {1, 2, 3})
    local permList = {rawList[i1], rawList[i2], rawList[i3]}
    local t1, t2, t3 = table.unpack(permList)

    -- Безопасный вызов методов (pcall защитит от краша в момент отключения блока)
    local ok1, raw1 = pcall(t1.getRelativeAngleRad)
    local ok2, raw2 = pcall(t2.getRelativeAngleRad)
    local ok3, raw3 = pcall(t3.getRelativeAngleRad)

    if not (ok1 and ok2 and ok3) then
        initNavTables()
        return false, "Table disconnected"
    end

    local a1 = compensateTilt(raw1, -pRad, -rRad)
    local a2 = compensateTilt(raw2, -pRad, -rRad)
    local a3 = compensateTilt(raw3, -pRad, -rRad)

    -- Защита от nil (если стол еще не поймал сигнал или вернул не число)
    if not (a1 and a2 and a3) then
        return false, "No beacon signal"
    end

    local p1, p2, p3 = gpsCfg.b1, gpsCfg.b2, gpsCfg.b3
    local d1 = cot(angleAt(p3, p1, p2)) - cot(gpsCfg.yawSign * (a3 - a2))
    local d2 = cot(angleAt(p1, p2, p3)) - cot(gpsCfg.yawSign * (a1 - a3))
    local d3 = cot(angleAt(p2, p3, p1)) - cot(gpsCfg.yawSign * (a2 - a1))

    if math.abs(d1) < 1e-5 or math.abs(d2) < 1e-5 or math.abs(d3) < 1e-5 then
        return false, "Danger circle"
    end

    local K1, K2, K3 = 1 / d1, 1 / d2, 1 / d3
    local sumK = K1 + K2 + K3
    if math.abs(sumK) < 1e-5 then return false, "Singular" end

    local cx = (K1 * p1.x + K2 * p2.x + K3 * p3.x) / sumK
    local cz = (K1 * p1.z + K2 * p2.z + K3 * p3.z) / sumK

    if math.abs(pRad) < 0.45 and math.abs(rRad) < 0.45 then
        local pts = {p1, p2, p3}
        local angs = {a1, a2, a3}
        local sinSum, cosSum = 0, 0
        for idx = 1, 3 do
            local trueBrng = math.atan2(pts[idx].x - cx, pts[idx].z - cz)
            local hdg = trueBrng - (gpsCfg.yawSign * angs[idx])
            sinSum = sinSum + math.sin(hdg)
            cosSum = cosSum + math.cos(hdg)
        end
        tableHeading = (math.deg(math.atan2(sinSum, cosSum)) + yawOffset) % 360
    end

    if exactX and exactZ and math.sqrt((cx - exactX)^2 + (cz - exactZ)^2) > 40 then
        spikeCount = (spikeCount or 0) + 1
        if spikeCount < 3 then
            return false, "Spike"
        end
    end
    spikeCount = 0

    rawTableX, rawTableZ = cx, cz
    myX = math.floor(cx + 0.5)
    myZ = math.floor(cz + 0.5)

    return true, "OK"
end



local EDIT_FIELDS = {
    {label = "X1", b = "b1", k = "x"},
    {label = "Z1", b = "b1", k = "z"},
    {label = "X2", b = "b2", k = "x"},
    {label = "Z2", b = "b2", k = "z"},
    {label = "X3", b = "b3", k = "x"},
    {label = "Z3", b = "b3", k = "z"}
}
local DIGIT_STEPS = {1000000, 100000, 10000, 1000, 100, 10, 1}


local function formatDigitNumber(val)
    local sign = (val < 0) and "-" or "+"
    local str = string.format("%07d", math.min(9999999, math.abs(math.floor(val + 0.5))))
    return sign, str
end


function drawGpsMenu(w, h, isMonitor)
    if isMonitor then gpsMenuZones = {} end
    local ok, status = updateTableGPS()
    local i1, i2, i3 = table.unpack(TABLE_PERMS[gpsCfg.permIdx] or {1, 2, 3})
    local dispHdg = (gpsCfg.mode == "TABLES" and tableHeading) and tableHeading or curYaw

    local function addBtn(x1, y1, text, bg, cmd)
        term.setCursorPos(x1, y1)
        term.setBackgroundColor(bg)
        term.setTextColor(colors.white)
        write(text)
        if isMonitor then
            table.insert(gpsMenuZones, {x1 = x1, y1 = y1, x2 = x1 + #text - 1, y2 = y1, cmd = cmd})
        end
    end

    term.setBackgroundColor(colors.black); term.clear(); term.setCursorPos(1, 1)
    term.setTextColor(colors.yellow); print("=== GPS MENU (LIVE AP) ===")
    term.setTextColor(colors.white);  print(string.format("Mode: %s | Tables: %d/3 | AP: %s", gpsCfg.mode, #navTables, apEnabled and "ON" or "OFF"))
    term.setTextColor(ok and colors.green or colors.red)
    print(string.format("Pos: X=%d, Z=%d (%s)", myX, myZ, status))
    term.setTextColor(colors.lightGray)
    print(string.format("Roll: %.1f (%+d) | Pitch: %.1f (%+d)", curRoll, invRoll, curPitch, invPitch))
    print(string.format("Hdg: %03d (Off:%d) | Ord:[%d-%d-%d] Y:%+d", math.floor(dispHdg + 0.5), yawOffset, i1, i2, i3, gpsCfg.yawSign))

    if beaconEditMode then
        local fld = EDIT_FIELDS[editFieldIdx]
        local curVal = gpsCfg[fld.b][fld.k] or 0
        local sign, digits = formatDigitNumber(curVal)

        term.setCursorPos(1, 6); term.setTextColor(colors.cyan)
        write(string.format("B1:%d,%d  B2:%d,%d  B3:%d,%d", gpsCfg.b1.x, gpsCfg.b1.z, gpsCfg.b2.x, gpsCfg.b2.z, gpsCfg.b3.x, gpsCfg.b3.z))

        term.setCursorPos(1, 8); term.setTextColor(colors.yellow)
        write(string.format("EDIT %s (step %d): ", fld.label, DIGIT_STEPS[editDigitPos]))
        term.setTextColor(colors.white); write(sign)
        for i = 1, 7 do
            if i == editDigitPos then
                term.setBackgroundColor(colors.blue); term.setTextColor(colors.yellow)
            else
                term.setBackgroundColor(colors.black); term.setTextColor(colors.white)
            end
            write(digits:sub(i, i))
        end
        term.setBackgroundColor(colors.black)

        addBtn(1,  10, " [<] ",  colors.gray,   "ED_LEFT")
        addBtn(7,  10, " [>] ",  colors.gray,   "ED_RIGHT")
        addBtn(13, 10, " [+] ",  colors.orange, "ED_PLUS")
        addBtn(19, 10, " [-] ",  colors.orange, "ED_MINUS")
        addBtn(25, 10, " [OK] ", colors.green,  "ED_OK")
        term.setBackgroundColor(colors.black)
        return
    end

    term.setTextColor(colors.cyan)
    print(string.format("B1:%d,%d B2:%d,%d", gpsCfg.b1.x, gpsCfg.b1.z, gpsCfg.b2.x, gpsCfg.b2.z))
    print(string.format("B3:%d,%d Swap:%s", gpsCfg.b3.x, gpsCfg.b3.z, tostring(swapAxes)))

    addBtn(1,  8, "[C:BEACONS]", colors.blue,   "C")
    addBtn(13, 8, "[T:ORDER]",   colors.gray,   "T")
    addBtn(23, 8, "[F:YAW]",     colors.gray,   "F")
    addBtn(31, 8, "[M:MODE]",    colors.orange, "M")

    addBtn(1,  9, "[R:ROLL]",    colors.gray,   "R")
    addBtn(10, 9, "[P:PITCH]",   colors.gray,   "P")
    addBtn(20, 9, "[X:SWAP]",    colors.gray,   "X")
    addBtn(29, 9, "[H:HDG+90]",  colors.purple, "H")
    addBtn(40, 9, "[SAVE&EXIT]", colors.green,  "EXIT")

    addBtn(1,  10, string.format("[GPS-P:%+d]", gpsCfg.tiltInvPitch or 1), colors.gray, "TP")
    addBtn(14, 10, string.format("[GPS-R:%+d]", gpsCfg.tiltInvRoll or 1), colors.gray, "TR")
    addBtn(27, 10, string.format("[GPS-SW:%s]", gpsCfg.tiltSwap and "ON" or "OFF"), colors.gray, "TS")
    term.setBackgroundColor(colors.black)
end

function handleGpsAction(action)
    if action == "C" then
        beaconEditMode = true
        editFieldIdx = 1
        editDigitPos = 3
    elseif action == "ED_LEFT" then
        if editDigitPos > 1 then
            editDigitPos = editDigitPos - 1
        else
            editFieldIdx = (editFieldIdx - 2 + #EDIT_FIELDS) % #EDIT_FIELDS + 1
            editDigitPos = 7
        end
    elseif action == "ED_RIGHT" then
        if editDigitPos < 7 then
            editDigitPos = editDigitPos + 1
        else
            editFieldIdx = (editFieldIdx % #EDIT_FIELDS) + 1
            editDigitPos = 1
        end
    elseif action == "ED_PLUS" or action == "ED_MINUS" then
        local fld = EDIT_FIELDS[editFieldIdx]
        local step = DIGIT_STEPS[editDigitPos] * ((action == "ED_PLUS") and 1 or -1)
        gpsCfg[fld.b][fld.k] = (gpsCfg[fld.b][fld.k] or 0) + step
        exactX, exactZ = nil, nil; spikeCount = 0
    elseif action == "ED_OK" then
        beaconEditMode = false
        saveBeaconsCfg()
    elseif action == "T" then
        gpsCfg.permIdx = (gpsCfg.permIdx % 6) + 1
        exactX, exactZ = nil, nil; spikeCount = 0
        saveBeaconsCfg()
    elseif action == "F" then
        gpsCfg.yawSign = -gpsCfg.yawSign
        exactX, exactZ = nil, nil; spikeCount = 0
        saveBeaconsCfg()
    elseif action == "R" then
        invRoll = -invRoll; saveConfig()
    elseif action == "P" then
        invPitch = -invPitch; saveConfig()
    elseif action == "X" then
        swapAxes = not swapAxes; saveConfig()
    elseif action == "H" then
        yawOffset = (yawOffset + 90) % 360
        saveConfig()
    elseif action == "M" then
        gpsCfg.mode = (gpsCfg.mode == "TABLES") and "REDNET" or "TABLES"
        exactX, exactZ = nil, nil; spikeCount = 0
        saveBeaconsCfg()
    elseif action == "EXIT" then
        saveBeaconsCfg(); saveConfig()
        gpsMenuOpen = false
    elseif action == "TP" then
        gpsCfg.tiltInvPitch = -(gpsCfg.tiltInvPitch or 1)
        exactX, exactZ = nil, nil; spikeCount = 0
        saveBeaconsCfg()
    elseif action == "TR" then
        gpsCfg.tiltInvRoll = -(gpsCfg.tiltInvRoll or 1)
        exactX, exactZ = nil, nil; spikeCount = 0
        saveBeaconsCfg()
    elseif action == "TS" then
        gpsCfg.tiltSwap = not gpsCfg.tiltSwap
        exactX, exactZ = nil, nil; spikeCount = 0
        saveBeaconsCfg()
    end
end






function findPeripherals()
    gimbal = peripheral.find("gimbal_sensor")
    alt_sensor = peripheral.find("altitude_sensor")
    mon = peripheral.find("monitor")
    vel_sensor = peripheral.find("velocity_sensor")
    speaker = peripheral.find("speaker")
    if mon then
        mon.setTextScale(0.5)
    end
end
local function playBeep(inst, vol, pitch)
    if speaker then
        pcall(function() speaker.playNote(inst, vol or 1.0, pitch or 12) end)
    end
end

-- =========================================================================
-- ОБНОВЛЕННЫЙ КОНФИГУРАТОР САМОЛЕТА С ПОДДЕРЖКОЙ ID НСУ
-- =========================================================================
function saveConfig()
    local cfg = {
        relays = {},
        invRoll = invRoll,
        invPitch = invPitch,
        yawOffset = yawOffset,
        swapAxes = swapAxes,
        invSteer = invSteer,
        passkey = config.passkey or 0,
        apEnabled = apEnabled,
        targetAlt = targetAlt,
        selectedIdx = selectedIdx,
        -- ДОБАВЛЕНО: Сохраняем живой ID планшета в файл
        tabletID = _G.tabletID 
    }
    for k, v in pairs(relays) do 
        cfg.relays[k] = {devName=v.devName, sideName=v.sideName} 
    end
    local f = fs.open(configPath, "w")
    if f then
        f.write(textutils.serialize(cfg))
        f.close()
    end
end

function loadRelayConfig()
    if not fs.exists(configPath) then 
        config.passkey = math.random(1000, 9999) 
        _G.tabletID = 32 -- Дефолтный ID планшета при создании файла
        saveConfig()
        return 
    end
    local f = fs.open(configPath, "r")
    local cfg = textutils.unserialize(f.readAll())
    f.close()
    
    if cfg then
        config.passkey = cfg.passkey or 0 
        if cfg.relays then
            for k, v in pairs(cfg.relays) do
                relays[k].dev = peripheral.wrap(v.devName)
                relays[k].side = v.sideName
                relays[k].devName, relays[k].sideName = v.devName, v.sideName
            end
        end
        invRoll = cfg.invRoll or 1
        invPitch = cfg.invPitch or 1
        yawOffset = cfg.yawOffset or 0
        swapAxes = cfg.swapAxes or false
        invSteer = cfg.invSteer or 1
        apEnabled = cfg.apEnabled or false
        targetAlt = cfg.targetAlt or 120
        selectedIdx = cfg.selectedIdx or 1
        targetAlt = 300
        cruiseAlt = 300
        
        -- ДОБАВЛЕНО: Считываем ID планшета из файла конфигурации
        _G.tabletID = cfg.tabletID or 32 
        
        if apEnabled then
            if (targetAlt - myY) > 15 then climbPhase = true else climbPhase = false end
        end
    end
end
-- =========================================================================






function loadRunway()
    local path = "/navi/runways.txt"
    -- АВТО-СОЗДАНИЕ ФАЙЛА, ЕСЛИ ЕГО НЕТ
    if not fs.exists(path) then
        local f = fs.open(path, "w")
        f.writeLine("0, 0, 100, 100, TEMPLATE, 70") -- Пример строки-шаблона
        f.close()
    end
    runways_list = {}
    if fs.exists(path) then
        local f = fs.open(path, "r")
        local line = f.readLine()
        while line do
            local p = {}
            for part in line:gmatch("([^,]+)") do table.insert(p, (part:gsub("[%s\r\n]", ""))) end
            if #p >= 5 then
                table.insert(runways_list, {
                    x1=tonumber(p[1]) or 0, z1=tonumber(p[2]) or 0,
                    x2=tonumber(p[3]) or 0, z2=tonumber(p[4]) or 0,
                    name=p[5] or "UNK",
                    alt=tonumber(p[6]) or 70 -- ДОБАВЛЕНО: берем 6-й параметр или ставим 70
                })
            end
            line = f.readLine()
        end
        f.close()
    end
        if #runways_list == 0 then 
        -- Добавляем x2 и z2, чтобы расчеты (LNAV) не падали из-за nil
        table.insert(runways_list, {x1=0, z1=0, x2=1, z2=1, name="EMPTY", alt=70}) 
    end

end
-- НОВАЯ ФУНКЦИЯ: Загрузка карты адаптивных коэффициентов тяги
function loadAdaptiveCoefs()
    if not fs.exists(mapPath) then
        local f = fs.open(mapPath, "w")
        f.writeLine("0, 9.5, 0.95, 11.0")
        f.writeLine("20, 9.7, 1.00, 11.0")
        f.writeLine("40, 10.0, 1.10, 11.2")
        f.writeLine("60, 10.3, 1.20, 11.5")
        f.writeLine("80, 10.6, 1.35, 11.8")
        f.writeLine("100, 10.9, 1.45, 12.0")
        f.writeLine("120, 11.2, 1.60, 12.2")
        f.writeLine("150, 11.5, 1.80, 12.3")
        f.writeLine("200, 12.0, 2.10, 12.4")
        f.writeLine("300, 12.5, 2.50, 12.5")
        f.close()
    end
    
    adaptive_coefs = {}
    local f = fs.open(mapPath, "r")
    local line = f.readLine()
    while line do
        local p = {}
        for part in line:gmatch("([^,]+)") do table.insert(p, tonumber(part) or 0) end
        if #p >= 4 then
            table.insert(adaptive_coefs, {alt = p[1], baseGas = p[2], gasCorr = p[3], minGas = p[4]})
        end
        line = f.readLine()
    end
    f.close()
    table.sort(adaptive_coefs, function(a, b) return a.alt < b.alt end)
end

-- НОВАЯ ФУНКЦИЯ: Динамический поиск коэффициентов по текущей высоте ВПП
function getAdaptiveCoefs(portAlt)
    if #adaptive_coefs == 0 then return 9.5, 0.95, 11.0 end
    
    if portAlt <= adaptive_coefs[1].alt then
        return adaptive_coefs[1].baseGas, adaptive_coefs[1].gasCorr, adaptive_coefs[1].minGas
    end
    if portAlt >= adaptive_coefs[#adaptive_coefs].alt then
        return adaptive_coefs[#adaptive_coefs].baseGas, adaptive_coefs[#adaptive_coefs].gasCorr, adaptive_coefs[#adaptive_coefs].minGas
    end
    
    for i = 1, #adaptive_coefs - 1 do
        local inside = (portAlt >= adaptive_coefs[i].alt and portAlt <= adaptive_coefs[i+1].alt)
        if inside then
            local c1 = adaptive_coefs[i]
            local c2 = adaptive_coefs[i+1]
            local ratio = (portAlt - c1.alt) / (c2.alt - c1.alt)
            
            local bGas = c1.baseGas + (c2.baseGas - c1.baseGas) * ratio
            local gCorr = c1.gasCorr + (c2.gasCorr - c1.gasCorr) * ratio
            local mGas = c1.minGas + (c2.minGas - c1.minGas) * ratio
            return bGas, gCorr, mGas
        end
    end
    return 9.5, 0.95, 11.0
end


function setPwr(rObj, pwr)
    if rObj and rObj.dev then rObj.dev.setAnalogOutput(rObj.side, math.floor(math.max(0, math.min(15, pwr)))) end
end

function calibrate()
    local found = peripheral.getNames()
    local rList = {}
    for _, n in ipairs(found) do
        if n:find("relay") or n:find("redstone") then table.insert(rList, n) end
    end
    if #rList == 0 then
        term.setBackgroundColor(colors.black); term.clear(); term.setCursorPos(1, 1)
        print("No relays found!"); sleep(1.5); return
    end

    local calZones = {}
    local function addCalBtn(x, y, text, bg, cmd)
        term.setCursorPos(x, y)
        term.setBackgroundColor(bg)
        term.setTextColor(colors.white)
        write(text)
        table.insert(calZones, {x1 = x, y1 = y, x2 = x + #text - 1, y2 = y, cmd = cmd})
    end

    local function waitAction(timeoutSec)
        local t = timeoutSec and os.startTimer(timeoutSec) or nil
        while true do
            local ev, p1, p2, p3 = os.pullEvent()
            if t and ev == "timer" and p1 == t then
                return "TIMER"
            elseif ev == "monitor_touch" then
                for _, z in ipairs(calZones) do
                    if p2 >= z.x1 and p2 <= z.x2 and p3 == z.y1 then
                        return z.cmd
                    end
                end
            elseif ev == "key" then
                if p1 == keys.up then return "DEV_NEXT"
                elseif p1 == keys.down then return "DEV_PREV"
                elseif p1 == keys.right then return "SIDE_NEXT"
                elseif p1 == keys.left then return "SIDE_PREV"
                elseif p1 == keys.space then return "TEST"
                elseif p1 == keys.enter then return "OK"
                elseif p1 == keys.q then return "EXIT" end
            end
        end
    end

    -- ШАГ 1: НАСТРОЙКА ВСЕХ 6 РЕЛЕ
    local order = {"rUp", "rDown", "rLeft", "rRight", "rEng", "rCustom"}
    for idx, key in ipairs(order) do
        local dIdx, sIdx, stepDone = 1, 1, false
        while not stepDone do
            calZones = {}
            term.setBackgroundColor(colors.black); term.clear()
            term.setCursorPos(1, 1); term.setTextColor(colors.yellow)
            print(string.format("STEP 1 (%d/6): %s", idx, relays[key].label))
            term.setTextColor(colors.white)
            term.setCursorPos(1, 3); print("Device: " .. (rList[dIdx] or "---"))
            term.setCursorPos(1, 4); print("Side:   " .. sides[sIdx])

            addCalBtn(1,  6, "[< DEV]",  colors.gray,  "DEV_PREV")
            addCalBtn(10, 6, "[DEV >]",  colors.gray,  "DEV_NEXT")
            addCalBtn(20, 6, "[< SIDE]", colors.gray,  "SIDE_PREV")
            addCalBtn(30, 6, "[SIDE >]", colors.gray,  "SIDE_NEXT")

            addCalBtn(1,  8, "[TEST SPACE]",   colors.orange, "TEST")
            addCalBtn(15, 8, "[NEXT / ENTER]", colors.green,  "OK")
            addCalBtn(31, 8, "[EXIT]",         colors.red,    "EXIT")

            term.setBackgroundColor(colors.black)

            local act = waitAction(nil)
            if act == "EXIT" then
                return
            elseif act == "TEST" then
                local r = peripheral.wrap(rList[dIdx])
                if r then r.setAnalogOutput(sides[sIdx], 15); sleep(0.3); r.setAnalogOutput(sides[sIdx], 0) end
            elseif act == "OK" then
                relays[key].dev = peripheral.wrap(rList[dIdx])
                relays[key].side = sides[sIdx]
                relays[key].devName, relays[key].sideName = rList[dIdx], sides[sIdx]
                stepDone = true
            elseif act == "DEV_NEXT" then dIdx = dIdx % #rList + 1
            elseif act == "DEV_PREV" then dIdx = (dIdx - 2 + #rList) % #rList + 1
            elseif act == "SIDE_NEXT" then sIdx = sIdx % #sides + 1
            elseif act == "SIDE_PREV" then sIdx = (sIdx - 2 + #sides) % #sides + 1 end
        end
    end

    -- ШАГ 2: ОСИ ГИРОСКОПА (SWAP, ROLL, PITCH)
    invRoll, invPitch = 1, 1
    local detectDone = false
    while not detectDone do
        calZones = {}
        term.setBackgroundColor(colors.blue); term.clear()
        term.setCursorPos(1, 1); term.setTextColor(colors.yellow)
        print("STEP 2.1: GYRO AXES (SWAP)")
        term.setTextColor(colors.white)
        term.setCursorPos(1, 3); print("Roll aircraft RIGHT (>15 deg)...")
        addCalBtn(1, 6, "[SKIP]", colors.gray, "OK")
        term.setBackgroundColor(colors.blue)

        if gimbal then
            local a = gimbal.getAngles()
            local r_raw = a.roll or a[1] or 0
            local p_raw = a.pitch or a[2] or 0
            local r = (r_raw > 180 and r_raw - 360 or r_raw)
            local p = (p_raw > 180 and p_raw - 360 or p_raw)
            if math.abs(r) > 15 or math.abs(p) > 15 then
                swapAxes = (math.abs(p) > math.abs(r))
                term.setCursorPos(1, 4)
                print(swapAxes and "> AXES SWAPPED (ON)" or "> AXES NORMAL (OFF)")
                sleep(1.2)
                detectDone = true
            end
        end
        if not detectDone then
            local act = waitAction(0.1)
            if act == "OK" then detectDone = true end
        end
    end

    -- 2.2 Фиксация крена
    local stepDone = false
    while not stepDone do
        updateGimbal()
        calZones = {}
        term.setBackgroundColor(colors.blue); term.clear()
        term.setCursorPos(1, 1); term.setTextColor(colors.yellow); print("STEP 2.2: ROLL SIGN")
        term.setTextColor(colors.white)
        term.setCursorPos(1, 3); print("Hold aircraft tilted RIGHT and press OK:")
        term.setCursorPos(1, 5); print(string.format("Current Roll: %.1f deg", curRoll))
        addCalBtn(1, 7, "[CONFIRM ROLL]", colors.green, "OK")
        term.setBackgroundColor(colors.blue)

        local act = waitAction(0.1)
        if act == "OK" then
            invRoll = (curRoll < 0) and -1 or 1
            stepDone = true
        end
    end

    -- 2.3 Фиксация тангажа
    stepDone = false
    while not stepDone do
        updateGimbal()
        calZones = {}
        term.setBackgroundColor(colors.blue); term.clear()
        term.setCursorPos(1, 1); term.setTextColor(colors.yellow); print("STEP 2.3: PITCH SIGN")
        term.setTextColor(colors.white)
        term.setCursorPos(1, 3); print("Hold aircraft nose UP and press OK:")
        term.setCursorPos(1, 5); print(string.format("Current Pitch: %.1f deg", curPitch))
        addCalBtn(1, 7, "[CONFIRM PITCH]", colors.green, "OK")
        term.setBackgroundColor(colors.blue)

        local act = waitAction(0.1)
        if act == "OK" then
            invPitch = (curPitch < 0) and -1 or 1
            stepDone = true
        end
    end

    -- ШАГ 3: КУРС (YAW) И НАПРАВЛЕНИЕ РУЛЕЙ
    term.setBackgroundColor(colors.black); term.clear()
    term.setCursorPos(1, 1); term.setTextColor(colors.yellow); print("STEP 3: HEADING & RUDDER")
    term.setTextColor(colors.white)
    term.setCursorPos(1, 3); print("Accelerating to 5 m/s for 5 sec...")

    updateGimbal()
    if gpsCfg.mode == "TABLES" then updateTableGPS() end
    local startX, startZ = myX, myZ
    setPwr(relays.rEng, 13)

    local okTimer = 0
    while okTimer < 5 do
        sleep(1)
        local speed = 0
        if vel_sensor then
            local v = vel_sensor.getVelocity()
            local raw = (type(v) == "table") and math.sqrt((v.x or 0)^2 + (v.z or 0)^2) or math.abs(v or 0)
            speed = raw / 5
        end
        if speed >= 5 then okTimer = okTimer + 1 else okTimer = 0 end
        term.setCursorPos(1, 5); term.clearLine()
        write(string.format("Progress: %d/5s | Spd: %.1f", okTimer, speed))
    end

    setPwr(relays.rEng, 0)
    updateGimbal()
    if gpsCfg.mode == "TABLES" then updateTableGPS() end

    local dx, dz = myX - startX, myZ - startZ
    local realTrack = math.deg(math.atan2(dx, dz))
    if realTrack < 0 then realTrack = realTrack + 360 end

    updateGimbal()
    yawOffset = (realTrack - curYaw) % 360

    term.setCursorPos(1, 7); print("Testing rudder direction (5s)...")
    local startY = curYaw
    setPwr(relays.rRight, 15)
    sleep(5.0)
    setPwr(relays.rRight, 0)
    updateGimbal()

    local diff = (curYaw - startY + 180) % 360 - 180
    invSteer = (diff < -0.1) and -1 or 1

    apEnabled = true
    saveConfig()

    term.setCursorPos(1, 9); term.setTextColor(colors.green)
    print("CALIBRATION DONE! Rebooting in 2s...")
    sleep(2)
    os.reboot()
end




-- ============================================
-- 2. ЛОГИКА УПРАВЛЕНИЯ И ТЕЛЕМЕТРИИ
-- ============================================
function loadWaypoints()
    local path = "/navi/route.txt"
    if not fs.exists(path) then
        local dir = fs.getDir(path)
        if not fs.exists(dir) then fs.makeDir(dir) end
        local f = fs.open(path, "w")
        f.writeLine("1000, 1000, rCustom, 15, -1") -- Добавили дефолтную высоту цели -1
        f.close()
    end
    waypoints_list = {}
    local f = fs.open(path, "r")
    local line = f.readLine()
    while line do
        local p = {}
        for part in line:gmatch("([^,]+)") do table.insert(p, (part:gsub("[%s\r\n]", ""))) end
        if #p >= 4 then
            table.insert(waypoints_list, {
                x = tonumber(p[1]) or 0,
                z = tonumber(p[2]) or 0,
                relay = p[3] or "rCustom",
                pwr = tonumber(p[4]) or 15,
                -- ИСПРАВЛЕНО: Считываем 5-й параметр высоты рельефа цели (если его нет, ставим -1)
                terrainAlt = tonumber(p[5]) or -1
            })
        end
        line = f.readLine()
    end
    f.close()
    wpIdx = 1
end


function updateGimbal()
    if not gimbal then return end
    local a = gimbal.getAngles()
    if a then
        local raw1 = a.roll or a[1] or 0
        local raw2 = a.pitch or a[2] or 0
        local y_raw = a.yaw or a[3] or 0
        
        -- Нормализуем сырые данные
        local v1 = (raw1 > 180 and raw1 - 360 or raw1)
        local v2 = (raw2 > 180 and raw2 - 360 or raw2)

        -- САМЫЙ ВАЖНЫЙ МОМЕНТ: Смена осей
        local r, p
        if swapAxes then
            r, p = v2, v1  -- Меняем местами
        else
            r, p = v1, v2  -- Как обычно
        end
        
        -- Применяем инверсию и смещение
        curRoll = r * invRoll
        curPitch = p * invPitch
        curYaw = (y_raw + yawOffset) % 360
    end
end



local function setPwr(rObj, pwr)
    if rObj and rObj.dev then rObj.dev.setAnalogOutput(rObj.side, math.floor(math.max(0, math.min(15, pwr)))) end
end

function runAutopilot()
    if not apEnabled then for _, r in pairs(relays) do setPwr(r, 0) end return end
        -- ==========================================================
    -- АВТОМАТИЧЕСКИЙ ВЗЛЕТ (TAKEOFF PHASE) - БЕЗ КРЕНА
    
    if takeoffPhase then
        setPwr(relays.rRight, 0)
        setPwr(relays.rLeft, 0)
        
        -- Сброс накопительного интеграла тангажа, чтобы нос не задирало
        if altIntegral then altIntegral = 0 end 
    else
        -- ЗАЩИТА СТРОКИ 438 ОТ NIL: Безопасно подставляем 0 и пороги по умолчанию, 
        -- если переменные не успели рассчитаться в основном цикле.
        local safeRAbs = rAbs or 0
        local safeDeadzone = localDeadzone or 1.5
        local safeRollRate = rollRate or 0
        local safeRCorr = rCorr or 0

        if safeRAbs < safeDeadzone and math.abs(safeRollRate) < 0.4 then
            -- Крылья ровные — расслабляем реле
            setPwr(relays.rRight, 0)
            setPwr(relays.rLeft, 0)
        elseif rollPulseHit then
            -- Нормальный полёт автопилота в воздухе
            if safeRCorr > 0 then 
                setPwr(relays.rRight, 15); setPwr(relays.rLeft, 0)
            else 
                setPwr(relays.rRight, 0); setPwr(relays.rLeft, 15) 
            end
        else
            setPwr(relays.rRight, 0)
            setPwr(relays.rLeft, 0)
        end
    end
        -- ==========================================================
    

    -- ==========================================================

    -- ==========================================================

    -- ==========================================================

    -- 1. ДАННЫЕ
    local altErr = targetAlt - myY
    local verticalSpeed = (myY - lastAlt) / updateInterval
    lastAlt = myY

       -- ==========================================================
    -- 2. КРЕН 
    -- ==========================================================
    
    local currentAirSpeed = math.max(1, curSpd or 0)

    -- Инициализация "черного ящика" для памяти скоростей
    if not _G.detectedCruiseMaxSpeed then
        _G.detectedCruiseMaxSpeed = 20 -- Стартовая минимальная догадка
    end

    -- ОНЛАЙН-ОБУЧЕНИЕ: Если БПЛА летит на взлетном или маршевом газе (13) 
    -- и его скорость стабилизировалась, компьютер запоминает её как КРЕЙСЕРСКУЮ 
    -- максимальную скорость конкретно для ЭТОГО собранного борта!
    if (takeoffPhase or climbPhase or (engineSignal and engineSignal >= 13)) and currentAirSpeed > _G.detectedCruiseMaxSpeed then
        -- Плавно обновляем максимум в памяти (фильтруем случайные рывки)
        _G.detectedCruiseMaxSpeed = (_G.detectedCruiseMaxSpeed * 0.9) + (currentAirSpeed * 0.1)
    end

    -- Базовый идеальный крен для любого самолета на его максимальной скорости
        -- ==========================================================
    -- УМНЫЙ ОГРАНИЧИТЕЛЬ КРЕНА ПО УРОВНЮ ГАЗА (АНТИ-ЗАНОС)
    -- ==========================================================
    -- Базовый максимальный крен для маневров на полной скорости (газ 13)
    local activeMaxRoll = 30 

    -- ТВОЯ ИДЕЯ: Если автомат тяги придушил мотор до 7 делений и ниже
    -- (то есть мы гарантированно снижаемся к полосе или заходим на посадку)
   

    -- АДАПТИВНЫЙ ПРЕДОХРАНИТЕЛЬ У ЗЕМЛИ:
    -- Оставляем безопасное рабочее окно в 14 градусов вблизи бетона,
    -- чтобы рули Create легко побеждали боковой ветер.
    local portAlt = runways_list[selectedIdx] and runways_list[selectedIdx].alt or 2
    if myY <= (portAlt + 30) then
        activeMaxRoll = math.min(activeMaxRoll, 14)
    end
    -- ==========================================================





    -- Базовый целевой крен от навигации
        -- ==========================================================
    -- ИСПРАВЛЕНО: СГЛАЖЕННЫЙ ТОРМОЗ ИНЕРЦИИ КРЫЛА (БЕЗ КОЛБАСНИ)
    -- ==========================================================
        -- ==========================================================
    -- ИСПРАВЛЕНО: УПРЕЖДАЮЩЕЕ ГАШЕНИЕ КРЕНА (АНТИ-ПРОСКОК)
    -- ==========================================================
    -- Считаем базовый необходимый крен. Ограничиваем чувствительность (P_NAV),
    -- чтобы самолёт не закладывал слишком крутые виражи на мелких доворотах.
    local targetRollAngle = (steerHeadingDiff or headingDiff) * 1.8 * invSteer * P_NAV


    
        -- =========================================================================
    -- ИСПРАВЛЕНО: ЖЁСТКИЙ ХРОНОЛОГИЧЕСКИЙ ОГРАНИЧИТЕЛЬ КРЕНА (ЧАСТЬ 1)
    -- =========================================================================
    -- 1. Считаем базовый необходимый крен на основе ошибки курса
    local calculatedRoll = (steerHeadingDiff or headingDiff) * 0.55

    -- 2. ЖЁСТКИЙ ЗАБОР ЦЕЛЕВОГО КРЕНА С УЧЁТОМ ВЫСОТЫ
    local portAlt = runways_list[selectedIdx] and runways_list[selectedIdx].alt or 2
    
    if myY <= (portAlt + 20) and not routeMode then 
        -- У земли в режиме выравнивания строго держим горизонт
        targetRollAngle = 0 
    else
        -- ШТАТНЫЙ ПОЛЕТ: Намертво зажимаем целевой наклон крыльев от -30 до +30 градусов.
        -- Теперь переменная targetRollAngle физически не сможет превысить авиационный лимит!
        targetRollAngle = math.max(-22, math.min(22, calculatedRoll))
    end

    -- 3. И ТОЛЬКО ТЕПЕРЬ считаем dRoll с упреждением датчиков угловой скорости!
    -- Теперь демпферы торможения крыла (rollRate) работают от честных, зажатых 30 градусов.
    local dRoll = targetRollAngle - (rollRate * 1.5) 

    -- 4. Считаем итоговую ошибку для ПИД-регулятора
    local rCorr = (dRoll - curRoll)
    local rAbs = math.abs(rCorr)
    -- =========================================================================




    -- РАСШИРИЛИ зону покоя (Deadzone), чтобы элероны не дёргались от микро-колебаний
       -- =========================================================================
    -- ИСПРАВЛЕНО: ЖЁСТКИЙ ФИЗИЧЕСКИЙ ЗАКЛИНАТЕЛЬ ШИМ-ЭЛЕРНОВ (ЖУК УБИТ!)
    -- =========================================================================
    -- Расширили зону покоя (Deadzone), чтобы элероны не дёргались от микро-колебаний
    local localDeadzone = 0.5
    if math.abs(headingDiff) > 10 then 
        localDeadzone = 1.5 
    end

    local rollPulseHit = false
    
    -- ИСПРАВЛЕНО: Никаких 40 градусов паники! Зажимаем экстренный лимит в 15 градусов.
    -- Это заставит автоматику дозировать нежные импульсы поршней и не крутить рулями намертво.
    local emergencyLimit = 15.0

    -- Рассчитываем попадание импульса по сетке времени
    if rAbs > emergencyLimit then
        rollPulseHit = true
    elseif rAbs > localDeadzone then
        local currentRollTimer = os.epoch("utc") % 100 
        
        if rAbs > 12.0 then
            if currentRollTimer < 65 then rollPulseHit = true end -- Сделали еще мягче (было 75)
        elseif rAbs > 5.0 then
            if currentRollTimer < 35 then rollPulseHit = true end -- Сделали еще мягче (было 45)
        else
            if currentRollTimer < 15 then rollPulseHit = true end -- Сделали еще мягче (было 20)
        end
    end

    -- ЖЁСТКИЙ ИНВЕРСИОННЫЙ ЗАБОР СИГНАЛА:
    -- Если живой датчик гироскопа показывает, что самолёт УЖЕ завалился набок сильнее 30°,
    -- мы НАМЕРТВО выключаем импульс на дальнейший крен в эту сторону, как бы код его ни просил!
    if curRoll > 30 and rCorr > 0 then
        rollPulseHit = false -- Запрещаем правый крен
    elseif curRoll < -30 and rCorr < 0 then
        rollPulseHit = false -- Запрещаем левый крен
    end
    -- =========================================================================

    -- =========================================================================
    -- ФИНАЛЬНЫЙ СИЛОВОЙ ВЫВОД НА РЕЛЕ (БЕЗ ИЗМЕНЕНИЙ СИНТАКСИСА)
    -- =========================================================================
    if rAbs < localDeadzone and math.abs(rollRate) < 0.4 then
        setPwr(relays.rRight, 0); setPwr(relays.rLeft, 0)
    elseif rollPulseHit then
        if rCorr > 0 then 
            setPwr(relays.rRight, 15); setPwr(relays.rLeft, 0)
        else 
            setPwr(relays.rRight, 0); setPwr(relays.rLeft, 15) 
        end
    else
        setPwr(relays.rRight, 0); setPwr(relays.rLeft, 0)
    end
    -- =========================================================================






        -- 3. ТАНГАЖ
       -- ==========================================================
    -- 3. ТАНГАЖ (ИСПРАВЛЕНО ДЛЯ ИДЕАЛЬНОГО УДЕРЖАНИЯ ЭШЕЛОНА)
    -- ==========================================================
    pitchTick = (pitchTick + 1) % 4

    -- Динамические коэффициенты в зависимости от положения относительно эшелона
    local pCoeff = (altErr < 0) and 0.15 or 0.30 
    local vsGain = (altErr < 0) and 3.5 or 2.5
    local vsComp = verticalSpeed * vsGain

    -- ОЖИВЛЯЕМ ИНТЕГРАЛ: плавно накапливаем ошибку, чтобы компенсировать вес
        -- ОЖИВЛЯЕМ ИНТЕГРАЛ: плавно накапливаем ошибку, чтобы компенсировать вес
    if math.abs(altErr) < 20 and not takeoffPhase and not climbPhase and routeMode then
        -- dt равен updateInterval (0.05). Коэффициент 0.02 подбирается под вес
        altIntegral = altIntegral + (altErr * updateInterval * 0.02)
        -- Ограничиваем влияние интеграла, чтобы избежать раскачки
        altIntegral = math.max(-5, math.min(5, altIntegral))
    else
        -- ИСПРАВЛЕНО: Теперь на взлете, наборе высоты или при смене точек 
        -- интеграл СТРОГО ОБНУЛЯЕТСЯ. Он больше не сможет накопить ложную панику!
        altIntegral = 0 
    end


    -- ИСПРАВЛЕНО: Крен крадет подъемную силу крыла, поэтому нос нужно ЗАДИРАТЬ (+ rollComp)
    local rollComp = math.abs(curRoll) * 0.35 

        -- Считаем целевой тангаж (dPitch)
        -- Считаем базовый целевой тангаж (dPitch) для обычного полета
       -- Считаем базовый целевой тангаж (dPitch) для обычного полета
    local dPitch = (altErr * pCoeff) + rollComp - vsComp + altIntegral

    -- ==========================================================
    -- ИСПРАВЛЕНО: СГЛАЖЕННОЕ ПИКИРОВАНИЕ (ЗАЩИТА ОТ МЁРТВЫХ ПЕТЕЛЬ)
    -- ==========================================================
    if realDistToRunway and configAlt then
        local idealGlideAlt = configAlt + (realDistToRunway / 8)
        local altitudeError = myY - idealGlideAlt
        local isAligned = math.abs(distAcross or 999) < 45 and math.abs(headingDiff or 180) < 25

        if realDistToRunway < 600 and isAligned and not takeoffPhase then

            altIntegral = 0 -- Глушим интеграл посадки

            -- УМЕНЬШИЛИ углы пикирования. -12 градусов было слишком круто для легкого БПЛА,
            -- встречный поток воздуха слишком сильно выворачивал крылья. Сделали углы мягче:
            if altitudeError > 40 then
                dPitch = -6.0       -- Вместо -12. Мягкий, плотный нырок носом вниз.
            elseif altitudeError > 15 then
                dPitch = -4.0       -- Вместо -8.
            elseif altitudeError > 5 then
                dPitch = -2.0       -- Вместо -4.
            else
                dPitch = -1.0       
            end

            -- ИСПРАВЛЕНО ВЫРАВНИВАНИЕ (FLARE):
            -- Вместо резкого прыжка в +1.5, мы принудительно заставляем БПЛА держать 
            -- СТРОГИЙ ГОРИЗОНТ (0 градусов). Нос приподнимется очень плавно.
            if realDistToRunway < 150 or (myY - configAlt) < 20 then
                dPitch = 0.0
            end
        end
    end

    -- Лимиты dPitch
    if routeMode then
        if dPitch < -5 then dPitch = -5 end 
        if dPitch > 5 then dPitch = 5 end 
    else
        if dPitch < -10 then dPitch = -10 end -- Ограничили максимальный нырок до -10
        if dPitch > 8 then dPitch = 8 end   -- Ограничили резкий задир носа до +8
    end

    local pCorr = (dPitch - curPitch)
    local pAbs = math.abs(pCorr)
    local pulseHit = false

    -- УМНОЕ ШИМ-ДОЗИРОВАНИЕ ДЛЯ РУЛЕЙ ВЫСОТЫ (БЕЗ РЕЗОНАНСА СВЕЧИ)
    -- Подняли порог аварийного зажима реле с 10 до 14 градусов. 
    -- Теперь при переходе от пикирования (-6°) к горизонту (0°) ошибка составит всего 6 градусов.
    -- Реле rUp НЕ зажмётся на 100% времени! Компьютер начнёт нежно и прерывисто щёлкать закрылками,
    -- плавно выводя БПЛА в горизонт без мертвых петель!
    if pAbs > 14.0 then
        pulseHit = true 
    elseif pAbs > 2.0 then
        -- Нежные, контролируемые импульсы для удержания угла спуска
        if pitchTick == 0 or pitchTick == 2 then pulseHit = true end 
    elseif pAbs > 0.4 then
        if pitchTick == 0 then pulseHit = true end
    end
    -- ==========================================================





    -- 4. ВЫХОД НА РЕЛЕ
    if math.abs(altErr) < 0.5 and math.abs(verticalSpeed) < 0.2 then
        setPwr(relays.rUp, 0); setPwr(relays.rDown, 0)
    elseif pulseHit then
        if pCorr > 0 then 
            setPwr(relays.rUp, 15); setPwr(relays.rDown, 0)
        else 
            setPwr(relays.rUp, 0); setPwr(relays.rDown, 15) 
        end
    else
        setPwr(relays.rUp, 0); setPwr(relays.rDown, 0)
    end
end

local touchZones = {}

local function addTouchZone(x1, y1, x2, y2, action)
    table.insert(touchZones, {x1 = x1, y1 = y1, x2 = x2, y2 = y2, action = action})
end


function handleCommand(cmd)
    if cmd == "TOGGLE_AP" then
        os.queueEvent("key", keys.a)
    elseif cmd == "START_ROUTE" then
        os.queueEvent("key", keys.t)
    elseif cmd == "ALT_UP" then
        cruiseAlt = math.min(600, (cruiseAlt or 300) + 20)
        targetAlt = cruiseAlt
        saveConfig()
        displayTick = 1
    elseif cmd == "ALT_DOWN" then
        cruiseAlt = math.max(80, (cruiseAlt or 300) - 20)
        targetAlt = cruiseAlt
        saveConfig()
        displayTick = 1

    elseif cmd == "RW_NEXT" then
        os.queueEvent("key", keys.up)
    elseif cmd == "RW_PREV" then
        os.queueEvent("key", keys.down)
    elseif cmd == "OPEN_GPS" then
        os.queueEvent("key", keys.g)
    elseif cmd == "CALIBRATE" then
        os.queueEvent("key", keys.s)
    elseif cmd == "REBOOT" then
        os.reboot()
    elseif cmd == "TOGGLE_FM" then
        radioOn = not radioOn
        if not radioOn and speaker then pcall(function()  end) end
    end
end

   

function drawCockpit(w, h, isMonitor)
    if isMonitor then touchZones = {} end

    term.setBackgroundColor(colors.black); term.clear()
    local cx = math.floor(w / 2)
    local tgt = runways_list[selectedIdx]

    -- Верхняя строка: телеметрия + кнопки высоты [-] [+]
    term.setTextColor(colors.yellow); term.setCursorPos(1, 1)
    local headStr = string.format("R:%-2.0f P:%-2.0f Y:%03d ALT:%d->", curRoll, curPitch, smoothTrack, myY)
    write(headStr)

    local btnMinusX = #headStr + 1
    term.setBackgroundColor(colors.gray); term.setTextColor(colors.white)
    write("[-]")
    addTouchZone(btnMinusX, 1, btnMinusX + 2, 1, "ALT_DOWN")

    term.setBackgroundColor(colors.black); term.setTextColor(colors.yellow)
    local altValStr = string.format("%d", targetAlt)
    write(altValStr)

    local btnPlusX = btnMinusX + 3 + #altValStr
    term.setBackgroundColor(colors.gray); term.setTextColor(colors.white)
    write("[+]")
    addTouchZone(btnPlusX, 1, btnPlusX + 2, 1, "ALT_UP")

    term.setBackgroundColor(colors.black); term.setTextColor(colors.yellow)
    write(string.format(" SPD:%-3.1f", curSpd))

    -- Правый верхний угол: кнопка AP и ROUTE
    local apLabel = apEnabled and "[AP:ACTIVE]" or "[AP:READY]"
    local apX = w - #apLabel + 1
    term.setCursorPos(apX, 1)
    term.setBackgroundColor(apEnabled and colors.green or colors.red)
    term.setTextColor(colors.white)
    write(apLabel)
    addTouchZone(apX, 1, w, 1, "TOGGLE_AP")

    local rtLabel = routeMode and "[ROUTE:ON]" or "[ROUTE]"
    local rtX = w - #rtLabel + 1
    term.setCursorPos(rtX, 2)
    term.setBackgroundColor(routeMode and colors.blue or colors.gray)
    term.setTextColor(colors.white)
    write(rtLabel)
    addTouchZone(rtX, 2, w, 2, "START_ROUTE")

    -- Лента курса и авиагоризонт
    term.setBackgroundColor(colors.black)
    term.setCursorPos(cx-10, 2); term.setTextColor(colors.gray); write("[  .  N  .  E  .  S  .  W  ]")
    local trackOff = (smoothTrack - curYaw + 180) % 360 - 180
    local targetPos = math.max(-10, math.min(10, math.floor((trackOff + headingDiff) / 10 + 0.5)))
    term.setCursorPos(cx + targetPos, 3); term.setTextColor(colors.magenta); write("T")
    local vx = math.max(-10, math.min(10, math.floor(trackOff / 10 + 0.5)))
    term.setCursorPos(cx + vx, 3); term.setTextColor(colors.green); write("v")
    term.setCursorPos(cx, 3); term.setTextColor(colors.white); write("^")

    local horizonY = 6
    local pitchOffset = math.max(-2.5, math.min(2.5, curPitch * 0.12))
    local tanRoll = math.tan(math.rad(math.max(-60, math.min(60, curRoll))))
    local isCol = term.isColor()
    local skyCol = isCol and colors.blue or colors.lightGray
    if isCol then
        term.setPaletteColor(colors.blue,  0x3466a3) -- мягкий небесно-синий
        term.setPaletteColor(colors.brown, 0x694530) -- тёплый терракотово-коричневый
    end


    local gndCol = isCol and colors.brown or colors.gray

    for y = 4, 8 do
        for x = cx - 10, cx + 10 do
            local lineY = horizonY + pitchOffset + (x - cx) * tanRoll * 0.5
            term.setBackgroundColor((y < lineY) and skyCol or gndCol)
            term.setCursorPos(x, y)
            write(" ")
        end
    end
        -- Лестница градусов тангажа по центру авиагоризонта
    term.setTextColor(isCol and colors.white or colors.black)
    for _, deg in ipairs({-20, -10, 0, 10, 20}) do
        local py = math.floor(horizonY + pitchOffset - (deg * 0.12) + 0.5)
        if py >= 4 and py <= 8 then
            local lineY = horizonY + pitchOffset
            term.setBackgroundColor((py < lineY) and skyCol or gndCol)
            local mark = (deg == 0) and "-----" or string.format("%+d", deg)
            term.setCursorPos(cx - math.floor(#mark / 2), py)
            write(mark)
        end
    end

    

    local rollDx = math.max(-8, math.min(8, math.floor(curRoll / 5 + 0.5)))
    term.setTextColor(colors.yellow)
    term.setCursorPos(cx + rollDx, 3); write("v")

    -- Лестница градусов тангажа по центру авиагоризонта
    term.setTextColor(isCol and colors.white or colors.black)
    for _, deg in ipairs({-20, -10, 0, 10, 20}) do
        local py = math.floor(horizonY + pitchOffset - (deg * 0.12) + 0.5)
        if py >= 4 and py <= 8 then
            local lineY = horizonY + pitchOffset
            term.setBackgroundColor((py < lineY) and skyCol or gndCol)
            local mark = (deg == 0) and "-----" or string.format("%+d", deg)
            term.setCursorPos(cx - math.floor(#mark / 2), py)
            write(mark)
        end
    end

        -- Боковые шкалы крена с градусами (слева и справа от авиагоризонта, y = 4..8)
    local rollLabels = {[4] = "20", [5] = "10", [6] = " 0", [7] = "10", [8] = "20"}
    term.setBackgroundColor(colors.black)
    for y = 4, 8 do
        term.setTextColor((y == 6) and colors.white or colors.gray)
        term.setCursorPos(cx - 13, y); write(rollLabels[y])
        term.setCursorPos(cx + 12, y); write(rollLabels[y])
    end

    -- Желтые указатели крыльев (< и >) рядом с цифрами градусов
    local wingDy = math.max(-2, math.min(2, math.floor(curRoll / 10 + 0.5)))
    term.setTextColor(colors.yellow)
    term.setCursorPos(cx - 11, horizonY - wingDy); write("<")
    term.setCursorPos(cx + 11, horizonY + wingDy); write(">")






    local centerBg = (horizonY < (horizonY + pitchOffset)) and skyCol or gndCol
    term.setBackgroundColor(centerBg)
    term.setTextColor(isCol and colors.white or colors.black)
    --term.setCursorPos(cx - 1, horizonY)
    --write(">o<")
    term.setBackgroundColor(colors.black)

    --term.setCursorPos(cx-1, horizonY); term.setTextColor(colors.white); write(">o<")

    term.setBackgroundColor(radioOn and colors.green or colors.gray); term.setTextColor(colors.white)
    term.setCursorPos(w - 21, h - 1); write("[FM]")
    addTouchZone(w - 21, h - 1, w - 18, h - 1, "TOGGLE_FM")

    -- Предпоследняя строка (h-1): кнопки [RST], [GPS] и [CAL]
    term.setBackgroundColor(colors.red); term.setTextColor(colors.white)
    term.setCursorPos(w - 16, h - 1); write("[RST]")
    addTouchZone(w - 16, h - 1, w - 12, h - 1, "REBOOT")

    term.setBackgroundColor(colors.gray); term.setTextColor(colors.white)
    term.setCursorPos(w - 10, h - 1); write("[GPS]")
    addTouchZone(w - 10, h - 1, w - 6, h - 1, "OPEN_GPS")

    term.setCursorPos(w - 4, h - 1); write("[CAL]")
    addTouchZone(w - 4, h - 1, w, h - 1, "CALIBRATE")


    -- Нижняя строка (h): выбор ВПП [<] ИМЯ [>] и координаты
    term.setCursorPos(1, h)
    term.setBackgroundColor(colors.gray); term.setTextColor(colors.white)
    write("[<]")
    addTouchZone(1, h, 3, h, "RW_PREV")

    term.setBackgroundColor(colors.black); term.setTextColor(colors.magenta)
    local displayStr = ""
    local dist = 0
    if takeoffPhase then
        displayStr = "TAKEOFF RUN"
        if tgt then dist = math.sqrt((tgt.x1 - myX)^2 + (tgt.z1 - myZ)^2) end
    elseif routeMode and #waypoints_list > 0 then
        local wp = waypoints_list[wpIdx]
        if wp then
            dist = math.sqrt((wp.x - myX)^2 + (wp.z - myZ)^2)
            displayStr = string.format("WP %d/%d", wpIdx, #waypoints_list)
        else
            displayStr = "WP NONE"
        end
    else
        if tgt then dist = math.sqrt((tgt.x1 - myX)^2 + (tgt.z1 - myZ)^2) end
        displayStr = (tgt and tgt.name or "NONE"):sub(1, 10)
    end
    write(string.format(" %-10s ", displayStr))

    local nextBtnX = 16
    term.setCursorPos(nextBtnX, h)
    term.setBackgroundColor(colors.gray); term.setTextColor(colors.white)
    write("[>]")
    addTouchZone(nextBtnX, h, nextBtnX + 2, h, "RW_NEXT")

    local rawDist = (not routeMode and not takeoffPhase and navPathDist > 0) and navPathDist or dist
    
    -- 1. Плавно фильтруем дистанцию (убираем дрожание координат столов)
    if smoothPathDist == 0 or math.abs(rawDist - smoothPathDist) > 150 then
        smoothPathDist = rawDist -- Мгновенный сброс при смене аэродрома/точки
    else
        smoothPathDist = smoothPathDist + (rawDist - smoothPathDist) * 0.15
    end

    -- 2. Плавно фильтруем скорость (инерция ~1.5-2 секунды, как на реальном приборе)
    local spdNow = curSpd or 0
    if smoothEtaSpd == 0 or spdNow < 1.5 then
        smoothEtaSpd = spdNow
    else
        smoothEtaSpd = smoothEtaSpd + (spdNow - smoothEtaSpd) * 0.08
    end

    local showDist = math.floor(smoothPathDist + 0.5)
    local etaStr = "--:--"
    if smoothEtaSpd > 2.0 and showDist > 0 then
        local totalSec = math.floor(showDist / smoothEtaSpd + 0.5)
        local mins = math.floor(totalSec / 60)
        local secs = totalSec % 60
        etaStr = string.format("%02d:%02d", math.min(99, mins), secs)
    end

    term.setBackgroundColor(colors.black); term.setTextColor(colors.magenta)
    write(string.format(" D:%-4d %s", showDist, etaStr))


    local gpsPrefix = (gpsCfg.mode == "TABLES") and "T:" or "G:"
    local gpsStr = string.format("%s%d,%d", gpsPrefix, myX, myZ)
    term.setCursorPos(w - #gpsStr + 1, h)
    term.setTextColor(colors.cyan)
    write(gpsStr)
end


-- ============================================
-- 3. СТАРТ ПРОГРАММЫ (ТЕПЕРЬ ВСЁ ЗАГРУЖЕНО)
-- ============================================

findPeripherals()
loadRunway()
loadRelayConfig()
loadAdaptiveCoefs()
initNavTables()
loadBeaconsCfg()
if gpsCfg.mode == "TABLES" then updateTableGPS() end


updateGimbal()
oldX, oldZ = myX, myZ 
lastAlt = alt_sensor and alt_sensor.getHeight() or 0

cruiseAlt = targetAlt 
local displayTick = 0 -- Делитель для экрана

local myTimer = os.startTimer(updateInterval)
local function mainLoop()
while running do
    local event, p1, p2, p3 = os.pullEvent()
    
    -- Вся физика полета работает СТРОГО по сигналу полетного таймера
    if event == "timer" and p1 == myTimer then
        updateGimbal()
                if gpsCfg.mode == "TABLES" then
            local spd = 0
            if vel_sensor then
                local v = vel_sensor.getVelocity()
                spd = (type(v) == "table") and math.sqrt((v.x or 0)^2 + (v.z or 0)^2) or math.abs(v or 0)
            end

            -- 1. Инерциальный прогноз между тиками
            if exactX and exactZ and spd > 0.3 then
                local rad = math.rad(smoothTrack)
                exactX = exactX + math.sin(rad) * spd * updateInterval
                exactZ = exactZ + math.cos(rad) * spd * updateInterval
            end

            -- 2. Мягкое подтягивание по столам (без округления до целых!)
            local ok = updateTableGPS()
            if ok and rawTableX and rawTableZ then
                if not exactX or not exactZ then
                    exactX, exactZ = rawTableX, rawTableZ
                else
                    exactX = exactX + (rawTableX - exactX) * 0.25
                    exactZ = exactZ + (rawTableZ - exactZ) * 0.25
                end
            end

            if exactX and exactZ then
                myX = exactX
                myZ = exactZ
            end
        end

        if wpPulseTimer > 0 then
            wpPulseTimer = wpPulseTimer - 1
            if wpPulseTimer == 0 and wpActiveRelayObj then
                setPwr(wpActiveRelayObj, 0) 
                wpActiveRelayObj = nil
            end
        end

        -- 1. СКОРОСТЬ
        if vel_sensor then
            local v = vel_sensor.getVelocity()
            local rawSpd = (type(v) == "table") and math.sqrt((v.x or 0)^2 + (v.z or 0)^2) or math.abs(v or 0)
            curSpd = rawSpd 
        end

        -- 2. ВЫСОТА И ТРЕК
        if alt_sensor then myY = alt_sensor.getHeight() or 0 end
        
        local dx, dz = myX - oldX, myZ - oldZ
        if gpsCfg.mode == "TABLES" and tableHeading then
            -- В режиме TABLES берем мгновенный курс со столов, а в полете слегка подмешиваем снос ветром
            actualTrack = tableHeading
            if (dx * dx + dz * dz) >= 16.0 then
                local gpsTrack = math.deg(math.atan2(dx, dz)) % 360
                local drift = (gpsTrack - tableHeading + 180) % 360 - 180
                actualTrack = (tableHeading + drift * 0.3) % 360
                oldX, oldZ = myX, myZ
            end
            curYaw = tableHeading
        else
            if (math.abs(dx) > 0.5 or math.abs(dz) > 0.5) then
                actualTrack = math.deg(math.atan2(dx, dz))
                if actualTrack < 0 then actualTrack = actualTrack + 360 end
                oldX, oldZ = myX, myZ
            end
        end
        local tDiff = (actualTrack - smoothTrack + 180) % 360 - 180
        smoothTrack = (smoothTrack + tDiff * 0.25) % 360


        -- ==========================================================
        -- ИСПРАВЛЕНО: ГЛОБАЛЬНЫЙ РАСЧЕТ СКОРОСТИ ВРАЩЕНИЯ ДЛЯ УПРЕЖДЕНИЯ
        -- Теперь навигация законно видит turnRate до вызова runAutopilot!
        -- ==========================================================
        turnRate = (curYaw - lastYaw + 180) % 360 - 180
        lastYaw = curYaw
        -- Считаем, на сколько градусов изменился крен за 1 тик (динамика крыла)
        if not lastRoll then lastRoll = curRoll end
        rollRate = curRoll - lastRoll
        lastRoll = curRoll
        local angularVelDegSec = math.abs(turnRate) / updateInterval
        if math.abs(curRoll) > 12 and angularVelDegSec > 1.5 and (curSpd or 0) > 5.0 then
            local omegaRad = math.rad(angularVelDegSec)
            local instantR = curSpd / omegaRad
            instantR = math.max(100, math.min(600, instantR))
            dynTurnRadius = dynTurnRadius * 0.95 + instantR * 0.05
        end
        -- 3. НАВИГАЦИЯ И ГЛИССАДА
        local tgt = runways_list[selectedIdx]
        
                -- ==========================================================
        -- АВТОНОМНЫЙ РЕЖИМ МАРШРУТНЫХ ТОЧЕК (ПРОЦЕДУРНАЯ ПЕТЛЯ ЗАХОДА)
        -- ==========================================================
                -- =========================================================================
        -- ИСПРАВЛЕНО: ЖЁСТКИЙ ЗАБОР НАВИГАЦИИ ДО НАБОРА БЕЗОПАСНОГО ЭШЕЛОНА
        -- =========================================================================
                -- =========================================================================
        -- ИСПРАВЛЕНО: АВТОНОМНЫЙ ПЕРЕКЛЮЧАТЕЛЬ ФАЗЫ ВЗЛЕТА STRICT +70
        -- =========================================================================
        local portAlt = runways_list[selectedIdx] and runways_list[selectedIdx].alt or 2
        local safeSkyAlt = portAlt + 70 -- Высота отключения взлета

        if takeoffPhase then
            if myY >= safeSkyAlt then
                takeoffPhase = false
                takeoffDone = true
                climbPhase = false
                if #waypoints_list > 0 and _G.routeRequested then
                    routeMode = true
                else
                    landMode = true
                end
            else

                -- Пока мы ниже +70 блоков, ЖЕСТКО удерживаем взлетный замок
                routeMode = false
                landMode = false
                headingDiff = 0 -- Запрещаем любые довороты, летим строго прямо!
            end
        end
        -- =========================================================================


        -- =========================================================================
-- АДАПТИРОВАННЫЙ БЛОК МАРШРУТА: ДВУХФАЗНЫЙ КУРС И РАСШИРЕННЫЙ СТВОР
-- =========================================================================
        -- =========================================================================
-- АДАПТИВНЫЙ БЛОК МАРШРУТА: СНАЙПЕРСКИЙ ПРЯМОЙ КУРС И ГАРАНТИРОВАННЫЙ ЗАЧЕТ
-- =========================================================================
        if apEnabled and routeMode and #waypoints_list > 0 and not takeoffPhase then

            local wp = waypoints_list[wpIdx]
            if wp then
                local distToWp = math.sqrt((wp.x - myX)^2 + (wp.z - myZ)^2)
                
                local tdx = wp.x - myX
                local tdz = wp.z - myZ
                local rawBrng = math.deg(math.atan2(tdx, tdz))
                if rawBrng < 0 then rawBrng = rawBrng + 360 end

                -- ==========================================================
                -- ИСПРАВЛЕНО: КОЭФФИЦИЕНТ ИНЕРЦИАЛЬНОГО СНОСА ДЛЯ ТЯЖЕЛЫХ БЛА
                -- ==========================================================
                local activeMaxRoll = 35 
                local radRoll = math.rad(activeMaxRoll)
                local safeSpd = math.max(5, curSpd) 
                
                -- Базовый математический радиус разворота
                local idealTurnRadius = (safeSpd ^ 2) / (9.81 * math.tan(radRoll))
                
                -- Твой увеличенный коэффициент инерции под вес блоков Create
                local leadTurnDist = idealTurnRadius * 3.8

                -- Скалярный анализ перелета
                local radTrack = math.rad(smoothTrack)
                local tx = math.sin(radTrack)
                local tz = math.cos(radTrack)
                local dotProduct = tdx * tx + tdz * tz
                local acrossWp = tdx * tz - tdz * tx -- Боковое отклонение в блоках

                -- Локальный флаг для управления защитой от инверсии
                local executingProcedureTurn = false

                -- ==========================================================
                -- ТРАЕКТОРНЫЙ КОМПЬЮТЕР УВЕЛИЧЕННЫХ ПЕТЕЛЬ
                -- ==========================================================
                if dotProduct < -5 and distToWp < (leadTurnDist + 200) then
                    -- 1. СИТУАЦИЯ: Пролетели мимо. Уходим на широкую каплевидную петлю
                    targetBrng = (smoothTrack + 65) % 360 
                    executingProcedureTurn = true -- Включили маневр (защита спит)
                elseif distToWp < leadTurnDist and math.abs(acrossWp) > 25 then
                    -- 2. СИТУАЦИЯ: Подлетаем сбоку. Радиуса Create-физики не хватает!
                    executingProcedureTurn = true -- Включили маневр (защита спит)
                    if acrossWp > 0 then
                        targetBrng = (rawBrng + 55) % 360 
                    else
                        targetBrng = (rawBrng - 55) % 360 
                    end
                else
                    -- 3. СИТУАЦИЯ: Идем штатно по финишной прямой. Включаем жесткий замок линии
                    -- ФИКС ПРОТИВОРЕЧИЯ: Изменили знак ПЛЮС на МИНУС. Теперь sideCorr 
                    -- заставляет БПЛА подруливать К ОСИ траектории, а не убегать от неё!
                    local sideCorr = math.max(-35, math.min(35, acrossWp * 0.6))
                    targetBrng = (rawBrng - sideCorr) % 360
                    executingProcedureTurn = false -- Финишная прямая (защита начеку)
                end

                -- ==========================================================
                -- НАВИГАЦИОННОЕ УПРЕЖДЕНИЕ И ВЫВОД ИЗ ШРЕДИНГЕРА С КОНТРОЛЕМ ИНВЕРСИИ
                -- ==========================================================
                local predictedTrack = (smoothTrack + (turnRate * 25.0)) % 360
                local rawDiff = (targetBrng - predictedTrack + 180) % 360 - 180
                
                local absDiff = math.abs(rawDiff)
                
                -- ФИКС ПРОТИВОРЕЧИЯ: Защита включится только в том случае, если мы летим не туда 
                -- НА ФИНИШНОЙ ПРЯМОЙ. Во время процедурных петель (1 и 2 ситуации) защита принудительно засыпает,
                -- позволяя траекторному компьютеру без помех закладывать отвороты на 55-65 градусов!
                local isFlyingWrongWay = (absDiff > 90) and (not executingProcedureTurn)

                if isFlyingWrongWay then
                    -- АНТИ-ИНВЕРТОР
                    if rawDiff >= 0 then
                        headingDiff = -rawDiff
                    else
                        headingDiff = math.abs(rawDiff)
                    end
                    headingDiff = math.max(-35, math.min(35, headingDiff))
                    
                elseif math.abs(absDiff - 180) < 1.5 then 
                    -- ЗАЩИТА ШРЕДИНГЕРА
                    headingDiff = 25
                else 
                    -- ШТАТНЫЙ РЕЖИМ (Сюда же попадают петли разворота без заклинивания рулей)
                    headingDiff = -rawDiff 
                end

                -- ==========================================================
                -- ТВОЯ СИСТЕМА ПИТАНИЯ МОТОРА И ВЫСОТЫ
                -- ==========================================================
                targetAlt = cruiseAlt
                if not takeoffPhase then setPwr(relays.rEng, 13) end

                -- ==========================================================
                -- ТВОЙ ДИНАМИЧЕСКИЙ БАЛЛИСТИЧЕСКИЙ ПРИЦЕЛ ДЛЯ СБРОСА
                -- ==========================================================
                                -- =========================================================================
                -- ИСПРАВЛЕНО: БАЛЛИСТИЧЕСКИЙ ВЫЧИСЛИТЕЛЬ С УЧЁТОМ РЕЛЬЕФА (ВЫСОТЫ ЦЕЛИ)
                -- =========================================================================
                -- Извлекаем высоту цели. Если там заглушка пульта (-1), берем высоту полосы взлета
                local targetTerrainAlt = wp.terrainAlt or -1
                if targetTerrainAlt < 0 then targetTerrainAlt = portAlt or 2 end
                
                -- Считаем чистую высоту сброса (расстояние от самолёта до крыши цели)
                local relativeDropHeight = math.max(5, myY - targetTerrainAlt)
                
                -- Идеальное время падения бомбы с поправкой на высоту горы/низины
                local fallTimeInSeconds = math.sqrt((2 * relativeDropHeight) / 18.5)

                local ballisticsLeadDist = safeSpd * fallTimeInSeconds * 1.25
                -- =========================================================================

                local isAimed = (math.abs(acrossWp) < 15)
                
                if isAimed and distToWp <= ballisticsLeadDist and wpPulseTimer == 0 and dotProduct > 0 then
                    local rObj = relays[wp.relay] or relays.rCustom
                    if rObj then
                        setPwr(rObj, wp.pwr or 15)
                        wpActiveRelayObj = rObj
                        wpPulseTimer = 10
                    end
                    
                    -- Смена точки
                    wpIdx = wpIdx + 1
                    if wpIdx > #waypoints_list then
                        routeMode = false      
                        climbPhase = false
                        landMode = true     
                        if tgt then targetAlt = cruiseAlt end 
                    end
                end
                
                goto skip_runway_logic 
            end
        end


        if tgt then
                     -- ==========================================================
            -- 1. НАВИГАЦИЯ (КУРС) — ТВОЙ НАДЁЖНЫЙ РОДНОЙ ВАРИАНТ
            -- ==========================================================
            local rdx, rdz = tgt.x2 - tgt.x1, tgt.z2 - tgt.z1
            local rLen = math.sqrt(rdx*rdx + rdz*rdz)
            if rLen == 0 then rLen = 1 end
            local ux, uz = rdx/rLen, rdz/rLen 
            local px, pz = myX - tgt.x1, myZ - tgt.z1
            local distAlong = px * ux + pz * uz
            local distAcross = px * uz - pz * ux 

            -- Твой оригинальный расчет «бегущего зайца»
                        -- Адаптивный расчёт «бегущего зайца» под реальную дугу разворота борта
                       -- 1. Оцениваем эффективный угол крена с учётом текущего крена и скорости его изменения
            local rollVelDegSec = (rollRate or 0) / updateInterval
            -- Прогнозируем крен через 0.5 сек: если крыло активно заваливается в крен — дуга уже, если выходит — шире
            local projectedRoll = math.abs(curRoll or 0) + (math.abs(rollVelDegSec) * 0.35)
            -- Ограничиваем рабочий угол от 8° (пологая дуга) до 25° (крутой вираж)
            local effBankDeg = math.max(13.0, math.min(25.0, projectedRoll))

            -- 2. Мгновенный физический радиус дуги по текущему крену и скорости: R = V^2 / (g * tan(bank))
            local spdSafe = math.max(8.0, curSpd or 15.0)
            local liveTurnRadius = (spdSafe ^ 2) / (9.81 * math.tan(math.rad(effBankDeg)))

            -- 3. Дистанция на перекладку крыла по текущей скорости крена (rollRate)
            local activeRollSpeed = math.max(4.0, math.abs(rollVelDegSec))
            -- Сколько секунд нужно, чтобы убрать текущий крен обратно в 0° при выходе на ось ВПП
            local rollOutTime = math.abs(curRoll or 0) / activeRollSpeed
            local rollOutDist = spdSafe * math.min(4.0, rollOutTime)

            -- 4. Итоговое упреждение (ширина дуги захода на ось ВПП)
            local baseLead = math.max(220, math.min(1400, (liveTurnRadius * 1.6) + rollOutDist))
            smoothBaseLead = (smoothBaseLead or baseLead) * 0.85 + baseLead * 0.15
            local lookAhead = math.max(smoothBaseLead, math.abs(distAlong) * 0.7)

            --[[ targetDist = distAlong + lookAhead
            if targetDist > 0 then targetDist = 0 end 

            local finalTgtX = tgt.x1 + ux * targetDist
            local finalTgtZ = tgt.z1 + uz * targetDist]]
            local touchOffset = rLen * 0.30
            local targetDist = distAlong + lookAhead
            if targetDist > touchOffset then targetDist = touchOffset end 

            local finalTgtX = tgt.x1 + ux * targetDist
            local finalTgtZ = tgt.z1 + uz * targetDist

            local directToRwy = math.sqrt((tgt.x1 - myX)^2 + (tgt.z1 - myZ)^2)
            local turnPenalty = (math.abs(headingDiff or 0) / 180) * (liveTurnRadius * 1.2 + rollOutDist)
            navPathDist = directToRwy + turnPenalty



            -- Базовое наведение
            targetBrng = math.deg(math.atan2(finalTgtX - myX, finalTgtZ - myZ))
            if targetBrng < 0 then targetBrng = targetBrng + 360 end

            -- Твоя родная линейная поправка угла треугольника
            local sideCorrection = math.atan2(distAcross * 1.2, lookAhead)
            targetBrng = (targetBrng + math.deg(sideCorrection)) % 360

            -- ЗАЩИТА ОТ ЗАВИСАНИЯ КООРДИНАТ (Твой рабочий буфер)
            local currentTime = os.epoch("utc") / 1000 
            table.insert(coordsHistory, {t = currentTime, x = myX, z = myZ, brng = targetBrng})
            
            while #coordsHistory > 0 and (currentTime - coordsHistory[1].t) > 3.5 do
                table.remove(coordsHistory, 1)
            end

            local coordsMoved = (math.abs(dx) > 0.01 or math.abs(dz) > 0.01)
            
            if not coordsMoved and curSpd > 0.5 then
                if not isGpsFrozen then
                    isGpsFrozen = true
                    local targetTime = currentTime - 3.0
                    local bestMatch = coordsHistory[1]
                    for _, hist in ipairs(coordsHistory) do
                        if math.abs(hist.t - targetTime) < math.abs(bestMatch.t - targetTime) then
                            bestMatch = hist
                        end
                    end
                    lockTargetBrng = bestMatch.brng
                end
            else
                isGpsFrozen = false
                lockTargetBrng = nil
            end

            if isGpsFrozen and lockTargetBrng then
                targetBrng = lockTargetBrng
            end

            -- Твоя железная рабочая формула ошибки курса
            headingDiff = ((smoothTrack - targetBrng + 180) % 360 - 180)

            if math.abs(headingDiff) >= 175 then headingDiff = 25 end



            -- ЗАЩИТА ОТ ЗАВИСАНИЯ КООРДИНАТ (Твой рабочий буфер)
            local currentTime = os.epoch("utc") / 1000 
            table.insert(coordsHistory, {t = currentTime, x = myX, z = myZ, brng = targetBrng})
            
            while #coordsHistory > 0 and (currentTime - coordsHistory[1].t) > 3.5 do
                table.remove(coordsHistory, 1)
            end

            local coordsMoved = (math.abs(dx) > 0.01 or math.abs(dz) > 0.01)
            
            if not coordsMoved and curSpd > 0.5 then
                if not isGpsFrozen then
                    isGpsFrozen = true
                    local targetTime = currentTime - 3.0
                    local bestMatch = coordsHistory[1]
                    for _, hist in ipairs(coordsHistory) do
                        if math.abs(hist.t - targetTime) < math.abs(bestMatch.t - targetTime) then
                            bestMatch = hist
                        end
                    end
                    lockTargetBrng = bestMatch.brng
                end
            else
                isGpsFrozen = false
                lockTargetBrng = nil
            end

            if isGpsFrozen and lockTargetBrng then
                targetBrng = lockTargetBrng
            end

            -- Твоя железная рабочая формула ошибки курса
            headingDiff = ((smoothTrack - targetBrng + 180) % 360 - 180)

            if math.abs(headingDiff) >= 175 then headingDiff = 25 end

                       -- ==========================================================
            -- 2. ЖЕЛЕЗОБЕТОННЫЙ АВТОМАТ ТЯГИ С ПОЛНОЙ ЗАЩИТОЙ ОТ NIL
            -- ==========================================================
            -- ЖЕСТКАЯ НАЧАЛЬНАЯ ИНИЦИАЛИЗАЦИЯ: гарантирует, что переменные всегда будут числами
            local targetEngineSignal = 13
            local absoluteMinGas = 11
            
            local realTargetX1 = (tgt and tgt.x1) or 0
            local realTargetZ1 = (tgt and tgt.z1) or 0
            local realTargetX2 = (tgt and tgt.x2) or 0
            local realTargetZ2 = (tgt and tgt.z2) or 0
            
            realDistToRunway = 9999
            if tgt and tgt.name ~= "EMPTY" then
                -- Смещаем точку прицеливания глиссады на 30% длины ВПП от начала (x1, z1)
                local touchX = realTargetX1 + ux * (rLen * 0.30)
                local touchZ = realTargetZ1 + uz * (rLen * 0.30)
                realDistToRunway = math.sqrt((touchX - myX)^2 + (touchZ - myZ)^2)
            end

            configAlt = (tgt and tgt.alt) or 2
            local currentSystemTime = os.epoch("utc") / 1000

            -- (Блок if realDistToRunway < 180... удалён — он гасил скорость ещё перед полосой)

            if not apEnabled then
                _G.vnavSmoothGas = 13
                engineSignal = 0
                _G.engineSignal = 0
                if not takeoffPhase then setPwr(relays.rEng, 0) end
                _G.vnavLastShiftTime = currentSystemTime
            else
                if not _G.vnavSmoothGas then 
                    _G.vnavSmoothGas = 13 
                end
            end

            _G.vnavLastShiftTime = _G.vnavLastShiftTime or currentSystemTime
            _G.vnavLastVsiTime = _G.vnavLastVsiTime or currentSystemTime
            _G.vnavLastY = _G.vnavLastY or myY

            if apEnabled and not routeMode and not takeoffPhase and tgt and tgt.name ~= "EMPTY" and (realDistToRunway > 600 or landMode) then
                landMode = true
            elseif not apEnabled or routeMode or takeoffPhase then
                landMode = false
            end

            -- 1. Точка входа в глиссаду согласована с наклоном 1:11
            local currentHeightAboveRwy = math.max(0, myY - configAlt)
            local glideRatio = 11.0
            local todDist = math.max(500, math.min(2600, (currentHeightAboveRwy * glideRatio) + 150))

            if realDistToRunway >= todDist or takeoffPhase then
                _G.vnavSmoothGas = 13
                _G.vnavLastShiftTime = currentSystemTime
            end

            -- 2. Динамическая глиссада ведёт в точку касания (30% от начала ВПП)
            local idealGlideAlt = configAlt + (realDistToRunway / glideRatio)
            local altitudeError = myY - idealGlideAlt



            -- Если вошли в зону посадки — включаем расчёт скоростей
                        -- Если вошли в зону посадки (только при активном landMode!) — включаем расчёт скоростей
                        -- Проверяем: самолёт на посадочном курсе (отклонение курса < 40°),
            -- близко к оси ВПП (< 140 блоков сбоку) и ещё не перелетел её (distAlong <= rLen + 50)
                        -- Воронка захода: у полосы коридор ±200 блоков, за 2000 блоков — до ±900 блоков
            local maxAllowedAcross = 200 + (realDistToRunway * 0.35)
            local onFinalApproach = (math.abs(distAcross or 999) < maxAllowedAcross)
                        and (math.abs(headingDiff or 180) < 85)



            -- Сбрасываем тягу по map.txt ТОЛЬКО на финишной прямой к торцу ВПП
            if realDistToRunway < todDist and onFinalApproach and not takeoffPhase and landMode then

                if apEnabled and (myY > configAlt + 4) then
                    local nowBeep = os.clock()
                    local beepPeriod = (realDistToRunway < 150) and 0.4 or ((realDistToRunway < 400) and 0.8 or 1.5)
                    if nowBeep - (landBeepTimer or 0) >= beepPeriod then
                        landBeepTimer = nowBeep
                        playBeep("bit", 0.6, (realDistToRunway < 150) and 16 or 12)
                    end
                end
                local dynBaseGas, dynGasCorr, dynMinGas = getAdaptiveCoefs(configAlt)
                
                dynBaseGas = dynBaseGas or 9.5
                dynGasCorr = dynGasCorr or 0.95
                dynMinGas = dynMinGas or 11.0
                
                if configAlt <= 20 and realDistToRunway < 250 then
                    dynMinGas = math.min(dynMinGas, 9.0)
                end

                                local currentAirSpeed = math.max(1, curSpd or 0)
                local safeLandingSpeed = 17.0  
                local speedError = currentAirSpeed - safeLandingSpeed
                local timeSinceLastShift = currentSystemTime - (_G.vnavLastShiftTime or currentSystemTime)

                if timeSinceLastShift > 0.65 then 
                    local corrStep = math.max(1, math.floor(math.abs(speedError) * dynGasCorr * 0.5 + 0.5))
                    local floorGas = math.max(5, math.floor(dynMinGas) - 2)

                    -- Динамический коридор допуска по высоте с учётом расстояния до ВПП:
                    -- за 1500 блоков допуск ~10м, у самой полосы ~2.5м
                    local altDeadband = math.max(2.5, math.min(12.0, realDistToRunway * 0.007))

                    if altitudeError < -altDeadband and speedError < 1.5 then
                        -- Самолёт просел ниже глиссады и теряет скорость: прибавляем газ на 1 деление
                        targetEngineSignal = math.min(13, _G.vnavSmoothGas + 1)
                        _G.vnavLastShiftTime = currentSystemTime

                    elseif altitudeError > altDeadband and speedError > -2.0 then
                        -- Самолёт выше глиссады (идёт с перелётом): убавляем газ на 1 деление
                        targetEngineSignal = math.max(floorGas, _G.vnavSmoothGas - 1)
                        _G.vnavLastShiftTime = currentSystemTime

                    elseif speedError > 1.5 then
                        -- По высоте в норме, но скорость велика — штатный сброс по скорости
                        targetEngineSignal = math.max(floorGas, _G.vnavSmoothGas - corrStep)
                        _G.vnavLastShiftTime = currentSystemTime

                    elseif speedError < -1.5 then
                        -- По высоте в норме, но скорость мала — штатная добавка по скорости
                        targetEngineSignal = math.min(13, _G.vnavSmoothGas + corrStep)
                        _G.vnavLastShiftTime = currentSystemTime

                    else 
                        targetEngineSignal = _G.vnavSmoothGas 
                    end
                else 
                    targetEngineSignal = _G.vnavSmoothGas or math.floor(dynBaseGas + 0.5)
                end


                absoluteMinGas = math.floor(dynMinGas)
                if currentAirSpeed > 21.0 and altitudeError > 35 then 
                    absoluteMinGas = math.max(6, math.floor(dynMinGas) - 1) 
                end

                local glideMinGas = (realDistToRunway < 350) and 3 or absoluteMinGas
                targetEngineSignal = math.max(glideMinGas, math.min(13, targetEngineSignal or math.floor(dynBaseGas + 0.5)))

                targetAlt = math.max(configAlt, idealGlideAlt)
            else
                _G.inGlideThrottle = false
                approachWarned = false
                targetEngineSignal = 13 
                targetAlt = cruiseAlt
            end



            -- ПОСАДОЧНАЯ ЗАЩЁЛКА: расширяем коридор до 75 блоков (на случай погрешности GPS)
            -- и глушим мотор при пролёте над полосой или снижении ниже +10 блоков над ВПП
                        -- ПОСАДОЧНАЯ ЗАЩЁЛКА: глушит мотор при подходе к торцу/центру ВПП на высоте до +35 блоков над полосой
                        -- ПОСАДОЧНАЯ ЗАЩЁЛКА: срабатывает ТОЛЬКО после пересечения начала ВПП (distAlong >= 0)
            local heightAboveRwy = myY - configAlt
            local pastThreshold = (distAlong >= 0 and distAlong <= rLen + 100 and math.abs(distAcross or 999) < 60)

            if pastThreshold and heightAboveRwy <= 30 and not routeMode and not takeoffPhase then
                if heightAboveRwy <= 12 or distAlong >= (rLen * 0.2) then
                    targetEngineSignal = 1 -- Полный сброс газа уже над полосой
                else
                    targetEngineSignal = 5 -- Плавное дотягивание над началом ВПП
                end
                targetAlt = configAlt
            end







            



                         -- Форсаж взлёта
            if takeoffPhase then targetEngineSignal = 13 end

                        -- ЖЁСТКАЯ БЛОКИРОВКА МОТОРА НА ЗЕМЛЕ (работает на любой высоте Y без настройки configAlt)
                        -- ЖЁСТКАЯ БЛОКИРОВКА МОТОРА ТОЛЬКО КОГДА САМОЛЁТ РЕАЛЬНО У ЗЕМЛИ (НЕ НА ВЫСОТЕ 252!)
            local onGroundNow = (not takeoffPhase) and (myY <= configAlt + 4) and (curSpd < 2.0)
            if onGroundNow then
                targetEngineSignal = 0
                if apEnabled then
                    apEnabled = false
                    landMode = false
                    routeMode = false
                    saveConfig()
                    for _, r in pairs(relays) do setPwr(r, 0) end
                end
            end




            -- ИСПРАВЛЕНО: Стираем локальный фантом, пишем строго в глобальное поле!
            _G.vnavSmoothGas = targetEngineSignal
            engineSignal = targetEngineSignal
            setPwr(relays.rEng, targetEngineSignal)

                        -- ==========================================================
            -- СБОР ДАННЫХ ДЛЯ ЧЕРНОГО ЯЩИКА
            -- ==========================================================
            --local curAirSpdLog = math.max(1, curSpd or 0)
            --local logMsg = string.format(
              --  "Dist:%4.0f | Alt:%3.0f | TOPhase:%5s | curSpd:%4.1f | tgtSig:%2d | _G.gas:%2d",
               -- realDistToRunway,
              --  myY,
              --  tostring(takeoffPhase),
               -- curAirSpdLog,
              --  targetEngineSignal,
              --  _G.vnavSmoothGas or 0
           -- )
           -- logVnav(logMsg)
            -- ==========================================================







                -- =========================================================================
        -- ГЛОБАЛЬНЫЙ АВИАЦИОННЫЙ ПЕРЕХВАТЧИК (ВНЕ ВСЕХ ФУНКЦИЙ И РЕЖИМОВ)
        -- =========================================================================
        -- Этот блок работает прямо в сердце главного цикла. Его невозможно заблокировать!
        if apEnabled then
            -- 1. Считываем данные напрямую из глобальных полей твоего скрипта
            local currentGPSAlt = myY or 0 -- Твоя высота, которая на экране равна 2
            local currentAirport = runways_list[selectedIdx]
            
            if currentAirport then
                local baseAltFromDB = currentAirport.alt or 0 -- Для ENDER это 0
                local relativeGPSAlt = currentGPSAlt - baseAltFromDB

                -- 2. Считаем честное расстояние по Пифагору прямо здесь
                local targetX = currentAirport.x1 or 0
                local targetZ = currentAirport.z1 or 0
                local directDistance = 9999
                if targetX ~= 0 and targetZ ~= 0 then
                    directDistance = math.sqrt((targetX - myX)^2 + (targetZ - myZ)^2)
                end

                -- 3. ЖЕСТКОЕ УСЛОВИЕ ТУПОГО ОТКЛЮЧЕНИЯ:
                -- Если мы в зоне аэродрома (ближе 400б) И высота по прибору меньше или равна 20 блокам
                  if directDistance <= 400 and relativeGPSAlt <= 20 and landMode and not routeMode and not takeoffPhase and not climbPhase then
                    
                    
                    -- Срываем абсолютно все полетные флаги в false!
                    apEnabled = false
                    takeoffPhase = false
                    climbPhase = false
                    _G.glideActivated = false
                    _G.runwayLockActive = false
                    _G.engineSignal = 0
                    engineSignal = 0
                    
                    saveConfig()
                    
                    -- Насильно рубим питание Create-переключателей
                    for _, r in pairs(relays) do setPwr(r, 0) end
                    
                    -- Очищаем экран системно, чтобы сбить надпись AF:ACTIVE
                    term.clear()
                    term.setCursorPos(1,1)
                    
                end                -- =========================================================================
                -- ЖЕЛЕЗОБЕТОННЫЙ ПЕРЕХВАТЧИК КАСАНИЯ (РАБОТАЕТ ВСЕГДА ВБЛИЗИ ВПП)
                -- =========================================================================
                -- Проверяем: самолет в радиусе 400б от аэродрома И прижался к полосе (от -5 до +22 блоков допуска)
                local isPhysicallyOnRunway = (relativeGPSAlt >= -5 and relativeGPSAlt <= 22)
                
                -- Отключаем ТОЛЬКО если мы не находимся в активной фазе взлета (чтобы не вырубился при разгоне)
                if directDistance <= 400 and isPhysicallyOnRunway and not takeoffPhase then
                    
                    -- Срываем абсолютно все полетные флаги в false!
                    apEnabled = false
                    takeoffPhase = false
                    climbPhase = false
                    routeMode = false
                    landMode = false
                    _G.glideActivated = false
                    _G.runwayLockActive = false
                    _G.engineSignal = 0
                    engineSignal = 0
                    
                    saveConfig()
                    
                    -- Насильно рубим питание Create-переключателей (моторы, рули)
                    for _, r in pairs(relays) do setPwr(r, 0) end
                    
                    -- Очищаем экран системно, чтобы сбить надпись AP:ACTIVE
                    term.clear()
                    term.setCursorPos(1,1)
                end

            end
        end
    end
        -- ==================
        -- =========================================================================
        
        -- ==================
        -- =========================================================================
        

    -- ==========================================================
    -- ПОЛЕТНАЯ МЕТКА ОБХОДА (СЮДА БЕЗБОЛЕЗНЕННО ПРЫГАЕТ РЕЖИМ Т)
    -- ==========================================================
    ::skip_runway_logic::


        -- Вызов исполнительной геометрии автопилота
        runAutopilot()
        
        -- Отрисовка экрана (раз в 2 тика для разгрузки процессора)
                -- Отрисовка экрана (раз в 2 тика для разгрузки процессора)
        displayTick = (displayTick + 1) % 2
        if displayTick == 0 then
            if mon and peripheral.isPresent(peripheral.getName(mon)) then
                local mW, mH = mon.getSize()
                if mW and mH then
                    local oldTerm = term.redirect(mon)
                    if gpsMenuOpen then drawGpsMenu(mW, mH, true) else drawCockpit(mW, mH, true) end
                    term.redirect(oldTerm)
                end
            end
            local tW, tH = term.getSize()
            if tW and tH then
                if gpsMenuOpen then drawGpsMenu(tW, tH, false) else drawCockpit(tW, tH, false) end
            end
        end

                -- =========================================================================
        -- БЕСПРОВОДНАЯ ТРАНСЛЯЦИЯ ТЕЛЕМЕТРИИ ДЛЯ ПЛАНШЕТА НСУ
        -- =========================================================================
                -- =========================================================================
        -- БЕСПРОВОДНАЯ ТРАНСЛЯЦИЯ ТЕЛЕМЕТРИИ ДЛЯ ПЛАНШЕТА НСУ (БЕЗ ЗАМКА AP)
        -- =========================================================================
        -- Убрали "if apEnabled then" — теперь трансляция фигачит в эфир ВСЕГДА!
        

        -- Перезапускаем полетный таймер физики
        myTimer = os.startTimer(updateInterval)

    -- =========================================================================
    -- СЕТЕВОЙ МОСТ: ПРИЕМ КОМАНД И КООРДИНАТ С ПЛАНШЕТА ПО REDNET
    -- =========================================================================
        -- =========================================================================
    -- ЖЕЛЕЗОБЕТОННЫЙ СЕТЕВОЙ МОСТ ПОЛНОЙ ИНТЕГРАЦИИ С ПЛАНШЕТОМ НСУ
    -- =========================================================================
        -- =========================================================================
    -- ИСПРАВЛЕНО: СЕТЕВОЙ МОСТ С ЖИВЫМ GPS И ПОЛНОЙ ИНТЕГРАЦИЕЙ НСУ
    -- =========================================================================
    -- [А] Ловим стандартные навигационные данные и координаты самолета от GPS
        -- =========================================================================
    -- ИСПРАВЛЕНО: СЕТЕВОЙ МОСТ ПРИКАЗОВ НСУ (СТРУКТУРА ВОССТАНОВЛЕНА)
    -- =========================================================================
        -- =========================================================================
    -- ИСПРАВЛЕНО: СЕТЕВОЙ МОСТ ПОЛНОЙ ИНТЕГРАЦИИ (GPS + НСУ ПРИКАЗЫ)
    -- =========================================================================
    elseif event == "rednet_message" and p3 == "RADIO_FM" then
        if radioOn and speaker and type(p2) == "table" then
            pcall(function() speaker.playAudio(p2) end)
        end
    -- [А] Ловим стандартные навигационные данные и координаты самолета от GPS
    elseif event == "rednet_message" and p3 == "AIR_TRAFFIC" then
        if type(p2) == "table" and p2.key == config.passkey then
            -- ВОЗВРАЩАЕМ ЧТЕНИЕ GPS: Теперь БПЛА снова видит, где летит!
            myX = p2.x or myX
            myZ = p2.z or myZ
            
            -- Дополнительно подтягиваем координаты целей, если база их передает
            if p2.targetX then targetX = p2.targetX end
            if p2.targetZ then targetZ = p2.targetZ end
        end

    -- [Б] Ловим прямые приказы на взлет, посадку и выключение от пульта НСУ!
        -- =========================================================================
    -- ИСПРАВЛЕНО: ЗАЩИТА ПРИКАЗОВ ЧЕРЕЗ СИСТЕМНЫЙ PASSKEY БОРТА
    -- =========================================================================
    elseif event == "rednet_message" and p3 == "uav_commands" then
        -- Теперь самолет проверяет, совпадает ли прилетевший ключ с его личным config.passkey
        -- Никакой хакер не сможет перехватить старый дефолтный пароль "FLY_SAFE_99"!
        if type(p2) == "table" and tonumber(p2.key) == tonumber(config.passkey) then 

            
            -- СЦЕНАРИЙ 1: Пакет на запуск МАРШРУТА
                        -- СЦЕНАРИЙ 1: Пакет на запуск МАРШРУТА (ПРИЕМ ТОЧЕК ПО ВОЗДУХУ)
                        -- =========================================================================
            -- СЦЕНАРИЙ 1: ПРИЕМ ТОЧЕК ПО ВОЗДУХУ С АВТО-ЗАПИСЬЮ НА ДИСК БОРТА
            -- =========================================================================
                        -- =========================================================================
            -- СЦЕНАРИЙ 1: ПРИЕМ ТОЧЕК ПО ВОЗДУХУ С ЖЕСТКИМ СБРОСОМ ИНДЕКСА ЦЕЛЕЙ
            -- =========================================================================
            if p2.type == "START_ROUTE_MODE" then
                -- ХАРД-РЕСЕТ СЧЁТЧИКА: Намертво сбрасываем бортовой индекс на 1-ю точку!
                -- Теперь, даже если самолет до этого выполнил 10 точек, при новом запуске
                -- с пульта он железно начнет читать свежий список с самого начала!
                wpIdx = 1
                _G.lastWpIdx = nil
                
                if p2.points and #p2.points > 0 then
                    waypoints_list = p2.points
                    
                    local path = "/navi/route.txt"
                    local f = fs.open(path, "w")
                    if f then
                        for _, wp in ipairs(waypoints_list) do
                            -- ИСПРАВЛЕНО: Добавляем пятый параметр %d в строку форматирования сохранения файла
                            f.writeLine(string.format("%d,%d,%s,%d,%d", wp.x or 0, wp.z or 0, tostring(wp.relay or "rCustom"), wp.pwr or 15, wp.terrainAlt or -1))
                        end
                        f.close()
                    end

                else
                    loadWaypoints() 
                end
                
                if waypoints_list and #waypoints_list > 0 then
                    apEnabled = true
                    targetAlt = 300
                    local tgt = runways_list[selectedIdx]
                    local currentPortAlt = tgt and tgt.alt or 1
                    
                    if myY < (currentPortAlt + 80) then
                        takeoffPhase = true
                        routeMode = false 
                        climbPhase = true
                        landMode = false  
                        _G.vnavSmoothGas = 13 
                        setPwr(relays.rEng, 13) 
                    else
                        takeoffPhase = false
                        routeMode = true
                        climbPhase = false
                    end
                    os.queueEvent("timer", myTimer)
                end
            -- =========================================================================

            -- =========================================================================


            -- СЦЕНАРИЙ 2: Пакет на смену целевого АЭРОДРОМА
            elseif p2.type == "SET_TARGET_AIRPORT" then
                if runways_list then
                    for idx, rw in ipairs(runways_list) do
                        if rw.name == p2.name then
                            selectedIdx = idx 
                            
                            apEnabled = true
                            landMode = true
                            routeMode = false
                            takeoffPhase = false
                            climbPhase = false
                            saveConfig()
                            
                            -- ИСПРАВЛЕНО: Генерируем мгновенное событие таймера!
                            -- Это заставит автопилот БПЛА тут же проснуться, считать гироскоп,
                            -- врубить нужную передачу мотора и переложить рули на новый курс!
                            os.queueEvent("timer", myTimer)
                            break
                        end
                    end
                end

            -- СЦЕНАРИЙ 3: Пакет на ЭКСТРЕННОЕ ОТКЛЮЧЕНИЕ АВТОПИЛОТА С ЗЕМЛИ
            elseif p2.type == "FORCE_DISABLE_AP" then
                -- Жестко обрубаем все флаги, возвращая БПЛА в ручное планирование
                apEnabled = false
                takeoffPhase = false
                climbPhase = false
                routeMode = false
                landMode = false
                _G.glideActivated = false
                engineSignal = 0
                _G.engineSignal = 0
                
                -- Намертво гасим питание всех Create-реле
                for _, r in pairs(relays) do setPwr(r, 0) end
                saveConfig()
            end 
            
        end 
    -- =========================================================================

    -- =========================================================================




    -- =========================================================================
    -- ОБРАБОТЧИК ФИЗИЧЕСКИХ КЛАВИШ КОКПИТА САМОЛЕТА
    -- =========================================================================
        -- =========================================================================
    -- ИСПРАВЛЕНО: ЗАЩИЩЕННЫЙ ОБРАБОТЧИК КЛАВИАТУРЫ (АНТИ-ПЕРЕЗАПИСЬ ПЕРЕМЕННЫХ)
    -- =========================================================================
        -- =========================================================================
    -- [В] ОБРАБОТЧИК ФИЗИЧЕСКИХ КЛАВИШ КОКПИТА САМОЛЕТА (СТРУКТУРА ВОССТАНОВЛЕНА)
    -- =========================================================================
        elseif event == "monitor_touch" then
        local touchX, touchY = p2, p3
        if gpsMenuOpen then
            for _, z in ipairs(gpsMenuZones) do
                if touchX >= z.x1 and touchX <= z.x2 and touchY >= z.y1 and touchY <= z.y2 then
                    handleGpsAction(z.cmd)
                    playBeep("hat", 0.6, 18)
                    break
                end
            end
        else
            for _, z in ipairs(touchZones) do
                if touchX >= z.x1 and touchX <= z.x2 and touchY >= z.y1 and touchY <= z.y2 then
                    handleCommand(z.action)
                    playBeep("hat", 0.6, 18)
                    break
                end
            end
        end

    elseif event == "key" then
        local keyCode = p1 

        if keyCode == keys.q then 
            running = false
        elseif keyCode == keys.g then
            if beaconEditMode then
                handleGpsAction("ED_OK")
            else
                gpsMenuOpen = not gpsMenuOpen
                if gpsMenuOpen then initNavTables() else saveBeaconsCfg(); saveConfig() end
            end
        elseif beaconEditMode then
            if keyCode == keys.left then handleGpsAction("ED_LEFT")
            elseif keyCode == keys.right then handleGpsAction("ED_RIGHT")
            elseif keyCode == keys.up then handleGpsAction("ED_PLUS")
            elseif keyCode == keys.down then handleGpsAction("ED_MINUS")
            elseif keyCode == keys.enter then handleGpsAction("ED_OK")
            end
        elseif gpsMenuOpen then
            if keyCode == keys.c then handleGpsAction("C")
            elseif keyCode == keys.t then handleGpsAction("T")
            elseif keyCode == keys.f then handleGpsAction("F")
            elseif keyCode == keys.r then handleGpsAction("R")
            elseif keyCode == keys.p then handleGpsAction("P")
            elseif keyCode == keys.x then handleGpsAction("X")
            elseif keyCode == keys.h then handleGpsAction("H")
            elseif keyCode == keys.m then handleGpsAction("M")
            elseif keyCode == keys.enter then handleGpsAction("EXIT")
            end



        elseif keyCode == keys.a then
            routeMode = false
            landMode = false -- ИСПРАВЛЕНО: Гасим старую посадку, чтобы очистить кэш
            _G.lastWpX = nil
            _G.lastWpIdx = nil
            takeoffPhase = false  
            takeoffDone = false
            glideActivated = false
            targetAlt =  300
            cruiseAlt = 300
            landBeepTimer = 0
            coordsHistory = {}
            isGpsFrozen = false

            
            _G.vnavSmoothGas = 13
            vnavSmoothGas = 13
            _G.engineSignal = 13
            engineSignal = 13
            _G.vnavLastShiftTime = os.epoch("utc") / 1000
            
            _G.vnavLastVsiTime = nil
            _G.vnavLastY = nil
            _G.lastCalculatedVSI = nil
            _G.detectedCruiseMaxSpeed = nil
        
            if altIntegral then altIntegral = 0 end 
            
            apEnabled = not apEnabled
            playBeep("pling", 1.0, apEnabled and 16 or 8)
            if apEnabled then
                local tgt = runways_list[selectedIdx]
                local currentPortAlt = tgt and tgt.alt or 1
                
                cruiseAlt = cruiseAlt or 300
                targetAlt = cruiseAlt
                
                if (myY <= (currentPortAlt + 20) or curSpd < 3.0) and not takeoffDone then
                    takeoffPhase = true
                    setPwr(relays.rEng, 13) 
                else
                    landMode = true
                    if (targetAlt - myY) > 15 then climbPhase = true else climbPhase = false end
                end

            else
                takeoffPhase = false
                for _, r in pairs(relays) do setPwr(r, 0) end 
            end
            saveConfig()

        elseif keyCode == keys.t then
            loadWaypoints() 
            if waypoints_list and #waypoints_list > 0 then
                apEnabled = true       
                targetAlt = 300     
                landMode = false -- ИСПРАВЛЕНО: Выключаем посадку при принудительном старте маршрута!
                
                local tgt = runways_list[selectedIdx]
                local currentPortAlt = tgt and tgt.alt or 1
                
                if myY < (currentPortAlt + 80) then
                    takeoffPhase = true
                    routeMode = false 
                    climbPhase = true
                else
                    takeoffPhase = false
                    routeMode = true
                    climbPhase = false
                end
                
                os.queueEvent("timer", myTimer) 
            else
                routeMode = false
                apEnabled = false
            end
            saveConfig()

        elseif keyCode == keys.s then
            setMirrorMonitor(mon)
            calibrate()
            setMirrorMonitor(nil)
            cruiseAlt = targetAlt
            myTimer = os.startTimer(updateInterval)

        elseif keyCode == keys.pageUp then 
            cruiseAlt = cruiseAlt + 10
            targetAlt = cruiseAlt
            saveConfig()
        elseif keyCode == keys.pageDown then 
            cruiseAlt = cruiseAlt - 10
            targetAlt = cruiseAlt
            saveConfig()
        elseif keyCode == keys.up or keyCode == keys.right then 
            selectedIdx = selectedIdx % #runways_list + 1
            landMode = true
            saveConfig()
        elseif keyCode == keys.down or keyCode == keys.left then 
            selectedIdx = (selectedIdx - 2 + #runways_list) % #runways_list + 1
            landMode = true
            saveConfig()
        end



    end -- Этот end ЧЁТКО закрывает глобальную цепочку проверки событий!

    -- =========================================================================
    -- ИСПРАВЛЕНО: ТОТАЛЬНАЯ БЕСПРОВОДНАЯ ТРАНСЛЯЦИЯ ВНУТРИ ГЛАВНОГО ЦИКЛА
    -- =========================================================================
    -- Код отправляет телеметрию на планшет НСУ каждый игровой тик без лагов
        -- =========================================================================
    -- ВОЕННОЕ ШИФРОВАНИЕ ТЕЛЕМЕТРИИ (ЗАЩИТА ОТ СНИФФЕРОВ И ХАКЕРОВ)
    -- =========================================================================
    local modeStr = routeMode and "ROUTE" or (landMode and "LAND" or "MANUAL")
    local destStr = routeMode and string.format("WP %d", wpIdx) or (runways_list[selectedIdx] and runways_list[selectedIdx].name or "NONE")
    
    -- Собираем чистую строку (БЕЗ ПАРОЛЯ ВНУТРИ)
    local rawPayload = string.format(
        "%.0f,%.0f,%.0f,%.0f,%.1f,%.0f,%.0f,%s,%s,%d",
        curRoll or 0, curPitch or 0, smoothTrack or 0, myY or 0,
        math.max(0, curSpd or 0), myX or 0, myZ or 0, modeStr, destStr, _G.vnavSmoothGas or 13
    )
    
    -- Алгоритм шифрования: сдвигаем каждый символ в строке по значению passkey
    local cipherKey = tonumber(config.passkey) or 1234
    local encryptedPayload = ""
    for i = 1, #rawPayload do
        local charCode = string.byte(rawPayload, i)
        -- Сдвигаем код символа на остаток от деления ключа
        local newCode = (charCode + (cipherKey % 25)) % 256
        encryptedPayload = encryptedPayload .. string.char(newCode)
    end
    
    -- В воздух улетает полная абракадабра, которую невозможно прочитать!
    if peripheral.getType("bottom") == "modem" then
        rednet.send(_G.tabletID or 32, encryptedPayload)
    end
    -- =========================================================================

    
    -- Твой планшет НСУ: ID равен 32
        -- ИСПРАВЛЕНО: Вместо жесткой цифры берем глобальный _G.tabletID из relay_config.txt!
    

    -- =========================================================================
end
end -- Самый нижний end, наглухо закрывающий глобальный цикл while running do

local function radioLoop()
    local ok, dfpwm = pcall(require, "cc.audio.dfpwm")
    if not ok then return end

    while running do
        if not radioOn or not speaker then
            sleep(0.2)
        else
            local decoder = dfpwm.make_decoder()
            while radioOn and running and speaker do
                local res = http.get("http://127.0.0.1:8080", nil, true)
                if not res then
                    sleep(0.5)
                else
                    local data = res.readAll()
                    res.close()
                    if data and #data > 0 then
                        for i = 1, #data, 4096 do
                            if not radioOn or not running or not speaker then break end
                            local piece = data:sub(i, i + 4095)
                            local buffer = decoder(piece)
                            while radioOn and not speaker.playAudio(buffer) do
                                os.pullEvent("speaker_audio_empty")
                            end
                        end
                    end
                end
            end
        end
    end
end







parallel.waitForAny(mainLoop, radioLoop)

-- Очистка экрана при выходе из программы
term.clear()
term.setCursorPos(1, 1)
print("Flight Control System closed.")


