///|
/// 滚动长截图（`T444`）：连续抓屏 → 相邻两帧的重叠区匹配 → 拼成一张长图。
///
/// 分工和边界先说清楚：
/// - **本文件能做到的**：给一串帧（PNG bytes），算出每帧在长图里的纵向落点，
///   再把它们真的拼成一张 PNG。整条链是纯 MoonBit + 既有 canvas ABI
///   （`canvas_read_region` / `canvas_draw_image_upright` / `canvas_export_png`），
///   **零新 ABI**。
/// - **本文件做不到的**：替用户去"滚动那只被截的应用"。上游 snow-shot 靠跨应用
///   的滚轮注入 / 全局滚轮监听；MoonUI 没有这两个 ABI（`T98①` 的
///   `send_mouse_in_window` 只能把合成滚轮投给**我们自己的**控件，且 mac 半的
///   注释写明 NSScrollView 不会真消费它；`T181` 的全局热键只有三颗写死的命令
///   码）。所以本轮的形态是"帧由外部给（真抓屏帧 / 磁盘上的帧）"，算法与渲染
///   这两段是成品，驱动那半边见 TODO 的边界段。
///
/// 匹配口径（为什么不是 ORB / 相位相关）：截图滚动拼接只有纵向位移一维，两帧
/// 是同一块内容沿 y 平移，逐行签名 + 区间比对就够，而且**能给出确定性的读数**
/// （重叠多少行、哪一帧是重复帧），比特征点法更适合当判据。签名只取 32 列灰度，
/// 一行 32 个 Int32，1000 行的帧也就 32k 字节——比整帧像素少三个数量级。

///|
/// 每行取多少个采样列（灰度）。
pub fn scroll_cols() -> Int32 {
  32
}

///|
/// 单列灰度差的容忍值（0..255）。真机抓屏有抗锯齿/半透明合成带来的 1~3 级抖动，
/// 10 留了余量又不会把"不同的两行内容"判成一样（文字行之间的差远大于 10）。
pub fn scroll_tol() -> Int32 {
  10
}

///|
/// 最少认多少行重叠。太少会把"恰好同色的几行"当锚点（比如两条纯色分隔带），
/// 8 行在常见行高下已经包含至少一段文字或一条边框。
pub fn scroll_min_overlap() -> Int32 {
  8
}

///|
/// 长图高度上限（物理像素）。2560 宽 × 12000 高 ≈ 123MB 的 RGBA 位图；再高
/// 就是一张评审图工具自己都打不开的图。超出的帧**整帧丢弃**（不做像素级截断，
/// 截一半的帧在图上是一条明显断线），`StitchPlan::truncated` 如实置位。
pub fn scroll_max_height() -> Int32 {
  12000
}

///|
/// 从一张紧打包的 RGBA 位图（`canvas_read_region(..., block=1)` 的输出，每像素
/// 4 字节、行优先、无行尾填充）取逐行签名：每行 `cols` 个均匀分布的采样列的
/// 灰度（`(3r+6g+b)/10`），按行拼成一个扁平数组（第 r 行在第 `r*cols` 起）。
///
/// 为什么用灰度而不是 RGB 三通道：三通道让签名大 3 倍、比对慢 3 倍，而滚动拼接
/// 要的是"这两行是不是同一块内容"，亮度结构已经足够；颜色只在渲染时保留（渲染
/// 走的是原 PNG，不经过签名）。
pub fn sig_build(
  rgba : Bytes,
  w : Int32,
  h : Int32,
  cols : Int32,
) -> Array[Int32] {
  if w <= 0 ||
    h <= 0 ||
    cols <= 0 ||
    rgba.length() < w.to_int() * h.to_int() * 4 {
    return []
  }
  let out = Array::make(h.to_int() * cols.to_int(), 0)
  let mut r = 0
  while r < h.to_int() {
    let mut i = 0
    while i < cols.to_int() {
      // 采样列均匀铺满 [0, w)：cols == 1 时取正中，否则按比例取。
      let wi = w.to_int()
      let ci = cols.to_int()
      let x = if ci == 1 { wi / 2 } else { i * (wi - 1) / (ci - 1) }
      let off = (r * wi + x) * 4
      let rr = rgba[off].to_int()
      let g = rgba[off + 1].to_int()
      let b = rgba[off + 2].to_int()
      // alpha 0（全透明）按 0 记：画布读回里它三个通道都是 0，这里显式收口，
      // 免得以后哪一半把透明像素填成别的东西。
      let lum = if rgba[off + 3].to_int() == 0 {
        0
      } else {
        (rr * 3 + g * 6 + b) / 10
      }
      out[r * ci + i] = lum
      i = i + 1
    }
    r = r + 1
  }
  out
}

///|
/// 签名里有几行（签名不是 cols 的整数倍时按整行取，多出来的丢掉）。
pub fn sig_rows(sig : Array[Int32], cols : Int32) -> Int32 {
  if cols <= 0 {
    return 0
  }
  sig.length() / cols
}

///|
/// 两行签名的平均绝对差。
fn row_distance(
  a : Array[Int32],
  a_base : Int32,
  b : Array[Int32],
  b_base : Int32,
  cols : Int32,
) -> Int32 {
  let mut sum = 0
  let mut i = 0
  while i < cols {
    let d = a[a_base + i] - b[b_base + i]
    let ad = if d < 0 { -d } else { d }
    sum = sum + ad
    i = i + 1
  }
  sum / cols
}

///|
/// 一段区间里有没有"结构"：相邻两行的差至少有一处超过 `tol`。
///
/// 纯色区域（桌面背景、空白页边）上任意两行都一模一样，拿它当锚点会让
/// "重叠多少行"变成随便取——必须拒绝。判据只看区间内部，不看区间外。
pub fn region_informative(
  sig : Array[Int32],
  cols : Int32,
  r0 : Int32,
  n : Int32,
  tol : Int32,
) -> Bool {
  if n < 2 {
    return false
  }
  let mut i = 1
  while i < n {
    if row_distance(sig, (r0 + i) * cols, sig, (r0 + i - 1) * cols, cols) > tol {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// 找相邻两帧的纵向重叠行数：`next` 的头 `ov` 行与 `prev` 的尾 `ov` 行逐行匹配。
///
/// 从**最大的重叠**往小试（滚动距离越小重叠越大，先命中即是当前滚动步长下的
/// 真值），命中区间还必须是"有结构"的（见 `region_informative`）。
///
/// 返回 `Some(ov)`（`ov` 在 `[min_ov, max_ov]` 内）；没有可信重叠返回 `None`，
/// 调用方按"直接接下去"处理。`ov == prev 行数` 表示两帧内容完全相同（没滚动），
/// 调用方据此跳过这一帧。
pub fn find_overlap(
  prev : Array[Int32],
  next : Array[Int32],
  cols : Int32,
  min_ov : Int32,
  max_ov : Int32,
  tol : Int32,
) -> Int32? {
  let hp = sig_rows(prev, cols)
  let hn = sig_rows(next, cols)
  if hp <= 0 || hn <= 0 {
    return None
  }
  let mut hi = max_ov
  let cap = if hp < hn { hp } else { hn }
  if hi > cap {
    hi = cap
  }
  let mut ov = hi
  while ov >= min_ov {
    let mut ok = true
    let mut i = 0
    while i < ov {
      if row_distance(prev, (hp - ov + i) * cols, next, i * cols, cols) > tol {
        ok = false
        break
      }
      i = i + 1
    }
    if ok && region_informative(next, cols, 0, ov, tol) {
      return Some(ov)
    }
    ov = ov - 1
  }
  None
}

///|
/// 拼接计划：每帧在长图里的纵向落点 + 总高 + 读数。
///
/// `offsets` 只含**被保留**的帧（重复帧与超上限之后的帧不在里面），长度可能小于
/// 输入帧数；`matched` / `appended` / `dups` / `truncated` 是给读数的账本。
pub(all) struct StitchPlan {
  offsets : Array[Int32]
  total_h : Int32
  /// 靠重叠匹配接上去的帧数。
  matched : Int32
  /// 没有可信重叠、直接接在下面的帧数（图里会有一条接缝，如实计数）。
  appended : Int32
  /// 与上一帧完全相同、被跳过的帧数（没滚动 / 抓屏重复）。
  dups : Int32
  /// 撞上 `max_h` 被丢掉的帧数。
  truncated : Bool
}

///|
/// 算拼接计划。`sigs` 是逐帧签名（同一 `cols`）。
///
/// 落点规则：
/// - 有重叠 `ov` → 本帧顶 = 上一帧顶 + 上一帧高 - `ov`；
/// - 无重叠 → 本帧顶 = 上一帧底（衔接处不丢像素，也不猜）；
/// - 完全相同（`ov >= 上一帧高`）→ 跳过（落点不变）；
/// - 本帧放进去会超过 `max_h` → 从这一帧起全部丢弃，`truncated = true`。
pub fn stitch_plan(
  sigs : Array[Array[Int32]],
  cols : Int32,
  min_ov : Int32,
  max_ov : Int32,
  tol : Int32,
  max_h : Int32,
) -> StitchPlan {
  let offsets : Array[Int32] = []
  if sigs.length() == 0 {
    return StitchPlan::{
      offsets,
      total_h: 0,
      matched: 0,
      appended: 0,
      dups: 0,
      truncated: false,
    }
  }
  let h0 = sig_rows(sigs[0], cols)
  if h0 <= 0 {
    return StitchPlan::{
      offsets,
      total_h: 0,
      matched: 0,
      appended: 0,
      dups: 0,
      truncated: false,
    }
  }
  offsets.push(0)
  let mut prev_top = 0
  let mut prev_h = h0
  let mut matched = 0
  let mut appended = 0
  let mut dups = 0
  let mut truncated = false
  let mut i = 1
  while i < sigs.length() {
    let sig = sigs[i]
    let h = sig_rows(sig, cols)
    if h <= 0 {
      // 空签名（空帧 / 解码失败）不占位，也不打断链。
      i = i + 1
      continue
    }
    // 上限至少放到 `prev_h`：只有能试到"整帧相同"那一档，重复帧才认得出
    // （否则 `ov` 永远小于 `prev_h`，没滚动的帧会被当成"重叠了一点点"重复贴）。
    let mo = if max_ov > prev_h { max_ov } else { prev_h }
    match find_overlap(sigs[i - 1], sig, cols, min_ov, mo, tol) {
      Some(ov) =>
        if ov >= prev_h {
          // 整帧被上一帧包含 = 内容没变（或往回滚了）：跳过，不重复贴。
          dups = dups + 1
        } else {
          let top = prev_top + prev_h - ov
          if top + h > max_h {
            truncated = true
            break
          }
          offsets.push(top)
          matched = matched + 1
          prev_top = top
          prev_h = h
        }
      None => {
        let top = prev_top + prev_h
        if top + h > max_h {
          truncated = true
          break
        }
        offsets.push(top)
        appended = appended + 1
        prev_top = top
        prev_h = h
      }
    }
    i = i + 1
  }
  StitchPlan::{
    offsets,
    total_h: prev_top + prev_h,
    matched,
    appended,
    dups,
    truncated,
  }
}

///|
/// PNG 的宽（IHDR 16..19 大端）；不是 PNG 或太短返回 0。
pub fn png_w(png : Bytes) -> Int32 {
  if png.length() < 24 {
    return 0
  }
  (png[16].to_int() << 24) |
  (png[17].to_int() << 16) |
  (png[18].to_int() << 8) |
  png[19].to_int()
}

///|
/// PNG 的高（IHDR 20..23 大端）。
pub fn png_h(png : Bytes) -> Int32 {
  if png.length() < 24 {
    return 0
  }
  (png[20].to_int() << 24) |
  (png[21].to_int() << 16) |
  (png[22].to_int() << 8) |
  png[23].to_int()
}

///|
/// 把帧按计划真的拼成一张 PNG。**不 raise**：任何一步失败返回空 `Bytes`
/// （与 `canvas_export_png` 同一口径，调用方按"空 = 没结果"处理）。
///
/// 只贴 `min(offsets.length, pngs.length)` 帧——计划里被丢弃（截断/重复）的帧
/// 本来就不该出现在图上。宽取第一帧的宽度，各帧都按自己的真实尺寸贴（宽度
/// 不一致时由画布自己裁；真机同一块屏抓的帧宽度必然一致）。
pub fn stitch_png(
  pngs : Array[Bytes],
  offsets : Array[Int32],
  total_h : Int32,
) -> Bytes {
  if pngs.length() == 0 || offsets.length() == 0 || total_h <= 0 {
    return b""
  }
  let w = png_w(pngs[0])
  if w <= 0 {
    return b""
  }
  let cap = scroll_max_height()
  let hh : Int32 = if total_h > cap { cap } else { total_h }
  let c = @native-common.canvas_create() catch { _ => return b"" }
  @native-common.canvas_begin_frame(c, w, hh) catch {
    _ => {
      @native-common.canvas_destroy(c) catch {
        _ => ()
      }
      return b""
    }
  }
  // 画布底色是不透明的黑：长图里没有内容的地方是黑边而不是"透明洞"，导出 PNG
  // 的 alpha 也统一 255（截图工具的下游应用一般不当透明图看）。
  @native-common.canvas_fill_rect(c, 0, 0, w, hh, rgb=0, alpha=255) catch {
    _ => ()
  }
  let mut i = 0
  while i < offsets.length() && i < pngs.length() {
    let png = pngs[i]
    let pw = png_w(png)
    let ph = png_h(png)
    if pw > 0 && ph > 0 {
      // 正立贴（`T430` 契约）：输出 PNG 第 r 行 = 源帧第 r 行。失败就跳过这一帧，
      // 不让一帧坏图拖垮整张长图。
      @native-common.canvas_draw_image_upright(c, png, 0, offsets[i], pw, ph) catch {
        _ => ()
      }
    }
    i = i + 1
  }
  @native-common.canvas_end_frame(c) catch {
    _ => {
      @native-common.canvas_destroy(c) catch {
        _ => ()
      }
      return b""
    }
  }
  let out = @native-common.canvas_export_png(c, 0, 0, w, hh)
  @native-common.canvas_destroy(c) catch {
    _ => ()
  }
  out
}

///|
/// 一帧的签名：解码 PNG → 读回 RGBA → 取签名 → 销毁临时画布。
///
/// 分出来是因为 `main.mbt` 的演示链与判据都要这一步，而它们各自只有 PNG bytes，
/// 不该各自记得"创建/开帧/贴图/关帧/读区/销毁"这六步。
pub fn sig_of_png(png : Bytes, cols : Int32) -> Array[Int32] {
  let w = png_w(png)
  let h = png_h(png)
  if w <= 0 || h <= 0 {
    return []
  }
  let c = @native-common.canvas_create() catch { _ => return [] }
  @native-common.canvas_begin_frame(c, w, h) catch {
    _ => {
      @native-common.canvas_destroy(c) catch {
        _ => ()
      }
      return []
    }
  }
  let mut drawn = true
  @native-common.canvas_draw_image_upright(c, png, 0, 0, w, h) catch {
    _ => drawn = false
  }
  @native-common.canvas_end_frame(c) catch {
    _ => ()
  }
  let rgba = if drawn {
    @native-common.canvas_read_region(c, 0, 0, w, h, 1)
  } else {
    b""
  }
  @native-common.canvas_destroy(c) catch {
    _ => ()
  }
  sig_build(rgba, w, h, cols)
}

///|
/// 从一张 PNG 里裁出一条纵向切片（正立、不缩放）：`y0` 起 `h` 行。
///
/// 演示 / 判据用——把一张**真抓到的**整屏图切成几条互相重叠的切片，再喂给
/// `stitch_plan` + `stitch_png`，就能在不需要"驱动别人滚动"的前提下证明拼接
/// 链在真像素上是对的。失败返回空包。
pub fn slice_png(png : Bytes, y0 : Int32, h : Int32) -> Bytes {
  let w = png_w(png)
  let ih = png_h(png)
  if w <= 0 || ih <= 0 || h <= 0 || y0 < 0 || y0 + h > ih {
    return b""
  }
  let c = @native-common.canvas_create() catch { _ => return b"" }
  @native-common.canvas_begin_frame(c, w, ih) catch {
    _ => {
      @native-common.canvas_destroy(c) catch {
        _ => ()
      }
      return b""
    }
  }
  let mut drawn = true
  @native-common.canvas_draw_image_upright(c, png, 0, 0, w, ih) catch {
    _ => drawn = false
  }
  let out = if drawn {
    @native-common.canvas_end_frame(c) catch {
      _ => drawn = false
    }
    if drawn {
      @native-common.canvas_export_png(c, 0, y0, w, h)
    } else {
      b""
    }
  } else {
    b""
  }
  @native-common.canvas_destroy(c) catch {
    _ => ()
  }
  out
}

///|
/// 两张 PNG 的像素比对读数（回环判据用）。
pub(all) struct PngDiff {
  compared : Int32
  mismatched : Int32
}

///|
/// 逐像素比两张 PNG 的公共区域，单通道差超过 `tol` 记一次不匹配。
///
/// 为什么要有 "./ 容许 tol"：抓屏图经过一次 PNG 编解码的往返，色值会有 ±1 的
/// 量化差；tol=3 足以区分"同一块内容"与"错位的内容"，又不至于把量化误差
/// 当失败。
pub fn png_diff(a : Bytes, b : Bytes, tol : Int32) -> PngDiff {
  let aw = png_w(a)
  let ah = png_h(a)
  let bw = png_w(b)
  let bh = png_h(b)
  let w = if aw < bw { aw } else { bw }
  let h = if ah < bh { ah } else { bh }
  if w <= 0 || h <= 0 {
    return PngDiff::{ compared: 0, mismatched: 0, }
  }
  let ca = @native-common.canvas_create() catch {
    _ => return PngDiff::{ compared: 0, mismatched: 0, }
  }
  let cb = @native-common.canvas_create() catch {
    _ => {
      @native-common.canvas_destroy(ca) catch {
        _ => ()
      }
      return PngDiff::{ compared: 0, mismatched: 0, }
    }
  }
  let ra = read_upright(ca, a, aw, ah)
  let rb = read_upright(cb, b, bw, bh)
  @native-common.canvas_destroy(ca) catch {
    _ => ()
  }
  @native-common.canvas_destroy(cb) catch {
    _ => ()
  }
  if ra.length() == 0 || rb.length() == 0 {
    return PngDiff::{ compared: 0, mismatched: 0, }
  }
  let mut mismatched = 0
  let mut compared = 0
  let mut y = 0
  while y < h {
    let mut x = 0
    while x < w {
      let oa = (y * aw + x) * 4
      let ob = (y * bw + x) * 4
      let mut bad = false
      let mut k = 0
      while k < 3 {
        let d = ra[oa + k].to_int() - rb[ob + k].to_int()
        let ad = if d < 0 { -d } else { d }
        if ad > tol {
          bad = true
        }
        k = k + 1
      }
      if bad {
        mismatched = mismatched + 1
      }
      compared = compared + 1
      x = x + 1
    }
    y = y + 1
  }
  PngDiff::{ compared, mismatched, }
}

///|
/// 把一张 PNG 正立解进临时画布并读回紧打包 RGBA；失败返回空包。
fn read_upright(
  c : @native-common.Canvas,
  png : Bytes,
  w : Int32,
  h : Int32,
) -> Bytes {
  @native-common.canvas_begin_frame(c, w, h) catch {
    _ => return b""
  }
  let mut drawn = true
  @native-common.canvas_draw_image_upright(c, png, 0, 0, w, h) catch {
    _ => drawn = false
  }
  @native-common.canvas_end_frame(c) catch {
    _ => drawn = false
  }
  if !drawn {
    return b""
  }
  @native-common.canvas_read_region(c, 0, 0, w, h, 1)
}

///|
/// 演示 / 取证用的整条回环：把 `png` 切成 `n` 条互相重叠的切片 → 算计划 →
/// 拼回去 → 与源图逐像素比对。返回 `(plan, stitched, diff)`；切不出帧时
/// `stitched` 为空。
///
/// 为什么这里切自己而不是等外部喂帧：本机没有"驱动别的应用滚动"的 ABI（见
/// 文件头注）。切一张真抓屏图再拼回来，验的是**同一套**签名/匹配/贴图代码在
/// **真像素**上的正确性——唯一没验的是"帧从滚动中来"，那一半如实留在边界里。
pub fn scroll_selftest(
  png : Bytes,
  n : Int32,
  cols : Int32,
) -> (StitchPlan, Bytes, PngDiff) {
  let w = png_w(png)
  let h = png_h(png)
  let empty_plan = StitchPlan::{
    offsets: [],
    total_h: 0,
    matched: 0,
    appended: 0,
    dups: 0,
    truncated: false,
  }
  let empty_diff = PngDiff::{ compared: 0, mismatched: 0, }
  if w <= 0 || h < 16 || n < 2 {
    return (empty_plan, b"", empty_diff)
  }
  // 切片高 = 半屏；步长 = 切片高 - 重叠，重叠取切片高的 1/4（至少 8 行，
  // 正好是匹配器的下限）。
  let slice_h = h / 2
  let mut overlap = slice_h / 4
  if overlap < scroll_min_overlap() {
    overlap = scroll_min_overlap()
  }
  if slice_h <= overlap + 1 {
    return (empty_plan, b"", empty_diff)
  }
  let step = slice_h - overlap
  let frames : Array[Bytes] = []
  let sigs : Array[Array[Int32]] = []
  let mut i = 0
  while i < n {
    let y0 = i * step
    if y0 + slice_h > h {
      break
    }
    let f = slice_png(png, y0, slice_h)
    if f.length() == 0 {
      break
    }
    frames.push(f)
    sigs.push(sig_of_png(f, cols))
    i = i + 1
  }
  if frames.length() < 2 {
    return (empty_plan, b"", empty_diff)
  }
  let plan = stitch_plan(
    sigs,
    cols,
    scroll_min_overlap(),
    slice_h - 1,
    scroll_tol(),
    scroll_max_height(),
  )
  let out = stitch_png(frames, plan.offsets, plan.total_h)
  let diff = if out.length() > 0 { png_diff(out, png, 3) } else { empty_diff }
  (plan, out, diff)
}
