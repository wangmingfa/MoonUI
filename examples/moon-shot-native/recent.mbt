///|
/// 截图历史（`T457`）：上游 snow-shot 的 `screenshotHistory*` 一族里最实的一块
/// ——"历史列表 + 历史再编辑"。
///
/// 不建数据库、不扫目录：历史就是保存目录里的一份索引文件（每存一张追加一行，
/// 上限 50 行），每一行存"时间 / 宽 / 高 / 绝对路径"。理由有三：
/// ①只靠 `Fs::read_text` / `write_text_atomic`，零新 ABI，也不需要目录行走
/// （那只盒子在 example 里没注入，`Fs::walk` 恒返回空）；
/// ②路径是绝对路径，历史跟着保存目录走，用户换了目录看到的自然就是那边的历史；
/// ③索引坏掉最多丢历史，丢不了图——图本身还是普通 PNG 躺在目录里。
///
/// 本文件只放纯策略：行格式的解析/序列化、插入去重与截断、面板布局与命中。
/// 读写盘与"点了就换底图"在 `main.mbt`。

///|
/// 一条历史：保存时间戳（与文件名同一口径）、图像宽高（重新编辑时先知道尺寸）、
/// 绝对路径。
pub struct RecentEntry {
  stamp : String
  w : Int32
  h : Int32
  path : String
}

///|
/// 历史上限。50 条足够覆盖"今天补发的一张图"，再多的列表也没人翻——面板只
/// 画得下 8 行，剩下的靠目录本身。
pub const RECENT_CAP : Int32 = 50

///|
/// 单行序列化：`stamp\tw\th\tpath`。制表符作分隔是因为路径里几乎不可能出现
/// 它（空格、中文、`=` 都常见，`\t` 不会），而且人用编辑器看也能对齐。
pub fn RecentEntry::to_line(self : RecentEntry) -> String {
  self.stamp +
  "\t" +
  self.w.to_string() +
  "\t" +
  self.h.to_string() +
  "\t" +
  self.path
}

///|
/// 解析整份索引。坏行（字段不足、宽高不是数）**跳过**而不是整份作废：索引是
/// 追加写的，最后一行被截断是常态，不该因此看不见前面的历史。
///
/// 路径里允许再有 `\t`（理论上），所以第 4 段起拼回去。
pub fn recent_parse(text : String) -> Array[RecentEntry] {
  let out : Array[RecentEntry] = []
  for raw in text.split("\n") {
    let line = raw.trim().to_owned()
    if line.length() == 0 || line.has_prefix("#") {
      continue
    }
    let parts = line.split("\t").collect()
    if parts.length() < 4 {
      continue
    }
    let w = (@string.from_str(parts[1].trim()[:]) : Int32) catch { _ => -1 }
    let h = (@string.from_str(parts[2].trim()[:]) : Int32) catch { _ => -1 }
    let mut pi = 3
    let mut path = parts[3].to_owned()
    while pi + 1 < parts.length() {
      path = path + "\t" + parts[pi + 1].to_owned()
      pi = pi + 1
    }
    let stamp = parts[0].trim().to_owned()
    if w <= 0 || h <= 0 || path.trim().length() == 0 || stamp.length() == 0 {
      continue
    }
    out.push(RecentEntry::{ stamp, w, h, path: path.trim().to_owned(), })
  }
  out
}

///|
/// 整份序列化：一行一条，末尾留换行（追加写时不用再补）。
pub fn recent_to_text(entries : Array[RecentEntry]) -> String {
  let mut s = "# moon-shot 截图历史（T457）：stamp\tw\th\tpath\n"
  for e in entries {
    s = s + e.to_line() + "\n"
  }
  s
}

///|
/// 插入一条（最新的在最前）：同一路径先剔掉再插（重存同一张不产生两条），
/// 超出上限从**尾部**截断。返回新数组，不改入参——判据直接喂数组验。
pub fn recent_add(
  entries : Array[RecentEntry],
  e : RecentEntry,
  cap : Int32,
) -> Array[RecentEntry] {
  let out : Array[RecentEntry] = [e]
  for old in entries {
    if old.path != e.path && out.length() < cap {
      out.push(old)
    }
  }
  out
}

///|
/// 面板布局：居中一张卡，每行 40pt，最多画 8 行（`RECENT_ROWS_VISIBLE`）；
/// 条数少于 8 时卡片按实际条数收缩。返回 `[x,y,w,h]`，与设置面板同一条纪律
/// ——画与判共用这一份坐标。
pub const RECENT_ROWS_VISIBLE : Int32 = 8

///|
pub fn recent_layout(
  vw : Double,
  vh : Double,
  n : Int32,
) -> Array[(Double, Double, Double, Double)] {
  let rows = if n < RECENT_ROWS_VISIBLE { n } else { RECENT_ROWS_VISIBLE }
  let out : Array[(Double, Double, Double, Double)] = []
  if rows <= 0 {
    return out
  }
  let card_w = clampf(vw - 80.0, 380.0, 620.0)
  let row_h = 40.0
  let card_h = row_h * rows.to_double() + 16.0
  let x0 = (vw - card_w) / 2.0
  let y0 = (vh - card_h) / 2.0
  let mut i : Int32 = 0
  while i < rows {
    out.push((x0 + 8.0, y0 + 8.0 + i.to_double() * row_h, card_w - 16.0, row_h))
    i = i + 1
  }
  out
}

///|
/// 命中哪一行；`None` = 面板外。
pub fn recent_hit(
  vw : Double,
  vh : Double,
  n : Int32,
  x : Double,
  y : Double,
) -> Int32? {
  let cells = recent_layout(vw, vh, n)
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
/// 列表里显示的那一行文字：`#3  2026-12-01_10-22-33  2560×1440  MoonShot_….png`。
/// 路径太长会顶出卡片，只留**文件名**——目录在同一次会话里是同一个，显示它没
/// 信息量。
pub fn recent_row_label(
  idx : Int32,
  e : RecentEntry,
  max_chars : Int32,
) -> String {
  let sep1 = match e.path.rev_find("/") {
    Some(i) => i
    None => -1
  }
  let sep2 = match e.path.rev_find("\\") {
    Some(i) => i
    None => -1
  }
  let cut = maxi(sep1, sep2)
  let name = if cut >= 0 && cut + 1 < e.path.length() {
    e.path[cut + 1:].to_owned()
  } else {
    e.path
  }
  let head = "#" +
    (idx + 1).to_string() +
    "  " +
    e.stamp +
    "  " +
    e.w.to_string() +
    "×" +
    e.h.to_string() +
    "  "
  let room = max_chars - head.length()
  let shown = if name.length() > room && room > 1 {
    name[:room - 1].to_owned() + "…"
  } else if room <= 1 {
    ""
  } else {
    name
  }
  head + shown
}
