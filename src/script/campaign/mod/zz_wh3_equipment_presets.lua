if cm:is_multiplayer() then
	return
end

local campaign = core:load_global_script("script/equipment_presets/campaign")
local Presets = core:load_global_script("script/equipment_presets/presets")
local ui = core:load_global_script("script/equipment_presets/ui")
if not campaign or not Presets or not ui then
	return
end

local presets = Presets.new(campaign)
presets:register()

local function initialize_on_first_tick()
	presets:initialize_library()
	presets.started = true
	ui.start(presets, campaign)
end

cm:add_first_tick_callback(initialize_on_first_tick)
