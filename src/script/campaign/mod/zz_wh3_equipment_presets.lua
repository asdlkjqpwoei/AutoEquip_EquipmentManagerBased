if cm:is_multiplayer() then
	return
end

local Campaign = core:load_global_script("script/equipment_presets/campaign")
local Presets = core:load_global_script("script/equipment_presets/presets")
if not Campaign or not Presets then
	return
end

local presets = Presets.new(Campaign)
presets:register_save_callbacks()

local function StartAfterFirstTick()
	if not package.loaded.xyz_ancillary_panel or not Campaign.shop_available() then
		ModLog(
			"[AutoEquip_EquipmentManagerBased] Equipment Manager (!ancillary_panel.pack, Workshop 3253398688) "
				.. "is required and did not initialize. Enable it and reload the campaign."
		)
		return
	end

	local Ui = core:load_global_script("script/equipment_presets/ui")
	if not Ui then
		return
	end

	presets:start()
	Ui.start(presets, Campaign)
end

-- Equipment Manager exposes its price function and purchase listener on the first tick.
cm:add_post_first_tick_callback(StartAfterFirstTick)
