if cm:is_multiplayer() then
	return
end

local campaign = core:load_global_script("script/equipment_presets/campaign")
local Presets = core:load_global_script("script/equipment_presets/presets")
if not campaign or not Presets then
	return
end

local presets = Presets.new(campaign)
presets:register_save_callbacks()

local function start_after_first_tick()
	if not package.loaded.xyz_ancillary_panel or not campaign.shop_available() then
		ModLog(
			"[AutoEquip_EquipmentManagerBased] Equipment Manager (!ancillary_panel.pack, Workshop 3253398688) "
				.. "is required and did not initialize. Enable it and reload the campaign."
		)
		return
	end

	local ui = core:load_global_script("script/equipment_presets/ui")
	if not ui then
		return
	end

	presets:start()
	ui.start(presets, campaign)
end

-- Equipment Manager exposes its price function and purchase listener on the first tick.
cm:add_post_first_tick_callback(start_after_first_tick)
