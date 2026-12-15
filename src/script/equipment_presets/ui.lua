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

local function Root()
	return core:get_ui_root()
end

local function Child(Parent, Id)
	local Address = Parent and Parent:Find(Id)
	if Address then
		return UIComponent(Address)
	end
end

local function GetOrCreate(Parent, Id, Layout)
	local Existing = Child(Parent, Id)
	if Existing then
		return Existing
	end

	return UIComponent(Parent:CreateComponent(Id, Layout))
end

local function Place(Component, x, y, Width, Height, Dock)
	Component:SetCanResizeWidth(true)
	Component:SetCanResizeHeight(true)
	Component:Resize(Width, Height)
	Component:SetDockingPoint(Dock or 1)
	Component:SetDockOffset(x, y)
end

local function SetText(Component, Text)
	Component:SetText(Text, "")
end

local function SetButton(Button, Text, Enabled, Tooltip)
	Button:SetState(Enabled and "active" or "inactive")
	local Label = Text and Child(Button, "button_txt")
	if Label then
		SetText(Label, Text)
	end
	Button:SetTooltipText(Tooltip or "", true)
end

local function AddButton(Parent, Id, x, y, Width, Height, Dock)
	local Button = GetOrCreate(Parent, PREFIX .. Id, TEXT_BUTTON)
	Place(Button, x, y, Width, Height, Dock)
	local Text = Child(Button, "button_txt")
	Text:SetCanResizeWidth(true)
	Text:SetCanResizeHeight(true)
	Text:Resize(Width - 8, Height - 3)
	return Button
end

local function AddLabel(Parent, Id, x, y, Width, Height)
	local Label = GetOrCreate(Parent, PREFIX .. Id, LABEL)
	Place(Label, x, y, Width, Height)
	return Label
end

local function Capitalized(Key)
	return Key:gsub("^%l", string.upper):gsub("_", " ")
end

local function Under(Component, Id)
	while Component do
		if Component:Id() == Id then
			return true
		end

		local Address = Component:Parent()
		if not Address then
			return false
		end

		Component = UIComponent(Address)
	end
	return false
end

local function SheetContext()
	local Sheet = Child(Root(), CHARACTER_PANEL)
	if Sheet and Sheet:Visible(true) then
		return Child(Sheet, "character_context_parent")
	end
end

local function DetailsSelected(Context)
	local Details = Child(Child(Context, "TabGroup"), "details")
	return Details ~= nil and Details:Visible(true) and Details:CurrentState():match("^selected") ~= nil
end

function UI.start(Presets, Engine)
	local t = Localization.for_language(common.get_context_value("LocLanguage"))
	local Editor, NamePopup
	local Controls, Labels, Rows, Actions = {}, {}, {}, {}
	local Cqi, Index, DraftName, Items, Page = nil, nil, "", {}, 1
	local Dirty, Browsing, Selected, Message, Detail = false, false, nil, "", nil
	local Notice = GetOrCreate(Root(), PREFIX .. "toast", "ui/equipment_presets/toast.twui.xml")
	Notice:SetDockingPoint(2)
	Notice:SetDockOffset(0, 77)
	Notice:PropagatePriority(450)
	Notice:SetVisible(false)

	local function ShopPanel()
		return Child(Root(), SHOP_PANEL)
	end

	local function ShopButton()
		return find_uicomponent(Root(), "menu_bar", "buttongroup", SHOP_BUTTON)
	end

	local function ItemName(Key)
		local Item = Engine.item(Key)
		return Item and Item.name or Key
	end

	local function CategoryName(Item)
		if not Item then
			return "—"
		end

		return t[Item.subcategory] or t[Item.category] or Capitalized(Item.category)
	end

	local function Toast(Text)
		Notice:SetVisible(true)
		SetText(Notice, Text)
		cm:remove_real_callback(PREFIX .. "toast")

		local function HideNotification()
			Notice:SetVisible(false)
		end

		cm:real_callback(HideNotification, 5600, PREFIX .. "toast")
	end

	local function Refresh(Character)
		if not Editor or not Editor:Visible() then
			return
		end

		Character = Character or Engine.character(Cqi)
		if not Character then
			Editor:SetVisible(false)
			return
		end

		local List = Presets:list(Character)
		local Bound = Presets:binding(Character)
		local Share = Engine.can_share(Character)
		local Ready = Index and not Dirty and not Presets:is_busy() and Engine.local_turn()
		local ApplyTip = (Dirty or not Index) and t.save_tip or nil
		local AutoText = Presets.state.auto_buy and t.auto_on or t.auto_off

		SetText(Labels.character, Engine.name(Character))
		SetText(
			Labels.preset,
			(Index and (tostring(Index) .. " / " .. #List .. "    " .. DraftName) or t.empty_preset)
				.. (Dirty and t.unsaved or "")
		)
		Labels.preset:SetTooltipText(DraftName, true)
		SetText(Labels.binding, Bound and string.format(t.binding, Bound.name) or t.no_binding)
		SetText(Labels.status, Message)
		Labels.status:SetTooltipText(Detail or Message, true)
		Labels.empty:SetVisible(#Items == 0)
		SetButton(Controls.previous, nil, #List > 0 and (not Index or Index > 1))
		SetButton(Controls.next, nil, #List > 0 and (not Index or Index < #List))
		SetButton(Controls.new, t.new, true)
		SetButton(Controls.save, t.save, #Items > 0 and (Dirty or Index ~= nil), t.save_library_tip)
		SetButton(Controls.delete, t.delete, Index ~= nil and not Presets:is_busy(), t.delete_library_tip)
		SetButton(Controls.capture, t.capture, true)
		local HasShop = ShopPanel() ~= nil and ShopButton() ~= nil
		SetButton(Controls.browse, t.browse, HasShop, not HasShop and t.no_shop or nil)
		SetButton(Controls.auto_buy, AutoText, true, t.buy_tip)
		SetButton(Controls.apply, t.apply, not not Ready, ApplyTip)
		SetButton(
			Controls.apply_type,
			t.apply_type,
			not not (Ready and Share),
			Share and (ApplyTip or t.type_tip) or t.legendary_tip
		)
		Controls.stop_type:SetVisible(Bound ~= nil)
		SetButton(Controls.stop_type, t.stop_type, Bound ~= nil)

		local Pages = math.max(1, math.ceil(#Items / PAGE_SIZE))
		Page = math.min(Page, Pages)
		Labels.page:SetVisible(Pages > 1)
		Controls.page_back:SetVisible(Pages > 1)
		Controls.page_next:SetVisible(Pages > 1)
		SetText(Labels.page, Page .. " / " .. Pages)
		SetButton(Controls.page_back, nil, Page > 1)
		SetButton(Controls.page_next, nil, Page < Pages)
		for i, Row in ipairs(Rows) do
			local Key = Items[(Page - 1) * PAGE_SIZE + i]
			if Key ~= Row.key then
				Row.key = Key
				Row.category:SetVisible(Key ~= nil)
				Row.name:SetVisible(Key ~= nil)
				Row.remove:SetVisible(Key ~= nil)
				if Key then
					local Item = Engine.item(Key)
					local Name = Item and Item.name or Key
					if Item and Item.icon then
						local Rarity = RARITIES[Item.rarity] and "_" .. Item.rarity or ""
						Row.icon:SetImagePath(FRAME .. Rarity .. ".png", 0)
						Row.icon:SetImagePath(Item.icon, 1)
					end
					Row.icon:SetVisible(Item ~= nil and Item.icon ~= nil)
					SetText(Row.category, CategoryName(Item))
					SetText(Row.name, Name)
					Row.name:SetTooltipText(Name, true)
				else
					Row.icon:SetVisible(false)
				end
			end
		end
	end

	local function ResetDraft(PresetIndex, Character)
		Index, Items, Page = PresetIndex, {}, 1
		if PresetIndex and not Character then
			Character = Engine.character(Cqi)
		end
		local Preset = PresetIndex and Character and Presets:list(Character)[PresetIndex]
		DraftName = Preset and Preset.name or ""
		if Preset then
			for i, Key in ipairs(Preset.items) do
				Items[i] = Key
			end
		end
		Dirty, Message, Detail = false, Presets.library and "" or t.library_unavailable, nil
		Refresh(Character)
	end

	local function ShowMessage(Text)
		Message, Detail = Text, nil
		Refresh()
	end

	local function FinishBrowsing()
		if not Browsing then
			return
		end

		Browsing, Selected = false, nil
		local Add = Child(ShopPanel(), PREFIX .. "add")
		if Add then
			Add:SetVisible(false)
		end

		local Character = Engine.character(Cqi)
		if Character then
			Editor:SetVisible(true)
			Refresh(Character)
		end
	end

	local function Browse()
		local Shop, Toggle = ShopPanel(), ShopButton()
		if not Shop or not Toggle then
			return ShowMessage(t.no_shop)
		end

		Browsing, Selected = true, nil
		Editor:SetVisible(false)
		if not Shop:Visible() then
			Toggle:SimulateLClick()
		end
		if not Shop:Visible() then
			FinishBrowsing()
			return ShowMessage(t.no_shop)
		end

		if not common.get_context_value("xx_category") then
			local ShowAll = find_uicomponent(Shop, "button_list", "xx_button_all")
			if ShowAll then
				ShowAll:SimulateLClick()
			end
		end
		local Add = AddButton(Shop, "add", -179, 43, 169, 32, 8)
		Add:SetVisible(true)
		Add:PropagatePriority(125)
		SetButton(Add, t.add, false, t.choose_item)
	end

	local function DraftSlot(Character, Item)
		if not Character or not Item or not Character:can_equip_ancillary(Item.key) then
			return nil, t.restricted
		end

		local Used, Copies, First = 0, 0, nil
		for i, Key in ipairs(Items) do
			if Key == Item.key then
				if not Item.repeatable then
					return nil, t.duplicate
				end

				Copies = Copies + 1
			end
			local Existing = Key == Item.key and Item or Engine.item(Key)
			if Existing and Existing.category == Item.category then
				Used = Used + 1
				First = First or i
			end
		end
		local Limit = Engine.limit(Character, Item.category)
		if Used < Limit then
			return #Items + 1, nil, Copies + 1
		end
		if Limit == 1 and First and Copies == 0 then
			return First, nil, 1
		end

		return nil, t.full
	end

	local function UpdateAddButton(Character, Item)
		local Position, Reason, Copies = DraftSlot(Character, Item)
		SetButton(Child(ShopPanel(), PREFIX .. "add"), t.add, Position ~= nil, Reason or Item.name)
		return Position, Copies
	end

	local function AddSelected()
		local Character = Engine.character(Cqi)
		local Item = Selected and Engine.item(Selected)
		local Position, Copies = UpdateAddButton(Character, Item)
		if not Position then
			return
		end

		local Append = Position > #Items
		Items[Position] = Item.key
		if Append then
			Page = math.ceil(#Items / PAGE_SIZE)
		end
		Dirty = true
		Message = Copies > 1 and string.format(t.added_copies, Item.name, Copies) or string.format(t.added, Item.name)
		Detail = nil
		UpdateAddButton(Character, Item)
		Toast(Message)
	end

	local function CloseNamePopup(Submit)
		local Name = Child(NamePopup, "text_input"):GetStateText() or ""
		NamePopup:SetVisible(false)
		local Character = Engine.character(Cqi)
		if not Character then
			return
		end

		Editor:SetVisible(true)
		if not Submit then
			return Refresh(Character)
		end

		local Saved, Why = Presets:save(Character, Index, Name, Items)
		if not Saved then
			return ShowMessage(t[Why])
		end

		Index, Dirty = Saved, false
		DraftName = Presets:list(Character)[Index].name
		ShowMessage(string.format(t.saved, DraftName))
	end

	local function OpenNamePopup()
		local Character = Engine.character(Cqi)
		if not Character then
			return Refresh()
		end

		if not NamePopup then
			NamePopup = GetOrCreate(Root(), PREFIX .. "name_popup", "ui/equipment_presets/name_editor.twui.xml")
			SetText(Child(NamePopup, "heading"), t.save_name)
			SetButton(AddButton(NamePopup, "confirm_name", 193, 110, 141, 32), t.confirm, true)
			SetButton(AddButton(NamePopup, "cancel_name", 347, 110, 115, 32), t.cancel, true)
			NamePopup:PropagatePriority(600)
		end
		Editor:SetVisible(false)
		NamePopup:SetVisible(true)
		local Input = Child(NamePopup, "text_input")
		local Name = DraftName
		if Name == "" then
			local Taken = {}
			for _, Preset in ipairs(Presets:list(Character)) do
				Taken[Preset.name] = true
			end
			local Number = 1
			repeat
				Name = string.format(t.numbered_preset, Number)
				Number = Number + 1
			until not Taken[Name]
		end
		Input:SetStateText(Name, "")
		Input:SimulateLClick()
	end

	local function ApplyToType(All)
		local Applied, Why = Presets:apply(Cqi, Index, All)
		if not Applied then
			return ShowMessage(t[Why])
		end

		if Presets:is_busy() then
			ShowMessage(t.applying)
		end
	end

	local function InitEditor()
		Editor = GetOrCreate(Root(), PREFIX .. "editor", "ui/equipment_presets/editor.twui.xml")
		SetText(Child(Editor, "heading"), EDITOR_TITLE)

		local function Bind(Id, x, y, Width, Label, Callback, Template, Height)
			local Button
			if Template then
				Button = GetOrCreate(Editor, PREFIX .. Id, Template)
				Place(Button, x, y, Width, Height or 32)
			else
				Button = AddButton(Editor, Id, x, y, Width, 32)
			end
			SetButton(Button, Label, true)
			Controls[Id], Actions[PREFIX .. Id] = Button, Callback
			return Button
		end

		Bind("close", 654, 13, 80, t.close, function()
			Editor:SetVisible(false)
		end)
		Bind("auto_buy", 545, 56, 189, t.auto_on, function()
			Presets.state.auto_buy = not Presets.state.auto_buy
			ShowMessage(Presets.state.auto_buy and t.auto_on or t.auto_off)
		end)
		Bind("previous", 25, 106, 37, nil, function()
			local Character = Engine.character(Cqi)
			ResetDraft(Index and (Index - 1) or #Presets:list(Character), Character)
		end, PREVIOUS)
		Bind("next", 382, 106, 37, nil, function()
			ResetDraft(Index and (Index + 1) or 1)
		end, NEXT)
		Bind("new", 426, 104, 87, t.new, function()
			ResetDraft(nil)
		end)
		Bind("save", 524, 104, 105, t.save, OpenNamePopup)
		Bind("delete", 640, 104, 94, t.delete, function()
			local Deleted, Why = Presets:delete(Engine.character(Cqi), Index)
			if not Deleted then
				return ShowMessage(t[Why])
			end

			ResetDraft(nil)
			ShowMessage(t.deleted)
		end)
		Bind("capture", 25, 151, 183, t.capture, function()
			Items, Dirty, Page = Engine.equipped(Engine.character(Cqi)), true, 1
			ShowMessage(#Items == 0 and t.no_equipment or "")
		end)
		Bind("browse", 219, 151, 252, t.browse, Browse)
		Bind("page_back", 599, 461, 37, nil, function()
			Page = Page - 1
			Refresh()
		end, PREVIOUS)
		Bind("page_next", 697, 461, 37, nil, function()
			Page = Page + 1
			Refresh()
		end, NEXT)
		Bind("stop_type", 25, 544, 181, t.stop_type, function()
			Presets:disable_binding(Engine.character(Cqi))
			ShowMessage(t.no_binding)
		end)
		Bind("apply", 304, 544, 189, t.apply, function()
			ApplyToType(false)
		end)
		Bind("apply_type", 504, 544, 230, t.apply_type, function()
			ApplyToType(true)
		end)
		Labels.character = AddLabel(Editor, "character", 25, 57, 493, 32)
		Labels.preset = AddLabel(Editor, "preset", 76, 104, 290, 32)
		Labels.binding = AddLabel(Editor, "binding", 25, 501, 710, 30)
		Labels.status = AddLabel(Editor, "status", 25, 583, 710, 34)
		Labels.status:SetInteractive(true)
		Labels.page = AddLabel(Editor, "page", 647, 461, 48, 32)
		Labels.empty = AddLabel(Editor, "empty", 25, 225, 710, 36)
		SetText(Labels.empty, t.add_hint)
		SetText(AddLabel(Editor, "slot_header", 25, 191, 149, 32), t.category)
		SetText(AddLabel(Editor, "item_header", 188, 191, 490, 32), t.item)

		for i = 1, PAGE_SIZE do
			local y = 229 + (i - 1) * 32
			local Row = { key = false }
			Row.category = AddLabel(Editor, "category_" .. i, 25, y, 149, 29)
			Row.icon = GetOrCreate(Editor, PREFIX .. "icon_" .. i, "ui/equipment_presets/item_icon.twui.xml")
			Place(Row.icon, 188, y, 27, 27)
			Row.name = AddLabel(Editor, "item_" .. i, 224, y, 457, 29)
			Row.remove = Bind("remove_" .. i, 703, y, 29, nil, function()
				table.remove(Items, (Page - 1) * PAGE_SIZE + i)
				Dirty = true
				ShowMessage("")
			end, REMOVE, 29)
			Row.remove:SetTooltipText(t.remove, true)
			Rows[i] = Row
		end
		Editor:PropagatePriority(400)
	end

	local function OpenEditor()
		local Context = SheetContext()
		if not DetailsSelected(Context) then
			return
		end

		local Id = tonumber(Context:GetContextObjectId(CHARACTER))
		local Character = Engine.character(Id)
		if not Character then
			return Toast(t.selected_required)
		end

		if not Editor then
			InitEditor()
		end
		local Changed = Cqi ~= Id
		Cqi = Id
		Editor:SetVisible(true)
		if Changed then
			ResetDraft(#Presets:list(Character) > 0 and 1 or nil, Character)
		else
			Refresh(Character)
		end
	end

	local SheetOpen = SheetContext() ~= nil

	local function RefreshSheetButton()
		if not SheetOpen then
			return
		end

		local Context = SheetContext()
		local Buttons = Child(Child(Context, "holder_br"), "bottom_buttons")
		if not Buttons then
			return
		end

		local Visible = DetailsSelected(Context)
		local Button = Child(Buttons, SHEET_BUTTON)
		if not Button then
			if not Visible then
				return
			end

			Button = GetOrCreate(Context, SHEET_BUTTON, "ui/templates/square_medium_button.twui.xml")
			Button:SetVisible(false)
			Button:SetImagePath("ui/skins/default/equipment_items_weapon.png", 0)
			Button:SetTooltipText(t.entry_tooltip, true)
			Buttons:Adopt(Button:Address(), 0)
		elseif Button:Visible() == Visible then
			return
		end
		Button:SetVisible(Visible)
		Buttons:Layout()
	end

	local function ScheduleSheetRefresh()
		cm:remove_real_callback(SHEET_REFRESH)
		cm:real_callback(RefreshSheetButton, 30, SHEET_REFRESH)
	end

	local function HandleClick(Context)
		local Id = Context.string
		if NamePopup and NamePopup:Visible() then
			if Id == PREFIX .. "confirm_name" or Id == PREFIX .. "cancel_name" then
				CloseNamePopup(Id == PREFIX .. "confirm_name")
			end
			return
		end

		if Id == SHEET_BUTTON then
			return cm:real_callback(OpenEditor, 20)
		end

		if Browsing then
			if Id == PREFIX .. "add" then
				return AddSelected()
			end
			if Id == SHOP_CLOSE or Id == SHOP_BUTTON then
				local function FinishBrowsingCallback()
					local Shop = ShopPanel()
					if Browsing and (not Shop or not Shop:Visible()) then
						FinishBrowsing()
					end
				end

				cm:real_callback(FinishBrowsingCallback, 50)
				return
			end

			local Key = Id:match("^" .. SHOP_ITEM_PREFIX .. "(.+)$")
			if Key and Under(UIComponent(Context.component), SHOP_PANEL) then
				Selected = Key
				UpdateAddButton(Engine.character(Cqi), Engine.item(Key))
			end
			return
		end

		local Callback = Actions[Id]
		if not Callback or not Editor or not Editor:Visible() then
			return
		end

		local Control = Controls[Id:sub(#PREFIX + 1)]
		if Control:Visible() and not Control:CurrentState():match("^inactive") then
			if Id == PREFIX .. "save" or Id == PREFIX .. "browse" then
				cm:real_callback(Callback, 20)
			else
				Callback()
			end
		end
	end

	Presets.on_shortage = function(Shortage)
		Toast(string.format(t.shortage, ItemName(Shortage.key), Shortage.price, Shortage.treasury))
		Refresh()
	end

	Presets.on_report = function(Report)
		local Lines = {
			string.format(t.result, Report.name, Report.characters, Report.equipped, Report.bought, Report.skipped),
			string.format(t.spent, Report.gold),
			string.format(t.matched, Report.matched),
		}
		local Reasons = {}
		for Status, Key in pairs(Report.issues) do
			Reasons[#Reasons + 1] = (t[Status] or Status) .. "  ·  " .. ItemName(Key)
		end
		table.sort(Reasons)
		for _, Line in ipairs(Reasons) do
			Lines[#Lines + 1] = Line
		end

		Message = Report.shortage and t.funds or Lines[1]
		Detail = table.concat(Lines, "\n")
		Refresh()
		if not Report.shortage and (not Editor or not Editor:Visible()) then
			Toast(Message)
		end
	end

	local function ShouldHandleEquipmentPresetsClick(Context)
		local Id = Context.string
		return Id:sub(1, #PREFIX) == PREFIX
			or (Browsing
				and (Id == SHOP_CLOSE or Id == SHOP_BUTTON or Id:sub(1, #SHOP_ITEM_PREFIX) == SHOP_ITEM_PREFIX))
	end

	local function OnEquipmentPresetsClick(Context)
		local Ok, Err = pcall(HandleClick, Context)
		if not Ok then
			script_error("[" .. MOD_NAME .. "] " .. tostring(Err))
		end
	end

	core:add_listener(PREFIX .. "click", "ComponentLClickUp", ShouldHandleEquipmentPresetsClick, OnEquipmentPresetsClick, true)

	local function IsCharacterPanelOpening(Context)
		return Context.string == CHARACTER_PANEL
	end

	local function OnCharacterPanelOpened()
		SheetOpen = true
		ScheduleSheetRefresh()
	end

	core:add_listener(
		PREFIX .. "character_panel",
		"PanelOpenedCampaign",
		IsCharacterPanelOpening,
		OnCharacterPanelOpened,
		true
	)

	local function IsCharacterSheetTabClick(Context)
		return SheetOpen and Context.component and Under(UIComponent(Context.component), "TabGroup")
	end

	core:add_listener(
		PREFIX .. "sheet_tab",
		"ComponentLClickUp",
		IsCharacterSheetTabClick,
		ScheduleSheetRefresh,
		true
	)

	local function IsCharacterSheetOpen()
		return SheetOpen
	end

	core:add_listener(
		PREFIX .. "sheet_character",
		"CharacterSelected",
		IsCharacterSheetOpen,
		ScheduleSheetRefresh,
		true
	)

	local function IsCharacterSheetShortcutActive()
		return SheetOpen
	end

	core:add_listener(
		PREFIX .. "sheet_shortcut",
		"ShortcutTriggered",
		IsCharacterSheetShortcutActive,
		ScheduleSheetRefresh,
		true
	)

	local function IsCharacterPanelClosing(Context)
		return Context.string == CHARACTER_PANEL
	end

	local function OnCharacterPanelClosed()
		SheetOpen = false
		cm:remove_real_callback(SHEET_REFRESH)
		local Sheet = Child(Root(), CHARACTER_PANEL)
		local Button = Child(Sheet, SHEET_BUTTON)
		if Button then
			Button:SetVisible(false)
		end
		if Editor and not Browsing then
			Editor:SetVisible(false)
		end
		if NamePopup then
			NamePopup:SetVisible(false)
		end
	end

	core:add_listener(
		PREFIX .. "sheet_closed",
		"PanelClosedCampaign",
		IsCharacterPanelClosing,
		OnCharacterPanelClosed,
		true
	)

	RefreshSheetButton()
end

return UI
