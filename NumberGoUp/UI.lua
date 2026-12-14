-- Number Go Up: in-game window
-- /ngu or the minimap button opens it. Three tabs:
--   This run  - live numbers for the current run (or a past one picked in History)
--   History   - every run, newest first
--   Progress  - totals, personal bests and XP per run
--   Friends   - friends you track (their addon shares with yours in the background)
-- Plus a recap popup (/ngu recap) and a one-line share to chat (/ngu share).

local ADDON_NAME, ns = ...

local W, H = 700, 630 -- page area plus padding; the sidebar adds SIDE to the window width
local SIDE = 150
local TOP = 44         -- header height above the pages
local PAD = 14
local ACCENT = { 0.20, 0.55, 0.93 }
local BG = { 0.07, 0.07, 0.08, 0.96 }
local PANEL = { 0.11, 0.11, 0.12, 1 }
local LINE = { 0.22, 0.22, 0.24, 1 }
local GREY = "|cff9c9c9c"
local DIM = "|cff6f6f6f"
local RED = "|cffeb6263"
local GOLDTXT = "|cffffd100"
local STAR = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12:12:0:0|t"
local PREFIX = "|cff66bbffNumber Go Up|r: "
local GREEN = "|cff66dd66"
local SKULL = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:12:12:0:0|t"

local SLOT_NAMES = { "Head", "Neck", "Shoulder", "Shirt", "Chest", "Waist", "Legs", "Feet", "Wrist", "Hands",
  "Ring", "Ring", "Trinket", "Trinket", "Back", "Main hand", "Off hand", "Ranged", "Tabard" }

local frame, pages, tabs = nil, {}, {}
local armed = {} -- button -> time of the first click of a "click again to confirm"
local state = { tab = nil, viewIndex = nil, historyPage = 1, friend = nil }

---------------------------------------------------------------------------
-- formatting
---------------------------------------------------------------------------

local function comma(n)
  n = math.floor((n or 0) + 0.5)
  local s = tostring(math.abs(n))
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return (n < 0 and "-" or "") .. out
end

local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t"

local function coins(c, signed)
  c = math.floor((c or 0) + 0.5)
  local neg = c < 0
  c = math.abs(c)
  local g, s, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = comma(g) .. GOLD end
  if s > 0 then parts[#parts + 1] = s .. SILVER end
  if g == 0 and (cp > 0 or s == 0) then parts[#parts + 1] = cp .. COPPER end
  local sign = neg and "-" or (signed and c > 0 and "+" or "")
  local text = sign .. table.concat(parts, " ")
  return neg and (RED .. text .. "|r") or text
end

local function duration(sec)
  sec = math.max(0, math.floor(sec or 0))
  local h, m = math.floor(sec / 3600), math.floor(sec / 60) % 60
  if h > 0 then return string.format("%dh %02dm", h, m) end
  return string.format("%dm", m)
end

-- plain coins for chat, where icons and colours don't work
local function plainCoins(c, signed)
  c = math.floor((c or 0) + 0.5)
  local neg = c < 0
  c = math.abs(c)
  local g, s, cp = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. "g" end
  if s > 0 then parts[#parts + 1] = s .. "s" end
  if g == 0 and (cp > 0 or s == 0) then parts[#parts + 1] = cp .. "c" end
  return (neg and "-" or (signed and c > 0 and "+" or "")) .. table.concat(parts, " ")
end

local function short(n)
  n = n or 0
  if math.abs(n) >= 10000 then return (string.format("%.1fk", n / 1000):gsub("%.0k", "k")) end
  return comma(n)
end

-- hours you were actually playing: AFK time left out
local function activeSeconds(r) return math.max(0, (r.playSeconds or 0) - (r.afkSeconds or 0)) end
local function hoursOf(r) return math.max(activeSeconds(r), 60) / 3600 end

-- "per hour" only once there's enough play behind it to mean something
local MIN_RATE_SECONDS = 15 * 60
local function rateReady(seconds) return (seconds or 0) >= MIN_RATE_SECONDS end
local RATE_LATER = "|cff888888per hour after 15 min|r"
-- "13m played" or "1h 2m played (10m AFK)"
local function playedText(r)
  local afk = r.afkSeconds or 0
  return duration(r.playSeconds) .. " played" .. (afk >= 60 and (" (" .. duration(afk) .. " AFK)") or "")
end

-- seconds until the next level at this run's pace, or nil
local function timeToLevel(r)
  if not r.live or not rateReady(activeSeconds(r)) or r.xpGained <= 0 then return nil end
  local left = (r.endXPMax or 0) - (r.endXP or 0)
  if left <= 0 then return nil end
  return left / (r.xpGained / hoursOf(r)) * 3600
end

local function bestNames(list)
  local out = {}
  for _, b in ipairs(list) do out[#out + 1] = b.short end
  return table.concat(out, ", ")
end

local function day(t) return date("%a %d %b", t) end
local function clock(t) return date("%H:%M", t) end

local function ago(t)
  if not t then return "never" end
  local d = time() - t
  if d < 60 then return "just now" end
  if d < 3600 then return math.floor(d / 60) .. "m ago" end
  if d < 86400 then return math.floor(d / 3600) .. "h ago" end
  return day(t)
end

local function classColor(classFile)
  local c = RAID_CLASS_COLORS and classFile and RAID_CLASS_COLORS[classFile]
  if c and c.colorStr then return "|c" .. c.colorStr end
  if c and c.r then return string.format("|cff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255) end
  return "|cffffffff"
end

-- "Justas, Vadzis" for the people you played with in a run
local function withNames(r, max)
  local out = {}
  for i, p in ipairs(ns.PlayedWith(r)) do
    if max and i > max then out[#out + 1] = "+" .. (#ns.PlayedWith(r) - max); break end
    out[#out + 1] = p.name
  end
  return table.concat(out, ", ")
end

local function dungeonWith(d)
  local names = {}
  local seen = {}
  for n in pairs(d.with or {}) do
    n = ns.NormalizeName(n)
    if not seen[n] then seen[n] = true; names[#names + 1] = n end
  end
  table.sort(names)
  return table.concat(names, ", ")
end

-- your time together with a player, worked out from your own runs
local function together(runs, name)
  local k = ns.FriendKey(name)
  local first = k and k:match("^(%S+)")
  -- older data may have only the first name ("Vincas")
  local function same(n)
    n = ns.FriendKey(ns.NormalizeName(n))
    return n == k or (n and not n:find(" ", 1, true) and n == first)
  end
  local res = { sec = 0, runs = 0, dungeons = {} }
  for i, r in ipairs(runs) do
    local got = 0
    for n, sec in pairs(r.group or {}) do if same(n) then got = got + sec end end
    res.sec = res.sec + got
    if got >= ns.TogetherSeconds() then res.runs = res.runs + 1; res.last = r.start; res.lastIndex = i end
    for _, d in ipairs(r.dungeons or {}) do
      for n in pairs(d.with or {}) do
        if same(n) then
          res.dungeons[#res.dungeons + 1] = { name = d.name, start = d.start, sec = (d.finish or d.start) - d.start, index = i }
          if not res.last or d.start > res.last then res.last, res.lastIndex = d.start, i end
          break
        end
      end
    end
  end
  return res
end

local function levelFrac(lvl, xp, max)
  return (lvl or 0) + ((max and max > 0) and (xp or 0) / max or 0)
end

local BEST_FMT = {
  xph = function(v) return comma(v) .. " XP/h" end,
  xp = function(v) return comma(v) .. " XP" end,
  gold = function(v) return coins(v, true) end,
  kills = function(v) return comma(v) .. " mobs" end,
  long = function(v) return duration(v) end,
}

---------------------------------------------------------------------------
-- widget helpers
---------------------------------------------------------------------------

local function backdrop(f, bg, border)
  if not f.SetBackdrop then Mixin(f, BackdropTemplateMixin) end
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  f:SetBackdropColor(unpack(bg))
  f:SetBackdropBorderColor(unpack(border or LINE))
end

local function text(parent, font, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
  fs:SetJustifyH(justify or "LEFT")
  fs:SetWordWrap(false)
  return fs
end

local function solid(parent, r, g, b, a, layer)
  local t = parent:CreateTexture(nil, layer or "ARTWORK")
  t:SetColorTexture(r, g, b, a or 1)
  return t
end

local function button(parent, label, w, h)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w, h)
  backdrop(b, PANEL)
  b.label = text(b, "GameFontHighlightSmall", "CENTER")
  b.label:SetPoint("CENTER")
  b.label:SetText(label)
  b:SetScript("OnEnter", function(self) if self:IsEnabled() then self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1) end end)
  b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)) end)
  return b
end

local function setEnabled(b, on)
  if on then b:Enable(); b.label:SetAlpha(1) else b:Disable(); b.label:SetAlpha(0.35) end
end

local function itemTooltip(owner, link)
  if not link then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  pcall(GameTooltip.SetHyperlink, GameTooltip, link)
  GameTooltip:Show()
end

-- which addons use the most CPU and memory right now (the game's addon profiler)
function ns.PrintPerf()
  local function call(f, ...) if not f then return end local ok, a = pcall(f, ...) if ok then return a end end
  local names = {}
  local n = call(C_AddOns and C_AddOns.GetNumAddOns) or call(GetNumAddOns) or 0
  for i = 1, n do
    local name = call(C_AddOns and C_AddOns.GetAddOnInfo, i) or call(GetAddOnInfo, i)
    local loaded = name and (call(C_AddOns and C_AddOns.IsAddOnLoaded, name) or call(IsAddOnLoaded, name))
    if loaded then names[#names + 1] = name end
  end
  call(UpdateAddOnMemoryUsage)
  local P, M = C_AddOnProfiler, Enum and Enum.AddOnProfilerMetric
  local prof = P and P.GetAddOnMetric and M and M.RecentAverageTime and (not P.IsEnabled or call(P.IsEnabled) ~= false)
  local rows = {}
  for _, name in ipairs(names) do
    local r = { name = name, mem = call(GetAddOnMemoryUsage, name) }
    if prof then
      r.recent = call(P.GetAddOnMetric, name, M.RecentAverageTime)
      r.peak = M.PeakTime and call(P.GetAddOnMetric, name, M.PeakTime)
    end
    rows[#rows + 1] = r
  end
  local key = prof and "recent" or "mem"
  table.sort(rows, function(a, b) return (a[key] or 0) > (b[key] or 0) end)
  print(PREFIX .. (prof and "addons by CPU right now (ms per frame, recent average):" or
    "the game's addon profiler isn't available here; addons by memory:"))
  local function line(i, r)
    local cpu = r.recent and string.format("%.2f ms", r.recent) or ""
    local peak = r.peak and string.format("  peak %.0f ms", r.peak) or ""
    local mem = r.mem and string.format("  %.1f MB", r.mem / 1024) or ""
    local mine = r.name == ADDON_NAME and "|cff66bbff  <- Number Go Up|r" or ""
    print(string.format("  %d. %s  %s%s%s%s", i, r.name, cpu, peak, mem, mine))
  end
  local shownMine = false
  for i = 1, math.min(8, #rows) do
    line(i, rows[i])
    if rows[i].name == ADDON_NAME then shownMine = true end
  end
  if not shownMine then
    for i, r in ipairs(rows) do if r.name == ADDON_NAME then line(i, r) end end
  end
  if prof and M.RecentAverageTime and P.GetOverallMetric then
    local all = call(P.GetOverallMetric, M.RecentAverageTime)
    if all then print(string.format("  all addons together: %.2f ms per frame", all)) end
  end
end

local function textTooltip(owner, lines)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  for i, l in ipairs(lines) do
    if i == 1 then GameTooltip:SetText(l) else GameTooltip:AddLine(l, 0.8, 0.8, 0.8) end
  end
  GameTooltip:Show()
end

-- a stat tile: small label, big value, small note
local function tile(parent, w, h)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  f:SetSize(w, h)
  backdrop(f, PANEL)
  f.label = text(f, "GameFontDisableSmall")
  f.label:SetPoint("TOPLEFT", 10, -8)
  f.value = text(f, "NumberGoUpBig")
  f.value:SetPoint("TOPLEFT", f.label, "BOTTOMLEFT", 0, -3)
  f.value:SetPoint("RIGHT", -8, 0)
  f.note = text(f, "GameFontDisableSmall")
  f.note:SetPoint("TOPLEFT", f.value, "BOTTOMLEFT", 0, -3)
  f.note:SetPoint("RIGHT", -8, 0)
  function f:Set(l, v, n, tip) self.label:SetText(l); self.value:SetText(v); self.note:SetText(n or ""); self.tip = tip end
  f:EnableMouse(true)
  f:SetScript("OnEnter", function(self) if self.tip then textTooltip(self, self.tip) end end)
  f:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return f
end

-- a titled box with a fixed number of two-column rows
-- shared row behaviour: item tooltip, text tooltip, click opens a run
local function rowEnter(self)
  if self.link then itemTooltip(self, self.link) elseif self.tip then textTooltip(self, self.tip) end
end
local function rowClick(self)
  if self.more then ns.ShowList(self.more) return end
  if self.index then state.viewIndex = self.index; ns.ShowTab("run") end
end

local function listBox(parent, w, h, rowsN)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  f:SetSize(w, h)
  backdrop(f, PANEL)
  f.title = text(f, "GameFontNormalSmall")
  f.title:SetPoint("TOPLEFT", 10, -8)
  -- clicking the title opens the whole list
  f.titleBtn = CreateFrame("Button", nil, f)
  f.titleBtn:SetPoint("TOPLEFT", 4, -2)
  f.titleBtn:SetSize(w - 8, 20)
  f.titleBtn:SetScript("OnClick", function() if f.items and #f.items > 0 then ns.ShowList(f) end end)
  f.titleBtn:SetScript("OnEnter", function(self)
    if f.items and #f.items > #f.rows then textTooltip(self, { f.titleText, "Click to see all " .. #f.items }) end
  end)
  f.titleBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f.rows = {}
  for i = 1, rowsN do
    local r = CreateFrame("Button", nil, f)
    r:SetSize(w - 20, 17)
    r:SetPoint("TOPLEFT", 10, -10 - i * 18)
    r.left = text(r, "GameFontHighlightSmall")
    r.left:SetPoint("LEFT")
    r.right = text(r, "GameFontHighlightSmall", "RIGHT")
    r.right:SetPoint("RIGHT")
    r.left:SetPoint("RIGHT", r.right, "LEFT", -6, 0)
    r:SetScript("OnEnter", rowEnter)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r:SetScript("OnClick", rowClick)
    f.rows[i] = r
  end
  function f:Fill(title, items, emptyText)
    self.titleText, self.items = title, items
    local over = #items > #self.rows
    self.title:SetText(title .. (over and (DIM .. "  (" .. #items .. ")|r") or ""))
    for i, r in ipairs(self.rows) do
      local it = items[i]
      r.more = nil
      if i == #self.rows and over then
        it = { left = "|cff66bbff+" .. (#items - #self.rows + 1) .. " more, click to see all|r" }
        r.more = self
      end
      if it then
        r.left:SetText(it.left or ""); r.right:SetText(it.right or "")
        r.link, r.tip, r.index = it.link, it.tip, it.index
        r:Show()
      elseif i == 1 and emptyText then
        r.left:SetText(DIM .. emptyText .. "|r"); r.right:SetText("")
        r.link, r.tip, r.index = nil, nil, nil
        r:Show()
      else
        r:Hide()
      end
    end
    if ns.ListShowing and ns.ListShowing() == self then ns.ShowList(self, true) end
  end
  return f
end

---------------------------------------------------------------------------
-- full list popup (opened from a box's title or its "+N more" line)
---------------------------------------------------------------------------

local LIST_ROWS = 22
local listPop

local function renderList()
  local src = listPop.source
  local items = src and src.items or {}
  local maxOff = math.max(0, #items - LIST_ROWS)
  listPop.offset = math.min(math.max(listPop.offset or 0, 0), maxOff)
  listPop.title:SetText(src and src.titleText or "")
  for i, r in ipairs(listPop.rows) do
    local it = items[listPop.offset + i]
    if it then
      r.left:SetText(it.left or ""); r.right:SetText(it.right or "")
      r.link, r.tip, r.index = it.link, it.tip, it.index
      r:Show()
    else
      r:Hide()
    end
  end
  listPop.count:SetText(#items > LIST_ROWS and ((listPop.offset + 1) .. "-" ..
    math.min(#items, listPop.offset + LIST_ROWS) .. " of " .. #items .. "  ·  scroll for more") or (#items .. " total"))
  listPop.up:SetEnabled(listPop.offset > 0)
  listPop.down:SetEnabled(listPop.offset < maxOff)
end

local function buildList()
  listPop = CreateFrame("Frame", "NumberGoUpList", UIParent, "BackdropTemplate")
  listPop:SetSize(380, 62 + LIST_ROWS * 18)
  listPop:SetFrameStrata("DIALOG")
  listPop:SetClampedToScreen(true)
  listPop:SetMovable(true)
  listPop:EnableMouse(true)
  listPop:RegisterForDrag("LeftButton")
  listPop:SetScript("OnDragStart", listPop.StartMoving)
  listPop:SetScript("OnDragStop", listPop.StopMovingOrSizing)
  listPop:SetPoint("CENTER", 0, 40)
  backdrop(listPop, BG, { 0.25, 0.25, 0.28, 1 })
  listPop:Hide()
  tinsert(UISpecialFrames, "NumberGoUpList")
  listPop.title = text(listPop, "GameFontNormal")
  listPop.title:SetPoint("TOPLEFT", PAD, -12)
  local close = CreateFrame("Button", nil, listPop, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)
  listPop.rows = {}
  for i = 1, LIST_ROWS do
    local r = CreateFrame("Button", nil, listPop)
    r:SetSize(380 - 2 * PAD, 17)
    r:SetPoint("TOPLEFT", PAD, -24 - i * 18)
    r.left = text(r, "GameFontHighlightSmall")
    r.left:SetPoint("LEFT")
    r.right = text(r, "GameFontHighlightSmall", "RIGHT")
    r.right:SetPoint("RIGHT")
    r.left:SetPoint("RIGHT", r.right, "LEFT", -6, 0)
    r:SetScript("OnEnter", rowEnter)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r:SetScript("OnClick", function(self) if self.index then listPop:Hide() end rowClick(self) end)
    listPop.rows[i] = r
  end
  listPop.count = text(listPop, "GameFontDisableSmall")
  listPop.count:SetPoint("BOTTOMLEFT", PAD, 12)
  listPop.down = button(listPop, "v", 22, 18)
  listPop.down:SetPoint("BOTTOMRIGHT", -PAD, 8)
  listPop.up = button(listPop, "^", 22, 18)
  listPop.up:SetPoint("RIGHT", listPop.down, "LEFT", -4, 0)
  local function scroll(n) listPop.offset = (listPop.offset or 0) + n; renderList() end
  listPop.up:SetScript("OnClick", function() scroll(-LIST_ROWS) end)
  listPop.down:SetScript("OnClick", function() scroll(LIST_ROWS) end)
  listPop:EnableMouseWheel(true)
  listPop:SetScript("OnMouseWheel", function(_, delta) scroll(-delta * 3) end)
end

-- keep = refresh in place (the box was refilled), else open fresh at the top
function ns.ShowList(box, keep)
  if not listPop then buildList() end
  if not keep then listPop.offset = 0 end
  listPop.source = box
  renderList()
  listPop:Show()
end

function ns.ListShowing() return listPop and listPop:IsShown() and listPop.source end

---------------------------------------------------------------------------
-- "This run" page
---------------------------------------------------------------------------

local function buildRunPage(p)
  p.back = button(p, "< History", 76, 20)
  p.back:SetPoint("TOPLEFT", 0, 0)
  p.back:SetScript("OnClick", function() ns.ShowTab("history") end)

  p.head = text(p, "GameFontHighlightLarge")
  p.sub = text(p, "GameFontDisableSmall")

  -- rename: the title turns into a text box; Enter saves, Esc cancels
  p.rename = button(p, "Rename", 58, 18)
  p.rename:SetPoint("LEFT", p.head, "RIGHT", 10, 0)
  local nb = CreateFrame("EditBox", nil, p, "BackdropTemplate")
  nb:SetSize(300, 22)
  backdrop(nb, PANEL, ACCENT)
  nb:SetFontObject(GameFontHighlight)
  nb:SetTextInsets(6, 6, 0, 0)
  nb:SetAutoFocus(false)
  nb:SetMaxLetters(60)
  nb:Hide()
  local function finish(self, keep)
    if keep and self.run then ns.SetNote(self.run, self:GetText()) end
    self.run = nil
    self:ClearFocus()
    self:Hide()
    p.head:Show(); p.rename:Show()
    ns.Refresh()
  end
  nb:SetScript("OnEnterPressed", function(self) finish(self, true) end)
  nb:SetScript("OnEscapePressed", function(self) finish(self, false) end)
  nb:SetScript("OnEditFocusLost", function(self) if self:IsShown() then finish(self, true) end end)
  p.rename:SetScript("OnClick", function()
    nb.run = p.shownRun
    nb:ClearAllPoints()
    nb:SetPoint("TOPLEFT", p.head, "TOPLEFT", -6, 3)
    nb:SetText(p.shownRun and p.shownRun.note or "")
    p.head:Hide(); p.rename:Hide()
    nb:Show()
    nb:SetFocus()
    nb:HighlightText()
  end)
  p.rename:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1)
    textTooltip(self, { "Rename this run", "Give it a name like \"ZF with Justas\". Leave it empty to go back to the date." })
  end)
  p.rename:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)); GameTooltip:Hide() end)
  p.nameEdit = nb

  -- join this run with the one before it (click twice)
  p.merge = button(p, "Merge with previous", 136, 20)
  p.merge:SetPoint("TOPRIGHT", 0, 0)
  p.merge:SetScript("OnClick", function(self)
    if armed[self] and time() - armed[self] < 4 then
      armed[self] = nil
      local runs = ns.GetRuns()
      local i = state.viewIndex or ns.LiveIndex(runs)
      local _, j = ns.PreviousOwnRun(runs, i)
      if j and ns.MergeWithPrevious(runs[i]) then
        if state.viewIndex then state.viewIndex = j end
        print(PREFIX .. "merged with the previous run.")
      end
      ns.Refresh()
    else
      armed[self] = time()
      self.label:SetText("Click again")
    end
  end)
  p.merge:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1)
    if self.tip then textTooltip(self, self.tip) end
  end)
  p.merge:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)); GameTooltip:Hide() end)

  p.level = text(p, "NumberGoUpBig")
  p.level:SetPoint("TOPLEFT", 0, -46)
  p.levelNote = text(p, "GameFontHighlightSmall")
  p.levelNote:SetPoint("LEFT", p.level, "RIGHT", 10, -1)

  local barW = W - 2 * PAD
  p.barBg = solid(p, 0.16, 0.16, 0.18, 1, "BACKGROUND")
  p.barBg:SetPoint("TOPLEFT", 0, -74)
  p.barBg:SetSize(barW, 12)
  p.barBefore = solid(p, 0.32, 0.32, 0.35, 1, "BORDER")
  p.barBefore:SetPoint("TOPLEFT", p.barBg, "TOPLEFT")
  p.barBefore:SetHeight(12)
  p.barGain = solid(p, ACCENT[1], ACCENT[2], ACCENT[3], 1, "ARTWORK")
  p.barGain:SetHeight(12)
  p.barW = barW
  p.barLeft = text(p, "GameFontDisableSmall")
  p.barLeft:SetPoint("TOPLEFT", p.barBg, "BOTTOMLEFT", 0, -4)
  p.barRight = text(p, "GameFontDisableSmall", "RIGHT")
  p.barRight:SetPoint("TOPRIGHT", p.barBg, "BOTTOMRIGHT", 0, -4)

  local gap = 8
  local tw = (barW - 2 * gap) / 3
  p.tiles = {}
  for i = 1, 6 do
    local t = tile(p, tw, 62)
    local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
    t:SetPoint("TOPLEFT", col * (tw + gap), -112 - row * (62 + gap))
    p.tiles[i] = t
  end

  local bw = (barW - gap) / 2
  local top = -112 - 2 * (62 + gap) - 2
  local bh = 150
  p.gear = listBox(p, bw, bh, 6)
  p.gear:SetPoint("TOPLEFT", 0, top)
  p.prof = listBox(p, bw, bh, 6)
  p.prof:SetPoint("TOPLEFT", bw + gap, top)
  local sw = (barW - 2 * gap) / 3
  p.kills = listBox(p, sw, bh, 6)
  p.kills:SetPoint("TOPLEFT", 0, top - bh - gap)
  p.zones = listBox(p, sw, bh, 6)
  p.zones:SetPoint("TOPLEFT", sw + gap, top - bh - gap)
  p.pvp = listBox(p, sw, bh, 6)
  p.pvp:SetPoint("TOPLEFT", 2 * (sw + gap), top - bh - gap)
end

local function gearRows(r)
  -- net change per slot over the whole run
  local net, order = {}, {}
  for _, g in ipairs(r.gearChanges) do
    if not net[g.slot] then net[g.slot] = { old = g.old }; order[#order + 1] = g.slot end
    net[g.slot].new = g.new
  end
  local rows = {}
  for _, slot in ipairs(order) do
    local v = net[slot]
    if v.old ~= v.new then
      rows[#rows + 1] = {
        left = v.new or (DIM .. "removed|r"),
        right = GREY .. (SLOT_NAMES[slot] or slot) .. "|r",
        link = v.new,
      }
    end
  end
  return rows
end

local function profRows(r)
  local names = {}
  for n in pairs(r.profStart) do names[n] = true end
  for n in pairs(r.profEnd) do names[n] = true end
  local rows = {}
  for n in pairs(names) do
    local a, b = r.profStart[n] or r.profEnd[n], r.profEnd[n] or r.profStart[n]
    local gain = (b[1] or 0) - (a[1] or 0)
    rows[#rows + 1] = {
      left = n,
      right = (gain > 0 and ("|cff66dd66+" .. gain .. "|r  ") or "") .. GREY .. (b[1] or 0) .. "/" .. (b[2] or "?") .. "|r",
      gain = gain, name = n,
    }
  end
  table.sort(rows, function(x, y) if x.gain ~= y.gain then return x.gain > y.gain end return x.name < y.name end)
  return rows
end

local function killRows(r)
  local rows = {}
  for mob, n in pairs(r.mobs) do rows[#rows + 1] = { left = mob, right = GREY .. n .. "|r", n = n } end
  table.sort(rows, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.left < b.left end)
  return rows
end

local function zoneRows(r)
  local rows, dungeons = {}, {}
  for _, d in ipairs(r.dungeons or {}) do
    local w = dungeonWith(d)
    dungeons[d.name] = dungeons[d.name] or {}
    table.insert(dungeons[d.name], clock(d.start) .. "-" .. clock(d.finish or d.start) .. (w ~= "" and ("  with " .. w) or "  solo"))
  end
  for zone, sec in pairs(r.zones or {}) do
    if sec >= 60 then
      local d = dungeons[zone]
      local tip
      if d then
        tip = { zone }
        for _, l in ipairs(d) do tip[#tip + 1] = l end
      end
      rows[#rows + 1] = { left = (d and (SKULL .. " ") or "") .. zone, right = GREY .. duration(sec) .. "|r", sec = sec, zone = zone, tip = tip }
    end
  end
  table.sort(rows, function(a, b) return a.sec > b.sec end)
  return rows
end

local function duelSummary(r)
  local n = r.duelsWon + r.duelsLost
  return n > 0 and (r.duelsWon .. " won, " .. r.duelsLost .. " lost") or nil
end

-- players you killed and players who killed you, then duels
local function pvpRows(r)
  local rows = {}
  local function add(map, right, tipLine)
    local list = {}
    for name, n in pairs(map or {}) do list[#list + 1] = { name = name, n = n } end
    table.sort(list, function(a, b) return a.n > b.n or (a.n == b.n and a.name < b.name) end)
    for _, v in ipairs(list) do
      local name = v.name == "?" and (DIM .. "someone (battleground)|r") or v.name
      rows[#rows + 1] = { left = name, right = right(v.n), tip = { v.name == "?" and "Battleground" or v.name, tipLine(v.n) } }
    end
  end
  add(r.victims, function(n) return GREEN .. "killed" .. (n > 1 and (" x" .. n) or "") .. "|r" end,
    function(n) return "You killed them " .. n .. (n == 1 and " time" or " times") end)
  add(r.killers, function(n) return RED .. "killed you" .. (n > 1 and (" x" .. n) or "") .. "|r" end,
    function(n) return "Killed you " .. n .. (n == 1 and " time" or " times") .. " (best guess)" end)
  -- kills the honor counter saw but chat didn't name (e.g. hidden chat in battlegrounds)
  local named = 0
  for _, n in pairs(r.victims or {}) do named = named + n end
  if r.pvpKills > named then
    rows[#rows + 1] = { left = DIM .. "unnamed kills|r", right = GREEN .. "x" .. (r.pvpKills - named) .. "|r" }
  end
  local duels = duelSummary(r)
  if duels then
    local tip = { "Duels" }
    for _, d in ipairs(r.duels) do tip[#tip + 1] = (d.won and (GREEN .. "won|r vs ") or (RED .. "lost|r vs ")) .. (d.opp or "?") end
    rows[#rows + 1] = { left = GREY .. "Duels|r", right = duels, tip = tip }
  end
  return rows
end

local function renderRun(p, r, isPast, runs, index)
  p.back:SetShown(isPast)
  p.head:ClearAllPoints()
  p.head:SetPoint("TOPLEFT", isPast and 86 or 0, -1)
  p.sub:ClearAllPoints()
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)

  if not r then
    p.head:SetText("No run yet")
    p.sub:SetText("Play a bit and it shows up here.")
    p.rename:Hide()
    p.merge:Hide()
    return
  end

  p.shownRun = r
  if not p.nameEdit:IsShown() then p.rename:Show() end
  local prev = runs and index and ns.PreviousOwnRun(runs, index)
  p.merge:SetShown(prev ~= nil)
  if prev then
    p.merge.tip = { "Merge with previous", "Joins this run with the run from " .. day(prev.start) .. ", " .. clock(prev.start) ..
      " (" .. duration(prev.playSeconds) .. ").", "Click twice." }
    if not (armed[p.merge] and time() - armed[p.merge] < 4) then
      armed[p.merge] = nil
      p.merge.label:SetText("Merge with previous")
    end
  end

  local when = day(r.start) .. ", " .. clock(r.start) .. (r.live and "" or ("-" .. clock(r.finish)))
  local extra = {}
  if r.logins > 1 then extra[#extra + 1] = r.logins .. " logins" end
  if r.reloads > 0 then extra[#extra + 1] = r.reloads .. (r.reloads == 1 and " reload" or " reloads") end
  if r.crashed then extra[#extra + 1] = "ended without logout" end
  if ns.IsMultiProfile() and r.ownerName then table.insert(extra, 1, r.ownerName) end
  local with = withNames(r, 3)
  if with ~= "" then extra[#extra + 1] = GREEN .. "with " .. with .. "|r" end
  local news = (runs and index) and ns.NewBests(runs, index) or {}
  if #news > 0 then extra[#extra + 1] = GOLDTXT .. "new best: " .. bestNames(news) .. "|r" end
  p.head:SetText(r.note or (r.live and "This run" or "Run from " .. day(r.start)))
  p.sub:SetText(when .. "  ·  " .. playedText(r) ..
    (#extra > 0 and ("  ·  " .. table.concat(extra, ", ")) or ""))

  -- level + bar
  local levels = (r.endLevel or 0) - (r.startLevel or 0)
  local pctStart = (r.startXPMax and r.startXPMax > 0) and r.startXP / r.startXPMax or 0
  local pctEnd = (r.endXPMax and r.endXPMax > 0) and r.endXP / r.endXPMax or 0
  if levels > 0 then
    p.level:SetText("Level " .. r.startLevel .. " -> " .. r.endLevel)
    p.levelNote:SetText(GREY .. "+" .. levels .. (levels == 1 and " level" or " levels") .. ", " ..
      math.floor(pctEnd * 100) .. "% into " .. r.endLevel .. "|r")
  else
    p.level:SetText("Level " .. (r.endLevel or "?"))
    p.levelNote:SetText(GREY .. "+" .. math.floor((pctEnd - pctStart) * 100 + 0.5) .. "% of a level (" ..
      math.floor(pctStart * 100) .. "% -> " .. math.floor(pctEnd * 100) .. "%)|r")
  end
  local before = levels > 0 and 0 or pctStart
  p.barBefore:SetWidth(math.max(0.01, before * p.barW))
  p.barBefore:SetShown(before > 0)
  p.barGain:ClearAllPoints()
  p.barGain:SetPoint("TOPLEFT", p.barBg, "TOPLEFT", before * p.barW, 0)
  p.barGain:SetWidth(math.max(0.01, (pctEnd - before) * p.barW))
  p.barLeft:SetText(comma(r.endXP) .. " / " .. comma(r.endXPMax) .. " XP")
  local ttl = timeToLevel(r)
  p.barRight:SetText(comma((r.endXPMax or 0) - (r.endXP or 0)) .. " XP to " .. ((r.endLevel or 0) + 1) ..
    (ttl and ("  ·  ~" .. duration(ttl) .. " at this pace") or "") ..
    (r.endRested > 0 and ("  ·  " .. comma(r.endRested) .. " rested") or ""))

  -- tiles
  local hours = hoursOf(r)
  local other = math.max(0, r.xpGained - r.xpFromKills - r.xpFromQuests)
  local net = r.endMoney - r.startMoney
  local t = p.tiles
  local ready = rateReady(activeSeconds(r))
  t[1]:Set("XP gained", comma(r.xpGained), ready and (comma(r.xpGained / hours) .. " per hour") or RATE_LATER, ttl and {
    "XP", comma(r.xpGained / hours) .. " XP per hour this run",
    "Next level in about " .. duration(ttl) .. " at this pace",
  } or nil)
  t[2]:Set("Gold", coins(net, true), ready and (coins(net / hours, true) .. " per hour") or RATE_LATER, {
    "Gold this run",
    "Looted: " .. coins(r.moneyLooted),
    "Quest rewards: " .. coins(r.moneyFromQuests),
    "Spent and other: " .. coins(net - r.moneyLooted - r.moneyFromQuests, true),
  })
  t[3]:Set("Mobs killed", comma(r.kills), comma(r.xpFromKills) .. " XP" .. (other > 0 and ("  ·  " .. comma(other) .. " other XP") or ""))
  local pkTip = {
    "Player kills (world PvP)",
    "Honorable kills credited to you, plus enemy players",
    "that were dead when your fight ended.",
    "Deaths to players are a best guess: your target or",
    "an enemy player targeting you when you died.",
  }
  if (r.bgKills or 0) + (r.bgDeaths or 0) > 0 then
    pkTip[#pkTip + 1] = GREY .. "Battlegrounds: " .. r.bgKills .. " kills, " .. r.bgDeaths ..
      " deaths (not counted here, see Battlegrounds)|r"
  end
  if duelSummary(r) then pkTip[#pkTip + 1] = "Duels: " .. duelSummary(r) end
  t[4]:Set("Player kills", (r.pvpKills > 0 and GREEN or "") .. r.pvpKills .. (r.pvpKills > 0 and "|r" or ""),
    r.pvpDeaths .. (r.pvpDeaths == 1 and " death" or " deaths") .. " to players", pkTip)
  t[5]:Set("Quests", r.quests, comma(r.xpFromQuests) .. " XP")
  local ilvl = (r.startIlvl and r.endIlvl and r.endIlvl ~= r.startIlvl)
    and ("item level " .. r.startIlvl .. " -> " .. r.endIlvl) or (r.endIlvl and ("item level " .. r.endIlvl) or "")
  t[6]:Set("Deaths", (r.deaths > 0 and RED or "") .. r.deaths .. (r.deaths > 0 and "|r" or ""), ilvl)

  p.gear:Fill("Gear changes", gearRows(r), "No gear swapped.")
  p.prof:Fill("Professions", profRows(r), "No professions found.")
  p.kills:Fill("Mobs killed", killRows(r), "No mobs killed yet.")
  p.zones:Fill("Zones", zoneRows(r), "Under a minute so far.")
  p.pvp:Fill("PvP", pvpRows(r), "No players killed.")
end

---------------------------------------------------------------------------
-- History page
---------------------------------------------------------------------------

local HISTORY_ROWS = 21
local COLS = { -- header, x offset, width, justify (laid out for 552 px, stretched to the window)
  { "Started", 0, 120, "LEFT" }, { "Played", 120, 60, "RIGHT" }, { "Level", 180, 70, "RIGHT" },
  { "XP", 250, 70, "RIGHT" }, { "Gold", 320, 100, "RIGHT" }, { "Mobs", 420, 46, "RIGHT" }, { "PvP", 466, 86, "RIGHT" },
}
do
  local k = (W - 2 * PAD) / 552
  for _, c in ipairs(COLS) do c[2], c[3] = math.floor(c[2] * k), math.floor(c[3] * k) end
end

local function buildHistoryPage(p)
  p.head = text(p, "GameFontHighlightLarge")
  p.head:SetPoint("TOPLEFT", 0, -1)
  p.sub = text(p, "GameFontDisableSmall")
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)
  for _, c in ipairs(COLS) do
    local h = text(p, "GameFontDisableSmall", c[4])
    h:SetPoint("TOPLEFT", c[2] + 6, -50)
    h:SetWidth(c[3])
    h:SetText(c[1])
  end
  local line = solid(p, unpack(LINE))
  line:SetPoint("TOPLEFT", 0, -64)
  line:SetSize(W - 2 * PAD, 1)
  p.rows = {}
  for i = 1, HISTORY_ROWS do
    local r = CreateFrame("Button", nil, p)
    r:SetSize(W - 2 * PAD, 21)
    r:SetPoint("TOPLEFT", 0, -66 - (i - 1) * 22)
    r.hl = solid(r, 1, 1, 1, 0.06, "BACKGROUND")
    r.hl:SetAllPoints()
    r.hl:Hide()
    r.cells = {}
    for j, c in ipairs(COLS) do
      local fs = text(r, "GameFontHighlightSmall", c[4])
      fs:SetPoint("LEFT", c[2] + 6, 0)
      fs:SetWidth(c[3])
      r.cells[j] = fs
    end
    r:SetScript("OnEnter", function(self)
      self.hl:Show()
      if self.tip then textTooltip(self, self.tip) end
    end)
    r:SetScript("OnLeave", function(self) self.hl:Hide(); GameTooltip:Hide() end)
    r:SetScript("OnClick", function(self)
      state.viewIndex = self.index
      ns.ShowTab("run")
    end)
    p.rows[i] = r
  end
  p.prev = button(p, "< Newer", 70, 20)
  p.prev:SetPoint("BOTTOMLEFT", 0, 0)
  p.prev:SetScript("OnClick", function() state.historyPage = state.historyPage - 1; ns.Refresh() end)
  p.next = button(p, "Older >", 70, 20)
  p.next:SetPoint("BOTTOMRIGHT", 0, 0)
  p.next:SetScript("OnClick", function() state.historyPage = state.historyPage + 1; ns.Refresh() end)
  p.pageText = text(p, "GameFontDisableSmall", "CENTER")
  p.pageText:SetPoint("BOTTOM", 0, 4)
end

local function renderHistory(p, runs)
  local total = 0
  for _, r in ipairs(runs) do total = total + r.playSeconds end
  p.head:SetText("All runs")
  p.sub:SetText(#runs .. " runs  ·  " .. duration(total) .. " played  ·  click a run to open it")
  local pagesN = math.max(1, math.ceil(#runs / HISTORY_ROWS))
  state.historyPage = math.min(math.max(1, state.historyPage), pagesN)
  local first = #runs - (state.historyPage - 1) * HISTORY_ROWS -- newest first
  local multi = ns.IsMultiProfile()
  local held = {} -- run index -> records it currently holds
  local bests = ns.GetBests(runs)
  for _, b in ipairs(ns.BESTS) do
    local best = bests[b.key]
    if best then held[best.index] = held[best.index] or {}; table.insert(held[best.index], b.label) end
  end
  for i, row in ipairs(p.rows) do
    local idx = first - i + 1
    local r = runs[idx]
    if r then
      local lv = levelFrac(r.endLevel, r.endXP, r.endXPMax) - levelFrac(r.startLevel, r.startXP, r.startXPMax)
      local c = row.cells
      c[1]:SetText((r.live and "|cff66bbff" or "") .. (r.note or (day(r.start) .. " " .. clock(r.start))) .. (r.live and "|r" or "") ..
        (held[idx] and (" " .. STAR) or ""))
      local tip = {}
      if r.note then tip[#tip + 1] = r.note .. GREY .. "  " .. day(r.start) .. ", " .. clock(r.start) .. "|r" end
      if multi and r.ownerName then tip[#tip + 1] = r.ownerName end
      local with = withNames(r)
      if with ~= "" then tip[#tip + 1] = GREEN .. "With " .. with .. "|r" end
      for _, d in ipairs(r.dungeons or {}) do tip[#tip + 1] = SKULL .. " " .. d.name end
      if held[idx] then tip[#tip + 1] = GOLDTXT .. "Record: " .. table.concat(held[idx], ", ") .. "|r" end
      if #tip > 0 then tip[#tip + 1] = DIM .. "Click to open|r" end
      row.tip = #tip > 0 and tip or nil
      c[2]:SetText(duration(r.playSeconds))
      c[3]:SetText(r.startLevel == r.endLevel and (r.endLevel .. GREY .. string.format(" (+%.2f)", lv) .. "|r")
        or (r.startLevel .. " -> " .. r.endLevel))
      c[4]:SetText(comma(r.xpGained))
      c[5]:SetText(coins(r.endMoney - r.startMoney, true))
      c[6]:SetText(comma(r.kills))
      c[7]:SetText((r.pvpKills + r.pvpDeaths) > 0 and (GREEN .. r.pvpKills .. "K|r " .. RED .. r.pvpDeaths .. "D|r") or (DIM .. "-|r"))
      row.index = idx
      row:Show()
    else
      row:Hide()
    end
  end
  p.pageText:SetText("Page " .. state.historyPage .. " of " .. pagesN)
  setEnabled(p.prev, state.historyPage > 1)
  setEnabled(p.next, state.historyPage < pagesN)
end

---------------------------------------------------------------------------
-- Progress page
---------------------------------------------------------------------------

local BARS = 30

local function buildProgressPage(p)
  p.head = text(p, "GameFontHighlightLarge")
  p.head:SetPoint("TOPLEFT", 0, -1)
  p.sub = text(p, "GameFontDisableSmall")
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)
  local gap = 8
  local tw = (W - 2 * PAD - 2 * gap) / 3
  p.tiles = {}
  for i = 1, 6 do
    local t = tile(p, tw, 62)
    local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
    t:SetPoint("TOPLEFT", col * (tw + gap), -46 - row * (62 + gap))
    p.tiles[i] = t
  end

  local chart = CreateFrame("Frame", nil, p, "BackdropTemplate")
  backdrop(chart, PANEL)
  chart:SetPoint("TOPLEFT", 0, -186)
  chart:SetSize(W - 2 * PAD, 150)
  p.chartTitle = text(chart, "GameFontNormalSmall")
  p.chartTitle:SetPoint("TOPLEFT", 10, -8)
  p.chartMax = text(chart, "GameFontDisableSmall", "RIGHT")
  p.chartMax:SetPoint("TOPRIGHT", -10, -8)
  local plotW, plotH = W - 2 * PAD - 20, 90
  p.plotH = plotH
  local base = solid(chart, unpack(LINE))
  base:SetPoint("BOTTOMLEFT", 10, 26)
  base:SetSize(plotW, 1)
  p.bars = {}
  local slot = plotW / BARS
  for i = 1, BARS do
    local b = CreateFrame("Button", nil, chart)
    b:SetSize(slot, plotH)
    b:SetPoint("BOTTOMLEFT", 10 + (i - 1) * slot, 27)
    b.fill = solid(b, ACCENT[1], ACCENT[2], ACCENT[3], 1)
    b.fill:SetPoint("BOTTOMLEFT", 1, 0)
    b.fill:SetWidth(math.max(2, slot - 3))
    b.label = text(chart, "GameFontDisableSmall", "CENTER")
    b.label:SetPoint("TOP", b, "BOTTOM", 0, -4)
    b:SetScript("OnEnter", function(self)
      self.fill:SetAlpha(0.75)
      if self.tip then textTooltip(self, self.tip) end
    end)
    b:SetScript("OnLeave", function(self) self.fill:SetAlpha(1); GameTooltip:Hide() end)
    b:SetScript("OnClick", function(self)
      if self.index then state.viewIndex = self.index; ns.ShowTab("run") end
    end)
    p.bars[i] = b
  end

  -- levels: time played at each level and where
  local gap = 8
  local lw = math.floor((W - 2 * PAD - gap) * 0.64)
  p.levels = listBox(p, lw, 214, 10)
  p.levels:SetPoint("TOPLEFT", 0, -344)
  p.bests = listBox(p, W - 2 * PAD - gap - lw, 214, 10)
  p.bests:SetPoint("TOPLEFT", lw + gap, -344)
end

local function renderProgress(p, runs)
  local c = ns.GetCharacter()
  p.head:SetText("Progress")
  if #runs == 0 then
    p.sub:SetText("No runs yet.")
    p.bests:Fill("Personal bests", {}, "No runs yet.")
    p.levels:Fill("Levels", {}, "No runs yet.")
    return
  end
  local first, last = runs[1], runs[#runs]
  local played, xp, kills, won, lost, quests, deaths, pk, pd = 0, 0, 0, 0, 0, 0, 0, 0, 0
  local active = 0
  for _, r in ipairs(runs) do
    played, xp, kills = played + r.playSeconds, xp + r.xpGained, kills + r.kills
    active = active + activeSeconds(r)
    won, lost, quests, deaths = won + r.duelsWon, lost + r.duelsLost, quests + r.quests, deaths + r.deaths
    pk, pd = pk + r.pvpKills, pd + r.pvpDeaths
  end
  local multi = ns.IsMultiProfile()
  p.sub:SetText((multi and ns.ProfileName() or ((c and (c.fullName or c.name)) or "")) .. "  ·  since " .. day(first.start) .. " " .. date("%Y", first.start))
  local t = p.tiles
  if multi then
    -- several characters: levels gained added up, highest level now
    local firstOf, lastOf, gained, top, n = {}, {}, 0, 0, 0
    for _, r in ipairs(runs) do firstOf[r.owner] = firstOf[r.owner] or r; lastOf[r.owner] = r end
    for o, a in pairs(firstOf) do
      local z = lastOf[o]
      n = n + 1
      gained = gained + levelFrac(z.endLevel, z.endXP, z.endXPMax) - levelFrac(a.startLevel, a.startXP, a.startXPMax)
      top = math.max(top, z.endLevel or 0)
    end
    t[1]:Set("Characters", n .. "  ·  top level " .. top, string.format("%.2f levels gained", gained))
  else
    t[1]:Set("Level", first.startLevel .. " -> " .. last.endLevel,
      string.format("%.2f levels gained", levelFrac(last.endLevel, last.endXP, last.endXPMax) - levelFrac(first.startLevel, first.startXP, first.startXPMax)))
  end
  t[2]:Set("Played", duration(played), #runs .. " runs, " .. duration(played / #runs) .. " average")
  t[3]:Set("XP gained", comma(xp), rateReady(active) and (comma(xp / math.max(active / 3600, 1 / 60)) .. " per hour") or RATE_LATER)
  local m0, m1 = ns.ProfileMoney(runs)
  t[4]:Set("Gold", coins(m1 - m0, true), "now " .. coins(m1))
  t[5]:Set("Mobs killed", comma(kills), quests .. " quests  ·  " .. deaths .. " deaths")
  t[6]:Set("Player kills", comma(pk), pd .. (pd == 1 and " death" or " deaths") .. " to players" ..
    ((won + lost) > 0 and ("  ·  duels " .. won .. "/" .. (won + lost)) or ""))

  -- XP per run, last BARS runs
  local from = math.max(1, #runs - BARS + 1)
  local maxXP = 1
  for i = from, #runs do maxXP = math.max(maxXP, runs[i].xpGained) end
  p.chartTitle:SetText("XP per run" .. (#runs > BARS and (" (last " .. BARS .. ")") or ""))
  p.chartMax:SetText("max " .. comma(maxXP))
  local labelEvery = math.ceil((#runs - from + 1) / 8)
  for i, b in ipairs(p.bars) do
    local idx = from + i - 1
    local r = runs[idx]
    if r then
      b.fill:SetHeight(math.max(1, r.xpGained / maxXP * (p.plotH - 4)))
      b.fill:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], r.live and 0.65 or 1)
      b.index = idx
      b.tip = {
        day(r.start) .. ", " .. clock(r.start) .. (r.live and "  (now)" or ""),
        comma(r.xpGained) .. " XP in " .. duration(r.playSeconds),
        "Level " .. r.startLevel .. " -> " .. r.endLevel .. "  ·  " .. r.kills .. " mobs  ·  " .. r.quests .. " quests",
      }
      local zl = {}
      for z, sec in pairs(r.zones or {}) do if sec >= 60 then zl[#zl + 1] = { z = z, sec = sec } end end
      table.sort(zl, function(a2, b2) return a2.sec > b2.sec end)
      for k = 1, math.min(4, #zl) do b.tip[#b.tip + 1] = GREY .. zl[k].z .. "  " .. duration(zl[k].sec) .. "|r" end
      if r.note then b.tip[#b.tip + 1] = r.note end
      b.tip[#b.tip + 1] = DIM .. "Click to open|r"
      b.label:SetText(((i - 1) % labelEvery == 0) and date("%d/%m", r.start) or "")
      b:Show(); b.label:Show()
    else
      b:Hide(); b.label:Hide()
    end
  end

  local bests, rows = ns.GetBests(runs), {}
  local fmt = BEST_FMT
  for _, b in ipairs(ns.BESTS) do
    local best = bests[b.key]
    if best then
      local r = runs[best.index]
      rows[#rows + 1] = {
        left = b.label,
        right = fmt[b.key](best.value),
        index = best.index,
        tip = r.note and { b.label, day(r.start) .. ", " .. clock(r.start), r.note, DIM .. "Click to open|r" }
          or { b.label, day(r.start) .. ", " .. clock(r.start), DIM .. "Click to open|r" },
      }
    end
  end
  p.bests:Fill("Personal bests", rows, "Play a run of 30 minutes or more.")

  -- level timeline, newest level first
  local tl, lrows = ns.LevelTimeline(), {}
  local cur = runs[#runs] and runs[#runs].endLevel
  for k = #tl, 1, -1 do
    local e = tl[k]
    local zl = {}
    for z, sec in pairs(e.zones) do if sec >= 60 then zl[#zl + 1] = { z = z, sec = sec } end end
    table.sort(zl, function(a2, b2) return a2.sec > b2.sec end)
    local names = {}
    for j = 1, math.min(2, #zl) do names[j] = zl[j].z end
    local tip = { "Level " .. e.level .. (e.level == cur and "  (now)" or "") }
    tip[#tip + 1] = (e.level == cur and "Played so far: " or "Took: ") .. duration(e.play) ..
      (e.estimated and (DIM .. "  (partly estimated)|r") or "")
    if e.reached then tip[#tip + 1] = "Reached " .. day(e.reached) .. ", " .. clock(e.reached) end
    for j = 1, math.min(8, #zl) do tip[#tip + 1] = GREY .. zl[j].z .. "  " .. duration(zl[j].sec) .. "|r" end
    lrows[#lrows + 1] = {
      left = (e.level == cur and "|cff66bbff" or "") .. e.level .. (e.level == cur and "|r" or "") ..
        GREY .. "   " .. (#names > 0 and table.concat(names, ", ") or "-") .. (#zl > 2 and (", +" .. (#zl - 2)) or "") .. "|r",
      right = duration(e.play) .. (e.reached and (GREY .. "  " .. date("%d/%m", e.reached) .. "|r") or ""),
      tip = tip,
    }
  end
  p.levels:Fill("Levels  " .. GREY .. "time played and where|r", lrows, "Level up to start the timeline.")
end

---------------------------------------------------------------------------
-- Dungeons page
---------------------------------------------------------------------------

local DUNGEON_ROWS = 13
local DCOLS = { -- header, x, width, justify (for 552 px, stretched like COLS)
  { "Started", 0, 86, "LEFT" }, { "Dungeon", 86, 124, "LEFT" }, { "Time", 210, 50, "RIGHT" },
  { "XP", 260, 62, "RIGHT" }, { "Gold", 322, 74, "RIGHT" }, { "Deaths", 396, 42, "RIGHT" }, { "With", 444, 108, "LEFT" },
}
do
  local k = (W - 2 * PAD) / 552
  for _, c in ipairs(DCOLS) do c[2], c[3] = math.floor(c[2] * k), math.floor(c[3] * k) end
end

local function dungeonTip(d)
  local t = { d.name, day(d.start) .. ", " .. clock(d.start) .. "-" .. clock(d.finish) .. "  ·  " .. duration(d.finish - d.start) }
  if d.visits > 1 then t[#t + 1] = GREY .. d.visits .. " visits (ran back in after a wipe or a break)|r" end
  if d.tracked then
    t[#t + 1] = comma(d.xp) .. " XP  ·  " .. comma(d.xp / math.max(d.finish - d.start, 60) * 3600) .. " per hour"
    t[#t + 1] = "Gold: " .. coins(d.money, true) .. "  ·  deaths: " .. d.deaths
  else
    t[#t + 1] = DIM .. "From before dungeon tracking: no XP, gold or loot.|r"
  end
  if #d.bosses > 0 then t[#t + 1] = "Bosses: " .. table.concat(d.bosses, ", ") end
  local names = {}
  for n in pairs(d.with) do names[#names + 1] = n end
  table.sort(names)
  if #names > 0 then t[#t + 1] = GREEN .. "With " .. table.concat(names, ", ") .. "|r" end
  for i, l in ipairs(d.loot) do
    if i > 6 then t[#t + 1] = DIM .. "+" .. (#d.loot - 6) .. " more items|r"; break end
    t[#t + 1] = l.link .. (l.n > 1 and (" x" .. l.n) or "") .. (l.worn and (GREY .. " (equipped)|r") or "")
  end
  return t
end

local function buildDungeonsPage(p)
  p.head = text(p, "GameFontHighlightLarge")
  p.head:SetPoint("TOPLEFT", 0, -1)
  p.head:SetText("Dungeons")
  p.sub = text(p, "GameFontDisableSmall")
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)
  p.older = button(p, "Older >", 70, 20)
  p.older:SetPoint("TOPRIGHT", 0, 0)
  p.older:SetScript("OnClick", function() state.dungeonPage = (state.dungeonPage or 1) + 1; ns.Refresh() end)
  p.newer = button(p, "< Newer", 70, 20)
  p.newer:SetPoint("RIGHT", p.older, "LEFT", -6, 0)
  p.newer:SetScript("OnClick", function() state.dungeonPage = math.max(1, (state.dungeonPage or 1) - 1); ns.Refresh() end)

  for _, c in ipairs(DCOLS) do
    local h = text(p, "GameFontDisableSmall", c[4])
    h:SetPoint("TOPLEFT", c[2] + 6, -50)
    h:SetWidth(c[3])
    h:SetText(c[1])
  end
  local line = solid(p, unpack(LINE))
  line:SetPoint("TOPLEFT", 0, -64)
  line:SetSize(W - 2 * PAD, 1)
  p.rows = {}
  for i = 1, DUNGEON_ROWS do
    local r = CreateFrame("Button", nil, p)
    r:SetSize(W - 2 * PAD, 21)
    r:SetPoint("TOPLEFT", 0, -66 - (i - 1) * 22)
    r.hl = solid(r, 1, 1, 1, 0.06, "BACKGROUND")
    r.hl:SetAllPoints()
    r.hl:Hide()
    r.cells = {}
    for j, c in ipairs(DCOLS) do
      local fs = text(r, "GameFontHighlightSmall", c[4])
      fs:SetPoint("LEFT", c[2] + 6, 0)
      fs:SetWidth(c[3])
      fs:SetWordWrap(false)
      r.cells[j] = fs
    end
    r:SetScript("OnEnter", function(self) self.hl:Show(); if self.tip then textTooltip(self, self.tip) end end)
    r:SetScript("OnLeave", function(self) self.hl:Hide(); GameTooltip:Hide() end)
    p.rows[i] = r
  end
  p.empty = text(p, "GameFontDisable")
  p.empty:SetPoint("TOPLEFT", 6, -74)

  local gap = 8
  local bw = (W - 2 * PAD - gap) / 2
  p.byName = listBox(p, bw, 200, 9)
  p.byName:SetPoint("TOPLEFT", 0, -358)
  p.loot = listBox(p, bw, 200, 9)
  p.loot:SetPoint("TOPLEFT", bw + gap, -358)
end

local function renderDungeons(p)
  local all = ns.DungeonRuns()
  local total = 0
  for _, d in ipairs(all) do total = total + (d.finish - d.start) end
  p.sub:SetText(#all == 0 and "Every dungeon you run shows up here: time, XP, gold, deaths, bosses, loot and who was with you."
    or (#all .. (#all == 1 and " dungeon run" or " dungeon runs") .. "  ·  " .. duration(total) .. " inside  ·  hover a run for bosses and loot"))
  local pages = math.max(1, math.ceil(#all / DUNGEON_ROWS))
  state.dungeonPage = math.min(state.dungeonPage or 1, pages)
  p.newer:SetEnabled(state.dungeonPage > 1)
  p.older:SetEnabled(state.dungeonPage < pages)
  p.empty:SetText(#all == 0 and "No dungeons yet." or "")

  local first = #all - (state.dungeonPage - 1) * DUNGEON_ROWS -- newest first
  for i, row in ipairs(p.rows) do
    local d = all[first - i + 1]
    if d then
      local c = row.cells
      local names = {}
      for n in pairs(d.with) do names[#names + 1] = n end
      table.sort(names)
      c[1]:SetText((d.live and "|cff66bbff" or "") .. day(d.start) .. (d.live and "|r" or ""))
      c[2]:SetText(SKULL .. " " .. d.name)
      c[3]:SetText(duration(d.finish - d.start))
      c[4]:SetText(d.tracked and comma(d.xp) or (DIM .. "-|r"))
      c[5]:SetText(d.tracked and coins(d.money, true) or (DIM .. "-|r"))
      c[6]:SetText(d.tracked and ((d.deaths > 0 and RED or "") .. d.deaths .. (d.deaths > 0 and "|r" or "")) or (DIM .. "-|r"))
      c[7]:SetText(#names > 0 and (GREY .. table.concat(names, ", ") .. "|r") or (DIM .. "solo|r"))
      row.tip = dungeonTip(d)
      row:Show()
    else
      row:Hide()
    end
  end

  -- per dungeon: how often, average and best time
  local by, order = {}, {}
  for _, d in ipairs(all) do
    local e = by[d.name]
    if not e then e = { name = d.name, n = 0, time = 0, best = nil, xp = 0, tracked = 0 }; by[d.name] = e; order[#order + 1] = e end
    local t = d.finish - d.start
    e.n, e.time = e.n + 1, e.time + t
    if not d.live and (not e.best or t < e.best) then e.best = t end
    if d.tracked then e.xp, e.tracked = e.xp + d.xp, e.tracked + 1 end
  end
  table.sort(order, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.name < b.name end)
  local rows = {}
  for _, e in ipairs(order) do
    rows[#rows + 1] = {
      left = SKULL .. " " .. e.name,
      right = "x" .. e.n .. GREY .. "  avg " .. duration(e.time / e.n) .. (e.best and ("  ·  best " .. duration(e.best)) or "") .. "|r",
      tip = { e.name, e.n .. (e.n == 1 and " run" or " runs") .. ", " .. duration(e.time) .. " in total",
        "Average " .. duration(e.time / e.n) .. (e.best and (", best " .. duration(e.best)) or ""),
        e.tracked > 0 and ("Average XP: " .. comma(e.xp / e.tracked)) or nil },
    }
  end
  p.byName:Fill("By dungeon", rows, "No dungeons yet.")

  -- loot from dungeons, newest first
  local loot = {}
  for k = #all, 1, -1 do
    local d = all[k]
    for _, l in ipairs(d.loot) do
      loot[#loot + 1] = { left = l.link, link = l.link,
        right = GREY .. (l.n > 1 and ("x" .. l.n .. "  ") or "") .. d.name .. "  " .. date("%d/%m", d.start) .. "|r" }
    end
  end
  p.loot:Fill("Loot  " .. GREY .. "green or better|r", loot, "Nothing yet. Items you get inside show up here.")
end

---------------------------------------------------------------------------
-- Battlegrounds page
---------------------------------------------------------------------------

local BG_RESULT = {
  win = "|cff66dd66Won|r", loss = "|cffff5555Lost|r", left = "|cff888888Left|r", playing = "|cff66bbffPlaying|r",
  unknown = "|cff888888Result not recorded|r",
}
-- the four battlegrounds, in bracket order; a match's name is matched by a word in it
local BGS = {
  { name = "Warsong Gulch", match = "warsong" },
  { name = "Arathi Basin", match = "arathi" },
  { name = "Darkspear Islands", match = "darkspear" },
  { name = "Alterac Valley", match = "alterac" },
}
local MARKS_WIN, MARKS_LOSS = 3, 1 -- Marks of Honor a match pays
local STRIP = 14 -- last results shown as small squares

local function bgFor(name)
  local low = (name or ""):lower()
  for _, b in ipairs(BGS) do if low:find(b.match, 1, true) then return b end end
end

-- everything one row (or the whole page) shows, from a list of matches
local function bgStats(games)
  local e = { n = #games, won = 0, lost = 0, left = 0, unknown = 0, time = 0, timed = 0, kb = 0, hk = 0, deaths = 0,
    honor = 0, scored = 0, honored = 0, stats = {}, statN = {}, results = {} }
  for _, g in ipairs(games) do
    if not g.noTime then e.time, e.timed = e.time + (g.finish - g.start), e.timed + 1 end
    if g.result == "unknown" then e.unknown = e.unknown + 1 end
    if g.result == "win" then e.won = e.won + 1 elseif g.result == "loss" then e.lost = e.lost + 1
    elseif g.result == "left" then e.left = e.left + 1 end
    e.results[#e.results + 1] = g.result
    local m = g.me
    if m then
      e.scored = e.scored + 1
      e.kb, e.hk = e.kb + (m.kb or 0), e.hk + (m.hk or 0)
      e.deaths, e.deathN = e.deaths + (m.deaths or g.deaths or 0), (e.deathN or 0) + 1
      if m.honor then e.honor, e.honored = e.honor + m.honor, e.honored + 1 end
      if not e.bestKB or (m.kb or 0) > e.bestKB then e.bestKB = m.kb or 0 end
      if not e.bestHK or (m.hk or 0) > e.bestHK then e.bestHK = m.hk or 0 end
      if m.honor and (not e.bestHonor or m.honor > e.bestHonor) then e.bestHonor = m.honor end
      for k, v in pairs(m.stats or {}) do e.stats[k] = (e.stats[k] or 0) + v; e.statN[k] = (e.statN[k] or 0) + 1 end
    else
      e.deaths, e.deathN = e.deaths + (g.deaths or 0), (e.deathN or 0) + 1
    end
    if g.result == "win" and (not e.fastest or g.finish - g.start < e.fastest) then e.fastest = g.finish - g.start end
    if g.rep and g.rep.now and g.rep.start then
      e.repGain = (e.repGain or 0) + (g.rep.now - g.rep.start)
      e.repN = (e.repN or 0) + 1
      e.repName, e.repReaction = g.rep.name, g.rep.reaction or e.repReaction
    end
    e.last = g
  end
  e.marks = e.won * MARKS_WIN + e.lost * MARKS_LOSS
  return e
end

local function pct(won, lost)
  local d = won + lost
  return d > 0 and math.floor(won / d * 100 + 0.5) or nil
end
local function avg1(v, d) return d > 0 and string.format("%.1f", v / d) or "-" end
local function ago(t)
  local d = time() - t
  if d < 3600 then return math.max(1, math.floor(d / 60)) .. "m ago" end
  if d < 86400 then return math.floor(d / 3600) .. "h ago" end
  return math.floor(d / 86400) .. "d ago"
end

local function buildBGPage(p)
  p.head = text(p, "GameFontHighlightLarge")
  p.head:SetPoint("TOPLEFT", 0, -1)
  p.head:SetText("Battlegrounds")
  p.sub = text(p, "GameFontDisableSmall")
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)

  local gap = 8
  local cw = W - 2 * PAD
  local tw = (cw - 5 * gap) / 6
  p.tiles = {}
  for i = 1, 6 do
    local t = tile(p, tw, 56)
    t:SetPoint("TOPLEFT", (i - 1) * (tw + gap), -46)
    p.tiles[i] = t
  end

  -- one row per battleground
  local top, rowH, rgap = 110, 108, 8
  local leftW = 190
  local cellW = (cw - leftW - 10) / 3
  p.rows = {}
  for i, b in ipairs(BGS) do
    local r = CreateFrame("Frame", nil, p, "BackdropTemplate")
    r:SetSize(cw, rowH)
    r:SetPoint("TOPLEFT", 0, -top - (i - 1) * (rowH + rgap))
    backdrop(r, PANEL)
    r.name = text(r, "GameFontNormal")
    r.name:SetPoint("TOPLEFT", 10, -10)
    r.name:SetText(b.name)
    r.info = text(r, "GameFontDisableSmall")
    r.info:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -4)
    r.info:SetWidth(leftW - 14)
    r.rep = text(r, "GameFontHighlightSmall")
    r.rep:SetPoint("TOPLEFT", r.info, "BOTTOMLEFT", 0, -5)
    r.rep:SetWidth(leftW - 14)
    r.rep:SetJustifyH("LEFT")
    r.obj = text(r, "GameFontHighlightSmall")
    r.obj:SetPoint("TOPLEFT", r.rep, "BOTTOMLEFT", 0, -4)
    r.obj:SetWidth(leftW - 14)
    r.obj:SetJustifyH("LEFT")
    -- last results as small squares, newest on the right
    r.strip = {}
    for k = 1, STRIP do
      local sq = solid(r, 0.3, 0.3, 0.3, 1)
      sq:SetSize(9, 9)
      sq:SetPoint("BOTTOMLEFT", 10 + (k - 1) * 12, 10)
      r.strip[k] = sq
    end
    r.cells = {}
    for k = 1, 6 do
      local c = CreateFrame("Frame", nil, r)
      c:SetSize(cellW - 6, 46)
      c:SetPoint("TOPLEFT", leftW + ((k - 1) % 3) * cellW, -8 - math.floor((k - 1) / 3) * 50)
      c.label = text(c, "GameFontDisableSmall")
      c.label:SetPoint("TOPLEFT", 0, 0)
      c.value = text(c, "GameFontHighlightLarge")
      c.value:SetPoint("TOPLEFT", c.label, "BOTTOMLEFT", 0, -2)
      c.note = text(c, "GameFontDisableSmall")
      c.note:SetPoint("TOPLEFT", c.value, "BOTTOMLEFT", 0, -2)
      c.note:SetWidth(cellW - 8)
      c.note:SetWordWrap(false)
      function c:Set(l, v, n) self.label:SetText(l); self.value:SetText(v); self.note:SetText(n or "") end
      r.cells[k] = c
    end
    r.none = text(r, "GameFontDisable")
    r.none:SetPoint("LEFT", leftW, 0)
    r:EnableMouse(true)
    r:SetScript("OnEnter", function(self) if self.tip then textTooltip(self, self.tip) end end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    p.rows[i] = r
  end
end

local function renderBG(p)
  local games = ns.BGGames()
  local all = bgStats(games)
  p.sub:SetText(#games == 0 and "Your results in each battleground, from the scoreboard at the end of every match."
    or (#games .. (#games == 1 and " match" or " matches") .. " since " .. day(games[1].start) ..
      "  ·  hover a battleground for its last matches"))
  local t = p.tiles
  local wr = pct(all.won, all.lost)
  t[1]:Set("Matches", comma(all.n), all.won .. " won  ·  " .. all.lost .. " lost" .. (all.left > 0 and ("  ·  " .. all.left .. " left") or "") ..
    (all.unknown > 0 and ("  ·  " .. all.unknown .. " ?") or ""))
  t[2]:Set("Win rate", wr and (wr .. "%") or "-", wr and (all.won .. "-" .. all.lost) or "no finished matches")
  t[3]:Set("Honor", all.honored > 0 and comma(all.honor) or "-", all.honored > 0 and ("avg " .. comma(all.honor / all.honored) .. " a match") or "from the scoreboard")
  t[4]:Set("Marks of Honor", comma(all.marks), MARKS_WIN .. " a win, " .. MARKS_LOSS .. " a loss",
    { "Marks of Honor", MARKS_WIN .. " for a win and " .. MARKS_LOSS .. " for a loss, of that battleground.", "Worked out from your results." })
  t[5]:Set("Killing blows", comma(all.kb), "avg " .. avg1(all.kb, all.scored) .. " a match")
  t[6]:Set("Time", duration(all.time), all.timed > 0 and ("avg " .. duration(all.time / all.timed)) or "")

  -- matches per battleground
  local per = {}
  for _, b in ipairs(BGS) do per[b] = {} end
  for _, g in ipairs(games) do
    local b = bgFor(g.name)
    if b then table.insert(per[b], g) end
  end
  for i, b in ipairs(BGS) do
    local r = p.rows[i]
    local list = per[b]
    local e = bgStats(list)
    local played = e.n > 0
    for _, c in ipairs(r.cells) do c:SetShown(played) end
    r.none:SetText(played and "" or "Not played yet.")
    if not played then
      r.info:SetText("")
      r.rep:SetText("")
      r.obj:SetText("")
      for _, sq in ipairs(r.strip) do sq:Hide() end
      r.tip = nil
    else
      r.info:SetText(e.n .. (e.n == 1 and " match" or " matches") .. "  ·  last " .. ago(e.last.start))
      -- the battleground's reputation: gained in its matches, and where you stand now
      if e.repN then
        local standing = e.repReaction and _G["FACTION_STANDING_LABEL" .. e.repReaction]
        r.rep:SetText("|cffffd100" .. e.repName .. "|r  " .. GREEN .. "+" .. comma(e.repGain) .. "|r" ..
          GREY .. "  ·  +" .. comma(e.repGain / e.repN) .. " a match" .. (standing and ("  ·  " .. standing) or "") .. "|r")
      else
        r.rep:SetText("")
      end
      -- objectives: average per match, from the scoreboard
      local obj = {}
      for k, v in pairs(e.stats) do if v > 0 then obj[#obj + 1] = k .. " " .. avg1(v, e.statN[k]) end end
      table.sort(obj)
      r.obj:SetText(#obj > 0 and (GREY .. "avg|r " .. table.concat(obj, GREY .. "  ·  |r")) or "")
      -- last results, oldest to newest
      local from = math.max(1, #e.results - STRIP + 1)
      for k, sq in ipairs(r.strip) do
        local res = e.results[from + k - 1]
        if res then
          if res == "win" then sq:SetColorTexture(0.35, 0.8, 0.35, 1)
          elseif res == "loss" then sq:SetColorTexture(0.85, 0.3, 0.3, 1)
          elseif res == "playing" then sq:SetColorTexture(0.4, 0.7, 1, 1)
          elseif res == "unknown" then sq:SetColorTexture(0.2, 0.2, 0.22, 1)
          else sq:SetColorTexture(0.4, 0.4, 0.4, 1) end
          sq:Show()
        else
          sq:Hide()
        end
      end
      local c = r.cells
      local w = pct(e.won, e.lost)
      local wcol = w and (w >= 50 and GREEN or RED) or ""
      c[1]:Set("Win rate", w and (wcol .. w .. "%|r") or "-",
        e.won .. " won  ·  " .. e.lost .. " lost" .. (e.left > 0 and ("  ·  " .. e.left .. " left") or "") ..
        (e.unknown > 0 and ("  ·  " .. e.unknown .. " not recorded") or ""))
      c[2]:Set("Honor", e.honored > 0 and comma(e.honor) or "-",
        (e.honored > 0 and ("avg " .. comma(e.honor / e.honored) .. "  ·  ") or "") .. e.marks .. " marks")
      c[3]:Set("Killing blows", avg1(e.kb, e.scored), "a match  ·  best " .. (e.bestKB or 0) .. "  ·  " .. e.kb .. " total")
      c[4]:Set("Honorable kills", avg1(e.hk, e.scored), "a match  ·  best " .. (e.bestHK or 0))
      c[5]:Set("Deaths", avg1(e.deaths, e.deathN or 0),
        "a match  ·  K/D " .. (e.deaths > 0 and string.format("%.1f", e.kb / e.deaths) or (e.kb > 0 and "all wins" or "-")))
      c[6]:Set("Time", e.timed > 0 and duration(e.time / e.timed) or "-", e.fastest and ("a match  ·  fastest win " .. duration(e.fastest)) or "a match")
      -- tooltip: the last few matches
      local tip = { b.name, e.n .. " matches: " .. e.won .. " won, " .. e.lost .. " lost" .. (e.left > 0 and (", " .. e.left .. " left") or "") ..
        (e.unknown > 0 and (", " .. e.unknown .. " without a result") or "") }
      if e.bestHonor then tip[#tip + 1] = "Most honor in a match: " .. comma(e.bestHonor) end
      if e.repN then tip[#tip + 1] = e.repName .. ": +" .. comma(e.repGain) .. " over " .. e.repN .. (e.repN == 1 and " match" or " matches") end
      tip[#tip + 1] = " "
      for k = #list, math.max(1, #list - 4), -1 do
        local g = list[k]
        local m = g.me
        tip[#tip + 1] = (BG_RESULT[g.result] or "") .. "  " .. day(g.start) .. " " .. clock(g.start) .. GREY .. "  " ..
          (g.noTime and "" or duration(g.finish - g.start)) .. (m and ("  ·  " .. (m.kb or 0) .. " KB, " .. (m.hk or 0) .. " HK, " ..
          (m.deaths or 0) .. " deaths" .. (m.honor and (", " .. comma(m.honor) .. " honor") or "")) or "") ..
          ((g.rep and g.rep.now and g.rep.start) and (", +" .. comma(g.rep.now - g.rep.start) .. " rep") or "") .. "|r"
      end
      r.tip = tip
    end
  end
end

---------------------------------------------------------------------------
-- PvP page
---------------------------------------------------------------------------

local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
local CLASS_ROWS = 10

local function className(c)
  if not c then return "Unknown" end
  local names = LOCALIZED_CLASS_NAMES_MALE
  return (names and names[c]) or (c:sub(1, 1) .. c:sub(2):lower())
end

local function kd(k, d) return d > 0 and string.format("%.1f", k / d) or (k > 0 and "all wins" or "-") end

-- the fights, kills and deaths in scope (one run, or everything)
local function pvpScope(runs)
  if state.pvpAll then
    local all = { pvpKills = 0, pvpDeaths = 0, duelsWon = 0, duelsLost = 0, duels = {}, victims = {}, killers = {} }
    for _, r in ipairs(runs) do
      all.pvpKills, all.pvpDeaths = all.pvpKills + r.pvpKills, all.pvpDeaths + r.pvpDeaths
      all.duelsWon, all.duelsLost = all.duelsWon + r.duelsWon, all.duelsLost + r.duelsLost
      for _, d in ipairs(r.duels or {}) do all.duels[#all.duels + 1] = d end
      for n, c in pairs(r.victims or {}) do all.victims[n] = (all.victims[n] or 0) + c end
      for n, c in pairs(r.killers or {}) do all.killers[n] = (all.killers[n] or 0) + c end
    end
    all.fights = ns.AllFights()
    return all
  end
  local r = runs[state.viewIndex or #runs]
  if r then
    local f = {}
    for _, x in ipairs(r.fights or {}) do f[#f + 1] = x end -- already in time order
    r.fightsSorted = f
  end
  return r and setmetatable({ fights = r.fightsSorted }, { __index = r }) or nil
end

local function buildPvpPage(p)
  p.head = text(p, "GameFontHighlightLarge")
  p.head:SetPoint("TOPLEFT", 0, -1)
  p.head:SetText("PvP")
  p.sub = text(p, "GameFontDisableSmall")
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)
  p.all = button(p, "All time", 80, 20)
  p.all:SetPoint("TOPRIGHT", 0, 0)
  p.all:SetScript("OnClick", function() state.pvpAll = true; ns.Refresh() end)
  p.one = button(p, "Run", 80, 20)
  p.one:SetPoint("RIGHT", p.all, "LEFT", -6, 0)
  p.one:SetScript("OnClick", function() state.pvpAll = false; ns.Refresh() end)

  local gap = 8
  local cw = W - 2 * PAD
  local tw = (cw - 5 * gap) / 6
  p.tiles = {}
  for i = 1, 6 do
    local t = tile(p, tw, 56)
    t:SetPoint("TOPLEFT", (i - 1) * (tw + gap), -46)
    p.tiles[i] = t
  end

  -- K/D by class: deaths to the left of the line, kills to the right
  local half = (cw - gap) / 2
  local g = CreateFrame("Frame", nil, p, "BackdropTemplate")
  g:SetSize(half, 204)
  g:SetPoint("TOPLEFT", 0, -110)
  backdrop(g, PANEL)
  g.title = text(g, "GameFontNormalSmall")
  g.title:SetPoint("TOPLEFT", 10, -8)
  g.title:SetText("K/D by class")
  g.legend = text(g, "GameFontDisableSmall", "RIGHT")
  g.legend:SetPoint("TOPRIGHT", -10, -8)
  g.legend:SetText(RED .. "deaths|r  |  |cff66dd66kills|r")
  g.empty = text(g, "GameFontDisableSmall")
  g.empty:SetPoint("TOPLEFT", 10, -32)
  g.empty:SetWidth(half - 20)
  g.empty:SetWordWrap(true)
  local nameW, kdW = 64, 50
  local barArea = half - 20 - nameW - kdW
  g.axisX = 10 + nameW + barArea / 2
  g.halfW = barArea / 2 - 24 -- leave room for the numbers
  local axis = solid(g, 0.4, 0.4, 0.45, 1)
  axis:SetPoint("TOPLEFT", g.axisX, -26)
  axis:SetSize(1, CLASS_ROWS * 17 + 2)
  g.axis = axis
  g.rows = {}
  for i = 1, CLASS_ROWS do
    local r = CreateFrame("Button", nil, g)
    r:SetSize(half - 20, 15)
    r:SetPoint("TOPLEFT", 10, -27 - (i - 1) * 17)
    r.name = text(r, "GameFontHighlightSmall")
    r.name:SetPoint("LEFT")
    r.name:SetWidth(nameW)
    r.dbar = solid(r, 0.92, 0.38, 0.39, 0.9)
    r.dbar:SetPoint("RIGHT", r, "LEFT", g.axisX - 10, 0)
    r.dbar:SetHeight(11)
    r.kbar = solid(r, 0.40, 0.87, 0.40, 0.9)
    r.kbar:SetPoint("LEFT", r, "LEFT", g.axisX - 10 + 1, 0)
    r.kbar:SetHeight(11)
    r.dnum = text(r, "GameFontDisableSmall", "RIGHT")
    r.dnum:SetPoint("RIGHT", r.dbar, "LEFT", -3, 0)
    r.knum = text(r, "GameFontDisableSmall")
    r.knum:SetPoint("LEFT", r.kbar, "RIGHT", 3, 0)
    r.kd = text(r, "GameFontHighlightSmall", "RIGHT")
    r.kd:SetPoint("RIGHT")
    r.kd:SetWidth(kdW)
    r:SetScript("OnEnter", function(self) if self.tip then textTooltip(self, self.tip) end end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    g.rows[i] = r
  end
  p.graph = g

  p.rivals = listBox(p, half, 204, 10)
  p.rivals:SetPoint("TOPLEFT", half + gap, -110)
  p.log = listBox(p, half, 244, 12)
  p.log:SetPoint("TOPLEFT", 0, -322)
  p.zones = listBox(p, half, 118, 5)
  p.zones:SetPoint("TOPLEFT", half + gap, -322)
  p.duels = listBox(p, half, 118, 5)
  p.duels:SetPoint("TOPLEFT", half + gap, -448)
end

local function renderGraph(g, fights)
  local by = {}
  for _, f in ipairs(fights) do
    local c = f.class or "UNKNOWN"
    by[c] = by[c] or { k = 0, d = 0, class = f.class }
    if f.kind == "kill" then by[c].k = by[c].k + 1 elseif f.kind == "death" then by[c].d = by[c].d + 1 end
  end
  local list = {}
  for _, c in ipairs(CLASSES) do if by[c] then list[#list + 1] = by[c] end end
  if by.UNKNOWN then list[#list + 1] = by.UNKNOWN end
  local max = 1
  for _, e in ipairs(list) do max = math.max(max, e.k, e.d) end
  g.empty:SetText(#list == 0 and "No fights logged yet. Kill or die to an enemy player and their class shows up here." or "")
  g.axis:SetShown(#list > 0)
  for i, r in ipairs(g.rows) do
    local e = list[i]
    if e then
      r.name:SetText(classColor(e.class) .. className(e.class) .. "|r")
      r.dbar:SetWidth(math.max(0.01, e.d / max * g.halfW)); r.dbar:SetShown(e.d > 0)
      r.kbar:SetWidth(math.max(0.01, e.k / max * g.halfW)); r.kbar:SetShown(e.k > 0)
      r.dnum:SetText(e.d > 0 and e.d or ""); r.knum:SetText(e.k > 0 and e.k or "")
      local ratio = e.d > 0 and e.k / e.d or nil
      r.kd:SetText((ratio and (ratio >= 1 and "|cff66dd66" or RED) or "|cff66dd66") .. kd(e.k, e.d) .. "|r")
      r.tip = { className(e.class), e.k .. " kills, " .. e.d .. " deaths", "K/D " .. kd(e.k, e.d) }
      r:Show()
    else
      r:Hide()
    end
  end
end

local function renderPvp(p, runs)
  p.one:SetBackdropColor(state.pvpAll and PANEL[1] or 0.16, state.pvpAll and PANEL[2] or 0.24, state.pvpAll and PANEL[3] or 0.34, 1)
  p.all:SetBackdropColor(state.pvpAll and 0.16 or PANEL[1], state.pvpAll and 0.24 or PANEL[2], state.pvpAll and 0.34 or PANEL[3], 1)
  local r = pvpScope(runs)
  if not r then
    p.sub:SetText("No runs yet.")
    return
  end
  local fights = r.fights or {}
  p.sub:SetText((state.pvpAll and "All runs" or (r.note or (r.live and "This run" or ("Run from " .. day(r.start))))) ..
    "  ·  " .. #fights .. " fights logged" .. (#fights == 0 and "  ·  the log starts with version 0.9" or ""))

  -- streaks from the log
  local streak, best = 0, 0
  for _, f in ipairs(fights) do
    if f.kind == "kill" then streak = streak + 1; best = math.max(best, streak)
    elseif f.kind == "death" then streak = 0 end
  end
  local duels = r.duelsWon + r.duelsLost
  local hk = ns.LifetimeHK()
  local t = p.tiles
  t[1]:Set("Player kills", "|cff66dd66" .. r.pvpKills .. "|r", "")
  t[2]:Set("Deaths", (r.pvpDeaths > 0 and RED or "") .. r.pvpDeaths .. (r.pvpDeaths > 0 and "|r" or ""), "to players")
  t[3]:Set("K/D", kd(r.pvpKills, r.pvpDeaths), "")
  t[4]:Set("Best streak", tostring(best), "now " .. streak, { "Kill streak", "Most players killed without dying in between.", "Counted from the fight log." })
  t[5]:Set("Honor kills", hk and comma(hk) or "-", "lifetime", { "Honorable kills", "The game's own lifetime count." })
  t[6]:Set("Duels", duels > 0 and (r.duelsWon .. "/" .. duels) or "0", "won")

  renderGraph(p.graph, fights)

  -- rivals and fun facts
  local function top(map)
    local bn, bc = nil, 0
    for n, c in pairs(map or {}) do if n ~= "?" and c > bc then bn, bc = n, c end end
    return bn, bc
  end
  local rows = {}
  local nem, nc = top(r.killers)
  local vic, vc = top(r.victims)
  if nem then rows[#rows + 1] = { left = "Nemesis", right = RED .. nem .. "|r" .. GREY .. "  killed you x" .. nc .. "|r",
    tip = { "Nemesis", nem .. " killed you " .. nc .. (nc == 1 and " time" or " times") } } end
  if vic then rows[#rows + 1] = { left = "Favourite victim", right = "|cff66dd66" .. vic .. "|r" .. GREY .. "  x" .. vc .. "|r",
    tip = { "Favourite victim", "You killed " .. vic .. " " .. vc .. (vc == 1 and " time" or " times") } } end
  -- rival: most fights both ways
  local both = {}
  for n, c in pairs(r.victims or {}) do both[n] = (both[n] or 0) + c end
  for n, c in pairs(r.killers or {}) do both[n] = (both[n] or 0) + c end
  local riv, rc = top(both)
  if riv and (r.victims or {})[riv] and (r.killers or {})[riv] then
    rows[#rows + 1] = { left = "Rival", right = riv .. GREY .. "  " .. r.victims[riv] .. "-" .. r.killers[riv] .. "|r",
      tip = { "Rival", "Most fights both ways: you " .. r.victims[riv] .. ", them " .. r.killers[riv] } }
  end
  local revenge, lower, higher, levelled, withF, withNames = 0, 0, 0, 0, 0, {}
  for _, f in ipairs(fights) do
    if f.kind == "kill" then
      if f.revenge then revenge = revenge + 1 end
      if f.level and f.myLevel then
        levelled = levelled + 1
        if f.level < f.myLevel then lower = lower + 1 elseif f.level > f.myLevel then higher = higher + 1 end
      end
      if f.with then
        withF = withF + 1
        for _, n in ipairs(f.with) do n = ns.NormalizeName(n); withNames[n] = (withNames[n] or 0) + 1 end
      end
    end
  end
  rows[#rows + 1] = { left = "Revenge kills", right = tostring(revenge),
    tip = { "Revenge", "Killed someone who killed you in the last 10 minutes." } }
  if levelled > 0 then
    rows[#rows + 1] = { left = "Victims' level", right = lower .. " lower" .. GREY .. "  ·  |r" .. (levelled - lower - higher) ..
      " same" .. GREY .. "  ·  |r" .. higher .. " higher", tip = { "Level difference", "Compared with your level at the time.", "Only kills where you had them targeted." } }
  end
  local buddy, bc = top(withNames)
  rows[#rows + 1] = { left = "Kills with friends", right = withF .. (buddy and (GREY .. "  most with " .. buddy .. " (" .. bc .. ")|r") or ""),
    tip = { "Kills in a group", withF .. " of your kills happened while grouped." } }
  local unnamed = r.pvpKills
  for _, c in pairs(r.victims or {}) do unnamed = unnamed - c end
  if unnamed > 0 then rows[#rows + 1] = { left = "Unnamed kills", right = tostring(unnamed),
    tip = { "Unnamed kills", "Counted by the game's honor counter, but chat didn't say who and you hadn't targeted or seen them." } } end
  p.rivals:Fill("Rivals", rows, "No fights yet.")

  -- fight log, newest first
  local log = {}
  local i = #fights
  while i >= 1 do
    local f = fights[i]
    -- back-to-back kills nobody could name: one line ("killed 3 unknown players")
    local n, j = 0, i
    while j >= 1 and fights[j].kind == "kill" and fights[j].name == "?" and fights[j].zone == f.zone do
      n, j = n + 1, j - 1
    end
    if n >= 2 then
      local oldest = fights[j + 1]
      log[#log + 1] = {
        left = "|cff66dd66killed|r " .. n .. " unknown players",
        right = GREY .. (f.zone or "") .. "  " .. date("%d/%m %H:%M", f.t) .. "|r",
        tip = { "Killed " .. n .. " players",
          day(oldest.t) .. ", " .. clock(oldest.t) .. " - " .. clock(f.t) .. (f.zone and ("  ·  " .. f.zone) or ""),
          DIM .. "The game counted these honorable kills but didn't say who, and you hadn't targeted or seen them.|r" },
      }
      i = j
    else
    i = i - 1
    local who = classColor(f.class) .. (f.name == "?" and "an unknown player" or f.name) .. "|r" .. (f.level and (GREY .. " " .. f.level .. "|r") or "")
    local tip = { (f.kind == "kill" and "Killed " or "Killed by ") .. (f.name == "?" and "someone" or f.name),
      day(f.t) .. ", " .. clock(f.t) .. (f.zone and ("  ·  " .. f.zone) or "") }
    local bits = {}
    if f.level then bits[#bits + 1] = "level " .. f.level end
    if f.race then bits[#bits + 1] = f.race end
    if f.class then bits[#bits + 1] = className(f.class) end
    if #bits > 0 then tip[#tip + 1] = table.concat(bits, " ") end
    if f.guild then tip[#tip + 1] = "<" .. f.guild .. ">" end
    if f.myLevel then tip[#tip + 1] = GREY .. "You were level " .. f.myLevel .. "|r" end
    if f.with then
      local w = {}
      for _, n in ipairs(f.with) do w[#w + 1] = ns.NormalizeName(n) end
      tip[#tip + 1] = GREEN .. "With " .. table.concat(w, ", ") .. "|r"
    end
    if f.revenge then tip[#tip + 1] = GOLDTXT .. "Revenge!|r" end
    if f.bg then tip[#tip + 1] = GREY .. "Battleground|r" end
    if f.kind == "death" then tip[#tip + 1] = DIM .. "Who killed you is a best guess.|r" end
    log[#log + 1] = {
      left = (f.kind == "kill" and "|cff66dd66killed|r " or (RED .. "died to|r ")) .. who .. (f.revenge and (" " .. GOLDTXT .. "revenge|r") or ""),
      right = GREY .. (f.zone or "") .. "  " .. date("%d/%m %H:%M", f.t) .. "|r",
      tip = tip,
    }
    end
  end
  p.log:Fill("Fight log", log, "No fights logged yet.")

  -- where you fight
  local zones = {}
  for _, f in ipairs(fights) do
    local z = f.zone or "?"
    zones[z] = zones[z] or { z = z, k = 0, d = 0 }
    if f.kind == "kill" then zones[z].k = zones[z].k + 1 else zones[z].d = zones[z].d + 1 end
  end
  local zl = {}
  for _, e in pairs(zones) do zl[#zl + 1] = e end
  table.sort(zl, function(a, b) return a.k + a.d > b.k + b.d end)
  local zrows = {}
  for _, e in ipairs(zl) do
    zrows[#zrows + 1] = { left = e.z, right = "|cff66dd66" .. e.k .. "K|r " .. RED .. e.d .. "D|r" .. GREY .. "  " .. kd(e.k, e.d) .. "|r",
      tip = { e.z, e.k .. " kills, " .. e.d .. " deaths" } }
  end
  p.zones:Fill("By zone", zrows, "No fights yet.")

  -- duels per opponent
  local by, order = {}, {}
  for _, d in ipairs(r.duels or {}) do
    local o = d.opp or "?"
    if not by[o] then by[o] = { w = 0, l = 0 }; order[#order + 1] = o end
    if d.won then by[o].w = by[o].w + 1 else by[o].l = by[o].l + 1 end
  end
  table.sort(order, function(a, b) return by[a].w + by[a].l > by[b].w + by[b].l end)
  local drows = {}
  for _, o in ipairs(order) do
    drows[#drows + 1] = { left = o, right = "|cff66dd66" .. by[o].w .. "W|r " .. RED .. by[o].l .. "L|r" }
  end
  p.duels:Fill("Duels", drows, "No duels.")
end

---------------------------------------------------------------------------
-- Economy page
---------------------------------------------------------------------------

local ECON_TIPS = {
  loot = "Gold looted from mobs and chests (your share in groups).",
  quests = "Gold from quest rewards.",
  vendorSell = "Gold from selling items to vendors.",
  ahSales = "Gold taken from \"Auction successful\" mails.",
  ahRefund = "Outbid and cancelled auctions returned by mail.",
  mailIn = "Gold taken from other mail.",
  tradeIn = "Gold received in trades.",
  vendorBuy = "Items bought from vendors.",
  repairs = "Repairs at a vendor.",
  training = "Spells and skills learned at trainers.",
  ahOut = "Auction house bids, buyouts and deposits.",
  flights = "Flight paths.",
  mailOut = "Postage and gold sent by mail.",
  tradeOut = "Gold given in trades.",
  other = "Gold changes the addon couldn't sort, including anything before economy tracking started.",
}

-- one run, or every run added together
local function econScope(runs)
  if state.econAll then
    local all = { econ = {}, gathered = {}, ahSold = {}, moneyLooted = 0, moneyFromQuests = 0, playSeconds = 0 }
    for _, r in ipairs(runs) do
      for k, v in pairs(r.econ or {}) do all.econ[k] = (all.econ[k] or 0) + v end
      for id, g in pairs(r.gathered or {}) do
        local t = all.gathered[id] or { link = g.link, n = 0 }
        t.n = t.n + g.n
        all.gathered[id] = t
      end
      for _, a in ipairs(r.ahSold or {}) do all.ahSold[#all.ahSold + 1] = a end
      all.moneyLooted = all.moneyLooted + r.moneyLooted
      all.moneyFromQuests = all.moneyFromQuests + r.moneyFromQuests
      all.playSeconds = all.playSeconds + r.playSeconds
      all.afkSeconds = (all.afkSeconds or 0) + (r.afkSeconds or 0)
      if r.econTracked and not all.since then all.since = r.start end
    end
    all.startMoney, all.endMoney = ns.ProfileMoney(runs)
    return all
  end
  local i = state.viewIndex or ns.LiveIndex(runs)
  return runs[i]
end

local function buildEconomyPage(p)
  p.head = text(p, "GameFontHighlightLarge")
  p.head:SetPoint("TOPLEFT", 0, -1)
  p.head:SetText("Economy")
  p.sub = text(p, "GameFontDisableSmall")
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)

  p.all = button(p, "All time", 80, 20)
  p.all:SetPoint("TOPRIGHT", 0, 0)
  p.all:SetScript("OnClick", function() state.econAll = true; ns.Refresh() end)
  p.one = button(p, "Run", 80, 20)
  p.one:SetPoint("RIGHT", p.all, "LEFT", -6, 0)
  p.one:SetScript("OnClick", function() state.econAll = false; ns.Refresh() end)

  local gap = 8
  local tw = (W - 2 * PAD - 2 * gap) / 3
  p.tiles = {}
  for i = 1, 3 do
    local t = tile(p, tw, 62)
    t:SetPoint("TOPLEFT", (i - 1) * (tw + gap), -46)
    p.tiles[i] = t
  end

  local bw = (W - 2 * PAD - gap) / 2
  p.ins = listBox(p, bw, 186, 9)
  p.ins:SetPoint("TOPLEFT", 0, -116)
  p.outs = listBox(p, bw, 186, 9)
  p.outs:SetPoint("TOPLEFT", bw + gap, -116)
  p.gathered = listBox(p, bw, 250, 12)
  p.gathered:SetPoint("TOPLEFT", 0, -310)
  p.sold = listBox(p, bw, 250, 12)
  p.sold:SetPoint("TOPLEFT", bw + gap, -310)
end

local function moneyRows(list, total, color)
  local rows = {}
  for _, c in ipairs(list) do
    local pct = total > 0 and math.floor(c.value / total * 100 + 0.5) or 0
    rows[#rows + 1] = {
      left = c.label,
      right = coins(c.value) .. GREY .. "  " .. pct .. "%|r",
      tip = { c.label, ECON_TIPS[c.key] },
    }
  end
  return rows
end

local function renderEconomy(p, runs)
  p.one:SetBackdropColor(state.econAll and PANEL[1] or 0.16, state.econAll and PANEL[2] or 0.24, state.econAll and PANEL[3] or 0.34, 1)
  p.all:SetBackdropColor(state.econAll and 0.16 or PANEL[1], state.econAll and 0.24 or PANEL[2], state.econAll and 0.34 or PANEL[3], 1)
  local r = econScope(runs)
  if not r then
    p.sub:SetText("No runs yet.")
    for _, t in ipairs(p.tiles) do t:Set("", "", "") end
    for _, b in ipairs({ p.ins, p.outs, p.gathered, p.sold }) do b:Fill("", {}, "") end
    return
  end
  if state.econAll then
    p.sub:SetText("All runs  ·  " .. playedText(r) ..
      (r.since and ("  ·  sorted since " .. day(r.since)) or "  ·  sorting starts with this version"))
  else
    p.sub:SetText((r.live and "This run" or ("Run from " .. day(r.start))) .. "  ·  " .. playedText(r) ..
      (r.econTracked and "" or "  ·  from before economy tracking"))
  end

  local sum = ns.EconSummary(r)
  local hours = hoursOf(r)
  local ready = rateReady(activeSeconds(r))
  p.tiles[1]:Set("Earned", "|cff66dd66" .. coins(sum.totalIn) .. "|r", ready and (coins(sum.totalIn / hours) .. " per hour") or RATE_LATER)
  p.tiles[2]:Set("Spent", RED .. coins(sum.totalOut) .. "|r", ready and (coins(sum.totalOut / hours) .. " per hour") or RATE_LATER)
  p.tiles[3]:Set("Net", coins(sum.net, true), "now " .. coins(r.endMoney) .. " on hand")

  p.ins:Fill("Money in", moneyRows(sum.ins, sum.totalIn), "Nothing earned yet.")
  p.outs:Fill("Money out", moneyRows(sum.outs, sum.totalOut), "Nothing spent yet.")

  -- gathered trade goods with what they're worth
  local rows, worth, fromAH = {}, 0, false
  for _, g in pairs(r.gathered or {}) do
    local ah, vendor = ns.ItemValue(g.link)
    local each = ah or vendor or 0
    worth = worth + each * g.n
    if ah then fromAH = true end
    rows[#rows + 1] = {
      left = g.link, link = g.link, n = g.n, value = each * g.n,
      right = "x" .. g.n .. (each > 0 and (GREY .. "  " .. coins(each * g.n) .. (ah and "" or " vendor") .. "|r") or ""),
    }
  end
  table.sort(rows, function(a, b) if a.value ~= b.value then return a.value > b.value end return a.n > b.n end)
  p.gathered:Fill("Gathered" .. (worth > 0 and (GREY .. "  worth " .. coins(worth) .. (fromAH and " (Auctionator)" or "") .. "|r") or ""),
    rows, "No herbs, ore, leather or cloth yet.")

  local sold = {}
  for i = #(r.ahSold or {}), 1, -1 do
    local a = r.ahSold[i]
    sold[#sold + 1] = { left = a.item or "?", right = coins(a.money) .. GREY .. "  " .. day(a.t) .. "|r" }
  end
  p.sold:Fill("Auction sales", sold, "No auctions sold.")
end

---------------------------------------------------------------------------
-- Friends page
---------------------------------------------------------------------------

local FRIEND_ROWS = 10
local FRUN_ROWS = 10
local PICK_ROWS = 12
local picker

local function friendLastRun(d)
  local r = d and d.runs and d.runs[1]
  if not r then return DIM .. "no runs yet|r" end
  local lv = r.endLevel > r.startLevel and (r.startLevel .. " -> " .. r.endLevel)
    or ("+" .. math.floor((r.endPct - r.startPct) * 100 + 0.5) .. "% of a level")
  return GREY .. "Last run " .. day(r.start) .. ":|r " .. duration(r.playSeconds) .. ", " .. lv .. ", " ..
    comma(r.xpGained) .. " XP, " .. r.kills .. " mobs"
end

local function friendStatus(f)
  if f.declined then return RED .. "not sharing|r" end
  local r = f.data and f.data.runs and f.data.runs[1]
  if f.updated and r and r.live and time() - f.updated < 4 * 60 then return GREEN .. "playing now|r" end
  if f.updated then return GREY .. "synced " .. ago(f.updated) .. "|r" end
  if f.firstAsked and time() - f.firstAsked > 30 then return DIM .. "no reply yet|r" end
  return DIM .. "asking...|r"
end

local function sortedFriends()
  local list = {}
  for k, f in pairs(ns.GetFriends()) do f.key = k; list[#list + 1] = f end
  table.sort(list, function(a, b)
    if (a.updated or 0) ~= (b.updated or 0) then return (a.updated or 0) > (b.updated or 0) end
    return a.key < b.key
  end)
  return list
end

local function renderPicker()
  if not picker or not picker:IsShown() then return end
  local filter = (picker.edit:GetText() or ""):lower()
  local tracked = ns.GetFriends()
  local shown = {}
  for _, c in ipairs(ns.FriendCandidates()) do
    if filter == "" or c.key:find(filter, 1, true) then shown[#shown + 1] = c end
  end
  for i, row in ipairs(picker.rows) do
    local c = shown[i]
    if c then
      local isTracked = tracked[c.key] ~= nil
      row.left:SetText((isTracked and DIM or classColor(c.classFile)) .. c.name .. "|r" ..
        (c.level and c.level > 0 and (GREY .. "  " .. c.level .. "|r") or ""))
      row.right:SetText(isTracked and (DIM .. "tracking|r") or
        ((c.online and GREEN .. "online|r" or DIM .. "offline|r") .. GREY .. "  ·  " .. c.source .. "|r"))
      row.name, row.tracked = c.name, isTracked
      row:Show()
    else
      row:Hide()
    end
  end
  if #shown == 0 then
    picker.msg:SetText(filter == "" and "No friends, guild or group members found. Type a name."
      or "Nobody matches. Press Enter to add \"" .. picker.edit:GetText() .. "\".")
  elseif #shown > PICK_ROWS then
    picker.msg:SetText((#shown - PICK_ROWS) .. " more, type to narrow it down")
  else
    picker.msg:SetText("Click a name, or type one and press Enter")
  end
end

local function addFromPicker(name)
  local ok, why = ns.AddFriend(name)
  if ok then
    picker.edit:SetText("")
    picker:Hide()
  else
    picker.msg:SetText(RED .. why .. "|r")
  end
end

local function buildPicker(anchor)
  picker = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  picker:SetSize(270, 66 + PICK_ROWS * 20)
  picker:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -4)
  picker:SetFrameStrata("DIALOG")
  picker:EnableMouse(true)
  backdrop(picker, BG, { 0.35, 0.35, 0.4, 1 })
  picker:Hide()

  local eb = CreateFrame("EditBox", nil, picker, "BackdropTemplate")
  eb:SetSize(190, 20)
  eb:SetPoint("TOPLEFT", 10, -10)
  backdrop(eb, PANEL)
  eb:SetFontObject(GameFontHighlightSmall)
  eb:SetTextInsets(6, 6, 0, 0)
  eb:SetAutoFocus(false)
  eb:SetScript("OnTextChanged", function() renderPicker() end)
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus(); picker:Hide() end)
  eb:SetScript("OnEnterPressed", function(self)
    local typed = (self:GetText() or ""):lower()
    for _, c in ipairs(ns.FriendCandidates()) do
      if c.key == typed then return addFromPicker(c.name) end
    end
    addFromPicker(self:GetText())
  end)
  picker.edit = eb

  local add = button(picker, "Add", 52, 20)
  add:SetPoint("TOPRIGHT", -10, -10)
  add:SetScript("OnClick", function() addFromPicker(eb:GetText()) end)

  picker.msg = text(picker, "GameFontDisableSmall")
  picker.msg:SetPoint("TOPLEFT", 10, -36)
  picker.msg:SetPoint("RIGHT", -10, 0)

  picker.rows = {}
  for i = 1, PICK_ROWS do
    local r = CreateFrame("Button", nil, picker)
    r:SetSize(250, 18)
    r:SetPoint("TOPLEFT", 10, -54 - (i - 1) * 20)
    r.hl = solid(r, 1, 1, 1, 0.06, "BACKGROUND")
    r.hl:SetAllPoints()
    r.hl:Hide()
    r.left = text(r, "GameFontHighlightSmall")
    r.left:SetPoint("LEFT", 4, 0)
    r.right = text(r, "GameFontHighlightSmall", "RIGHT")
    r.right:SetPoint("RIGHT", -4, 0)
    r:SetScript("OnEnter", function(self) self.hl:Show() end)
    r:SetScript("OnLeave", function(self) self.hl:Hide() end)
    r:SetScript("OnClick", function(self) if not self.tracked then addFromPicker(self.name) end end)
    picker.rows[i] = r
  end
end

local function buildFriendsPage(p)
  -- list view
  local list = CreateFrame("Frame", nil, p)
  list:SetAllPoints()
  p.list = list
  p.head = text(list, "GameFontHighlightLarge")
  p.head:SetPoint("TOPLEFT", 0, -1)
  p.head:SetText("Friends")
  p.sub = text(list, "GameFontDisableSmall")
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)

  p.add = button(list, "+ Add friend", 100, 20)
  p.add:SetPoint("TOPRIGHT", 0, 0)
  p.add:SetScript("OnClick", function(self)
    if not picker then buildPicker(self) end
    if picker:IsShown() then picker:Hide(); return end
    ns.RefreshCandidates()
    picker:Show()
    picker.edit:SetText("")
    picker.edit:SetFocus()
    renderPicker()
  end)
  p.sharing = button(list, "", 100, 20)
  p.sharing:SetPoint("RIGHT", p.add, "LEFT", -6, 0)
  p.sharing:SetScript("OnClick", function() ns.SetSharing(not ns.SharingOn()) end)
  p.sharing:SetScript("OnEnter", function(self)
    textTooltip(self, { "Sharing", "When on, friends who track you get your level, totals,",
      "personal bests and last 10 runs. Nothing is posted in chat." })
  end)
  p.sharing:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)); GameTooltip:Hide() end)

  p.empty = text(list, "GameFontDisable")
  p.empty:SetPoint("TOPLEFT", 0, -70)
  p.empty:SetWordWrap(true)
  p.empty:SetWidth(W - 2 * PAD)
  p.empty:SetText("You're not tracking anyone yet. Click + Add friend and pick someone.\n\n" ..
    "They need Number Go Up too. Your addons swap progress in the background\nwhenever you're both online.")

  p.rows = {}
  for i = 1, FRIEND_ROWS do
    local r = CreateFrame("Button", nil, list, "BackdropTemplate")
    r:SetSize(W - 2 * PAD, 46)
    r:SetPoint("TOPLEFT", 0, -50 - (i - 1) * 50)
    backdrop(r, PANEL)
    r.name = text(r, "GameFontNormal")
    r.name:SetPoint("TOPLEFT", 10, -8)
    r.info = text(r, "GameFontHighlightSmall")
    r.info:SetPoint("LEFT", r.name, "RIGHT", 8, 0)
    r.line = text(r, "GameFontHighlightSmall")
    r.line:SetPoint("TOPLEFT", 10, -27)
    r.line:SetPoint("RIGHT", -150, 0)
    r.status = text(r, "GameFontHighlightSmall", "RIGHT")
    r.status:SetPoint("TOPRIGHT", -32, -9)
    r.extra = text(r, "GameFontDisableSmall", "RIGHT")
    r.extra:SetPoint("TOPRIGHT", -32, -27)
    r.remove = button(r, "x", 18, 18)
    r.remove:SetPoint("RIGHT", -8, 0)
    r.remove:SetScript("OnClick", function(self)
      local row = self:GetParent()
      if armed[row] and time() - armed[row] < 4 then
        armed[row] = nil
        ns.RemoveFriend(row.key)
      else
        armed[row] = time()
        textTooltip(self, { "Click again to stop tracking " .. (row.label or "") })
      end
    end)
    r.remove:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)); GameTooltip:Hide() end)
    r:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1) end)
    r:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)) end)
    r:SetScript("OnClick", function(self) state.friend = self.key; ns.Refresh() end)
    p.rows[i] = r
  end
  p.more = text(list, "GameFontDisableSmall")
  p.more:SetPoint("BOTTOMLEFT", 0, 0)

  -- detail view
  local det = CreateFrame("Frame", nil, p)
  det:SetAllPoints()
  det:Hide()
  p.det = det
  det.back = button(det, "< Friends", 76, 20)
  det.back:SetPoint("TOPLEFT", 0, 0)
  det.back:SetScript("OnClick", function() state.friend = nil; ns.Refresh() end)
  det.head = text(det, "GameFontHighlightLarge")
  det.head:SetPoint("TOPLEFT", 86, -1)
  det.sub = text(det, "GameFontDisableSmall")
  det.sub:SetPoint("TOPLEFT", det.head, "BOTTOMLEFT", 0, -3)
  det.status = text(det, "GameFontHighlightSmall", "RIGHT")
  det.status:SetPoint("TOPRIGHT", 0, -4)

  local gap = 8
  local tw = (W - 2 * PAD - 2 * gap) / 3
  det.tiles = {}
  for i = 1, 6 do
    local t = tile(det, tw, 62)
    local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
    t:SetPoint("TOPLEFT", col * (tw + gap), -46 - row * (62 + gap))
    det.tiles[i] = t
  end

  det.runsTitle = text(det, "GameFontNormalSmall")
  det.runsTitle:SetPoint("TOPLEFT", 0, -188)
  det.runsTitle:SetText("Recent runs")
  for _, c in ipairs(COLS) do
    local h = text(det, "GameFontDisableSmall", c[4])
    h:SetPoint("TOPLEFT", c[2] + 6, -204)
    h:SetWidth(c[3])
    h:SetText(c[1])
  end
  local line = solid(det, unpack(LINE))
  line:SetPoint("TOPLEFT", 0, -217)
  line:SetSize(W - 2 * PAD, 1)
  det.rows = {}
  for i = 1, FRUN_ROWS do
    local r = CreateFrame("Frame", nil, det)
    r:SetSize(W - 2 * PAD, 20)
    r:SetPoint("TOPLEFT", 0, -219 - (i - 1) * 20)
    r.cells = {}
    for j, c in ipairs(COLS) do
      local fs = text(r, "GameFontHighlightSmall", c[4])
      fs:SetPoint("LEFT", c[2] + 6, 0)
      fs:SetWidth(c[3])
      r.cells[j] = fs
    end
    det.rows[i] = r
  end
  det.noRuns = text(det, "GameFontDisableSmall")
  det.noRuns:SetPoint("TOPLEFT", 6, -224)

  local bw = (W - 2 * PAD - gap) / 2
  det.bests = listBox(det, bw, 138, 6)
  det.bests:SetPoint("TOPLEFT", 0, -428)
  det.together = listBox(det, bw, 138, 6)
  det.together:SetPoint("TOPLEFT", bw + gap, -428)
end

local function renderFriendList(p)
  local list = sortedFriends()
  local runs = ns.GetRuns()
  p.sub:SetText(#list .. (#list == 1 and " friend" or " friends") .. "  ·  click one to see their progress")
  p.sharing.label:SetText(ns.SharingOn() and "Sharing: on" or (RED .. "Sharing: off|r"))
  p.empty:SetShown(#list == 0)
  for i, row in ipairs(p.rows) do
    local f = list[i]
    if f then
      local d = f.data
      row.key, row.label = f.key, f.name
      row.name:SetText(classColor(d and d.classFile) .. f.name .. "|r")
      row.info:SetText(d and (GREY .. "level " .. d.level .. " " .. (d.class or "") ..
        (d.xpMax > 0 and (" · " .. math.floor(d.xp / d.xpMax * 100) .. "%") or "") .. "|r") or "")
      row.line:SetText(d and friendLastRun(d) or (DIM .. "No data yet. They need the addon and to be online.|r"))
      row.status:SetText(friendStatus(f))
      local tg = together(runs, f.name)
      row.extra:SetText(tg.sec >= 60 and ("together " .. duration(tg.sec)) or
        (d and (duration(d.totals.played) .. " played") or ""))
      row:Show()
    else
      row:Hide()
    end
  end
  p.more:SetText(#list > FRIEND_ROWS and ("+" .. (#list - FRIEND_ROWS) .. " more not shown") or "")
end

local function renderFriendDetail(p, f)
  local det = p.det
  local d = f.data
  local runs = ns.GetRuns()
  det.head:SetText(classColor(d and d.classFile) .. f.name .. "|r")
  det.status:SetText(friendStatus(f) .. (d and (GREY .. "  ·  addon " .. (d.version and ("v" .. d.version) or "older than 0.5") .. "|r") or ""))
  local tg = together(runs, f.name)

  local togetherRows = {}
  if tg.sec >= 60 then
    togetherRows[#togetherRows + 1] = { left = "Time grouped", right = duration(tg.sec) }
    togetherRows[#togetherRows + 1] = { left = "Runs together", right = tostring(tg.runs) }
  end
  if tg.last then
    togetherRows[#togetherRows + 1] = { left = "Last time", right = GREY .. day(tg.last) .. "|r", index = tg.lastIndex,
      tip = { "Last played together", day(tg.last), DIM .. "Click to open your run|r" } }
  end
  for i = #tg.dungeons, 1, -1 do
    local dg = tg.dungeons[i]
    togetherRows[#togetherRows + 1] = { left = SKULL .. " " .. dg.name, right = GREY .. day(dg.start) .. "|r", index = dg.index }
  end
  det.together:Fill("You and " .. f.name, togetherRows, "Not grouped yet (counts from " .. math.floor(ns.TogetherSeconds() / 60) .. " min).")

  if not d then
    det.sub:SetText(f.declined and "They turned sharing off." or "No data yet. They need Number Go Up and to be online.")
    for _, t in ipairs(det.tiles) do t:Hide() end
    for _, r in ipairs(det.rows) do r:Hide() end
    det.noRuns:SetText("")
    det.bests:Fill("Their bests", {}, "Nothing yet.")
    return
  end

  local t = d.totals
  det.sub:SetText("level " .. d.level .. " " .. (d.race or "") .. " " .. (d.class or "") ..
    (t.since > 0 and ("  ·  tracking since " .. day(t.since)) or ""))
  local hours = math.max(t.played, 60) / 3600
  local tl = det.tiles
  for _, x in ipairs(tl) do x:Show() end
  tl[1]:Set("Level", tostring(d.level), (d.xpMax > 0 and (math.floor(d.xp / d.xpMax * 100) .. "% into the level") or "") ..
    (d.ilvl and ("  ·  ilvl " .. d.ilvl) or ""))
  tl[2]:Set("Played", duration(t.played), t.runs .. (t.runs == 1 and " run" or " runs") .. (t.startLevel > 0 and ("  ·  from level " .. t.startLevel) or ""))
  tl[3]:Set("XP gained", comma(t.xp), comma(t.xp / hours) .. " per hour")
  tl[4]:Set("Gold", coins(d.money), "on hand")
  tl[5]:Set("Mobs killed", comma(t.kills), t.quests .. " quests  ·  " .. t.deaths .. " deaths")
  local duels = t.duelsWon + t.duelsLost
  tl[6]:Set("Player kills", comma(t.pvpKills), t.pvpDeaths .. (t.pvpDeaths == 1 and " death" or " deaths") .. " to players" ..
    (duels > 0 and ("  ·  duels " .. t.duelsWon .. "/" .. duels) or ""))

  for i, row in ipairs(det.rows) do
    local r = d.runs[i]
    if r then
      local c = row.cells
      c[1]:SetText((r.live and "|cff66bbff" or "") .. day(r.start) .. " " .. clock(r.start) .. (r.live and "|r" or ""))
      c[2]:SetText(duration(r.playSeconds))
      c[3]:SetText(r.startLevel == r.endLevel and (r.endLevel .. GREY .. string.format(" (+%.2f)", r.endPct - r.startPct) .. "|r")
        or (r.startLevel .. " -> " .. r.endLevel))
      c[4]:SetText(comma(r.xpGained))
      c[5]:SetText(coins(r.gold, true))
      c[6]:SetText(comma(r.kills))
      c[7]:SetText((r.pvpKills + r.pvpDeaths) > 0 and (GREEN .. r.pvpKills .. "K|r " .. RED .. r.pvpDeaths .. "D|r") or (DIM .. "-|r"))
      row:Show()
    else
      row:Hide()
    end
  end
  det.noRuns:SetText(#d.runs == 0 and "No runs yet." or "")

  local bestRows = {}
  for _, b in ipairs(ns.BESTS) do
    local v = d.bests[b.key]
    if v then bestRows[#bestRows + 1] = { left = b.label, right = BEST_FMT[b.key](v.value) .. "  " .. GREY .. day(v.start) .. "|r" } end
  end
  det.bests:Fill("Their bests", bestRows, "Nothing yet.")
end

local function renderFriends(p)
  local f = state.friend and ns.GetFriends()[state.friend]
  if not f then state.friend = nil end
  p.list:SetShown(f == nil)
  p.det:SetShown(f ~= nil)
  if f then renderFriendDetail(p, f) else renderFriendList(p) end
  renderPicker()
end

---------------------------------------------------------------------------
-- kill toasts: a short message on screen after each player kill
---------------------------------------------------------------------------

local toast
do
  local f = CreateFont("NumberGoUpToastFont")
  f:SetFontObject(GameFontNormalLarge)
  local path = GameFontNormalLarge and GameFontNormalLarge:GetFont()
  if path then f:SetFont(path, 26, "OUTLINE") end
end

local RACE_PLURAL = { ["Dwarf"] = "Dwarves", ["Night Elf"] = "Night Elves", ["Tauren"] = "Tauren",
  ["Undead"] = "Undead", ["Scourge"] = "Undead" }
local function plural(word, n)
  if n == 1 then return word end
  return RACE_PLURAL[word] or (word .. "s")
end

local function ordinal(n)
  local s = "th"
  if n % 100 < 11 or n % 100 > 13 then s = ({ "st", "nd", "rd" })[n % 10] or "th" end
  return n .. s
end

local function milestone(n) return n == 5 or n == 10 or n == 25 or n == 50 or n == 100 or n == 250 or (n >= 500 and n % 250 == 0) end

-- sounds for toasts. Each has a few candidates (SOUNDKIT names, then sound kit
-- IDs) because names differ between client versions; the first one the game
-- agrees to play wins. Faction sounds use your own faction's version.
local TOAST_SOUNDS = {
  { "raid", "Raid warning", { "RAID_WARNING", 8959 } },
  { "flag", "PvP flag captured", {
      Horde = { "PVP_FLAG_CAPTURED_HORDE", "PVPFLAGCAPTUREDHORDE", 8213, 8212 },
      Alliance = { "PVP_FLAG_CAPTURED_ALLIANCE", "PVPFLAGCAPTUREDALLIANCE", 8173, 8174 } } },
  { "warning", "PvP warning", {
      Horde = { "PVP_WARNING_HORDE", "PVPWARNINGHORDE", 8192, 8332 },
      Alliance = { "PVP_WARNING_ALLIANCE", "PVPWARNINGALLIANCE", 8174, 8332 } } },
  { "off", "Off" },
}

local function playToastSound(key)
  key = key or NumberGoUpDB.settings.toastSound or "warning"
  local entry
  for _, snd in ipairs(TOAST_SOUNDS) do if snd[1] == key then entry = snd end end
  entry = entry or TOAST_SOUNDS[3] -- older saved choices fall back to the default, PvP warning
  local cands = entry[3]
  if not cands or not PlaySound then return end
  if not cands[1] then
    local faction = ns.safe(UnitFactionGroup, "player")
    cands = cands[faction] or cands.Horde
  end
  for _, c in ipairs(cands) do
    local id = type(c) == "string" and SOUNDKIT and SOUNDKIT[c] or (type(c) == "number" and c) or nil
    if id then
      local ok, willPlay = pcall(PlaySound, id, "Master")
      if ok and willPlay ~= false then return end
    end
  end
end

local function showToast(main, sub, r, g, b, sound)
  if NumberGoUpDB.settings.noToasts then return end
  if sound then playToastSound() end
  if not toast then
    toast = CreateFrame("Frame", "NumberGoUpToast", UIParent)
    toast:SetSize(600, 60)
    toast:SetPoint("TOP", UIParent, "TOP", 0, -170)
    toast:SetFrameStrata("HIGH")
    toast:EnableMouse(false)
    toast.main = text(toast, "NumberGoUpToastFont", "CENTER")
    toast.main:SetPoint("TOP")
    toast.main:SetWidth(600)
    toast.sub = text(toast, "GameFontHighlight", "CENTER")
    toast.sub:SetPoint("TOP", toast.main, "BOTTOM", 0, -4)
    toast.sub:SetWidth(600)
    toast:Hide()
    toast:SetScript("OnUpdate", function(self, dt)
      self.age = self.age + dt
      local a = self.age < 0.25 and self.age / 0.25 or (self.age > 3.5 and math.max(0, 1 - (self.age - 3.5) / 0.8) or 1)
      self:SetAlpha(a)
      if self.age > 4.3 then self:Hide() end
    end)
  end
  toast.main:SetText(main)
  toast.main:SetTextColor(r or 1, g or 0.82, b or 0)
  toast.sub:SetText(sub or "")
  toast.age = 0
  toast:SetAlpha(0)
  toast:Show()
end
ns.ShowToast = showToast

function ns.OnFight(f)
  if f.bg then return end -- battlegrounds have their own page; no kill messages there
  local all = ns.AllFights()
  local who = (f.name == "?" and "someone" or f.name)
  local bits = {}
  if f.level then bits[#bits + 1] = f.level end
  if f.race then bits[#bits + 1] = f.race end
  if f.class then bits[#bits + 1] = className(f.class) end
  local sub = who .. (#bits > 0 and ("  ·  " .. table.concat(bits, " ")) or "")

  if f.kind == "death" then
    if f.name == "?" or NumberGoUpDB.settings.noDeathToasts then return end
    local n = 0
    for _, x in ipairs(all) do if x.kind == "death" and x.name == f.name then n = n + 1 end end
    if n >= 2 then showToast(f.name .. " has killed you " .. n .. " times", "Time for revenge?", 0.92, 0.38, 0.39, true) end
    return
  end

  -- counts for this kill, over every logged fight
  local classN, raceN, nameN, streak = 0, 0, 0, 0
  for _, x in ipairs(all) do
    if x.kind == "kill" then
      if f.class and x.class == f.class then classN = classN + 1 end
      if f.race and x.race == f.race then raceN = raceN + 1 end
      if x.name == f.name then nameN = nameN + 1 end
      streak = streak + 1
    elseif x.kind == "death" then
      streak = 0
    end
  end
  local total = 0
  for _, r in ipairs(ns.GetRuns()) do total = total + r.pvpKills end
  -- the game's lifetime honorable kills include ones from before the addon;
  -- add the no-honor kills we logged (the game doesn't count those)
  local lifetime = ns.LifetimeHK and ns.LifetimeHK()
  local older = false
  if type(lifetime) == "number" then
    local grey, honorable = 0, 0
    for _, x in ipairs(all) do
      if x.kind == "kill" then
        if x.honorable then honorable = honorable + 1 else grey = grey + 1 end
      end
    end
    older = lifetime > honorable -- kills we never saw: "first Rogue" may not be true
    total = math.max(total, lifetime + grey)
  end

  local main
  if f.revenge then
    main = "Revenge on " .. who .. "!"
  elseif streak == 3 or streak == 5 or streak == 10 or streak == 15 or streak == 20 then
    main = "Kill streak: " .. streak .. "!"
  elseif milestone(total) then
    main = ordinal(total) .. " player kill!"
  elseif f.class and classN == 1 and not older then
    main = "First " .. className(f.class) .. " killed!"
  elseif f.class and milestone(classN) then
    main = classN .. " " .. plural(className(f.class), classN) .. " killed"
  elseif f.race and ((raceN == 1 and not older) or milestone(raceN)) then
    main = raceN == 1 and ("First " .. f.race .. " killed!") or (raceN .. " " .. plural(f.race, raceN) .. " killed in total")
  elseif f.name ~= "?" and (nameN == 3 or nameN == 5 or nameN == 10 or (nameN > 10 and nameN % 10 == 0)) then
    main = who .. " killed again (" .. ordinal(nameN) .. " time)"
  end
  if not main then return end -- an ordinary kill: counted and logged, no message
  local sound = true
  -- a second fact for the small line
  if f.class and classN > 1 and not main:find(className(f.class), 1, true) then
    sub = sub .. "  ·  " .. classN .. " " .. plural(className(f.class), classN) .. " so far"
  end
  showToast(main, sub, nil, nil, nil, sound)
end

---------------------------------------------------------------------------
-- Settings page (gear button in the header)
---------------------------------------------------------------------------

-- sample kill messages for the test button
local TOAST_SAMPLES = {
  { "Revenge on Gankster Pro!", "Gankster Pro  ·  45 Gnome Rogue" },
  { "Kill streak: 5!", "Elwynn Farmer  ·  44 Human Warrior  ·  3 Warriors so far" },
  { "100th player kill!", "Lowbie McFly  ·  31 Night Elf Druid" },
  { "First Paladin killed!", "Holy Moly  ·  46 Dwarf Paladin" },
  { "10 Rogues killed", "Stabby  ·  47 Human Rogue" },
  { "25 Gnomes killed in total", "Tinker Tim  ·  43 Gnome Mage" },
  { "Sneaky Pete killed again (3rd time)", "Sneaky Pete  ·  45 Human Rogue  ·  12 Rogues so far" },
  { "Random Guy killed again (5th time)", "Random Guy  ·  44 Dwarf Hunter" },
}

local function checkbox(parent, label, get, set, tip)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(18, 18)
  backdrop(b, PANEL)
  b.check = b:CreateTexture(nil, "OVERLAY")
  b.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
  b.check:SetSize(22, 22)
  b.check:SetPoint("CENTER")
  b.label = text(b, "GameFontHighlight")
  b.label:SetPoint("LEFT", b, "RIGHT", 8, 0)
  b.label:SetText(label)
  b.text0 = label
  b.Update = function(self) self.check:SetShown(get() and true or false) end
  b:SetScript("OnClick", function(self) set(not get()); self:Update(); ns.Refresh() end)
  b:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1); if tip then textTooltip(self, tip) end end)
  b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)); GameTooltip:Hide() end)
  return b
end

-- a button that steps through choices: left-click next, right-click back
local function chooser(parent, label, choices, get, set, tip)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(500, 22)
  f.label = text(f, "GameFontHighlight")
  f.label:SetPoint("LEFT")
  f.label:SetText(label)
  local b = button(f, "", 150, 22)
  b:SetPoint("LEFT", 300, 0)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local function index()
    for i, c in ipairs(choices) do if c[1] == get() then return i end end
    return 1
  end
  f.Update = function() b.label:SetText(choices[index()][2] .. "  " .. GREY .. ">|r") end
  b:SetScript("OnClick", function(_, btn)
    local i = index() + (btn == "RightButton" and -1 or 1)
    if i > #choices then i = 1 elseif i < 1 then i = #choices end
    set(choices[i][1])
    f.Update()
    ns.Refresh()
  end)
  b:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1)
    textTooltip(self, { label, tip, DIM .. "Click for the next option, right-click for the previous one.|r" })
  end)
  b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)); GameTooltip:Hide() end)
  f.button = b
  return f
end

-- editor for one of your own profiles: name, characters, delete
local profEdit
local PROF_ROWS = 10

local function renderProfEdit()
  if not (profEdit and profEdit:IsShown()) then return end
  local id = profEdit.id
  local pr = ns.GetProfile(id)
  if not pr then profEdit:Hide(); return end
  if not profEdit.name:HasFocus() then profEdit.name:SetText(pr.name or "") end
  local list = ns.CharacterList()
  for i, row in ipairs(profEdit.rows) do
    local c = list[i]
    if c then
      row.key = c.key
      row.label:SetText(c.label .. (c.current and (GREY .. "  (you)|r") or ""))
      row:Update()
      row:Show()
    else
      row:Hide()
    end
  end
  profEdit.more:SetText(#list > PROF_ROWS and ("+" .. (#list - PROF_ROWS) .. " more characters not shown") or "")
  if not (armed[profEdit.delete] and time() - armed[profEdit.delete] < 4) then
    armed[profEdit.delete] = nil
    profEdit.delete.label:SetText("Delete profile")
  end
end

local function buildProfEdit(anchor)
  profEdit = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  profEdit:SetSize(320, 96 + PROF_ROWS * 24)
  profEdit:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -4)
  profEdit:SetFrameStrata("DIALOG")
  profEdit:EnableMouse(true)
  backdrop(profEdit, BG, { 0.35, 0.35, 0.4, 1 })
  profEdit:Hide()

  local nl = text(profEdit, "GameFontNormalSmall")
  nl:SetPoint("TOPLEFT", 12, -14)
  nl:SetText("Name")
  local eb = CreateFrame("EditBox", nil, profEdit, "BackdropTemplate")
  eb:SetSize(240, 20)
  eb:SetPoint("TOPLEFT", 60, -10)
  backdrop(eb, PANEL)
  eb:SetFontObject(GameFontHighlightSmall)
  eb:SetTextInsets(6, 6, 0, 0)
  eb:SetAutoFocus(false)
  eb:SetMaxLetters(32)
  eb:SetScript("OnEnterPressed", function(self) ns.RenameProfile(profEdit.id, self:GetText()); self:ClearFocus(); ns.Refresh() end)
  eb:SetScript("OnEditFocusLost", function(self) ns.RenameProfile(profEdit.id, self:GetText()); ns.Refresh() end)
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  profEdit.name = eb

  local h = text(profEdit, "GameFontNormalSmall")
  h:SetPoint("TOPLEFT", 12, -42)
  h:SetText("Characters added up in this profile")

  profEdit.rows = {}
  for i = 1, PROF_ROWS do
    local row
    row = checkbox(profEdit, "",
      function() local pr = ns.GetProfile(profEdit.id); return pr and pr.chars and row.key and pr.chars[row.key] end,
      function(v) ns.SetProfileChar(profEdit.id, row.key, v); renderProfEdit() end)
    row:SetPoint("TOPLEFT", 14, -62 - (i - 1) * 24)
    profEdit.rows[i] = row
  end
  profEdit.more = text(profEdit, "GameFontDisableSmall")
  profEdit.more:SetPoint("BOTTOMLEFT", 12, 40)

  local del = button(profEdit, "Delete profile", 120, 22)
  del:SetPoint("BOTTOMLEFT", 10, 10)
  del:SetScript("OnClick", function(self)
    if armed[self] and time() - armed[self] < 4 then
      armed[self] = nil
      ns.DeleteProfile(profEdit.id)
      profEdit:Hide()
      print(PREFIX .. "profile deleted. Your runs are still there.")
      ns.Refresh()
    else
      armed[self] = time()
      self.label:SetText("Click again")
    end
  end)
  del:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1)
    textTooltip(self, { "Delete profile", "Only the profile goes. Every character keeps its runs.", "Click twice." })
  end)
  del:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)); GameTooltip:Hide() end)
  profEdit.delete = del

  local done = button(profEdit, "Done", 70, 22)
  done:SetPoint("BOTTOMRIGHT", -10, 10)
  done:SetScript("OnClick", function() profEdit:Hide() end)
end

local function openProfEdit(anchor, id)
  if not profEdit then buildProfEdit(anchor) end
  if profEdit:IsShown() and profEdit.id == id then profEdit:Hide(); return end
  profEdit.id = id
  profEdit:Show()
  renderProfEdit()
end

local function buildSettingsPage(p)
  local st = function() return NumberGoUpDB.settings end
  p.head = text(p, "GameFontHighlightLarge")
  p.head:SetPoint("TOPLEFT", 0, -1)
  p.head:SetText("Settings")
  p.sub = text(p, "GameFontDisableSmall")
  p.sub:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -3)
  p.controls = {}
  local y = -52
  local function section(title)
    local h = text(p, "GameFontNormal")
    h:SetPoint("TOPLEFT", 0, y)
    h:SetText(title)
    y = y - 26
  end
  local function add(c, x)
    c:SetPoint("TOPLEFT", x or 4, y)
    p.controls[#p.controls + 1] = c
    y = y - 30
    return c
  end

  section("Stats profile")
  p.profChoices = {}
  local prof = add(chooser(p, "Show stats for", p.profChoices,
    function() return ns.ActiveProfile() end,
    function(v) ns.SetProfile(v); if profEdit then profEdit:Hide() end end,
    "This character: only the character you're on. Whole account: all your characters added up. " ..
    "Or make your own profile and pick which characters it adds up. Each character remembers its choice. " ..
    "Runs are always saved per character, and friends only ever see the character you're on."))
  local newBtn = button(p, "New", 56, 22)
  newBtn:SetPoint("LEFT", prof.button, "RIGHT", 8, 0)
  newBtn:SetScript("OnClick", function(self)
    local id = ns.NewProfile()
    if id then openProfEdit(p.profEditBtn, id) end
    ns.Refresh()
  end)
  newBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1)
    textTooltip(self, { "New profile", "Starts with the character you're on. Tick more characters to add them up." })
  end)
  newBtn:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)); GameTooltip:Hide() end)
  local editBtn = button(p, "Edit", 56, 22)
  editBtn:SetPoint("LEFT", newBtn, "RIGHT", 6, 0)
  editBtn:SetScript("OnClick", function(self)
    local id = ns.ActiveProfile()
    if ns.GetProfile(id) then openProfEdit(self, id) end
  end)
  editBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1)
    textTooltip(self, { "Edit profile", "Rename it, pick its characters or delete it. Only for profiles you made." })
  end)
  editBtn:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)); GameTooltip:Hide() end)
  p.profEditBtn = editBtn
  p.profEditBtnUpdate = function() setEnabled(editBtn, ns.GetProfile(ns.ActiveProfile()) ~= nil) end

  section("Messages")
  local toastBox = add(checkbox(p, "Show a message on screen when you kill a player",
    function() return not st().noToasts end, function(v) st().noToasts = not v end,
    { "Kill messages", "\"Kill streak: 5!\", \"10 Rogues killed\", \"Revenge on ...!\" and so on." }))
  local testBtn = button(p, "Test message", 110, 20)
  testBtn:SetPoint("LEFT", toastBox.label, "RIGHT", 14, 0)
  testBtn:SetScript("OnClick", function()
    local sample = TOAST_SAMPLES[math.random(#TOAST_SAMPLES)]
    local was = st().noToasts
    st().noToasts = nil
    showToast(sample[1], sample[2], nil, nil, nil, true)
    st().noToasts = was
  end)
  add(checkbox(p, "Also when a player has killed you more than once",
    function() return not st().noDeathToasts end, function(v) st().noDeathToasts = not v end,
    { "Death messages", "\"Gankster has killed you 3 times\"" }))
  local soundChoices = {}
  for _, snd in ipairs(TOAST_SOUNDS) do soundChoices[#soundChoices + 1] = { snd[1], snd[2] } end
  add(chooser(p, "Sound for these messages", soundChoices,
    function()
      local v = st().toastSound
      for _, snd in ipairs(TOAST_SOUNDS) do if snd[1] == v then return v end end
      return "warning"
    end,
    function(v) st().toastSound = v; playToastSound(v) end,
    "Plays with kill messages and \"killed you\" messages. Picking one plays it so you can hear it."))
  add(checkbox(p, "Show a summary of your last run in chat when you log in",
    function() return not st().noLoginRecap end, function(v) st().noLoginRecap = not v end))

  section("Friends")
  add(checkbox(p, "Share my progress with friends who track me",
    function() return ns.SharingOn() end, function(v) ns.SetSharing(v) end,
    { "Sharing", "Your level, totals, personal bests and last 10 runs, sent in the background. Nothing shows in chat." }))
  add(chooser(p, "The Share button posts to", {
    { nil, "Group, else guild" }, { "guild", "Guild" }, { "party", "Party" }, { "say", "Say" },
  }, function() return st().shareChannel end, function(v) st().shareChannel = v end,
    "Where the Share button and /ngu share post your run."))
  add(chooser(p, "Count as playing together after", {
    { 15, "15 min in a group" }, { 30, "30 min in a group" }, { 60, "1 h in a group" }, { 90, "1 h 30 min" }, { 120, "2 h in a group" },
  }, function() return st().togetherMinutes or 60 end, function(v) st().togetherMinutes = v end,
    "How long you need to be grouped with someone for a run to say \"with ...\"."))

  section("Runs")
  add(chooser(p, "Start a new run after a break of", {
    { 10, "10 min" }, { 15, "15 min" }, { 20, "20 min" }, { 30, "30 min" }, { 45, "45 min" }, { 60, "1 h" }, { 120, "2 h" },
  }, function() return st().runGapMinutes or 20 end, function(v) st().runGapMinutes = v end,
    "Logins closer together than this are one run. Also changes how your old runs are grouped."))

  section("Window")
  add(checkbox(p, "Show the minimap button",
    function() return not st().hideMinimap end, function(v) ns.SetMinimapShown(v) end))
  local row = CreateFrame("Frame", nil, p)
  row:SetSize(500, 22)
  add(row)
  local reset = button(row, "Reset window size", 140, 22)
  reset:SetPoint("LEFT")
  reset:SetScript("OnClick", function()
    local l, t, s0 = frame:GetLeft(), frame:GetTop(), frame:GetScale()
    frame:SetScale(1)
    if l and t then
      frame:ClearAllPoints()
      frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l * s0, t * s0)
    end
    st().scale = 1
  end)
  local tips = button(row, "Show what's new again", 160, 22)
  tips:SetPoint("LEFT", reset, "RIGHT", 8, 0)
  tips:SetScript("OnClick", function() SlashCmdList.NUMBERGOUP("whatsnew") end)
end

local function renderSettings(p)
  p.sub:SetText("Number Go Up v" .. ns.VERSION .. "  ·  saved per account")
  -- refill the profile choices in place (the chooser holds this table)
  for k in pairs(p.profChoices) do p.profChoices[k] = nil end
  local nChars = #ns.CharacterList()
  for _, pr in ipairs(ns.Profiles()) do
    local label = pr.name
    if pr.id == "account" then label = label .. " (" .. nChars .. ")" end
    p.profChoices[#p.profChoices + 1] = { pr.id, label }
  end
  p.profEditBtnUpdate()
  for _, c in ipairs(p.controls) do if c.Update then c:Update() end end
  renderProfEdit()
end

---------------------------------------------------------------------------
-- what's new: a tip under each new feature, once per version
---------------------------------------------------------------------------

-- newest version first; tab = the tab the tip points at
ns.WHATS_NEW = {
  ["1.1.0"] = {
    { tab = "bg", title = "New: Battlegrounds page",
      text = "How you do in Warsong Gulch, Arathi Basin, Darkspear Islands and Alterac Valley: win rate, " ..
             "honor and Marks of Honor, killing blows, honorable kills, deaths, time and objectives, " ..
             "from the scoreboard of every match. Hover a battleground for its last matches." },
  },
  ["1.0.0"] = {
    { tab = "run", title = "Forever Run Log is now Number Go Up",
      text = "Same addon, new name. Your runs, friends and settings came along. Open it with /ngu " ..
             "(/runlog still works). The old Forever Run Log is turned off; you can delete its folder." },
    { tab = "settings", title = "New: stats profiles",
      text = "In Settings, \"Show stats for\" switches between this character, your whole account, or a profile " ..
             "you make with the characters you pick. Runs are still saved per character." },
  },
  ["0.10.0"] = {
    { tab = "settings", title = "New: settings",
      text = "The gear button opens Settings: turn kill messages, chat summaries, sharing and the minimap button " ..
             "on or off, choose where Share posts, how long a break starts a new run, and more. " ..
             "There's a button to preview the kill message too." },
  },
  ["0.9.0"] = {
    { tab = "pvp", title = "New: PvP page",
      text = "Every player you kill or die to, with class, level, guild and zone. K/D by class as a chart, " ..
             "your nemesis, favourite victim and rival, kill streaks, revenge kills, where you fight and your duel record. " ..
             "Each kill also pops a short message on screen (/ngu toasts turns them off)." },
  },
  ["0.8.0"] = {
    { tab = "run", title = "New: sidebar and resizing",
      text = "Pages are in this sidebar now. Drag the bottom-right corner of the window to make it bigger " ..
             "or smaller (right-click the corner to reset). The window opens on the page you used last." },
  },
  ["0.7.0"] = {
    { tab = "dungeons", title = "New: Dungeons tab",
      text = "Every dungeon run: how long it took, XP, gold, deaths, bosses killed, who was with you " ..
             "and what dropped (green or better). See your average and best time for each dungeon." },
  },
  ["0.6.0"] = {
    { tab = "economy", title = "New: Economy tab",
      text = "Where your gold came from and where it went: looted gold, quest rewards, vendor sales, " ..
             "auction sales, repairs, training, flights and more. Also counts the herbs, ore, leather " ..
             "and cloth you gather and what they're worth. Switch between one run and all time." },
    { tab = "progress", title = "New: level timeline",
      text = "Progress now lists every level: how long it took, when you reached it, and which zones " ..
             "you levelled in. Hover a level or an XP bar to see all its zones." },
  },
}

local tip, tipQueue = nil, {}

local function seen() return NumberGoUpDB.settings.whatsNewSeen end

-- "0.10.0" > "0.9.2"
local function newer(a, b)
  if not b then return true end
  local x, y = {}, {}
  for n in tostring(a):gmatch("%d+") do x[#x + 1] = tonumber(n) end
  for n in tostring(b):gmatch("%d+") do y[#y + 1] = tonumber(n) end
  for i = 1, math.max(#x, #y) do
    if (x[i] or 0) ~= (y[i] or 0) then return (x[i] or 0) > (y[i] or 0) end
  end
  return false
end

-- tips from every version after the one last seen, newest first, one per tab
local function pendingTips()
  local versions = {}
  for v in pairs(ns.WHATS_NEW) do
    if newer(v, seen()) and not newer(v, ns.VERSION) then versions[#versions + 1] = v end
  end
  table.sort(versions, function(a, b) return newer(a, b) end)
  local out, tabSeen = {}, {}
  for _, v in ipairs(versions) do
    for _, t in ipairs(ns.WHATS_NEW[v]) do
      if not tabSeen[t.tab] then tabSeen[t.tab] = true; out[#out + 1] = t end
    end
  end
  return out
end

-- tabs with a NEW label: listed for this version and not opened yet
local function newTabs()
  local out = {}
  local st = NumberGoUpDB.settings
  local base = st.whatsNewBase
  if st.whatsNewVisitedFor ~= ns.VERSION then base = seen() end
  for v, list in pairs(ns.WHATS_NEW) do
    if newer(v, base) and not newer(v, ns.VERSION) then
      for _, t in ipairs(list) do out[t.tab] = true end
    end
  end
  return out
end

local function markVisited(tab)
  local st = NumberGoUpDB.settings
  if st.whatsNewVisitedFor ~= ns.VERSION then
    -- remember which version the NEW labels count from
    st.whatsNewVisited, st.whatsNewVisitedFor, st.whatsNewBase = {}, ns.VERSION, seen()
  end
  st.whatsNewVisited[tab] = true
end

local function updateBadges()
  local fresh = newTabs()
  local st = NumberGoUpDB.settings
  for key, b in pairs(tabs) do
    if b.newBadge then
      local visited = st.whatsNewVisitedFor == ns.VERSION and st.whatsNewVisited and st.whatsNewVisited[key]
      b.newBadge:SetShown(fresh[key] and not visited or false)
    end
  end
end

local function showNextTip()
  local t = table.remove(tipQueue, 1)
  if not t then
    if tip then tip:Hide() end
    NumberGoUpDB.settings.whatsNewSeen = ns.VERSION
    return
  end
  if not tip then
    tip = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    tip:SetSize(270, 120)
    tip:SetFrameStrata("DIALOG")
    tip:EnableMouse(true)
    backdrop(tip, { 0.10, 0.12, 0.16, 0.98 }, { 1, 0.82, 0, 1 })
    tip.title = text(tip, "GameFontNormal")
    tip.title:SetPoint("TOPLEFT", 12, -10)
    tip.body = text(tip, "GameFontHighlightSmall")
    tip.body:SetPoint("TOPLEFT", tip.title, "BOTTOMLEFT", 0, -6)
    tip.body:SetWidth(246)
    tip.body:SetWordWrap(true)
    tip.body:SetJustifyH("LEFT")
    tip.next = button(tip, "Next", 64, 20)
    tip.next:SetPoint("BOTTOMRIGHT", -10, 8)
    tip.next:SetScript("OnClick", showNextTip)
    tip.skip = button(tip, "Skip", 54, 20)
    tip.skip:SetPoint("RIGHT", tip.next, "LEFT", -6, 0)
    tip.skip:SetScript("OnClick", function() tipQueue = {}; showNextTip() end)
    tip.count = text(tip, "GameFontDisableSmall")
    tip.count:SetPoint("BOTTOMLEFT", 12, 12)
  end
  tip:ClearAllPoints()
  if tabs[t.tab] then
    tip:SetPoint("LEFT", tabs[t.tab], "RIGHT", 10, 0)
  else -- settings: point at the gear button
    tip:SetPoint("TOPRIGHT", frame.gear, "BOTTOMRIGHT", 0, -6)
  end
  tip.title:SetText(t.title)
  tip.body:SetText(t.text)
  local h = (tip.body.GetStringHeight and tip.body:GetStringHeight()) or 60
  tip:SetHeight(math.max(100, 10 + 16 + 6 + (tonumber(h) or 60) + 38))
  tip.next.label:SetText(#tipQueue == 0 and "Got it" or "Next")
  tip.count:SetText(#tipQueue > 0 and ("+" .. #tipQueue .. " more") or "")
  tip:Show()
end

-- shown once to new users instead of the what's-new tips
local WELCOME = {
  { tab = "run", title = "Welcome to Number Go Up",
    text = "Every time you play is a run. This page shows the one you're in; History, Progress and the rest " ..
           "are in this sidebar. Hover anything for details, and find the options under the gear at the top." },
}

-- start the tour the first time the window opens on a new version
local function maybeTour()
  if tip and tip:IsShown() then return end
  if NumberGoUpDB.settings.welcomePending then
    NumberGoUpDB.settings.welcomePending = nil
    NumberGoUpDB.settings.whatsNewSeen = ns.VERSION
    tipQueue = { WELCOME[1] }
    showNextTip()
    return
  end
  if seen() == ns.VERSION then return end
  tipQueue = pendingTips()
  if #tipQueue == 0 then NumberGoUpDB.settings.whatsNewSeen = ns.VERSION; return end
  showNextTip()
end

---------------------------------------------------------------------------
-- window
---------------------------------------------------------------------------

local function savePosition()
  local point, _, rel, x, y = frame:GetPoint()
  NumberGoUpDB.settings.window = { point, rel, x, y }
end

local function build()
  local big = CreateFont("NumberGoUpBig")
  big:SetFontObject(GameFontHighlightLarge)
  local path, _, flags = GameFontHighlightLarge:GetFont()
  if path then big:SetFont(path, 20, flags or "") end

  frame = CreateFrame("Frame", "NumberGoUpFrame", UIParent, "BackdropTemplate")
  frame:SetSize(W + SIDE, H)
  frame:SetScale(NumberGoUpDB.settings.scale or 1)
  frame:SetFrameStrata("HIGH")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); savePosition() end)
  backdrop(frame, BG, { 0.25, 0.25, 0.28, 1 })
  local pos = NumberGoUpDB.settings.window
  if pos then frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else frame:SetPoint("CENTER") end
  frame:Hide()
  tinsert(UISpecialFrames, "NumberGoUpFrame") -- Esc closes it

  local title = text(frame, "GameFontNormal")
  title:SetPoint("TOPLEFT", PAD, -12)
  title:SetText("Number Go Up")
  local ver = text(frame, "GameFontDisableSmall")
  ver:SetPoint("LEFT", title, "RIGHT", 6, -1)
  ver:SetText("v" .. ns.VERSION)
  frame.charText = text(frame, "GameFontDisableSmall")
  frame.charText:SetPoint("LEFT", ver, "RIGHT", 12, 0)
  frame.err = text(frame, "GameFontHighlightSmall")
  frame.err:SetPoint("BOTTOMLEFT", PAD, 4)
  frame.err:SetPoint("RIGHT", -PAD, 0)
  frame.err:SetWordWrap(true)
  frame.err:SetJustifyV("BOTTOM")
  frame.err:Hide()

  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)

  -- quick actions; they act on the run you're looking at
  local function shownRun()
    local runs = ns.GetRuns()
    local i = (state.tab == "run" and state.viewIndex) or ns.LiveIndex(runs)
    return runs, i
  end
  local acts = {
    { "New run", function(b)
      if armed[b] and time() - armed[b] < 4 then
        armed[b] = nil
        SlashCmdList.NUMBERGOUP("new")
      else
        armed[b] = time()
        b.label:SetText("Sure?")
      end
    end, { "New run", "Ends this run, shows its recap and starts a fresh one." } },
    { "Share", function() local runs, i = shownRun(); ns.Share(runs[i], runs, i) end,
      { "Share", "Post a one-line summary of this run to party, or guild if you're not in a group." } },
    { "Recap", function() ns.ShowRecap(shownRun()) end, { "Recap", "Summary of this run in a popup." } },
  }
  local gear = CreateFrame("Button", nil, frame)
  frame.gear = gear
  gear:SetSize(20, 20)
  gear:SetPoint("TOPRIGHT", -32, -9)
  gear.icon = gear:CreateTexture(nil, "ARTWORK")
  gear.icon:SetAllPoints()
  gear.icon:SetTexture("Interface\\Icons\\INV_Misc_Gear_01")
  gear.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  gear:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  gear:SetScript("OnClick", function() if state.tab == "settings" then ns.ShowTab(state.prevTab or "run") else ns.ShowTab("settings") end end)
  gear:SetScript("OnEnter", function(self) textTooltip(self, { "Settings" }) end)
  gear:SetScript("OnLeave", function() GameTooltip:Hide() end)

  frame.acts = {}
  local x = -60
  for _, a in ipairs(acts) do
    local b = button(frame, a[1], 62, 20)
    b:SetPoint("TOPRIGHT", x, -9)
    x = x - 66
    b:SetScript("OnClick", function(self) a[2](self) end)
    b:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1); textTooltip(self, a[3]) end)
    b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)); GameTooltip:Hide() end)
    b.text0 = a[1]
    frame.acts[#frame.acts + 1] = b
  end

  -- sidebar: grouped buttons, one per page, with an icon
  local names = {
    "Character",
    { "run", "This run", "Interface\\Icons\\INV_Misc_PocketWatch_01" },
    { "history", "History", "Interface\\Icons\\INV_Misc_Book_09" },
    { "progress", "Progress", "Interface\\Icons\\Ability_Hunter_Pathfinding" },
    "Activity",
    { "dungeons", "Dungeons", "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01" },
    { "pvp", "PvP", "Interface\\Icons\\Ability_DualWield" },
    { "bg", "Battlegrounds", (UnitFactionGroup and UnitFactionGroup("player") == "Alliance")
      and "Interface\\Icons\\INV_BannerPVP_02" or "Interface\\Icons\\INV_BannerPVP_01" },
    { "economy", "Economy", "Interface\\Icons\\INV_Misc_Coin_01" },
    "Social",
    { "friends", "Friends", "Interface\\Icons\\INV_Misc_GroupNeedMore" },
  }
  local y = -TOP - 2
  for _, n in ipairs(names) do
    if type(n) == "string" then
      -- group heading
      local h = text(frame, "GameFontDisableSmall")
      h:SetPoint("TOPLEFT", PAD + 4, y - 6)
      h:SetText(n)
      y = y - 22
    else
      local b = CreateFrame("Button", nil, frame, "BackdropTemplate")
      b:SetSize(SIDE - PAD - 8, 30)
      b:SetPoint("TOPLEFT", PAD, y)
      y = y - 33
      backdrop(b, PANEL)
      b.icon = b:CreateTexture(nil, "ARTWORK")
      b.icon:SetSize(20, 20)
      b.icon:SetPoint("LEFT", 6, 0)
      b.icon:SetTexture(n[3])
      b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
      b.label = text(b, "GameFontHighlight")
      b.label:SetPoint("LEFT", b.icon, "RIGHT", 8, 0)
      b.label:SetText(n[2])
      b.bar = solid(b, ACCENT[1], ACCENT[2], ACCENT[3], 1)
      b.bar:SetPoint("TOPLEFT")
      b.bar:SetPoint("BOTTOMLEFT")
      b.bar:SetWidth(3)
      b.bar:Hide()
      b:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(0.45, 0.45, 0.5, 1) end)
      b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(LINE)) end)
      b:SetScript("OnClick", function()
        if n[1] == "run" then state.viewIndex = nil end
        if n[1] == "friends" then state.friend = nil end
        ns.ShowTab(n[1])
      end)
      b.newBadge = text(b, "GameFontNormalSmall", "RIGHT")
      b.newBadge:SetPoint("RIGHT", -6, 0)
      b.newBadge:SetText("|cffffd100NEW|r")
      b.newBadge:Hide()
      tabs[n[1]] = b
    end
  end
  local sep = solid(frame, unpack(LINE))
  sep:SetPoint("TOPLEFT", PAD, -TOP + 6)
  sep:SetSize(W + SIDE - 2 * PAD, 1)
  local vsep = solid(frame, unpack(LINE))
  vsep:SetPoint("TOPLEFT", SIDE - 2, -TOP)
  vsep:SetSize(1, H - TOP - PAD)

  for _, key in ipairs({ "run", "history", "progress", "dungeons", "pvp", "bg", "economy", "friends", "settings" }) do
    local p = CreateFrame("Frame", nil, frame)
    p:SetPoint("TOPLEFT", SIDE + PAD, -TOP - 6)
    p:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    p:Hide()
    pages[key] = p
  end

  -- drag the corner to make the whole window bigger or smaller
  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -2, 2)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnEnter", function(self) textTooltip(self, { "Drag to resize", "Right-click to reset the size" }) end)
  grip:SetScript("OnLeave", function() GameTooltip:Hide() end)
  grip:RegisterForClicks("RightButtonUp")
  grip:SetScript("OnClick", function()
    local l, t, s0 = frame:GetLeft(), frame:GetTop(), frame:GetScale()
    frame:SetScale(1)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l * s0, t * s0)
    NumberGoUpDB.settings.scale = 1
    savePosition()
  end)
  grip:SetScript("OnMouseDown", function(self, btn)
    if btn ~= "LeftButton" then return end
    local s0 = frame:GetScale()
    local ui = UIParent:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    local L, T = frame:GetLeft() * s0, frame:GetTop() * s0 -- in UIParent units
    local w0, h0 = (W + SIDE) * s0, H * s0
    self:SetScript("OnUpdate", function()
      local x, y = GetCursorPosition()
      local dx, dy = (x - cx) / ui, (cy - y) / ui
      local s = math.max(0.6, math.min(1.6, ((w0 + dx) / (W + SIDE) + (h0 + dy) / H) / 2))
      frame:SetScale(s)
      frame:ClearAllPoints()
      frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", L / s, T / s)
    end)
  end)
  grip:SetScript("OnMouseUp", function(self)
    self:SetScript("OnUpdate", nil)
    NumberGoUpDB.settings.scale = frame:GetScale()
    savePosition()
  end)
  buildRunPage(pages.run)
  buildHistoryPage(pages.history)
  buildProgressPage(pages.progress)
  buildFriendsPage(pages.friends)
  buildEconomyPage(pages.economy)
  buildDungeonsPage(pages.dungeons)
  buildPvpPage(pages.pvp)
  buildBGPage(pages.bg)
  buildSettingsPage(pages.settings)

  -- keep the live run ticking while the window is open
  local elapsed = 0
  frame:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed >= 1 then
      elapsed = 0
      if (state.tab == "run" and not state.viewIndex) or state.tab == "friends" or state.tab == "economy" or state.tab == "dungeons" or state.tab == "pvp" or state.tab == "bg" then ns.Refresh() end
    end
  end)
end

local draw
local lastShownError

function ns.Refresh()
  if not frame or not frame:IsShown() then return end
  local ok, err = pcall(draw)
  if ok then
    frame.err:Hide()
    return
  end
  -- show what broke instead of leaving the window blank
  err = tostring(err)
  frame.err:SetText(RED .. "Something broke: " .. err .. "|r")
  frame.err:Show()
  if NumberGoUpDB then NumberGoUpDB.lastError = err .. " (window, " .. tostring(state.tab) .. ")" end
  if err ~= lastShownError then
    lastShownError = err
    print(PREFIX .. RED .. "error on the " .. tostring(state.tab) .. " tab:|r " .. err)
  end
end

draw = function()
  local c = ns.GetCharacter()
  local prof = ns.ActiveProfile() ~= "char" and ("  ·  " .. "|cff66bbff" .. ns.ProfileName() .. "|r") or ""
  frame.charText:SetText(c and ((c.fullName or c.name or "") .. (c.class and ("  ·  " .. c.class) or "") .. prof) or "")
  for key, b in pairs(tabs) do
    local on = key == state.tab
    b:SetBackdropColor(on and 0.16 or PANEL[1], on and 0.24 or PANEL[2], on and 0.34 or PANEL[3], 1)
    if b.bar then b.bar:SetShown(on) end
  end
  for _, b in ipairs(frame.acts) do
    if not (armed[b] and time() - armed[b] < 4) then armed[b] = nil; b.label:SetText(b.text0) end
  end
  if state.tab == "run" then
    local runs = ns.GetRuns()
    local i = state.viewIndex or ns.LiveIndex(runs)
    local r = runs[i]
    renderRun(pages.run, r, state.viewIndex ~= nil and r and not r.live, runs, i)
  elseif state.tab == "history" then
    renderHistory(pages.history, ns.GetRuns())
  elseif state.tab == "economy" then
    renderEconomy(pages.economy, ns.GetRuns())
  elseif state.tab == "dungeons" then
    renderDungeons(pages.dungeons)
  elseif state.tab == "pvp" then
    renderPvp(pages.pvp, ns.GetRuns())
  elseif state.tab == "bg" then
    renderBG(pages.bg)
  elseif state.tab == "settings" then
    renderSettings(pages.settings)
  elseif state.tab == "friends" then
    renderFriends(pages.friends)
  else
    renderProgress(pages.progress, ns.GetRuns())
  end
end

function ns.ShowTab(key)
  if not frame then build() end
  if key == "settings" and state.tab ~= "settings" then state.prevTab = state.tab end
  state.tab = key
  for k, p in pairs(pages) do p:SetShown(k == key) end
  if picker and key ~= "friends" then picker:Hide() end
  frame:Show()
  if key ~= "settings" then NumberGoUpDB.settings.lastTab = key; if profEdit then profEdit:Hide() end end
  markVisited(key)
  ns.Refresh()
  maybeTour()
  updateBadges()
end

function ns.Toggle()
  if frame and frame:IsShown() then frame:Hide()
  else ns.ShowTab(state.tab or NumberGoUpDB.settings.lastTab or "run") end
end

-- addon compartment (the addons button by the minimap) calls this
function NumberGoUp_OnAddonCompartmentClick() ns.Toggle() end

local pending = false
ns.OnChange(function()
  if pending or not frame or not frame:IsShown() then return end
  pending = true
  C_Timer.After(0.25, function() pending = false; ns.Refresh() end)
end)

---------------------------------------------------------------------------
-- recap popup and sharing
---------------------------------------------------------------------------

local function levelText(r, plain)
  if (r.endLevel or 0) > (r.startLevel or 0) then
    return "level " .. r.startLevel .. " -> " .. r.endLevel
  end
  local a = (r.startXPMax and r.startXPMax > 0) and r.startXP / r.startXPMax or 0
  local b = (r.endXPMax and r.endXPMax > 0) and r.endXP / r.endXPMax or 0
  return "level " .. (r.endLevel or "?") .. (plain and " " or GREY .. " ") ..
    "(+" .. math.floor((b - a) * 100 + 0.5) .. "%)" .. (plain and "" or "|r")
end

local function skillUps(r)
  local out = {}
  for _, row in ipairs(profRows(r)) do
    if row.gain > 0 then out[#out + 1] = row.name .. " +" .. row.gain end
  end
  return out
end

-- one line for party/guild chat; plain text only
local function shareText(r, runs, index)
  local h = hoursOf(r)
  local parts = {
    duration(r.playSeconds),
    levelText(r, true),
    comma(r.xpGained) .. " XP" .. (rateReady(activeSeconds(r)) and (" (" .. short(r.xpGained / h) .. "/h)") or ""),
    plainCoins(r.endMoney - r.startMoney, true) .. " gold",
    r.kills .. " mobs killed",
    r.quests .. " quests",
  }
  if r.pvpKills > 0 then parts[#parts + 1] = r.pvpKills .. (r.pvpKills == 1 and " player kill" or " player kills") end
  if r.pvpDeaths > 0 then parts[#parts + 1] = r.pvpDeaths .. " killed by players" end
  local duels = r.duelsWon + r.duelsLost
  if duels > 0 then parts[#parts + 1] = r.duelsWon .. "/" .. duels .. " duels won" end
  if r.deaths > 0 then parts[#parts + 1] = r.deaths .. (r.deaths == 1 and " death" or " deaths") end
  local gear = #gearRows(r)
  if gear > 0 then parts[#parts + 1] = gear .. (gear == 1 and " new item" or " new items") end
  local skills = skillUps(r)
  if #skills > 0 then parts[#parts + 1] = table.concat(skills, ", ") end
  local seen = {}
  for _, d in ipairs(r.dungeons or {}) do
    if not seen[d.name] then seen[d.name] = true; parts[#parts + 1] = d.name end
  end
  local with = withNames(r, 4)
  if with ~= "" then parts[#parts + 1] = "with " .. with end
  local news = ns.NewBests(runs, index)
  if #news > 0 then parts[#parts + 1] = "new best: " .. bestNames(news) end
  local head = r.live and "[Number Go Up] This run so far: " or ("[Number Go Up] Run on " .. day(r.start) .. ": ")
  local msg = head .. table.concat(parts, ", ")
  if #msg > 255 then msg = msg:sub(1, 252) .. "..." end
  return msg
end

local CHANNELS = { guild = "GUILD", party = "PARTY", raid = "RAID", say = "SAY", instance = "INSTANCE_CHAT" }

local function pickChannel(arg)
  arg = arg or NumberGoUpDB.settings.shareChannel
  if arg and CHANNELS[arg] then return CHANNELS[arg] end
  if IsInGroup and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE)
    and not IsInGroup(LE_PARTY_CATEGORY_HOME) then return "INSTANCE_CHAT" end
  if IsInRaid and IsInRaid() then return "RAID" end
  if IsInGroup and IsInGroup() then return "PARTY" end
  if IsInGuild and IsInGuild() then return "GUILD" end
end

function ns.Share(r, runs, index, arg)
  if not r then print(PREFIX .. "no run to share yet."); return end
  local ch = pickChannel(arg)
  local msg = shareText(r, runs, index)
  if not ch then
    print(PREFIX .. "you're not in a group or guild, so here it is just for you:")
    print(msg)
    return
  end
  local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
  local ok, err = pcall(send, msg, ch)
  if not ok then print(PREFIX .. "couldn't send to " .. ch:lower() .. " (" .. tostring(err) .. ")") end
end

local recap
local RECAP_W, RECAP_ROWS = 400, 20

local function buildRecap()
  recap = CreateFrame("Frame", "NumberGoUpRecap", UIParent, "BackdropTemplate")
  recap:SetSize(RECAP_W, 200)
  recap:SetFrameStrata("DIALOG")
  recap:SetClampedToScreen(true)
  recap:SetMovable(true)
  recap:EnableMouse(true)
  recap:RegisterForDrag("LeftButton")
  recap:SetScript("OnDragStart", recap.StartMoving)
  recap:SetScript("OnDragStop", recap.StopMovingOrSizing)
  recap:SetPoint("CENTER", 0, 80)
  backdrop(recap, BG, { 0.25, 0.25, 0.28, 1 })
  recap:Hide()
  tinsert(UISpecialFrames, "NumberGoUpRecap")

  recap.title = text(recap, "GameFontNormal")
  recap.title:SetPoint("TOPLEFT", PAD, -12)
  recap.sub = text(recap, "GameFontDisableSmall")
  recap.sub:SetPoint("TOPLEFT", recap.title, "BOTTOMLEFT", 0, -3)
  local close = CreateFrame("Button", nil, recap, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)

  recap.rows = {}
  for i = 1, RECAP_ROWS do
    local r = CreateFrame("Button", nil, recap)
    r:SetSize(RECAP_W - 2 * PAD, 17)
    r:SetPoint("TOPLEFT", PAD, -44 - (i - 1) * 18)
    r.left = text(r, "GameFontDisableSmall")
    r.left:SetPoint("LEFT")
    r.left:SetWidth(84)
    r.right = text(r, "GameFontHighlightSmall")
    r.right:SetPoint("LEFT", 90, 0)
    r.right:SetPoint("RIGHT")
    r:SetScript("OnEnter", function(self) if self.link then itemTooltip(self, self.link) end end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    recap.rows[i] = r
  end

  recap.share = button(recap, "Share", 90, 22)
  recap.share:SetPoint("BOTTOMLEFT", PAD, PAD)
  recap.share:SetScript("OnClick", function()
    ns.Share(recap.run, recap.runs, recap.index)
  end)
  recap.open = button(recap, "Open log", 90, 22)
  recap.open:SetPoint("LEFT", recap.share, "RIGHT", 8, 0)
  recap.open:SetScript("OnClick", function()
    state.viewIndex = (recap.run and not recap.run.live) and recap.index or nil
    recap:Hide()
    ns.ShowTab("run")
  end)
  recap.shareHint = text(recap, "GameFontDisableSmall", "RIGHT")
  recap.shareHint:SetPoint("BOTTOMRIGHT", -PAD, PAD + 6)
end

function ns.ShowRecap(runs, index)
  if not recap then buildRecap() end
  local r = runs[index]
  if not r then print(PREFIX .. "no run to recap yet."); return end
  recap.run, recap.runs, recap.index = r, runs, index
  recap.title:SetText(r.note or (r.live and "This run so far" or "Run recap"))
  recap.sub:SetText(day(r.start) .. ", " .. clock(r.start) .. (r.live and "" or ("-" .. clock(r.finish))) ..
    "  ·  " .. playedText(r))

  local h = hoursOf(r)
  local ready = rateReady(activeSeconds(r))
  local items = {
    { "Level", levelText(r) },
    { "XP", comma(r.xpGained) .. (ready and (GREY .. "  ·  " .. comma(r.xpGained / h) .. " per hour|r") or "") },
    { "Gold", coins(r.endMoney - r.startMoney, true) .. (ready and (GREY .. "  ·  " .. coins((r.endMoney - r.startMoney) / h, true) .. " per hour|r") or "") },
    { "Mobs killed", comma(r.kills) .. GREY .. "  ·  " .. r.quests .. " quests  ·  " .. r.deaths .. (r.deaths == 1 and " death" or " deaths") .. "|r" },
  }
  if r.pvpKills + r.pvpDeaths > 0 then
    local names = {}
    for name in pairs(r.victims or {}) do names[#names + 1] = name end
    table.sort(names)
    items[#items + 1] = { "PvP", GREEN .. r.pvpKills .. " kills|r, " .. RED .. r.pvpDeaths .. (r.pvpDeaths == 1 and " death|r" or " deaths|r") ..
      (#names > 0 and (GREY .. "  ·  " .. table.concat(names, ", ", 1, math.min(3, #names)) .. (#names > 3 and ", ..." or "") .. "|r") or "") }
  end
  local duels = r.duelsWon + r.duelsLost
  if duels > 0 then items[#items + 1] = { "Duels", r.duelsWon .. " won, " .. r.duelsLost .. " lost" } end
  local skills = skillUps(r)
  if #skills > 0 then items[#items + 1] = { "Skill-ups", table.concat(skills, ", ") } end
  local zones = zoneRows(r)
  if #zones > 0 then
    local z = {}
    for i = 1, math.min(3, #zones) do z[i] = zones[i].left .. " " .. GREY .. duration(zones[i].sec) .. "|r" end
    items[#items + 1] = { "Zones", table.concat(z, ", ") }
  end
  local with = {}
  for i, w in ipairs(ns.PlayedWith(r)) do
    if i > 4 then break end
    with[#with + 1] = w.name .. " " .. GREY .. duration(w.sec) .. "|r"
  end
  if #with > 0 then items[#items + 1] = { "Played with", table.concat(with, ", ") } end
  for i, d in ipairs(r.dungeons or {}) do
    if i > 3 then break end
    local w = dungeonWith(d)
    items[#items + 1] = { i == 1 and "Dungeons" or "", d.name .. GREY .. "  " .. duration((d.finish or d.start) - d.start) ..
      (w ~= "" and ("  with " .. w) or "") .. "|r" }
  end
  local gear = gearRows(r)
  for i = 1, math.min(4, #gear) do
    items[#items + 1] = { i == 1 and "New gear" or "", gear[i].left, gear[i].link }
  end
  if #gear > 4 then items[#items + 1] = { "", DIM .. "+" .. (#gear - 4) .. " more|r" } end
  local news = ns.NewBests(runs, index)
  if #news > 0 then items[#items + 1] = { "New best", GOLDTXT .. bestNames(news) .. "|r" } end


  for i, row in ipairs(recap.rows) do
    local it = items[i]
    if it then
      row.left:SetText(it[1]); row.right:SetText(it[2]); row.link = it[3]
      row:Show()
    else
      row:Hide()
    end
  end
  local n = math.min(#items, RECAP_ROWS)
  recap:SetHeight(44 + n * 18 + 46)
  local ch = pickChannel()
  recap.shareHint:SetText(ch and ("shares to " .. ch:lower():gsub("_", " ")) or "not in a group or guild")
  recap:Show()
end

-- after logging in for a new run, say how the last one went
function ns.OnFreshRun()
  if NumberGoUpDB.settings.noLoginRecap then return end
  C_Timer.After(5, function()
    local runs = ns.GetRuns(false, "char")
    local prev = runs[#runs - 1]
    if not prev then return end
    print(PREFIX .. "last run (" .. day(prev.start) .. "): " .. duration(prev.playSeconds) .. ", " ..
      levelText(prev) .. ", " .. comma(prev.xpGained) .. " XP, " .. coins(prev.endMoney - prev.startMoney, true) ..
      ". |cff66bbff/ngu recap last|r for more.")
  end)
end

---------------------------------------------------------------------------
-- minimap button
---------------------------------------------------------------------------

local mini
function ns.SetMinimapShown(on)
  NumberGoUpDB.settings.hideMinimap = not on
  if mini then mini:SetShown(on) end
end

local function placeMini()
  local angle = math.rad(NumberGoUpDB.settings.minimapAngle or 205)
  local r = (Minimap:GetWidth() / 2) + 6
  mini:ClearAllPoints()
  mini:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function buildMini()
  if mini or not Minimap then return end
  mini = CreateFrame("Button", "NumberGoUpMinimapButton", Minimap)
  mini:SetSize(31, 31)
  mini:SetFrameStrata("MEDIUM")
  mini:SetFrameLevel(8)
  mini:RegisterForClicks("AnyUp")
  mini:RegisterForDrag("LeftButton")
  local icon = mini:CreateTexture(nil, "BACKGROUND")
  icon:SetTexture("Interface\\Icons\\INV_Scroll_03")
  icon:SetSize(20, 20)
  icon:SetPoint("CENTER")
  local border = mini:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  mini:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  mini:SetScript("OnClick", function() ns.Toggle() end)
  mini:SetScript("OnEnter", function(self)
    local runs = ns.GetRuns(true)
    local r = runs[#runs]
    local lines = { "Number Go Up  " .. GREY .. "v" .. ns.VERSION .. "|r" }
    if r then
      lines[#lines + 1] = duration(r.playSeconds) .. " this run  ·  " .. comma(r.xpGained) .. " XP  ·  " .. r.kills .. " mobs"
    end
    lines[#lines + 1] = "Click to open, drag to move"
    textTooltip(self, lines)
  end)
  mini:SetScript("OnLeave", function() GameTooltip:Hide() end)
  mini:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local scale = Minimap:GetEffectiveScale()
      NumberGoUpDB.settings.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
      placeMini()
    end)
  end)
  mini:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  placeMini()
  mini:SetShown(not NumberGoUpDB.settings.hideMinimap)
end

function ns.OnLoaded()
  buildMini()
end

---------------------------------------------------------------------------
-- slash command
---------------------------------------------------------------------------

SLASH_NUMBERGOUP1 = "/ngu"
SLASH_NUMBERGOUP2 = "/numbergoup"
SLASH_NUMBERGOUP3 = "/runlog" -- the old name keeps working
SlashCmdList.NUMBERGOUP = function(input)
  input = (input or ""):match("^%s*(.-)%s*$")
  local cmd, rest = input:match("^(%S*)%s*(.-)$")
  cmd = (cmd or ""):lower()
  if cmd == "new" then
    ns.NewRun()
    local runs = ns.GetRuns(false, "char")
    print(PREFIX .. "started a new run.")
    if runs[#runs - 1] then ns.ShowRecap(runs, #runs - 1) end
  elseif cmd == "recap" then
    local runs = ns.GetRuns(false, "char")
    ns.ShowRecap(runs, rest:lower() == "last" and #runs - 1 or #runs)
  elseif cmd == "share" then
    local runs = ns.GetRuns(false, "char")
    local arg = rest:lower()
    local idx = #runs
    if arg:match("^last") then idx = #runs - 1; arg = arg:gsub("^last%s*", "") end
    ns.Share(runs[idx], runs, idx, arg ~= "" and arg or nil)
  elseif cmd == "merge" then
    local runs = ns.GetRuns(false, "char")
    if ns.MergeWithPrevious(runs[#runs]) then print(PREFIX .. "merged this run with the previous one.")
    else print(PREFIX .. "there's no previous run to merge with.") end
  elseif cmd == "note" or cmd == "name" then
    local runs = ns.GetRuns(false, "char")
    if not runs[#runs] then print(PREFIX .. "no run yet."); return end
    ns.SetNote(runs[#runs], rest)
    print(PREFIX .. (rest ~= "" and ("run renamed: " .. rest) or "run name cleared."))
  elseif cmd == "whatsnew" then
    local st = NumberGoUpDB.settings
    st.whatsNewSeen, st.whatsNewVisited, st.whatsNewVisitedFor, st.whatsNewBase = nil, nil, nil, nil
    ns.ShowTab(state.tab or "run")
  elseif cmd == "toasts" then
    local st = NumberGoUpDB.settings
    st.noToasts = not st.noToasts
    print(PREFIX .. "kill messages " .. (st.noToasts and "off" or "on") .. ".")
    if not st.noToasts then ns.ShowToast("Kill messages are on", "You'll see one like this after each player kill") end
  elseif cmd == "pvp" then
    ns.ShowTab("pvp")
  elseif cmd == "bg" or cmd == "battlegrounds" then
    ns.ShowTab("bg")
  elseif cmd == "perf" then
    ns.PrintPerf()
  elseif cmd == "dungeons" then
    ns.ShowTab("dungeons")
  elseif cmd == "economy" then
    ns.ShowTab("economy")
  elseif cmd == "friends" then
    state.friend = nil
    ns.ShowTab("friends")
  elseif cmd == "add" then
    local ok, why = ns.AddFriend(rest)
    print(PREFIX .. (ok and ("tracking " .. rest .. ". Their data shows up once they're online with the addon.") or why))
  elseif cmd == "remove" then
    local k = ns.FriendKey(rest)
    if k and ns.GetFriends()[k] then ns.RemoveFriend(k); print(PREFIX .. "stopped tracking " .. rest .. ".")
    else print(PREFIX .. "you're not tracking " .. rest .. ".") end
  elseif cmd == "sharing" then
    ns.SetSharing(not ns.SharingOn())
    print(PREFIX .. "sharing with friends is " .. (ns.SharingOn() and "on" or "off") .. ".")
  elseif cmd == "minimap" then
    local s = NumberGoUpDB.settings
    ns.SetMinimapShown(s.hideMinimap)
    print(PREFIX .. "minimap button " .. (s.hideMinimap and "hidden" or "shown") .. ".")
  elseif cmd == "settings" or cmd == "options" or cmd == "config" then
    ns.ShowTab("settings")
  elseif cmd == "help" then
    print(PREFIX .. "version " .. ns.VERSION .. ", commands:")
    print("  /ngu - open the window")
    print("  /ngu recap - summary of this run (/ngu recap last for the previous one)")
    print("  /ngu share - post this run to party/guild (add last, guild, party or say)")
    print("  /ngu name <text> - rename this run")
    print("  /ngu new - start a new run")
    print("  /ngu whatsnew - show the new-feature tips again")
    print("  /ngu merge - join this run with the previous one")
    print("  /ngu friends - friends tab; /ngu add <name>, /ngu remove <name>")
    print("  /ngu economy - where your gold came from and went")
    print("  /ngu dungeons - every dungeon run with time, XP, bosses and loot")
    print("  /ngu pvp - kills, deaths, rivals and K/D by class")
    print("  /ngu bg - battleground matches, win rate and records")
    print("  /ngu perf - which addons use the most CPU and memory right now")
    print("  /ngu toasts - turn the on-screen kill messages on/off")
    print("  /ngu settings - open the settings (or click the gear in the window)")
    print("  /ngu sharing - turn sharing your progress with friends on/off")
    print("  /ngu minimap - show/hide the minimap button")
  else
    ns.Toggle()
  end
end
