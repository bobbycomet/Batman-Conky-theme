--[[
    A R K H A M O S   H U D   —   batcomputer.lua
    ---------------------------------------------------------------
    Batman-themed sibling of the sci-fi/Iron Man HUD. Shares the same
    underlying engineering (severity thresholds, cache file readers,
    network interface detection, moon-phase math, history graphs) —
    what's different here is entirely the visual language:

      - A Cairo-drawn bat-signal hologram is the centerpiece instead
        of a reactor dial, and its color/flicker reflects the SAME
        alert-severity system the vitals use — calm blue when
        nominal, amber flicker under warning, red strobe under
        critical. One readout, reused logic, new meaning.
      - Vitals are console-style label:value blocks with horizontal
        bars (CPU USAGE / TEMP / CORES, RAM USAGE / TOTAL / FREE,
        etc.) rather than Iron Man's circular rings — matching the
        Batcomputer reference look rather than reusing the same shape
        language.
      - A real calendar (computed from the actual date, not a static
        image) and a Gotham-flavored decorative "case file" panel and
        hex data-stream panel add Batman-specific atmosphere. Those
        two are explicitly cosmetic — clearly not real data — while
        everything else on screen (vitals, threat level, alerts,
        network, weather, moon phase) is genuinely live.
--]]

require 'cairo'
-- Newer Conky builds ship the X11 surface functions in a separate module;
-- older builds have them in 'cairo' already, so the require may fail there.
pcall(require, 'cairo_xlib')

math.randomseed(os.time())

-- =====================================================================
--  CONFIG
-- =====================================================================
local CFG = {
    NET_IFACE = 'auto',
    NET_IFACE_CANDIDATES = { 'eth0', 'wlan0', 'wlp2s0', 'wlp3s0', 'enp2s0', 'enp3s0', 'ens33' },

    STATS_EVERY = 10,

    HAS_BATTERY = false,
    BATTERY_DEVICE = 'BAT0',

    WEATHER_CACHE = os.getenv('HOME') .. '/.cache/conky-batman/weather.cache',
    SENSORS_CACHE = os.getenv('HOME') .. '/.cache/conky-batman/sensors.cache',

    MOON_SOUTHERN_HEMISPHERE = false,

    -- Real reference art, not hand-drawn approximations: bat.png has a
    -- genuine alpha channel, so it gets recolored (blue/amber/red) to
    -- match the threat level via an ATOP tint. joker.png has no alpha
    -- (opaque background) and is already exactly the right hologram
    -- look, so it's shown as-is, no tinting needed.
    BAT_IMAGE_PATH = os.getenv('HOME') .. '/.config/conky/Batman/assets/bat.png',
    ASSETS_DIR = os.getenv('HOME') .. '/.config/conky/Batman/assets/',

    -- How long each case file stays on screen before flipping to the
    -- next one, in seconds. "Every few minutes" = 180.
    CASE_ROTATE_SECONDS = 20,
    -- How long the flip-open transition itself takes, in seconds.
    CASE_FLIP_SECONDS = 0.6,

    THRESH = {
        cpu_usage  = { warn = 80, crit = 95 },
        cpu_temp   = { warn = 75, crit = 90 },
        gpu_usage  = { warn = 85, crit = 97 },
        gpu_temp   = { warn = 80, crit = 90 },
        mem_usage  = { warn = 85, crit = 95 },
        disk_usage = { warn = 85, crit = 95 },
        disk_temp  = { warn = 50, crit = 60 },
    },

    -- Batcomputer palette: icy blue for real/live data, amber/red for
    -- the shared warn/critical language, green reserved ONLY for the
    -- two purely decorative "intercepted feed" panels so it's always
    -- visually obvious which parts of the screen are real telemetry
    -- and which are atmosphere.
    COL_PRIMARY     = '#3fd6ff',
    COL_PRIMARY_DIM = '#1a6b85',
    COL_BG_BAR      = '#0a2a35',
    COL_ACCENT      = '#ffcf5c',
    COL_WARN        = '#ff3b3b',
    COL_TEXT_DIM    = '#4fb8d6',
    COL_INTERCEPT   = '#39ff6a',
    COL_INTERCEPT_DIM = '#1c7a38',
    COL_MOON_DARK   = '#081a20',

    FONT_MAIN    = 'Share Tech Mono',
    FONT_DISPLAY = 'Orbitron',

    -- 'auto' follows the system locale (LC_ALL, LC_MESSAGES, LANG);
    -- or force one of the languages in STRINGS below, e.g. 'en'.
    LANGUAGE = 'auto',
}

-- =====================================================================
--  LANGUAGES
--  Every on-screen string goes through T('English text'). To add a
--  language, add a table here: `text` maps the English string to its
--  translation (anything missing stays in English), the other fields
--  are optional. Font overrides are there because Share Tech Mono and
--  Orbitron have no glyphs outside Latin.
-- =====================================================================
local STRINGS = {
    en = {
        weekdays = { 'S', 'M', 'T', 'W', 'T', 'F', 'S' },
        week_start = 1,   -- 1 = Sunday, 2 = Monday
    },

    ru = {
        font_main = 'PT Mono',
        font_display = 'Tektur',
        months = { 'Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь',
                   'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь' },
        weekdays = { 'Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс' },
        week_start = 2,
        units = { ['km/h'] = 'км/ч', ['mph'] = 'миль/ч', ['m/s'] = 'м/с' },
        text = {
            -- header
            ['BATCOMPUTER INTERFACE  v1.0'] = 'ИНТЕРФЕЙС БЭТКОМПЬЮТЕРА  v1.0',
            -- vitals
            ['CPU'] = 'ЦП',
            ['GPU'] = 'ГП',
            ['MEMORY'] = 'ПАМЯТЬ',
            ['DISK'] = 'ДИСК',
            ['USAGE: %s'] = 'ЗАГРУЗКА: %s',
            ['TEMP: %d\194\176C'] = 'ТЕМПЕРАТУРА: %d\194\176C',
            ['CLOCK: %d MHz'] = 'ЧАСТОТА: %d МГц',
            ['CORES: %d'] = 'ЯДРА: %d',
            ['VRAM: %.1f / %.1f GB'] = 'ВИДЕОПАМЯТЬ: %.1f / %.1f ГБ',
            ['GPU NOT DETECTED'] = 'ГП НЕ ОБНАРУЖЕН',
            ['TOTAL: %s'] = 'ВСЕГО: %s',
            ['FREE: %s'] = 'СВОБОДНО: %s',
            ['USED: %s / %s'] = 'ЗАНЯТО: %s / %s',
            -- alerts and threat level
            ['%s — LOAD CRITICAL'] = '%s — КРИТИЧЕСКАЯ НАГРУЗКА',
            ['%s — LOAD WARNING'] = '%s — ВЫСОКАЯ НАГРУЗКА',
            ['%s — THERMAL CRITICAL'] = '%s — КРИТИЧЕСКИЙ ПЕРЕГРЕВ',
            ['%s — THERMAL WARNING'] = '%s — ВЫСОКАЯ ТЕМПЕРАТУРА',
            ['THREAT LEVEL'] = 'УРОВЕНЬ УГРОЗЫ',
            ['THREAT LEVEL: %s'] = 'УРОВЕНЬ УГРОЗЫ: %s',
            ['NOMINAL'] = 'НИЗКИЙ',
            ['ELEVATED'] = 'ПОВЫШЕННЫЙ',
            ['MAXIMUM'] = 'МАКСИМАЛЬНЫЙ',
            ['!! GOTHAM ALERT: SYSTEMS CRITICAL !!'] = '!! ТРЕВОГА В ГОТЭМЕ: СИСТЕМЫ НА ПРЕДЕЛЕ !!',
            ['! ADVISORY: ELEVATED LOAD !'] = '! ВНИМАНИЕ: ПОВЫШЕННАЯ НАГРУЗКА !',
            -- diagnostics
            ['DIAGNOSTICS'] = 'ДИАГНОСТИКА',
            ['HOST: %s'] = 'ХОСТ: %s',
            ['KERNEL: %s'] = 'ЯДРО: %s',
            ['UPTIME: %s'] = 'ВРЕМЯ РАБОТЫ: %s',
            ['PROCESSES: %s'] = 'ПРОЦЕССЫ: %s',
            ['NET: %.0f / %.0f KB (D/U)'] = 'СЕТЬ: %.0f / %.0f КБ (ВХ/ИСХ)',
            -- moon
            ['New Moon'] = 'Новолуние',
            ['Waxing Crescent'] = 'Растущий серп',
            ['First Quarter'] = 'Первая четверть',
            ['Waxing Gibbous'] = 'Растущая луна',
            ['Full Moon'] = 'Полнолуние',
            ['Waning Gibbous'] = 'Убывающая луна',
            ['Last Quarter'] = 'Последняя четверть',
            ['Waning Crescent'] = 'Убывающий серп',
            ['%d%% ILLUMINATED'] = 'ОСВЕЩЕНО %d%%',
            -- weather
            ['HUM %s'] = 'ВЛАЖН. %s',
            ['WIND %s'] = 'ВЕТЕР %s',
            ['FEELS %s'] = 'ОЩУЩ. %s',
            ['WEATHER LINK DOWN'] = 'НЕТ СВЯЗИ С МЕТЕОСЛУЖБОЙ',
            -- Gotham Watch
            ['GOTHAM WATCH'] = 'ДОЗОР ГОТЭМА',
            ['GCPD HEADQUARTERS'] = 'УПРАВЛЕНИЕ ПОЛИЦИИ ГОТЭМА',
            ['WAYNE TOWER'] = 'БАШНЯ УЭЙНА',
            ['ACE CHEMICALS'] = '«ЭЙС КЕМИКАЛС»',
            ['ARKHAM ASYLUM'] = 'ЛЕЧЕБНИЦА АРКХЭМ',
            ['BLACKGATE PRISON'] = 'ТЮРЬМА «БЛЭКГЕЙТ»',
            ['GOTHAM CITY BANK'] = 'БАНК ГОТЭМ-СИТИ',
            ['MONITORING'] = 'НАБЛЮДЕНИЕ',
            ['SECURE'] = 'БЕЗОПАСНО',
            ['NO ACTIVITY'] = 'БЕЗ АКТИВНОСТИ',
            -- case files
            ['CASE FILE #%s'] = 'ДОСЬЕ №%s',
            ['JOKER'] = 'ДЖОКЕР',
            ['RIDDLER'] = 'ЗАГАДОЧНИК',
            ['BANE'] = 'БЭЙН',
            ['CATWOMAN'] = 'ЖЕНЩИНА-КОШКА',
            ['HARLEY QUINN'] = 'ХАРЛИ КВИНН',
            ['MR. FREEZE'] = 'МИСТЕР ФРИЗ',
            ['PENGUIN'] = 'ПИНГВИН',
            ['POISON IVY'] = 'ЯДОВИТЫЙ ПЛЮЩ',
            ['Threat: %s'] = 'Угроза: %s',
            ['LOW'] = 'НИЗКАЯ',
            ['MODERATE'] = 'СРЕДНЯЯ',
            ['HIGH'] = 'ВЫСОКАЯ',
            ['EXTREME'] = 'КРАЙНЯЯ',
            ['Status: %s'] = 'Статус: %s',
            ['At Large'] = 'На свободе',
            ['Active'] = 'Активен',
            ['Unknown'] = 'Неизвестно',
            ['Unpredictable'] = 'Непредсказуема',
            ['Last Known: %s'] = 'Последнее место: %s',
            ['GOTHAM UNIVERSITY'] = 'ГОТЭМСКИЙ УНИВЕРСИТЕТ',
            ['GOTHAM JEWEL EXCHANGE'] = 'ЮВЕЛИРНАЯ БИРЖА ГОТЭМА',
            ['GOTHAM CITY POWER GRID'] = 'ЭНЕРГОСЕТЬ ГОТЭМ-СИТИ',
            ['ICEBERG LOUNGE'] = '«АЙСБЕРГ ЛАУНЖ»',
            ['WAYNE BOTANICAL LABS'] = 'БОТАНИЧЕСКИЕ ЛАБОРАТОРИИ УЭЙНА',
            -- graphs
            ['NETWORK THROUGHPUT  (cyan=down amber=up)'] = 'СЕТЕВОЙ ТРАФИК  (голубой=приём янтарный=передача)',
            ['THERMAL TREND  (cyan=CPU amber=GPU)'] = 'ТЕМПЕРАТУРА  (голубой=ЦП янтарный=ГП)',
            -- errors
            ['bat.png not found — check BAT_IMAGE_PATH'] = 'bat.png не найден — проверьте BAT_IMAGE_PATH',
            ['IMAGE NOT FOUND'] = 'ИЗОБРАЖЕНИЕ НЕ НАЙДЕНО',
            ['CASE FILE ERROR: %s'] = 'ОШИБКА ДОСЬЕ: %s',
        },
    },
}

local function detect_language()
    if CFG.LANGUAGE ~= 'auto' then return CFG.LANGUAGE end
    -- POSIX precedence: the first of these that is set decides
    for _, var in ipairs({ 'LC_ALL', 'LC_MESSAGES', 'LANG' }) do
        local v = os.getenv(var)
        if v and v ~= '' then
            return (v:match('^(%a+)') or ''):lower()
        end
    end
    return 'en'
end

local LANG = STRINGS[detect_language()] or STRINGS.en
for k, v in pairs(STRINGS.en) do
    if LANG[k] == nil then LANG[k] = v end
end
CFG.FONT_MAIN = LANG.font_main or CFG.FONT_MAIN
CFG.FONT_DISPLAY = LANG.font_display or CFG.FONT_DISPLAY

local function T(s)
    return (LANG.text and LANG.text[s]) or s
end

-- =====================================================================
--  CASE DATABASE  — purely decorative, rotates through automatically.
--  last_known is optional (Bane's file deliberately omits one, same as
--  the reference case file text).
-- =====================================================================
local CASE_FILES = {
    { id = '001', name = 'JOKER',        image = 'joker.png',     threat = 'HIGH',     status = 'At Large',      last_known = 'ACE CHEMICALS' },
    { id = '002', name = 'RIDDLER',      image = 'riddler.png',   threat = 'MODERATE', status = 'Active',       last_known = 'GOTHAM UNIVERSITY' },
    { id = '003', name = 'BANE',         image = 'bane.png',      threat = 'EXTREME',  status = 'Unknown' },
    { id = '004', name = 'CATWOMAN',     image = 'catwoman.png',  threat = 'LOW',      status = 'At Large',      last_known = 'GOTHAM JEWEL EXCHANGE' },
    { id = '005', name = 'HARLEY QUINN', image = 'harley.png',    threat = 'HIGH',     status = 'Unpredictable', last_known = 'ARKHAM ASYLUM' },
    { id = '006', name = 'MR. FREEZE',   image = 'mrfreeze.png',  threat = 'EXTREME',  status = 'Unknown',       last_known = 'GOTHAM CITY POWER GRID' },
    { id = '007', name = 'PENGUIN',      image = 'mrpenguin.png', threat = 'MODERATE', status = 'At Large',      last_known = 'ICEBERG LOUNGE' },
    { id = '008', name = 'POISON IVY',   image = 'poisonivy.png', threat = 'HIGH',     status = 'At Large',      last_known = 'WAYNE BOTANICAL LABS' },
}

-- =====================================================================
--  PERSISTENT STATE
-- =====================================================================
local state = {
    frame = 0,
    last_clock = os.clock(),
    angle_slow = 0, angle_fast = 0, pulse = 0,
    flicker_until = 0,   -- frame number the current hologram flicker ends at

    cpu = 0, mem = 0, disk = 0,
    mem_str = '', memmax_str = '', memfree_str = '',
    disk_used_str = '', disk_size_str = '', cpu_freq = 0, cpu_cores = 0,
    uptime = '', hostname = '', kernel = '', processes = '0', battery = nil,
    net_iface_resolved = nil,
    down_kbps = 0, up_kbps = 0,
    down_hist = {}, up_hist = {}, cputemp_hist = {}, gputemp_hist = {},
    HIST_LEN = 48,

    weather = { status = 'fail' },
    sensors = { gpu_status = 'none' },

    case_idx = 1,       -- current index into CASE_FILES
    case_timer = 0,     -- seconds since this case file came on screen (drives the flip-in animation)
}

for i = 1, state.HIST_LEN do
    state.down_hist[i] = 0
    state.up_hist[i] = 0
    state.cputemp_hist[i] = 0
    state.gputemp_hist[i] = 0
end

-- Conky has no ${cpu_count} variable, and core count never changes
-- during a session anyway, so read it once from /proc/cpuinfo here
-- rather than polling for something that can't change.
local function detect_cpu_cores()
    local f = io.open('/proc/cpuinfo', 'r')
    if not f then return 0 end
    local count = 0
    for line in f:lines() do
        if line:match('^processor%s*:') then count = count + 1 end
    end
    f:close()
    return count
end
state.cpu_cores = detect_cpu_cores()

-- =====================================================================
--  UTILITIES (same as the Iron Man theme — verified logic, reused)
-- =====================================================================
local function hex2rgb(hex)
    hex = hex:gsub('#', '')
    return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

local function set_rgba(cr, hex, a)
    local r, g, b = hex2rgb(hex)
    cairo_set_source_rgba(cr, r, g, b, a or 1)
end

local function safe_parse(expr, default)
    local ok, result = pcall(function() return conky_parse(expr) end)
    if ok and result and result ~= '' then return result end
    return default
end

local function safe_number(expr, default)
    local v = tonumber(safe_parse(expr, nil))
    if v == nil then return default end
    return v
end

local function text_width(cr, str)
    local ext = cairo_text_extents_t:create()
    cairo_text_extents(cr, str, ext)
    return ext.width, ext.height
end

local function fint(v)
    if v == nil then return nil end
    return math.floor(v + 0.5)
end

local function draw_text(cr, x, y, str, size, hex, alpha, align, face, weight)
    cairo_select_font_face(cr, face or CFG.FONT_MAIN, CAIRO_FONT_SLANT_NORMAL, weight or CAIRO_FONT_WEIGHT_NORMAL)
    cairo_set_font_size(cr, size)
    set_rgba(cr, hex, alpha)
    local dx = 0
    if align and align ~= 'left' then
        local w = text_width(cr, str)
        dx = (align == 'center') and -w / 2 or -w
    end
    cairo_move_to(cr, x + dx, y)
    cairo_show_text(cr, str)
end

local function severity(value, thresh)
    if value == nil or thresh == nil then return 'unknown' end
    if value >= thresh.crit then return 'crit' end
    if value >= thresh.warn then return 'warn' end
    return 'ok'
end

local function sev_color(sev)
    if sev == 'crit' then return CFG.COL_WARN end
    if sev == 'warn' then return CFG.COL_ACCENT end
    if sev == 'unknown' then return CFG.COL_TEXT_DIM end
    return CFG.COL_PRIMARY
end

-- =====================================================================
--  SHAPES
-- =====================================================================
local function ring_arc(cr, cx, cy, r, thickness, start_deg, end_deg, hex, alpha)
    local a0, a1 = math.rad(start_deg - 90), math.rad(end_deg - 90)
    cairo_new_path(cr)
    cairo_arc(cr, cx, cy, r, a0, a1)
    cairo_set_line_width(cr, thickness)
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)
    set_rgba(cr, hex, alpha)
    cairo_stroke(cr)
end

-- Batcomputer panel corner: an L-bracket with a small diamond accent —
-- deliberately fussier than the Iron Man theme's plain L, so the two
-- themes read as different hardware even using the same bracket idea.
local function corner_bracket(cr, x, y, w, h, corner, hex, alpha)
    local len = math.min(w, h) * 0.22
    set_rgba(cr, hex, alpha)
    cairo_set_line_width(cr, 2)
    local dx, dy, dl = 0, 0, 4
    cairo_new_path(cr)
    if corner == 'tl' then
        cairo_move_to(cr, x, y + len); cairo_line_to(cr, x, y); cairo_line_to(cr, x + len, y)
        dx, dy = x + dl + 2, y + dl + 2
    elseif corner == 'tr' then
        cairo_move_to(cr, x + w - len, y); cairo_line_to(cr, x + w, y); cairo_line_to(cr, x + w, y + len)
        dx, dy = x + w - dl - 2, y + dl + 2
    elseif corner == 'bl' then
        cairo_move_to(cr, x, y + h - len); cairo_line_to(cr, x, y + h); cairo_line_to(cr, x + len, y + h)
        dx, dy = x + dl + 2, y + h - dl - 2
    else
        cairo_move_to(cr, x + w - len, y + h); cairo_line_to(cr, x + w, y + h); cairo_line_to(cr, x + w, y + h - len)
        dx, dy = x + w - dl - 2, y + h - dl - 2
    end
    cairo_stroke(cr)
    -- small diamond accent
    cairo_new_path(cr)
    cairo_move_to(cr, dx - dl, dy); cairo_line_to(cr, dx, dy - dl)
    cairo_line_to(cr, dx + dl, dy); cairo_line_to(cr, dx, dy + dl)
    cairo_close_path(cr)
    set_rgba(cr, hex, alpha * 0.8)
    cairo_stroke(cr)
end

local function bracket_box(cr, x, y, w, h, hex, alpha)
    corner_bracket(cr, x, y, w, h, 'tl', hex, alpha)
    corner_bracket(cr, x, y, w, h, 'tr', hex, alpha)
    corner_bracket(cr, x, y, w, h, 'bl', hex, alpha)
    corner_bracket(cr, x, y, w, h, 'br', hex, alpha)
    -- faint full outline ties the corners together (Batcomputer panels
    -- read as solid console windows, not just floating corner marks)
    set_rgba(cr, hex, alpha * 0.25)
    cairo_set_line_width(cr, 1)
    cairo_rectangle(cr, x, y, w, h)
    cairo_stroke(cr)
end

local function segmented_bar(cr, x, y, w, h, val, hex, n_segments)
    n_segments = n_segments or 20
    local gap = 2
    local seg_w = (w - gap * (n_segments - 1)) / n_segments
    local lit = math.floor((val / 100) * n_segments + 0.5)
    for i = 0, n_segments - 1 do
        local sx = x + i * (seg_w + gap)
        set_rgba(cr, i < lit and hex or CFG.COL_BG_BAR, i < lit and 0.9 or 0.8)
        cairo_rectangle(cr, sx, y, seg_w, h)
        cairo_fill(cr)
    end
end

local function history_graph(cr, x, y, w, h, hist_a, hist_b, hex_a, hex_b, max_val)
    set_rgba(cr, CFG.COL_PRIMARY_DIM, 0.4)
    cairo_set_line_width(cr, 1)
    cairo_rectangle(cr, x, y, w, h)
    cairo_stroke(cr)
    for gy = 1, 3 do
        cairo_new_path(cr)
        cairo_move_to(cr, x, y + h * gy / 4)
        cairo_line_to(cr, x + w, y + h * gy / 4)
        set_rgba(cr, CFG.COL_PRIMARY_DIM, 0.15)
        cairo_stroke(cr)
    end
    local function plot(hist, hex)
        local n = #hist
        set_rgba(cr, hex, 0.9)
        cairo_set_line_width(cr, 1.6)
        cairo_new_path(cr)
        for i = 1, n do
            local v = math.min(hist[i], max_val) / max_val
            local px = x + (i - 1) / (n - 1) * w
            local py = y + h - v * h
            if i == 1 then cairo_move_to(cr, px, py) else cairo_line_to(cr, px, py) end
        end
        cairo_stroke(cr)
    end
    plot(hist_a, hex_a)
    plot(hist_b, hex_b)
end

-- =====================================================================
--  IMAGE LOADING — cached (loaded once per path, not once per frame;
--  cairo_image_surface_create_from_png is a disk read + PNG decode,
--  far too expensive to redo 50x/sec).
-- =====================================================================
local IMAGE_CACHE = {}

local function load_image_cached(path)
    if IMAGE_CACHE[path] ~= nil then
        return IMAGE_CACHE[path] or nil   -- cached `false` means "known missing"
    end
    local ok, img = pcall(cairo_image_surface_create_from_png, path)
    if ok and img and cairo_surface_status(img) == CAIRO_STATUS_SUCCESS then
        IMAGE_CACHE[path] = img
        return img
    end
    IMAGE_CACHE[path] = false
    return nil
end

-- =====================================================================
--  BAT-SIGNAL  — the actual reference image (bat.png), recolored to
--  match the threat level. bat.png has a real alpha channel, so an
--  ATOP-composited solid fill recolors exactly the bat silhouette
--  without touching the transparent surrounding pixels — rendered
--  into an offscreen group first so the whole tinted result can be
--  composited with one alpha value (avoids double-blending artifacts
--  from painting semi-transparently twice directly onto the canvas).
-- =====================================================================
local function paint_tinted_image(cr, img, cx, cy, draw_w, draw_h, tint_hex, alpha)
    local iw, ih = cairo_image_surface_get_width(img), cairo_image_surface_get_height(img)
    if iw <= 0 or ih <= 0 then return end
    cairo_save(cr)
    cairo_translate(cr, cx - draw_w / 2, cy - draw_h / 2)
    cairo_scale(cr, draw_w / iw, draw_h / ih)
    cairo_push_group(cr)
    cairo_set_source_surface(cr, img, 0, 0)
    cairo_paint(cr)
    cairo_set_operator(cr, CAIRO_OPERATOR_ATOP)
    set_rgba(cr, tint_hex, 1)
    cairo_paint(cr)
    cairo_set_operator(cr, CAIRO_OPERATOR_OVER)
    cairo_pop_group_to_source(cr)
    cairo_paint_with_alpha(cr, alpha)
    cairo_restore(cr)
end

-- Layered oversized copies at falling alpha fake a soft glow (Cairo
-- has no native blur), then the sharp tinted image on top — the
-- "hologram" look. target_w is the desired on-screen width; height
-- follows the source image's own aspect ratio.
local function draw_bat_hologram(cr, cx, cy, target_w, tint_hex, alpha, glow)
    local img = load_image_cached(CFG.BAT_IMAGE_PATH)
    if not img then
        draw_text(cr, cx, cy, T('bat.png not found — check BAT_IMAGE_PATH'), 12, CFG.COL_WARN, 0.8, 'center')
        return
    end
    local iw, ih = cairo_image_surface_get_width(img), cairo_image_surface_get_height(img)
    local draw_h = target_w * (ih / iw)
    if glow then
        for i = 5, 1, -1 do
            local f = 1 + i * 0.05
            paint_tinted_image(cr, img, cx, cy, target_w * f, draw_h * f, tint_hex, alpha * 0.06)
        end
    end
    paint_tinted_image(cr, img, cx, cy, target_w, draw_h, tint_hex, alpha)
end

-- =====================================================================
--  IMAGE PANEL — fits a cached image into a box, no tinting (used for
--  joker.png, which is already the right hologram-blue look as-is).
-- =====================================================================
local function draw_image_panel(cr, x, y, w, h, image_path)
    local img = load_image_cached(image_path)
    if not img then
        draw_text(cr, x + w / 2, y + h / 2 - 6, T('IMAGE NOT FOUND'), 11, CFG.COL_WARN, 0.8, 'center')
        draw_text(cr, x + w / 2, y + h / 2 + 12, image_path, 8, CFG.COL_TEXT_DIM, 0.6, 'center')
        return
    end
    local iw, ih = cairo_image_surface_get_width(img), cairo_image_surface_get_height(img)
    if iw <= 0 or ih <= 0 then return end
    local scale = math.min(w / iw, h / ih)
    cairo_save(cr)
    cairo_translate(cr, x + (w - iw * scale) / 2, y + (h - ih * scale) / 2)
    cairo_scale(cr, scale, scale)
    cairo_set_source_surface(cr, img, 0, 0)
    cairo_paint(cr)
    cairo_restore(cr)
end

-- Same fit-to-box logic, but with an extra horizontal squash factor
-- (0 = collapsed to a line, 1 = full width) so the Case Database can
-- animate a "flipping through files" transition — squash to 0 the
-- instant a new file comes up, then ease back out to 1.
local function draw_image_panel_flip(cr, x, y, w, h, image_path, flip)
    local img = load_image_cached(image_path)
    if not img then
        -- Previously this just silently drew nothing, which is exactly
        -- how a filename mismatch looks like "the rotation is stuck" —
        -- the box, label, and text all keep updating fine, but the one
        -- thing you're actually looking at (the picture) never
        -- changes, because it was never there to begin with on any of
        -- the affected entries. Now it says so directly.
        draw_text(cr, x + w / 2, y + h / 2 - 6, T('IMAGE NOT FOUND'), 12, CFG.COL_WARN, 0.85, 'center', CFG.FONT_MAIN, CAIRO_FONT_WEIGHT_BOLD)
        draw_text(cr, x + w / 2, y + h / 2 + 12, image_path, 8, CFG.COL_TEXT_DIM, 0.6, 'center')
        return
    end
    local iw, ih = cairo_image_surface_get_width(img), cairo_image_surface_get_height(img)
    if iw <= 0 or ih <= 0 then return end
    local fit = math.min(w / iw, h / ih)
    cairo_save(cr)
    cairo_translate(cr, x + w / 2, y + h / 2)
    cairo_scale(cr, fit * math.max(flip, 0.001), fit)
    cairo_translate(cr, -iw / 2, -ih / 2)
    cairo_set_source_surface(cr, img, 0, 0)
    cairo_paint_with_alpha(cr, math.max(flip, 0.15))
    cairo_restore(cr)
end

-- =====================================================================
--  MOON PHASE  (identical math to the Iron Man theme — arguably even
--  more thematically at home here)
-- =====================================================================
local SYNODIC_MONTH = 29.530588853
local KNOWN_NEW_MOON_JD = 2451549.5

local MOON_NAMES = {
    'New Moon', 'Waxing Crescent', 'First Quarter', 'Waxing Gibbous',
    'Full Moon', 'Waning Gibbous', 'Last Quarter', 'Waning Crescent',
}

local function moon_phase_fraction()
    local jd = os.time() / 86400 + 2440587.5
    local phase = ((jd - KNOWN_NEW_MOON_JD) / SYNODIC_MONTH) % 1
    if phase < 0 then phase = phase + 1 end
    return phase
end

local function moon_phase_name(phase)
    local idx = math.floor(phase * 8 + 0.5) % 8
    return T(MOON_NAMES[idx + 1])
end

local function draw_moon(cr, cx, cy, r, phase)
    cairo_new_path(cr)
    cairo_arc(cr, cx, cy, r, 0, 2 * math.pi)
    set_rgba(cr, CFG.COL_MOON_DARK, 1)
    cairo_fill(cr)

    local gamma = -math.cos(phase * 2 * math.pi)
    local waxing = phase < 0.5
    if CFG.MOON_SOUTHERN_HEMISPHERE then waxing = not waxing end

    cairo_save(cr)
    cairo_new_path(cr)
    if waxing then
        cairo_arc(cr, cx, cy, r, -math.pi / 2, math.pi / 2)
    else
        cairo_arc(cr, cx, cy, r, math.pi / 2, 3 * math.pi / 2)
    end
    cairo_translate(cr, cx, cy)
    cairo_scale(cr, gamma, 1)
    cairo_translate(cr, -cx, -cy)
    if waxing then
        cairo_arc(cr, cx, cy, r, math.pi / 2, 3 * math.pi / 2)
    else
        cairo_arc(cr, cx, cy, r, -math.pi / 2, math.pi / 2)
    end
    cairo_close_path(cr)
    set_rgba(cr, CFG.COL_PRIMARY, 1)
    cairo_fill(cr)
    cairo_restore(cr)

    cairo_new_path(cr)
    cairo_arc(cr, cx, cy, r, 0, 2 * math.pi)
    set_rgba(cr, CFG.COL_PRIMARY_DIM, 0.6)
    cairo_set_line_width(cr, 1)
    cairo_stroke(cr)
end

-- =====================================================================
--  CALENDAR  (real current month, computed — not a static image)
-- =====================================================================
local function days_in_month(year, month)
    local days = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
    local d = days[month]
    if month == 2 and ((year % 4 == 0 and year % 100 ~= 0) or year % 400 == 0) then d = 29 end
    return d
end

local function draw_calendar(cr, x, y, w)
    local now = os.date('*t')
    local first_wday = os.date('*t', os.time({ year = now.year, month = now.month, day = 1 })).wday -- 1=Sun
    local ndays = days_in_month(now.year, now.month)

    local title = LANG.months and (LANG.months[now.month] .. os.date(' %Y')) or os.date('%B %Y')
    draw_text(cr, x, y, title, 12, CFG.COL_PRIMARY, 1, 'left', CFG.FONT_DISPLAY, CAIRO_FONT_WEIGHT_BOLD)
    local col_w = w / 7
    -- column of the 1st, counted from the language's first weekday
    local first_col = (first_wday - LANG.week_start) % 7
    -- a month spanning six weeks gets slightly tighter rows so it
    -- stays inside the panel
    local row_h = (first_col + ndays > 35) and 14 or 18
    local top = y + 18
    for i, wd in ipairs(LANG.weekdays) do
        draw_text(cr, x + (i - 1) * col_w + col_w / 2, top, wd, 9, CFG.COL_TEXT_DIM, 0.8, 'center')
    end
    local day = 1
    local row = 0
    while day <= ndays do
        for col = 0, 6 do
            if not (row == 0 and col < first_col) and day <= ndays then
                local cx = x + col * col_w + col_w / 2
                local cy = top + 18 + row * row_h
                if day == now.day then
                    cairo_new_path(cr)
                    cairo_arc(cr, cx, cy - 4, 9, 0, 2 * math.pi)
                    set_rgba(cr, CFG.COL_PRIMARY, 0.3)
                    cairo_fill(cr)
                    draw_text(cr, cx, cy, tostring(day), 10, CFG.COL_PRIMARY, 1, 'center', CFG.FONT_MAIN, CAIRO_FONT_WEIGHT_BOLD)
                else
                    draw_text(cr, cx, cy, tostring(day), 10, CFG.COL_TEXT_DIM, 0.75, 'center')
                end
                day = day + 1
            end
        end
        row = row + 1
    end
end

-- =====================================================================
--  VITAL BLOCK  — console-style label:value readout (Batcomputer look)
-- =====================================================================
-- Returns the y-coordinate just below the block, so blocks of
-- different heights (CPU has 3 extra facts, GPU has 1, etc.) stack
-- cleanly without hard-coded gaps drifting out of sync.
local function vital_block(cr, x, y, w, label, usage, temp, usage_thresh, temp_thresh, facts, alerts)
    local usage_sev = severity(usage, usage_thresh)
    local temp_sev = severity(temp, temp_thresh)
    local usage_col, temp_col = sev_color(usage_sev), sev_color(temp_sev)

    draw_text(cr, x, y, label, 13, CFG.COL_PRIMARY, 1, 'left', CFG.FONT_DISPLAY, CAIRO_FONT_WEIGHT_BOLD)
    local yy = y + 22

    local usage_alpha = (usage_sev == 'crit') and (0.55 + state.pulse * 0.45) or 1
    draw_text(cr, x, yy, string.format(T('USAGE: %s'), usage and (fint(usage) .. '%') or '--'), 11, usage_col, usage_alpha)
    segmented_bar(cr, x + 150, yy - 9, w - 150, 10, usage or 0, usage_col, 22)
    yy = yy + 22

    if temp then
        local temp_alpha = (temp_sev == 'crit') and (0.55 + state.pulse * 0.45) or 1
        draw_text(cr, x, yy, string.format(T('TEMP: %d\194\176C'), fint(temp)), 11, temp_col, temp_alpha)
        yy = yy + 20
    end

    for _, line in ipairs(facts or {}) do
        draw_text(cr, x, yy, line, 11, CFG.COL_TEXT_DIM, 0.9)
        yy = yy + 20
    end

    if usage_sev == 'crit' then table.insert(alerts, T('%s — LOAD CRITICAL'):format(label))
    elseif usage_sev == 'warn' then table.insert(alerts, T('%s — LOAD WARNING'):format(label)) end
    if temp_sev == 'crit' then table.insert(alerts, T('%s — THERMAL CRITICAL'):format(label))
    elseif temp_sev == 'warn' then table.insert(alerts, T('%s — THERMAL WARNING'):format(label)) end
    if usage_sev == 'crit' or temp_sev == 'crit' then alerts.critical = true end

    return yy + 10
end

-- =====================================================================
--  CACHE READERS / NET DETECTION / STATS REFRESH
-- =====================================================================
local function read_kv_cache(path, default_status)
    local f = io.open(path, 'r')
    if not f then return { status = default_status } end
    local t = { status = default_status }
    for line in f:lines() do
        local k, v = line:match('^([%w_]+)=(.*)$')
        if k then t[k] = v end
    end
    f:close()
    return t
end

local function resolve_net_iface()
    if CFG.NET_IFACE ~= 'auto' then return CFG.NET_IFACE end
    if state.net_iface_resolved then return state.net_iface_resolved end
    local up_iface, any_iface = nil, nil
    local p = io.popen('ls /sys/class/net 2>/dev/null')
    if p then
        for name in p:lines() do
            if name ~= 'lo' then
                any_iface = any_iface or name
                local f = io.open('/sys/class/net/' .. name .. '/operstate', 'r')
                if f then
                    local st = f:read('*l')
                    f:close()
                    if st == 'up' and not up_iface then up_iface = name end
                end
            end
        end
        p:close()
    end
    state.net_iface_resolved = up_iface or any_iface or CFG.NET_IFACE_CANDIDATES[1]
    return state.net_iface_resolved
end

local function push_hist(hist, v)
    table.remove(hist, 1)
    hist[#hist + 1] = v or 0
end

local function refresh_stats()
    state.cpu = safe_number('${cpu}', state.cpu)
    state.mem = safe_number('${memperc}', state.mem)
    state.disk = safe_number('${fs_used_perc /}', state.disk)
    state.cpu_freq = safe_number('${freq}', state.cpu_freq)
    -- state.cpu_cores is computed once at load time (see detect_cpu_cores below), not polled here
    state.mem_str = safe_parse('${mem}', state.mem_str)
    state.memmax_str = safe_parse('${memmax}', state.memmax_str)
    state.memfree_str = safe_parse('${memfree}', state.memfree_str)
    state.disk_used_str = safe_parse('${fs_used /}', state.disk_used_str)
    state.disk_size_str = safe_parse('${fs_size /}', state.disk_size_str)

    local b = nil
    if CFG.HAS_BATTERY then
        b = tonumber(safe_parse('${battery_percent ' .. CFG.BATTERY_DEVICE .. '}', nil))
    end
    state.battery = b

    state.uptime = safe_parse('${uptime_short}', state.uptime)
    state.hostname = safe_parse('${nodename}', state.hostname)
    state.kernel = safe_parse('${kernel}', state.kernel)
    state.processes = safe_parse('${processes}', state.processes)

    local iface = resolve_net_iface()
    state.down_kbps = safe_number('${downspeedf ' .. iface .. '}', 0)
    state.up_kbps = safe_number('${upspeedf ' .. iface .. '}', 0)
    push_hist(state.down_hist, state.down_kbps)
    push_hist(state.up_hist, state.up_kbps)

    state.weather = read_kv_cache(CFG.WEATHER_CACHE, 'fail')
    state.sensors = read_kv_cache(CFG.SENSORS_CACHE, 'none')

    push_hist(state.cputemp_hist, tonumber(state.sensors.cpu_temp))
    push_hist(state.gputemp_hist, tonumber(state.sensors.gpu_temp))
end

-- =====================================================================
--  MAIN DRAW
-- =====================================================================
local GOTHAM_WATCH = {
    { 'GCPD HEADQUARTERS', 'MONITORING' },
    { 'WAYNE TOWER',        'SECURE' },
    { 'ACE CHEMICALS',      'NO ACTIVITY' },
    { 'ARKHAM ASYLUM',      'MONITORING' },
    { 'BLACKGATE PRISON',   'SECURE' },
    { 'GOTHAM CITY BANK',   'NO ACTIVITY' },
}

function conky_hud_post()
    if conky_window == nil then return end
    local updates = tonumber(safe_parse('${updates}', '0')) or 0
    if updates < 5 then return end

    local W, H = conky_window.width, conky_window.height
    local cs = cairo_xlib_surface_create(conky_window.display, conky_window.drawable, conky_window.visual, W, H)
    local cr = cairo_create(cs)

    cairo_save(cr)
    cairo_set_operator(cr, CAIRO_OPERATOR_CLEAR)
    cairo_paint(cr)
    cairo_restore(cr)

    local now = os.clock()
    local dt = now - state.last_clock
    state.last_clock = now
    state.frame = state.frame + 1
    state.angle_slow = (state.angle_slow + dt * 10) % 360
    state.angle_fast = (state.angle_fast + dt * 23) % 360
    state.pulse = (math.sin(now * 2) + 1) / 2

    if state.frame % CFG.STATS_EVERY == 0 then refresh_stats() end

    -- Case Database rotation: which file is "current" is based on
    -- wall-clock time (not just an incrementing counter), so it stays
    -- in sync even across a conky restart rather than always
    -- restarting from file #1. case_timer tracks seconds since THIS
    -- file came up, purely to drive the flip-in animation smoothly.
    local new_case_idx = math.floor(os.time() / CFG.CASE_ROTATE_SECONDS) % #CASE_FILES + 1
    if new_case_idx ~= state.case_idx then
        state.case_idx = new_case_idx
        state.case_timer = 0
    else
        state.case_timer = state.case_timer + dt
    end

    -- occasional brief hologram flicker
    if state.frame > state.flicker_until and math.random(1, 240) == 1 then
        state.flicker_until = state.frame + math.random(2, 6)
    end
    local flickering = state.frame <= state.flicker_until

    -- ---- collect alerts up front (vitals populate this as they draw) ----
    local alerts = {}

    -- ---- outer frame ----
    bracket_box(cr, 6, 6, W - 12, H - 12, CFG.COL_PRIMARY, 0.5)

    -- ---- header ----
    draw_bat_hologram(cr, 50, 40, 60, CFG.COL_PRIMARY, 0.95, false)
    draw_text(cr, 90, 32, T('ARKHAMOS'), 15, CFG.COL_PRIMARY, 1, 'left', CFG.FONT_DISPLAY, CAIRO_FONT_WEIGHT_BOLD)
    draw_text(cr, 90, 50, T('BATCOMPUTER INTERFACE  v1.0'), 9, CFG.COL_TEXT_DIM, 0.8, 'left')
    draw_text(cr, W - 40, 32, os.date('%Y-%m-%d'), 11, CFG.COL_TEXT_DIM, 0.9, 'right')
    local cursor_on = (state.frame % 60) < 30
    draw_text(cr, W - 40, 50, os.date('%H:%M:%S') .. (cursor_on and '_' or ' '), 13, CFG.COL_PRIMARY, 1, 'right', CFG.FONT_MAIN, CAIRO_FONT_WEIGHT_BOLD)

    -- ---- left column: vitals ----
    local vx, vw = 40, 340
    local vy = 100
    vy = vital_block(cr, vx, vy, vw, T('CPU'), state.cpu, tonumber(state.sensors.cpu_temp),
        CFG.THRESH.cpu_usage, CFG.THRESH.cpu_temp,
        { string.format(T('CLOCK: %d MHz'), fint(state.cpu_freq) or 0), string.format(T('CORES: %d'), fint(state.cpu_cores) or 0) },
        alerts)

    local gpu_ok = state.sensors.gpu_status == 'ok'
    local gpu_extra
    if gpu_ok then
        gpu_extra = string.format(T('VRAM: %.1f / %.1f GB'),
            (tonumber(state.sensors.gpu_vram_used) or 0) / 1024,
            (tonumber(state.sensors.gpu_vram_total) or 0) / 1024)
    else
        -- shows the actual reason sensors.sh gave up, instead of a
        -- generic "not detected" that gives no way to self-diagnose.
        -- Truncated — this column is only ~340px wide at 11px font.
        local dbg = state.sensors.gpu_debug
        gpu_extra = (dbg and dbg ~= '') and dbg:sub(1, 46) or T('GPU NOT DETECTED')
    end
    vy = vital_block(cr, vx, vy, vw, T('GPU'),
        gpu_ok and tonumber(state.sensors.gpu_util) or nil,
        gpu_ok and tonumber(state.sensors.gpu_temp) or nil,
        CFG.THRESH.gpu_usage, CFG.THRESH.gpu_temp,
        { gpu_extra },
        alerts)

    vy = vital_block(cr, vx, vy, vw, T('MEMORY'), state.mem, nil, CFG.THRESH.mem_usage, CFG.THRESH.mem_usage,
        { string.format(T('TOTAL: %s'), state.memmax_str), string.format(T('FREE: %s'), state.memfree_str) },
        alerts)

    vy = vital_block(cr, vx, vy, vw, T('DISK'), state.disk, tonumber(state.sensors.disk_temp),
        CFG.THRESH.disk_usage, CFG.THRESH.disk_temp,
        { string.format(T('USED: %s / %s'), state.disk_used_str, state.disk_size_str) },
        alerts)

    -- ---- center: bat-signal hologram, colored/flickered by threat level ----
    local threat = 'NOMINAL'
    local hologram_col = CFG.COL_PRIMARY
    local has_critical, has_any = alerts.critical == true, (#alerts > 0)
    if has_critical then
        threat = 'MAXIMUM'; hologram_col = CFG.COL_WARN
    elseif has_any then
        threat = 'ELEVATED'; hologram_col = CFG.COL_ACCENT
    end

    local cx, cy = W / 2, H / 2 - 40
    local holo_alpha = flickering and (0.25 + state.pulse * 0.2) or (0.85 + state.pulse * 0.15)
    for i = 1, 3 do
        ring_arc(cr, cx, cy, 170 + i * 24, 1.5, state.angle_slow * (i % 2 == 0 and 1 or -1), state.angle_slow * (i % 2 == 0 and 1 or -1) + 260, CFG.COL_PRIMARY_DIM, 0.35)
    end
    draw_bat_hologram(cr, cx, cy, 150, hologram_col, holo_alpha, true)

    draw_text(cr, cx, cy + 210, T('THREAT LEVEL'), 10, CFG.COL_TEXT_DIM, 0.85, 'center')
    local threat_alpha = (threat == 'MAXIMUM') and (0.6 + state.pulse * 0.4) or 1
    draw_text(cr, cx, cy + 236, T(threat), 22, hologram_col, threat_alpha, 'center', CFG.FONT_DISPLAY, CAIRO_FONT_WEIGHT_BOLD)

    if threat ~= 'NOMINAL' and (state.frame % 40) < 26 then
        local msg = threat == 'MAXIMUM' and T('!! GOTHAM ALERT: SYSTEMS CRITICAL !!') or T('! ADVISORY: ELEVATED LOAD !')
        msg = msg .. '   ' .. table.concat(alerts, '   \226\128\162   ')
        bracket_box(cr, cx - 320, 62, 640, 26, hologram_col, 0.9)
        draw_text(cr, cx, 80, msg, 11, hologram_col, 1, 'center', CFG.FONT_DISPLAY, CAIRO_FONT_WEIGHT_BOLD)
    end

    -- ---- right column: diagnostics / calendar / moon / weather ----
    local rx = W - 380
    local ry = 100
    bracket_box(cr, rx, ry, 340, 150, CFG.COL_PRIMARY_DIM, 0.7)
    draw_text(cr, rx + 16, ry + 22, T('DIAGNOSTICS'), 12, CFG.COL_PRIMARY, 1, 'left', CFG.FONT_DISPLAY, CAIRO_FONT_WEIGHT_BOLD)
    draw_text(cr, rx + 16, ry + 44, T('HOST: %s'):format(state.hostname), 11, CFG.COL_TEXT_DIM, 0.9)
    draw_text(cr, rx + 16, ry + 62, T('KERNEL: %s'):format(state.kernel), 11, CFG.COL_TEXT_DIM, 0.9)
    draw_text(cr, rx + 16, ry + 80, T('UPTIME: %s'):format(state.uptime), 11, CFG.COL_TEXT_DIM, 0.9)
    draw_text(cr, rx + 16, ry + 98, T('PROCESSES: %s'):format(tostring(state.processes)), 11, CFG.COL_TEXT_DIM, 0.9)
    draw_text(cr, rx + 16, ry + 116, string.format(T('NET: %.0f / %.0f KB (D/U)'), state.down_kbps, state.up_kbps), 11, CFG.COL_TEXT_DIM, 0.9)
    local threat_line_col = hologram_col
    draw_text(cr, rx + 16, ry + 136, T('THREAT LEVEL: %s'):format(T(threat)), 11, threat_line_col, 1, 'left', CFG.FONT_MAIN, CAIRO_FONT_WEIGHT_BOLD)
    ry = ry + 150 + 12

    bracket_box(cr, rx, ry, 340, 130, CFG.COL_PRIMARY_DIM, 0.6)
    draw_calendar(cr, rx + 16, ry + 24, 308)
    ry = ry + 130 + 12

    bracket_box(cr, rx, ry, 340, 76, CFG.COL_PRIMARY_DIM, 0.6)
    local phase = moon_phase_fraction()
    local illum = (1 - math.cos(phase * 2 * math.pi)) / 2 * 100
    draw_moon(cr, rx + 38, ry + 38, 24, phase)
    draw_text(cr, rx + 76, ry + 26, moon_phase_name(phase), 11, CFG.COL_PRIMARY, 1, 'left', CFG.FONT_MAIN, CAIRO_FONT_WEIGHT_BOLD)
    draw_text(cr, rx + 76, ry + 44, string.format(T('%d%% ILLUMINATED'), math.floor(illum + 0.5)), 9, CFG.COL_TEXT_DIM, 0.85)
    ry = ry + 76 + 12

    bracket_box(cr, rx, ry, 340, 108, CFG.COL_PRIMARY_DIM, 0.7)
    if state.weather.status == 'ok' then
        draw_text(cr, rx + 16, ry + 38, state.weather.temp or '--', 26, CFG.COL_PRIMARY, 1, 'left', CFG.FONT_DISPLAY, CAIRO_FONT_WEIGHT_BOLD)
        draw_text(cr, rx + 16, ry + 56, state.weather.condition or '', 10, CFG.COL_TEXT_DIM, 0.9)
        draw_text(cr, rx + 16, ry + 72, state.weather.city or '', 9, CFG.COL_ACCENT, 0.9)
        local wind = state.weather.wind or '--'
        for unit, local_unit in pairs(LANG.units or {}) do
            wind = wind:gsub(unit:gsub('%p', '%%%0'), local_unit)
        end
        draw_text(cr, rx + 324, ry + 24, T('HUM %s'):format(state.weather.humidity or '--'), 9, CFG.COL_TEXT_DIM, 0.85, 'right')
        draw_text(cr, rx + 324, ry + 42, T('WIND %s'):format(wind), 9, CFG.COL_TEXT_DIM, 0.85, 'right')
        draw_text(cr, rx + 324, ry + 60, T('FEELS %s'):format(state.weather.feels or '--'), 9, CFG.COL_TEXT_DIM, 0.85, 'right')
    else
        draw_text(cr, rx + 16, ry + 38, T('WEATHER LINK DOWN'), 13, CFG.COL_WARN, 0.85 + state.pulse * 0.15, 'left', CFG.FONT_MAIN, CAIRO_FONT_WEIGHT_BOLD)
    end

    -- ---- Gotham Watch (decorative flavor) + Joker profile (real image, real threat readout) ----
    local dx1 = vx
    local dy1 = vy + 20
    bracket_box(cr, dx1, dy1, vw, 168, CFG.COL_INTERCEPT_DIM, 0.7)
    draw_text(cr, dx1 + 16, dy1 + 22, T('GOTHAM WATCH'), 12, CFG.COL_INTERCEPT, 1, 'left', CFG.FONT_DISPLAY, CAIRO_FONT_WEIGHT_BOLD)
    local wy = dy1 + 42
    for _, entry in ipairs(GOTHAM_WATCH) do
        draw_text(cr, dx1 + 16, wy, T(entry[1]), 10, CFG.COL_INTERCEPT, 0.9)
        draw_text(cr, dx1 + vw - 16, wy, T(entry[2]), 9, CFG.COL_INTERCEPT, 0.7, 'right')
        wy = wy + 20
    end

    -- Wrapped in pcall deliberately: this is the one panel doing
    -- anything remotely risky (loading external image files by path),
    -- and a single bad/missing file must never be able to blank out
    -- everything below it (history graphs, skyline) for the rest of
    -- the theme's runtime.
    local case_ok, case_err = pcall(function()
        local dx2 = rx
        local dy2 = ry + 108 + 12
        local vp_h = 300
        bracket_box(cr, dx2, dy2, 340, vp_h, CFG.COL_INTERCEPT_DIM, 0.7)

        local case = CASE_FILES[state.case_idx]
        draw_text(cr, dx2 + 16, dy2 + 24, T('CASE FILE #%s'):format(case.id), 13, CFG.COL_INTERCEPT, 1, 'left', CFG.FONT_DISPLAY, CAIRO_FONT_WEIGHT_BOLD)

        -- flip-in animation: squashed to a line right when a new file
        -- comes up, easing out to full width over CASE_FLIP_SECONDS
        local flip_progress = math.min(state.case_timer / CFG.CASE_FLIP_SECONDS, 1)
        local flip_scale = math.sin(flip_progress * math.pi / 2)

        local img_w, img_h = 280, 280 / 1.64
        draw_image_panel_flip(cr, dx2 + (340 - img_w) / 2, dy2 + 34, img_w, img_h,
            CFG.ASSETS_DIR .. case.image, flip_scale)

        -- text block below the image — also fades in with the flip so
        -- it doesn't just hard-cut to the new file's info
        local text_alpha = 0.3 + flip_scale * 0.7
        local ty = dy2 + 34 + img_h + 26
        draw_text(cr, dx2 + 170, ty, T(case.name), 15, CFG.COL_INTERCEPT, text_alpha, 'center', CFG.FONT_DISPLAY, CAIRO_FONT_WEIGHT_BOLD)
        draw_text(cr, dx2 + 170, ty + 20, T('Threat: %s'):format(T(case.threat)), 11, CFG.COL_WARN, text_alpha, 'center', CFG.FONT_MAIN, CAIRO_FONT_WEIGHT_BOLD)
        draw_text(cr, dx2 + 170, ty + 38, T('Status: %s'):format(T(case.status)), 11, CFG.COL_INTERCEPT, text_alpha, 'center')
        if case.last_known then
            draw_text(cr, dx2 + 170, ty + 56, T('Last Known: %s'):format(T(case.last_known)), 10, CFG.COL_INTERCEPT, text_alpha * 0.85, 'center')
        end
    end)
    if not case_ok then
        draw_text(cr, rx + 16, ry + 108 + 12 + 24, T('CASE FILE ERROR: %s'):format(tostring(case_err):sub(1, 60)), 10, CFG.COL_WARN, 0.9)
    end

    -- ---- bottom: history graphs + skyline silhouette ----
    local hist_y = H - 150
    history_graph(cr, 40, hist_y, 380, 90, state.down_hist, state.up_hist, CFG.COL_PRIMARY, CFG.COL_ACCENT, 2048)
    draw_text(cr, 40, hist_y - 8, T('NETWORK THROUGHPUT  (cyan=down amber=up)'), 9, CFG.COL_TEXT_DIM, 0.8)

    history_graph(cr, W - 420, hist_y, 380, 90, state.cputemp_hist, state.gputemp_hist, CFG.COL_PRIMARY, CFG.COL_ACCENT, 100)
    draw_text(cr, W - 420, hist_y - 8, T('THERMAL TREND  (cyan=CPU amber=GPU)'), 9, CFG.COL_TEXT_DIM, 0.8)

    -- simple Gotham skyline silhouette, bottom center, purely decorative
    local sky_y = H - 20
    local bx = W / 2 - 260
    set_rgba(cr, CFG.COL_PRIMARY_DIM, 0.35)
    local buildings = { 30, 55, 40, 70, 35, 60, 45, 80, 38, 58, 42, 65, 30 }
    for i, bh in ipairs(buildings) do
        cairo_rectangle(cr, bx + (i - 1) * 42, sky_y - bh, 34, bh)
    end
    cairo_fill(cr)

    cairo_destroy(cr)
    cairo_surface_destroy(cs)
end
