///|
/// 设置面板（`T442`）：保存目录 / 默认颜色 / 默认线宽 / 主题。
///
/// 存档是**逐行 `key=value`**，不是 JSON：这几项都是标量，JSON 在这份 example
/// 里只会多引一个包、多一条"字段缺了算默认"的分支；逐行格式与 `parse_*` 同形，
/// 判据能直接钉住"坏行忽略、未知键忽略、缺键落默认"。
///
/// 落点：`MOON_SHOT_SETTINGS=<路径>` 优先，否则 `~/.moon-shot.conf`。
/// 为什么不进 `~/Library/Application Support`：建目录要 `mkdir` 那条 ABI
/// （框架只有读写，没有建目录），写进一个不存在的目录只会失败。家目录一级
/// 文件是纯 MoonBit 下唯一能保证可写的位置；等有了目录框 / 建目录 ABI 再搬。
///
/// **不弹目录选择框**：三端各一条不同的原生 ABI（同 `save_dir` 段注），
/// 面板里目录那一行只读回显，改法写在状态栏里。

///|
/// 主题：只影响**界面色**（顶栏 / 工具条 / 面板 / 提示条），不动标注色与
/// 用户图上的像素。默认深色 = `T427` 以来的样子，换成浅色是给亮底桌面截图
/// 用的——深色工具条压在白色文档上对比过强。
#derive(Debug, Eq)
pub(all) enum Theme {
  Dark
  Light
}

///|
pub fn Theme::name(self : Theme) -> String {
  match self {
    Dark => "深色"
    Light => "浅色"
  }
}

///|
pub fn theme_of(s : String) -> Theme {
  if s == "light" || s == "浅色" {
    Light
  } else {
    Dark
  }
}

///|
/// 界面色板。`dark` 与 `T427` 的原值逐位相同——不设设置文件时外观零变化。
pub(all) struct Chrome {
  bar_bg : Int32
  bar_text : Int32
  dim_text : Int32
  accent : Int32
  ok_text : Int32
  panel_bg : Int32
  panel_row : Int32
  saved_bg : Int32
}

///|
pub fn chrome(theme : Theme) -> Chrome {
  match theme {
    Dark =>
      Chrome::{
        bar_bg: 0x11161F,
        bar_text: 0xE8F0FC,
        dim_text: 0xB8C4D6,
        accent: 0x2B6CB0,
        ok_text: 0x9FE6B8,
        panel_bg: 0x11161F,
        panel_row: 0x1B2029,
        saved_bg: 0x14301F,
      }
    Light =>
      Chrome::{
        bar_bg: 0xF2F5FA,
        bar_text: 0x1B2431,
        dim_text: 0x4A5768,
        accent: 0x2B6CB0,
        ok_text: 0x1E7B4D,
        panel_bg: 0xF7F9FC,
        panel_row: 0xE4E9F1,
        saved_bg: 0xD8F0E2,
      }
  }
}

///|
pub(all) struct Settings {
  mut save_dir : String
  /// 默认颜色下标（进 `style_colors()` 的口径，越界在 `clamp` 里夹回）。
  mut color : Int32
  /// 默认线宽下标（`style_widths()`）。
  mut width : Int32
  mut theme : Theme
  /// 录屏输出格式（`T464`）：`"mp4"`（默认）或 `"gif"`。
  mut rec_format : String
  /// 截图是否带鼠标指针（`T491`）：**默认 false**——静态截图里多一只箭头
  /// 多半是脏东西，标注时也不方便。
  mut shot_cursor : Bool
  /// 录屏是否带鼠标指针（`T491`）：**默认 true**——录屏是在讲"点了哪里"，
  /// 没有指针的教程视频看不懂。
  mut rec_cursor : Bool
  /// 全局截屏热键（`T486`）：`cmd+shift+4` 这类 chord；**默认空 = 不注册**。
  /// 空串是合法值（"没有全局热键"），解析时不要把它当坏行丢回默认——
  /// 默认本来也是空，所以这条只影响"用户主动清空"的回写。
  mut hotkey : String
  /// 快捷键覆盖项（`T465`）：`(动作 id, chord)`，只存与默认表的差异。
  /// 空 = 全用默认键位（老存档天然兼容）。
  mut keys : Array[(String, String)]
  /// 水印参数（`T478`）：开关/正文/角度/字号/间距。
  mut wm : Watermark
}

///|
pub fn Settings::default() -> Settings {
  Settings::{
    save_dir: "",
    color: 0,
    width: 1,
    theme: Dark,
    rec_format: "mp4",
    shot_cursor: false,
    rec_cursor: true,
    hotkey: "",
    keys: [],
    wm: Watermark::default(),
  }
}

///|
/// 坏值回落：解析失败保留 `fallback`（默认值），不 raise——设置文件是用户
/// 手改的，写错一个数不该让工具起不来。
fn parse_i32(text : String, fallback : Int32) -> Int32 {
  (@string.from_str(text[:]) : Int32) catch {
    _ => fallback
  }
}

///|
/// 解析：逐行 `key=value`，`#` 开头与空行忽略，未知键忽略，数值坏掉保留原值
/// （默认）。**不 raise**——设置文件坏掉不该让截图工具起不来。
pub fn Settings::parse(text : String, base : Settings) -> Settings {
  let keys : Array[(String, String)] = []
  for k in base.keys {
    keys.push(k)
  }
  let out = Settings::{
    save_dir: base.save_dir,
    color: base.color,
    width: base.width,
    theme: base.theme,
    rec_format: base.rec_format,
    shot_cursor: base.shot_cursor,
    rec_cursor: base.rec_cursor,
    hotkey: base.hotkey,
    keys,
    wm: Watermark::{
      enabled: base.wm.enabled,
      text: base.wm.text,
      color: base.wm.color,
      alpha: base.wm.alpha,
      font: base.wm.font,
      font_name: base.wm.font_name,
      angle: base.wm.angle,
      size: base.wm.size,
      gap: base.wm.gap,
    },
  }
  for raw in text.split("\n") {
    // `trim` 给的是视图，`split` 收 String——先 own 一份，否则按视图切出来的
    // 段会跟原串纠缠（实测一段变两段）。
    let line = raw.trim().to_owned()
    if line.length() == 0 || line.has_prefix("#") {
      continue
    }
    let parts = line.split("=").collect()
    if parts.length() >= 2 {
      let key = parts[0].trim().to_owned()
      // 值里允许再有 `=`（路径/URL 都可能），其余段拼回去。
      let mut vi = 2
      let mut val = parts[1].trim().to_owned()
      while vi < parts.length() {
        val = val + "=" + parts[vi].trim().to_owned()
        vi = vi + 1
      }
      if key == "save_dir" {
        out.save_dir = val
      } else if key.has_prefix("key.") {
        // 快捷键覆盖（`T465`）：键名去掉 `key.` 后交 `KeyMap` 认；这里不校验
        // 动作与 chord，写错了在 `KeyMap::apply_overrides` 里按条忽略。
        out.keys.push((key[4:].to_owned(), val))
      } else if key == "color" {
        out.color = parse_i32(val, out.color)
      } else if key == "width" {
        out.width = parse_i32(val, out.width)
      } else if key == "theme" {
        out.theme = theme_of(val)
      } else if key == "rec_format" {
        // 只认 mp4/gif，写别的字串当没写（保留原值）。
        if val == "mp4" || val == "gif" {
          out.rec_format = val
        }
      } else if key == "shot_cursor" {
        // 截图带鼠标指针（`T491`）：on/off、1/0 都认；写别的当没写。
        if val == "on" || val == "1" || val == "true" {
          out.shot_cursor = true
        } else if val == "off" || val == "0" || val == "false" {
          out.shot_cursor = false
        }
      } else if key == "rec_cursor" {
        // 录屏带鼠标指针（`T491`）：同上。
        if val == "on" || val == "1" || val == "true" {
          out.rec_cursor = true
        } else if val == "off" || val == "0" || val == "false" {
          out.rec_cursor = false
        }
      } else if key == "hotkey" {
        // 全局截屏热键（`T486`）：空值是合法值（= 不注册）。认不出的写法
        // 保留原值，别把用户手写的设置悄悄抹成空。
        if val.trim().length() == 0 {
          out.hotkey = ""
        } else {
          match parse_global_chord(val) {
            Some(c) => out.hotkey = c
            None => ()
          }
        }
      } else if key == "watermark" {
        // 开关（`T478`）：on/off、1/0 都认；写别的当没写。
        if val == "on" || val == "1" || val == "true" {
          out.wm.enabled = true
        } else if val == "off" || val == "0" || val == "false" {
          out.wm.enabled = false
        }
      } else if key == "watermark_text" {
        out.wm.text = val
      } else if key == "watermark_color" {
        // 色板下标（`T479`）：越界由 `wm_color` 兜回默认浅灰，这里照存。
        out.wm.color = parse_i32(val, out.wm.color)
      } else if key == "watermark_alpha" {
        // 透明度 0..255（`T480`）：越界在绘制侧收口，这里照存。
        out.wm.alpha = parse_i32(val, out.wm.alpha)
      } else if key == "watermark_font" {
        // 字体档位 0..3（`T481`）：越界在绘制侧回默认，这里照存。
        out.wm.font = parse_i32(val, out.wm.font)
      } else if key == "watermark_font_name" {
        // 任意已装字族名（`T484`）；空 = 用档位。
        out.wm.font_name = val
      } else if key == "watermark_angle" {
        out.wm.angle = parse_i32(val, out.wm.angle)
      } else if key == "watermark_size" {
        out.wm.size = parse_i32(val, out.wm.size)
      } else if key == "watermark_gap" {
        out.wm.gap = parse_i32(val, out.wm.gap)
      }
    }
  }
  out
}

///|
/// 序列化：固定顺序、固定键。写回整份（`Fs::write_text_atomic`）而不是追加，
/// 文件永远只有一份当前值。
pub fn Settings::to_text(self : Settings) -> String {
  let t = match self.theme {
    Dark => "dark"
    Light => "light"
  }
  let mut out = "# moon-shot 设置（T442）：逐行 key=value\n" +
    "save_dir=" +
    self.save_dir +
    "\ncolor=" +
    self.color.to_string() +
    "\nwidth=" +
    self.width.to_string() +
    "\ntheme=" +
    t +
    "\nrec_format=" +
    self.rec_format +
    "\nshot_cursor=" +
    (if self.shot_cursor { "on" } else { "off" }) +
    "\nrec_cursor=" +
    (if self.rec_cursor { "on" } else { "off" }) +
    "\nhotkey=" +
    self.hotkey +
    "\nwatermark=" +
    (if self.wm.enabled { "on" } else { "off" }) +
    "\nwatermark_text=" +
    self.wm.text +
    "\nwatermark_color=" +
    self.wm.color.to_string() +
    "\nwatermark_alpha=" +
    self.wm.alpha.to_string() +
    "\nwatermark_font=" +
    self.wm.font.to_string() +
    "\nwatermark_font_name=" +
    self.wm.font_name +
    "\nwatermark_angle=" +
    self.wm.angle.to_string() +
    "\nwatermark_size=" +
    self.wm.size.to_string() +
    "\nwatermark_gap=" +
    self.wm.gap.to_string() +
    "\n"
  // 快捷键覆盖（`T465`）：只写与默认表的差异，且固定按 `self.keys` 的顺序。
  for (id, chord) in self.keys {
    out = out + "key." + id + "=" + chord + "\n"
  }
  out
}

///|
/// 设置面板的格子布局：居中一张卡，7 行 × 44pt，返回 `[x,y,w,h]`（行序恒定：
/// 0 保存目录 / 1 默认颜色 / 2 默认线宽 / 3 主题 / 4 录制格式 / 5 快捷键 /
/// 6 水印）。与工具条同一条纪律——画与判共用这一份坐标。
pub fn settings_layout(
  vw : Double,
  vh : Double,
) -> Array[(Double, Double, Double, Double)] {
  let card_w = clampf(vw - 80.0, 320.0, 460.0)
  let row_h = 44.0
  let rows = 7
  let card_h = row_h * rows.to_double() + 16.0
  let x0 = (vw - card_w) / 2.0
  let y0 = (vh - card_h) / 2.0
  let out : Array[(Double, Double, Double, Double)] = []
  let mut i = 0
  while i < rows {
    out.push((x0 + 8.0, y0 + 8.0 + i.to_double() * row_h, card_w - 16.0, row_h))
    i = i + 1
  }
  out
}

///|
/// 命中设置面板哪一行；`None` = 面板外（调用方据此关面板并放行这次点击）。
pub fn settings_hit(vw : Double, vh : Double, x : Double, y : Double) -> Int32? {
  let cells = settings_layout(vw, vh)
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
/// 点一行之后的新值（纯函数，判据直接钉）：`row` 0 目录不轮换（返回 None，
/// 面板只回显），1/2 在下标空间里 +1 取模，3 主题翻转，4 录制格式 mp4↔gif，
/// 5 快捷键是入口（由调用方开键位页，这里同样返回 None）。
pub fn settings_cycle(
  settings : Settings,
  row : Int32,
  n_colors : Int32,
  n_widths : Int32,
) -> (Int32, Int32, Theme, String)? {
  let fmt = if settings.rec_format == "gif" { "mp4" } else { "gif" }
  if row == 1 {
    let n = maxi(1, n_colors)
    return Some(((settings.color + 1) % n, settings.width, settings.theme, fmt))
  }
  if row == 2 {
    let n = maxi(1, n_widths)
    return Some((settings.color, (settings.width + 1) % n, settings.theme, fmt))
  }
  if row == 3 {
    let t = match settings.theme {
      Dark => Light
      Light => Dark
    }
    return Some((settings.color, settings.width, t, fmt))
  }
  if row == 4 {
    return Some((settings.color, settings.width, settings.theme, fmt))
  }
  None
}
