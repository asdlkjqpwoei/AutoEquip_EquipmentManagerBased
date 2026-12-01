local Library = {}
Library.__index = Library

local FILE = "auto_equip_local_presets.txt"
local BACKUP = FILE .. ".bak"
local HEADER = "Auto Equip Local\t1\t"
local NAME_LIMIT = 120

local function empty()
	return { next_id = 1, by_type = {}, imports = {} }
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

local function escape(value)
	return (value:gsub("[%%\t\r\n]", function(c)
		return string.format("%%%02X", c:byte())
	end))
end

local function preset_fields(key, name, items)
	local fields = { escape(key), escape(name) }
	for _, item in ipairs(items) do
		fields[#fields + 1] = escape(item)
	end
	return table.concat(fields, "\t")
end

local function decode(text)
	if not text then
		return
	end

	local next_id, records = text:match("^" .. HEADER .. "(%d+)\n(.*)END\n$")
	next_id = tonumber(next_id)
	if not next_id or next_id < 1 or (records ~= "" and records:sub(-1) ~= "\n") then
		return
	end

	local data, ids = empty(), {}
	data.next_id = next_id
	for line in records:gmatch("([^\n]*)\n") do
		local kind, id, fields = line:match("^([PI])\t(%d+)\t(.+)$")
		id = tonumber(id)
		if not id or id < 1 or id >= next_id then
			return
		end

		if kind == "I" then
			if data.imports[fields] then
				return
			end

			data.imports[fields] = id
		else
			if ids[id] then
				return
			end

			local values = {}
			for field in (fields .. "\t"):gmatch("(.-)\t") do
				if field == "" then
					return
				end

				values[#values + 1] = (
					field:gsub("%%(%x%x)", function(hex)
						return string.char(tonumber(hex, 16))
					end)
				)
			end
			if #values < 3 then
				return
			end

			local key, name = values[1], values[2]
			local items = {}
			for i = 3, #values do
				items[#items + 1] = values[i]
			end
			local list = data.by_type[key] or {}
			list[#list + 1] = { id = id, name = name, items = items }
			data.by_type[key], ids[id] = list, true
		end
	end
	return data
end

local function encode(data)
	local lines, types, imports = { HEADER .. data.next_id }, {}, {}
	for key in pairs(data.by_type) do
		types[#types + 1] = key
	end
	table.sort(types)
	for _, key in ipairs(types) do
		for _, preset in ipairs(data.by_type[key]) do
			lines[#lines + 1] = "P\t" .. preset.id .. "\t" .. preset_fields(key, preset.name, preset.items)
		end
	end
	for fields, id in pairs(data.imports) do
		imports[#imports + 1] = "I\t" .. id .. "\t" .. fields
	end
	table.sort(imports)
	for _, entry in ipairs(imports) do
		lines[#lines + 1] = entry
	end
	lines[#lines + 1] = "END\n"
	return table.concat(lines, "\n")
end

local function read_catalog(path)
	local file, problem, code = io.open(path, "rb")
	if not file then
		if code == 2 or (problem and problem:lower():match("no such file")) then
			return
		end

		return nil, nil, problem or "cannot open " .. path
	end

	local text, why = file:read("*a")
	file:close()
	local data = decode(text)
	if not data then
		return nil, nil, why or "invalid preset library in " .. path
	end

	return data, text
end

local function read_library()
	local data, contents, problem = read_catalog(FILE)
	if data then
		return data, contents, false
	end

	local backup, previous, backup_problem = read_catalog(BACKUP)
	if backup then
		return backup, previous, true
	end

	if problem or backup_problem then
		error(problem or backup_problem)
	end
	data = empty()
	return data, encode(data), false
end

function Library.open()
	local ok, data, contents, backup_current = pcall(read_library)
	if not ok then
		return nil, data
	end

	return setmetatable({ data = data, contents = contents, backup_current = backup_current }, Library)
end

local function write_file(path, contents)
	local file, problem = io.open(path, "wb")
	if not file then
		error(problem or "cannot open " .. path)
	end
	local written, write_error = file:write(contents)
	local closed, close_error = file:close()
	if not written or not closed then
		error(write_error or close_error or "cannot write " .. path)
	end
end

function Library:write()
	local contents = encode(self.data)
	return pcall(function()
		-- Keep one complete copy during each write, including when recovering from the backup.
		if not self.backup_current then
			write_file(BACKUP, self.contents)
		end
		self.backup_current = true
		write_file(FILE, contents)
		self.contents = contents
		self.backup_current = pcall(write_file, BACKUP, contents)
	end)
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

local function valid_preset(preset)
	if
		type(preset) ~= "table"
		or type(preset.name) ~= "string"
		or preset.name == ""
		or type(preset.items) ~= "table"
		or #preset.items == 0
	then
		return false
	end

	for _, key in ipairs(preset.items) do
		if type(key) ~= "string" or key == "" then
			return false
		end
	end
	return true
end

local function available_name(names, base)
	local name, number = base, 2
	while names[name] do
		local suffix = " (" .. number .. ")"
		local prefix = base
		while #prefix + #suffix > NAME_LIMIT do
			prefix = prefix:match("^(.*)[^\128-\191][\128-\191]*$") or ""
		end
		name, number = prefix .. suffix, number + 1
	end
	return name
end

function Library:import(by_type)
	local remapped, changed = {}, false
	for key, old_list in pairs(by_type) do
		if type(key) == "string" and key ~= "" and type(old_list) == "table" then
			local list, names = self:list(key), {}
			for _, preset in ipairs(list) do
				names[preset.name] = preset
			end
			local indices = {}
			for index, preset in ipairs(old_list) do
				if valid_preset(preset) then
					local fields = preset_fields(key, preset.name, preset.items)
					local id = self.data.imports[fields]
					if not id then
						local same_name = names[preset.name]
						if same_name and preset_fields(key, same_name.name, same_name.items) == fields then
							id = same_name.id
						else
							id = self.data.next_id
							self.data.next_id = id + 1
							local name = available_name(names, preset.name)
							local imported = { id = id, name = name, items = copy_items(preset.items) }
							list[#list + 1], names[name] = imported, imported
						end
						-- Keep this mapping after a rename or deletion so old saves can't restore it.
						self.data.imports[fields] = id
						changed = true
					end
					indices[index] = id
				end
			end
			self.data.by_type[key], remapped[key] = list, indices
		end
	end
	return remapped, changed
end

return Library
