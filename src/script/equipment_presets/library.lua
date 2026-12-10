local Library = {}
Library.__index = Library

local storage = core:load_global_script("script/preset_storage/v1")
local YAML_FILE = "auto_equip_local_presets.yaml"
local NAME_LIMIT = 120

local function empty()
	return { version = 1, next_id = 1, by_type = {} }
end

local function copy_items(items)
	local copy = {}
	for i, key in ipairs(items) do
		copy[i] = key
	end
	return copy
end

local function clean_name(name)
	return (name:gsub("[%z\1-\31\127%[%]]", ""):match("^%s*(.-)%s*$"))
end

local function valid_preset(preset)
	return type(preset) == "table" and storage.is_string(preset.name)
		and storage.is_sequence(preset.items, storage.is_string) and #preset.items > 0
end

local function decode_yaml(text)
	local data = storage.decode(text)
	local next_id = data.next_id
	assert(data.version == 1 and type(data.by_type) == "table", "Invalid equipment preset structure")
	assert(type(next_id) == "number" and next_id >= 1 and next_id % 1 == 0, "Invalid next equipment preset ID")

	local function valid_id(id)
		return type(id) == "number" and id >= 1 and id < next_id and id % 1 == 0
	end

	local ids = {}
	for key, list in pairs(data.by_type) do
		assert(storage.is_string(key) and storage.is_sequence(list, valid_preset), "Invalid equipment preset list")
		for _, preset in ipairs(list) do
			assert(valid_id(preset.id) and not ids[preset.id], "Invalid or duplicate equipment preset ID")
			ids[preset.id] = true
		end
	end
	return data
end

function Library.open(path)
	if not path then
		local root, problem = storage.mod_root("AutoEquip_EquipmentManagerBased.pack", "3849018123")
		if not root then
			return nil, problem
		end
		path = root .. "/" .. YAML_FILE
	end

	local data, contents, _, problem = storage.load(path, decode_yaml)
	if not data and problem then
		return nil, problem
	end

	return setmetatable({ data = data or empty(), path = path, contents = contents }, Library)
end

function Library:write()
	local current, previous, recovered, problem = storage.load(self.path, decode_yaml)
	if not current and problem then
		return false, problem
	end
	if previous ~= self.contents then
		return false, "The equipment preset file changed since it was opened"
	end

	local contents = storage.encode(self.data)
	local ok, write_error = storage.save(self.path, contents, previous, recovered)
	if ok then
		self.contents = contents
	end
	return ok, write_error
end

function Library:list(key)
	return self.data.by_type[key] or {}
end

function Library:save(key, index, name, items)
	name = clean_name(name)
	if name == "" or #name > NAME_LIMIT then
		return nil, "bad_name"
	end
	if #items == 0 then
		return nil, "empty"
	end

	local list = self:list(key)
	if index and not list[index] then
		return nil, "missing_preset"
	end

	for i, preset in ipairs(list) do
		if i ~= index and preset.name == name then
			return nil, "name_exists"
		end
	end

	index = index or #list + 1
	local previous, next_id = list[index], self.data.next_id
	local id = previous and previous.id or next_id
	if not previous then
		self.data.next_id = next_id + 1
	end
	self.data.by_type[key] = list
	list[index] = { id = id, name = name, items = copy_items(items) }
	local ok, problem = self:write()
	if ok then
		return index
	end

	list[index], self.data.next_id = previous, next_id
	return nil, "library_write_failed", problem
end

function Library:delete(key, index)
	local list = self:list(key)
	if not index or not list[index] then
		return nil, "missing_preset"
	end

	local preset = table.remove(list, index)
	local ok, problem = self:write()
	if ok then
		return preset
	end

	table.insert(list, index, preset)
	return nil, "library_write_failed", problem
end

return Library
