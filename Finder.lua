local ADDON, ns = ...
local L = ns.L

-- The game's group finder, read for Wanderer Adventures' window. Nothing here is written in the game: the places, their
-- levels and the listings all come from C_LFGList. A search is only ever asked by the player's click (Refresh), never
-- by a timer, and never twice within GAP seconds (the game's own searches counted too). The results are read when the
-- game sends them (whoever asked) and kept per category, grouped by place: groups and players alone. Values the game
-- hides (secret, in some places and fights) are never compared: such a list is said hidden, nothing guessed.

local W = Wanderer
local U = W and W.Util
local Safe, Clean = U and U.Safe, U and U.Clean

-- The game's categories (its own numbers: dungeons, raids, quests and zones).
ns.CATEGORIES = { dungeons = 2, raids = 114, quests = 116 }
ns.GAP = 5 -- seconds between two searches
ns.SOON = 5 -- levels ahead: "soon"
ns.ROLES = { "TANK", "HEALER", "DAMAGER" }
local STUCK = 15 -- seconds without an answer: the search let go
local INVITE_TIME = 60 -- seconds an invitation stands: then it can be sent again
local REFUSAL_WINDOW = 2 -- seconds after one of our calls: a refusal heard then is ours

local function Has(name) return C_LFGList ~= nil and type(C_LFGList[name]) == "function" end
ns.Has = Has

-- This character's own choices (role, languages, the folded list): the saved table is per character.
function ns.DB()
	if type(WandererAdventuresDB) ~= "table" then WandererAdventuresDB = {} end
	return WandererAdventuresDB
end

function ns.Settings() return W and W.Settings and W.Settings("adventures") or nil end
function ns.On()
	local settings = ns.Settings()
	return settings ~= nil and settings.enabled and true or false
end

function ns.Level() return tonumber(Clean(Safe(UnitLevel, "player"))) or 1 end

-- Places (the game's activities) --------------------------------------------------------------------------------

local activities = {} -- id -> { id, name, low, high, category, order, size, map }
function ns.Activity(id)
	if activities[id] then return activities[id] end
	local info = Has("GetActivityInfoTable") and Safe(C_LFGList.GetActivityInfoTable, id)
	if type(info) ~= "table" or U.IsSecret(info) then return nil end
	-- (the short name first, as the game's own list says it)
	local name = Clean(info.shortName) or Clean(info.fullName)
	if type(name) ~= "string" then return nil end
	local low = tonumber(Clean(info.minLevelSuggestion)) or 0
	if low <= 0 then low = tonumber(Clean(info.minLevel)) or 0 end
	local made = { id = id, name = name, low = low, high = tonumber(Clean(info.maxLevelSuggestion)) or 0,
		category = tonumber(Clean(info.categoryID)), order = tonumber(Clean(info.orderIndex)) or 0,
		size = tonumber(Clean(info.maxNumPlayers)) or 0, map = tonumber(Clean(info.mapID)) }
	activities[id] = made
	return made
end

-- A category's places, by their levels (all of them: the game's list filtered by level is the window's own business).
function ns.Activities(category)
	local ids = Has("GetAvailableActivities") and Safe(C_LFGList.GetAvailableActivities, category)
	local list = {}
	if type(ids) == "table" and not U.IsSecret(ids) then
		for _, id in ipairs(ids) do
			id = Clean(id)
			local activity = type(id) == "number" and ns.Activity(id)
			if activity then list[#list + 1] = activity end
		end
	end
	table.sort(list, function(a, b)
		if a.low ~= b.low then return a.low < b.low end
		if a.order ~= b.order then return a.order < b.order end
		if a.name ~= b.name then return a.name < b.name end
		return a.id < b.id
	end)
	return list
end

-- Where a place stands for you: "here" (your level is in its range), "soon" (a few levels ahead), "other".
function ns.Where(activity, level)
	level = level or ns.Level()
	if activity.low <= level and (activity.high <= 0 or level <= activity.high) then return "here" end
	if activity.low > level and activity.low <= level + ns.SOON then return "soon" end
	return "other"
end

-- "13-18", "60", "40+" (its levels as the game gives them; "?" when it gives none).
function ns.Levels(activity)
	if activity.low <= 0 and activity.high <= 0 then return "?" end
	if activity.high <= 0 then return activity.low .. "+" end
	if activity.high == activity.low then return tostring(activity.low) end
	return activity.low .. "-" .. activity.high
end

-- Your role -------------------------------------------------------------------------------------------------------
-- Yours once chosen here (this character); before: the one role ticked in the game's own group finder, else what you
-- play as told to Wanderer (a branch that tanks or heals), else your class's usual one.

local BRANCH_ROLE = { WARRIOR = { [3] = "TANK" }, PALADIN = { [1] = "HEALER", [2] = "TANK" }, PRIEST = { [1] = "HEALER", [2] = "HEALER" },
	SHAMAN = { [3] = "HEALER" }, DRUID = { [3] = "HEALER" } }
local CLASS_ROLE = { PRIEST = "HEALER" }
local GAME_ROLES = { tank = "TANK", healer = "HEALER", dps = "DAMAGER" }

function ns.GuessRole()
	local roles = C_LFGListRoles and Safe(C_LFGListRoles.GetRoles)
	if type(roles) == "table" and not U.IsSecret(roles) then
		local one, count = nil, 0
		for key, role in pairs(GAME_ROLES) do
			if Clean(roles[key]) == true then one, count = role, count + 1 end
		end
		if count == 1 then return one end
	end
	local _, class = Safe(UnitClass, "player")
	class = Clean(class)
	local choice = W and W.PlayChoice and Safe(W.PlayChoice)
	if type(choice) == "string" then
		local branch, scale = choice:match("^(%d+):?(%a*)$")
		if class == "DRUID" and scale and scale:upper() == "BEAR" then return "TANK" end
		local role = class and BRANCH_ROLE[class] and BRANCH_ROLE[class][tonumber(branch)]
		if role then return role end
		if branch then return "DAMAGER" end
	end
	return class and CLASS_ROLE[class] or "DAMAGER"
end

function ns.Role(set)
	local db = ns.DB()
	if set then db.role = set end
	for _, role in ipairs(ns.ROLES) do
		if db.role == role then return role end
	end
	return ns.GuessRole()
end

-- Languages -------------------------------------------------------------------------------------------------------
-- The same choice as Wanderer's button in the game's window, shared with it: the game's (nothing said to the
-- search), every language the game offers, or your selection (for this character). Nothing is translated.

function ns.AvailableLanguages()
	local list = Has("GetAvailableLanguageSearchFilter") and Safe(C_LFGList.GetAvailableLanguageSearchFilter)
	local codes = {}
	if type(list) ~= "table" or U.IsSecret(list) then return codes end
	for _, code in ipairs(list) do
		code = Clean(code)
		if type(code) == "string" then codes[#codes + 1] = code end
	end
	return codes
end

-- (one choice with Wanderer's button in the game's window, kept by Wanderer: this window's own, from before,
-- given to it once when Wanderer's was still the game's)
local function Shared()
	if not (W and W.LanguageChoice and W.LanguageSet and W.LanguagesChanged) then return nil end
	local choice, db = W.LanguageChoice(), ns.DB()
	local own = db.languages
	if type(own) == "table" then
		if choice.mode == "game" and (own.mode == "all" or own.mode == "mine") then
			choice.mode = own.mode
			for code, on in pairs(type(own.chosen) == "table" and own.chosen or {}) do choice.chosen[code] = on end
		end
		db.languages = nil
		W.LanguagesChanged()
	end
	return choice
end

function ns.LanguageChoice()
	local shared = Shared()
	if shared then return shared end
	local db = ns.DB()
	local choice = type(db.languages) == "table" and db.languages or {}
	choice.mode = (choice.mode == "all" or choice.mode == "mine") and choice.mode or "game"
	choice.chosen = type(choice.chosen) == "table" and choice.chosen or {}
	db.languages = choice
	return choice
end

-- The choice written: Wanderer's button and the game's filter follow it.
function ns.LanguagesChanged()
	if Shared() then W.LanguagesChanged() end
end

-- The set the search asks for ({ frFR = true... }) and how many; nil: the game's own.
function ns.LanguageSet()
	if Shared() then return W.LanguageSet() end
	local choice = ns.LanguageChoice()
	if choice.mode == "game" then return nil end
	local set, count = {}, 0
	for _, code in ipairs(ns.AvailableLanguages()) do
		if choice.mode == "all" or choice.chosen[code] then set[code], count = true, count + 1 end
	end
	if count == 0 then return nil end
	return set, count
end

function ns.LanguageName(code)
	local name = code and rawget(_G, "LFG_LIST_LANGUAGE_" .. code:upper())
	return type(name) == "string" and name or code
end

-- A listing's language: the only one searched, else the alphabet of its words (Cyrillic, Hangul); nil: not known.
function ns.LanguageOf(entry, searched)
	if searched then
		local only, count = nil, 0
		for code in pairs(searched) do only, count = code, count + 1 end
		if count == 1 then return only end
	end
	local words = (entry.comment or "") .. " " .. (entry.leader or "")
	if words:find("[\208\209][\128-\191]") then return "ruRU" end
	if words:find("[\234-\237][\128-\191][\128-\191]") then return "koKR" end
	return nil
end

-- Searching ---------------------------------------------------------------------------------------------------------

local lastSearch, calledAt = -math.huge, -math.huge
local searching, searchedAt, ours, oursLanguages = false, nil, nil, nil
local asked -- the last search's category and places (anyone's: ours or the game's window's)
ns.snapshots = {} -- category -> { at, byActivity = { [id] = { groups = {}, solos = {} } }, languages }
ns.hidden = false -- the last results hidden by the game (secret)
ns.refused = false -- the game refused one of our actions this session

-- (the game hides its group finder's values while messaging is locked: in some fights and places)
local function Locked()
	return C_ChatInfo ~= nil and type(C_ChatInfo.InChatMessagingLockdown) == "function"
		and Clean(Safe(C_ChatInfo.InChatMessagingLockdown)) == true or false
end

function ns.Wait() return math.max(0, math.ceil(ns.GAP - (GetTime() - lastSearch))) end
function ns.Searching()
	if searching and GetTime() - (searchedAt or 0) > STUCK then
		searching, ns.failed = false, true
		if ns.Changed then ns.Changed() end
	end
	return searching
end

-- Whether a search can be asked now; else the reason's text key (and the seconds to wait).
function ns.CanSearch(category)
	if not Has("Search") then return false, "CANT_SEARCH" end
	if InCombatLockdown() then return false, "AFTER_FIGHT" end
	if Locked() then return false, "HIDDEN_HERE" end
	if ns.Searching() then return false, "SEARCHING" end
	if category and #ns.Activities(category) == 0 then return false, "NO_PLACES" end
	local wait = ns.Wait()
	if wait > 0 then return false, "WAIT", wait end
	return true
end

-- One search of a category, all its places, in the chosen languages (the player's click only).
function ns.Search(category)
	if not ns.CanSearch(category) then return false end
	local ids = {}
	for _, activity in ipairs(ns.Activities(category)) do ids[#ids + 1] = activity.id end
	local languages = ns.LanguageSet()
	ours, oursLanguages, searching, searchedAt = category, languages, true, GetTime()
	lastSearch, calledAt = GetTime(), GetTime()
	ns.failed = false
	local ok = pcall(C_LFGList.Search, category, 0, 0, languages, false, nil, ids)
	if not ok then
		searching, ours = false, nil
		return false
	end
	-- (refused or failed within the call itself: already said)
	if not searching then return false end
	if ns.Changed then ns.Changed() end
	return true
end

local function Count(entry, list) list[#list + 1] = entry end

-- One listing, read: nil when it is gone, delisted, or hidden.
function ns.ReadResult(id)
	local info = Has("GetSearchResultInfo") and Safe(C_LFGList.GetSearchResultInfo, id)
	if type(info) ~= "table" or U.IsSecret(info) or Clean(info.isDelisted) == true then return nil end
	-- (hidden by the game: not known, never guessed)
	local members = tonumber(Clean(info.numMembers))
	local entry = { id = id, members = members, solo = members ~= nil and members <= 1, self = Clean(info.hasSelf) == true,
		leader = Clean(info.leaderName), age = tonumber(Clean(info.age)), activities = {} }
	if type(entry.leader) ~= "string" then entry.leader = nil end
	-- (a comment the game hid as rude stays hidden)
	local comment = Clean(info.censored) ~= true and Clean(info.comment) or nil
	entry.comment = type(comment) == "string" and comment or nil
	local ids = Clean(info.activityIDs)
	for _, activity in ipairs(type(ids) == "table" and ids or {}) do
		activity = Clean(activity)
		if type(activity) == "number" then Count(activity, entry.activities) end
	end
	-- Who: the player alone, or the group's leader (level, class; the roles a player alone offers).
	local who
	if entry.solo then who = Has("GetSearchResultPlayerInfo") and Safe(C_LFGList.GetSearchResultPlayerInfo, id, 1)
	else who = Has("GetSearchResultLeaderInfo") and Safe(C_LFGList.GetSearchResultLeaderInfo, id) end
	if type(who) == "table" and not U.IsSecret(who) then
		entry.level = tonumber(Clean(who.level))
		entry.class = Clean(who.classFilename)
		entry.leader = entry.leader or (type(Clean(who.name)) == "string" and Clean(who.name) or nil)
		local roles = Clean(who.lfgRoles)
		if type(roles) == "table" then
			entry.offers = {}
			for key, role in pairs(GAME_ROLES) do entry.offers[role] = Clean(roles[key]) == true end
		end
	end
	-- The places of a group: taken and free per role, and the members whose role is not said.
	local counts = Has("GetSearchResultMemberCounts") and Safe(C_LFGList.GetSearchResultMemberCounts, id)
	if type(counts) == "table" and not U.IsSecret(counts) then
		entry.taken, entry.free = {}, {}
		for _, role in ipairs(ns.ROLES) do
			entry.taken[role] = tonumber(Clean(counts[role])) or 0
			entry.free[role] = tonumber(Clean(counts[role .. "_REMAINING"]))
		end
		entry.unknown = tonumber(Clean(counts.NOROLE)) or 0
	end
	-- A small group's members, each with the role taken, the class, the name and who leads (as the game's own list
	-- says them: their places drawn as their class, the leader crowned).
	if not entry.solo and members and members <= 5 and Has("GetSearchResultPlayerInfo") then
		entry.roster = {}
		for index = 1, members do
			local member = Safe(C_LFGList.GetSearchResultPlayerInfo, id, index)
			if type(member) == "table" and not U.IsSecret(member) then
				local role, class, name = Clean(member.assignedRole), Clean(member.classFilename), Clean(member.name)
				entry.roster[#entry.roster + 1] = { role = type(role) == "string" and role or nil, class = type(class) == "string" and class or nil,
					name = type(name) == "string" and name or nil, leader = Clean(member.isLeader) == true }
			end
		end
	end
	-- The bosses this group has already defeated there (the game's own words, its group window's tooltip).
	if not entry.solo and Has("GetSearchResultEncounterInfo") then
		local down = Safe(C_LFGList.GetSearchResultEncounterInfo, id)
		if type(down) == "table" and not U.IsSecret(down) then
			for _, boss in ipairs(down) do
				boss = Clean(boss)
				if type(boss) == "string" and boss ~= "" then
					entry.down = entry.down or {}
					entry.down[#entry.down + 1] = boss
				end
			end
		end
	end
	return entry
end

-- The game's results now; nil and true when it hides them.
local function ReadAll()
	local read = (Has("GetFilteredSearchResults") and C_LFGList.GetFilteredSearchResults)
		or (Has("GetSearchResults") and C_LFGList.GetSearchResults)
	if not read then return nil end
	local ok, total, ids = pcall(read)
	if not ok or U.IsSecret(total) or U.IsSecret(ids) or type(ids) ~= "table" then return nil, true end
	local list = {}
	for _, id in ipairs(ids) do
		if U.IsSecret(id) then return nil, true end
		local entry = ns.ReadResult(id)
		if entry then list[#list + 1] = entry end
	end
	return list
end

local function Bucket(snapshot, id)
	snapshot.byActivity[id] = snapshot.byActivity[id] or { groups = {}, solos = {} }
	return snapshot.byActivity[id]
end

-- The places a search left out (the game's window searching one dungeon): nil when it asked the whole category.
local function Partial(search)
	if not (search and search.ids) then return nil end
	for _, activity in ipairs(ns.Activities(search.category)) do
		if not search.ids[activity.id] then return search.ids end
	end
end

-- The results arrived (our search or the game's): kept for each category they speak of (the searched one always,
-- even empty). A search of some places only replaces those: the others stay, with their own age.
function ns.Received()
	local list, hidden = ReadAll()
	local mine = ours
	searching, ours, ns.failed = false, nil, false
	ns.hidden = hidden and true or false
	if not list then
		if ns.Changed then ns.Changed() end
		return
	end
	local made = {}
	local function Snapshot(category)
		if not made[category] then
			made[category] = { at = GetTime(), byActivity = {}, languages = category == mine and oursLanguages or nil }
		end
		return made[category]
	end
	local about = asked and asked.category or mine
	local partial = Partial(asked)
	if about then Snapshot(about) end
	for _, entry in ipairs(list) do
		-- (your own listing: said at the foot, never among the others)
		if not entry.self then
			for _, id in ipairs(entry.activities) do
				local activity = ns.Activity(id)
				if activity and activity.category and not (partial and activity.category == about and not partial[id]) then
					local snapshot = Snapshot(activity.category)
					entry.language = ns.LanguageOf(entry, snapshot.languages)
					local bucket = Bucket(snapshot, id)
					Count(entry, entry.solo and bucket.solos or bucket.groups)
				end
			end
		end
	end
	if partial then
		local snapshot, old = made[about], ns.snapshots[about]
		snapshot.at = old and old.at
		for id in pairs(partial) do Bucket(snapshot, id).at = GetTime() end
		for id, bucket in pairs(old and old.byActivity or {}) do
			if not partial[id] then
				bucket.at = bucket.at or old.at
				snapshot.byActivity[id] = bucket
			end
		end
	end
	for category, snapshot in pairs(made) do ns.snapshots[category] = snapshot end
	if ns.Changed then ns.Changed() end
end

-- One listing changed (a member came, it was delisted): read again where it stands.
function ns.Updated(id)
	if U.IsSecret(id) or type(id) ~= "number" then return end
	local fresh
	local found = false
	for _, snapshot in pairs(ns.snapshots) do
		for _, bucket in pairs(snapshot.byActivity) do
			for _, list in ipairs({ bucket.groups, bucket.solos }) do
				for index = #list, 1, -1 do
					if list[index].id == id then
						found = true
						fresh = fresh or ns.ReadResult(id) or false
						if not fresh then
							table.remove(list, index)
						else
							fresh.language = list[index].language
							if fresh.members == nil then fresh.solo = list[index].solo end
							if fresh.solo == list[index].solo then
								list[index] = fresh
							else
								-- (a player alone become a group, or the reverse: the other list)
								table.remove(list, index)
								Count(fresh, fresh.solo and bucket.solos or bucket.groups)
							end
						end
					end
				end
			end
		end
	end
	if found and ns.Changed then ns.Changed() end
end

function ns.Snapshot(category) return ns.snapshots[category] end

-- "just now", "2 min ago" for a place of a category's results (nil: not searched yet).
function ns.Age(snapshot, id)
	local bucket = snapshot and id and snapshot.byActivity[id]
	local at = bucket and bucket.at or snapshot and snapshot.at
	if not at then return nil end
	local seconds = math.max(0, GetTime() - at)
	if seconds < 60 then return L.AGE_NOW end
	if seconds < 3600 then return L.AGE_MINUTES:format(math.floor(seconds / 60)) end
	return L.AGE_HOURS:format(math.floor(seconds / 3600))
end

-- Your own listing: its places (names, and ids: activity id -> true), its comment; nil when you have none.
function ns.MyListing()
	if not (Has("HasActiveEntryInfo") and Clean(Safe(C_LFGList.HasActiveEntryInfo)) == true) then return nil end
	local info = Has("GetActiveEntryInfo") and Safe(C_LFGList.GetActiveEntryInfo)
	-- (unreadable: it exists but its places are not known, never updated from an empty list, that would wipe them)
	if type(info) ~= "table" or U.IsSecret(info) then return { names = {}, ids = {}, unreadable = true } end
	local names, known = {}, {}
	local ids = Clean(info.activityIDs)
	for _, id in ipairs(type(ids) == "table" and ids or {}) do
		id = Clean(id)
		if type(id) == "number" then
			known[id] = true -- (every place stays in the list sent back, known to Wanderer or not)
			local activity = ns.Activity(id)
			if activity then names[#names + 1] = activity.name end
		end
	end
	local comment = Clean(info.comment)
	local voice = Clean(info.voiceMode)
	return { names = names, ids = known, newPlayerFriendly = Clean(info.newPlayerFriendly) == true,
		voiceMode = type(voice) == "number" and voice or nil, comment = type(comment) == "string" and comment or nil }
end

-- Posting ---------------------------------------------------------------------------------------------------------
-- Your listing, posted from Wanderer's window, only on your click (the game wants one: never done by itself), as the
-- game's own form posts it: the place, and alone, your role told to the game first.

-- Why you cannot post now ("NOT_LEADER": in a group, only its leader posts; "CANT_POST": the game offers no
-- posting), else nil.
function ns.CannotPost()
	if not Has("CreateListing") then return "CANT_POST" end
	if Clean(Safe(IsInGroup)) and not Clean(Safe(UnitIsGroupLeader, "player")) then return "NOT_LEADER" end
	return nil
end

-- activity (an id) posted: a new listing, or one more place in yours. True when the game took it.
function ns.Post(activity)
	if type(activity) ~= "number" or ns.CannotPost() then return false end
	if not Clean(Safe(IsInGroup)) and C_LFGListRoles and C_LFGListRoles.SetRoles then
		local role = ns.Role()
		Safe(C_LFGListRoles.SetRoles, { tank = role == "TANK", healer = role == "HEALER", dps = role == "DAMAGER" })
	end
	local mine = ns.MyListing()
	if mine and mine.unreadable then return false end
	calledAt = GetTime()
	local ok, done
	if mine then
		local ids = {}
		for id in pairs(mine.ids or {}) do ids[#ids + 1] = id end
		if not (mine.ids and mine.ids[activity]) then ids[#ids + 1] = activity end
		-- (what the game's own form sends back: your choice of voice stays)
		ok, done = pcall(C_LFGList.UpdateListing, { activityIDs = ids, newPlayerFriendly = mine.newPlayerFriendly or false,
			voiceMode = mine.voiceMode })
	else
		ok, done = pcall(C_LFGList.CreateListing, { activityIDs = { activity }, newPlayerFriendly = false })
	end
	if ns.Changed then ns.Changed() end
	return ok and Clean(done) ~= false
end

-- Your listing taken down. True when asked.
function ns.Unpost()
	if not Has("RemoveListing") then return false end
	calledAt = GetTime()
	local ok = pcall(C_LFGList.RemoveListing)
	if ns.Changed then ns.Changed() end
	return ok
end

-- Writing and inviting ------------------------------------------------------------------------------------------------

local written, answered, invited = {}, {}, {} -- (this session) a name's key -> true (invited: when)
local function Key(name)
	if type(name) ~= "string" or U.IsSecret(name) then return nil end
	return (name:gsub("%-.*$", "")):lower()
end

-- "write", "written", "answered" (where a conversation with that leader stands, this session).
function ns.Talk(name)
	local key = Key(name)
	if key and answered[key] then return "answered" end
	if key and written[key] then return "written" end
	return "write"
end
function ns.Invited(name)
	local key = Key(name)
	return key ~= nil and invited[key] ~= nil and GetTime() - invited[key] < INVITE_TIME
end

-- The chat's line opened to them, the words ready: sent only by the player's own Enter.
function ns.Write(name, words)
	if type(name) ~= "string" or name == "" then return false end
	local open = rawget(_G, "ChatFrame_OpenChat") or (ChatFrameUtil and ChatFrameUtil.OpenChat)
	if not open then return false end
	return pcall(open, "/w " .. name .. " " .. (words or ""), rawget(_G, "SELECTED_DOCK_FRAME") or DEFAULT_CHAT_FRAME) and true or false
end

function ns.CanInvite()
	if not Clean(Safe(IsInGroup)) then return true end
	return Clean(Safe(UnitIsGroupLeader, "player")) == true or Clean(Safe(UnitIsGroupAssistant, "player")) == true
end

function ns.Invite(name)
	-- (an invitation still standing: a double click asks once)
	if type(name) ~= "string" or name == "" or not ns.CanInvite() or ns.Invited(name) then return false end
	local invite = (C_PartyInfo and C_PartyInfo.InviteUnit) or rawget(_G, "InviteUnit")
	if not invite then return false end
	calledAt = GetTime()
	local ok = pcall(invite, name)
	if ok then
		invited[Key(name)] = GetTime()
		C_Timer.After(INVITE_TIME, function() if ns.Changed then ns.Changed() end end)
	end
	if ns.Changed then ns.Changed() end
	return ok
end

-- The game refused something of ours: said once, the window says it too and points to the game's.
local function Refused()
	if not ns.refused and W and W.Print then W.Print(L.REFUSED) end
	ns.refused = true
	searching, ours = false, nil
	if ns.Changed then ns.Changed() end
end

-- Events ---------------------------------------------------------------------------------------------------------------

local events = CreateFrame("Frame")
ns.Events = events
local LISTENED = { "LFG_LIST_SEARCH_RESULTS_RECEIVED", "LFG_LIST_SEARCH_FAILED", "LFG_LIST_SEARCH_RESULT_UPDATED",
	"LFG_LIST_ACTIVE_ENTRY_UPDATE", "LFG_LIST_AVAILABILITY_UPDATE", "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM",
	"ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_LEVEL_UP",
	"GROUP_ROSTER_UPDATE" }

-- Heard while the addon is on; let go when it is turned off.
function ns.Listen(on)
	for _, event in ipairs(LISTENED) do pcall(on and events.RegisterEvent or events.UnregisterEvent, events, event) end
end

events:SetScript("OnEvent", function(_, event, ...)
	if event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then return ns.Received() end
	if event == "LFG_LIST_SEARCH_RESULT_UPDATED" then return ns.Updated((...)) end
	if event == "LFG_LIST_SEARCH_FAILED" then
		searching, ours = false, nil
		ns.failed = true
		if ns.Changed then ns.Changed() end
		return
	end
	if event == "CHAT_MSG_WHISPER_INFORM" or event == "CHAT_MSG_WHISPER" then
		local _, who = ...
		local key = Key(Clean(who))
		if not key then return end
		if event == "CHAT_MSG_WHISPER_INFORM" then written[key] = true
		elseif written[key] then answered[key] = true end
		if ns.Changed then ns.Changed() end
		return
	end
	if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
		local addon = ...
		if addon == ADDON and GetTime() - calledAt <= REFUSAL_WINDOW then Refused() end
		return
	end
	if event == "PLAYER_REGEN_DISABLED" and ns.InFight then ns.InFight() end
	if ns.Changed then ns.Changed() end
end)

-- Every search of the game's own window counts too: never two within GAP seconds.
function ns.HookSearch()
	if ns.searchHooked or not Has("Search") then return end
	ns.searchHooked = true
	hooksecurefunc(C_LFGList, "Search", function(category, _, _, _, _, _, ids)
		lastSearch = GetTime()
		category, ids = Clean(category), Clean(ids)
		local places
		if type(ids) == "table" and #ids > 0 then
			places = {}
			for _, id in ipairs(ids) do
				id = Clean(id)
				if type(id) == "number" then places[id] = true end
			end
		end
		asked = type(category) == "number" and { category = category, ids = places } or nil
	end)
end
