///|
/// 跑车油门仪表盘（自绘 + 引擎声浪）：整窗一块 `Widget::custom` 自绘面，
/// 每次重绘重建一份 `DrawList`——外圈刻度 / 红区 / 进度弧 / 中央读数 / 旋转指针
/// 全部是 DrawList 命令（fill_rect / stroke_arc / line / fill_polygon / text），
/// 没有用任何原生控件，也没有改框架一行代码。
///
/// 这一版的行为：
/// ① 默认静止——转速与指针都停在 0，没有自动演示，窗口开着也不动；
/// ② 只有一个「油门」踏板（刹车已撤），按住（或 ↑ / W）才加速，松开回落；
/// ③ 指针用 `post_animation` 16ms 一拍追上目标转速（12/s 低通），
///    转起来有机械表的惯性；
/// ④ 按住油门时后端音频 ABI 播一段运行时合成的引擎轰鸣，音高跟着转速走。
///    这段 PCM 是代码里算出来、写进系统临时目录的——仓库里不带素材文件。
///
/// 坐标口径：y 向下、角度以度为单位且顺时针为正（与 `DrawList::stroke_arc`
/// 一致），-90° 是正上方。表盘从 135°（左下）顺时针扫到 405°（右下）。

///|
let pi : Double = 3.141592653589793

///|
let tau : Double = 6.283185307179586

///|
/// 满量程转速与红区起点（rpm）。
let rpm_max : Double = 8000.0

///|
let redline : Double = 7000.0

///|
/// 表盘扫掠：从 135° 顺时针 270° 到 405°（= 45°，右下）。
let gauge_start : Double = 135.0

///|
let gauge_sweep : Double = 270.0

///|
/// 踩油门时的转速上升速率（rpm/s）。0 → 红线约 2 秒，够快但不假。
let rev_up : Double = 4000.0

///|
/// 松油门后的自然回落速率（rpm/s）。没有刹车，只能靠它把表带回来。
let rev_down : Double = 2800.0

///|
/// 一次点击的最短轰油时长（秒）。按下就抬手的用户也至少能看到指针甩上去；
/// 按住时这条包络不干预（油门本身一直压着）。
let rev_burst : Double = 0.9

///|
/// 引擎声的音高范围（千分位播放速率）：怠速低沉、红线高亢。
let pitch_lo : Int32 = 700

///|
let pitch_hi : Int32 = 1600

///|
fn clampd(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
fn mind(a : Double, b : Double) -> Double {
  if a < b {
    a
  } else {
    b
  }
}

///|
/// 极坐标 → 画布坐标（角度为度，顺时针为正）。
fn polar(
  cx : Double,
  cy : Double,
  r : Double,
  deg : Double,
) -> (Double, Double) {
  let rad = deg * pi / 180.0
  (cx + r * @math.cos(rad), cy + r * @math.sin(rad))
}

///|
/// 转速 → 表盘角度。
fn rpm_angle(rpm : Double) -> Double {
  gauge_start + gauge_sweep * clampd(rpm, 0.0, rpm_max) / rpm_max
}

///|
/// 转速 → 引擎声播放速率（千分位）。取 `needle` 而不是目标 `rpm`：听到的和
/// 看到的必须是同一根指针，否则「指针在转、声浪没跟上」会很割裂。
fn rev_pitch_pm(needle : Double) -> Int32 {
  let frac = clampd(needle, 0.0, rpm_max) / rpm_max
  (pitch_lo.to_double() + (pitch_hi - pitch_lo).to_double() * frac).to_int()
}

///|
/// 仪表状态。`rpm` 是物理算出来的目标转速，`needle` 是指针实际显示值，
/// 每帧向目标低通靠拢——这点惯性让指针转起来像机械表，而不是瞬移。
struct Gauge {
  mut rpm : Double
  mut needle : Double
  /// 踏板此刻是否被按住（鼠标 / 键盘任一路输入）。
  mut rev : Bool
  /// 一次点击留下的最短轰油余量（秒，按帧倒数）。
  mut burst : Double
  mut quit : Bool
  mut t : Double
}

///|
fn Gauge::new() -> Gauge {
  Gauge::{ rpm: 0.0, needle: 0.0, rev: false, burst: 0.0, quit: false, t: 0.0, }
}

///|
/// 踩下油门：进入轰油状态，并补足一次点击的最短轰油时间。
fn Gauge::press(self : Gauge) -> Unit {
  self.rev = true
  if self.burst < rev_burst {
    self.burst = rev_burst
  }
}

///|
/// 松开油门：立刻退出按压状态（最短轰油余量继续倒数）。
fn Gauge::release(self : Gauge) -> Unit {
  self.rev = false
}

///|
/// 此刻是否在轰油：按住，或者还欠一次点击的尾量。
fn Gauge::revving(self : Gauge) -> Bool {
  self.rev || self.burst > 0.0
}

///|
/// 推进一帧：dt 毫秒 → 秒。指针以 12/s 的系数追随目标转速。
fn Gauge::step(self : Gauge, dt_ms : Double) -> Unit {
  let dt = clampd(dt_ms, 0.0, 50.0) / 1000.0
  self.t = self.t + dt
  if self.burst > 0.0 {
    self.burst = self.burst - dt
    if self.burst < 0.0 {
      self.burst = 0.0
    }
  }
  if self.revving() {
    self.rpm = self.rpm + rev_up * dt
    if self.rpm > rpm_max {
      self.rpm = rpm_max
    }
  } else {
    self.rpm = self.rpm - rev_down * dt
    if self.rpm < 0.0 {
      self.rpm = 0.0
    }
  }
  let k = clampd(dt * 12.0, 0.0, 1.0)
  self.needle = self.needle + (self.rpm - self.needle) * k
  // 低通是渐近的：指针永远"快到了"但到不了。静止后钉到 0，重绘才能真的停。
  if self.rpm == 0.0 && self.needle < 0.5 {
    self.needle = 0.0
  }
}

///|
/// 挡位与车速只是读数的附属品：按指针转速折算，够真实也够直观。
fn gauge_gear(needle : Double) -> Int32 {
  clampd(1.0 + needle / 1400.0, 1.0, 6.0).to_int()
}

///|
fn gauge_speed(needle : Double) -> Double {
  clampd(needle * 0.045, 0.0, 360.0)
}

///|
/// 确定性伪随机（0..1）：只用黄金比例步进，不引随机数源——同一份代码每次
/// 生成的 PCM 完全一致，测试可以逐字节对表头。
fn pseudo01(k : Int32) -> Double {
  let x = k.to_double() * 0.6180339887498949
  x - x.floor()
}

///|
fn pseudo_phase(k : Int32) -> Double {
  pseudo01(k) * tau
}

///|
/// 2 秒、可无缝循环的引擎轰鸣（22050Hz 单声道 16-bit PCM WAV）。
///
/// 为什么自己合成：这个示例要自证「不依赖素材文件」——仓库里不留二进制资源，
/// 运行时把 PCM 算出来写进系统临时目录，再交给后端音频 ABI 播。
///
/// 为什么能无缝：所有分音的频率都取 `k / 2` Hz（2 秒里正好 k 个整周期），
/// 于是首尾样本天然接得上；播放时用预排（`prime`）把下一段排在同一轨上，
/// 循环点连一个采样都不会断。
fn engine_roar_wav() -> Bytes {
  let rate = 22050
  let n = 44100 // 2.0 秒
  let buf = FixedArray::make(n, 0.0)
  let mut i = 0
  while i < n {
    let t = i.to_double() / rate.to_double()
    let mut v = 0.0
    // 4 缸排气的低频骨架：25/50/75 Hz 叠在点火基频下面，越低越沉
    v = v + 0.5 * @math.sin(tau * 25.0 * t + 0.55)
    v = v + 0.42 * @math.sin(tau * 50.0 * t + 1.9)
    v = v + 0.3 * @math.sin(tau * 75.0 * t + 4.1)
    // 点火基频 100Hz 的谐波：幅度 1/h、相位伪随机，避免整齐得像正弦
    let mut h = 1
    while h <= 18 {
      let hd = h.to_double()
      v = v + 0.34 / hd * @math.sin(tau * 100.0 * hd * t + pseudo_phase(h))
      h = h + 1
    }
    // 排气「气声」：2k~4.6kHz 的谐振带，小振幅、随机相位
    let mut k = 20
    while k <= 46 {
      let kd = k.to_double()
      v = v + 0.022 * @math.sin(tau * 100.0 * kd * t + pseudo_phase(k * 3 + 1))
      k = k + 1
    }
    // 点火脉动：12.5Hz 的幅度调制（2 秒 25 个周期，同样无缝）
    let pulse = 1.0 + 0.14 * @math.sin(tau * 12.5 * t + 0.9)
    buf[i] = v * pulse
    i = i + 1
  }
  // 峰值归一：留 10% 余量，音量再按包络走，全曲不削顶
  let mut peak = 0.0001
  let mut j = 0
  while j < n {
    let a = buf[j].abs()
    if a > peak {
      peak = a
    }
    j = j + 1
  }
  let gain = 0.9 / peak
  let data_size = n * 2
  let wav = @buffer.Buffer(capacity=44 + data_size)
  wav.write_string_utf8("RIFF")
  wav.write_int_le(36 + data_size)
  wav.write_string_utf8("WAVE")
  wav.write_string_utf8("fmt ")
  wav.write_int_le(16)
  wav.write_uint16_le((1).to_uint16()) // PCM
  wav.write_uint16_le((1).to_uint16()) // 单声道
  wav.write_int_le(rate)
  wav.write_int_le(rate * 2) // 字节率
  wav.write_uint16_le((2).to_uint16()) // 块对齐
  wav.write_uint16_le((16).to_uint16()) // 位深
  wav.write_string_utf8("data")
  wav.write_int_le(data_size)
  let mut s = 0
  while s < n {
    let v = (buf[s] * gain * 32767.0).to_int()
    wav.write_byte((v & 0xFF).to_byte())
    wav.write_byte(((v >> 8) & 0xFF).to_byte())
    s = s + 1
  }
  wav.to_bytes()
}

///|
/// 把合成好的引擎声落到系统临时目录，返回可交给音频 ABI 的路径。
/// 写盘失败返回 `None`：没有声音也要能开窗，绝不因为音频把示例拦在门外。
fn ensure_engine_wav() -> String? {
  let path = @moonui.Fs::temp_dir() + "moonui_tachometer_engine.wav"
  let mut wrote = true
  @moonui.Fs::write_bytes_atomic(path, engine_roar_wav()) catch {
    _ => wrote = false
  }
  if wrote {
    Some(path)
  } else {
    None
  }
}

///|
/// 引擎声浪。三段状态机：没响 → 装歌开播并预排下一段（无缝循环）→ 音量包络
/// 升到目标；松油门后包络降到近乎无声才真的 `stop`，不会「啪」地断在半口气上。
///
/// 音频只是锦上添花：任何一步失败（装不上 / 播不起 / 平台没接）都把这条坏掉
/// 的链路钉死，表盘照常加速——声音的缺席不许影响主体验。
struct Engine {
  path : String
  mut loaded : Bool
  mut voiced : Bool
  /// 已按下的坏链路：装不上就不要再每帧重试。
  mut broken : Bool
  mut level : Double
  mut volume_pm : Int32
  mut rate_pm : Int32
}

///|
fn Engine::new(path : String?) -> Engine {
  Engine::{
    path: match path {
      Some(p) => p
      None => ""
    },
    loaded: false,
    voiced: false,
    broken: false,
    level: 0.0,
    volume_pm: 0,
    rate_pm: 0,
  }
}

///|
/// 每帧推进：`revving` 决定要不要出声，`needle` 决定音高。
fn Engine::pump(
  self : Engine,
  revving : Bool,
  needle : Double,
  dt_ms : Double,
) -> Unit {
  if self.broken || self.path == "" {
    return
  }
  if revving && !self.voiced {
    if !self.loaded {
      let rc = @native-common.native_audio_load(self.path)
      if rc != 0 {
        self.broken = true
        return
      }
      self.loaded = true
    }
    let _ = @native-common.native_audio_set_volume(0)
    if @native-common.native_audio_play() != 0 {
      self.broken = true
      return
    }
    // 首发就预排下一段：之后每 handoff 一次补一次，循环没有接缝
    let _ = @native-common.native_audio_prime(self.path)
    self.voiced = true
    self.level = 0.0
    self.volume_pm = 0
  }
  if self.voiced {
    let dt = clampd(dt_ms, 0.0, 50.0) / 1000.0
    let target = if revving {
      0.62 + 0.16 * clampd(needle, 0.0, rpm_max) / rpm_max
    } else {
      0.0
    }
    let k = clampd(dt * 7.0, 0.0, 1.0)
    self.level = self.level + (target - self.level) * k
    let pm = (self.level * 1000.0).to_int()
    if pm != self.volume_pm {
      self.volume_pm = pm
      let _ = @native-common.native_audio_set_volume(pm)
    }
    let rate = rev_pitch_pm(needle)
    if rate != self.rate_pm {
      self.rate_pm = rate
      let _ = @native-common.native_audio_set_rate(rate)
    }
    if !revving && self.level < 0.02 {
      let _ = @native-common.native_audio_stop()
      self.voiced = false
      self.loaded = false
      self.level = 0.0
      self.volume_pm = 0
    } else if revving && !@native-common.native_audio_is_playing() {
      // 预排链断了的兜底：回开头重播（16ms 粒度，最多漏一小口）
      let _ = @native-common.native_audio_seek_ms(0)
      let _ = @native-common.native_audio_play()
    }
  }
}

///|
/// 预排 handoff 回调：刚接上的一段立刻再排一段，循环才连得下去。
fn Engine::reprime(self : Engine) -> Unit {
  if self.voiced && self.loaded {
    let _ = @native-common.native_audio_prime(self.path)
  }
}

///|
/// 踏板布局：画与命中共用同一份坐标。只剩油门一只，放右下角。
struct Pedal {
  x : Double
  y : Double
  w : Double
  h : Double
}

///|
fn pedal_layout(w : Double, h : Double) -> Pedal {
  Pedal::{ x: w - 200.0, y: h - 82.0, w: 180.0, h: 60.0, }
}

///|
fn pedal_at(p : Pedal, x : Double, y : Double) -> Bool {
  x >= p.x && x < p.x + p.w && y >= p.y && y < p.y + p.h
}

///|
/// 画油门踏板：按住时填强调色，静置时是深色脚踏板。
fn paint_pedal(
  dl : @moonui.DrawList,
  env : @moonui.PaintEnv,
  p : Pedal,
  label : String,
  sub : String,
  active : Bool,
) -> Unit {
  if active {
    dl.fill_rect(
      p.x - 6.0,
      p.y - 6.0,
      p.w + 12.0,
      p.h + 12.0,
      radius=14.0,
      rgb=0xF59E0B,
      alpha=44,
    )
  }
  dl.fill_rect(
    p.x,
    p.y,
    p.w,
    p.h,
    radius=10.0,
    rgb=if active { 0xF59E0B } else { 0x233047 },
  )
  dl.stroke_rect(
    p.x,
    p.y,
    p.w,
    p.h,
    radius=10.0,
    width=1.0,
    rgb=if active { 0xFDE68A } else { 0x3B4B66 },
  )
  let (tw, _) = env.measure_text(label, 16.0, true)
  let (sw, _) = env.measure_text(sub, 10.0, false)
  dl.text(
    label,
    p.x + (p.w - tw) / 2.0,
    p.y + 12.0,
    size=16.0,
    bold=true,
    rgb=if active { 0x1A1206 } else { 0xDCE6F4 },
  )
  dl.text(
    sub,
    p.x + (p.w - sw) / 2.0,
    p.y + 36.0,
    size=10.0,
    rgb=if active { 0x5A4208 } else { 0x7C8BA1 },
  )
}

///|
/// 画表盘。所有尺寸从 env 读，窗口缩放时跟着变。
fn paint(dl : @moonui.DrawList, env : @moonui.PaintEnv, g : Gauge) -> Unit {
  let w = env.width()
  let h = env.height()
  let cx = w / 2.0
  let cy = h / 2.0 - 14.0
  let r = mind(w * 0.34, h * 0.38)
  // 背景
  dl.fill_rect(0.0, 0.0, w, h, rgb=0x080B12)
  dl.fill_rect(0.0, 0.0, w, 3.0, rgb=0xF59E0B)
  dl.text("MOON SPORT · TACHOMETER", 20.0, 18.0, size=11.0, rgb=0x64748B)
  dl.text(
    "按住「油门」加速（或 ↑ / W），松开回落 · Esc 退出",
    20.0,
    36.0,
    size=11.0,
    rgb=0x94A3B8,
  )

  // 外圈轨道（整 270°）与红区
  dl.stroke_arc(cx, cy, r, gauge_start, gauge_sweep, width=24.0, rgb=0x141B28)
  dl.stroke_arc(
    cx,
    cy,
    r,
    rpm_angle(redline),
    gauge_sweep * (rpm_max - redline) / rpm_max,
    width=24.0,
    rgb=0x5B1E1E,
  )
  // 已走的弧：过红区变红，未过按青→金→橙
  let frac = clampd(g.needle, 0.0, rpm_max) / rpm_max
  if frac > 0.001 {
    let arc_rgb = if g.needle >= redline {
      0xEF4444
    } else if g.needle >= redline * 0.72 {
      0xF59E0B
    } else {
      0x38BDF8
    }
    dl.stroke_arc(
      cx,
      cy,
      r,
      gauge_start,
      gauge_sweep * frac,
      width=24.0,
      rgb=arc_rgb,
    )
  }
  // 外沿与内沿细线
  dl.stroke_arc(
    cx,
    cy,
    r + 14.0,
    gauge_start,
    gauge_sweep,
    width=1.0,
    rgb=0x24324A,
  )
  dl.stroke_arc(
    cx,
    cy,
    r - 14.0,
    gauge_start,
    gauge_sweep,
    width=1.0,
    rgb=0x24324A,
  )

  // 刻度：每 200 rpm 一根，每 1000 rpm 一根长的并写数字
  let ticks = 40
  let mut i = 0
  while i <= ticks {
    let frac_i = i.to_double() / ticks.to_double()
    let a = gauge_start + gauge_sweep * frac_i
    let major = i % 5 == 0
    let in_r = if major { r - 38.0 } else { r - 32.0 }
    let out_r = r - 18.0
    let (x1, y1) = polar(cx, cy, in_r, a)
    let (x2, y2) = polar(cx, cy, out_r, a)
    dl.line(
      x1,
      y1,
      x2,
      y2,
      width=if major { 2.4 } else { 1.0 },
      rgb=if a >= rpm_angle(redline) { 0xF87171 } else { 0x8FA3BF },
    )
    if major {
      let (tx, ty) = polar(cx, cy, r - 58.0, a)
      dl.text(
        (i / 5).to_string(),
        tx - 5.0,
        ty - 7.0,
        size=12.0,
        bold=true,
        rgb=0xC6D4E6,
      )
    }
    i = i + 1
  }

  // 中央：大号转速读数、挡位、速度
  let rpm_txt = g.needle.to_int().to_string()
  let (tw, _) = env.measure_text(rpm_txt, 46.0, true)
  dl.text(rpm_txt, cx - tw / 2.0, cy + 12.0, size=46.0, bold=true, rgb=0xF1F5F9)
  dl.text("RPM", cx - 12.0, cy + 62.0, size=11.0, rgb=0x94A3B8)
  let gear_txt = "D\{gauge_gear(g.needle).to_string()}"
  let (gw, _) = env.measure_text(gear_txt, 20.0, true)
  dl.text(
    gear_txt,
    cx - gw / 2.0,
    cy - 56.0,
    size=20.0,
    bold=true,
    rgb=0xF59E0B,
  )
  let spd = "\{gauge_speed(g.needle).to_int()} km/h"
  let (sw, _) = env.measure_text(spd, 16.0, false)
  dl.text(spd, cx - sw / 2.0, cy + 92.0, size=16.0, rgb=0x38BDF8)

  // 指针：一个以圆心为轴的三角形（顶点用极坐标算，天然旋转），加轮毂圆点
  let a = rpm_angle(g.needle)
  let (tipx, tipy) = polar(cx, cy, r - 46.0, a)
  let (bx, by) = polar(cx, cy, 18.0, a)
  let perp = a + 90.0
  let (p1x, p1y) = (
    bx + 6.0 * @math.cos(perp * pi / 180.0),
    by + 6.0 * @math.sin(perp * pi / 180.0),
  )
  let (p2x, p2y) = (
    bx - 6.0 * @math.cos(perp * pi / 180.0),
    by - 6.0 * @math.sin(perp * pi / 180.0),
  )
  dl.fill_polygon([(tipx, tipy), (p1x, p1y), (p2x, p2y)], rgb=0xFF4D4D)
  dl.stroke_arc(cx, cy, 9.0, 0.0, 360.0, width=18.0, rgb=0xE2E8F0)
  dl.stroke_arc(cx, cy, 4.0, 0.0, 360.0, width=8.0, rgb=0x64748B)

  // 油门踏板 + 左下角状态
  let pedal = pedal_layout(w, h)
  paint_pedal(dl, env, pedal, "油门", "按住加速", g.revving())
  dl.text(
    if g.revving() {
      "REV"
    } else {
      "IDLE"
    },
    20.0,
    h - 26.0,
    size=11.0,
    bold=true,
    rgb=if g.revving() { 0xF59E0B } else { 0x38BDF8 },
  )
}

///|
/// 键盘：↑/W 按住油门、Esc 退出。
/// 两条订阅（窗口 + 自绘面）共用这一个处理器，和粒子示例同一条经验——
/// 首焦点落在哪一层都不丢键。
fn handle_key(g : Gauge, kp : @moonui.KeyPress) -> Unit {
  let k = kp.key
  if k == "ArrowUp" || k == "w" || k == "W" {
    g.press()
  } else if k == "Escape" {
    g.quit = true
  }
}

///|
fn main raise {
  let app = @moonui-app.new_app()
  let b = app.backend()
  let win = app.create_window(
    "MoonUI · 油门仪表盘（纯自绘）",
    @moonui.LogicalSize(760.0, 560.0),
  )
  win.set_resizable(true)
  let g = Gauge::new()
  // 引擎声先合成、先落盘：窗口一开就能按，不用等开机自检。
  let eng = Engine::new(ensure_engine_wav())
  let layout = Ref((760.0, 560.0))
  let face = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(760.0, 560.0),
    fn(dl, env) {
      layout.val = (env.width(), env.height())
      paint(dl, env, g)
    },
    focusable=true,
  )
  let _ = face.on_any(fn(ev) -> Unit {
    match ev {
      @moonui.MouseDown(_, @moonui.Left, p, _) => {
        let (w, h) = layout.val
        if pedal_at(pedal_layout(w, h), p.x, p.y) {
          g.press()
        }
      }
      @moonui.MouseUp(_, @moonui.Left, _, _) => g.release()
      @moonui.KeyDown(_, kp) => handle_key(g, kp)
      @moonui.KeyUp(_, kp) =>
        if kp.key == "ArrowUp" || kp.key == "w" || kp.key == "W" {
          g.release()
        }
      _ => ()
    }
  })
  let _ = app.on_event(win.target(), fn(ev) {
    match ev {
      @moonui.KeyDown(_, kp) => handle_key(g, kp)
      @moonui.KeyUp(_, kp) =>
        if kp.key == "ArrowUp" || kp.key == "w" || kp.key == "W" {
          g.release()
        }
      _ => ()
    }
  })
  // 预排 handoff 回调一次接线：每接上一段就再排一段，引擎声才会一直循环。
  let _ = @native-common.native_audio_on_primed(Some(fn() { eng.reprime() }))
  win.set_content(face)
  win.show()
  println(
    "油门仪表盘已开窗：默认静止在 0；按住油门（或 ↑/W）加速并响起引擎声，松开回落，Esc 退出。",
  )

  // 16ms 一拍：算物理 → 推音频包络 → 变了才重绘。post_animation 用绝对节拍续期，
  // 不用 post_every（那是"干完再等"，节拍会被绘制耗时拖慢）。
  //
  // 为什么"变了才重绘"：静止时指针钉在 0，再按 60fps 重画一张一模一样的表
  // 只会白耗电。这里只认两件事——指针动了、或者踏板按下 / 抬起了。
  let ticker = @moonui.Ticker()
  let mut last = 0
  let mut painted_needle = -1.0
  let mut painted_rev = false
  let _ = app.post_animation(ticker, 16, fn(
    first,
  ) -> Bool raise @moonui.UiError {
    let _ = first
    let now = @native-common.native_time_ms()
    let dt = if last == 0 { 16 } else { now - last }
    last = now
    g.step(dt.to_double())
    eng.pump(g.revving(), g.needle, dt.to_double())
    if g.needle != painted_needle || g.revving() != painted_rev {
      painted_needle = g.needle
      painted_rev = g.revving()
      face.repaint()
    }
    if g.quit {
      let _ = @native-common.native_audio_stop()
      app.quit()
      return false
    }
    true
  })
  app.run()
}
