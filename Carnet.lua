local _, ns = ...
local L = ns.L

-- The carnet (2026-12-12): the run book's page in the Adventures window. On top, what it is, how it counts (sure: the
-- merchants' prices; probable: the auction's, an item already sold at the price it really fetched), how many dungeons
-- this hour and the tour's button. Then the places, the best per hour first (a line chosen fills the bottom): your
-- runs of that place, one removable each, and where its money comes from, on average. The window (Window.lua) lays
-- it in its own area when its tab is chosen; nothing here asks the game for a group.

local W = Wanderer
local U = W and W.Util
local Skin = W and W.Skin
local Safe, Clean = U and U.Safe, U and U.Clean

local HEAD_H = 44
local MAIN_ROWS, MAIN_ROW = 5, 34
local RUN_ROWS, RUN_ROW = 6, 24
local GAP = 12
local KINDS = { "skin", "herb", "ore", "fish" }
-- (the bars of the money's origin: gold for what is picked up, silver for the merchant's, blue for the auction's)
local BAR = { coins = { 0.88, 0.72, 0.38 }, quest = { 0.88, 0.72, 0.38 }, merchant = { 0.79, 0.8, 0.83 }, plus = { 0.56, 0.7, 0.88 },
	gather = { 0.56, 0.78, 0.49 }, repair = { 0.85, 0.47, 0.42 } }

local Carnet = {}
ns.Carnet = Carnet

local carnet, main, runsTable, runsPanel, partsPanel, empty, choices, tourButton, hourPanel
local selected -- the place chosen ("kind|place")
local list = {} -- the places, as drawn
local parts = {} -- the bars of the money's origin

-- Words -------------------------------------------------------------------------------------------------------------

local function Money(copper) return U.Coins(math.floor((tonumber(copper) or 0) + 0.5)) end

local function Duration(secs)
	local minutes = math.max(1, math.floor((tonumber(secs) or 0) / 60 + 0.5))
	if minutes < 60 then return L.DUR_MIN:format(minutes) end
	return L.DUR_HOUR:format(math.floor(minutes / 60), minutes % 60)
end
ns.Duration = Duration

-- The number of the day of a moment (days only differ by one: a calendar's count, no clock in it).
local function DayNumber(at)
	local d = date("*t", at)
	local year, month = d.year, d.month
	if month <= 2 then year, month = year - 1, month + 12 end
	return 365 * year + math.floor(year / 4) - math.floor(year / 100) + math.floor(year / 400) + math.floor((153 * (month - 3) + 2) / 5) + d.day
end

local function ShortDate(at)
	local d = date("*t", at)
	local short = rawget(_G, "FormatShortDate")
	local text = short and Clean(Safe(short, d.day, d.month))
	return type(text) == "string" and text or ("%d/%d"):format(d.day, d.month)
end
ns.ShortDate = ShortDate

local function When(run)
	local now = GetServerTime and GetServerTime() or time()
	local at = tonumber(run.start) or now
	local days = DayNumber(now) - DayNumber(at)
	if days <= 0 then return L.TODAY end
	if days == 1 then return L.YESTERDAY end
	return ShortDate(at)
end

local function PlaceName(row)
	if row.kind == "tour" then return L.TOUR_NAME:format(tostring(row.place)) end
	return tostring(row.place)
end
ns.PlaceName = PlaceName

-- The levels of a dungeon, as the game's list gives them ("44 to 54"), else nothing.
local bands -- map -> its levels, read once for each drawing
local function Band(row)
	if row.kind ~= "dungeon" or not row.mapID or not ns.Activities then return nil end
	if not bands then
		bands = {}
		for _, activity in ipairs(ns.Activities(ns.CATEGORIES.dungeons)) do
			if activity.map and activity.low > 0 and activity.high > activity.low and not bands[activity.map] then
				bands[activity.map] = L.LEVELS_TO:format(activity.low, activity.high)
			end
		end
	end
	return bands[row.mapID]
end

-- Under a place's name: its usual group, its levels (a tour: what it gathers).
local function Detail(row)
	local bits = {}
	if row.kind == "tour" then
		local kinds = {}
		for _, kind in ipairs(KINDS) do
			if (row.kinds[kind] or 0) > 0 then kinds[#kinds + 1] = L["KIND_" .. kind] end
		end
		if kinds[1] then bits[#bits + 1] = table.concat(kinds, " / ") end
	end
	bits[#bits + 1] = row.size > 1 and L.GROUP_OF:format(row.size) or L.ALONE
	bits[#bits + 1] = Band(row)
	return table.concat(bits, " · ")
end

-- Names of what was gathered, joined with the language's "and" ("Skins and herbs"; many: "Gathering").
local function GatherName(kinds)
	local names = {}
	for _, kind in ipairs(KINDS) do
		if (kinds[kind] or 0) > 0 then names[#names + 1] = L["GATHER_" .. kind] end
	end
	if #names == 0 then return nil end
	if #names == 1 then return names[1] end
	if #names == 2 then return names[1] .. L.LIST_AND .. names[2] end
	return L.PART_GATHER_ALL
end

local function Chosen()
	for _, row in ipairs(list) do
		if row.key == selected then return row end
	end
	return list[1]
end

-- Pieces ------------------------------------------------------------------------------------------------------------

-- A bar of the money's origin: its words, its length, its amount.
local function PartRow(parent, index)
	local row = CreateFrame("Frame", nil, parent)
	row:SetHeight(22)
	row.label = Skin.Text(row, "GameTooltipText", "soft")
	row.label:SetPoint("LEFT", row, "LEFT", 0, 0)
	row.label:SetWidth(150)
	row.label:SetJustifyH("LEFT")
	if row.label.SetWordWrap then row.label:SetWordWrap(false) end
	row.amount = Skin.Text(row, "GameTooltipText", "soft")
	row.amount:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	row.amount:SetWidth(130)
	row.amount:SetJustifyH("RIGHT")
	row.track = row:CreateTexture(nil, "BACKGROUND")
	row.track:SetColorTexture(1, 1, 1, 0.07)
	row.track:SetHeight(8)
	row.track:SetPoint("LEFT", row.label, "RIGHT", 8, 0)
	row.track:SetPoint("RIGHT", row.amount, "LEFT", -8, 0)
	row.fill = row:CreateTexture(nil, "ARTWORK")
	row.fill:SetHeight(8)
	row.fill:SetPoint("LEFT", row.track, "LEFT", 0, 0)
	row:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, -(44 + (index - 1) * 26))
	row:SetPoint("RIGHT", parent, "RIGHT", -14, 0)
	return row
end

local function Heading(parent, text)
	local title = Skin.Text(parent, "GameTooltipHeaderText", "gold")
	title:SetPoint("TOPLEFT", parent, "TOPLEFT", 14, -12)
	title:SetPoint("RIGHT", parent, "RIGHT", -14, 0)
	title:SetJustifyH("LEFT")
	if title.SetWordWrap then title:SetWordWrap(false) end
	title:SetText(text or "")
	return title
end

local function Remove(run, row)
	Skin.Ask(L.REMOVE_ASK:format(When(run), PlaceName(row)), function()
		ns.BookRemove(run)
	end)
end

-- The page ----------------------------------------------------------------------------------------------------------

-- Made once, in the window's own area (under its rule): width and height are that area's.
function Carnet.Build(window, anchor, width, height)
	carnet = CreateFrame("Frame", nil, window)
	carnet:SetSize(width, height)
	carnet:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
	carnet:Hide()
	-- The heading: what it is, on the left; the way of counting, the hour and the tour, on the right.
	carnet.title = Skin.Text(carnet, "GameTooltipHeaderText", "text")
	carnet.title:SetPoint("TOPLEFT", carnet, "TOPLEFT", 0, 0)
	carnet.title:SetText(L.CARNET_TITLE)
	carnet.sub = Skin.Text(carnet, "GameTooltipText", "muted")
	carnet.sub:SetPoint("TOPLEFT", carnet.title, "BOTTOMLEFT", 0, -4)
	carnet.sub:SetText(L.CARNET_SUB)
	tourButton = Skin.SmallButton(carnet, L.TOUR_START, function() ns.BookTour() end, L.TOUR_DESC, 26)
	tourButton:SetPoint("TOPRIGHT", carnet, "TOPRIGHT", 0, 0)
	hourPanel = Skin.Panel(carnet)
	hourPanel:SetHeight(26)
	hourPanel.text = Skin.Text(hourPanel, "GameTooltipText", "good")
	hourPanel.text:SetPoint("CENTER")
	hourPanel:SetPoint("RIGHT", tourButton, "LEFT", -10, 0)
	choices = Skin.Choices(carnet, { { "sure", L.BOOK_SURE }, { "probable", L.BOOK_PROBABLE } }, function(key)
		ns.BookMode(key)
		Carnet.Draw()
	end, 26)
	choices:SetPoint("RIGHT", hourPanel, "LEFT", -10, 0)
	-- The places.
	main = Skin.Table(carnet, {
		width = width, rows = MAIN_ROWS, rowHeight = MAIN_ROW, icon = false, nameTitle = L.COL_PLACE,
		columns = {
			{ key = "runs", title = L.COL_RUNS, width = 50 }, { key = "avg", title = L.COL_AVG, width = 90 },
			{ key = "run", title = L.COL_PER_RUN, width = 150 }, { key = "hour", title = L.COL_PER_HOUR, width = 150 },
			{ key = "gather", title = L.COL_GATHER, width = 150 },
		},
		onClick = function(entry)
			selected = entry.key
			Carnet.Draw()
		end,
		onDraw = function() Carnet.Draw() end,
	})
	main:SetPoint("TOPLEFT", carnet, "TOPLEFT", 0, -HEAD_H)
	-- Under them: the runs of the place chosen, and where its money comes from.
	local top = HEAD_H + 18 + MAIN_ROWS * MAIN_ROW + GAP
	local leftW = math.floor((width - GAP) * 0.53)
	local panelH = height - top
	runsPanel = Skin.Panel(carnet)
	runsPanel:SetSize(leftW, panelH)
	runsPanel:SetPoint("TOPLEFT", carnet, "TOPLEFT", 0, -top)
	runsPanel.title = Heading(runsPanel)
	runsTable = Skin.Table(runsPanel, {
		width = leftW - 28, rows = RUN_ROWS, rowHeight = RUN_ROW, icon = false, nameTitle = L.COL_WHEN, action = 28,
		columns = {
			{ key = "group", title = L.COL_GROUP, width = 84, justify = "LEFT" }, { key = "time", title = L.COL_TIME, width = 64 },
			{ key = "gain", title = L.COL_GAIN, width = 120 },
		},
		onClick = function() end,
		onDraw = function() Carnet.Draw() end,
	})
	runsTable:SetPoint("TOPLEFT", runsPanel, "TOPLEFT", 14, -36)
	for _, row in ipairs(runsTable.rows) do
		if row.action then Skin.Tooltip(row.action, L.REMOVE_RUN) end
	end
	runsPanel.note = Skin.Text(runsPanel, "GameTooltipTextSmall", "warn")
	runsPanel.note:SetPoint("BOTTOMLEFT", runsPanel, "BOTTOMLEFT", 14, 12)
	runsPanel.note:SetPoint("RIGHT", runsPanel, "RIGHT", -14, 0)
	runsPanel.note:SetJustifyH("LEFT")
	partsPanel = Skin.Panel(carnet)
	partsPanel:SetSize(width - leftW - GAP, panelH)
	partsPanel:SetPoint("TOPRIGHT", carnet, "TOPRIGHT", 0, -top)
	partsPanel.title = Heading(partsPanel, L.MONEY_WHERE)
	for index = 1, 6 do parts[index] = PartRow(partsPanel, index) end
	partsPanel.rule = Skin.Rule(partsPanel, false, 0.2)
	partsPanel.rule:SetPoint("BOTTOMLEFT", partsPanel, "BOTTOMLEFT", 14, 96)
	partsPanel.rule:SetPoint("RIGHT", partsPanel, "RIGHT", -14, 0)
	partsPanel.total = Skin.Text(partsPanel, "GameTooltipHeaderText", "gold")
	partsPanel.total:SetPoint("TOPLEFT", partsPanel.rule, "BOTTOMLEFT", 0, -8)
	partsPanel.total:SetText(L.COL_PER_RUN)
	partsPanel.totalValue = Skin.Text(partsPanel, "GameTooltipText", "gold")
	partsPanel.totalValue:SetPoint("TOPRIGHT", partsPanel.rule, "BOTTOMRIGHT", 0, -8)
	partsPanel.note = Skin.Text(partsPanel, "GameTooltipTextSmall", "muted")
	partsPanel.note:SetPoint("BOTTOMLEFT", partsPanel, "BOTTOMLEFT", 14, 12)
	partsPanel.note:SetPoint("RIGHT", partsPanel, "RIGHT", -14, 0)
	partsPanel.note:SetJustifyH("LEFT")
	partsPanel.note:SetJustifyV("BOTTOM")
	-- A book still empty (or off): what to do.
	empty = Skin.Text(carnet, "GameTooltipText", "soft")
	empty:SetPoint("TOP", carnet, "TOP", 0, -140)
	empty:SetWidth(math.min(width - 80, 620))
	empty:SetJustifyH("CENTER")
	return carnet
end

local function DrawHeader(on)
	local mode = ns.BookMode()
	choices:Select(mode)
	tourButton:SetLabel(ns.BookTourOpen() and L.TOUR_STOP or L.TOUR_START)
	tourButton:SetEnabled(on)
	local count = ns.EntriesThisHour()
	hourPanel.text:SetText(Skin.Colorize(L.HOUR_ENTRIES:format(count), count >= 5 and "bad" or count == 4 and "warn" or "good"))
	hourPanel:SetWidth(U.Measure(hourPanel.text, "GetStringWidth", 60) + 24)
end

local function DrawMain(mode, current)
	main:Clamp(#list)
	for index, frame in ipairs(main.rows) do
		local row = list[main.offset + index]
		if not row then
			frame:Fill(nil)
		else
			local rank = main.offset + index
			local name = Skin.Colorize(rank .. "  ", rank == 1 and "gold" or "muted") .. PlaceName(row)
			if row.runs == 1 then name = name .. Skin.Colorize("   " .. L.ONE_RUN, "warn") end
			local gather = row.parts[mode].gather
			local hour = Money(row.perHour[mode])
			frame:Fill({ key = row.key, name = name, color = { Skin.RGB("text") } }, row == current, {
				runs = tostring(row.runs), avg = Duration(row.avg), run = Money(row.perRun[mode]),
				hour = rank == 1 and Skin.Colorize(hour, "gold") or hour,
				gather = gather > 0 and Money(gather) or Skin.Colorize(L.NOTHING, "muted"),
			}, Detail(row), "grey")
		end
	end
end

local function DrawRuns(mode, current)
	runsPanel.title:SetText(L.RUNS_OF:format(PlaceName(current)))
	local runs = ns.BookRuns(ns.BookMe(), current.key)
	local out = {}
	for _, one in ipairs(current.outs or {}) do out[one.run] = true end
	runsTable:Clamp(#runs)
	for index, frame in ipairs(runsTable.rows) do
		local run = runs[runsTable.offset + index]
		if not run then
			frame:Fill(nil)
		else
			local special = out[run]
			local gain = Money(ns.RunValues(run)[mode])
			frame:Fill({ key = tostring(run.start), name = When(run), color = special and { Skin.RGB("warn") } or { Skin.RGB("text") } }, false, {
				group = L.RUN_GROUP:format(tonumber(run.size) or 1, tonumber(run.level) or 0), time = Duration(ns.RunSecs(run)),
				gain = special and Skin.Colorize(gain, "warn") or gain,
			}, nil, nil, "×", function() Remove(run, current) end)
		end
	end
	-- The exceptional runs, left out of the means: said, with what they would make.
	local notes = {}
	for _, one in ipairs(current.outs or {}) do
		local key = one.value.topKey
		local name = key and Clean(Safe(C_Item and C_Item.GetItemInfo or GetItemInfo, tonumber(tostring(key):match("^%d+")) or key))
		notes[#notes + 1] = L.OUTLIER_NOTE:format(ShortDate(tonumber(one.run.start) or 0),
			type(name) == "string" and name or L.ITEM_UNKNOWN, Money(one.value.top), Money(current.all.perHour[mode]))
	end
	runsPanel.note:SetText(table.concat(notes, "\n"))
end

local function DrawParts(mode, current)
	local means = current.parts[mode]
	local shown = {
		{ "coins", L.PART_COINS, means.coins }, { "quest", L.PART_QUEST, means.quest }, { "merchant", L.PART_MERCHANT, means.merchant },
	}
	if mode == "probable" then shown[#shown + 1] = { "plus", L.PART_PLUS, means.plus } end
	local gatherName = GatherName(current.kinds)
	if gatherName or means.gather > 0 then shown[#shown + 1] = { "gather", gatherName or L.PART_GATHER_ALL, means.gather } end
	if means.repair > 0 then shown[#shown + 1] = { "repair", L.PART_REPAIR, means.repair } end
	local most = 1
	for _, part in ipairs(shown) do most = math.max(most, part[3]) end
	for index, row in ipairs(parts) do
		local part = shown[index]
		row:SetShown(part ~= nil)
		if part then
			local bad = part[1] == "repair"
			row.label:SetText(bad and Skin.Colorize(part[2], "bad") or part[2])
			row.amount:SetText(bad and Skin.Colorize("-" .. Money(part[3]), "bad") or Money(part[3]))
			local c = BAR[part[1]]
			-- (gathered and repairs in the family's good and bad for the colour vision that needs them)
			if W.ColorMode and W.ColorMode() ~= "normal" and (part[1] == "gather" or part[1] == "repair") then
				c = Skin.COLORS[part[1] == "gather" and "good" or "bad"]
			end
			row.fill:SetColorTexture(c[1], c[2], c[3], 1)
			local room = row.track:GetWidth()
			row.fill:SetWidth(math.max(1, (room and room > 0 and room or 100) * math.min(1, part[3] / most)))
			row.fill:SetShown(part[3] > 0)
		end
	end
	partsPanel.totalValue:SetText(Money(current.perRun[mode]))
	partsPanel.note:SetText(mode == "probable" and L.NOTE_PROBABLE or L.NOTE_SURE)
end

function Carnet.Draw()
	if not carnet then return end
	bands = nil
	local on = ns.BookOn()
	DrawHeader(on)
	list = on and ns.BookSummary(ns.BookMe()) or {}
	local mode = ns.BookMode()
	table.sort(list, function(a, b)
		if a.perHour[mode] ~= b.perHour[mode] then return a.perHour[mode] > b.perHour[mode] end
		return tostring(a.place) < tostring(b.place)
	end)
	local current = Chosen()
	selected = current and current.key or nil
	main:SetShown(current ~= nil)
	runsPanel:SetShown(current ~= nil)
	partsPanel:SetShown(current ~= nil)
	empty:SetShown(current == nil)
	if not current then
		empty:SetText(on and L.CARNET_EMPTY or L.BOOK_OFF)
		return
	end
	DrawMain(mode, current)
	DrawRuns(mode, current)
	DrawParts(mode, current)
end

-- Something counted changed while the page is looked at.
function Carnet.Refresh()
	if carnet and carnet:IsVisible() then Carnet.Draw() end
end

function Carnet.SetShown(shown)
	if carnet then carnet:SetShown(shown) end
end

-- A place chosen from outside (the end card's "See the book").
function Carnet.Choose(kind, place)
	selected = tostring(kind) .. "|" .. tostring(place)
	Carnet.Draw()
end

-- (tests)
function Carnet.Frames() return { carnet = carnet, main = main, runs = runsTable, parts = parts, hour = hourPanel, tour = tourButton, empty = empty,
	choices = choices, runsPanel = runsPanel, partsPanel = partsPanel } end
function Carnet.Selected() return selected end
function Carnet.List() return list end
