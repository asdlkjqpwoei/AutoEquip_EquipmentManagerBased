local Presets = {}
Presets.__index = Presets
local Library = core:load_global_script("script/equipment_presets/library")

local SAVE_KEY = "wh3_equipment_presets_v1"
local LOG_PREFIX = "[Auto Equip Local] "
local MATCHES_PER_CALLBACK = 8
local STEP_MS = 80
local MAX_WAIT_STEPS = 20

local function new_state()
	return { auto_buy = true, bindings = {} }
end

local function copy_items(items)
	local copy = {}
	for i, key in ipairs(items) do
		copy[i] = key
	end
	return copy
end

function Presets.new(engine)
	return setmetatable({
		engine = engine,
		state = new_state(),
		jobs = {},
		pending_recruits = {},
	}, Presets)
end

function Presets:initialize_library()
	local library, problem = Library.open()
	if library and self.legacy_presets then
		local remapped, changed = library:import(self.legacy_presets)
		local saved = true
		if changed then
			saved, problem = library:write()
		end
		if saved then
			for key, binding in pairs(self.state.bindings) do
				if binding.index then
					local id = remapped[key] and remapped[key][binding.index]
					if id then
						binding.preset_id, binding.index = id, nil
					else
						self.state.bindings[key] = nil
					end
				end
			end
			self.legacy_presets = nil
		else
			library = nil
		end
	end
	self.library = library
	if not library then
		script_error(LOG_PREFIX .. tostring(problem))
	end
end

function Presets:register_save_callbacks()
	local function save_game_state(context)
		cm:save_named_value(SAVE_KEY, {
			auto_buy = self.state.auto_buy,
			bindings = self.state.bindings,
			by_type = self.legacy_presets,
		}, context)
	end

	cm:add_saving_game_callback(save_game_state)

	local function load_game_state(context)
		local saved = cm:load_named_value(SAVE_KEY, {}, context)
		self.state, self.legacy_presets = new_state(), nil
		if type(saved) == "table" then
			self.state.auto_buy = saved.auto_buy ~= false
			if type(saved.bindings) == "table" then
				self.state.bindings = saved.bindings
			end
			if type(saved.by_type) == "table" then
				self.legacy_presets = saved.by_type
			end
		end
	end

	cm:add_loading_game_callback(load_game_state)
end

function Presets:start()
	self:initialize_library()

	local function on_character_recruited(context)
		self:on_recruited(context:character())
	end

	core:add_listener("wh3_equipment_presets_recruit", "CharacterRecruited", true, on_character_recruited, true)
end

function Presets:list(character)
	local key = self.engine.type_key(character)
	if self.library then
		return self.library:list(key)
	end

	return self.legacy_presets and self.legacy_presets[key] or {}
end

function Presets:save(character, index, name, items)
	if not self.library then
		return nil, "library_unavailable"
	end

	local saved, reason, problem = self.library:save(self.engine.type_key(character), index, name, items)
	if problem then
		script_error(LOG_PREFIX .. tostring(problem))
	end
	return saved, reason
end

function Presets:delete(character, index)
	if not self.library then
		return nil, "library_unavailable"
	end

	local key = self.engine.type_key(character)
	local preset, reason, problem = self.library:delete(key, index)
	if problem then
		script_error(LOG_PREFIX .. tostring(problem))
	end
	if not preset then
		return nil, reason
	end

	local binding = self.state.bindings[key]
	if binding and binding.preset_id == preset.id then
		self.state.bindings[key] = nil
	end
	return true
end

function Presets:binding(character)
	local binding = self.state.bindings[self.engine.type_key(character)]
	if not binding then
		return
	end

	local list = self:list(character)
	if binding.index then
		return list[binding.index], binding
	end

	for _, preset in ipairs(list) do
		if preset.id == binding.preset_id then
			return preset, binding
		end
	end
end

function Presets:disable_binding(character)
	self.state.bindings[self.engine.type_key(character)] = nil
end

function Presets:is_busy()
	return self.active_job ~= nil
end

function Presets:apply(cqi, index, apply_to_type)
	local engine = self.engine
	local character = engine.character(cqi)
	local preset = character and self:list(character)[index]
	if not preset then
		return false, "missing_preset"
	end
	if self:is_busy() then
		return false, "busy"
	end
	if not engine.local_turn() then
		return false, "turn"
	end

	local targets = { cqi }
	if apply_to_type then
		if not engine.can_share(character) then
			return false, "unique"
		end

		local key = engine.type_key(character)
		local binding = { preset_id = preset.id, seen = { [tostring(cqi)] = true } }
		if self.legacy_presets then
			binding.index = index
		end
		for _, other in ipairs(engine.other_characters(character)) do
			targets[#targets + 1] = other
			binding.seen[tostring(other)] = true
		end
		self.state.bindings[key] = binding
	end
	self:enqueue(preset, targets, false)
	return true
end

function Presets:on_recruited(character)
	local engine = self.engine
	if not engine.is_local(character) then
		return
	end

	local cqi = character:command_queue_index()
	local id = tostring(cqi)
	local key = engine.type_key(character)
	local preset, binding = self:binding(character)
	if not preset or binding.seen[id] or self.pending_recruits[id] then
		return
	end

	self.pending_recruits[id] = true

	-- Recruitment may fire twice for one lord while the army is being created.
	local function apply_bound_preset_to_recruit()
		self.pending_recruits[id] = nil
		local recruit = engine.character(cqi)
		if
			not recruit
			or not engine.can_share(recruit)
			or not engine.local_turn()
			or engine.type_key(recruit) ~= key
			or self.state.bindings[key] ~= binding
			or binding.seen[id]
		then
			return
		end

		local current = self:binding(recruit)
		if current then
			binding.seen[id] = true
			self:enqueue(current, { cqi }, true)
		end
	end

	cm:real_callback(apply_bound_preset_to_recruit, 160)
end

local function wait_for(condition, finish)
	local attempts = 0

	local function poll()
		local ok, met = pcall(condition)
		if not ok then
			script_error(LOG_PREFIX .. tostring(met))
			finish(false)
		elseif met or attempts >= MAX_WAIT_STEPS then
			finish(met)
		else
			attempts = attempts + 1
			cm:real_callback(poll, STEP_MS)
		end
	end

	poll()
end

function Presets:stop_buying(job, key, price, treasury)
	self.state.auto_buy = false
	job.report.shortage = { key = key, price = price, treasury = treasury }
	if self.on_shortage then
		local ok, failure = pcall(self.on_shortage, job.report.shortage)
		if not ok then
			script_error(LOG_PREFIX .. tostring(failure))
		end
	end
end

function Presets:apply_item(cqi, key, quantity, wanted, job, finish, checked_character)
	local engine = self.engine

	local function equip_from_pool(allow_purchase, character)
		character = character or engine.character(cqi)
		if not character or not engine.local_turn() then
			return finish("turn")
		end

		local equipped_count = engine.equipped_count(character, key)
		if equipped_count >= quantity then
			return finish("matched", character)
		end

		local status, command = engine.prepare(character, key, wanted)
		if status == "ready" then
			engine.equip(cqi, command)
			return wait_for(function()
				local target = engine.character(cqi)
				return target and engine.equipped_count(target, key) > equipped_count
			end, function(equipped)
				finish(equipped and "equipped" or "equip_failed")
			end)
		end
		if status ~= "missing" or not allow_purchase or not self.state.auto_buy then
			return finish(status)
		end

		local faction = character:faction()
		local price, reason = engine.quote(character, key)
		if not price then
			return finish(reason)
		end
		if faction:treasury() < price then
			self:stop_buying(job, key, price, faction:treasury())
			return finish("funds")
		end

		local owned = faction:num_ancillaries_owned(key)
		engine.buy(faction, key)
		wait_for(function()
			return faction:num_ancillaries_owned(key) > owned
		end, function(purchased)
			if purchased then
				job.report.bought = job.report.bought + 1
				job.report.gold = job.report.gold + price
				local ok, failure = pcall(equip_from_pool, false)
				if not ok then
					script_error(LOG_PREFIX .. tostring(failure))
					finish("equip_failed")
				end
				return
			end

			if faction:treasury() < price then
				self:stop_buying(job, key, price, faction:treasury())
				finish("funds")
			else
				finish("purchase_failed")
			end
		end)
	end

	equip_from_pool(true, checked_character)
end

function Presets:run_next()
	local job = table.remove(self.jobs, 1)
	if not job then
		return
	end

	self.active_job = job

	local wanted, quantities = {}, {}
	for i, key in ipairs(job.items) do
		wanted[key] = (wanted[key] or 0) + 1
		quantities[i] = wanted[key]
	end
	local target_index, item_index = 1, 1
	local report = job.report
	local step

	local function resume()
		step(MATCHES_PER_CALLBACK)
	end

	step = function(matches_left, checked_character)
		local cqi = job.targets[target_index]
		if not cqi then
			self.active_job = nil
			self.last_report = report
			if self.on_report then
				local ok, failure = pcall(self.on_report, report)
				if not ok then
					script_error(LOG_PREFIX .. tostring(failure))
				end
			end
			self:run_next()
			return
		end

		local key = job.items[item_index]
		local finished = false

		local function finish(status, character)
			if finished then
				return
			end

			finished = true
			if status == "equipped" or status == "matched" then
				report[status] = report[status] + 1
			else
				report.skipped = report.skipped + 1
				report.issues[status] = report.issues[status] or key
			end
			item_index = item_index + 1
			if item_index > #job.items then
				item_index = 1
				target_index = target_index + 1
			end
			-- Reuse the character only within this synchronous batch of matched items.
			local next_cqi = job.targets[target_index]
			if status == "matched" and matches_left > 1 and next_cqi then
				return step(matches_left - 1, next_cqi == cqi and character or nil)
			end

			cm:real_callback(resume, 20)
		end

		local ok, failure = pcall(
			self.apply_item, self, cqi, key, quantities[item_index], wanted, job, finish, checked_character
		)
		if not ok then
			script_error(LOG_PREFIX .. tostring(failure))
			finish("equip_failed")
		end
	end
	resume()
end

function Presets:enqueue(preset, targets, recruited)
	self.jobs[#self.jobs + 1] = {
		targets = targets,
		items = copy_items(preset.items),
		report = {
			name = preset.name,
			recruited = recruited,
			characters = #targets,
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
