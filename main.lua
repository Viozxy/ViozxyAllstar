--// ASTD All-in-One v2: Macro + Auto Skill + Webhook + Dashboard
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local UIS = game:GetService("UserInputService")
local lp = Players.LocalPlayer

--================= ตั้งค่า =================--
local CFG = {
    webhook = "",
    keywords = {"place","spawn","upgrade","sell","tower","unit","ability","skill","buff"},
    moneyNames = {"cash","money","yen","gold","coins"},
    macroFile = "ASTD_Macro.json",
    skillFile = "ASTD_AutoSkill.json",
    settingsFile = "ASTD_Settings.json",
    webhookEvery = 300,
}
local S = {recording=false, playing=false, t0=0, runs=0, loop=true, mode="money",
           sessionStart=os.clock(), lastRemote="-",
           learnSkill=false, autoSkill=false, skillInterval=30}
local macro = {}
local autoSkills = {}

pcall(function()
    if isfile and isfile(CFG.settingsFile) then
        local d = HttpService:JSONDecode(readfile(CFG.settingsFile))
        CFG.webhook = d.webhook or ""
        if d.keywords then CFG.keywords = d.keywords end
    end
end)
local function saveSettings()
    pcall(function()
        writefile(CFG.settingsFile, HttpService:JSONEncode({webhook=CFG.webhook, keywords=CFG.keywords}))
    end)
end

--================= ตัวช่วย =================--
local function fmtTime(s)
    s = math.floor(s)
    return string.format("%02d:%02d:%02d", s//3600, (s%3600)//60, s%60)
end
local function parseNum(s)
    s = (tostring(s):gsub(",", ""))
    local n, suf = s:match("(%d+%.?%d*)%s*([KkMmBb]?)")
    n = tonumber(n)
    if not n then return nil end
    suf = suf:lower()
    if suf=="k" then n=n*1e3 elseif suf=="m" then n=n*1e6 elseif suf=="b" then n=n*1e9 end
    return n
end
local function nameMatch(name, list)
    name = name:lower()
    for _, k in ipairs(list) do if name:find(k:lower(), 1, true) then return true end end
    return false
end

local playerGui = lp:WaitForChild("PlayerGui")

-- เงิน (สแกนไม่เกิน 8 วินาทีต่อครั้ง)
local moneyObj, lastMoneyScan = nil, 0
local function findMoney()
    local roots = {}
    local ls = lp:FindFirstChild("leaderstats")
    if ls then table.insert(roots, ls) end
    table.insert(roots, lp)
    for _, r in ipairs(roots) do
        for _, c in ipairs(r:GetChildren()) do
            if c:IsA("ValueBase") and nameMatch(c.Name, CFG.moneyNames) and tonumber(c.Value) then return c end
        end
    end
    for _, g in ipairs(playerGui:GetDescendants()) do
        if g:IsA("TextLabel") and nameMatch(g.Name, CFG.moneyNames) and parseNum(g.Text) then return g end
    end
end
local function getMoney()
    if not (moneyObj and moneyObj.Parent) then
        moneyObj = nil
        if os.clock() - lastMoneyScan > 8 then
            lastMoneyScan = os.clock()
            moneyObj = findMoney()
        end
    end
    if not moneyObj then return 0 end
    if moneyObj:IsA("ValueBase") then return tonumber(moneyObj.Value) or 0 end
    return parseNum(moneyObj.Text) or 0
end

-- Wave: หาจากข้อความ "Wave X" บนหน้าจอ (สแกนไม่เกิน 8 วินาทีต่อครั้ง)
local waveObj, lastWaveScan = nil, 0
local function getWave()
    if not (waveObj and waveObj.Parent) then
        waveObj = nil
        if os.clock() - lastWaveScan > 8 then
            lastWaveScan = os.clock()
            for _, g in ipairs(playerGui:GetDescendants()) do
                if g:IsA("TextLabel") and g.Text:match("^%s*[Ww]ave%s*%d+") then waveObj = g break end
            end
        end
    end
    if not waveObj then return nil end
    return parseNum(waveObj.Text)
end

-- สิ่งที่ได้
local function snapshot()
    local t = {}
    local ls = lp:FindFirstChild("leaderstats")
    if ls then for _, v in ipairs(ls:GetChildren()) do
        if v:IsA("ValueBase") and tonumber(v.Value) then t[v.Name] = tonumber(v.Value) end
    end end
    return t
end
local startSnap = snapshot()
local function gainsText()
    local out = {}
    for k, v in pairs(snapshot()) do
        local d = v - (startSnap[k] or v)
        if d ~= 0 then table.insert(out, k..": "..(d>0 and "+" or "")..tostring(math.floor(d))) end
    end
    return #out > 0 and table.concat(out, "\n") or "ยังไม่มี"
end

--================= Serialize =================--
local function posOf(i)
    local ok, p = pcall(function() return i:IsA("Model") and i:GetPivot().Position or i.Position end)
    return ok and p or nil
end
local function ser(v)
    local t = typeof(v)
    if t=="Vector3" then return {_t="V3", v.X, v.Y, v.Z}
    elseif t=="CFrame" then return {_t="CF", v:GetComponents()}
    elseif t=="Instance" then
        local p = posOf(v)
        return {_t="Inst", name=v.Name, path=v:GetFullName(), pos=p and {p.X,p.Y,p.Z} or nil}
    elseif t=="table" then
        local items = {}
        for k, x in pairs(v) do table.insert(items, {ser(k), ser(x)}) end
        return {_t="T", items=items}
    elseif t=="number" or t=="string" or t=="boolean" then return v
    else return {_t="Str", tostring(v)} end
end
local function resolve(path)
    local cur = game
    for _, n in ipairs(string.split(path, ".")) do
        cur = cur and cur:FindFirstChild(n)
    end
    return cur
end
local function findInst(d)
    local want = d.pos and Vector3.new(d.pos[1], d.pos[2], d.pos[3])
    local old = resolve(d.path)
    if old and (not want or (posOf(old) and (posOf(old)-want).Magnitude < 3)) then return old end
    if not want then return old end
    local function search(list)
        local best, bd = nil, 4
        for _, i in ipairs(list) do
            if i.Name == d.name then
                local p = posOf(i)
                if p and (p-want).Magnitude < bd then best, bd = i, (p-want).Magnitude end
            end
        end
        return best
    end
    local parent = old and old.Parent or resolve(d.path:match("^(.*)%.[^%.]+$") or "")
    return (parent and search(parent:GetChildren())) or nil
end
local function deser(v)
    if type(v) ~= "table" then return v end
    if v._t=="V3" then return Vector3.new(v[1],v[2],v[3])
    elseif v._t=="CF" then return CFrame.new(table.unpack(v))
    elseif v._t=="Inst" then return findInst(v)
    elseif v._t=="Str" then return v[1]
    elseif v._t=="T" then
        local o = {}
        for _, kv in ipairs(v.items) do o[deser(kv[1])] = deser(kv[2]) end
        return o
    end
    return v
end
local function fireAction(a)
    local remote = resolve(a.remote)
    if not remote then return false end
    local args = {}
    for k = 1, a.n do args[k] = deser(a.args[k]) end
    pcall(function()
        if a.method == "InvokeServer" then remote:InvokeServer(table.unpack(args, 1, a.n))
        else remote:FireServer(table.unpack(args, 1, a.n)) end
    end)
    return true
end

--================= Webhook =================--
local req = (syn and syn.request) or http_request or request or (fluxus and fluxus.request)
local function sendWebhook(title, color)
    if CFG.webhook == "" or not req then return end
    local status = S.learnSkill and "🎓 กำลังสอนสกิล" or S.recording and "🔴 กำลังอัดมาโคร"
        or S.playing and "🟢 กำลังเล่นมาโคร" or "⚪ ว่าง"
    local body = {embeds = {{
        title = title, color = color or 0x8B5CF6,
        fields = {
            {name="👤 ผู้เล่น", value=lp.Name, inline=true},
            {name="⏱ เวลาที่เล่น", value=fmtTime(os.clock()-S.sessionStart), inline=true},
            {name="📊 สถานะ", value=status, inline=true},
            {name="🌊 Wave", value=tostring(getWave() or "-"), inline=true},
            {name="💰 เงิน", value=tostring(math.floor(getMoney())), inline=true},
            {name="🔁 รอบที่เล่น", value=tostring(S.runs), inline=true},
            {name="⚡ Auto Skill", value=S.autoSkill and "เปิด" or "ปิด", inline=true},
            {name="🎁 สิ่งที่ได้", value=gainsText(), inline=false},
        },
        footer = {text = "ASTD Macro"},
        timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    }}}
    pcall(req, {Url=CFG.webhook, Method="POST",
        Headers={["Content-Type"]="application/json"}, Body=HttpService:JSONEncode(body)})
end

--================= อัดมาโคร / สอนสกิล =================--
local function onRemote(remote, method, args)
    if S.learnSkill then
        local a = {remote=remote:GetFullName(), method=method, n=args.n, args={}, interval=S.skillInterval}
        for i = 1, args.n do a.args[i] = ser(args[i]) end
        table.insert(autoSkills, a)
        S.lastRemote = remote.Name
        return
    end
    local name = remote.Name
    if not nameMatch(name, CFG.keywords) then return end
    S.lastRemote = name
    local before = getMoney()
    local a = {t = os.clock()-S.t0, remote = remote:GetFullName(), method = method, n = args.n, args = {}}
    for i = 1, args.n do a.args[i] = ser(args[i]) end
    table.insert(macro, a)
    task.wait(0.35)
    local drop = before - getMoney()
    if drop > 0 then a.cost = drop end
end

-- ติดตั้งตัวดักจับเฉพาะตอนกด REC / สอนสกิล (ไม่รบกวนเกมตอนไม่ได้ใช้)
local hooked = false
local function installHook()
    if hooked then return end
    if not hookfunction then warn("Executor ไม่รองรับ hookfunction - อัดมาโครไม่ได้") return end
    hooked = true
    local function wrap(className, method)
        local inst = Instance.new(className)
        local orig = inst[method]
        local oldf
        oldf = hookfunction(orig, newcclosure(function(self, ...)
            if (S.recording or S.learnSkill) and typeof(self) == "Instance" and not checkcaller() then
                task.spawn(onRemote, self, method, table.pack(...))
            end
            return oldf(self, ...)
        end))
        inst:Destroy()
    end
    wrap("RemoteEvent", "FireServer")
    wrap("RemoteFunction", "InvokeServer")
end

--================= เล่นมาโคร =================--
local setStatus
local function play()
    if #macro == 0 then setStatus("ยังไม่มีมาโคร", Color3.fromRGB(250,100,100)) return end
    S.playing = true
    S.t0 = os.clock()
    sendWebhook("▶ เริ่มเล่นมาโคร", 0x22C55E)
    for i, a in ipairs(macro) do
        if not S.playing then break end
        setStatus(string.format("รอ %d/%d ...", i, #macro), Color3.fromRGB(250,200,80))
        while S.playing do
            local timeOk = (S.mode == "money" and a.cost ~= nil) or (os.clock()-S.t0 >= a.t)
            local moneyOk = (not a.cost) or getMoney() >= a.cost
            if timeOk and moneyOk then break end
            task.wait(0.1)
        end
        if not S.playing then break end
        if fireAction(a) then
            setStatus(string.format("ทำแล้ว %d/%d", i, #macro), Color3.fromRGB(100,230,140))
        end
        task.wait(0.15)
    end
    if S.playing then setStatus("จบมาโครรอบนี้", Color3.fromRGB(150,150,255)) end
    S.playing = false
end

--================= UI =================--
local function mk(cls, props, parent)
    local o = Instance.new(cls)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end
local function round(o, r) mk("UICorner", {CornerRadius=UDim.new(0,r or 8)}, o) end

local parentGui = (gethui and gethui()) or game:GetService("CoreGui")
pcall(function() parentGui:FindFirstChild("ASTD_Macro"):Destroy() end)
local gui = mk("ScreenGui", {Name="ASTD_Macro", ResetOnSpawn=false}, parentGui)

local BG, CARD, ACC = Color3.fromRGB(18,18,28), Color3.fromRGB(30,30,46), Color3.fromRGB(139,92,246)
local RED, GRN, GRY = Color3.fromRGB(220,60,70), Color3.fromRGB(34,170,90), Color3.fromRGB(60,60,90)
local FULL_H = 450

-- เริ่มต้นแบบย่อ อยู่มุมขวาบน ไม่บังช่องยูนิต
local main = mk("Frame", {Size=UDim2.new(0,340,0,36), Position=UDim2.new(1,-360,0,60),
    BackgroundColor3=BG, BorderSizePixel=0}, gui)
round(main, 12)
mk("UIStroke", {Color=ACC, Thickness=1.5, Transparency=0.3}, main)

local header = mk("Frame", {Size=UDim2.new(1,0,0,36), BackgroundColor3=ACC, BorderSizePixel=0}, main)
round(header, 12)
mk("TextLabel", {Size=UDim2.new(1,-80,1,0), Position=UDim2.new(0,12,0,0), BackgroundTransparency=1,
    Text="⚔ ASTD Macro (กด + เพื่อเปิด)", TextColor3=Color3.new(1,1,1), Font=Enum.Font.GothamBold,
    TextSize=13, TextXAlignment=Enum.TextXAlignment.Left}, header)

local body = mk("Frame", {Size=UDim2.new(1,0,1,-36), Position=UDim2.new(0,0,0,40),
    BackgroundTransparency=1, Visible=false}, main)

local minimized = true
local function hbtn(text, x, fn)
    local b = mk("TextButton", {Size=UDim2.new(0,28,0,24), Position=UDim2.new(1,x,0,6),
        BackgroundColor3=Color3.fromRGB(0,0,0), BackgroundTransparency=0.7, Text=text,
        TextColor3=Color3.new(1,1,1), Font=Enum.Font.GothamBold, TextSize=14}, header)
    round(b, 6)
    b.MouseButton1Click:Connect(function() fn(b) end)
end
hbtn("+", -64, function(b)
    minimized = not minimized
    body.Visible = not minimized
    main.Size = minimized and UDim2.new(0,340,0,36) or UDim2.new(0,340,0,FULL_H)
    b.Text = minimized and "+" or "–"
end)
hbtn("×", -32, function() S.playing=false; S.recording=false; S.learnSkill=false; S.autoSkill=false; gui:Destroy() end)

-- ลากหน้าต่าง
do
    local drag, startPos, startMouse
    header.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            drag, startPos, startMouse = true, main.Position, i.Position
        end
    end)
    UIS.InputChanged:Connect(function(i)
        if drag and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - startMouse
            main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset+d.X, startPos.Y.Scale, startPos.Y.Offset+d.Y)
        end
    end)
    UIS.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then drag = false end
    end)
end

-- การ์ดสถิติ
local function card(title, i)
    local f = mk("Frame", {Size=UDim2.new(0,155,0,50), BackgroundColor3=CARD,
        Position=UDim2.new(0, 10+(i%2)*165, 0, math.floor(i/2)*56)}, body)
    round(f, 8)
    mk("TextLabel", {Size=UDim2.new(1,-10,0,16), Position=UDim2.new(0,8,0,4), BackgroundTransparency=1,
        Text=title, TextColor3=Color3.fromRGB(150,150,180), Font=Enum.Font.Gotham, TextSize=11,
        TextXAlignment=Enum.TextXAlignment.Left}, f)
    return mk("TextLabel", {Size=UDim2.new(1,-10,0,26), Position=UDim2.new(0,8,0,20), BackgroundTransparency=1,
        Text="-", TextColor3=Color3.new(1,1,1), Font=Enum.Font.GothamBold, TextSize=18,
        TextXAlignment=Enum.TextXAlignment.Left}, f)
end
local vTime, vMoney = card("⏱ เวลาในแมพ", 0), card("💰 เงิน", 1)
local vWave, vRuns = card("🌊 Wave", 2), card("🔁 รอบที่เล่น", 3)

local function label(y, size)
    return mk("TextLabel", {Size=UDim2.new(1,-20,0,size or 20), Position=UDim2.new(0,10,0,y),
        BackgroundTransparency=1, Text="", TextColor3=Color3.new(1,1,1), Font=Enum.Font.GothamMedium,
        TextSize=13, TextXAlignment=Enum.TextXAlignment.Left}, body)
end
local lblStatus = label(118)
lblStatus.Text = "พร้อมใช้งาน"
lblStatus.TextColor3 = Color3.fromRGB(100,230,140)
local lblInfo = label(138, 18)
lblInfo.TextSize = 11
lblInfo.TextColor3 = Color3.fromRGB(140,140,170)
function setStatus(t, c) lblStatus.Text = t; if c then lblStatus.TextColor3 = c end end

local function btn(text, x, y, w, color, fn)
    local b = mk("TextButton", {Size=UDim2.new(0,w,0,34), Position=UDim2.new(0,x,0,y),
        BackgroundColor3=color, Text=text, TextColor3=Color3.new(1,1,1),
        Font=Enum.Font.GothamBold, TextSize=13, AutoButtonColor=true}, body)
    round(b, 8)
    b.MouseButton1Click:Connect(function() fn(b) end)
    return b
end
-- แถว 1: REC / STOP / PLAY
btn("● REC", 10, 164, 100, RED, function()
    if S.playing then return end
    installHook()
    S.learnSkill = false
    macro = {}
    S.recording = true
    S.t0 = os.clock()
    setStatus("🔴 กำลังอัด... เล่นตามปกติเลย", RED)
end)
btn("■ STOP", 120, 164, 100, GRY, function()
    if S.recording then
        S.recording = false
        setStatus("อัดเสร็จ "..#macro.." action", Color3.fromRGB(150,150,255))
        sendWebhook("⏹ อัดมาโครเสร็จ ("..#macro.." action)")
    end
    S.playing = false
end)
btn("▶ PLAY", 230, 164, 100, GRN, function()
    if not S.playing and not S.recording then task.spawn(play) end
end)

-- แถว 2: บันทึก / โหลด / ล้าง
btn("💾 บันทึก", 10, 204, 100, GRY, function()
    pcall(function()
        writefile(CFG.macroFile, HttpService:JSONEncode(macro))
        writefile(CFG.skillFile, HttpService:JSONEncode(autoSkills))
    end)
    setStatus("บันทึกแล้ว (มาโคร "..#macro.." / สกิล "..#autoSkills..")", Color3.fromRGB(150,150,255))
end)
btn("📂 โหลด", 120, 204, 100, GRY, function()
    local ok1, d1 = pcall(function() return HttpService:JSONDecode(readfile(CFG.macroFile)) end)
    local ok2, d2 = pcall(function() return HttpService:JSONDecode(readfile(CFG.skillFile)) end)
    if ok1 and d1 then macro = d1 end
    if ok2 and d2 then autoSkills = d2 end
    if ok1 or ok2 then setStatus("โหลดแล้ว (มาโคร "..#macro.." / สกิล "..#autoSkills..")", Color3.fromRGB(150,150,255))
    else setStatus("ไม่พบไฟล์ที่บันทึก", RED) end
end)
btn("🗑 ล้าง", 230, 204, 100, GRY, function()
    macro = {}; autoSkills = {}
    setStatus("ล้างมาโครและสกิลแล้ว", Color3.fromRGB(150,150,255))
end)

-- แถว 3: วนซ้ำ / โหมด
local loopBtn = btn("", 10, 244, 155, GRY, function(b)
    S.loop = not S.loop
    b.Text = S.loop and "🔁 วนซ้ำ: เปิด" or "🔁 วนซ้ำ: ปิด"
end)
loopBtn.Text = "🔁 วนซ้ำ: เปิด"
local modeBtn = btn("", 175, 244, 155, GRY, function(b)
    S.mode = (S.mode == "money") and "time" or "money"
    b.Text = S.mode == "money" and "⚡ เร็วสุด (ตามเงิน)" or "🕐 ตามเวลา+เงิน"
end)
modeBtn.Text = "⚡ เร็วสุด (ตามเงิน)"

local function box(y, w, ph, text)
    local t = mk("TextBox", {Size=UDim2.new(0,w,0,32), Position=UDim2.new(0,10,0,y),
        BackgroundColor3=CARD, Text=text or "", PlaceholderText=ph, TextColor3=Color3.new(1,1,1),
        PlaceholderColor3=Color3.fromRGB(110,110,140), Font=Enum.Font.Gotham, TextSize=12,
        ClearTextOnFocus=false, TextXAlignment=Enum.TextXAlignment.Left}, body)
    round(t, 8)
    mk("UIPadding", {PaddingLeft=UDim.new(0,8)}, t)
    return t
end
local whBox = box(286, 236, "Discord Webhook URL", CFG.webhook)
whBox.FocusLost:Connect(function() CFG.webhook = whBox.Text; saveSettings() end)
btn("ทดสอบ", 252, 285, 78, ACC, function() CFG.webhook = whBox.Text; saveSettings(); sendWebhook("🧪 ทดสอบ Webhook") end)

local kwBox = box(324, 320, "คีย์เวิร์ด Remote คั่นด้วย ,", table.concat(CFG.keywords, ","))
kwBox.FocusLost:Connect(function()
    local list = {}
    for w in kwBox.Text:gmatch("[^,%s]+") do table.insert(list, w) end
    if #list > 0 then CFG.keywords = list; saveSettings() end
end)
-- แถว Auto Skill
local learnBtn = btn("", 10, 362, 100, GRY, function(b)
    S.learnSkill = not S.learnSkill
    b.Text = S.learnSkill and "🎓 กำลังสอน.." or "🎓 สอนสกิล"
    b.BackgroundColor3 = S.learnSkill and RED or GRY
    if S.learnSkill then
        installHook()
        S.recording = false
        setStatus("กดสกิลบัฟบนตัวละครได้เลย", Color3.fromRGB(250,200,80))
    else
        setStatus("จำสกิลไว้ "..#autoSkills.." ตัว", Color3.fromRGB(150,150,255))
    end
end)
learnBtn.Text = "🎓 สอนสกิล"

local autoBtn = btn("", 120, 362, 100, GRY, function(b)
    S.autoSkill = not S.autoSkill
    b.Text = S.autoSkill and "⚡ Auto: เปิด" or "⚡ Auto: ปิด"
    b.BackgroundColor3 = S.autoSkill and GRN or GRY
end)
autoBtn.Text = "⚡ Auto: ปิด"

local cdBox = mk("TextBox", {Size=UDim2.new(0,100,0,34), Position=UDim2.new(0,230,0,362),
    BackgroundColor3=CARD, Text="30", PlaceholderText="วินาที", TextColor3=Color3.new(1,1,1),
    Font=Enum.Font.Gotham, TextSize=13, ClearTextOnFocus=false}, body)
round(cdBox, 8)
cdBox.FocusLost:Connect(function()
    local n = tonumber(cdBox.Text)
    if n and n > 0 then
        S.skillInterval = n
        for _, a in ipairs(autoSkills) do a.interval = n end
    end
end)

mk("TextLabel", {Size=UDim2.new(1,-20,0,16), Position=UDim2.new(0,10,0,400), BackgroundTransparency=1,
    Text="ช่องขวา = คูลดาวน์สกิล (วินาที)", TextColor3=Color3.fromRGB(110,110,140),
    Font=Enum.Font.Gotham, TextSize=10, TextXAlignment=Enum.TextXAlignment.Left}, body)

--================= ลูปทำงาน =================--
task.spawn(function()
    while gui.Parent do
        if not minimized then
            local mapT = (S.recording or S.playing) and (os.clock()-S.t0) or 0
            vTime.Text = fmtTime(mapT)
            vMoney.Text = tostring(math.floor(getMoney()))
            vWave.Text = tostring(getWave() or "-")
            vRuns.Text = tostring(S.runs)
            lblInfo.Text = string.format("มาโคร: %d | สกิล: %d | Remote: %s | เล่นมา %s",
                #macro, #autoSkills, S.lastRemote, fmtTime(os.clock()-S.sessionStart))
        end
        task.wait(0.5)
    end
end)

-- Auto Skill
task.spawn(function()
    while gui.Parent do
        if S.autoSkill then
            for _, a in ipairs(autoSkills) do
                if os.clock() - (a.last or 0) >= (a.interval or S.skillInterval) then
                    a.last = os.clock()
                    fireAction(a)
                end
            end
        end
        task.wait(0.5)
    end
end)

-- ตรวจจบรอบ (Wave รีเซ็ต)
task.spawn(function()
    local last = getWave()
    while gui.Parent do
        task.wait(1.5)
        local w = getWave()
        if w and last and w < last then
            S.runs += 1
            sendWebhook("🏁 จบรอบที่ "..S.runs, 0xF59E0B)
            if S.loop and #macro > 0 and not S.recording then
                if S.playing then S.playing = false; task.wait(0.4) end
                task.spawn(play)
            end
        end
        last = w or last
    end
end)

-- ส่งสถานะเป็นระยะ
task.spawn(function()
    while gui.Parent do
        task.wait(CFG.webhookEvery)
        sendWebhook("📡 รายงานสถานะ")
    end
end)
