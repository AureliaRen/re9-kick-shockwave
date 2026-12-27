-- ============================================================================
-- Kick Shockwave (Melee AoE) v1.2.0
-- A REFramework Lua mod for Resident Evil Requiem (RE9).
--
-- Effect: when a melee kick connects on an enemy, additional enemies within a
-- configurable cone/range around you take damage AND the kick's native hit
-- reaction (knockback + stagger/knockdown) through the enemy's own
-- CharacterActionBlackboardUnit.ActionRequester.
--
-- How the native reaction is found (verified in-game with RE9 probes):
-- - Kicks do NOT go through HitController.requestDamage; that path is unused.
-- - The damage pipeline assigns an app.ActionData (e.g. Damage.Push_Down,
--   Damage.LeftLeg) to the primary victim. We hook onAttackFinal to capture
--   that ActionData's NameHash, or read it from the primary victim's current
--   action state.
-- - On each extra enemy we call
--       updater:get_ActionBlackboardUnit():get_ActionRequester():entryForceVolatile(nameHash)
--   which makes the enemy play the real hit reaction with its built-in root
--   motion (knockback) and knockdown/stagger. HP damage is applied separately
--   with HitPoint.addDamageHitPoint / addDamageReactionHP.
-- - Optional positional shove remains only as a fallback if the action request
--   fails (off by default).
--
-- Settings: REFramework overlay (Insert) -> Script Generated UI -> Kick Shockwave
-- ============================================================================
if reframework:get_game_name() ~= "re9" then return end

local MOD_NAME = "Kick Shockwave"
local VERSION = "1.2.0"
local CONFIG_FILE = "KickShockwave.json"

local cfg = {
    enabled = true,
    radius = 4.0,
    cone_deg = 150,
    damage = 250,
    wince = 400,
    max_targets = 15,
    delay_frames = 0,
    knockback = true,
    shove = false,
    shove_distance = 1.5,
    shove_frames = 12,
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
        if type(d.knockback) == "boolean" then cfg.knockback = d.knockback end
        if type(d.shove) == "boolean" then cfg.shove = d.shove end
        if type(d.shove_distance) == "number" then cfg.shove_distance = clamp(d.shove_distance, 0, 5) end
        if type(d.shove_frames) == "number" then cfg.shove_frames = math.floor(clamp(d.shove_frames, 1, 60)) end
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
    if #history > 120 then table.remove(history, 1) end
    pcall(log.info, "[Kick Shockwave] " .. tostring(msg))
    flush_log()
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

-- ============================================================================
-- Kick detection
-- ============================================================================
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

-- ============================================================================
-- Native hit-reaction lookup
-- ============================================================================
local PUSH_DOWN_HASH = 3643131775 -- Damage.Push_Down (verified via probe)
local pushdown_nh = nil

local function scan_action_table(tname)
    local td = sdk.find_type_definition(tname)
    if not td then return end
    local ok, fs = pcall(function() return td:get_fields() end)
    if not ok or not fs then return end
    for _, f in ipairs(fs) do
        local n = f:get_name()
        local okd, obj = pcall(function() return f:get_data(nil) end)
        if okd and obj then
            local h = mc(obj, "get_Hash")
            if type(h) == "number" then
                h = h % 4294967296
                local low = n:lower()
                if h == PUSH_DOWN_HASH then
                    pushdown_nh = obj
                    plog(string.format("native reaction table: %s.%s -> %d (Push_Down)", tname, n, h))
                elseif low:find("push", 1, true) and low:find("down", 1, true) then
                    plog(string.format("native reaction candidate: %s.%s -> %d", tname, n, h))
                end
            end
        end
    end
end

for _, t in ipairs({
    "app.cp_A000.ActionTable", "app.cp_B000.ActionTable", "app.cp_A100.ActionTable",
    "app.ActionTable", "app.DamageActionTable", "app.CommonActionTable",
    "app.CharacterActionTable", "app.cp_B000.DamageActionTable", "app.cp_A000.DamageActionTable",
}) do
    pcall(scan_action_table, t)
end
if not pushdown_nh then plog("native reaction table: Push_Down not found statically; will use captured DamageAction") end

local captured_actions = {}
local function remember_damage_action(da)
    if not da then return end
    local name = mc(da, "get_ActionName")
    local hash = mc(da, "get_ActionHash")
    local nh = mc(da, "getActionNameHash")
    if not name or not nh then return end
    captured_actions[#captured_actions + 1] = { frame = frame, name = tostring(name), hash = tonumber(hash) or 0, nh = nh }
    if #captured_actions > 16 then table.remove(captured_actions, 1) end
end

local function find_ctx_by_go(cm, go)
    if not cm or not go then return nil end
    local list = mc(cm, "get_EnemyContextList")
    local count = list and tonumber(mc(list, "get_Count")) or 0
    for i = 0, math.min(count, 300) - 1 do
        local ectx = mc(list, "get_Item", i)
        local ego = ectx and mc(ectx, "get_GameObject")
        if ego and ego:get_address() == go:get_address() then return ectx end
    end
    return nil
end

local function pick_reaction_nh(job, cm)
    if pushdown_nh then return pushdown_nh, "static Push_Down" end
    local pctx = find_ctx_by_go(cm, job.go)
    local primary_act, primary_hash = nil, nil
    if pctx then
        local upd = mc(pctx, "get_CharacterUpdaterBase")
        local unit = upd and mc(upd, "get_ActionBlackboardUnit")
        local state = unit and mc(unit, "get_ActionState")
        primary_act = state and mc(state, "get_Action")
        local h = primary_act and mc(primary_act, "get_Hash")
        primary_hash = tonumber(h)
        if primary_hash == PUSH_DOWN_HASH then return primary_act, "primary Push_Down" end
    end
    local kf = job.kick_frame
    local best = nil
    for _, a in ipairs(captured_actions) do
        if a.frame >= kf - 2 and a.frame <= kf + 4 and a.nh and a.name then
            local low = a.name:lower()
            if low:find("push", 1, true) or low:find("down", 1, true) then best = a end
        end
    end
    if not best then
        for _, a in ipairs(captured_actions) do
            if a.frame >= kf - 2 and a.frame <= kf + 4 and a.nh and a.name then
                if a.name:sub(1, 7) == "Damage." and a.name ~= "Damage.Kick" then best = a end
            end
        end
    end
    if not best then
        for _, a in ipairs(captured_actions) do
            if a.frame >= kf - 2 and a.frame <= kf + 4 and a.nh and a.name and a.name:sub(1, 7) == "Damage." then best = a end
        end
    end
    if best then return best.nh, "captured " .. tostring(best.name) .. " #" .. tostring(best.hash) end
    if primary_act then return primary_act, "primary current #" .. tostring(primary_hash) end
    return nil, "none"
end

-- ============================================================================
-- AoE application
-- ============================================================================
local last_summary = "No kicks connected yet"
local pending = nil
local frame = 0
local last_trigger_frame = -999
local hooked = false
local hooked_final = false
local shoves = {}
local check_targets = {}

local function apply_aoe(job)
    if not cfg.enabled then return end
    local g, cm = get_player_go_and_mgr()
    local p = g and world_pos(g)
    local ox = (p and p.x) or job.px
    local oz = (p and p.z) or job.pz
    if ox == nil or oz == nil then plog("Skipped: player position unavailable"); return end

    local fx, fz = nil, nil
    if job.px and job.pz then
        local dx, dz = job.px - ox, job.pz - oz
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
        if ego and (not job.go or ego:get_address() ~= job.go:get_address()) then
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
                        cands[#cands + 1] = { ectx = ectx, ego = ego, hp = hp, d = d, cur = cur, ep = ep }
                    end
                end
            end
        end
    end
    table.sort(cands, function(a, b) return a.d < b.d end)

    local dmg = math.floor(cfg.damage)
    local wince = math.floor(cfg.wince)
    local reaction_nh, reaction_src = nil, "disabled"
    if cfg.knockback then reaction_nh, reaction_src = pick_reaction_nh(job, cm) end
    if cfg.debug_log then plog(string.format("reaction source: %s (nh=%s)", tostring(reaction_src), tostring(reaction_nh ~= nil))) end

    local hits = 0
    local info = {}
    local action_used = 0
    for _, c in ipairs(cands) do
        if hits >= cfg.max_targets then break end
        local hp, cur = c.hp, c.cur
        if dmg > 0 then
            pcall(function() return hp:call("addDamageHitPoint(System.Int32, System.Boolean, System.Boolean)", dmg, false, false) end)
        end
        if wince > 0 then
            pcall(function() return hp:call("addDamageReactionHP(System.Int32, System.Boolean, System.Boolean)", wince, false, false) end)
        end
        local after = tonumber(mc(hp, "get_CurrentHitPoint")) or cur
        local mode = "damage"
        local action_ok = false
        if cfg.knockback and after > 0 and reaction_nh then
            local upd = mc(c.ectx, "get_CharacterUpdaterBase")
            local unit = upd and mc(upd, "get_ActionBlackboardUnit")
            local req = unit and mc(unit, "get_ActionRequester")
            if req then
                local ok_call, ret = pcall(req.call, req, "entryForceVolatile", reaction_nh)
                if ok_call and ret == true then
                    action_ok = true
                    action_used = action_used + 1
                    mode = "native-knockback"
                    check_targets[#check_targets + 1] = { ctx = c.ectx, label = string.format("%.1fm", c.d), at = frame + 6 }
                elseif cfg.debug_log then
                    plog(string.format("action request failed for %.1fm target: ok=%s ret=%s", c.d, tostring(ok_call), tostring(ret)))
                end
            elseif cfg.debug_log then
                plog(string.format("action request skipped for %.1fm target: requester missing", c.d))
            end
        end
        if not action_ok and cfg.shove and after > 0 and cfg.shove_distance > 0 then
            local ddx, ddz = c.ep.x - ox, c.ep.z - oz
            local dl = math.sqrt(ddx*ddx + ddz*ddz)
            if dl > 0.05 then ddx, ddz = ddx / dl, ddz / dl
            elseif fx then ddx, ddz = fx, fz else ddx, ddz = 0, 0 end
            if ddx ~= 0 or ddz ~= 0 then
                local addr = c.ego:get_address()
                for i = #shoves, 1, -1 do if shoves[i].addr == addr then table.remove(shoves, i) end end
                shoves[#shoves + 1] = { go = c.ego, addr = addr, sx = c.ep.x, sy = c.ep.y, sz = c.ep.z, dx = ddx, dz = ddz, dist = cfg.shove_distance, total = math.max(1, math.floor(cfg.shove_frames)), t = 0 }
                mode = "fallback+shove"
            end
        end
        hits = hits + 1
        if cfg.debug_log then info[#info + 1] = string.format("%.1fm:%d->%s(%s)", c.d, cur, tostring(after), mode) end
    end

    local mode_txt = cfg.knockback and ("knockback " .. action_used .. "/" .. hits) or "damage only"
    last_summary = string.format("%d extra enemies hit (r=%.1fm, cone=%.0f°, %s)", hits, cfg.radius, cfg.cone_deg, mode_txt)
    plog("AoE triggered: " .. last_summary .. (#info > 0 and (" | " .. table.concat(info, ", ")) or ""))
end

-- ============================================================================
-- Hooks
-- ============================================================================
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
            pending = { frames = cfg.delay_frames, go = vgo, px = tx, pz = tz, kick_frame = frame }
            if cfg.debug_log then plog(string.format("kick hook: %s primary=%s", tostring(kn), tostring(vgo ~= nil))) end
        end)
        if not ok_inner and cfg.debug_log then plog("hook inner error") end
        return sdk.PreHookResult.CALL_ORIGINAL
    end, function(retval) return retval end)
    hooked = ok
end

local function install_final_hook()
    if hooked_final then return end
    local td = sdk.find_type_definition("app.PlayerAttackDamageDriver")
    local m = td and td:get_method("onAttackFinal")
    if not m then return end
    local ok = pcall(sdk.hook, m, function(args)
        pcall(function()
            local di = sdk.to_managed_object(args[3])
            if not di then return end
            local da = mc(di, "get_DamageAction")
            if da == nil then pcall(function() da = di:get_field("<DamageAction>k__BackingField") end) end
            if da then remember_damage_action(da) end
        end)
        return sdk.PreHookResult.CALL_ORIGINAL
    end, function(retval) return retval end)
    hooked_final = ok
end

install_hook()
install_final_hook()
if cfg.debug_log then plog(string.format("hooks: kick=%s attackFinal=%s", tostring(hooked), tostring(hooked_final))) end

-- Run on the game update thread so action requests happen in the normal action
-- driver update context.
re.on_application_entry("UpdateBehavior", function()
    frame = frame + 1
    if not hooked then install_hook() end
    if not hooked_final then install_final_hook() end
    if pending then
        if pending.frames > 0 then pending.frames = pending.frames - 1 end
        if pending.frames <= 0 then
            local job = pending
            pending = nil
            local ok, err = pcall(apply_aoe, job)
            if not ok then
                last_summary = "Error during AoE (see Debug log)"
                plog("apply_aoe error: " .. tostring(err))
            end
        end
    end
    if #check_targets > 0 then
        for i = #check_targets, 1, -1 do
            local c = check_targets[i]
            if frame >= c.at then
                local upd = mc(c.ctx, "get_CharacterUpdaterBase")
                local unit = upd and mc(upd, "get_ActionBlackboardUnit")
                local state = unit and mc(unit, "get_ActionState")
                local act = state and mc(state, "get_Action")
                local h = act and mc(act, "get_Hash")
                local hp = mc(c.ctx, "get_HitPoint")
                local cur = hp and mc(hp, "get_CurrentHitPoint")
                if cfg.debug_log then plog(string.format("post-check %s: action=%s hp=%s", c.label, tostring(h), tostring(cur))) end
                table.remove(check_targets, i)
            end
        end
    end
end)

-- Optional fallback positional shove (only used if the native action request fails).
re.on_application_entry("LateUpdateBehavior", function()
    if #shoves == 0 then return end
    for i = #shoves, 1, -1 do
        local s = shoves[i]
        s.t = s.t + 1
        local p = math.min(1, s.t / s.total)
        local ease = 1 - (1 - p) * (1 - p)
        local x = s.sx + s.dx * s.dist * ease
        local z = s.sz + s.dz * s.dist * ease
        local ok = pcall(function()
            local xf = s.go:call("get_Transform")
            xf:call("set_Position", Vector3f.new(x, s.sy, z))
        end)
        if not ok or s.t >= s.total then table.remove(shoves, i) end
    end
end)

re.on_draw_ui(function()
    if not imgui then return end
    if imgui.tree_node(MOD_NAME .. " v" .. VERSION) then
        local c, v = imgui.checkbox("Enabled", cfg.enabled)
        if c then cfg.enabled = v; save_cfg() end

        c, v = imgui.checkbox("Native knockback + stagger (force enemy hit reaction)", cfg.knockback)
        if c then cfg.knockback = v; save_cfg() end

        c, v = imgui.checkbox("Fallback positional shove (only if action request fails)", cfg.shove)
        if c then cfg.shove = v; save_cfg() end

        c, v = imgui.slider_float("Fallback shove distance (m)", cfg.shove_distance, 0, 4.0, "%.1f m")
        if c then cfg.shove_distance = clamp(v, 0, 5); save_cfg() end

        c, v = imgui.slider_float("Fallback shove frames", cfg.shove_frames, 1, 30, "%.0f frames")
        if c then cfg.shove_frames = math.floor(clamp(v, 1, 60)); save_cfg() end

        c, v = imgui.slider_float("Radius (m)", cfg.radius, 0.5, 15.0, "%.1f m")
        if c then cfg.radius = clamp(v, 0.5, 20); save_cfg() end

        c, v = imgui.slider_float("Cone angle (360 = all around)", cfg.cone_deg, 30, 360, "%.0f°")
        if c then cfg.cone_deg = clamp(v, 20, 360); save_cfg() end

        c, v = imgui.slider_float("Damage per extra enemy", cfg.damage, 0, 2000, "%.0f")
        if c then cfg.damage = clamp(v, 0, 5000); save_cfg() end

        c, v = imgui.slider_float("Stagger HP per extra enemy", cfg.wince, 0, 2000, "%.0f")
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
