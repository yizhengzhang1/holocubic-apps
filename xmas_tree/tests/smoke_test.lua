-- Host smoke test for xmas_tree (run from repo root):
--   npx -y -p fengari-node-cli fengari xmas_tree/tests/smoke_test.lua
--   npx -y -p fengari-node-cli fengari xmas_tree/tests/smoke_test.lua dump > /tmp/frames.txt
--     then: python3 xmas_tree/tools/render_preview.py /tmp/frames.txt <out_dir>
-- Mocks the firmware LVGL/tmr/key globals, drives the real package through ~400 ticks,
-- checks integer coordinates, the black background, per-frame draw counts, hot reload
-- and cleanup.

local PACKAGE = "xmas_tree/package/main.lua"
local DUMP = arg and arg[1] == "dump"
local DUMP_FRAMES = { [70] = true, [150] = true, [235] = true, [330] = true }

local failures = 0
local function check(cond, msg)
  if not cond then
    failures = failures + 1
    print("FAIL: " .. msg)
  end
end

local function is_int(v)
  return type(v) == "number" and v % 1 == 0
end

-- ---------------------------------------------------------------- mock state
local M = {
  now = 0,
  timers = {},
  keys = {},
  next_obj = 1,
  next_snap = 100,
  snap_live = {},
  snap_pixels = {},
  canvas_pixels = {},
  frame_calls = 0,
  frame_log = nil,
  bad_coords = 0,
  bad_colors = 0,
  fills = {},
  cleaned = 0,
  deleted = {},
}

local function rec(line)
  if M.frame_log then M.frame_log[#M.frame_log + 1] = line end
end

local function color_ok(c)
  return is_int(c) and c >= 0 and c <= 0xFFFFFF
end

_G.LV_IMG_CF_TRUE_COLOR = 4
_G.LV_IMG_CF_TRUE_COLOR_ALPHA = 5
_G.LV_IMG_CF_TRUE_COLOR_CHROMA_KEYED = 6
_G.LV_OBJ_FLAG_HIDDEN = 1

_G.lv_scr_act = function() return 0 end
_G.lv_obj_clean = function() M.cleaned = M.cleaned + 1 end
_G.lv_obj_del = function(id) M.deleted[id] = true end
_G.lv_obj_set_pos = function() end
_G.lv_obj_add_flag = function() end
_G.lv_obj_invalidate = function() end
_G.lv_canvas_create = function(_, w, h, fmt)
  local id = M.next_obj
  M.next_obj = M.next_obj + 1
  M.canvas_pixels[id] = {}
  return id
end
_G.lv_canvas_frame_begin = function() end
_G.lv_canvas_frame_end = function() end
_G.lv_canvas_fill_bg = function(id, color, opa)
  M.fills[#M.fills + 1] = color
  M.canvas_pixels[id] = {}
end
_G.lv_canvas_set_px_color = function(id, x, y, color)
  if not (is_int(x) and is_int(y)) then M.bad_coords = M.bad_coords + 1 end
  if not color_ok(color) then M.bad_colors = M.bad_colors + 1 end
  local px = M.canvas_pixels[id]
  px[#px + 1] = { x, y, color }
end
_G.lv_canvas_draw_rect = function(id, x, y, w, h, color, opa)
  if type(color) == "table" then error("expected positional rect") end
  if not (is_int(x) and is_int(y) and is_int(w) and is_int(h)) then
    M.bad_coords = M.bad_coords + 1
  end
  if not color_ok(color) then M.bad_colors = M.bad_colors + 1 end
  M.frame_calls = M.frame_calls + 1
  rec(string.format("R %d %d %d %d %d", x, y, w, h, color))
end
_G.lv_canvas_draw_line = function(id, x1, y1, x2, y2, color, opa, width)
  if type(x1) == "table" then error("expected positional line") end
  if not (is_int(x1) and is_int(y1) and is_int(x2) and is_int(y2)) then
    M.bad_coords = M.bad_coords + 1
  end
  if not color_ok(color) then M.bad_colors = M.bad_colors + 1 end
  M.frame_calls = M.frame_calls + 1
  rec(string.format("L %d %d %d %d %d %d", x1, y1, x2, y2, color, width or 1))
end
_G.lv_canvas_draw_img = function(id, x, y, src)
  if not (is_int(x) and is_int(y)) then M.bad_coords = M.bad_coords + 1 end
  if type(src) ~= "table" or not M.snap_live[src.handle] then
    M.bad_colors = M.bad_colors + 1
  end
  M.frame_calls = M.frame_calls + 1
  rec(string.format("I %d %d %d", x, y, src.handle))
end
_G.lv_snapshot_take = function(id, fmt)
  local h = M.next_snap
  M.next_snap = M.next_snap + 1
  M.snap_live[h] = true
  M.snap_pixels[h] = M.canvas_pixels[id]
  return h
end
_G.lv_snapshot_free = function(h)
  check(M.snap_live[h], "double free snapshot " .. tostring(h))
  M.snap_live[h] = nil
end

local function make_timer()
  local t = { cb = nil, interval = 0, running = false, unregistered = false }
  function t:alarm(interval, mode, cb)
    self.interval, self.cb, self.running = interval, cb, true
    return true
  end
  function t:stop() self.running = false return true end
  function t:unregister() self.unregistered = true self.running = false end
  M.timers[#M.timers + 1] = t
  return t
end

_G.tmr = {
  ALARM_SINGLE = 0, ALARM_AUTO = 1, ALARM_SEMI = 2,
  create = make_timer,
  now = function() M.now = M.now + 7 return M.now end,
}
_G.key = {
  LEFT = 1, RIGHT = 2, UP = 3, DOWN = 4, HOME = 5,
  START = 0, SHORT = 1, LONG_START = 2, LONG_REPEAT = 3, LONG_END = 4, EXIT = 5,
  on = function(code, fn) M.keys[code] = fn end,
  off = function(code) M.keys[code] = nil end,
}
_G.app = { exiting = function() return false end }

-- ---------------------------------------------------------------- helpers
local function live_tick_timer()
  local found
  for _, t in ipairs(M.timers) do
    if t.running and not t.unregistered and t.cb then
      check(found == nil, "more than one live timer")
      found = t
    end
  end
  return found
end

local function count_live(tbl)
  local n = 0
  for _ in pairs(tbl) do n = n + 1 end
  return n
end

local function dump_sprites()
  for h, px in pairs(M.snap_pixels) do
    if M.snap_live[h] then
      local parts = { "S", tostring(h) }
      for i = 1, #px do
        parts[#parts + 1] = string.format("%d,%d,%d", px[i][1], px[i][2], px[i][3])
      end
      print(table.concat(parts, " "))
    end
  end
end

-- ---------------------------------------------------------------- run
local ok, err = pcall(dofile, PACKAGE)
check(ok, "first load: " .. tostring(err))
local first = rawget(_G, "XMAS_TREE_APP")
check(first and first.running, "first instance running")
check(first and first.start_error == nil, "start error: " .. tostring(first and first.start_error))
check(first and first.state.rect_mode == "positional", "rect mode positional")
check(first and first.state.line_mode == "positional", "line mode positional")
local snaps_first = count_live(M.snap_live)
check(snaps_first == 36, "36 snowflake sprites (3 sizes x 2 styles x 6 flip frames), got " .. snaps_first)
check(first and first.state.sprite_count == 36, "sprite_count reported")
local snaps_taken_first = M.next_snap

-- hot reload
ok, err = pcall(dofile, PACKAGE)
check(ok, "reload: " .. tostring(err))
local second = rawget(_G, "XMAS_TREE_APP")
check(second and second ~= first and not first.running, "reload replaced first instance")
check(count_live(M.snap_live) == 36, "reload keeps sprites alive, live=" .. count_live(M.snap_live))
check(M.next_snap == snaps_taken_first, "reload reused sprites instead of re-taking snapshots")
check(second and second.state.sprites_reused == true, "second instance reports sprites_reused")

if DUMP then dump_sprites() end

local timer = live_tick_timer()
check(timer ~= nil and timer.interval == 33, "tick timer 33ms")

local peak_calls, sum_calls, frames = 0, 0, 0
for frame = 1, 400 do
  if frame == 100 and M.keys[3] then M.keys[3](_G.key.SHORT) end
  if frame == 102 and M.keys[4] then M.keys[4](_G.key.SHORT) end
  if frame == 104 and M.keys[3] then M.keys[3](_G.key.SHORT) end
  if frame == 200 and M.keys[1] then M.keys[1](_G.key.SHORT) end
  M.frame_calls = 0
  M.frame_log = (DUMP and DUMP_FRAMES[frame]) and {} or nil
  timer.cb(timer)
  frames = frames + 1
  sum_calls = sum_calls + M.frame_calls
  if M.frame_calls > peak_calls then peak_calls = M.frame_calls end
  if M.frame_log then
    print("F " .. frame)
    for i = 1, #M.frame_log do print(M.frame_log[i]) end
    print("E")
  end
  check(second.running, "still running at frame " .. frame)
  if not second.running then break end
end

check(M.bad_coords == 0, "non-integer coordinates: " .. M.bad_coords)
check(M.bad_colors == 0, "bad colors / sprite handles: " .. M.bad_colors)
for i = 1, #M.fills do
  if M.fills[i] ~= 0 and i > 2 then
    check(false, "frame fill not pure black: " .. tostring(M.fills[i]))
    break
  end
end
check(second.state.fw_launched >= 6, "fireworks launched: " .. tostring(second.state.fw_launched))
check(peak_calls <= 920, "peak draw calls per frame within budget: " .. peak_calls)
check(sum_calls / frames <= 760, "average draw calls per frame within budget: " .. sum_calls / frames)
check(second.state.spin < 2.8, "LEFT key slowed spin")

-- stop + cleanup
second.stop("test")
check(rawget(_G, "XMAS_TREE_APP") == nil, "global cleared")
check(live_tick_timer() == nil, "no live timer after stop")
check(count_live(M.snap_live) == 0, "all snapshots freed, live=" .. count_live(M.snap_live))
check(count_live(M.keys) == 0, "all keys unbound, live=" .. count_live(M.keys))
check(rawget(_G, "XMAS_TREE_SPRITES") == nil, "sprite bank cleared on stop")

-- start failure: the reason must survive stop() in XMAS_TREE_LAST_ERROR
do
  local saved = _G.lv_canvas_draw_rect
  _G.lv_canvas_draw_rect = function() error("boom") end
  local ok_fail = pcall(dofile, PACKAGE)
  check(ok_fail, "failing start does not raise out of dofile")
  check(rawget(_G, "XMAS_TREE_APP") == nil, "failed instance cleared its global")
  local last = rawget(_G, "XMAS_TREE_LAST_ERROR")
  check(type(last) == "string" and last:find("ui%-init%-failed") ~= nil, "start error recorded: " .. tostring(last))
  check(count_live(M.snap_live) == 0, "failed start leaked no sprites, live=" .. count_live(M.snap_live))
  _G.lv_canvas_draw_rect = saved
end

if not DUMP then
  print(string.format("frames=%d avg_calls=%.0f peak_calls=%d fireworks=%d",
    frames, sum_calls / frames, peak_calls, second.state.fw_launched))
  if failures == 0 then print("ALL PASS") else print(failures .. " FAILURE(S)") os.exit(1) end
end
