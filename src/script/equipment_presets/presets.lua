local Presets = {}
Presets.__index = Presets
local Library = core:load_global_script("script/equipment_presets/library")

local SAVE_KEY = "wh3_equipment_presets_v1"
local LOG_PREFIX = "[Auto Equip Local] "
local MATCHES_PER_CALLBACK = 8
local STEP_MS = 80
local MAX_WAIT_STEPS = 20

local function NewState()
	return { auto_buy = true, bindings = {} }
end

local function CopyItems(Items)
	local Copy = {}
	for i, Key in ipairs(Items) do
		Copy[i] = Key
	end
	return Copy
end

function Presets.new(Engine)
	return setmetatable({
		engine = Engine,
		state = NewState(),
		jobs = {},
		pending_recruits = {},
	}, Presets)
end

function Presets:initialize_library()
	local library, Problem = Library.open()
	self.library = library
	if not library then
		script_error(LOG_PREFIX .. tostring(Problem))
	end
end

function Presets:register_save_callbacks()
	local function SaveGameState(Context)
		cm:save_named_value(SAVE_KEY, self.state, Context)
	end

	cm:add_saving_game_callback(SaveGameState)

	local function LoadGameState(Context)
		local Saved = cm:load_named_value(SAVE_KEY, {}, Context)
		self.state = type(Saved) == "table" and Saved or NewState()
		self.state.auto_buy = self.state.auto_buy ~= false
		if type(self.state.bindings) ~= "table" then
			self.state.bindings = {}
		end
	end

	cm:add_loading_game_callback(LoadGameState)
end

function Presets:start()
	self:initialize_library()

	local function OnCharacterRecruited(Context)
		self:on_recruited(Context:character())
	end

	core:add_listener("wh3_equipment_presets_recruit", "CharacterRecruited", true, OnCharacterRecruited, true)
end

function Presets:list(Character)
	local Key = self.engine.type_key(Character)
	return self.library and self.library:list(Key) or {}
end

function Presets:save(Character, Index, Name, Items)
	if not self.library then
		return nil, "library_unavailable"
	end

	local Saved, Reason, Problem = self.library:save(self.engine.type_key(Character), Index, Name, Items)
	if Problem then
		script_error(LOG_PREFIX .. tostring(Problem))
	end
	return Saved, Reason
end

function Presets:delete(Character, Index)
	if not self.library then
		return nil, "library_unavailable"
	end

	local Key = self.engine.type_key(Character)
	local Preset, Reason, Problem = self.library:delete(Key, Index)
	if Problem then
		script_error(LOG_PREFIX .. tostring(Problem))
	end
	if not Preset then
		return nil, Reason
	end

	local Binding = self.state.bindings[Key]
	if Binding and Binding.preset_id == Preset.id then
		self.state.bindings[Key] = nil
	end
	return true
end

function Presets:binding(Character)
	local Binding = self.state.bindings[self.engine.type_key(Character)]
	if not Binding then
		return
	end

	for _, Preset in ipairs(self:list(Character)) do
		if Preset.id == Binding.preset_id then
			return Preset, Binding
		end
	end
end

function Presets:disable_binding(Character)
	self.state.bindings[self.engine.type_key(Character)] = nil
end

function Presets:is_busy()
	return self.active_job ~= nil
end

function Presets:apply(Cqi, Index, ApplyToType)
	local Engine = self.engine
	local Character = Engine.character(Cqi)
	local Preset = Character and self:list(Character)[Index]
	if not Preset then
		return false, "missing_preset"
	end
	if self:is_busy() then
		return false, "busy"
	end
	if not Engine.local_turn() then
		return false, "turn"
	end

	local Targets = { Cqi }
	if ApplyToType then
		if not Engine.can_share(Character) then
			return false, "unique"
		end

		local Key = Engine.type_key(Character)
		local Binding = { preset_id = Preset.id, seen = { [tostring(Cqi)] = true } }
		for _, Other in ipairs(Engine.other_characters(Character)) do
			Targets[#Targets + 1] = Other
			Binding.seen[tostring(Other)] = true
		end
		self.state.bindings[Key] = Binding
	end
	self:enqueue(Preset, Targets, false)
	return true
end

function Presets:on_recruited(Character)
	local Engine = self.engine
	if not Engine.is_local(Character) then
		return
	end

	local Cqi = Character:command_queue_index()
	local Id = tostring(Cqi)
	local Key = Engine.type_key(Character)
	local Preset, Binding = self:binding(Character)
	if not Preset or Binding.seen[Id] or self.pending_recruits[Id] then
		return
	end

	self.pending_recruits[Id] = true

	-- Recruitment may fire twice for one lord while the army is being created.
	local function ApplyBoundPresetToRecruit()
		self.pending_recruits[Id] = nil
		local Recruit = Engine.character(Cqi)
		if
			not Recruit
			or not Engine.can_share(Recruit)
			or not Engine.local_turn()
			or Engine.type_key(Recruit) ~= Key
			or self.state.bindings[Key] ~= Binding
			or Binding.seen[Id]
		then
			return
		end

		local Current = self:binding(Recruit)
		if Current then
			Binding.seen[Id] = true
			self:enqueue(Current, { Cqi }, true)
		end
	end

	cm:real_callback(ApplyBoundPresetToRecruit, 160)
end

local function WaitFor(Condition, Finish)
	local Attempts = 0

	local function Poll()
		local Ok, Met = pcall(Condition)
		if not Ok then
			script_error(LOG_PREFIX .. tostring(Met))
			Finish(false)
		elseif Met or Attempts >= MAX_WAIT_STEPS then
			Finish(Met)
		else
			Attempts = Attempts + 1
			cm:real_callback(Poll, STEP_MS)
		end
	end

	Poll()
end

function Presets:stop_buying(Job, Key, Price, Treasury)
	self.state.auto_buy = false
	Job.report.shortage = { key = Key, price = Price, treasury = Treasury }
	if self.on_shortage then
		local Ok, Failure = pcall(self.on_shortage, Job.report.shortage)
		if not Ok then
			script_error(LOG_PREFIX .. tostring(Failure))
		end
	end
end

function Presets:apply_item(Cqi, Key, Quantity, Wanted, Job, Finish, CheckedCharacter)
	local Engine = self.engine

	local function EquipFromPool(AllowPurchase, Character)
		Character = Character or Engine.character(Cqi)
		if not Character or not Engine.local_turn() then
			return Finish("turn")
		end

		local EquippedCount = Engine.equipped_count(Character, Key)
		if EquippedCount >= Quantity then
			return Finish("matched", Character)
		end

		local Status, Command = Engine.prepare(Character, Key, Wanted)
		if Status == "ready" then
			Engine.equip(Cqi, Command)
			return WaitFor(function()
				local Target = Engine.character(Cqi)
				return Target and Engine.equipped_count(Target, Key) > EquippedCount
			end, function(Equipped)
				Finish(Equipped and "equipped" or "equip_failed")
			end)
		end
		if Status ~= "missing" or not AllowPurchase or not self.state.auto_buy then
			return Finish(Status)
		end

		local Faction = Character:faction()
		local Price, Reason = Engine.quote(Character, Key)
		if not Price then
			return Finish(Reason)
		end
		if Faction:treasury() < Price then
			self:stop_buying(Job, Key, Price, Faction:treasury())
			return Finish("funds")
		end

		local Owned = Faction:num_ancillaries_owned(Key)
		Engine.buy(Faction, Key)
		WaitFor(function()
			return Faction:num_ancillaries_owned(Key) > Owned
		end, function(Purchased)
			if Purchased then
				Job.report.bought = Job.report.bought + 1
				Job.report.gold = Job.report.gold + Price
				local Ok, Failure = pcall(EquipFromPool, false)
				if not Ok then
					script_error(LOG_PREFIX .. tostring(Failure))
					Finish("equip_failed")
				end
				return
			end

			if Faction:treasury() < Price then
				self:stop_buying(Job, Key, Price, Faction:treasury())
				Finish("funds")
			else
				Finish("purchase_failed")
			end
		end)
	end

	EquipFromPool(true, CheckedCharacter)
end

function Presets:run_next()
	local Job = table.remove(self.jobs, 1)
	if not Job then
		return
	end

	self.active_job = Job

	local Wanted, Quantities = {}, {}
	for i, Key in ipairs(Job.items) do
		Wanted[Key] = (Wanted[Key] or 0) + 1
		Quantities[i] = Wanted[Key]
	end
	local TargetIndex, ItemIndex = 1, 1
	local Report = Job.report
	local Step

	local function Resume()
		Step(MATCHES_PER_CALLBACK)
	end

	Step = function(MatchesLeft, CheckedCharacter)
		local Cqi = Job.targets[TargetIndex]
		if not Cqi then
			self.active_job = nil
			self.last_report = Report
			if self.on_report then
				local Ok, Failure = pcall(self.on_report, Report)
				if not Ok then
					script_error(LOG_PREFIX .. tostring(Failure))
				end
			end
			self:run_next()
			return
		end

		local Key = Job.items[ItemIndex]
		local Finished = false

		local function Finish(Status, Character)
			if Finished then
				return
			end

			Finished = true
			if Status == "equipped" or Status == "matched" then
				Report[Status] = Report[Status] + 1
			else
				Report.skipped = Report.skipped + 1
				Report.issues[Status] = Report.issues[Status] or Key
			end
			ItemIndex = ItemIndex + 1
			if ItemIndex > #Job.items then
				ItemIndex = 1
				TargetIndex = TargetIndex + 1
			end
			-- Reuse the character only within this synchronous batch of matched items.
			local NextCqi = Job.targets[TargetIndex]
			if Status == "matched" and MatchesLeft > 1 and NextCqi then
				return Step(MatchesLeft - 1, NextCqi == Cqi and Character or nil)
			end

			cm:real_callback(Resume, 20)
		end

		local Ok, Failure = pcall(
			self.apply_item, self, Cqi, Key, Quantities[ItemIndex], Wanted, Job, Finish, CheckedCharacter
		)
		if not Ok then
			script_error(LOG_PREFIX .. tostring(Failure))
			Finish("equip_failed")
		end
	end
	Resume()
end

function Presets:enqueue(Preset, Targets, Recruited)
	self.jobs[#self.jobs + 1] = {
		targets = Targets,
		items = CopyItems(Preset.items),
		report = {
			name = Preset.name,
			recruited = Recruited,
			characters = #Targets,
			matched = 0,
			equipped = 0,
			bought = 0,
			gold = 0,
			skipped = 0,
			issues = {},
		},
	}
	if not self.active_job then
		self:run_next()
	end
end

return Presets
