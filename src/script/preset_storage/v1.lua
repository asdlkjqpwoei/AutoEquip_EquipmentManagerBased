-- Data-only YAML for the preset libraries. Kept in each standalone pack under this versioned path.
local Storage = {}
local Escapes = { ['"'] = '"', ["\\"] = "\\", n = "\n", r = "\r", t = "\t", b = "\b", f = "\f" }
-- The campaign Lua runtime may omit math.huge.
local INFINITY = math.huge or 1 / 0

local function Quote(Value)
	return '"' .. Value:gsub('[%z\1-\31\127"\\]', function(Character)
		if Character == '"' or Character == "\\" then
			return "\\" .. Character
		end
		return string.format("\\x%02X", Character:byte())
	end) .. '"'
end

local function KeyText(Key)
	assert(type(Key) == "string", "Invalid preset key")
	if Key:match("^[a-z_][a-z0-9_]*$") and Key ~= "true" and Key ~= "false" and Key ~= "null" then
		return Key
	end
	return Quote(Key)
end

local function Emit(Value, Prefix, Indent, Lines, Depth)
	assert(Depth <= 16, "Preset nesting is too deep")
	local Kind = type(Value)
	if Kind == "string" then
		Lines[#Lines + 1] = Prefix .. " " .. Quote(Value)
	elseif Kind == "number" or Kind == "boolean" then
		assert(Kind ~= "number" or (Value > -INFINITY and Value < INFINITY and Value == math.floor(Value)),
			"Invalid preset number")
		Lines[#Lines + 1] = Prefix .. " " .. tostring(Value)
	else
		assert(Kind == "table", "Unsupported preset value")
		local Keys = {}
		for Key in pairs(Value) do
			Keys[#Keys + 1] = Key
		end
		if #Keys == 0 then
			Lines[#Lines + 1] = Prefix == "" and "{}" or Prefix .. " {}"
			return
		end

		if Prefix ~= "" then
			Lines[#Lines + 1] = Prefix
		end
		local Sequence = type(Keys[1]) == "number"
		if Sequence then
			assert(Storage.is_sequence(Value), "Invalid preset sequence")
		end
		table.sort(Keys)
		for _, Key in ipairs(Keys) do
			local Child = Indent .. (Sequence and "-" or (KeyText(Key) .. ":"))
			Emit(Value[Key], Child, Indent .. "  ", Lines, Depth + 1)
		end
	end
end

function Storage.encode(Data)
	assert(type(Data) == "table", "Invalid preset document")
	local Lines = {}
	Emit(Data, "", "", Lines, 0)
	return table.concat(Lines, "\n") .. "\n"
end

local function ReadQuoted(Text)
	local Parts, Index = {}, 2
	-- WH3's string.sub uses character positions. Lua's string length and byte indices are UTF-8 bytes.
	while Index <= #Text do
		local Byte = Text:byte(Index)
		if Byte == 34 then
			local Rest = {}
			for Offset = Index + 1, #Text do
				Rest[#Rest + 1] = string.char(Text:byte(Offset))
			end
			return table.concat(Parts), table.concat(Rest)
		end

		local Character = string.char(Byte)
		if Byte == 92 then
			Index = Index + 1
			local Escape = Text:byte(Index)
			assert(Escape, "Unclosed YAML escape")
			local Escaped = string.char(Escape)
			Character = Escapes[Escaped]
			if Escaped == "x" then
				local First, Second = Text:byte(Index + 1, Index + 2)
				assert(First and Second, "Invalid YAML hex escape")
				local Hex = string.char(First, Second)
				assert(Hex:match("^%x%x$"), "Invalid YAML hex escape")
				Character = string.char(tonumber(Hex, 16))
				Index = Index + 2
			end
			assert(Character, "Invalid YAML escape")
		end
		Parts[#Parts + 1] = Character
		Index = Index + 1
	end
	error("Unclosed YAML string")
end

local function Mapping(Text)
	if Text:sub(1, 1) == '"' then
		local Key, Rest = ReadQuoted(Text)
		local Value = Rest:match("^:%s*(.*)$")
		if Value then
			return Key, Value
		end
		return
	end
	return Text:match("^([%w_./%-]+):%s*(.*)$")
end

local function Scalar(Text)
	if Text:sub(1, 1) == '"' then
		local Value, Rest = ReadQuoted(Text)
		assert(Rest:match("^%s*$") or Rest:match("^%s+#"), "Unexpected text after YAML string")
		return Value
	end

	Text = Text:gsub("%s+#.*$", ""):match("^(.-)%s*$")
	if Text == "{}" or Text == "[]" then
		return {}
	end
	if Text == "true" or Text == "false" then
		return Text == "true"
	end
	if Text:match("^-?%d+$") then
		local Number = tonumber(Text)
		assert(Number and Number > -INFINITY and Number < INFINITY, "Invalid YAML number")
		return Number
	end
	assert(Text:match("^[%w_\128-\255][^:%[%]{}]*$"), "Unsupported YAML scalar")
	return Text
end

local function ParseBlock(Lines, Index, Indent, Depth)
	assert(Depth <= 16, "Preset nesting is too deep")
	local Result = {}
	local Sequence = Lines[Index].text:match("^%-%s") or Lines[Index].text == "-"
	while Lines[Index] and Lines[Index].indent == Indent do
		local Text = Lines[Index].text
		local Key, Entry
		if Sequence then
			Key = #Result + 1
			Entry = Text == "-" and "" or Text:match("^%-%s+(.*)$")
		else
			Key, Entry = Mapping(Text)
		end
		assert(Key and Entry and Result[Key] == nil, "Invalid or duplicate YAML entry on line " .. Lines[Index].number)
		Index = Index + 1

		if Entry == "" or Entry:match("^#") then
			assert(Lines[Index] and Lines[Index].indent > Indent, "Missing YAML value for " .. tostring(Key))
			Result[Key], Index = ParseBlock(Lines, Index, Lines[Index].indent, Depth + 1)
		else
			Result[Key] = Scalar(Entry)
		end
	end
	return Result, Index
end

function Storage.decode(Text)
	local Lines = {}
	local Ended = false
	Text = Text:gsub("^\239\187\191", "")
	local Number = 0
	for Raw in (Text .. "\n"):gmatch("([^\n]*)\n") do
		Number = Number + 1
		local Spaces, Content = Raw:gsub("\r$", ""):match("^( *)(.-)%s*$")
		if Content ~= "" and Content:sub(1, 1) ~= "#" then
			assert(not Ended, "Unexpected text after the YAML document")
			if Content == "..." and #Spaces == 0 then
				Ended = true
			elseif Content ~= "---" or #Lines ~= 0 or #Spaces ~= 0 then
				local Last = { indent = #Spaces, text = Content, number = Number }
				Lines[#Lines + 1] = Last
				local Entry = Content:match("^%-%s+(.*)$")
				if Entry and Mapping(Entry) then
					Last.text = "-"
					Lines[#Lines + 1] = { indent = #Spaces + 2, text = Entry, number = Number }
				end
			end
		end
	end
	assert(Lines[1] and Lines[1].indent == 0, "Missing YAML document")
	if #Lines == 1 and Lines[1].text == "{}" then
		return {}
	end
	local Result, Index = ParseBlock(Lines, 1, 0, 0)
	assert(Index > #Lines, "Inconsistent YAML indentation")
	return Result
end

function Storage.is_sequence(Value, Check)
	if type(Value) ~= "table" then
		return false
	end
	local Length = #Value
	for Key, Item in pairs(Value) do
		if type(Key) ~= "number" or Key < 1 or Key > Length or Key % 1 ~= 0 or (Check and not Check(Item)) then
			return false
		end
	end
	for i = 1, Length do
		if Value[i] == nil then
			return false
		end
	end
	return true
end

function Storage.is_string(Value)
	return type(Value) == "string" and Value ~= ""
end

function Storage.read(Path)
	local File, Problem, Code = io.open(Path, "rb")
	if not File then
		if Code == 2 or (Problem and Problem:lower():match("no such file")) then
			return nil
		end
		return nil, Problem or "Cannot open " .. Path
	end

	local Text, ReadError = File:read("*a")
	File:close()
	return Text, not Text and (ReadError or "Cannot read " .. Path) or nil
end

local function ReadDocument(Path, Decode)
	local Text, Problem = Storage.read(Path)
	if not Text then
		return nil, nil, Problem
	end
	local Ok, Data = pcall(Decode, Text)
	if not Ok or not Data then
		return nil, nil, "Invalid preset file " .. Path .. (not Ok and (": " .. tostring(Data)) or "")
	end
	return Data, Text
end

function Storage.load(Path, Decode)
	local Data, Contents, Problem = ReadDocument(Path, Decode)
	if Data then
		return Data, Contents, false
	end
	local Backup, Previous, BackupProblem = ReadDocument(Path .. ".bak", Decode)
	return Backup, Previous, Backup ~= nil, Problem or BackupProblem
end

local function WriteVerified(Path, Text)
	local File, Problem = io.open(Path, "wb")
	if not File then
		return false, Problem or "Cannot open " .. Path
	end
	local Written, WriteError = File:write(Text)
	local Closed, CloseError = File:close()
	if not Written or not Closed then
		return false, WriteError or CloseError or "Cannot write " .. Path
	end
	if Storage.read(Path) ~= Text then
		return false, "Could not verify " .. Path
	end
	return true
end

function Storage.save(Path, Contents, Previous, Recovered)
	-- Verify a complete backup before opening the main file for writing.
	if not Recovered then
		local Ok, Problem = WriteVerified(Path .. ".bak", Previous or Contents)
		if not Ok then
			return false, Problem
		end
	end
	return WriteVerified(Path, Contents)
end

local function Normalize(Path)
	return (Path:gsub("\\", "/"):gsub("/+$", ""))
end

local function Absolute(Path, Game)
	Path = Normalize(Path)
	if Path:match("^[a-zA-Z]:/") or Path:sub(1, 1) == "/" then
		return Path
	end
	return Game .. "/" .. Path
end

local function Exists(Path)
	local File = io.open(Path, "rb")
	if File then
		File:close()
		return true
	end
	return false
end

local function ManifestRoot(Manifest, Name, Game, Data)
	if not Manifest then
		return nil
	end
	local Mod, Directories = nil, { Data }
	for Directive, Value in Manifest:gmatch('([%a_]+)%s+"([^"]+)"%s*;') do
		if Directive == "add_working_directory" then
			Directories[#Directories + 1] = Absolute(Value, Game)
		elseif Directive == "mod" then
			local Candidate = Normalize(Value)
			local Basename = Candidate:match("([^/]+)$")
			if Basename and Basename:lower() == Name:lower() then
				Mod = Candidate
			end
		end
	end
	if not Mod then
		return nil
	end
	if Mod:match("/") then
		local Path = Absolute(Mod, Game)
		if Exists(Path) then
			return Path:match("^(.*)/[^/]+$")
		end
		return nil
	end
	for _, Directory in ipairs(Directories) do
		if Exists(Directory .. "/" .. Name) then
			return Directory
		end
	end
end

function Storage.mod_root(PackName, WorkshopId)
	if not common or not common.vfs_working_directory then
		return "."
	end
	-- Relative disk paths start in the game folder. The VFS directory can be a Workshop folder.
	local Game, Data = ".", "data"

	local Appdata = os.getenv("APPDATA")
	local Ca = Appdata and Normalize(Appdata) .. "/The Creative Assembly/"
	local Manifest = Ca and Storage.read(Ca .. "TWMM/games/wh3/used_mods.txt")
	local Root = ManifestRoot(Manifest, PackName, Game, Data)
	if not Root then
		Root = ManifestRoot(Storage.read(Game .. "/used_mods.txt"), PackName, Game, Data)
	end
	if not Root and Ca then
		Root = ManifestRoot(Storage.read(Ca .. "Warhammer3/scripts/user.script.txt"), PackName, Game, Data)
	end
	if Root then
		return Root
	end

	if Exists(Data .. "/" .. PackName) then
		return Data
	end
	local Directory = common.vfs_working_directory()
	if type(Directory) == "string" and Directory ~= "" then
		local Root = Normalize(Directory)
		if Exists(Root .. "/" .. PackName) then
			return Root
		end
	end
	if WorkshopId then
		local Workshop = "../../workshop/content/1142710/" .. WorkshopId
		if Exists(Workshop .. "/" .. PackName) then
			return Workshop
		end
	end
	return nil, "Cannot locate the mod directory for " .. PackName
end

return Storage

