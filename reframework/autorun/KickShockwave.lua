-- ============================================================================
-- Kick Shockwave (Melee AoE) v1.0.0
-- A REFramework Lua mod for Resident Evil Requiem (RE9).
--
-- Effect: when a melee kick connects on an enemy, additional enemies within a
-- configurable cone/range around you take HP damage and stagger (reaction HP)
-- damage through the game's own HitPoint methods.
--
-- Design notes:
-- - Only hooks onAfterCheckAttackHit with a lightweight flag set; all damage
--   runs on the main thread (re.on_frame) so native kick/death logic is untouched.
-- - Never writes HP fields directly (uses addDamageHitPoint / addDamageReactionHP),
--   so enemies enter normal death and stagger reactions.
-- - Cone direction is taken from player -> primary target (falls back to forward).
--
-- Settings: REFramework overlay (Insert) -> Script Generated UI -> Kick Shockwave
-- ============================================================================
if reframework:get_game_name() ~= "re9" then return end

local MOD_NAME = "Kick Shockwave"
local VERSION = "1.0.0"
local CONFIG_FILE = "KickShockwave.json"

local cfg = {
    enabled = true,
    radius = 4.0,
    cone_deg = 150,
    damage = 250,
    wince = 400,
    max_targets = 15,
    delay_frames = 1,
    debug_log = false,
}

local function clamp(v, lo, hi)
    if type(v) ~= "number" then return lo end
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function load_cfg()
    local ok, d = pcall(json.load_file, CONFIG_FILE)
    if ok and type(d) == "table" then
        if type(d.enabled) == "boolean" then cfg.enabled = d.enabled end
        if type(d.radius) == "number" then cfg.radius = clamp(d.radius, 0.5, 20) end
        if type(d.cone_deg) == "number" then cfg.cone_deg = clamp(d.cone_deg, 20, 360) end
        if type(d.damage) == "number" then cfg.damage = clamp(d.damage, 0, 5000) end
        if type(d.wince) == "number" then cfg.wince = clamp(d.wince, 0, 3000) end
        if type(d.max_targets) == "number" then cfg.max_targets = math.floor(clamp(d.max_targets, 1, 60)) end
        if type(d.delay_frames) == "number" then cfg.delay_frames = math.floor(clamp(d.delay_frames, 0, 30)) end
        if type(d.debug_log) == "boolean" then cfg.debug_log = d.debug_log end
    end
end

local function save_cfg() pcall(json.dump_file, CONFIG_FILE, cfg) end
load_cfg()

local LOG_FILE = "KickShockwave.log"
local history = {}
local function flush_log()
    if not cfg.debug_log then return end
    local ok, f = pcall(io.open, LOG_FILE, "w")
    if ok and f then f:write(table.concat(history, "\n"), "\n"); f:close() end
end
local function plog(msg)
    local line = os.date("%H:%M:%S") .. " " .. tostring(msg)
    history[#history + 1] = line
    if #history > 8 then table.remove(history, 1) end
    if cfg.debug_log then pcall(log.info, "[" .. MOD_NAME .. "] " .. tostring(msg)) end
end

local function mc(obj, m, ...)
    if not obj then return nil end
    local ok, v = pcall(obj.call, obj, m, ...)
    if ok then return v end
    return nil
end

local function get_player_go_and_mgr()
    local cm = sdk.get_managed_singleton("app.CharacterManager")
    if not cm then return nil, nil end
    local pctx = mc(cm, "get_PlayerContextFast")
    return pctx and mc(pctx, "get_GameObject") or nil, cm
end

local function world_pos(go)
    local xf = go and mc(go, "get_Transform")
    local p = xf and mc(xf, "get_Position")
    if p and p.x then return p end
    return nil
end

local kick_hashes = {}
pcall(function()
    local td = sdk.find_type_definition("app.cp_A000.ActionTable")
    if not td then return end
    for _, f in ipairs(td:get_fields()) do
        local n = f:get_name()
        if n:lower():find("kick", 1, true) then
            local obj = f:get_data(nil)
            local h = obj and mc(obj, "get_Hash")
            if type(h) == "number" then kick_hashes[h % 4294967296] = n end
        end
    end
end)

local function current_kick_name(driver)
    if not driver then return nil end
    local unit = mc(driver, "get_Updater")
    unit = unit and mc(unit, "get_ActionBlackboardUnit")
    local state = unit and mc(unit, "get_ActionState")
    local act = state and mc(state, "get_Action")
    local h = act and mc(act, "get_Hash")
    if type(h) ~= "number" then return nil end
    return kick_hashes[h % 4294967296]
end

local last_summary = "No kicks connected yet"
local pending = nil
local frame = 0
local last_trigger_frame = -999

local function apply_aoe(primary_go, px, pz)
    if not cfg.enabled then return end
    local g, cm = get_player_go_and_mgr()
    local p = g and world_pos(g)
    local ox = (p and p.x) or px
    local oz = (p and p.z) or pz
    if ox == nil or oz == nil then plog("Skipped: player position unavailable"); flush_log(); return end

    local fx, fz = nil, nil
    if px and pz then
        local dx, dz = px - ox, pz - oz
        local len = math.sqrt(dx*dx + dz*dz)
        if len > 0.05 then fx, fz = dx / len, dz / len end
    end
    if not fx then
        local xf = g and mc(g, "get_Transform")
        local fw = xf and mc(xf, "get_Forward")
        if fw then fx, fz = fw.x, fw.z end
    end

    local full_circle = cfg.cone_deg >= 359.5 or not fx
    local cos_half = math.cos(math.rad(math.min(180, cfg.cone_deg / 2)))

    local list = cm and mc(cm, "get_EnemyContextList")
    local count = list and tonumber(mc(list, "get_Count")) or 0
    if count == 0 then
        count = tonumber(mc(cm, "get_EnemyContextCount")) or 0
        list = nil
    end

    local cands = {}
    for i = 0, math.min(count, 300) - 1 do
        local ectx = list and mc(list, "get_Item", i) or (cm and mc(cm, "get_EnemyContext", i))
        local ego = ectx and mc(ectx, "get_GameObject")
        if ego and (not primary_go or ego:get_address() ~= primary_go:get_address()) then
            local ep = world_pos(ego)
            if ep then
                local dx, dz = ep.x - ox, ep.z - oz
                local d = math.sqrt(dx*dx + dz*dz)
                local in_cone = true
                if not full_circle and d > 0.05 then
                    local dot = (dx * fx + dz * fz) / d
                    in_cone = dot >= cos_half
                end
                if d <= cfg.radius and in_cone then
                    local hp = mc(ectx, "get_HitPoint")
                    local cur = hp and tonumber(mc(hp, "get_CurrentHitPoint"))
                    if hp and cur and cur > 0 then
                        cands[#cands + 1] = { hp = hp, d = d, cur = cur }
                    end
                end
            end
        end
    end
    table.sort(cands, function(a, b) return a.d < b.d end)

    local dmg = math.floor(cfg.damage)
    local wince = math.floor(cfg.wince)
    local hits = 0
    local info = {}
    for _, c in ipairs(cands) do
        if hits >= cfg.max_targets then break end
        local hp, cur = c.hp, c.cur
        local ok_d = false
        if dmg > 0 then
            ok_d = pcall(function()
                return hp:call("addDamageHitPoint(System.Int32, System.Boolean, System.Boolean)", dmg, false, false)
            end)
        end
        if wince > 0 then
            pcall(function()
                return hp:call("addDamageReactionHP(System.Int32, System.Boolean, System.Boolean)", wince, false, false)
            end)
        end
        local after = tonumber(mc(hp, "get_CurrentHitPoint")) or cur
        hits = hits + 1
        if cfg.debug_log then
            info[#info + 1] = string.format("%.1fm:%d->%s", c.d, cur, tostring(after))
        end
    end

    last_summary = string.format("%d extra enemies hit (r=%.1fm, cone=%.0f°)", hits, cfg.radius, cfg.cone_deg)
    plog("AoE triggered: " .. last_summary .. (#info > 0 and (" | " .. table.concat(info, ", ")) or ""))
    flush_log()
end
local hooked = false
local function install_hook()
    if hooked then return end
    local td = sdk.find_type_definition("app.PlayerAttackDamageDriver")
    local m = td and td:get_method("onAfterCheckAttackHit")
    if not m then return end
    local ok = pcall(sdk.hook, m, function(args)
        local ok_inner = pcall(function()
            if not cfg.enabled then return end
            local this = sdk.to_managed_object(args[2])
            local kn = current_kick_name(this)
            if not kn then return end
            if (frame - last_trigger_frame) < 30 then return end
            last_trigger_frame = frame

            local hi = sdk.to_managed_object(args[6])
            local dhc = hi and mc(hi, "get_DamageHitController")
            local vgo = dhc and mc(dhc, "get_GameObject")
            local vp = vgo and world_pos(vgo)
            local pg = get_player_go_and_mgr()
            local pp = pg and world_pos(pg)
            local tx = (vp and vp.x) or (pp and pp.x)
            local tz = (vp and vp.z) or (pp and pp.z)

            pending = { frames = cfg.delay_frames, go = vgo, x = tx, z = tz }
            if cfg.delay_frames <= 0 then
                local job = pending
                pending = nil
                apply_aoe(job.go, job.x, job.z)
            end
        end)
        if not ok_inner and cfg.debug_log then plog("hook inner error") end
        return sdk.PreHookResult.CALL_ORIGINAL
    end, function(retval) return retval end)
    hooked = ok
end
install_hook()

re.on_frame(function()
    frame = frame + 1
    if not hooked then install_hook() end
    if pending then
        pending.frames = pending.frames - 1
        if pending.frames <= 0 then
            local job = pending
            pending = nil
            local ok, err = pcall(apply_aoe, job.go, job.x, job.z)
            if not ok then
                last_summary = "Error during AoE (see Debug log)"
                plog("apply_aoe error: " .. tostring(err))
                flush_log()
            end
        end
    end
end)

re.on_draw_ui(function()
    if not imgui then return end
    if imgui.tree_node(MOD_NAME .. " v" .. VERSION) then
        local c, v = imgui.checkbox("Enabled", cfg.enabled);
        if c then cfg.enabled = v; save_cfg() end

        c, v = imgui.slider_float("Radius (m)", cfg.radius, 0.5, 15.0, "%.1f m")
        if c then cfg.radius = clamp(v, 0.5, 20); save_cfg() end

        c, v = imgui.slider_float("Cone angle (360 = all around)", cfg.cone_deg, 30, 360, "%.0f°")
        if c then cfg.cone_deg = clamp(v, 20, 360); save_cfg() end

        c, v = imgui.slider_float("Damage per extra enemy", cfg.damage, 0, 2000, "%.0f")
        if c then cfg.damage = clamp(v, 0, 5000); save_cfg() end

        c, v = imgui.slider_float("Stagger per extra enemy", cfg.wince, 0, 2000, "%.0f")
        if c then cfg.wince = clamp(v, 0, 3000); save_cfg() end

        c, v = imgui.slider_float("Max extra enemies", cfg.max_targets, 1, 30, "%.0f")
        if c then cfg.max_targets = math.floor(clamp(v, 1, 60)); save_cfg() end

        c, v = imgui.slider_float("Delay after hit (frames)", cfg.delay_frames, 0, 15, "%.0f frames")
        if c then cfg.delay_frames = math.floor(clamp(v, 0, 30)); save_cfg() end

        c, v = imgui.checkbox("Debug log (writes to reframework/data/KickShockwave.log)", cfg.debug_log)
        if c then cfg.debug_log = v; save_cfg() end

        imgui.text(last_summary)
        if cfg.debug_log then
            for i = 1, #history do imgui.text(history[i]) end
        end
        imgui.tree_pop()
    end
end)

plog(MOD_NAME .. " v" .. VERSION .. " loaded")
