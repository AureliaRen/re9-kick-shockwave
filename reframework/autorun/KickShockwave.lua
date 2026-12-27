-- ============================================================================
-- Kick Shockwave (Melee AoE) v1.3.0
-- A REFramework Lua mod for Resident Evil Requiem (RE9). MIT License.
--
-- Effect: when a melee kick connects on an enemy, additional enemies inside a
-- configurable radius / cone take damage and a native hit reaction. Lethal AoE
-- damage is held back to leave 1 HP so the target can play the reaction
-- (native launch if available, otherwise Push_Down knockback); the remaining
-- damage lands after death_delay_frames. If every native action request fails,
-- a short positional shove is used as a last-resort fallback.
--
-- How it works (verified in-game):
-- - Kicks do not go through HitController.requestDamage. The primary victim's
--   damage pipeline assigns an app.ActionData; onAfterCheckAttackHit and
--   onAttackFinal capture it and tell us who was kicked.
-- - Each extra enemy gets HitPoint.addDamageHitPoint / addDamageReactionHP and
--   ActionRequester.entryForceVolatile(nameHash): the game's own hit reaction
--   with root motion, stagger and knockdown.
-- - Shove fallback only moves the enemy transform when native reactions fail.
--
-- Settings: REFramework overlay (Insert) -> Script Generated UI -> Kick Shockwave
--           (or a standalone REFramework window; see "Standalone window")
-- ============================================================================
if reframework:get_game_name() ~= "re9" then return end

local MOD_NAME = "Kick Shockwave"
local VERSION = "1.3.0"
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
    shove_distance = 1.5,
    shove_frames = 12,
    debug_log = false,
    death_delay_frames = 24,
    launch_prefer = true,
    ui_lang = "zh",
    standalone_window = false,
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
        if type(d.shove_distance) == "number" then cfg.shove_distance = clamp(d.shove_distance, 0, 5) end
        if type(d.shove_frames) == "number" then cfg.shove_frames = math.floor(clamp(d.shove_frames, 1, 60)) end
        if type(d.debug_log) == "boolean" then cfg.debug_log = d.debug_log end
        if type(d.death_delay_frames) == "number" then cfg.death_delay_frames = math.floor(clamp(d.death_delay_frames, 0, 120)) end
        if d.ui_lang == "en" or d.ui_lang == "zh" then cfg.ui_lang = d.ui_lang end
        if type(d.standalone_window) == "boolean" then cfg.standalone_window = d.standalone_window end
        if type(d.launch_prefer) == "boolean" then cfg.launch_prefer = d.launch_prefer end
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
            local okd, obj = pcall(function() return f:get_data(nil) end)
            local h = okd and obj and mc(obj, "get_Hash")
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
local launch_nh = nil -- { nh, rank, name, hash }：优先踹飞（BlowAway > FatalKick > Kick_Morph > HeavyDown > KnockBack）
local LAUNCH_RANKS = {
    { "blowaway", 1 }, { "fatalkick", 2 }, { "kick_morph", 3 },
    { "heavydown", 4 }, { "knockback", 5 }, { "fataldown", 6 },
}
local function launch_rank(name)
    if not name then return 99 end
    local low = tostring(name):lower()
    for _, r in ipairs(LAUNCH_RANKS) do
        if low:find(r[1], 1, true) then return r[2] end
    end
    return 99
end
local function is_launch_name(name) return launch_rank(name) < 99 end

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
            if type(h) == "number" then h = h % 4294967296 end
            local an = mc(obj, "get_ActionName")
            local nh_obj = mc(obj, "getActionNameHash")
            local label = tostring(an or n)
            if h == PUSH_DOWN_HASH or label:lower():find("push_down", 1, true) then
                pushdown_nh = nh_obj or obj
                plog(string.format("native reaction table: %s.%s -> %s (Push_Down)", tname, n, tostring(h)))
            elseif is_launch_name(label) and nh_obj then
                local rk = launch_rank(label)
                if not launch_nh or rk < launch_nh.rank then
                    launch_nh = { nh = nh_obj, rank = rk, name = label, hash = h }
                    plog(string.format("native launch reaction: %s -> %s (rank %d)", label, tostring(h), rk))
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
if not launch_nh then plog("native launch reaction: no static launch action; will use captured DamageAction") end

local frame = 0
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

-- Only two kinds of native reactions are allowed: a launch action if the game
-- exposes one, otherwise the Push_Down knockback. Returns an ordered list of
-- { tier = "launch"|"knockback", nh = ..., label = ... }.
local function build_reaction_candidates(job, cm)
    local out, seen = {}, {}
    local function add(tier, nh, label, key)
        if not nh then return end
        key = key or tostring(nh)
        if seen[key] then return end
        seen[key] = true
        out[#out + 1] = { tier = tier, nh = nh, label = label }
    end
    local pctx = find_ctx_by_go(cm, job.go)
    local primary_act, primary_hash, primary_name, primary_nh = nil, nil, nil, nil
    if pctx then
        local upd = mc(pctx, "get_CharacterUpdaterBase")
        local unit = upd and mc(upd, "get_ActionBlackboardUnit")
        local state = unit and mc(unit, "get_ActionState")
        primary_act = state and mc(state, "get_Action")
        local h = primary_act and mc(primary_act, "get_Hash")
        primary_hash = tonumber(h)
        primary_name = primary_act and mc(primary_act, "get_ActionName")
        primary_nh = primary_act and (mc(primary_act, "getActionNameHash") or primary_act)
    end
    local kf = job.kick_frame
    -- Tier 1: native launch (name must match BlowAway / FatalKick / Kick_Morph / HeavyDown / KnockBack / FatalDown)
    if cfg.launch_prefer then
        local flies = {}
        for _, a in ipairs(captured_actions) do
            if a.frame >= kf - 2 and a.frame <= kf + 4 and a.nh and is_launch_name(a.name) then
                flies[#flies + 1] = a
            end
        end
        table.sort(flies, function(x, y) return launch_rank(x.name) < launch_rank(y.name) end)
        for _, a in ipairs(flies) do
            local key = (a.hash and a.hash ~= 0) and ("h:" .. tostring(a.hash)) or nil
            add("launch", a.nh, tostring(a.name) .. " #" .. tostring(a.hash), key)
        end
        if is_launch_name(primary_name) and primary_nh then add("launch", primary_nh, tostring(primary_name) .. " (primary)") end
        if launch_nh then add("launch", launch_nh.nh, tostring(launch_nh.name) .. " #" .. tostring(launch_nh.hash) .. " (static)", "h:" .. tostring(launch_nh.hash)) end
    end
    -- Tier 2: native Push_Down knockback (primary is using it -> captured push/down action -> static Damage_Push_Down)
    if primary_hash == PUSH_DOWN_HASH and primary_nh then add("knockback", primary_nh, "primary Push_Down", "h:" .. tostring(PUSH_DOWN_HASH)) end
    for _, a in ipairs(captured_actions) do
        if a.frame >= kf - 2 and a.frame <= kf + 4 and a.nh and a.name then
            local low = a.name:lower()
            if low:find("push", 1, true) or low:find("down", 1, true) then
                local key = (a.hash and a.hash ~= 0) and ("h:" .. tostring(a.hash)) or nil
                add("knockback", a.nh, tostring(a.name) .. " #" .. tostring(a.hash), key)
            end
        end
    end
    if pushdown_nh then add("knockback", pushdown_nh, "Push_Down #" .. tostring(PUSH_DOWN_HASH), "h:" .. tostring(PUSH_DOWN_HASH)) end
    return out
end

-- ============================================================================
-- AoE application
-- ============================================================================
local last_summary = "No kicks connected yet"
local was_enabled = true
local pending_jobs = {}
local last_trigger_frame = -999
local last_hook_error_frame = -999
local hooked = false
local hooked_final = false
local shoves = {}
local check_targets = {}
local pending_deaths = {}

local function apply_aoe(job)
    if not cfg.enabled then return end
    if not job.go then plog("Skipped: primary victim unavailable"); return end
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
        if ego and ego:get_address() ~= job.go:get_address() then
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
    local reaction_cands, reaction_note = {}, "disabled"
    if cfg.knockback then
        reaction_cands = build_reaction_candidates(job, cm)
        if #reaction_cands > 0 then
            local names = {}
            for _, rc in ipairs(reaction_cands) do names[#names + 1] = rc.tier .. ":" .. rc.label end
            reaction_note = table.concat(names, " > ")
        else
            reaction_note = cfg.shove_distance > 0 and "none (fallback shove only)" or "none"
        end
    end
    if cfg.debug_log then plog("reaction candidates: " .. tostring(reaction_note)) end

    local hits = 0
    local info = {}
    local action_used = 0
    local launch_used = 0
    local knock_used = 0
    local shove_used = 0
    for _, c in ipairs(cands) do
        if hits >= cfg.max_targets then break end
        local hp, cur = c.hp, c.cur
        -- Lethal AoE damage is explicitly clamped to leave 1 HP so the target can play
        -- the launch/knockback reaction. The rest is queued in pending_deaths and
        -- applied after death_delay_frames.
        local lethal = (cfg.knockback and dmg > 0 and cur > 0 and dmg >= cur and cfg.death_delay_frames > 0)
        local first_dmg = lethal and (cur - 1) or dmg
        if first_dmg > 0 then
            pcall(function() return hp:call("addDamageHitPoint(System.Int32, System.Boolean, System.Boolean)", first_dmg, false, false) end)
        end
        if wince > 0 then
            pcall(function() return hp:call("addDamageReactionHP(System.Int32, System.Boolean, System.Boolean)", wince, false, false) end)
        end
        local after = tonumber(mc(hp, "get_CurrentHitPoint"))
        if after == nil then after = math.max(0, cur - first_dmg) end
        if lethal and after > 0 then
            -- Base the finishing hit on HP actually removed, not on the configured number.
            local dealt = math.max(0, cur - after)
            pending_deaths[#pending_deaths + 1] = {
                hp = hp, remaining = math.max(1, dmg - dealt), at = frame + cfg.death_delay_frames,
                label = string.format("%.1fm", c.d), attempts = 0,
            }
        end
        local mode = "damage"
        local action_ok = false
        if cfg.knockback and after > 0 and #reaction_cands > 0 then
            local upd = mc(c.ectx, "get_CharacterUpdaterBase")
            local unit = upd and mc(upd, "get_ActionBlackboardUnit")
            local req = unit and mc(unit, "get_ActionRequester")
            if req then
                for _, rc in ipairs(reaction_cands) do
                    local ok_call, ret = pcall(req.call, req, "entryForceVolatile", rc.nh)
                    if ok_call and ret == true then
                        action_ok = true
                        action_used = action_used + 1
                        if rc.tier == "launch" then launch_used = launch_used + 1 else knock_used = knock_used + 1 end
                        mode = rc.tier .. ":" .. rc.label
                        if cfg.debug_log then
                            check_targets[#check_targets + 1] = { ctx = c.ectx, label = string.format("%.1fm", c.d), at = frame + 6 }
                        end
                        break
                    elseif cfg.debug_log then
                        plog(string.format("action request failed for %.1fm target: [%s %s] ok=%s ret=%s", c.d, rc.tier, rc.label, tostring(ok_call), tostring(ret)))
                    end
                end
            elseif cfg.debug_log then
                plog(string.format("action request skipped for %.1fm target: requester missing", c.d))
            end
        end
        if cfg.knockback and not action_ok and after > 0 and cfg.shove_distance > 0 then
            -- Every native reaction request failed: push the enemy back by shove_distance as a fallback.
            local ddx, ddz = c.ep.x - ox, c.ep.z - oz
            local dl = math.sqrt(ddx*ddx + ddz*ddz)
            if dl > 0.05 then ddx, ddz = ddx / dl, ddz / dl
            elseif fx then ddx, ddz = fx, fz else ddx, ddz = 0, 0 end
            if ddx ~= 0 or ddz ~= 0 then
                local addr = c.ego:get_address()
                for i = #shoves, 1, -1 do if shoves[i].addr == addr then table.remove(shoves, i) end end
                shoves[#shoves + 1] = { go = c.ego, hp = hp, addr = addr, sx = c.ep.x, sy = c.ep.y, sz = c.ep.z, dx = ddx, dz = ddz, dist = cfg.shove_distance, total = math.max(1, math.floor(cfg.shove_frames)), t = 0 }
                mode = "shove-fallback"
                shove_used = shove_used + 1
            end
        end
        hits = hits + 1
        if cfg.debug_log then info[#info + 1] = string.format("%.1fm:%.0f->%s(%s)", c.d, cur, tostring(after), mode) end
    end

    local mode_txt
    if cfg.knockback then
        mode_txt = string.format("native %d/%d (launch %d, knockback %d, shove %d)", action_used, hits, launch_used, knock_used, shove_used)
    else
        mode_txt = "damage only"
    end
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
        local ok_inner, err_inner = pcall(function()
            if not cfg.enabled then return end
            local this = sdk.to_managed_object(args[2])
            local kn = current_kick_name(this)
            if not kn then return end
            if (frame - last_trigger_frame) < 30 then return end
            local di = sdk.to_managed_object(args[3])
            if di then
                local da = mc(di, "get_DamageAction")
                if da then remember_damage_action(da) end
            end
            local hi = sdk.to_managed_object(args[6])
            local dhc = hi and mc(hi, "get_DamageHitController")
            local vgo = dhc and mc(dhc, "get_GameObject")
            if not vgo then
                if cfg.debug_log then plog("kick hook skipped: primary victim unavailable") end
                return
            end
            last_trigger_frame = frame
            local vp = world_pos(vgo)
            local pg = get_player_go_and_mgr()
            local pp = pg and world_pos(pg)
            local tx = (vp and vp.x) or (pp and pp.x)
            local tz = (vp and vp.z) or (pp and pp.z)
            pending_jobs[#pending_jobs + 1] = { frames = cfg.delay_frames, go = vgo, px = tx, pz = tz, kick_frame = frame }
            if cfg.debug_log then plog(string.format("kick hook: %s primary=%s", tostring(kn), tostring(vgo ~= nil))) end
        end)
        if not ok_inner and cfg.debug_log and (frame - last_hook_error_frame) >= 300 then
            last_hook_error_frame = frame
            plog("hook inner error: " .. tostring(err_inner))
        end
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
    if not cfg.enabled then
        if was_enabled then
            pending_jobs = {}
            pending_deaths = {}
            check_targets = {}
            shoves = {}
            last_summary = "Disabled"
        end
        was_enabled = false
        return
    end
    was_enabled = true
    if not hooked then install_hook() end
    if not hooked_final then install_final_hook() end
    local i = 1
    while i <= #pending_jobs do
        local job = pending_jobs[i]
        if job.frames > 0 then job.frames = job.frames - 1 end
        if job.frames <= 0 then
            table.remove(pending_jobs, i)
            local ok, err = pcall(apply_aoe, job)
            if not ok then
                last_summary = "Error during AoE (see Debug log)"
                plog("apply_aoe error: " .. tostring(err))
            end
        else
            i = i + 1
        end
    end
    if #pending_deaths > 0 then
        for i = #pending_deaths, 1, -1 do
            local d = pending_deaths[i]
            if frame >= d.at then
                local cur = tonumber(mc(d.hp, "get_CurrentHitPoint"))
                if cur and cur > 0 then
                    local rem = math.max(1, d.remaining or 1)
                    local okc = pcall(function() return d.hp:call("addDamageHitPoint(System.Int32, System.Boolean, System.Boolean)", rem, false, false) end)
                    local now = tonumber(mc(d.hp, "get_CurrentHitPoint"))
                    if cfg.debug_log then plog(string.format("delayed lethal %s: finishing hit -%s (hp %s -> %s) ok=%s", tostring(d.label), tostring(rem), tostring(cur), tostring(now), tostring(okc))) end
                    if now and now > 0 and (d.attempts or 0) < 2 then
                        d.attempts = (d.attempts or 0) + 1
                        d.remaining = now
                        d.at = frame + 6
                        if cfg.debug_log then plog(string.format("delayed lethal %s: target survived (hp %s), retry %d", tostring(d.label), tostring(now), d.attempts)) end
                    else
                        table.remove(pending_deaths, i)
                    end
                else
                    table.remove(pending_deaths, i)
                    if cfg.debug_log then plog(string.format("delayed lethal %s: target already dead/gone, skip", tostring(d.label))) end
                end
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
        local cur = s.hp and tonumber(mc(s.hp, "get_CurrentHitPoint"))
        if not cur or cur <= 0 then
            table.remove(shoves, i)
        else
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
    end
end)

local function L(zh, en)
    if cfg.ui_lang == "en" then return en end
    return zh
end

local function draw_panel()
    local c, v = imgui.checkbox(L("中文界面", "Chinese UI"), cfg.ui_lang == "zh")
    if c then cfg.ui_lang = v and "zh" or "en"; save_cfg() end

    c, v = imgui.checkbox(L("独立窗口（不勾则显示在 REFramework 下拉内）", "Standalone window (off = inside REFramework dropdown)"), cfg.standalone_window)
    if c then cfg.standalone_window = v; save_cfg() end

    imgui.separator()

    c, v = imgui.checkbox(L("启用", "Enabled"), cfg.enabled)
    if c then cfg.enabled = v; save_cfg() end

    c, v = imgui.checkbox(L("原生受击动作（能踹飞就踹飞，否则击退）", "Native hit reactions (launch if possible, else knockback)"), cfg.knockback)
    if c then cfg.knockback = v; save_cfg() end

    c, v = imgui.checkbox(L("踹飞优先（能踹飞用原生击飞动作，否则回退击退 Push_Down）", "Prefer launch (native launch if available, otherwise Push_Down knockback)"), cfg.launch_prefer)
    if c then cfg.launch_prefer = v; save_cfg() end

    c, v = imgui.slider_float(L("位移兜底距离（米，原生击飞/击退失败时自动推）", "Fallback shove distance (m, auto when native reaction fails)"), cfg.shove_distance, 0, 5.0, "%.1f m")
    if c then cfg.shove_distance = clamp(v, 0, 5); save_cfg() end

    c, v = imgui.slider_float(L("位移兜底帧数", "Fallback shove frames"), cfg.shove_frames, 1, 60, "%.0f frames")
    if c then cfg.shove_frames = math.floor(clamp(v, 1, 60)); save_cfg() end

    c, v = imgui.slider_float(L("作用半径（米）", "Radius (m)"), cfg.radius, 0.5, 20.0, "%.1f m")
    if c then cfg.radius = clamp(v, 0.5, 20); save_cfg() end

    c, v = imgui.slider_float(L("扇形角度（360 = 全方位）", "Cone angle (360 = all around)"), cfg.cone_deg, 20, 360, "%.0f°")
    if c then cfg.cone_deg = clamp(v, 20, 360); save_cfg() end

    c, v = imgui.slider_float(L("每个额外目标伤害", "Damage per extra enemy"), cfg.damage, 0, 5000, "%.0f")
    if c then cfg.damage = clamp(v, 0, 5000); save_cfg() end

    c, v = imgui.slider_float(L("每个额外目标硬直值", "Stagger HP per extra enemy"), cfg.wince, 0, 3000, "%.0f")
    if c then cfg.wince = clamp(v, 0, 3000); save_cfg() end

    c, v = imgui.slider_float(L("最大额外目标数", "Max extra enemies"), cfg.max_targets, 1, 60, "%.0f")
    if c then cfg.max_targets = math.floor(clamp(v, 1, 60)); save_cfg() end

    c, v = imgui.slider_float(L("命中后延迟（帧）", "Delay after hit (frames)"), cfg.delay_frames, 0, 30, "%.0f frames")
    if c then cfg.delay_frames = math.floor(clamp(v, 0, 30)); save_cfg() end

    c, v = imgui.slider_float(L("致命受击后延迟死亡（帧，0=立即）", "Death delay after lethal hit (frames, 0=instant)"), cfg.death_delay_frames, 0, 120, "%.0f frames")
    if c then cfg.death_delay_frames = math.floor(clamp(v, 0, 120)); save_cfg() end

    c, v = imgui.checkbox(L("写调试日志（reframework/data/KickShockwave.log）", "Debug log (writes to reframework/data/KickShockwave.log)"), cfg.debug_log)
    if c then cfg.debug_log = v; save_cfg() end

    imgui.text(last_summary)
    if cfg.debug_log then
        local first = math.max(1, #history - 11)
        for i = first, #history do imgui.text(history[i]) end
    end
end

local last_ui_error = nil
local function report_ui_error(err)
    local msg = tostring(err)
    if msg ~= last_ui_error then
        last_ui_error = msg
        plog("UI error: " .. msg)
    end
end

if re and re.on_draw_ui then
    re.on_draw_ui(function()
        if not imgui then return end
        pcall(function()
            local title = L("踢击冲击波 v" .. VERSION, MOD_NAME .. " v" .. VERSION)
            if cfg.standalone_window then
                imgui.begin_window(title)
                local ok_panel, err_panel = pcall(draw_panel)
                imgui.end_window()
                if not ok_panel then report_ui_error(err_panel) end
            elseif imgui.tree_node(title) then
                local ok_panel, err_panel = pcall(draw_panel)
                imgui.tree_pop()
                if not ok_panel then report_ui_error(err_panel) end
            end
        end)
    end)
end

plog(MOD_NAME .. " v" .. VERSION .. " loaded")
