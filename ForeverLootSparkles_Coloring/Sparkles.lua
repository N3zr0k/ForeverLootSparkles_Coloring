-- Sparkles on ore veins, herbs, quest objects and corpses that still hold
-- loot, as you approach them.
-- Blizzard's soft targeting always picks one interaction target (the
-- "softinteract" unit) and can give it a nameplate. A small cluster of glints,
-- modelled on the quest loot sparkle, is hung on that nameplate. The object
-- type comes from its cursor icon, its state from the interact range check.
-- Adapted from the Lueur addon by the same author.
--
-- Taken over from Forever Loot Sparkles 1.3.1 (SoftTarget.lua, GPL-3.0-or-later),
-- which removed this feature in 2.0.0. Changes in this addon:
--  * glints take the color chosen per category (Coloring options);
--  * soft targeting is paused in combat and, depending on the mode, while it
--    has picked a player or other living unit, so spells cast without a
--    target don't land on that unit (Forever Loot Sparkles issue #10, option
--    "safeSelfCastMode"); in cities and inns always on units; NPCs that offer
--    a service can be left alone, and no cvar is written while an NPC or
--    mailbox window is open;
--  * the nameplate the sparkle hangs on can be made invisible, so corpses
--    don't show an empty health bar (#12, option "hidePlate");
--  * cvars are only touched once Forever Loot Sparkles 2.x has finished
--    putting its own old values back after login.

local ADDON_NAME, ns = ...;

local SOFT = "softinteract";
local TEXTURE = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Textures\\flare";
local FALLBACK_TEXTURE = "Interface\\Cooldown\\star4";

-- Option key per object category; ore and herbs get no sparkle from the game,
-- quest objects already do while the loot sparkle is on, so they default off.
local CATEGORY_OPTIONS = {
	ore = "sparkleOre",
	herb = "sparkleHerbs",
	quest = "sparkleQuest",
	corpseLoot = "sparkleCorpseLoot",
	footlocker = "sparkleFootlocker",
	skinning = "sparkleSkinning",
};
local DEFAULTS = {
	sparkleOre = true,
	sparkleHerbs = true,
	sparkleQuest = false,
	sparkleCorpseLoot = true,
	sparkleFootlocker = true,
	sparkleSkinning = true,
	onlyOwnProfessions = true, -- herbs, ore and skinning only for characters with that profession
	safeCastNPCFilter = "services", -- NPCs safe self-cast leaves alone: all, services, traders or none
	safeCastCityStrict = false,     -- in cities and inns no NPC is left alone
};

-- Footlockers rogues can pick open, by game object ID (from the GUID). The
-- English name is a fallback for IDs not listed here.
local FOOTLOCKER_IDS = {
	[179486] = true, [179487] = true, [179488] = true, [179490] = true, -- Waterlogged, Battered
	[179496] = true, -- Dented
	[179498] = true, -- Scarlet
	[405633] = true, -- Rockjaw
	[656157] = true, -- Syndicate
};

-- Reach of soft targeting outside rest areas and out of combat (see ApplyReach);
-- in cities, inns and combat the player's own values apply
local RANGE = 60;          -- soft target range in yards, asked as high as Lueur tried; Forever still drops the target past ~15
local ARC = 2;             -- 0 = straight ahead, 1 = in front, 2 = anywhere in the targeting area
local OFFSET_Y = -45;      -- from the nameplate down to the object (pixels)
local SPREAD = 46;         -- radius the glints appear in (pixels)
local GLINT_SIZE = 34;
local GLINT_COUNT = 7;
-- Each glint is drawn twice: an additive glow, and under it the same shape
-- blended normally in the category color. On bright ground (snow, sand) the
-- additive glow alone washes out to white, the tint layer keeps the color.
local TINT_DEFAULT = 30;   -- percent; db.tintStrength (options slider), 0 = the original glow only
local TINT_SCALE = 1.15;
local GOLD, GREY = ns.GOLD, ns.GREY;

local POLL_INTERVAL = 0.12; -- re-check of target and state (seconds)
local FADE_IN = 0.35;
local BLEND_TIME = 0.30;    -- fade between states
local STATE_DELAY = 0.15;   -- a state must hold this long before it shows (no flicker at the range edge)
local LOCK_DELAY = 0.60;    -- same for "locked", confirmed more carefully

-- Cvars this module changes; their original values are saved and put back
-- once every category is switched off.
local MANAGED_CVARS = {
	"SoftTargetInteract", "SoftTargetNameplateInteract", "SoftTargetInteractRange",
	"SoftTargetInteractArc", "SoftTargetInteractOnlyInRange", "SoftTargetIconGameObject",
	"SoftTargetInteractRangeIsHard",
};

local db;
local ready = false;         -- cvars are left alone until Forever Loot Sparkles has restored its own
local gateOpen;             -- is the game's own target nameplate on? nil = apply again
local pendingCVars = false; -- "apply" or "restore" once combat ends
local pendingForce = false; -- the pending "apply" also switches the interact key on
local paused;               -- nil, "unit" or "combat"; declared here because ApplyCVars/RestoreCVars reset it
local directWorks = false;  -- GetNamePlateForUnit("softinteract") has worked for an object
local activeUnits = {};     -- nameplateN token -> true

local sparkle = {};         -- the one sparkle frame and its animation state

local sin, cos, sqrt, random, min, max, pi = math.sin, math.cos, math.sqrt, math.random, math.min, math.max, math.pi;

-- shared helpers from Coloring.lua
local IsSecret, SafeCall = ns.IsSecret, ns.SafeCall;
local GetCVarValue, SetCVarValue = ns.GetCVarValue, ns.SetCVarValue;
local Classify = ns.ClassifyObject;

local function Lerp(a, b, t)
	return a + (b - a) * t;
end

local function Approach(value, target, step)
	if value < target then
		return min(value + step, target);
	end
	return max(value - step, target);
end

local function IsActive()
	if not db then
		return false;
	end
	for _, key in pairs(CATEGORY_OPTIONS) do
		if db[key] then
			return true;
		end
	end
	return false;
end

---------------------------------------------------------------------------
-- Cvars
---------------------------------------------------------------------------

-- The game's nameplate on the interaction target, which the sparkle hangs on.
-- It is only switched on for objects that get a sparkle, so NPCs, mailboxes
-- and the like still work with the interact key without a nameplate popping up.
-- The cvar itself is compared on every call (SetCVarValue only writes on a
-- change): account settings synced from the server after login, or Forever
-- Loot Sparkles restoring its old values, can switch it back without this
-- addon noticing, and the sparkle would stay away until the next option change.
local function SetGate(open)
	if InCombatLockdown() then
		return;
	end
	gateOpen = open;
	SetCVarValue("SoftTargetNameplateInteract", open and 1 or 0);
end

local Evaluate;
local ApplyReach; -- defined with the rest area check below
local reachWide;  -- the reach last set: true = wide, false = the player's own, nil = set again

-- SoftTargetInteract ("Enable Interact Key") and SoftTargetIconGameObject (part
-- of "Interact Key Icons") are the player's settings too. They are switched on
-- when the sparkles start (and again shortly after login, see TryStart) and
-- whenever a sparkle option is switched on (force); the sparkles can't work
-- without them. Switched off later in the same session, they stay off.
local function ApplyCVars(force)
	if InCombatLockdown() then
		pendingCVars = "apply";
		pendingForce = pendingForce or force == true;
		return;
	end
	db.savedCVars = db.savedCVars or {};
	if db.savedCVars.SoftTargetInteract == nil or db.savedCVars.SoftTargetIconGameObject == nil then
		force = true;
	end
	for _, name in ipairs(MANAGED_CVARS) do
		if db.savedCVars[name] == nil then
			db.savedCVars[name] = GetCVarValue(name) or false;
		end
	end
	if force then
		paused, db.pausedInteract = nil, nil;
		SetCVarValue("SoftTargetInteract", 3);      -- interaction soft target always on
		SetCVarValue("SoftTargetIconGameObject", 1); -- world objects get a nameplate
	end
	SetCVarValue("SoftTargetInteractOnlyInRange", 0); -- also find objects outside interact range
	ApplyReach(true);
	gateOpen = nil;
	Evaluate();
end

local function RestoreCVars()
	if InCombatLockdown() then
		pendingCVars = "restore";
		return;
	end
	paused = nil;
	db.pausedInteract = nil;
	if not db.savedCVars then
		return;
	end
	for name, value in pairs(db.savedCVars) do
		if value ~= false then
			SetCVarValue(name, value);
		end
	end
	db.savedCVars = nil;
	gateOpen = nil;
	reachWide = nil;
end

---------------------------------------------------------------------------
-- Pausing soft targeting (safe self-cast)
---------------------------------------------------------------------------

-- Spells cast without a target can land on the soft interact target when it
-- is a living unit (a player or NPC next to you). Only objects and corpses
-- need it for the sparkle, so soft targeting is switched off in combat and,
-- in the "units" mode, as soon as it picks a living unit, and back on once you
-- have moved a few yards (or after a few seconds where the game won't give
-- your position). The value it had is kept in db.pausedInteract, so a logout
-- during a pause can't leave it off.
--
-- Modes (db.safeSelfCastMode):
--   "off"    never paused;
--   "combat" paused in combat only;
--   "units"  also while it has picked a player or other living unit.
-- In a rest area (city, inn) "combat" works like "units": guards and other
-- NPCs stand everywhere there. Which NPCs are left alone, so the interact key
-- keeps working on them, is db.safeCastNPCFilter:
--   "all"      every friendly NPC (only players and others are paused on);
--   "services" NPCs that offer a service (vendor, trainer, flight master,
--              innkeeper, NPCs with a title such as <Banker>);
--   "traders"  only vendors, repair, mail, bank and auction house;
--   "none"     no NPC.
-- In rest areas db.safeCastCityStrict makes it "none".
-- While db.safeSelfCastAuto is set (the player hasn't picked a mode yet) the
-- mode follows the player's own interact key setting: "combat" if they had it
-- switched on before this addon touched it, "units" otherwise.
local SAFE_CAST_MODES = { off = true, combat = true, units = true };
local RESUME_DISTANCE = 5; -- yards
local RESUME_TIME = 3;     -- seconds, without a position
local BACKOFF_WINDOW = 10; -- seconds: the same unit picked again this soon after a resume ...
local BACKOFF_MAX = 4;     -- ... doubles the wait, up to 2^4 = 16 times RESUME_TIME
local pausedAt, pausedY, pausedX;
local pausedGUID, resumedAt, backoff = nil, nil, 0;

local function SafeCastMode()
	local mode = db and db.safeSelfCastMode;
	return SAFE_CAST_MODES[mode] and mode or "units";
end

-- City or inn (the game's rest areas)
local function InRestArea()
	return IsResting ~= nil and SafeCall(IsResting) == true;
end

-- Is soft targeting paused when it picks a living unit outside combat?
-- Outside rest areas and out of combat soft targeting reaches as far as it
-- can (RANGE, ARC, no hard range cutoff) and object nameplates show up to
-- PLATE_DISTANCE, so herbs, ore, corpses and footlockers sparkle from far and
-- beside or behind you too, as far as the game's targeting area allows. In a
-- city or inn, and in combat, the player's own values from before this addon
-- changed them apply: there are NPCs all around, and those cvars can't tell
-- NPCs from objects. The poller switches when the player enters or leaves a
-- rest area; the start of a fight switches in PLAYER_REGEN_DISABLED.
local REACH_CVARS = {
	SoftTargetInteractRange = RANGE,
	SoftTargetInteractArc = ARC,
	SoftTargetInteractRangeIsHard = 0,
};

local function WantsWideReach()
	return not InCombatLockdown() and not InRestArea();
end

-- force: write even when the reach hasn't changed (a value reset from outside)
function ApplyReach(force, wide)
	if InCombatLockdown() and wide ~= false then
		return; -- (PLAYER_REGEN_DISABLED runs just before the lockdown)
	end
	if not db or not db.savedCVars then
		return; -- nothing saved yet: ApplyCVars calls again once it is
	end
	if wide == nil then
		wide = WantsWideReach();
	end
	if wide == reachWide and not force then
		return;
	end
	reachWide = wide;
	for name, value in pairs(REACH_CVARS) do
		if not wide then
			value = db.savedCVars[name]; -- false: this client doesn't know the cvar
		end
		if value ~= nil and value ~= false then
			SetCVarValue(name, value);
		end
	end
end

local function PausesOnUnits()
	local mode = SafeCastMode();
	return mode == "units" or (mode == "combat" and InRestArea());
end

local NPC_FILTERS = { all = true, services = true, traders = true, none = true };

local function NPCFilter()
	if db.safeCastCityStrict == true and InRestArea() then
		return "none";
	end
	local filter = db.safeCastNPCFilter;
	return NPC_FILTERS[filter] and filter or "services";
end

-- true: the player had the interact key on before this addon switched it on;
-- false: it was off; nil: unknown
local function PlayerUsesInteractKey()
	local original;
	if db.savedCVars then
		original = db.savedCVars.SoftTargetInteract;
	elseif db.pausedInteract ~= nil then
		original = db.pausedInteract;
	else
		original = GetCVarValue("SoftTargetInteract");
	end
	if type(original) ~= "string" then
		return nil;
	end
	return original ~= "0";
end

-- Picks the mode from the player's interact key while they haven't chosen one
local function ApplyAutoMode()
	if not db.safeSelfCastAuto then
		return;
	end
	db.safeSelfCastMode = PlayerUsesInteractKey() and "combat" or "units";
	db.safeSelfCast = true;
end

---------------------------------------------------------------------------
-- NPC windows
---------------------------------------------------------------------------

-- While a window opened by talking to an NPC or using a mailbox is open, no
-- cvar is written: every write runs Blizzard's CVAR_UPDATE handlers with this
-- addon's taint, which addons working in those windows (Auctionator ...) then
-- trip over. The frames are checked directly, so a missed "closed" event
-- can't leave the addon frozen.
local INTERACTION_FRAMES = {
	"AuctionFrame", "AuctionHouseFrame", "MerchantFrame", "MailFrame", "BankFrame",
	"GossipFrame", "QuestFrame", "TaxiFrame", "ClassTrainerFrame", "TradeFrame",
	"GuildRegistrarFrame", "PetStableFrame", "TabardFrame",
};
local interactionTypes = {}; -- PLAYER_INTERACTION_MANAGER_FRAME_SHOW type -> true
-- The poller asks several times per tick: the frames are looked at once per
-- tick, and that answer only counts within the same tick and frame
local tickWindowOpen, tickWindowAt;

local function InteractionWindowOpen()
	if next(interactionTypes) then
		return true;
	end
	if tickWindowOpen ~= nil and tickWindowAt == GetTime() then
		return tickWindowOpen;
	end
	for _, name in ipairs(INTERACTION_FRAMES) do
		local frame = _G[name];
		if type(frame) == "table" and frame.IsShown then
			local ok, shown = pcall(frame.IsShown, frame);
			if ok and shown == true then
				return true;
			end
		end
	end
	return false;
end

---------------------------------------------------------------------------
-- Nameplate distance of world objects while moving
---------------------------------------------------------------------------

-- The sparkle hangs on the nameplate of the interaction target. Objects the
-- game picks further away than nameplateGameObjectMaxDistance get no
-- nameplate, and so no sparkle. Outside rest areas and out of combat that
-- distance is raised to at least PLATE_DISTANCE (it only concerns world
-- objects, not NPCs); in a city or inn, in combat, with an NPC window open,
-- at logout or with every sparkle option off, the player's own value is back.
-- That value is kept in db.plateDistance until it has been put back, so a
-- crash or disconnect can't leave the raised one.
local PLATE_CVAR = "nameplateGameObjectMaxDistance";
local PLATE_DISTANCE = 60; -- yards, as far as soft targeting is asked to look

local function RestorePlateDistance()
	if db.plateDistance == nil or InCombatLockdown() then
		return;
	end
	SetCVarValue(PLATE_CVAR, db.plateDistance);
	db.plateDistance = nil;
end

local function RaisePlateDistance()
	if InCombatLockdown() then
		return;
	end
	local current = GetCVarValue(PLATE_CVAR);
	if current == nil then
		return; -- this client doesn't know the cvar
	end
	if db.plateDistance == nil then
		if (tonumber(current) or 0) >= PLATE_DISTANCE then
			return; -- the player's own value already reaches as far
		end
		db.plateDistance = current;
	end
	SetCVarValue(PLATE_CVAR, PLATE_DISTANCE);
end

-- Called from the poller
local function UpdatePlateDistance()
	if InCombatLockdown() or InteractionWindowOpen() or InRestArea() then
		RestorePlateDistance(); -- (does nothing in combat; that was done as it began)
		return;
	end
	RaisePlateDistance();
end

local function PlayerPosition()
	if not UnitPosition then
		return nil;
	end
	local ok, y, x = pcall(UnitPosition, "player");
	if ok and type(y) == "number" and type(x) == "number" and not IsSecret(y) and not IsSecret(x) then
		return y, x;
	end
end

-- guid: the unit soft targeting had picked ("unit" pauses). The paused soft
-- targeting can't show when that unit is gone, so the pause ends by moving or
-- waiting; if the same unit is picked again right after, the wait doubles,
-- so standing next to it doesn't switch the interact key on and off every
-- few seconds.
local function Pause(reason, guid)
	if paused then
		if reason == "combat" then
			paused = "combat";
		end
		return;
	end
	if InCombatLockdown() then
		return;
	end
	local current = GetCVarValue("SoftTargetInteract");
	if current == nil or current == "0" then
		return;
	end
	local now = GetTime();
	if reason == "unit" then
		if guid and guid == pausedGUID and resumedAt and now - resumedAt < BACKOFF_WINDOW then
			backoff = min(backoff + 1, BACKOFF_MAX);
		else
			backoff = 0;
		end
		pausedGUID = guid;
	end
	db.pausedInteract = current;
	paused = reason;
	pausedAt = now;
	pausedY, pausedX = PlayerPosition();
	SetCVarValue("SoftTargetInteract", 0);
end

local function Resume()
	if InCombatLockdown() then
		return;
	end
	if paused == "unit" then
		resumedAt = GetTime();
	end
	paused = nil;
	if db.pausedInteract ~= nil then
		if GetCVarValue("SoftTargetInteract") == "0" then
			SetCVarValue("SoftTargetInteract", db.pausedInteract);
		end
		db.pausedInteract = nil;
	end
	gateOpen = nil;
end

local function ReadyToResume()
	local waited = GetTime() - pausedAt;
	if waited < RESUME_TIME * (2 ^ backoff) - RESUME_TIME then
		return false; -- the same unit came back right after the last resume
	end
	local y, x = PlayerPosition();
	if y and pausedY then
		local dy, dx = y - pausedY, x - pausedX;
		return dy * dy + dx * dx >= RESUME_DISTANCE * RESUME_DISTANCE;
	end
	return waited >= RESUME_TIME * (2 ^ backoff);
end

local function IsLivingUnit(unit)
	return SafeCall(UnitIsDead, unit) == false and SafeCall(UnitExists, unit) == true;
end

-- Cursor icons of NPCs that offer a service. Read as fileIDs where the client
-- knows the paths, otherwise as keywords in the path or atlas name. Only real
-- services: the plain talk, directions (guards), quest and hand cursors are
-- on nearly every NPC in a city. A talk cursor counts only for NPCs with a
-- title such as <Banker> or <Auctioneer> (see HasNPCTitle).
-- name -> "trader" (buy, sell, repair, mail, bank, auction) or "service"
local SERVICE_CURSORS = {
	Buy = "trader", Repair = "trader", Mail = "trader",
	Taxi = "service", Trainer = "service", Innkeeper = "service", Transmogrify = "service", Reforge = "service",
};
local SERVICE_KEYWORDS = {
	buy = "trader", repair = "trader", mail = "trader", bank = "trader", auction = "trader",
	taxi = "service", trainer = "service", innkeeper = "service", transmog = "service", reforge = "service",
};
local speakCursorIDs = {};
local serviceCursorIDs = {};
if GetFileIDFromPath then
	for name, kind in pairs(SERVICE_CURSORS) do
		for _, prefix in ipairs({ "", "Unable" }) do
			local path = "Interface\\Cursor\\" .. prefix .. name;
			local id = SafeCall(GetFileIDFromPath, path) or SafeCall(GetFileIDFromPath, path .. ".blp");
			if id then
				serviceCursorIDs[id] = kind;
			end
		end
	end
end

if GetFileIDFromPath then
	local id = SafeCall(GetFileIDFromPath, "Interface\\Cursor\\Speak")
		or SafeCall(GetFileIDFromPath, "Interface\\Cursor\\Speak.blp");
	if id then
		speakCursorIDs[id] = true;
	end
end

local function IsSpeakCursor(texture, atlas)
	if type(texture) == "number" then
		return speakCursorIDs[texture] == true;
	end
	for _, name in ipairs({ texture, atlas }) do
		if type(name) == "string" and name:lower():find("speak", 1, true) then
			return true;
		end
	end
	return false;
end

-- Does the NPC have a title line in angle brackets ("<Banker>")? Guards and
-- townsfolk have none. Remembered per NPC (GUID).
local titleCache = { guid = nil, value = false };

local function ReadTitleLine(unit)
	if C_TooltipInfo and C_TooltipInfo.GetUnit then
		local data = SafeCall(C_TooltipInfo.GetUnit, unit);
		if type(data) == "table" and type(data.lines) == "table" then
			local line = data.lines[2];
			local text = line and line.leftText;
			return type(text) == "string" and not IsSecret(text) and text:find("^%s*<.+>%s*$") ~= nil;
		end
	end
	return nil; -- read from our own tooltip below
end

local HasNPCTitle; -- needs the scan tooltip, defined with SkinnableLine

-- "trader", "service" or nil for a cursor path or atlas name
local function ServiceKindOfName(name)
	if type(name) ~= "string" then
		return nil;
	end
	name = name:lower();
	local found;
	for keyword, kind in pairs(SERVICE_KEYWORDS) do
		if name:find(keyword, 1, true) then
			if kind == "trader" then
				return kind;
			end
			found = kind;
		end
	end
	return found;
end

-- What kind of NPC soft targeting has picked: nil for players, pets, enemies
-- (never left alone), "trader" (vendor, repair, mail, bank, auction house),
-- "service" (flight master, trainer, innkeeper, NPC with a title such as
-- <Banker>) or "npc" (guards, townsfolk, quest givers ...). NPCs whose cursor
-- can't be read count as "npc".
local function NPCKind(unit)
	if SafeCall(UnitIsPlayer, unit) ~= false or SafeCall(UnitPlayerControlled, unit) == true
		or SafeCall(UnitCanAttack, "player", unit) == true then
		return nil;
	end
	local texture, atlas = ns.CursorTexture(unit);
	local kind = type(texture) == "number" and serviceCursorIDs[texture]
		or ServiceKindOfName(texture) or ServiceKindOfName(atlas);
	if kind then
		return kind;
	end
	if IsSpeakCursor(texture, atlas) and HasNPCTitle(unit) then
		return "service";
	end
	return "npc";
end

-- Does safe self-cast leave this unit alone (NPC filter)?
local function SparedNPC(unit)
	local filter = NPCFilter();
	if filter == "none" then
		return false;
	end
	local kind = NPCKind(unit);
	if not kind then
		return false;
	end
	if filter == "all" then
		return true;
	elseif filter == "traders" then
		return kind == "trader";
	end
	return kind == "trader" or kind == "service";
end

---------------------------------------------------------------------------
-- Classification
---------------------------------------------------------------------------

-- Does the corpse still hold loot this character may take? pcall instead of
-- SafeCall: both return values are needed.
-- Corpses just looted: the client still reports loot on them for a moment
-- after the loot window closes, which made them sparkle once more. Their
-- GUIDs count as empty while the window is open and for LOOTED_HOLD seconds
-- after; loot left behind in them sparkles again after that.
-- A window whose LOOT_CLOSED never came counts as closed once the next loot
-- window opens, after a loading screen, or after LOOT_OPEN_MAX seconds, so
-- neither list keeps growing and no corpse stays without its sparkle.
local LOOTED_HOLD = 3;
local LOOT_OPEN_MAX = 300;
local lootOpen = {}; -- GUID -> time its loot window opened, while it is open
local looted = {};   -- GUID -> time its loot window closed

-- Moves the corpses of the open loot window to "closed now" and drops
-- those whose hold is over
local function CloseLootWindow()
	local now = GetTime();
	for guid in pairs(lootOpen) do
		looted[guid] = now;
		lootOpen[guid] = nil;
	end
	for guid, closedAt in pairs(looted) do
		if now - closedAt >= LOOTED_HOLD then
			looted[guid] = nil;
		end
	end
end

local function RecentlyLooted(guid)
	local now = GetTime();
	local openedAt = lootOpen[guid];
	if openedAt then
		if now - openedAt < LOOT_OPEN_MAX then
			return true;
		end
		lootOpen[guid] = nil;
		return false;
	end
	local closedAt = looted[guid];
	if not closedAt then
		return false;
	end
	if now - closedAt >= LOOTED_HOLD then
		looted[guid] = nil;
		return false;
	end
	return true;
end

local function HasLootLeft(unit)
	local guid = SafeCall(UnitGUID, unit);
	if not (guid and CanLootUnit) then
		return false;
	end
	if RecentlyLooted(guid) then
		return false;
	end
	local ok, hasLoot, canLoot = pcall(CanLootUnit, guid);
	if not ok or IsSecret(hasLoot) or IsSecret(canLoot) then
		return false;
	end
	return hasLoot == true and canLoot ~= false;
end

-- UnitIsCorpse is false for dead mobs (checked in the client), UnitIsDead isn't
local function IsCorpseWithLoot(unit)
	return SafeCall(UnitIsDead, unit) == true and HasLootLeft(unit);
end

-- Gathering professions by their rank spells, Apprentice to Artisan. With
-- "Only your own professions" (db.onlyOwnProfessions, on by default) herbs,
-- ore and skinnable corpses only sparkle for characters who know the
-- profession; the options of the others are greyed out.
local PROFESSION_SPELLS = {
	herb = { 2366, 2368, 3570, 11993 },     -- Herbalism
	ore = { 2575, 2576, 3564, 10248 },      -- Mining
	skinning = { 8613, 8617, 8618, 10768 }, -- Skinning
};

local function KnowsProfession(category)
	local spells = PROFESSION_SPELLS[category];
	if not spells then
		return true;
	end
	local known = IsPlayerSpell or IsSpellKnown;
	if not known then
		return true; -- can't tell: don't hide anything
	end
	for _, spell in ipairs(spells) do
		if SafeCall(known, spell) == true then
			return true;
		end
	end
	return false;
end

-- May this category sparkle for this character?
local function CategoryAvailable(category)
	return not (db and db.onlyOwnProfessions) or KnowsProfession(category);
end

-- The tooltip of a skinnable corpse has a line "Skinnable" (red when the
-- skill is too low). Read through C_TooltipInfo where the client has it,
-- otherwise from a hidden tooltip of our own.
local SKINNABLE_TEXTS = {};
for _, key in ipairs({ "UNIT_SKINNABLE_LEATHER", "UNIT_SKINNABLE_HERB", "UNIT_SKINNABLE_ROCK", "UNIT_SKINNABLE_BOLTS" }) do
	local text = _G[key];
	if type(text) == "string" and text ~= "" then
		SKINNABLE_TEXTS[text] = true;
	end
end
if not next(SKINNABLE_TEXTS) then
	SKINNABLE_TEXTS["Skinnable"] = true;
end

local function IsRed(r, g, b)
	return type(r) == "number" and type(g) == "number" and type(b) == "number"
		and not IsSecret(r) and not IsSecret(g) and not IsSecret(b)
		and r > 0.9 and g < 0.3 and b < 0.3;
end

local scanTooltip;
local SCAN_NAME = "ForeverLootSparklesColoringScanTooltip";

-- true/false (skinnable, skill too low) or nil when no such line is found
local function SkinnableLine(unit)
	if C_TooltipInfo and C_TooltipInfo.GetUnit then
		local data = SafeCall(C_TooltipInfo.GetUnit, unit);
		if type(data) == "table" and type(data.lines) == "table" then
			for _, line in ipairs(data.lines) do
				local text = line.leftText;
				if type(text) == "string" and not IsSecret(text) and SKINNABLE_TEXTS[text] then
					local color = line.leftColor;
					local tooLow = type(color) == "table" and IsRed(color.r, color.g, color.b);
					return true, tooLow;
				end
			end
			return nil;
		end
	end
	if not scanTooltip then
		local ok, tooltip = pcall(CreateFrame, "GameTooltip", SCAN_NAME, nil, "GameTooltipTemplate");
		if not ok or not tooltip then
			return nil;
		end
		scanTooltip = tooltip;
	end
	scanTooltip:SetOwner(WorldFrame or UIParent, "ANCHOR_NONE");
	if not pcall(scanTooltip.SetUnit, scanTooltip, unit) then
		return nil;
	end
	local found, tooLow;
	local ok, count = pcall(scanTooltip.NumLines, scanTooltip);
	for i = 1, (ok and type(count) == "number" and not IsSecret(count)) and count or 0 do
		local left = _G[SCAN_NAME .. "TextLeft" .. i];
		local text = left and SafeCall(left.GetText, left);
		if type(text) == "string" and SKINNABLE_TEXTS[text] then
			found, tooLow = true, IsRed(left:GetTextColor());
			break;
		end
	end
	scanTooltip:Hide();
	return found, tooLow;
end

function HasNPCTitle(unit)
	local guid = SafeCall(UnitGUID, unit);
	if guid and not IsSecret(guid) and guid == titleCache.guid then
		return titleCache.value;
	end
	local value = ReadTitleLine(unit);
	if value == nil then
		value = false;
		if not scanTooltip then
			local ok, tooltip = pcall(CreateFrame, "GameTooltip", SCAN_NAME, nil, "GameTooltipTemplate");
			scanTooltip = ok and tooltip or nil;
		end
		if scanTooltip then
			scanTooltip:SetOwner(WorldFrame or UIParent, "ANCHOR_NONE");
			if pcall(scanTooltip.SetUnit, scanTooltip, unit) then
				local left = _G[SCAN_NAME .. "TextLeft2"];
				local text = left and SafeCall(left.GetText, left);
				value = type(text) == "string" and not IsSecret(text) and text:find("^%s*<.+>%s*$") ~= nil;
			end
			scanTooltip:Hide();
		end
	end
	if guid and not IsSecret(guid) then
		titleCache.guid, titleCache.value = guid, value;
	end
	return value;
end

-- The cursor over a corpse: "skin" when it can be skinned, "unable" in the
-- name when the skill is too low
local function SkinCursor(unit)
	local texture, atlas = ns.CursorTexture(unit);
	for _, name in ipairs({ texture, atlas }) do
		if type(name) == "string" then
			local lower = name:lower();
			if lower:find("skin", 1, true) then
				return true, lower:find("unable", 1, true) ~= nil;
			end
		end
	end
	return nil;
end

-- Answers are kept for a moment per corpse, the tooltip read isn't free
local SKIN_CACHE_TIME = 1;
local skinCache = { guid = nil, at = 0, skinnable = false, tooLow = false };

-- Is the dead unit a corpse this character can skin? Second value: the skill
-- is too low (the sparkle turns grey like a locked object).
local function SkinnableCorpse(unit)
	if SafeCall(UnitIsDead, unit) ~= true or SafeCall(UnitIsPlayer, unit) == true then
		return false, false;
	end
	local guid = SafeCall(UnitGUID, unit);
	local now = GetTime();
	if guid and guid == skinCache.guid and now - skinCache.at < SKIN_CACHE_TIME then
		return skinCache.skinnable, skinCache.tooLow;
	end
	local skinnable, tooLow = false, false;
	if CategoryAvailable("skinning") then
		local cursor, cursorLow = SkinCursor(unit);
		local line, lineLow = SkinnableLine(unit);
		skinnable = cursor == true or line == true;
		tooLow = (cursorLow or lineLow) == true;
	end
	skinCache.guid, skinCache.at, skinCache.skinnable, skinCache.tooLow = guid, now, skinnable, tooLow;
	return skinnable, tooLow;
end

-- "ready": can interact; "far": too far; "locked": in range but the game
-- refuses (skill too low, object locked …)
local function ReadState(unit, blocked)
	local inRange = UnitIsInInteractRange and SafeCall(UnitIsInInteractRange, unit);
	if inRange == false then
		return "far";
	end
	if blocked then
		return inRange == true and "locked" or "far";
	end
	return "ready";
end

-- Game object ID from a GUID like "GameObject-0-1-2-3-179488-0000"
local function ObjectID(unit)
	local guid = SafeCall(UnitGUID, unit);
	if type(guid) ~= "string" then
		return nil;
	end
	local kind, _, _, _, _, id = strsplit("-", guid);
	if kind == "GameObject" then
		return tonumber(id);
	end
end

local function IsFootlocker(unit, name)
	local id = ObjectID(unit);
	if id and FOOTLOCKER_IDS[id] then
		return true;
	end
	return type(name) == "string" and not IsSecret(name) and name:lower():find("footlocker", 1, true) ~= nil;
end

---------------------------------------------------------------------------
-- Target
---------------------------------------------------------------------------

local function GetNamePlate(unit)
	return C_NamePlate and SafeCall(C_NamePlate.GetNamePlateForUnit, unit);
end

-- true, false, or nil when the client won't say (secret values). A world
-- object does not "exist" as far as UnitExists is concerned.
local function SoftTargetExists()
	local isUnit, isObject = SafeCall(UnitExists, SOFT), SafeCall(UnitIsGameObject, SOFT);
	if isUnit == true or isObject == true then
		return true;
	end
	if isUnit == false and isObject == false then
		return false;
	end
	return nil;
end

-- Returns the unit token to query, its nameplate (nil if the game doesn't show
-- it, or not yet) and, without a readable target, whether that is for lack of
-- knowing. Until "softinteract" has given the nameplate of a world object on
-- this client, the visible nameplates are searched as well.
local function ResolveTarget()
	local exists = SoftTargetExists();
	if exists == false then
		return nil;
	end
	local plate = GetNamePlate(SOFT);
	if plate then
		if not directWorks and SafeCall(UnitIsGameObject, SOFT) == true then
			directWorks = true;
		end
		return SOFT, plate;
	end
	-- Units (corpses) keep their own nameplate token: the game's small plate
	-- on a corpse may not answer to "softinteract", even once objects do
	for unit in pairs(activeUnits) do
		if SafeCall(UnitIsUnit, unit, SOFT) == true
			or (not directWorks and SafeCall(UnitIsGameObject, unit) == true) then
			plate = GetNamePlate(unit);
			if plate then
				return unit, plate;
			end
		end
	end
	if exists then
		return SOFT, nil;
	end
	return nil, nil, true;
end

---------------------------------------------------------------------------
-- Sparkle
---------------------------------------------------------------------------

-- Places a glint somewhere new in a flattened disc, after a short dark pause
local function Respawn(glint, now)
	local angle, reach = random() * 2 * pi, sqrt(random());
	glint.x, glint.y = cos(angle) * reach * SPREAD, sin(angle) * reach * SPREAD * 0.75;
	glint.life = 0.6 + 0.8 * random();
	glint.scale = 0.5 + 0.7 * random();
	glint.angle = random() * 2 * pi;
	glint.turn = (random() - 0.5) * 2;
	glint.age = now and 0 or -0.6 * random();
end

local function Animate(self, elapsed)
	if elapsed > 0.1 then
		elapsed = 0.1; -- no jump after a frame freeze
	end
	sparkle.appear = Approach(sparkle.appear, 1, elapsed / FADE_IN);
	sparkle.ready = Approach(sparkle.ready, sparkle.state == "ready" and 1 or 0, elapsed / BLEND_TIME);
	sparkle.locked = Approach(sparkle.locked, sparkle.state == "locked" and 1 or 0, elapsed / BLEND_TIME);

	local ready, locked = sparkle.ready, sparkle.locked;
	-- dimmer and calmer out of range, grey and slow on a locked object
	local alpha = sparkle.appear * Lerp(0.55, 1, ready) * (1 - 0.55 * locked);
	local speed = Lerp(0.8, 1.2, ready) * (1 - 0.5 * locked);
	local strength = db.tintStrength;
	if type(strength) ~= "number" then
		strength = TINT_DEFAULT;
	end
	local tintAlpha = max(min(strength, 100), 0) / 100;
	local base = GOLD;
	local tinted = false; -- without coloring the sparkle keeps its original golden glow only
	if db.enabled and sparkle.category and db.colors and db.colors[sparkle.category] then
		base = db.colors[sparkle.category];
		tinted = true;
	end
	local r = Lerp(base[1], GREY[1], locked);
	local g = Lerp(base[2], GREY[2], locked);
	local b = Lerp(base[3], GREY[3], locked);

	for _, glint in ipairs(sparkle.glints) do
		glint.age = glint.age + elapsed * speed;
		if glint.age >= glint.life then
			Respawn(glint);
		end
		local shine = glint.age > 0 and sin(pi * glint.age / glint.life) or 0;
		local texture = glint.texture;
		texture:SetPoint("CENTER", self, "CENTER", glint.x, glint.y + 10 * max(glint.age, 0));
		local size = max(GLINT_SIZE * glint.scale * (0.35 + 0.65 * shine), 0.01);
		texture:SetSize(size, size);
		local rotation = glint.angle + glint.turn * max(glint.age, 0);
		texture:SetRotation(rotation);
		texture:SetVertexColor(r, g, b, min(alpha * shine, 1));
		local tint = glint.tint;
		if tint then
			if tinted then
				-- anchored to its glint once, in CreateSparkle
				tint:SetSize(size * TINT_SCALE, size * TINT_SCALE);
				tint:SetRotation(rotation);
				tint:SetVertexColor(r, g, b, min(alpha * shine * tintAlpha, 1));
			else
				tint:SetVertexColor(r, g, b, 0);
			end
		end
	end
end

local CORPSE_NAME_COLOR = { 0.62, 0.62, 0.62 }; -- grey corpse name, see UpdateCorpseName

local function CreateSparkle()
	local frame = CreateFrame("Frame");
	frame:SetSize(1, 1);
	frame:Hide();
	sparkle.glints = {};
	for i = 1, GLINT_COUNT do
		local texture = frame:CreateTexture(nil, "OVERLAY");
		if texture:SetTexture(TEXTURE) == false then
			texture:SetTexture(FALLBACK_TEXTURE);
		end
		texture:SetBlendMode("ADD");
		texture:SetVertexColor(1, 1, 1, 0);
		if texture.SetSnapToPixelGrid then
			texture:SetSnapToPixelGrid(false);
			texture:SetTexelSnappingBias(0);
		end
		local tint = frame:CreateTexture(nil, "ARTWORK");
		if tint:SetTexture(TEXTURE) == false then
			tint:SetTexture(FALLBACK_TEXTURE);
		end
		tint:SetBlendMode("BLEND");
		tint:SetVertexColor(1, 1, 1, 0);
		tint:SetPoint("CENTER", texture, "CENTER", 0, 0); -- follows its glint from here on
		if tint.SetSnapToPixelGrid then
			tint:SetSnapToPixelGrid(false);
			tint:SetTexelSnappingBias(0);
		end
		sparkle.glints[i] = { texture = texture, tint = tint };
	end
	-- the corpse name the game shows without this addon (see UpdateCorpseName)
	local label = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	label:SetTextColor(CORPSE_NAME_COLOR[1], CORPSE_NAME_COLOR[2], CORPSE_NAME_COLOR[3]);
	label:SetShadowOffset(1, -1);
	label:SetShadowColor(0, 0, 0, 1);
	label:Hide();
	sparkle.name = label;
	frame:SetScript("OnUpdate", Animate);
	sparkle.frame = frame;
	return frame;
end

-- The nameplate's own content (health bar, name, icon) under the sparkle,
-- and whatever other addons hang on that nameplate (Questie's quest loot
-- bag, threat or class icons ...). The sparkle frame ignores its parent's
-- alpha, so it stays visible. Each hidden frame keeps the alpha it had, or
-- the one its owner set since, and gets it back when the sparkle moves on.
local veiled = {};     -- frame -> alpha to restore
local veiledPlate;     -- the nameplate the veiled frames belong to
local veiledAt = 0;    -- when its frames were last looked through
local VEIL_RECHECK = 1; -- seconds between looks for frames other addons add later
local reveiling = false;
local veilHooked = {};
local function KeepVeiled(frame, alpha)
	if reveiling or veiled[frame] == nil then
		return;
	end
	if type(alpha) == "number" and not IsSecret(alpha) then
		veiled[frame] = alpha;
	end
	if alpha ~= 0 then
		reveiling = true;
		pcall(frame.SetAlpha, frame, 0);
		reveiling = false;
	end
end

local function VeilFrame(frame)
	if type(frame) ~= "table" or veiled[frame] ~= nil or frame == sparkle.frame or not frame.SetAlpha then
		return;
	end
	if frame.IsForbidden and frame:IsForbidden() then
		return;
	end
	local ok, alpha = pcall(frame.GetAlpha, frame);
	veiled[frame] = (ok and type(alpha) == "number" and not IsSecret(alpha)) and alpha or 1;
	if not veilHooked[frame] and hooksecurefunc then
		veilHooked[frame] = true;
		pcall(hooksecurefunc, frame, "SetAlpha", KeepVeiled);
	end
	reveiling = true;
	pcall(frame.SetAlpha, frame, 0);
	reveiling = false;
end

-- Frames are walked as returned by GetChildren, without building a table
-- (VeilContent runs again while the sparkle stays)
local function VeilEach(holder, onlyIgnoring, child, ...)
	if child == nil then
		return;
	end
	if child ~= holder then
		if not onlyIgnoring then
			VeilFrame(child);
		elseif type(child) == "table" and child.IsIgnoringParentAlpha then
			local ok, ignores = pcall(child.IsIgnoringParentAlpha, child);
			if ok and ignores == true then
				VeilFrame(child);
			end
		end
	end
	return VeilEach(holder, onlyIgnoring, ...);
end

local function VeilChildren(frame, holder, onlyIgnoring)
	VeilEach(holder, onlyIgnoring, frame:GetChildren());
end

-- The UnitFrame and every other frame on the nameplate; inside the UnitFrame
-- only frames that ignore its alpha (they would stay visible otherwise).
-- Called again while the sparkle stays, for frames added later.
--
-- The game's interaction icon (SoftTargetFrame) is left out: it
-- shows through the hidden nameplate, and whether it is visible is up to the
-- "Hide interaction icons" options (IconHider.lua), as without the sparkle.
local shownIcon;        -- the SoftTargetFrame shown through the veil
local shownIconIgnored; -- its earlier IgnoreParentAlpha

local function IconHolder(plate)
	local unitFrame = plate.UnitFrame;
	local holder = (type(unitFrame) == "table" and unitFrame.SoftTargetFrame) or plate.SoftTargetFrame;
	return type(holder) == "table" and holder or nil;
end

local function ShowIconThrough(holder)
	if shownIcon or not holder.SetIgnoreParentAlpha then
		return;
	end
	local ok, ignores = pcall(holder.IsIgnoringParentAlpha, holder);
	shownIcon, shownIconIgnored = holder, ok and ignores == true;
	pcall(holder.SetIgnoreParentAlpha, holder, true);
end

local function VeilContent(plate)
	local unitFrame = plate.UnitFrame;
	local holder = IconHolder(plate);
	VeilFrame(unitFrame);
	if plate.GetChildren then
		pcall(VeilChildren, plate, holder, false);
	end
	if type(unitFrame) == "table" and unitFrame.GetChildren then
		pcall(VeilChildren, unitFrame, holder, true);
	end
	if holder then
		ShowIconThrough(holder);
	end
end

local function Unveil()
	veiledPlate = nil;
	if sparkle.name then
		sparkle.name:Hide();
	end
	reveiling = true;
	for frame, alpha in pairs(veiled) do
		pcall(frame.SetAlpha, frame, alpha);
	end
	reveiling = false;
	wipe(veiled);
	if shownIcon then
		pcall(shownIcon.SetIgnoreParentAlpha, shownIcon, shownIconIgnored);
		shownIcon, shownIconIgnored = nil, nil;
	end
end

-- Objects look as in the game without this addon, apart from the sparkle: the
-- nameplate the addon switched on for them is hidden, name included; the
-- interaction icon follows the "Hide interaction icons" options (see
-- VeilContent). On corpses the sparkle draws the grey name the game shows
-- without this addon (see UpdateCorpseName).
local function Veil(plate)
	Unveil();
	if not (db.hidePlate and type(plate) == "table") then
		return;
	end
	veiledPlate, veiledAt = plate, GetTime();
	VeilContent(plate);
end

local function Release()
	Unveil();
	if not sparkle.anchor then
		return;
	end
	sparkle.frame:Hide();
	sparkle.frame:ClearAllPoints();
	sparkle.frame:SetParent(nil);
	sparkle.anchor, sparkle.retarget = nil, nil;
end

local function Attach(plate, state, category, veil)
	local frame = sparkle.frame or CreateSparkle();
	sparkle.category = category;
	if veil then
		Veil(plate);
	end
	frame:SetParent(plate);
	-- below the nameplate content, so its text stays readable
	local ok, level = pcall(plate.GetFrameLevel, plate);
	if ok and level and not IsSecret(level) then
		frame:SetFrameLevel(max(level - 1, 0));
	end
	frame:ClearAllPoints();
	frame:SetPoint("CENTER", plate, "CENTER", 0, OFFSET_Y);
	frame:SetIgnoreParentAlpha(true);

	sparkle.anchor = plate;
	sparkle.state, sparkle.pending = state, nil;
	sparkle.ready = state == "ready" and 1 or 0;
	sparkle.locked = state == "locked" and 1 or 0;
	sparkle.appear = 0;
	for _, glint in ipairs(sparkle.glints) do
		Respawn(glint);
	end
	frame:Show();
end

-- A new state only shows once it is stable
local function ProposeState(state)
	if state == sparkle.state then
		sparkle.pending = nil;
		return;
	end
	local now = GetTime();
	if sparkle.pending ~= state then
		sparkle.pending, sparkle.pendingSince = state, now;
	elseif now - sparkle.pendingSince >= (state == "locked" and LOCK_DELAY or STATE_DELAY) then
		sparkle.pending = nil;
		sparkle.state = state;
		if state == "ready" then
			-- every glint starts over at once: the "in range" burst
			for _, glint in ipairs(sparkle.glints) do
				Respawn(glint, true);
			end
		end
	end
end

-- Corpses: without this addon the game shows a small grey name and the
-- interaction icon over them, on a plate addons can't reach (not even with
-- "includeForbidden"). The sparkle needs our nameplate, which replaces it, so
-- that plate is veiled like an object's and the grey name is drawn by the
-- sparkle frame instead, under the icon.
local function IsCorpseCategory(category)
	return category == "corpseLoot" or category == "skinning";
end

local function UpdateCorpseName(plate, unit, category)
	local label = sparkle.name;
	if not label then
		return;
	end
	local name = IsCorpseCategory(category) and veiledPlate == plate and SafeCall(UnitName, unit);
	if type(name) ~= "string" or IsSecret(name) or name == "" then
		label:Hide();
		return;
	end
	label:SetText(name);
	label:ClearAllPoints();
	local holder = IconHolder(plate);
	if holder then
		label:SetPoint("TOP", holder, "BOTTOM", 0, -2);
	else
		label:SetPoint("CENTER", plate, "CENTER", 0, 0);
	end
	label:Show();
end

-- Finds the current interaction target, then brings the game's nameplate (on
-- only for objects that get a sparkle) and the sparkle itself in line with it
function Evaluate()
	if not ready then
		return;
	end
	if InCombatLockdown() then
		Release(); -- nothing sparkles in combat (see PLAYER_REGEN_DISABLED)
		return;
	end
	if InteractionWindowOpen() then
		return; -- nothing is written while an NPC window is open; checked again once it closes
	end
	if not IsActive() then
		Release();
		return;
	end
	local unit, plate, unknown = ResolveTarget();
	if not unit then
		SetGate(unknown == true); -- when in doubt, let the game show its target
		Release();
		return;
	end

	-- world objects sparkle, and of the units only corpses with loot left or,
	-- for skinners, corpses that can be skinned
	-- (each client call once per check)
	local category, blocked;
	local isObject = SafeCall(UnitIsGameObject, unit) == true;
	local corpseLoot = not isObject and db.sparkleCorpseLoot and IsCorpseWithLoot(unit);
	local skinnable, skinTooLow = false, false;
	if not isObject and not corpseLoot and db.sparkleSkinning then
		skinnable, skinTooLow = SkinnableCorpse(unit);
	end
	if isObject then
		local name = SafeCall(UnitName, unit);
		category, blocked = Classify(unit, name);
		if IsFootlocker(unit, name) then
			category = "footlocker"; -- "blocked" from the lockpicking cursor: grey when the skill is too low
		end
	elseif corpseLoot then
		category, blocked = "corpseLoot", false;
	elseif skinnable then
		category, blocked = "skinning", skinTooLow; -- grey when the skill is too low
	else
		SetGate(false);
		Release();
		if PausesOnUnits() and IsLivingUnit(unit) and not SparedNPC(unit) then
			Pause("unit", SafeCall(UnitGUID, unit));
		end
		return;
	end
	local option = CATEGORY_OPTIONS[category];
	local wanted = option ~= nil and db[option] == true and CategoryAvailable(category);
	local veil = db.hidePlate;
	SetGate(wanted);
	if not wanted or not plate then
		-- without a plate it has just been asked for; the sparkle follows when it arrives
		Release();
		return;
	end

	local state = ReadState(unit, blocked);
	if sparkle.anchor ~= plate or sparkle.retarget or sparkle.category ~= category then
		Release();
		Attach(plate, state, category, veil);
		UpdateCorpseName(plate, unit, category);
	else
		sparkle.category = category;
		ProposeState(state);
		if veiledPlate == plate and veil and GetTime() - veiledAt >= VEIL_RECHECK then
			veiledAt = GetTime();
			VeilContent(plate); -- frames other addons added since
		end
		UpdateCorpseName(plate, unit, category);
	end
end

---------------------------------------------------------------------------
-- Events and options
---------------------------------------------------------------------------

local function Refresh(force)
	if IsActive() then
		ApplyCVars(force);
	else
		Release();
		RestoreCVars();
		RestorePlateDistance();
	end
end

local poller = CreateFrame("Frame");
poller:Hide();
local sinceCheck = 0;
poller:SetScript("OnUpdate", function(_, elapsed)
	sinceCheck = sinceCheck + elapsed;
	if sinceCheck >= POLL_INTERVAL then
		sinceCheck = 0;
		-- In combat cvars can't change and nothing sparkles: nothing to do. This
		-- also covers the start of a fight whose event was missed.
		if InCombatLockdown() then
			if sparkle.anchor then
				Release();
			end
			return;
		end
		tickWindowOpen = nil;
		tickWindowOpen, tickWindowAt = InteractionWindowOpen(), GetTime();
		if paused == "unit" and ReadyToResume() and not tickWindowOpen then
			Resume();
		end
		if not tickWindowOpen then
			ApplyReach(false); -- entered or left a city or inn
		end
		UpdatePlateDistance();
		Evaluate();
		tickWindowOpen = nil;
	end
end);

local function UpdatePoller()
	poller:SetShown(ready and IsActive());
end

local handlers = {};

-- Forever Loot Sparkles 2.x puts its old soft targeting values back at login
-- and once more 5 seconds later. This module starts after that.
local START_DELAY = 6;
local startAt;

-- The interact key (SoftTargetInteract) and its object icons
-- (SoftTargetIconGameObject) can be put back to 0 by something other than
-- the player: account settings synced from the server after login or a
-- loading screen, Forever Loot Sparkles' own restore, another addon. Without
-- them the sparkles stay off. A check puts them back on, unless the player
-- switched them off in the game's options in this session: that choice is
-- kept until a sparkle option is switched on again. It runs a few times after
-- login, after every fight and after every loading screen, never while soft
-- targeting is paused, in combat or with an NPC window open.
local RECHECKS = { 5, 15, 30, 60 }; -- seconds after the start
local LOADING_RECHECK = 3;          -- seconds after a loading screen, for settings arriving late
local WATCHED_CVARS = {
	softtargetinteract = "SoftTargetInteract",
	softtargeticongameobject = "SoftTargetIconGameObject",
};
local playerOff = {}; -- cvar name -> true: switched off by the player this session

-- Is one of the game's option windows open? Changes made there are the player's.
local OPTION_FRAMES = { "SettingsPanel", "InterfaceOptionsFrame", "VideoOptionsFrame" };
local function GameOptionsOpen()
	for _, name in ipairs(OPTION_FRAMES) do
		local frame = _G[name];
		if type(frame) == "table" and frame.IsShown then
			local ok, shown = pcall(frame.IsShown, frame);
			if ok and shown == true then
				return true;
			end
		end
	end
	return false;
end

local function Recheck()
	if not ready or not IsActive() then
		return;
	end
	if paused or InCombatLockdown() or InteractionWindowOpen() then
		return;
	end
	local force = false;
	for _, name in pairs(WATCHED_CVARS) do
		if GetCVarValue(name) == "0" and not playerOff[name] then
			force = true;
		end
	end
	-- not forced: range, arc and nameplate are checked all the same
	ApplyCVars(force);
end

local function RecheckSoon()
	C_Timer.After(LOADING_RECHECK, Recheck);
end

local function TryStart()
	if ForeverLootSparklesDB and ForeverLootSparklesDB.savedCVars and GetTime() < startAt + 30 then
		C_Timer.After(0.5, TryStart); -- its restore hasn't run yet (combat): wait for it
		return;
	end
	ready = true;
	RestorePlateDistance(); -- a raised value left over from the last session (crash, disconnect)
	-- a pause left over from the last session (logout while paused)
	ApplyAutoMode(); -- before Resume, which forgets db.pausedInteract
	if db.pausedInteract ~= nil and not InCombatLockdown() then
		Resume();
	end
	if IsActive() then
		-- forced: a value left at 0 from the last session (a pause the game
		-- saved but this addon couldn't undo, a server sync) would otherwise
		-- keep the sparkles off until a sparkle option is switched off and on
		ApplyCVars(true);
	end
	for _, delay in ipairs(RECHECKS) do
		C_Timer.After(delay, Recheck);
	end
	UpdatePoller();
end

function handlers.PLAYER_LOGIN()
	startAt = GetTime() + START_DELAY;
	C_Timer.After(START_DELAY, TryStart);
end

-- Account-synced settings can arrive after PLAYER_LOGIN and overwrite ours
function handlers.VARIABLES_LOADED()
	Recheck();
end

function handlers.PLAYER_ENTERING_WORLD()
	wipe(interactionTypes); -- a loading screen closes every NPC window
	CloseLootWindow();      -- and the loot window
	Recheck();
	RecheckSoon();
end

-- Remembers whether the player switched the interact key or its object icons
-- off in the game's options. The addon's own writes (a pause, putting the
-- player's values back) don't count.
function handlers.CVAR_UPDATE(name, value)
	if type(name) ~= "string" or IsSecret(name) then
		return;
	end
	local cvar = WATCHED_CVARS[name:lower()];
	if not cvar then
		return;
	end
	if value == nil or IsSecret(value) then
		value = GetCVarValue(cvar);
	end
	if tostring(value) ~= "0" then
		playerOff[cvar] = nil;
	elseif not paused and GameOptionsOpen() then
		playerOff[cvar] = true;
	end
end

-- Cvars can't change in combat: close the nameplate just before. Left open, every
-- lootable corpse would keep a 0% health nameplate until the fight ends; the
-- price is that nodes don't sparkle during combat.
function handlers.PLAYER_REGEN_DISABLED()
	RestorePlateDistance(); -- the player's own values in combat
	if ready and IsActive() then
		ApplyReach(false, false);
		SetGate(false);
		Release();
		if SafeCastMode() ~= "off" then
			Pause("combat");
		end
	end
end

-- The player's own value goes back into the saved game settings
function handlers.PLAYER_LOGOUT()
	RestorePlateDistance();
end

function handlers.PLAYER_REGEN_ENABLED()
	if pendingCVars == "apply" then
		ApplyCVars(pendingForce);
	elseif pendingCVars == "restore" then
		RestoreCVars();
	end
	pendingCVars, pendingForce = false, false;
	if paused == "combat" then
		Resume();
	end
	Recheck(); -- also catches a value reset during the fight
	Evaluate();
end

-- The corpses a loot window shows: each slot's source, and the interaction
-- target and target as a fallback for clients without GetLootSourceInfo
local function MarkLootOpen(guid, now)
	if type(guid) == "string" and not IsSecret(guid) then
		lootOpen[guid] = now;
		looted[guid] = nil;
	end
end

function handlers.LOOT_OPENED()
	CloseLootWindow(); -- the last window, in case its LOOT_CLOSED was missed
	local now = GetTime();
	local count = SafeCall(GetNumLootItems) or 0;
	if GetLootSourceInfo and type(count) == "number" then
		for slot = 1, count do
			MarkLootOpen(SafeCall(GetLootSourceInfo, slot), now);
		end
	end
	MarkLootOpen(SafeCall(UnitGUID, SOFT), now);
	MarkLootOpen(SafeCall(UnitGUID, "target"), now);
	if sparkle.category == "corpseLoot" then
		Release();
	end
end

function handlers.LOOT_CLOSED()
	CloseLootWindow();
	Evaluate();
end

function handlers.NAME_PLATE_UNIT_ADDED(unit)
	activeUnits[unit] = true;
	Evaluate();
end

function handlers.NAME_PLATE_UNIT_REMOVED(unit)
	activeUnits[unit] = nil;
	local plate = GetNamePlate(unit);
	local anchor = sparkle.anchor;
	if anchor and (plate == anchor or (not plate and anchor.namePlateUnitToken == unit)) then
		Release(); -- (the game may have let go of the plate already)
	end
end

-- Windows opened through the interaction manager (most NPC windows in newer clients)
function handlers.PLAYER_INTERACTION_MANAGER_FRAME_SHOW(interactionType)
	interactionTypes[interactionType or "?"] = true;
end

function handlers.PLAYER_INTERACTION_MANAGER_FRAME_HIDE(interactionType)
	if interactionType ~= nil and interactionTypes[interactionType] then
		interactionTypes[interactionType] = nil;
	else
		wipe(interactionTypes);
	end
	Evaluate();
end

function handlers.PLAYER_SOFT_INTERACT_CHANGED(oldTarget, newTarget)
	-- a nameplate recycled from one target to the next doesn't show the change by itself
	if not IsSecret(oldTarget) and not IsSecret(newTarget) and oldTarget and newTarget and oldTarget ~= newTarget then
		sparkle.retarget = sparkle.anchor ~= nil;
	end
	Evaluate();
end

local events = CreateFrame("Frame");
events:SetScript("OnEvent", function(_, event, ...)
	if db then
		handlers[event](...);
	end
end);
for event in pairs(handlers) do
	pcall(events.RegisterEvent, events, event);
end

---------------------------------------------------------------------------
-- /flscolor target: what the addon sees on the current interaction target
---------------------------------------------------------------------------

function ns.DebugTarget()
	local function out(...)
		local parts = {};
		for i = 1, select("#", ...) do
			parts[#parts + 1] = tostring((select(i, ...)));
		end
		print("  " .. table.concat(parts, " "));
	end
	print("|cffffd200Forever Loot Sparkles - Herbs & Ores:|r interaction target");
	out("ready=", ready, "active=", db and IsActive(), "paused=", paused, "gate=", gateOpen);
	out("safeCast=", db and SafeCastMode(), "auto=", db and db.safeSelfCastAuto, "backoff=", backoff,
		"rest=", InRestArea(), "onUnits=", db and PausesOnUnits(), "npcFilter=", db and NPCFilter(),
		"npcWindow=", InteractionWindowOpen(), "npcKind=", NPCKind(SOFT), "spared=", db and SparedNPC(SOFT));
	out("cvars: Interact=", GetCVarValue("SoftTargetInteract"), "IconGameObject=", GetCVarValue("SoftTargetIconGameObject"),
		"NameplateInteract=", GetCVarValue("SoftTargetNameplateInteract"), "Range=", GetCVarValue("SoftTargetInteractRange"),
		"Arc=", GetCVarValue("SoftTargetInteractArc"), "ObjectPlates=", GetCVarValue(PLATE_CVAR), "wide=", reachWide);
	out("switched off by player: Interact=", playerOff.SoftTargetInteract == true,
		"IconGameObject=", playerOff.SoftTargetIconGameObject == true);
	local unit, plate, unknown = ResolveTarget();
	out("unit=", unit, "plate=", plate ~= nil, "unknown=", unknown);
	local u = unit or SOFT;
	local name = SafeCall(UnitName, u);
	local guid = SafeCall(UnitGUID, u);
	out("name=", name, "guid=", guid, "objectID=", ObjectID(u));
	out("gameObject=", SafeCall(UnitIsGameObject, u), "exists=", SafeCall(UnitExists, u), "dead=", SafeCall(UnitIsDead, u));
	local texture, atlas = ns.CursorTexture(u);
	out("cursor texture=", texture, "atlas=", atlas);
	local category, blocked = Classify(u, name);
	out("classified=", category, "blocked=", blocked, "footlocker=", IsFootlocker(u, name),
		"option=", db and db.sparkleFootlocker);
	out("skinnable=", SkinnableCorpse(u), "knowsSkinning=", KnowsProfession("skinning"));
	out("sparkle shown=", sparkle.frame and sparkle.frame:IsShown(), "category=", sparkle.category);
	out("corpse name=", sparkle.name and sparkle.name:IsShown() and sparkle.name:GetText(), "veiled=", veiledPlate ~= nil);
end

---------------------------------------------------------------------------
-- Interface for Options.lua
---------------------------------------------------------------------------

ns.SPARKLE_DEFAULTS = DEFAULTS;
ns.TINT_DEFAULT = TINT_DEFAULT;

-- Called at ADDON_LOADED with this addon's saved variables
function ns.SparkleInit(savedVariables)
	db = savedVariables;
	for key, value in pairs(DEFAULTS) do
		if db[key] == nil then
			db[key] = value;
		end
	end
	-- 2.2.4 and older had a checkbox (safeSelfCast); unticked means "off"
	if not SAFE_CAST_MODES[db.safeSelfCastMode] then
		if db.safeSelfCast == false then
			db.safeSelfCastMode, db.safeSelfCastAuto = "off", false;
		else
			db.safeSelfCastAuto = true;
		end
	end
	if db.safeSelfCastAuto == nil then
		db.safeSelfCastAuto = false;
	end
	ApplyAutoMode();
	if not SAFE_CAST_MODES[db.safeSelfCastMode] then
		db.safeSelfCastMode = "units";
	end
	db.safeSelfCast = db.safeSelfCastMode ~= "off";
	if db.hidePlate == nil then
		db.hidePlate = true;
	end
	-- test builds of 2.3.3/2.3.4 saved 75 % as the default; the default is 30 %
	if not db.tintDefault30 then
		if db.tintStrength == 75 then
			db.tintStrength = nil;
		end
		db.tintDefault30 = true;
	end
	UpdatePoller();
end

-- A sparkle checkbox changed (value: its new state)
function ns.SparkleOptionChanged(value)
	if not ready then
		return;
	end
	if value == true then
		wipe(playerOff); -- switching a sparkle on switches the interact key on again
	end
	Refresh(value == true);
	UpdatePoller();
end

-- The player picked a mode (dropdown, or the checkbox where there is no dropdown)
function ns.SafeSelfCastChanged()
	db.safeSelfCastAuto = false;
	if not SAFE_CAST_MODES[db.safeSelfCastMode] then
		db.safeSelfCastMode = "units";
	end
	db.safeSelfCast = db.safeSelfCastMode ~= "off";
	local mode = db.safeSelfCastMode;
	if paused and (mode == "off" or (mode == "combat" and paused == "unit")) then
		Resume();
	end
	backoff = 0;
end

-- "Leave service NPCs alone" or "Strict in cities" changed: a unit pause ends,
-- the next check pauses again if the new settings say so
function ns.SafeCastNPCOptionsChanged()
	if paused == "unit" and not InteractionWindowOpen() then
		Resume();
	end
	backoff = 0;
end

ns.SAFE_CAST_MODES = { "off", "combat", "units" };
ns.SAFE_CAST_NPC_FILTERS = { "all", "services", "traders", "none" }; -- least to most strict
ns.InteractionWindowOpen = InteractionWindowOpen; -- also used by IconHider.lua
ns.CategoryAvailable = CategoryAvailable;          -- Options.lua greys out herbs, ore and skinning

-- "Only your own professions" was switched, or a profession learned/unlearned
function ns.ProfessionsChanged()
	skinCache.guid = nil;
	if ready then
		Evaluate();
	end
end
function ns.SafeCastMode()
	return SafeCastMode();
end

function ns.HidePlateChanged()
	if db.hidePlate and sparkle.anchor then
		Veil(sparkle.anchor);
	else
		Unveil();
	end
end
