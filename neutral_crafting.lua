--[[
     ~ qLocalization
     ~ automatic localization wrapper for Lua menu interfaces

     ~ author: qfun (qfun_g9s)
]]

local qLocalization = (function()
	local lib = {}

	local a = function(...)
		return ...
	end

	local state = {
		lang = Menu.Find("SettingsHidden", "", "", "", "Main", "Language"),
		instances = {},
	}

	local setters = {
		ToolTip = "tooltip",
	}

	local helpers
	do
		helpers = {
			resolve = a(function(root, path)
				for key in path:gmatch("[^.]+") do
					if type(root) ~= "table" then
						return
					end

					root = root[key]
				end

				return root
			end),

			is_object = a(function(value)
				return type(value) == "table" or type(value) == "userdata"
			end),

			has_method = a(function(object, name)
				return helpers.is_object(object) and type(object[name]) == "function"
			end),

			is_menu_object = a(function(value)
				return helpers.has_method(value, "Name") and helpers.has_method(value, "Type")
			end),

			is_list = a(function(value)
				if type(value) ~= "table" or #value == 0 then
					return false
				end

				for i = 1, #value do
					if type(value[i]) ~= "string" then
						return false
					end
				end

				return true
			end),

			is_indexed_list = a(function(object)
				return helpers.has_method(object, "List") and not helpers.has_method(object, "ListEnabled")
			end),
		}
	end

	function lib.new(translations)
		local languages = {}

		for i, name in ipairs(state.lang and state.lang:List() or {}) do
			local code = name:match("%a+")

			if code and translations[code] then
				languages[i - 1] = code
			end
		end

		local localization = {
			translations = translations,
			languages = languages,
			objects = {},
		}

		local methods
		do
			methods = {
				get_language = a(function(language_index)
					if language_index == nil and state.lang then
						language_index = state.lang:Get()
					end

					return localization.languages[language_index] or "en"
				end),

				localize = a(function(path, language_index)
					if type(path) ~= "string" then
						return path
					end

					local language = methods.get_language(language_index)

					return helpers.resolve(localization.translations[language], path)
						or helpers.resolve(localization.translations.en, path)
						or path
				end),

				has = a(function(path)
					if type(path) ~= "string" then
						return false
					end

					return helpers.resolve(localization.translations.en, path) ~= nil
						or helpers.resolve(localization.translations[methods.get_language()], path) ~= nil
				end),

				localize_items = a(function(items, language_index)
					local result, localized = {}, false

					for i = 1, #items do
						local value = items[i]

						if methods.has(value) then
							result[i] = methods.localize(value, language_index)
							localized = true
						else
							result[i] = value
						end
					end

					return result, localized
				end),

				apply = a(function(object, kind, path, language_index)
					if kind == "label" then
						object:ForceLocalization(methods.localize(path, language_index))
					elseif kind == "tooltip" then
						object:ToolTip(methods.localize(path, language_index))
					elseif kind == "items" then
						local value = object:Get()

						object:Update((methods.localize_items(path, language_index)))
						object:Set(value)
					end
				end),

				track = a(function(object, kind, path, apply_now)
					local record = localization.objects[object]

					if record == nil then
						record = {}
						localization.objects[object] = record
					end

					record[kind] = path

					if apply_now then
						methods.apply(object, kind, path)
					end
				end),

				register = a(function(object, path)
					if not methods.has(path) or not helpers.has_method(object, "ForceLocalization") then
						return
					end

					methods.track(object, "label", path, true)
				end),

				update = a(function(language_index)
					for object, record in pairs(localization.objects) do
						for kind, path in pairs(record) do
							methods.apply(object, kind, path, language_index)
						end
					end
				end),

				wrap = a(function(target, bind_self)
					if not helpers.is_object(target) then
						return target
					end

					local proxy

					proxy = setmetatable({}, {
						__index = function(_, key)
							local member = target[key]

							if type(member) ~= "function" then
								return member
							end

							return function(...)
								local args = table.pack(...)

								if bind_self and args[1] == proxy then
									table.remove(args, 1)
									args.n = args.n - 1
								end

								if key == "Switch" and args.n < 2 then
									args[2] = false
									args.n = 2
								end

								local name_path, item_paths

								if setters[key] then
									if methods.has(args[1]) then
										methods.track(target, setters[key], args[1], false)

										args[1] = methods.localize(args[1])
									end
								else
									local name_index = bind_self and 1 or args.n

									if methods.has(args[name_index]) then
										name_path = args[name_index]
									end

									local items_index

									if key == "Combo" then
										items_index = 2
									elseif key == "Update" and helpers.is_indexed_list(target) then
										items_index = 1
									end

									if items_index ~= nil and helpers.is_list(args[items_index]) then
										local items, localized = methods.localize_items(args[items_index])

										if localized then
											item_paths = args[items_index]
											args[items_index] = items
										end
									end
								end

								local results

								if bind_self then
									results = table.pack(member(target, table.unpack(args, 1, args.n)))
								else
									results = table.pack(member(table.unpack(args, 1, args.n)))
								end

								for i = 1, results.n do
									local result = results[i]

									if helpers.is_menu_object(result) then
										if name_path then
											methods.register(result, name_path)
										end

										if item_paths then
											methods.track(result, "items", item_paths, false)
											item_paths = nil
										end

										results[i] = methods.wrap(result, true)
									end
								end

								if item_paths then
									methods.track(target, "items", item_paths, false)
								end

								return table.unpack(results, 1, results.n)
							end
						end,

						__newindex = function(_, key, value)
							target[key] = value
						end,
					})

					return proxy
				end),
			}
		end

		state.instances[methods] = true

		return {
			GetLanguage = methods.get_language,

			Get = methods.localize,
			Localize = methods.localize,

			Update = methods.update,
			Register = methods.register,

			Wrap = methods.wrap,

			WrapLibrary = function(library)
				return methods.wrap(library, false)
			end,
		}
	end

	if state.lang then
		state.lang:SetCallback(function(this)
			local language_index = this:Get()

			for methods in pairs(state.instances) do
				methods.update(language_index)
			end
		end, true)
	else
		Log.Write("[qLocalization] Language widget not found, using English fallback")
	end

	return lib
end)()

local localization = qLocalization.new({
    en = {
        nc_group_offers_ctrl = "Crafting",
        nc_group_offers_res = "Preview",
        nc_group_raw_ctrl = "Raw crafting indices",
        nc_group_raw_res = "Result",
        nc_group_diag_left = "Player API",
        nc_group_diag_right = "Reader state",
        nc_consent = "Private lobby",
        nc_consent_tip = "Enable crafting requests in a private lobby.",
        nc_item_picker = "Item",
        nc_enchant_picker = "Tier 4 enchant",
        nc_item_picker_tip = "Choose an offered item from the current tier.",
        nc_enchant_picker_tip = "Choose a rolled Tier 4 enchantment.",
        nc_no_item = "No item available",
        nc_no_enchant = "No enchant available",
        nc_status = "Waiting",
        nc_offers_status = "Waiting for choices",
        nc_madstone = "Madstones: -",
        nc_madstone_count = "Madstones: %d",
        nc_pending = "Craft T%d, choices: %d",
        nc_no_pending = "No active craft",
        nc_read_error = "Unable to read choices",
        nc_preview_item = "Item: -",
        nc_preview_enchant = "Enchant: -",
        nc_item_name = "Item: %s",
        nc_enchant_name = "Enchant: %s",
        nc_bonus_line_1 = "Bonus 1",
        nc_bonus_line_2 = "Bonus 2",
        nc_bonus_line_3 = "Bonus 3",
        nc_bonus_unknown = "See in-game description",
        nc_unknown_item = "Item #%d",
        nc_refresh_offers = "Refresh choices",
        nc_send_craftneutralitem_roll = "Roll choices",
        nc_send_chosen_item = "Craft selected",
        nc_roll_tip = "Request new crafting choices.",
        nc_choose_tip = "Send the chosen item and enchant.",
        nc_ready = "Ready to craft",
        nc_no_items = "No items rolled",
        nc_no_enchants = "No Tier 4 enchants",
        nc_need_game = "Enter a match",
        nc_need_consent = "Enable private lobby",
        nc_wait = "Wait %.1f s",
        nc_send_unavailable = "Send API unavailable",
        nc_send_error = "Request error",
        nc_send_refused = "Client refused the request",
        nc_send_ok = "Request sent",
        nc_invalid_pick = "Choose item and enchant",
        nc_invalid_index = "Invalid enchant index",
        nc_refresh_error = "Refresh error",
        nc_raw_item_index = "Item index (0-255)",
        nc_raw_item_tier = "Tier (0-3)",
        nc_raw_enhancement = "Enchant index (0-255)",
        nc_raw_status = "Result: waiting",
        nc_raw_detail = "Payload: -",
        nc_raw_detail_values = "Item %d, T%d, enchant %d",
        nc_send_raw_craftneutralitem = "Send CraftNeutralItem",
        nc_send_raw_choosecraftedneutralitem = "Send ChooseCraftedNeutralItem",
        nc_diag_reader = "Reading through Player API",
        nc_diag_reader_ready = "Player API ready",
        nc_diag_player = "Player / team / slot: -",
        nc_diag_player_info = "Player %d / team %s / slot %d",
        nc_diag_vectors = "Choices: -",
        nc_diag_counts = "Arrays: %d items / %d enchants",
        nc_debug = "Log neutral data",
        nc_reads_neutral_choices = "Reads neutral choices using the Umbrella Player API",
        nc_current_tier_items = "Current-tier items and rolled Tier 4 enchants",
        nc_ench_audacious = "Audacious",
        nc_ench_evolved = "Evolved",
        nc_ench_feverish = "Feverish",
        nc_ench_fleetfooted = "Fleetfooted",
        nc_ench_hulking = "Hulking",
        nc_ench_manic = "Manic",
        nc_ench_timeless = "Timeless",
        nc_ench_vampiric = "Vampiric",
        nc_audacious_1 = "+100 attack speed",
        nc_audacious_2 = "80 magic damage",
        nc_audacious_3 = "+10% incoming damage",
        nc_evolved_1 = "20% item potency",
        nc_evolved_2 = "+20 main stat (12 universal)",
        nc_feverish_1 = "15% cooldown reduction",
        nc_feverish_2 = "-20% max mana",
        nc_fleetfooted_1 = "+115 movement speed",
        nc_fleetfooted_2 = "Does not stack with boots",
        nc_hulking_1 = "+5% max health",
        nc_hulking_2 = "1.5% max health regen",
        nc_hulking_3 = "-30 attack speed",
        nc_manic_1 = "-18% base attack time",
        nc_manic_2 = "+20 cast speed",
        nc_manic_3 = "-20% vision",
        nc_timeless_1 = "+15% debuff amplification",
        nc_timeless_2 = "+10% spell amplification",
        nc_vampiric_1 = "30% attack lifesteal",
        nc_vampiric_2 = "20% spell lifesteal",
        nc_vampiric_3 = "+300 night vision",
    },
    ru = {
        nc_group_offers_ctrl = "Крафт",
        nc_group_offers_res = "Предпросмотр",
        nc_group_raw_ctrl = "Ручной выбор индексов",
        nc_group_raw_res = "Результат",
        nc_group_diag_left = "API игрока",
        nc_group_diag_right = "Состояние чтения",
        nc_consent = "Приватное лобби",
        nc_consent_tip = "Разрешить отправку команд в приватном лобби.",
        nc_item_picker = "Предмет",
        nc_enchant_picker = "Улучшение T4",
        nc_item_picker_tip = "Выбери выпавший предмет текущего тира.",
        nc_enchant_picker_tip = "Выбери выпавшее улучшение 4-го тира.",
        nc_no_item = "Нет доступных предметов",
        nc_no_enchant = "Нет доступных улучшений",
        nc_status = "Ожидание",
        nc_offers_status = "Ожидание вариантов",
        nc_madstone = "Камни: -",
        nc_madstone_count = "Камни: %d",
        nc_pending = "Крафт T%d, вариантов: %d",
        nc_no_pending = "Нет активного крафта",
        nc_read_error = "Варианты недоступны",
        nc_preview_item = "Предмет: -",
        nc_preview_enchant = "Улучшение: -",
        nc_item_name = "Предмет: %s",
        nc_enchant_name = "Улучшение: %s",
        nc_bonus_line_1 = "Бонус 1",
        nc_bonus_line_2 = "Бонус 2",
        nc_bonus_line_3 = "Бонус 3",
        nc_bonus_unknown = "Описание смотри в игре",
        nc_unknown_item = "Предмет #%d",
        nc_refresh_offers = "Обновить",
        nc_send_craftneutralitem_roll = "Создать варианты",
        nc_send_chosen_item = "Создать выбранное",
        nc_roll_tip = "Запросить варианты крафта.",
        nc_choose_tip = "Отправить выбранный предмет и улучшение.",
        nc_ready = "Готово к крафту",
        nc_no_items = "Нет выпавших предметов",
        nc_no_enchants = "Нет улучшений T4",
        nc_need_game = "Зайди в матч",
        nc_need_consent = "Включи приватное лобби",
        nc_wait = "Подожди %.1f с",
        nc_send_unavailable = "Отправка недоступна",
        nc_send_error = "Ошибка отправки",
        nc_send_refused = "Клиент отклонил запрос",
        nc_send_ok = "Запрос отправлен",
        nc_invalid_pick = "Выбери предмет и улучшение",
        nc_invalid_index = "Некорректный индекс улучшения",
        nc_refresh_error = "Ошибка обновления",
        nc_raw_item_index = "Индекс предмета (0-255)",
        nc_raw_item_tier = "Тир (0-3)",
        nc_raw_enhancement = "Индекс улучшения (0-255)",
        nc_raw_status = "Результат: ожидание",
        nc_raw_detail = "Данные: -",
        nc_raw_detail_values = "Предмет %d, T%d, улучшение %d",
        nc_send_raw_craftneutralitem = "Отправить CraftNeutralItem",
        nc_send_raw_choosecraftedneutralitem = "Отправить ChooseCraftedNeutralItem",
        nc_diag_reader = "Чтение через API игрока",
        nc_diag_reader_ready = "API игрока работает",
        nc_diag_player = "Игрок / команда / слот: -",
        nc_diag_player_info = "Игрок %d / команда %s / слот %d",
        nc_diag_vectors = "Варианты: -",
        nc_diag_counts = "Массивы: %d предметов / %d улучшений",
        nc_debug = "Журнал данных крафта",
        nc_reads_neutral_choices = "Чтение нейтральных предметов через API Umbrella",
        nc_current_tier_items = "Предметы текущего тира и улучшения T4",
        nc_ench_audacious = "Дерзкое",
        nc_ench_evolved = "Эволюция",
        nc_ench_feverish = "Лихорадочное",
        nc_ench_fleetfooted = "Быстроногое",
        nc_ench_hulking = "Мощное",
        nc_ench_manic = "Маниакальное",
        nc_ench_timeless = "Вневременное",
        nc_ench_vampiric = "Вампирическое",
        nc_audacious_1 = "+100 к скорости атаки",
        nc_audacious_2 = "80 магического урона",
        nc_audacious_3 = "+10% входящего урона",
        nc_evolved_1 = "+20% силы эффектов предметов",
        nc_evolved_2 = "+20 к атрибуту (12 универсалам)",
        nc_feverish_1 = "-15% перезарядки",
        nc_feverish_2 = "-20% максимальной маны",
        nc_fleetfooted_1 = "+115 к скорости передвижения",
        nc_fleetfooted_2 = "Не суммируется с ботинками",
        nc_hulking_1 = "+5% максимального здоровья",
        nc_hulking_2 = "Реген: 1.5% макс. здоровья",
        nc_hulking_3 = "-30 к скорости атаки",
        nc_manic_1 = "-18% базового времени атаки",
        nc_manic_2 = "+20 к скорости применения",
        nc_manic_3 = "-20% обзора",
        nc_timeless_1 = "+15% длительности дебаффов",
        nc_timeless_2 = "+10% урона заклинаний",
        nc_vampiric_1 = "30% вампиризма от атак",
        nc_vampiric_2 = "20% вампиризма от заклинаний",
        nc_vampiric_3 = "+300 ночного обзора",
    },
})

local UI = localization.WrapLibrary(Menu)
local L = localization.Get

local audit = {}


local MSG_CRAFT_NEUTRAL = "CDOTAClientMsg_CraftNeutralItem"
local MSG_CHOOSE_CRAFTED_NEUTRAL = "CDOTAClientMsg_ChooseCraftedNeutralItem"
local SEND_COOLDOWN = 2.0
local TIER_COUNT = 4
local SLOTS_PER_TIER = 9

local ABILITY_NAMES = {
    [309] = { name = "item_mind_breaker", label = "Mind Breaker" },
    [334] = { name = "item_imp_claw", label = "Imp Claw" },
    [335] = { name = "item_flicker", label = "Flicker" },
    [370] = { name = "item_demonicon", label = "Demonicon" },
    [371] = { name = "item_fallen_sky", label = "Fallen Sky" },
    [377] = { name = "item_minotaur_horn", label = "Minotaur Horn" },
    [565] = { name = "item_chipped_vest", label = "Chipped Vest" },
    [577] = { name = "item_possessed_mask", label = "Possessed Mask" },
    [585] = { name = "item_stormcrafter", label = "Stormcrafter" },
    [675] = { name = "item_psychic_headband", label = "Psychic Headband" },
    [676] = { name = "item_ceremonial_robe", label = "Ceremonial Robe" },
    [678] = { name = "item_giants_ring", label = "Giants Ring" },
    [837] = { name = "item_heavy_blade", label = "Heavy Blade" },
    [840] = { name = "item_pogo_stick", label = "Pogo Stick" },
    [911] = { name = "item_revenants_brooch", label = "Revenants Brooch" },
    [945] = { name = "item_seeds_of_serenity", label = "Seeds Of Serenity" },
    [950] = { name = "item_defiant_shell", label = "Defiant Shell" },
    [1157] = { name = "item_safety_bubble", label = "Safety Bubble" },
    [1168] = { name = "item_rattlecage", label = "Rattlecage" },
    [1577] = { name = "item_enhancement_quickened", label = "Quickened" },
    [1581] = { name = "item_enhancement_audacious", label = "Audacious" },
    [1583] = { name = "item_enhancement_mystical", label = "Mystical" },
    [1584] = { name = "item_enhancement_alert", label = "Alert" },
    [1585] = { name = "item_enhancement_brawny", label = "Brawny" },
    [1586] = { name = "item_enhancement_tough", label = "Tough" },
    [1587] = { name = "item_enhancement_feverish", label = "Feverish" },
    [1588] = { name = "item_enhancement_fleetfooted", label = "Fleetfooted" },
    [1589] = { name = "item_enhancement_crude", label = "Crude" },
    [1592] = { name = "item_enhancement_timeless", label = "Timeless" },
    [1593] = { name = "item_enhancement_greedy", label = "Greedy" },
    [1594] = { name = "item_enhancement_vampiric", label = "Vampiric" },
    [1595] = { name = "item_enhancement_keen_eyed", label = "Keen Eyed" },
    [1596] = { name = "item_enhancement_evolved", label = "Evolved" },
    [1597] = { name = "item_enhancement_titanic", label = "Titanic" },
    [1599] = { name = "item_mana_draught", label = "Mana Draught" },
    [1601] = { name = "item_crippling_crossbow", label = "Crippling Crossbow" },
    [1603] = { name = "item_gunpowder_gauntlets", label = "Gunpowder Gauntlets" },
    [1605] = { name = "item_serrated_shiv", label = "Serrated Shiv" },
    [1606] = { name = "item_polliwog_charm", label = "Polliwog Charm" },
    [1637] = { name = "item_kobold_cup", label = "Kobold Cup" },
    [1638] = { name = "item_dormant_curio", label = "Dormant Curio" },
    [1640] = { name = "item_jidi_pollen_bag", label = "Jidi Pollen Bag" },
    [1642] = { name = "item_dezun_bloodrite", label = "Dezun Bloodrite" },
    [1644] = { name = "item_divine_regalia", label = "Divine Regalia" },
    [1716] = { name = "item_weighted_dice", label = "Weighted Dice" },
    [1717] = { name = "item_ash_legion_shield", label = "Ash Legion Shield" },
    [1718] = { name = "item_riftshadow_prism", label = "Riftshadow Prism" },
    [1719] = { name = "item_metamorphic_mandible", label = "Metamorphic Mandible" },
    [1720] = { name = "item_idol_of_screeauk", label = "Idol Of Screeauk" },
    [1859] = { name = "item_spellslinger", label = "Spellslinger" },
    [1860] = { name = "item_prophets_pendulum", label = "Prophets Pendulum" },
    [1861] = { name = "item_stonefeather_satchel", label = "Stonefeather Satchel" },
    [1862] = { name = "item_enchanters_bauble", label = "Enchanters Bauble" },
    [1863] = { name = "item_harmonizer", label = "Harmonizer" },
    [1864] = { name = "item_conjurers_catalyst", label = "Conjurers Catalyst" },
    [1865] = { name = "item_enhancement_vital", label = "Vital" },
    [1866] = { name = "item_enhancement_hulking", label = "Hulking" },
    [1867] = { name = "item_enhancement_manic", label = "Manic" },
    [1868] = { name = "item_foragers_kit", label = "Foragers Kit" },
    [1873] = { name = "item_partisans_brand", label = "Partisans Brand" },
    [1874] = { name = "item_enhancement_nimble", label = "Nimble" },
    [1880] = { name = "item_red_ledger", label = "Red Ledger" },
    [1882] = { name = "item_vile_phial", label = "Vile Phial" },
    [1911] = { name = "item_helm_of_the_hivemind", label = "Helm Of The Hivemind" },
    [1916] = { name = "item_brick", label = "Brick" },
    [1917] = { name = "item_balmhook", label = "Balmhook" },
    [2190] = { name = "item_dandelion_amulet", label = "Dandelion Amulet" },
}

local TIER4_ENHANCEMENT_SUMMARIES = {
    item_enhancement_audacious = { "nc_audacious_1", "nc_audacious_2", "nc_audacious_3" },
    item_enhancement_evolved = { "nc_evolved_1", "nc_evolved_2" },
    item_enhancement_feverish = { "nc_feverish_1", "nc_feverish_2" },
    item_enhancement_fleetfooted = { "nc_fleetfooted_1", "nc_fleetfooted_2" },
    item_enhancement_hulking = { "nc_hulking_1", "nc_hulking_2", "nc_hulking_3" },
    item_enhancement_manic = { "nc_manic_1", "nc_manic_2", "nc_manic_3" },
    item_enhancement_timeless = { "nc_timeless_1", "nc_timeless_2" },
    item_enhancement_vampiric = { "nc_vampiric_1", "nc_vampiric_2", "nc_vampiric_3" },
}

local ENCHANT_NAME_KEYS = {
    item_enhancement_audacious = "nc_ench_audacious",
    item_enhancement_evolved = "nc_ench_evolved",
    item_enhancement_feverish = "nc_ench_feverish",
    item_enhancement_fleetfooted = "nc_ench_fleetfooted",
    item_enhancement_hulking = "nc_ench_hulking",
    item_enhancement_manic = "nc_ench_manic",
    item_enhancement_timeless = "nc_ench_timeless",
    item_enhancement_vampiric = "nc_ench_vampiric",
}


local function show(v)
    if v == nil then return "nil" end
    return tostring(v)
end

local function now()
    local ok, t = pcall(function() return GameRules.GetGameTime() end)
    if ok and type(t) == "number" then return t end
    return 0
end


local function in_game()
    return Engine.IsInGame()
end

local function normalize_int(v)
    if type(v) == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return nil end
        return math.tointeger(v) or math.floor(v)
    end
    if type(v) == "string" then
        local hex = v:match("^%s*0[xX]([0-9a-fA-F]+)%s*$")
        if hex then return tonumber(hex, 16) end
        local n = tonumber(v)
        if n then return math.tointeger(n) or math.floor(n) end
        local embedded = v:match("0[xX]([0-9a-fA-F]+)")
        if embedded then return tonumber(embedded, 16) end
        return nil
    end
    if type(v) == "userdata" or type(v) == "cdata" then
        local ok_num, n = pcall(tonumber, v)
        if ok_num and n ~= nil and n ~= v then
            local r = normalize_int(n)
            if r ~= nil then return r end
        end
        local ok, n2 = pcall(function() return v:tonumber() end)
        if ok and n2 ~= nil and n2 ~= v then
            local r = normalize_int(n2)
            if r ~= nil then return r end
        end
        local ok_s, s = pcall(function() return tostring(v) end)
        if ok_s then return normalize_int(s) end
    end
    return nil
end


local function clamp_int(v, lo, hi, default)
    local n = normalize_int(v)
    if n == nil then n = default or lo end
    if n < lo then n = lo end
    if n > hi then n = hi end
    return n
end

local function json_escape(s)
    s = tostring(s)
    s = s:gsub("\\", "\\\\")
    s = s:gsub('"', '\\"')
    s = s:gsub("\n", "\\n")
    s = s:gsub("\r", "\\r")
    s = s:gsub("\t", "\\t")
    return s
end

local function json_encode_flat(tbl)
    if type(tbl) ~= "table" then return "{}" end
    local parts = {}
    for k, v in pairs(tbl) do
        local tv = type(v)
        local vv
        if tv == "boolean" or tv == "number" then
            vv = tostring(v)
        else
            vv = '"' .. json_escape(show(v)) .. '"'
        end
        parts[#parts + 1] = '"' .. json_escape(tostring(k)) .. '":' .. vv
    end
    if #parts == 0 then return "{}" end
    return "{" .. table.concat(parts, ",") .. "}"
end


local page = UI.Create("Scripts", "Scripts", "Neutral Crafting")

page:Icon("\u{f0c3}")
local offers_tab = page:Create("Rolled offers")
local offers_ctrl = offers_tab:Create("nc_group_offers_ctrl", Enum.GroupSide.Left)
local offers_res = offers_tab:Create("nc_group_offers_res", Enum.GroupSide.Right)

local raw_tab = page:Create("Advanced raw")
local raw_ctrl = raw_tab:Create("nc_group_raw_ctrl", Enum.GroupSide.Left)
local raw_res = raw_tab:Create("nc_group_raw_res", Enum.GroupSide.Right)

local diag_tab = page:Create("Diagnostics")
local diag_left = diag_tab:Create("nc_group_diag_left", Enum.GroupSide.Left)
local diag_right = diag_tab:Create("nc_group_diag_right", Enum.GroupSide.Right)

local ui = {}
ui.consent = offers_ctrl:Switch("nc_consent", false, "\u{f023}")
ui.consent:ToolTip("nc_consent_tip")
ui.item_choice = offers_ctrl:Combo("nc_item_picker", { L("nc_no_item") }, 0)
ui.item_choice:Icon("\u{f0c8}")
ui.item_choice:ToolTip("nc_item_picker_tip")
ui.enchant_choice = offers_ctrl:Combo("nc_enchant_picker", { L("nc_no_enchant") }, 0)
ui.enchant_choice:Icon("\u{f0d0}")
ui.enchant_choice:ToolTip("nc_enchant_picker_tip")

ui.madstone = offers_res:Label("nc_madstone")
ui.madstone:Icon("\u{f3a5}")
ui.offers_status = offers_res:Label("nc_offers_status")
ui.offers_status:Icon("\u{f0c3}")
ui.preview_item = offers_res:Label("nc_preview_item")
ui.preview_item:Icon("\u{f0c8}")
ui.preview_enchant = offers_res:Label("nc_preview_enchant")
ui.preview_enchant:Icon("\u{f0d0}")
ui.bonus_lines = {
    offers_res:Label("nc_bonus_line_1"),
    offers_res:Label("nc_bonus_line_2"),
    offers_res:Label("nc_bonus_line_3"),
}
for _, line in ipairs(ui.bonus_lines) do
    line:Visible(false)
end
ui.status = offers_res:Label("nc_status")
ui.status:Icon("\u{f05a}")

ui.raw_item_index = raw_ctrl:Slider("nc_raw_item_index", 0, 255, 0)
ui.raw_item_tier = raw_ctrl:Slider("nc_raw_item_tier", 0, 3, 0)
ui.raw_enhancement = raw_ctrl:Slider("nc_raw_enhancement", 0, 255, 0)
ui.raw_status = raw_res:Label("nc_raw_status")
ui.raw_detail = raw_res:Label("nc_raw_detail")


ui.diag_reader = diag_left:Label("nc_diag_reader")
ui.debug = diag_left:Switch("nc_debug", false, "\u{f188}")
ui.diag_player = diag_right:Label("nc_diag_player")
ui.diag_vectors = diag_right:Label("nc_diag_vectors")

local state = {
    last_send = -math.huge,
    refresh_at = nil,
    next_refresh_at = 0,
    last_debug = nil,
    current_tier = nil,
    madstone = nil,
    item_offers = {},
    item_picker = { identities = {} },
    enchant_offers = {},
    enchant_picker = { identities = {} },
    last_error = nil,
}

local function friendly_name_for_id(id)
    local info = ABILITY_NAMES[id]
    if info then return info.name, info.label end
    return "ability_" .. tostring(id), "Ability " .. tostring(id)
end

local function build_offers(ids, is_enhancement)
    local offers = {}
    for tier = 0, TIER_COUNT - 1 do
        for slot = 0, SLOTS_PER_TIER - 1 do
            local flat = tier * SLOTS_PER_TIER + slot
            local id = ids[flat + 1]
            if type(id) ~= "number" or id == -1 then
                break
            end
            if id > 0 then
                local internal_name, label = friendly_name_for_id(id)
                offers[#offers + 1] = {
                    flat_index = flat,
                    tier = tier,
                    slot = slot,
                    ability_id = id,
                    internal_name = internal_name,
                    label = label,
                    is_enhancement = is_enhancement,
                }
            end
        end
    end
    return offers
end

local function resolve_current_craft_tier(trinkets, selected_trinkets, times_crafted)
    for tier = 0, TIER_COUNT - 1 do
        local first_choice = trinkets and trinkets[tier * SLOTS_PER_TIER + 1] or -1
        local selected = selected_trinkets and selected_trinkets[tier + 1] or -1
        local crafted = times_crafted and times_crafted[tier + 1] or 0
        if first_choice ~= -1 and selected < 0 and crafted > 0 then
            return tier
        end
    end
    return nil
end


local function read_neutral_snapshot()
    if not in_game() then return nil, "not in game" end
    local player = Players.GetLocal()
    if not player then return nil, "local player unavailable" end
    if type(Player.GetPlayerNeutralInfo) ~= "function" then
        return nil, "Player.GetPlayerNeutralInfo unavailable"
    end
    local ok, info = pcall(Player.GetPlayerNeutralInfo, player)
    if not ok or type(info) ~= "table" then
        return nil, "neutral info unavailable: " .. show(info)
    end
    local trinkets = info.trinket_choices
    local enhancements = info.enhancement_choices
    local selected_trinkets = info.selected_trinkets
    local selected_enhancements = info.selected_enhancements
    local times_crafted = info.times_crafted
    local madstone = info.current_madstone
    if type(trinkets) ~= "table" or type(enhancements) ~= "table" or
        type(selected_trinkets) ~= "table" or type(selected_enhancements) ~= "table" or
        type(times_crafted) ~= "table" or type(madstone) ~= "number" then
        return nil, "incomplete Player.GetPlayerNeutralInfo data"
    end
    local pid = Player.GetPlayerID(player)
    local team = Entity.GetTeamNum(player)
    local team_slot = Player.GetPlayerTeamSlot(player)

    local current_tier = resolve_current_craft_tier(trinkets, selected_trinkets, times_crafted)
    local item_offers = {}
    if current_tier ~= nil then
        for _, offer in ipairs(build_offers(trinkets, false)) do
            if offer.tier == current_tier then item_offers[#item_offers + 1] = offer end
        end
    end
    local enchant_offers = {}
    for _, offer in ipairs(build_offers(enhancements, true)) do
        if offer.tier == TIER_COUNT - 1 then enchant_offers[#enchant_offers + 1] = offer end
    end
    table.sort(enchant_offers, function(a, b)
        local aa = a.internal_name:lower() == "item_enhancement_audacious" and 0 or 1
        local bb = b.internal_name:lower() == "item_enhancement_audacious" and 0 or 1
        if aa ~= bb then return aa < bb end
        return a.label:lower() < b.label:lower()
    end)
    for _, offer in ipairs(enchant_offers) do
        offer.bonuses = TIER4_ENHANCEMENT_SUMMARIES[offer.internal_name:lower()]
    end

    return {
        player_id = pid,
        team = team,
        team_slot = team_slot,

        madstone = madstone,
        current_tier = current_tier,
        trinkets = trinkets,
        enhancements = enhancements,
        selected_trinkets = selected_trinkets,
        selected_enhancements = selected_enhancements,
        times_crafted = times_crafted,
        item_offers = item_offers,
        enchant_offers = enchant_offers,
    }
end

local function localized_offer_name(offer)
    local fallback_key = ENCHANT_NAME_KEYS[offer.internal_name]
    local ok, name = pcall(GameLocalizer.FindItem, offer.internal_name)
    if ok and type(name) == "string" and name ~= "" and
        (name:lower() ~= offer.label:lower() or not fallback_key or localization.GetLanguage() ~= "ru") then
        return name
    end
    if fallback_key then return L(fallback_key) end
    if ABILITY_NAMES[offer.ability_id] then return offer.label end
    return string.format(L("nc_unknown_item"), offer.ability_id)
end

local function sync_picker(widget, offers, empty_key, cache)
    local labels, identities, signature_parts = {}, {}, {}
    local old_identity = cache.identities[widget:Get() + 1]
    local selection = 0
    for index, offer in ipairs(offers) do
        local name = localized_offer_name(offer)
        local identity = string.format("%d:%d", offer.flat_index, offer.ability_id)
        labels[index] = name
        identities[index] = identity
        signature_parts[index] = identity .. ":" .. name
        if identity == old_identity then selection = index - 1 end
    end
    if #labels == 0 then labels[1] = L(empty_key) end
    local signature = table.concat(signature_parts, "|") .. "|" .. labels[1]
    if cache.signature ~= signature then
        cache.signature = signature
        cache.identities = identities
        widget:Update(labels, selection)
        if widget:Get() ~= selection then widget:Set(selection) end
    end
    widget:Disabled(#offers == 0)
end

local function selected_offers()
    return state.item_offers[ui.item_choice:Get() + 1],
        state.enchant_offers[ui.enchant_choice:Get() + 1]
end

local function set_status(key, detail)
    ui.status:ForceLocalization(L(key))
    ui.status:ToolTip(detail or "")
end

local function update_preview()
    local item, enchant = selected_offers()
    ui.preview_item:ForceLocalization(item and
        string.format(L("nc_item_name"), localized_offer_name(item)) or L("nc_preview_item"))
    ui.preview_enchant:ForceLocalization(enchant and
        string.format(L("nc_enchant_name"), localized_offer_name(enchant)) or L("nc_preview_enchant"))
    local bonuses = enchant and enchant.bonuses
    if enchant and not bonuses then bonuses = { "nc_bonus_unknown" } end
    for index, line in ipairs(ui.bonus_lines) do
        local key = bonuses and bonuses[index]
        line:Visible(key ~= nil)
        if key then line:ForceLocalization(L(key)) end
    end
    local can_craft = ui.consent:Get() and in_game()
    ui.roll_button:Disabled(not can_craft)
    ui.choose_button:Disabled(not can_craft or not item or not enchant)
end

local function update_offer_labels()
    sync_picker(ui.item_choice, state.item_offers, "nc_no_item", state.item_picker)
    sync_picker(ui.enchant_choice, state.enchant_offers, "nc_no_enchant", state.enchant_picker)
    update_preview()
end

local function clear_offer_labels()
    update_offer_labels()
end

local function debug_log(message)
    if ui.debug:Get() and state.last_debug ~= message then
        state.last_debug = message
        Log.Write("[NeutralCrafting] " .. message)
    end
end

local function describe_array(values)
    local result = {}
    for key, value in pairs(values) do
        result[#result + 1] = tostring(key) .. "=" .. tostring(value)
    end
    table.sort(result)
    return table.concat(result, ",")
end

local function refresh_offers(update_status)
    state.last_error = nil
    local ok, snap, err = pcall(read_neutral_snapshot)
    if not ok then
        err = snap
        snap = nil
    end
    if not snap then
        state.current_tier = nil
        state.madstone = nil
        state.item_offers = {}
        state.enchant_offers = {}
        clear_offer_labels()
        state.last_error = err
        ui.diag_reader:ForceLocalization(L("nc_read_error"))
        ui.diag_reader:ToolTip(show(err))
        ui.diag_player:ForceLocalization(L("nc_diag_player"))
        ui.diag_vectors:ForceLocalization(L("nc_diag_vectors"))
        ui.madstone:ForceLocalization(L("nc_madstone"))
        ui.offers_status:ForceLocalization(L("nc_read_error"))
        if update_status then set_status("nc_read_error", show(err)) end
        debug_log("read failed: " .. show(err))
        return
    end

    state.current_tier = snap.current_tier
    state.madstone = snap.madstone
    state.item_offers = snap.item_offers
    state.enchant_offers = snap.enchant_offers
    if ui.debug:Get() then
        debug_log(string.format("tier=%s madstone=%s itemOffers=%d enchantOffers=%d trinkets={%s} enhancements={%s} selected={%s} crafted={%s}",
            show(snap.current_tier), show(snap.madstone), #snap.item_offers, #snap.enchant_offers,
            describe_array(snap.trinkets), describe_array(snap.enhancements),
            describe_array(snap.selected_trinkets), describe_array(snap.times_crafted)))
    end

    ui.diag_reader:ForceLocalization(L("nc_diag_reader_ready"))
    ui.diag_reader:ToolTip("")
    ui.diag_player:ForceLocalization(string.format(L("nc_diag_player_info"),
        snap.player_id, show(snap.team), snap.team_slot))
    ui.diag_vectors:ForceLocalization(string.format(L("nc_diag_counts"),
        #snap.trinkets, #snap.enhancements))
    ui.madstone:ForceLocalization(string.format(L("nc_madstone_count"), snap.madstone))
    ui.offers_status:ForceLocalization(snap.current_tier ~= nil and
        string.format(L("nc_pending"), snap.current_tier + 1, #snap.item_offers) or L("nc_no_pending"))
    update_offer_labels()
    if not update_status then return end
    if snap.current_tier == nil then
        set_status("nc_no_pending")
    elseif #snap.item_offers == 0 then
        set_status("nc_no_items")
    elseif #snap.enchant_offers == 0 then
        set_status("nc_no_enchants")
    else
        set_status("nc_ready")
    end
end

local function can_send()
    if not in_game() then return false, L("nc_need_game") end
    if not ui.consent:Get() then return false, L("nc_need_consent") end
    local t = now()
    if t > 0 and (t - state.last_send) < SEND_COOLDOWN then
        return false, string.format(L("nc_wait"), SEND_COOLDOWN - (t - state.last_send))
    end
    return true, nil
end

local function send_json(message_name, json, label)
    local nc = NetChannel
    if not (nc and type(nc.SendNetMessage) == "function") then
        set_status("nc_send_unavailable")
        return false
    end
    local ok, accepted = pcall(nc.SendNetMessage, message_name, json)
    state.last_send = now()
    if not ok then
        set_status("nc_send_error", label .. ": " .. show(accepted))
        return false
    end
    if accepted == false then
        set_status("nc_send_refused", label)
        return false
    end
    set_status("nc_send_ok", label)
    return true, accepted
end

local function send_craft_and_refresh()
    local ok, reason = can_send()
    if not ok then
        set_status(reason)
        return false
    end
    local sent = send_json(MSG_CRAFT_NEUTRAL, "{}", "CraftNeutralItem")
    if sent then
        state.refresh_at = (now() > 0) and (now() + 0.9) or nil
    end
    return sent
end

local function send_chosen()
    local ok, reason = can_send()
    if not ok then
        set_status(reason)
        return false
    end
    local item, ench = selected_offers()
    if not item or not ench then
        set_status("nc_invalid_pick")
        return false
    end
    local enhancement_index = ench.flat_index - item.tier * SLOTS_PER_TIER
    if enhancement_index < 0 or enhancement_index > 255 then
        set_status("nc_invalid_index")
        return false
    end
    local payload = {
        neutral_item_index = item.slot,
        item_tier = item.tier,
        enhancement_index = enhancement_index,
    }
    local summary = string.format(
        "item=%s T%d slot %d + enchant=%s flat %d -> idx %d",
        item.internal_name, item.tier + 1, item.slot,
        ench.internal_name, ench.flat_index, enhancement_index)

    return send_json(MSG_CHOOSE_CRAFTED_NEUTRAL, json_encode_flat(payload),
        "ChooseCraftedNeutralItem " .. summary)
end

local function send_raw_craft()
    local ok, reason = can_send()
    if not ok then
        ui.raw_status:ForceLocalization(reason)
        return false
    end
    local sent = send_json(MSG_CRAFT_NEUTRAL, "{}", "CraftNeutralItem raw")
    ui.raw_status:ForceLocalization(L(sent and "nc_send_ok" or "nc_send_error"))
    return sent
end

local function send_raw_choose()
    local ok, reason = can_send()
    if not ok then
        ui.raw_status:ForceLocalization(reason)
        return false
    end
    local item_index = clamp_int(ui.raw_item_index:Get(), 0, 255, 0)
    local item_tier = clamp_int(ui.raw_item_tier:Get(), 0, 3, 0)
    local enhancement_index = clamp_int(ui.raw_enhancement:Get(), 0, 255, 0)
    local payload = {
        neutral_item_index = item_index,
        item_tier = item_tier,
        enhancement_index = enhancement_index,
    }
    local summary = string.format(
        "item=%d tier=%d enhancement=%d",
        item_index, item_tier, enhancement_index)
    local sent = send_json(MSG_CHOOSE_CRAFTED_NEUTRAL, json_encode_flat(payload),
        "ChooseCraftedNeutralItem raw " .. summary)
    ui.raw_status:ForceLocalization(L(sent and "nc_send_ok" or "nc_send_error"))
    ui.raw_detail:ForceLocalization(string.format(L("nc_raw_detail_values"), item_index, item_tier, enhancement_index))
    return sent
end

offers_ctrl:Button("nc_refresh_offers", function()
    refresh_offers(true)
end)
ui.roll_button = offers_ctrl:Button("nc_send_craftneutralitem_roll", send_craft_and_refresh)
ui.roll_button:Icon("\u{f0c3}")
ui.roll_button:ToolTip("nc_roll_tip")
ui.choose_button = offers_ctrl:Button("nc_send_chosen_item", send_chosen)
ui.choose_button:Icon("\u{f00c}")
ui.choose_button:ToolTip("nc_choose_tip")
ui.item_choice:SetCallback(update_preview)
ui.enchant_choice:SetCallback(update_preview)
ui.consent:SetCallback(update_preview)

raw_ctrl:Button("nc_send_raw_craftneutralitem", send_raw_craft)
raw_ctrl:Button("nc_send_raw_choosecraftedneutralitem", send_raw_choose)


diag_left:Label("nc_reads_neutral_choices")
diag_right:Label("nc_current_tier_items")

function audit.OnUpdateEx()
    if not in_game() then return end
    local t = now()
    if state.refresh_at ~= nil then
        if t >= state.refresh_at then
            state.refresh_at = nil
            local ok, err = pcall(refresh_offers, true)
            if not ok then
                state.last_error = err
                set_status("nc_refresh_error", show(err))
            end
        end
    end
    if t >= state.next_refresh_at and ui.consent:Get() then
        state.next_refresh_at = t + 1
        refresh_offers(false)
    end
end

function audit.OnGameEnd()
    state.last_send = -math.huge
    state.refresh_at = nil
    state.next_refresh_at = 0
    state.last_debug = nil

    state.current_tier = nil
    state.madstone = nil
    state.item_offers = {}
    state.enchant_offers = {}
    clear_offer_labels()
    ui.madstone:ForceLocalization(L("nc_madstone"))
    ui.offers_status:ForceLocalization(L("nc_offers_status"))
    set_status("nc_status")
end

audit._test = {
    ABILITY_NAMES = ABILITY_NAMES,
    TIER4_ENHANCEMENT_SUMMARIES = TIER4_ENHANCEMENT_SUMMARIES,
    resolve_current_craft_tier = resolve_current_craft_tier,
    build_offers = build_offers,


    read_neutral_snapshot = read_neutral_snapshot,
    json_encode_flat = json_encode_flat,
    normalize_int = normalize_int,
    state = state,
}

update_offer_labels()

return audit
