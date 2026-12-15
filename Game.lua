local _, ns = ...
local L = ns.L

-- The game's group window, never replaced and never opened by our code. Whatever our code would call to open it
-- (ShowUIPanel, its toggles) would run the game's opening under our taint, and its own posting could then be
-- refused. So a click on our buttons that open it is taken by a secure button of ours laid over them while the
-- mouse is there: it clicks the game's own group finder button (the micro menu's), the game answering in its own
-- clean run. A controller presses the game's own key for it (padBinding). In a fight secure buttons cannot be
-- shown: the button then only says so.
--
-- Also here: a small button in the game's window, opening Wanderer Adventures (the game's window stays as it is).

local W = Wanderer
local U = W and W.Util
local Skin = W and W.Skin
local Safe, Clean = U and U.Safe, U and U.Clean

-- The game's button that opens its group window; nil while that window is already open (nothing to click then).
local function Target()
	local frame = rawget(_G, "LFGParentFrame")
	if frame and frame:IsShown() then return nil end
	return rawget(_G, "LFDMicroButton")
end

-- Whether the game acts on the press of a key (else on its release): its setting.
local function UseKeyDown()
	local value = Safe(GetCVar, "ActionButtonUseKeyDown")
	return value == true or value == 1 or value == "1"
end

local overlays = {} -- secure button -> our button under it

-- Laid exactly over our button (in the screen's own measures: never anchored to our window, which would make it
-- unmovable in a fight), out of a fight only.
local function Place(overlay, under)
	if InCombatLockdown() or not under:IsVisible() or (under.IsEnabled and not under:IsEnabled()) then return end
	local target = Target()
	overlay:SetAttribute("type", target and "click" or nil)
	overlay:SetAttribute("clickbutton", target)
	if not target then
		overlay:Hide()
		return
	end
	local left, bottom, width, height = under:GetLeft(), under:GetBottom(), under:GetWidth(), under:GetHeight()
	if not (left and bottom and width and height) then return end
	local scale = under:GetEffectiveScale() / UIParent:GetEffectiveScale()
	overlay:ClearAllPoints()
	overlay:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * scale, bottom * scale)
	overlay:SetSize(width * scale, height * scale)
	overlay:SetFrameStrata(under:GetFrameStrata())
	overlay:SetFrameLevel(math.min(9000, under:GetFrameLevel() + 20))
	overlay:Show()
end

-- Every overlay put away (a fight begins, the window closes): out of a fight only.
function ns.PutAwayOverlays()
	if InCombatLockdown() then return end
	for overlay in pairs(overlays) do overlay:Hide() end
end

-- Our button opening the game's group window. Its own click (no overlay: a fight, the window already open, a
-- game without that button) only says what to do.
function ns.GameOpener(under, name)
	-- (the window already open: the game's key would close it; our own press then says where it is)
	under.padBinding = function()
		local frame = rawget(_G, "LFGParentFrame")
		return not (frame and frame:IsShown()) and "TOGGLEGROUPFINDER" or nil
	end
	-- (a secure button made in a fight could not be hidden: made after it)
	if InCombatLockdown() then
		U.AfterFight(name, function() ns.GameOpener(under, name) end)
		return nil
	end
	local ok, overlay = pcall(CreateFrame, "Button", name, UIParent, "SecureActionButtonTemplate")
	if not ok or not overlay then return nil end
	overlay:RegisterForClicks("AnyUp", "AnyDown")
	overlay:Hide()
	overlay.padIgnored = true
	overlays[overlay] = under
	overlay:SetScript("OnEnter", function()
		local run = under:GetScript("OnEnter")
		if run then run(under) end
	end)
	overlay:SetScript("OnLeave", function(self)
		local run = under:GetScript("OnLeave")
		if run then run(under) end
		if not InCombatLockdown() then self:Hide() end
	end)
	-- (registered for both halves of a press: our sound for the one the game acts on)
	overlay:SetScript("PostClick", function(_, _, down)
		if down ~= nil and (down and true or false) ~= UseKeyDown() then return end
		Skin.Play("click")
	end)
	under:HookScript("OnEnter", function() Place(overlay, under) end)
	return overlay
end

-- What our button says when its click is its own.
function ns.OpenGameSaid()
	if InCombatLockdown() then return W.Print(L.GAME_AFTER_FIGHT) end
	local frame = rawget(_G, "LFGParentFrame")
	if frame and frame:IsShown() then return W.Print(L.GAME_ALREADY_OPEN) end
	W.Print(L.GAME_OPEN_YOURSELF)
end

-- The button in the game's window ----------------------------------------------------------------------------------

local gameButton

function ns.RefreshGameButton()
	if not gameButton then return end
	local settings = ns.Settings()
	gameButton:SetShown(settings ~= nil and settings.enabled and settings.gameButton and true or false)
	-- (the candidates waiting, told on it)
	local count = ns.CandidateCount()
	gameButton:SetLabel(count > 0 and (L.TITLE .. " (" .. count .. ")") or L.TITLE)
end

-- Made once the game's group window exists (it loads on demand), a child of it: shown and hidden with it.
function ns.InstallGameButton()
	local frame = rawget(_G, "LFGParentFrame")
	if gameButton or not frame then return gameButton ~= nil end
	gameButton = Skin.SmallButton(frame, L.TITLE, function() ns.Open() end, L.GAME_BUTTON_DESC, 20)
	-- (under the art of the window, on the right: its lower part is the game's empty margin)
	gameButton:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -34, 48)
	gameButton:SetFrameLevel(frame:GetFrameLevel() + 20)
	ns.RefreshGameButton()
	return true
end

function ns.WatchGameWindow()
	if ns.InstallGameButton() then return end
	local events = CreateFrame("Frame")
	events:RegisterEvent("ADDON_LOADED")
	events:SetScript("OnEvent", function(self)
		if ns.InstallGameButton() then self:UnregisterEvent("ADDON_LOADED") end
	end)
end

-- The game's group finder key ----------------------------------------------------------------------------------------
-- Its key opens Wanderer Adventures (setting takeKey, on unless turned off): for this session only, as Wanderer Maps
-- does with the map's key. An override binding on our own frame, out of a fight only, set again when the keys change;
-- the player's key bindings stay as they are, nothing of the game's is replaced. The game's button in the menu bar
-- still opens the game's window, and so do our buttons that open it (they click that button, or for a controller
-- run the game's command itself, never the key).

local GAME_KEYS = { "TOGGLEGROUPFINDER", "TOGGLELFGPARENT" } -- (the second: older games' name for the same window)
local keyOwner, takenKeys

function ns.PlaceKey()
	if InCombatLockdown() then return U.AfterFight("adventuresKey", ns.PlaceKey) end
	local settings = ns.Settings()
	local keys = {}
	if ns.ready and settings and settings.enabled and settings.takeKey ~= false and GetBindingKey then
		for _, action in ipairs(GAME_KEYS) do
			for _, key in ipairs({ Safe(GetBindingKey, action) }) do
				key = Clean(key)
				if type(key) == "string" and key ~= "" then keys[#keys + 1] = key end
			end
		end
	end
	table.sort(keys)
	local now = table.concat(keys, ",")
	-- (only when they changed: setting them makes the game tell UPDATE_BINDINGS again)
	if now == (takenKeys or "") then return end
	takenKeys = now
	keyOwner = keyOwner or CreateFrame("Frame")
	Safe(ClearOverrideBindings, keyOwner)
	for _, key in ipairs(keys) do Safe(SetOverrideBinding, keyOwner, false, key, "WANDERERADVENTURES_TOGGLE") end
end
ns.TakenKeys = function() return takenKeys end -- (tests)

function ns.WatchKeys()
	local events = CreateFrame("Frame")
	for _, event in ipairs({ "UPDATE_BINDINGS", "PLAYER_ENTERING_WORLD" }) do events:RegisterEvent(event) end
	events:SetScript("OnEvent", function() ns.PlaceKey() end)
	ns.PlaceKey()
end
