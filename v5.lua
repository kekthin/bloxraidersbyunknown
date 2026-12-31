-- Blox Raiders: Fixed Edition v5
-- Changes: sticky aimbot lock (stays on player, no jitter), closest-player targeting,
--          better smoothing, multi-pass CFrame spam lock, silent aim auto-enabled with aimbot

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local Camera = Workspace.CurrentCamera
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local SoundService = game:GetService("SoundService")
local HttpService = game:GetService("HttpService")
local Lighting = game:GetService("Lighting")
local LocalPlayer = Players.LocalPlayer

local loaded, Rayfield = pcall(function()
    return loadstring(game:HttpGet('https://sirius.menu/rayfield'))()
end)
if not loaded or not Rayfield then
    warn("[Blox Raiders] Failed to load Rayfield.")
    return
end

local hasDrawing = (typeof(Drawing) == "table" and type(Drawing.new) == "function")
if not hasDrawing then
    warn("[Blox Raiders] Drawing unavailable — ESP disabled.")
end

if getgenv().BloxRaidersCleanup then
    pcall(getgenv().BloxRaidersCleanup)
end

local connections = {}
local espObjects = {}
local alarmSound = nil
local originalIndex = nil
local alarmPlaying = false
local caseCache = {}
local extractCache = {}
local cachedAimCFrame = nil
local cachedAimbotCFrame = nil
local currentLookVector = nil        -- NEW: smooth look direction
local lockedTargetPart = nil         -- NEW: sticky aimbot target
local inOurScript = false
local isHolding = false
local forceRefresh = false
local aimbotRunning = false
local playerVisibility = {}

local fullbrightActive = false
local fullbrightBackup = nil
local fullbrightInstances = {}

local featureStates = {
    ESPPlayers = true,
    ESPCases = false,
    ESPExtract = false,
    SilentAim = true,
    NoRecoil = true,
    Alarm = true,
    Aimbot = false,
    AimbotPrediction = false,
    AutoTrigger = false,
    Fullbright = false,
    Speed = false,
    SpeedSpam = true,
}

local CONFIG = {
    PlayerDistance = 2000,
    CaseDistance = 200,
    ExtractDistance = 400,
    AlarmDistance = 100,
    SilentAimFOV = 180,
    SilentAimHitPart = "Head",
    SilentAimVisibleOnly = false,
    AimbotRange = 2000,
    AimbotFOV = 180,
    AimbotHitPart = "Head",
    AimbotVisibleOnly = false,
    AimbotHoldFireOnly = false,
    AimbotSmoothness = 50,          -- 0-100: 100 = instant, lower = smoother
    AimbotPredictionTime = 0.1,
    AimbotClosestTarget = true,     -- NEW: pick closest by world distance
    AimbotSnapDegrees = 0.5,        -- NEW: snap when within this angle of target
    AlarmSoundId = "rbxassetid://9120386436",
    AlarmVolume = 0.35,
    PlayerColor = Color3.fromRGB(255, 60, 60),
    VisibleColor = Color3.fromRGB(60, 255, 60),
    CaseColor = Color3.fromRGB(255, 200, 50),
    ExtractColor = Color3.fromRGB(60, 140, 255),
    ESPInterval = 1 / 20,
    AutoTriggerCPS = 100,
    VisibilityColor = true,
    VisibilityCheckInterval = 0.15,
    CaseSearchedCheckInterval = 0.5,
    CasePosRefreshInterval = 2.0,
    FullbrightBrightness = 2,
    FullbrightClockTime = 14,
    FullbrightAmbient = Color3.fromRGB(255, 255, 255),
    FullbrightOutdoorAmbient = Color3.fromRGB(255, 255, 255),
    FullbrightFogEnd = 100000,
    FullbrightExposure = 0,
    SpeedValue = 100,
    SpeedSpamAmount = 10,
}

local CASE_NAME_PATTERNS = { "weapon", "gun" }
local DEBUG_CASE_SCAN = false

-- ==================== CUSTOM SAVE ====================
local SAVE_FILE = "BloxRaiders_Settings.json"

local function serializeConfig()
    return {
        ESPPlayers = featureStates.ESPPlayers,
        ESPCases = featureStates.ESPCases,
        ESPExtract = featureStates.ESPExtract,
        SilentAim = featureStates.SilentAim,
        NoRecoil = featureStates.NoRecoil,
        Alarm = featureStates.Alarm,
        Aimbot = featureStates.Aimbot,
        AimbotPrediction = featureStates.AimbotPrediction,
        AutoTrigger = featureStates.AutoTrigger,
        Fullbright = featureStates.Fullbright,
        Speed = featureStates.Speed,
        SpeedSpam = featureStates.SpeedSpam,
        PlayerDistance = CONFIG.PlayerDistance,
        AlarmDistance = CONFIG.AlarmDistance,
        SilentAimFOV = CONFIG.SilentAimFOV,
        AimbotRange = CONFIG.AimbotRange,
        AimbotFOV = CONFIG.AimbotFOV,
        AimbotHoldFireOnly = CONFIG.AimbotHoldFireOnly,
        AimbotSmoothness = CONFIG.AimbotSmoothness,
        AimbotPredictionTime = CONFIG.AimbotPredictionTime,
        AimbotClosestTarget = CONFIG.AimbotClosestTarget,
        AutoTriggerCPS = CONFIG.AutoTriggerCPS,
        VisibilityColor = CONFIG.VisibilityColor,
        SpeedValue = CONFIG.SpeedValue,
        SpeedSpamAmount = CONFIG.SpeedSpamAmount,
    }
end

local function loadConfig()
    if not isfile or not readfile then return end
    pcall(function()
        if not isfile(SAVE_FILE) then return end
        local data = HttpService:JSONDecode(readfile(SAVE_FILE))
        if type(data) ~= "table" then return end
        for k, v in pairs(data) do
            if featureStates[k] ~= nil and type(v) == "boolean" then
                featureStates[k] = v
            elseif CONFIG[k] ~= nil and type(v) == type(CONFIG[k]) then
                CONFIG[k] = v
            end
        end
    end)
end

local function saveConfig()
    if not writefile then return end
    pcall(function()
        writefile(SAVE_FILE, HttpService:JSONEncode(serializeConfig()))
    end)
end

local saveToken = 0
local function requestSave()
    saveToken = saveToken + 1
    local myToken = saveToken
    task.delay(0.4, function()
        if saveToken == myToken then saveConfig() end
    end)
end

loadConfig()

local lastErrorTime = {}
local function safeCall(name, fn)
    local ok, err = pcall(fn)
    if not ok then
        local now = tick()
        if not lastErrorTime[name] or now - lastErrorTime[name] > 8 then
            lastErrorTime[name] = now
            warn("[Blox Raiders] " .. name .. ": " .. tostring(err))
        end
    end
end

local DRAWING_KEYS = { "box", "name", "dist", "tracer" }

local function destroyDrawing(obj)
    if not obj then return end
    pcall(function() obj.Visible = false end)
    pcall(function() obj.Alpha = 0 end)
    pcall(function() obj:Remove() end)
end

local function destroyESPEntry(entry)
    if not entry then return end
    for _, key in ipairs(DRAWING_KEYS) do
        local obj = entry[key]
        if obj then destroyDrawing(obj) end
    end
end

local function clearESPByType(typeName)
    local toRemove = {}
    for inst, data in pairs(espObjects) do
        if data.type == typeName then
            table.insert(toRemove, inst)
        end
    end
    for _, inst in ipairs(toRemove) do
        destroyESPEntry(espObjects[inst])
        espObjects[inst] = nil
    end
end

-- ==================== FULLBRIGHT ====================
local function saveFullbrightBackup()
    if fullbrightBackup then return end
    fullbrightBackup = {
        Brightness = Lighting.Brightness,
        ClockTime = Lighting.ClockTime,
        TimeOfDay = Lighting.TimeOfDay,
        Ambient = Lighting.Ambient,
        OutdoorAmbient = Lighting.OutdoorAmbient,
        FogEnd = Lighting.FogEnd,
        FogStart = Lighting.FogStart,
        GlobalShadows = Lighting.GlobalShadows,
        EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale,
        EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale,
        ExposureCompensation = Lighting.ExposureCompensation,
    }
end

local function restoreFullbright()
    if not fullbrightBackup then return end
    pcall(function()
        Lighting.Brightness = fullbrightBackup.Brightness
        Lighting.ClockTime = fullbrightBackup.ClockTime
        Lighting.TimeOfDay = fullbrightBackup.TimeOfDay
        Lighting.Ambient = fullbrightBackup.Ambient
        Lighting.OutdoorAmbient = fullbrightBackup.OutdoorAmbient
        Lighting.FogEnd = fullbrightBackup.FogEnd
        Lighting.FogStart = fullbrightBackup.FogStart
        Lighting.GlobalShadows = fullbrightBackup.GlobalShadows
        Lighting.EnvironmentDiffuseScale = fullbrightBackup.EnvironmentDiffuseScale
        Lighting.EnvironmentSpecularScale = fullbrightBackup.EnvironmentSpecularScale
        Lighting.ExposureCompensation = fullbrightBackup.ExposureCompensation
    end)
    for _, inst in ipairs(fullbrightInstances) do
        pcall(function() inst:Destroy() end)
    end
    table.clear(fullbrightInstances)
    fullbrightBackup = nil
    fullbrightActive = false
end

local function applyFullbright()
    if fullbrightActive then return end
    saveFullbrightBackup()

    pcall(function()
        Lighting.Brightness = CONFIG.FullbrightBrightness
        Lighting.ClockTime = CONFIG.FullbrightClockTime
        Lighting.Ambient = CONFIG.FullbrightAmbient
        Lighting.OutdoorAmbient = CONFIG.FullbrightOutdoorAmbient
        Lighting.FogEnd = CONFIG.FullbrightFogEnd
        Lighting.FogStart = CONFIG.FullbrightFogEnd
        Lighting.GlobalShadows = false
        Lighting.EnvironmentDiffuseScale = 1
        Lighting.EnvironmentSpecularScale = 1
        Lighting.ExposureCompensation = CONFIG.FullbrightExposure
    end)

    pcall(function()
        local cc = Instance.new("ColorCorrectionEffect")
        cc.Name = "BloxRaiders_Fullbright"
        cc.Brightness = 0.35
        cc.Contrast = 0.1
        cc.Saturation = 0.1
        cc.Parent = Lighting
        table.insert(fullbrightInstances, cc)
    end)

    pcall(function()
        for _, inst in ipairs(Lighting:GetChildren()) do
            if inst:IsA("BlurEffect") then
                local old = inst.Size
                inst.Size = 0
                local backupRef = inst
                table.insert(fullbrightInstances, {
                    Destroy = function()
                        pcall(function() backupRef.Size = old end)
                    end,
                })
            end
        end
    end)

    fullbrightActive = true
end

local function updateFullbright()
    if featureStates.Fullbright then
        if not fullbrightActive then
            safeCall("FullbrightApply", applyFullbright)
        end
    else
        if fullbrightActive then
            safeCall("FullbrightRestore", restoreFullbright)
        end
    end
end

local lightingConn = Lighting:GetPropertyChangedSignal("Brightness"):Connect(function()
    if featureStates.Fullbright and fullbrightActive and Lighting.Brightness < CONFIG.FullbrightBrightness then
        pcall(function() Lighting.Brightness = CONFIG.FullbrightBrightness end)
    end
end)
table.insert(connections, lightingConn)

-- ==================== CLEANUP ====================
local function cleanup()
    pcall(saveConfig)
    pcall(restoreFullbright)
    pcall(function()
        for _, c in ipairs(connections) do c:Disconnect() end
        table.clear(connections)
    end)
    pcall(function()
        for _, data in pairs(espObjects) do
            destroyESPEntry(data)
        end
        table.clear(espObjects)
    end)
    pcall(function()
        if alarmSound then alarmSound:Stop(); alarmSound:Destroy(); alarmSound = nil end
    end)
    pcall(function()
        if aimbotRunning then
            pcall(function() RunService:UnbindFromRenderStep("BR_Aimbot") end)
            pcall(function() RunService:UnbindFromRenderStep("BR_Aimbot_Cam1") end)
            pcall(function() RunService:UnbindFromRenderStep("BR_Aimbot_Cam2") end)
            aimbotRunning = false
        end
    end)
    pcall(function()
        if originalIndex then
            hookmetamethod(game, "__index", originalIndex)
            originalIndex = nil
        end
    end)
    pcall(function()
        if Rayfield and Rayfield.Destroy then Rayfield:Destroy() end
    end)
    getgenv().BloxRaidersCleanup = nil
end
getgenv().BloxRaidersCleanup = cleanup

-- ==================== WINDOW ====================
local okWindow, Window = pcall(function()
    return Rayfield:CreateWindow({
        Name = "Blox Raiders",
        LoadingTitle = "Blox Raiders",
        LoadingSubtitle = "ESP / Silent Aim / Sticky Aimbot / No Recoil / Auto Trigger / Fullbright / Speed",
        ConfigurationSaving = { Enabled = false },
        KeySystem = false,
    })
end)
if not okWindow or not Window then
    warn("[Blox Raiders] Window failed: " .. tostring(Window))
    return
end

local ESPTab = Window:CreateTab("ESP")
local CombatTab = Window:CreateTab("Combat")
local AimbotTab = Window:CreateTab("Aimbot")
local MovementTab = Window:CreateTab("Movement")
local AlarmTab = Window:CreateTab("Alarm")
local VisualsTab = Window:CreateTab("Visuals")
local SettingsTab = Window:CreateTab("Settings")

ESPTab:CreateToggle({
    Name = "Player ESP",
    CurrentValue = featureStates.ESPPlayers,
    Callback = function(v) featureStates.ESPPlayers = v; forceRefresh = true; requestSave() end,
})

ESPTab:CreateSlider({
    Name = "Player ESP Distance",
    Range = { 100, 5000 },
    Increment = 100,
    CurrentValue = CONFIG.PlayerDistance,
    Callback = function(v) CONFIG.PlayerDistance = v; requestSave() end,
})

ESPTab:CreateToggle({
    Name = "Weapon Case ESP (weapons only)",
    CurrentValue = featureStates.ESPCases,
    Callback = function(v) featureStates.ESPCases = v; forceRefresh = true; requestSave() end,
})

ESPTab:CreateToggle({
    Name = "Extract Point ESP",
    CurrentValue = featureStates.ESPExtract,
    Callback = function(v) featureStates.ESPExtract = v; forceRefresh = true; requestSave() end,
})

ESPTab:CreateToggle({
    Name = "Visibility Color (Green = Visible)",
    CurrentValue = CONFIG.VisibilityColor,
    Callback = function(v) CONFIG.VisibilityColor = v; requestSave() end,
})

ESPTab:CreateButton({
    Name = "Dump Case Parent Names (Console)",
    Callback = function()
        local seen, count = {}, 0
        for _, inst in ipairs(Workspace:GetDescendants()) do
            if inst:IsA("ProximityPrompt") and inst.Name == "LootPrompt" then
                local parent = inst.Parent
                if parent and not seen[parent.Name] then
                    seen[parent.Name] = true
                    count = count + 1
                    print(string.format("[CaseDump] parent=%s class=%s action=%s object=%s",
                        parent.Name, parent.ClassName,
                        tostring(inst.ActionText), tostring(inst.ObjectText)))
                end
            end
        end
        print("[CaseDump] unique parent names: " .. count)
    end,
})

local silentAimToggle
silentAimToggle = CombatTab:CreateToggle({
    Name = "Silent Aim (hold fire)",
    CurrentValue = featureStates.SilentAim,
    Callback = function(v) featureStates.SilentAim = v; requestSave() end,
})

CombatTab:CreateToggle({
    Name = "No Recoil",
    CurrentValue = featureStates.NoRecoil,
    Callback = function(v) featureStates.NoRecoil = v; requestSave() end,
})

CombatTab:CreateSlider({
    Name = "Silent Aim FOV",
    Range = { 50, 400 },
    Increment = 10,
    CurrentValue = CONFIG.SilentAimFOV,
    Callback = function(v) CONFIG.SilentAimFOV = v; requestSave() end,
})

CombatTab:CreateToggle({
    Name = "Auto Trigger (Fast Click)",
    CurrentValue = featureStates.AutoTrigger,
    Callback = function(v) featureStates.AutoTrigger = v; requestSave() end,
})

CombatTab:CreateSlider({
    Name = "Auto Trigger CPS",
    Range = { 10, 500 },
    Increment = 10,
    CurrentValue = CONFIG.AutoTriggerCPS,
    Callback = function(v) CONFIG.AutoTriggerCPS = v; requestSave() end,
})

AimbotTab:CreateToggle({
    Name = "Aimbot (auto-enables Silent Aim)",
    CurrentValue = featureStates.Aimbot,
    Callback = function(v)
        featureStates.Aimbot = v
        if v then
            -- Aimbot implies silent aim
            featureStates.SilentAim = true
            if silentAimToggle then
                pcall(function()
                    if silentAimToggle.Set then silentAimToggle:Set(true)
                    elseif silentAimToggle.SetValue then silentAimToggle:SetValue(true) end
                end)
            end
        else
            -- Clear sticky state on disable
            lockedTargetPart = nil
            currentLookVector = nil
            cachedAimbotCFrame = nil
        end
        requestSave()
    end,
})

AimbotTab:CreateToggle({
    Name = "Target Closest Player (world distance)",
    CurrentValue = CONFIG.AimbotClosestTarget,
    Callback = function(v)
        CONFIG.AimbotClosestTarget = v
        -- Force target re-acquire
        lockedTargetPart = nil
        currentLookVector = nil
        requestSave()
    end,
})

AimbotTab:CreateSlider({
    Name = "Aimbot Range (studs)",
    Range = { 100, 2000 },
    Increment = 100,
    CurrentValue = CONFIG.AimbotRange,
    Callback = function(v) CONFIG.AimbotRange = v; requestSave() end,
})

AimbotTab:CreateSlider({
    Name = "Aimbot FOV",
    Range = { 20, 400 },
    Increment = 10,
    CurrentValue = CONFIG.AimbotFOV,
    Callback = function(v) CONFIG.AimbotFOV = v; requestSave() end,
})

AimbotTab:CreateSlider({
    Name = "Aimbot Smoothness (100 = instant, 0 = very slow)",
    Range = { 0, 100 },
    Increment = 1,
    CurrentValue = CONFIG.AimbotSmoothness,
    Callback = function(v) CONFIG.AimbotSmoothness = v; requestSave() end,
})

AimbotTab:CreateToggle({
    Name = "Aimbot Prediction (lead moving targets)",
    CurrentValue = featureStates.AimbotPrediction,
    Callback = function(v) featureStates.AimbotPrediction = v; requestSave() end,
})

AimbotTab:CreateSlider({
    Name = "Prediction Time (seconds)",
    Range = { 0.01, 0.5 },
    Increment = 0.01,
    CurrentValue = CONFIG.AimbotPredictionTime,
    Callback = function(v) CONFIG.AimbotPredictionTime = v; requestSave() end,
})

AimbotTab:CreateToggle({
    Name = "Aimbot Only While Holding Fire",
    CurrentValue = CONFIG.AimbotHoldFireOnly,
    Callback = function(v) CONFIG.AimbotHoldFireOnly = v; requestSave() end,
})

AimbotTab:CreateToggle({
    Name = "Aimbot Visible Only (no walls)",
    CurrentValue = CONFIG.AimbotVisibleOnly,
    Callback = function(v) CONFIG.AimbotVisibleOnly = v; requestSave() end,
})

MovementTab:CreateToggle({
    Name = "Speed Hack",
    CurrentValue = featureStates.Speed,
    Callback = function(v) featureStates.Speed = v; requestSave() end,
})

MovementTab:CreateSlider({
    Name = "Speed Value (studs/sec)",
    Range = { 16, 500 },
    Increment = 4,
    CurrentValue = CONFIG.SpeedValue,
    Callback = function(v) CONFIG.SpeedValue = v; requestSave() end,
})

MovementTab:CreateToggle({
    Name = "Spam Speed Value (anti-cheat bypass)",
    CurrentValue = featureStates.SpeedSpam,
    Callback = function(v) featureStates.SpeedSpam = v; requestSave() end,
})

MovementTab:CreateSlider({
    Name = "Speed Spam Amount (jitter)",
    Range = { 0, 50 },
    Increment = 1,
    CurrentValue = CONFIG.SpeedSpamAmount,
    Callback = function(v) CONFIG.SpeedSpamAmount = v; requestSave() end,
})

AlarmTab:CreateToggle({
    Name = "Proximity Alarm",
    CurrentValue = featureStates.Alarm,
    Callback = function(v) featureStates.Alarm = v; requestSave() end,
})

AlarmTab:CreateSlider({
    Name = "Alarm Distance",
    Range = { 30, 300 },
    Increment = 10,
    CurrentValue = CONFIG.AlarmDistance,
    Callback = function(v) CONFIG.AlarmDistance = v; requestSave() end,
})

VisualsTab:CreateToggle({
    Name = "Fullbright Mode",
    CurrentValue = featureStates.Fullbright,
    Callback = function(v) featureStates.Fullbright = v; updateFullbright(); requestSave() end,
})

VisualsTab:CreateSlider({
    Name = "Fullbright Brightness",
    Range = { 1, 5 },
    Increment = 0.5,
    CurrentValue = CONFIG.FullbrightBrightness,
    Callback = function(v)
        CONFIG.FullbrightBrightness = v
        if fullbrightActive then
            pcall(function() Lighting.Brightness = v end)
        end
        requestSave()
    end,
})

VisualsTab:CreateSlider({
    Name = "Fullbright Clock Time",
    Range = { 0, 24 },
    Increment = 1,
    CurrentValue = CONFIG.FullbrightClockTime,
    Callback = function(v)
        CONFIG.FullbrightClockTime = v
        if fullbrightActive then
            pcall(function() Lighting.ClockTime = v end)
        end
        requestSave()
    end,
})

SettingsTab:CreateButton({
    Name = "Save Now",
    Callback = function()
        saveConfig()
        Rayfield:Notify({ Title = "Saved", Content = "Settings saved to " .. SAVE_FILE, Duration = 4 })
    end,
})

SettingsTab:CreateButton({
    Name = "Cleanup & Unload",
    Callback = function()
        cleanup()
        Rayfield:Notify({ Title = "Cleaned Up", Content = "Reload when ready.", Duration = 5 })
    end,
})

-- ==================== HELPERS ====================
local function createDrawing(class, props)
    if not hasDrawing then return nil end
    local ok, obj = pcall(function()
        local d = Drawing.new(class)
        for k, v in pairs(props or {}) do d[k] = v end
        return d
    end)
    return ok and obj or nil
end

local function setProp(entry, key, obj, prop, value)
    if obj and entry[key] ~= value then
        entry[key] = value
        obj[prop] = value
    end
end

local function hideEntry(d)
    if not d then return end
    setProp(d, "_bv", d.box, "Visible", false)
    setProp(d, "_nv", d.name, "Visible", false)
    setProp(d, "_dv", d.dist, "Visible", false)
    setProp(d, "_tv", d.tracer, "Visible", false)
end

local function isOnScreen(pos, margin)
    local screenPos, onScreen = Camera:WorldToViewportPoint(pos)
    if not onScreen then return false, screenPos end
    if screenPos.Z <= 0 then return false, screenPos end
    local vp = Camera.ViewportSize
    margin = margin or 200
    if screenPos.X < -margin or screenPos.X > vp.X + margin then return false, screenPos end
    if screenPos.Y < -margin or screenPos.Y > vp.Y + margin then return false, screenPos end
    return true, screenPos
end

-- ==================== VISIBILITY ====================
local function checkPlayerVisibility(player, headPos)
    local now = tick()
    local cache = playerVisibility[player]
    if cache and now - cache.lastCheck < CONFIG.VisibilityCheckInterval then
        return cache.visible
    end

    local camPos = Camera.CFrame.Position
    local exclude = {}
    if LocalPlayer.Character then table.insert(exclude, LocalPlayer.Character) end
    if player.Character then table.insert(exclude, player.Character) end

    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = exclude

    local dir = headPos - camPos
    local dist = dir.Magnitude
    local visible
    if dist < 1 then
        visible = true
    else
        local result = Workspace:Raycast(camPos, dir, params)
        visible = (result == nil)
    end

    playerVisibility[player] = { visible = visible, lastCheck = now }
    return visible
end

-- ==================== PLAYER ESP ====================
local function updatePlayerESP()
    if not featureStates.ESPPlayers or not hasDrawing then
        clearESPByType("player")
        return
    end

    local camPos = Camera.CFrame.Position
    local viewport = Camera.ViewportSize
    local activePlayers = {}

    for _, player in ipairs(Players:GetPlayers()) do
        if player == LocalPlayer then continue end

        local char = player.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local head = char and char:FindFirstChild("Head")
        local humanoid = char and char:FindFirstChildOfClass("Humanoid")

        local isDead = false
        if not char or not char.Parent then isDead = true
        elseif not hrp or not head then isDead = true
        elseif not humanoid then isDead = true
        elseif humanoid.Health <= 0 then isDead = true
        elseif char:GetAttribute("Downed") == true then isDead = true
        end

        if isDead then
            if espObjects[player] then
                destroyESPEntry(espObjects[player])
                espObjects[player] = nil
            end
            continue
        end

        local distance = (camPos - hrp.Position).Magnitude
        if distance > CONFIG.PlayerDistance then
            if espObjects[player] then
                destroyESPEntry(espObjects[player])
                espObjects[player] = nil
            end
            continue
        end

        activePlayers[player] = true

        local top = head.Position + Vector3.new(0, 0.5, 0)
        local bottom = hrp.Position - Vector3.new(0, 3, 0)

        local topOk, topScreen = isOnScreen(top, 150)
        local botOk, bottomScreen = isOnScreen(bottom, 150)

        if not topOk or not botOk then
            hideEntry(espObjects[player])
            continue
        end

        local height = math.abs(topScreen.Y - bottomScreen.Y)
        if height < 1 then height = 1 end
        local width = height * 0.65

        local color = CONFIG.PlayerColor
        if CONFIG.VisibilityColor then
            if checkPlayerVisibility(player, head.Position) then
                color = CONFIG.VisibleColor
            end
        end

        if not espObjects[player] then
            espObjects[player] = {
                type = "player",
                box = createDrawing("Square", { Color = color, Thickness = 1, Filled = false }),
                name = createDrawing("Text", { Color = color, Size = 14, Center = true, Outline = true }),
                dist = createDrawing("Text", { Color = color, Size = 12, Center = true, Outline = true }),
                tracer = createDrawing("Line", { Color = color, Thickness = 1 }),
            }
        end

        local d = espObjects[player]
        setProp(d, "_bp", d.box, "Position", Vector2.new(topScreen.X - width / 2, topScreen.Y))
        setProp(d, "_bs", d.box, "Size", Vector2.new(width, height))
        setProp(d, "_bv", d.box, "Visible", true)
        setProp(d, "_bc", d.box, "Color", color)

        setProp(d, "_nt", d.name, "Text", player.Name)
        setProp(d, "_np", d.name, "Position", Vector2.new(topScreen.X, topScreen.Y - 18))
        setProp(d, "_nv", d.name, "Visible", true)
        setProp(d, "_nc", d.name, "Color", color)

        setProp(d, "_dt", d.dist, "Text", string.format("[%d]", math.floor(distance)))
        setProp(d, "_dp", d.dist, "Position", Vector2.new(topScreen.X, topScreen.Y + height + 2))
        setProp(d, "_dv", d.dist, "Visible", true)
        setProp(d, "_dc", d.dist, "Color", color)

        local hrpOk, hrpScreen = isOnScreen(hrp.Position, 150)
        if hrpOk then
            setProp(d, "_tf", d.tracer, "From", Vector2.new(viewport.X / 2, viewport.Y))
            setProp(d, "_tt", d.tracer, "To", Vector2.new(hrpScreen.X, hrpScreen.Y))
            setProp(d, "_tv", d.tracer, "Visible", true)
            setProp(d, "_tc", d.tracer, "Color", color)
        else
            setProp(d, "_tv", d.tracer, "Visible", false)
        end
    end

    local orphans = {}
    for player, data in pairs(espObjects) do
        if data.type == "player" and not activePlayers[player] then
            table.insert(orphans, player)
        end
    end
    for _, player in ipairs(orphans) do
        destroyESPEntry(espObjects[player])
        espObjects[player] = nil
    end
end

-- ==================== CASE ESP (WEAPON CASES ONLY) ====================
local function isWeaponCase(parent)
    if not parent then return false end
    local name = string.lower(parent.Name)
    for _, pat in ipairs(CASE_NAME_PATTERNS) do
        if string.find(name, pat, 1, true) then
            return true
        end
    end
    return false
end

local function tryAddCase(parent)
    if not parent or caseCache[parent] then return end
    if not parent:IsDescendantOf(Workspace) then return end

    local keep = isWeaponCase(parent)
    if DEBUG_CASE_SCAN then
        print(string.format("[CaseScan] %s | parentName=%s | keep=%s",
            parent:GetFullName(), parent.Name, tostring(keep)))
    end
    if not keep then return end

    local ok, searched = pcall(function() return parent:GetAttribute("Searched") end)
    if ok and searched == true then return end

    local ok2, pos = pcall(function() return parent:GetPivot().Position end)
    if ok2 and pos then
        caseCache[parent] = {
            pos = pos,
            lastSearchedCheck = tick(),
            lastPosRefresh = tick(),
        }
    end
end

local function tryAddExtract(parent)
    if not parent or extractCache[parent] then return end
    if not parent:IsDescendantOf(Workspace) then return end
    local ok, pos = pcall(function() return parent:GetPivot().Position end)
    if ok and pos then extractCache[parent] = pos end
end

local function initialCaseScan()
    for _, inst in ipairs(Workspace:GetDescendants()) do
        if inst:IsA("ProximityPrompt") and inst.Name == "LootPrompt" then
            tryAddCase(inst.Parent)
        end
    end
end
local function initialExtractScan()
    for _, inst in ipairs(Workspace:GetDescendants()) do
        if inst:IsA("ProximityPrompt") and inst.Name == "ExtractPrompt" then
            tryAddExtract(inst.Parent)
        end
    end
end

local descAddedConn = Workspace.DescendantAdded:Connect(function(inst)
    if not inst:IsA("ProximityPrompt") then return end
    local name = inst.Name
    if name ~= "LootPrompt" and name ~= "ExtractPrompt" then return end
    local parent = inst.Parent
    if not parent or not parent.Parent then return end

    if name == "LootPrompt" then
        pcall(tryAddCase, parent)
    else
        pcall(tryAddExtract, parent)
    end
end)
table.insert(connections, descAddedConn)

local function updateCaseESP()
    if not featureStates.ESPCases or not hasDrawing then
        table.clear(caseCache)
        clearESPByType("case")
        return
    end

    local camPos = Camera.CFrame.Position
    local viewport = Camera.ViewportSize
    local now = tick()
    local toRemove = {}

    for parent, data in pairs(caseCache) do
        local removed = false

        if not parent.Parent then
            removed = true
        end

        if not removed and now - data.lastSearchedCheck > CONFIG.CaseSearchedCheckInterval then
            data.lastSearchedCheck = now
            local ok, searched = pcall(function() return parent:GetAttribute("Searched") end)
            if ok and searched == true then
                removed = true
            end
        end

        if not removed and now - data.lastPosRefresh > CONFIG.CasePosRefreshInterval then
            data.lastPosRefresh = now
            local ok, pos = pcall(function() return parent:GetPivot().Position end)
            if ok and pos then data.pos = pos end
        end

        if removed then
            table.insert(toRemove, parent)
            if espObjects[parent] then
                destroyESPEntry(espObjects[parent])
                espObjects[parent] = nil
            end
        else
            local distance = (camPos - data.pos).Magnitude
            if distance > CONFIG.CaseDistance then
                if espObjects[parent] then
                    destroyESPEntry(espObjects[parent])
                    espObjects[parent] = nil
                end
            else
                local ok, screenPos = isOnScreen(data.pos, 150)
                if not ok then
                    hideEntry(espObjects[parent])
                else
                    if not espObjects[parent] then
                        espObjects[parent] = {
                            type = "case",
                            box = createDrawing("Square", { Color = CONFIG.CaseColor, Thickness = 1, Filled = false, Size = Vector2.new(20, 20) }),
                            name = createDrawing("Text", { Color = CONFIG.CaseColor, Size = 13, Center = true, Outline = true }),
                            dist = createDrawing("Text", { Color = CONFIG.CaseColor, Size = 12, Center = true, Outline = true }),
                            tracer = createDrawing("Line", { Color = CONFIG.CaseColor, Thickness = 1 }),
                        }
                    end
                    local d = espObjects[parent]
                    setProp(d, "_bp", d.box, "Position", Vector2.new(screenPos.X - 10, screenPos.Y - 10))
                    setProp(d, "_bv", d.box, "Visible", true)
                    setProp(d, "_nt", d.name, "Text", "WEAPON")
                    setProp(d, "_np", d.name, "Position", Vector2.new(screenPos.X, screenPos.Y - 26))
                    setProp(d, "_nv", d.name, "Visible", true)
                    setProp(d, "_dt", d.dist, "Text", string.format("[%d]", math.floor(distance)))
                    setProp(d, "_dp", d.dist, "Position", Vector2.new(screenPos.X, screenPos.Y + 14))
                    setProp(d, "_dv", d.dist, "Visible", true)
                    setProp(d, "_tf", d.tracer, "From", Vector2.new(viewport.X / 2, viewport.Y))
                    setProp(d, "_tt", d.tracer, "To", Vector2.new(screenPos.X, screenPos.Y))
                    setProp(d, "_tv", d.tracer, "Visible", true)
                end
            end
        end
    end

    for _, parent in ipairs(toRemove) do
        caseCache[parent] = nil
    end
end

-- ==================== EXTRACT ESP ====================
local function updateExtractESP()
    if not featureStates.ESPExtract or not hasDrawing then
        table.clear(extractCache)
        clearESPByType("extract")
        return
    end

    local camPos = Camera.CFrame.Position
    local viewport = Camera.ViewportSize

    for parent, position in pairs(extractCache) do
        if not parent.Parent then
            extractCache[parent] = nil
            if espObjects[parent] then
                destroyESPEntry(espObjects[parent])
                espObjects[parent] = nil
            end
            continue
        end

        local distance = (camPos - position).Magnitude
        if distance > CONFIG.ExtractDistance then
            if espObjects[parent] then
                destroyESPEntry(espObjects[parent])
                espObjects[parent] = nil
            end
            continue
        end

        local ok, screenPos = isOnScreen(position, 150)
        if not ok then
            hideEntry(espObjects[parent])
            continue
        end

        if not espObjects[parent] then
            espObjects[parent] = {
                type = "extract",
                box = createDrawing("Square", { Color = CONFIG.ExtractColor, Thickness = 1, Filled = false, Size = Vector2.new(18, 18) }),
                name = createDrawing("Text", { Color = CONFIG.ExtractColor, Size = 13, Center = true, Outline = true }),
                dist = createDrawing("Text", { Color = CONFIG.ExtractColor, Size = 12, Center = true, Outline = true }),
                tracer = createDrawing("Line", { Color = CONFIG.ExtractColor, Thickness = 1 }),
            }
        end

        local d = espObjects[parent]
        setProp(d, "_bp", d.box, "Position", Vector2.new(screenPos.X - 9, screenPos.Y - 9))
        setProp(d, "_bv", d.box, "Visible", true)
        setProp(d, "_nt", d.name, "Text", "EXTRACT")
        setProp(d, "_np", d.name, "Position", Vector2.new(screenPos.X, screenPos.Y - 24))
        setProp(d, "_nv", d.name, "Visible", true)
        setProp(d, "_dt", d.dist, "Text", string.format("[%d]", math.floor(distance)))
        setProp(d, "_dp", d.dist, "Position", Vector2.new(screenPos.X, screenPos.Y + 12))
        setProp(d, "_dv", d.dist, "Visible", true)
        setProp(d, "_tf", d.tracer, "From", Vector2.new(viewport.X / 2, viewport.Y))
        setProp(d, "_tt", d.tracer, "To", Vector2.new(screenPos.X, screenPos.Y))
        setProp(d, "_tv", d.tracer, "Visible", true)
    end
end

-- ==================== ALARM ====================
alarmSound = Instance.new("Sound")
alarmSound.Name = "BloxRaidersAlarm"
alarmSound.SoundId = CONFIG.AlarmSoundId
alarmSound.Volume = CONFIG.AlarmVolume
alarmSound.Looped = true
alarmSound.Parent = SoundService

local function updateAlarm()
    if not featureStates.Alarm then
        if alarmPlaying then alarmSound:Stop(); alarmPlaying = false end
        return
    end

    local closest = math.huge
    local camPos = Camera.CFrame.Position
    for _, player in ipairs(Players:GetPlayers()) do
        if player == LocalPlayer then continue end
        local char = player.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local humanoid = char and char:FindFirstChildOfClass("Humanoid")
        if not hrp or not humanoid or humanoid.Health <= 0 then continue end
        local d = (camPos - hrp.Position).Magnitude
        if d < closest then closest = d end
    end

    if closest < CONFIG.AlarmDistance then
        if not alarmPlaying then alarmSound:Play(); alarmPlaying = true end
    else
        if alarmPlaying then alarmSound:Stop(); alarmPlaying = false end
    end
end

-- ==================== TARGET FINDING ====================
-- Crosshair-nearest (used by silent aim and as aimbot fallback)
local function findTarget(fov, maxRange, hitPartName, visibleOnly)
    local camPos = Camera.CFrame.Position
    local viewport = Camera.ViewportSize
    local centerX, centerY = viewport.X / 2, viewport.Y / 2
    local fovSq = fov * fov
    local best, bestDistSq = nil, fovSq

    for _, player in ipairs(Players:GetPlayers()) do
        if player == LocalPlayer then continue end
        local char = player.Character
        local humanoid = char and char:FindFirstChildOfClass("Humanoid")
        if not humanoid or humanoid.Health <= 0 then continue end
        local part = char and char:FindFirstChild(hitPartName)
        if not part then continue end

        local worldDist = (camPos - part.Position).Magnitude
        if worldDist > maxRange then continue end

        local screenPos, onScreen = Camera:WorldToViewportPoint(part.Position)
        if not onScreen or screenPos.Z <= 0 then continue end

        local dx = screenPos.X - centerX
        local dy = screenPos.Y - centerY
        local distSq = dx * dx + dy * dy
        if distSq >= bestDistSq then continue end

        if visibleOnly then
            local params = RaycastParams.new()
            params.FilterDescendantsInstances = { LocalPlayer.Character, char }
            params.FilterType = Enum.RaycastFilterType.Exclude
            local result = Workspace:Raycast(camPos, part.Position - camPos, params)
            if result then continue end
        end

        best = part
        bestDistSq = distSq
    end

    return best
end

-- NEW: nearest-by-world-distance (used by sticky aimbot when AimbotClosestTarget is on)
local function findClosestTarget()
    local camPos = Camera.CFrame.Position
    local viewport = Camera.ViewportSize
    local centerX, centerY = viewport.X / 2, viewport.Y / 2
    local fovSq = CONFIG.AimbotFOV * CONFIG.AimbotFOV
    local best, bestWorldDist = nil, math.huge

    for _, player in ipairs(Players:GetPlayers()) do
        if player == LocalPlayer then continue end
        local char = player.Character
        local humanoid = char and char:FindFirstChildOfClass("Humanoid")
        if not humanoid or humanoid.Health <= 0 then continue end
        local part = char and char:FindFirstChild(CONFIG.AimbotHitPart)
        if not part then continue end

        local worldDist = (camPos - part.Position).Magnitude
        if worldDist > CONFIG.AimbotRange then continue end

        local screenPos, onScreen = Camera:WorldToViewportPoint(part.Position)
        if not onScreen or screenPos.Z <= 0 then continue end
        local dx = screenPos.X - centerX
        local dy = screenPos.Y - centerY
        if dx * dx + dy * dy > fovSq then continue end

        if CONFIG.AimbotVisibleOnly then
            local params = RaycastParams.new()
            params.FilterDescendantsInstances = { LocalPlayer.Character, char }
            params.FilterType = Enum.RaycastFilterType.Exclude
            local result = Workspace:Raycast(camPos, part.Position - camPos, params)
            if result then continue end
        end

        if worldDist < bestWorldDist then
            best = part
            bestWorldDist = worldDist
        end
    end

    return best
end

-- ==================== PREDICTION HELPER ====================
local function getAimPosition(part)
    local pos = part.Position
    if featureStates.AimbotPrediction then
        local ok, vel = pcall(function() return part.AssemblyLinearVelocity end)
        if ok and vel then
            pos = pos + vel * CONFIG.AimbotPredictionTime
        end
    end
    return pos
end

-- ==================== SILENT AIM ====================
local hasHook = (type(hookmetamethod) == "function") and (type(newcclosure) == "function")

local function computeSilentAim()
    -- Silent aim is auto-active whenever aimbot is on
    local effectiveSilentAim = featureStates.SilentAim or featureStates.Aimbot
    if not effectiveSilentAim or not isHolding then
        cachedAimCFrame = nil
        return
    end

    inOurScript = true
    local camPos = Camera.CFrame.Position
    inOurScript = false

    local target
    if featureStates.Aimbot and lockedTargetPart and lockedTargetPart.Parent then
        target = lockedTargetPart
    else
        target = findTarget(CONFIG.SilentAimFOV, CONFIG.PlayerDistance, CONFIG.SilentAimHitPart, CONFIG.SilentAimVisibleOnly)
    end

    if target then
        cachedAimCFrame = CFrame.new(camPos, getAimPosition(target))
    else
        cachedAimCFrame = nil
    end
end

if hasHook then
    local ok, result = pcall(function()
        local oldIndex
        oldIndex = hookmetamethod(game, "__index", newcclosure(function(self, key)
            if self == Camera and (key == "CFrame" or key == "CoordinateFrame") then
                if cachedAimCFrame and not inOurScript and not checkcaller() then
                    return cachedAimCFrame
                end
            end
            return oldIndex(self, key)
        end))
        return oldIndex
    end)
    if ok then originalIndex = result
    else warn("[Blox Raiders] Silent Aim hook failed: " .. tostring(result)) end
else
    warn("[Blox Raiders] hookmetamethod unavailable — Silent Aim disabled.")
end

-- ==================== AIMBOT (STICKY LOCK) ====================
-- Validate a candidate target part
local function isTargetValid(targetPart)
    if not targetPart or not targetPart.Parent then return false end
    local char = targetPart.Parent
    while char and not char:IsA("Model") do
        char = char.Parent
    end
    if not char then return false end

    local humanoid = char:FindFirstChildOfClass("Humanoid")
    if not humanoid or humanoid.Health <= 0 then return false end

    local camPos = Camera.CFrame.Position
    if (camPos - targetPart.Position).Magnitude > CONFIG.AimbotRange then return false end

    local screenPos, onScreen = Camera:WorldToViewportPoint(targetPart.Position)
    if not onScreen or screenPos.Z <= 0 then return false end

    local vp = Camera.ViewportSize
    local dx = screenPos.X - vp.X / 2
    local dy = screenPos.Y - vp.Y / 2
    if dx * dx + dy * dy > CONFIG.AimbotFOV * CONFIG.AimbotFOV then return false end

    if CONFIG.AimbotVisibleOnly then
        local params = RaycastParams.new()
        params.FilterDescendantsInstances = { LocalPlayer.Character, char }
        params.FilterType = Enum.RaycastFilterType.Exclude
        local result = Workspace:Raycast(camPos, targetPart.Position - camPos, params)
        if result then return false end
    end

    return true
end

-- Pass 1: validate / acquire target, compute smoothed look vector, store CFrame
local function updateAimbot(dt)
    if not featureStates.Aimbot then
        currentLookVector = nil
        cachedAimbotCFrame = nil
        lockedTargetPart = nil
        return
    end
    if CONFIG.AimbotHoldFireOnly and not isHolding then
        currentLookVector = nil
        cachedAimbotCFrame = nil
        return
    end

    -- Validate locked target
    if lockedTargetPart and not isTargetValid(lockedTargetPart) then
        lockedTargetPart = nil
        -- Keep currentLookVector so transition to new target is smooth from current aim
    end

    -- Acquire new target if we have none
    if not lockedTargetPart then
        if CONFIG.AimbotClosestTarget then
            lockedTargetPart = findClosestTarget()
        else
            lockedTargetPart = findTarget(CONFIG.AimbotFOV, CONFIG.AimbotRange, CONFIG.AimbotHitPart, CONFIG.AimbotVisibleOnly)
        end
    end

    if not lockedTargetPart then
        currentLookVector = nil
        cachedAimbotCFrame = nil
        return
    end

    local camPos = Camera.CFrame.Position
    local aimPos = getAimPosition(lockedTargetPart)
    local toTarget = aimPos - camPos
    if toTarget.Magnitude < 0.001 then return end
    local desiredDir = toTarget.Unit

    if CONFIG.AimbotSmoothness >= 100 then
        currentLookVector = desiredDir
    else
        if not currentLookVector then
            currentLookVector = Camera.CFrame.LookVector
        end
        local t = CONFIG.AimbotSmoothness / 100
        local rate = math.max(t * t * 500, 1)
        local alpha = 1 - math.exp(-rate * dt)
        local newLook = currentLookVector:Lerp(desiredDir, alpha)
        if newLook.Magnitude > 0.001 then
            newLook = newLook.Unit
        else
            newLook = desiredDir
        end
        -- Snap to exact target when within snap angle → "lock with no moving"
        local snapDot = math.cos(math.rad(CONFIG.AimbotSnapDegrees))
        if currentLookVector:Dot(desiredDir) > snapDot then
            newLook = desiredDir
        end
        currentLookVector = newLook
    end

    cachedAimbotCFrame = CFrame.lookAt(camPos, camPos + currentLookVector)
end

local function aimbotStep()
    if not featureStates.Aimbot then
        if aimbotRunning then
            pcall(function() RunService:UnbindFromRenderStep("BR_Aimbot") end)
            pcall(function() RunService:UnbindFromRenderStep("BR_Aimbot_Cam1") end)
            pcall(function() RunService:UnbindFromRenderStep("BR_Aimbot_Cam2") end)
            aimbotRunning = false
        end
        cachedAimbotCFrame = nil
        currentLookVector = nil
        lockedTargetPart = nil
        return
    end

    if not aimbotRunning then
        aimbotRunning = true

        -- Pass 1: compute (runs just after default camera module updates position)
        RunService:BindToRenderStep("BR_Aimbot", Enum.RenderPriority.Camera.Value + 1, function(dt)
            safeCall("AimbotPass1", function() updateAimbot(dt) end)
        end)

        -- Pass 2: apply (very late in frame)
        RunService:BindToRenderStep("BR_Aimbot_Cam1", Enum.RenderPriority.Last.Value - 1, function()
            safeCall("AimbotCam1", function()
                if cachedAimbotCFrame then
                    Camera.CFrame = cachedAimbotCFrame
                end
            end)
        end)

        -- Pass 3: re-apply (absolute last priority — spam lock)
        RunService:BindToRenderStep("BR_Aimbot_Cam2", Enum.RenderPriority.Last.Value, function()
            safeCall("AimbotCam2", function()
                if cachedAimbotCFrame then
                    Camera.CFrame = cachedAimbotCFrame
                end
            end)
        end)
    end
end

-- Extra spam-lock: heartbeat also re-applies the cached CFrame when aimbot is active
local aimbotHeartbeatConn = RunService.Heartbeat:Connect(function()
    if featureStates.Aimbot and cachedAimbotCFrame then
        pcall(function() Camera.CFrame = cachedAimbotCFrame end)
    end
end)
table.insert(connections, aimbotHeartbeatConn)

-- ==================== NO RECOIL ====================
local recoilTables = {}
local lastRecoilScan = 0
local hasGetgc = type(getgc) == "function"
local hasHookFunc = type(hookfunction) == "function"
local recoilFunction = nil
local recoilHooked = false

local function scanRecoilTables()
    recoilTables = {}
    if not hasGetgc then return end
    local ok, gc = pcall(getgc, true)
    if not ok or type(gc) ~= "table" then return end
    for _, v in next, gc do
        if type(v) == "table" and rawget(v, "VerticleRecoil") then
            table.insert(recoilTables, v)
        end
    end
end

local function findRecoilFunction()
    if not hasGetgc or not hasHookFunc then return end
    local ok, gc = pcall(getgc, true)
    if not ok or type(gc) ~= "table" then return end
    for _, v in pairs(gc) do
        if type(v) == "function" then
            local okInfo, info = pcall(debug.getinfo, v, "s")
            if okInfo and info then
                local src = info.short_src or info.source or ""
                if string.find(src, "Recoil") then
                    recoilFunction = v
                    break
                end
            end
        end
    end
end

local function applyNoRecoil()
    if not featureStates.NoRecoil or not hasGetgc then return end

    if tick() - lastRecoilScan > 3 then
        lastRecoilScan = tick()
        scanRecoilTables()
        if not recoilHooked then
            findRecoilFunction()
        end
    end

    for _, v in ipairs(recoilTables) do
        pcall(function()
            v.RecoilShake = 0
            v.VerticleRecoil = math.rad(0)
            v.HorizontalRecoil = math.rad(0)
        end)
    end

    if recoilFunction and hasHookFunc and not recoilHooked then
        local ok = pcall(function()
            local old
            old = hookfunction(recoilFunction, function(...)
                local args = { ... }
                if args[1] ~= nil then args[1] = 0 end
                if args[4] ~= nil then args[4] = 0 end
                return old(table.unpack(args))
            end)
        end)
        if ok then
            recoilHooked = true
            recoilFunction = nil
        end
    end
end

-- ==================== SPEED ====================
local function applySpeed()
    if not featureStates.Speed then return end

    local char = LocalPlayer.Character
    if not char then return end
    local humanoid = char:FindFirstChildOfClass("Humanoid")
    if not humanoid then return end

    local speed = CONFIG.SpeedValue
    if featureStates.SpeedSpam and CONFIG.SpeedSpamAmount > 0 then
        speed = speed + (math.random() * 2 - 1) * CONFIG.SpeedSpamAmount
    end

    if humanoid.WalkSpeed ~= speed then
        humanoid.WalkSpeed = speed
    end
end

local speedConn = RunService.Heartbeat:Connect(function()
    safeCall("Speed", applySpeed)
end)
table.insert(connections, speedConn)

-- ==================== AUTO TRIGGER ====================
local autoTriggerAccumulator = 0

local clickMethod
if type(mouse1click) == "function" then
    clickMethod = function() mouse1click() end
elseif type(mouse1press) == "function" and type(mouse1release) == "function" then
    clickMethod = function() mouse1press(); mouse1release() end
else
    clickMethod = function()
        local vp = Camera.ViewportSize
        VirtualInputManager:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, true, game, 0)
        task.wait(0.001)
        VirtualInputManager:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, false, game, 0)
    end
end

local function updateAutoTrigger(dt)
    if not featureStates.AutoTrigger then
        autoTriggerAccumulator = 0
        return
    end

    local maxPerFrame = 250
    autoTriggerAccumulator = autoTriggerAccumulator + dt * CONFIG.AutoTriggerCPS
    local clicksThisFrame = math.floor(autoTriggerAccumulator)
    if clicksThisFrame > maxPerFrame then
        clicksThisFrame = maxPerFrame
    end
    autoTriggerAccumulator = autoTriggerAccumulator - clicksThisFrame

    for _ = 1, clicksThisFrame do
        pcall(clickMethod)
    end
end

-- ==================== INPUT ====================
local inputBegan = UserInputService.InputBegan:Connect(function(input, gp)
    if gp then return end
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        isHolding = true
    end
end)
table.insert(connections, inputBegan)

local inputEnded = UserInputService.InputEnded:Connect(function(input, gp)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        isHolding = false
        cachedAimCFrame = nil
    end
end)
table.insert(connections, inputEnded)

-- ==================== PLAYER LIFECYCLE ====================
local function watchPlayer(player)
    local charConn = player.CharacterAdded:Connect(function(char)
        forceRefresh = true
        task.defer(function()
            local humanoid = char:WaitForChild("Humanoid", 5)
            if humanoid then
                local diedConn
                diedConn = humanoid.Died:Connect(function()
                    if espObjects[player] then
                        destroyESPEntry(espObjects[player])
                        espObjects[player] = nil
                    end
                    -- If our locked target died, clear the lock immediately
                    if lockedTargetPart then
                        local parentChar = lockedTargetPart.Parent
                        while parentChar and not parentChar:IsA("Model") do
                            parentChar = parentChar.Parent
                        end
                        if parentChar == char then
                            lockedTargetPart = nil
                        end
                    end
                end)
                table.insert(connections, diedConn)
            end
        end)
    end)
    table.insert(connections, charConn)
    if player.Character then forceRefresh = true end
end

local playerAddedConn = Players.PlayerAdded:Connect(function(player)
    forceRefresh = true
    watchPlayer(player)
end)
table.insert(connections, playerAddedConn)

local playerRemovingConn = Players.PlayerRemoving:Connect(function(player)
    if espObjects[player] then
        destroyESPEntry(espObjects[player])
        espObjects[player] = nil
    end
    playerVisibility[player] = nil
    -- If locked target left, clear lock
    if lockedTargetPart and lockedTargetPart.Parent then
        local parentChar = lockedTargetPart.Parent
        while parentChar and not parentChar:IsA("Model") do
            parentChar = parentChar.Parent
        end
        if parentChar and Players:GetPlayerFromCharacter(parentChar) == player then
            lockedTargetPart = nil
        end
    end
end)
table.insert(connections, playerRemovingConn)

for _, p in ipairs(Players:GetPlayers()) do
    watchPlayer(p)
    if p.Character then forceRefresh = true end
end

safeCall("InitialCaseScan", initialCaseScan)
safeCall("InitialExtractScan", initialExtractScan)

updateFullbright()

-- ==================== MAIN LOOP ====================
local espAccum = 0

local renderConn = RunService.RenderStepped:Connect(function(dt)
    safeCall("SilentAim", computeSilentAim)
    safeCall("AimbotToggle", aimbotStep)
    safeCall("AutoTrigger", function() updateAutoTrigger(dt) end)

    espAccum = espAccum + dt
    if forceRefresh then
        forceRefresh = false
        espAccum = CONFIG.ESPInterval
    end

    if espAccum >= CONFIG.ESPInterval then
        espAccum = 0
        safeCall("ESPPlayers", updatePlayerESP)
        safeCall("ESPCases", updateCaseESP)
        safeCall("ESPExtract", updateExtractESP)
        safeCall("Alarm", updateAlarm)
    end

    safeCall("NoRecoil", applyNoRecoil)
end)
table.insert(connections, renderConn)

Rayfield:Notify({
    Title = "Blox Raiders Loaded",
    Content = "Sticky aimbot lock · Closest-player target · Silent Aim auto-on · Fullbright",
    Duration = 5,
})
