-- Device-only probe, run through DevRun after deploying xmas_tree/package to /sd/apps/xmas_tree:
--   curl -X POST --data-binary @xmas_tree/tests/device_probe.lua http://<ip>/devtools/api/code/run
-- Loads the real package, hot-reloads it once (sprites must be reused), measures steady-state fps (1-6 s), then forces two fireworks and
-- measures the burst phase separately, saves three PNG snapshots, writes
-- /sd/apps/devrun/xmas-probe.json (done=true when finished), rescans apps and exits.
-- PNG saves block the Lua thread >1 s, so snapshots are triggered by frame count, not wall time.

local K = "APP_DEVRUN"
local prev = rawget(_G, K)
if prev and prev.stop then pcall(prev.stop, "reload") end
local P = { timers = {}, report = { ok = false, done = false } }
_G[K] = P

local OUT_DIR = "/sd/apps/devrun"
local R = P.report
local TIMEOUT_MS = 25000

local function write_report()
  local codec = rawget(_G, "sjson") or rawget(_G, "json")
  local ok, payload = pcall(codec.encode, R)
  if ok then pcall(file.putcontents, OUT_DIR .. "/xmas-probe.json", payload) end
end

local function stop_timers()
  for _, t in pairs(P.timers) do pcall(function() t:stop() t:unregister() end) end
  P.timers = {}
end

function P.stop()
  stop_timers()
  local target = rawget(_G, "XMAS_TREE_APP")
  if target and target.stop then pcall(target.stop, "probe") end
  if rawget(_G, K) == P then _G[K] = nil end
end
P.shutdown = P.stop

local function snapshot(name)
  local ok_take, snap = pcall(lv_snapshot_take, lv_scr_act())
  if not ok_take or not snap then R[name] = "take failed: " .. tostring(snap) return end
  local ok_save, saved, err = pcall(lv_snapshot_save_to_png, snap, OUT_DIR .. "/" .. name .. ".png")
  R[name] = (ok_save and saved == true) and "ok" or tostring(err or saved)
  pcall(lv_snapshot_free, snap)
end

local function ms(us) return math.floor(us / 100 + 0.5) / 10 end

local function finish(reason)
  if P.finished then return end
  P.finished = true
  local A = rawget(_G, "XMAS_TREE_APP")
  R.finish_reason = reason
  R.still_running = A ~= nil and A.running == true
  R.last_error = rawget(_G, "XMAS_TREE_LAST_ERROR")
  R.ok = R.load_ok == true and R.reload_ok == true and R.reload_sprites_reused == true and R.still_running and R.clock_ok == true and (R.fps or 0) >= 28 and (R.burst_fps or 0) >= 26
    and reason == "done"
  R.done = true
  write_report()
  P.stop()
  pcall(app.rescan)
  local t = tmr.create()
  P.timers.exit = t
  t:alarm(1500, tmr.ALARM_SINGLE, function() pcall(app.exit) end)
end

local ok_load, load_err = pcall(dofile, "/sd/apps/xmas_tree/main.lua")
local A = rawget(_G, "XMAS_TREE_APP")
R.load_ok = ok_load and A ~= nil and A.running == true
R.load_error = (not ok_load) and tostring(load_err) or rawget(_G, "XMAS_TREE_LAST_ERROR")
R.version = A and A.VERSION
R.rect_mode = A and A.state.rect_mode
R.line_mode = A and A.state.line_mode
R.sprites = A and A.state.sprite_count
write_report()
if not R.load_ok then
  finish("load-failed")
  return
end

-- 热重载：再执行一次入口脚本，新实例应复用旧实例的雪花精灵（固件 1.213 不能先释放再重建）
do
  local ok_reload, reload_err = pcall(dofile, "/sd/apps/xmas_tree/main.lua")
  local A2 = rawget(_G, "XMAS_TREE_APP")
  R.reload_ok = ok_reload and A2 ~= nil and A2 ~= A and A.running == false and A2.running == true
  R.reload_error = (not ok_reload) and tostring(reload_err) or rawget(_G, "XMAS_TREE_LAST_ERROR")
  R.reload_sprites_reused = A2 ~= nil and A2.state.sprites_reused == true
  R.reload_sprites = A2 and A2.state.sprite_count
  write_report()
  if not R.reload_ok then
    finish("reload-failed")
    return
  end
  A = A2
end

-- 阶段：wait(1s) -> steady(5s) -> burst(强制两发烟花，测到第一张截图前) -> shots -> done
local phase = "wait"
local t_phase, f_phase = tmr.now(), A.state.frame
local launch_frame
local shots = { { name = "xmas-2", frames = 38 }, { name = "xmas-3", frames = 54 } }
local shot_index = 1
local t_start = tmr.now()

P.timers.poll = tmr.create()
P.timers.poll:alarm(50, tmr.ALARM_AUTO, function()
  if rawget(_G, K) ~= P or P.finished then return end
  local ok, err = pcall(function()
    local target = rawget(_G, "XMAS_TREE_APP")
    if target ~= A or not A.running then finish("target-stopped") return end
    if (tmr.now() - t_start) / 1000 > TIMEOUT_MS then finish("timeout") return end
    local st = A.state
    local now = tmr.now()
    if phase == "wait" and now - t_phase >= 1000000 then
      phase, t_phase, f_phase = "steady", now, st.frame
    elseif phase == "steady" and now - t_phase >= 5000000 then
      R.fps = math.floor((st.frame - f_phase) / ((now - t_phase) / 1e6) * 10 + 0.5) / 10
      R.draw_ms_avg = ms(st.draw_us)
      R.draw_ms_max = ms(st.draw_us_max)
      R.fw_launched = st.fw_launched
      R.clock_ok = st.clock_ok
      R.clock_valid = st.clock_valid
      R.clock_hhmm = st.clock_hhmm
      R.clock_date = st.clock_date
      R.lua_kb = math.floor(collectgarbage("count"))
      local ok_u, u = pcall(sys.usage)
      if ok_u and type(u) == "table" then R.heap_free = u.heap_free R.cpu0 = u.cpu0 R.cpu1 = u.cpu1 end
      write_report()
      snapshot("xmas-1")
      A.launch_firework(-1)
      A.launch_firework(1)
      st.draw_us_max = 0
      launch_frame = st.frame
      phase, t_phase, f_phase = "burst", tmr.now(), st.frame
    elseif phase == "burst" and st.frame >= launch_frame + shots[1].frames then
      -- 截图前先把爆开阶段的帧率和最重帧读出来（截图会阻塞 1 秒以上）
      R.burst_fps = math.floor((st.frame - f_phase) / ((now - t_phase) / 1e6) * 10 + 0.5) / 10
      R.burst_draw_ms_max = ms(st.draw_us_max)
      phase = "shots"
    end
    if phase == "shots" then
      local shot = shots[shot_index]
      if shot and st.frame >= launch_frame + shot.frames then
        shot_index = shot_index + 1
        snapshot(shot.name)
        R[shot.name .. "_frame"] = A.state.frame - launch_frame
        write_report()
        if shot_index > #shots then finish("done") end
      end
    end
  end)
  if not ok then
    R.probe_error = tostring(err)
    finish("probe-error")
  end
end)
