-- Neutral Crafting - standalone Umbrella / UC.Zone Lua 5.4 script
--
-- Reads the local player's replicated PlayerNeutralChoices_t from client
-- memory (read-only) and builds the same rolled-offer picker as the standalone
-- Divine NeutralCrafting plugin:
--   * item selector: only rolled items from the current crafting tier
--   * enchant selector: all rolled Tier 4 enchantments
--   * Send CraftNeutralItem (roll) + refresh
--   * Send chosen item + enchant
--   * manual raw-index fallback
--
-- Safety:
--   * No memory writes, no file I/O, no automatic sends or loops.
--   * Every send requires the consent switch and is rate limited.
--   * Use only in a private/consenting lobby.

local audit = {}

local ok_json, JSON = pcall(require, "assets.JSON")
if not ok_json then JSON = nil end

local MSG_CRAFT_NEUTRAL = "CDOTAClientMsg_CraftNeutralItem"
local MSG_CHOOSE_CRAFTED_NEUTRAL = "CDOTAClientMsg_ChooseCraftedNeutralItem"
local SEND_COOLDOWN = 2.0
local TIER_COUNT = 4
local SLOTS_PER_TIER = 9
local TOTAL_CHOICES = TIER_COUNT * SLOTS_PER_TIER

-- Current client layout used by the standalone Divine NeutralCraftingReader
-- (Dota build 7037). Keep these offsets in one place if a future patch moves
-- the replicated client fields.
local CLIENT_GLOBAL_ENTITY_SYSTEM = 0x5c1a620
local VT_DOTA_DATA_NONSPECTATOR = 0x52dd158
local VT_DOTA_DATA_RADIANT = 0x52dd888
local VT_DOTA_DATA_DIRE = 0x52ddfb8

local DATA_TEAM_VECTOR_COUNT = 0x5f0
local DATA_TEAM_VECTOR_POINTER = 0x5f8
local DATA_TEAM_STRIDE = 0x12e0
local CURRENT_MADSTONE_OFFSET = 0x100c
local TRINKET_CHOICES_OFFSET = 0x1018
local ENHANCEMENT_CHOICES_OFFSET = 0x10a8
local SELECTED_TRINKETS_OFFSET = 0x1138
local SELECTED_ENHANCEMENTS_OFFSET = 0x1148
local TIMES_CRAFTED_OFFSET = 0x1158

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
    ["item_enhancement_audacious"] =
        "100 attack speed, 80 magic damage, +10% incoming damage",
    ["item_enhancement_evolved"] =
        "20% item potency, 20 primary stat (12 universal)",
    ["item_enhancement_feverish"] =
        "15% cooldown reduction, -20% max mana",
    ["item_enhancement_fleetfooted"] =
        "115 move speed (no boot stacking)",
    ["item_enhancement_hulking"] =
        "5% max health, 1.5% max health regen, -30 attack speed",
    ["item_enhancement_manic"] =
        "18% lower base attack time, 20 cast speed, -20% vision",
    ["item_enhancement_timeless"] =
        "15% debuff amp, 10% spell amp",
    ["item_enhancement_vampiric"] =
        "30% attack lifesteal, 20% spell lifesteal, 300 night vision",
}

-- ---------------------------------------------------------------------------
-- Generic helpers
-- ---------------------------------------------------------------------------

local function show(v)
    if v == nil then return "nil" end
    return tostring(v)
end

local function now()
    local ok, t = pcall(function() return GameRules.GetGameTime() end)
    if ok and type(t) == "number" then return t end
    return 0
end

local function get_api(name)
    -- Direct references keep working even when a loader uses a custom
    -- global environment where _G is not exposed.
    if name == "GameRules" then return GameRules end
    if name == "Engine" then return Engine end
    if name == "Heroes" then return Heroes end
    if name == "Hero" then return Hero end
    if name == "Entity" then return Entity end
    if name == "NPC" then return NPC end
    if name == "NetChannel" then return NetChannel end
    if name == "Menu" then return Menu end
    if name == "Enum" then return Enum end
    if name == "Memory" then return Memory end
    if name == "memory" then return memory end
    if name == "ProcessMemory" then return ProcessMemory end
    if name == "Process" then return Process end
    if name == "ProcessMgr" then return ProcessMgr end
    if name == "Native" then return Native end
    if name == "NativeMemory" then return NativeMemory end
    if name == "NativeUtils" then return NativeUtils end
    if name == "Utils" then return Utils end
    if name == "Modules" then return Modules end
    if name == "Module" then return Module end
    if name == "System" then return System end
    if name == "Mem" then return Mem end
    if name == "MemoryManager" then return MemoryManager end
    if name == "Globals" then return Globals end
    if name == "GlobalVars" then return GlobalVars end
    if name == "uint64" then return uint64 end

    -- Some loaders expose globals through a metatable (__index) instead of
    -- raw entries. Try normal indexing as a fallback.
    local ok_g, g_val = pcall(function() return _G[name] end)
    if ok_g and g_val ~= nil then return g_val end
    return nil
end

local function in_game()
    local E = get_api("Engine")
    if E and type(E.IsInGame) == "function" then
        local ok, v = pcall(E.IsInGame)
        if ok then return v == true end
    end
    return false
end

local function source_table(v)
    local tv = type(v)
    if tv == "table" then return v end
    if tv == "userdata" or tv == "cdata" then
        local ok, mt = pcall(getmetatable, v)
        if ok and type(mt) == "table" then
            local ok_idx, idx = pcall(function() return mt.__index end)
            if ok_idx and type(idx) == "table" then return idx end
        end
    end
    return nil
end

local function safe_pairs(tbl)
    local out = {}
    local src = source_table(tbl)
    if not src then return out end
    local ok = pcall(function()
        for k, v in pairs(src) do
            out[#out + 1] = { k, v }
        end
    end)
    if not ok then return {} end
    return out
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

local function read_stable_string(v)
    if type(v) ~= "string" then return nil end
    local n = normalize_int(v)
    if n == nil then return nil end
    local out = {}
    local cur = n
    while cur ~= 0 and #out < 256 do
        out[#out + 1] = string.char(cur % 256)
        cur = math.floor(cur / 256)
    end
    if #out < 2 then return nil end
    return table.concat(out)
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

-- ---------------------------------------------------------------------------
-- Menu
-- ---------------------------------------------------------------------------

local page = Menu.Create("General", "Scripts", "Neutral Crafting")

local offers_tab = page:Create("Rolled offers")
local offers_ctrl = offers_tab:Create("Roll controls", Enum.GroupSide.Left)
local offers_res = offers_tab:Create("Rolled offers", Enum.GroupSide.Right)

local raw_tab = page:Create("Advanced raw")
local raw_ctrl = raw_tab:Create("Raw CraftNeutral indices", Enum.GroupSide.Left)
local raw_res = raw_tab:Create("Raw result", Enum.GroupSide.Right)

local diag_tab = page:Create("Diagnostics")
local diag_left = diag_tab:Create("Memory / API detection", Enum.GroupSide.Left)
local diag_right = diag_tab:Create("Reader state", Enum.GroupSide.Right)

local ui = {}
ui.consent = offers_ctrl:Switch("Private lobby / consent", false)
ui.item_choice = offers_ctrl:Slider("NC item pick (1-9)", 1, 9, 1)
ui.enchant_choice = offers_ctrl:Slider("NC Tier 4 enchant pick (1-9)", 1, 9, 1)
ui.status = offers_res:Label("NC status: idle")
ui.offers_status = offers_res:Label("NC offers status: press Refresh offers")
ui.selection = offers_res:Label("NC selected: -")
ui.item_lines = {}
ui.enchant_lines = {}
for i = 1, SLOTS_PER_TIER do
    ui.item_lines[i] = offers_res:Label("NC item " .. i .. ": -")
end
for i = 1, SLOTS_PER_TIER do
    ui.enchant_lines[i] = offers_res:Label("NC enchant " .. i .. ": -")
end

ui.raw_item_index = raw_ctrl:Slider("NC raw neutral_item_index (0-255)", 0, 255, 0)
ui.raw_item_tier = raw_ctrl:Slider("NC raw item_tier (0-3)", 0, 3, 0)
ui.raw_enhancement = raw_ctrl:Slider("NC raw enhancement_index (0-255)", 0, 255, 0)
ui.raw_status = raw_res:Label("NC raw result: idle")
ui.raw_detail = raw_res:Label("NC raw detail: -")

ui.diag_reader = diag_left:Label("NC reader: not scanned")
ui.diag_base = diag_left:Label("NC module base: -")
ui.diag_entity = diag_right:Label("NC entity: -")
ui.diag_player = diag_right:Label("NC player/team/slot: -")
ui.diag_vectors = diag_right:Label("NC vectors: -")

local state = {
    last_send = -math.huge,
    refresh_at = nil,
    adapter = nil,
    client_base = nil,
    data_entity = nil,
    data_entities = nil,
    current_tier = nil,
    madstone = nil,
    item_offers = {},
    enchant_offers = {},
    last_error = nil,
}

-- ---------------------------------------------------------------------------
-- API / memory discovery
-- ---------------------------------------------------------------------------

local MEMORY_TABLE_NAMES = {
    "Memory", "memory", "ProcessMemory", "Process", "Native", "NativeMemory",
    "Engine", "Game", "Utils", "Modules", "Module", "System", "NativeUtils",
    "Mem", "ProcessMgr", "MemoryManager", "Globals", "GlobalVars",
}

local EXCLUDED_API_NAMES = {
    ["_G"] = true, ["string"] = true, ["table"] = true,
    ["math"] = true, ["io"] = true, ["os"] = true, ["coroutine"] = true,
    ["package"] = true, ["debug"] = true, ["utf8"] = true, ["bit"] = true,
    ["bit32"] = true, ["ffi"] = true, ["jit"] = true, ["require"] = true,
}

local function looks_memory_table_name(name)
    local n = tostring(name):lower()
    return n:find("memory", 1, true) ~= nil or
        n:find("process", 1, true) ~= nil or
        n:find("native", 1, true) ~= nil or
        n:find("module", 1, true) ~= nil or
        n == "engine" or n == "utils" or n == "system" or n == "mem"
end

-- Forward declarations: used while scanning API tables, defined below.
local classify_read_key
local looks_module_base_key

local function env_roots()
    local out, seen = {}, {}
    local function add(name, root)
        if type(root) == "table" and not seen[root] then
            seen[root] = true
            out[#out + 1] = { name = name, root = root }
        end
    end
    add("_G", _G)
    return out
end

local function collect_api_tables()
    local result = {}
    local seen = {}
    local MAX_API_TABLES = 256
    local function add(name, tbl, depth)
        if #result >= MAX_API_TABLES then return end
        local tv = type(tbl)
        if (tv ~= "table" and tv ~= "userdata" and tv ~= "cdata") then return end
        if seen[tbl] or depth > 2 then return end
        seen[tbl] = true
        result[#result + 1] = { name = name, tbl = tbl }
        if depth >= 2 or not source_table(tbl) then return end
        for _, kv in ipairs(safe_pairs(tbl)) do
            local k, v = kv[1], kv[2]
            local vt = type(v)
            if type(k) == "string" and (vt == "table" or vt == "userdata" or vt == "cdata") and
                (depth == 0 or looks_memory_table_name(k)) and
                not EXCLUDED_API_NAMES[k] then
                add(name .. "." .. k, v, depth + 1)
            end
        end
    end

    -- Scan every non-stdlib global API table/userdata (not just tables that
    -- match a guessed name), so an unfamiliar module name can still be found.
    for _, root in ipairs(env_roots()) do
        for _, kv in ipairs(safe_pairs(root.root)) do
            local k, v = kv[1], kv[2]
            local vt = type(v)
            if type(k) == "string" and (vt == "table" or vt == "userdata" or vt == "cdata") and
                not EXCLUDED_API_NAMES[k] then
                add(root.name .. "." .. k, v, 0)
            end
        end
    end
    for _, name in ipairs(MEMORY_TABLE_NAMES) do
        local tbl = get_api(name)
        if tbl ~= nil then add(name, tbl, 0) end
    end
    return result
end

local function collect_function_candidates()
    local out = {}
    local seen = {}
    local function add(path, owner, key, fn)
        if type(fn) ~= "function" or seen[fn] ~= nil then return end
        seen[fn] = true
        out[#out + 1] = { path = path, owner = owner, key = key, fn = fn }
    end

    for _, root in ipairs(env_roots()) do
        for _, kv in ipairs(safe_pairs(root.root)) do
            local k, v = kv[1], kv[2]
            if type(k) == "string" and type(v) == "function" then
                add(root.name .. "." .. k, nil, k, v)
            end
        end
    end
    for _, entry in ipairs(collect_api_tables()) do
        if source_table(entry.tbl) then
            for _, kv in ipairs(safe_pairs(entry.tbl)) do
                local k, v = kv[1], kv[2]
                if type(k) == "string" and type(v) == "function" then
                    add(entry.name .. "." .. k, entry.tbl, k, v)
                end
            end
        end
    end
    return out
end

function classify_read_key(key)
    local k = tostring(key):lower()
    if k:sub(1, 4) ~= "read" then return nil end
    if k:find("byte", 1, true) or k:find("u8", 1, true) or k:find("i8", 1, true) or
        k:find("int8", 1, true) or k:find("char", 1, true) then
        return "byte"
    end
    if k:find("16", 1, true) or k:find("short", 1, true) then
        return nil
    end
    if k:find("buffer", 1, true) or k:find("bytes", 1, true) or
        k:find("block", 1, true) or k:find("memory", 1, true) or k == "read" then
        return "bytes"
    end
    if k:find("64", 1, true) or k:find("qword", 1, true) or
        k:find("ptr", 1, true) or k:find("pointer", 1, true) or
        k:find("address", 1, true) then
        return "ptr"
    end
    if k:find("32", 1, true) or k:find("int", 1, true) or
        k:find("uint", 1, true) or k:find("dword", 1, true) or
        k:find("u32", 1, true) or k:find("i32", 1, true) then
        return "int32"
    end
    if k:find("float", 1, true) or k:find("single", 1, true) then
        return "float"
    end
    return nil
end

function looks_module_base_key(key)
    local k = tostring(key):lower()
    if k == "getbase" or k == "getbaseaddress" or k == "baseaddress" or
        k == "getimagebase" or k == "imagebase" or k == "getmodulehandle" or
        k == "getmodulehandlea" or k == "getmodulehandlew" or
        k == "modulebase" or k == "getmodbase" or k == "getprocessmodulebase" then
        return true
    end
    if k:find("module", 1, true) or k:find("image", 1, true) then
        return k:find("base", 1, true) ~= nil or
            k:find("address", 1, true) ~= nil or
            k:find("handle", 1, true) ~= nil or
            k:find("get", 1, true) ~= nil
    end
    return false
end

local function call_variants(fn, owner, args_list)
    if type(fn) ~= "function" then return nil end
    for _, args in ipairs(args_list) do
        local ok, a, b = pcall(fn, table.unpack(args))
        if ok and a ~= nil then return a, b end
    end
    if owner ~= nil then
        for _, args in ipairs(args_list) do
            local full = { owner }
            for i = 1, #args do full[#full + 1] = args[i] end
            local ok, a, b = pcall(fn, table.unpack(full))
            if ok and a ~= nil then return a, b end
        end
    end
    return nil
end

local function address_variants(addr)
    local out = { { addr }, { string.format("0x%X", addr) } }
    local u64 = get_api("uint64")
    if type(u64) == "function" then
        local ok, wrapped = pcall(u64, addr)
        if ok and wrapped ~= nil then out[#out + 1] = { wrapped } end
    end
    return out
end

local function candidate_module_base_entries()
    local out = {}
    for _, cand in ipairs(collect_function_candidates()) do
        if looks_module_base_key(cand.key) then
            out[#out + 1] = cand
        end
    end
    return out
end

local function module_base_from_result(result)
    local n = normalize_int(result)
    if n ~= nil then return n end
    if type(result) == "table" then
        for _, k in ipairs({ "Base", "base", "BaseAddress", "base_address",
            "Address", "address", "Start", "start", "ModuleBase", "module_base" }) do
            n = normalize_int(result[k])
            if n ~= nil then return n end
        end
    end
    return nil
end

local function call_module_base(cand, module_name)
    local args_list = {
        { module_name },
        { module_name:upper() },
        { module_name:lower() },
        { module_name:gsub("%.dll$", "") },
        {},
    }
    local res = call_variants(cand.fn, cand.owner, args_list)
    return module_base_from_result(res)
end

local function call_scalar_read(cand, addr)
    local res = call_variants(cand.fn, cand.owner, address_variants(addr))
    return normalize_int(res)
end

local function call_buffer_read(cand, addr, size)
    local variants = {}
    for _, a in ipairs(address_variants(addr)) do
        variants[#variants + 1] = { a[1], size }
    end
    local res = call_variants(cand.fn, cand.owner, variants)
    if type(res) == "string" then return res end
    if type(res) == "table" and #res >= size then
        local out = {}
        for i = 1, size do
            local b = normalize_int(res[i])
            if b == nil then return nil end
            out[i] = string.char(b % 256)
        end
        return table.concat(out)
    end
    local n = normalize_int(res)
    if n ~= nil then return n end
    return nil
end

local function bytes_from_int32(n)
    if n == nil then return nil end
    n = math.floor(n) % 4294967296
    return string.char(
        n % 256,
        math.floor(n / 256) % 256,
        math.floor(n / 65536) % 256,
        math.floor(n / 16777216) % 256)
end

local function make_adapter(cand)
    local adapter = { kind = cand.kind, path = cand.path }

    if cand.kind == "bytes" then
        adapter.read_bytes = function(addr, size)
            local raw = call_buffer_read(cand, addr, size)
            if type(raw) == "string" and #raw >= size then
                return raw:sub(1, size)
            end
            if type(raw) == "number" then
                local b = bytes_from_int32(raw)
                if b and size <= 4 then return b:sub(1, size) end
            end
            return nil
        end
    elseif cand.kind == "int32" then
        adapter.read_bytes = function(addr, size)
            local parts = {}
            local need = math.ceil(size / 4) * 4
            for i = 0, need - 1, 4 do
                local n = call_scalar_read(cand, addr + i)
                local b = bytes_from_int32(n)
                if not b then return nil end
                parts[#parts + 1] = b
            end
            return table.concat(parts):sub(1, size)
        end
    elseif cand.kind == "ptr" then
        adapter.read_bytes = function(addr, size)
            local parts = {}
            local need = math.ceil(size / 4) * 4
            for i = 0, need - 1, 4 do
                local n = call_scalar_read(cand, addr + i)
                if n == nil then return nil end
                local lo = n % 4294967296
                parts[#parts + 1] = bytes_from_int32(lo)
            end
            return table.concat(parts):sub(1, size)
        end
    elseif cand.kind == "byte" then
        adapter.read_bytes = function(addr, size)
            local parts = {}
            for i = 0, size - 1 do
                local n = call_scalar_read(cand, addr + i)
                if n == nil then return nil end
                parts[#parts + 1] = string.char(n % 256)
            end
            return table.concat(parts)
        end
    else
        return nil
    end

    adapter.read_bytes = adapter.read_bytes
    adapter.i32 = function(addr)
        local raw = adapter.read_bytes(addr, 4)
        if not raw or #raw < 4 then return nil end
        return string.unpack("<i4", raw)
    end
    adapter.u32 = function(addr)
        local raw = adapter.read_bytes(addr, 4)
        if not raw or #raw < 4 then return nil end
        return string.unpack("<I4", raw)
    end
    adapter.ptr = function(addr)
        local raw = adapter.read_bytes(addr, 8)
        if not raw or #raw < 8 then return nil end
        return string.unpack("<I8", raw)
    end
    return adapter
end

local function validate_read_candidate(cand, base)
    local adapter = make_adapter(cand)
    if not adapter then return nil end
    local raw = adapter.read_bytes(base, 4)
    if type(raw) == "string" and #raw >= 2 and raw:sub(1, 2) == "MZ" then
        return adapter
    end
    local u = adapter.u32 and adapter.u32(base)
    if u ~= nil and (u % 65536) == 0x5A4D then
        return adapter
    end
    return nil
end

local function discover_memory_environment()
    local functions = collect_function_candidates()
    local read_cands = {}
    for _, cand in ipairs(functions) do
        local kind = classify_read_key(cand.key)
        if kind and kind ~= "float" then
            cand.kind = kind
            read_cands[#read_cands + 1] = cand
        end
    end

    local base_cands = candidate_module_base_entries()
    local preferred_read = {}
    for _, kind in ipairs({ "bytes", "int32", "ptr", "byte" }) do
        for _, cand in ipairs(read_cands) do
            if cand.kind == kind then
                preferred_read[#preferred_read + 1] = cand
            end
        end
    end

    local notes = {}
    for _, bcand in ipairs(base_cands) do
        local base = call_module_base(bcand, "client.dll")
        if base ~= nil and base > 0x10000 then
            for _, rcand in ipairs(preferred_read) do
                local adapter = validate_read_candidate(rcand, base)
                if adapter then
                    return adapter, base,
                        bcand.path .. " + " .. rcand.path
                end
            end
            notes[#notes + 1] = bcand.path .. " returned non-MZ base"
        else
            notes[#notes + 1] = bcand.path .. " failed"
        end
    end

    if #base_cands == 0 then
        notes[#notes + 1] = "no module-base function found"
    end
    if #read_cands == 0 then
        notes[#notes + 1] = "no read function found"
    end
    table.insert(notes, 1, string.format(
        "scanned functions=%d reads=%d baseCandidates=%d",
        #functions, #read_cands, #base_cands))
    local paths = {}
    for i, cand in ipairs(functions) do
        if i > 120 then break end
        paths[#paths + 1] = cand.path
    end
    print("[NeutralCrafting] API scan (" .. #functions .. " candidates): " ..
        table.concat(paths, ", "))
    return nil, nil, table.concat(notes, "; ")
end

-- ---------------------------------------------------------------------------
-- NeutralChoices reader
-- ---------------------------------------------------------------------------

local function read_i32_array(adapter, addr, count)
    local raw = adapter.read_bytes(addr, count * 4)
    if type(raw) == "string" and #raw >= count * 4 then
        local out = {}
        for i = 0, count - 1 do
            out[i + 1] = string.unpack("<i4", raw, i * 4 + 1)
        end
        return out
    end
    local out = {}
    for i = 0, count - 1 do
        local v = adapter.i32(addr + i * 4)
        if v == nil then return nil end
        out[i + 1] = v
    end
    return out
end

local function try_local_player()
    local H = get_api("Heroes")
    local E = get_api("Entity")
    local Hero = get_api("Hero")
    if not (H and type(H.GetLocal) == "function") then
        return nil, nil, "Heroes.GetLocal unavailable"
    end
    local ok, hero = pcall(H.GetLocal)
    if not ok or hero == nil then return nil, nil, "local hero unavailable" end

    local pid = nil
    if Hero and type(Hero.GetPlayerID) == "function" then
        local ok_pid, v = pcall(Hero.GetPlayerID, hero)
        if ok_pid then pid = normalize_int(v) end
    end
    local team = nil
    if E and type(E.GetTeamNum) == "function" then
        local ok_t, v = pcall(E.GetTeamNum, hero)
        if ok_t then team = normalize_int(v) end
    end
    return pid, team, nil
end

local function find_data_entities(adapter, base)
    local g_es = adapter.ptr(base + CLIENT_GLOBAL_ENTITY_SYSTEM)
    if g_es == nil or g_es < 0x10000 then
        return nil, "g_pEntitySystem at client.dll+0x5c1a620 is null"
    end

    local vtable_kind = {
        [base + VT_DOTA_DATA_RADIANT] = "radiant",
        [base + VT_DOTA_DATA_DIRE] = "dire",
        [base + VT_DOTA_DATA_NONSPECTATOR] = "nonspectator",
    }
    local found = {}
    local function scan_chunks(first_chunk, last_chunk)
        for chunk = first_chunk, last_chunk do
            local chunk_ptr = adapter.ptr(g_es + chunk * 8)
            if chunk_ptr ~= nil and chunk_ptr >= 0x10000 then
                for slot = 0, 511 do
                    local index = chunk * 512 + slot
                    local element = chunk_ptr + slot * 0x70
                    local handle = adapter.u32(element + 0x10)
                    if handle ~= nil and handle ~= 0 and (handle % 0x8000) == index then
                        local entity_ptr = adapter.ptr(element)
                        if entity_ptr ~= nil and entity_ptr >= 0x10000 then
                            local vt = adapter.ptr(entity_ptr)
                            local kind = vt and vtable_kind[vt]
                            if kind and not found[kind] then
                                found[kind] = entity_ptr
                            end
                        end
                    end
                end
            end
            if found.radiant and found.dire then return end
        end
    end

    -- Data entities are created early, so check the first chunk first.
    scan_chunks(0, 0)
    if not (found.radiant and found.dire) then scan_chunks(1, 7) end
    if not (found.radiant and found.dire) then
        scan_chunks(8, 63)
    end

    if not found.radiant and not found.dire and not found.nonspectator then
        return nil, "no dota_data entity vtable found in entity system"
    end
    return found, nil
end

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
                -- The game fills each tier block from slot 0 and uses -1 as
                -- the end-of-offers sentinel (same as the HUD picker).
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
    -- Mirrors CDOTA_HUD_NeutralItemPicker::UpdateDirtyPanel:
    -- the active craft is the first tier with rolled trinket choices,
    -- no artifact chosen yet, and at least one craft (roll) performed.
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

local function read_neutral_snapshot(adapter, base)
    local pid, team, player_err = try_local_player()
    if pid == nil or pid < 0 or pid > 31 then
        return nil, "local player id unavailable (" .. show(player_err) .. ")"
    end
    local team_slot = pid % 5

    local entities, find_err = find_data_entities(adapter, base)
    if not entities then return nil, find_err end

    local use_dire = team == 3
    if team == nil then use_dire = pid >= 5 end
    local entity = use_dire and (entities.dire or entities.radiant)
        or (entities.radiant or entities.dire)
    if not entity then
        return nil, "matching dota_data entity not found"
    end

    local count = adapter.i32(entity + DATA_TEAM_VECTOR_COUNT)
    local ptr = adapter.ptr(entity + DATA_TEAM_VECTOR_POINTER)
    if count == nil or count <= 0 or count > 32 or ptr == nil or ptr < 0x10000 then
        return nil, "DataTeam vector invalid (count=" .. show(count) .. " ptr=" .. show(ptr) .. ")"
    end
    if team_slot < 0 or team_slot >= count then
        return nil, string.format(
            "team slot %d outside DataTeam vector count %d (player id %d)",
            team_slot, count, pid)
    end

    local team_data = ptr + team_slot * DATA_TEAM_STRIDE
    local madstone = adapter.i32(team_data + CURRENT_MADSTONE_OFFSET)
    local trinkets = read_i32_array(adapter, team_data + TRINKET_CHOICES_OFFSET, TOTAL_CHOICES)
    local enhancements = read_i32_array(adapter, team_data + ENHANCEMENT_CHOICES_OFFSET, TOTAL_CHOICES)
    local selected_trinkets = read_i32_array(adapter, team_data + SELECTED_TRINKETS_OFFSET, TIER_COUNT)
    local selected_enhancements = read_i32_array(adapter, team_data + SELECTED_ENHANCEMENTS_OFFSET, TIER_COUNT)
    local times_crafted = read_i32_array(adapter, team_data + TIMES_CRAFTED_OFFSET, TIER_COUNT)
    if not (trinkets and enhancements and selected_trinkets and
        selected_enhancements and times_crafted and madstone ~= nil) then
        return nil, "failed to read PlayerNeutralChoices fields"
    end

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
        offer.summary = TIER4_ENHANCEMENT_SUMMARIES[offer.internal_name:lower()]
    end

    return {
        player_id = pid,
        team = team,
        team_slot = team_slot,
        data_entity = entity,
        data_entity_kind = use_dire and "dire" or "radiant",
        vector_count = count,
        vector_pointer = ptr,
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

-- ---------------------------------------------------------------------------
-- UI refresh / network sends
-- ---------------------------------------------------------------------------

local function enchant_label(offer)
    local base = offer.label
    if offer.summary and offer.summary ~= "" then
        return base .. " - " .. offer.summary
    end
    return base
end

local function clear_offer_labels()
    for i = 1, SLOTS_PER_TIER do
        ui.item_lines[i]:Name("NC item " .. i .. ": -")
        ui.enchant_lines[i]:Name("NC enchant " .. i .. ": -")
    end
    ui.selection:Name("NC selected: -")
end

local function update_offer_labels()
    for i = 1, SLOTS_PER_TIER do
        local item = state.item_offers[i]
        if item then
            ui.item_lines[i]:Name(string.format(
                "NC item %d: %s (T%d slot %d, id %d)",
                i, item.label, item.tier + 1, item.slot, item.ability_id))
        else
            ui.item_lines[i]:Name("NC item " .. i .. ": -")
        end
        local ench = state.enchant_offers[i]
        if ench then
            ui.enchant_lines[i]:Name(string.format(
                "NC enchant %d: %s",
                i, enchant_label(ench)))
        else
            ui.enchant_lines[i]:Name("NC enchant " .. i .. ": -")
        end
    end
    local item_idx = clamp_int(ui.item_choice:Get(), 1, SLOTS_PER_TIER, 1)
    local ench_idx = clamp_int(ui.enchant_choice:Get(), 1, SLOTS_PER_TIER, 1)
    local item = state.item_offers[item_idx]
    local ench = state.enchant_offers[ench_idx]
    ui.selection:Name(string.format(
        "NC selected: item %s | enchant %s",
        item and (item.label .. " (T" .. (item.tier + 1) .. ")") or "(none)",
        ench and ench.label or "(none)"))
end

local function refresh_offers()
    state.last_error = nil

    if not state.adapter or not state.client_base then
        local adapter, base, detail = discover_memory_environment()
        if not adapter then
            state.adapter = nil
            state.client_base = nil
            state.item_offers = {}
            state.enchant_offers = {}
            clear_offer_labels()
            ui.diag_reader:Name("NC reader: memory API unavailable - " .. show(detail))
            ui.diag_base:Name("NC module base: unavailable")
            ui.offers_status:Name("NC offers: reader API unavailable; use Advanced raw")
            state.last_error = detail
            print("[NeutralCrafting] reader unavailable: " .. show(detail))
            return
        end
        state.adapter = adapter
        state.client_base = base
        ui.diag_reader:Name("NC reader: " .. show(adapter.path))
        ui.diag_base:Name(string.format("NC module base: 0x%X", base))
        print(string.format("[NeutralCrafting] reader %s base=0x%X", show(adapter.path), base))
    end

    local snap, err = read_neutral_snapshot(state.adapter, state.client_base)
    if not snap then
        state.item_offers = {}
        state.enchant_offers = {}
        clear_offer_labels()
        state.last_error = err
        ui.diag_entity:Name("NC entity: read failed")
        ui.diag_player:Name("NC player/team/slot: -")
        ui.diag_vectors:Name("NC vectors: -")
        ui.offers_status:Name("NC offers unavailable: " .. show(err))
        print("[NeutralCrafting] read failed: " .. show(err))
        return
    end

    state.data_entity = snap.data_entity
    state.current_tier = snap.current_tier
    state.madstone = snap.madstone
    state.item_offers = snap.item_offers
    state.enchant_offers = snap.enchant_offers

    ui.diag_entity:Name(string.format(
        "NC entity: %s 0x%X",
        show(snap.data_entity_kind), snap.data_entity))
    ui.diag_player:Name(string.format(
        "NC player/team/slot: pid=%d team=%s slot=%d",
        snap.player_id, show(snap.team), snap.team_slot))
    ui.diag_vectors:Name(string.format(
        "NC vectors: count=%d timesCrafted=%s selected=%s",
        snap.vector_count,
        table.concat(snap.times_crafted, ","),
        table.concat(snap.selected_trinkets, ",")))

    local status
    if snap.current_tier ~= nil then
        status = string.format(
            "Madstones: %d | pending craft: Tier %d | %d tier %d items | %d tier 4 enchants",
            snap.madstone, snap.current_tier + 1,
            #snap.item_offers, snap.current_tier + 1, #snap.enchant_offers)
    else
        status = string.format(
            "Madstones: %d | no pending craft | %d tier 4 enchants",
            snap.madstone, #snap.enchant_offers)
    end
    ui.offers_status:Name("NC offers: " .. status)
    update_offer_labels()

    if snap.current_tier == nil then
        ui.status:Name("NC status: no pending craft - press CraftNeutralItem (roll) + refresh")
    elseif #snap.item_offers == 0 then
        ui.status:Name(string.format(
            "NC status: no rolled Tier %d items yet - press CraftNeutralItem (roll) + refresh",
            snap.current_tier + 1))
    elseif #snap.enchant_offers == 0 then
        ui.status:Name("NC status: no rolled Tier 4 enchantments yet")
    else
        ui.status:Name("NC status: offers ready")
    end
    print("[NeutralCrafting] " .. status)
end

local function can_send(label)
    if not in_game() then return false, "not in game" end
    if not ui.consent:Get() then
        return false, "enable Private lobby / consent first"
    end
    local t = now()
    if t > 0 and (t - state.last_send) < SEND_COOLDOWN then
        return false, string.format("wait %.1fs", SEND_COOLDOWN - (t - state.last_send))
    end
    return true, nil
end

local function send_json(message_name, json, label)
    local nc = get_api("NetChannel")
    if not (nc and type(nc.SendNetMessage) == "function") then
        ui.status:Name("NC status: NetChannel.SendNetMessage unavailable")
        return false
    end
    local ok, accepted = pcall(nc.SendNetMessage, message_name, json)
    state.last_send = now()
    if not ok then
        ui.status:Name("NC status: " .. label .. " API error: " .. show(accepted))
        return false
    end
    if accepted == false then
        ui.status:Name("NC status: " .. label .. " refused by client API")
        return false
    end
    ui.status:Name("NC status: " .. label .. " accepted by client API (transport only)")
    return true, accepted
end

local function update_selection_preview()
    update_offer_labels()
end

local function send_craft_and_refresh()
    local ok, reason = can_send("CraftNeutralItem")
    if not ok then
        ui.status:Name("NC status: CraftNeutralItem blocked - " .. show(reason))
        return false
    end
    local sent = send_json(MSG_CRAFT_NEUTRAL, "{}", "CraftNeutralItem")
    if sent then
        state.refresh_at = (now() > 0) and (now() + 0.9) or nil
    end
    return sent
end

local function send_chosen()
    local ok, reason = can_send("ChooseCraftedNeutralItem")
    if not ok then
        ui.status:Name("NC status: ChooseCraftedNeutralItem blocked - " .. show(reason))
        return false
    end
    if #state.item_offers == 0 or #state.enchant_offers == 0 then
        if state.current_tier == nil then
            ui.status:Name("NC status: no pending craft - press CraftNeutralItem (roll) + refresh")
        else
            ui.status:Name("NC status: refresh offers first")
        end
        return false
    end
    local item_idx = clamp_int(ui.item_choice:Get(), 1, SLOTS_PER_TIER, 1)
    local ench_idx = clamp_int(ui.enchant_choice:Get(), 1, SLOTS_PER_TIER, 1)
    local item = state.item_offers[item_idx]
    local ench = state.enchant_offers[ench_idx]
    if not item or not ench then
        ui.status:Name(string.format(
            "NC status: invalid pick (items 1-%d, enchants 1-%d)",
            #state.item_offers, #state.enchant_offers))
        return false
    end
    local enhancement_index = ench.flat_index - item.tier * SLOTS_PER_TIER
    if enhancement_index < 0 or enhancement_index > 255 then
        ui.status:Name("NC status: enhancement index out of range")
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
    print("[NeutralCrafting] Send " .. summary)
    return send_json(MSG_CHOOSE_CRAFTED_NEUTRAL, json_encode_flat(payload),
        "ChooseCraftedNeutralItem " .. summary)
end

local function send_raw_craft()
    local ok, reason = can_send("CraftNeutralItem raw")
    if not ok then
        ui.raw_status:Name("NC raw blocked: " .. show(reason))
        return false
    end
    local sent = send_json(MSG_CRAFT_NEUTRAL, "{}", "CraftNeutralItem raw")
    ui.raw_status:Name(sent and "NC raw CraftNeutralItem: accepted (transport only)"
        or "NC raw CraftNeutralItem: failed")
    return sent
end

local function send_raw_choose()
    local ok, reason = can_send("ChooseCraftedNeutralItem raw")
    if not ok then
        ui.raw_status:Name("NC raw blocked: " .. show(reason))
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
    ui.raw_status:Name(sent and ("NC raw Choose: accepted (transport only) | " .. summary)
        or ("NC raw Choose: failed | " .. summary))
    ui.raw_detail:Name("NC raw detail: " .. summary)
    return sent
end

-- ---------------------------------------------------------------------------
-- Buttons + callbacks
-- ---------------------------------------------------------------------------

offers_ctrl:Button("Refresh offers", function()
    refresh_offers()
end)
offers_ctrl:Button("Send CraftNeutralItem (roll) + refresh", send_craft_and_refresh)
offers_ctrl:Button("Send chosen item + enchant", send_chosen)
offers_ctrl:Button("Update selected preview", update_selection_preview)

raw_ctrl:Button("Send raw CraftNeutralItem", send_raw_craft)
raw_ctrl:Button("Send raw ChooseCraftedNeutralItem", send_raw_choose)

diag_left:Label("Reader uses read-only memory access when Umbrella exposes a memory API.")
diag_left:Label("If no memory API is found, use Advanced raw with learned indices.")
diag_right:Label("Target: current-tier rolled items + all rolled Tier 4 enchants.")

function audit.OnUpdateEx()
    if state.refresh_at ~= nil then
        local t = now()
        if t >= state.refresh_at then
            state.refresh_at = nil
            local ok, err = pcall(refresh_offers)
            if not ok then
                state.last_error = err
                ui.status:Name("NC status: refresh error " .. show(err))
            end
        end
    end
end

function audit.OnGameEnd()
    state.last_send = -math.huge
    state.refresh_at = nil
    state.adapter = nil
    state.client_base = nil
    state.data_entity = nil
end

function audit.OnPreReload()
    state.last_send = -math.huge
    state.refresh_at = nil
end

audit._test = {
    ABILITY_NAMES = ABILITY_NAMES,
    TIER4_ENHANCEMENT_SUMMARIES = TIER4_ENHANCEMENT_SUMMARIES,
    resolve_current_craft_tier = resolve_current_craft_tier,
    build_offers = build_offers,
    discover_memory_environment = discover_memory_environment,
    read_neutral_snapshot = read_neutral_snapshot,
    json_encode_flat = json_encode_flat,
    normalize_int = normalize_int,
    state = state,
}

return audit
