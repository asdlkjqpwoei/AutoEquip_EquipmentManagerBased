local Library = {}
Library.__index = Library

local Storage = core:load_global_script("script/preset_storage/v1")
local YAML_FILE = "auto_equip_local_presets.yaml"
local NAME_LIMIT = 120

local function Empty()
	return { version = 1, next_id = 1, by_type = {} }
end

local function CopyItems(Items)
	local Copy = {}
	for i, Key in ipairs(Items) do
		Copy[i] = Key
	end
	return Copy
end

local function CleanName(Name)
	return (Name:gsub("[%z\1-\31\127%[%]]", ""):match("^%s*(.-)%s*$"))
end

local function ValidPreset(Preset)
	return type(Preset) == "table" and Storage.is_string(Preset.name)
		and Storage.is_sequence(Preset.items, Storage.is_string) and #Preset.items > 0
end

local function DecodeYaml(Text)
	local Data = Storage.decode(Text)
	local NextId = Data.next_id
	assert(Data.version == 1 and type(Data.by_type) == "table", "Invalid equipment preset structure")
	assert(type(NextId) == "number" and NextId >= 1 and NextId % 1 == 0, "Invalid next equipment preset ID")

	local function ValidId(Id)
		return type(Id) == "number" and Id >= 1 and Id < NextId and Id % 1 == 0
	end

	local Ids = {}
	for Key, List in pairs(Data.by_type) do
		assert(Storage.is_string(Key) and Storage.is_sequence(List, ValidPreset), "Invalid equipment preset list")
		for _, Preset in ipairs(List) do
			assert(ValidId(Preset.id) and not Ids[Preset.id], "Invalid or duplicate equipment preset ID")
			Ids[Preset.id] = true
		end
	end
	return Data
end

function Library.open(Path)
	if not Path then
		local Root, Problem = Storage.mod_root("AutoEquip_EquipmentManagerBased.pack", "3849018123")
		if not Root then
			return nil, Problem
		end
		Path = Root .. "/" .. YAML_FILE
	end

	local Data, Contents, _, Problem = Storage.load(Path, DecodeYaml)
	if not Data and Problem then
		return nil, Problem
	end

	return setmetatable({ data = Data or Empty(), path = Path, contents = Contents }, Library)
end

function Library:write()
	local Current, Previous, Recovered, Problem = Storage.load(self.path, DecodeYaml)
	if not Current and Problem then
		return false, Problem
	end
	if Previous ~= self.contents then
		return false, "The equipment preset file changed since it was opened"
	end

	local Contents = Storage.encode(self.data)
	local Ok, WriteError = Storage.save(self.path, Contents, Previous, Recovered)
	if Ok then
		self.contents = Contents
	end
	return Ok, WriteError
end

function Library:list(Key)
	return self.data.by_type[Key] or {}
end

function Library:save(Key, Index, Name, Items)
	Name = CleanName(Name)
	if Name == "" or #Name > NAME_LIMIT then
		return nil, "bad_name"
	end
	if #Items == 0 then
		return nil, "empty"
	end

	local List = self:list(Key)
	if Index and not List[Index] then
		return nil, "missing_preset"
	end

	for i, Preset in ipairs(List) do
		if i ~= Index and Preset.name == Name then
			return nil, "name_exists"
		end
	end

	Index = Index or #List + 1
	local Previous, NextId = List[Index], self.data.next_id
	local Id = Previous and Previous.id or NextId
	if not Previous then
		self.data.next_id = NextId + 1
	end
	self.data.by_type[Key] = List
	List[Index] = { id = Id, name = Name, items = CopyItems(Items) }
	local Ok, Problem = self:write()
	if Ok then
		return Index
	end

	List[Index], self.data.next_id = Previous, NextId
	return nil, "library_write_failed", Problem
end

function Library:delete(Key, Index)
	local List = self:list(Key)
	if not Index or not List[Index] then
		return nil, "missing_preset"
	end

	local Preset = table.remove(List, Index)
	local Ok, Problem = self:write()
	if Ok then
		return Preset
	end

	table.insert(List, Index, Preset)
	return nil, "library_write_failed", Problem
end

return Library
