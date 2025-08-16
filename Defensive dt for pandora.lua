 
local menu = {
     dt_exploit = ui.add_checkbox("Defensive DT"),
    dt_tolerance = ui.add_slider("DT tolerance (ms)", 0, 5),
    dt_max_choked = ui.add_slider("Max choked ticks", 0, 10),
}

local const = {
    
    DT_MIN_SUSPICION = 3,
    DT_RESET_COOLDOWN = 2.0,
    MAX_SIMTIME_JITTER = 0.1,
    TICKBASE_THRESHOLD = 2,
    MIN_SPEED_FOR_MOTION_CHECK = 5.0,
    ORIGIN_TELEPORT_THRESHOLD = 80.0,
    SIMTIME_RESET_WINDOW = 0.5,
}

local dt_data = {}

 
local function init_dt_data(idx)
    dt_data[idx] = {
        -- Основные данные
        last_simtime = 0,
        last_tickbase = 0,
        last_origin = vector3_t(0, 0, 0),
        last_eye_angles = angle_t(0, 0, 0),
        last_update_time = 0,
        last_valid_update = 0,
        update_count = 0,              
        simtime_stuck_time = 0,        
        suspected_dt = 0,               
        confidence = 0,                
        dt_streak = 0,                  
        last_dt_time = 0,
        simtime_history = {},           
        origin_history = {},            
        angle_delta_history = {},       
        stuck_start_time = 0,
        is_dt_user = false,
        in_dt_window = false,
        was_teleporting = false,
    }
end

local function dt_exploit(player)
    if not menu.dt_exploit:get() then return false end

    local idx = player:get_index()
    if not dt_data[idx] then init_dt_data(idx) end

    local data = dt_data[idx]
    local cur_time = global_vars.curtime
    local interval = global_vars.interval_per_tick
    local cur_simtime = player:get_prop("m_flSimulationTime")
    local cur_tickbase = player:get_prop("m_nTickBase") or 0
    local origin = player:get_origin()
    local eye_angles = player:get_eye_angles()
    local velocity = player:get_prop("m_vecVelocity") or vector3_t(0,0,0)
    local speed = math.sqrt(velocity.x^2 + velocity.y^2)

    
    if #data.simtime_history == 0 then
        for i = 1, 10 do table.insert(data.simtime_history, cur_simtime) end
        for i = 1, 5 do table.insert(data.origin_history, origin) end
        for i = 1, 5 do table.insert(data.angle_delta_history, 0) end
    end

   
    table.remove(data.simtime_history, 1)
    table.insert(data.simtime_history, cur_simtime)

    table.remove(data.origin_history, 1)
    table.insert(data.origin_history, origin)

    local angle_delta = math.abs(normalize_angle(eye_angles.y - data.last_eye_angles.y))
    table.remove(data.angle_delta_history, 1)
    table.insert(data.angle_delta_history, angle_delta)

    data.last_eye_angles = eye_angles

   
    if cur_tickbase == data.last_tickbase and math.abs(cur_simtime - data.last_simtime) > 0.001 then
        data.suspected_dt = data.suspected_dt + 3
        data.was_teleporting = true
    end

    
    local simtime_delta = cur_simtime - data.last_simtime
    local expected_max = interval * (1 + menu.dt_max_choked:get() * 2.75)
    if simtime_delta > expected_max + (menu.dt_tolerance:get() / 5000) then
        local excess = simtime_delta - expected_max
        data.suspected_dt = data.suspected_dt + math.min(3, excess / interval * 2)
        data.was_teleporting = true
    end

   
    if simtime_delta < -interval * 2 then
        data.suspected_dt = data.suspected_dt + 2
        data.was_teleporting = true
    end

   
    if cur_simtime == data.last_simtime then
        data.update_count = data.update_count + 1
        if data.stuck_start_time == 0 then
            data.stuck_start_time = cur_time
        end
        local stuck_time = cur_time - data.stuck_start_time
        if stuck_time > const.SIMTIME_RESET_WINDOW then
            data.suspected_dt = data.suspected_dt + 1
        end
    else
        data.update_count = 0
        data.stuck_start_time = 0
    end

  
    local last_origin = data.origin_history[#data.origin_history]
    local dist = (origin - last_origin):length()
    if dist > const.ORIGIN_TELEPORT_THRESHOLD and simtime_delta < interval * 1.5 and speed < 50 then
        data.suspected_dt = data.suspected_dt + 3
    end

   
    if data.update_count > 3 and angle_delta > 45 then
        data.suspected_dt = data.suspected_dt + 2
    end

  
    local avg_angle_delta = 0
    for _, d in ipairs(data.angle_delta_history) do avg_angle_delta = avg_angle_delta + d end
    avg_angle_delta = avg_angle_delta / #data.angle_delta_history
    if avg_angle_delta > 60 and speed < 10 then
        data.suspected_dt = data.suspected_dt + 1
    end

   
    local network_rtt = engine.get_latency() * 2
    local dynamic_tolerance = math.max(0.03, network_rtt * 1.5) -- 30ms + 1.5x RTT
    if simtime_delta > dynamic_tolerance then
        data.suspected_dt = data.suspected_dt + 1
    end

   
    if cur_time - data.last_dt_time > const.DT_RESET_COOLDOWN then
        data.suspected_dt = math.max(0, data.suspected_dt - 0.3)
    end

     
    local is_dt = data.suspected_dt >= const.DT_MIN_SUSPICION

    if is_dt and not data.is_dt_user then
        data.is_dt_user = true
        data.dt_streak = data.dt_streak + 1
        data.last_dt_time = cur_time
        data.in_dt_window = true
    elseif not is_dt and data.in_dt_window and cur_time - data.last_dt_time > 1.0 then
        data.in_dt_window = false
    end

   
    data.confidence = math.min(1.0, data.suspected_dt / 5.0)

  
    data.last_simtime = cur_simtime
    data.last_tickbase = cur_tickbase
    data.last_origin = origin
    data.last_update_time = cur_time
 

    return is_dt
end
