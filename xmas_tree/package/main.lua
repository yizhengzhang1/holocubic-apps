-- Holo Xmas Tree 全息圣诞树
-- 分光棱镜全息圣诞树：旋转的 3D 粒子树、螺旋灯带、树顶星、翻飞的雪花、放射状烟花和左下角时钟。
-- 棱镜只反射发光的像素，黑色像素看起来就是透明的，所以底色固定纯黑 0x000000，
-- 不画任何暗灰底、渐变或大面积光晕。
-- 渲染：单张全屏 canvas 立即模式逐帧重绘。设备实测（固件 1.213，Lua 5.5，32 位整数）：
--   位置参数版 draw_rect ≈ 23us、draw_line ≈ 41us、draw_img(16px) ≈ 32us，table 描述版贵 3 倍；
--   Lua 浮点是软浮点，粒子投影用整数定点比浮点快一倍；一次 Lua 函数调用 ≈ 3us。
-- 所以热循环只用位置参数版绘制、整数查表投影、不调小函数、把 upvalue 先拷进局部变量；
-- 雪花预渲染成 snapshot 精灵（含 3D 翻转帧）后用 draw_img 贴图。

local previous = rawget(_G, "XMAS_TREE_APP")
if previous and previous.stop then
  pcall(function() previous.stop("reload") end)
end

local APP = {
  VERSION = "1.5.0",
  APP_DIR = "/sd/apps/xmas_tree",
  running = true,
  timers = {},
  state = {},
}
_G.XMAS_TREE_APP = APP

-- ---------------------------------------------------------------- locals
local pcall_fn = pcall
local math_floor = math.floor
local math_random = math.random
local math_sqrt = math.sqrt
local math_sin = math.sin
local math_cos = math.cos
local math_pi = math.pi

local lv_scr_act_fn = rawget(_G, "lv_scr_act")
local lv_obj_clean_fn = rawget(_G, "lv_obj_clean")
local lv_obj_del_fn = rawget(_G, "lv_obj_del")
local lv_obj_set_pos_fn = rawget(_G, "lv_obj_set_pos")
local lv_obj_add_flag_fn = rawget(_G, "lv_obj_add_flag")
local lv_obj_invalidate_fn = rawget(_G, "lv_obj_invalidate")
local lv_canvas_create_fn = rawget(_G, "lv_canvas_create")
local lv_canvas_begin_fn = rawget(_G, "lv_canvas_frame_begin") or rawget(_G, "lv_canvas_begin")
local lv_canvas_end_fn = rawget(_G, "lv_canvas_frame_end") or rawget(_G, "lv_canvas_end")
local lv_canvas_fill_fn = rawget(_G, "lv_canvas_fill_bg") or rawget(_G, "lv_canvas_fill")
local lv_canvas_rect_fn = rawget(_G, "lv_canvas_draw_rect")
local lv_canvas_line_fn = rawget(_G, "lv_canvas_draw_line")
local lv_canvas_img_fn = rawget(_G, "lv_canvas_draw_img")
local lv_canvas_px_fn = rawget(_G, "lv_canvas_set_px_color")
local lv_snapshot_take_fn = rawget(_G, "lv_snapshot_take")
local lv_snapshot_free_fn = rawget(_G, "lv_snapshot_free")

local CANVAS_FMT = rawget(_G, "LV_IMG_CF_TRUE_COLOR") or rawget(_G, "CANVAS_FMT_TRUE_COLOR")
local KEYED_FMT = rawget(_G, "LV_IMG_CF_TRUE_COLOR_CHROMA_KEYED")
local ALPHA_FMT = rawget(_G, "LV_IMG_CF_TRUE_COLOR_ALPHA")
local FLAG_HIDDEN = rawget(_G, "LV_OBJ_FLAG_HIDDEN")

local function warn(...)
  local parts = { "[xmas_tree]" }
  for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
  print(table.concat(parts, " "))
end

-- print 在固件 1.213 上看不到；致命错误另存一份到不随 stop 清除的全局，供 DevRun 探针读取。
local function record_error(where, err)
  local text = where .. ": " .. tostring(err)
  APP.last_error = text
  rawset(_G, "XMAS_TREE_LAST_ERROR", text)
  warn(text)
end

-- ---------------------------------------------------------------- layout
local SCREEN_W, SCREEN_H = 320, 240
local TICK_MS = 33
local BG = 0x000000

local CX = 160
local TREE_TOP = 54          -- 树尖 y
local TREE_H = 146           -- 树尖到树底
local TREE_R = 46            -- 树底半径（帖子里树宽约为树高的 0.62）
local BASE_Y = TREE_TOP + TREE_H
local RING_Y = BASE_Y + 1
local STAR_Y = TREE_TOP - 6

-- 整数定点：角度 1024 份一圈；三角表放大 1024；半径放大 16；
-- 俯视角把水平圆压成椭圆，纵横比 TILT_Q/256 ≈ 0.24。
-- x = CX + r16*cos1024 // 2^14；y = y0 + r16*sin1024*TILT_Q // 2^22
-- 最大中间值 (46*1.25*16)*1024*61 ≈ 5.7e7 < 2^31，32 位整数不溢出。
local TAB = 1024
local TILT_Q = 61
local X_DIV = 16384
local Y_DIV = 4194304
local FRONT_BRIGHT = 307     -- sin > 0.3：正面最亮
local BACK_DEEP = -461       -- sin < -0.45：背面最暗

local TREE_N = 600
local GARLAND_N = 150
local GARLAND_T0 = 0.2       -- 灯带从树冠下方 20% 处开始
local GARLAND_TURNS = 5
local GARLAND_SCALE = 1.2    -- 灯带绕在粒子云外侧，两边都能看清
local RING_N = 40
local RING_SCALE = 1.24
local SPIN_DEFAULT = 2.8     -- 每帧转过的角度单位（1024 = 一圈），约 12 秒一圈
local SPIN_STEP = 1.4
local SPIN_MAX = 8.4

-- ---------------------------------------------------------------- colors
local function channels(c)
  return math_floor(c / 65536) % 256, math_floor(c / 256) % 256, c % 256
end

local function mix(c1, c2, t)
  if t <= 0 then return c1 end
  if t >= 1 then return c2 end
  local r1, g1, b1 = channels(c1)
  local r2, g2, b2 = channels(c2)
  local r = math_floor(r1 + (r2 - r1) * t + 0.5)
  local g = math_floor(g1 + (g2 - g1) * t + 0.5)
  local b = math_floor(b1 + (b2 - b1) * t + 0.5)
  return r * 65536 + g * 256 + b
end

local function dim(c, f) return mix(BG, c, f) end

local WHITE = 0xFFFFFF

-- 树上粒子：蓝为主，白、青次之，少量粉、金、绿（权重按帖子截图测色）
local TREE_COLORS = {
  { 0x3D6BFF, 30 }, { 0x6FB4FF, 22 }, { 0xF2F6FF, 24 }, { 0x7CF4FF, 12 },
  { 0xFF7AD9, 2 }, { 0xFFD66B, 3 }, { 0x5CFF8A, 7 },
}
local CROWN_COLORS = { 0xF2F6FF, 0x6FB4FF }
local RING_COLORS = { { 0x5CFFA0, 4 }, { 0x4D7CFF, 4 }, { 0xE8F4FF, 3 }, { 0x7CF4FF, 2 } }

-- 烟花：帖子里 85-90% 的射线是同一种亮青色，点缀色只占 5-8%，没有整朵粉色
local FW_THEMES = { { 0x4CF0E6, 8 }, { 0x6EA8FF, 1 }, { 0xFFC04A, 1 } }
local FW_ACCENTS = { 0xFF4A3A, 0xFF9A3A, 0xFFE36A, 0x5B7BFF, 0xFFFFFF }
local FW_ACCENT_P = 0.12
local FW_SPARK_COLORS = { 0xBFE0FF, 0x6E8CFF, 0x9FD8FF }

local function build_picker(weighted)
  local list = {}
  for i = 1, #weighted do
    for _ = 1, weighted[i][2] do list[#list + 1] = weighted[i][1] end
  end
  return list
end
local TREE_PICK = build_picker(TREE_COLORS)
local RING_PICK = build_picker(RING_COLORS)
local FW_THEME_PICK = build_picker(FW_THEMES)

local function pick(list) return list[math_random(1, #list)] end

-- ---------------------------------------------------------------- tables
local SINI, COSI = {}, {}    -- 整数表，下标 1..TAB
local SINF, COSF = {}, {}    -- 浮点表，给烟花方向用（只在起爆时查）
for i = 0, TAB - 1 do
  local a = i * 2 * math_pi / TAB
  SINF[i + 1] = math_sin(a)
  COSF[i + 1] = math_cos(a)
  SINI[i + 1] = math_floor(SINF[i + 1] * 1024 + 0.5)
  COSI[i + 1] = math_floor(COSF[i + 1] * 1024 + 0.5)
end

-- 烟花运动学闭式解（每帧不积分，直接查表）：
--   径向位移 v·S(t)，S(t)=(1-k^t)/(1-k)；重力下坠 D(t)=G/(1-k)·(t-S(t))。
-- 射线头在 v·S(t)，尾在头半径的 FW_TAIL 处：射线长度恒为半径的 45%，中心留空，
-- 和帖子一样是又长又直的放射线；尾部只承受 FW_TAIL_DROP 的下坠，所以朝下的射线被拉长。
-- 后段（t > FW_LATE·LIFE）不再画线，只在射线头闪出 2px 光点，像飘落的碎屑。
local FW_LIFE = 56
local FW_DRAG = 0.88
local FW_G = 0.05
local FW_VMAX = 5.4          -- 最大半径 ≈ 5.4/(1-0.88) = 45px
local FW_TAIL = 0.55
local FW_TAIL_DROP = 0.35
local FW_LATE = 0.72
local FW_RAYS = 30
local FW_TWIN_P = 0.45       -- 帖子里不少射线是间隔 2-3px 的平行双线/三线
local FW_TRIPLE_P = 0.3
local FW_TWIN_GAP = 2.4
local FW_MAX_LINES = (FW_RAYS + 4) * 3
local FW_SPARKS = 22
local FW_SLOTS = 3
local FW_RISE_FRAMES = 24
local FW_S, FW_D = {}, {}
do
  local k = FW_DRAG
  for t = 0, FW_LIFE do
    local s1 = (1 - k ^ t) / (1 - k)
    FW_S[t + 1] = s1
    FW_D[t + 1] = FW_G / (1 - k) * (t - s1)
  end
end

local FADE_CACHE = {}
local function fade_table(color)
  local cached = FADE_CACHE[color]
  if cached then return cached end
  local seq = {}
  for t = 0, FW_LIFE do
    local f = t / FW_LIFE
    if t < 2 then
      seq[t + 1] = mix(WHITE, color, t / 2)
    elseif f < 0.6 then
      seq[t + 1] = color
    else
      seq[t + 1] = mix(color, BG, (((f - 0.6) / 0.4) ^ 1.2) * 0.75)
    end
  end
  FADE_CACHE[color] = seq
  return seq
end

-- ---------------------------------------------------------------- state
local st = APP.state
st.frame = 0
st.spin = SPIN_DEFAULT
st.rot = 0
st.ring_rot = 0
st.pulse = 0
st.fw_wait = 40
st.fw_side = -1
st.fw_launched = 0
st.draw_us = 0
st.draw_us_max = 0
st.sprite_count = 0
st.sprites_reused = false

-- ---------------------------------------------------------------- draw primitives
-- rect/line 在 init_ui 里定成位置参数版固件函数本身（零包装开销）；固件不支持时才回退 table 版。
local canvas
local rect
local line

local rect_dsc = { bg_color = 0, bg_opa = 255, radius = 0, border_width = 0 }
local line_dsc = { color = 0, opa = 255, width = 1 }
local line_pts = { 0, 0, 0, 0 }

local function rect_with_dsc(cv, x, y, w, h, color, opa)
  rect_dsc.bg_color = color
  rect_dsc.bg_opa = opa
  lv_canvas_rect_fn(cv, x, y, w, h, rect_dsc)
end

local function line_with_dsc(cv, x1, y1, x2, y2, color, opa, width)
  line_pts[1], line_pts[2], line_pts[3], line_pts[4] = x1, y1, x2, y2
  line_dsc.color = color
  line_dsc.opa = opa
  line_dsc.width = width or 1
  lv_canvas_line_fn(cv, line_pts, 2, line_dsc)
end

local function detect_draw_modes()
  rect = nil
  line = nil
  if lv_canvas_rect_fn then
    if pcall_fn(lv_canvas_rect_fn, canvas, 0, 0, 1, 1, BG, 255) then
      rect = lv_canvas_rect_fn
      st.rect_mode = "positional"
    else
      rect_dsc.bg_color = BG
      if pcall_fn(lv_canvas_rect_fn, canvas, 0, 0, 1, 1, rect_dsc) then
        rect = rect_with_dsc
        st.rect_mode = "dsc"
      end
    end
  end
  if lv_canvas_line_fn then
    if pcall_fn(lv_canvas_line_fn, canvas, 0, 0, 1, 0, BG, 255, 1) then
      line = lv_canvas_line_fn
      st.line_mode = "positional"
    else
      line_pts[1], line_pts[2], line_pts[3], line_pts[4] = 0, 0, 1, 0
      line_dsc.color = BG
      if pcall_fn(lv_canvas_line_fn, canvas, line_pts, 2, line_dsc) then
        line = line_with_dsc
        st.line_mode = "dsc"
      end
    end
  end
  return rect ~= nil and line ~= nil
end

-- ---------------------------------------------------------------- tree
local TA, TR, TY, TSZ = {}, {}, {}, {}
local TC1, TC2, TC3 = {}, {}, {}
local TFL = {}
local TPX, TPY, TSN = {}, {}, {}
local FRONT = {}
local front_n = 0

local function build_tree()
  for i = 1, TREE_N do
    local t
    local crown = math_random() < 0.08
    if crown then
      t = 0.02 + 0.10 * math_random()                  -- 8% 填满树冠
    elseif math_random() < 0.67 then
      t = math_sqrt(math_random())                     -- 按圆锥面积均匀，越往下越密
    else
      t = math_random()                                -- 按高度均匀，让上半截也够亮
    end
    t = 0.02 + 0.98 * t
    local tr = (t < 0.11) and 0.11 * math_sqrt(t / 0.11) or t   -- 树冠收圆，不是一根针尖
    local tier = (t * 4.3) % 1                         -- 轻微分层，像一层层枝叶
    local edge = TREE_R * tr * (0.80 + 0.20 * tier)
    local r
    if math_random() < 0.8 then
      r = edge * (0.86 + 0.14 * math_random())
    else
      r = edge * (0.25 + 0.6 * math_random())
    end
    TA[i] = math_random(0, TAB - 1)
    TR[i] = math_floor(r * 16 + 0.5)
    TY[i] = math_floor(TREE_TOP + TREE_H * t + (math_random() - 0.5) * 2 + 0.5)
    local color = crown and pick(CROWN_COLORS) or pick(TREE_PICK)
    TC1[i] = color
    TC2[i] = dim(color, 0.62)
    TC3[i] = dim(color, 0.34)
    -- 帖子里树上满是细粉尘：三成 1px、五成多 2px、少量 3px 亮点（绘制成本与大小无关）
    local roll = math_random(1, 100)
    TSZ[i] = (roll <= 30) and 1 or ((roll <= 86) and 2 or 3)
    TFL[i] = 0
    TPX[i], TPY[i], TSN[i] = CX, TREE_TOP, 0
  end
end

-- 灯带：按弧长等距取点的螺旋，绕 GARLAND_TURNS 圈；正面画成每三段亮两段的虚线（像一串灯），
-- 颜色浅蓝/白/蓝交替，底部 30% 渐变成黄绿；一个白色光点自上而下流动。
local GA, GR, GY, GCF, GCB = {}, {}, {}, {}, {}
local GPX, GPY, GSN = {}, {}, {}
local GARLAND_CYCLE = { 0xB4DCFF, 0xFFFFFF, 0x6E9BFF }
local function build_garland()
  local t0 = GARLAND_T0
  for k = 1, GARLAND_N do
    local u = (k - 1) / (GARLAND_N - 1)
    local t = math_sqrt(t0 * t0 + (1 - t0 * t0) * u)
    GA[k] = math_floor((t - t0) / (1 - t0) * GARLAND_TURNS * TAB + 0.5)
    GR[k] = math_floor((TREE_R * t * GARLAND_SCALE + 1) * 16 + 0.5)
    GY[k] = math_floor(TREE_TOP + TREE_H * t + 0.5)
    local color = GARLAND_CYCLE[(k - 1) % 3 + 1]
    if t > 0.7 then color = mix(color, 0x9CFF8C, (t - 0.7) / 0.3) end
    GCF[k] = color
    GCB[k] = dim(color, 0.34)
    GPX[k], GPY[k], GSN[k] = CX, TREE_TOP, 0
  end
end

-- 树底一圈贴着树根反向慢转的椭圆光环（和灯带最后一圈连成底座）
local RA, RRD, RCF, RCB = {}, {}, {}, {}
local function build_ring()
  local radius = TREE_R * RING_SCALE
  for j = 1, RING_N do
    RA[j] = math_floor((j - 1) * TAB / RING_N + math_random() * 8)
    RRD[j] = math_floor((radius + (math_random() - 0.5) * 3) * 16 + 0.5)
    local color = pick(RING_PICK)
    RCF[j] = color
    RCB[j] = dim(color, 0.36)
  end
end

-- 后半圈：背面的光环、灯带（隔点）、树粒子（暗色；最暗的一层只画一半），
-- 同时把全部灯带点和正面粒子的投影记下来留给第二遍。
local function draw_back_layers()
  local cv, rect = canvas, rect
  local SINI, COSI = SINI, COSI
  local TAB, CX, X_DIV, Y_DIV, TILT_Q, BACK_DEEP = TAB, CX, X_DIV, Y_DIV, TILT_Q, BACK_DEEP
  local rot = math_floor(st.rot)
  local rr = math_floor(st.ring_rot)
  local RA, RRD, RCB, RING_Y = RA, RRD, RCB, RING_Y
  for j = 1, RING_N do
    local k = (RA[j] + rr) % TAB + 1
    local s = SINI[k]
    if s < 0 then
      local r = RRD[j]
      rect(cv, CX + (r * COSI[k]) // X_DIV, RING_Y + (r * s * TILT_Q) // Y_DIV, 2, 2, RCB[j], 255)
    end
  end
  local GA, GR, GY, GCB, GPX, GPY, GSN = GA, GR, GY, GCB, GPX, GPY, GSN
  for j = 1, GARLAND_N do
    local k = (GA[j] + rot) % TAB + 1
    local s = SINI[k]
    local r = GR[j]
    local x = CX + (r * COSI[k]) // X_DIV
    local y = GY[j] + (r * s * TILT_Q) // Y_DIV
    GPX[j], GPY[j], GSN[j] = x, y, s
    if s < 0 and j % 2 == 0 then rect(cv, x, y, 1, 1, GCB[j], 255) end
  end
  local TA, TR, TY, TSZ, TC2, TC3 = TA, TR, TY, TSZ, TC2, TC3
  local TPX, TPY, TSN, FRONT = TPX, TPY, TSN, FRONT
  local nf = 0
  for i = 1, TREE_N do
    local k = (TA[i] + rot) % TAB + 1
    local s = SINI[k]
    local r = TR[i]
    local x = CX + (r * COSI[k]) // X_DIV
    local y = TY[i] + (r * s * TILT_Q) // Y_DIV
    if s >= 0 then
      nf = nf + 1
      FRONT[nf] = i
      TPX[i], TPY[i], TSN[i] = x, y, s
    elseif s >= BACK_DEEP then
      local sz = TSZ[i]
      rect(cv, x, y, sz, sz, TC2[i], 255)
    elseif i % 2 == 1 then
      local sz = TSZ[i]
      rect(cv, x, y, sz, sz, TC3[i], 255)
    end
  end
  front_n = nf
end

local function draw_front_layers()
  local cv, rect, line = canvas, rect, line
  local WHITE, FRONT_BRIGHT = WHITE, FRONT_BRIGHT
  -- 正面树粒子：随机闪白
  local FRONT, TPX, TPY, TSN, TSZ, TFL, TC1, TC2 = FRONT, TPX, TPY, TSN, TSZ, TFL, TC1, TC2
  for j = 1, front_n do
    local i = FRONT[j]
    local sz = TSZ[i]
    local color
    local flash = TFL[i]
    if flash > 0 then
      TFL[i] = flash - 1
      color = WHITE
      sz = sz + 1
    elseif TSN[i] > FRONT_BRIGHT then
      color = TC1[i]
    else
      color = TC2[i]
    end
    rect(cv, TPX[i], TPY[i], sz, sz, color, 255)
  end
  -- 正面灯带：相邻两点都在正面才连线，每三段跳过一段；光点窗口内画白色
  local GPX, GPY, GSN, GCF = GPX, GPY, GSN, GCF
  local head = st.pulse
  for j = 2, GARLAND_N do
    if j % 3 ~= 0 and GSN[j] >= 0 and GSN[j - 1] >= 0 then
      local d = head - j
      line(cv, GPX[j - 1], GPY[j - 1], GPX[j], GPY[j], (d >= 0 and d < 9) and WHITE or GCF[j], 255, 1)
    end
  end
  -- 正面光环：随机少量闪烁
  local SINI, COSI = SINI, COSI
  local TAB, CX, X_DIV, Y_DIV, TILT_Q, RING_Y = TAB, CX, X_DIV, Y_DIV, TILT_Q, RING_Y
  local RA, RRD, RCF = RA, RRD, RCF
  local rr = math_floor(st.ring_rot)
  for j = 1, RING_N do
    local k = (RA[j] + rr) % TAB + 1
    local s = SINI[k]
    if s >= 0 and math_random(1, 8) > 1 then
      local r = RRD[j]
      rect(cv, CX + (r * COSI[k]) // X_DIV, RING_Y + (r * s * TILT_Q) // Y_DIV, 2, 2, RCF[j], 255)
    end
  end
end

-- 只从上一帧的正面粒子里挑：背面粒子的闪烁标记不会递减，会积压到转入正面那一帧集中爆发
local function twinkle_tree()
  if front_n <= 0 then return end
  for _ = 1, 7 do
    local i = FRONT[math_random(1, front_n)]
    if TFL[i] == 0 then TFL[i] = 4 end
  end
end

-- ---------------------------------------------------------------- star + glints
-- 树顶星：11x11 的小八芒星，白芯，十字和斜向光芒带棱镜色边（青为主，夹淡紫、暖白），颜色缓慢向外流动、星芯轻轻呼吸。
-- 每隔 1.5～3.5 秒随机来一次高光，两种交替：一种是 8 个小亮点从斜向光芒尖端旋出、散开后淡出；
-- 另一种是亮点从十字尖端落下、沿半径约 6 的圆环滑到斜线上，再顺斜线流回星芯，星芯闪一下。每帧都左右对称。
-- 包在 do 块里：主块局部变量有 200 个上限
local update_star, draw_star
do

local NH = 48
local KEYS = { 0x38E4FF, 0xC8A8FF, 0x6FF2E8, 0xFFE6B0 }
local HUE = {}
for i = 0, NH - 1 do
  local seg = i * 4 // NH
  local t = (i * 4 - seg * NH) / NH
  HUE[i] = mix(KEYS[seg + 1], KEYS[(seg + 1) % 4 + 1], t)
end
local NL = 16
local SH = {}
for lv = 0, NL - 1 do
  for i = 0, NH - 1 do
    if lv <= 7 then
      SH[lv * NH + i] = mix(BG, HUE[i], 0.5 + 0.5 * lv / 7)
    else
      SH[lv * NH + i] = mix(HUE[i], WHITE, (lv - 7) / 8 * 0.9)
    end
  end
end

local CARD_LV = { [2] = 12, [3] = 9, [4] = 7, [5] = 4 }
local KD = 5

-- sparkle paths: one point per frame, drawn with its 8-fold (D4) images
local function path(n, hold, r0, r1, a0, a1, lv)
  local X, Y, L = {}, {}, {}
  for u = 0, n - 1 do
    local t = math.min(1, u / (n - 1 - hold))
    local e = t * t * (3 - 2 * t)
    local r = r0 + (r1 - r0) * (1 - (1 - t) ^ 2)
    local a = math.floor(TAB * (a0 + (a1 - a0) * e) / 360 + 0.5) % TAB
    X[u] = math.floor(r * COSI[a + 1] / 1024 + 0.5)
    Y[u] = math.floor(r * SINI[a + 1] / 1024 + 0.5)
    L[u] = lv(u, n)
  end
  -- 只停留一帧的位置并入前一个位置，避免亮点走一步顿一下
  for u = 1, n - 2 do
    local same_prev = X[u] == X[u - 1] and Y[u] == Y[u - 1]
    local same_next = X[u] == X[u + 1] and Y[u] == Y[u + 1]
    if not same_prev and not same_next then X[u], Y[u] = X[u - 1], Y[u - 1] end
  end
  return X, Y, L
end
-- A "bloom": glints leave the diagonal tips and fan out toward the cardinal rays
local AN, A0 = 22, 6
local AX, AY, AL = path(AN, 0, 4.6, 7.6, 45, 14, function(u, n)
  return 15 - math.floor(13 * (u / (n - 1)) ^ 1.3 + 0.5)
end)
-- B "halo": glints drop off the cardinal tips, slide round a ring, settle on the diagonals
local BN, B0, BH = 18, 10, 5
local BX, BY, BL = path(BN, BH, 6.4, 6.4, 18, 45, function(u, n)
  if u < 2 then return 9 + 3 * u end
  if u >= n - BH then return 14 - (u - (n - BH)) * 3 end
  return 15 - (u - 2) // 4
end)
local HL_A, HL_B = A0 + AN, B0 + BN - BH + 13

local ss = { frame = 0, hl = -1, kind = 2, wait = 14, first = true, hue = 0 }

local function lvc(v)
  if v < 0 then return 0 end
  if v > NL - 1 then return NL - 1 end
  return v
end

local function pulse(d2, h)
  local b = 4 - math.abs(d2 - h)
  if b <= 0 then return 0 end
  return b * 2
end

local function plot8(cv, x, y, c)
  rect(cv, CX + x, STAR_Y + y, 1, 1, c, 255)
  rect(cv, CX - x, STAR_Y + y, 1, 1, c, 255)
  if y ~= 0 then
    rect(cv, CX + x, STAR_Y - y, 1, 1, c, 255)
    rect(cv, CX - x, STAR_Y - y, 1, 1, c, 255)
  end
  if x ~= y then
    rect(cv, CX + y, STAR_Y + x, 1, 1, c, 255)
    rect(cv, CX + y, STAR_Y - x, 1, 1, c, 255)
    if y ~= 0 then
      rect(cv, CX - y, STAR_Y + x, 1, 1, c, 255)
      rect(cv, CX - y, STAR_Y - x, 1, 1, c, 255)
    end
  end
end

local function sparkles(cv, X, Y, L, u, hue, trail)
  if trail and u > 0 then
    local p = u - 1
    if X[p] ~= X[u] or Y[p] ~= Y[u] then
      plot8(cv, X[p], Y[p], SH[lvc(L[u] - 6) * NH + hue])
    end
  end
  plot8(cv, X[u], Y[u], SH[L[u] * NH + hue])
end

local function update(frame)
  ss.frame = frame
  if ss.hl >= 0 then
    ss.hl = ss.hl + 1
    if ss.hl >= (ss.kind == 1 and HL_A or HL_B) then ss.hl = -1 end
  end
  ss.wait = ss.wait - 1
  if ss.wait <= 0 then
    ss.hl = 0
    ss.hue = (ss.frame % 120) * 2 // 5
    if math_random(1, 4) > 1 then ss.kind = 3 - ss.kind end
    ss.wait = ss.first and math_random(45, 60) or math_random(45, 105)
    ss.first = false
  end
end

local function draw()
  local cv, x, y, hl, kind = canvas, CX, STAR_Y, ss.hl, ss.kind
  local fr = ss.frame % 15360
  local ph = (fr % 120) * 2 // 5
  local s1 = SINI[(fr * 12) % TAB + 1]
  local s2 = SINI[(fr * 17 + 300) % TAB + 1]
  local sh = (s1 * 2) // 1024

  -- per-layer highlight boosts
  local cb1, cb2, cb3, cb4, cb5 = 0, 0, 0, 0, 0
  local db1, db2, db3, db4 = 0, 0, 0, 0
  if hl >= 0 then
    if kind == 1 then
      cb1, cb2, cb3, cb4, cb5 = pulse(2, hl), pulse(4, hl), pulse(6, hl), pulse(8, hl), pulse(10, hl)
      db1, db2, db3 = cb1, cb2, cb3
    else
      cb1, cb2, cb3, cb4, cb5 = pulse(2, hl), pulse(4, hl), pulse(6, hl), pulse(8, hl), pulse(10, hl)
      local back = HL_B - 2 - hl
      db1, db2, db3, db4 = pulse(2, back), pulse(4, back), pulse(6, back), pulse(8, back)
    end
  end

  -- diagonals
  local dh = ph + NH // 2
  if db4 > 0 then
    local c = SH[lvc(4 + db4) * NH + (dh - 4 * KD) % NH]
    line(cv, x - 4, y - 4, x + 4, y + 4, c, 255, 1)
    line(cv, x + 4, y - 4, x - 4, y + 4, c, 255, 1)
  end
  local c3 = SH[lvc(5 - sh + db3) * NH + (dh - 3 * KD) % NH]
  line(cv, x - 3, y - 3, x + 3, y + 3, c3, 255, 1)
  line(cv, x + 3, y - 3, x - 3, y + 3, c3, 255, 1)
  local c2 = SH[lvc(7 - sh + db2) * NH + (dh - 2 * KD) % NH]
  line(cv, x - 2, y - 2, x + 2, y + 2, c2, 255, 1)
  line(cv, x + 2, y - 2, x - 2, y + 2, c2, 255, 1)

  -- cardinal rays, outer layers first
  local c = SH[lvc(CARD_LV[5] + sh + cb5) * NH + (ph - 5 * KD) % NH]
  rect(cv, x - 5, y, 11, 1, c, 255)
  rect(cv, x, y - 5, 1, 11, c, 255)
  c = SH[lvc(CARD_LV[4] + sh + cb4) * NH + (ph - 4 * KD) % NH]
  rect(cv, x - 4, y, 9, 1, c, 255)
  rect(cv, x, y - 4, 1, 9, c, 255)
  c = SH[lvc(CARD_LV[3] + sh + cb3) * NH + (ph - 3 * KD) % NH]
  rect(cv, x - 3, y, 7, 1, c, 255)
  rect(cv, x, y - 3, 1, 7, c, 255)
  c = SH[lvc(CARD_LV[2] + sh + cb2) * NH + (ph - 2 * KD) % NH]
  rect(cv, x - 2, y, 5, 1, c, 255)
  rect(cv, x, y - 2, 1, 5, c, 255)

  -- core: breathing corners + white plus
  local corner
  if db1 + cb1 >= 6 then
    corner = WHITE
  else
    corner = SH[lvc(11 + (s2 * 2) // 1024 + db1) * NH + (dh - KD) % NH]
  end
  rect(cv, x - 1, y - 1, 3, 3, corner, 255)
  rect(cv, x - 1, y, 3, 1, WHITE, 255)
  rect(cv, x, y - 1, 1, 3, WHITE, 255)

  -- glints
  if hl >= 0 then
    if kind == 1 then
      if hl >= A0 then sparkles(cv, AX, AY, AL, hl - A0, ss.hue, false) end
    elseif hl >= B0 and hl < B0 + BN then
      sparkles(cv, BX, BY, BL, hl - B0, ss.hue, false)
    end
  end
end

function update_star() update(st.frame) end
function draw_star() draw() end
end

local GLINT_SLOTS = 4
local GLX, GLY, GLL = {}, {}, {}
for i = 1, GLINT_SLOTS do GLX[i], GLY[i], GLL[i] = 0, 0, 0 end
local GLINT_LIFE = 9
local GLINT_COLORS = {}
for t = 1, GLINT_LIFE do GLINT_COLORS[t] = mix(0x7FA0FF, WHITE, t / GLINT_LIFE) end

local function update_glints()
  if front_n > 0 and math_random(1, 100) <= 18 then
    for g = 1, GLINT_SLOTS do
      if GLL[g] <= 0 then
        local i = FRONT[math_random(1, front_n)]
        GLX[g], GLY[g], GLL[g] = TPX[i], TPY[i], GLINT_LIFE
        break
      end
    end
  end
end

local function draw_glints()
  local cv = canvas
  for g = 1, GLINT_SLOTS do
    local life = GLL[g]
    if life > 0 then
      local x, y = GLX[g] + 1, GLY[g] + 1
      local L = 1 + life // 3
      local color = GLINT_COLORS[life]
      line(cv, x - L, y, x + L, y, color, 255, 1)
      line(cv, x, y - L, x, y + L, color, 255, 1)
      GLL[g] = life - 1
    end
  end
end

-- ---------------------------------------------------------------- snow sprites
-- 六角像素雪花：白芯、浅蓝臂、紫蓝枝梢（模仿棱镜色散的彩边）。
-- 每片雪花预渲染 6 帧翻转（沿一根轴压扁到几乎侧立），飘落时来回翻，像帖子里那样有正面也有侧面。
local FLAKE_STYLES = {
  { core = 0xFFFFFF, arm = 0xCFE8FF, branch = 0x9CC8FF, tip = 0x7FA6FF, rot = 0, axis = 0 },
  { core = 0xFFFFFF, arm = 0xB8D4FF, branch = 0xC8B4FF, tip = 0x9AA8FF, rot = 30, axis = 60 },
}
local FLAKE_SIZES = { 17, 11, 7 }
local FLAKE_FLIP = { 1, 0.85, 0.62, 0.40, 0.20, 0.06 }
-- 精灵设计变了就改这个 key：热重载时旧精灵不会被误复用
local SPRITE_KEY = "flakes-v3"

local function flake_pixels(size, style, squash)
  local c = (size - 1) / 2
  local L = c
  local ax = style.axis * math_pi / 180
  local ca, sa = math_cos(ax), math_sin(ax)
  local grid = {}
  local function put(px, py, color, priority)
    -- 绕 axis 转到局部坐标、沿 u 压扁、再转回来
    local u = (px * ca + py * sa) * squash
    local v = -px * sa + py * ca
    local x = math_floor(c + u * ca - v * sa + 0.5)
    local y = math_floor(c + u * sa + v * ca + 0.5)
    if x < 0 or y < 0 or x >= size or y >= size then return end
    local key = y * size + x
    local cell = grid[key]
    if not cell or cell[2] < priority then grid[key] = { color, priority } end
  end
  local branches
  if size >= 15 then
    branches = { { 0.45, 0.30 }, { 0.75, 0.22 } }
  elseif size >= 11 then
    branches = { { 0.55, 0.32 } }
  else
    branches = { { 0.6, 0.34 } }
  end
  local bold = size >= 11
  for arm = 0, 5 do
    local th = (90 + style.rot + arm * 60) * math_pi / 180
    local dx, dy = math_cos(th), math_sin(th)
    for j = 1, L do
      local color = style.arm
      if j <= L * 0.35 then color = style.core elseif j == L then color = style.tip end
      put(dx * j, dy * j, color, 3)
      -- 粗臂：主臂旁边补一列偏蓝/紫的像素，读起来是 2px 宽带彩边
      if bold and j < L then put(dx * j - dy * 0.8, dy * j + dx * 0.8, style.branch, 1) end
    end
    for b = 1, #branches do
      local bj = math_floor(L * branches[b][1] + 0.5)
      local bl = math_floor(L * branches[b][2] + 0.5)
      for side = -1, 1, 2 do
        local th2 = th + side * math_pi / 3
        local bx, by = math_cos(th2), math_sin(th2)
        for m = 1, bl do
          put(dx * bj + bx * m, dy * bj + by * m, (m == bl) and style.tip or style.branch, 2)
        end
      end
    end
  end
  if size <= 9 then
    -- 小雪花填一个实心六边形芯，远看是一团亮点而不是细细的星号
    for yy = -2, 2 do
      for xx = -2, 2 do
        if xx * xx + yy * yy <= 3 then put(xx, yy, style.core, 2) end
      end
    end
  end
  put(0, 0, WHITE, 4)
  local list = {}
  for key, cell in pairs(grid) do
    list[#list + 1] = { key % size, key // size, cell[1] }
  end
  return list
end

-- 固件 1.213 释放 snapshot 时不会让 LVGL 图像缓存失效（见 CyberAquarium/package/espresso.lua），
-- 先释放再按同样顺序重建，新描述符落在旧地址上就会画出旧图/读已释放内存。
-- 所以精灵放在跨热重载存活的全局里：重载直接复用，设计变了旧的也留到真正退出时才释放。
local function sprite_bank()
  local bank = rawget(_G, "XMAS_TREE_SPRITES")
  if type(bank) ~= "table" then
    bank = { key = false, handles = {}, retired = {}, flakes = false }
    rawset(_G, "XMAS_TREE_SPRITES", bank)
  end
  return bank
end

local function free_sprites()
  local bank = rawget(_G, "XMAS_TREE_SPRITES")
  if type(bank) ~= "table" then return end
  if lv_snapshot_free_fn then
    for i = 1, #bank.handles do pcall_fn(lv_snapshot_free_fn, bank.handles[i]) end
    for i = 1, #bank.retired do pcall_fn(lv_snapshot_free_fn, bank.retired[i]) end
  end
  rawset(_G, "XMAS_TREE_SPRITES", nil)
end

local function make_sprite(bank, root, size, pixels)
  if not (KEYED_FMT and lv_canvas_px_fn and lv_snapshot_take_fn) then return nil end
  local ok, id = pcall_fn(lv_canvas_create_fn, root, size, size, KEYED_FMT)
  if not ok or not id or id <= 0 then return nil end
  if lv_obj_add_flag_fn and FLAG_HIDDEN then pcall_fn(lv_obj_add_flag_fn, id, FLAG_HIDDEN) end
  local handle
  pcall_fn(function()
    if lv_canvas_begin_fn then lv_canvas_begin_fn(id) end
    -- 本固件的 keyed canvas 以 RGB565 纯黑为透明色（见 CyberAquarium/src/build_espresso.py）
    lv_canvas_fill_fn(id, BG, 255)
    for i = 1, #pixels do
      local p = pixels[i]
      lv_canvas_px_fn(id, p[1], p[2], p[3])
    end
    if lv_canvas_end_fn then lv_canvas_end_fn(id) end
    handle = lv_snapshot_take_fn(id, ALPHA_FMT)
  end)
  if lv_obj_del_fn then pcall_fn(lv_obj_del_fn, id) end
  if handle and handle ~= 0 then
    bank.handles[#bank.handles + 1] = handle
    return { handle = handle }
  end
  return nil
end

-- FLAKE_SRC[size_index] = { variant_frames, ... }；variant_frames = 6 个翻转帧的 draw_img src
local FLAKE_SRC = {}
local function build_sprites(root)
  local bank = sprite_bank()
  if bank.key == SPRITE_KEY and bank.flakes then
    FLAKE_SRC = bank.flakes
    st.sprites_reused = true
    st.sprite_count = #bank.handles
    return
  end
  for i = 1, #bank.handles do bank.retired[#bank.retired + 1] = bank.handles[i] end
  bank.handles = {}
  local built = {}
  for si = 1, #FLAKE_SIZES do
    local size = FLAKE_SIZES[si]
    local variants = {}
    for style_index = 1, #FLAKE_STYLES do
      local frames = {}
      for f = 1, #FLAKE_FLIP do
        local src = make_sprite(bank, root, size, flake_pixels(size, FLAKE_STYLES[style_index], FLAKE_FLIP[f]))
        if not src then frames = nil break end
        frames[f] = src
      end
      if frames then variants[#variants + 1] = frames end
    end
    built[si] = variants
  end
  FLAKE_SRC = built
  bank.key = SPRITE_KEY
  bank.flakes = built
  st.sprite_count = #bank.handles
end

-- ---------------------------------------------------------------- snow
-- 大/中/小三档精灵（近大远小、近快远慢），只留少量 2px 远景雪点
local SNOW_PLAN = {
  { size_index = 1, count = 5, speed = 0.55, sway = 5 },
  { size_index = 2, count = 6, speed = 0.42, sway = 4 },
  { size_index = 3, count = 4, speed = 0.32, sway = 3 },
  { size_index = 0, count = 4, speed = 0.26, sway = 2 },
}
local SNX, SNY, SNV, SNPH, SNAMP, SNFR, SNHALF, SNC, SNTP, SNTD = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
-- 翻转序列：大部分时间正面朝前，偶尔翻成侧面再翻回来（帖子里多数雪花是正面的）
local FLIP_SEQ = { 1, 1, 1, 1, 1, 2, 3, 4, 5, 6, 5, 4, 3, 2, 1, 1 }
local FLIP_LEN = #FLIP_SEQ
local snow_n = 0
local SNOW_DOT_COLORS = { 0xDDEBFF, 0x9CC0FF, 0xFFFFFF }

local function reset_flake(i, anywhere)
  SNX[i] = math_random(4, SCREEN_W - 5)
  local half = SNHALF[i]
  if anywhere then
    SNY[i] = math_random(-half, SCREEN_H)
  else
    SNY[i] = -half * 2 - math_random(0, 30)
  end
  SNPH[i] = math_random(0, TAB - 1)
end

local function build_snow()
  snow_n = 0
  for p = 1, #SNOW_PLAN do
    local plan = SNOW_PLAN[p]
    local variants = plan.size_index > 0 and FLAKE_SRC[plan.size_index] or nil
    for _ = 1, plan.count do
      snow_n = snow_n + 1
      local i = snow_n
      if variants and #variants > 0 then
        SNFR[i] = variants[math_random(1, #variants)]
        SNHALF[i] = FLAKE_SIZES[plan.size_index] // 2
      else
        SNFR[i] = false
        SNHALF[i] = 1
      end
      SNV[i] = plan.speed * (0.8 + 0.4 * math_random())
      SNAMP[i] = plan.sway
      SNC[i] = pick(SNOW_DOT_COLORS)
      SNTP[i] = math_random(0, FLIP_LEN - 1)
      SNTD[i] = math_random(5, 11)
      reset_flake(i, true)
    end
  end
end

local function update_snow()
  for i = 1, snow_n do
    local y = SNY[i] + SNV[i]
    if y > SCREEN_H + SNHALF[i] * 2 then
      reset_flake(i, false)
    else
      SNY[i] = y
    end
  end
end

local function draw_snow()
  local cv = canvas
  local frame = st.frame
  local phase = (frame * 7) // 2
  local img = lv_canvas_img_fn
  for i = 1, snow_n do
    local half = SNHALF[i]
    local x = SNX[i] - half + (SINI[(SNPH[i] + phase) % TAB + 1] * SNAMP[i]) // 1024
    local y = math_floor(SNY[i]) - half
    local frames = SNFR[i]
    if frames and img then
      img(cv, x, y, frames[FLIP_SEQ[(SNTP[i] + frame // SNTD[i]) % FLIP_LEN + 1]])
    else
      rect(cv, x, y, 2, 2, SNC[i], 255)
    end
  end
end

-- ---------------------------------------------------------------- fireworks
local fireworks = {}
for slot = 1, FW_SLOTS do
  local fw = { active = false, phase = 0, t = 0, cx = 0, cy = 0, x0 = 0, y0 = 0,
    n = 0, dx = {}, dy = {}, ox = {}, oy = {}, fade = {},
    sn = 0, sdx = {}, sdy = {}, sfade = {}, ssz = {} }
  for i = 1, FW_MAX_LINES do
    fw.dx[i], fw.dy[i], fw.ox[i], fw.oy[i], fw.fade[i] = 0, 0, 0, 0, false
  end
  for i = 1, FW_SPARKS do fw.sdx[i], fw.sdy[i], fw.sfade[i], fw.ssz[i] = 0, 0, false, 2 end
  fireworks[slot] = fw
end

local function add_ray(fw, n, a, v, fade, gap)
  n = n + 1
  fw.dx[n], fw.dy[n], fw.fade[n] = COSF[a] * v, SINF[a] * v, fade
  -- 垂直于射线方向平移 gap 像素，得到平行线
  fw.ox[n] = math_floor(-SINF[a] * gap + 0.5)
  fw.oy[n] = math_floor(COSF[a] * gap + 0.5)
  return n
end

local function arm_burst(fw)
  local theme_fade = fade_table(pick(FW_THEME_PICK))
  local rays = FW_RAYS + math_random(-4, 4)
  local n = 0
  for i = 1, rays do
    local a = math_floor((i - 1 + math_random() * 0.7) * TAB / rays) % TAB + 1
    local v = FW_VMAX * (0.3 + 0.7 * math_random() ^ 0.8)
    local fade = theme_fade
    if math_random() < FW_ACCENT_P then fade = fade_table(FW_ACCENTS[math_random(1, #FW_ACCENTS)]) end
    n = add_ray(fw, n, a, v, fade, 0)
    if math_random() < FW_TWIN_P then
      n = add_ray(fw, n, a, v * 0.88, fade, FW_TWIN_GAP)
      if math_random() < FW_TRIPLE_P then
        n = add_ray(fw, n, a, v * 0.8, fade, -FW_TWIN_GAP)
      end
    end
  end
  fw.n = n
  fw.sn = FW_SPARKS
  for i = 1, FW_SPARKS do
    local k = math_random(1, TAB)
    local v = FW_VMAX * (0.08 + 0.42 * math_random())
    fw.sdx[i] = COSF[k] * v
    fw.sdy[i] = SINF[k] * v
    if i % 4 == 0 then
      fw.sfade[i], fw.ssz[i] = fade_table(WHITE), 3
    else
      fw.sfade[i], fw.ssz[i] = fade_table(FW_SPARK_COLORS[math_random(1, #FW_SPARK_COLORS)]), 2
    end
  end
end

local function launch_firework(side)
  local slot
  for i = 1, FW_SLOTS do
    if not fireworks[i].active then slot = fireworks[i] break end
  end
  if not slot then
    -- 槽位满了：顶掉最老的一发
    slot = fireworks[1]
    for i = 2, FW_SLOTS do
      local fw = fireworks[i]
      if fw.phase > slot.phase or (fw.phase == slot.phase and fw.t > slot.t) then slot = fw end
    end
  end
  if not side then
    side = st.fw_side
    st.fw_side = -st.fw_side
  end
  -- 帖子里烟花在树顶星的高度附近绽放，射线刚好够到树尖
  if side < 0 then
    slot.cx = math_random(54, 100)
    slot.cy = math_random(46, 58)
  else
    slot.cx = math_random(220, 266)
    slot.cy = math_random(54, 76)
  end
  slot.x0 = slot.cx + math_random(-8, 8)
  slot.y0 = SCREEN_H - 18
  slot.t = 0
  slot.phase = 1
  slot.active = true
  st.fw_launched = st.fw_launched + 1
  return slot
end
APP.launch_firework = launch_firework

local RISE_HEAD = 0xFFE8C0
local RISE_TRAIL = { 0xB08A60, 0x705840, 0x403020 }

local function update_fireworks()
  for s = 1, FW_SLOTS do
    local fw = fireworks[s]
    if fw.active then
      fw.t = fw.t + 1
      if fw.phase == 1 and fw.t >= FW_RISE_FRAMES then
        fw.phase = 2
        fw.t = 0
        arm_burst(fw)
      elseif fw.phase == 2 and fw.t > FW_LIFE then
        fw.active = false
        fw.phase = 0
      end
    end
  end
  -- 倒计时而不是比较帧号：帧计数是 32 位整数，回绕后比较会出错
  st.fw_wait = st.fw_wait - 1
  if st.fw_wait <= 0 then
    launch_firework()
    st.fw_wait = math_random(55, 95)
  end
end

local function rise_point(fw, u)
  if u < 0 then u = 0 end
  local e = 1 - (1 - u) * (1 - u)
  local x = fw.x0 + (fw.cx - fw.x0) * u
  local y = fw.y0 + (fw.cy - fw.y0) * e
  return math_floor(x), math_floor(y)
end

local function draw_fireworks()
  local cv, rect, line = canvas, rect, line
  local floor = math_floor
  for s = 1, FW_SLOTS do
    local fw = fireworks[s]
    if fw.active then
      local t = fw.t
      if fw.phase == 1 then
        local u = t / FW_RISE_FRAMES
        for j = #RISE_TRAIL, 1, -1 do
          local x, y = rise_point(fw, u - j * 0.05)
          rect(cv, x, y, 1, 1, RISE_TRAIL[j], 255)
        end
        local x, y = rise_point(fw, u)
        rect(cv, x, y, 2, 2, RISE_HEAD, 255)
      elseif t >= 1 then
        local cx, cy = fw.cx, fw.cy
        local sh, dh = FW_S[t + 1], FW_D[t + 1]
        local st_, dt_ = sh * FW_TAIL, dh * FW_TAIL_DROP
        local idx = t + 1
        local dxs, dys, oxs, oys, fades = fw.dx, fw.dy, fw.ox, fw.oy, fw.fade
        if t <= FW_LIFE * FW_LATE then
          for i = 1, fw.n do
            local dx, dy = dxs[i], dys[i]
            local bx, by = cx + oxs[i], cy + oys[i]
            line(cv, floor(bx + dx * st_), floor(by + dy * st_ + dt_),
              floor(bx + dx * sh), floor(by + dy * sh + dh), fades[i][idx], 255, 1)
          end
        else
          -- 尾段：射线头散成飘落的闪点
          for i = 1, fw.n do
            if math_random(1, 10) > 6 then
              rect(cv, floor(cx + oxs[i] + dxs[i] * sh), floor(cy + oys[i] + dys[i] * sh + dh),
                2, 2, fades[i][idx], 255)
            end
          end
        end
        local sdx, sdy, sfade, ssz = fw.sdx, fw.sdy, fw.sfade, fw.ssz
        local sdh = dh * 0.6
        for i = 1, fw.sn do
          if math_random(1, 8) > 3 then
            local sz = ssz[i]
            rect(cv, floor(cx + sdx[i] * sh), floor(cy + sdy[i] * sh + sdh), sz, sz, sfade[i][idx], 255)
          end
        end
      end
    end
  end
end

-- ---------------------------------------------------------------- clock
-- 独立函数作用域：主 chunk 的局部变量已接近 Lua 的 200 个上限
local CLOCK = (function()
  -- 左下角两行：上行时分（20 号字，时、分各以固定中心居中，冒号每秒亮 0.5 s），下行贴底边日期 DEC 13 SUN（12 号字），
  -- 青色字加 1px 暗青描边。每帧直接把字画进主 canvas（设备实测每次 draw_text ≈ 40us，全部 20 次 ≈ 0.8ms）。
  -- 不用离屏 canvas 贴图：固件 1.213 所有 { canvas_id = ... } 源共用一个图像缓存槽，
  -- 第二张起都会画成第一张 canvas 的像素；transform 拷贝又不认黑色透明键。
  local lv_canvas_text_fn = rawget(_G, "lv_canvas_draw_text")
  local ALIGN_CENTER = rawget(_G, "LV_TEXT_ALIGN_CENTER") or 1
  local ALIGN_LEFT = rawget(_G, "LV_TEXT_ALIGN_LEFT") or 0
  -- 固件 1.213 没有 os 库；time.get() 返回 (秒, 微秒)，秒变化时刷新文字，微秒决定冒号亮灭
  local time_mod0 = rawget(_G, "time")
  local time_get_fn = time_mod0 and time_mod0.get or nil

  local CLOCK_X = 5
  local TIME_FONT, DATE_FONT = 20, 12
  local CELL_W, COLON_W = 13, 6           -- 版面格宽：时 26、冒号 6、分 26
  local PAIR_BOX, COLON_BOX = 34, 12      -- draw_text 的 max_w 是折行宽度，盒子比版面格宽留足余量，中心不变
  local TIME_Y = SCREEN_H - 38
  local DATE_Y = SCREEN_H - 17
  local DATE_W = 90
  local TIME_COLOR, TIME_HALO = 0x4CF0E6, 0x0F4A47
  local DATE_COLOR, DATE_HALO = 0x38B8B0, 0x0B3836
  local BLINK_US = 500000
  local POLL_FRAMES = 15                  -- 没有 time.get 时每 15 帧读一次本地时间
  local NTP_SERVER = "ntp.aliyun.com"
  local NTP_RETRY_FRAMES = math_floor(30000 / TICK_MS)
  local MONTHS = { "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC" }
  local WEEKDAYS = { "SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT" }
  local HALO_DX = { 0, -1, 1, 0 }
  local HALO_DY = { -1, 0, 0, 1 }
  local HALO_N = #HALO_DX

  -- 绘制项：时、冒号、分、日期；内容变化时只改 text
  local function item(x, y, w, size, align, color, halo)
    return { x = x, y = y, w = w, size = size, align = align, color = color, halo = halo, text = "" }
  end
  local function centered(center, box)
    return item(center - box // 2, TIME_Y, box, TIME_FONT, ALIGN_CENTER, TIME_COLOR, TIME_HALO)
  end
  local ITEMS = {
    centered(CLOCK_X + CELL_W, PAIR_BOX),
    centered(CLOCK_X + 2 * CELL_W + COLON_W // 2, COLON_BOX),
    centered(CLOCK_X + 3 * CELL_W + COLON_W, PAIR_BOX),
    item(CLOCK_X, DATE_Y, DATE_W, DATE_FONT, ALIGN_LEFT, DATE_COLOR, DATE_HALO),
  }
  local COLON_ITEM, DATE_ITEM = 2, 4
  ITEMS[COLON_ITEM].text = ":"
  APP.clock_items = ITEMS

  local clock = {}
  local dsc = { color = 0, opa = 255, align = ALIGN_CENTER, font_size = TIME_FONT }

  st.clock_ok = false
  st.clock_valid = false
  st.clock_hhmm = nil
  st.clock_date = nil
  st.clock_colon = true

  local function load_timezone()
    local tz = "CST-8"
    local codec = rawget(_G, "sjson") or rawget(_G, "json")
    local file_mod = rawget(_G, "file")
    if file_mod and file_mod.getcontents and codec and codec.decode then
      local ok_read, raw = pcall_fn(file_mod.getcontents, "/sd/apps/settings.json")
      if ok_read and type(raw) == "string" and #raw > 0 then
        local ok, cfg = pcall_fn(codec.decode, raw)
        if ok and type(cfg) == "table" and type(cfg.timezone) == "string" and #cfg.timezone > 0 then
          tz = cfg.timezone
        end
      end
    end
    return tz
  end

  local function ensure_ntp()
    local time_mod = rawget(_G, "time")
    if not time_mod then return end
    if time_mod.ntpenabled then
      local ok, enabled = pcall_fn(time_mod.ntpenabled)
      if ok and enabled then return end
    end
    if time_mod.initntp then pcall_fn(time_mod.initntp, NTP_SERVER) end
  end

  local function local_time()
    local time_mod = rawget(_G, "time")
    if time_mod and time_mod.getlocal then
      local ok, t = pcall_fn(time_mod.getlocal)
      if ok and type(t) == "table" and (tonumber(t.year) or 0) >= 2024 then return t end
    end
    return nil
  end

  -- Zeller：wday 缺失时兜底，1 = SUN
  local function weekday_of(y, m, d)
    if m < 3 then y = y - 1; m = m + 12 end
    local k = y % 100
    local j = math_floor(y / 100)
    local h = (d + math_floor(13 * (m + 1) / 5) + k + math_floor(k / 4) + math_floor(j / 4) + 5 * j) % 7
    return ((h + 6) % 7) + 1
  end

  local function format_clock(t)
    local hour, minute = tonumber(t.hour) or 0, tonumber(t.min) or 0
    local year, mon, day = tonumber(t.year) or 2026, tonumber(t.mon) or 1, tonumber(t.day) or 1
    local wday = tonumber(t.wday)
    if not wday or wday < 1 or wday > 7 then wday = weekday_of(year, mon, day) end
    local digits = string.format("%02d%02d", hour % 24, minute % 60)
    local date = (MONTHS[mon] or "???") .. " " .. tostring(math_floor(day)) .. " " .. WEEKDAYS[wday]
    return digits, date
  end
  APP.format_clock = format_clock

  local function refresh()
    local t = local_time()
    local digits, date = "----", ""
    if t then
      digits, date = format_clock(t)
      clock.sec = tonumber(t.sec) or 0
    elseif st.frame - (clock.ntp_frame or -NTP_RETRY_FRAMES) >= NTP_RETRY_FRAMES then
      clock.ntp_frame = st.frame
      ensure_ntp()
    end
    st.clock_valid = t ~= nil
    if digits ~= st.clock_hhmm then
      ITEMS[1].text = digits:sub(1, 2)
      ITEMS[3].text = digits:sub(3, 4)
      st.clock_hhmm = digits
    end
    if date ~= st.clock_date then
      ITEMS[DATE_ITEM].text = date
      st.clock_date = date
    end
  end

  local function update()
    if not st.clock_ok then return end
    local epoch, usec
    if time_get_fn then
      local ok, s, u = pcall_fn(time_get_fn)
      if ok and type(s) == "number" then epoch, usec = s, tonumber(u) end
    end
    if epoch then
      if epoch ~= clock.epoch then
        clock.epoch = epoch
        refresh()
      end
    elseif st.clock_hhmm == nil or st.frame % POLL_FRAMES == 0 then
      refresh()
    end
    if not st.clock_valid then
      st.clock_colon = true
    elseif usec then
      st.clock_colon = usec < BLINK_US
    else
      st.clock_colon = (clock.sec or 0) % 2 == 0
    end
  end

  local function build()
    st.clock_ok = false
    clock = {}
    if not lv_canvas_text_fn then
      warn("clock unavailable: no lv_canvas_draw_text")
      return
    end
    local time_mod = rawget(_G, "time")
    if time_mod and time_mod.settimezone then pcall_fn(time_mod.settimezone, load_timezone()) end
    ensure_ntp()
    clock.ntp_frame = st.frame
    st.clock_hhmm = nil
    st.clock_date = nil
    st.clock_ok = true
    update()
  end

  -- 描边是上下左右各偏 1px 的四份暗青字；先画全部描边再画全部正文，描边不会压到旁边的笔画
  local function draw()
    local cv, txt, d = canvas, lv_canvas_text_fn, dsc
    local show_colon = st.clock_colon
    for k = 1, #ITEMS do
      local it = ITEMS[k]
      if it.text ~= "" and (show_colon or k ~= COLON_ITEM) then
        d.font_size, d.align, d.color = it.size, it.align, it.halo
        local x, y, w, text = it.x, it.y, it.w, it.text
        for i = 1, HALO_N do txt(cv, x + HALO_DX[i], y + HALO_DY[i], w, text, d) end
      end
    end
    for k = 1, #ITEMS do
      local it = ITEMS[k]
      if it.text ~= "" and (show_colon or k ~= COLON_ITEM) then
        d.font_size, d.align, d.color = it.size, it.align, it.color
        txt(cv, it.x, it.y, it.w, it.text, d)
      end
    end
  end

  return {
    build = build,
    update = update,
    draw = draw,
    reset = function() st.clock_ok = false clock = {} end,
  }
end)()

-- ---------------------------------------------------------------- render / tick
local function render()
  local cv = canvas
  local explicit = false
  if lv_canvas_begin_fn and lv_canvas_end_fn then
    explicit = pcall_fn(lv_canvas_begin_fn, cv) and true or false
  end
  lv_canvas_fill_fn(cv, BG, 255)
  draw_back_layers()
  draw_front_layers()
  draw_star()
  draw_glints()
  draw_snow()
  draw_fireworks()
  if st.clock_ok then
    -- 时钟出错只关掉时钟，树照常跑
    local ok, err = pcall_fn(CLOCK.draw)
    if not ok then
      st.clock_ok = false
      record_error("clock", err)
    end
  end
  if explicit then
    pcall_fn(lv_canvas_end_fn, cv)
  elseif lv_obj_invalidate_fn then
    pcall_fn(lv_obj_invalidate_fn, cv)
  end
end

local function step()
  st.frame = st.frame + 1
  st.rot = (st.rot + st.spin) % TAB
  st.ring_rot = (st.ring_rot - st.spin * 0.45) % TAB
  st.pulse = st.pulse + 1.6
  if st.pulse > GARLAND_N + 30 then st.pulse = -6 end
  twinkle_tree()
  update_glints()
  update_star()
  update_snow()
  update_fireworks()
  -- 时钟出错只关掉时钟，树照常跑
  local ok, err = pcall_fn(CLOCK.update)
  if not ok then
    st.clock_ok = false
    record_error("clock", err)
  end
end

local function maybe_stop_for_exit()
  local app_mod = rawget(_G, "app")
  if app_mod and app_mod.exiting then
    local ok, exiting = pcall_fn(app_mod.exiting)
    if ok and exiting then
      APP.stop("exit")
      return true
    end
  end
  return false
end

local tmr_mod_ref = rawget(_G, "tmr")
local tmr_now = tmr_mod_ref and tmr_mod_ref.now or nil

local function tick()
  if not APP.running or rawget(_G, "XMAS_TREE_APP") ~= APP then return end
  if maybe_stop_for_exit() then return end
  step()
  local t0 = tmr_now and tmr_now() or 0
  render()
  if tmr_now then
    local dt = tmr_now() - t0
    st.draw_us = st.draw_us + (dt - st.draw_us) * 0.05
    if dt > st.draw_us_max then st.draw_us_max = dt end
  end
  if st.frame % 64 == 0 then
    pcall_fn(collectgarbage, "step")
  end
end
APP.tick = tick

-- ---------------------------------------------------------------- input
local function bind_input()
  local key_mod = rawget(_G, "key")
  if not (key_mod and key_mod.on) then return end
  APP.bound_keys = {}
  local function bind(code, fn)
    if not code then return end
    APP.bound_keys[#APP.bound_keys + 1] = code
    key_mod.on(code, function(evt)
      if rawget(_G, "XMAS_TREE_APP") ~= APP or not APP.running then return end
      if evt == key_mod.SHORT then fn() end
    end)
  end
  bind(key_mod.UP, function() launch_firework(-1) end)
  bind(key_mod.DOWN, function() launch_firework(1) end)
  bind(key_mod.LEFT, function()
    st.spin = st.spin - SPIN_STEP
    if st.spin < -SPIN_MAX then st.spin = -SPIN_MAX end
  end)
  bind(key_mod.RIGHT, function()
    st.spin = st.spin + SPIN_STEP
    if st.spin > SPIN_MAX then st.spin = SPIN_MAX end
  end)
end

-- ---------------------------------------------------------------- ui
local function init_ui()
  if not (lv_scr_act_fn and lv_canvas_create_fn and lv_canvas_fill_fn) then
    warn("lvgl canvas unavailable")
    return false
  end
  local root = lv_scr_act_fn()
  if lv_obj_clean_fn then pcall_fn(lv_obj_clean_fn, root) end
  APP.root = root
  if CANVAS_FMT then
    canvas = lv_canvas_create_fn(root, SCREEN_W, SCREEN_H, CANVAS_FMT)
  else
    canvas = lv_canvas_create_fn(root, SCREEN_W, SCREEN_H)
  end
  if not canvas or canvas == 0 then
    warn("canvas create failed")
    return false
  end
  APP.canvas = canvas
  if lv_obj_set_pos_fn then pcall_fn(lv_obj_set_pos_fn, canvas, 0, 0) end
  if not detect_draw_modes() then
    warn("canvas draw functions unavailable")
    return false
  end
  return true
end

-- ---------------------------------------------------------------- lifecycle
function APP.stop(reason)
  if not APP.running then return end
  APP.running = false
  for _, timer in pairs(APP.timers) do
    pcall_fn(function() timer:stop() end)
    pcall_fn(function() timer:unregister() end)
  end
  APP.timers = {}
  local key_mod = rawget(_G, "key")
  if key_mod and key_mod.off and APP.bound_keys then
    for i = 1, #APP.bound_keys do
      pcall_fn(key_mod.off, APP.bound_keys[i])
    end
  end
  APP.bound_keys = nil
  if lv_scr_act_fn and lv_obj_clean_fn then
    pcall_fn(lv_obj_clean_fn, lv_scr_act_fn())
  end
  canvas = nil
  APP.canvas = nil
  CLOCK.reset()
  -- 热重载时精灵留给新实例复用；其它停止原因（退出、出错、测试）才释放
  if reason ~= "reload" then free_sprites() end
  if rawget(_G, "XMAS_TREE_APP") == APP then
    _G.XMAS_TREE_APP = nil
  end
  warn("stop", tostring(reason or ""))
end

APP.shutdown = APP.stop

local function start_tick_timer()
  local tmr_mod = rawget(_G, "tmr")
  if not (tmr_mod and tmr_mod.create and tmr_mod.ALARM_AUTO) then
    warn("timer unavailable")
    return false
  end
  local ok_create, timer = pcall_fn(tmr_mod.create)
  if not ok_create or not timer then
    warn("timer create failed", tostring(timer or ""))
    return false
  end
  APP.timers.tick = timer
  local ok_alarm, started_or_err = pcall_fn(function()
    return timer:alarm(TICK_MS, tmr_mod.ALARM_AUTO, function()
      if rawget(_G, "XMAS_TREE_APP") ~= APP then return end
      local ok, tick_err = pcall_fn(tick)
      if not ok then
        record_error("tick", tick_err)
        APP.stop("tick-error")
      end
    end)
  end)
  if not ok_alarm or started_or_err ~= true then
    warn("timer alarm failed", tostring(started_or_err or ""))
    pcall_fn(function() timer:stop() end)
    pcall_fn(function() timer:unregister() end)
    APP.timers.tick = nil
    return false
  end
  return true
end

local function seed_random()
  local seed = tmr_now and tmr_now() or os.time()
  pcall_fn(math.randomseed, seed)
end

local function start_app()
  rawset(_G, "XMAS_TREE_LAST_ERROR", nil)
  local ok, err = pcall_fn(function()
    seed_random()
    if not init_ui() then error("ui-init-failed") end
    build_sprites(APP.root)
    CLOCK.build(APP.root)
    build_tree()
    build_garland()
    build_ring()
    build_snow()
    bind_input()
    render()
    if not start_tick_timer() then error("timer-init-failed") end
  end)
  if not ok then
    record_error("start", err)
    APP.start_error = tostring(err)
    APP.stop("start-error")
  end
end

start_app()
