local Campaign = {}

local CHARACTER = "CcoCampaignCharacter"
local RECORD = "CcoAncillaryRecord"
local CATEGORY = "AncillaryRecordContext.CategoryContext.Category"
local UNEQUIPPED = " && IsContextValid(CharacterEquippedToContext) == false"
local EMPTY_SLOT = 'AncillaryList.FirstContext(AncillaryRecordContext.Key == "")'
local INFINITY = math.huge or 1 / 0
local REPEATABLE_SUBCATEGORIES = {
	banner = true,
	banner_rune = true,
	engineering_rune = true,
	gift = true,
	mark = true,
	poison = true,
}
local ItemDefinitions = {}

local function Value(Cqi, Expression)
	return common.get_context_value(CHARACTER, tostring(Cqi), Expression)
end

local function CharValue(Character, Expression)
	return Value(Character:command_queue_index(), Expression)
end

function Campaign.is_local(Character)
	return Character
		and not Character:is_null_interface()
		and Character:faction():name() == cm:get_local_faction_name(true)
end

local function Available(Character)
	if
		not Campaign.is_local(Character)
		or not Character:is_alive()
		or Character:is_wounded()
		or Character:is_in_limbo()
	then
		return false
	end
	if Character:character_type("general") then
		return cm:character_is_army_commander(Character)
	end

	return CharValue(Character, "IsAgent") == true
end

function Campaign.character(Cqi)
	local Character = Cqi and cm:get_character_by_cqi(Cqi)
	if Available(Character) then
		return Character
	end
end

function Campaign.local_turn()
	return cm:is_local_players_turn(true)
end

function Campaign.type_key(Character)
	return Character:character_subtype_key() .. "/" .. Character:character_type_key()
end

function Campaign.name(Character)
	local Cqi = Character:command_queue_index()
	return Value(Cqi, "Name") or Character:character_subtype_key()
end

-- The caller has already resolved an available character.
function Campaign.can_share(Character)
	local Details = Character:character_details()
	return not Details:is_null_interface()
		and not Details:is_unique()
		and CharValue(Character, "IsContextValid(AgentSubtypeRecordContext.UniqueAgentContext)") == false
end

function Campaign.other_characters(Character)
	local List = Character:faction():character_list()
	local Matching = {}
	local Key = Campaign.type_key(Character)
	local Current = Character:command_queue_index()
	for i = 0, List:num_items() - 1 do
		local Other = List:item_at(i)
		local Id = Other:command_queue_index()
		if
			Id ~= Current
			and Campaign.type_key(Other) == Key
			and Available(Other)
			and Campaign.can_share(Other)
		then
			Matching[#Matching + 1] = Id
		end
	end
	table.sort(Matching)
	return Matching
end

function Campaign.item(Key)
	local Item = ItemDefinitions[Key]
	if Item then
		return Item
	end

	local Record = cco(RECORD, Key)
	if not Record or Record:Call("Key") ~= Key then
		return nil
	end

	local Category = Record:Call("CategoryContext.Category")
	if
		type(Category) ~= "string"
		or Category == ""
		or Category == "mount"
		or Record:Call("CategoryContext.IsHidden") ~= false
	then
		return nil
	end

	local Subcategory = Record:Call("SubcategoryContext.Subcategory")
	Item = {
		key = Key,
		name = Record:Call("OnscreenName") or Key,
		category = Category,
		subcategory = Subcategory,
		repeatable = REPEATABLE_SUBCATEGORIES[Subcategory] == true
			and not Record:Call("UniqueToFaction")
			and not Record:Call("UniqueToWorld"),
		icon = Record:Call("IconPath"),
		rarity = Record:Call("FrameState"),
	}
	ItemDefinitions[Key] = Item
	return Item
end

function Campaign.limit(Character, Category)
	return CharValue(
		Character,
		"FactionContext.NumAncillariesAllowedPerCharacterForFaction(this, " .. string.format("%q", Category) .. ")"
	) or 0
end

function Campaign.equipped_count(Character, Key)
	return CharValue(
		Character,
		"AncillaryList.Filter(AncillaryRecordContext.Key == " .. string.format("%q", Key) .. ").Size"
	) or 0
end

function Campaign.equipped(Character)
	local Items, Seen = {}, {}
	local Size = CharValue(Character, "AncillaryList.Size") or 0
	for i = 0, Size - 1 do
		local Key = CharValue(Character, "AncillaryList.At(" .. i .. ").AncillaryRecordContext.Key")
		local Item = Key and Campaign.item(Key)
		if Item and (Item.repeatable or not Seen[Key]) then
			Items[#Items + 1] = Key
			Seen[Key] = true
		end
	end
	return Items
end

local function Slot(Cqi, Category, Limit, Wanted)
	local Group = "AncillaryList.Filter(" .. CATEGORY .. " == " .. string.format("%q", Category) .. ")"
	local Size = Value(Cqi, Group .. ".Size")
	if type(Size) ~= "number" then
		return nil
	end

	-- Retain the requested number of copies before replacing any surplus gear.
	local Kept = {}
	for i = 0, Size - 1 do
		local Target = Group .. ".At(" .. i .. ")"
		local Key = Value(Cqi, Target .. ".AncillaryRecordContext.Key")
		if Key then
			Kept[Key] = (Kept[Key] or 0) + 1
			if Kept[Key] > (Wanted[Key] or 0) then
				return Target
			end
		end
	end
	if Size < Limit then
		return EMPTY_SLOT
	end
end

function Campaign.prepare(Character, Key, Wanted)
	local Item = Campaign.item(Key)
	if not Item then
		return "invalid_item"
	end
	if not Character:can_equip_ancillary(Key) then
		return "restricted"
	end

	local Cqi = Character:command_queue_index()
	local Limit = Campaign.limit(Character, Item.category)
	if Limit < 1 then
		return "slot_unavailable"
	end

	local Target = Slot(Cqi, Item.category, Limit, Wanted)
	if not Target then
		return "slot_unavailable"
	end

	local Filter = "AncillaryRecordContext.Key == " .. string.format("%q", Key) .. UNEQUIPPED
	local Scope = "(character = this) => {"
	local Eligible = "FactionContext.AncillaryList.FirstContext(" .. Filter .. " && CanCharacterEquip(character))"
	if Value(Cqi, Scope .. "IsContextValid(" .. Eligible .. ")}") == true then
		return "ready", Scope .. Eligible .. ".EquipToCharacter(character, " .. Target .. ")}"
	end
	local Spare = "FactionContext.AncillaryList.FirstContext(" .. Filter .. ")"
	if Value(Cqi, "IsContextValid(" .. Spare .. ")") == false then
		return "missing"
	end
	return "unusable"
end

function Campaign.equip(Cqi, Command)
	common.call_context_command(CHARACTER, tostring(Cqi), Command)
end

function Campaign.shop_available()
	return type(cost_calculation) == "function" and type(ancillary_is_available_to_faction) == "function"
end

function Campaign.quote(Character, Key)
	if not Campaign.shop_available() then
		return nil, "shop_missing"
	end

	local Item = Campaign.item(Key)
	local Faction = Character:faction()
	if not Item or ancillary_is_available_to_faction(Key, Faction:name()) ~= true then
		return nil, "not_sold"
	end

	local Record = cco(RECORD, Key)
	if not Record or Record:Call("Key") ~= Key then
		return nil, "not_sold"
	end
	if
		(Record:Call("UniqueToFaction") and Faction:ancillary_exists(Key))
		or (Record:Call("UniqueToWorld") and cm:model():world():ancillary_exists(Key))
	then
		return nil, "restricted"
	end

	local Ok, Price = pcall(cost_calculation, Record)
	if not Ok or type(Price) ~= "number" or Price ~= Price or Price < 0 or Price == INFINITY then
		return nil, "shop_missing"
	end

	return Price
end

function Campaign.buy(Faction, Key)
	-- Hand off to Equipment Manager's own transaction listener, including its MCT price modifier.
	CampaignUI.TriggerCampaignScriptEvent(Faction:command_queue_index(), "xyz_buy_item:" .. Key)
end

return Campaign
