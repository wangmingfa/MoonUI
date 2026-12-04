/// 应用内录屏（`T464`）：`⌘R` / Ctrl+R 起停一段 `RecSession`，录制期间按节拍
/// 抓整屏 PNG 帧，停止时按当前选区裁剪再编码成 GIF 落盘。
///
/// 与无人值守那条（`MOON_SHOT_RECORD_*`，`T445`）的分工：那条是"藏窗 → 抓
/// N 帧 → 落盘 → 退"的脚本化取证，验的是"帧捕获 → 编码"整条链；这一条是
/// 用户手里的交互——起停随时、帧数不定、停止时才知道要裁哪块。编码复用
/// `gif.mbt` 的现成链（零新 ABI）；音频与摄像头仍缺（要新 ABI），不在本条。
///
/// 键位为什么是 ⌘R 而不是台账里写的裸 `R`：`r` 已经是矩形工具的快捷键
/// （`Tool::hotkey`），裸键会让录屏和切工具打架。走修饰键与 ⌘S 分割
/// （`T460`）、⌘P 贴图管理（`T461`）同一族。

///|
/// 录制抓帧的锁定矩形（`T464`）：起录那一刻的选区。
///
/// `x/y/w/h` 是源屏物理像素（喂抓屏 ABI），`out_w/out_h` 是输出（逻辑）像素。
/// 有它 = 每帧只抓这块、帧即最终画面，停止后不用再按选区裁；没有 = 抓整屏，
/// 停止时再裁。录制开始后选区固定（大多数录屏工具的行为）。
pub struct RecCapture {
  x : Int32
  y : Int32
  w : Int32
  h : Int32
  out_w : Int32
  out_h : Int32
}

///|
/// 一段录制会话。帧先攒着（整屏或锁定选区的 PNG，与抓屏 ABI 同口径），
/// 停止时才裁剪编码——录制中不做任何逐像素工作，节拍回调里只有一次抓屏。
pub struct RecSession {
  /// 攒到的整屏 PNG 帧。尺寸以第一帧为准，尺寸不一致的帧编码时被跳过
  /// （与无人值守那条同一纪律）。
  frames : Array[Bytes]
  /// 起录时刻（`native_time_ms` 口径），状态栏计时从它算。
  start_ms : Int32
  /// 上一帧抓到的时刻。节拍按"距上一帧 ≥ interval"判断，而不是帧数。
  mut last_ms : Int32
  /// 帧间隔（毫秒）。与无人值守默认同一档：250ms ≈ 4fps，GIF 延时写
  /// interval/10（百分之一秒），抖动只影响观感。
  interval : Int32
  /// 抓帧时的像素/点比（`T464` 录屏提速）：Retina 起录时按逻辑分辨率抓，
  /// 这里是 2；平台不支持缩放抓屏时回落 1（整尺寸）。停止编码时用它把
  /// 选区（逻辑点）换算成帧内像素，而不是再乘一次屏幕 scale。
  mut ds : Int32
  /// 锁定的抓帧矩形（`T464`）：`None` = 整屏抓、停止时按选区裁。
  mut cap : RecCapture?
  /// GIF 录制中的增量编码（`T464`）：每帧压好的 LZW 块。`pre_on` = 锁定选区
  /// + GIF 格式；任一帧压不出来就置 `pre_err`，停止时回落整批编码。
  pre_blocks : Array[Bytes]
  mut pre_on : Bool
  mut pre_err : Bool
}

///|
/// 会话的默认帧间隔。起名给 main 与测试共用，免得两处各写一个 250。
pub const REC_INTERVAL_MS : Int32 = 250

///|
/// 新会话。`now` 由调用方给（`native_time_ms`），本文件不做时钟。
pub fn RecSession::new(now : Int32) -> RecSession {
  RecSession::{
    frames: [],
    start_ms: now,
    last_ms: now,
    interval: REC_INTERVAL_MS,
    ds: 1,
    cap: None,
    pre_blocks: [],
    pre_on: false,
    pre_err: false,
  }
}

///|
/// 把一帧紧打包 RGBA（宽 w 高 h）裁出 `(x, y)` 起 `cw × ch` 的一块。
///
/// 录屏的"只录选区"就是它：帧是整屏，选区是屏内一块物理矩形。夹进图内
/// （贴边选区可能多出一格）与 `region_px` 同一条纪律；裁不出的（空帧、
/// 越界到没得裁）返回空包，调用方如实跳过。逐行拷贝，不逐像素。
pub fn crop_rgba(
  rgba : Bytes,
  w : Int32,
  h : Int32,
  x : Int32,
  y : Int32,
  cw : Int32,
  ch : Int32,
) -> Bytes {
  if w <= 0 || h <= 0 || cw <= 0 || ch <= 0 || x >= w || y >= h {
    return b""
  }
  // 声明的尺寸与实际字节数对不上（截断的帧 / 空包）：按空包处理，不越界读。
  if rgba.length() < w * h * 4 {
    return b""
  }
  let x0 = if x < 0 { 0 } else { x }
  let y0 = if y < 0 { 0 } else { y }
  let x1 = if x + cw > w { w } else { x + cw }
  let y1 = if y + ch > h { h } else { y + ch }
  if x1 - x0 <= 0 || y1 - y0 <= 0 {
    return b""
  }
  let ow = x1 - x0
  let oh = y1 - y0
  let row = ow * 4
  let out : Array[Byte] = []
  let mut oy = 0
  while oy < oh {
    let mut i = 0
    let src_at = (y0 + oy) * w * 4 + x0 * 4
    while i < row {
      out.push(rgba[src_at + i])
      i = i + 1
    }
    oy = oy + 1
  }
  Bytes::from_array(out)
}

///|
/// 2×2 盒式平均降采样（`T464`）：Retina 上抓到的帧是物理像素，整屏录屏
/// 按逻辑分辨率落盘——体积约为原来的 1/4，编码也快约 4 倍。奇数边用最后
/// 一行/列补齐。坏输入返回空包。
pub fn downscale_rgba2x(rgba : Bytes, w : Int32, h : Int32) -> Bytes {
  if w <= 0 || h <= 0 || rgba.length() < w * h * 4 {
    return b""
  }
  let ow = (w + 1) / 2
  let oh = (h + 1) / 2
  // 预分配 + 下标写：原来逐字节 `push` 要一路扩容并做边界检查，全屏一帧
  // 一千多万次 push 是录屏编码里最重的一段。固定长度后每次只做一次检查。
  let out : Array[Byte] = Array::make(ow * oh * 4, 0)
  let mut oy = 0
  while oy < oh {
    let sy0 = oy * 2
    let sy1 = if sy0 + 1 < h { sy0 + 1 } else { h - 1 }
    let mut ox = 0
    while ox < ow {
      let sx0 = ox * 2
      let sx1 = if sx0 + 1 < w { sx0 + 1 } else { w - 1 }
      let a = (sy0 * w + sx0) * 4
      let b = (sy0 * w + sx1) * 4
      let c = (sy1 * w + sx0) * 4
      let d = (sy1 * w + sx1) * 4
      let at = (oy * ow + ox) * 4
      let mut k = 0
      while k < 4 {
        let sum = rgba[a + k].to_int() +
          rgba[b + k].to_int() +
          rgba[c + k].to_int() +
          rgba[d + k].to_int()
        out[at + k] = (sum / 4).to_byte()
        k = k + 1
      }
      ox = ox + 1
    }
    oy = oy + 1
  }
  Bytes::from_array(out)
}

///|
/// 解码 PNG 时直接按 `1/ds` 原生缩放，再按输出坐标裁出 `(x, y)` 起 `ow×oh`。
///
/// 比"整帧解成 RGBA → 纯 MoonBit 裁剪 → 纯 MoonBit 降采样"少回读 3/4 的
/// 像素；`ds > 1`（Retina 整屏）时编码单帧的主要开销就从这条路上消失了。
/// 缩放交给平台画布（CG / GDI+ / cairo），本函数只做一块矩形回读。
pub fn frame_rgba_scaled(
  png : Bytes,
  ds : Int32,
  x : Int32,
  y : Int32,
  ow : Int32,
  oh : Int32,
) -> Bytes {
  let fw = png_w(png)
  let fh = png_h(png)
  if fw <= 0 || fh <= 0 || ds <= 0 || ow <= 0 || oh <= 0 {
    return b""
  }
  let sw = (fw + ds - 1) / ds
  let sh = (fh + ds - 1) / ds
  if ow > sw || oh > sh {
    return b""
  }
  let mut sx = x / ds
  let mut sy = y / ds
  if sx < 0 {
    sx = 0
  }
  if sy < 0 {
    sy = 0
  }
  if sx > sw - ow {
    sx = sw - ow
  }
  if sy > sh - oh {
    sy = sh - oh
  }
  let c = @native-common.canvas_create() catch { _ => return b"" }
  @native-common.canvas_begin_frame(c, sw, sh) catch {
    _ => {
      @native-common.canvas_destroy(c) catch {
        _ => ()
      }
      return b""
    }
  }
  let mut drawn = true
  @native-common.canvas_draw_image_upright(c, png, 0, 0, sw, sh) catch {
    _ => drawn = false
  }
  @native-common.canvas_end_frame(c) catch {
    _ => ()
  }
  let rgba = if drawn {
    @native-common.canvas_read_region(c, sx, sy, ow, oh, 1)
  } else {
    b""
  }
  @native-common.canvas_destroy(c) catch {
    _ => ()
  }
  rgba
}

///|
/// 逐字节相等。录屏去重靠它判断"这一拍画面与上一帧完全相同"（静态画面
/// 不重复编码，省体积也省编码时间）。
pub fn rgba_equal(a : Bytes, b : Bytes) -> Bool {
  // `Bytes` 的 Eq 是内建整块比较（编译到 memcmp 一类），比 MoonBit 里
  // 逐字节循环快一个量级——录屏每帧都要拿一整屏和上一帧比。
  a == b
}

///|
/// 把帧数组就地翻成时间正序。
///
/// 录制时按时序 `push`，编码时从尾部 `pop`（O(1)，且天然是"后进先出"的
/// 栈）。不翻一下就是**倒放**：成片从最后一拍放到第一拍，去重时"与上一帧
/// 相同就延长上一帧时长"也会并到时间上更晚的那一帧上。翻在停止那一步做一次，
/// 编码循环其余部分不用改。
pub fn rev_frames(frames : Array[Bytes]) -> Unit {
  let mut i = 0
  let mut j = frames.length() - 1
  while i < j {
    let t = frames[i]
    frames[i] = frames[j]
    frames[j] = t
    i = i + 1
    j = j - 1
  }
}

///|
/// 状态栏的录制计时文案：秒 → `m:ss`。上限只有显示层面的——录到 999 分钟
/// 也只是字符串长一点，不截断。负值（时钟回拨）按 0 计。
pub fn rec_label(elapsed_ms : Int32) -> String {
  let mut s = (elapsed_ms / 1000).to_int()
  if s < 0 {
    s = 0
  }
  let sec = s % 60
  let pad = if sec < 10 { "0" } else { "" }
  "\{s / 60}:\{pad}\{sec}"
}

///|
/// 录制浮条的尺寸（逻辑点）：红点 + 「录制中 m:ss」+ 右侧「停止」。
pub fn rec_hud_size() -> (Double, Double) {
  (176.0, 34.0)
}

///|
/// 浮条右侧「停止」块的矩形（画与判共用）：贴右边，上下各留 6。
pub fn rec_hud_stop() -> (Double, Double, Double, Double) {
  let (w, h) = rec_hud_size()
  (w - 56.0, 6.0, 48.0, h - 12.0)
}

///|
/// 浮条的落点（相对所选屏左上角）。
///
/// 先贴着选区**外侧**放：下 → 上 → 右 → 左，都放不下（选区几乎铺满屏）才
/// 退到屏幕顶部居中。贴外侧放有一个额外好处：锁定选区录制时帧里只有选区，
/// 浮条在选区外就天然不会被拍进成片（mac 另有窗口排除，双保险）。
pub fn rec_hud_pos(
  region : Rect?,
  sw : Double,
  sh : Double,
) -> (Double, Double) {
  let (w, h) = rec_hud_size()
  let m = 8.0
  let cx = maxf(m, (sw - w) / 2.0)
  match region {
    None => (cx, m)
    Some(r) => {
      let rw = r.x1 - r.x0
      let rh = r.y1 - r.y0
      if rw <= 0.0 || rh <= 0.0 {
        return (cx, m)
      }
      let x = clampf(r.x0, m, maxf(m, sw - w - m))
      let y = clampf(r.y0, m, maxf(m, sh - h - m))
      // 下方
      if r.y1 + m + h <= sh - m {
        return (x, r.y1 + m)
      }
      // 上方
      if r.y0 - m - h >= m {
        return (x, r.y0 - m - h)
      }
      // 右侧
      if r.x1 + m + w <= sw - m {
        return (r.x1 + m, y)
      }
      // 左侧
      if r.x0 - m - w >= m {
        return (r.x0 - m - w, y)
      }
      // 选区铺满屏：贴顶居中。
      (cx, m)
    }
  }
}
