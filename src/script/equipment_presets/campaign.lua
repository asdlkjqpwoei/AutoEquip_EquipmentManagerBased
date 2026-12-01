local Campaign = {}

local CHARACTER = "CcoCampaignCharacter"
local RECORD = "CcoAncillaryRecord"
local CATEGORY = "AncillaryRecordContext.CategoryContext.Category"
local UNEQUIPPED = " && IsContextValid(CharacterEquippedToContext) == false"
local EMPTY_SLOT = 'AncillaryList.FirstContext(AncillaryRecordContext.Key == "")'
local item_definitions = {}

local function value(cqi, expression)
	return common.get_context_value(CHARACTER, tostring(cqi), expression)
end

local function char_value(character, expression)
	return value(character:command_queue_index(), expression)
end

function Campaign.is_local(character)
	return character
		and not character:is_null_interface()
		and character:faction():name() == cm:get_local_faction_name(true)
end

local function available(character)
	if
		not Campaign.is_local(character)
		or not character:is_alive()
		or character:is_wounded()
		or character:is_in_limbo()
	then
		return false
	end
	if character:character_type("general") then
		return cm:character_is_army_commander(character)
	end

	return char_value(character, "IsAgent") == true
end

function Campaign.character(cqi)
	local character = cqi and cm:get_character_by_cqi(cqi)
	if available(character) then
		return character
	end
end

function Campaign.local_turn()
	return cm:is_local_players_turn(true)
end

function Campaign.type_key(character)
	return character:character_subtype_key() .. "/" .. character:character_type_key()
end

function Campaign.name(character)
	local cqi = character:command_queue_index()
	return value(cqi, "Name") or character:character_subtype_key()
end

-- The caller has already resolved an available character.
function Campaign.can_share(character)
	local details = character:character_details()
	return not details:is_null_interface()
		and not details:is_unique()
		and char_value(character, "IsContextValid(AgentSubtypeRecordContext.UniqueAgentContext)") == false
end

function Campaign.other_characters(character)
	local list = character:faction():character_list()
	local matching = {}
	local key = Campaign.type_key(character)
	local current = character:command_queue_index()
	for i = 0, list:num_items() - 1 do
		local other = list:item_at(i)
		local id = other:command_queue_index()
		if
			id ~= current
			and Campaign.type_key(other) == key
			and available(other)
			and Campaign.can_share(other)
		then
			matching[#matching + 1] = id
		end
	end
	table.sort(matching)
	return matching
end

function Campaign.item(key)
	local item = item_definitions[key]
	if item then
		return item
	end

	local record = cco(RECORD, key)
	if not record or record:Call("Key") ~= key then
		return nil
	end

	local category = record:Call("CategoryContext.Category")
	if
		type(category) ~= "string"
		or category == ""
		or category == "mount"
		or record:Call("CategoryContext.IsHidden") ~= false
	then
		return nil
	end

	local subcategory = record:Call("SubcategoryContext.Subcategory")
	item = {
		key = key,
		name = record:Call("OnscreenName") or key,
		category = category,
		subcategory = subcategory,
		repeatable = subcategory == "banner" and not record:Call("UniqueToFaction") and not record:Call(
			"UniqueToWorld"
		),
		icon = record:Call("IconPath"),
		rarity = record:Call("FrameState"),
	}
	item_definitions[key] = item
	return item
end

function Campaign.limit(character, category)
	return char_value(
		character,
		"FactionContext.NumAncillariesAllowedPerCharacterForFaction(this, " .. string.format("%q", category) .. ")"
	) or 0
end

function Campaign.equipped_count(character, key)
	return char_value(
		character,
		"AncillaryList.Filter(AncillaryRecordContext.Key == " .. string.format("%q", key) .. ").Size"
	) or 0
end

function Campaign.equipped(character)
	local items, seen = {}, {}
	local size = char_value(character, "AncillaryList.Size") or 0
	for i = 0, size - 1 do
		local key = char_value(character, "AncillaryList.At(" .. i .. ").AncillaryRecordContext.Key")
		local item = key and Campaign.item(key)
		if item and (item.repeatable or not seen[key]) then
			items[#items + 1] = key
			seen[key] = true
		end
	end
	return items
end

local function slot(cqi, category, limit, wanted)
	local group = "AncillaryList.Filter(" .. CATEGORY .. " == " .. string.format("%q", category) .. ")"
	local size = value(cqi, group .. ".Size")
	if type(size) ~= "number" then
		return nil
	end

	-- Retain the requested number of copies before replacing any surplus gear.
	local kept = {}
	for i = 0, size - 1 do
		local target = group .. ".At(" .. i .. ")"
		local key = value(cqi, target .. ".AncillaryRecordContext.Key")
		if key then
			kept[key] = (kept[key] or 0) + 1
			if kept[key] > (wanted[key] or 0) then
				return target
			end
		end
	end
	if size < limit then
		return EMPTY_SLOT
	end
end

function Campaign.prepare(character, key, wanted)
	local item = Campaign.item(key)
	if not item then
		return "invalid_item"
	end
	if not character:can_equip_ancillary(key) then
		return "restricted"
	end

	local cqi = character:command_queue_index()
	local limit = Campaign.limit(character, item.category)
	if limit < 1 then
		return "slot_unavailable"
	end

	local target = slot(cqi, item.category, limit, wanted)
	if not target then
		return "slot_unavailable"
	end

	local filter = "AncillaryRecordContext.Key == " .. string.format("%q", key) .. UNEQUIPPED
	local spare = "FactionContext.AncillaryList.FirstContext(" .. filter .. ")"
	local valid = value(cqi, "IsContextValid(" .. spare .. ")")
	if valid == false then
		return "missing"
	end
	if valid ~= true then
		return "unusable"
	end
	if value(cqi, spare .. ".CanCharacterEquip(this)") == true then
		return "ready", spare .. ".EquipToCharacter(this, " .. target .. ")"
	end

	local eligible = "FactionContext.AncillaryList.Filter(" .. filter .. ")"
	local count = value(cqi, eligible .. ".Size") or 0
	for i = 1, count - 1 do
		local candidate = eligible .. ".At(" .. i .. ")"
		if value(cqi, candidate .. ".CanCharacterEquip(this)") == true then
			return "ready", candidate .. ".EquipToCharacter(this, " .. target .. ")"
		end
	end
	return "unusable"
end

function Campaign.equip(cqi, command)
	common.call_context_command(CHARACTER, tostring(cqi), command)
end

function Campaign.shop_available()
	return type(cost_calculation) == "function" and type(ancillary_is_available_to_faction) == "function"
end

function Campaign.quote(character, key)
	if not Campaign.shop_available() then
		return nil, "shop_missing"
	end

	local item = Campaign.item(key)
	local faction = character:faction()
	if not item or ancillary_is_available_to_faction(key, faction:name()) ~= true then
		return nil, "not_sold"
	end

	local record = cco(RECORD, key)
	if not record or record:Call("Key") ~= key then
		return nil, "not_sold"
	end
	if
		(record:Call("UniqueToFaction") and faction:ancillary_exists(key))
		or (record:Call("UniqueToWorld") and cm:model():world():ancillary_exists(key))
	then
		return nil, "restricted"
	end

	local ok, price = pcall(cost_calculation, record)
	if not ok or type(price) ~= "number" or price ~= price or price < 0 or price == math.huge then
		return nil, "shop_missing"
	end

	return price
end

function Campaign.buy(faction, key)
	-- Hand off to Equipment Manager's own transaction listener, including its MCT price modifier.
	CampaignUI.TriggerCampaignScriptEvent(faction:command_queue_index(), "xyz_buy_item:" .. key)
end

return Campaign
