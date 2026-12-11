-- =============================================================================
-- drillhook v3.3.3 — Per-Part Visibility ESP + Stability Pass
-- =============================================================================
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")
local VirtualInputManager = game:GetService("VirtualInputManager")
local HttpService = game:GetService("HttpService")
local ContextActionService = game:GetService("ContextActionService")
local LocalPlayer = Players.LocalPlayer
local Mouse = LocalPlayer:GetMouse()

local scriptAlive = true
local Connections = {}
local Threads = {}
local function trackConn(conn)
    if conn then table.insert(Connections, conn) end
    return conn
end
local function spawnManaged(fn)
    local t = task.spawn(fn)
    table.insert(Threads, t)
    return t
end

-- =============================================================================
-- CLEANUP OLD INSTANCES
-- =============================================================================
pcall(function() RunService:UnbindFromRenderStep("DrillhookThirdPerson") end)
pcall(function() RunService:UnbindFromRenderStep("DrillhookFreecam") end)
pcall(function() RunService:UnbindFromRenderStep("DrillhookSpinbot") end)
pcall(function() ContextActionService:UnbindAction("DrillhookFreecamSink") end)

-- Resolve a GUI parent defensively. Some executors expose gethui() but the
-- function can still throw or return an unusable object; always probe it and
-- fall back to CoreGui, then PlayerGui instead of aborting before UI creation.
local GuiRoot = (function()
    local candidates = {}
    if typeof(gethui) == "function" then
        local ok, root = pcall(gethui)
        if ok and typeof(root) == "Instance" then
            table.insert(candidates, root)
        end
    end
    local coreOk, coreGui = pcall(function() return game:GetService("CoreGui") end)
    if coreOk and coreGui then table.insert(candidates, coreGui) end
    local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        or LocalPlayer:WaitForChild("PlayerGui", 8)
    if playerGui then table.insert(candidates, playerGui) end

    local visited = {}
    for _, root in ipairs(candidates) do
        if root and not visited[root] then
            visited[root] = true
            local probe = Instance.new("ScreenGui")
            local ok = pcall(function() probe.Parent = root end)
            local usable = ok and probe.Parent == root
            pcall(function() probe:Destroy() end)
            if usable then return root end
        end
    end
    error("DRILLHOOK: no accessible GUI parent (gethui/CoreGui/PlayerGui)")
end)()

do
    local cleanupOk, existingGuis = pcall(function() return GuiRoot:GetChildren() end)
    if cleanupOk then
        for _, g in ipairs(existingGuis) do
            if g.Name == "drillhook_v2" or g.Name == "drillhook_v3" or g.Name == "DrillHub_v2"
                or g.Name == "DrillhookNotifications" or g.Name == "DrillhookKillFX"
                or g.Name == "DrillhookCSGOHUD" or g.Name == "DrillhookIntro" or g.Name == "SaveInfoPopup"
                or g.Name == "PlayerPickerPopup" or g.Name == "ColorPickerPopup" then
                pcall(function() g:Destroy() end)
            end
        end
    end
end

-- =============================================================================
-- COLOR PALETTE & THEME PRESETS (OBSIDIAN DARK)
-- =============================================================================
local ThemePresets = {
    ["Obsidian Blue"] = {
        Bg = Color3.fromRGB(11, 11, 14),
        Sidebar = Color3.fromRGB(14, 14, 18),
        Content = Color3.fromRGB(18, 18, 23),
        Row = Color3.fromRGB(24, 24, 30),
        Accent = Color3.fromRGB(56, 139, 253),
        AccentLight = Color3.fromRGB(105, 170, 255),
        AccentHover = Color3.fromRGB(78, 154, 255),
        Border = Color3.fromRGB(36, 36, 44),
        BorderLight = Color3.fromRGB(54, 54, 66),
    },
    ["Pitch Black"] = {
        Bg = Color3.fromRGB(6, 6, 8),
        Sidebar = Color3.fromRGB(9, 9, 11),
        Content = Color3.fromRGB(13, 13, 16),
        Row = Color3.fromRGB(19, 19, 24),
        Accent = Color3.fromRGB(220, 220, 235),
        AccentLight = Color3.fromRGB(255, 255, 255),
        AccentHover = Color3.fromRGB(235, 235, 248),
        Border = Color3.fromRGB(28, 28, 34),
        BorderLight = Color3.fromRGB(46, 46, 56),
    },
    ["Drillhook Purple"] = {
        Bg = Color3.fromRGB(12, 12, 17),
        Sidebar = Color3.fromRGB(15, 15, 22),
        Content = Color3.fromRGB(20, 20, 29),
        Row = Color3.fromRGB(27, 27, 38),
        Accent = Color3.fromRGB(120, 80, 255),
        AccentLight = Color3.fromRGB(170, 130, 255),
        AccentHover = Color3.fromRGB(145, 105, 255),
        Border = Color3.fromRGB(42, 42, 60),
        BorderLight = Color3.fromRGB(68, 68, 92),
    },
}

local Colors = {
    Bg = ThemePresets["Obsidian Blue"].Bg,
    Sidebar = ThemePresets["Obsidian Blue"].Sidebar,
    Content = ThemePresets["Obsidian Blue"].Content,
    Row = ThemePresets["Obsidian Blue"].Row,
    Accent = ThemePresets["Obsidian Blue"].Accent,
    AccentLight = ThemePresets["Obsidian Blue"].AccentLight,
    AccentHover = ThemePresets["Obsidian Blue"].AccentHover,
    Text = Color3.fromRGB(240, 242, 248),
    TextDim = Color3.fromRGB(132, 136, 152),
    Border = ThemePresets["Obsidian Blue"].Border,
    BorderLight = ThemePresets["Obsidian Blue"].BorderLight,
    Success = Color3.fromRGB(45, 212, 140),
    Danger = Color3.fromRGB(245, 75, 95),
    Warning = Color3.fromRGB(245, 175, 55),
    Disabled = Color3.fromRGB(36, 36, 46),
}

-- =============================================================================
-- SETTINGS & SAVE/LOAD
-- =============================================================================
-- Wait for Player data to settle before resolving the per-account save directory.
task.wait(0.5)
local SaveFolder = "drillhook_saves_" .. tostring(LocalPlayer.Name or "Player")
local LastProfilePaths = {
    SaveFolder .. "/last_profile.txt",
    SaveFolder .. "\\last_profile.txt",
    "drillhook_profile_" .. tostring(LocalPlayer.Name or "Player") .. "_last.txt",
}

local DefaultSettings = {
    -- Combat
    Aimbot = false, AimbotToggleKey = Enum.KeyCode.T, AimbotHoldKey = Enum.KeyCode.Unknown,
    AimbotFOV = 15, AimbotPart = "Head", AimbotPriority = "Distance", AimbotWallCheck = true,
    AimbotSmooth = false, AimbotSmoothAmount = 50, AimbotIgnorePassive = true, AimbotIgnoreFriends = true,
    SilentAim = false, SilentAimPart = "HumanoidRootPart",
    NoRecoil = false, NoSway = false, TriggerBot = false, InfiniteAmmo = false, ReloadSpeed = 1, NoSpread = false,
    FOVCircleEnabled = true, FOVCircleColor = Color3.fromRGB(56, 139, 253), FOVCircleThickness = 2, FOVCircleTransparency = 0.5,
    Spinbot = false, SpinbotSpeed = 25,

    -- ESP & Better ESP
    ESP = false, ESPColor = Color3.fromRGB(56, 139, 253), ESPShowHP = false, ESPHealthBarRealistic = true,
    ESPShowName = true, ESPShowDistance = false, ESPBox = true, ESPTracers = false, Chams = false,
    ESPSkeleton = false,
    ESPVisCheck = false,
    ESPVisibleColor = Color3.fromRGB(46, 230, 110), ESPHiddenColor = Color3.fromRGB(245, 62, 82),
    ESPVisOrigin = "Camera", ESPVisRate = 12,
    ESPRGB = false, ESPRGBSpeed = 0.4,
    ESPTeamCheck = false, ESPShowTeammates = true,
    ESPTeamColor = Color3.fromRGB(60, 220, 140), ESPEnemyColor = Color3.fromRGB(255, 75, 95),
    ESP3DBox = false,

    -- Crosshair & World
    Crosshair = true, CrosshairType = "Plus", CrosshairSize = 5, CrosshairThickness = 2,
    CrosshairGap = 0, CrosshairOpacity = 1, CrosshairColor = Color3.fromRGB(205, 211, 220),
    FullBright = false, NoFog = false,
    SkyColorEnabled = false, SkyColor = Color3.fromRGB(95, 130, 210), SkyHaze = 0.35,

    -- Camera & Effects
    Freecam = false, FreecamKey = Enum.KeyCode.F, FreecamSpeed = 48,
    ThirdPerson = false, ThirdPersonKey = Enum.KeyCode.V, ThirdPersonDistance = 10,
    FOVChangerEnabled = false, CustomFOV = 90,
    KillEffectEnabled = true, KillEffectType = "Lightning Flash",

    -- UI & System
    UIThemePreset = "Obsidian Blue",
    UIAccentColor = ThemePresets["Obsidian Blue"].Accent,
    UIAccentLightColor = ThemePresets["Obsidian Blue"].AccentLight,
    UIBackgroundColor = ThemePresets["Obsidian Blue"].Bg,
    UIContentColor = ThemePresets["Obsidian Blue"].Content,
    -- Hidden palette fields preserve the complete selected base theme when a
    -- profile is customized and later reloaded.
    UISidebarColor = ThemePresets["Obsidian Blue"].Sidebar,
    UIRowColor = ThemePresets["Obsidian Blue"].Row,
    UIBorderColor = ThemePresets["Obsidian Blue"].Border,
    UIBorderLightColor = ThemePresets["Obsidian Blue"].BorderLight,
    UIScale = 1, UIAnimationSpeed = 1,
    HideUIKey = Enum.KeyCode.RightShift, PanicKey = Enum.KeyCode.End,
    Logs = false,
}

local Settings = {}
for k, v in pairs(DefaultSettings) do
    if type(v) == "table" then
        Settings[k] = {}
        for k2, v2 in pairs(v) do Settings[k][k2] = v2 end
    else
        Settings[k] = v
    end
end

local function sanitizeSaveName(name)
    name = tostring(name or "")
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    name = name:gsub("[^%w_%-]", "_"):sub(1, 40)
    return name
end

local function ensureSaveFolder()
    -- Executors expose different subsets of the filesystem API. Do not reject
    -- an existing folder just because isfolder() is missing.
    if type(isfolder) == "function" then
        local ok, exists = pcall(isfolder, SaveFolder)
        if ok and exists then return true end
    end

    if type(makefolder) == "function" then
        local ok, err = pcall(makefolder, SaveFolder)
        if ok then return true end
        if type(isfolder) == "function" then
            local checkOk, exists = pcall(isfolder, SaveFolder)
            if checkOk and exists then return true end
        end
        -- Some executors throw when the directory already exists. Let the
        -- actual read/write operation determine whether it is usable.
        if type(writefile) == "function" or type(readfile) == "function" then
            return true
        end
        return false, tostring(err or "Could not create save folder")
    end

    -- Without isfolder/makefolder, attempt the file operation directly.
    return true
end

local function getSavePathCandidates(name)
    local safeName = sanitizeSaveName(name)
    local userPrefix = "drillhook_profile_" .. sanitizeSaveName(LocalPlayer.Name or "Player") .. "_"
    return {
        SaveFolder .. "/" .. safeName .. ".json",
        SaveFolder .. "\\" .. safeName .. ".json",
        userPrefix .. safeName .. ".json",
    }
end

local function getSaveFilePath(name)
    local paths = getSavePathCandidates(name)
    if type(isfile) == "function" then
        for _, path in ipairs(paths) do
            local ok, exists = pcall(isfile, path)
            if ok and exists then return path end
        end
    end
    return paths[1]
end

local function serializeSetting(value)
    local valueType = typeof(value)
    if valueType == "Color3" then
        return {__type = "Color3", R = value.R, G = value.G, B = value.B}
    elseif valueType == "EnumItem" then
        return {__type = "EnumItem", Enum = value.EnumType.Name, Name = value.Name}
    elseif type(value) == "table" then
        local result = {}
        for k, v in pairs(value) do result[k] = serializeSetting(v) end
        return result
    end
    return value
end

local function deserializeSetting(value, expected)
    if typeof(expected) == "Color3" and type(value) == "table" and value.R ~= nil and value.G ~= nil and value.B ~= nil then
        local r, g, b = tonumber(value.R) or 0, tonumber(value.G) or 0, tonumber(value.B) or 0
        if r > 1 or g > 1 or b > 1 then r, g, b = r / 255, g / 255, b / 255 end
        return Color3.new(math.clamp(r, 0, 1), math.clamp(g, 0, 1), math.clamp(b, 0, 1))
    elseif typeof(expected) == "EnumItem" and type(value) == "table" and value.Enum and value.Name then
        local ok, enumItem = pcall(function() return Enum[value.Enum][value.Name] end)
        if ok then return enumItem end
        return expected
    elseif type(expected) == "table" and type(value) == "table" then
        return value
    elseif type(expected) == type(value) then
        return value
    end
    return expected
end

local function rememberLastProfile(name)
    if type(writefile) ~= "function" then return false end
    local payload = sanitizeSaveName(name)
    for _, path in ipairs(LastProfilePaths) do
        local ok, result = pcall(writefile, path, payload)
        if ok and result ~= false then return true end
    end
    return false
end

local function readLastProfile()
    if type(readfile) ~= "function" then return nil end
    for _, path in ipairs(LastProfilePaths) do
        local ok, value = pcall(readfile, path)
        if ok and type(value) == "string" then
            local name = sanitizeSaveName(value)
            if name ~= "" then return name end
        end
    end
    return nil
end

local function saveSettingsByName(name)
    local safeName = sanitizeSaveName(name)
    if safeName == "" then return false, "Enter a valid save name" end
    if type(writefile) ~= "function" then return false, "Executor does not expose writefile()" end
    local folderOk, folderError = ensureSaveFolder()
    if not folderOk then return false, folderError end

    local data = {}
    -- Save only keys known to this version. This prevents obsolete settings
    -- from older builds from contaminating the new profile format.
    for key in pairs(DefaultSettings) do
        data[key] = serializeSetting(Settings[key])
    end

    local encodeOk, json = pcall(function() return HttpService:JSONEncode(data) end)
    if not encodeOk then return false, "JSON encode failed: " .. tostring(json) end

    local lastWriteError
    local savedPath
    local savePaths = getSavePathCandidates(safeName)
    local existingPath = getSaveFilePath(safeName)
    local orderedSavePaths = {existingPath}
    for _, candidate in ipairs(savePaths) do
        if candidate ~= existingPath then table.insert(orderedSavePaths, candidate) end
    end
    for _, path in ipairs(orderedSavePaths) do
        local writeOk, writeResult = pcall(writefile, path, json)
        if writeOk and writeResult ~= false then
            if type(readfile) ~= "function" then
                savedPath = path
                break
            end
            -- Read-after-write verification catches silent/partial writes.
            local verifyOk, written = pcall(readfile, path)
            if verifyOk and type(written) == "string" and written == json then
                local decodeOk = pcall(function() return HttpService:JSONDecode(written) end)
                if decodeOk then
                    savedPath = path
                    break
                end
            end
            lastWriteError = "The save file could not be verified after writing"
        else
            lastWriteError = tostring(writeResult or "writefile failed")
        end
    end
    if not savedPath then
        return false, "Write failed: " .. tostring(lastWriteError or "unknown filesystem error")
    end

    rememberLastProfile(safeName)
    return true, safeName
end

local function loadSettingsByName(name)
    local safeName = sanitizeSaveName(name)
    if safeName == "" then return false, "Invalid save name" end
    if type(readfile) ~= "function" then return false, "Executor does not expose readfile()" end

    local json, readError
    for _, path in ipairs(getSavePathCandidates(safeName)) do
        local shouldRead = true
        if type(isfile) == "function" then
            local existsOk, exists = pcall(isfile, path)
            shouldRead = (not existsOk) or exists
        end
        if shouldRead then
            local readOk, contents = pcall(readfile, path)
            if readOk and type(contents) == "string" and contents ~= "" then
                json = contents
                break
            end
            readError = contents
        end
    end
    if not json then
        return false, "Save file not found or unreadable: " .. safeName .. (readError and (" (" .. tostring(readError) .. ")") or "")
    end

    local decodeOk, data = pcall(function() return HttpService:JSONDecode(json) end)
    if not decodeOk or type(data) ~= "table" then return false, "Save file contains invalid JSON" end

    for key, value in pairs(data) do
        if DefaultSettings[key] ~= nil then
            Settings[key] = deserializeSetting(value, DefaultSettings[key])
        end
    end
    local legacyPreset = ThemePresets[Settings.UIThemePreset]
    if legacyPreset then
        if data.UISidebarColor == nil then Settings.UISidebarColor = legacyPreset.Sidebar end
        if data.UIRowColor == nil then Settings.UIRowColor = legacyPreset.Row end
        if data.UIBorderColor == nil then Settings.UIBorderColor = legacyPreset.Border end
        if data.UIBorderLightColor == nil then Settings.UIBorderLightColor = legacyPreset.BorderLight end
    end
    rememberLastProfile(safeName)
    return true, safeName
end

local function getSaveList()
    local saves, seen = {}, {}
    if type(listfiles) ~= "function" then return saves, "Executor does not expose listfiles()" end

    local function collect(files, prefix)
        if type(files) ~= "table" then return end
        for _, filePath in ipairs(files) do
            local baseName = tostring(filePath):match("([^/\\]+)$") or tostring(filePath)
            local name = baseName:match("^(.-)%.json$")
            if name then
                if prefix and name:sub(1, #prefix) == prefix then
                    name = name:sub(#prefix + 1)
                elseif prefix then
                    name = nil
                end
                if name and name ~= "" and not seen[name] then
                    seen[name] = true
                    table.insert(saves, name)
                end
            end
        end
    end

    local folderExists = true
    if type(isfolder) == "function" then
        local ok, exists = pcall(isfolder, SaveFolder)
        if ok then folderExists = exists end
    end
    if folderExists then
        local ok, files = pcall(listfiles, SaveFolder)
        if ok then collect(files) end
    end

    -- Some executors provide read/write APIs but do not support makefolder().
    local userPrefix = "drillhook_profile_" .. sanitizeSaveName(LocalPlayer.Name or "Player") .. "_"
    local rootOk, rootFiles = pcall(listfiles, ".")
    if rootOk then collect(rootFiles, userPrefix) end

    table.sort(saves, function(a, b) return a:lower() < b:lower() end)
    return saves
end

local function deleteSave(name)
    local safeName = sanitizeSaveName(name)
    if safeName == "" then return false, "Invalid save name" end
    if type(delfile) ~= "function" then return false, "Executor does not expose delfile()" end

    local deleted = false
    local deleteError
    for _, path in ipairs(getSavePathCandidates(safeName)) do
        local shouldTry = true
        if type(isfile) == "function" then
            local existsOk, exists = pcall(isfile, path)
            if existsOk then shouldTry = exists end
        end
        if shouldTry then
            local ok, err = pcall(delfile, path)
            if ok then
                deleted = true
                break
            end
            deleteError = err
        end
    end
    if not deleted then return false, tostring(deleteError or "Save file not found") end

    local marker = readLastProfile()
    if marker == safeName then
        local remaining = getSaveList()
        if remaining[1] then
            rememberLastProfile(remaining[1])
        elseif type(delfile) == "function" then
            for _, markerPath in ipairs(LastProfilePaths) do
                pcall(delfile, markerPath)
            end
        end
    end
    return true
end

ensureSaveFolder()

-- Auto-load before any interface is constructed. Existing profiles are kept;
-- last_profile.txt records the last successfully saved/loaded profile.
local AutoLoadState = {Profile = nil, Status = "No saved profile found"}
do
    local saves = getSaveList()
    local selectedProfile = nil

    local profileCandidates = {}
    local remembered = readLastProfile()
    if remembered then table.insert(profileCandidates, remembered) end
    for _, preferred in ipairs({"autoload", "default", "main", "legit_cfg"}) do
        -- Try known legacy profile names even when listfiles() is unavailable.
        -- A missing file simply fails its read and the next candidate is tried.
        if not table.find(profileCandidates, preferred) then
            table.insert(profileCandidates, preferred)
        end
    end
    for _, listed in ipairs(saves) do
        if not table.find(profileCandidates, listed) then table.insert(profileCandidates, listed) end
    end

    local lastLoadError
    for _, candidate in ipairs(profileCandidates) do
        local loaded, result = loadSettingsByName(candidate)
        if loaded then
            selectedProfile = result
            AutoLoadState.Profile = result
            AutoLoadState.Status = "PROFILE RESTORED  /  " .. result
            break
        end
        lastLoadError = result
    end
    if not selectedProfile and lastLoadError then
        AutoLoadState.Status = "PROFILE RESTORE FAILED  /  " .. tostring(lastLoadError)
    end
end

-- Apply the restored palette before any GUI objects are constructed.
do
    Colors.Sidebar = Settings.UISidebarColor or Colors.Sidebar
    Colors.Row = Settings.UIRowColor or Colors.Row
    Colors.Border = Settings.UIBorderColor or Colors.Border
    Colors.BorderLight = Settings.UIBorderLightColor or Colors.BorderLight
    Colors.Accent = Settings.UIAccentColor or Colors.Accent
    Colors.AccentLight = Settings.UIAccentLightColor or Colors.AccentLight
    Colors.Bg = Settings.UIBackgroundColor or Colors.Bg
    Colors.Content = Settings.UIContentColor or Colors.Content
end

-- Branded startup sequence. This finishes before the main UI is created.
local function playWelcomeIntro()
    local introGui = Instance.new("ScreenGui")
    introGui.Name = "DrillhookIntro"
    introGui.IgnoreGuiInset = true
    introGui.ResetOnSpawn = false
    introGui.DisplayOrder = 2000
    introGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    introGui.Parent = GuiRoot

    local shade = Instance.new("Frame", introGui)
    shade.Size = UDim2.fromScale(1, 1)
    shade.BackgroundColor3 = Color3.fromRGB(5, 6, 9)
    shade.BackgroundTransparency = 1
    shade.BorderSizePixel = 0

    local card = Instance.new("Frame", shade)
    card.AnchorPoint = Vector2.new(0.5, 0.5)
    card.Position = UDim2.fromScale(0.5, 0.5)
    card.Size = UDim2.fromOffset(390, 0)
    card.BackgroundColor3 = Color3.fromRGB(15, 17, 22)
    card.BackgroundTransparency = 0.08
    card.BorderSizePixel = 0
    card.ClipsDescendants = true
    Instance.new("UICorner", card).CornerRadius = UDim.new(0, 15)
    local cardStroke = Instance.new("UIStroke", card)
    cardStroke.Color = Color3.fromRGB(116, 126, 142)
    cardStroke.Transparency = 0.25
    cardStroke.Thickness = 1.2

    local cardGradient = Instance.new("UIGradient", card)
    cardGradient.Rotation = 90
    cardGradient.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromRGB(30, 34, 43)),
        ColorSequenceKeypoint.new(0.52, Color3.fromRGB(14, 16, 21)),
        ColorSequenceKeypoint.new(1, Color3.fromRGB(8, 9, 12)),
    })

    local logo = Instance.new("Frame", card)
    logo.Size = UDim2.fromOffset(54, 54)
    logo.Position = UDim2.fromOffset(22, 23)
    logo.BackgroundColor3 = Color3.fromRGB(33, 38, 48)
    logo.BorderSizePixel = 0
    Instance.new("UICorner", logo).CornerRadius = UDim.new(0, 12)
    local logoStroke = Instance.new("UIStroke", logo)
    logoStroke.Color = Color3.fromRGB(166, 177, 194)
    logoStroke.Transparency = 0.2
    local logoText = Instance.new("TextLabel", logo)
    logoText.Size = UDim2.fromScale(1, 1)
    logoText.BackgroundTransparency = 1
    logoText.Text = "D"
    logoText.TextColor3 = Color3.fromRGB(235, 239, 246)
    logoText.Font = Enum.Font.GothamBlack
    logoText.TextSize = 31

    local wordmark = Instance.new("TextLabel", card)
    wordmark.Position = UDim2.fromOffset(91, 24)
    wordmark.Size = UDim2.new(1, -115, 0, 27)
    wordmark.BackgroundTransparency = 1
    wordmark.RichText = true
    wordmark.Text = '<font color="#F2F4F7">DRILL</font><font color="#9CA8B8">HOOK</font>'
    wordmark.TextColor3 = Color3.fromRGB(238, 241, 247)
    wordmark.Font = Enum.Font.GothamBlack
    wordmark.TextSize = 21
    wordmark.TextXAlignment = Enum.TextXAlignment.Left

    local welcome = Instance.new("TextLabel", card)
    welcome.Position = UDim2.fromOffset(92, 54)
    welcome.Size = UDim2.new(1, -115, 0, 18)
    welcome.BackgroundTransparency = 1
    welcome.Text = "WELCOME BACK"
    welcome.TextColor3 = Color3.fromRGB(166, 175, 190)
    welcome.Font = Enum.Font.GothamMedium
    welcome.TextSize = 10
    welcome.TextXAlignment = Enum.TextXAlignment.Left

    local status = Instance.new("TextLabel", card)
    status.Position = UDim2.fromOffset(23, 91)
    status.Size = UDim2.new(1, -46, 0, 16)
    status.BackgroundTransparency = 1
    status.Text = AutoLoadState.Status
    status.TextColor3 = Color3.fromRGB(139, 151, 169)
    status.Font = Enum.Font.Code
    status.TextSize = 9
    status.TextXAlignment = Enum.TextXAlignment.Left
    status.TextTruncate = Enum.TextTruncate.AtEnd

    local track = Instance.new("Frame", card)
    track.Position = UDim2.fromOffset(23, 121)
    track.Size = UDim2.new(1, -46, 0, 3)
    track.BackgroundColor3 = Color3.fromRGB(39, 44, 54)
    track.BorderSizePixel = 0
    Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)
    local fill = Instance.new("Frame", track)
    fill.Size = UDim2.new(0, 0, 1, 0)
    fill.BackgroundColor3 = Color3.fromRGB(190, 201, 216)
    fill.BorderSizePixel = 0
    Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)
    local fillGradient = Instance.new("UIGradient", fill)
    fillGradient.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromRGB(90, 103, 122)),
        ColorSequenceKeypoint.new(1, Color3.fromRGB(235, 240, 248)),
    })

    TweenService:Create(shade, TweenInfo.new(0.18), {BackgroundTransparency = 0.28}):Play()
    TweenService:Create(card, TweenInfo.new(0.36, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
        Size = UDim2.fromOffset(390, 148)
    }):Play()
    task.wait(0.12)
    TweenService:Create(fill, TweenInfo.new(0.62, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
        Size = UDim2.new(1, 0, 1, 0)
    }):Play()
    task.wait(0.82)
    TweenService:Create(card, TweenInfo.new(0.22, Enum.EasingStyle.Quart, Enum.EasingDirection.In), {
        Position = UDim2.fromScale(0.5, 0.47), BackgroundTransparency = 1
    }):Play()
    TweenService:Create(shade, TweenInfo.new(0.22), {BackgroundTransparency = 1}):Play()
    task.wait(0.24)
    pcall(function() introGui:Destroy() end)
end

do
    local ok, err = pcall(playWelcomeIntro)
    if not ok then
        warn("[DRILLHOOK] Welcome intro skipped: " .. tostring(err))
        local leftover = GuiRoot:FindFirstChild("DrillhookIntro")
        if leftover then pcall(function() leftover:Destroy() end) end
    end
end
-- =============================================================================
-- GLOBAL STATE & FORWARD DECLARATIONS
-- =============================================================================
local ignoredPlayers = {}
local deadPlayers = {}
local passiveStates = {}
local spawnProtected = {}
local passiveExitCooldown = {}
local wallcheckCache = {}
local WALLCHECK_CACHE_TTL = 0.12

local UIControls = {}
local ControlRegistry = {}
local isSyncingSettings = false
local activeColorPickerPanel = nil

local enableAimbot, disableAimbot, updateFOVCircle
local enableSilentAim, disableSilentAim
local setNoRecoil, setNoSway, enableTriggerBot, disableTriggerBot
local enableInfiniteAmmo, disableInfiniteAmmo, setReloadSpeed, setNoSpread
local enableESP, disableESP, updateCrosshair
local setFullBright, setNoFog, applySkyColor
local enableFreecam, disableFreecam
local enableThirdPerson, disableThirdPerson
local enableSpinbot, disableSpinbot
local setFOVChanger
local triggerKillEffect, panicUnload

-- =============================================================================
-- NOTIFICATION SYSTEM (OBSIDIAN STYLE)
-- =============================================================================
local NotificationScreenGui = Instance.new("ScreenGui")
NotificationScreenGui.Name = "DrillhookNotifications"
NotificationScreenGui.ResetOnSpawn = false
NotificationScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
NotificationScreenGui.DisplayOrder = 999
NotificationScreenGui.Parent = GuiRoot

local NotificationContainer = Instance.new("Frame", NotificationScreenGui)
NotificationContainer.Name = "Notifications"
NotificationContainer.AnchorPoint = Vector2.new(1, 0)
NotificationContainer.Size = UDim2.new(0, 310, 1, -40)
NotificationContainer.Position = UDim2.new(1, -20, 0, 20)
NotificationContainer.BackgroundTransparency = 1
NotificationContainer.ZIndex = 999

local notifLayout = Instance.new("UIListLayout", NotificationContainer)
notifLayout.Padding = UDim.new(0, 8)
notifLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
notifLayout.VerticalAlignment = Enum.VerticalAlignment.Top
notifLayout.SortOrder = Enum.SortOrder.LayoutOrder

local activeNotifs = {}

local function removeNotif(notifFrame, tween)
    if tween then
        TweenService:Create(notifFrame, TweenInfo.new(0.3, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
            Size = UDim2.new(1, 0, 0, 0), BackgroundTransparency = 1
        }):Play()
        task.delay(0.32, function()
            if notifFrame and notifFrame.Parent then
                notifFrame:Destroy()
                activeNotifs[notifFrame] = nil
            end
        end)
    elseif notifFrame and notifFrame.Parent then
        notifFrame:Destroy()
        activeNotifs[notifFrame] = nil
    end
end

local function notifyUser(text, color)
    if not scriptAlive or not NotificationScreenGui.Parent then return end
    color = color or Colors.Accent
    local count = 0
    for _ in pairs(activeNotifs) do count = count + 1 end
    if count >= 5 then
        for frame in pairs(activeNotifs) do
            if frame and frame.Parent then removeNotif(frame, false) break end
        end
    end
    local notif = Instance.new("Frame", NotificationContainer)
    notif.BackgroundColor3 = Colors.Content
    notif.BackgroundTransparency = 0.04
    notif.BorderSizePixel = 0
    notif.Size = UDim2.new(1, 0, 0, 0)
    notif.ClipsDescendants = true
    notif.ZIndex = 1000
    local corner = Instance.new("UICorner", notif)
    corner.CornerRadius = UDim.new(0, 10)
    local stroke = Instance.new("UIStroke", notif)
    stroke.Color = Colors.BorderLight
    stroke.Thickness = 1
    local accentLine = Instance.new("Frame", notif)
    accentLine.Size = UDim2.new(0, 3, 1, -10)
    accentLine.Position = UDim2.new(0, 6, 0, 5)
    accentLine.BackgroundColor3 = color
    accentLine.BorderSizePixel = 0
    Instance.new("UICorner", accentLine).CornerRadius = UDim.new(1, 0)

    local textLabel = Instance.new("TextLabel", notif)
    textLabel.BackgroundTransparency = 1
    textLabel.Size = UDim2.new(1, -26, 0, 0)
    textLabel.Position = UDim2.new(0, 18, 0, 8)
    textLabel.Text = text
    textLabel.TextColor3 = Colors.Text
    textLabel.Font = Enum.Font.GothamMedium
    textLabel.TextSize = 13
    textLabel.TextXAlignment = Enum.TextXAlignment.Left
    textLabel.TextWrapped = true
    textLabel.AutomaticSize = Enum.AutomaticSize.Y

    local progressBar = Instance.new("Frame", notif)
    progressBar.Size = UDim2.new(0, 0, 0, 2)
    progressBar.Position = UDim2.new(0, 0, 1, -2)
    progressBar.BackgroundColor3 = color
    progressBar.BorderSizePixel = 0

    task.spawn(function()
        task.wait()
        local h = math.max(36, textLabel.AbsoluteSize.Y + 18)
        TweenService:Create(notif, TweenInfo.new(0.25, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
            Size = UDim2.new(1, 0, 0, h)
        }):Play()
    end)
    TweenService:Create(progressBar, TweenInfo.new(2.8, Enum.EasingStyle.Linear), {
        Size = UDim2.new(1, 0, 0, 2)
    }):Play()
    task.delay(2.8, function() removeNotif(notif, true) end)
    activeNotifs[notif] = true
end

local function addLog(text)
    if Settings.Logs then notifyUser(text, Colors.AccentLight) end
end

-- =============================================================================
-- UI ENGINE (CLOUDY-INSPIRED OBSIDIAN DARK + 2-COLUMN CARD ARCHITECTURE)
-- =============================================================================
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "drillhook_v3"
ScreenGui.ResetOnSpawn = false
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
ScreenGui.IgnoreGuiInset = true
ScreenGui.DisplayOrder = 100
local screenParentOk, screenParentErr = pcall(function() ScreenGui.Parent = GuiRoot end)
if not screenParentOk or ScreenGui.Parent ~= GuiRoot then
    local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        or LocalPlayer:WaitForChild("PlayerGui", 8)
    local fallbackOk = false
    if playerGui then fallbackOk = pcall(function() ScreenGui.Parent = playerGui end) end
    if not fallbackOk or ScreenGui.Parent ~= playerGui then
        pcall(function() ScreenGui:Destroy() end)
        error("DRILLHOOK: main ScreenGui could not be parented: " .. tostring(screenParentErr))
    end
    GuiRoot = playerGui
end

local MainContainer = Instance.new("Frame", ScreenGui)
MainContainer.Name = "MainContainer"
MainContainer.Size = UDim2.new(0, 880, 0, 560)
MainContainer.Position = UDim2.new(0.5, -440, 0.5, -280)
MainContainer.BackgroundColor3 = Colors.Bg
MainContainer.BorderSizePixel = 0
MainContainer.ClipsDescendants = true
MainContainer.Active = true

local mainUIScale = Instance.new("UIScale", MainContainer)
mainUIScale.Scale = Settings.UIScale or 1

local MainCorner = Instance.new("UICorner", MainContainer)
MainCorner.CornerRadius = UDim.new(0, 16)
local MainStroke = Instance.new("UIStroke", MainContainer)
MainStroke.Color = Colors.Border
MainStroke.Thickness = 1.5

-- Left Sidebar
local Sidebar = Instance.new("Frame", MainContainer)
Sidebar.Name = "Sidebar"
Sidebar.Size = UDim2.new(0, 200, 1, 0)
Sidebar.Position = UDim2.new(0, 0, 0, 0)
Sidebar.BackgroundColor3 = Colors.Sidebar
Sidebar.BorderSizePixel = 0
local SidebarCorner = Instance.new("UICorner", Sidebar)
SidebarCorner.CornerRadius = UDim.new(0, 16)
local SidebarRightCover = Instance.new("Frame", Sidebar)
SidebarRightCover.Size = UDim2.new(0, 16, 1, 0)
SidebarRightCover.Position = UDim2.new(1, -16, 0, 0)
SidebarRightCover.BackgroundColor3 = Colors.Sidebar
SidebarRightCover.BorderSizePixel = 0
local SidebarDivider = Instance.new("Frame", MainContainer)
SidebarDivider.Size = UDim2.new(0, 1, 1, 0)
SidebarDivider.Position = UDim2.new(0, 200, 0, 0)
SidebarDivider.BackgroundColor3 = Colors.Border
SidebarDivider.BorderSizePixel = 0
SidebarDivider.ZIndex = 5

-- Brand Header (Top-Left inside Sidebar)
local BrandHeader = Instance.new("Frame", Sidebar)
BrandHeader.Size = UDim2.new(1, 0, 0, 68)
BrandHeader.BackgroundTransparency = 1
BrandHeader.ZIndex = 4

local LogoBadge = Instance.new("Frame", BrandHeader)
LogoBadge.Size = UDim2.new(0, 32, 0, 32)
LogoBadge.Position = UDim2.new(0, 16, 0.5, -16)
LogoBadge.BackgroundColor3 = Colors.Row
LogoBadge.BorderSizePixel = 0
Instance.new("UICorner", LogoBadge).CornerRadius = UDim.new(0, 8)
local LogoBadgeStroke = Instance.new("UIStroke", LogoBadge)
LogoBadgeStroke.Color = Colors.BorderLight
LogoBadgeStroke.Thickness = 1

local LogoImg = Instance.new("ImageLabel", LogoBadge)
LogoImg.Image = "rbxassetid://137706621069049"
LogoImg.BackgroundTransparency = 1
LogoImg.Size = UDim2.new(1, -6, 1, -6)
LogoImg.Position = UDim2.new(0, 3, 0, 3)

local BrandTitle = Instance.new("TextLabel", BrandHeader)
BrandTitle.Size = UDim2.new(1, -60, 0, 18)
BrandTitle.Position = UDim2.new(0, 56, 0, 16)
BrandTitle.BackgroundTransparency = 1
BrandTitle.RichText = true
BrandTitle.Text = string.format('drill<font color="#%02X%02X%02X">hook</font>',
    math.floor(Colors.Accent.R * 255 + 0.5),
    math.floor(Colors.Accent.G * 255 + 0.5),
    math.floor(Colors.Accent.B * 255 + 0.5))
BrandTitle.TextColor3 = Colors.Text
BrandTitle.Font = Enum.Font.GothamBold
BrandTitle.TextSize = 14
BrandTitle.TextXAlignment = Enum.TextXAlignment.Left

local BrandSub = Instance.new("TextLabel", BrandHeader)
BrandSub.Size = UDim2.new(1, -60, 0, 14)
BrandSub.Position = UDim2.new(0, 56, 0, 35)
BrandSub.BackgroundTransparency = 1
BrandSub.Text = "v3.3.1 • Private Client"
BrandSub.TextColor3 = Colors.TextDim
BrandSub.Font = Enum.Font.Gotham
BrandSub.TextSize = 10
BrandSub.TextXAlignment = Enum.TextXAlignment.Left

local NavContainer = Instance.new("Frame", Sidebar)
NavContainer.Size = UDim2.new(1, -24, 1, -110)
NavContainer.Position = UDim2.new(0, 12, 0, 74)
NavContainer.BackgroundTransparency = 1
NavContainer.ZIndex = 4
local NavLayout = Instance.new("UIListLayout", NavContainer)
NavLayout.Padding = UDim.new(0, 6)
NavLayout.SortOrder = Enum.SortOrder.LayoutOrder

local SidebarFooter = Instance.new("TextLabel", Sidebar)
SidebarFooter.Size = UDim2.new(1, -24, 0, 24)
SidebarFooter.Position = UDim2.new(0, 12, 1, -30)
SidebarFooter.BackgroundTransparency = 1
SidebarFooter.Text = "by rkyza • shavd"
SidebarFooter.TextColor3 = Colors.TextDim
SidebarFooter.Font = Enum.Font.Gotham
SidebarFooter.TextSize = 10
SidebarFooter.TextXAlignment = Enum.TextXAlignment.Left
SidebarFooter.ZIndex = 4

-- Top Header (Right of Sidebar)
local TopBar = Instance.new("Frame", MainContainer)
TopBar.Size = UDim2.new(1, -201, 0, 48)
TopBar.Position = UDim2.new(0, 201, 0, 0)
TopBar.BackgroundTransparency = 1
TopBar.ZIndex = 10

local TopBarDivider = Instance.new("Frame", MainContainer)
TopBarDivider.Size = UDim2.new(1, -201, 0, 1)
TopBarDivider.Position = UDim2.new(0, 201, 0, 48)
TopBarDivider.BackgroundColor3 = Colors.Border
TopBarDivider.BorderSizePixel = 0

local ActiveTabTitle = Instance.new("TextLabel", TopBar)
ActiveTabTitle.Size = UDim2.new(0, 260, 1, 0)
ActiveTabTitle.Position = UDim2.new(0, 18, 0, 0)
ActiveTabTitle.BackgroundTransparency = 1
ActiveTabTitle.Text = "◉  Combat"
ActiveTabTitle.TextColor3 = Colors.Text
ActiveTabTitle.Font = Enum.Font.GothamBold
ActiveTabTitle.TextSize = 13
ActiveTabTitle.TextXAlignment = Enum.TextXAlignment.Left

local uiVisible = true
local function toggleUI()
    uiVisible = not uiVisible
    local animDiv = math.max(0.25, Settings.UIAnimationSpeed or 1)
    if uiVisible then
        MainContainer.Visible = true
        TweenService:Create(MainContainer, TweenInfo.new(0.22 / animDiv, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
            Size = UDim2.new(0, 880, 0, 560)
        }):Play()
    else
        TweenService:Create(MainContainer, TweenInfo.new(0.2 / animDiv, Enum.EasingStyle.Quart, Enum.EasingDirection.In), {
            Size = UDim2.new(0, 880, 0, 0)
        }):Play()
        task.delay(0.21 / animDiv, function()
            if not uiVisible and MainContainer then MainContainer.Visible = false end
        end)
    end
end

local CloseBtn = Instance.new("TextButton", TopBar)
CloseBtn.Size = UDim2.new(0, 28, 0, 28)
CloseBtn.Position = UDim2.new(1, -40, 0.5, -14)
CloseBtn.BackgroundColor3 = Colors.Row
CloseBtn.Text = "✕"
CloseBtn.TextColor3 = Colors.TextDim
CloseBtn.Font = Enum.Font.GothamBold
CloseBtn.TextSize = 13
CloseBtn.AutoButtonColor = false
Instance.new("UICorner", CloseBtn).CornerRadius = UDim.new(0, 7)
local CloseStroke = Instance.new("UIStroke", CloseBtn)
CloseStroke.Color = Colors.Border
CloseStroke.Thickness = 1
CloseBtn.MouseButton1Click:Connect(toggleUI)

local PanicTopBtn = Instance.new("TextButton", TopBar)
PanicTopBtn.Size = UDim2.new(0, 64, 0, 28)
PanicTopBtn.Position = UDim2.new(1, -112, 0.5, -14)
PanicTopBtn.BackgroundColor3 = Colors.Row
PanicTopBtn.Text = "Panic"
PanicTopBtn.TextColor3 = Colors.Danger
PanicTopBtn.Font = Enum.Font.GothamBold
PanicTopBtn.TextSize = 11
PanicTopBtn.AutoButtonColor = false
Instance.new("UICorner", PanicTopBtn).CornerRadius = UDim.new(0, 7)
local PanicTopStroke = Instance.new("UIStroke", PanicTopBtn)
PanicTopStroke.Color = Colors.Border
PanicTopStroke.Thickness = 1
PanicTopBtn.MouseButton1Click:Connect(function()
    if panicUnload then panicUnload() end
end)

-- Dragging on TopBar + BrandHeader
local dragging, dragStart, startPos
local function startDrag(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStart = input.Position
        startPos = MainContainer.Position
    end
end
trackConn(TopBar.InputBegan:Connect(startDrag))
trackConn(BrandHeader.InputBegan:Connect(startDrag))
trackConn(UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
end))
trackConn(UserInputService.InputChanged:Connect(function(input)
    if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
        local delta = input.Position - dragStart
        MainContainer.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end))

-- Theme Live Re-coloring Engine
local function replaceThemeColor(oldColor, newColor)
    if oldColor == newColor then return end
    for _, root in ipairs({ScreenGui, NotificationScreenGui}) do
        for _, obj in ipairs(root:GetDescendants()) do
            for _, property in ipairs({"BackgroundColor3", "TextColor3", "TextStrokeColor3", "ImageColor3", "ScrollBarImageColor3"}) do
                local ok, current = pcall(function() return obj[property] end)
                if ok and current == oldColor then pcall(function() obj[property] = newColor end) end
            end
            if obj:IsA("UIStroke") and obj.Color == oldColor then obj.Color = newColor end
        end
    end
end

local function applyThemeColor(colorKey, newColor)
    local oldColor = Colors[colorKey]
    if typeof(newColor) ~= "Color3" then return end
    replaceThemeColor(oldColor, newColor)
    Colors[colorKey] = newColor
    if colorKey == "Accent" then
        local hex = string.format("#%02X%02X%02X", math.floor(newColor.R * 255), math.floor(newColor.G * 255), math.floor(newColor.B * 255))
        BrandTitle.Text = 'drill<font color="' .. hex .. '">hook</font>'
    end
end

-- Tabs System (2-Column Grid inside each Tab)
local Tabs = {}
local TabPages = {}
local ActiveTab = nil

local function CreateTab(name, icon)
    local btn = Instance.new("TextButton", NavContainer)
    btn.Name = name
    btn.Size = UDim2.new(1, 0, 0, 36)
    btn.BackgroundColor3 = Colors.Sidebar
    btn.Text = "  " .. (icon or "•") .. "   " .. name
    btn.TextColor3 = Colors.TextDim
    btn.Font = Enum.Font.GothamMedium
    btn.TextSize = 13
    btn.TextXAlignment = Enum.TextXAlignment.Left
    btn.AutoButtonColor = false
    Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 9)
    local btnStroke = Instance.new("UIStroke", btn)
    btnStroke.Color = Colors.Border
    btnStroke.Thickness = 1
    btnStroke.Transparency = 1

    local page = Instance.new("ScrollingFrame", MainContainer)
    page.Name = name .. "_Page"
    page.Size = UDim2.new(1, -216, 1, -60)
    page.Position = UDim2.new(0, 208, 0, 54)
    page.BackgroundTransparency = 1
    page.BorderSizePixel = 0
    page.ScrollBarThickness = 4
    page.ScrollBarImageColor3 = Colors.BorderLight
    page.CanvasSize = UDim2.new(0, 0, 0, 0)
    page.AutomaticCanvasSize = Enum.AutomaticSize.Y
    page.Visible = false

    local pagePad = Instance.new("UIPadding", page)
    pagePad.PaddingTop = UDim.new(0, 6)
    pagePad.PaddingBottom = UDim.new(0, 12)
    pagePad.PaddingLeft = UDim.new(0, 6)
    pagePad.PaddingRight = UDim.new(0, 10)

    local columnsWrapper = Instance.new("Frame", page)
    columnsWrapper.Size = UDim2.new(1, 0, 0, 0)
    columnsWrapper.BackgroundTransparency = 1
    columnsWrapper.AutomaticSize = Enum.AutomaticSize.Y

    local leftCol = Instance.new("Frame", columnsWrapper)
    leftCol.Name = "LeftColumn"
    leftCol.Size = UDim2.new(0.5, -6, 0, 0)
    leftCol.Position = UDim2.new(0, 0, 0, 0)
    leftCol.BackgroundTransparency = 1
    leftCol.AutomaticSize = Enum.AutomaticSize.Y
    local leftLayout = Instance.new("UIListLayout", leftCol)
    leftLayout.Padding = UDim.new(0, 10)
    leftLayout.SortOrder = Enum.SortOrder.LayoutOrder

    local rightCol = Instance.new("Frame", columnsWrapper)
    rightCol.Name = "RightColumn"
    rightCol.Size = UDim2.new(0.5, -6, 0, 0)
    rightCol.Position = UDim2.new(0.5, 6, 0, 0)
    rightCol.BackgroundTransparency = 1
    rightCol.AutomaticSize = Enum.AutomaticSize.Y
    local rightLayout = Instance.new("UIListLayout", rightCol)
    rightLayout.Padding = UDim.new(0, 10)
    rightLayout.SortOrder = Enum.SortOrder.LayoutOrder

    Tabs[name] = {Btn = btn, Stroke = btnStroke, Icon = icon or "•"}
    TabPages[name] = page

    btn.MouseEnter:Connect(function()
        if ActiveTab ~= name then
            TweenService:Create(btn, TweenInfo.new(0.14), {BackgroundColor3 = Colors.Content, TextColor3 = Colors.Text}):Play()
        end
    end)
    btn.MouseLeave:Connect(function()
        if ActiveTab ~= name then
            TweenService:Create(btn, TweenInfo.new(0.14), {BackgroundColor3 = Colors.Sidebar, TextColor3 = Colors.TextDim}):Play()
        end
    end)
    btn.MouseButton1Click:Connect(function()
        for _, info in pairs(Tabs) do
            info.Btn.BackgroundColor3 = Colors.Sidebar
            info.Btn.TextColor3 = Colors.TextDim
            info.Stroke.Transparency = 1
        end
        for _, p in pairs(TabPages) do p.Visible = false end
        btn.BackgroundColor3 = Colors.Row
        btn.TextColor3 = Colors.Text
        btnStroke.Transparency = 0
        page.Visible = true
        ActiveTab = name
        ActiveTabTitle.Text = (icon or "•") .. "  " .. name
    end)

    return leftCol, rightCol
end

local function CreateSection(parent, title)
    local section = Instance.new("Frame", parent)
    section.Name = title
    section.Size = UDim2.new(1, 0, 0, 0)
    section.BackgroundColor3 = Colors.Content
    section.BorderSizePixel = 0
    section.AutomaticSize = Enum.AutomaticSize.Y
    Instance.new("UICorner", section).CornerRadius = UDim.new(0, 12)
    local stroke = Instance.new("UIStroke", section)
    stroke.Color = Colors.Border
    stroke.Thickness = 1

    local padding = Instance.new("UIPadding", section)
    padding.PaddingTop = UDim.new(0, 11)
    padding.PaddingBottom = UDim.new(0, 11)
    padding.PaddingLeft = UDim.new(0, 11)
    padding.PaddingRight = UDim.new(0, 11)

    local layout = Instance.new("UIListLayout", section)
    layout.Padding = UDim.new(0, 7)
    layout.SortOrder = Enum.SortOrder.LayoutOrder

    local titleLbl = Instance.new("TextLabel", section)
    titleLbl.Size = UDim2.new(1, 0, 0, 18)
    titleLbl.BackgroundTransparency = 1
    titleLbl.Text = title
    titleLbl.TextColor3 = Colors.Text
    titleLbl.Font = Enum.Font.GothamBold
    titleLbl.TextSize = 13
    titleLbl.TextXAlignment = Enum.TextXAlignment.Left

    return section
end

local function registerControl(settingKey, label, control)
    UIControls[label] = control
    if settingKey then ControlRegistry[settingKey] = control end
    return control
end

local function CreateToggle(parent, text, subtext, default, callback, settingKey)
    local hasSub = type(subtext) == "string" and subtext ~= ""
    local row = Instance.new("Frame", parent)
    row.Size = UDim2.new(1, 0, 0, hasSub and 46 or 36)
    row.BackgroundColor3 = Colors.Row
    row.BorderSizePixel = 0
    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 9)
    local rowStroke = Instance.new("UIStroke", row)
    rowStroke.Color = Colors.Border
    rowStroke.Thickness = 1

    local lbl = Instance.new("TextLabel", row)
    lbl.Size = UDim2.new(1, -64, 0, 16)
    lbl.Position = UDim2.new(0, 11, 0, hasSub and 7 or 10)
    lbl.BackgroundTransparency = 1
    lbl.Text = text
    lbl.TextColor3 = Colors.Text
    lbl.Font = Enum.Font.GothamMedium
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left

    if hasSub then
        local subLbl = Instance.new("TextLabel", row)
        subLbl.Size = UDim2.new(1, -64, 0, 13)
        subLbl.Position = UDim2.new(0, 11, 0, 24)
        subLbl.BackgroundTransparency = 1
        subLbl.Text = subtext
        subLbl.TextColor3 = Colors.TextDim
        subLbl.Font = Enum.Font.Gotham
        subLbl.TextSize = 10
        subLbl.TextXAlignment = Enum.TextXAlignment.Left
        subLbl.TextTruncate = Enum.TextTruncate.AtEnd
    end

    local toggleBg = Instance.new("Frame", row)
    toggleBg.Size = UDim2.new(0, 38, 0, 20)
    toggleBg.Position = UDim2.new(1, -48, 0.5, -10)
    toggleBg.BackgroundColor3 = default and Colors.Accent or Colors.Disabled
    toggleBg.BorderSizePixel = 0
    Instance.new("UICorner", toggleBg).CornerRadius = UDim.new(1, 0)

    local circle = Instance.new("Frame", toggleBg)
    circle.Size = UDim2.new(0, 14, 0, 14)
    circle.Position = default and UDim2.new(1, -17, 0.5, -7) or UDim2.new(0, 3, 0.5, -7)
    circle.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    circle.BorderSizePixel = 0
    Instance.new("UICorner", circle).CornerRadius = UDim.new(1, 0)

    local clickBtn = Instance.new("TextButton", row)
    clickBtn.Size = UDim2.new(1, 0, 1, 0)
    clickBtn.BackgroundTransparency = 1
    clickBtn.Text = ""
    clickBtn.AutoButtonColor = false

    local state = default == true
    local function applyVisual(v)
        local speed = math.max(0.25, Settings.UIAnimationSpeed or 1)
        local ti = TweenInfo.new(0.18 / speed, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
        TweenService:Create(toggleBg, ti, {BackgroundColor3 = v and Colors.Accent or Colors.Disabled}):Play()
        TweenService:Create(circle, ti, {Position = v and UDim2.new(1, -17, 0.5, -7) or UDim2.new(0, 3, 0.5, -7)}):Play()
    end

    clickBtn.MouseButton1Click:Connect(function()
        state = not state
        applyVisual(state)
        if callback then callback(state) end
    end)

    local control = {
        Set = function(v)
            state = not not v
            applyVisual(state)
            if callback then callback(state) end
        end,
        SetSilent = function(v)
            state = not not v
            applyVisual(state)
        end,
        Get = function() return state end
    }
    return registerControl(settingKey, text, control)
end

local function CreateSlider(parent, text, subtext, min, max, default, callback, integerOnly, decimals, settingKey)
    local hasSub = type(subtext) == "string" and subtext ~= ""
    local row = Instance.new("Frame", parent)
    row.Size = UDim2.new(1, 0, 0, hasSub and 52 or 44)
    row.BackgroundColor3 = Colors.Row
    row.BorderSizePixel = 0
    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 9)
    local rowStroke = Instance.new("UIStroke", row)
    rowStroke.Color = Colors.Border
    rowStroke.Thickness = 1

    local lbl = Instance.new("TextLabel", row)
    lbl.Size = UDim2.new(0.65, 0, 0, 16)
    lbl.Position = UDim2.new(0, 11, 0, 6)
    lbl.BackgroundTransparency = 1
    lbl.Text = text
    lbl.TextColor3 = Colors.Text
    lbl.Font = Enum.Font.GothamMedium
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left

    if hasSub then
        local subLbl = Instance.new("TextLabel", row)
        subLbl.Size = UDim2.new(0.65, 0, 0, 12)
        subLbl.Position = UDim2.new(0, 11, 0, 21)
        subLbl.BackgroundTransparency = 1
        subLbl.Text = subtext
        subLbl.TextColor3 = Colors.TextDim
        subLbl.Font = Enum.Font.Gotham
        subLbl.TextSize = 10
        subLbl.TextXAlignment = Enum.TextXAlignment.Left
        subLbl.TextTruncate = Enum.TextTruncate.AtEnd
    end

    local valBadge = Instance.new("TextLabel", row)
    valBadge.Size = UDim2.new(0, 44, 0, 18)
    valBadge.Position = UDim2.new(1, -54, 0, 6)
    valBadge.BackgroundColor3 = Colors.Content
    valBadge.Text = tostring(default)
    valBadge.TextColor3 = Colors.Text
    valBadge.Font = Enum.Font.GothamBold
    valBadge.TextSize = 11
    Instance.new("UICorner", valBadge).CornerRadius = UDim.new(0, 5)
    local vbStroke = Instance.new("UIStroke", valBadge)
    vbStroke.Color = Colors.Border
    vbStroke.Thickness = 1

    local track = Instance.new("Frame", row)
    track.Size = UDim2.new(1, -22, 0, 5)
    track.Position = UDim2.new(0, 11, 1, -12)
    track.BackgroundColor3 = Colors.Disabled
    track.BorderSizePixel = 0
    Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)

    local fill = Instance.new("Frame", track)
    fill.Size = UDim2.new(math.clamp((default - min) / (max - min), 0, 1), 0, 1, 0)
    fill.BackgroundColor3 = Colors.Accent
    fill.BorderSizePixel = 0
    Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)

    local thumb = Instance.new("Frame", track)
    thumb.Size = UDim2.new(0, 12, 0, 12)
    thumb.Position = UDim2.new(math.clamp((default - min) / (max - min), 0, 1), -6, 0.5, -6)
    thumb.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    thumb.BorderSizePixel = 0
    Instance.new("UICorner", thumb).CornerRadius = UDim.new(1, 0)

    local drag = false
    local val = default
    local precision = integerOnly and 0 or math.clamp(tonumber(decimals) or 1, 0, 3)
    local multiplier = 10 ^ precision
    local function quantize(number)
        if integerOnly then return math.floor(number + 0.5) end
        return math.floor(number * multiplier + 0.5) / multiplier
    end
    local function update(x)
        if track.AbsoluteSize.X <= 0 then return end
        local rel = math.clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
        val = quantize(min + (max - min) * rel)
        local ratio = (val - min) / (max - min)
        fill.Size = UDim2.new(ratio, 0, 1, 0)
        thumb.Position = UDim2.new(ratio, -6, 0.5, -6)
        valBadge.Text = tostring(val)
        if callback then callback(val) end
    end
    trackConn(thumb.InputBegan:Connect(function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then drag = true end end))
    trackConn(track.InputBegan:Connect(function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then update(i.Position.X); drag = true end end))
    trackConn(UserInputService.InputEnded:Connect(function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then drag = false end end))
    trackConn(UserInputService.InputChanged:Connect(function(i) if drag and i.UserInputType == Enum.UserInputType.MouseMovement then update(i.Position.X) end end))

    local control = {
        Get = function() return val end,
        Set = function(v)
            val = quantize(math.clamp(tonumber(v) or min, min, max))
            local ratio = (val - min) / (max - min)
            fill.Size = UDim2.new(ratio, 0, 1, 0)
            thumb.Position = UDim2.new(ratio, -6, 0.5, -6)
            valBadge.Text = tostring(val)
            if callback then callback(val) end
        end
    }
    return registerControl(settingKey, text, control)
end

local function CreateDropdown(parent, text, options, defaultIdx, callback, settingKey)
    local row = Instance.new("Frame", parent)
    row.Size = UDim2.new(1, 0, 0, 56)
    row.BackgroundColor3 = Colors.Row
    row.BorderSizePixel = 0
    row.ZIndex = 5
    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 9)
    local rowStroke = Instance.new("UIStroke", row)
    rowStroke.Color = Colors.Border
    rowStroke.Thickness = 1

    local lbl = Instance.new("TextLabel", row)
    lbl.Size = UDim2.new(1, -22, 0, 16)
    lbl.Position = UDim2.new(0, 11, 0, 6)
    lbl.BackgroundTransparency = 1
    lbl.Text = text
    lbl.TextColor3 = Colors.Text
    lbl.Font = Enum.Font.GothamMedium
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left

    local btn = Instance.new("TextButton", row)
    btn.Size = UDim2.new(1, -22, 0, 24)
    btn.Position = UDim2.new(0, 11, 0, 25)
    btn.BackgroundColor3 = Colors.Content
    btn.Text = "  " .. (options[defaultIdx] or options[1] or "") .. "  ▼"
    btn.TextColor3 = Colors.Text
    btn.Font = Enum.Font.Gotham
    btn.TextSize = 11
    btn.TextXAlignment = Enum.TextXAlignment.Left
    btn.AutoButtonColor = false
    Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)
    local btnStroke = Instance.new("UIStroke", btn)
    btnStroke.Color = Colors.BorderLight
    btnStroke.Thickness = 1

    local list = Instance.new("Frame", row)
    list.Size = UDim2.new(1, -22, 0, #options * 24)
    list.Position = UDim2.new(0, 11, 0, 52)
    list.BackgroundColor3 = Colors.Content
    list.Visible = false
    list.ZIndex = 12
    Instance.new("UICorner", list).CornerRadius = UDim.new(0, 6)
    local listStroke = Instance.new("UIStroke", list)
    listStroke.Color = Colors.BorderLight
    listStroke.Thickness = 1
    Instance.new("UIListLayout", list)

    local open = false
    local current = options[defaultIdx] or options[1]
    local function setOpen(v)
        open = v
        list.Visible = open
        row.Size = open and UDim2.new(1, 0, 0, 58 + #options * 24) or UDim2.new(1, 0, 0, 56)
    end

    local dropdownObj = {
        Get = function() return current end,
        Update = function(newOptions, newDefaultIdx)
            options = newOptions
            current = options[newDefaultIdx or 1]
            btn.Text = "  " .. current .. "  ▼"
            list.Size = UDim2.new(1, -22, 0, math.max(1, #options) * 24)
            for _, child in ipairs(list:GetChildren()) do
                if child:IsA("TextButton") then child:Destroy() end
            end
            for i, opt in ipairs(options) do
                local item = Instance.new("TextButton", list)
                item.Size = UDim2.new(1, 0, 0, 24)
                item.BackgroundColor3 = Colors.Content
                item.Text = "  " .. opt
                item.TextColor3 = Colors.Text
                item.Font = Enum.Font.Gotham
                item.TextSize = 11
                item.TextXAlignment = Enum.TextXAlignment.Left
                item.ZIndex = 13
                item.AutoButtonColor = false
                item.MouseEnter:Connect(function() item.BackgroundColor3 = Colors.Accent end)
                item.MouseLeave:Connect(function() item.BackgroundColor3 = Colors.Content end)
                item.MouseButton1Click:Connect(function()
                    current = opt
                    btn.Text = "  " .. opt .. "  ▼"
                    setOpen(false)
                    if callback then callback(opt, i) end
                end)
            end
        end
    }
    dropdownObj.Update(options, defaultIdx)
    dropdownObj.SetSilent = function(value)
        if table.find(options, value) then
            current = value
            btn.Text = "  " .. current .. "  ▼"
            setOpen(false)
        end
    end
    dropdownObj.Set = function(value)
        local index = table.find(options, value)
        if not index then return end
        current = value
        btn.Text = "  " .. current .. "  ▼"
        setOpen(false)
        if callback then callback(value, index) end
    end
    btn.MouseButton1Click:Connect(function() setOpen(not open) end)
    return registerControl(settingKey, text, dropdownObj)
end

local function CreateKeybind(parent, text, defaultKey, callback, settingKey)
    local row = Instance.new("Frame", parent)
    row.Size = UDim2.new(1, 0, 0, 36)
    row.BackgroundColor3 = Colors.Row
    row.BorderSizePixel = 0
    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 9)
    local rowStroke = Instance.new("UIStroke", row)
    rowStroke.Color = Colors.Border
    rowStroke.Thickness = 1

    local lbl = Instance.new("TextLabel", row)
    lbl.Size = UDim2.new(0.6, 0, 1, 0)
    lbl.Position = UDim2.new(0, 11, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = text
    lbl.TextColor3 = Colors.Text
    lbl.Font = Enum.Font.GothamMedium
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left

    local btn = Instance.new("TextButton", row)
    btn.Size = UDim2.new(0.32, 0, 0, 22)
    btn.Position = UDim2.new(0.65, 0, 0.5, -11)
    btn.BackgroundColor3 = Colors.Content
    btn.Text = "[" .. defaultKey.Name .. "]"
    btn.TextColor3 = Colors.AccentLight
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = 10
    btn.AutoButtonColor = false
    Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)
    local btnStroke = Instance.new("UIStroke", btn)
    btnStroke.Color = Colors.BorderLight
    btnStroke.Thickness = 1

    local listening = false
    local key = defaultKey
    btn.MouseButton1Click:Connect(function()
        listening = true
        btn.Text = "[...]"
    end)
    trackConn(UserInputService.InputBegan:Connect(function(input, gpe)
        if gpe or not listening then return end
        if input.KeyCode == Enum.KeyCode.Escape then
            key = Enum.KeyCode.Unknown
            btn.Text = "[Unknown]"
            listening = false
            if callback then callback(key) end
        elseif input.KeyCode ~= Enum.KeyCode.Unknown then
            key = input.KeyCode
            btn.Text = "[" .. key.Name .. "]"
            listening = false
            if callback then callback(key) end
        end
    end))

    local control = {
        Get = function() return key end,
        Set = function(v)
            key = v
            btn.Text = "[" .. key.Name .. "]"
            listening = false
            if callback then callback(key) end
        end
    }
    return registerControl(settingKey, text, control)
end

local function CreateButton(parent, text, color, callback)
    local btn = Instance.new("TextButton", parent)
    btn.Size = UDim2.new(1, 0, 0, 32)
    btn.BackgroundColor3 = color or Colors.Row
    btn.Text = text
    btn.TextColor3 = Colors.Text
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = 12
    btn.AutoButtonColor = false
    Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 8)
    local stroke = Instance.new("UIStroke", btn)
    stroke.Color = Colors.BorderLight
    stroke.Thickness = 1
    btn.MouseEnter:Connect(function()
        TweenService:Create(btn, TweenInfo.new(0.12), {BackgroundColor3 = color and Colors.AccentHover or Colors.Disabled}):Play()
    end)
    btn.MouseLeave:Connect(function()
        TweenService:Create(btn, TweenInfo.new(0.12), {BackgroundColor3 = color or Colors.Row}):Play()
    end)
    btn.MouseButton1Click:Connect(function() if callback then callback() end end)
    return btn
end

local function CreateInput(parent, text, placeholder, callback, settingKey)
    local row = Instance.new("Frame", parent)
    row.Size = UDim2.new(1, 0, 0, 56)
    row.BackgroundColor3 = Colors.Row
    row.BorderSizePixel = 0
    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 9)
    local rowStroke = Instance.new("UIStroke", row)
    rowStroke.Color = Colors.Border
    rowStroke.Thickness = 1

    local lbl = Instance.new("TextLabel", row)
    lbl.Size = UDim2.new(1, -22, 0, 16)
    lbl.Position = UDim2.new(0, 11, 0, 6)
    lbl.BackgroundTransparency = 1
    lbl.Text = text
    lbl.TextColor3 = Colors.Text
    lbl.Font = Enum.Font.GothamMedium
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left

    local box = Instance.new("TextBox", row)
    box.Size = UDim2.new(1, -22, 0, 24)
    box.Position = UDim2.new(0, 11, 0, 25)
    box.BackgroundColor3 = Colors.Content
    box.PlaceholderText = placeholder
    box.PlaceholderColor3 = Colors.TextDim
    box.Text = ""
    box.TextColor3 = Colors.Text
    box.Font = Enum.Font.Gotham
    box.TextSize = 11
    box.TextXAlignment = Enum.TextXAlignment.Left
    box.ClearTextOnFocus = false
    Instance.new("UICorner", box).CornerRadius = UDim.new(0, 6)
    local bStroke = Instance.new("UIStroke", box)
    bStroke.Color = Colors.BorderLight
    bStroke.Thickness = 1
    Instance.new("UIPadding", box).PaddingLeft = UDim.new(0, 8)
    box.FocusLost:Connect(function() if callback then callback(box.Text) end end)

    local control = {
        Get = function() return box.Text end,
        Set = function(v) box.Text = tostring(v or ""); if callback then callback(box.Text) end end
    }
    return registerControl(settingKey, text, control)
end

local closeActiveColorPicker = nil

local function CreateColorPicker(parent, text, defaultColor, callback, settingKey)
    local row = Instance.new("Frame", parent)
    row.Size = UDim2.new(1, 0, 0, 36)
    row.BackgroundColor3 = Colors.Row
    row.BorderSizePixel = 0
    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 9)
    local rowStroke = Instance.new("UIStroke", row)
    rowStroke.Color = Colors.Border
    rowStroke.Thickness = 1

    local lbl = Instance.new("TextLabel", row)
    lbl.Size = UDim2.new(0.7, 0, 1, 0)
    lbl.Position = UDim2.new(0, 11, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = text
    lbl.TextColor3 = Colors.Text
    lbl.Font = Enum.Font.GothamMedium
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left

    local colorBtn = Instance.new("TextButton", row)
    colorBtn.Size = UDim2.new(0, 44, 0, 20)
    colorBtn.Position = UDim2.new(1, -54, 0.5, -10)
    colorBtn.BackgroundColor3 = defaultColor
    colorBtn.Text = ""
    colorBtn.AutoButtonColor = false
    Instance.new("UICorner", colorBtn).CornerRadius = UDim.new(0, 6)
    local btnStroke = Instance.new("UIStroke", colorBtn)
    btnStroke.Color = Colors.BorderLight
    btnStroke.Thickness = 1.2

    -- The picker is placed directly below its swatch, not in a centered modal.
    local panel = Instance.new("Frame", parent)
    panel.Name = "InlineColorPicker"
    panel.Size = UDim2.new(1, 0, 0, 0)
    panel.BackgroundColor3 = Colors.Content
    panel.BorderSizePixel = 0
    panel.ClipsDescendants = true
    panel.Visible = false
    Instance.new("UICorner", panel).CornerRadius = UDim.new(0, 9)
    local panelStroke = Instance.new("UIStroke", panel)
    panelStroke.Color = Colors.Border
    panelStroke.Thickness = 1

    local hue, saturation, value = defaultColor:ToHSV()
    local isOpen = false
    local dragMode = nil
    local dragChangedConnection, dragEndedConnection
    local panelHeight = 196

    local svArea = Instance.new("Frame", panel)
    svArea.Position = UDim2.fromOffset(10, 9)
    svArea.Size = UDim2.new(1, -20, 0, 116)
    svArea.BackgroundColor3 = Color3.fromHSV(hue, 1, 1)
    svArea.BorderSizePixel = 0
    svArea.Active = true
    svArea.ClipsDescendants = true
    Instance.new("UICorner", svArea).CornerRadius = UDim.new(0, 6)
    local svStroke = Instance.new("UIStroke", svArea)
    svStroke.Color = Colors.BorderLight
    svStroke.Thickness = 1

    local whiteOverlay = Instance.new("Frame", svArea)
    whiteOverlay.Size = UDim2.fromScale(1, 1)
    whiteOverlay.BackgroundColor3 = Color3.new(1, 1, 1)
    whiteOverlay.BorderSizePixel = 0
    local whiteGradient = Instance.new("UIGradient", whiteOverlay)
    whiteGradient.Rotation = 0
    whiteGradient.Transparency = NumberSequence.new({
        NumberSequenceKeypoint.new(0, 0),
        NumberSequenceKeypoint.new(1, 1),
    })

    local blackOverlay = Instance.new("Frame", svArea)
    blackOverlay.Size = UDim2.fromScale(1, 1)
    blackOverlay.BackgroundColor3 = Color3.new(0, 0, 0)
    blackOverlay.BorderSizePixel = 0
    local blackGradient = Instance.new("UIGradient", blackOverlay)
    blackGradient.Rotation = 90
    blackGradient.Transparency = NumberSequence.new({
        NumberSequenceKeypoint.new(0, 1),
        NumberSequenceKeypoint.new(1, 0),
    })

    local selector = Instance.new("Frame", svArea)
    selector.AnchorPoint = Vector2.new(0.5, 0.5)
    selector.Size = UDim2.fromOffset(10, 10)
    selector.BackgroundColor3 = Color3.fromRGB(245, 247, 250)
    selector.BorderSizePixel = 0
    selector.ZIndex = 5
    Instance.new("UICorner", selector).CornerRadius = UDim.new(1, 0)
    local selectorStroke = Instance.new("UIStroke", selector)
    selectorStroke.Color = Color3.fromRGB(28, 31, 37)
    selectorStroke.Thickness = 1.5

    local hueBar = Instance.new("Frame", panel)
    hueBar.Position = UDim2.fromOffset(10, 132)
    hueBar.Size = UDim2.new(1, -20, 0, 14)
    hueBar.BackgroundColor3 = Color3.new(1, 1, 1)
    hueBar.BorderSizePixel = 0
    hueBar.Active = true
    Instance.new("UICorner", hueBar).CornerRadius = UDim.new(0, 5)
    local hueGradient = Instance.new("UIGradient", hueBar)
    hueGradient.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 0, 0)),
        ColorSequenceKeypoint.new(0.17, Color3.fromRGB(255, 255, 0)),
        ColorSequenceKeypoint.new(0.33, Color3.fromRGB(0, 255, 0)),
        ColorSequenceKeypoint.new(0.50, Color3.fromRGB(0, 255, 255)),
        ColorSequenceKeypoint.new(0.67, Color3.fromRGB(0, 0, 255)),
        ColorSequenceKeypoint.new(0.83, Color3.fromRGB(255, 0, 255)),
        ColorSequenceKeypoint.new(1.00, Color3.fromRGB(255, 0, 0)),
    })
    local hueStroke = Instance.new("UIStroke", hueBar)
    hueStroke.Color = Colors.BorderLight
    hueStroke.Thickness = 1

    local hexLabel = Instance.new("TextLabel", panel)
    hexLabel.Position = UDim2.fromOffset(10, 155)
    hexLabel.Size = UDim2.fromOffset(30, 25)
    hexLabel.BackgroundTransparency = 1
    hexLabel.Text = "HEX"
    hexLabel.TextColor3 = Colors.TextDim
    hexLabel.Font = Enum.Font.GothamBold
    hexLabel.TextSize = 10
    hexLabel.TextXAlignment = Enum.TextXAlignment.Left

    local hexBox = Instance.new("TextBox", panel)
    hexBox.Position = UDim2.fromOffset(43, 154)
    hexBox.Size = UDim2.new(1, -91, 0, 27)
    hexBox.BackgroundColor3 = Colors.Row
    hexBox.BorderSizePixel = 0
    hexBox.Text = "#FFFFFF"
    hexBox.TextColor3 = Colors.Text
    hexBox.PlaceholderColor3 = Colors.TextDim
    hexBox.PlaceholderText = "#RRGGBB"
    hexBox.Font = Enum.Font.Code
    hexBox.TextSize = 11
    hexBox.ClearTextOnFocus = false
    hexBox.TextXAlignment = Enum.TextXAlignment.Center
    Instance.new("UICorner", hexBox).CornerRadius = UDim.new(0, 6)
    local hexStroke = Instance.new("UIStroke", hexBox)
    hexStroke.Color = Colors.BorderLight
    hexStroke.Thickness = 1

    local swatch = Instance.new("Frame", panel)
    swatch.Position = UDim2.new(1, -39, 0, 154)
    swatch.Size = UDim2.fromOffset(29, 27)
    swatch.BackgroundColor3 = defaultColor
    swatch.BorderSizePixel = 0
    Instance.new("UICorner", swatch).CornerRadius = UDim.new(0, 6)
    local swatchStroke = Instance.new("UIStroke", swatch)
    swatchStroke.Color = Colors.BorderLight
    swatchStroke.Thickness = 1

    local function toHex(c)
        return string.format("#%02X%02X%02X", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
    end

    local function applyColor(suppressCallback)
        local color = Color3.fromHSV(math.clamp(hue, 0, 1), math.clamp(saturation, 0, 1), math.clamp(value, 0, 1))
        colorBtn.BackgroundColor3 = color
        swatch.BackgroundColor3 = color
        svArea.BackgroundColor3 = Color3.fromHSV(hue, 1, 1)
        selector.Position = UDim2.new(saturation, 0, 1 - value, 0)
        hexBox.Text = toHex(color)
        if callback and not suppressCallback then callback(color) end
    end

    local function parseHex(inputText)
        local raw = tostring(inputText or ""):gsub("#", ""):gsub("%s", "")
        if #raw == 3 and raw:match("^%x%x%x$") then
            raw = raw:sub(1, 1):rep(2) .. raw:sub(2, 2):rep(2) .. raw:sub(3, 3):rep(2)
        end
        if #raw ~= 6 or not raw:match("^%x%x%x%x%x%x$") then return nil end
        local r = tonumber(raw:sub(1, 2), 16)
        local g = tonumber(raw:sub(3, 4), 16)
        local b = tonumber(raw:sub(5, 6), 16)
        return Color3.fromRGB(r, g, b)
    end

    local function closePicker()
        if not isOpen then return end
        isOpen = false
        dragMode = nil
        if dragChangedConnection then dragChangedConnection:Disconnect(); dragChangedConnection = nil end
        if dragEndedConnection then dragEndedConnection:Disconnect(); dragEndedConnection = nil end
        if closeActiveColorPicker == closePicker then closeActiveColorPicker = nil end
        if activeColorPickerPanel == panel then activeColorPickerPanel = nil end
        TweenService:Create(panel, TweenInfo.new(0.18, Enum.EasingStyle.Quart, Enum.EasingDirection.In), {
            Size = UDim2.new(1, 0, 0, 0)
        }):Play()
        task.delay(0.19, function()
            if not isOpen and panel and panel.Parent then panel.Visible = false end
        end)
    end

    local function openPicker()
        if closeActiveColorPicker and closeActiveColorPicker ~= closePicker then
            closeActiveColorPicker()
        end
        isOpen = true
        activeColorPickerPanel = panel
        closeActiveColorPicker = closePicker
        panel.Visible = true
        panel.Size = UDim2.new(1, 0, 0, 0)
        TweenService:Create(panel, TweenInfo.new(0.22, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
            Size = UDim2.new(1, 0, 0, panelHeight)
        }):Play()
        applyColor(true)
    end

    local function updateFromPosition(mode, position)
        if mode == "SV" then
            local size = svArea.AbsoluteSize
            if size.X <= 0 or size.Y <= 0 then return end
            saturation = math.clamp((position.X - svArea.AbsolutePosition.X) / size.X, 0, 1)
            value = 1 - math.clamp((position.Y - svArea.AbsolutePosition.Y) / size.Y, 0, 1)
        elseif mode == "HUE" then
            local width = hueBar.AbsoluteSize.X
            if width <= 0 then return end
            hue = math.clamp((position.X - hueBar.AbsolutePosition.X) / width, 0, 1)
        end
        applyColor()
    end

    local function beginDrag(mode, input)
        if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
        dragMode = mode
        updateFromPosition(mode, UserInputService:GetMouseLocation())
        if dragChangedConnection then dragChangedConnection:Disconnect() end
        if dragEndedConnection then dragEndedConnection:Disconnect() end
        dragChangedConnection = UserInputService.InputChanged:Connect(function(changed)
            if isOpen and dragMode and changed.UserInputType == Enum.UserInputType.MouseMovement then
                updateFromPosition(dragMode, UserInputService:GetMouseLocation())
            end
        end)
        dragEndedConnection = UserInputService.InputEnded:Connect(function(ended)
            if ended.UserInputType == Enum.UserInputType.MouseButton1 then
                dragMode = nil
                if dragChangedConnection then dragChangedConnection:Disconnect(); dragChangedConnection = nil end
                if dragEndedConnection then dragEndedConnection:Disconnect(); dragEndedConnection = nil end
            end
        end)
    end

    trackConn(svArea.InputBegan:Connect(function(input) beginDrag("SV", input) end))
    trackConn(hueBar.InputBegan:Connect(function(input) beginDrag("HUE", input) end))

    hexBox.FocusLost:Connect(function()
        local parsed = parseHex(hexBox.Text)
        if not parsed then
            hexBox.Text = toHex(Color3.fromHSV(hue, saturation, value))
            return
        end
        hue, saturation, value = parsed:ToHSV()
        applyColor()
    end)

    colorBtn.MouseButton1Click:Connect(function()
        if isOpen then closePicker() else openPicker() end
    end)
    -- Initialize the swatch without firing setting callbacks. This is important
    -- for named theme presets: merely creating/opening a picker must not mark
    -- the active theme as Custom.
    applyColor(true)

    local control = {
        Get = function() return colorBtn.BackgroundColor3 end,
        Set = function(v)
            if typeof(v) == "Color3" then
                hue, saturation, value = v:ToHSV()
                applyColor()
            end
        end,
        SetSilent = function(v)
            if typeof(v) == "Color3" then
                hue, saturation, value = v:ToHSV()
                local color = v
                colorBtn.BackgroundColor3 = color
                swatch.BackgroundColor3 = color
                svArea.BackgroundColor3 = Color3.fromHSV(hue, 1, 1)
                selector.Position = UDim2.new(saturation, 0, 1 - value, 0)
                hexBox.Text = toHex(color)
            end
        end,
    }
    return registerControl(settingKey, text, control)
end

-- =============================================================================
-- CREATE TABS (5 CLEAN TABS MATCHING OBSIDIAN LAYOUT)
-- =============================================================================
-- Keep the UI page references under one local to stay below Luau's
-- per-chunk local-register limit. The previous ten locals prevented the
-- script from compiling at all, before ScreenGui creation.
local TabColumns = {}
TabColumns.CombatL, TabColumns.CombatR = CreateTab("Combat", "◎")
TabColumns.VisualsL, TabColumns.VisualsR = CreateTab("Visuals", "👁")
TabColumns.MiscL, TabColumns.MiscR = CreateTab("Misc", "⚡")
TabColumns.ConfigsL, TabColumns.ConfigsR = CreateTab("Configs", "❖")
TabColumns.SettingsL, TabColumns.SettingsR = CreateTab("Settings", "⚙")
TabColumns.SkinchangerL, TabColumns.SkinchangerR = CreateTab("Skinchanger", "✦")

Tabs["Combat"].Btn.BackgroundColor3 = Colors.Row
Tabs["Combat"].Btn.TextColor3 = Colors.Text
Tabs["Combat"].Stroke.Transparency = 0
TabPages["Combat"].Visible = true
ActiveTab = "Combat"
ActiveTabTitle.Text = "◎  Combat"

-- =============================================================================
-- TAB 1: COMBAT
-- =============================================================================
local refreshIgnoreList
local function buildCombatTab()
    local aimbotSec = CreateSection(TabColumns.CombatL, "Aimbot")
    CreateToggle(aimbotSec, "Enable Aimbot", "Lock camera onto valid visible targets", Settings.Aimbot, function(v)
        Settings.Aimbot = v
        addLog("Aimbot " .. (v and "Enabled" or "Disabled"))
        if v then enableAimbot() else disableAimbot() end
    end, "Aimbot")
    CreateKeybind(aimbotSec, "Toggle Key", Settings.AimbotToggleKey, function(k) Settings.AimbotToggleKey = k end, "AimbotToggleKey")
    CreateKeybind(aimbotSec, "Hold Key (Optional)", Settings.AimbotHoldKey, function(k) Settings.AimbotHoldKey = k end, "AimbotHoldKey")
    CreateDropdown(aimbotSec, "Aim Part", {"Head", "UpperTorso", "HumanoidRootPart"}, 1, function(v) Settings.AimbotPart = v end, "AimbotPart")
    CreateDropdown(aimbotSec, "Priority", {"Distance", "FOV", "Health"}, 1, function(v) Settings.AimbotPriority = v end, "AimbotPriority")
    CreateToggle(aimbotSec, "Wall Check", "Ignore targets occluded by solid walls", Settings.AimbotWallCheck, function(v) Settings.AimbotWallCheck = v end, "AimbotWallCheck")
    CreateToggle(aimbotSec, "Smooth Aim", "Interpolate camera rotation smoothly", Settings.AimbotSmooth, function(v) Settings.AimbotSmooth = v end, "AimbotSmooth")
    CreateSlider(aimbotSec, "Smooth Amount", "Smoothing factor per frame", 1, 100, Settings.AimbotSmoothAmount, function(v) Settings.AimbotSmoothAmount = v end, true, 0, "AimbotSmoothAmount")
    CreateToggle(aimbotSec, "Ignore Passive", "Skip passive-flagged players", Settings.AimbotIgnorePassive, function(v) Settings.AimbotIgnorePassive = v end, "AimbotIgnorePassive")
    CreateToggle(aimbotSec, "Ignore Friends", "Skip Roblox friends list", Settings.AimbotIgnoreFriends, function(v) Settings.AimbotIgnoreFriends = v end, "AimbotIgnoreFriends")

    local fovSec = CreateSection(TabColumns.CombatL, "FOV Circle")
    CreateToggle(fovSec, "Enable FOV Circle", "Draw target acquisition radius", Settings.FOVCircleEnabled, function(v) Settings.FOVCircleEnabled = v; updateFOVCircle() end, "FOVCircleEnabled")
    CreateSlider(fovSec, "FOV Radius", "Target acquisition cone in degrees", 10, 60, Settings.AimbotFOV, function(v) Settings.AimbotFOV = v; updateFOVCircle() end, true, 0, "AimbotFOV")
    CreateColorPicker(fovSec, "Circle Color", Settings.FOVCircleColor, function(c) Settings.FOVCircleColor = c; updateFOVCircle() end, "FOVCircleColor")
    CreateSlider(fovSec, "Circle Thickness", nil, 1, 5, Settings.FOVCircleThickness, function(v) Settings.FOVCircleThickness = v; updateFOVCircle() end, true, 0, "FOVCircleThickness")
    CreateSlider(fovSec, "Circle Transparency", nil, 0, 1, Settings.FOVCircleTransparency, function(v) Settings.FOVCircleTransparency = v; updateFOVCircle() end, false, 2, "FOVCircleTransparency")

    local silentSec = CreateSection(TabColumns.CombatR, "Silent Aim")
    CreateToggle(silentSec, "Enable Silent Aim", "Redirect tool muzzle without moving camera", Settings.SilentAim, function(v)
        Settings.SilentAim = v
        if v then enableSilentAim() else disableSilentAim() end
    end, "SilentAim")
    CreateDropdown(silentSec, "Silent Aim Part", {"Head", "HumanoidRootPart", "UpperTorso"}, 2, function(v) Settings.SilentAimPart = v end, "SilentAimPart")

    local weaponSec = CreateSection(TabColumns.CombatR, "Weapon Mods")
    CreateToggle(weaponSec, "No Recoil", "Zero out recoil camera & gun values", Settings.NoRecoil, function(v) Settings.NoRecoil = v; setNoRecoil(v) end, "NoRecoil")
    CreateToggle(weaponSec, "No Sway", "Stabilize weapon aim sway values", Settings.NoSway, function(v) Settings.NoSway = v; setNoSway(v) end, "NoSway")
    CreateToggle(weaponSec, "Trigger Bot", "Fire automatically when crosshair hits enemy", Settings.TriggerBot, function(v) Settings.TriggerBot = v; if v then enableTriggerBot() else disableTriggerBot() end end, "TriggerBot")
    CreateToggle(weaponSec, "Infinite Ammo", "Keep client magazine topped up", Settings.InfiniteAmmo, function(v) Settings.InfiniteAmmo = v; if v then enableInfiniteAmmo() else disableInfiniteAmmo() end end, "InfiniteAmmo")
    CreateSlider(weaponSec, "Reload Speed", "Animation playback speed multiplier", 1, 10, Settings.ReloadSpeed, function(v) Settings.ReloadSpeed = v; setReloadSpeed(v) end, false, 1, "ReloadSpeed")
    CreateToggle(weaponSec, "No Spread", "Zero out scatter and spread multipliers", Settings.NoSpread, function(v) Settings.NoSpread = v; setNoSpread(v) end, "NoSpread")

    local spinSec = CreateSection(TabColumns.CombatR, "Spinbot (Client Visual)")
    CreateToggle(spinSec, "Enable Spinbot", "Spins local rig visually & opens 3rd Person", Settings.Spinbot, function(v)
        Settings.Spinbot = v
        if v then
            if not Settings.ThirdPerson then
                local tpCtrl = ControlRegistry["ThirdPerson"]
                if tpCtrl and tpCtrl.Set then tpCtrl.Set(true) else Settings.ThirdPerson = true; enableThirdPerson() end
            end
            enableSpinbot()
        else
            disableSpinbot()
        end
    end, "Spinbot")
    CreateSlider(spinSec, "Spin Speed", "Visual rotation speed around Y axis", 5, 60, Settings.SpinbotSpeed, function(v) Settings.SpinbotSpeed = v end, true, 0, "SpinbotSpeed")

    local ignoreSec = CreateSection(TabColumns.CombatR, "Ignore Players")
    local ignoreListContainer = Instance.new("Frame", ignoreSec)
    ignoreListContainer.Size = UDim2.new(1, 0, 0, 0)
    ignoreListContainer.BackgroundTransparency = 1
    ignoreListContainer.AutomaticSize = Enum.AutomaticSize.Y
    local ilLayout = Instance.new("UIListLayout", ignoreListContainer)
    ilLayout.Padding = UDim.new(0, 4)

    refreshIgnoreList = function()
        for _, child in ipairs(ignoreListContainer:GetChildren()) do
            if child:IsA("Frame") then child:Destroy() end
        end
        local count = 0
        for _ in pairs(ignoredPlayers) do count = count + 1 end
        if count == 0 then
            local empty = Instance.new("Frame", ignoreListContainer)
            empty.Size = UDim2.new(1, 0, 0, 20)
            empty.BackgroundTransparency = 1
            local el = Instance.new("TextLabel", empty)
            el.Size = UDim2.new(1, 0, 1, 0)
            el.BackgroundTransparency = 1
            el.Text = "No ignored players"
            el.TextColor3 = Colors.TextDim
            el.Font = Enum.Font.Gotham
            el.TextSize = 11
            el.TextXAlignment = Enum.TextXAlignment.Left
            return
        end
        for name in pairs(ignoredPlayers) do
            local row = Instance.new("Frame", ignoreListContainer)
            row.Size = UDim2.new(1, 0, 0, 28)
            row.BackgroundColor3 = Colors.Row
            Instance.new("UICorner", row).CornerRadius = UDim.new(0, 6)
            local nameLbl = Instance.new("TextLabel", row)
            nameLbl.Size = UDim2.new(1, -40, 1, 0)
            nameLbl.Position = UDim2.new(0, 10, 0, 0)
            nameLbl.BackgroundTransparency = 1
            nameLbl.Text = name
            nameLbl.TextColor3 = Colors.Text
            nameLbl.Font = Enum.Font.Gotham
            nameLbl.TextSize = 11
            nameLbl.TextXAlignment = Enum.TextXAlignment.Left
            local removeBtn = Instance.new("TextButton", row)
            removeBtn.Size = UDim2.new(0, 24, 0, 20)
            removeBtn.Position = UDim2.new(1, -30, 0.5, -10)
            removeBtn.BackgroundColor3 = Colors.Danger
            removeBtn.Text = "✕"
            removeBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
            removeBtn.Font = Enum.Font.GothamBold
            removeBtn.TextSize = 10
            Instance.new("UICorner", removeBtn).CornerRadius = UDim.new(0, 5)
            removeBtn.MouseButton1Click:Connect(function()
                ignoredPlayers[name] = nil
                notifyUser("Removed " .. name .. " from ignore list")
                refreshIgnoreList()
            end)
        end
    end
    refreshIgnoreList()

    CreateButton(ignoreSec, "+ Add Player to Ignore", Colors.Accent, function()
        local existing = GuiRoot:FindFirstChild("PlayerPickerPopup")
        if existing then existing:Destroy() end
        local pickerGui = Instance.new("ScreenGui", GuiRoot)
        pickerGui.Name = "PlayerPickerPopup"
        local popup = Instance.new("Frame", pickerGui)
        popup.Size = UDim2.new(0, 270, 0, 310)
        popup.Position = UDim2.new(0.5, -135, 0.5, -155)
        popup.BackgroundColor3 = Colors.Content
        Instance.new("UICorner", popup).CornerRadius = UDim.new(0, 10)
        local popStroke = Instance.new("UIStroke", popup)
        popStroke.Color = Colors.BorderLight
        popStroke.Thickness = 1.5
        local title = Instance.new("TextLabel", popup)
        title.Size = UDim2.new(1, 0, 0, 34)
        title.BackgroundTransparency = 1
        title.Text = "Select Player to Ignore"
        title.TextColor3 = Colors.Text
        title.Font = Enum.Font.GothamBold
        title.TextSize = 13
        local scroll = Instance.new("ScrollingFrame", popup)
        scroll.Size = UDim2.new(1, -20, 1, -72)
        scroll.Position = UDim2.new(0, 10, 0, 36)
        scroll.BackgroundTransparency = 1
        scroll.BorderSizePixel = 0
        scroll.ScrollBarThickness = 4
        scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
        Instance.new("UIListLayout", scroll).Padding = UDim.new(0, 4)
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer then
                local btn = Instance.new("TextButton", scroll)
                btn.Size = UDim2.new(1, 0, 0, 28)
                btn.BackgroundColor3 = Colors.Row
                btn.Text = "  " .. plr.Name
                btn.TextColor3 = Colors.Text
                btn.Font = Enum.Font.Gotham
                btn.TextSize = 12
                btn.TextXAlignment = Enum.TextXAlignment.Left
                Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)
                btn.MouseButton1Click:Connect(function()
                    ignoredPlayers[plr.Name] = true
                    notifyUser("Ignoring " .. plr.Name, Colors.Warning)
                    refreshIgnoreList()
                    pickerGui:Destroy()
                end)
            end
        end
        local closeBtn = Instance.new("TextButton", popup)
        closeBtn.Size = UDim2.new(1, -20, 0, 26)
        closeBtn.Position = UDim2.new(0, 10, 1, -32)
        closeBtn.BackgroundColor3 = Colors.Row
        closeBtn.Text = "Cancel"
        closeBtn.TextColor3 = Colors.TextDim
        closeBtn.Font = Enum.Font.GothamBold
        closeBtn.TextSize = 11
        Instance.new("UICorner", closeBtn).CornerRadius = UDim.new(0, 6)
        closeBtn.MouseButton1Click:Connect(function() pickerGui:Destroy() end)
        task.delay(15, function() pcall(function() pickerGui:Destroy() end) end)
    end)
end
do
    local ok, err = pcall(buildCombatTab)
    if not ok then
        warn("[DRILLHOOK] Combat tab build failed: " .. tostring(err))
    end
end

-- =============================================================================
-- TAB 2: VISUALS (ESP, BETTER ESP, LIVE CHARACTER PREVIEW, CROSSHAIR, WORLD)
-- =============================================================================
local updateESPPreview
local updateCrosshairPreview

local function buildVisualsTab()
    local espSec = CreateSection(TabColumns.VisualsL, "ESP")
    CreateToggle(espSec, "Enable ESP", "Render standard player overlays through walls", Settings.ESP, function(v)
        Settings.ESP = v
        if v or Settings.ESPRGB then enableESP() else disableESP() end
        if updateESPPreview then updateESPPreview() end
    end, "ESP")
    CreateColorPicker(espSec, "ESP Color", Settings.ESPColor, function(c) Settings.ESPColor = c; if updateESPPreview then updateESPPreview() end end, "ESPColor")
    CreateToggle(espSec, "2D Corner Box", "Classic 2D bounding box around players", Settings.ESPBox, function(v) Settings.ESPBox = v; if updateESPPreview then updateESPPreview() end end, "ESPBox")
    CreateToggle(espSec, "Tracers", "Draw line from screen bottom to target", Settings.ESPTracers, function(v) Settings.ESPTracers = v; if updateESPPreview then updateESPPreview() end end, "ESPTracers")
    CreateToggle(espSec, "Show Health Bar", "Vertical HP bar beside bounding box", Settings.ESPShowHP, function(v) Settings.ESPShowHP = v; if updateESPPreview then updateESPPreview() end end, "ESPShowHP")
    CreateToggle(espSec, "Realistic Health Colors", "Green -> Yellow -> Red HP gradient", Settings.ESPHealthBarRealistic, function(v) Settings.ESPHealthBarRealistic = v; if updateESPPreview then updateESPPreview() end end, "ESPHealthBarRealistic")
    CreateToggle(espSec, "Show Name", "Display player username above box", Settings.ESPShowName, function(v) Settings.ESPShowName = v; if updateESPPreview then updateESPPreview() end end, "ESPShowName")
    CreateToggle(espSec, "Show Distance", "Display stud distance below box", Settings.ESPShowDistance, function(v) Settings.ESPShowDistance = v; if updateESPPreview then updateESPPreview() end end, "ESPShowDistance")
    CreateToggle(espSec, "Chams", "Render player body highlight through walls", Settings.Chams, function(v) Settings.Chams = v; if updateESPPreview then updateESPPreview() end end, "Chams")

    local betterEspSec = CreateSection(TabColumns.VisualsL, "Better ESP")
    CreateToggle(betterEspSec, "Skeleton ESP", "Draw R15/R6 bone skeleton overlay", Settings.ESPSkeleton, function(v)
        Settings.ESPSkeleton = v
        if updateESPPreview then updateESPPreview() end
    end, "ESPSkeleton")
    CreateToggle(betterEspSec, "3D Box ESP", "Projected 3D bounding box (replaces 2D)", Settings.ESP3DBox, function(v)
        Settings.ESP3DBox = v
        if updateESPPreview then updateESPPreview() end
    end, "ESP3DBox")
    CreateToggle(betterEspSec, "Visibility ESP", "Per-body-part green/red line-of-sight check (requires Enable ESP)", Settings.ESPVisCheck, function(v)
        Settings.ESPVisCheck = v
        if Settings.ESP or Settings.ESPRGB then enableESP() end
        if updateESPPreview then updateESPPreview() end
    end, "ESPVisCheck")
    CreateColorPicker(betterEspSec, "Visible Color", Settings.ESPVisibleColor, function(c)
        Settings.ESPVisibleColor = c
        if updateESPPreview then updateESPPreview() end
    end, "ESPVisibleColor")
    CreateColorPicker(betterEspSec, "Hidden Color", Settings.ESPHiddenColor, function(c)
        Settings.ESPHiddenColor = c
        if updateESPPreview then updateESPPreview() end
    end, "ESPHiddenColor")
    local visibilityOrigins = {"Camera", "Local Head"}
    CreateDropdown(betterEspSec, "Visibility Origin", visibilityOrigins, table.find(visibilityOrigins, Settings.ESPVisOrigin) or 1, function(v)
        Settings.ESPVisOrigin = v
    end, "ESPVisOrigin")
    CreateSlider(betterEspSec, "Visibility Rate", "Visibility refreshes per second per player", 5, 30, Settings.ESPVisRate, function(v)
        Settings.ESPVisRate = v
    end, true, 0, "ESPVisRate")
    CreateToggle(betterEspSec, "RGB Mode ESP", "Rainbow colors work independently of Chams", Settings.ESPRGB, function(v)
        Settings.ESPRGB = v
        if v then enableESP() elseif not Settings.ESP then disableESP() end
        if updateESPPreview then updateESPPreview() end
    end, "ESPRGB")
    CreateSlider(betterEspSec, "RGB Speed", "Rainbow color cycle speed", 0.1, 2, Settings.ESPRGBSpeed, function(v) Settings.ESPRGBSpeed = v end, false, 1, "ESPRGBSpeed")
    CreateToggle(betterEspSec, "Team ESP", "Split teammate & enemy ESP colors", Settings.ESPTeamCheck, function(v)
        Settings.ESPTeamCheck = v
        if updateESPPreview then updateESPPreview() end
    end, "ESPTeamCheck")
    CreateToggle(betterEspSec, "Show Teammates", "Render ESP on same-team players", Settings.ESPShowTeammates, function(v) Settings.ESPShowTeammates = v end, "ESPShowTeammates")
    CreateColorPicker(betterEspSec, "Team Color", Settings.ESPTeamColor, function(c) Settings.ESPTeamColor = c; if updateESPPreview then updateESPPreview() end end, "ESPTeamColor")
    CreateColorPicker(betterEspSec, "Enemy Color", Settings.ESPEnemyColor, function(c) Settings.ESPEnemyColor = c; if updateESPPreview then updateESPPreview() end end, "ESPEnemyColor")

    -- RIGHT COLUMN: LIVE ESP PREVIEW + CROSSHAIR STUDIO + WORLD & SKY
    local espPreviewSec = CreateSection(TabColumns.VisualsR, "ESP Live Preview")
    local espStage = Instance.new("Frame", espPreviewSec)
    espStage.Name = "ESPLivePreviewStage"
    espStage.Size = UDim2.new(1, 0, 0, 210)
    espStage.BackgroundColor3 = Colors.Bg
    espStage.BorderSizePixel = 0
    espStage.ClipsDescendants = true
    Instance.new("UICorner", espStage).CornerRadius = UDim.new(0, 10)
    local stageStroke = Instance.new("UIStroke", espStage)
    stageStroke.Color = Colors.Border
    stageStroke.Thickness = 1

    local stageBadge = Instance.new("TextLabel", espStage)
    stageBadge.Size = UDim2.new(1, -16, 0, 16)
    stageBadge.Position = UDim2.new(0, 10, 0, 6)
    stageBadge.BackgroundTransparency = 1
    stageBadge.Text = "LIVE CHARACTER PREVIEW"
    stageBadge.TextColor3 = Colors.TextDim
    stageBadge.Font = Enum.Font.GothamBold
    stageBadge.TextSize = 9
    stageBadge.TextXAlignment = Enum.TextXAlignment.Left

    local previewChar = Instance.new("Frame", espStage)
    previewChar.Size = UDim2.fromOffset(100, 130)
    previewChar.AnchorPoint = Vector2.new(0.5, 0.5)
    previewChar.Position = UDim2.new(0.5, 0, 0.54, 0)
    previewChar.BackgroundTransparency = 1

    local function makeBodyPart(name, pos, size, radius)
        local p = Instance.new("Frame", previewChar)
        p.Name = name
        p.Position = pos
        p.Size = size
        p.BackgroundColor3 = Color3.fromRGB(58, 62, 74)
        p.BorderSizePixel = 0
        p.ZIndex = 3
        Instance.new("UICorner", p).CornerRadius = UDim.new(0, radius or 4)
        local st = Instance.new("UIStroke", p)
        st.Color = Color3.fromRGB(95, 100, 118)
        st.Thickness = 1
        st.Transparency = 0.4
        return p, st
    end

    local pvHead, pvHeadS = makeBodyPart("Head", UDim2.fromOffset(38, 4), UDim2.fromOffset(24, 24), 6)
    local pvTorso, pvTorsoS = makeBodyPart("Torso", UDim2.fromOffset(31, 31), UDim2.fromOffset(38, 46), 4)
    local pvLArm, pvLArmS = makeBodyPart("LArm", UDim2.fromOffset(13, 31), UDim2.fromOffset(15, 44), 4)
    local pvRArm, pvRArmS = makeBodyPart("RArm", UDim2.fromOffset(72, 31), UDim2.fromOffset(15, 44), 4)
    local pvLLeg, pvLLegS = makeBodyPart("LLeg", UDim2.fromOffset(31, 80), UDim2.fromOffset(17, 46), 4)
    local pvRLeg, pvRLegS = makeBodyPart("RLeg", UDim2.fromOffset(52, 80), UDim2.fromOffset(17, 46), 4)
    local pvParts = {
        {pvHead, pvHeadS}, {pvTorso, pvTorsoS},
        {pvLArm, pvLArmS}, {pvRArm, pvRArmS},
        {pvLLeg, pvLLegS}, {pvRLeg, pvRLegS},
    }

    local pvNameLbl = Instance.new("TextLabel", espStage)
    pvNameLbl.Size = UDim2.new(1, 0, 0, 16)
    pvNameLbl.Position = UDim2.new(0, 0, 0, 22)
    pvNameLbl.BackgroundTransparency = 1
    pvNameLbl.Text = "TargetPlayer"
    pvNameLbl.Font = Enum.Font.GothamBold
    pvNameLbl.TextSize = 12
    pvNameLbl.ZIndex = 6

    local pvDistLbl = Instance.new("TextLabel", espStage)
    pvDistLbl.Size = UDim2.new(1, 0, 0, 14)
    pvDistLbl.Position = UDim2.new(0, 0, 1, -24)
    pvDistLbl.BackgroundTransparency = 1
    pvDistLbl.Text = "42m"
    pvDistLbl.TextColor3 = Color3.fromRGB(225, 228, 238)
    pvDistLbl.Font = Enum.Font.Gotham
    pvDistLbl.TextSize = 10
    pvDistLbl.ZIndex = 6

    local pvHpBg = Instance.new("Frame", espStage)
    pvHpBg.Size = UDim2.fromOffset(4, 126)
    pvHpBg.AnchorPoint = Vector2.new(0.5, 0.5)
    pvHpBg.Position = UDim2.new(0.5, -52, 0.54, 0)
    pvHpBg.BackgroundColor3 = Color3.fromRGB(15, 15, 18)
    pvHpBg.BorderSizePixel = 0
    pvHpBg.ZIndex = 6
    local pvHpFill = Instance.new("Frame", pvHpBg)
    pvHpFill.Size = UDim2.new(1, 0, 0.78, 0)
    pvHpFill.Position = UDim2.new(0, 0, 0.22, 0)
    pvHpFill.BorderSizePixel = 0
    pvHpFill.ZIndex = 7

    local pvDrawOverlay = Instance.new("Frame", espStage)
    pvDrawOverlay.Size = UDim2.new(1, 0, 1, 0)
    pvDrawOverlay.BackgroundTransparency = 1
    pvDrawOverlay.ZIndex = 5

    local pvLinePool = {}
    local function addPreviewOverlayLine(x1, y1, x2, y2, color, thick, trans)
        local dx, dy = x2 - x1, y2 - y1
        local ln = Instance.new("Frame", pvDrawOverlay)
        ln.AnchorPoint = Vector2.new(0.5, 0.5)
        ln.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy), thick or 1.5)
        ln.Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2)
        ln.Rotation = math.deg(math.atan2(dy, dx))
        ln.BackgroundColor3 = color
        ln.BackgroundTransparency = trans or 0
        ln.BorderSizePixel = 0
        ln.ZIndex = 5
        table.insert(pvLinePool, ln)
    end

    updateESPPreview = function()
        if not espStage or not espStage.Parent then return end
        for _, ln in ipairs(pvLinePool) do ln:Destroy() end
        table.clear(pvLinePool)

        local activeColor = Settings.ESPColor
        if Settings.ESPTeamCheck then activeColor = Settings.ESPEnemyColor end
        if Settings.ESPRGB then
            activeColor = Color3.fromHSV((tick() * (Settings.ESPRGBSpeed or 0.4)) % 1, 0.9, 1)
        end

        local espOn = Settings.ESP == true
        local visOn = espOn and Settings.ESPVisCheck == true
        local visColor, hidColor = Settings.ESPVisibleColor, Settings.ESPHiddenColor
        -- Preview-only example: the head, torso and arms are visible; legs are covered.
        local hiddenPreviewParts = {[5] = true, [6] = true}
        local overallColor = visOn and visColor or activeColor

        for index, entry in ipairs(pvParts) do
            local part, stroke = entry[1], entry[2]
            local partColor = (visOn and hiddenPreviewParts[index]) and hidColor or overallColor
            if espOn and (Settings.Chams or visOn) then
                part.BackgroundColor3 = partColor
                part.BackgroundTransparency = 0.42
                stroke.Color = Color3.new(1, 1, 1):Lerp(partColor, 0.5)
                stroke.Thickness = 1
                stroke.Transparency = 0
            else
                part.BackgroundColor3 = Color3.fromRGB(58, 62, 74)
                part.BackgroundTransparency = 0
                stroke.Color = Color3.fromRGB(95, 100, 118)
                stroke.Thickness = 1
                stroke.Transparency = 0.4
            end
        end

        pvNameLbl.Visible = espOn and Settings.ESPShowName
        pvNameLbl.TextColor3 = activeColor
        pvDistLbl.Visible = espOn and Settings.ESPShowDistance
        pvHpBg.Visible = espOn and Settings.ESPShowHP
        pvHpFill.BackgroundColor3 = Settings.ESPHealthBarRealistic and Color3.fromRGB(45, 212, 140) or activeColor
        if not espOn then return end

        local stageW = espStage.AbsoluteSize.X > 0 and espStage.AbsoluteSize.X or 320
        local cx, cy = stageW / 2, 210 * 0.54
        local bx1, by1, bx2, by2 = cx - 44, cy - 64, cx + 44, cy + 64
        local function drawStyledLine(x1, y1, x2, y2, thick, color)
            addPreviewOverlayLine(x1, y1, x2, y2, color or overallColor, thick or 1.5, 0)
        end

        if Settings.ESP3DBox then
            local dx, dy = 14, -10
            drawStyledLine(bx1, by1, bx2, by1, 1.5); drawStyledLine(bx2, by1, bx2, by2, 1.5)
            drawStyledLine(bx2, by2, bx1, by2, 1.5); drawStyledLine(bx1, by2, bx1, by1, 1.5)
            drawStyledLine(bx1 + dx, by1 + dy, bx2 + dx, by1 + dy, 1.2)
            drawStyledLine(bx2 + dx, by1 + dy, bx2 + dx, by2 + dy, 1.2)
            drawStyledLine(bx2 + dx, by2 + dy, bx1 + dx, by2 + dy, 1.2)
            drawStyledLine(bx1 + dx, by2 + dy, bx1 + dx, by1 + dy, 1.2)
            drawStyledLine(bx1, by1, bx1 + dx, by1 + dy, 1.2)
            drawStyledLine(bx2, by1, bx2 + dx, by1 + dy, 1.2)
            drawStyledLine(bx2, by2, bx2 + dx, by2 + dy, 1.2)
            drawStyledLine(bx1, by2, bx1 + dx, by2 + dy, 1.2)
        elseif Settings.ESPBox then
            local L = 18
            drawStyledLine(bx1, by1, bx1 + L, by1, 2); drawStyledLine(bx1, by1, bx1, by1 + L, 2)
            drawStyledLine(bx2 - L, by1, bx2, by1, 2); drawStyledLine(bx2, by1, bx2, by1 + L, 2)
            drawStyledLine(bx1, by2 - L, bx1, by2, 2); drawStyledLine(bx1, by2, bx1 + L, by2, 2)
            drawStyledLine(bx2, by2 - L, bx2, by2, 2); drawStyledLine(bx2 - L, by2, bx2, by2, 2)
        end

        if Settings.ESPSkeleton then
            local headP, neckP, pelvisP = {cx, cy - 48}, {cx, cy - 32}, {cx, cy + 12}
            local lSh, rSh = {cx - 29, cy - 30}, {cx + 29, cy - 30}
            local lHand, rHand = {cx - 29, cy + 6}, {cx + 29, cy + 6}
            local lFoot, rFoot = {cx - 10, cy + 58}, {cx + 10, cy + 58}
            local legColor = visOn and hidColor or overallColor
            drawStyledLine(headP[1], headP[2], neckP[1], neckP[2], 1.5)
            drawStyledLine(neckP[1], neckP[2], pelvisP[1], pelvisP[2], 1.5)
            drawStyledLine(neckP[1], neckP[2], lSh[1], lSh[2], 1.5)
            drawStyledLine(lSh[1], lSh[2], lHand[1], lHand[2], 1.5)
            drawStyledLine(neckP[1], neckP[2], rSh[1], rSh[2], 1.5)
            drawStyledLine(rSh[1], rSh[2], rHand[1], rHand[2], 1.5)
            drawStyledLine(pelvisP[1], pelvisP[2], lFoot[1], lFoot[2], 1.5, legColor)
            drawStyledLine(pelvisP[1], pelvisP[2], rFoot[1], rFoot[2], 1.5, legColor)
        end
        if Settings.ESPTracers then drawStyledLine(cx, 208, cx, by2, 1.5) end
    end
    task.defer(updateESPPreview)

    -- Crosshair Studio
    local chSec = CreateSection(TabColumns.VisualsR, "Crosshair Studio")
    CreateToggle(chSec, "Enable Crosshair", "Custom FPS center crosshair overlay", Settings.Crosshair, function(v) Settings.Crosshair = v; updateCrosshair() end, "Crosshair")
    local chStyles = {"Dot", "Cross", "Plus", "X", "Diamond", "Circle", "V", "InvertedV"}
    CreateDropdown(chSec, "Crosshair Style", chStyles, table.find(chStyles, Settings.CrosshairType) or 3, function(v)
        Settings.CrosshairType = v; updateCrosshair(); if updateCrosshairPreview then updateCrosshairPreview() end
    end, "CrosshairType")
    CreateSlider(chSec, "Crosshair Size", nil, 2, 30, Settings.CrosshairSize, function(v)
        Settings.CrosshairSize = v; updateCrosshair(); if updateCrosshairPreview then updateCrosshairPreview() end
    end, true, 0, "CrosshairSize")
    CreateSlider(chSec, "Crosshair Thickness", nil, 1, 10, Settings.CrosshairThickness, function(v)
        Settings.CrosshairThickness = v; updateCrosshair(); if updateCrosshairPreview then updateCrosshairPreview() end
    end, true, 0, "CrosshairThickness")
    CreateSlider(chSec, "Center Gap", nil, 0, 24, Settings.CrosshairGap, function(v)
        Settings.CrosshairGap = v; updateCrosshair(); if updateCrosshairPreview then updateCrosshairPreview() end
    end, true, 0, "CrosshairGap")
    CreateSlider(chSec, "Crosshair Opacity", nil, 0.1, 1, Settings.CrosshairOpacity, function(v)
        Settings.CrosshairOpacity = v; updateCrosshair(); if updateCrosshairPreview then updateCrosshairPreview() end
    end, false, 1, "CrosshairOpacity")
    CreateColorPicker(chSec, "Crosshair Color", Settings.CrosshairColor, function(c)
        Settings.CrosshairColor = c; updateCrosshair(); if updateCrosshairPreview then updateCrosshairPreview() end
    end, "CrosshairColor")

    local chStage = Instance.new("Frame", chSec)
    chStage.Size = UDim2.new(1, 0, 0, 82)
    chStage.BackgroundColor3 = Colors.Bg
    chStage.BorderSizePixel = 0
    Instance.new("UICorner", chStage).CornerRadius = UDim.new(0, 8)
    Instance.new("UIStroke", chStage).Color = Colors.Border
    local chCap = Instance.new("TextLabel", chStage)
    chCap.Size = UDim2.new(1, -12, 0, 14)
    chCap.Position = UDim2.new(0, 8, 0, 5)
    chCap.BackgroundTransparency = 1
    chCap.Text = "CROSSHAIR PREVIEW"
    chCap.TextColor3 = Colors.TextDim
    chCap.Font = Enum.Font.GothamBold
    chCap.TextSize = 9
    chCap.TextXAlignment = Enum.TextXAlignment.Left

    local previewObjects = {}
    updateCrosshairPreview = function()
        for _, obj in ipairs(previewObjects) do obj:Destroy() end
        table.clear(previewObjects)
        local cx = (chStage.AbsoluteSize.X > 0 and chStage.AbsoluteSize.X or 280) / 2
        local cy = 48
        local size = math.clamp(Settings.CrosshairSize * 0.65, 3, 17)
        local gap = math.clamp(Settings.CrosshairGap * 0.65, 0, 14)
        local thick = math.clamp(Settings.CrosshairThickness, 1, 8)
        local color = Settings.CrosshairColor
        local trans = 1 - math.clamp(Settings.CrosshairOpacity, 0.1, 1)
        local function addPVLine(x1, y1, x2, y2)
            local dx, dy = x2 - x1, y2 - y1
            local line = Instance.new("Frame", chStage)
            line.AnchorPoint = Vector2.new(0.5, 0.5)
            line.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy), thick)
            line.Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2)
            line.Rotation = math.deg(math.atan2(dy, dx))
            line.BackgroundColor3 = color
            line.BackgroundTransparency = trans
            line.BorderSizePixel = 0
            table.insert(previewObjects, line)
        end
        local function addPVCircle(radius, filled)
            local circle = Instance.new("Frame", chStage)
            circle.AnchorPoint = Vector2.new(0.5, 0.5)
            circle.Position = UDim2.fromOffset(cx, cy)
            circle.Size = UDim2.fromOffset(radius * 2, radius * 2)
            circle.BackgroundColor3 = color
            circle.BackgroundTransparency = filled and trans or 1
            circle.BorderSizePixel = 0
            Instance.new("UICorner", circle).CornerRadius = UDim.new(1, 0)
            if not filled then
                local st = Instance.new("UIStroke", circle)
                st.Color = color; st.Thickness = thick; st.Transparency = trans
            end
            table.insert(previewObjects, circle)
        end
        local function line(x1, y1, x2, y2) addPVLine(cx + x1, cy + y1, cx + x2, cy + y2) end
        local style = Settings.CrosshairType
        if style == "Dot" then addPVCircle(math.clamp(size * 0.45, 2, 7), true)
        elseif style == "Cross" then line(-size, 0, size, 0); line(0, -size, 0, size)
        elseif style == "Plus" then
            line(0, -gap - size, 0, -gap); line(0, gap, 0, gap + size)
            line(-gap - size, 0, -gap, 0); line(gap, 0, gap + size, 0)
        elseif style == "X" then line(-size, -size, size, size); line(-size, size, size, -size)
        elseif style == "Diamond" then
            line(0, -size, size, 0); line(size, 0, 0, size); line(0, size, -size, 0); line(-size, 0, 0, -size)
        elseif style == "Circle" then addPVCircle(size, false)
        elseif style == "V" then line(-size, -size * 0.5, 0, size * 0.5); line(0, size * 0.5, size, -size * 0.5)
        elseif style == "InvertedV" then line(-size, size * 0.5, 0, -size * 0.5); line(0, -size * 0.5, size, size * 0.5)
        end
    end
    task.defer(updateCrosshairPreview)

    -- World & Sky
    local worldSec = CreateSection(TabColumns.VisualsR, "World & Sky")
    CreateToggle(worldSec, "Full Bright", "Maximize ambient illumination", Settings.FullBright, function(v) Settings.FullBright = v; setFullBright(v) end, "FullBright")
    CreateToggle(worldSec, "No Fog", "Remove distance fog clipping", Settings.NoFog, function(v) Settings.NoFog = v; setNoFog(v) end, "NoFog")
    CreateToggle(worldSec, "Sky Color Changer", "Tint atmosphere & sky horizon color", Settings.SkyColorEnabled, function(v) Settings.SkyColorEnabled = v; applySkyColor() end, "SkyColorEnabled")
    CreateColorPicker(worldSec, "Sky Color", Settings.SkyColor, function(c) Settings.SkyColor = c; applySkyColor() end, "SkyColor")
    CreateSlider(worldSec, "Atmosphere Haze", "Intensity of sky color tint", 0, 1, Settings.SkyHaze, function(v) Settings.SkyHaze = v; applySkyColor() end, false, 2, "SkyHaze")
end
do
    local ok, err = pcall(buildVisualsTab)
    if not ok then
        warn("[DRILLHOOK] Visuals tab build failed: " .. tostring(err))
    end
end

-- =============================================================================
-- TAB 3: MISC (CAMERA, KILL EFFECTS, PANIC)
-- =============================================================================
local function buildMiscTab()
    local camSec = CreateSection(TabColumns.MiscL, "Camera Modules")
    CreateToggle(camSec, "Freecam", "Detach camera & fly freely across map", Settings.Freecam, function(v)
        Settings.Freecam = v
        if v then enableFreecam() else disableFreecam() end
    end, "Freecam")
    CreateKeybind(camSec, "Freecam Key", Settings.FreecamKey, function(k) Settings.FreecamKey = k end, "FreecamKey")
    CreateSlider(camSec, "Freecam Speed", "Camera flight studs per second", 10, 150, Settings.FreecamSpeed, function(v) Settings.FreecamSpeed = v end, true, 0, "FreecamSpeed")

    CreateToggle(camSec, "3rd Person", "Force third-person camera in FPS games", Settings.ThirdPerson, function(v)
        Settings.ThirdPerson = v
        if v then enableThirdPerson() else disableThirdPerson() end
    end, "ThirdPerson")
    CreateKeybind(camSec, "3rd Person Key", Settings.ThirdPersonKey, function(k) Settings.ThirdPersonKey = k end, "ThirdPersonKey")
    CreateSlider(camSec, "Camera Distance", "Studs behind character", 4, 22, Settings.ThirdPersonDistance, function(v) Settings.ThirdPersonDistance = v end, true, 0, "ThirdPersonDistance")

    CreateToggle(camSec, "FOV Changer", "Override camera field of view", Settings.FOVChangerEnabled, function(v)
        Settings.FOVChangerEnabled = v
        setFOVChanger(v)
    end, "FOVChangerEnabled")
    CreateSlider(camSec, "Custom FOV", "Viewport field of view in degrees", 40, 120, Settings.CustomFOV, function(v)
        Settings.CustomFOV = v
        if Settings.FOVChangerEnabled then setFOVChanger(true) end
    end, true, 0, "CustomFOV")

    local fxSec = CreateSection(TabColumns.MiscR, "Kill Effects (Screen FX)")
    CreateToggle(fxSec, "Enable Kill Effect", "Trigger screen effect on player elimination", Settings.KillEffectEnabled, function(v) Settings.KillEffectEnabled = v end, "KillEffectEnabled")
    local fxTypes = {"Lightning Flash", "Blood Pulse", "Neon Shatter", "Gold Hitmarker", "Dark Void"}
    CreateDropdown(fxSec, "Effect Style", fxTypes, table.find(fxTypes, Settings.KillEffectType) or 1, function(v) Settings.KillEffectType = v end, "KillEffectType")
    CreateButton(fxSec, "Test Kill Effect", Colors.Accent, function()
        triggerKillEffect(Settings.KillEffectType)
    end)

    local safetySec = CreateSection(TabColumns.MiscR, "Session & Panic")
    CreateKeybind(safetySec, "Panic Keybind", Settings.PanicKey, function(k) Settings.PanicKey = k end, "PanicKey")
    CreateButton(safetySec, "Panic Unload (Clean Everything)", Colors.Danger, function()
        panicUnload()
    end)

    local logSec = CreateSection(TabColumns.MiscR, "Event Logs")
    CreateToggle(logSec, "Activity Notifications", "Toast alerts on join, leave & toggles", Settings.Logs, function(v) Settings.Logs = v end, "Logs")
    CreateButton(logSec, "Test Notification", Colors.Row, function() notifyUser("drillhook v3.3.3 active", Colors.Accent) end)
end
do
    local ok, err = pcall(buildMiscTab)
    if not ok then
        warn("[DRILLHOOK] Misc tab build failed: " .. tostring(err))
    end
end

-- =============================================================================
-- TAB 4: CONFIGS (SAVE / LOAD / INFO / DELETE / RESET)
-- =============================================================================
local SettingControlMap = {
    Aimbot = "Aimbot", AimbotToggleKey = "AimbotToggleKey", AimbotHoldKey = "AimbotHoldKey",
    AimbotPart = "AimbotPart", AimbotPriority = "AimbotPriority", AimbotWallCheck = "AimbotWallCheck",
    AimbotSmooth = "AimbotSmooth", AimbotSmoothAmount = "AimbotSmoothAmount", AimbotIgnorePassive = "AimbotIgnorePassive",
    AimbotIgnoreFriends = "AimbotIgnoreFriends", SilentAim = "SilentAim", SilentAimPart = "SilentAimPart",
    NoRecoil = "NoRecoil", NoSway = "NoSway", TriggerBot = "TriggerBot", InfiniteAmmo = "InfiniteAmmo",
    ReloadSpeed = "ReloadSpeed", NoSpread = "NoSpread",
    FOVCircleEnabled = "FOVCircleEnabled", AimbotFOV = "AimbotFOV", FOVCircleColor = "FOVCircleColor",
    FOVCircleThickness = "FOVCircleThickness", FOVCircleTransparency = "FOVCircleTransparency",
    Spinbot = "Spinbot", SpinbotSpeed = "SpinbotSpeed",
    ESP = "ESP", ESPColor = "ESPColor", ESPBox = "ESPBox", ESPTracers = "ESPTracers",
    ESPShowHP = "ESPShowHP", ESPHealthBarRealistic = "ESPHealthBarRealistic", ESPShowName = "ESPShowName",
    ESPShowDistance = "ESPShowDistance", Chams = "Chams",
    ESPSkeleton = "ESPSkeleton",
    ESPVisCheck = "ESPVisCheck", ESPVisibleColor = "ESPVisibleColor", ESPHiddenColor = "ESPHiddenColor",
    ESPVisOrigin = "ESPVisOrigin", ESPVisRate = "ESPVisRate",
    ESPRGB = "ESPRGB", ESPRGBSpeed = "ESPRGBSpeed", ESPTeamCheck = "ESPTeamCheck", ESPShowTeammates = "ESPShowTeammates",
    ESPTeamColor = "ESPTeamColor", ESPEnemyColor = "ESPEnemyColor", ESP3DBox = "ESP3DBox",
    Crosshair = "Crosshair", CrosshairType = "CrosshairType", CrosshairSize = "CrosshairSize",
    CrosshairThickness = "CrosshairThickness", CrosshairGap = "CrosshairGap", CrosshairOpacity = "CrosshairOpacity",
    CrosshairColor = "CrosshairColor", FullBright = "FullBright", NoFog = "NoFog",
    SkyColorEnabled = "SkyColorEnabled", SkyColor = "SkyColor", SkyHaze = "SkyHaze",
    Freecam = "Freecam", FreecamKey = "FreecamKey", FreecamSpeed = "FreecamSpeed",
    ThirdPerson = "ThirdPerson", ThirdPersonKey = "ThirdPersonKey", ThirdPersonDistance = "ThirdPersonDistance",
    FOVChangerEnabled = "FOVChangerEnabled", CustomFOV = "CustomFOV",
    KillEffectEnabled = "KillEffectEnabled", KillEffectType = "KillEffectType",
    UIThemePreset = "UIThemePreset", UIAccentColor = "UIAccentColor", UIAccentLightColor = "UIAccentLightColor",
    UIBackgroundColor = "UIBackgroundColor", UIContentColor = "UIContentColor",
    UIScale = "UIScale", UIAnimationSpeed = "UIAnimationSpeed",
    HideUIKey = "HideUIKey", PanicKey = "PanicKey", Logs = "Logs"
}

local function syncControlsFromSettings()
    isSyncingSettings = true
    for settingKey, registryKey in pairs(SettingControlMap) do
        local control = ControlRegistry[registryKey]
        if control and control.Set and Settings[settingKey] ~= nil then
            pcall(control.Set, Settings[settingKey])
        end
    end
    isSyncingSettings = false
    if mainUIScale then mainUIScale.Scale = Settings.UIScale or 1 end
    applyThemeColor("Sidebar", Settings.UISidebarColor)
    applyThemeColor("Row", Settings.UIRowColor)
    applyThemeColor("Border", Settings.UIBorderColor)
    applyThemeColor("BorderLight", Settings.UIBorderLightColor)
    applyThemeColor("Accent", Settings.UIAccentColor)
    applyThemeColor("AccentLight", Settings.UIAccentLightColor)
    applyThemeColor("Bg", Settings.UIBackgroundColor)
    applyThemeColor("Content", Settings.UIContentColor)
    pcall(updateCrosshair)
    if updateCrosshairPreview then pcall(updateCrosshairPreview) end
    if updateESPPreview then pcall(updateESPPreview) end
    pcall(updateFOVCircle)
    pcall(applySkyColor)
end

local function buildConfigsTab()
    local saveSec = CreateSection(TabColumns.ConfigsL, "Save Configuration")
    local refreshSaveList
    local saveNameInput = CreateInput(saveSec, "Profile Name", "legit_cfg", function() end)
    saveNameInput.Set("legit_cfg")
    CreateButton(saveSec, "Save Current Settings", Colors.Accent, function()
        local requestedName = saveNameInput.Get()
        if tostring(requestedName or ""):gsub("%s+", "") == "" then
            requestedName = "legit_cfg"
            saveNameInput.Set(requestedName)
        end
        local callOk, saved, result = pcall(saveSettingsByName, requestedName)
        if not callOk then
            local saveError = saved
            saved = false
            result = "Unexpected save error: " .. tostring(saveError)
        end
        if saved then
            saveNameInput.Set(result)
            notifyUser("Saved configuration: " .. result, Colors.Success)
            local refreshOk, refreshErr = pcall(refreshSaveList)
            if not refreshOk then warn("[DRILLHOOK] Save list refresh failed: " .. tostring(refreshErr)) end
        else
            notifyUser("Save failed: " .. tostring(result), Colors.Danger)
            warn("[DRILLHOOK] Save failed: " .. tostring(result))
        end
    end)
    CreateButton(saveSec, "Load Profile by Name", Colors.Row, function()
        local loaded, result = loadSettingsByName(saveNameInput.Get())
        if loaded then
            syncControlsFromSettings()
            notifyUser("Loaded configuration: " .. result, Colors.Success)
            refreshSaveList()
        else
            notifyUser("Load failed: " .. tostring(result), Colors.Danger)
        end
    end)
    CreateButton(saveSec, "Reset All to Default", Colors.Danger, function()
        for k, v in pairs(DefaultSettings) do
            if type(v) == "table" then
                Settings[k] = {}
                for k2, v2 in pairs(v) do Settings[k][k2] = v2 end
            else
                Settings[k] = v
            end
        end
        syncControlsFromSettings()
        notifyUser("Settings reset to default", Colors.Success)
    end)

    local quickPresets = {
        ["Balanced"] = {
            ESP = true, ESPBox = true, ESPShowName = true, ESPShowDistance = true, ESPShowHP = true,
            ESPHealthBarRealistic = true, ESPRGB = false, ESP3DBox = false,
            ESPSkeleton = false, ESPVisCheck = false, ESPTeamCheck = true, ESPShowTeammates = false,
            Crosshair = false, Freecam = false, ThirdPerson = false, FOVChangerEnabled = false,
        },
        ["RGB"] = {
            ESP = true, ESPBox = true, ESPShowName = true, ESPShowDistance = false, ESPShowHP = false,
            ESPRGB = true, ESPRGBSpeed = 0.65,
            ESP3DBox = false, ESPSkeleton = true, ESPVisCheck = false, ESPTeamCheck = false,
        },
        ["Recon"] = {
            ESP = true, ESPBox = false, ESP3DBox = true, ESPSkeleton = true,
            ESPShowName = true, ESPShowDistance = true, ESPShowHP = true,
            ESPRGB = false, ESPVisCheck = true, ESPTeamCheck = true, ESPShowTeammates = false,
        },
        ["Performance"] = {
            ESP = true, ESPBox = true, ESP3DBox = false, ESPSkeleton = false,
            ESPShowName = true, ESPShowDistance = false, ESPShowHP = false,
            ESPRGB = false, ESPVisCheck = false, Chams = false, ESPTeamCheck = false,
        },
        ["Clean"] = {
            ESP = false, ESPRGB = false, ESP3DBox = false, ESPSkeleton = false, ESPVisCheck = false,
            Chams = false, ESPShowHP = false, ESPShowName = true, ESPShowDistance = false,
            ESPTeamCheck = false, Crosshair = false, Freecam = false, ThirdPerson = false,
            FOVChangerEnabled = false,
        },
    }
    local quickSec = CreateSection(TabColumns.ConfigsL, "Quick Load Presets")
    local quickOrder = {"Balanced", "RGB", "Recon", "Performance", "Clean"}
    for _, presetName in ipairs(quickOrder) do
        local presetValues = quickPresets[presetName]
        CreateButton(quickSec, "Load  /  " .. presetName, Colors.Row, function()
            for key, value in pairs(presetValues) do
                Settings[key] = value
            end
            syncControlsFromSettings()
            notifyUser("Loaded quick preset: " .. presetName, Colors.Success)
        end)
    end

    local listSec = CreateSection(TabColumns.ConfigsR, "Saved Profiles")
    local saveListContainer = Instance.new("Frame", listSec)
    saveListContainer.Size = UDim2.new(1, 0, 0, 0)
    saveListContainer.BackgroundTransparency = 1
    saveListContainer.AutomaticSize = Enum.AutomaticSize.Y
    Instance.new("UIListLayout", saveListContainer).Padding = UDim.new(0, 6)

    refreshSaveList = function()
        for _, child in ipairs(saveListContainer:GetChildren()) do
            if child:IsA("Frame") then child:Destroy() end
        end
        local saves, listError = getSaveList()
        if #saves == 0 then
            local empty = Instance.new("Frame", saveListContainer)
            empty.Size = UDim2.new(1, 0, 0, 22)
            empty.BackgroundTransparency = 1
            local el = Instance.new("TextLabel", empty)
            el.Size = UDim2.new(1, 0, 1, 0)
            el.BackgroundTransparency = 1
            el.Text = listError or "No saved configurations yet"
            el.TextColor3 = Colors.TextDim
            el.Font = Enum.Font.Gotham
            el.TextSize = 11
            el.TextXAlignment = Enum.TextXAlignment.Left
            return
        end
        for _, saveName in ipairs(saves) do
            local row = Instance.new("Frame", saveListContainer)
            row.Size = UDim2.new(1, 0, 0, 32)
            row.BackgroundColor3 = Colors.Row
            Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)
            Instance.new("UIStroke", row).Color = Colors.Border

            local nameLbl = Instance.new("TextLabel", row)
            nameLbl.Size = UDim2.new(0.48, 0, 1, 0)
            nameLbl.Position = UDim2.new(0, 10, 0, 0)
            nameLbl.BackgroundTransparency = 1
            nameLbl.Text = saveName
            nameLbl.TextColor3 = Colors.Text
            nameLbl.Font = Enum.Font.GothamBold
            nameLbl.TextSize = 11
            nameLbl.TextXAlignment = Enum.TextXAlignment.Left
            nameLbl.TextTruncate = Enum.TextTruncate.AtEnd

            local loadBtn = Instance.new("TextButton", row)
            loadBtn.Size = UDim2.new(0, 52, 0, 22)
            loadBtn.Position = UDim2.new(1, -142, 0.5, -11)
            loadBtn.BackgroundColor3 = Colors.Success
            loadBtn.Text = "Load"
            loadBtn.TextColor3 = Color3.fromRGB(14, 18, 16)
            loadBtn.Font = Enum.Font.GothamBold
            loadBtn.TextSize = 10
            Instance.new("UICorner", loadBtn).CornerRadius = UDim.new(0, 5)
            loadBtn.MouseButton1Click:Connect(function()
                local loaded, result = loadSettingsByName(saveName)
                if loaded then
                    syncControlsFromSettings()
                    notifyUser("Loaded: " .. saveName, Colors.Success)
                else
                    notifyUser("Load failed: " .. tostring(result), Colors.Danger)
                end
            end)

            local infoBtn = Instance.new("TextButton", row)
            infoBtn.Size = UDim2.new(0, 26, 0, 22)
            infoBtn.Position = UDim2.new(1, -84, 0.5, -11)
            infoBtn.BackgroundColor3 = Colors.Accent
            infoBtn.Text = "i"
            infoBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
            infoBtn.Font = Enum.Font.GothamBlack
            infoBtn.TextSize = 11
            Instance.new("UICorner", infoBtn).CornerRadius = UDim.new(0, 5)
            infoBtn.MouseButton1Click:Connect(function()
                if type(readfile) ~= "function" then
                    notifyUser("Executor does not expose readfile()", Colors.Danger)
                    return
                end
                local json
                for _, path in ipairs(getSavePathCandidates(saveName)) do
                    local shouldRead = true
                    if type(isfile) == "function" then
                        local existsOk, exists = pcall(isfile, path)
                        shouldRead = (not existsOk) or exists
                    end
                    if shouldRead then
                        local rOk, contents = pcall(readfile, path)
                        if rOk and type(contents) == "string" and contents ~= "" then
                            json = contents
                            break
                        end
                    end
                end
                local dOk, data = pcall(function() return HttpService:JSONDecode(json or "") end)
                if not (json and dOk and type(data) == "table") then notifyUser("Invalid or unreadable save file", Colors.Danger); return end
                local infoText = "Profile: " .. saveName .. "\n\n"
                for k, v in pairs(data) do
                    if type(v) == "table" and v.R ~= nil and v.G ~= nil and v.B ~= nil then
                        local r, g, b = tonumber(v.R) or 0, tonumber(v.G) or 0, tonumber(v.B) or 0
                        if r <= 1 and g <= 1 and b <= 1 then r, g, b = r * 255, g * 255, b * 255 end
                        infoText = infoText .. k .. ": RGB(" .. math.floor(r + 0.5) .. "," .. math.floor(g + 0.5) .. "," .. math.floor(b + 0.5) .. ")\n"
                    elseif type(v) == "table" and v.Enum then
                        infoText = infoText .. k .. ": " .. tostring(v.Name) .. "\n"
                    else
                        infoText = infoText .. k .. ": " .. tostring(v) .. "\n"
                    end
                end
                local old = GuiRoot:FindFirstChild("SaveInfoPopup")
                if old then old:Destroy() end
                local infoGui = Instance.new("ScreenGui", GuiRoot)
                infoGui.Name = "SaveInfoPopup"
                local popup = Instance.new("Frame", infoGui)
                popup.Size = UDim2.new(0, 320, 0, 400)
                popup.Position = UDim2.new(0.5, -160, 0.5, -200)
                popup.BackgroundColor3 = Colors.Content
                Instance.new("UICorner", popup).CornerRadius = UDim.new(0, 10)
                local pStroke = Instance.new("UIStroke", popup)
                pStroke.Color = Colors.BorderLight; pStroke.Thickness = 1.5
                local titleLbl = Instance.new("TextLabel", popup)
                titleLbl.Size = UDim2.new(1, 0, 0, 32)
                titleLbl.BackgroundTransparency = 1
                titleLbl.Text = "Save Info — " .. saveName
                titleLbl.TextColor3 = Colors.Text
                titleLbl.Font = Enum.Font.GothamBold
                titleLbl.TextSize = 13
                local scroll = Instance.new("ScrollingFrame", popup)
                scroll.Size = UDim2.new(1, -20, 1, -70)
                scroll.Position = UDim2.new(0, 10, 0, 34)
                scroll.BackgroundTransparency = 1
                scroll.BorderSizePixel = 0
                scroll.ScrollBarThickness = 4
                scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
                local infoLabel = Instance.new("TextLabel", scroll)
                infoLabel.Size = UDim2.new(1, 0, 0, 0)
                infoLabel.BackgroundTransparency = 1
                infoLabel.Text = infoText
                infoLabel.TextColor3 = Colors.TextDim
                infoLabel.Font = Enum.Font.Code
                infoLabel.TextSize = 11
                infoLabel.TextXAlignment = Enum.TextXAlignment.Left
                infoLabel.TextYAlignment = Enum.TextYAlignment.Top
                infoLabel.TextWrapped = true
                infoLabel.AutomaticSize = Enum.AutomaticSize.Y
                local closeBtn = Instance.new("TextButton", popup)
                closeBtn.Size = UDim2.new(1, -20, 0, 26)
                closeBtn.Position = UDim2.new(0, 10, 1, -32)
                closeBtn.BackgroundColor3 = Colors.Row
                closeBtn.Text = "Close"
                closeBtn.TextColor3 = Colors.Text
                closeBtn.Font = Enum.Font.GothamBold
                closeBtn.TextSize = 11
                Instance.new("UICorner", closeBtn).CornerRadius = UDim.new(0, 6)
                closeBtn.MouseButton1Click:Connect(function() infoGui:Destroy() end)
            end)

            local deleteBtn = Instance.new("TextButton", row)
            deleteBtn.Size = UDim2.new(0, 44, 0, 22)
            deleteBtn.Position = UDim2.new(1, -52, 0.5, -11)
            deleteBtn.BackgroundColor3 = Colors.Danger
            deleteBtn.Text = "Del"
            deleteBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
            deleteBtn.Font = Enum.Font.GothamBold
            deleteBtn.TextSize = 10
            Instance.new("UICorner", deleteBtn).CornerRadius = UDim.new(0, 5)
            deleteBtn.MouseButton1Click:Connect(function()
                local deleted, err = deleteSave(saveName)
                if deleted then
                    notifyUser("Deleted: " .. saveName, Colors.Success)
                    refreshSaveList()
                else
                    notifyUser("Delete failed: " .. tostring(err), Colors.Danger)
                end
            end)
        end
    end
    refreshSaveList()
end
do
    local ok, err = pcall(buildConfigsTab)
    if not ok then
        warn("[DRILLHOOK] Configs tab build failed: " .. tostring(err))
    end
end

-- =============================================================================
-- TAB 5: SETTINGS (THEMES CARDS LIKE SCREENSHOT + KEYBINDS + CREDITS)
-- =============================================================================
local function buildSettingsTab()
    local uiSec = CreateSection(TabColumns.SettingsL, "UI Controls")
    CreateKeybind(uiSec, "Hide / Show UI Key", Settings.HideUIKey, function(k) Settings.HideUIKey = k end, "HideUIKey")
    CreateSlider(uiSec, "UI Scale", "Global window scale factor", 0.75, 1.25, Settings.UIScale, function(v)
        Settings.UIScale = v
        mainUIScale.Scale = v
    end, false, 2, "UIScale")
    CreateSlider(uiSec, "Animation Speed", "UI transition speed", 0.5, 2, Settings.UIAnimationSpeed, function(v) Settings.UIAnimationSpeed = v end, false, 1, "UIAnimationSpeed")

    local colorSec = CreateSection(TabColumns.SettingsL, "Custom Theme Colors")
    local isApplyingPreset = false
    local function markCustomTheme()
        if not isSyncingSettings and not isApplyingPreset then Settings.UIThemePreset = "Custom" end
    end
    CreateColorPicker(colorSec, "Accent Color", Settings.UIAccentColor, function(c) Settings.UIAccentColor = c; markCustomTheme(); applyThemeColor("Accent", c) end, "UIAccentColor")
    CreateColorPicker(colorSec, "Accent Highlight", Settings.UIAccentLightColor, function(c) Settings.UIAccentLightColor = c; markCustomTheme(); applyThemeColor("AccentLight", c) end, "UIAccentLightColor")
    CreateColorPicker(colorSec, "Window Background", Settings.UIBackgroundColor, function(c) Settings.UIBackgroundColor = c; markCustomTheme(); applyThemeColor("Bg", c) end, "UIBackgroundColor")
    CreateColorPicker(colorSec, "Panel Background", Settings.UIContentColor, function(c) Settings.UIContentColor = c; markCustomTheme(); applyThemeColor("Content", c) end, "UIContentColor")

    -- Theme Selector Cards (Right Column, matching bottom-right card of screenshot)
    local themeSec = CreateSection(TabColumns.SettingsR, "Themes")
    local sub = Instance.new("TextLabel", themeSec)
    sub.Size = UDim2.new(1, 0, 0, 14)
    sub.BackgroundTransparency = 1
    sub.Text = "Change your theme"
    sub.TextColor3 = Colors.TextDim
    sub.Font = Enum.Font.Gotham
    sub.TextSize = 10
    sub.TextXAlignment = Enum.TextXAlignment.Left

    local cardsRow = Instance.new("Frame", themeSec)
    cardsRow.Size = UDim2.new(1, 0, 0, 72)
    cardsRow.BackgroundTransparency = 1
    local grid = Instance.new("UIGridLayout", cardsRow)
    grid.CellSize = UDim2.new(0.32, 0, 1, 0)
    grid.CellPadding = UDim2.new(0.02, 0, 0, 0)

    local themeCardButtons = {}
    local function applyThemePreset(name)
        local profile = ThemePresets[name]
        if not profile then return end
        isApplyingPreset = true
        Settings.UIThemePreset = name
        Settings.UIAccentColor = profile.Accent
        Settings.UIAccentLightColor = profile.AccentLight
        Settings.UIBackgroundColor = profile.Bg
        Settings.UIContentColor = profile.Content
        Settings.UISidebarColor = profile.Sidebar
        Settings.UIRowColor = profile.Row
        Settings.UIBorderColor = profile.Border
        Settings.UIBorderLightColor = profile.BorderLight
        if ControlRegistry["UIAccentColor"] then ControlRegistry["UIAccentColor"].Set(profile.Accent) end
        if ControlRegistry["UIAccentLightColor"] then ControlRegistry["UIAccentLightColor"].Set(profile.AccentLight) end
        if ControlRegistry["UIBackgroundColor"] then ControlRegistry["UIBackgroundColor"].Set(profile.Bg) end
        if ControlRegistry["UIContentColor"] then ControlRegistry["UIContentColor"].Set(profile.Content) end
        applyThemeColor("Sidebar", profile.Sidebar)
        applyThemeColor("Row", profile.Row)
        applyThemeColor("Border", profile.Border)
        applyThemeColor("BorderLight", profile.BorderLight)
        for tName, st in pairs(themeCardButtons) do
            st.Color = (tName == name) and profile.Accent or profile.Border
        end
        isApplyingPreset = false
    end

    for _, tName in ipairs({"Obsidian Blue", "Pitch Black", "Drillhook Purple"}) do
        local p = ThemePresets[tName]
        local card = Instance.new("TextButton", cardsRow)
        card.BackgroundColor3 = p.Row
        card.Text = tName == "Obsidian Blue" and "Obsidian" or (tName == "Pitch Black" and "Pitch" or "Purple")
        card.TextColor3 = p.AccentLight
        card.Font = Enum.Font.GothamBold
        card.TextSize = 11
        card.AutoButtonColor = false
        Instance.new("UICorner", card).CornerRadius = UDim.new(0, 9)
        local st = Instance.new("UIStroke", card)
        st.Color = (Settings.UIThemePreset == tName) and p.Accent or Colors.Border
        st.Thickness = 1.5
        themeCardButtons[tName] = st
        card.MouseButton1Click:Connect(function() applyThemePreset(tName) end)
    end

    local credSec = CreateSection(TabColumns.SettingsR, "About drillhook")
    local credLbl = Instance.new("TextLabel", credSec)
    credLbl.Size = UDim2.new(1, 0, 0, 88)
    credLbl.BackgroundTransparency = 1
    credLbl.Text = "drillhook v3.3.3 — Visibility ESP\nFounded by rkyza & shavd\nDiscord: discord.gg/3ZYjz2nPG2\nMain Developer: rkyza (Discord: rkyza1)"
    credLbl.TextColor3 = Colors.TextDim
    credLbl.Font = Enum.Font.Gotham
    credLbl.TextSize = 11
    credLbl.TextWrapped = true
    credLbl.TextXAlignment = Enum.TextXAlignment.Left
    credLbl.TextYAlignment = Enum.TextYAlignment.Top
end
do
    local ok, err = pcall(buildSettingsTab)
    if not ok then
        warn("[DRILLHOOK] Settings tab build failed: " .. tostring(err))
    end
end

-- =============================================================================
-- CROSSHAIR + UI-HOVER PLUS (+) CURSOR
-- =============================================================================
local crosshairElements = {}
local uiCursorLines = {}

local function destroyCrosshair()
    for _, el in ipairs(crosshairElements) do pcall(function() el:Remove() end) end
    table.clear(crosshairElements)
end

local function destroyUICursor()
    for _, el in ipairs(uiCursorLines) do pcall(function() el:Remove() end) end
    table.clear(uiCursorLines)
end

local function addCrosshairLine(from, to, color, thick)
    local l = Drawing.new("Line")
    l.From = from; l.To = to; l.Color = color; l.Thickness = thick
    l.Transparency = math.clamp(Settings.CrosshairOpacity or 1, 0.1, 1)
    l.ZIndex = 50; l.Visible = true
    table.insert(crosshairElements, l)
end

local function drawCrosshair()
    destroyCrosshair()
    if not Settings.Crosshair or not scriptAlive then return end
    local cam = Workspace.CurrentCamera
    if not cam then return end
    local cx, cy = cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2
    local size = Settings.CrosshairSize
    local color = Settings.CrosshairColor
    local style = Settings.CrosshairType
    local thick = math.max(1, Settings.CrosshairThickness or 2)
    local gap = math.max(0, Settings.CrosshairGap or size * 0.8)
    local opacity = math.clamp(Settings.CrosshairOpacity or 1, 0.1, 1)
    if style == "Dot" then
        local dot = Drawing.new("Circle")
        dot.Position = Vector2.new(cx, cy); dot.Radius = size; dot.Color = color
        dot.Filled = true; dot.Visible = true; dot.Thickness = 1; dot.NumSides = 20; dot.Transparency = opacity
        table.insert(crosshairElements, dot)
    elseif style == "Cross" then
        addCrosshairLine(Vector2.new(cx - size * 2, cy), Vector2.new(cx + size * 2, cy), color, thick)
        addCrosshairLine(Vector2.new(cx, cy - size * 2), Vector2.new(cx, cy + size * 2), color, thick)
    elseif style == "Plus" then
        local arm = size * 2
        addCrosshairLine(Vector2.new(cx, cy - gap - arm), Vector2.new(cx, cy - gap), color, thick)
        addCrosshairLine(Vector2.new(cx, cy + gap), Vector2.new(cx, cy + gap + arm), color, thick)
        addCrosshairLine(Vector2.new(cx - gap - arm, cy), Vector2.new(cx - gap, cy), color, thick)
        addCrosshairLine(Vector2.new(cx + gap, cy), Vector2.new(cx + gap + arm, cy), color, thick)
    elseif style == "X" then
        addCrosshairLine(Vector2.new(cx - size * 1.5, cy - size * 1.5), Vector2.new(cx + size * 1.5, cy + size * 1.5), color, thick)
        addCrosshairLine(Vector2.new(cx - size * 1.5, cy + size * 1.5), Vector2.new(cx + size * 1.5, cy - size * 1.5), color, thick)
    elseif style == "Diamond" then
        addCrosshairLine(Vector2.new(cx, cy - size * 2), Vector2.new(cx + size * 2, cy), color, thick)
        addCrosshairLine(Vector2.new(cx + size * 2, cy), Vector2.new(cx, cy + size * 2), color, thick)
        addCrosshairLine(Vector2.new(cx, cy + size * 2), Vector2.new(cx - size * 2, cy), color, thick)
        addCrosshairLine(Vector2.new(cx - size * 2, cy), Vector2.new(cx, cy - size * 2), color, thick)
    elseif style == "Circle" then
        local circle = Drawing.new("Circle")
        circle.Position = Vector2.new(cx, cy); circle.Radius = size * 2; circle.Color = color
        circle.Filled = false; circle.Thickness = thick; circle.NumSides = 40; circle.Visible = true; circle.Transparency = opacity
        table.insert(crosshairElements, circle)
    elseif style == "V" then
        addCrosshairLine(Vector2.new(cx - size * 2, cy - size), Vector2.new(cx, cy + size), color, thick)
        addCrosshairLine(Vector2.new(cx, cy + size), Vector2.new(cx + size * 2, cy - size), color, thick)
    elseif style == "InvertedV" then
        addCrosshairLine(Vector2.new(cx - size * 2, cy + size), Vector2.new(cx, cy - size), color, thick)
        addCrosshairLine(Vector2.new(cx, cy - size), Vector2.new(cx + size * 2, cy + size), color, thick)
    end
end
updateCrosshair = function() drawCrosshair() end

local CrosshairRuntime = {
    Visibility = setmetatable({}, {__mode = "k"}),
    AddedConnection = nil,
    Hidden = false,
}

CrosshairRuntime.IsGameCrosshair = function(object)
    local name = string.lower(tostring(object.Name or "")):gsub("[^%w]", "")
    return name:find("crosshair", 1, true) ~= nil
        or name:find("reticle", 1, true) ~= nil
        or name == "aimdot"
end

CrosshairRuntime.HideObject = function(object)
    if not object or CrosshairRuntime.Visibility[object] ~= nil then return end
    if not CrosshairRuntime.IsGameCrosshair(object) then return end
    local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    local ancestor = object
    while playerGui and ancestor and ancestor ~= playerGui do
        if ancestor == ScreenGui or ancestor.Name == "drillhook_v3" then return end
        ancestor = ancestor.Parent
    end

    local property
    if object:IsA("ScreenGui") or object:IsA("BillboardGui") then
        property = "Enabled"
    elseif object:IsA("GuiObject") then
        property = "Visible"
    else
        return
    end

    local ok, previous = pcall(function() return object[property] end)
    if not ok then return end
    local state = {Property = property, Value = previous, Connection = nil}
    CrosshairRuntime.Visibility[object] = state
    local signalOk, signal = pcall(function() return object:GetPropertyChangedSignal(property) end)
    if signalOk and signal then
        state.Connection = signal:Connect(function()
            if not CrosshairRuntime.Hidden or not object.Parent then return end
            local readOk, current = pcall(function() return object[property] end)
            if readOk and current ~= false then
                state.Value = current
                pcall(function() object[property] = false end)
            end
        end)
    end
    pcall(function() object[property] = false end)
end

CrosshairRuntime.SetHidden = function(shouldHide)
    if shouldHide then
        if CrosshairRuntime.Hidden then return end
        local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if not playerGui then return end
        CrosshairRuntime.Hidden = true
        for _, object in ipairs(playerGui:GetDescendants()) do
            CrosshairRuntime.HideObject(object)
        end
        if CrosshairRuntime.AddedConnection then CrosshairRuntime.AddedConnection:Disconnect() end
        CrosshairRuntime.AddedConnection = playerGui.DescendantAdded:Connect(function(object)
            if CrosshairRuntime.Hidden then CrosshairRuntime.HideObject(object) end
        end)
    else
        if not CrosshairRuntime.Hidden then return end
        CrosshairRuntime.Hidden = false
        if CrosshairRuntime.AddedConnection then
            CrosshairRuntime.AddedConnection:Disconnect()
            CrosshairRuntime.AddedConnection = nil
        end
        for object, state in pairs(CrosshairRuntime.Visibility) do
            if state.Connection then pcall(function() state.Connection:Disconnect() end) end
            if object and object.Parent then
                pcall(function() object[state.Property] = state.Value end)
            end
        end
        table.clear(CrosshairRuntime.Visibility)
    end
end

local function ensureUICursorLines()
    if #uiCursorLines == 2 then return end
    destroyUICursor()
    for _ = 1, 2 do
        local line = Drawing.new("Line")
        line.Thickness = 2
        line.Color = Color3.fromRGB(205, 211, 220)
        line.Transparency = 1
        line.ZIndex = 999
        line.Visible = false
        table.insert(uiCursorLines, line)
    end
end

local function isMouseOverUI()
    if not uiVisible or not MainContainer or not MainContainer.Visible then return false end
    local mousePosition = UserInputService:GetMouseLocation()
    local position = MainContainer.AbsolutePosition
    local size = MainContainer.AbsoluteSize
    return mousePosition.X >= position.X and mousePosition.X <= position.X + size.X
        and mousePosition.Y >= position.Y and mousePosition.Y <= position.Y + size.Y
end

local cursorWasInsideUI = false
local mouseWasLockedBeforeUI = false
local mouseIconBeforeUI = UserInputService.MouseIconEnabled

pcall(function() RunService:UnbindFromRenderStep("DrillhookCursorControl") end)
RunService:BindToRenderStep("DrillhookCursorControl", Enum.RenderPriority.Last.Value, function()
    if not scriptAlive then return end
    local overUI = isMouseOverUI()
    CrosshairRuntime.SetHidden(overUI)

    if overUI then
        if not cursorWasInsideUI then
            mouseWasLockedBeforeUI = UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
            mouseIconBeforeUI = UserInputService.MouseIconEnabled
        end
        cursorWasInsideUI = true
        UserInputService.MouseBehavior = Enum.MouseBehavior.Default
        UserInputService.MouseIconEnabled = false
        destroyCrosshair()
        ensureUICursorLines()
        local mousePosition = UserInputService:GetMouseLocation()
        local arm = 8
        uiCursorLines[1].From = Vector2.new(mousePosition.X - arm, mousePosition.Y)
        uiCursorLines[1].To = Vector2.new(mousePosition.X + arm, mousePosition.Y)
        uiCursorLines[2].From = Vector2.new(mousePosition.X, mousePosition.Y - arm)
        uiCursorLines[2].To = Vector2.new(mousePosition.X, mousePosition.Y + arm)
        for _, line in ipairs(uiCursorLines) do
            line.Color = Color3.fromRGB(205, 211, 220)
            line.Thickness = 2
            line.Visible = true
        end
        return
    end

    for _, line in ipairs(uiCursorLines) do line.Visible = false end
    if cursorWasInsideUI then
        cursorWasInsideUI = false
        if Settings.Freecam or mouseWasLockedBeforeUI then
            UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
        end
        mouseWasLockedBeforeUI = false
    end

    local mouseLocked = UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
    if Settings.Freecam then
        UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
        UserInputService.MouseIconEnabled = false
    elseif Settings.Crosshair and mouseLocked then
        UserInputService.MouseIconEnabled = false
        if #crosshairElements == 0 then pcall(drawCrosshair) end
    else
        UserInputService.MouseIconEnabled = mouseIconBeforeUI
        destroyCrosshair()
    end
end)

-- KILL EFFECTS (5 CLIENT-SIDE SCREEN FX)
-- =============================================================================
local KillFXGui = Instance.new("ScreenGui")
KillFXGui.Name = "DrillhookKillFX"
KillFXGui.ResetOnSpawn = false
KillFXGui.IgnoreGuiInset = true
KillFXGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
KillFXGui.DisplayOrder = 500
KillFXGui.Parent = GuiRoot

triggerKillEffect = function(fxType)
    if not scriptAlive or not KillFXGui or not KillFXGui.Parent then return end
    fxType = fxType or Settings.KillEffectType or "Lightning Flash"

    local flash = Instance.new("Frame", KillFXGui)
    flash.Size = UDim2.new(1, 0, 1, 0)
    flash.BorderSizePixel = 0
    flash.ZIndex = 500

    local borderStroke = Instance.new("UIStroke", flash)
    borderStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border

    if fxType == "Lightning Flash" then
        flash.BackgroundColor3 = Color3.fromRGB(165, 220, 255)
        flash.BackgroundTransparency = 0.72
        borderStroke.Color = Color3.fromRGB(115, 200, 255)
        borderStroke.Thickness = 14
        borderStroke.Transparency = 0.15
        -- Procedural jagged lightning streaks from top corners
        local rng = Random.new()
        for b = 1, 3 do
            local x = b == 1 and 0.15 or (b == 2 and 0.85 or 0.5)
            local y = 0.02
            local vp = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
            local px, py = x * vp.X, y * vp.Y
            for seg = 1, 6 do
                local nx = px + rng:NextNumber(-55, 55)
                local ny = py + rng:NextNumber(28, 52)
                local dx, dy = nx - px, ny - py
                local bolt = Instance.new("Frame", KillFXGui)
                bolt.AnchorPoint = Vector2.new(0.5, 0.5)
                bolt.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy), 3)
                bolt.Position = UDim2.fromOffset((px + nx) / 2, (py + ny) / 2)
                bolt.Rotation = math.deg(math.atan2(dy, dx))
                bolt.BackgroundColor3 = Color3.fromRGB(215, 245, 255)
                bolt.BorderSizePixel = 0
                bolt.ZIndex = 505
                TweenService:Create(bolt, TweenInfo.new(0.38, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BackgroundTransparency = 1}):Play()
                task.delay(0.4, function() if bolt and bolt.Parent then bolt:Destroy() end end)
                px, py = nx, ny
            end
        end
    elseif fxType == "Blood Pulse" then
        flash.BackgroundColor3 = Color3.fromRGB(190, 25, 40)
        flash.BackgroundTransparency = 0.72
        borderStroke.Color = Color3.fromRGB(235, 45, 65)
        borderStroke.Thickness = 22
        borderStroke.Transparency = 0.1
    elseif fxType == "Neon Shatter" then
        flash.BackgroundColor3 = Color3.fromRGB(145, 85, 255)
        flash.BackgroundTransparency = 0.78
        borderStroke.Color = Color3.fromRGB(80, 240, 255)
        borderStroke.Thickness = 12
        borderStroke.Transparency = 0.15
        for i = 1, 6 do
            local shard = Instance.new("Frame", KillFXGui)
            shard.AnchorPoint = Vector2.new(0.5, 0.5)
            shard.Position = UDim2.fromScale(0.5, 0.5)
            shard.Size = UDim2.fromOffset(22, 3)
            shard.Rotation = (i - 1) * 60 + 15
            shard.BackgroundColor3 = (i % 2 == 0) and Color3.fromRGB(80, 240, 255) or Color3.fromRGB(185, 110, 255)
            shard.BorderSizePixel = 0
            shard.ZIndex = 505
            local rad = math.rad(shard.Rotation)
            TweenService:Create(shard, TweenInfo.new(0.35, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
                Position = UDim2.new(0.5, math.cos(rad) * 140, 0.5, math.sin(rad) * 140),
                BackgroundTransparency = 1
            }):Play()
            task.delay(0.36, function() if shard and shard.Parent then shard:Destroy() end end)
        end
    elseif fxType == "Gold Hitmarker" then
        flash.BackgroundColor3 = Color3.fromRGB(255, 210, 90)
        flash.BackgroundTransparency = 0.86
        borderStroke.Color = Color3.fromRGB(255, 215, 100)
        borderStroke.Thickness = 8
        borderStroke.Transparency = 0.25
        for _, angle in ipairs({45, 135, 225, 315}) do
            local arm = Instance.new("Frame", KillFXGui)
            arm.AnchorPoint = Vector2.new(0.5, 0.5)
            local rad = math.rad(angle)
            arm.Position = UDim2.new(0.5, math.cos(rad) * 14, 0.5, math.sin(rad) * 14)
            arm.Size = UDim2.fromOffset(18, 3)
            arm.Rotation = angle
            arm.BackgroundColor3 = Color3.fromRGB(255, 220, 100)
            arm.BorderSizePixel = 0
            arm.ZIndex = 506
            TweenService:Create(arm, TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
                Position = UDim2.new(0.5, math.cos(rad) * 28, 0.5, math.sin(rad) * 28),
                BackgroundTransparency = 1
            }):Play()
            task.delay(0.34, function() if arm and arm.Parent then arm:Destroy() end end)
        end
    else -- Dark Void
        flash.BackgroundColor3 = Color3.fromRGB(8, 8, 14)
        flash.BackgroundTransparency = 0.45
        borderStroke.Color = Colors.Accent
        borderStroke.Thickness = 18
        borderStroke.Transparency = 0.1
    end

    TweenService:Create(flash, TweenInfo.new(0.42, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {BackgroundTransparency = 1}):Play()
    TweenService:Create(borderStroke, TweenInfo.new(0.42, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {Transparency = 1}):Play()
    task.delay(0.45, function() if flash and flash.Parent then flash:Destroy() end end)
end

-- =============================================================================
-- =============================================================================
-- BETTER ESP ENGINE (2D / 3D / SKELETON / RGB / TEAM / PER-PART VISIBILITY)
-- =============================================================================
local function isPassive(plr)
    if not plr or not plr.Character then return false end
    local cp = plr.Character:FindFirstChild("Passive")
    if cp and cp:IsA("BoolValue") and cp.Value then return true end
    local pp = plr:FindFirstChild("Passive")
    if pp and pp:IsA("BoolValue") and pp.Value then return true end
    return false
end

local function isSameTeam(plr)
    if not plr or plr == LocalPlayer then return false end
    if LocalPlayer.Team ~= nil and plr.Team ~= nil then
        return plr.Team == LocalPlayer.Team
    end
    if not LocalPlayer.Neutral and not plr.Neutral then
        return LocalPlayer.TeamColor == plr.TeamColor
    end
    return false
end

local ESPKit = {
    Cache = {},
    RenderConnection = nil,
    FrameCounter = 0,
    Ignore = {},
    RayParams = RaycastParams.new(),
    AdornPadding = Vector3.new(0.06, 0.06, 0.06),
    R15Parts = {
        "Head", "UpperTorso", "LowerTorso",
        "LeftUpperArm", "LeftLowerArm", "LeftHand",
        "RightUpperArm", "RightLowerArm", "RightHand",
        "LeftUpperLeg", "LeftLowerLeg", "LeftFoot",
        "RightUpperLeg", "RightLowerLeg", "RightFoot",
    },
    R6Parts = {"Head", "Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg"},
    R15Bones = {
        {"Head", "UpperTorso"}, {"UpperTorso", "LowerTorso"},
        {"UpperTorso", "LeftUpperArm"}, {"LeftUpperArm", "LeftLowerArm"}, {"LeftLowerArm", "LeftHand"},
        {"UpperTorso", "RightUpperArm"}, {"RightUpperArm", "RightLowerArm"}, {"RightLowerArm", "RightHand"},
        {"LowerTorso", "LeftUpperLeg"}, {"LeftUpperLeg", "LeftLowerLeg"}, {"LeftLowerLeg", "LeftFoot"},
        {"LowerTorso", "RightUpperLeg"}, {"RightUpperLeg", "RightLowerLeg"}, {"RightLowerLeg", "RightFoot"},
    },
    R6Bones = {
        {"Head", "Torso"}, {"Torso", "Left Arm"}, {"Torso", "Right Arm"},
        {"Torso", "Left Leg"}, {"Torso", "Right Leg"},
    },
    Box3DEdges = {
        {1, 2}, {2, 3}, {3, 4}, {4, 1},
        {5, 6}, {6, 7}, {7, 8}, {8, 5},
        {1, 5}, {2, 6}, {3, 7}, {4, 8},
    },
}
ESPKit.RayParams.FilterType = Enum.RaycastFilterType.Exclude
ESPKit.RayParams.IgnoreWater = true

function ESPKit.newLine(thickness, zIndex)
    local line = Drawing.new("Line")
    line.Visible = false
    line.Thickness = thickness or 1.5
    line.ZIndex = zIndex or 20
    return line
end

function ESPKit.hideList(list)
    for _, line in ipairs(list) do line.Visible = false end
end

function ESPKit.setLine(line, x1, y1, x2, y2, color)
    line.Visible = true
    line.Color = color
    line.From = Vector2.new(x1, y1)
    line.To = Vector2.new(x2, y2)
end

function ESPKit.partNames(character)
    if character:FindFirstChild("UpperTorso") then return ESPKit.R15Parts end
    return ESPKit.R6Parts
end

-- A ray is considered clear only when it reaches the exact body part being
-- sampled. Other body parts can occlude it; accessories and transparent geometry
-- are skipped. This avoids marking a hidden arm green just because the torso
-- happens to be visible in front of it.
function ESPKit.pointVisible(origin, point, targetCharacter, targetPart)
    local camera = Workspace.CurrentCamera
    local ignore = ESPKit.Ignore
    table.clear(ignore)
    if LocalPlayer.Character then ignore[#ignore + 1] = LocalPlayer.Character end
    if camera then ignore[#ignore + 1] = camera end
    ESPKit.RayParams.FilterDescendantsInstances = ignore

    local cursor = origin
    for _ = 1, 6 do
        local delta = point - cursor
        if delta.Magnitude <= 0.08 then return true end
        local result = Workspace:Raycast(cursor, delta, ESPKit.RayParams)
        if not result then return true end

        local hit = result.Instance
        if hit == targetPart then return true end
        if targetCharacter and hit:IsDescendantOf(targetCharacter) then
            local accessory = hit:FindFirstAncestorOfClass("Accessory")
            if accessory then
                ignore[#ignore + 1] = accessory
                ESPKit.RayParams.FilterDescendantsInstances = ignore
                cursor = result.Position + delta.Unit * 0.04
            else
                return false
            end
        else
            -- Another player's/NPC's rig blocks the line even when its limbs
            -- have CanCollide=false; ordinary non-collidable scenery is skipped.
            local hitModel = hit:FindFirstAncestorOfClass("Model")
            local hitHumanoid = hitModel and hitModel:FindFirstChildOfClass("Humanoid")
            if hitHumanoid then return false end

            local transparent = result.Material == Enum.Material.Glass
                or result.Material == Enum.Material.ForceField
            if hit:IsA("BasePart") then
                transparent = transparent or hit.Transparency >= 0.85 or not hit.CanCollide
            end
            if not transparent then return false end
            ignore[#ignore + 1] = hit
            ESPKit.RayParams.FilterDescendantsInstances = ignore
            cursor = result.Position + delta.Unit * 0.04
        end
    end
    return false
end

-- Test the center first, then two points toward the ends of the part's longest
-- local axis. This works for horizontal arms as well as vertical legs/torso.
function ESPKit.partVisible(origin, part, targetCharacter)
    if ESPKit.pointVisible(origin, part.Position, targetCharacter, part) then return true end
    local size = part.Size
    local offset
    if size.X >= size.Y and size.X >= size.Z then
        offset = Vector3.new(size.X * 0.34, 0, 0)
    elseif size.Y >= size.X and size.Y >= size.Z then
        offset = Vector3.new(0, size.Y * 0.34, 0)
    else
        offset = Vector3.new(0, 0, size.Z * 0.34)
    end
    local cf = part.CFrame
    if ESPKit.pointVisible(origin, cf:PointToWorldSpace(offset), targetCharacter, part) then return true end
    return ESPKit.pointVisible(origin, cf:PointToWorldSpace(-offset), targetCharacter, part)
end

-- Each player's visibility refresh is throttled independently and cached per
-- body part, rather than assigning one visibility result to the whole character.
function ESPKit.refreshVisibility(entry, character, camera, now)
    if now < entry.nextVisibility then return end
    local rate = math.clamp(tonumber(Settings.ESPVisRate) or 12, 5, 30)
    entry.nextVisibility = now + (1 / rate) * (0.9 + math.random() * 0.2)

    local origin = camera.CFrame.Position
    if Settings.ESPVisOrigin == "Local Head" then
        local localCharacter = LocalPlayer.Character
        local localHead = localCharacter and localCharacter:FindFirstChild("Head")
        if localHead then origin = localHead.Position end
    end

    local names = ESPKit.partNames(character)
    local partCount, visibleCount = 0, 0
    for _, partName in ipairs(names) do
        local part = character:FindFirstChild(partName)
        local visible = false
        if part and part:IsA("BasePart") then
            partCount = partCount + 1
            local ok, result = pcall(ESPKit.partVisible, origin, part, character)
            visible = ok and result == true
            if visible then visibleCount = visibleCount + 1 end
        end
        entry.visibility[partName] = visible
    end
    entry.visibleAny = visibleCount > 0
    entry.visibleRatio = partCount > 0 and (visibleCount / partCount) or 0
    entry.adornDirty = true
end

-- Per-part BoxHandleAdornment colors make visibility meaningful even when the
-- user has not enabled the separate whole-character Chams option.
function ESPKit.syncAdorns(entry, character)
    local camera = Workspace.CurrentCamera
    if not camera then return end
    local visibleColor = Settings.ESPVisibleColor
    local hiddenColor = Settings.ESPHiddenColor
    for _, partName in ipairs(ESPKit.partNames(character)) do
        local part = character:FindFirstChild(partName)
        local adornment = entry.adornments[partName]
        if adornment and (adornment.Parent ~= camera or adornment.Adornee ~= part) then
            pcall(function() adornment:Destroy() end)
            adornment = nil
            entry.adornments[partName] = nil
        end
        if part and part:IsA("BasePart") then
            if not adornment then
                adornment = Instance.new("BoxHandleAdornment")
                adornment.Name = "DrillhookVisibilityPart"
                adornment.AlwaysOnTop = true
                adornment.ZIndex = 5
                adornment.Transparency = 0.32
                adornment.Adornee = part
                adornment.Parent = camera
                entry.adornments[partName] = adornment
            end
            adornment.Size = part.Size + ESPKit.AdornPadding
            adornment.Color3 = entry.visibility[partName] and visibleColor or hiddenColor
            adornment.Visible = true
        elseif adornment then
            adornment.Visible = false
        end
    end
end

function ESPKit.clearAdorns(entry)
    for partName, adornment in pairs(entry.adornments) do
        pcall(function() adornment:Destroy() end)
        entry.adornments[partName] = nil
    end
end

function ESPKit.objects(player)
    local entry = ESPKit.Cache[player]
    if not entry then
        local box3d, skeleton, corners = {}, {}, {}
        for i = 1, 12 do box3d[i] = ESPKit.newLine(2.1, 22) end
        for i = 1, 30 do skeleton[i] = ESPKit.newLine(2, 23) end
        for i = 1, 8 do corners[i] = ESPKit.newLine(2.2, 22) end
        entry = {
            corners = corners,
            box3d = box3d,
            skeleton = skeleton,
            fill = Drawing.new("Square"),
            hpBackground = ESPKit.newLine(5, 21),
            hpFill = ESPKit.newLine(3.5, 22),
            tracer = ESPKit.newLine(1.5, 20),
            nameText = Drawing.new("Text"),
            distanceText = Drawing.new("Text"),
            hpText = Drawing.new("Text"),
            highlight = nil,
            adornments = {},
            visibility = {},
            visibleAny = false,
            visibleRatio = 0,
            nextVisibility = 0,
            adornDirty = true,
            adornCamera = nil,
            character = nil,
        }
        entry.fill.Visible = false
        entry.fill.Filled = true
        entry.fill.Transparency = 0.12
        entry.fill.ZIndex = 10
        entry.nameText.Size = 15; entry.nameText.Font = 2; entry.nameText.Center = true; entry.nameText.Outline = true
        entry.nameText.OutlineColor = Color3.fromRGB(0, 0, 0); entry.nameText.ZIndex = 30
        entry.distanceText.Size = 12; entry.distanceText.Font = 2; entry.distanceText.Center = true; entry.distanceText.Outline = true
        entry.distanceText.OutlineColor = Color3.fromRGB(0, 0, 0); entry.distanceText.ZIndex = 30
        entry.hpText.Size = 11; entry.hpText.Font = 2; entry.hpText.Center = true; entry.hpText.Outline = true
        entry.hpText.OutlineColor = Color3.fromRGB(0, 0, 0); entry.hpText.ZIndex = 30
        ESPKit.Cache[player] = entry
    end
    return entry
end

function ESPKit.hide(entry)
    ESPKit.hideList(entry.corners)
    ESPKit.hideList(entry.box3d)
    ESPKit.hideList(entry.skeleton)
    entry.fill.Visible = false
    entry.hpBackground.Visible = false
    entry.hpFill.Visible = false
    entry.tracer.Visible = false
    entry.nameText.Visible = false
    entry.distanceText.Visible = false
    entry.hpText.Visible = false
    for _, adornment in pairs(entry.adornments) do adornment.Visible = false end
    entry.adornDirty = true
end

function ESPKit.destroy(entry)
    pcall(function()
        for _, line in ipairs(entry.corners) do line:Remove() end
        for _, line in ipairs(entry.box3d) do line:Remove() end
        for _, line in ipairs(entry.skeleton) do line:Remove() end
        entry.fill:Remove()
        entry.hpBackground:Remove(); entry.hpFill:Remove(); entry.tracer:Remove()
        entry.nameText:Remove(); entry.distanceText:Remove(); entry.hpText:Remove()
        if entry.highlight then entry.highlight:Destroy() end
    end)
    ESPKit.clearAdorns(entry)
end

function ESPKit.healthColor(ratio, realistic, fallback)
    if realistic then
        if ratio > 0.66 then return Color3.fromRGB(45, 212, 140)
        elseif ratio > 0.33 then return Color3.fromRGB(245, 175, 55)
        else return Color3.fromRGB(245, 75, 95) end
    end
    return fallback
end

function ESPKit.render()
    if not scriptAlive then return end
    local camera = Workspace.CurrentCamera
    if not camera then return end
    local viewport = camera.ViewportSize
    local now = os.clock()
    local localRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    local rgbColor = Settings.ESPRGB and Color3.fromHSV((tick() * (Settings.ESPRGBSpeed or 0.4)) % 1, 0.9, 1) or nil
    local visibilityEnabled = Settings.ESPVisCheck == true
    local visibleColor = Settings.ESPVisibleColor
    local hiddenColor = Settings.ESPHiddenColor

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local entry = ESPKit.objects(player)
            local character = player.Character
            local head = character and character:FindFirstChild("Head")
            local root = character and character:FindFirstChild("HumanoidRootPart")
            local humanoid = character and character:FindFirstChildOfClass("Humanoid")
            local dead = not head or not root or not humanoid or humanoid.Health <= 0
                or humanoid:GetState() == Enum.HumanoidStateType.Dead
            if deadPlayers[player] and (tick() - deadPlayers[player] < 5) then dead = true end

            local teammate = Settings.ESPTeamCheck and isSameTeam(player)
            if not dead and Settings.ESPTeamCheck and teammate and not Settings.ESPShowTeammates then
                dead = true
            end

            if dead then
                ESPKit.hide(entry)
                if entry.highlight then entry.highlight.Enabled = false end
                ESPKit.clearAdorns(entry)
                entry.character = nil
            else
                if entry.character ~= character then
                    ESPKit.clearAdorns(entry)
                    table.clear(entry.visibility)
                    entry.character = character
                    entry.nextVisibility = 0
                    entry.adornDirty = true
                end

                local identityColor = Settings.ESPColor
                if Settings.ESPTeamCheck then
                    identityColor = teammate and Settings.ESPTeamColor or Settings.ESPEnemyColor
                end
                if rgbColor then identityColor = rgbColor end

                local drawColor = identityColor
                if visibilityEnabled then
                    ESPKit.refreshVisibility(entry, character, camera, now)
                    if entry.adornCamera ~= camera then
                        entry.adornCamera = camera
                        entry.adornDirty = true
                    end
                    drawColor = entry.visibleRatio >= 0.5 and visibleColor or hiddenColor
                    if entry.highlight then pcall(function() entry.highlight:Destroy() end); entry.highlight = nil end
                    if entry.adornDirty or next(entry.adornments) == nil then
                        ESPKit.syncAdorns(entry, character)
                        entry.adornDirty = false
                    end
                else
                    ESPKit.clearAdorns(entry)
                    if Settings.Chams then
                        if entry.highlight and entry.highlight.Parent then
                            entry.highlight.Adornee = character
                            entry.highlight.FillColor = drawColor
                            entry.highlight.FillTransparency = 0.5
                            entry.highlight.OutlineColor = drawColor
                            entry.highlight.OutlineTransparency = 0
                            entry.highlight.Enabled = true
                        else
                            if entry.highlight then pcall(function() entry.highlight:Destroy() end) end
                            local highlight = Instance.new("Highlight")
                            highlight.Name = "DrillhookCham"
                            highlight.Adornee = character
                            highlight.FillColor = drawColor
                            highlight.FillTransparency = 0.5
                            highlight.OutlineColor = drawColor
                            highlight.OutlineTransparency = 0
                            highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                            highlight.Parent = camera
                            highlight.Enabled = true
                            entry.highlight = highlight
                        end
                    elseif entry.highlight then
                        pcall(function() entry.highlight:Destroy() end)
                        entry.highlight = nil
                    end
                end

                if Settings.ESP or Settings.ESPRGB then
                    local topWorld = Vector3.new(root.Position.X, head.Position.Y + head.Size.Y * 0.5 + 0.4, root.Position.Z)
                    local bottomWorld = Vector3.new(root.Position.X, root.Position.Y - 2.7, root.Position.Z)
                    local topScreen = camera:WorldToViewportPoint(topWorld)
                    local bottomScreen = camera:WorldToViewportPoint(bottomWorld)
                    if topScreen.Z <= 0 or bottomScreen.Z <= 0 then
                        ESPKit.hide(entry)
                        if entry.highlight then entry.highlight.Enabled = false end
                    else
                        local height = math.max(bottomScreen.Y - topScreen.Y, 18)
                        local width = height * 0.62
                        local x, y = topScreen.X - width / 2, topScreen.Y

                        if Settings.ESP3DBox then
                            entry.fill.Visible = false
                            ESPKit.hideList(entry.corners)
                            local rootCFrame = root.CFrame
                            local halfX, topY, bottomY, halfZ = 1.6, 2.4, -2.8, 1.15
                            local points = {
                                rootCFrame * Vector3.new(-halfX, topY, -halfZ), rootCFrame * Vector3.new(halfX, topY, -halfZ),
                                rootCFrame * Vector3.new(halfX, bottomY, -halfZ), rootCFrame * Vector3.new(-halfX, bottomY, -halfZ),
                                rootCFrame * Vector3.new(-halfX, topY, halfZ), rootCFrame * Vector3.new(halfX, topY, halfZ),
                                rootCFrame * Vector3.new(halfX, bottomY, halfZ), rootCFrame * Vector3.new(-halfX, bottomY, halfZ),
                            }
                            local projected, allInFront = {}, true
                            for i = 1, 8 do
                                local screenPoint = camera:WorldToViewportPoint(points[i])
                                if screenPoint.Z <= 0 then allInFront = false; break end
                                projected[i] = screenPoint
                            end
                            if allInFront then
                                for i, edge in ipairs(ESPKit.Box3DEdges) do
                                    local a, b = projected[edge[1]], projected[edge[2]]
                                    ESPKit.setLine(entry.box3d[i], a.X, a.Y, b.X, b.Y, drawColor)
                                end
                            else
                                ESPKit.hideList(entry.box3d)
                            end
                        elseif Settings.ESPBox then
                            ESPKit.hideList(entry.box3d)
                            entry.fill.Visible = true
                            entry.fill.Position = Vector2.new(x, y)
                            entry.fill.Size = Vector2.new(width, height)
                            entry.fill.Color = drawColor
                            entry.fill.Transparency = 0.12
                            local length = math.clamp(height * 0.18, 4, 24)
                            local corners = entry.corners
                            ESPKit.setLine(corners[1], x, y, x + length, y, drawColor)
                            ESPKit.setLine(corners[2], x, y, x, y + length, drawColor)
                            ESPKit.setLine(corners[3], x + width - length, y, x + width, y, drawColor)
                            ESPKit.setLine(corners[4], x + width, y, x + width, y + length, drawColor)
                            ESPKit.setLine(corners[5], x, y + height - length, x, y + height, drawColor)
                            ESPKit.setLine(corners[6], x, y + height, x + length, y + height, drawColor)
                            ESPKit.setLine(corners[7], x + width, y + height - length, x + width, y + height, drawColor)
                            ESPKit.setLine(corners[8], x + width - length, y + height, x + width, y + height, drawColor)
                        else
                            entry.fill.Visible = false
                            ESPKit.hideList(entry.corners)
                            ESPKit.hideList(entry.box3d)
                        end

                        if Settings.ESPSkeleton then
                            local bones = character:FindFirstChild("UpperTorso") and ESPKit.R15Bones or ESPKit.R6Bones
                            local lineIndex = 0
                            for _, pair in ipairs(bones) do
                                local partA = character:FindFirstChild(pair[1])
                                local partB = character:FindFirstChild(pair[2])
                                if partA and partB and partA:IsA("BasePart") and partB:IsA("BasePart") then
                                    local a = camera:WorldToViewportPoint(partA.Position)
                                    local b = camera:WorldToViewportPoint(partB.Position)
                                    if a.Z > 0 and b.Z > 0 then
                                        if visibilityEnabled then
                                            local midX, midY = (a.X + b.X) / 2, (a.Y + b.Y) / 2
                                            local colorA = entry.visibility[pair[1]] and visibleColor or hiddenColor
                                            local colorB = entry.visibility[pair[2]] and visibleColor or hiddenColor
                                            lineIndex = lineIndex + 1
                                            ESPKit.setLine(entry.skeleton[lineIndex], a.X, a.Y, midX, midY, colorA)
                                            lineIndex = lineIndex + 1
                                            ESPKit.setLine(entry.skeleton[lineIndex], midX, midY, b.X, b.Y, colorB)
                                        else
                                            lineIndex = lineIndex + 1
                                            ESPKit.setLine(entry.skeleton[lineIndex], a.X, a.Y, b.X, b.Y, drawColor)
                                        end
                                    end
                                end
                            end
                            for i = lineIndex + 1, #entry.skeleton do entry.skeleton[i].Visible = false end
                        else
                            ESPKit.hideList(entry.skeleton)
                        end

                        if Settings.ESPShowHP then
                            local healthX = x - 7
                            entry.hpBackground.Visible = true
                            entry.hpBackground.Color = Color3.fromRGB(10, 10, 12)
                            entry.hpBackground.From = Vector2.new(healthX, y)
                            entry.hpBackground.To = Vector2.new(healthX, y + height)
                            local maxHealth = humanoid.MaxHealth > 0 and humanoid.MaxHealth or 100
                            local healthRatio = math.clamp(humanoid.Health / maxHealth, 0, 1)
                            entry.hpFill.Visible = true
                            entry.hpFill.Color = ESPKit.healthColor(healthRatio, Settings.ESPHealthBarRealistic, drawColor)
                            entry.hpFill.From = Vector2.new(healthX, y + height - height * healthRatio)
                            entry.hpFill.To = Vector2.new(healthX, y + height)
                            entry.hpText.Visible = true
                            entry.hpText.Text = math.floor(healthRatio * 100) .. "%"
                            entry.hpText.Color = Color3.fromRGB(240, 240, 245)
                            entry.hpText.Position = Vector2.new(healthX - 18, y + height / 2 - 6)
                        else
                            entry.hpBackground.Visible = false
                            entry.hpFill.Visible = false
                            entry.hpText.Visible = false
                        end

                        if Settings.ESPShowName then
                            entry.nameText.Visible = true
                            entry.nameText.Text = player.Name
                            entry.nameText.Color = identityColor
                            entry.nameText.Position = Vector2.new(x + width / 2, y - 16)
                        else
                            entry.nameText.Visible = false
                        end

                        if Settings.ESPShowDistance and localRoot then
                            entry.distanceText.Visible = true
                            entry.distanceText.Text = math.floor((root.Position - localRoot.Position).Magnitude) .. "m"
                            entry.distanceText.Color = Color3.fromRGB(230, 234, 245)
                            entry.distanceText.Position = Vector2.new(x + width / 2, y + height + 3)
                        else
                            entry.distanceText.Visible = false
                        end

                        if Settings.ESPTracers then
                            entry.tracer.Visible = true
                            entry.tracer.Color = drawColor
                            entry.tracer.From = Vector2.new(viewport.X / 2, viewport.Y)
                            entry.tracer.To = Vector2.new(x + width / 2, y + height)
                        else
                            entry.tracer.Visible = false
                        end
                    end
                else
                    ESPKit.hide(entry)
                end
            end
        end
    end
end

enableESP = function()
    if ESPKit.RenderConnection then ESPKit.RenderConnection:Disconnect() end
    ESPKit.RenderConnection = RunService.RenderStepped:Connect(function()
        if not scriptAlive then return end
        ESPKit.FrameCounter = ESPKit.FrameCounter + 1
        if ESPKit.FrameCounter % 2 == 0 then
            ESPKit.render()
        elseif Settings.ESPRGB and ActiveTab == "Visuals" and uiVisible and updateESPPreview then
            updateESPPreview()
        end
    end)
end

disableESP = function()
    if ESPKit.RenderConnection then ESPKit.RenderConnection:Disconnect(); ESPKit.RenderConnection = nil end
    for _, entry in pairs(ESPKit.Cache) do ESPKit.destroy(entry) end
    table.clear(ESPKit.Cache)
end

-- FOV CIRCLE + WORLD + SKY COLOR CHANGER + FOV CHANGER
-- =============================================================================
local FOVCircle = nil
local fovCircleConn = nil

updateFOVCircle = function()
    if FOVCircle then pcall(function() FOVCircle:Remove() end); FOVCircle = nil end
    if fovCircleConn then fovCircleConn:Disconnect(); fovCircleConn = nil end
    if not Settings.FOVCircleEnabled or not Settings.Aimbot or not scriptAlive then return end
    FOVCircle = Drawing.new("Circle")
    FOVCircle.Visible = true
    FOVCircle.Thickness = Settings.FOVCircleThickness
    FOVCircle.Transparency = Settings.FOVCircleTransparency
    FOVCircle.ZIndex = 10
    FOVCircle.Filled = false
    FOVCircle.NumSides = 64
    fovCircleConn = trackConn(RunService.RenderStepped:Connect(function()
        if not FOVCircle or not scriptAlive then return end
        local cam = Workspace.CurrentCamera
        if cam then
            FOVCircle.Position = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)
            local fovRad = math.rad(Settings.AimbotFOV / 2)
            local radius = math.tan(fovRad) * (cam.ViewportSize.Y / 2) / math.tan(math.rad(cam.FieldOfView / 2))
            FOVCircle.Radius = math.clamp(radius, 10, math.min(cam.ViewportSize.X, cam.ViewportSize.Y) / 2)
            FOVCircle.Color = Settings.FOVCircleColor
        end
    end))
end

local origLighting = {
    Brightness = Lighting.Brightness,
    FogEnd = Lighting.FogEnd,
    OutdoorAmbient = Lighting.OutdoorAmbient,
    Ambient = Lighting.Ambient,
    GlobalShadows = Lighting.GlobalShadows,
    ColorShift_Top = Lighting.ColorShift_Top,
}

setFullBright = function(v)
    Lighting.Brightness = v and 3 or origLighting.Brightness
    Lighting.FogEnd = (v or Settings.NoFog) and 99999 or origLighting.FogEnd
    Lighting.OutdoorAmbient = v and Color3.fromRGB(255, 255, 255) or origLighting.OutdoorAmbient
    Lighting.GlobalShadows = not v and origLighting.GlobalShadows or false
end

setNoFog = function(v)
    Lighting.FogEnd = (v or Settings.FullBright) and 99999 or origLighting.FogEnd
end

local skyAtmosphere = nil
applySkyColor = function()
    if Settings.SkyColorEnabled and scriptAlive then
        if not skyAtmosphere or not skyAtmosphere.Parent then
            skyAtmosphere = Lighting:FindFirstChild("DrillhookSkyAtmos") or Instance.new("Atmosphere", Lighting)
            skyAtmosphere.Name = "DrillhookSkyAtmos"
        end
        skyAtmosphere.Color = Settings.SkyColor
        skyAtmosphere.Decay = Settings.SkyColor:Lerp(Color3.new(0, 0, 0), 0.45)
        skyAtmosphere.Haze = math.clamp((Settings.SkyHaze or 0.35) * 4, 0, 4)
        skyAtmosphere.Density = math.clamp(0.18 + (Settings.SkyHaze or 0.35) * 0.35, 0.15, 0.65)
        Lighting.ColorShift_Top = Settings.SkyColor
        if not Settings.FullBright then
            Lighting.OutdoorAmbient = origLighting.OutdoorAmbient:Lerp(Settings.SkyColor, 0.45)
        end
    else
        if skyAtmosphere and skyAtmosphere.Parent then skyAtmosphere:Destroy(); skyAtmosphere = nil end
        Lighting.ColorShift_Top = origLighting.ColorShift_Top
        if not Settings.FullBright then Lighting.OutdoorAmbient = origLighting.OutdoorAmbient end
    end
end

local fovChangerConn = nil
local origFOV = Workspace.CurrentCamera and Workspace.CurrentCamera.FieldOfView or 70
setFOVChanger = function(v)
    if fovChangerConn then fovChangerConn:Disconnect(); fovChangerConn = nil end
    local cam = Workspace.CurrentCamera
    if not v then
        if cam then cam.FieldOfView = origFOV end
        return
    end
    if cam then origFOV = origFOV or cam.FieldOfView end
    fovChangerConn = trackConn(RunService.RenderStepped:Connect(function()
        if not scriptAlive or not Settings.FOVChangerEnabled then return end
        local c = Workspace.CurrentCamera
        if c and not Settings.Freecam then
            c.FieldOfView = math.clamp(tonumber(Settings.CustomFOV) or 90, 40, 120)
        end
    end))
end

-- =============================================================================
-- CAMERA MODULES: FREECAM & 3RD PERSON & VISUAL SPINBOT
-- =============================================================================
local freecamCF = CFrame.new()
local freecamYaw, freecamPitch = 0, 0
local savedCamState = nil

enableFreecam = function()
    local cam = Workspace.CurrentCamera
    if not cam then return end
    if savedCamState then return end
    savedCamState = {
        CameraType = cam.CameraType,
        CameraSubject = cam.CameraSubject,
        MouseBehavior = UserInputService.MouseBehavior,
        MouseIconEnabled = UserInputService.MouseIconEnabled,
    }
    freecamCF = cam.CFrame
    local rx, ry = cam.CFrame:ToEulerAnglesYXZ()
    freecamPitch, freecamYaw = rx, ry
    cam.CameraType = Enum.CameraType.Scriptable
    UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
    UserInputService.MouseIconEnabled = false

    ContextActionService:BindActionAtPriority("DrillhookFreecamSink", function()
        return Enum.ContextActionResult.Sink
    end, false, Enum.ContextActionPriority.High.Value + 50,
    Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
    Enum.KeyCode.Space, Enum.KeyCode.E, Enum.KeyCode.Q, Enum.KeyCode.C)

    pcall(function() RunService:UnbindFromRenderStep("DrillhookFreecam") end)
    RunService:BindToRenderStep("DrillhookFreecam", Enum.RenderPriority.Camera.Value + 5, function(dt)
        if not scriptAlive or not Settings.Freecam then return end
        local c = Workspace.CurrentCamera
        if not c then return end
        c.CameraType = Enum.CameraType.Scriptable
        if UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter then
            local delta = UserInputService:GetMouseDelta()
            freecamYaw = freecamYaw - delta.X * 0.004
            freecamPitch = math.clamp(freecamPitch - delta.Y * 0.004, -math.rad(85), math.rad(85))
        end
        local rot = CFrame.fromEulerAnglesYXZ(freecamPitch, freecamYaw, 0)
        local move = Vector3.zero
        if UserInputService:IsKeyDown(Enum.KeyCode.W) then move = move + Vector3.new(0, 0, -1) end
        if UserInputService:IsKeyDown(Enum.KeyCode.S) then move = move + Vector3.new(0, 0, 1) end
        if UserInputService:IsKeyDown(Enum.KeyCode.A) then move = move + Vector3.new(-1, 0, 0) end
        if UserInputService:IsKeyDown(Enum.KeyCode.D) then move = move + Vector3.new(1, 0, 0) end
        if UserInputService:IsKeyDown(Enum.KeyCode.Space) or UserInputService:IsKeyDown(Enum.KeyCode.E) then
            move = move + Vector3.new(0, 1, 0)
        end
        if UserInputService:IsKeyDown(Enum.KeyCode.C) or UserInputService:IsKeyDown(Enum.KeyCode.Q) then
            move = move + Vector3.new(0, -1, 0)
        end
        local speed = Settings.FreecamSpeed or 48
        if UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) then speed = speed * 2.2 end
        if move.Magnitude > 0 then
            freecamCF = CFrame.new(freecamCF.Position + (rot:VectorToWorldSpace(move.Unit) * speed * dt)) * rot
        else
            freecamCF = CFrame.new(freecamCF.Position) * rot
        end
        c.CFrame = freecamCF
    end)
end

disableFreecam = function()
    pcall(function() RunService:UnbindFromRenderStep("DrillhookFreecam") end)
    pcall(function() ContextActionService:UnbindAction("DrillhookFreecamSink") end)
    local cam = Workspace.CurrentCamera
    if cam and savedCamState then
        cam.CameraType = savedCamState.CameraType
        cam.CameraSubject = savedCamState.CameraSubject
        UserInputService.MouseBehavior = savedCamState.MouseBehavior or Enum.MouseBehavior.Default
        UserInputService.MouseIconEnabled = savedCamState.MouseIconEnabled ~= false
        savedCamState = nil
    elseif cam then
        cam.CameraType = Enum.CameraType.Custom
        UserInputService.MouseBehavior = Enum.MouseBehavior.Default
        UserInputService.MouseIconEnabled = true
    end
end

local savedTPState = nil
local savedLocalTransparency = setmetatable({}, {__mode = "k"})
local function restoreLocalCharTransparency()
    for part, previousTransparency in pairs(savedLocalTransparency) do
        if part and part.Parent then
            pcall(function() part.LocalTransparencyModifier = previousTransparency end)
        end
    end
    table.clear(savedLocalTransparency)
end

enableThirdPerson = function()
    if not savedTPState then
        savedTPState = {
            CameraMode = LocalPlayer.CameraMode,
            MinZoom = LocalPlayer.CameraMinZoomDistance,
            MaxZoom = LocalPlayer.CameraMaxZoomDistance,
            Parts = {},
            Character = nil,
            NextScan = 0,
        }
    end
    pcall(function() RunService:UnbindFromRenderStep("DrillhookThirdPerson") end)
    RunService:BindToRenderStep("DrillhookThirdPerson", Enum.RenderPriority.Camera.Value + 2, function()
        if not scriptAlive or not Settings.ThirdPerson or Settings.Freecam then return end
        local char = LocalPlayer.Character
        local cam = Workspace.CurrentCamera
        if not char or not cam then return end
        local head = char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart")
        if not head then return end

        LocalPlayer.CameraMode = Enum.CameraMode.Classic
        local cache = savedTPState
        local scanNow = os.clock()
        if cache.Character ~= char or scanNow >= cache.NextScan then
            cache.Character = char
            cache.NextScan = scanNow + 0.5
            table.clear(cache.Parts)
            for _, part in ipairs(char:GetDescendants()) do
                if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" then
                    cache.Parts[#cache.Parts + 1] = part
                end
            end
        end
        for _, part in ipairs(cache.Parts) do
            if part.Parent then
                if savedLocalTransparency[part] == nil then
                    savedLocalTransparency[part] = part.LocalTransparencyModifier
                end
                part.LocalTransparencyModifier = 0
            end
        end

        local dist = math.clamp(tonumber(Settings.ThirdPersonDistance) or 10, 4, 22)
        local focusPos = head.Position + Vector3.new(0, 0.4, 0)
        local backDir = -cam.CFrame.LookVector
        local rp = RaycastParams.new()
        rp.FilterDescendantsInstances = {char}
        rp.FilterType = Enum.RaycastFilterType.Blacklist
        local hit = Workspace:Raycast(focusPos, backDir * dist, rp)
        local finalDist = hit and math.max(1.5, hit.Distance - 0.6) or dist
        local newPos = focusPos + backDir * finalDist
        cam.CFrame = CFrame.new(newPos, focusPos + cam.CFrame.LookVector * 10)
    end)
end

disableThirdPerson = function()
    pcall(function() RunService:UnbindFromRenderStep("DrillhookThirdPerson") end)
    restoreLocalCharTransparency()
    if savedTPState then
        LocalPlayer.CameraMode = savedTPState.CameraMode
        LocalPlayer.CameraMinZoomDistance = savedTPState.MinZoom
        LocalPlayer.CameraMaxZoomDistance = savedTPState.MaxZoom
        savedTPState = nil
    end
end

-- Upright spinbot: rotate the character root on the world vertical axis.
local spinState = {Angle = 0, Root = nil, Humanoid = nil, BaseYaw = nil, AutoRotate = nil}

enableSpinbot = function()
    pcall(function() RunService:UnbindFromRenderStep("DrillhookSpinbot") end)
    RunService:BindToRenderStep("DrillhookSpinbot", Enum.RenderPriority.Character.Value + 5, function(dt)
        if not scriptAlive or not Settings.Spinbot then return end
        local character = LocalPlayer.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if not root or not root:IsA("BasePart") then return end

        if spinState.Root ~= root then
            if spinState.Root and spinState.Root.Parent and spinState.BaseYaw ~= nil then
                local oldPosition = spinState.Root.Position
                spinState.Root.CFrame = CFrame.new(oldPosition) * CFrame.Angles(0, spinState.BaseYaw, 0)
            end
            if spinState.Humanoid and spinState.Humanoid.Parent and spinState.AutoRotate ~= nil then
                spinState.Humanoid.AutoRotate = spinState.AutoRotate
            end
            spinState.Root = root
            spinState.Humanoid = humanoid
            local _, yaw = root.CFrame:ToOrientation()
            spinState.BaseYaw = yaw
            spinState.Angle = 0
            spinState.AutoRotate = humanoid and humanoid.AutoRotate
            if humanoid then humanoid.AutoRotate = false end
        end

        spinState.Angle = (spinState.Angle + dt * (tonumber(Settings.SpinbotSpeed) or 25)) % (math.pi * 2)
        local position = root.Position
        root.CFrame = CFrame.new(position) * CFrame.Angles(0, spinState.BaseYaw + spinState.Angle, 0)
    end)
end

disableSpinbot = function()
    pcall(function() RunService:UnbindFromRenderStep("DrillhookSpinbot") end)
    if spinState.Root and spinState.Root.Parent and spinState.BaseYaw ~= nil then
        local position = spinState.Root.Position
        spinState.Root.CFrame = CFrame.new(position) * CFrame.Angles(0, spinState.BaseYaw, 0)
    end
    if spinState.Humanoid and spinState.Humanoid.Parent and spinState.AutoRotate ~= nil then
        spinState.Humanoid.AutoRotate = spinState.AutoRotate
    end
    spinState.Root, spinState.Humanoid, spinState.BaseYaw, spinState.AutoRotate = nil, nil, nil, nil
    spinState.Angle = 0
end

-- COMBAT MODULES (FIXED SILENT AIM, DEBOUNCED TRIGGERBOT, OPTIMIZED WEAPON MODS)
-- =============================================================================
local function getTargetPart(char, name)
    if name == "Head" then return char:FindFirstChild("Head") or char:FindFirstChild("head")
    elseif name == "UpperTorso" then return char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso") or char:FindFirstChild("HumanoidRootPart")
    elseif name == "HumanoidRootPart" then return char:FindFirstChild("HumanoidRootPart") end
    return char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart")
end

local function canSeeTarget(part)
    if not Settings.AimbotWallCheck then return true end
    if not part or not part.Parent then return false end
    local cached = wallcheckCache[part]
    if cached and (tick() - cached.time) < WALLCHECK_CACHE_TTL then return cached.result end
    local char = LocalPlayer.Character
    if not char then return true end
    local head = char:FindFirstChild("Head") or char:FindFirstChild("HumanoidRootPart")
    if not head then return true end
    local origin = head.Position
    local diff = part.Position - origin
    if diff.Magnitude == 0 then return true end
    local dir, dist = diff.Unit, diff.Magnitude
    local rp = RaycastParams.new()
    local ignoreList = {char, part.Parent}
    rp.FilterDescendantsInstances = ignoreList
    rp.FilterType = Enum.RaycastFilterType.Blacklist
    rp.IgnoreWater = true
    local currentOrigin, remainingDist, result_bool = origin, dist + 1, false
    for _ = 1, 3 do
        local result = Workspace:Raycast(currentOrigin, dir * remainingDist, rp)
        if not result then result_bool = true; break end
        if result.Instance == part or result.Instance:IsDescendantOf(part.Parent) then result_bool = true; break end
        local hitPart = result.Instance
        if hitPart:IsA("BasePart") then
            local trans = hitPart.Transparency or 0
            local mat = hitPart.Material
            local nameLower = hitPart.Name:lower()
            if trans >= 0.9 or mat == Enum.Material.Glass or mat == Enum.Material.ForceField or mat == Enum.Material.Ice
                or nameLower:find("glass") or nameLower:find("window") or nameLower:find("cam")
                or nameLower:find("forcefield") or nameLower:find("shield") or nameLower:find("build")
                or nameLower:find("wall") or nameLower:find("barrier") or nameLower:find("block") then
                table.insert(ignoreList, hitPart)
                rp.FilterDescendantsInstances = ignoreList
                currentOrigin = result.Position + dir * 0.1
                remainingDist = remainingDist - result.Distance - 0.1
                if remainingDist <= 0 then result_bool = true; break end
            else
                result_bool = false; break
            end
        else
            result_bool = false; break
        end
    end
    wallcheckCache[part] = {result = result_bool, time = tick()}
    return result_bool
end

local aimbotConn = nil
enableAimbot = function()
    if aimbotConn then aimbotConn:Disconnect() end
    aimbotConn = trackConn(RunService.RenderStepped:Connect(function()
        if not scriptAlive or not Settings.Aimbot then return end
        pcall(function()
            local cam = Workspace.CurrentCamera
            if not cam or not LocalPlayer.Character then return end
            local camPos, camDir = cam.CFrame.Position, cam.CFrame.LookVector
            local best, bestVal, bestPlr = nil, math.huge, nil
            local now = tick()
            for _, plr in ipairs(Players:GetPlayers()) do
                if plr ~= LocalPlayer and plr.Character then
                    if ignoredPlayers[plr.Name] then continue end
                    if deadPlayers[plr] and (now - deadPlayers[plr] < 5) then continue end
                    if spawnProtected[plr] and now < spawnProtected[plr] then continue end
                    if passiveExitCooldown[plr] and now < passiveExitCooldown[plr] then continue end
                    if Settings.AimbotIgnorePassive and isPassive(plr) then continue end
                    if Settings.AimbotIgnoreFriends and LocalPlayer:IsFriendsWith(plr.UserId) then continue end
                    local part = getTargetPart(plr.Character, Settings.AimbotPart)
                    local hum = plr.Character:FindFirstChildOfClass("Humanoid")
                    if part and hum and part.Parent then
                        local healthThreshold = math.max(hum.MaxHealth * 0.05, 3)
                        if hum.Health > healthThreshold and hum:GetState() ~= Enum.HumanoidStateType.Dead and canSeeTarget(part) then
                            local toTarget = (part.Position - camPos).Unit
                            local angle = math.deg(math.acos(math.clamp(camDir:Dot(toTarget), -1, 1)))
                            if angle <= Settings.AimbotFOV / 2 then
                                local val = (Settings.AimbotPriority == "Distance" and (part.Position - camPos).Magnitude)
                                    or (Settings.AimbotPriority == "FOV" and angle)
                                    or hum.Health
                                if val < bestVal then bestVal = val; best = part; bestPlr = plr end
                            end
                        end
                    end
                end
            end
            if best then
                if Settings.AimbotSmooth then
                    local t = math.clamp(Settings.AimbotSmoothAmount / 100, 0.01, 1)
                    local smoothed = camDir:Lerp((best.Position - camPos).Unit, t)
                    cam.CFrame = CFrame.new(camPos, camPos + smoothed)
                else
                    cam.CFrame = CFrame.new(camPos, best.Position)
                end
            end
        end)
    end))
    updateFOVCircle()
end

disableAimbot = function()
    if aimbotConn then aimbotConn:Disconnect(); aimbotConn = nil end
    updateFOVCircle()
end

local silentAimConn = nil
enableSilentAim = function()
    if silentAimConn then silentAimConn:Disconnect() end
    silentAimConn = trackConn(RunService.RenderStepped:Connect(function()
        if not scriptAlive or not Settings.SilentAim then return end
        pcall(function()
            local cam = Workspace.CurrentCamera
            if not cam or not LocalPlayer.Character then return end
            local camPos, camDir = cam.CFrame.Position, cam.CFrame.LookVector
            local best, bestDist, bestPlr = nil, math.huge, nil
            local now = tick()
            for _, plr in ipairs(Players:GetPlayers()) do
                if plr ~= LocalPlayer and plr.Character then
                    if ignoredPlayers[plr.Name] then continue end
                    if deadPlayers[plr] and (now - deadPlayers[plr] < 5) then continue end
                    if spawnProtected[plr] and now < spawnProtected[plr] then continue end
                    if passiveExitCooldown[plr] and now < passiveExitCooldown[plr] then continue end
                    if Settings.AimbotIgnorePassive and isPassive(plr) then continue end
                    local part = getTargetPart(plr.Character, Settings.SilentAimPart)
                    local hum = plr.Character:FindFirstChildOfClass("Humanoid")
                    if part and hum and part.Parent then
                        local healthThreshold = math.max(hum.MaxHealth * 0.05, 3)
                        if hum.Health > healthThreshold and hum:GetState() ~= Enum.HumanoidStateType.Dead then
                            local toTarget = (part.Position - camPos).Unit
                            local angle = math.deg(math.acos(math.clamp(camDir:Dot(toTarget), -1, 1)))
                            if angle < Settings.AimbotFOV / 2 and canSeeTarget(part) then
                                local dist = (part.Position - camPos).Magnitude
                                if dist < bestDist then bestDist = dist; best = part; bestPlr = plr end
                            end
                        end
                    end
                end
            end
            if best then
                for _, tool in ipairs(LocalPlayer.Character:GetChildren()) do
                    if tool:IsA("Tool") then
                        local bulletOrigin = tool:FindFirstChild("BulletOrigin") or tool:FindFirstChild("Muzzle")
                        if bulletOrigin and bulletOrigin:IsA("BasePart") then
                            bulletOrigin.CFrame = CFrame.new(bulletOrigin.Position, best.Position)
                        end
                    end
                end
            end
        end)
    end))
end

disableSilentAim = function()
    if silentAimConn then silentAimConn:Disconnect(); silentAimConn = nil end
end

-- Optimized Weapon Mods (cached per-tool + periodic lightweight enforce)
local Runtime = {
    OriginalWeaponValues = setmetatable({}, {__mode = "k"}),
    WeaponLoopRunning = false,
    TriggerConn = nil,
    TriggerBusy = false,
    ReloadConnections = {},
    OriginalAnimationSpeeds = setmetatable({}, {__mode = "k"}),
    KillCredit = setmetatable({}, {__mode = "k"}),
    CharacterBags = setmetatable({}, {__mode = "k"}),
}

Runtime.RememberAndSetValue = function(valueObject, nextValue)
    if not valueObject then return end
    local ok, previous = pcall(function() return valueObject.Value end)
    if not ok then return end
    if Runtime.OriginalWeaponValues[valueObject] == nil then
        Runtime.OriginalWeaponValues[valueObject] = previous
    end
    pcall(function() valueObject.Value = nextValue end)
end

Runtime.RestoreWeaponValues = function()
    for valueObject, previous in pairs(Runtime.OriginalWeaponValues) do
        if valueObject and valueObject.Parent then
            pcall(function() valueObject.Value = previous end)
        end
    end
    table.clear(Runtime.OriginalWeaponValues)
end

Runtime.ApplyWeaponModsToTool = function(tool)
    if not tool or not tool:IsA("Tool") then return end
    if Settings.NoRecoil then
        for _, child in ipairs(tool:GetDescendants()) do
            if child:IsA("Folder") and child.Name == "AttachmentFolder" then
                for _, attach in ipairs(child:GetChildren()) do
                    local isAttach = attach:FindFirstChild("IsAttachment")
                    if isAttach and isAttach:IsA("StringValue") and isAttach.Value == "Sights" then
                        local stats = attach:FindFirstChild("Stats")
                        if stats then
                            for _, stat in ipairs(stats:GetChildren()) do
                                if stat:IsA("NumberValue") and (stat.Name:find("Recoil") or stat.Name:find("Sway") or stat.Name:find("Spread")) then
                                    Runtime.RememberAndSetValue(stat, 0)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    local gs = tool:FindFirstChild("GunScript") or tool:FindFirstChild("Gun") or tool:FindFirstChild("WeaponScript")
    if gs then
        if Settings.InfiniteAmmo then
            local ca = gs:FindFirstChild("ClientAmmo") or gs:FindFirstChild("Ammo") or gs:FindFirstChild("CurrentAmmo")
            local ma = gs:FindFirstChild("MaxAmmo") or gs:FindFirstChild("Max") or gs:FindFirstChild("ClipSize")
            if ca then Runtime.RememberAndSetValue(ca, ma and ma.Value or 30) end
        end
        if Settings.NoSpread then
            local scatter = gs:FindFirstChild("scatter") or gs:FindFirstChild("Spread")
            if scatter and scatter:IsA("NumberValue") then Runtime.RememberAndSetValue(scatter, 0) end
            local aimScatter = gs:FindFirstChild("AimScatterMultiplyer") or gs:FindFirstChild("AimSpread")
            if aimScatter and aimScatter:IsA("NumberValue") then Runtime.RememberAndSetValue(aimScatter, 0) end
        end
    end
end

Runtime.EnsureWeaponLoop = function()
    if Runtime.WeaponLoopRunning then return end
    Runtime.WeaponLoopRunning = true
    spawnManaged(function()
        while scriptAlive and (Settings.NoRecoil or Settings.NoSway or Settings.InfiniteAmmo or Settings.NoSpread) do
            pcall(function()
                if Settings.NoRecoil then
                    local recoil = LocalPlayer:FindFirstChild("Recoil")
                    if recoil then
                        for _, child in ipairs(recoil:GetDescendants()) do
                            if child:IsA("CFrameValue") then Runtime.RememberAndSetValue(child, CFrame.new())
                            elseif child:IsA("NumberValue") then Runtime.RememberAndSetValue(child, 0) end
                        end
                    end
                end
                local char = LocalPlayer.Character
                if char then
                    if Settings.NoRecoil or Settings.NoSway then
                        local gav = char:FindFirstChild("GUNAIMVALUE")
                        if gav then
                            for _, c in ipairs(gav:GetChildren()) do
                                if c:IsA("NumberValue") then Runtime.RememberAndSetValue(c, 0) end
                            end
                            if gav:IsA("NumberValue") then Runtime.RememberAndSetValue(gav, 0) end
                        end
                    end
                    if Settings.NoSway then
                        for _, obj in ipairs(char:GetDescendants()) do
                            if obj:IsA("NumberValue") and obj.Name:lower():find("sway") then Runtime.RememberAndSetValue(obj, 0) end
                        end
                    end
                    for _, child in ipairs(char:GetChildren()) do
                        if child:IsA("Tool") then Runtime.ApplyWeaponModsToTool(child) end
                    end
                end
            end)
            task.wait(0.15)
        end
        Runtime.WeaponLoopRunning = false
    end)
end

setNoRecoil = function(v) if v then Runtime.EnsureWeaponLoop() end end
setNoSway = function(v) if v then Runtime.EnsureWeaponLoop() end end
enableInfiniteAmmo = function() Runtime.EnsureWeaponLoop() end
disableInfiniteAmmo = function() end
setNoSpread = function(v) if v then Runtime.EnsureWeaponLoop() end end

-- Debounced TriggerBot
enableTriggerBot = function()
    if Runtime.TriggerConn then Runtime.TriggerConn:Disconnect() end
    Runtime.TriggerConn = trackConn(RunService.RenderStepped:Connect(function()
        if not scriptAlive or not Settings.TriggerBot or Runtime.TriggerBusy then return end
        local cam = Workspace.CurrentCamera
        if not cam or not LocalPlayer.Character then return end
        local rp = RaycastParams.new()
        rp.FilterDescendantsInstances = {LocalPlayer.Character}
        rp.FilterType = Enum.RaycastFilterType.Blacklist
        local result = Workspace:Raycast(cam.CFrame.Position, cam.CFrame.LookVector * 1000, rp)
        if result and result.Instance then
            local model = result.Instance:FindFirstAncestorOfClass("Model")
            local hum = model and model:FindFirstChildOfClass("Humanoid")
            if hum and hum.Health > 0 and model ~= LocalPlayer.Character then
                Runtime.TriggerBusy = true
                task.spawn(function()
                    local pressed = false
                    pcall(function()
                        if not scriptAlive then return end
                        VirtualInputManager:SendMouseButtonEvent(Mouse.X, Mouse.Y, 0, true, game, 1)
                        pressed = true
                        task.wait(0.05)
                    end)
                    -- Always release a click that was already sent, even if Panic
                    -- was pressed during the short click interval.
                    if pressed then
                        pcall(function()
                            VirtualInputManager:SendMouseButtonEvent(Mouse.X, Mouse.Y, 0, false, game, 1)
                        end)
                    end
                    task.wait(0.06)
                    Runtime.TriggerBusy = false
                end)
            end
        end
    end))
end
disableTriggerBot = function()
    if Runtime.TriggerConn then Runtime.TriggerConn:Disconnect(); Runtime.TriggerConn = nil end
    Runtime.TriggerBusy = false
end

Runtime.RestoreAnimationSpeeds = function()
    for animationTrack, previousSpeed in pairs(Runtime.OriginalAnimationSpeeds) do
        if animationTrack then
            pcall(function()
                if animationTrack.IsPlaying then animationTrack:AdjustSpeed(previousSpeed) end
            end)
        end
    end
    table.clear(Runtime.OriginalAnimationSpeeds)
end

setReloadSpeed = function(v)
    for _, c in ipairs(Runtime.ReloadConnections) do pcall(function() c:Disconnect() end) end
    table.clear(Runtime.ReloadConnections)
    if v <= 1 then
        Runtime.RestoreAnimationSpeeds()
        return
    end
    local c1 = trackConn(RunService.Heartbeat:Connect(function()
        if not scriptAlive or Settings.ReloadSpeed <= 1 then return end
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if hum then
            for _, track in ipairs(hum:GetPlayingAnimationTracks()) do
                local name = track.Animation and track.Animation.Name or ""
                if name:lower():find("reload") or name:lower():find("bolt") or name:lower():find("cock") then
                    if Runtime.OriginalAnimationSpeeds[track] == nil then
                        local readOk, previousSpeed = pcall(function() return track.Speed end)
                        Runtime.OriginalAnimationSpeeds[track] = (readOk and tonumber(previousSpeed)) or 1
                    end
                    track:AdjustSpeed(Settings.ReloadSpeed)
                end
            end
        end
    end))
    table.insert(Runtime.ReloadConnections, c1)
end

-- =============================================================================
-- PANIC UNLOAD (FULL TEARDOWN)
-- =============================================================================
local shutdownUSL
panicUnload = function()
    if not scriptAlive then return end
    scriptAlive = false
    if shutdownUSL then pcall(shutdownUSL) end

    Settings.Aimbot = false
    Settings.SilentAim = false
    Settings.ESP = false
    Settings.ESPRGB = false
    Settings.TriggerBot = false
    Settings.NoRecoil = false
    Settings.NoSway = false
    Settings.InfiniteAmmo = false
    Settings.NoSpread = false
    Settings.ReloadSpeed = 1
    Settings.Freecam = false
    Settings.ThirdPerson = false
    Settings.Spinbot = false
    Settings.FOVChangerEnabled = false
    Settings.SkyColorEnabled = false
    Settings.FullBright = false
    Settings.NoFog = false

    disableAimbot()
    disableSilentAim()
    setReloadSpeed(1)
    disableESP()
    disableTriggerBot()
    disableFreecam()
    disableThirdPerson()
    disableSpinbot()
    setFOVChanger(false)
    setFullBright(false)
    setNoFog(false)
    applySkyColor()
    destroyCrosshair()
    destroyUICursor()
    pcall(function() CrosshairRuntime.SetHidden(false) end)
    if closeActiveColorPicker then pcall(closeActiveColorPicker) end
    pcall(function() RunService:UnbindFromRenderStep("DrillhookCursorControl") end)
    if cursorWasInsideUI and mouseWasLockedBeforeUI then
        pcall(function() UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter end)
    end

    for _, c in ipairs(Connections) do pcall(function() c:Disconnect() end) end
    table.clear(Connections)
    for _, t in ipairs(Threads) do pcall(task.cancel, t) end
    table.clear(Threads)
    Runtime.WeaponLoopRunning = false
    for character, bag in pairs(Runtime.CharacterBags) do
        for _, connection in ipairs(bag) do
            pcall(function() connection:Disconnect() end)
        end
        table.clear(bag)
        Runtime.CharacterBags[character] = nil
    end
    Runtime.RestoreWeaponValues()
    Runtime.RestoreAnimationSpeeds()

    UserInputService.MouseIconEnabled = mouseIconBeforeUI
    pcall(function() ScreenGui:Destroy() end)
    pcall(function() NotificationScreenGui:Destroy() end)
    pcall(function() KillFXGui:Destroy() end)
    for _, name in ipairs({"SaveInfoPopup", "PlayerPickerPopup", "ColorPickerPopup"}) do
        local g = GuiRoot:FindFirstChild(name)
        if g then pcall(function() g:Destroy() end) end
    end
end

-- =============================================================================
-- INPUT HANDLING & PLAYER TRACKING (WITH KILL ATTRIBUTION FOR KILL FX)
-- =============================================================================
trackConn(UserInputService.InputBegan:Connect(function(input, gpe)
    if not scriptAlive then return end
    if input.KeyCode == Settings.PanicKey and Settings.PanicKey ~= Enum.KeyCode.Unknown then
        panicUnload(); return
    end
    if input.KeyCode == Settings.HideUIKey and Settings.HideUIKey ~= Enum.KeyCode.Unknown then toggleUI(); return end
    if gpe then return end

    if input.KeyCode == Settings.AimbotToggleKey and Settings.AimbotToggleKey ~= Enum.KeyCode.Unknown then
        local ctrl = ControlRegistry["Aimbot"]
        if ctrl then ctrl.Set(not Settings.Aimbot) else Settings.Aimbot = not Settings.Aimbot; if Settings.Aimbot then enableAimbot() else disableAimbot() end end
    end
    if input.KeyCode == Settings.AimbotHoldKey and Settings.AimbotHoldKey ~= Enum.KeyCode.Unknown and not Settings.Aimbot then
        local ctrl = ControlRegistry["Aimbot"]
        if ctrl then ctrl.Set(true) else Settings.Aimbot = true; enableAimbot() end
    end
    if input.KeyCode == Settings.FreecamKey and Settings.FreecamKey ~= Enum.KeyCode.Unknown then
        local ctrl = ControlRegistry["Freecam"]
        if ctrl then ctrl.Set(not Settings.Freecam) else Settings.Freecam = not Settings.Freecam; if Settings.Freecam then enableFreecam() else disableFreecam() end end
    end
    if input.KeyCode == Settings.ThirdPersonKey and Settings.ThirdPersonKey ~= Enum.KeyCode.Unknown then
        local ctrl = ControlRegistry["ThirdPerson"]
        if ctrl then ctrl.Set(not Settings.ThirdPerson) else Settings.ThirdPerson = not Settings.ThirdPerson; if Settings.ThirdPerson then enableThirdPerson() else disableThirdPerson() end end
    end
end))

trackConn(UserInputService.InputEnded:Connect(function(input, gpe)
    if gpe or not scriptAlive then return end
    if input.KeyCode == Settings.AimbotHoldKey and Settings.AimbotHoldKey ~= Enum.KeyCode.Unknown and Settings.Aimbot then
        local ctrl = ControlRegistry["Aimbot"]
        if ctrl then ctrl.Set(false) else Settings.Aimbot = false; disableAimbot() end
    end
end))

Runtime.HasLocalKillTag = function(plr, hum, char)
    local tagNames = {"creator", "Creator", "killer", "Killer", "attacker", "Attacker", "LastHitBy", "LastDamager"}
    for _, container in ipairs({hum, char, plr}) do
        if container then
            for _, tagName in ipairs(tagNames) do
                local tag = container:FindFirstChild(tagName)
                if tag and tag:IsA("ObjectValue") then
                    local value = tag.Value
                    if value == LocalPlayer or value == LocalPlayer.Character then return true end
                    if typeof(value) == "Instance" then
                        local model = value:IsA("Model") and value or value:FindFirstAncestorOfClass("Model")
                        if model and model == LocalPlayer.Character then return true end
                    end
                elseif tag and (tag:IsA("IntValue") or tag:IsA("NumberValue")) then
                    if tonumber(tag.Value) == LocalPlayer.UserId then return true end
                elseif tag and tag:IsA("StringValue") then
                    local tagValue = string.lower(tostring(tag.Value or ""))
                    if tagValue == string.lower(LocalPlayer.Name) or tagValue == tostring(LocalPlayer.UserId) then return true end
                end
            end
            for _, attributeName in ipairs({"KillerUserId", "CreatorUserId", "creatorUserId", "LastHitUserId", "LastDamagerUserId", "LastAttackerUserId", "AttackerUserId"}) do
                if tonumber(container:GetAttribute(attributeName)) == LocalPlayer.UserId then return true end
            end
        end
    end
    return false
end

Runtime.RememberLocalKillCredit = function(plr, hum, char)
    if Runtime.HasLocalKillTag(plr, hum, char) then
        Runtime.KillCredit[hum] = {Character = char, Time = tick()}
        return true
    end
    return false
end

Runtime.DidLocalPlayerKill = function(plr, hum, char)
    if Runtime.RememberLocalKillCredit(plr, hum, char) then return true end
    local credit = Runtime.KillCredit[hum]
    return credit ~= nil and credit.Character == char and (tick() - credit.Time) <= 10
end

Runtime.HookCharacter = function(plr, char)
    local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 6)
    if not hum or not scriptAlive then return end
    spawnProtected[plr] = tick() + 4

    local connectionBag = {}
    local function bind(connection)
        if connection then connectionBag[#connectionBag + 1] = connection end
        return connection
    end
    Runtime.CharacterBags[char] = connectionBag
    local function releaseBag()
        for _, connection in ipairs(connectionBag) do
            pcall(function() connection:Disconnect() end)
        end
        table.clear(connectionBag)
        Runtime.CharacterBags[char] = nil
    end
    bind(char.AncestryChanged:Connect(function()
        if not char:IsDescendantOf(game) then releaseBag() end
    end))

    local function watchKillTag(tag)
        if not tag then return end
        local function capture()
            if plr.Character == char then Runtime.RememberLocalKillCredit(plr, hum, char) end
        end
        capture()
        if tag:IsA("ObjectValue") or tag:IsA("IntValue") or tag:IsA("NumberValue") or tag:IsA("StringValue") then
            bind(tag:GetPropertyChangedSignal("Value"):Connect(capture))
        end
    end

    local trackedTagNames = {
        creator = true, Creator = true, killer = true, Killer = true,
        attacker = true, Attacker = true, LastHitBy = true, LastDamager = true,
    }
    for _, container in ipairs({hum, char, plr}) do
        for _, child in ipairs(container:GetChildren()) do
            if trackedTagNames[child.Name] then watchKillTag(child) end
        end
        bind(container.ChildAdded:Connect(function(child)
            if trackedTagNames[child.Name] then watchKillTag(child) end
        end))
    end

    local previousHealth = hum.Health
    bind(hum.HealthChanged:Connect(function(newHealth)
        if newHealth < previousHealth then Runtime.RememberLocalKillCredit(plr, hum, char) end
        previousHealth = newHealth
    end))

    local attributeNames = {"KillerUserId", "CreatorUserId", "creatorUserId", "LastHitUserId", "LastDamagerUserId", "LastAttackerUserId", "AttackerUserId"}
    for _, attributeName in ipairs(attributeNames) do
        for _, container in ipairs({hum, char, plr}) do
            bind(container:GetAttributeChangedSignal(attributeName):Connect(function()
                Runtime.RememberLocalKillCredit(plr, hum, char)
            end))
        end
    end

    bind(hum.Died:Connect(function()
        if not scriptAlive then return end
        deadPlayers[plr] = tick()
        addLog(plr.Name .. " died")
        if Settings.KillEffectEnabled and plr ~= LocalPlayer then
            task.delay(0.08, function()
                local credited = scriptAlive and Settings.KillEffectEnabled and Runtime.DidLocalPlayerKill(plr, hum, char)
                if credited then triggerKillEffect(Settings.KillEffectType) end
                Runtime.KillCredit[hum] = nil
            end)
        else
            Runtime.KillCredit[hum] = nil
        end
        for _, part in ipairs(char:GetDescendants()) do
            if wallcheckCache[part] then wallcheckCache[part] = nil end
        end
        -- Retain the local tag watchers briefly to catch games that stamp the
        -- creator tag just after Died, then release all character listeners.
        task.delay(12, releaseBag)
    end))
end

for _, plr in ipairs(Players:GetPlayers()) do
    if plr.Character then Runtime.HookCharacter(plr, plr.Character) end
    trackConn(plr.CharacterAdded:Connect(function(c) Runtime.HookCharacter(plr, c) end))
    passiveStates[plr] = isPassive(plr)
end

trackConn(Players.PlayerAdded:Connect(function(plr)
    if not scriptAlive then return end
    addLog(plr.Name .. " joined")
    if plr.Character then Runtime.HookCharacter(plr, plr.Character) end
    trackConn(plr.CharacterAdded:Connect(function(c) Runtime.HookCharacter(plr, c) end))
    passiveStates[plr] = isPassive(plr)
end))

trackConn(Players.PlayerRemoving:Connect(function(plr)
    if ESPKit.Cache[plr] then ESPKit.destroy(ESPKit.Cache[plr]); ESPKit.Cache[plr] = nil end
    passiveStates[plr] = nil; spawnProtected[plr] = nil; passiveExitCooldown[plr] = nil
    deadPlayers[plr] = nil; wallcheckCache[plr] = nil
    if ignoredPlayers[plr.Name] then ignoredPlayers[plr.Name] = nil; if refreshIgnoreList then refreshIgnoreList() end end
end))

spawnManaged(function()
    while scriptAlive do
        task.wait(0.5)
        if not scriptAlive then break end
        local now = tick()
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer then
                local currentPassive = isPassive(plr)
                if passiveStates[plr] ~= currentPassive then
                    passiveStates[plr] = currentPassive
                    if currentPassive then
                        addLog(plr.Name .. " is now passive")
                    else
                        passiveExitCooldown[plr] = now + 1.5
                        addLog(plr.Name .. " left passive")
                    end
                end
            end
        end
        for part, data in pairs(wallcheckCache) do
            if (now - data.time) > WALLCHECK_CACHE_TTL * 10 then wallcheckCache[part] = nil end
        end
    end
end)

-- =============================================================================
-- INITIALIZATION
-- =============================================================================
updateFOVCircle()
if Settings.FullBright then setFullBright(true) end
if Settings.NoFog then setNoFog(true) end
if Settings.SkyColorEnabled then applySkyColor() end
if Settings.Crosshair then updateCrosshair() end
if Settings.Aimbot then enableAimbot() end
if Settings.SilentAim then enableSilentAim() end
if Settings.TriggerBot then enableTriggerBot() end
if Settings.NoRecoil or Settings.NoSway or Settings.InfiniteAmmo or Settings.NoSpread then Runtime.EnsureWeaponLoop() end
if Settings.ReloadSpeed > 1 then setReloadSpeed(Settings.ReloadSpeed) end
if Settings.ESP or Settings.ESPRGB then enableESP() end
if Settings.Freecam then enableFreecam() end
if Settings.FOVChangerEnabled then setFOVChanger(true) end
if Settings.ThirdPerson then enableThirdPerson() end
if Settings.Spinbot then enableSpinbot() end

task.delay(0.4, function()
    if scriptAlive then
        notifyUser("drillhook v3.3.3 loaded", Colors.Accent)
    end
end)


-- Execute the integrated module in its own function scope. This isolates
-- its locals from Drillhook's already-large top-level UI/runtime chunk.
local function runIntegratedUSL()
--[[
======================================================================
                  UNIVERSAL SKIN LAB v2.3 INTEGRATED
======================================================================
  Based on the v2.0 catalog / model-resolution approach.

  Integrated:
    - Per-weapon session skin save (AK47, Glock18, etc. stay independent)
    - Knife loadout with per-knife position / rotation offsets
    - Glove catalog scanner and left/right Motor6D replacement
    - Glove scale: 0.27x
    - Fast detach on weapon removal / viewmodel switch
    - Overlay is parented to its active weapon model to prevent a
      detached cosmetic model from lingering / appearing to fall
    - Existing catalog, pattern, inspect, swing and UI workflow retained

  Local client visuals only. No RemoteEvent / RemoteFunction calls.
  No inventory, account, profile, purchase or server-side writes.
======================================================================
]]

--============================================================
-- 01. ENVIRONMENT / CLEANUP
--============================================================

local ENV = _G
pcall(function()
    if type(getgenv) == "function" then
        local result = getgenv()
        if type(result) == "table" then ENV = result end
    end
end)

if type(ENV.__UNIVERSAL_SKINLAB_CLEANUP) == "function" then
    pcall(ENV.__UNIVERSAL_SKINLAB_CLEANUP)
end

--============================================================
-- 02. SERVICES
--============================================================

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Player = Players.LocalPlayer
if not Player then error("[USL] LocalPlayer unavailable.") end

--============================================================
-- 03. SESSION DATA / CONFIGURATION
--============================================================

-- Keep the loadout across script re-execution in the same client session.
-- Only strings / numbers are stored; no Instance references are retained.

local SessionLoadout = ENV.__USL_SESSION_LOADOUT
if type(SessionLoadout) ~= "table" then
    SessionLoadout = {}
    ENV.__USL_SESSION_LOADOUT = SessionLoadout
end

SessionLoadout.Weapons = type(SessionLoadout.Weapons) == "table"
    and SessionLoadout.Weapons or {}

-- Migrate the older v2.2 slots into independent weapon-name records.
for _, oldSlot in ipairs({"Primary", "Pistol"}) do
    local oldConfig = SessionLoadout[oldSlot]
    if type(oldConfig) == "table" and type(oldConfig.Weapon) == "string" then
        SessionLoadout.Weapons[oldConfig.Weapon] = {
            Weapon = oldConfig.Weapon,
            Category = oldConfig.Category,
            Skin = oldConfig.Skin,
            Variant = tonumber(oldConfig.Variant) or 1,
        }
    end
end

if type(SessionLoadout.Knife) == "table" then
    SessionLoadout.Knife = {
        Weapon = SessionLoadout.Knife.Weapon or SessionLoadout.Knife.Family,
        Category = "Knives",
        Skin = SessionLoadout.Knife.Skin,
        Variant = tonumber(SessionLoadout.Knife.Variant) or 1,
    }
end

if type(SessionLoadout.Gloves) == "table" then
    SessionLoadout.Gloves = {
        Family = SessionLoadout.Gloves.Family or SessionLoadout.Gloves.Weapon,
        Skin = SessionLoadout.Gloves.Skin,
        Variant = tonumber(SessionLoadout.Gloves.Variant) or 1,
    }
end

local CONFIG = {
    VERSION = "2.3",
    GUI_NAME = "UNIVERSAL_SKINLAB_V23",
    MONITOR_INTERVAL = 0.035,
    MAX_LOGS = 7,
    FALLBACK_SCALE = 0.25,
    GLOVE_SCALE = 0.27,
    SKIN_OFFSET = CFrame.new(0, 0, 0),
    VERSION1_AXIS_CORRECTION =
        CFrame.Angles(0, math.rad(180), 0)
        * CFrame.fromMatrix(
            Vector3.zero,
            Vector3.new(0, 0, 1),
            Vector3.new(1, 0, 0),
            Vector3.new(0, 1, 0)
        ),
    SNIPERS = {
        AWP = true,
        G3SG1 = true,
        SCAR20 = true,
        SSG08 = true,
    },
    CATEGORY_ORDER = {
        "Rifles", "Snipers", "SMG", "Pistols", "Heavy",
        "Knives", "Gloves", "Extras", "Other",
    },
}

-- The values below are the exact USL22 offsets supplied for this build.
local KnifeOffsets = {
    Huntsman = {X = 0.03, Y = -0.08, Z = 0, RX = 0, RY = 0, RZ = 0},
    Karambit = {X = -0.026, Y = -0.078, Z = -0.078, RX = 72.5, RY = 15, RZ = -32.5},
    Bayonet = {X = 0, Y = 0.052, Z = 0, RX = 0, RY = 0, RZ = 0},
    Falchion = {X = -0.026, Y = 0.026, Z = 0.026, RX = 105.2, RY = 180, RZ = -51.4},
    Gut = {X = 0, Y = 0.026, Z = 0, RX = 91.2, RY = 180, RZ = 35.1},
    Butterfly = {X = 0, Y = 0, Z = 0, RX = 0, RY = 0, RZ = 0},
}

ENV.__USL_KNIFE_OFFSETS = KnifeOffsets
ENV.__USL_GLOVE_SCALE = CONFIG.GLOVE_SCALE

--============================================================
-- 04. STATE
--============================================================

local State = {
    Running = true,
    Enabled = next(SessionLoadout.Weapons) ~= nil
        or SessionLoadout.Knife ~= nil
        or SessionLoadout.Gloves ~= nil,

    Catalog = {},
    AllWeapons = {},
    Categories = {},
    GloveCatalog = {},
    Statistics = {},

    Category = "All",
    SelectedWeapon = nil,
    SelectedSkin = nil,
    SelectedKnifeTune = "Bayonet",
    VariantIndex = 1,

    Overlay = nil,
    RootJoint = nil,
    OriginalModel = nil,
    OriginalTransparency = {},
    ActiveHandle = nil,
    ActiveBase = nil,
    BoundWeapon = nil,
    BoundConfigKey = nil,
    BaseC0 = nil,
    ActiveModelConnection = nil,

    GloveRuntime = nil,

    AnimationTracks = {},
    SwingIndex = 0,
    LastMonitor = 0,
    LastError = nil,

    GUI = nil,
    Main = nil,
    StatusLabel = nil,
    DebugLabel = nil,
    StatisticsLabel = nil,
    WeaponScroll = nil,
    SkinScroll = nil,
    SearchBox = nil,
    SelectedInfo = nil,
    PatternLabel = nil,
    Logs = {},
    Connections = {},
    BaseConnections = {},
    MonitorConnection = nil,
    BaseViewmodel = nil,
    CategoryButtons = {},
}

--============================================================
-- 05. CONNECTION / LOG HELPERS
--============================================================

local function track(connection)
    table.insert(State.Connections, connection)
    return connection
end

local function safeDisconnect(connection)
    if connection then pcall(function() connection:Disconnect() end) end
end

local function disconnectAll()
    for _, connection in ipairs(State.Connections) do safeDisconnect(connection) end
    table.clear(State.Connections)
end

local function log(message, level)
    level = level or "INFO"
    local line = string.format("[%s] [%s] %s", os.date("%H:%M:%S"), level, tostring(message))
    table.insert(State.Logs, line)
    while #State.Logs > CONFIG.MAX_LOGS do table.remove(State.Logs, 1) end
    print("[UNIVERSAL SKIN LAB] " .. line)
    if State.DebugLabel then State.DebugLabel.Text = table.concat(State.Logs, "\n") end
end

local function setStatus(message)
    if State.StatusLabel then State.StatusLabel.Text = "● " .. tostring(message) end
end

local function safeDestroy(instance)
    if instance then pcall(function() instance:Destroy() end) end
end

--============================================================
-- 06. STORAGE ROOTS
--============================================================

local function child(parent, name)
    if not parent then return nil end
    return parent:FindFirstChild(name)
end

local Storage = child(ReplicatedStorage, "Storage")
local SkinRoot = child(child(Storage, "Skins"), "SkinHolder")
local EquipmentAssets = child(Storage, "EquipmentAssets")
local EquipmentModels = child(EquipmentAssets, "EquipmentModels")
local EquipmentAnimations = child(EquipmentAssets, "EquipmentAnimations")
local ViewmodelComponents = child(Storage, "ViewmodelComponents")
local GlovesRoot = child(ViewmodelComponents, "Gloves")

if not Storage or not SkinRoot or not EquipmentModels then
    error("[USL] Storage / SkinHolder / EquipmentModels unavailable.")
end

--============================================================
-- 07. INSTANCE HELPERS
--============================================================

local function findDescendant(parent, name, className)
    if not parent then return nil end
    for _, object in ipairs(parent:GetDescendants()) do
        if object.Name == name and (not className or object:IsA(className)) then
            return object
        end
    end
    return nil
end

local function findPart(model, name)
    if not model then return nil end
    local direct = model:FindFirstChild(name)
    if direct and direct:IsA("BasePart") then return direct end
    return findDescendant(model, name, "BasePart")
end

local function findHandle(model)
    if not model then return nil end
    local handle = findPart(model, "Handle")
    if handle then return handle end
    if model.PrimaryPart and model.PrimaryPart:IsA("BasePart") then return model.PrimaryPart end
    for _, object in ipairs(model:GetDescendants()) do
        if object:IsA("BasePart") and object.Name ~= "BoundingBox" then return object end
    end
    return nil
end

local function meshCount(model)
    local count = 0
    if not model then return count end
    for _, object in ipairs(model:GetDescendants()) do
        if object:IsA("MeshPart") then count += 1 end
    end
    return count
end

local function countSurfaces(folder)
    local count = 0
    if not folder then return count end
    for _, object in ipairs(folder:GetDescendants()) do
        if object:IsA("SurfaceAppearance") then count += 1 end
    end
    if folder:IsA("SurfaceAppearance") then count += 1 end
    return count
end

local function sortedKeys(dictionary)
    local result = {}
    for key in pairs(dictionary or {}) do table.insert(result, key) end
    table.sort(result, function(a, b)
        return tostring(a):lower() < tostring(b):lower()
    end)
    return result
end

local function configKey(config)
    if not config then return "<nil>" end
    return table.concat({
        tostring(config.Weapon or config.Family or ""),
        tostring(config.Skin or ""),
        tostring(config.Variant or 1),
    }, "|")
end

local function isKnife(weapon)
    return weapon ~= nil and weapon.Category == "Knives"
end

local function isGlove(weapon)
    return weapon ~= nil and weapon.Category == "Gloves"
end

--============================================================
-- 08. CATEGORY / SKIN DISCOVERY
--============================================================

local function classifyCategory(category, weaponName)
    local lower = string.lower(category or "")
    if lower == "rifles" then
        return CONFIG.SNIPERS[weaponName] and "Snipers" or "Rifles"
    elseif lower == "knives" or lower == "knife" then
        return "Knives"
    elseif lower == "pistols" or lower == "pistol" then
        return "Pistols"
    elseif lower == "smg" or lower == "smgs" then
        return "SMG"
    elseif lower == "heavy" then
        return "Heavy"
    elseif lower == "extras" then
        return "Extras"
    end
    return "Other"
end

local function discoverVariants(skinFolder)
    local variants = {}
    if not skinFolder then return variants end

    for _, object in ipairs(skinFolder:GetChildren()) do
        if object:IsA("Folder") or object:IsA("Configuration") then
            local number = tonumber(object.Name)
            if number then
                table.insert(variants, {
                    Name = object.Name,
                    Number = number,
                    Folder = object,
                    SurfaceCount = countSurfaces(object),
                })
            end
        end
    end

    table.sort(variants, function(a, b) return a.Number < b.Number end)

    if #variants == 0 then
        local surfaces = countSurfaces(skinFolder)
        if surfaces > 0 then
            table.insert(variants, {
                Name = "Base",
                Number = 1,
                Folder = skinFolder,
                SurfaceCount = surfaces,
            })
        end
    end
    return variants
end

local function discoverSkins(weaponFolder)
    local skins = {}
    for _, skinFolder in ipairs(weaponFolder:GetChildren()) do
        if skinFolder:IsA("Folder") or skinFolder:IsA("Configuration") then
            local variants = discoverVariants(skinFolder)
            table.insert(skins, {
                Name = skinFolder.Name,
                Folder = skinFolder,
                ExclusiveModel = skinFolder:GetAttribute("UsesExclusiveModel"),
                Variants = variants,
                VariantCount = #variants,
                SurfaceCount = countSurfaces(skinFolder),
            })
        end
    end
    table.sort(skins, function(a, b) return a.Name:lower() < b.Name:lower() end)
    return skins
end

--============================================================
-- 09. GLOVE CATALOG DISCOVERY
--============================================================

local function scanGlovePairs(root)
    local result = {}
    if not root then
        log("ViewmodelComponents/Gloves path not found; glove catalog unavailable.", "WARN")
        return result
    end

    local function walk(node, relativePath)
        local left = node:FindFirstChild("LeftGlove")
        local right = node:FindFirstChild("RightGlove")

        if left and right and left:IsA("Model") and right:IsA("Model") then
            local path = table.clone(relativePath)
            local family = path[1] or "Unknown"
            local skin = path[#path] or node.Name
            local variant = 1

            if tonumber(skin) and #path >= 2 then
                variant = tonumber(skin)
                skin = path[#path - 1]
            end

            result[family] = result[family] or {}
            result[family][skin] = result[family][skin] or {}
            result[family][skin][variant] = {
                Left = left,
                Right = right,
                Path = node:GetFullName(),
            }
        end

        for _, object in ipairs(node:GetChildren()) do
            if object:IsA("Folder") or object:IsA("Configuration") then
                local nextPath = table.clone(relativePath)
                table.insert(nextPath, object.Name)
                walk(object, nextPath)
            end
        end
    end

    for _, object in ipairs(root:GetChildren()) do
        if object:IsA("Folder") or object:IsA("Configuration") then
            walk(object, {object.Name})
        end
    end
    return result
end

--============================================================
-- 10. CATALOG SCAN
--============================================================

local function buildGloveWeaponEntries()
    State.Categories.Gloves = {}

    for family, skinMap in pairs(State.GloveCatalog) do
        local skins = {}
        for skinName, variantsMap in pairs(skinMap) do
            local variants = {}
            for variantNumber, pair in pairs(variantsMap) do
                table.insert(variants, {
                    Name = tostring(variantNumber),
                    Number = tonumber(variantNumber) or 1,
                    Folder = pair.Left,
                    SurfaceCount = countSurfaces(pair.Left) + countSurfaces(pair.Right),
                    GlovePair = pair,
                })
            end
            table.sort(variants, function(a, b) return a.Number < b.Number end)
            table.insert(skins, {
                Name = skinName,
                Folder = nil,
                Variants = variants,
                VariantCount = #variants,
                SurfaceCount = variants[1] and variants[1].SurfaceCount or 0,
            })
        end
        table.sort(skins, function(a, b) return a.Name:lower() < b.Name:lower() end)
        table.insert(State.Categories.Gloves, {
            Name = family,
            OriginalCategory = "Gloves",
            Category = "Gloves",
            Folder = nil,
            Skins = skins,
            SkinCount = #skins,
        })
    end

    table.sort(State.Categories.Gloves, function(a, b) return a.Name:lower() < b.Name:lower() end)
end

local function scanCatalog()
    table.clear(State.Catalog)
    table.clear(State.AllWeapons)
    table.clear(State.Categories)

    log("Scanning SkinHolder...")

    for _, categoryFolder in ipairs(SkinRoot:GetChildren()) do
        if categoryFolder:IsA("Folder") or categoryFolder:IsA("Configuration") then
            for _, weaponFolder in ipairs(categoryFolder:GetChildren()) do
                if weaponFolder:IsA("Folder") or weaponFolder:IsA("Configuration") then
                    local category = classifyCategory(categoryFolder.Name, weaponFolder.Name)
                    local skins = discoverSkins(weaponFolder)
                    local weapon = {
                        Name = weaponFolder.Name,
                        OriginalCategory = categoryFolder.Name,
                        Category = category,
                        Folder = weaponFolder,
                        Skins = skins,
                        SkinCount = #skins,
                    }
                    State.Catalog[weapon.Name] = weapon
                    table.insert(State.AllWeapons, weapon)
                    State.Categories[category] = State.Categories[category] or {}
                    table.insert(State.Categories[category], weapon)
                end
            end
        end
    end

    table.sort(State.AllWeapons, function(a, b) return a.Name:lower() < b.Name:lower() end)
    for _, list in pairs(State.Categories) do
        table.sort(list, function(a, b) return a.Name:lower() < b.Name:lower() end)
    end

    State.GloveCatalog = scanGlovePairs(GlovesRoot)
    buildGloveWeaponEntries()

    local skinCount, variantCount, surfaceCount = 0, 0, 0
    for _, weapon in ipairs(State.AllWeapons) do
        skinCount += weapon.SkinCount
        for _, skin in ipairs(weapon.Skins) do
            variantCount += skin.VariantCount
            surfaceCount += skin.SurfaceCount
        end
    end

    local gloveFamilies = #State.Categories.Gloves
    State.Statistics = {
        Weapons = #State.AllWeapons,
        Skins = skinCount,
        Variants = variantCount,
        Surfaces = surfaceCount,
        GloveFamilies = gloveFamilies,
    }

    log("Weapons: " .. State.Statistics.Weapons, "SUCCESS")
    log("Skins: " .. skinCount .. " | Patterns: " .. variantCount, "SUCCESS")
    log("Glove families: " .. gloveFamilies, "SUCCESS")
    return #State.AllWeapons > 0
end

if not scanCatalog() then error("[USL] No weapons discovered.") end

--============================================================
-- 11. EQUIPMENT MODEL RESOLUTION
--============================================================

local function resolveModelSource(weapon, skin)
    if not weapon then return nil end

    local directory = EquipmentModels:FindFirstChild(weapon.Name)
    if not directory then
        log("Equipment model directory missing: " .. weapon.Name, "ERROR")
        return nil
    end

    local candidates = {}
    if directory:IsA("Model") and directory.Name == weapon.Name then
        table.insert(candidates, directory)
    end

    for _, object in ipairs(directory:GetDescendants()) do
        if object:IsA("Model") and object.Name == weapon.Name
            and not string.find(object.Name, "_SERVER", 1, true) then
            table.insert(candidates, object)
        end
    end

    if #candidates == 0 then
        log("No matching model candidate: " .. weapon.Name, "ERROR")
        return nil
    end

    local requested = skin and skin.ExclusiveModel
    if requested then
        for _, model in ipairs(candidates) do
            if model.Parent and model.Parent.Name == requested then return model end
        end
        log("Exclusive geometry not found: " .. tostring(requested), "WARN")
    end

    for _, model in ipairs(candidates) do
        if model.Parent and model.Parent.Name == "Default" then return model end
    end

    local best, bestScore = nil, -1
    for _, model in ipairs(candidates) do
        local score = meshCount(model)
        if score > bestScore then bestScore, best = score, model end
    end
    return best
end

local function getCamera()
    return Workspace.CurrentCamera or Workspace:FindFirstChild("Camera")
end

local function getBaseViewmodel()
    local camera = getCamera()
    if camera then
        local base = camera:FindFirstChild("BaseViewmodel")
        if base then return base end
    end
    local namedCamera = Workspace:FindFirstChild("Camera")
    return namedCamera and namedCamera:FindFirstChild("BaseViewmodel") or nil
end

local function findActiveWeapon(base)
    if not base then return nil, nil, nil end
    local knifeModel = nil

    for _, object in ipairs(base:GetChildren()) do
        if object:IsA("Model") and not object.Name:match("^__USL_") then
            if object.Name == "CTKnife" or object.Name == "TKnife" then
                knifeModel = object
            elseif State.Catalog[object.Name] and findHandle(object) then
                return object, State.Catalog[object.Name], "Weapon"
            end
        end
    end

    if knifeModel then return knifeModel, nil, "Knife" end
    return nil, nil, nil
end

--============================================================
-- 12. SKIN LOOKUP / LOADOUT HELPERS
--============================================================

local function findSkin(weapon, skinName)
    if not weapon or not skinName then return nil end
    for _, skin in ipairs(weapon.Skins) do
        if skin.Name == skinName then return skin end
    end
    return nil
end

local function findVariant(skin, variantNumber)
    if not skin then return nil end
    local wanted = tonumber(variantNumber) or 1
    for _, variant in ipairs(skin.Variants) do
        if variant.Number == wanted or tonumber(variant.Name) == wanted then return variant end
    end
    return nil
end

local function getWeaponConfig(weaponName)
    local config = SessionLoadout.Weapons[weaponName]
    if type(config) ~= "table" then return nil end
    return config
end

local function getKnifeConfig()
    local config = SessionLoadout.Knife
    if type(config) ~= "table" then return nil end
    return config
end

local function getGloveConfig()
    local config = SessionLoadout.Gloves
    if type(config) ~= "table" then return nil end
    return config
end

local function countSavedLoadouts()
    local count = 0
    for _ in pairs(SessionLoadout.Weapons) do count += 1 end
    if SessionLoadout.Knife then count += 1 end
    if SessionLoadout.Gloves then count += 1 end
    return count
end

--============================================================
-- 13. SKIN SURFACE MAPPING
--============================================================

local function applySkinSurfaces(model, variant)
    if not model or not variant or not variant.Folder then return 0, 0, {} end

    local expected, applied = 0, 0
    local missing = {}

    for _, surface in ipairs(variant.Folder:GetDescendants()) do
        if surface:IsA("SurfaceAppearance") then
            expected += 1
            local target = findDescendant(model, surface.Name, "MeshPart")
            if target then
                for _, object in ipairs(target:GetChildren()) do
                    if object:IsA("SurfaceAppearance") then object:Destroy() end
                end
                local ok, cloned = pcall(function() return surface:Clone() end)
                if ok and cloned then
                    cloned.Parent = target
                    applied += 1
                else
                    table.insert(missing, surface.Name)
                end
            else
                table.insert(missing, surface.Name)
            end
        end
    end
    return applied, expected, missing
end

--============================================================
-- 14. MODEL PREPARATION / TRANSPARENCY
--============================================================

local function prepareClone(model)
    if not model then return end
    for _, object in ipairs(model:GetDescendants()) do
        if object:IsA("Script") or object:IsA("LocalScript") or object:IsA("ModuleScript")
            or object:IsA("Sound") or object:IsA("ParticleEmitter") or object:IsA("Beam")
            or object:IsA("Trail") or object:IsA("PointLight") or object:IsA("SpotLight")
            or object:IsA("SurfaceLight") or object:IsA("Smoke") or object:IsA("Fire")
            or object:IsA("Sparkles") then
            object:Destroy()
        elseif object:IsA("BasePart") then
            object.Anchored = false
            object.CanCollide = false
            object.CanTouch = false
            object.CanQuery = false
            object.Massless = true
            object.CastShadow = false
        end
    end
    -- Keep internal Motor6D / Weld / WeldConstraint rigs intact.
end

local function setModelLocalTransparency(model, value)
    if not model then return nil end
    local oldValues = {}
    if model:IsA("BasePart") then
        oldValues[model] = model.LocalTransparencyModifier
        pcall(function() model.LocalTransparencyModifier = value end)
    end
    for _, object in ipairs(model:GetDescendants()) do
        if object:IsA("BasePart") then
            oldValues[object] = object.LocalTransparencyModifier
            pcall(function() object.LocalTransparencyModifier = value end)
        end
    end
    return oldValues
end

local function restoreLocalTransparency(oldValues)
    for part, oldValue in pairs(oldValues or {}) do
        if part and part.Parent then
            pcall(function() part.LocalTransparencyModifier = oldValue end)
        end
    end
end

local function getActiveScale(activeModel)
    if not activeModel then return CONFIG.FALLBACK_SCALE end
    local ok, scale = pcall(function() return activeModel:GetScale() end)
    if ok and type(scale) == "number" and scale > 0 and scale <= 3 then return scale end

    local activeBox = findPart(activeModel, "BoundingBox")
    if activeBox then
        local referenceName = activeModel.Name
        if activeModel.Name == "CTKnife" or activeModel.Name == "TKnife" then
            referenceName = "CTKnife"
        end
        local reference = EquipmentModels:FindFirstChild(referenceName)
        local referenceBox = findPart(reference, "BoundingBox")
        if referenceBox and referenceBox.Size.Magnitude > 0 then
            return math.clamp(activeBox.Size.Magnitude / referenceBox.Size.Magnitude, 0.05, 2)
        end
    end
    return CONFIG.FALLBACK_SCALE
end

--============================================================
-- 15. KNIFE OFFSETS / ALIGNMENT
--============================================================

local function getKnifeOffsetCFrame(knifeName)
    local values = KnifeOffsets[knifeName] or KnifeOffsets.Bayonet
    return CFrame.new(values.X or 0, values.Y or 0, values.Z or 0)
        * CFrame.Angles(
            math.rad(values.RX or 0),
            math.rad(values.RY or 0),
            math.rad(values.RZ or 0)
        )
end

local function alignClone(clone, sourceModel, activeModel, weapon, isSelectedKnife, activeHandle)
    local cloneHandle = findHandle(clone)
    local sourceBox = findPart(clone, "BoundingBox")
    local targetBox = findPart(activeModel, "BoundingBox")

    if not cloneHandle or not activeHandle then return false, "Missing root Handle." end

    if not isSelectedKnife and sourceBox and targetBox then
        local templateBoxRelative = clone:GetPivot():ToObjectSpace(sourceBox.CFrame)
        local targetCFrame = targetBox.CFrame

        if weapon and weapon.Name == "AK47" and sourceModel.Parent
            and sourceModel.Parent.Name == "Version1" then
            targetCFrame = targetCFrame * CONFIG.SKIN_OFFSET * CONFIG.VERSION1_AXIS_CORRECTION
        end

        clone:PivotTo(targetCFrame * templateBoxRelative:Inverse())
        return true, "BoundingBox alignment"
    end

    local handleToPivot = cloneHandle.CFrame:ToObjectSpace(clone:GetPivot())
    clone:PivotTo(activeHandle.CFrame * handleToPivot)
    return true, "Root Handle alignment"
end

--============================================================
-- 16. WEAPON VISUAL DETACH / ATTACH
--============================================================

local function detachVisual()
    safeDisconnect(State.ActiveModelConnection)
    State.ActiveModelConnection = nil

    if State.RootJoint then safeDestroy(State.RootJoint) end
    State.RootJoint = nil

    if State.Overlay then safeDestroy(State.Overlay) end
    State.Overlay = nil

    restoreLocalTransparency(State.OriginalTransparency)
    table.clear(State.OriginalTransparency)

    State.OriginalModel = nil
    State.ActiveHandle = nil
    State.ActiveBase = nil
    State.BoundWeapon = nil
    State.BoundConfigKey = nil
    State.BaseC0 = nil
end

local function attachVisual(activeModel, base, activeHandle, weapon, skin, variant, isSelectedKnife)
    if not activeModel or not base or not activeHandle or not weapon or not skin or not variant then
        return false
    end

    log("------------------------------------")
    log("Preparing visual replacement.")
    log("Weapon: " .. weapon.Name .. (isSelectedKnife and " [KNIFE]" or ""))
    log("Skin: " .. skin.Name .. " | Pattern: " .. tostring(variant.Name))

    local sourceModel = resolveModelSource(weapon, skin)
    if not sourceModel then
        setStatus("MODEL SOURCE MISSING: " .. weapon.Name)
        return false
    end

    if not findHandle(sourceModel) then
        log("Source model has no Handle: " .. weapon.Name, "ERROR")
        return false
    end

    local cloneOk, clone = pcall(function() return sourceModel:Clone() end)
    if not cloneOk or not clone then
        log("Model clone failed: " .. tostring(clone), "ERROR")
        return false
    end

    local scale = getActiveScale(activeModel)
    local scaled, scaleError = pcall(function() clone:ScaleTo(scale) end)
    if not scaled then
        safeDestroy(clone)
        log("ScaleTo failed: " .. tostring(scaleError), "ERROR")
        return false
    end

    log(string.format("Scale: %.4f", scale))

    local applied, expected, missing = applySkinSurfaces(clone, variant)
    log("Surface mapping: " .. applied .. "/" .. expected)
    if #missing > 0 then log("Missing surfaces: " .. table.concat(missing, ", "), "WARN") end

    prepareClone(clone)

    local aligned, alignmentMethod = alignClone(
        clone, sourceModel, activeModel, weapon, isSelectedKnife, activeHandle
    )
    if not aligned then
        safeDestroy(clone)
        log("Alignment failed: " .. tostring(alignmentMethod), "ERROR")
        return false
    end

    local cloneHandle = findHandle(clone)
    if not cloneHandle then
        safeDestroy(clone)
        log("Cloned model root Handle unavailable.", "ERROR")
        return false
    end

    -- Hide only the original model before parenting the overlay. This prevents
    -- the overlay's own parts from inheriting the hidden transparency.
    local hiddenValues = setModelLocalTransparency(activeModel, 1)

    clone.Name = "__USL_OVERLAY_" .. weapon.Name
    clone.Parent = activeModel

    local rootOffset = CFrame.identity
    if isSelectedKnife then rootOffset = getKnifeOffsetCFrame(weapon.Name) end

    local baseC0 = activeHandle.CFrame:ToObjectSpace(cloneHandle.CFrame)
    local joint = Instance.new("Motor6D")
    joint.Name = "__USL_ROOT_LINK"
    joint.Part0 = activeHandle
    joint.Part1 = cloneHandle
    joint.C0 = baseC0 * rootOffset
    joint.C1 = CFrame.identity
    joint.Transform = CFrame.identity

    local jointOk, jointError = pcall(function() joint.Parent = activeHandle end)
    if not jointOk then
        safeDestroy(joint)
        safeDestroy(clone)
        restoreLocalTransparency(hiddenValues)
        log("Root attachment failed: " .. tostring(jointError), "ERROR")
        return false
    end

    State.Overlay = clone
    State.RootJoint = joint
    State.OriginalModel = activeModel
    State.OriginalTransparency = hiddenValues or {}
    State.ActiveHandle = activeHandle
    State.ActiveBase = base
    State.BoundWeapon = weapon.Name
    State.BaseC0 = baseC0
    State.BoundConfigKey = table.concat({weapon.Name, skin.Name, tostring(variant.Number)}, "|")

    -- Detach immediately if the game removes / swaps the active weapon model.
    -- Keeping the overlay under the original model also prevents a free clone
    -- from lingering in BaseViewmodel during weapon transitions.
    State.ActiveModelConnection = activeModel.AncestryChanged:Connect(function(_, parent)
        if State.OriginalModel == activeModel and parent ~= base then
            detachVisual()
        end
    end)

    log("Alignment: " .. alignmentMethod, "SUCCESS")
    log("Overlay parented to active weapon model.", "SUCCESS")
    log("Internal rig joints preserved.", "SUCCESS")
    log(weapon.Name .. " / " .. skin.Name .. " installed.", "SUCCESS")
    setStatus(weapon.Name .. " | " .. skin.Name .. " | ACTIVE")
    return true
end

--============================================================
-- 17. GLOVE VISUAL SYSTEM
--============================================================

local function detachGloveVisual()
    local runtime = State.GloveRuntime
    if not runtime then return end

    if runtime.LeftMotor and runtime.LeftMotor.Parent then
        pcall(function() runtime.LeftMotor.Part1 = runtime.OriginalLeftPart end)
    end
    if runtime.RightMotor and runtime.RightMotor.Parent then
        pcall(function() runtime.RightMotor.Part1 = runtime.OriginalRightPart end)
    end

    restoreLocalTransparency(runtime.LeftHiddenValues)
    restoreLocalTransparency(runtime.RightHiddenValues)
    safeDestroy(runtime.LeftClone)
    safeDestroy(runtime.RightClone)
    State.GloveRuntime = nil
end

local function findGloveMotors(base)
    local leftMotor, rightMotor
    for _, object in ipairs(base:GetDescendants()) do
        if object:IsA("Motor6D") then
            local lower = object.Name:lower()
            if lower:find("leftglove") then leftMotor = object end
            if lower:find("rightglove") then rightMotor = object end
        end
    end
    return leftMotor, rightMotor
end

local function getGloveEntry(config)
    if not config then return nil end
    local family = State.GloveCatalog[config.Family]
    local skin = family and family[config.Skin]
    return skin and skin[tonumber(config.Variant) or 1]
end

local function applyGloveVisual(base, config)
    if not base or not config then
        detachGloveVisual()
        return false
    end

    local key = configKey(config)
    if State.GloveRuntime and State.GloveRuntime.Base == base
        and State.GloveRuntime.ConfigKey == key then
        return true
    end

    detachGloveVisual()

    local entry = getGloveEntry(config)
    if not entry or not entry.Left or not entry.Right then
        log("Glove pair not found: " .. tostring(config.Family) .. " / " .. tostring(config.Skin), "WARN")
        return false
    end

    local leftMotor, rightMotor = findGloveMotors(base)
    local originalLeft = base:FindFirstChild("LeftGlove") or findDescendant(base, "LeftGlove")
    local originalRight = base:FindFirstChild("RightGlove") or findDescendant(base, "RightGlove")

    if not leftMotor or not rightMotor then
        log("Left/Right glove Motor6D not found.", "ERROR")
        return false
    end

    local leftClone, rightClone
    local cloneOk = pcall(function()
        leftClone = entry.Left:Clone()
        rightClone = entry.Right:Clone()
    end)
    if not cloneOk or not leftClone or not rightClone then
        safeDestroy(leftClone)
        safeDestroy(rightClone)
        log("Glove models could not be cloned.", "ERROR")
        return false
    end

    leftClone.Name = "__USL_LEFT_GLOVE"
    rightClone.Name = "__USL_RIGHT_GLOVE"
    prepareClone(leftClone)
    prepareClone(rightClone)

    local leftBaseScale, rightBaseScale = 1, 1
    pcall(function() leftBaseScale = leftClone:GetScale() end)
    pcall(function() rightBaseScale = rightClone:GetScale() end)

    local leftScaleOk = pcall(function() leftClone:ScaleTo(leftBaseScale * CONFIG.GLOVE_SCALE) end)
    local rightScaleOk = pcall(function() rightClone:ScaleTo(rightBaseScale * CONFIG.GLOVE_SCALE) end)
    if not leftScaleOk or not rightScaleOk then
        safeDestroy(leftClone)
        safeDestroy(rightClone)
        log("Glove ScaleTo failed.", "ERROR")
        return false
    end

    if originalLeft and originalLeft:IsA("Model") then
        pcall(function() leftClone:PivotTo(originalLeft:GetPivot()) end)
    end
    if originalRight and originalRight:IsA("Model") then
        pcall(function() rightClone:PivotTo(originalRight:GetPivot()) end)
    end

    local leftHandle = findHandle(leftClone)
    local rightHandle = findHandle(rightClone)
    if not leftHandle or not rightHandle then
        safeDestroy(leftClone)
        safeDestroy(rightClone)
        log("Glove model Handle / PrimaryPart missing.", "ERROR")
        return false
    end

    local originalLeftPart = leftMotor.Part1
    local originalRightPart = rightMotor.Part1
    local leftHidden = originalLeft and setModelLocalTransparency(originalLeft, 1) or nil
    local rightHidden = originalRight and setModelLocalTransparency(originalRight, 1) or nil

    leftClone.Parent = base
    rightClone.Parent = base

    local leftOk = pcall(function() leftMotor.Part1 = leftHandle end)
    local rightOk = pcall(function() rightMotor.Part1 = rightHandle end)

    if not leftOk or not rightOk then
        pcall(function() leftMotor.Part1 = originalLeftPart end)
        pcall(function() rightMotor.Part1 = originalRightPart end)
        restoreLocalTransparency(leftHidden)
        restoreLocalTransparency(rightHidden)
        safeDestroy(leftClone)
        safeDestroy(rightClone)
        log("Glove Motor6D replacement failed.", "ERROR")
        return false
    end

    State.GloveRuntime = {
        Base = base,
        ConfigKey = key,
        LeftMotor = leftMotor,
        RightMotor = rightMotor,
        OriginalLeftPart = originalLeftPart,
        OriginalRightPart = originalRightPart,
        LeftClone = leftClone,
        RightClone = rightClone,
        LeftBaseScale = leftBaseScale,
        RightBaseScale = rightBaseScale,
        LeftHiddenValues = leftHidden,
        RightHiddenValues = rightHidden,
    }

    log(string.format("Gloves applied: %s / %s / %s | Scale %.2fx",
        tostring(config.Family), tostring(config.Skin), tostring(config.Variant), CONFIG.GLOVE_SCALE), "SUCCESS")
    return true
end

--============================================================
-- 18. ACTIVE LOADOUT REFRESH
--============================================================

local function refreshWeaponVisual()
    local base = State.BaseViewmodel
    if not base then
        detachVisual()
        return
    end

    local activeModel, catalogWeapon, activeType = findActiveWeapon(base)
    if not activeModel or not activeType then
        if State.Overlay then detachVisual() end
        return
    end

    local config
    local weapon
    local isSelectedKnife = activeType == "Knife"

    if isSelectedKnife then
        config = getKnifeConfig()
        if config and config.Weapon then weapon = State.Catalog[config.Weapon] end
    else
        weapon = catalogWeapon
        config = getWeaponConfig(activeModel.Name)
    end

    if not State.Enabled or not config or not weapon then
        if State.Overlay then detachVisual() end
        return
    end

    local skin = findSkin(weapon, config.Skin)
    local variant = findVariant(skin, config.Variant)
    if not skin or not variant then
        if State.Overlay then detachVisual() end
        return
    end

    local handle = findHandle(activeModel)
    if not handle then
        if State.Overlay then detachVisual() end
        return
    end

    local wantedKey = table.concat({weapon.Name, skin.Name, tostring(variant.Number)}, "|")
    if State.OriginalModel == activeModel and State.Overlay and State.Overlay.Parent == activeModel
        and State.RootJoint and State.RootJoint.Parent and State.BoundConfigKey == wantedKey then
        return
    end

    if State.Overlay or State.OriginalModel then detachVisual() end
    attachVisual(activeModel, base, handle, weapon, skin, variant, isSelectedKnife)
end

local function refreshGloveVisual()
    if not State.BaseViewmodel or not State.Enabled then
        detachGloveVisual()
        return
    end
    local config = getGloveConfig()
    if not config then
        detachGloveVisual()
        return
    end
    applyGloveVisual(State.BaseViewmodel, config)
end

local function refreshAll()
    if not State.Running then return end

    local base = getBaseViewmodel()
    if base ~= State.BaseViewmodel then
        detachVisual()
        detachGloveVisual()
        for _, connection in ipairs(State.BaseConnections) do safeDisconnect(connection) end
        table.clear(State.BaseConnections)
        State.BaseViewmodel = base

        if base then
            table.insert(State.BaseConnections, base.ChildAdded:Connect(function(object)
                if object:IsA("Model") then task.defer(refreshAll) end
            end))
            table.insert(State.BaseConnections, base.ChildRemoved:Connect(function(object)
                if State.OriginalModel == object then detachVisual() end
                task.defer(refreshAll)
            end))
        end
    end

    if not base then return end
    refreshWeaponVisual()
    refreshGloveVisual()
end

--============================================================
-- 19. APPLY / RESTORE / SAVE
--============================================================

local function applySelectedSkin()
    local weapon = State.SelectedWeapon
    local skin = State.SelectedSkin

    if not weapon then
        log("Select a weapon / glove family first.", "WARN")
        return
    end
    if not skin then
        log("Select a skin first.", "WARN")
        return
    end

    local variant = skin.Variants[State.VariantIndex]
    if not variant then
        log("Selected pattern unavailable.", "WARN")
        return
    end

    if isGlove(weapon) then
        SessionLoadout.Gloves = {
            Family = weapon.Name,
            Skin = skin.Name,
            Variant = variant.Number,
        }
        log("Gloves saved: " .. weapon.Name .. " / " .. skin.Name, "SUCCESS")
    elseif isKnife(weapon) then
        SessionLoadout.Knife = {
            Weapon = weapon.Name,
            Category = "Knives",
            Skin = skin.Name,
            Variant = variant.Number,
        }
        log("Knife saved: " .. weapon.Name .. " / " .. skin.Name, "SUCCESS")
    else
        -- Crucial fix: one independent record per weapon name.
        -- Saving Glock18 never overwrites the AK47 record.
        SessionLoadout.Weapons[weapon.Name] = {
            Weapon = weapon.Name,
            Category = weapon.Category,
            Skin = skin.Name,
            Variant = variant.Number,
        }
        log("Weapon saved independently: " .. weapon.Name .. " / " .. skin.Name, "SUCCESS")
    end

    State.Enabled = true
    if State.EnableToggle then State.EnableToggle.SetSilent(true) end
    setStatus("LOADOUT SAVED | " .. weapon.Name .. " | " .. skin.Name)
    refreshAll()
end

local function restoreEverything()
    State.Enabled = false
    if State.EnableToggle then State.EnableToggle.SetSilent(false) end
    detachVisual()
    detachGloveVisual()
    setStatus("ORIGINAL VIEWMODEL RESTORED | SAVED LOADOUT KEPT")
    log("Visuals disabled. Saved weapon / knife / glove records were kept.", "SUCCESS")
end

local function clearSelectedLoadout()
    local weapon = State.SelectedWeapon
    if not weapon then return end

    if isGlove(weapon) then
        SessionLoadout.Gloves = nil
        detachGloveVisual()
    elseif isKnife(weapon) then
        SessionLoadout.Knife = nil
        detachVisual()
    else
        SessionLoadout.Weapons[weapon.Name] = nil
        if State.BoundWeapon == weapon.Name then detachVisual() end
    end

    State.Enabled = countSavedLoadouts() > 0
    if State.EnableToggle then State.EnableToggle.SetSilent(State.Enabled) end
    setStatus("SAVED ENTRY CLEARED: " .. weapon.Name)
    log("Loadout entry cleared: " .. weapon.Name, "INFO")
    refreshAll()
end

--============================================================
-- 20. ANIMATION TEST HELPERS
--============================================================

local function stopCustomAnimations()
    for _, trackObject in ipairs(State.AnimationTracks) do
        pcall(function() trackObject:Stop(0.08) end)
        pcall(function() trackObject:Destroy() end)
    end
    table.clear(State.AnimationTracks)
end

local function getSelectedAnimation(animationName, weaponName)
    if not EquipmentAnimations or not weaponName then return nil end
    local weaponFolder = EquipmentAnimations:FindFirstChild(weaponName)
    if not weaponFolder then return nil end
    local viewmodelFolder = weaponFolder:FindFirstChild("Viewmodel")
        or (weaponFolder:FindFirstChild("Default") and weaponFolder.Default:FindFirstChild("Viewmodel"))
    if not viewmodelFolder then return nil end
    local animation = viewmodelFolder:FindFirstChild(animationName)
    return animation and animation:IsA("Animation") and animation or nil
end

local function playSelectedAnimation(animationName)
    local base = State.BaseViewmodel or getBaseViewmodel()
    if not base then log("BaseViewmodel unavailable.", "WARN") return false end

    local activeModel, _, activeType = findActiveWeapon(base)
    if not activeModel then log("No active weapon model.", "WARN") return false end

    local animation = getSelectedAnimation(animationName, activeModel.Name)
    if not animation then
        log("Animation unavailable: " .. animationName, "WARN")
        return false
    end

    local controller = base:FindFirstChildOfClass("AnimationController")
        or findDescendant(base, "AnimationController", "AnimationController")
    if not controller then log("AnimationController unavailable.", "ERROR") return false end

    local animator = controller:FindFirstChildOfClass("Animator")
    if not animator then
        local ok, created = pcall(function()
            local item = Instance.new("Animator")
            item.Parent = controller
            return item
        end)
        if ok then animator = created end
    end
    if not animator then log("Animator unavailable.", "ERROR") return false end

    stopCustomAnimations()
    local ok, trackObject = pcall(function() return animator:LoadAnimation(animation) end)
    if not ok or not trackObject then
        log("Animation load failed: " .. tostring(trackObject), "ERROR")
        return false
    end

    pcall(function() trackObject.Priority = Enum.AnimationPriority.Action end)
    local played, err = pcall(function() trackObject:Play(0.10, 1, 1) end)
    if not played then
        safeDestroy(trackObject)
        log("Animation play failed: " .. tostring(err), "ERROR")
        return false
    end

    table.insert(State.AnimationTracks, trackObject)
    log("Animation playing: " .. animationName .. " | " .. activeModel.Name, "SUCCESS")
    return true
end

local function playSwing()
    State.SwingIndex += 1
    if State.SwingIndex > 2 then State.SwingIndex = 1 end
    local name = "LClick" .. State.SwingIndex
    if not playSelectedAnimation(name) and State.SwingIndex == 2 then
        State.SwingIndex = 1
        playSelectedAnimation("LClick1")
    end
end

--============================================================
-- 21. UI COLORS / HELPERS
--============================================================

local COLORS = {
    Background = Color3.fromRGB(13, 14, 20),
    Sidebar = Color3.fromRGB(17, 19, 27),
    Panel = Color3.fromRGB(23, 26, 36),
    Panel2 = Color3.fromRGB(29, 33, 45),
    Border = Color3.fromRGB(48, 53, 70),
    Input = Color3.fromRGB(30, 34, 47),
    Accent = Color3.fromRGB(137, 91, 255),
    AccentLight = Color3.fromRGB(180, 148, 255),
    Green = Color3.fromRGB(47, 150, 106),
    Blue = Color3.fromRGB(58, 105, 174),
    Red = Color3.fromRGB(164, 64, 75),
    Text = Color3.fromRGB(236, 238, 248),
    Muted = Color3.fromRGB(143, 151, 171),
}

local function make(className, properties, parent)
    local object = Instance.new(className)
    for property, value in pairs(properties or {}) do
        pcall(function() object[property] = value end)
    end
    object.Parent = parent
    return object
end

local function round(object, radius)
    make("UICorner", {CornerRadius = UDim.new(0, radius or 7)}, object)
end

local function outline(object, color)
    make("UIStroke", {Color = color or COLORS.Border, Thickness = 1}, object)
end

local function addLabel(parent, text, position, size, textSize, color, font)
    return make("TextLabel", {
        Position = position,
        Size = size,
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = color or COLORS.Text,
        TextSize = textSize or 10,
        Font = font or Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Center,
        TextWrapped = false,
    }, parent)
end

local function addButton(parent, text, position, size, callback, color)
    local object = make("TextButton", {
        Position = position,
        Size = size,
        BackgroundColor3 = color or COLORS.Panel2,
        BorderSizePixel = 0,
        AutoButtonColor = true,
        Text = text,
        TextColor3 = COLORS.Text,
        TextSize = 10,
        Font = Enum.Font.GothamBold,
    }, parent)
    round(object, 7)
    track(object.MouseButton1Click:Connect(function()
        if not callback then return end
        local ok, err = pcall(callback)
        if not ok then log("Button error: " .. tostring(err), "ERROR") end
    end))
    return object
end

local function addPanel(parent, position, size)
    local panel = make("Frame", {
        Position = position,
        Size = size,
        BackgroundColor3 = COLORS.Panel,
        BorderSizePixel = 0,
    }, parent)
    round(panel, 9)
    outline(panel)
    return panel
end

local function clearDynamic(scroll)
    for _, object in ipairs(scroll:GetChildren()) do
        if object:IsA("GuiObject") and not object:IsA("UIListLayout")
            and not object:IsA("UIPadding") and not object:IsA("UIGridLayout") then
            object:Destroy()
        end
    end
end

local function getGuiParent()
    if type(gethui) == "function" then
        local ok, guiRoot = pcall(gethui)
        if ok and typeof(guiRoot) == "Instance" then return guiRoot end
    end
    return Player:WaitForChild("PlayerGui")
end

--============================================================
-- 22. DRILLHOOK SKINCHANGER TAB / 3D PREVIEW
--============================================================

local function getSkinchangerWeaponEntries(categoryName)
    local list = {}
    if categoryName == "All" then
        for _, weapon in ipairs(State.AllWeapons) do
            table.insert(list, weapon)
        end
        for _, glove in ipairs(State.Categories.Gloves or {}) do
            table.insert(list, glove)
        end
        table.sort(list, function(a, b)
            return a.Name:lower() < b.Name:lower()
        end)
        return list
    end
    return State.Categories[categoryName] or {}
end

local function getSkinchangerCategoryOptions()
    local options = {"All"}
    for _, categoryName in ipairs(CONFIG.CATEGORY_ORDER) do
        local list = State.Categories[categoryName]
        if list and #list > 0 then
            table.insert(options, categoryName)
        end
    end
    return options
end

local function getTunedKnifeName()
    if State.SelectedWeapon and isKnife(State.SelectedWeapon) then
        return State.SelectedWeapon.Name
    end
    return State.SelectedKnifeTune or "Bayonet"
end

local function updateKnifeOffsetRuntime(knifeName)
    knifeName = knifeName or getTunedKnifeName()
    if State.RootJoint and State.BaseC0 and State.BoundWeapon == knifeName then
        pcall(function()
            State.RootJoint.C0 = State.BaseC0 * getKnifeOffsetCFrame(knifeName)
        end)
    end
end

local skinCategorySection = CreateSection(TabColumns.SkinchangerL, "Skin Catalog")

local searchBox = Instance.new("TextBox", skinCategorySection)
searchBox.Size = UDim2.new(1, 0, 0, 32)
searchBox.BackgroundColor3 = Colors.Row
searchBox.BorderSizePixel = 0
searchBox.ClearTextOnFocus = false
searchBox.PlaceholderText = "Search weapon / glove family..."
searchBox.PlaceholderColor3 = Colors.TextDim
searchBox.Text = ""
searchBox.TextColor3 = Colors.Text
searchBox.Font = Enum.Font.Gotham
searchBox.TextSize = 11
searchBox.TextXAlignment = Enum.TextXAlignment.Left
Instance.new("UICorner", searchBox).CornerRadius = UDim.new(0, 7)
local searchStroke = Instance.new("UIStroke", searchBox)
searchStroke.Color = Colors.Border
searchStroke.Thickness = 1
local searchPadding = Instance.new("UIPadding", searchBox)
searchPadding.PaddingLeft = UDim.new(0, 10)
searchPadding.PaddingRight = UDim.new(0, 8)
State.SearchBox = searchBox

local categoryDropdown
local weaponDropdown
local skinDropdown
local variantDropdown
local refreshPreview
local refreshDetails
local refreshWeaponOptions
local refreshSkinOptions
local refreshVariantOptions
local updateOffsetControls
local offsetControls = {}

local function getFilteredSkinchangerEntries()
    local entries = getSkinchangerWeaponEntries(State.Category or "All")
    local query = string.lower(searchBox.Text or "")
    if query == "" then return entries end

    local filtered = {}
    for _, entry in ipairs(entries) do
        if entry.Name:lower():find(query, 1, true) then
            table.insert(filtered, entry)
        end
    end
    return filtered
end

local function findEntryByName(entries, name)
    for _, entry in ipairs(entries) do
        if entry.Name == name then return entry end
    end
    return nil
end

local selectedInfoSection = CreateSection(TabColumns.SkinchangerL, "Selected Item")
State.SelectedInfo = Instance.new("TextLabel", selectedInfoSection)
State.SelectedInfo.Size = UDim2.new(1, 0, 0, 116)
State.SelectedInfo.BackgroundColor3 = Colors.Row
State.SelectedInfo.BorderSizePixel = 0
State.SelectedInfo.Text = "Choose a category, weapon and skin."
State.SelectedInfo.TextColor3 = Colors.TextDim
State.SelectedInfo.Font = Enum.Font.Code
State.SelectedInfo.TextSize = 10
State.SelectedInfo.TextXAlignment = Enum.TextXAlignment.Left
State.SelectedInfo.TextYAlignment = Enum.TextYAlignment.Top
State.SelectedInfo.TextWrapped = true
Instance.new("UICorner", State.SelectedInfo).CornerRadius = UDim.new(0, 7)
local selectedInfoPadding = Instance.new("UIPadding", State.SelectedInfo)
selectedInfoPadding.PaddingTop = UDim.new(0, 9)
selectedInfoPadding.PaddingBottom = UDim.new(0, 7)
selectedInfoPadding.PaddingLeft = UDim.new(0, 10)
selectedInfoPadding.PaddingRight = UDim.new(0, 8)

State.PatternLabel = Instance.new("TextLabel", selectedInfoSection)
State.PatternLabel.Size = UDim2.new(1, 0, 0, 22)
State.PatternLabel.BackgroundTransparency = 1
State.PatternLabel.Text = "PATTERN: —"
State.PatternLabel.TextColor3 = Colors.AccentLight
State.PatternLabel.Font = Enum.Font.GothamBold
State.PatternLabel.TextSize = 11
State.PatternLabel.TextXAlignment = Enum.TextXAlignment.Left

local previewSection = CreateSection(TabColumns.SkinchangerR, "3D Skin Preview")
local previewViewport = Instance.new("ViewportFrame", previewSection)
previewViewport.Name = "USL_SkinViewport"
previewViewport.Size = UDim2.new(1, 0, 0, 248)
previewViewport.BackgroundColor3 = Colors.Row
previewViewport.BorderSizePixel = 0
previewViewport.Ambient = Color3.fromRGB(190, 195, 210)
previewViewport.LightColor = Color3.fromRGB(255, 255, 255)
previewViewport.LightDirection = Vector3.new(-1, -1, -1)
Instance.new("UICorner", previewViewport).CornerRadius = UDim.new(0, 9)
local previewStroke = Instance.new("UIStroke", previewViewport)
previewStroke.Color = Colors.Border
previewStroke.Thickness = 1

local previewCamera = Instance.new("Camera")
previewCamera.FieldOfView = 36
previewCamera.Parent = previewViewport
previewViewport.CurrentCamera = previewCamera

local previewWorld = Instance.new("WorldModel")
previewWorld.Name = "USL_PreviewWorld"
previewWorld.Parent = previewViewport

State.PreviewLabel = Instance.new("TextLabel", previewSection)
State.PreviewLabel.Size = UDim2.new(1, 0, 0, 30)
State.PreviewLabel.BackgroundTransparency = 1
State.PreviewLabel.Text = "Select a skin to preview its model."
State.PreviewLabel.TextColor3 = Colors.TextDim
State.PreviewLabel.Font = Enum.Font.Gotham
State.PreviewLabel.TextSize = 10
State.PreviewLabel.TextWrapped = true
State.PreviewLabel.TextXAlignment = Enum.TextXAlignment.Left

local function clearPreviewWorld()
    for _, item in ipairs(previewWorld:GetChildren()) do
        safeDestroy(item)
    end
end

local function preparePreviewClone(model)
    for _, object in ipairs(model:GetDescendants()) do
        if object:IsA("Script") or object:IsA("LocalScript") or object:IsA("ModuleScript")
            or object:IsA("Sound") or object:IsA("ParticleEmitter") or object:IsA("Beam")
            or object:IsA("Trail") or object:IsA("PointLight") or object:IsA("SpotLight")
            or object:IsA("SurfaceLight") or object:IsA("Smoke") or object:IsA("Fire")
            or object:IsA("Sparkles") then
            safeDestroy(object)
        elseif object:IsA("BasePart") then
            object.Anchored = true
            object.CanCollide = false
            object.CanTouch = false
            object.CanQuery = false
            object.Massless = true
            object.LocalTransparencyModifier = 0
            object.CastShadow = false
        end
    end
end

local function centerPreviewModel(model, targetX)
    local boxCFrame = model:GetBoundingBox()
    model:PivotTo(
        CFrame.new(targetX or 0, 0, 0)
        * CFrame.new(-boxCFrame.Position)
        * model:GetPivot()
    )
end

local function framePreviewModel(rootModel)
    local ok, boxCFrame, boxSize = pcall(function()
        local cf, size = rootModel:GetBoundingBox()
        return cf, size
    end)
    if not ok or not boxSize then
        previewCamera.CFrame = CFrame.lookAt(Vector3.new(2, 1.5, 3), Vector3.zero)
        return
    end

    rootModel:PivotTo(CFrame.new(-boxCFrame.Position) * rootModel:GetPivot())
    local largestDimension = math.max(boxSize.X, boxSize.Y, boxSize.Z, 0.35)
    local halfFov = math.rad(previewCamera.FieldOfView * 0.5)
    local distance = (largestDimension * 0.62) / math.max(math.tan(halfFov), 0.1)
    local cameraPosition = Vector3.new(distance * 0.82, distance * 0.48, distance * 1.35)
    previewCamera.CFrame = CFrame.lookAt(cameraPosition, Vector3.zero)
end

refreshPreview = function()
    clearPreviewWorld()

    local weapon = State.SelectedWeapon
    local skin = State.SelectedSkin
    local variant = skin and skin.Variants[State.VariantIndex]

    if not weapon or not skin or not variant then
        State.PreviewLabel.Text = "No preview available. Select a valid item and pattern."
        return
    end

    local previewRoot = Instance.new("Model")
    previewRoot.Name = "USL_PreviewRoot"
    previewRoot.Parent = previewWorld

    if isGlove(weapon) then
        local glovePair = getGloveEntry({
            Family = weapon.Name,
            Skin = skin.Name,
            Variant = variant.Number,
        })

        if not glovePair or not glovePair.Left or not glovePair.Right then
            safeDestroy(previewRoot)
            State.PreviewLabel.Text = "Glove preview unavailable for this family / skin."
            return
        end

        local leftClone = glovePair.Left:Clone()
        local rightClone = glovePair.Right:Clone()
        leftClone.Name = "PreviewLeftGlove"
        rightClone.Name = "PreviewRightGlove"
        preparePreviewClone(leftClone)
        preparePreviewClone(rightClone)
        leftClone.Parent = previewRoot
        rightClone.Parent = previewRoot

        pcall(function()
            leftClone:ScaleTo(leftClone:GetScale() * CONFIG.GLOVE_SCALE)
            rightClone:ScaleTo(rightClone:GetScale() * CONFIG.GLOVE_SCALE)
        end)

        centerPreviewModel(leftClone, -0.32)
        centerPreviewModel(rightClone, 0.32)
        framePreviewModel(previewRoot)
        State.PreviewLabel.Text = string.format(
            "%s  /  %s  /  pattern %s  ·  glove scale %.2fx",
            weapon.Name, skin.Name, tostring(variant.Name), CONFIG.GLOVE_SCALE
        )
        return
    end

    local sourceModel = resolveModelSource(weapon, skin)
    if not sourceModel then
        safeDestroy(previewRoot)
        State.PreviewLabel.Text = "Model geometry not found for this weapon."
        return
    end

    local cloneOk, modelClone = pcall(function()
        return sourceModel:Clone()
    end)
    if not cloneOk or not modelClone then
        safeDestroy(previewRoot)
        State.PreviewLabel.Text = "The selected model could not be cloned for preview."
        return
    end

    modelClone.Name = "Preview_" .. weapon.Name
    applySkinSurfaces(modelClone, variant)
    preparePreviewClone(modelClone)
    modelClone.Parent = previewRoot
    centerPreviewModel(modelClone, 0)
    framePreviewModel(previewRoot)

    State.PreviewLabel.Text = string.format(
        "%s  /  %s  /  pattern %s  ·  %s",
        weapon.Name,
        skin.Name,
        tostring(variant.Name),
        isKnife(weapon) and "knife model" or "weapon model"
    )
end

refreshDetails = function()
    local weapon = State.SelectedWeapon
    local skin = State.SelectedSkin
    if not weapon then
        State.SelectedInfo.Text = "No weapon or glove family selected."
        State.PatternLabel.Text = "PATTERN: —"
        refreshPreview()
        return
    end
    if not skin then
        State.SelectedInfo.Text = "ITEM: " .. weapon.Name .. "\nNo skin found for this item."
        State.PatternLabel.Text = "PATTERN: —"
        refreshPreview()
        return
    end

    local variant = skin.Variants[State.VariantIndex]
    local variantName = variant and variant.Name or "—"
    if isGlove(weapon) then
        State.SelectedInfo.Text = string.format(
            "FAMILY: %s\nCATEGORY: GLOVES\nSKIN: %s\nVARIANT: %s\nVARIANTS: %d\nLIVE SCALE: %.2fx\nMODE: LEFT / RIGHT GLOVE MOTOR6D",
            weapon.Name, skin.Name, tostring(variantName), skin.VariantCount, CONFIG.GLOVE_SCALE
        )
    else
        local geometry = resolveModelSource(weapon, skin)
        local geometryName = geometry and geometry.Parent and geometry.Parent.Name or "NOT FOUND"
        State.SelectedInfo.Text = string.format(
            "WEAPON: %s\nCATEGORY: %s\nSKIN: %s\nPATTERN: %s\nVARIANTS: %d\nSURFACES: %d\nGEOMETRY: %s\nMODE: %s",
            weapon.Name,
            weapon.Category,
            skin.Name,
            tostring(variantName),
            skin.VariantCount,
            variant and variant.SurfaceCount or 0,
            geometryName,
            isKnife(weapon) and "CTKNIFE / TKNIFE REPLACEMENT" or "PER-WEAPON MODEL REPLACEMENT"
        )
    end

    State.PatternLabel.Text = string.format(
        "PATTERN %d / %d  ·  ID %s",
        State.VariantIndex,
        #skin.Variants,
        tostring(variant and variant.Number or "—")
    )
    refreshPreview()
end

local function getSkinchangerSkinOptions(weapon)
    local options = {}
    for _, skin in ipairs((weapon and weapon.Skins) or {}) do
        table.insert(options, skin.Name)
    end
    if #options == 0 then options = {"No skins"} end
    return options
end

local function getSkinchangerVariantIndex(skin, preferredVariant)
    if not skin then return 1 end
    local wanted = tonumber(preferredVariant)
    if wanted then
        for index, variant in ipairs(skin.Variants) do
            if variant.Number == wanted then return index end
        end
    end
    return 1
end

refreshVariantOptions = function(preferredVariant)
    local skin = State.SelectedSkin
    local options = {}
    for _, variant in ipairs((skin and skin.Variants) or {}) do
        table.insert(options, tostring(variant.Name))
    end
    if #options == 0 then options = {"—"} end

    local index = getSkinchangerVariantIndex(skin, preferredVariant)
    State.VariantIndex = index
    if variantDropdown then
        variantDropdown.Update(options, index)
    end
    refreshDetails()
end

refreshSkinOptions = function(preferredSkin, preferredVariant)
    local weapon = State.SelectedWeapon
    local options = getSkinchangerSkinOptions(weapon)
    local selectedIndex = 1

    if weapon and #weapon.Skins > 0 then
        local wantedName = preferredSkin or (State.SelectedSkin and State.SelectedSkin.Name)
        for index, skin in ipairs(weapon.Skins) do
            if skin.Name == wantedName then
                selectedIndex = index
                break
            end
        end
        State.SelectedSkin = weapon.Skins[selectedIndex]
    else
        State.SelectedSkin = nil
    end

    if skinDropdown then
        skinDropdown.Update(options, selectedIndex)
    end
    refreshVariantOptions(preferredVariant)
end

refreshWeaponOptions = function(preferredName, preferredSkin, preferredVariant)
    local entries = getFilteredSkinchangerEntries()
    local names = {}
    for _, entry in ipairs(entries) do
        table.insert(names, entry.Name)
    end
    if #names == 0 then names = {"No matching items"} end

    local wantedName = preferredName or (State.SelectedWeapon and State.SelectedWeapon.Name)
    local selectedIndex = 1
    local selectedEntry

    if #entries > 0 then
        for index, entry in ipairs(entries) do
            if entry.Name == wantedName then
                selectedIndex = index
                selectedEntry = entry
                break
            end
        end
        if not selectedEntry then selectedEntry = entries[1] end
        for index, entry in ipairs(entries) do
            if entry == selectedEntry then selectedIndex = index break end
        end
    end

    if weaponDropdown then
        weaponDropdown.Update(names, selectedIndex)
    end
    State.SelectedWeapon = selectedEntry

    if selectedEntry and isKnife(selectedEntry) then
        State.SelectedKnifeTune = selectedEntry.Name
    end

    refreshSkinOptions(preferredSkin, preferredVariant)
    if updateOffsetControls then updateOffsetControls() end
end

categoryDropdown = CreateDropdown(
    skinCategorySection,
    "Category",
    getSkinchangerCategoryOptions(),
    1,
    function(value)
        State.Category = value
        refreshWeaponOptions(nil, nil, nil)
    end
)

weaponDropdown = CreateDropdown(
    skinCategorySection,
    "Weapon / Glove Family",
    {"No matching items"},
    1,
    function(value)
        local entry = findEntryByName(getFilteredSkinchangerEntries(), value)
        if not entry then return end
        State.SelectedWeapon = entry
        if isKnife(entry) then State.SelectedKnifeTune = entry.Name end
        refreshSkinOptions(nil, nil)
        if updateOffsetControls then updateOffsetControls() end
    end
)

skinDropdown = CreateDropdown(
    skinCategorySection,
    "Skin",
    {"No skins"},
    1,
    function(value)
        local weapon = State.SelectedWeapon
        if not weapon then return end
        local skin = findSkin(weapon, value)
        if not skin then return end
        State.SelectedSkin = skin
        refreshVariantOptions(1)
    end
)

variantDropdown = CreateDropdown(
    skinCategorySection,
    "Pattern / Variant",
    {"—"},
    1,
    function(value, index)
        State.VariantIndex = tonumber(index) or 1
        refreshDetails()
    end
)

local initialWeaponName
local initialSkinName
local initialVariant
for _, entry in ipairs(getSkinchangerWeaponEntries("All")) do
    local saved
    if isGlove(entry) then
        saved = SessionLoadout.Gloves
    elseif isKnife(entry) then
        saved = SessionLoadout.Knife
    else
        saved = SessionLoadout.Weapons[entry.Name]
    end
    if saved then
        initialWeaponName = entry.Name
        initialSkinName = saved.Skin
        initialVariant = saved.Variant
        break
    end
end

refreshWeaponOptions(initialWeaponName, initialSkinName, initialVariant)
track(searchBox:GetPropertyChangedSignal("Text"):Connect(function()
    refreshWeaponOptions(nil, nil, nil)
end))

local loadoutSection = CreateSection(TabColumns.SkinchangerL, "Loadout Controls")
State.EnableToggle = CreateToggle(
    loadoutSection,
    "Enable Skinchanger",
    "Apply all saved weapon, knife and glove visuals.",
    State.Enabled,
    function(value)
        State.Enabled = value
        refreshAll()
        setStatus(value and "SKINCHANGER ENABLED" or "SKINCHANGER DISABLED")
    end
)

CreateButton(loadoutSection, "APPLY / SAVE SELECTED SKIN", Colors.Accent, function()
    applySelectedSkin()
    refreshDetails()
end)

CreateButton(loadoutSection, "RESTORE ORIGINAL  (KEEP SAVED LOADOUTS)", Colors.Row, function()
    restoreEverything()
end)

CreateButton(loadoutSection, "CLEAR SELECTED LOADOUT", Colors.Danger, function()
    clearSelectedLoadout()
    refreshDetails()
end)

CreateButton(loadoutSection, "INSPECT", Colors.Row, function()
    playSelectedAnimation("Inspect")
end)

CreateButton(loadoutSection, "SWING / LCLICK", Colors.Row, function()
    playSwing()
end)

CreateButton(loadoutSection, "RE-SCAN SKIN CATALOG", Colors.Row, function()
    if scanCatalog() then
        categoryDropdown.Update(getSkinchangerCategoryOptions(), 1)
        State.Category = "All"
        refreshWeaponOptions(nil, nil, nil)
        State.StatisticsLabel.Text = string.format(
            "%d weapons  ·  %d skins  ·  %d patterns  ·  %d glove families",
            State.Statistics.Weapons,
            State.Statistics.Skins,
            State.Statistics.Variants,
            State.Statistics.GloveFamilies
        )
        log("Skin catalog rescanned.", "SUCCESS")
    end
end)

local offsetSection = CreateSection(TabColumns.SkinchangerR, "Knife Position / Rotation")
local offsetDescription = Instance.new("TextLabel", offsetSection)
offsetDescription.Size = UDim2.new(1, 0, 0, 28)
offsetDescription.BackgroundTransparency = 1
offsetDescription.Text = "Offsets are per knife. Select a knife above to edit its profile."
offsetDescription.TextColor3 = Colors.TextDim
offsetDescription.Font = Enum.Font.Gotham
offsetDescription.TextSize = 10
offsetDescription.TextWrapped = true
offsetDescription.TextXAlignment = Enum.TextXAlignment.Left

local initialOffsetProfile = KnifeOffsets[State.SelectedKnifeTune or "Bayonet"] or KnifeOffsets.Bayonet
local function addKnifeOffsetSlider(axis, title, minValue, maxValue, decimals, rotation)
    local profile = KnifeOffsets[State.SelectedKnifeTune or "Bayonet"]
    local slider = CreateSlider(
        offsetSection,
        title,
        rotation and "Degrees" or "Viewmodel studs",
        minValue,
        maxValue,
        tonumber(profile[axis]) or 0,
        function(value)
            local knifeName = getTunedKnifeName()
            KnifeOffsets[knifeName] = KnifeOffsets[knifeName] or {
                X = 0, Y = 0, Z = 0, RX = 0, RY = 0, RZ = 0,
            }
            KnifeOffsets[knifeName][axis] = value
            ENV.__USL_KNIFE_OFFSETS = KnifeOffsets
            updateKnifeOffsetRuntime(knifeName)
            if State.PreviewLabel and State.SelectedWeapon and isKnife(State.SelectedWeapon) then
                refreshPreview()
            end
        end,
        false,
        decimals
    )
    offsetControls[axis] = slider
end

addKnifeOffsetSlider("X", "Position X", -0.5, 0.5, 3, false)
addKnifeOffsetSlider("Y", "Position Y", -0.5, 0.5, 3, false)
addKnifeOffsetSlider("Z", "Position Z", -0.5, 0.5, 3, false)
addKnifeOffsetSlider("RX", "Rotation X", -180, 180, 1, true)
addKnifeOffsetSlider("RY", "Rotation Y", -180, 180, 1, true)
addKnifeOffsetSlider("RZ", "Rotation Z", -180, 180, 1, true)

updateOffsetControls = function()
    local profile = KnifeOffsets[getTunedKnifeName()] or KnifeOffsets.Bayonet
    for axis, control in pairs(offsetControls) do
        if control and tonumber(profile[axis]) then
            control.Set(profile[axis])
        end
    end
end
updateOffsetControls()

local gloveInfoSection = CreateSection(TabColumns.SkinchangerR, "Glove Configuration")
local gloveInfo = Instance.new("TextLabel", gloveInfoSection)
gloveInfo.Size = UDim2.new(1, 0, 0, 54)
gloveInfo.BackgroundTransparency = 1
gloveInfo.Text = string.format(
    "Live glove model scale: %.2fx\nChoose a family under the Gloves category, select a skin and press APPLY / SAVE.",
    CONFIG.GLOVE_SCALE
)
gloveInfo.TextColor3 = Colors.TextDim
gloveInfo.Font = Enum.Font.Gotham
gloveInfo.TextSize = 10
gloveInfo.TextWrapped = true
gloveInfo.TextXAlignment = Enum.TextXAlignment.Left

local statusSection = CreateSection(TabColumns.SkinchangerR, "Skinchanger Status")
State.StatusLabel = Instance.new("TextLabel", statusSection)
State.StatusLabel.Size = UDim2.new(1, 0, 0, 22)
State.StatusLabel.BackgroundTransparency = 1
State.StatusLabel.Text = "● INITIALIZING"
State.StatusLabel.TextColor3 = Colors.Success
State.StatusLabel.Font = Enum.Font.GothamBold
State.StatusLabel.TextSize = 11
State.StatusLabel.TextXAlignment = Enum.TextXAlignment.Left

State.StatisticsLabel = Instance.new("TextLabel", statusSection)
State.StatisticsLabel.Size = UDim2.new(1, 0, 0, 34)
State.StatisticsLabel.BackgroundTransparency = 1
State.StatisticsLabel.TextColor3 = Colors.AccentLight
State.StatisticsLabel.Font = Enum.Font.Gotham
State.StatisticsLabel.TextSize = 10
State.StatisticsLabel.TextWrapped = true
State.StatisticsLabel.TextXAlignment = Enum.TextXAlignment.Left

State.DebugLabel = Instance.new("TextLabel", statusSection)
State.DebugLabel.Size = UDim2.new(1, 0, 0, 94)
State.DebugLabel.BackgroundColor3 = Colors.Row
State.DebugLabel.BorderSizePixel = 0
State.DebugLabel.Text = ""
State.DebugLabel.TextColor3 = Colors.TextDim
State.DebugLabel.Font = Enum.Font.Code
State.DebugLabel.TextSize = 9
State.DebugLabel.TextWrapped = true
State.DebugLabel.TextXAlignment = Enum.TextXAlignment.Left
State.DebugLabel.TextYAlignment = Enum.TextYAlignment.Top
Instance.new("UICorner", State.DebugLabel).CornerRadius = UDim.new(0, 7)
local debugPadding = Instance.new("UIPadding", State.DebugLabel)
debugPadding.PaddingTop = UDim.new(0, 7)
debugPadding.PaddingLeft = UDim.new(0, 8)
debugPadding.PaddingRight = UDim.new(0, 6)

State.StatisticsLabel.Text = string.format(
    "%d weapons  ·  %d skins  ·  %d patterns  ·  %d glove families",
    State.Statistics.Weapons,
    State.Statistics.Skins,
    State.Statistics.Variants,
    State.Statistics.GloveFamilies
)

-- Restore the saved loadout state without opening a second GUI.
State.Enabled = countSavedLoadouts() > 0
State.EnableToggle.SetSilent(State.Enabled)
refreshAll()
refreshDetails()

--============================================================
-- 23. USL CLEANUP / DRILLHOOK LIFECYCLE
--============================================================

local function cleanup()
    if not State.Running then return end
    State.Running = false
    State.Enabled = false

    if State.MonitorConnection then
        safeDisconnect(State.MonitorConnection)
        State.MonitorConnection = nil
    end

    for _, connection in ipairs(State.BaseConnections) do
        safeDisconnect(connection)
    end
    table.clear(State.BaseConnections)

    disconnectAll()
    stopCustomAnimations()
    detachVisual()
    detachGloveVisual()
    clearPreviewWorld()

    if ENV.__UNIVERSAL_SKINLAB_CLEANUP == cleanup then
        ENV.__UNIVERSAL_SKINLAB_CLEANUP = nil
    end
    shutdownUSL = nil
    print("[USL] Skinchanger module stopped.")
end

shutdownUSL = cleanup
ENV.__UNIVERSAL_SKINLAB_CLEANUP = cleanup

--============================================================
-- 24. VIEWMODEL MONITOR / REBIND
--============================================================

track(Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    task.defer(refreshAll)
end))

track(Workspace.ChildAdded:Connect(function(object)
    if object.Name == "Camera" then
        task.defer(refreshAll)
    end
end))

track(Workspace.ChildRemoved:Connect(function(object)
    if object.Name == "Camera" then
        detachVisual()
        detachGloveVisual()
        State.BaseViewmodel = nil
        task.defer(refreshAll)
    end
end))

State.MonitorConnection = RunService.RenderStepped:Connect(function(deltaTime)
    if not State.Running then return end
    State.LastMonitor += deltaTime
    if State.LastMonitor < CONFIG.MONITOR_INTERVAL then return end
    State.LastMonitor = 0

    local ok, err = pcall(refreshAll)
    if not ok and State.LastError ~= tostring(err) then
        State.LastError = tostring(err)
        log("Monitor error: " .. tostring(err), "ERROR")
    end
end)

log("====================================")
log("DRILLHOOK / USL SKINCHANGER INTEGRATED")
log("Weapons: " .. State.Statistics.Weapons)
log("Skins: " .. State.Statistics.Skins)
log("Patterns: " .. State.Statistics.Variants)
log("Glove families: " .. State.Statistics.GloveFamilies)
log("Glove scale: " .. tostring(CONFIG.GLOVE_SCALE) .. "x")
log("Per-weapon session saves: ENABLED")
log("Knife offsets: ENABLED")
log("3D viewport preview: ENABLED")
log("Native Drillhook tab: ENABLED")
log("Panic unload restore: ENABLED")
log("Remote calls: NONE")
log("Server writes: NONE")
log("====================================")

setStatus(State.Enabled and "SAVED LOADOUTS RESTORED" or "READY - SELECT WEAPON")
log("Skinchanger tab initialization complete.", "SUCCESS")
end

runIntegratedUSL()
