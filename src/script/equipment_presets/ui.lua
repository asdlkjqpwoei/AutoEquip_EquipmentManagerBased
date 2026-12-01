local UI = {}
local Localization = core:load_global_script("script/equipment_presets/localization")

local MOD_NAME = "Auto Equip Local"
local EDITOR_TITLE = "Auto Equip with Equipment Manager"
local PREFIX = "wh3_ep_"
local SHOP_PANEL = "ancillary_panel"
local SHOP_BUTTON = "xyz_button_ancillary"
local SHOP_CLOSE = "xx_button_close"
local SHOP_ITEM_PREFIX = "CcoAncillaryRecord"
local CHARACTER_PANEL = "character_details_panel"
local CHARACTER = "CcoCampaignCharacter"
local SHEET_BUTTON = PREFIX .. "sheet_open"
local SHEET_REFRESH = PREFIX .. "sheet_refresh"
local PAGE_SIZE = 7
local TEXT_BUTTON = "ui/templates/square_medium_text_button.twui.xml"
local LABEL = "ui/equipment_presets/label.twui.xml"
local PREVIOUS = "ui/templates/cycle_button_arrow_previous.twui.xml"
local NEXT = "ui/templates/cycle_button_arrow_next.twui.xml"
local REMOVE = "ui/templates/round_extra_small_button.twui.xml"
local FRAME = "ui/skins/default/equipment_items_frame"
local RARITIES = { common = true, uncommon = true, rare = true, legendary = true, crafted = true }

local function root()
	return core:get_ui_root()
end

local function child(parent, id)
	local address = parent and parent:Find(id)
	if address then
		return UIComponent(address)
	end
end

local function get_or_create(parent, id, layout)
	local existing = child(parent, id)
	if existing then
		return existing
	end

	return UIComponent(parent:CreateComponent(id, layout))
end

local function place(component, x, y, width, height, dock)
	component:SetCanResizeWidth(true)
	component:SetCanResizeHeight(true)
	component:Resize(width, height)
	component:SetDockingPoint(dock or 1)
	component:SetDockOffset(x, y)
end

local function set_text(component, text)
	component:SetText(text, "")
end

local function set_button(button, text, enabled, tooltip)
	button:SetState(enabled and "active" or "inactive")
	local label = text and child(button, "button_txt")
	if label then
		set_text(label, text)
	end
	button:SetTooltipText(tooltip or "", true)
end

local function add_button(parent, id, x, y, width, height, dock)
	local button = get_or_create(parent, PREFIX .. id, TEXT_BUTTON)
	place(button, x, y, width, height, dock)
	local text = child(button, "button_txt")
	text:SetCanResizeWidth(true)
	text:SetCanResizeHeight(true)
	text:Resize(width - 8, height - 3)
	return button
end

local function add_label(parent, id, x, y, width, height)
	local label = get_or_create(parent, PREFIX .. id, LABEL)
	place(label, x, y, width, height)
	return label
end

local function capitalized(key)
	return key:gsub("^%l", string.upper):gsub("_", " ")
end

local function under(component, id)
	while component do
		if component:Id() == id then
			return true
		end

		local address = component:Parent()
		if not address then
			return false
		end

		component = UIComponent(address)
	end
	return false
end

local function sheet_context()
	local sheet = child(root(), CHARACTER_PANEL)
	if sheet and sheet:Visible(true) then
		return child(sheet, "character_context_parent")
	end
end

local function details_selected(context)
	local details = child(child(context, "TabGroup"), "details")
	return details ~= nil and details:Visible(true) and details:CurrentState():match("^selected") ~= nil
end

function UI.start(presets, engine)
	local t = Localization.for_language(common.get_context_value("LocLanguage"))
	local editor, name_popup
	local controls, labels, rows, actions = {}, {}, {}, {}
	local cqi, index, draft_name, items, page = nil, nil, "", {}, 1
	local dirty, browsing, selected, message, detail = false, false, nil, "", nil
	local notice = get_or_create(root(), PREFIX .. "toast", "ui/equipment_presets/toast.twui.xml")
	notice:SetDockingPoint(2)
	notice:SetDockOffset(0, 77)
	notice:PropagatePriority(450)
	notice:SetVisible(false)

	local function shop_panel()
		return child(root(), SHOP_PANEL)
	end

	local function shop_button()
		return find_uicomponent(root(), "menu_bar", "buttongroup", SHOP_BUTTON)
	end

	local function item_name(key)
		local item = engine.item(key)
		return item and item.name or key
	end

	local function category_name(item)
		if not item then
			return "—"
		end

		return t[item.subcategory] or t[item.category] or capitalized(item.category)
	end

	local function toast(text)
		notice:SetVisible(true)
		set_text(notice, text)
		cm:remove_real_callback(PREFIX .. "toast")

		local function hide_notification()
			notice:SetVisible(false)
		end

		cm:real_callback(hide_notification, 5600, PREFIX .. "toast")
	end

	local function refresh(character)
		if not editor or not editor:Visible() then
			return
		end

		character = character or engine.character(cqi)
		if not character then
			editor:SetVisible(false)
			return
		end

		local list = presets:list(character)
		local bound = presets:binding(character)
		local share = engine.can_share(character)
		local ready = index and not dirty and not presets:is_busy() and engine.local_turn()
		local apply_tip = (dirty or not index) and t.save_tip or nil
		local auto_text = presets.state.auto_buy and t.auto_on or t.auto_off

		set_text(labels.character, engine.name(character))
		set_text(
			labels.preset,
			(index and (tostring(index) .. " / " .. #list .. "    " .. draft_name) or t.empty_preset)
				.. (dirty and t.unsaved or "")
		)
		labels.preset:SetTooltipText(draft_name, true)
		set_text(labels.binding, bound and string.format(t.binding, bound.name) or t.no_binding)
		set_text(labels.status, message)
		labels.status:SetTooltipText(detail or message, true)
		labels.empty:SetVisible(#items == 0)
		set_button(controls.previous, nil, #list > 0 and (not index or index > 1))
		set_button(controls.next, nil, #list > 0 and (not index or index < #list))
		set_button(controls.new, t.new, true)
		set_button(controls.save, t.save, #items > 0 and (dirty or index ~= nil), t.save_library_tip)
		set_button(controls.delete, t.delete, index ~= nil and not presets:is_busy(), t.delete_library_tip)
		set_button(controls.capture, t.capture, true)
		local has_shop = shop_panel() ~= nil and shop_button() ~= nil
		set_button(controls.browse, t.browse, has_shop, not has_shop and t.no_shop or nil)
		set_button(controls.auto_buy, auto_text, true, t.buy_tip)
		set_button(controls.apply, t.apply, not not ready, apply_tip)
		set_button(
			controls.apply_type,
			t.apply_type,
			not not (ready and share),
			share and (apply_tip or t.type_tip) or t.legendary_tip
		)
		controls.stop_type:SetVisible(bound ~= nil)
		set_button(controls.stop_type, t.stop_type, bound ~= nil)

		local pages = math.max(1, math.ceil(#items / PAGE_SIZE))
		page = math.min(page, pages)
		labels.page:SetVisible(pages > 1)
		controls.page_back:SetVisible(pages > 1)
		controls.page_next:SetVisible(pages > 1)
		set_text(labels.page, page .. " / " .. pages)
		set_button(controls.page_back, nil, page > 1)
		set_button(controls.page_next, nil, page < pages)
		for i, row in ipairs(rows) do
			local key = items[(page - 1) * PAGE_SIZE + i]
			if key ~= row.key then
				row.key = key
				row.category:SetVisible(key ~= nil)
				row.name:SetVisible(key ~= nil)
				row.remove:SetVisible(key ~= nil)
				if key then
					local item = engine.item(key)
					local name = item and item.name or key
					if item and item.icon then
						local rarity = RARITIES[item.rarity] and "_" .. item.rarity or ""
						row.icon:SetImagePath(FRAME .. rarity .. ".png", 0)
						row.icon:SetImagePath(item.icon, 1)
					end
					row.icon:SetVisible(item ~= nil and item.icon ~= nil)
					set_text(row.category, category_name(item))
					set_text(row.name, name)
					row.name:SetTooltipText(name, true)
				else
					row.icon:SetVisible(false)
				end
			end
		end
	end

	local function reset_draft(preset_index, character)
		index, items, page = preset_index, {}, 1
		if preset_index and not character then
			character = engine.character(cqi)
		end
		local preset = preset_index and character and presets:list(character)[preset_index]
		draft_name = preset and preset.name or ""
		if preset then
			for i, key in ipairs(preset.items) do
				items[i] = key
			end
		end
		dirty, message, detail = false, presets.library and "" or t.library_unavailable, nil
		refresh(character)
	end

	local function show_message(text)
		message, detail = text, nil
		refresh()
	end

	local function finish_browsing()
		if not browsing then
			return
		end

		browsing, selected = false, nil
		local shop = shop_panel()
		if shop then
			local add = child(shop, PREFIX .. "add")
			local back = child(shop, PREFIX .. "back")
			if add then
				add:SetVisible(false)
			end
			if back then
				back:SetVisible(false)
			end
			local close = find_uicomponent(shop, SHOP_CLOSE)
			if shop:Visible() and close then
				close:SimulateLClick()
			end
		end
		local character = engine.character(cqi)
		if character then
			editor:SetVisible(true)
			refresh(character)
		end
	end

	local function browse()
		local shop, toggle = shop_panel(), shop_button()
		if not shop or not toggle then
			return show_message(t.no_shop)
		end

		browsing, selected = true, nil
		editor:SetVisible(false)
		if not shop:Visible() then
			toggle:SimulateLClick()
		end
		if not shop:Visible() then
			finish_browsing()
			return show_message(t.no_shop)
		end

		if not common.get_context_value("xx_category") then
			local show_all = find_uicomponent(shop, "button_list", "xx_button_all")
			if show_all then
				show_all:SimulateLClick()
			end
		end
		local add = add_button(shop, "add", -179, 43, 169, 32, 8)
		local back = add_button(shop, "back", 168, 43, 154, 32, 8)
		add:SetVisible(true)
		back:SetVisible(true)
		add:PropagatePriority(125)
		back:PropagatePriority(125)
		set_button(add, t.add, false, t.choose_item)
		set_button(back, t.back, true)
	end

	local function draft_slot(character, item)
		if not character or not item or not character:can_equip_ancillary(item.key) then
			return nil, t.restricted
		end

		local used, copies, first = 0, 0, nil
		for i, key in ipairs(items) do
			if key == item.key then
				if not item.repeatable then
					return nil, t.duplicate
				end

				copies = copies + 1
			end
			local existing = key == item.key and item or engine.item(key)
			if existing and existing.category == item.category then
				used = used + 1
				first = first or i
			end
		end
		local limit = engine.limit(character, item.category)
		if used < limit then
			return #items + 1, nil, copies + 1
		end
		if limit == 1 and first and copies == 0 then
			return first, nil, 1
		end

		return nil, t.full
	end

	local function update_add_button(character, item)
		local position, reason, copies = draft_slot(character, item)
		set_button(child(shop_panel(), PREFIX .. "add"), t.add, position ~= nil, reason or item.name)
		return position, copies
	end

	local function add_selected()
		local character = engine.character(cqi)
		local item = selected and engine.item(selected)
		local position, copies = update_add_button(character, item)
		if not position then
			return
		end

		local append = position > #items
		items[position] = item.key
		if append then
			page = math.ceil(#items / PAGE_SIZE)
		end
		dirty = true
		message = copies > 1 and string.format(t.added_copies, item.name, copies) or string.format(t.added, item.name)
		detail = nil
		update_add_button(character, item)
		toast(message)
	end

	local function close_name_popup(submit)
		local name = child(name_popup, "text_input"):GetStateText() or ""
		name_popup:SetVisible(false)
		local character = engine.character(cqi)
		if not character then
			return
		end

		editor:SetVisible(true)
		if not submit then
			return refresh(character)
		end

		local saved, why = presets:save(character, index, name, items)
		if not saved then
			return show_message(t[why])
		end

		index, dirty = saved, false
		draft_name = presets:list(character)[index].name
		show_message(string.format(t.saved, draft_name))
	end

	local function open_name_popup()
		local character = engine.character(cqi)
		if not character then
			return refresh()
		end

		if not name_popup then
			name_popup = get_or_create(root(), PREFIX .. "name_popup", "ui/equipment_presets/name_editor.twui.xml")
			set_text(child(name_popup, "heading"), t.save_name)
			set_button(add_button(name_popup, "confirm_name", 193, 110, 141, 32), t.confirm, true)
			set_button(add_button(name_popup, "cancel_name", 347, 110, 115, 32), t.cancel, true)
			name_popup:PropagatePriority(600)
		end
		editor:SetVisible(false)
		name_popup:SetVisible(true)
		local input = child(name_popup, "text_input")
		local name = draft_name
		if name == "" then
			local taken = {}
			for _, preset in ipairs(presets:list(character)) do
				taken[preset.name] = true
			end
			local number = 1
			repeat
				name = string.format(t.numbered_preset, number)
				number = number + 1
			until not taken[name]
		end
		input:SetStateText(name, "")
		input:SimulateLClick()
	end

	local function apply_to_type(all)
		local applied, why = presets:apply(cqi, index, all)
		if not applied then
			return show_message(t[why])
		end

		if presets:is_busy() then
			show_message(t.applying)
		end
	end

	local function init_editor()
		editor = get_or_create(root(), PREFIX .. "editor", "ui/equipment_presets/editor.twui.xml")
		set_text(child(editor, "heading"), EDITOR_TITLE)

		local function bind(id, x, y, width, label, callback, template, height)
			local button
			if template then
				button = get_or_create(editor, PREFIX .. id, template)
				place(button, x, y, width, height or 32)
			else
				button = add_button(editor, id, x, y, width, 32)
			end
			set_button(button, label, true)
			controls[id], actions[PREFIX .. id] = button, callback
			return button
		end

		bind("close", 654, 13, 80, t.close, function()
			editor:SetVisible(false)
		end)
		bind("auto_buy", 545, 56, 189, t.auto_on, function()
			presets.state.auto_buy = not presets.state.auto_buy
			show_message(presets.state.auto_buy and t.auto_on or t.auto_off)
		end)
		bind("previous", 25, 106, 37, nil, function()
			local character = engine.character(cqi)
			reset_draft(index and (index - 1) or #presets:list(character), character)
		end, PREVIOUS)
		bind("next", 382, 106, 37, nil, function()
			reset_draft(index and (index + 1) or 1)
		end, NEXT)
		bind("new", 426, 104, 87, t.new, function()
			reset_draft(nil)
		end)
		bind("save", 524, 104, 105, t.save, open_name_popup)
		bind("delete", 640, 104, 94, t.delete, function()
			local deleted, why = presets:delete(engine.character(cqi), index)
			if not deleted then
				return show_message(t[why])
			end

			reset_draft(nil)
			show_message(t.deleted)
		end)
		bind("capture", 25, 151, 183, t.capture, function()
			items, dirty, page = engine.equipped(engine.character(cqi)), true, 1
			show_message(#items == 0 and t.no_equipment or "")
		end)
		bind("browse", 219, 151, 252, t.browse, browse)
		bind("page_back", 599, 461, 37, nil, function()
			page = page - 1
			refresh()
		end, PREVIOUS)
		bind("page_next", 697, 461, 37, nil, function()
			page = page + 1
			refresh()
		end, NEXT)
		bind("stop_type", 25, 544, 181, t.stop_type, function()
			presets:disable_binding(engine.character(cqi))
			show_message(t.no_binding)
		end)
		bind("apply", 304, 544, 189, t.apply, function()
			apply_to_type(false)
		end)
		bind("apply_type", 504, 544, 230, t.apply_type, function()
			apply_to_type(true)
		end)
		labels.character = add_label(editor, "character", 25, 57, 493, 32)
		labels.preset = add_label(editor, "preset", 76, 104, 290, 32)
		labels.binding = add_label(editor, "binding", 25, 501, 710, 30)
		labels.status = add_label(editor, "status", 25, 583, 710, 34)
		labels.status:SetInteractive(true)
		labels.page = add_label(editor, "page", 647, 461, 48, 32)
		labels.empty = add_label(editor, "empty", 25, 225, 710, 36)
		set_text(labels.empty, t.add_hint)
		set_text(add_label(editor, "slot_header", 25, 191, 149, 32), t.category)
		set_text(add_label(editor, "item_header", 188, 191, 490, 32), t.item)

		for i = 1, PAGE_SIZE do
			local y = 229 + (i - 1) * 32
			local row = { key = false }
			row.category = add_label(editor, "category_" .. i, 25, y, 149, 29)
			row.icon = get_or_create(editor, PREFIX .. "icon_" .. i, "ui/equipment_presets/item_icon.twui.xml")
			place(row.icon, 188, y, 27, 27)
			row.name = add_label(editor, "item_" .. i, 224, y, 457, 29)
			row.remove = bind("remove_" .. i, 703, y, 29, nil, function()
				table.remove(items, (page - 1) * PAGE_SIZE + i)
				dirty = true
				show_message("")
			end, REMOVE, 29)
			row.remove:SetTooltipText(t.remove, true)
			rows[i] = row
		end
		editor:PropagatePriority(400)
	end

	local function open_editor()
		local context = sheet_context()
		if not details_selected(context) then
			return
		end

		local id = tonumber(context:GetContextObjectId(CHARACTER))
		local character = engine.character(id)
		if not character then
			return toast(t.selected_required)
		end

		if not editor then
			init_editor()
		end
		local changed = cqi ~= id
		cqi = id
		editor:SetVisible(true)
		if changed then
			reset_draft(#presets:list(character) > 0 and 1 or nil, character)
		else
			refresh(character)
		end
	end

	local sheet_open = sheet_context() ~= nil

	local function refresh_sheet_button()
		if not sheet_open then
			return
		end

		local context = sheet_context()
		local buttons = child(child(context, "holder_br"), "bottom_buttons")
		if not buttons then
			return
		end

		local visible = details_selected(context)
		local button = child(buttons, SHEET_BUTTON)
		if not button then
			if not visible then
				return
			end

			button = get_or_create(context, SHEET_BUTTON, "ui/templates/square_medium_button.twui.xml")
			button:SetVisible(false)
			button:SetImagePath("ui/skins/default/equipment_items_weapon.png", 0)
			button:SetTooltipText(t.entry_tooltip, true)
			buttons:Adopt(button:Address(), 0)
		elseif button:Visible() == visible then
			return
		end
		button:SetVisible(visible)
		buttons:Layout()
	end

	local function schedule_sheet_refresh()
		cm:remove_real_callback(SHEET_REFRESH)
		cm:real_callback(refresh_sheet_button, 30, SHEET_REFRESH)
	end

	local function handle_click(context)
		local id = context.string
		if name_popup and name_popup:Visible() then
			if id == PREFIX .. "confirm_name" or id == PREFIX .. "cancel_name" then
				close_name_popup(id == PREFIX .. "confirm_name")
			end
			return
		end

		if id == SHEET_BUTTON then
			return cm:real_callback(open_editor, 20)
		end

		if browsing then
			if id == PREFIX .. "back" then
				return finish_browsing()
			end
			if id == PREFIX .. "add" then
				return add_selected()
			end
			if id == SHOP_CLOSE or id == SHOP_BUTTON then
				local function finish_browsing_callback()
					local shop = shop_panel()
					if browsing and (not shop or not shop:Visible()) then
						finish_browsing()
					end
				end

				cm:real_callback(finish_browsing_callback, 50)
				return
			end

			local key = id:match("^" .. SHOP_ITEM_PREFIX .. "(.+)$")
			if key and under(UIComponent(context.component), SHOP_PANEL) then
				selected = key
				update_add_button(engine.character(cqi), engine.item(key))
			end
			return
		end

		local callback = actions[id]
		if not callback or not editor or not editor:Visible() then
			return
		end

		local control = controls[id:sub(#PREFIX + 1)]
		if control:Visible() and not control:CurrentState():match("^inactive") then
			if id == PREFIX .. "save" or id == PREFIX .. "browse" then
				cm:real_callback(callback, 20)
			else
				callback()
			end
		end
	end

	presets.on_shortage = function(shortage)
		toast(string.format(t.shortage, item_name(shortage.key), shortage.price, shortage.treasury))
		refresh()
	end
	presets.on_report = function(report)
		local lines = {
			string.format(t.result, report.name, report.characters, report.equipped, report.bought, report.skipped),
			string.format(t.spent, report.gold),
			string.format(t.matched, report.matched),
		}
		local reasons = {}
		for status, key in pairs(report.issues) do
			reasons[#reasons + 1] = (t[status] or status) .. "  ·  " .. item_name(key)
		end
		table.sort(reasons)
		for _, line in ipairs(reasons) do
			lines[#lines + 1] = line
		end

		message = report.shortage and t.funds or lines[1]
		detail = table.concat(lines, "\n")
		refresh()
		if not report.shortage and (not editor or not editor:Visible()) then
			toast(message)
		end
	end

	local function should_handle_equipment_presets_click(context)
		local id = context.string
		return id:sub(1, #PREFIX) == PREFIX
			or (browsing
				and (id == SHOP_CLOSE or id == SHOP_BUTTON or id:sub(1, #SHOP_ITEM_PREFIX) == SHOP_ITEM_PREFIX))
	end

	local function on_equipment_presets_click(context)
		local ok, err = pcall(handle_click, context)
		if not ok then
			script_error("[" .. MOD_NAME .. "] " .. tostring(err))
		end
	end

	core:add_listener(PREFIX .. "click", "ComponentLClickUp", should_handle_equipment_presets_click, on_equipment_presets_click, true)

	local function is_character_panel_opening(context)
		return context.string == CHARACTER_PANEL
	end

	local function on_character_panel_opened()
		sheet_open = true
		schedule_sheet_refresh()
	end

	core:add_listener(
		PREFIX .. "character_panel",
		"PanelOpenedCampaign",
		is_character_panel_opening,
		on_character_panel_opened,
		true
	)

	local function is_character_sheet_tab_click(context)
		return sheet_open and context.component and under(UIComponent(context.component), "TabGroup")
	end

	core:add_listener(
		PREFIX .. "sheet_tab",
		"ComponentLClickUp",
		is_character_sheet_tab_click,
		schedule_sheet_refresh,
		true
	)

	local function is_character_sheet_open()
		return sheet_open
	end

	core:add_listener(
		PREFIX .. "sheet_character",
		"CharacterSelected",
		is_character_sheet_open,
		schedule_sheet_refresh,
		true
	)

	local function is_character_sheet_shortcut_active()
		return sheet_open
	end

	core:add_listener(
		PREFIX .. "sheet_shortcut",
		"ShortcutTriggered",
		is_character_sheet_shortcut_active,
		schedule_sheet_refresh,
		true
	)

	local function is_character_panel_closing(context)
		return context.string == CHARACTER_PANEL
	end

	local function on_character_panel_closed()
		sheet_open = false
		cm:remove_real_callback(SHEET_REFRESH)
		local sheet = child(root(), CHARACTER_PANEL)
		local button = child(sheet, SHEET_BUTTON)
		if button then
			button:SetVisible(false)
		end
		if editor and not browsing then
			editor:SetVisible(false)
		end
		if name_popup then
			name_popup:SetVisible(false)
		end
	end

	core:add_listener(
		PREFIX .. "sheet_closed",
		"PanelClosedCampaign",
		is_character_panel_closing,
		on_character_panel_closed,
		true
	)

	refresh_sheet_button()
end

return UI
