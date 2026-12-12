-- Data-only YAML for the preset libraries. Kept in each standalone pack under this versioned path.
local storage = {}
local escapes = { ['"'] = '"', ["\\"] = "\\", n = "\n", r = "\r", t = "\t", b = "\b", f = "\f" }
-- The campaign Lua runtime may omit math.huge.
local INFINITY = math.huge or 1 / 0

local function quote(value)
	return '"' .. value:gsub('[%z\1-\31\127"\\]', function(character)
		if character == '"' or character == "\\" then
			return "\\" .. character
		end
		return string.format("\\x%02X", character:byte())
	end) .. '"'
end

local function key_text(key)
	assert(type(key) == "string", "Invalid preset key")
	if key:match("^[a-z_][a-z0-9_]*$") and key ~= "true" and key ~= "false" and key ~= "null" then
		return key
	end
	return quote(key)
end

local function emit(value, prefix, indent, lines, depth)
	assert(depth <= 16, "Preset nesting is too deep")
	local kind = type(value)
	if kind == "string" then
		lines[#lines + 1] = prefix .. " " .. quote(value)
	elseif kind == "number" or kind == "boolean" then
		assert(kind ~= "number" or (value > -INFINITY and value < INFINITY and value == math.floor(value)),
			"Invalid preset number")
		lines[#lines + 1] = prefix .. " " .. tostring(value)
	else
		assert(kind == "table", "Unsupported preset value")
		local keys = {}
		for key in pairs(value) do
			keys[#keys + 1] = key
		end
		if #keys == 0 then
			lines[#lines + 1] = prefix == "" and "{}" or prefix .. " {}"
			return
		end

		if prefix ~= "" then
			lines[#lines + 1] = prefix
		end
		local sequence = type(keys[1]) == "number"
		if sequence then
			assert(storage.is_sequence(value), "Invalid preset sequence")
		end
		table.sort(keys)
		for _, key in ipairs(keys) do
			local child = indent .. (sequence and "-" or (key_text(key) .. ":"))
			emit(value[key], child, indent .. "  ", lines, depth + 1)
		end
	end
end

function storage.encode(data)
	assert(type(data) == "table", "Invalid preset document")
	local lines = {}
	emit(data, "", "", lines, 0)
	return table.concat(lines, "\n") .. "\n"
end

local function read_quoted(text)
	local parts, index = {}, 2
	-- WH3's string.sub uses character positions. Lua's string length and byte indices are UTF-8 bytes.
	while index <= #text do
		local byte = text:byte(index)
		if byte == 34 then
			local rest = {}
			for offset = index + 1, #text do
				rest[#rest + 1] = string.char(text:byte(offset))
			end
			return table.concat(parts), table.concat(rest)
		end

		local character = string.char(byte)
		if byte == 92 then
			index = index + 1
			local escape = text:byte(index)
			assert(escape, "Unclosed YAML escape")
			local escaped = string.char(escape)
			character = escapes[escaped]
			if escaped == "x" then
				local first, second = text:byte(index + 1, index + 2)
				assert(first and second, "Invalid YAML hex escape")
				local hex = string.char(first, second)
				assert(hex:match("^%x%x$"), "Invalid YAML hex escape")
				character = string.char(tonumber(hex, 16))
				index = index + 2
			end
			assert(character, "Invalid YAML escape")
		end
		parts[#parts + 1] = character
		index = index + 1
	end
	error("Unclosed YAML string")
end

local function mapping(text)
	if text:sub(1, 1) == '"' then
		local key, rest = read_quoted(text)
		local value = rest:match("^:%s*(.*)$")
		if value then
			return key, value
		end
		return
	end
	return text:match("^([%w_./%-]+):%s*(.*)$")
end

local function scalar(text)
	if text:sub(1, 1) == '"' then
		local value, rest = read_quoted(text)
		assert(rest:match("^%s*$") or rest:match("^%s+#"), "Unexpected text after YAML string")
		return value
	end

	text = text:gsub("%s+#.*$", ""):match("^(.-)%s*$")
	if text == "{}" or text == "[]" then
		return {}
	end
	if text == "true" or text == "false" then
		return text == "true"
	end
	if text:match("^-?%d+$") then
		local number = tonumber(text)
		assert(number and number > -INFINITY and number < INFINITY, "Invalid YAML number")
		return number
	end
	assert(text:match("^[%w_\128-\255][^:%[%]{}]*$"), "Unsupported YAML scalar")
	return text
end

local function parse_block(lines, index, indent, depth)
	assert(depth <= 16, "Preset nesting is too deep")
	local result = {}
	local sequence = lines[index].text:match("^%-%s") or lines[index].text == "-"
	while lines[index] and lines[index].indent == indent do
		local text = lines[index].text
		local key, entry
		if sequence then
			key = #result + 1
			entry = text == "-" and "" or text:match("^%-%s+(.*)$")
		else
			key, entry = mapping(text)
		end
		assert(key and entry and result[key] == nil, "Invalid or duplicate YAML entry on line " .. lines[index].number)
		index = index + 1

		if entry == "" or entry:match("^#") then
			assert(lines[index] and lines[index].indent > indent, "Missing YAML value for " .. tostring(key))
			result[key], index = parse_block(lines, index, lines[index].indent, depth + 1)
		else
			result[key] = scalar(entry)
		end
	end
	return result, index
end

function storage.decode(text)
	local lines = {}
	local ended = false
	text = text:gsub("^\239\187\191", "")
	local number = 0
	for raw in (text .. "\n"):gmatch("([^\n]*)\n") do
		number = number + 1
		local spaces, content = raw:gsub("\r$", ""):match("^( *)(.-)%s*$")
		if content ~= "" and content:sub(1, 1) ~= "#" then
			assert(not ended, "Unexpected text after the YAML document")
			if content == "..." and #spaces == 0 then
				ended = true
			elseif content ~= "---" or #lines ~= 0 or #spaces ~= 0 then
				local last = { indent = #spaces, text = content, number = number }
				lines[#lines + 1] = last
				local entry = content:match("^%-%s+(.*)$")
				if entry and mapping(entry) then
					last.text = "-"
					lines[#lines + 1] = { indent = #spaces + 2, text = entry, number = number }
				end
			end
		end
	end
	assert(lines[1] and lines[1].indent == 0, "Missing YAML document")
	if #lines == 1 and lines[1].text == "{}" then
		return {}
	end
	local result, index = parse_block(lines, 1, 0, 0)
	assert(index > #lines, "Inconsistent YAML indentation")
	return result
end

function storage.is_sequence(value, check)
	if type(value) ~= "table" then
		return false
	end
	local length = #value
	for key, item in pairs(value) do
		if type(key) ~= "number" or key < 1 or key > length or key % 1 ~= 0 or (check and not check(item)) then
			return false
		end
	end
	for i = 1, length do
		if value[i] == nil then
			return false
		end
	end
	return true
end

function storage.is_string(value)
	return type(value) == "string" and value ~= ""
end

function storage.read(path)
	local file, problem, code = io.open(path, "rb")
	if not file then
		if code == 2 or (problem and problem:lower():match("no such file")) then
			return nil
		end
		return nil, problem or "Cannot open " .. path
	end

	local text, read_error = file:read("*a")
	file:close()
	return text, not text and (read_error or "Cannot read " .. path) or nil
end

local function read_document(path, decode)
	local text, problem = storage.read(path)
	if not text then
		return nil, nil, problem
	end
	local ok, data = pcall(decode, text)
	if not ok or not data then
		return nil, nil, "Invalid preset file " .. path .. (not ok and (": " .. tostring(data)) or "")
	end
	return data, text
end

function storage.load(path, decode)
	local data, contents, problem = read_document(path, decode)
	if data then
		return data, contents, false
	end
	local backup, previous, backup_problem = read_document(path .. ".bak", decode)
	return backup, previous, backup ~= nil, problem or backup_problem
end

local function write_verified(path, text)
	local file, problem = io.open(path, "wb")
	if not file then
		return false, problem or "Cannot open " .. path
	end
	local written, write_error = file:write(text)
	local closed, close_error = file:close()
	if not written or not closed then
		return false, write_error or close_error or "Cannot write " .. path
	end
	if storage.read(path) ~= text then
		return false, "Could not verify " .. path
	end
	return true
end

function storage.save(path, contents, previous, recovered)
	-- Verify a complete backup before opening the main file for writing.
	if not recovered then
		local ok, problem = write_verified(path .. ".bak", previous or contents)
		if not ok then
			return false, problem
		end
	end
	return write_verified(path, contents)
end

local function normalize(path)
	return (path:gsub("\\", "/"):gsub("/+$", ""))
end

local function absolute(path, game)
	path = normalize(path)
	if path:match("^[a-zA-Z]:/") or path:sub(1, 1) == "/" then
		return path
	end
	return game .. "/" .. path
end

local function exists(path)
	local file = io.open(path, "rb")
	if file then
		file:close()
		return true
	end
	return false
end

local function manifest_root(manifest, name, game, data)
	if not manifest then
		return nil
	end
	local mod, directories = nil, { data }
	for directive, value in manifest:gmatch('([%a_]+)%s+"([^"]+)"%s*;') do
		if directive == "add_working_directory" then
			directories[#directories + 1] = absolute(value, game)
		elseif directive == "mod" then
			local candidate = normalize(value)
			local basename = candidate:match("([^/]+)$")
			if basename and basename:lower() == name:lower() then
				mod = candidate
			end
		end
	end
	if not mod then
		return nil
	end
	if mod:match("/") then
		local path = absolute(mod, game)
		if exists(path) then
			return path:match("^(.*)/[^/]+$")
		end
		return nil
	end
	for _, directory in ipairs(directories) do
		if exists(directory .. "/" .. name) then
			return directory
		end
	end
end

function storage.mod_root(pack_name, workshop_id)
	if not common or not common.vfs_working_directory then
		return "."
	end
	-- Relative disk paths start in the game folder. The VFS directory can be a Workshop folder.
	local game, data = ".", "data"

	local appdata = os.getenv("APPDATA")
	local ca = appdata and normalize(appdata) .. "/The Creative Assembly/"
	local manifest = ca and storage.read(ca .. "TWMM/games/wh3/used_mods.txt")
	local root = manifest_root(manifest, pack_name, game, data)
	if not root then
		root = manifest_root(storage.read(game .. "/used_mods.txt"), pack_name, game, data)
	end
	if not root and ca then
		root = manifest_root(storage.read(ca .. "Warhammer3/scripts/user.script.txt"), pack_name, game, data)
	end
	if root then
		return root
	end

	if exists(data .. "/" .. pack_name) then
		return data
	end
	local directory = common.vfs_working_directory()
	if type(directory) == "string" and directory ~= "" then
		local root = normalize(directory)
		if exists(root .. "/" .. pack_name) then
			return root
		end
	end
	if workshop_id then
		local workshop = "../../workshop/content/1142710/" .. workshop_id
		if exists(workshop .. "/" .. pack_name) then
			return workshop
		end
	end
	return nil, "Cannot locate the mod directory for " .. pack_name
end

return storage

