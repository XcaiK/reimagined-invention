--[[
    Donation Bot
    Run it once. It saves itself to your executor workspace as DonationBot.lua
    and re-runs + auto-starts after every server hop (needs writefile and queue_on_teleport).

    OWNER COMMANDS (group owner of #ZAAHDEV only)
    - Every copy of the script tags its chat messages with an invisible signature.
    - The group owner's copy detects who else is running the script AND is in the group.
    - The owner gets a private panel (the crown button) with prank commands:
        Scan, Fake Ban, Fake Kick, Ban ALL, Clear, Preview.
    - The fake ban / kick is only a prank screen shown on the other script user's client.
      It does NOT ban or kick anyone, and it has a dismiss button + auto closes.
    - Other users cannot use these commands. Commands are only obeyed when they come from the group owner.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local VirtualUser = game:GetService("VirtualUser")

if not game:IsLoaded() then game.Loaded:Wait() end
local plr = Players.LocalPlayer
while not plr do
    task.wait()
    plr = Players.LocalPlayer
end
local rng = Random.new()

local SCRIPT_FILE = "DonationBot.lua"
local OFF_FILE = "DonationBot_Off"
local SETTINGS_FILE = "DonationBot_Settings.json"
local VISITED_FILE = "DonationBot_Servers.json"
local MUSIC_ID = 1845341094

local CONFIG = {
    ScriptURL = "",
    FrontDistance = 3,
    TPBurst = 30,
    WaitAfterAsk = 10,
    PremiumFirst = true,
    PremiumOnly = false,
    AutoHop = true,
    MinPlayers = 4,
    FollowUp = false,
    Noclip = true,
    AntiSit = true,
    BlackScreen = true,
    Disable3D = false,
    AlertSound = true,
    AlertVolume = 10,
    RobuxRain = true,
    Scene = true,
    BeepVolume = 2,
    TTS = true,
    VoiceNum = 10,
    Mode = 1,
    HeadlessOnLoad = true,
    LeadMs = 0,
    AutoStart = true,
    Music = true,
    MusicVolume = 3,
    GroupAsk = true,
    GroupTags = true,
    OwnerPranks = true,
}

local TOOL_KEYWORDS = {
    "donation", "donate", "donating", "dono", "donor", "tip jar", "tipjar", "tip_jar",
    "tip", "tips", "tipping", "jar", "gratuity", "support", "contribute",
    "robux jar", "give", "charity", "fund", "booth", "sign",
}

local function loadSettings()
    if not (isfile and readfile and isfile(SETTINGS_FILE)) then return end
    pcall(function()
        local data = HttpService:JSONDecode(readfile(SETTINGS_FILE))
        for k, v in pairs(data) do
            if CONFIG[k] ~= nil and type(CONFIG[k]) == type(v) and k ~= "ScriptURL" then
                CONFIG[k] = v
            end
        end
    end)
end

local function saveSettings()
    if not writefile then return end
    pcall(function() writefile(SETTINGS_FILE, HttpService:JSONEncode(CONFIG)) end)
end

loadSettings()

if getgenv and getgenv().DonationBot then
    pcall(function() getgenv().DonationBot:Destroy() end)
end

local S = {
    running = false,
    alive = true,
    lockTarget = nil,
    visited = {},
    asked = 0,
    donations = 0,
    raised = 0,
    pending = nil,
    lastDonation = -100,
    noCharRetries = 0,
    hopping = false,
    started = os.clock(),
    totalBase = 0,
    history = {},
    gameStat = nil,
}

local connections = {}
local function track(c) table.insert(connections, c) return c end

local STATS_FILE = "DonationBot_Stats.json"

local function saveStats()
    if not writefile then return end
    pcall(function()
        writefile(STATS_FILE, HttpService:JSONEncode({
            asked = S.asked,
            donations = S.donations,
            raised = S.raised,
            seconds = S.totalBase + (os.clock() - S.started),
            history = S.history,
        }))
    end)
end

local function loadStats()
    if not (isfile and readfile and isfile(STATS_FILE)) then return end
    pcall(function()
        local data = HttpService:JSONDecode(readfile(STATS_FILE))
        S.asked = tonumber(data.asked) or 0
        S.donations = tonumber(data.donations) or 0
        S.raised = tonumber(data.raised) or 0
        S.totalBase = tonumber(data.seconds) or 0
        if type(data.history) == "table" then S.history = data.history end
    end)
end

loadStats()

----------------------------------------------------------------------
-- Invisible chat signature + owner command encoding (zero width chars)
----------------------------------------------------------------------
local ZD = utf8.char(0x2060) -- delimiter
local Z0 = utf8.char(0x200C) -- bit 0
local Z1 = utf8.char(0x200D) -- bit 1

local function encodeZW(str)
    local out = {ZD}
    for i = 1, #str do
        local b = str:byte(i)
        for bit = 7, 0, -1 do
            out[#out + 1] = (bit32.band(bit32.rshift(b, bit), 1) == 1) and Z1 or Z0
        end
    end
    out[#out + 1] = ZD
    return table.concat(out)
end

local function decodeZW(text)
    if type(text) ~= "string" then return nil end
    local a = text:find(ZD, 1, true)
    if not a then return nil end
    local b = text:find(ZD, a + #ZD, true)
    if not b then return nil end
    local inner = text:sub(a + #ZD, b - 1)
    local bits, chars = {}, {}
    for _, cp in utf8.codes(inner) do
        if cp == 0x200C then bits[#bits + 1] = 0
        elseif cp == 0x200D then bits[#bits + 1] = 1
        else return nil end
    end
    if #bits == 0 or #bits % 8 ~= 0 then return nil end
    for i = 1, #bits, 8 do
        local v = 0
        for j = 0, 7 do v = v * 2 + bits[i + j] end
        chars[#chars + 1] = string.char(v)
    end
    return table.concat(chars)
end

local function stripZW(s)
    s = tostring(s)
    return (s:gsub(ZD, ""):gsub(Z0, ""):gsub(Z1, ""))
end

local SIG = encodeZW("DB")
local SIGLEN = utf8.len(SIG) or 18

local function isCommandText(text)
    local p = decodeZW(text)
    return p ~= nil and p:sub(1, 2) == "C,"
end

----------------------------------------------------------------------
-- UI hooks (filled in later)
----------------------------------------------------------------------
local setStatus = function() end
local setTarget = function() end
local statsRefresh = function() end
local logLine = function() end
local gameRaisedRefresh = function() end
local celebrateHook = function() end
local bannerHook = function() end
local sceneSay = function() end
local announceLocal = function() end
local ownerOnMessage = function() end

----------------------------------------------------------------------
-- Message generator (varied so it does not read like a bot)
----------------------------------------------------------------------
local function pick(list) return list[rng:NextInteger(1, #list)] end

local GREET = {"hey", "hi", "hello", "yo", "heyy", "hiii", "hey there", "hi there", "sup", "helloo", "heya"}

local ASKS = {
    "could you spare a few robux?",
    "any robux would help me out a lot",
    "would you mind donating a little?",
    "i'm trying to hit my goal, could you help?",
    "even 1 robux means a lot to me",
    "would you consider donating some robux?",
    "got any robux to spare?",
    "a small donation would make my day",
    "i'd really appreciate any donation",
    "can you help me out with some robux?",
    "donating would help me so much",
    "wanna help me reach my goal?",
    "mind tossing me a few robux?",
    "if you can spare anything i'd be super thankful",
    "every robux gets me closer to my goal",
    "would you be able to donate a bit?",
    "i'm saving up, any amount helps",
    "could you help me out with a tiny donation?",
}

local CLOSERS = {
    "thank you!", "thanks :)", "ty!", "appreciate it", "thank you so much", "thanks a ton",
    "no pressure tho", "anything helps", ":)", "thanks in advance!",
}

local SHORT = {
    "robux pls? 🥺", "donations appreciated!", "dono pls :)", "tip jar's open 🙏",
    "any robux helps!", "pls donate 🥺", "robux donations welcome!", "tips appreciated ❤️",
    "small dono = big smile", "trying to hit my goal, help appreciated!",
    "every robux counts!", "donos are so appreciated :)", "anyone feeling generous?",
}

local FULL = {
    "hi {name}! would you be willing to donate a few robux?",
    "hey {name}, got any robux to spare? anything helps!",
    "hope your day is going well! a donation would make mine better",
    "saving up for something, every single robux counts!",
    "if you feel generous today, a robux donation would be amazing",
    "i'm so close to my goal, could you help me out?",
    "your donation would mean the world to me",
    "kind people like you make this game great, any donation helps!",
    "small donations add up, thank you for considering!",
    "working towards my goal, any help is appreciated :)",
    "hello {name}! a robux donation would be amazing, thanks!",
    "got a tip jar going, any robux helps {name}!",
    "if you like my vibe a small tip would be awesome",
    "would you like to make someone's day with a donation?",
    "trying to get some robux today, would you help me out?",
    "just a little robux would help me so much",
}

local FOLLOWUPS = {
    "no pressure at all :)", "even a single robux helps!", "thanks for stopping by either way!",
    "every bit counts, thank you!", "still appreciate you being here!",
}

local THANKS = {
    "thank you so much {name}!",
    "omg thank you {name}, you're the best!",
    "thank you for the donation {name}, truly appreciated!",
    "wow thank you so much {name}!!",
    "ty ty ty {name}, that was so kind of you",
    "thank you {name}! you made my day",
    "i really appreciate that {name}, thank you!",
    "you're so generous {name}, thank you!",
    "thanks a lot {name}!",
    "thank you thank you {name}, much love!",
    "that was so kind {name}, thank you",
    "bless you {name}, thank you!",
    "you're amazing {name}, thank you!",
    "thank you for supporting me {name}!",
    "thanks {name}, have a wonderful day!",
}

local THANKS_AMOUNT = {
    "thank you for the {amount} robux {name}!!",
    "omg {amount} robux?? thank you {name}!",
    "{name} you're amazing, thanks for the {amount}!",
    "wow {amount} robux, thank you so much {name}",
    "thank you {name}, {amount} robux means a lot!",
}

local MODES = {
    {name = "Mixed"},
    {
        name = "Casual", casual = true,
        asks = {
            "hey {name} got any robux to spare? no worries if not",
            "ngl any robux would help me out rn",
            "yo, mind donating a few robux? thanks either way",
            "hey! saving up for something, any donation helps",
            "tbh even 1 robux helps lol",
            "hi {name}, would u be down to donate a little?",
            "pls donate if u can, i'd really appreciate it",
            "anyone got some spare robux? trying to hit my goal",
            "hey could u help me out with some robux? ty",
            "lowkey trying to hit my goal today, any help is appreciated",
            "sorry to bug u but could u spare some robux?",
            "hey hey, tip jar's open if u feel like it",
            "rn i'm just trying to get a few more robux, any amount helps",
            "fr any donation makes my day",
            "yo {name} wanna help me reach my goal?",
            "no pressure but a few robux would be so helpful",
        },
        thanks = {
            "thank u so much {name}!!",
            "ty ty {name}, appreciate u fr",
            "yooo thanks {name}, that was so nice of u",
            "omg thank u {name}, u made my day",
            "appreciate it {name}, seriously",
            "thanks a ton {name}!!",
        },
    },
    {
        name = "Polite",
        asks = {
            "Hello {name}, would you be willing to donate a few Robux? Any amount is appreciated.",
            "Hi there! If you have any Robux to spare, a donation would mean a lot to me.",
            "Excuse me {name}, would you consider supporting me with a small donation?",
            "Hello! I'm working toward a goal and would be grateful for any donation.",
            "Hi {name}, I hope you're having a great day. Would you like to make a donation?",
            "Any donation, big or small, would be sincerely appreciated. Thank you!",
            "Good day {name}! Would you be able to spare a little Robux?",
            "I'd be very thankful for any Robux donation. Thank you for your time!",
        },
        thanks = {
            "Thank you so much for your generosity, {name}!",
            "I truly appreciate your donation, {name}. Thank you!",
            "That was very kind of you {name}, thank you so much.",
            "Thank you {name}, you've made my day!",
            "Your support means a lot, thank you {name}!",
        },
    },
    {
        name = "Hype",
        asks = {
            "HEY {name}!! any robux would be AMAZING!!",
            "yooo {name}, help me hit my goal!! every robux counts!!",
            "let's gooo, donations welcome!! thank you!!",
            "who's feeling generous?? i'd love a donation!!",
            "{name}!! wanna be my hero today?? robux donations open!!",
            "ayo, small donos = HUGE smiles!!",
            "come on {name}, help me out with some robux!! thank you!!",
            "donation time!! any amount helps!!",
        },
        thanks = {
            "YOOO THANK YOU {name}!!!",
            "LET'S GOOO, thank you so much {name}!!",
            "{name} you're a LEGEND, thank you!!",
            "WOOO thank you {name}!! you're amazing!!",
            "BIG thanks {name}!! you rock!!",
        },
    },
    {
        name = "Funny",
        asks = {
            "my wallet is lighter than air, help a friend out {name}?",
            "donate a robux and i'll say thank you with extra enthusiasm",
            "i accept robux, good vibes and compliments, in that order",
            "tip jar is open, the jar is very empty and a bit sad",
            "friendly reminder that robux makes me 12% happier",
            "give robux, receive a heartfelt thank you in chat",
            "i'm not asking much, just all your robux. kidding, any amount helps!",
            "my goal is robux, my method is asking nicely. hi {name}!",
        },
        thanks = {
            "{name} just made my wallet smile, thank you!",
            "{name} is officially my favorite person right now, thanks!",
            "robux received, happiness level maxed, thank you {name}!",
            "thank you {name}, i'd hug you if i could!",
            "legend behavior from {name}, thank you!",
        },
    },
    {
        name = "Short", casual = true,
        asks = {
            "robux pls?", "dono?", "any robux helps", "tips appreciated",
            "help me hit my goal?", "spare robux?", "donations welcome",
            "{name} any robux?", "small dono pls", "robux? thanks",
        },
        thanks = {
            "ty {name}!", "thanks {name}!", "appreciate it {name}", "thank you!",
            "ty so much {name}", "thanks a ton!",
        },
    },
}

local recent = {}
local function remember(m)
    table.insert(recent, m:lower())
    if #recent > 16 then table.remove(recent, 1) end
end
local function wasRecent(m)
    return table.find(recent, m:lower()) ~= nil
end

local function firstName(p)
    if not p then return "friend" end
    local n = p.DisplayName:match("^(%S+)") or p.DisplayName
    if #n > 14 or #n < 2 then n = p.Name end
    return n
end

local function variation(msg)
    if rng:NextNumber() < 0.28 then msg = msg:gsub("[%.!]+$", "") end
    if rng:NextNumber() < 0.18 then msg = msg:gsub("please", "pls") end
    if rng:NextNumber() < 0.15 then msg = msg:gsub("thank you", "thanks") end
    if rng:NextNumber() < 0.10 then msg = msg:gsub("%f[%a]you%f[%A]", "u") end
    if rng:NextNumber() < 0.20 then msg = msg:sub(1, 1):upper() .. msg:sub(2) end
    return msg
end

local function fill(msg, p, amount)
    msg = msg:gsub("{name}", firstName(p))
    msg = msg:gsub("{amount}", tostring(amount or ""))
    return msg
end

local function modeMessage(list, casual, p, amount)
    for _ = 1, 10 do
        local msg = fill(pick(list), p, amount)
        if casual then msg = variation(msg) end
        if not wasRecent(msg) then
            remember(msg)
            return msg
        end
    end
    return fill(pick(list), p, amount)
end

local function buildAskBase(p)
    local mode = MODES[CONFIG.Mode] or MODES[1]
    if mode.asks then return modeMessage(mode.asks, mode.casual, p) end
    for _ = 1, 10 do
        local style = rng:NextInteger(1, 5)
        local msg
        if style == 1 then
            msg = pick(FULL)
        elseif style == 2 then
            msg = pick(SHORT)
        elseif style == 3 then
            local nm = rng:NextNumber() < 0.45 and (" " .. firstName(p)) or ""
            msg = pick(GREET) .. nm .. ", " .. pick(ASKS)
        elseif style == 4 then
            msg = pick(ASKS) .. " " .. pick(CLOSERS)
        else
            msg = pick(GREET) .. ", " .. pick(ASKS)
        end
        msg = variation(fill(msg, p))
        if not wasRecent(msg) then
            remember(msg)
            return msg
        end
    end
    return variation(fill(pick(FULL), p))
end

local GROUP_ID = 1008755030

local GRP = {
    id = GROUP_ID,
    name = "#ZAAHDEV",
    url = "https://www.roblox.com/groups/" .. GROUP_ID,
    BADGE = utf8.char(0xE000),
    ZW = utf8.char(0x200B),
    inKeystone = false,
    info = nil,
    ownerId = nil,
    tags = {},
    conns = {},
    ver = {},
    anim = {},
    hum = {},
    chatLabels = {},
    boardLabels = {},
    folder = nil,
    lastText = 0,
    promptShown = false,
    asks = {
        "also, could you join my Roblox Community Group %s?",
        "also, would you mind joining my Roblox group %s?",
        "can you also join my Roblox Community Group %s? thank you!",
        "it'd also mean a lot if you joined my Roblox group %s",
        "could you do me a favor and join my Roblox Community Group %s?",
        "also, would you join my Roblox Community Group %s? thanks!",
        "one more thing, can you join my Roblox group %s?",
        "p.s. could you join my Roblox Community Group %s?",
    },
}

---------------------------------------------------------------- helpers
function GRP.esc(s)
    return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

function GRP.trim(s)
    return (s:gsub(GRP.BADGE, ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function GRP.phase()
    return (os.clock() * 0.22) % 1
end

-- animated gradient as rich text (chat / leaderboard)
function GRP.gradText(str, phase)
    local out, n = {}, #str
    for i = 1, n do
        local ch = str:sub(i, i)
        if ch == " " then
            out[#out + 1] = " "
        else
            local c = Color3.fromHSV((phase + (i - 1) / math.max(n, 1) * 0.5) % 1, 0.62, 1)
            out[#out + 1] = '<font color="#' .. c:ToHex() .. '">' .. ch .. "</font>"
        end
    end
    return table.concat(out)
end

function GRP.chatTag(phase)
    return GRP.ZW .. GRP.gradText("[SCRIPT OWNER]", phase) .. GRP.ZW
end

-- animated gradient as a ColorSequence (UIGradient)
function GRP.seq(phase, vivid)
    local kp = {}
    for i = 0, 4 do
        local t = i / 4
        local h
        if vivid then
            h = (phase + t * 0.5) % 1
        else
            h = 0.56 + 0.2 * (0.5 + 0.5 * math.sin((phase + t * 0.5) * math.pi * 2))
        end
        kp[#kp + 1] = ColorSequenceKeypoint.new(t, Color3.fromHSV(h, vivid and 0.65 or 0.55, 1))
    end
    return ColorSequence.new(kp)
end

function GRP.loadInfo()
    if GRP.info then return GRP.info end
    local ok, info = pcall(function() return game:GetService("GroupService"):GetGroupInfoAsync(GRP.id) end)
    if ok and info then
        GRP.info = info
        GRP.ownerId = type(info.Owner) == "table" and info.Owner.Id or nil
        return info
    end
    return nil
end

function GRP.playerData(p)
    local okIn, inG = pcall(function() return p:IsInGroup(GRP.id) end)
    if not (okIn and inG) then return nil end
    local role = "Member"
    local okR, r = pcall(function() return p:GetRoleInGroup(GRP.id) end)
    if okR and type(r) == "string" and r ~= "" and r ~= "Guest" then role = r end
    return {role = role, owner = (GRP.ownerId ~= nil and GRP.ownerId == p.UserId)}
end

function GRP.legPart(c)
    if not c then return nil end
    return c:FindFirstChild("LeftLowerLeg") or c:FindFirstChild("Left Leg")
        or c:FindFirstChild("LeftFoot") or c:FindFirstChild("LeftUpperLeg")
end

---------------------------------------------------------------- humanoid name
function GRP.restoreHumanoid(p)
    local h = GRP.hum[p]
    if h then
        pcall(function() h.conn:Disconnect() end)
        pcall(function() h.hum.DisplayName = p.DisplayName end)
        GRP.hum[p] = nil
    end
end

function GRP.applyHumanoid(p, c)
    if not c then return end
    task.spawn(function()
        local hum = c:FindFirstChildOfClass("Humanoid") or c:WaitForChild("Humanoid", 10)
        if not hum or not S.alive then return end
        local old = GRP.hum[p]
        if old then pcall(function() old.conn:Disconnect() end) end
        local want = "[SCRIPT OWNER] " .. p.DisplayName .. " " .. GRP.BADGE
        local function set()
            if CONFIG.GroupTags and hum.DisplayName ~= want then hum.DisplayName = want end
        end
        set()
        GRP.hum[p] = {hum = hum, conn = hum:GetPropertyChangedSignal("DisplayName"):Connect(set)}
    end)
end

---------------------------------------------------------------- leg tag
function GRP.clearTag(p)
    local t = GRP.tags[p]
    if t then pcall(function() t:Destroy() end) end
    GRP.tags[p] = nil
    GRP.anim[p] = nil
    local c = GRP.conns[p]
    if c then pcall(function() c:Disconnect() end) end
    GRP.conns[p] = nil
    GRP.restoreHumanoid(p)
end

function GRP.build(p, data)
    local owner = data.owner
    local accent = owner and Color3.fromRGB(255, 200, 70) or Color3.fromRGB(120, 140, 255)

    -- world-sized (studs) so it shrinks with distance like a real object
    local bb = Instance.new("BillboardGui")
    bb.Name = "GroupTag_" .. p.Name
    bb.Size = UDim2.fromScale(5.6, 1.5)
    bb.SizeOffset = Vector2.new(0.56, 0)
    bb.StudsOffset = Vector3.new(0.7, 0, 0)
    bb.AlwaysOnTop = true
    bb.MaxDistance = 250
    bb.LightInfluence = 0
    bb.ResetOnSpawn = false

    local card = Instance.new("CanvasGroup")
    card.Size = UDim2.fromScale(1, 1)
    card.BackgroundColor3 = Color3.new(1, 1, 1)
    card.BorderSizePixel = 0
    card.GroupTransparency = 1
    card.Parent = bb
    Instance.new("UICorner", card).CornerRadius = UDim.new(0.24, 0)
    local border = Instance.new("UIGradient", card)
    border.Rotation = 20
    border.Color = GRP.seq(0, owner)

    local inner = Instance.new("Frame")
    inner.Position = UDim2.fromScale(0.008, 0.03)
    inner.Size = UDim2.fromScale(0.984, 0.94)
    inner.BackgroundColor3 = Color3.fromRGB(14, 16, 24)
    inner.BorderSizePixel = 0
    inner.Parent = card
    Instance.new("UICorner", inner).CornerRadius = UDim.new(0.22, 0)

    local icon = Instance.new("ImageLabel")
    icon.AnchorPoint = Vector2.new(0, 0.5)
    icon.Position = UDim2.fromScale(0.03, 0.5)
    icon.Size = UDim2.fromScale(0.2, 0.78)
    icon.BackgroundColor3 = Color3.fromRGB(30, 33, 46)
    icon.BorderSizePixel = 0
    icon.ScaleType = Enum.ScaleType.Crop
    icon.Image = (GRP.info and GRP.info.EmblemUrl) or ""
    icon.Parent = inner
    Instance.new("UICorner", icon).CornerRadius = UDim.new(0.2, 0)

    local nameLbl = Instance.new("TextLabel")
    nameLbl.Position = UDim2.fromScale(0.27, 0.09)
    nameLbl.Size = UDim2.fromScale(0.7, 0.4)
    nameLbl.BackgroundTransparency = 1
    nameLbl.RichText = true
    nameLbl.Text = GRP.esc(p.DisplayName) .. (owner and (" " .. GRP.BADGE) or "")
    nameLbl.TextColor3 = Color3.fromRGB(245, 247, 255)
    nameLbl.Font = Enum.Font.GothamBold
    nameLbl.TextScaled = true
    nameLbl.TextXAlignment = Enum.TextXAlignment.Left
    nameLbl.Parent = inner

    local pillW = owner and 0.52 or math.clamp(0.14 + #data.role * 0.036, 0.24, 0.7)
    local pill = Instance.new("Frame")
    pill.Position = UDim2.fromScale(0.27, 0.57)
    pill.Size = UDim2.fromScale(pillW, 0.31)
    pill.BackgroundColor3 = accent
    pill.BackgroundTransparency = 0.8
    pill.BorderSizePixel = 0
    pill.Parent = inner
    Instance.new("UICorner", pill).CornerRadius = UDim.new(0.5, 0)

    local roleLbl = Instance.new("TextLabel")
    roleLbl.AnchorPoint = Vector2.new(0.5, 0.5)
    roleLbl.Position = UDim2.fromScale(0.5, 0.5)
    roleLbl.Size = UDim2.fromScale(0.86, 0.66)
    roleLbl.BackgroundTransparency = 1
    roleLbl.Text = owner and "SCRIPT OWNER" or data.role
    roleLbl.TextColor3 = owner and Color3.new(1, 1, 1) or accent
    roleLbl.Font = Enum.Font.GothamBold
    roleLbl.TextScaled = true
    roleLbl.Parent = pill

    local textGrad
    if owner then
        textGrad = Instance.new("UIGradient", roleLbl)
        textGrad.Color = GRP.seq(0.15, true)
    end

    bb.Parent = GRP.folder
    TweenService:Create(card, TweenInfo.new(0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {GroupTransparency = 0}):Play()

    GRP.anim[p] = {bb = bb, border = border, text = textGrad, owner = owner, seed = math.random() * 6.28, birth = os.clock()}
    return bb
end

function GRP.attach(p)
    GRP.clearTag(p)
    GRP.ver[p] = (GRP.ver[p] or 0) + 1
    local my = GRP.ver[p]
    if not (CONFIG.GroupTags and GRP.inKeystone and GRP.info and GRP.folder) then return end
    task.spawn(function()
        local data = GRP.playerData(p)
        if not data or not S.alive or GRP.ver[p] ~= my or not p.Parent or not CONFIG.GroupTags then return end
        local bb = GRP.build(p, data)
        GRP.tags[p] = bb
        local function adorn(c)
            if not c then return end
            if data.owner then GRP.applyHumanoid(p, c) end
            task.spawn(function()
                local leg
                for _ = 1, 40 do
                    leg = GRP.legPart(c)
                    if leg or not c.Parent then break end
                    task.wait(0.25)
                end
                if leg and bb.Parent and GRP.ver[p] == my then bb.Adornee = leg end
            end)
        end
        adorn(p.Character)
        GRP.conns[p] = p.CharacterAdded:Connect(adorn)
    end)
end

function GRP.restoreBoards()
    for lbl, info in pairs(GRP.boardLabels) do
        pcall(function()
            lbl.RichText = info.rich
            lbl.Text = info.text
        end)
        GRP.boardLabels[lbl] = nil
    end
end

function GRP.refresh()
    for _, p in ipairs(Players:GetPlayers()) do GRP.clearTag(p) end
    for p in pairs(GRP.tags) do GRP.clearTag(p) end
    if not (CONFIG.GroupTags and GRP.inKeystone) then
        GRP.restoreBoards()
        return
    end
    task.spawn(function()
        if not GRP.loadInfo() then
            logLine("Group " .. GRP.name .. " not found")
            return
        end
        for _, p in ipairs(Players:GetPlayers()) do GRP.attach(p) end
    end)
end

---------------------------------------------------------------- chat tag
function GRP.hookChat()
    pcall(function()
        GRP.prevIncoming = TextChatService.OnIncomingMessage
        GRP.incomingFn = function(msg)
            local props
            if GRP.prevIncoming then
                local ok, r = pcall(GRP.prevIncoming, msg)
                if ok and typeof(r) == "Instance" then props = r end
            end
            if not (CONFIG.GroupTags and GRP.inKeystone and GRP.ownerId) then return props end
            local src = msg.TextSource
            if src and src.UserId == GRP.ownerId then
                props = props or Instance.new("TextChatMessageProperties")
                local pre = props.PrefixText
                if pre == "" then pre = msg.PrefixText end
                local newPre, n = pre:gsub(":%s*$", function() return GRP.BADGE .. ":" end)
                if n == 0 then newPre = pre .. " " .. GRP.BADGE end
                props.PrefixText = GRP.chatTag(GRP.phase()) .. " " .. newPre
            end
            return props
        end
        TextChatService.OnIncomingMessage = GRP.incomingFn
    end)
end

---------------------------------------------------------------- leaderboard + animation loop
function GRP.scan()
    if not (CONFIG.GroupTags and GRP.inKeystone and GRP.ownerId) then return end
    local chat = CoreGui:FindFirstChild("ExperienceChat")
    if chat then
        for _, o in ipairs(chat:GetDescendants()) do
            if (o:IsA("TextLabel") or o:IsA("TextButton")) and not GRP.chatLabels[o] and o.Text:find(GRP.ZW, 1, true) then
                GRP.chatLabels[o] = true
            end
        end
    end
    local owner = Players:GetPlayerByUserId(GRP.ownerId)
    local list = CoreGui:FindFirstChild("PlayerList")
    if owner and list then
        for _, o in ipairs(list:GetDescendants()) do
            if o:IsA("TextLabel") and o.Name == "PlayerName" and not GRP.boardLabels[o] then
                local base = GRP.trim(o.Text)
                if base == owner.DisplayName or base == owner.Name then
                    GRP.boardLabels[o] = {text = o.Text, rich = o.RichText, name = owner.DisplayName}
                end
            end
        end
    end
end

function GRP.step()
    local now = os.clock()
    local phase = (now * 0.22) % 1
    for p, e in pairs(GRP.anim) do
        if not e.bb.Parent then
            GRP.anim[p] = nil
        else
            local k = math.min((now - e.birth) / 0.7, 1)
            local ease = 1 - (1 - k) ^ 3
            e.bb.StudsOffset = Vector3.new(0.7 - (1 - ease) * 0.9, 0.07 * math.sin(now * 1.7 + e.seed), 0)
            e.border.Color = GRP.seq(phase, e.owner)
            if e.text then e.text.Color = GRP.seq(phase + 0.15, true) end
        end
    end

    local pg = GRP.pg
    if pg then
        if pg.gui and pg.gui.Parent then
            pg.border.Color = GRP.seq(phase, true)
            pg.title.Color = GRP.seq(phase + 0.1, true)
            pg.join.Color = GRP.seq(phase + 0.3, true)
        else
            GRP.pg = nil
        end
    end

    if now - GRP.lastText > 0.06 and CONFIG.GroupTags and GRP.inKeystone then
        GRP.lastText = now
        local pat = GRP.ZW .. ".-" .. GRP.ZW
        local chatStr = GRP.chatTag(phase)
        for lbl in pairs(GRP.chatLabels) do
            if not lbl.Parent then
                GRP.chatLabels[lbl] = nil
            else
                local t = lbl.Text
                local nt, n = t:gsub(pat, function() return chatStr end, 1)
                if n > 0 and nt ~= t then lbl.Text = nt end
            end
        end
        for lbl, info in pairs(GRP.boardLabels) do
            if not lbl.Parent then
                GRP.boardLabels[lbl] = nil
            else
                lbl.RichText = true
                local txt = GRP.esc(info.name) .. " " .. GRP.BADGE .. "  " .. GRP.gradText("[SCRIPT OWNER]", phase)
                if lbl.Text ~= txt then lbl.Text = txt end
            end
        end
    end
end

---------------------------------------------------------------- join prompt
function GRP.showPrompt()
    if GRP.promptShown or not (CONFIG.GroupAsk and GRP.inKeystone) then return end
    local lp = Players.LocalPlayer
    local okIn, inG = pcall(function() return lp:IsInGroup(GRP.id) end)
    if okIn and inG then return end
    GRP.promptShown = true

    local sg = Instance.new("ScreenGui")
    sg.Name = "DonationBotGroupPrompt"
    sg.ResetOnSpawn = false
    sg.DisplayOrder = 100
    sg.IgnoreGuiInset = true
    sg.Parent = (gethui and gethui()) or CoreGui
    GRP.promptGui = sg

    local dim = Instance.new("Frame")
    dim.Size = UDim2.fromScale(1, 1)
    dim.BackgroundColor3 = Color3.new(0, 0, 0)
    dim.BackgroundTransparency = 1
    dim.BorderSizePixel = 0
    dim.Parent = sg

    local card = Instance.new("CanvasGroup")
    card.AnchorPoint = Vector2.new(0.5, 0.5)
    card.Position = UDim2.fromScale(0.5, 0.5)
    card.Size = UDim2.fromOffset(380, 250)
    card.BackgroundColor3 = Color3.new(1, 1, 1)
    card.BorderSizePixel = 0
    card.GroupTransparency = 1
    card.Parent = sg
    Instance.new("UICorner", card).CornerRadius = UDim.new(0, 20)
    local cardScale = Instance.new("UIScale", card)
    cardScale.Scale = 0.88
    local border = Instance.new("UIGradient", card)
    border.Rotation = 30
    border.Color = GRP.seq(0, true)

    local inner = Instance.new("Frame")
    inner.Position = UDim2.fromOffset(2, 2)
    inner.Size = UDim2.new(1, -4, 1, -4)
    inner.BackgroundColor3 = Color3.fromRGB(16, 18, 26)
    inner.BorderSizePixel = 0
    inner.Parent = card
    Instance.new("UICorner", inner).CornerRadius = UDim.new(0, 18)

    local icon = Instance.new("ImageLabel")
    icon.Position = UDim2.fromOffset(22, 22)
    icon.Size = UDim2.fromOffset(64, 64)
    icon.BackgroundColor3 = Color3.fromRGB(30, 33, 46)
    icon.BorderSizePixel = 0
    icon.ScaleType = Enum.ScaleType.Crop
    icon.Image = (GRP.info and GRP.info.EmblemUrl) or ""
    icon.Parent = inner
    Instance.new("UICorner", icon).CornerRadius = UDim.new(0, 14)

    local title = Instance.new("TextLabel")
    title.Position = UDim2.fromOffset(98, 22)
    title.Size = UDim2.new(1, -118, 0, 24)
    title.BackgroundTransparency = 1
    title.Text = "Join our Community"
    title.TextColor3 = Color3.fromRGB(235, 238, 250)
    title.Font = Enum.Font.GothamBold
    title.TextSize = 19
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Parent = inner

    local gname = Instance.new("TextLabel")
    gname.Position = UDim2.fromOffset(98, 50)
    gname.Size = UDim2.new(1, -118, 0, 30)
    gname.BackgroundTransparency = 1
    gname.Text = GRP.name
    gname.TextColor3 = Color3.new(1, 1, 1)
    gname.Font = Enum.Font.GothamBlack
    gname.TextSize = 26
    gname.TextXAlignment = Enum.TextXAlignment.Left
    gname.Parent = inner
    local gnameGrad = Instance.new("UIGradient", gname)
    gnameGrad.Color = GRP.seq(0.1, true)

    local desc = Instance.new("TextLabel")
    desc.Position = UDim2.fromOffset(22, 100)
    desc.Size = UDim2.new(1, -44, 0, 56)
    desc.BackgroundTransparency = 1
    desc.Text = "Join the Roblox Community Group to support the script and get your tag. It only takes a second!"
    desc.TextColor3 = Color3.fromRGB(165, 171, 196)
    desc.Font = Enum.Font.GothamMedium
    desc.TextSize = 14
    desc.TextWrapped = true
    desc.TextXAlignment = Enum.TextXAlignment.Left
    desc.TextYAlignment = Enum.TextYAlignment.Top
    desc.Parent = inner

    local function makeButton(text, x, w)
        local b = Instance.new("TextButton")
        b.Position = UDim2.fromOffset(x, 172)
        b.Size = UDim2.fromOffset(w, 46)
        b.AutoButtonColor = false
        b.BorderSizePixel = 0
        b.Text = text
        b.Font = Enum.Font.GothamBold
        b.TextSize = 16
        b.Parent = inner
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 12)
        local sc = Instance.new("UIScale", b)
        local info = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
        b.MouseEnter:Connect(function() TweenService:Create(sc, info, {Scale = 1.04}):Play() end)
        b.MouseLeave:Connect(function() TweenService:Create(sc, info, {Scale = 1}):Play() end)
        b.MouseButton1Down:Connect(function() TweenService:Create(sc, info, {Scale = 0.96}):Play() end)
        b.MouseButton1Up:Connect(function() TweenService:Create(sc, info, {Scale = 1.04}):Play() end)
        return b
    end

    local joinBtn = makeButton("Join Group", 22, 206)
    joinBtn.BackgroundColor3 = Color3.new(1, 1, 1)
    joinBtn.TextColor3 = Color3.fromRGB(14, 16, 24)
    local joinGrad = Instance.new("UIGradient", joinBtn)
    joinGrad.Color = GRP.seq(0.3, true)

    local laterBtn = makeButton("Maybe later", 236, 122)
    laterBtn.BackgroundColor3 = Color3.fromRGB(30, 33, 46)
    laterBtn.TextColor3 = Color3.fromRGB(190, 196, 220)

    GRP.pg = {gui = sg, border = border, title = gnameGrad, join = joinGrad}

    local closing = false
    local function close()
        if closing then return end
        closing = true
        local info = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
        TweenService:Create(card, info, {GroupTransparency = 1}):Play()
        TweenService:Create(cardScale, info, {Scale = 0.92}):Play()
        TweenService:Create(dim, info, {BackgroundTransparency = 1}):Play()
        task.delay(0.3, function()
            GRP.pg = nil
            pcall(function() sg:Destroy() end)
        end)
    end

    joinBtn.MouseButton1Click:Connect(function()
        local copied = false
        pcall(function()
            if setclipboard then setclipboard(GRP.url) copied = true end
        end)
        local opened = pcall(function() game:GetService("GuiService"):OpenBrowserWindow(GRP.url) end)
        joinBtn.Text = opened and "Opening group..." or (copied and "Link copied!" or GRP.url)
        task.delay(1.6, close)
    end)
    laterBtn.MouseButton1Click:Connect(close)

    local show = TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
    TweenService:Create(dim, TweenInfo.new(0.35), {BackgroundTransparency = 0.5}):Play()
    TweenService:Create(card, TweenInfo.new(0.35, Enum.EasingStyle.Quad), {GroupTransparency = 0}):Play()
    TweenService:Create(cardScale, show, {Scale = 1}):Play()
end

---------------------------------------------------------------- lifecycle
function GRP.cleanup()
    for p in pairs(GRP.hum) do GRP.restoreHumanoid(p) end
    for p, c in pairs(GRP.conns) do pcall(function() c:Disconnect() end) end
    GRP.conns = {}
    GRP.tags = {}
    GRP.anim = {}
    GRP.restoreBoards()
    pcall(function()
        if TextChatService.OnIncomingMessage == GRP.incomingFn then
            TextChatService.OnIncomingMessage = GRP.prevIncoming
        end
    end)
    pcall(function() GRP.folder:Destroy() end)
    pcall(function() GRP.promptGui:Destroy() end)
end

pcall(function()
    local f = Instance.new("Folder")
    f.Name = "DonationBotGroupTags"
    f.Parent = (gethui and gethui()) or CoreGui
    GRP.folder = f
end)

track(RunService.RenderStepped:Connect(function() pcall(GRP.step) end))
track(Players.PlayerAdded:Connect(function(p)
    if GRP.inKeystone and GRP.info then GRP.attach(p) end
end))
track(Players.PlayerRemoving:Connect(function(p)
    GRP.ver[p] = (GRP.ver[p] or 0) + 1
    GRP.clearTag(p)
end))

task.spawn(function()
    while S.alive do
        task.wait(1)
        pcall(GRP.scan)
    end
end)

task.spawn(function()
    local ok, name = pcall(function()
        return game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId).Name
    end)
    local n = tostring((ok and name) or game.Name or ""):lower()
    GRP.inKeystone = n:find("keystone", 1, true) ~= nil
    if GRP.inKeystone then
        GRP.hookChat()
        GRP.loadInfo()
        GRP.showPrompt()
        GRP.refresh()
    end
end)

local function buildAsk(p)
    local msg = buildAskBase(p)
    if not (CONFIG.GroupAsk and GRP.inKeystone) then return msg end
    local okIn, inG = pcall(function() return p:IsInGroup(GRP.id) end)
    if okIn and inG then return msg end
    local extra = string.format(pick(GRP.asks), GRP.name)
    local full = msg .. " " .. extra
    if #full > 200 then
        extra = extra:gsub("^%l", string.upper)
        full = msg:sub(1, 200 - #extra - 1) .. " " .. extra
    end
    return full
end

local function buildThanks(p, amount)
    local mode = MODES[CONFIG.Mode] or MODES[1]
    if mode.thanks then return modeMessage(mode.thanks, mode.casual, p, amount) end
    for _ = 1, 10 do
        local msg
        if amount and amount > 0 and rng:NextNumber() < 0.45 then
            msg = pick(THANKS_AMOUNT)
        else
            msg = pick(THANKS)
        end
        msg = variation(fill(msg, p, amount))
        if not wasRecent(msg) then
            remember(msg)
            return msg
        end
    end
    return fill(pick(THANKS), p, amount)
end

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------
local function char() return plr.Character end
local function getHRP(c) return c and c:FindFirstChild("HumanoidRootPart") end
local function getHum(c) return c and c:FindFirstChildOfClass("Humanoid") end

local function matchesKeyword(name)
    name = name:lower()
    for _, k in ipairs(TOOL_KEYWORDS) do
        if name:find(k, 1, true) then return true end
    end
    return false
end

local function findTool()
    local c = char()
    local bp = plr:FindFirstChildOfClass("Backpack")
    for _, container in ipairs({c, bp}) do
        if container then
            for _, t in ipairs(container:GetChildren()) do
                if t:IsA("Tool") and matchesKeyword(t.Name) then
                    return t
                end
            end
        end
    end
end

local function equipTool()
    local c = char()
    local hum = getHum(c)
    local tool = findTool()
    if tool and hum and tool.Parent ~= c then
        pcall(function() hum:EquipTool(tool) end)
    end
end

-- raw = true sends the message without the invisible script signature (used for owner commands)
local function sendChat(msg, silent, raw)
    local out = msg
    if not raw and msg:sub(1, 1) ~= "/" and (utf8.len(msg) or #msg) + SIGLEN <= 200 then
        out = msg .. SIG
    end
    local sent = false
    if TextChatService.ChatVersion == Enum.ChatVersion.TextChatService then
        local channels = TextChatService:FindFirstChild("TextChannels")
        local channel = channels and channels:FindFirstChild("RBXGeneral")
        if channel then
            sent = pcall(function() channel:SendAsync(out) end)
        end
    end
    if not sent then
        local events = ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
        local say = events and events:FindFirstChild("SayMessageRequest")
        if say then
            sent = pcall(function() say:FireServer(out, "All") end)
        end
    end
    if sent and not silent then announceLocal(msg) end
    return sent
end

local function nearestPlayer()
    local my = getHRP(char())
    if not my then return nil end
    local best, bestDist = nil, math.huge
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= plr then
            local th = getHRP(p.Character)
            if th then
                local d = (th.Position - my.Position).Magnitude
                if d < bestDist then best, bestDist = p, d end
            end
        end
    end
    return best
end

----------------------------------------------------------------------
-- Music
----------------------------------------------------------------------
local bgMusic
local function setupMusic()
    pcall(function()
        bgMusic = Instance.new("Sound")
        bgMusic.Name = "DonationBotMusic"
        bgMusic.SoundId = "rbxassetid://" .. MUSIC_ID
        bgMusic.Looped = true
        bgMusic.Volume = CONFIG.MusicVolume
        bgMusic.Parent = SoundService
        if CONFIG.Music then bgMusic:Play() end
    end)
end

local function refreshMusic()
    if not bgMusic then return end
    pcall(function()
        bgMusic.Volume = CONFIG.MusicVolume
        if CONFIG.Music then
            if not bgMusic.IsPlaying then bgMusic:Play() end
        else
            bgMusic:Pause()
        end
    end)
end

task.spawn(function()
    while S.alive do
        if CONFIG.Music and bgMusic and not bgMusic.IsPlaying then
            pcall(function() bgMusic:Play() end)
        end
        task.wait(3)
    end
end)

----------------------------------------------------------------------
-- Clientside text to speech (local player only, no queue so no delay)
----------------------------------------------------------------------
local ttsInst, ttsOut, ttsWire

local function setupTTS()
    pcall(function()
        ttsInst = Instance.new("AudioTextToSpeech")
        ttsInst.Name = "DonationBotTTS"
        ttsInst.VoiceId = tostring(CONFIG.VoiceNum)
        ttsInst.Parent = SoundService

        ttsOut = Instance.new("AudioDeviceOutput")
        ttsOut.Name = "DonationBotOut"
        ttsOut.Parent = SoundService

        ttsWire = Instance.new("Wire")
        ttsWire.SourceInstance = ttsInst
        ttsWire.TargetInstance = ttsOut
        ttsWire.Parent = SoundService
    end)
end

local function speak(text)
    if not CONFIG.TTS or not ttsInst then return end
    text = tostring(text):gsub("<[^>]+>", "")
    if #text == 0 then return end
    pcall(function() ttsInst:Pause() end)
    pcall(function() ttsInst.VoiceId = tostring(CONFIG.VoiceNum) end)
    pcall(function() ttsInst.Text = text end)
    pcall(function() ttsInst.TimePosition = 0 end)
    pcall(function() ttsInst:Play() end)
end

local recentLocal = {}
announceLocal = function(text)
    text = stripZW(tostring(text):gsub("<[^>]+>", ""))
    if #text == 0 then return end
    local key = text:lower()
    local now = os.clock()
    if recentLocal[key] and now - recentLocal[key] < 10 then return end
    recentLocal[key] = now
    for k, t in pairs(recentLocal) do
        if now - t > 20 then recentLocal[k] = nil end
    end
    sceneSay("local", text)
    speak(text)
end

----------------------------------------------------------------------
-- Network ownership / desync + spam teleport
----------------------------------------------------------------------
local function boostNetwork()
    pcall(function() settings().Physics.AllowSleep = false end)
    pcall(function() settings().Network.IncomingReplicationLag = 0 end)
    pcall(function() plr.SimulationRadius = math.huge end)
    pcall(function() plr.MaximumSimulationRadius = math.huge end)
    if sethiddenproperty then
        pcall(function() sethiddenproperty(plr, "SimulationRadius", math.huge) end)
        pcall(function() sethiddenproperty(plr, "MaximumSimulationRadius", math.huge) end)
    end
end

pcall(function()
    if setfflag then setfflag("S2PhysicsSenderRate", "2147483647") end
end)

local predVel, lastTPos, lastT = Vector3.zero, nil, nil
local leadCache = 0.2

local function getLead()
    if CONFIG.LeadMs > 0 then return CONFIG.LeadMs / 1000 end
    local ping = 0.1
    pcall(function() ping = plr:GetNetworkPing() end)
    return math.clamp(ping + 0.1, 0.08, 0.5)
end

track(RunService.Heartbeat:Connect(function(dt)
    leadCache = getLead()
    local t = S.lockTarget
    local th = t and getHRP(t.Character)
    if not th then
        predVel, lastTPos, lastT = Vector3.zero, nil, nil
        return
    end
    if t ~= lastT then
        lastT, lastTPos, predVel = t, nil, Vector3.zero
    end
    local pos = th.Position
    if lastTPos and dt > 0 then
        local delta = pos - lastTPos
        if delta.Magnitude > 40 then
            predVel = Vector3.zero
        else
            predVel = predVel:Lerp(delta / dt, math.min(dt * 14, 1))
        end
    end
    lastTPos = pos
end))

local function lockStep()
    local target = S.lockTarget
    if not target then return end
    local my = getHRP(char())
    local th = getHRP(target.Character)
    if not my or not th then return end

    -- predict where the target is on the server, then glue to that spot
    local vel = th.AssemblyLinearVelocity
    if vel.Magnitude < 1 then vel = predVel end
    if vel.Magnitude > 90 then vel = vel.Unit * 90 end

    local ahead = th.Position + vel * leadCache
    local pos = ahead + th.CFrame.LookVector * CONFIG.FrontDistance
    my.CFrame = CFrame.lookAt(pos, Vector3.new(ahead.X, pos.Y, ahead.Z))
    my.AssemblyLinearVelocity = vel
    my.AssemblyAngularVelocity = Vector3.zero
end

local function spamTP()
    if not S.lockTarget then return end
    for _ = 1, CONFIG.TPBurst do
        lockStep()
    end
end

track(RunService.Stepped:Connect(spamTP))
track(RunService.PreSimulation:Connect(spamTP))
track(RunService.PostSimulation:Connect(spamTP))
track(RunService.RenderStepped:Connect(spamTP))
track(RunService.Heartbeat:Connect(function()
    spamTP()
    if S.lockTarget then boostNetwork() end
end))

task.spawn(function()
    while S.alive do
        if S.lockTarget then
            spamTP()
            task.wait()
        else
            task.wait(0.1)
        end
    end
end)

track(RunService.Stepped:Connect(function()
    if not (S.lockTarget and CONFIG.Noclip) then return end
    local c = char()
    if not c then return end
    for _, p in ipairs(c:GetDescendants()) do
        if p:IsA("BasePart") and p.CanCollide then p.CanCollide = false end
    end
end))

track(RunService.Heartbeat:Connect(function()
    if not CONFIG.AntiSit then return end
    local hum = getHum(char())
    if not hum then return end
    if hum.Sit then hum.Sit = false end
    if hum:GetState() == Enum.HumanoidStateType.Seated then
        hum:ChangeState(Enum.HumanoidStateType.GettingUp)
    end
    if hum:GetStateEnabled(Enum.HumanoidStateType.Seated) then
        pcall(function() hum:SetStateEnabled(Enum.HumanoidStateType.Seated, false) end)
    end
end))

track(plr.Idled:Connect(function()
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end))

----------------------------------------------------------------------
-- Donation detection (leaderstats, attributes, system chat, GUI popups)
----------------------------------------------------------------------
local function registerDonation(donor, amount, source)
    local now = os.clock()

    if S.pending then
        if donor and not S.pending.donor then S.pending.donor = donor end
        if amount and not S.pending.amount then
            S.pending.amount = amount
            S.raised = S.raised + amount
            statsRefresh()
        end
        return
    end

    if now - S.lastDonation < 6 then return end

    S.lastDonation = now
    S.donations = S.donations + 1
    if amount then S.raised = S.raised + amount end
    S.pending = {amount = amount, donor = donor, time = now, source = source}
    logLine("Donation received" .. (amount and (" (+" .. amount .. ")") or "") .. " via " .. source)
    statsRefresh()
    celebrateHook(amount)
end

local function stripTags(s) return (tostring(s):gsub("<[^>]+>", "")) end

local function parseDonationText(raw)
    local text = stripTags(raw)
    local lower = text:lower()

    local hit = false
    for _, w in ipairs({"donat", "tipped", "gifted", "sent you", "gave you", "tip of"}) do
        if lower:find(w, 1, true) then hit = true break end
    end
    if not hit then return end

    local mentionsMe = lower:find(plr.Name:lower(), 1, true)
        or lower:find(plr.DisplayName:lower(), 1, true)
        or lower:find("to you", 1, true)
        or lower:find("you received", 1, true)
    if not mentionsMe then return end

    local donor, bestPos = nil, math.huge
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= plr then
            local a = lower:find(p.Name:lower(), 1, true)
            local b = lower:find(p.DisplayName:lower(), 1, true)
            local pos = math.min(a or math.huge, b or math.huge)
            if pos < bestPos then bestPos, donor = pos, p end
        end
    end

    local amt = text:match("(%d[%d,]*)%s*[Rr][Oo][Bb][Uu][Xx]")
        or text:match("[Rr]%$%s*(%d[%d,]*)")
        or text:match("%f[%d](%d[%d,]*)%f[%D]")
    amt = amt and tonumber((amt:gsub(",", "")))

    return donor, amt
end

local STAT_WORDS = {"rais", "donat", "dono", "tip", "earn", "receiv", "robux"}
local function statMatches(name)
    name = name:lower()
    for _, w in ipairs(STAT_WORDS) do
        if name:find(w, 1, true) then return true end
    end
    return false
end

task.spawn(function()
    local ls = plr:WaitForChild("leaderstats", 60)
    if not ls then return end
    task.wait(1)

    local cands, hasRaised = {}, false
    for _, v in ipairs(ls:GetChildren()) do
        if (v:IsA("IntValue") or v:IsA("NumberValue")) and statMatches(v.Name) then
            table.insert(cands, v)
            if v.Name:lower():find("rais", 1, true) then hasRaised = true end
        end
    end

    local function connectStat(v)
        local last = v.Value
        track(v:GetPropertyChangedSignal("Value"):Connect(function()
            local now = v.Value
            if now > last then registerDonation(nil, now - last, "stats") end
            last = now
            gameRaisedRefresh()
        end))
    end

    for _, v in ipairs(cands) do
        if not hasRaised or v.Name:lower():find("rais", 1, true) then
            if v.Name:lower():find("rais", 1, true) then S.gameStat = v end
            connectStat(v)
        end
    end
    gameRaisedRefresh()

    track(ls.ChildAdded:Connect(function(v)
        task.wait(0.2)
        if (v:IsA("IntValue") or v:IsA("NumberValue")) and statMatches(v.Name) then
            if not hasRaised or v.Name:lower():find("rais", 1, true) then connectStat(v) end
        end
    end))
end)

local attrLast = {}
for k, v in pairs(plr:GetAttributes()) do
    if type(v) == "number" then attrLast[k] = v end
end
track(plr.AttributeChanged:Connect(function(name)
    local v = plr:GetAttribute(name)
    if type(v) ~= "number" or not statMatches(name) then return end
    local last = attrLast[name]
    attrLast[name] = v
    if last and v > last then registerDonation(nil, v - last, "attribute") end
end))

local function handleSystemText(text)
    local donor, amt = parseDonationText(text)
    if donor or amt then registerDonation(donor, amt, "chat") end
end

if TextChatService.ChatVersion == Enum.ChatVersion.TextChatService then
    track(TextChatService.MessageReceived:Connect(function(message)
        local src = message.TextSource
        pcall(ownerOnMessage, message)
        if src and src.UserId == plr.UserId then
            local isTyped = GRP.ownerId == plr.UserId and stripZW(message.Text):sub(1, 1) == ";"
            if not isCommandText(message.Text) and not isTyped then announceLocal(message.Text) end
        elseif src then
            local t = S.lockTarget
            if t and src.UserId == t.UserId then sceneSay("target", stripZW(message.Text)) end
        else
            handleSystemText(message.Text)
        end
    end))
else
    track(plr.Chatted:Connect(function(m) announceLocal(m) end))
    local events = ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
    local done = events and events:FindFirstChild("OnMessageDoneFiltering")
    if done then
        track(done.OnClientEvent:Connect(function(data)
            local from = data and data.FromSpeaker
            if not (data and data.Message) then return end
            if from == plr.Name then return end
            if from and from ~= "" and Players:FindFirstChild(tostring(from)) then
                local t = S.lockTarget
                if t and t.Name == from then sceneSay("target", stripZW(data.Message)) end
            else
                handleSystemText(data.Message)
            end
        end))
    end
end

local function checkLabel(l)
    local ok, t = pcall(function() return l.Text end)
    if not ok or type(t) ~= "string" or #t < 6 then return end
    local lower = t:lower()
    if lower:find("donated", 1, true) or lower:find("tipped", 1, true) then
        handleSystemText(t)
    end
end

task.spawn(function()
    local pg = plr:WaitForChild("PlayerGui", 30)
    if not pg then return end
    track(pg.DescendantAdded:Connect(function(d)
        if d:IsA("TextLabel") then
            if d:IsDescendantOf(CoreGui) then return end
            task.defer(checkLabel, d)
            pcall(function()
                d:GetPropertyChangedSignal("Text"):Connect(function() checkLabel(d) end)
            end)
        end
    end))
end)

----------------------------------------------------------------------
-- Server hop
----------------------------------------------------------------------
local function httpGet(url)
    local ok, res = pcall(function() return game:HttpGet(url) end)
    if ok and res then return res end
    local req = request or http_request or (syn and syn.request)
    if req then
        local ok2, r = pcall(function() return req({Url = url, Method = "GET"}) end)
        if ok2 and r then return r.Body end
    end
end

local function loadVisited()
    local data = {}
    if isfile and readfile and isfile(VISITED_FILE) then
        pcall(function() data = HttpService:JSONDecode(readfile(VISITED_FILE)) end)
    end
    local now = os.time()
    for id, t in pairs(data) do
        if type(t) ~= "number" or now - t > 1800 then data[id] = nil end
    end
    return data
end

local function saveVisited(data)
    if writefile then
        pcall(function() writefile(VISITED_FILE, HttpService:JSONEncode(data)) end)
    end
end

local function queueSelf()
    local q = queue_on_teleport or (syn and syn.queue_on_teleport) or (fluxus and fluxus.queue_on_teleport)
    if not q then return end
    local src
    if CONFIG.ScriptURL ~= "" then
        src = ('loadstring(game:HttpGet("%s"))()'):format(CONFIG.ScriptURL)
    elseif isfile and isfile(SCRIPT_FILE) then
        src = ('loadstring(readfile("%s"))()'):format(SCRIPT_FILE)
    end
    if src then
        pcall(q, ('if not (isfile and isfile("%s")) then %s end'):format(OFF_FILE, src))
    end
end

-- queue once per load so every teleport (hop or game teleport) re-runs and auto-starts the bot
if delfile and isfile and isfile(OFF_FILE) then pcall(delfile, OFF_FILE) end
queueSelf()

local function serverHop()
    if S.hopping then return end
    S.hopping = true
    local placeId = game.PlaceId
    local visited = loadVisited()
    visited[game.JobId] = os.time()
    saveVisited(visited)
    saveStats()
    logLine("Server hopping")

    local cursor = ""
    for _ = 1, 6 do
        local url = ("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Desc&limit=100%s")
            :format(placeId, cursor ~= "" and ("&cursor=" .. cursor) or "")
        local body = httpGet(url)
        if body then
            local ok, data = pcall(function() return HttpService:JSONDecode(body) end)
            if ok and data and data.data then
                local choices = {}
                for _, s in ipairs(data.data) do
                    if s.id ~= game.JobId and not visited[s.id] and s.playing and s.maxPlayers
                        and s.playing >= CONFIG.MinPlayers and s.playing < s.maxPlayers - 1 then
                        table.insert(choices, s)
                    end
                end
                if #choices > 0 then
                    local pick2 = choices[rng:NextInteger(1, math.min(#choices, 15))]
                    TeleportService:TeleportToPlaceInstance(placeId, pick2.id, plr)
                    task.delay(20, function() S.hopping = false end)
                    return true
                end
                cursor = data.nextPageCursor or ""
                if cursor == "" then break end
            end
        end
        task.wait(1.5)
    end
    TeleportService:Teleport(placeId, plr)
    task.delay(20, function() S.hopping = false end)
    return false
end

track(TeleportService.TeleportInitFailed:Connect(function()
    S.hopping = false
    if S.running and CONFIG.AutoHop then
        task.wait(3)
        serverHop()
    end
end))

----------------------------------------------------------------------
-- Bot logic
----------------------------------------------------------------------
local function pickTarget()
    local cands, waiting = {}, 0
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= plr and not S.visited[p.UserId] then
            if CONFIG.PremiumOnly and p.MembershipType ~= Enum.MembershipType.Premium then
                S.visited[p.UserId] = true
            elseif p.Character and getHRP(p.Character) then
                table.insert(cands, p)
            else
                waiting = waiting + 1
            end
        end
    end
    if #cands == 0 then return nil, waiting end
    if CONFIG.PremiumFirst then
        local prem = {}
        for _, p in ipairs(cands) do
            if p.MembershipType == Enum.MembershipType.Premium then table.insert(prem, p) end
        end
        if #prem > 0 then cands = prem end
    end
    return cands[rng:NextInteger(1, #cands)], waiting
end

local function processDonation()
    local d = S.pending
    if not d then return end

    if not d.donor then
        local t0 = os.clock()
        while os.clock() - t0 < 1.2 and not d.donor and S.alive do task.wait(0.05) end
    end
    S.pending = nil

    local donor = d.donor
    if not donor or not donor.Parent then donor = S.lockTarget or nearestPlayer() end

    table.insert(S.history, {
        name = donor and (donor.DisplayName .. " (@" .. donor.Name .. ")") or "Unknown",
        amount = d.amount or 0,
        time = os.time(),
    })
    while #S.history > 40 do table.remove(S.history, 1) end
    statsRefresh()
    bannerHook(("💸 Donation from %s: +%s R$"):format(donor and donor.DisplayName or "someone", tostring(d.amount or "?")))

    if donor then
        S.visited[donor.UserId] = true
        S.lockTarget = donor
        setTarget("Thanking " .. donor.DisplayName)
        setStatus("Donation received!")
        logLine("Thanking " .. donor.DisplayName)
        equipTool()
        sendChat(buildThanks(donor, d.amount))
        task.wait(2.5)
    end
end

local function waitWindow(seconds, target)
    local t0 = os.clock()
    local lastEquip, followed = 0, false
    while S.running and S.alive and os.clock() - t0 < seconds do
        if S.pending then return "donated" end
        if not target.Parent then return "left" end
        local elapsed = os.clock() - t0
        if CONFIG.FollowUp and not followed and elapsed > seconds * 0.55 then
            followed = true
            sendChat(variation(pick(FOLLOWUPS)))
        end
        if os.clock() - lastEquip > 2 then
            equipTool()
            lastEquip = os.clock()
        end
        setStatus(("Waiting for donation (%ds)"):format(math.ceil(seconds - elapsed)))
        task.wait(0.1)
    end
    return S.pending and "donated" or "timeout"
end

local function mainLoop()
    while S.running and S.alive do
        equipTool()
        if S.pending then processDonation() end

        local target, waiting = pickTarget()
        if not target then
            S.lockTarget = nil
            if waiting > 0 and S.noCharRetries < 5 then
                S.noCharRetries = S.noCharRetries + 1
                setStatus("Waiting for players to load")
                task.wait(2)
            elseif CONFIG.AutoHop then
                setTarget("None")
                setStatus("Server finished, hopping")
                serverHop()
                task.wait(25)
            else
                setTarget("None")
                setStatus("Server finished")
                task.wait(3)
            end
        else
            S.noCharRetries = 0
            S.visited[target.UserId] = true
            S.asked = S.asked + 1
            statsRefresh()

            S.lockTarget = target
            local tag = target.MembershipType == Enum.MembershipType.Premium and " [Premium]" or ""
            setTarget(target.DisplayName .. tag)
            setStatus("Spam teleporting to target")
            logLine("Asking " .. target.DisplayName .. tag)
            equipTool()

            sendChat(buildAsk(target))

            local result = waitWindow(CONFIG.WaitAfterAsk, target)
            if result == "donated" then
                processDonation()
            end
        end
    end
    S.lockTarget = nil
end

local uiOnStart = function() end

local function startCore()
    if S.running then return end
    S.running = true
    S.noCharRetries = 0
    uiOnStart()
    task.spawn(mainLoop)
end

-- auto start (independent of the UI so a UI problem can never stop it)
task.spawn(function()
    if not plr.Character then plr.CharacterAdded:Wait() end
    plr.Character:WaitForChild("HumanoidRootPart", 10)
    task.wait(0.5)
    if S.alive and CONFIG.AutoStart and not S.userStopped then startCore() end
    if S.alive and CONFIG.HeadlessOnLoad then
        task.wait(1)
        sendChat("/headless", true)
    end
end)

-- watchdog: if the bot is somehow not running a few seconds after load, start it
task.delay(6, function()
    if S.alive and CONFIG.AutoStart and not S.running and not S.userStopped then
        startCore()
    end
end)

----------------------------------------------------------------------
-- UI
----------------------------------------------------------------------
local THEME = {
    bg = Color3.fromRGB(14, 14, 20),
    card = Color3.fromRGB(25, 25, 35),
    card2 = Color3.fromRGB(37, 37, 52),
    text = Color3.fromRGB(236, 236, 246),
    sub = Color3.fromRGB(145, 145, 168),
    accent = Color3.fromRGB(99, 102, 241),
    good = Color3.fromRGB(52, 199, 120),
    bad = Color3.fromRGB(232, 84, 84),
}

local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local function corner(o, r)
    new("UICorner", {CornerRadius = UDim.new(0, r or 8)}, o)
end

if getgenv and getgenv().DonationBotGui then
    pcall(function() getgenv().DonationBotGui:Destroy() end)
end
if getgenv and getgenv().DonationBotBlack then
    pcall(function() getgenv().DonationBotBlack:Destroy() end)
end

local blackGui = new("ScreenGui", {
    Name = "DonationBotBlack", ResetOnSpawn = false, IgnoreGuiInset = true,
    DisplayOrder = 1, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})
pcall(function() blackGui.Parent = CoreGui end)
if not blackGui.Parent then blackGui.Parent = plr:WaitForChild("PlayerGui") end
if getgenv then getgenv().DonationBotBlack = blackGui end

local blackFrame = new("Frame", {
    Size = UDim2.new(1, 0, 1, 0),
    BackgroundColor3 = Color3.new(0, 0, 0),
    BorderSizePixel = 0,
    Active = false,
    Visible = CONFIG.BlackScreen,
}, blackGui)

local gui = new("ScreenGui", {Name = "DonationBotUI", ResetOnSpawn = false, DisplayOrder = 2, ZIndexBehavior = Enum.ZIndexBehavior.Sibling})
pcall(function() gui.Parent = CoreGui end)
if not gui.Parent then gui.Parent = plr:WaitForChild("PlayerGui") end
if getgenv then getgenv().DonationBotGui = gui end

if CONFIG.Disable3D then
    pcall(function() RunService:Set3dRenderingEnabled(false) end)
end

----------------------------------------------------------------------
-- FX: loud alert sound, falling robux, donation banner
----------------------------------------------------------------------
if getgenv and getgenv().DonationBotFX then
    pcall(function() getgenv().DonationBotFX:Destroy() end)
end

local fxGui = new("ScreenGui", {
    Name = "DonationBotFX", ResetOnSpawn = false, IgnoreGuiInset = true,
    DisplayOrder = 5, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})
pcall(function() fxGui.Parent = CoreGui end)
if not fxGui.Parent then fxGui.Parent = plr:WaitForChild("PlayerGui") end
if getgenv then getgenv().DonationBotFX = fxGui end

local ALERT_SOUND_ID = "rbxassetid://79392333090964"

task.spawn(function()
    pcall(function()
        local s = Instance.new("Sound")
        s.SoundId = ALERT_SOUND_ID
        game:GetService("ContentProvider"):PreloadAsync({s})
        s:Destroy()
    end)
end)

local function playAlertSound()
    if not CONFIG.AlertSound then return end
    pcall(function()
        local s = Instance.new("Sound")
        s.Name = "DonationBotAlert"
        s.SoundId = ALERT_SOUND_ID
        s.Volume = CONFIG.AlertVolume
        s.Parent = SoundService
        s.Ended:Connect(function() s:Destroy() end)
        s:Play()
        task.delay(30, function() if s.Parent then s:Destroy() end end)
    end)
end

local RAIN_SYMBOLS = {"R$", "💵", "💸", "R$", "💰"}
local RAIN_COLORS = {
    Color3.fromRGB(72, 220, 120), Color3.fromRGB(255, 214, 10),
    Color3.fromRGB(120, 255, 160), Color3.fromRGB(255, 255, 255),
}
local activeRain = 0

local function spawnBill()
    if activeRain > 220 then return end
    activeRain = activeRain + 1
    local size = rng:NextInteger(22, 46)
    local startX = rng:NextNumber(0, 1)
    local rot = rng:NextInteger(-40, 40)
    local label = new("TextLabel", {
        Size = UDim2.new(0, size * 1.6, 0, size),
        AnchorPoint = Vector2.new(0.5, 1),
        Position = UDim2.new(startX, 0, 0, -10),
        BackgroundTransparency = 1,
        Text = pick(RAIN_SYMBOLS),
        TextColor3 = pick(RAIN_COLORS),
        TextSize = size,
        Font = Enum.Font.GothamBlack,
        Rotation = rot,
        ZIndex = 5,
    }, fxGui)
    local dur = rng:NextNumber(2.2, 4.2)
    local endX = math.clamp(startX + rng:NextNumber(-0.08, 0.08), 0, 1)
    local tw = TweenService:Create(label, TweenInfo.new(dur, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
        Position = UDim2.new(endX, 0, 1, size + 20),
        Rotation = rot + rng:NextInteger(-220, 220),
    })
    tw.Completed:Connect(function()
        activeRain = activeRain - 1
        label:Destroy()
    end)
    tw:Play()
end

local function rainBurst(count)
    task.spawn(function()
        for i = 1, count do
            if not S.alive then return end
            spawnBill()
            if i % 3 == 0 then task.wait(2.2 / (count / 3)) end
        end
    end)
end

local banner = new("TextLabel", {
    Size = UDim2.new(0.9, 0, 0, 52),
    AnchorPoint = Vector2.new(0.5, 0),
    Position = UDim2.new(0.5, 0, 0, -90),
    BackgroundColor3 = Color3.fromRGB(18, 58, 34),
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 17,
    TextWrapped = true,
    Text = "",
    ZIndex = 6,
}, fxGui)
corner(banner, 12)
new("UISizeConstraint", {MaxSize = Vector2.new(400, 80)}, banner)
new("UIStroke", {Color = Color3.fromRGB(52, 199, 120), Thickness = 2}, banner)

local bannerToken = 0
local function showBanner(text)
    bannerToken = bannerToken + 1
    local mine = bannerToken
    banner.Text = text
    banner.Position = UDim2.new(0.5, 0, 0, -90)
    TweenService:Create(banner, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
        Position = UDim2.new(0.5, 0, 0, 18),
    }):Play()
    task.delay(4.5, function()
        if bannerToken == mine then
            TweenService:Create(banner, TweenInfo.new(0.3), {Position = UDim2.new(0.5, 0, 0, -90)}):Play()
        end
    end)
end

celebrateHook = function(amount)
    playAlertSound()
    if CONFIG.RobuxRain then
        rainBurst(50 + math.min(math.floor((amount or 0) / 2), 90))
    end
end
bannerHook = showBanner

----------------------------------------------------------------------
-- Headshot scene on the black screen (typewriter bubbles + beeps)
----------------------------------------------------------------------
local sceneRoot = new("Frame", {
    Name = "Scene", Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1,
    Visible = CONFIG.Scene,
}, blackGui)

local stars = {}
for i = 1, 28 do
    local sz = rng:NextInteger(2, 4)
    local star = new("Frame", {
        Size = UDim2.new(0, sz, 0, sz),
        Position = UDim2.new(rng:NextNumber(), 0, rng:NextNumber(), 0),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
    }, sceneRoot)
    corner(star, 2)
    stars[i] = {obj = star, speed = rng:NextNumber(0.6, 2.2), phase = rng:NextNumber(0, 6.28)}
end

local beepPool, beepIdx = {}, 0
for i = 1, 8 do
    local b = Instance.new("Sound")
    b.Name = "DonationBotBeep"
    b.SoundId = "rbxasset://sounds/electronicpingshort.wav"
    b.Volume = CONFIG.BeepVolume
    b.Parent = SoundService
    beepPool[i] = b
end

local function beep(pitch)
    if CONFIG.BeepVolume <= 0 then return end
    beepIdx = beepIdx % #beepPool + 1
    local b = beepPool[beepIdx]
    pcall(function()
        b.Volume = CONFIG.BeepVolume
        b.PlaybackSpeed = pitch * (0.94 + rng:NextNumber() * 0.12)
        b.TimePosition = 0
        b:Play()
    end)
end

local function computeBase()
    local cam = workspace.CurrentCamera
    local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
    return math.clamp(math.min(vp.X / 480, vp.Y / 330), 0.5, 1.2)
end

local function buildCard(xScale, accent, pitch, phase)
    local holder = new("Frame", {
        Size = UDim2.new(0, 200, 0, 270),
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(xScale, 0, 0.5, 0),
        BackgroundTransparency = 1,
    }, sceneRoot)
    local holderScale = new("UIScale", {Scale = 0}, holder)

    local bubble = new("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        AnchorPoint = Vector2.new(0.5, 1),
        Position = UDim2.new(0.5, 0, 0, 98),
        BackgroundColor3 = Color3.fromRGB(30, 30, 44),
        BorderSizePixel = 0,
        Visible = false,
    }, holder)
    corner(bubble, 12)
    new("UIStroke", {Color = accent, Thickness = 1.5}, bubble)
    new("UIPadding", {
        PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8),
        PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10),
    }, bubble)
    local bubbleScale = new("UIScale", {Scale = 0}, bubble)

    local tail = new("Frame", {
        Size = UDim2.new(0, 12, 0, 12),
        Position = UDim2.new(0.5, -6, 1, 10),
        Rotation = 45,
        BackgroundColor3 = Color3.fromRGB(30, 30, 44),
        BorderSizePixel = 0,
    }, bubble)

    local label = new("TextLabel", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Text = "",
        TextColor3 = Color3.new(1, 1, 1),
        TextSize = 14,
        Font = Enum.Font.GothamMedium,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Center,
        MaxVisibleGraphemes = 0,
        ZIndex = 2,
    }, bubble)

    local ring = new("Frame", {
        Size = UDim2.new(0, 110, 0, 110),
        AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.new(0.5, 0, 0, 106),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0,
    }, holder)
    new("UICorner", {CornerRadius = UDim.new(1, 0)}, ring)
    local ringScale = new("UIScale", {Scale = 1}, ring)
    local gradient = new("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, accent),
            ColorSequenceKeypoint.new(0.5, Color3.new(1, 1, 1)),
            ColorSequenceKeypoint.new(1, accent),
        }),
    }, ring)

    local glow = new("UIStroke", {
        Color = Color3.fromRGB(70, 255, 120),
        Thickness = 0,
        Transparency = 1,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, ring)

    local image = new("ImageLabel", {
        Size = UDim2.new(1, -8, 1, -8),
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        BackgroundColor3 = Color3.fromRGB(20, 20, 30),
        BorderSizePixel = 0,
        Image = "",
        ScaleType = Enum.ScaleType.Crop,
    }, ring)
    new("UICorner", {CornerRadius = UDim.new(1, 0)}, image)

    local nameLabel = new("TextLabel", {
        Size = UDim2.new(1, 0, 0, 22),
        Position = UDim2.new(0, 0, 0, 222),
        BackgroundTransparency = 1,
        Text = "",
        TextColor3 = Color3.new(1, 1, 1),
        Font = Enum.Font.GothamBold,
        TextSize = 17,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, holder)

    local userLabel = new("TextLabel", {
        Size = UDim2.new(1, 0, 0, 18),
        Position = UDim2.new(0, 0, 0, 245),
        BackgroundTransparency = 1,
        Text = "",
        TextColor3 = THEME.sub,
        Font = Enum.Font.GothamMedium,
        TextSize = 12,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, holder)

    return {
        holder = holder, holderScale = holderScale,
        bubble = bubble, bubbleScale = bubbleScale, label = label,
        ring = ring, ringScale = ringScale, gradient = gradient, image = image,
        nameLabel = nameLabel, userLabel = userLabel,
        visible = false, player = nil, base = computeBase(),
        queue = {}, typing = false, speaking = false,
        msgToken = 0, bubbleToken = 0, swapToken = 0,
        pitch = pitch, phase = phase,
        glow = glow, normalSeq = gradient.Color,
        level = 0, voiceToken = 0, greenOn = false,
    }
end

local localCard = buildCard(0.2, THEME.accent, 1.5, 0)
local targetCard = buildCard(0.8, THEME.good, 1.15, 1.6)

local GREEN_SEQ = ColorSequence.new({
    ColorSequenceKeypoint.new(0, Color3.fromRGB(40, 220, 90)),
    ColorSequenceKeypoint.new(0.5, Color3.fromRGB(190, 255, 205)),
    ColorSequenceKeypoint.new(1, Color3.fromRGB(40, 220, 90)),
})

local function clearVoice(card)
    card.voiceToken = card.voiceToken + 1
    for _, k in ipairs({"analyzer", "wire"}) do
        if card[k] then
            pcall(function() card[k]:Destroy() end)
            card[k] = nil
        end
    end
    card.level = 0
    card.greenOn = false
    pcall(function()
        card.gradient.Color = card.normalSeq
        card.glow.Thickness = 0
        card.glow.Transparency = 1
    end)
end

local function attachVoice(card, player)
    local my = card.voiceToken
    if not player then return end
    task.spawn(function()
        local tries = 0
        while S.alive and my == card.voiceToken and tries < 90 do
            local input = player:FindFirstChildWhichIsA("AudioDeviceInput", true)
            if input then
                local an, w
                pcall(function()
                    an = Instance.new("AudioAnalyzer")
                    an.Name = "DonationBotAnalyzer"
                    pcall(function() an.SpectrumEnabled = false end)
                    an.Parent = SoundService
                    w = Instance.new("Wire")
                    w.SourceInstance = input
                    w.TargetInstance = an
                    w.Parent = SoundService
                end)
                if an and w then
                    if my == card.voiceToken then
                        card.analyzer, card.wire = an, w
                    else
                        pcall(function() an:Destroy() end)
                        pcall(function() w:Destroy() end)
                    end
                    return
                end
            end
            tries = tries + 1
            task.wait(1)
        end
    end)
end

local function resetCard(card)
    card.msgToken = card.msgToken + 1
    card.bubbleToken = card.bubbleToken + 1
    card.queue = {}
    card.speaking = false
    card.bubble.Visible = false
    card.bubbleScale.Scale = 0
    card.label.MaxVisibleGraphemes = 0
end

local function pump(card)
    if card.typing then return end
    card.typing = true
    task.spawn(function()
        while S.alive and #card.queue > 0 do
            local my = card.msgToken
            local msg = table.remove(card.queue, 1)

            card.bubbleToken = card.bubbleToken + 1
            card.label.Text = msg
            card.label.MaxVisibleGraphemes = 0
            card.bubble.Visible = true
            card.bubbleScale.Scale = 0.4
            TweenService:Create(card.bubbleScale, TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = 1}):Play()
            task.wait(0.15)

            local n = utf8.len(msg) or #msg
            card.speaking = true
            for i = 1, n do
                if my ~= card.msgToken or not S.alive then break end
                card.label.MaxVisibleGraphemes = i
                local ok, cp = pcall(function() return utf8.codepoint(msg, utf8.offset(msg, i)) end)
                if not (ok and (cp == 32 or cp == 10)) then beep(card.pitch) end
                local d = 0.038
                if ok and (cp == 44 or cp == 46 or cp == 33 or cp == 63) then d = 0.13 end
                task.wait(d)
            end
            card.speaking = false
            if my ~= card.msgToken then break end
            card.label.MaxVisibleGraphemes = -1

            local hold = math.clamp(1.2 + n * 0.035, 2, 6)
            local t0 = os.clock()
            while S.alive and my == card.msgToken and os.clock() - t0 < hold and #card.queue == 0 do
                task.wait(0.1)
            end
            if my ~= card.msgToken then break end

            if #card.queue == 0 then
                local tok = card.bubbleToken
                TweenService:Create(card.bubbleScale, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.In), {Scale = 0}):Play()
                task.wait(0.22)
                if tok == card.bubbleToken and my == card.msgToken then card.bubble.Visible = false end
            end
        end
        card.typing = false
        card.speaking = false
        if S.alive and #card.queue > 0 then pump(card) end
    end)
end

local function cardSay(card, text)
    text = stripTags(stripZW(text))
    text = text:gsub("%s+", " ")
    text = text:match("^%s*(.-)%s*$") or ""
    if #text == 0 then return end
    if (utf8.len(text) or #text) > 140 then
        local off = utf8.offset(text, 138)
        text = (off and text:sub(1, off - 1) or text:sub(1, 137)) .. "..."
    end
    if #card.queue >= 3 then table.remove(card.queue, 1) end
    table.insert(card.queue, text)
    pump(card)
end

local function cardSwap(card, player)
    card.swapToken = card.swapToken + 1
    local my = card.swapToken
    resetCard(card)
    clearVoice(card)
    task.spawn(function()
        if card.visible then
            card.visible = false
            card.player = nil
            TweenService:Create(card.holderScale, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.In), {Scale = 0}):Play()
            task.wait(0.25)
        end
        if my ~= card.swapToken or not S.alive then return end
        if not player or not player.Parent then return end

        card.image.Image = ("rbxthumb://type=AvatarHeadShot&id=%d&w=420&h=420"):format(player.UserId)
        card.nameLabel.Text = player.DisplayName
        card.userLabel.Text = "@" .. player.Name .. (player.MembershipType == Enum.MembershipType.Premium and "  ⭐" or "")
        card.player = player
        card.visible = true
        attachVoice(card, player)
        card.holderScale.Scale = 0
        TweenService:Create(card.holderScale, TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = card.base}):Play()
    end)
end

sceneSay = function(who, text)
    if not CONFIG.Scene then return end
    if who == "local" then
        if localCard.visible then cardSay(localCard, text) end
    elseif who == "target" then
        if targetCard.visible and targetCard.player == S.lockTarget then
            cardSay(targetCard, text)
        end
    end
end

local function applyBase()
    local b = computeBase()
    for _, card in ipairs({localCard, targetCard}) do
        card.base = b
        if card.visible then card.holderScale.Scale = b end
    end
end
do
    local cam = workspace.CurrentCamera
    if cam then track(cam:GetPropertyChangedSignal("ViewportSize"):Connect(applyBase)) end
end

local sceneClock = os.clock()
track(RunService.Heartbeat:Connect(function(dt)
    if not CONFIG.Scene then return end
    local t = os.clock() - sceneClock
    for _, st in ipairs(stars) do
        st.obj.BackgroundTransparency = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t * st.speed + st.phase))
    end
    for _, card in ipairs({localCard, targetCard}) do
        if card.visible then
            local raw = 0
            if card.analyzer then
                local ok, v = pcall(function() return card.analyzer.PeakLevel end)
                if ok and type(v) == "number" then raw = v end
            end
            card.level = card.level + (raw - card.level) * math.min(dt * 18, 1)
            local talking = card.level > 0.02

            local typingPulse = card.speaking and (1 + math.sin(t * 20) * 0.05) or 1
            local voiceScale = 1 + math.clamp(card.level * 2.2, 0, 0.42)
            card.ringScale.Scale = math.max(typingPulse, voiceScale)

            card.ring.Position = UDim2.new(0.5, 0, 0, 106 + math.sin(t * 2 + card.phase) * 4)
            card.gradient.Rotation = (card.gradient.Rotation + dt * 90) % 360

            if talking ~= card.greenOn then
                card.greenOn = talking
                card.gradient.Color = talking and GREEN_SEQ or card.normalSeq
            end
            card.glow.Thickness = talking and (3 + math.clamp(card.level * 16, 0, 12)) or 0
            card.glow.Transparency = talking and (1 - math.clamp(card.level * 3, 0.25, 0.95)) or 1
        end
    end
end))

cardSwap(localCard, plr)

task.spawn(function()
    local current = nil
    while S.alive do
        if S.lockTarget ~= current then
            current = S.lockTarget
            cardSwap(targetCard, current)
        end
        task.wait(0.1)
    end
end)

----------------------------------------------------------------------
-- OWNER COMMANDS (group owner only)
-- Script users are detected through the invisible chat signature.
-- Commands are only obeyed when they come from the group owner AND
-- the receiver is also in the group. Everything here is a harmless prank:
-- the "ban" is just a fake screen that closes by itself.
----------------------------------------------------------------------
local OWN = {
    users = {},         -- [userId] = last time a script signature was seen
    inGroup = {},       -- [userId] = cached IsInGroup result
    seen = {},          -- [nonce] = time (replay protection)
    selected = nil,     -- selected userId in the panel
    reasonIdx = 1,
    panel = nil,
    fakeGui = nil,
    rows = {},
    reasons = {
        "Excessive swag detected",
        "Being way too generous",
        "Failed the vibe check",
        "Unauthorized fun",
        "Chat spam (the irony)",
        "Too cool for this server",
        "Exploiting good vibes",
        "Skill issue",
    },
}

function OWN.isOwner()
    return GRP.ownerId ~= nil and plr.UserId == GRP.ownerId
end

function OWN.checkGroup(p)
    local c = OWN.inGroup[p.UserId]
    if c == nil then
        local ok, inG = pcall(function() return p:IsInGroup(GRP.id) end)
        c = ok and inG or false
        OWN.inGroup[p.UserId] = c
    end
    return c
end

---------------------------------------------------------------- fake ban screen (receiver side)
function OWN.closeFake()
    if OWN.fakeGui then
        pcall(function() OWN.fakeGui:Destroy() end)
        OWN.fakeGui = nil
    end
end

function OWN.showFake(kind, reason, preview)
    OWN.closeFake()
    local banned = kind == "B"
    local sg = Instance.new("ScreenGui")
    sg.Name = "DonationBotFakeBan"
    sg.ResetOnSpawn = false
    sg.IgnoreGuiInset = true
    sg.DisplayOrder = 250
    sg.Parent = (gethui and gethui()) or CoreGui
    OWN.fakeGui = sg

    local dim = new("Frame", {
        Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0, 0, 0),
        BackgroundTransparency = 1, BorderSizePixel = 0, Active = true,
    }, sg)

    local card = new("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(360, 270), BackgroundColor3 = Color3.fromRGB(32, 34, 40),
        BorderSizePixel = 0,
    }, sg)
    corner(card, 12)
    new("UIStroke", {Color = Color3.fromRGB(232, 84, 84), Thickness = 2}, card)
    local sc = new("UIScale", {Scale = 0.8}, card)

    new("TextLabel", {
        Position = UDim2.fromOffset(18, 16), Size = UDim2.new(1, -36, 0, 28),
        BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 22,
        TextColor3 = Color3.fromRGB(255, 90, 90), TextXAlignment = Enum.TextXAlignment.Left,
        Text = banned and "You have been banned" or "You have been kicked",
    }, card)

    new("TextLabel", {
        Position = UDim2.fromOffset(18, 52), Size = UDim2.new(1, -36, 0, 72),
        BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 14,
        TextColor3 = Color3.fromRGB(215, 218, 230), TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
        Text = (banned and "Reason: " or "Reason: ") .. tostring(reason)
            .. (banned and "\nDuration: forever and ever (jk)" or "\nYou may rejoin... eventually."),
    }, card)

    local note = new("TextLabel", {
        Position = UDim2.fromOffset(18, 128), Size = UDim2.new(1, -36, 0, 54),
        BackgroundColor3 = Color3.fromRGB(45, 48, 58), BorderSizePixel = 0,
        Font = Enum.Font.GothamBold, TextSize = 12, TextWrapped = true,
        TextColor3 = Color3.fromRGB(255, 214, 10),
        Text = "😂 JUST A PRANK from the script owner" .. (preview and " (preview)" or "")
            .. ". Nothing was actually banned or kicked.",
    }, card)
    corner(note, 8)

    local timeLbl = new("TextLabel", {
        Position = UDim2.fromOffset(18, 190), Size = UDim2.new(1, -36, 0, 16),
        BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 11,
        TextColor3 = THEME.sub, TextXAlignment = Enum.TextXAlignment.Left, Text = "",
    }, card)

    local ok = new("TextButton", {
        Position = UDim2.fromOffset(18, 214), Size = UDim2.new(1, -36, 0, 38),
        BackgroundColor3 = THEME.good, BorderSizePixel = 0, AutoButtonColor = true,
        Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = Color3.new(1, 1, 1),
        Text = "Haha ok, dismiss",
    }, card)
    corner(ok, 8)

    TweenService:Create(dim, TweenInfo.new(0.3), {BackgroundTransparency = 0.35}):Play()
    TweenService:Create(sc, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = 1}):Play()

    ok.MouseButton1Click:Connect(function()
        if OWN.fakeGui == sg then OWN.closeFake() end
    end)

    task.spawn(function()
        for i = 20, 1, -1 do
            if OWN.fakeGui ~= sg or not S.alive then return end
            timeLbl.Text = ("Closing automatically in %ds"):format(i)
            task.wait(1)
        end
        if OWN.fakeGui == sg then OWN.closeFake() end
    end)
end

---------------------------------------------------------------- receiving side
function OWN.recordUser(userId)
    OWN.users[userId] = os.clock()
end

-- typed chat commands from the owner, e.g.  ;fakeban all   ;fakeban name 3   ;fakekick name   ;scan   ;clear
-- A command is only obeyed if ALL of these are true:
--   1. the sender's UserId is the real owner of the group
--   2. the owner is currently in this server and is in the group
--   3. this client is in the group too
function OWN.handleText(src, raw, message)
    if not GRP.ownerId then GRP.loadInfo() end
    if not (GRP.ownerId and src.UserId == GRP.ownerId) then return end
    if src.UserId == plr.UserId then return end
    local ownerPlr = Players:GetPlayerByUserId(src.UserId)
    if not ownerPlr then return end
    local okO, ownerIn = pcall(function() return ownerPlr:IsInGroup(GRP.id) end)
    if not (okO and ownerIn) then return end
    local okIn, inG = pcall(function() return plr:IsInGroup(GRP.id) end)
    if not (okIn and inG) then return end

    local okT, ts = pcall(function() return message.Timestamp.UnixTimestamp end)
    if okT and ts and os.time() - ts > 30 then return end
    local key = tostring(message.MessageId or (raw .. tostring(ts)))
    local now = os.clock()
    if OWN.seen[key] and now - OWN.seen[key] < 120 then return end
    OWN.seen[key] = now

    local cmd, a, b = raw:match("^;(%a+)%s*(%S*)%s*(%d*)")
    if not cmd then return end
    cmd = cmd:lower()
    a = (a or ""):lower()

    local function forMe()
        if a == "all" or a == "*" then return true end
        if a == "" then return false end
        return plr.Name:lower():sub(1, #a) == a or plr.DisplayName:lower():sub(1, #a) == a
    end

    if cmd == "scan" then
        task.delay(rng:NextNumber(0.5, 8), function()
            if S.alive then sendChat("✅", true) end
        end)
    elseif cmd == "fakeban" or cmd == "fakekick" then
        if not forMe() then return end
        local reason = OWN.reasons[tonumber(b)] or pick(OWN.reasons)
        logLine("Owner prank: " .. cmd)
        OWN.showFake(cmd == "fakeban" and "B" or "K", reason, false)
    elseif cmd == "clear" then
        if a == "" or forMe() then OWN.closeFake() end
    end
end

ownerOnMessage = function(message)
    if not CONFIG.OwnerPranks then return end
    local src = message.TextSource
    if not src then return end
    do
        local raw = stripZW(message.Text)
        if raw:sub(1, 1) == ";" then
            OWN.handleText(src, raw, message)
            return
        end
    end
    local payload = decodeZW(message.Text)
    if not payload then return end

    -- another copy of the script announcing itself
    if payload == "DB" then
        if src.UserId ~= plr.UserId then OWN.recordUser(src.UserId) end
        return
    end

    -- everything below is an owner command: only the group owner is obeyed
    if not (GRP.ownerId and src.UserId == GRP.ownerId) then return end
    if src.UserId == plr.UserId then return end
    local act, target, ridx, nonce = payload:match("^C,(%a),(%d+),(%d+),(%d+)$")
    if not act then return end

    -- ignore old messages (chat history) and replays
    local okT, ts = pcall(function() return message.Timestamp.UnixTimestamp end)
    if okT and ts and os.time() - ts > 30 then return end
    local now = os.clock()
    if OWN.seen[nonce] and now - OWN.seen[nonce] < 120 then return end
    OWN.seen[nonce] = now

    -- receiver must be in the group too
    local okIn, inG = pcall(function() return plr:IsInGroup(GRP.id) end)
    if not (okIn and inG) then return end
    if target ~= "0" and tonumber(target) ~= plr.UserId then return end

    if act == "S" then
        -- scan: reply with the signature so the owner can see we are here
        task.delay(rng:NextNumber(0.5, 8), function()
            if S.alive then sendChat("✅", true) end
        end)
    elseif act == "B" or act == "K" then
        local reason = OWN.reasons[tonumber(ridx)] or OWN.reasons[1]
        logLine("Owner prank: fake " .. (act == "B" and "ban" or "kick"))
        OWN.showFake(act, reason, false)
    elseif act == "X" then
        OWN.closeFake()
    end
end

---------------------------------------------------------------- sending side (owner only)
function OWN.send(act, targetId)
    if not OWN.isOwner() then return end
    local nonce = rng:NextInteger(1000, 9999)
    local payload = ("C,%s,%d,%d,%d"):format(act, targetId or 0, OWN.reasonIdx, nonce)
    OWN.seen[tostring(nonce)] = os.clock()
    sendChat("👑" .. encodeZW(payload), true, true)
end

function OWN.eligible()
    local list = {}
    for userId in pairs(OWN.users) do
        local p = Players:GetPlayerByUserId(userId)
        if p and p ~= plr and OWN.checkGroup(p) then
            table.insert(list, p)
        end
    end
    table.sort(list, function(a, b) return a.DisplayName:lower() < b.DisplayName:lower() end)
    return list
end

function OWN.refreshPanel()
    local pn = OWN.panel
    if not (pn and pn.gui and pn.gui.Parent) then return end
    local list = OWN.eligible()
    pn.count.Text = ("Script users in group: %d"):format(#list)

    if OWN.selected then
        local still = false
        for _, p in ipairs(list) do if p.UserId == OWN.selected then still = true end end
        if not still then OWN.selected = nil end
    end

    for _, r in pairs(OWN.rows) do pcall(function() r:Destroy() end) end
    OWN.rows = {}
    for i, p in ipairs(list) do
        local sel = OWN.selected == p.UserId
        local row = new("TextButton", {
            Size = UDim2.new(1, 0, 0, 26), LayoutOrder = i,
            BackgroundColor3 = sel and THEME.accent or THEME.card2, BorderSizePixel = 0,
            Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = THEME.text,
            TextXAlignment = Enum.TextXAlignment.Left,
            Text = "  " .. p.DisplayName .. "  (@" .. p.Name .. ")",
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, pn.list)
        corner(row, 6)
        row.MouseButton1Click:Connect(function()
            OWN.selected = (OWN.selected == p.UserId) and nil or p.UserId
            OWN.refreshPanel()
        end)
        OWN.rows[#OWN.rows + 1] = row
    end
    pn.sel.Text = OWN.selected and ("Selected: " .. (Players:GetPlayerByUserId(OWN.selected) and Players:GetPlayerByUserId(OWN.selected).DisplayName or "?")) or "Selected: none (tap a user)"
end

function OWN.buildPanel()
    if OWN.panel or not OWN.isOwner() then return end

    local sg = new("ScreenGui", {
        Name = "DonationBotOwnerPanel", ResetOnSpawn = false, DisplayOrder = 30,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    })
    pcall(function() sg.Parent = (gethui and gethui()) or CoreGui end)
    if not sg.Parent then sg.Parent = plr:WaitForChild("PlayerGui") end

    local crown = new("TextButton", {
        Size = UDim2.fromOffset(42, 42), AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -10, 0, 120), BackgroundColor3 = Color3.fromRGB(255, 190, 40),
        Text = "👑", TextSize = 20, Font = Enum.Font.GothamBold, ZIndex = 10,
    }, sg)
    corner(crown, 21)

    local frame = new("Frame", {
        Size = UDim2.fromOffset(280, 400), AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5), BackgroundColor3 = THEME.bg,
        BorderSizePixel = 0, Visible = false, ClipsDescendants = true,
    }, sg)
    corner(frame, 12)
    new("UIStroke", {Color = Color3.fromRGB(255, 190, 40), Thickness = 1.5}, frame)
    local scale = new("UIScale", {}, frame)
    local function fit()
        local cam = workspace.CurrentCamera
        local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
        scale.Scale = math.clamp(math.min((vp.X - 16) / 280, (vp.Y - 40) / 400), 0.5, 1)
    end
    fit()

    local head = new("TextLabel", {
        Size = UDim2.new(1, -40, 0, 34), Position = UDim2.fromOffset(12, 4),
        BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 14,
        TextColor3 = Color3.fromRGB(255, 200, 70), TextXAlignment = Enum.TextXAlignment.Left,
        Text = "👑 OWNER COMMANDS",
    }, frame)
    local x = new("TextButton", {
        Size = UDim2.fromOffset(24, 24), Position = UDim2.new(1, -32, 0, 8),
        BackgroundColor3 = THEME.card2, Text = "✕", TextColor3 = THEME.text,
        Font = Enum.Font.GothamBold, TextSize = 12,
    }, frame)
    corner(x, 6)

    local count = new("TextLabel", {
        Size = UDim2.new(1, -24, 0, 16), Position = UDim2.fromOffset(12, 38),
        BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 11,
        TextColor3 = THEME.sub, TextXAlignment = Enum.TextXAlignment.Left,
        Text = "Script users in group: 0",
    }, frame)

    local list = new("ScrollingFrame", {
        Size = UDim2.new(1, -24, 0, 130), Position = UDim2.fromOffset(12, 58),
        BackgroundColor3 = THEME.card, BorderSizePixel = 0, ScrollBarThickness = 3,
        CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, frame)
    corner(list, 8)
    new("UIListLayout", {Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder}, list)
    new("UIPadding", {PaddingTop = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4)}, list)

    local sel = new("TextLabel", {
        Size = UDim2.new(1, -24, 0, 16), Position = UDim2.fromOffset(12, 194),
        BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 11,
        TextColor3 = THEME.text, TextXAlignment = Enum.TextXAlignment.Left,
        Text = "Selected: none (tap a user)",
    }, frame)

    local reasonBtn = new("TextButton", {
        Size = UDim2.new(1, -24, 0, 28), Position = UDim2.fromOffset(12, 214),
        BackgroundColor3 = THEME.card2, Font = Enum.Font.GothamMedium, TextSize = 11,
        TextColor3 = THEME.text, TextTruncate = Enum.TextTruncate.AtEnd, Text = "",
    }, frame)
    corner(reasonBtn, 6)
    local function refreshReason()
        reasonBtn.Text = "◂ " .. OWN.reasons[OWN.reasonIdx] .. " ▸"
    end
    refreshReason()
    reasonBtn.MouseButton1Click:Connect(function()
        OWN.reasonIdx = OWN.reasonIdx % #OWN.reasons + 1
        refreshReason()
    end)

    local function mk(text, y, color, x0, w)
        local b = new("TextButton", {
            Size = UDim2.new(w or 1, w and -18 or -24, 0, 32),
            Position = UDim2.new(0, x0 or 12, 0, y),
            BackgroundColor3 = color, BorderSizePixel = 0, Font = Enum.Font.GothamBold,
            TextSize = 12, TextColor3 = Color3.new(1, 1, 1), Text = text,
        }, frame)
        corner(b, 8)
        return b
    end

    local function needSel()
        if not OWN.selected then
            logLine("Owner: pick a user first")
            return false
        end
        return true
    end

    local scanBtn = mk("🔍 Scan for script users", 250, THEME.accent)
    local banBtn = mk("🔨 Fake ban selected", 288, THEME.bad, 12, 0.5)
    local kickBtn = mk("👢 Fake kick selected", 288, Color3.fromRGB(230, 140, 40), 146, 0.5)
    local allBtn = mk("🔨 Fake ban ALL script users", 326, Color3.fromRGB(170, 50, 50))
    local clearBtn = mk("✖ Clear", 364, THEME.card2, 12, 0.5)
    local prevBtn = mk("👁 Preview on me", 364, THEME.card2, 146, 0.5)

    scanBtn.MouseButton1Click:Connect(function()
        OWN.send("S", 0)
        logLine("Owner: scanning for script users")
    end)
    banBtn.MouseButton1Click:Connect(function()
        if needSel() then OWN.send("B", OWN.selected) logLine("Owner: fake ban sent") end
    end)
    kickBtn.MouseButton1Click:Connect(function()
        if needSel() then OWN.send("K", OWN.selected) logLine("Owner: fake kick sent") end
    end)
    allBtn.MouseButton1Click:Connect(function()
        OWN.send("B", 0)
        logLine("Owner: fake ban sent to all script users")
    end)
    clearBtn.MouseButton1Click:Connect(function()
        OWN.send("X", OWN.selected or 0)
    end)
    prevBtn.MouseButton1Click:Connect(function()
        OWN.showFake("B", OWN.reasons[OWN.reasonIdx], true)
    end)

    crown.MouseButton1Click:Connect(function()
        frame.Visible = not frame.Visible
        if frame.Visible then OWN.refreshPanel() end
    end)
    x.MouseButton1Click:Connect(function() frame.Visible = false end)

    OWN.panel = {gui = sg, frame = frame, count = count, list = list, sel = sel}
    OWN.refreshPanel()
    logLine("Owner commands unlocked")
end

function OWN.cleanup()
    OWN.closeFake()
    if OWN.panel then pcall(function() OWN.panel.gui:Destroy() end) end
    OWN.panel = nil
    pcall(function()
        if TextChatService.OnIncomingMessage == OWN.incomingFn then
            TextChatService.OnIncomingMessage = OWN.prevIncoming
        end
    end)
end

-- hide the raw owner command text in chat (installed early so the group hook chains onto it)
pcall(function()
    OWN.prevIncoming = TextChatService.OnIncomingMessage
    OWN.incomingFn = function(msg)
        local props
        if OWN.prevIncoming then
            local ok, r = pcall(OWN.prevIncoming, msg)
            if ok and typeof(r) == "Instance" then props = r end
        end
        local fromOwner = msg.TextSource and GRP.ownerId and msg.TextSource.UserId == GRP.ownerId
        if isCommandText(msg.Text) or (fromOwner and stripZW(msg.Text):sub(1, 1) == ";") then
            props = props or Instance.new("TextChatMessageProperties")
            props.Text = "👑 owner command"
        end
        return props
    end
    TextChatService.OnIncomingMessage = OWN.incomingFn
end)

-- find out who the group owner is, then unlock the panel if that is us
task.spawn(function()
    GRP.loadInfo()
    if S.alive and OWN.isOwner() and CONFIG.OwnerPranks then
        OWN.buildPanel()
    end
end)

task.spawn(function()
    while S.alive do
        task.wait(1.5)
        -- forget users that left / stale cache
        for userId in pairs(OWN.users) do
            if not Players:GetPlayerByUserId(userId) then
                OWN.users[userId] = nil
                OWN.inGroup[userId] = nil
            end
        end
        if OWN.panel and OWN.panel.frame.Visible then pcall(OWN.refreshPanel) end
    end
end)

local FULL_H = 560
local main = new("Frame", {
    Size = UDim2.new(0, 310, 0, FULL_H),
    AnchorPoint = Vector2.new(0.5, 0),
    Position = UDim2.new(0.5, 0, 0, 28),
    BackgroundColor3 = THEME.bg,
    BorderSizePixel = 0,
    ClipsDescendants = true,
}, gui)
corner(main, 12)

local uiScale = new("UIScale", {}, main)
local function fitToScreen()
    local cam = workspace.CurrentCamera
    local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
    local scale = math.min((vp.X - 16) / 310, (vp.Y - 70) / FULL_H)
    uiScale.Scale = math.clamp(scale, 0.45, 1)
end
fitToScreen()
do
    local cam = workspace.CurrentCamera
    if cam then track(cam:GetPropertyChangedSignal("ViewportSize"):Connect(fitToScreen)) end
end
new("UIStroke", {Color = Color3.fromRGB(55, 55, 75), Thickness = 1}, main)

local header = new("Frame", {Size = UDim2.new(1, 0, 0, 44), BackgroundColor3 = THEME.card, BorderSizePixel = 0}, main)
corner(header, 12)
new("Frame", {Size = UDim2.new(1, 0, 0, 12), Position = UDim2.new(0, 0, 1, -12), BackgroundColor3 = THEME.card, BorderSizePixel = 0}, header)

local dot = new("Frame", {Size = UDim2.new(0, 8, 0, 8), Position = UDim2.new(0, 14, 0.5, -4), BackgroundColor3 = THEME.bad, BorderSizePixel = 0}, header)
corner(dot, 4)

new("TextLabel", {
    Size = UDim2.new(1, -110, 1, 0), Position = UDim2.new(0, 30, 0, 0),
    BackgroundTransparency = 1, Text = "Donation Bot v3", TextColor3 = THEME.text,
    Font = Enum.Font.GothamBold, TextSize = 15, TextXAlignment = Enum.TextXAlignment.Left,
}, header)

local minBtn = new("TextButton", {
    Size = UDim2.new(0, 26, 0, 26), Position = UDim2.new(1, -68, 0.5, -13),
    BackgroundColor3 = THEME.card2, Text = "–", TextColor3 = THEME.text,
    Font = Enum.Font.GothamBold, TextSize = 16,
}, header)
corner(minBtn, 6)

local closeBtn = new("TextButton", {
    Size = UDim2.new(0, 26, 0, 26), Position = UDim2.new(1, -36, 0.5, -13),
    BackgroundColor3 = THEME.bad, Text = "✕", TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold, TextSize = 12,
}, header)
corner(closeBtn, 6)

local body = new("ScrollingFrame", {
    Size = UDim2.new(1, 0, 1, -44), Position = UDim2.new(0, 0, 0, 44),
    BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3,
    ScrollBarImageColor3 = THEME.accent, CanvasSize = UDim2.new(0, 0, 0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, main)
new("UIPadding", {PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10), PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10)}, body)
new("UIListLayout", {Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder}, body)

local order = 0
local function nextOrder() order = order + 1 return order end

local statusCard = new("Frame", {Size = UDim2.new(1, 0, 0, 74), BackgroundColor3 = THEME.card, BorderSizePixel = 0, LayoutOrder = nextOrder()}, body)
corner(statusCard, 10)
local statusLabel = new("TextLabel", {
    Size = UDim2.new(1, -20, 0, 22), Position = UDim2.new(0, 10, 0, 8), BackgroundTransparency = 1,
    Text = "Idle", TextColor3 = THEME.text, Font = Enum.Font.GothamBold, TextSize = 13,
    TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
}, statusCard)
local targetLabel = new("TextLabel", {
    Size = UDim2.new(1, -20, 0, 18), Position = UDim2.new(0, 10, 0, 30), BackgroundTransparency = 1,
    Text = "Target: none", TextColor3 = THEME.sub, Font = Enum.Font.Gotham, TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
}, statusCard)
local uptimeLabel = new("TextLabel", {
    Size = UDim2.new(1, -20, 0, 18), Position = UDim2.new(0, 10, 0, 50), BackgroundTransparency = 1,
    Text = "Uptime: 00:00:00", TextColor3 = THEME.sub, Font = Enum.Font.Gotham, TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
}, statusCard)

setStatus = function(t) statusLabel.Text = t end
setTarget = function(t) targetLabel.Text = "Target: " .. t end

task.spawn(function()
    local ticks = 0
    while S.alive do
        local s = math.floor(S.totalBase + (os.clock() - S.started))
        uptimeLabel.Text = ("Uptime: %02d:%02d:%02d"):format(math.floor(s / 3600), math.floor(s / 60) % 60, s % 60)
        ticks = ticks + 1
        if ticks % 15 == 0 then saveStats() end
        task.wait(1)
    end
end)

local statsRow = new("Frame", {Size = UDim2.new(1, 0, 0, 54), BackgroundTransparency = 1, LayoutOrder = nextOrder()}, body)
new("UIListLayout", {FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder}, statsRow)

local function statCard(title, idx)
    local c = new("Frame", {Size = UDim2.new(1 / 3, -6, 1, 0), BackgroundColor3 = THEME.card, BorderSizePixel = 0, LayoutOrder = idx}, statsRow)
    corner(c, 10)
    local v = new("TextLabel", {
        Size = UDim2.new(1, 0, 0, 26), Position = UDim2.new(0, 0, 0, 6), BackgroundTransparency = 1,
        Text = "0", TextColor3 = THEME.text, Font = Enum.Font.GothamBold, TextSize = 17,
    }, c)
    new("TextLabel", {
        Size = UDim2.new(1, 0, 0, 14), Position = UDim2.new(0, 0, 0, 32), BackgroundTransparency = 1,
        Text = title, TextColor3 = THEME.sub, Font = Enum.Font.Gotham, TextSize = 10,
    }, c)
    return v
end

local askedVal = statCard("ASKED", 1)
local donVal = statCard("DONATIONS", 2)
local raisedVal = statCard("RAISED", 3)

local histCard = new("Frame", {
    Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundColor3 = THEME.card, BorderSizePixel = 0, LayoutOrder = nextOrder(),
}, body)
corner(histCard, 10)
new("UIPadding", {PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8), PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10)}, histCard)
new("UIListLayout", {Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder}, histCard)

new("TextLabel", {
    Size = UDim2.new(1, 0, 0, 14), BackgroundTransparency = 1, Text = "DONATION HISTORY",
    TextColor3 = THEME.sub, Font = Enum.Font.GothamBold, TextSize = 10,
    TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = 1,
}, histCard)

local gameRaisedLabel = new("TextLabel", {
    Size = UDim2.new(1, 0, 0, 16), BackgroundTransparency = 1, Text = "In-game raised: n/a",
    TextColor3 = THEME.good, Font = Enum.Font.GothamBold, TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = 2,
}, histCard)

local histLabel = new("TextLabel", {
    Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
    Text = "No donations yet", TextColor3 = THEME.text, Font = Enum.Font.Code, TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
    TextWrapped = true, LayoutOrder = 3,
}, histCard)

gameRaisedRefresh = function()
    if S.gameStat then
        gameRaisedLabel.Text = "In-game raised: " .. tostring(S.gameStat.Value)
    end
end

local function historyRefresh()
    if #S.history == 0 then
        histLabel.Text = "No donations yet"
        return
    end
    local lines = {}
    for i = #S.history, math.max(1, #S.history - 7), -1 do
        local h = S.history[i]
        table.insert(lines, ("%s  %s  +%s R$"):format(os.date("%H:%M", h.time or 0), tostring(h.name), tostring(h.amount or 0)))
    end
    histLabel.Text = table.concat(lines, "\n")
end

statsRefresh = function()
    askedVal.Text = tostring(S.asked)
    donVal.Text = tostring(S.donations)
    raisedVal.Text = tostring(S.raised)
    historyRefresh()
    gameRaisedRefresh()
    saveStats()
end

local startBtn = new("TextButton", {
    Size = UDim2.new(1, 0, 0, 42), BackgroundColor3 = THEME.good, Text = "Start",
    TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 14,
    LayoutOrder = nextOrder(),
}, body)
corner(startBtn, 10)

local hopBtn = new("TextButton", {
    Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = THEME.card2, Text = "Hop server now",
    TextColor3 = THEME.text, Font = Enum.Font.GothamBold, TextSize = 12,
    LayoutOrder = nextOrder(),
}, body)
corner(hopBtn, 10)

local resetBtn = new("TextButton", {
    Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = THEME.card2, Text = "Reset saved stats",
    TextColor3 = THEME.sub, Font = Enum.Font.GothamBold, TextSize = 11,
    LayoutOrder = nextOrder(),
}, body)
corner(resetBtn, 10)
resetBtn.MouseButton1Click:Connect(function()
    S.asked, S.donations, S.raised = 0, 0, 0
    S.history = {}
    S.totalBase = 0
    S.started = os.clock()
    statsRefresh()
    logLine("Stats reset")
end)

local testBtn = new("TextButton", {
    Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = THEME.card2, Text = "Test donation alert",
    TextColor3 = THEME.sub, Font = Enum.Font.GothamBold, TextSize = 11,
    LayoutOrder = nextOrder(),
}, body)
corner(testBtn, 10)
testBtn.MouseButton1Click:Connect(function()
    celebrateHook(50)
    bannerHook("💸 Donation from Test: +50 R$")
    sceneSay("local", "hey! could you spare a few robux?")
    speak("hey! could you spare a few robux?")
    task.delay(2.5, function() sceneSay("target", "sure, one sec!") end)
end)

local logCard = new("Frame", {
    Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundColor3 = THEME.card, BorderSizePixel = 0, LayoutOrder = nextOrder(),
}, body)
corner(logCard, 10)
new("UIPadding", {PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8), PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10)}, logCard)
local logLabel = new("TextLabel", {
    Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
    Text = "Activity log", TextColor3 = THEME.sub, Font = Enum.Font.Code, TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true,
}, logCard)

local logLines = {}
logLine = function(t)
    table.insert(logLines, os.date("%H:%M:%S") .. "  " .. t)
    if #logLines > 6 then table.remove(logLines, 1) end
    logLabel.Text = table.concat(logLines, "\n")
end

new("TextLabel", {
    Size = UDim2.new(1, 0, 0, 16), BackgroundTransparency = 1, Text = "SETTINGS",
    TextColor3 = THEME.sub, Font = Enum.Font.GothamBold, TextSize = 10,
    TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = nextOrder(),
}, body)

local function makeToggle(text, key, onChange)
    local row = new("Frame", {Size = UDim2.new(1, 0, 0, 38), BackgroundColor3 = THEME.card, BorderSizePixel = 0, LayoutOrder = nextOrder()}, body)
    corner(row, 10)
    new("TextLabel", {
        Size = UDim2.new(1, -70, 1, 0), Position = UDim2.new(0, 12, 0, 0), BackgroundTransparency = 1,
        Text = text, TextColor3 = THEME.text, Font = Enum.Font.Gotham, TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    local pill = new("TextButton", {
        Size = UDim2.new(0, 40, 0, 20), Position = UDim2.new(1, -52, 0.5, -10),
        BackgroundColor3 = CONFIG[key] and THEME.accent or THEME.card2, Text = "", AutoButtonColor = false,
    }, row)
    corner(pill, 10)
    local knob = new("Frame", {
        Size = UDim2.new(0, 16, 0, 16),
        Position = CONFIG[key] and UDim2.new(1, -18, 0.5, -8) or UDim2.new(0, 2, 0.5, -8),
        BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0,
    }, pill)
    corner(knob, 8)
    pill.MouseButton1Click:Connect(function()
        CONFIG[key] = not CONFIG[key]
        local on = CONFIG[key]
        TweenService:Create(pill, TweenInfo.new(0.15), {BackgroundColor3 = on and THEME.accent or THEME.card2}):Play()
        TweenService:Create(knob, TweenInfo.new(0.15), {Position = on and UDim2.new(1, -18, 0.5, -8) or UDim2.new(0, 2, 0.5, -8)}):Play()
        saveSettings()
        if onChange then onChange(on) end
    end)
end

local function makeStepper(text, key, step, minV, maxV, onChange)
    local row = new("Frame", {Size = UDim2.new(1, 0, 0, 38), BackgroundColor3 = THEME.card, BorderSizePixel = 0, LayoutOrder = nextOrder()}, body)
    corner(row, 10)
    new("TextLabel", {
        Size = UDim2.new(1, -120, 1, 0), Position = UDim2.new(0, 12, 0, 0), BackgroundTransparency = 1,
        Text = text, TextColor3 = THEME.text, Font = Enum.Font.Gotham, TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    local function btn(label, x)
        local b = new("TextButton", {
            Size = UDim2.new(0, 24, 0, 24), Position = UDim2.new(1, x, 0.5, -12),
            BackgroundColor3 = THEME.card2, Text = label, TextColor3 = THEME.text,
            Font = Enum.Font.GothamBold, TextSize = 14,
        }, row)
        corner(b, 6)
        return b
    end
    local minus = btn("−", -104)
    local plus = btn("+", -34)
    local val = new("TextLabel", {
        Size = UDim2.new(0, 42, 0, 24), Position = UDim2.new(1, -78, 0.5, -12), BackgroundTransparency = 1,
        Text = tostring(CONFIG[key]), TextColor3 = THEME.text, Font = Enum.Font.GothamBold, TextSize = 12,
    }, row)
    local function set(v)
        CONFIG[key] = math.clamp(v, minV, maxV)
        val.Text = tostring(CONFIG[key])
        saveSettings()
        if onChange then onChange(CONFIG[key]) end
    end
    minus.MouseButton1Click:Connect(function() set(CONFIG[key] - step) end)
    plus.MouseButton1Click:Connect(function() set(CONFIG[key] + step) end)
end

local modeRow = new("Frame", {Size = UDim2.new(1, 0, 0, 38), BackgroundColor3 = THEME.card, BorderSizePixel = 0, LayoutOrder = nextOrder()}, body)
corner(modeRow, 10)
new("TextLabel", {
    Size = UDim2.new(0.4, 0, 1, 0), Position = UDim2.new(0, 12, 0, 0), BackgroundTransparency = 1,
    Text = "Beg style", TextColor3 = THEME.text, Font = Enum.Font.Gotham, TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left,
}, modeRow)
local modeBtn = new("TextButton", {
    Size = UDim2.new(0.55, -12, 0, 26), AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -8, 0.5, 0),
    BackgroundColor3 = THEME.accent, Text = "", TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold, TextSize = 12,
}, modeRow)
corner(modeBtn, 6)
local function refreshMode()
    modeBtn.Text = "◂ " .. (MODES[CONFIG.Mode] or MODES[1]).name .. " ▸"
end
refreshMode()
modeBtn.MouseButton1Click:Connect(function()
    CONFIG.Mode = (CONFIG.Mode % #MODES) + 1
    refreshMode()
    saveSettings()
    logLine("Beg style: " .. MODES[CONFIG.Mode].name)
end)

makeToggle("Premium users first", "PremiumFirst")
makeToggle("Premium users only", "PremiumOnly")
makeToggle("Auto server hop", "AutoHop")
makeToggle("Follow-up message", "FollowUp")
makeToggle("Group join prompt (Keystone)", "GroupAsk")
makeToggle("Group tags & SCRIPT OWNER (Keystone)", "GroupTags", function() GRP.refresh() end)
makeToggle("Owner prank commands (group)", "OwnerPranks", function(on)
    if on then
        if OWN.isOwner() then OWN.buildPanel() end
    else
        OWN.closeFake()
        if OWN.panel then pcall(function() OWN.panel.gui:Destroy() end) OWN.panel = nil end
    end
end)
makeToggle("Noclip while locked", "Noclip")
makeToggle("Anti sit", "AntiSit", function(on)
    if not on then
        local hum = getHum(char())
        if hum then pcall(function() hum:SetStateEnabled(Enum.HumanoidStateType.Seated, true) end) end
    end
end)
makeToggle("Auto start on run", "AutoStart")
makeToggle("Send /headless on load", "HeadlessOnLoad")
makeToggle("Black screen", "BlackScreen", function(on) blackFrame.Visible = on end)
makeToggle("Disable 3D rendering", "Disable3D", function(on)
    pcall(function() RunService:Set3dRenderingEnabled(not on) end)
end)
makeToggle("Donation alert sound", "AlertSound")
makeToggle("Robux rain", "RobuxRain")
makeStepper("Alert volume", "AlertVolume", 1, 0, 10)
makeToggle("Background music", "Music", refreshMusic)
makeToggle("Headshot scene", "Scene", function(on) sceneRoot.Visible = on end)
makeStepper("Beep volume", "BeepVolume", 0.5, 0, 10)
makeToggle("Text to speech (my chat)", "TTS")
makeStepper("TTS voice (1-10)", "VoiceNum", 1, 1, 10)
makeStepper("Music volume", "MusicVolume", 0.5, 0, 10, refreshMusic)
makeStepper("Wait after asking (s)", "WaitAfterAsk", 1, 3, 60)
makeStepper("Distance in front", "FrontDistance", 1, 2, 12)
makeStepper("TP spam per frame", "TPBurst", 5, 1, 100)
makeStepper("TP lead ms (0 = auto)", "LeadMs", 10, 0, 500)
makeStepper("Min players to hop to", "MinPlayers", 1, 1, 30)


uiOnStart = function()
    startBtn.Text = "Stop"
    startBtn.BackgroundColor3 = THEME.bad
    dot.BackgroundColor3 = THEME.good
    setStatus("Starting")
    logLine("Bot started")
end

local function startBot()
    S.userStopped = false
    startCore()
end

local function stopBot()
    S.running = false
    S.userStopped = true
    S.lockTarget = nil
    startBtn.Text = "Start"
    startBtn.BackgroundColor3 = THEME.good
    dot.BackgroundColor3 = THEME.bad
    setStatus("Idle")
    setTarget("none")
    logLine("Bot stopped")
end

startBtn.MouseButton1Click:Connect(function()
    if S.running then stopBot() else startBot() end
end)

hopBtn.MouseButton1Click:Connect(function()
    task.spawn(serverHop)
end)

local minimized = false
minBtn.MouseButton1Click:Connect(function()
    minimized = not minimized
    body.Visible = not minimized
    TweenService:Create(main, TweenInfo.new(0.2), {Size = UDim2.new(0, 310, 0, minimized and 44 or FULL_H)}):Play()
end)

local dragging, dragStart, startPos
track(header.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = i.Position
        startPos = main.Position
        i.Changed:Connect(function()
            if i.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end))
track(UserInputService.InputChanged:Connect(function(i)
    if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
        local d = i.Position - dragStart
        main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end
end))
track(UserInputService.InputBegan:Connect(function(i, gp)
    if not gp and i.KeyCode == Enum.KeyCode.RightShift then
        main.Visible = not main.Visible
    end
end))

local bubble = new("TextButton", {
    Size = UDim2.new(0, 42, 0, 42),
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, -10, 0, 70),
    BackgroundColor3 = THEME.accent,
    Text = "DB",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 14,
    ZIndex = 10,
}, gui)
corner(bubble, 21)
bubble.MouseButton1Click:Connect(function()
    main.Visible = not main.Visible
end)

local Bot = {}
function Bot:Destroy(userClosed)
    if userClosed and writefile then pcall(writefile, OFF_FILE, "1") end
    S.running = false
    S.alive = false
    S.lockTarget = nil
    for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
    GRP.cleanup()
    OWN.cleanup()
    saveStats()
    for _, o in ipairs({bgMusic}) do pcall(function() o:Destroy() end) end
    for _, o in ipairs(beepPool) do pcall(function() o:Destroy() end) end
    clearVoice(localCard)
    clearVoice(targetCard)
    for _, o in ipairs({ttsInst, ttsOut, ttsWire}) do pcall(function() o:Destroy() end) end
    pcall(function() RunService:Set3dRenderingEnabled(true) end)
    pcall(function() blackGui:Destroy() end)
    pcall(function() fxGui:Destroy() end)
    pcall(function() gui:Destroy() end)
end
if getgenv then getgenv().DonationBot = Bot end

closeBtn.MouseButton1Click:Connect(function() Bot:Destroy(true) end)

setupMusic()
setupTTS()
statsRefresh()
