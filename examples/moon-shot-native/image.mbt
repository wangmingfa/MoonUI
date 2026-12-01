///|
/// 图片分割 / 拼合（`T446`）：长图切成几段、多张图再拼回去。
///
/// 上游 snow-shot 的「图片分割 / 拼合」两个功能。这里只做**纵向**——截图工具
/// 面对的"一张长图要发出去，聊天窗只吃 2000px 高的图"和"拼长截图"，都是纵向
/// 问题；横向切分没有真实场景，不做（不做不写进能力表，免得当成已实现）。
///
/// 两条链都复用的现成件：`slice_png` 裁纵向切片、`stitch_png` 按落点贴回去。
/// 本文件只负责"切几段、每段多高"与"落点怎么算"这两件纯算术。

///|
/// 把高 `h` 切成 `n` 段的高度表。不能整除时**前面几段多一行**（余数从前往后
/// 分），这样任意 `n` 都不会丢行或多行——`split_png` 与 `join_pngs` 的回环
/// 判据靠的就是这条。
pub fn split_bands(h : Int32, n : Int32) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  if h <= 0 || n <= 0 {
    return out
  }
  let base = h / n
  let rem = h % n
  let mut y0 : Int32 = 0
  let mut i : Int32 = 0
  while i < n {
    let hh = if i < rem { base + 1 } else { base }
    if hh <= 0 {
      // n > h：多出来的段是零高，直接不收（宁可少几段也不产出空图）。
      i = i + 1
      continue
    }
    out.push((y0, hh))
    y0 = y0 + hh
    i = i + 1
  }
  out
}

///|
/// 纵向切成 `n` 段。任何一段失败就整体返回空数组（半套切片比没有更糟）。
pub fn split_png(png : Bytes, n : Int32) -> Array[Bytes] {
  let out : Array[Bytes] = []
  let bands = split_bands(png_h(png), n)
  for b in bands {
    let (y0, hh) = b
    let one = slice_png(png, y0, hh)
    if one.length() == 0 {
      return []
    }
    out.push(one)
  }
  out
}

///|
/// 纵向拼合：按顺序首尾相接，再导出成一张。宽度取第一张，宽度不一致的图
/// 照贴（超出部分被裁掉）——如实拼，不做缩放，缩放会让文字糊掉。
pub fn join_pngs(pngs : Array[Bytes]) -> Bytes {
  if pngs.length() == 0 {
    return b""
  }
  let w = png_w(pngs[0])
  if w <= 0 {
    return b""
  }
  let offsets : Array[Int32] = []
  let mut y : Int32 = 0
  let mut total : Int32 = 0
  for p in pngs {
    if png_w(p) <= 0 || png_h(p) <= 0 {
      return b""
    }
    offsets.push(y)
    y = y + png_h(p)
    total = total + png_h(p)
  }
  stitch_png(pngs, offsets, total)
}

///|
/// 分割/拼合会话（`T460`）：应用内入口的状态——切几段、当前叠加的是不是
/// "开启中"。`T446` 的算法早就在（`split_png` / `join_pngs`），但只有环境变量
/// 驱动，用户按不到。这里把"开/关 + 段数"收成一只小结构体，键盘 `S` 开、
/// `+`/`-` 调段数、`Enter` 落盘，走与保存同一条落盘路径（保存目录 + 时间戳）。
///
/// 为什么不复用 `Tool::Spotlight` 的 `s` 快捷键：`s` 已经是聚光灯，工具键在
/// `tool_by_key` 里全局生效，抢了它会让聚光灯按不出来。这里用**修饰键**
/// （⌘S / Ctrl+S），与「打开图片」的 ⌘O 同一族，且不和任何工具键冲突。
pub struct SplitSession {
  mut open : Bool
  /// 切成几段（2..9，`Enter` 时按它切）。
  mut n : Int32
  /// 拼合队列：先分割/另存进来的纵向切片，按加入顺序拼。
  /// 空 = 只做分割；非空 = 分割之后再把这批切片拼回一张（`T446` 的回环）。
  mut parts : Array[Bytes]
}

///|
pub fn SplitSession::new() -> SplitSession {
  SplitSession::{ open: false, n: 3, parts: [], }
}

///|
/// 段数夹到 2..9：1 段等于没切（菜单里没意义，但允许当"只拼合"），10 段以上
/// 单段会矮到不足一行像素，切出来看不清。上限 9 与"数字键 1..9"同口径。
pub fn split_clamp_n(n : Int32) -> Int32 {
  if n < 2 {
    2
  } else if n > 9 {
    9
  } else {
    n
  }
}

///|
/// 面板布局（`T460`）：居中一张窄卡，两行——段数与说明。返回 `[x,y,w,h]`，
/// 与设置/历史面板同一条纪律（画与判共用）。
pub fn split_layout(
  vw : Double,
  vh : Double,
) -> Array[(Double, Double, Double, Double)] {
  let card_w = clampf(vw - 80.0, 360.0, 560.0)
  let row_h = 40.0
  let card_h = row_h * 2.0 + 16.0
  let x0 = (vw - card_w) / 2.0
  let y0 = (vh - card_h) / 2.0
  [
    (x0 + 8.0, y0 + 8.0, card_w - 16.0, row_h),
    (x0 + 8.0, y0 + 8.0 + row_h, card_w - 16.0, row_h),
  ]
}

///|
/// 命中：0 = 段数行（点一下 +1、到 9 回 2），1 = 不动，`None` = 面板外。
pub fn split_hit(vw : Double, vh : Double, x : Double, y : Double) -> Int32? {
  let cells = split_layout(vw, vh)
  let mut i = 0
  while i < cells.length() {
    let (cx, cy, cw, ch) = cells[i]
    if x >= cx && x < cx + cw && y >= cy && y < cy + ch {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
/// 面板里那行段数文字。
pub fn split_row_text(n : Int32, parts : Int32) -> String {
  let tail = if parts > 0 {
    " · 已收 \{parts} 片（Enter 拼合）"
  } else {
    " · Enter 按此段数切分"
  }
  "切分 \{n} 段（点击 / +/- 调整）" + tail
}
