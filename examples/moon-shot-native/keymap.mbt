///|
/// 快捷键映射（`T465`）：把"键 → 动作"从事件处理里抽出来，默认表 + 设置文件
/// 覆盖，并在改键时能扫出冲突。
///
/// 为什么单独成一个文件：`main.mbt` 的 `KeyDown` 链原本是"一串 else if +
/// 写死的 `tool_by_key`"，在里面加"可配置"只会让那条链更长；这里全是纯函数
/// （解析 / 查表 / 冲突 / 差量），判据在 `keymap_wbtest.mbt`，主文件只负责
/// 把结果画出来和把动作执行掉。
///
/// 键的规范形式是 `[cmd+][shift+]<键名>`：`cmd` 同时代表 mac 的 ⌘ 与
/// Windows/Linux 的 Ctrl（截图工具里没人愿意为这个记两套）。键名统一小写，
/// `Return`/`Space`/`zero` 这类各端叫法不同的一律先归一化，见 `normalize_key`。

///|
/// 可绑定的动作。前 16 个是工具（与 `Tool` 一一对应），后面是命令。
///
/// 之所以把命令也放进来：冲突检测要看**整张表**。只收工具的话，"把贴图改到
/// `p`"这种与画笔撞键的情况根本不会报警——而它正是原本就存在的那颗冲突。
#derive(Debug, Eq)
pub(all) enum KeyAction {
  // 工具（顺序与 `tool_all()` 一致）
  Select
  Rect
  Ellipse
  Arrow
  Line
  Pen
  Highlighter
  Mosaic
  MosaicBrush
  Number
  Text
  Spotlight
  Measure
  Bracket
  Angle
  SpeechBubble
  // 命令
  Save
  CopyImage
  Undo
  Redo
  CopyColor
  Pin
  History
  Settings
  Split
  PinManager
  Record
  Open
  Renumber
  ExitTool
}

///|
/// 工具动作表：顺序与 `tool_all()` 一致，`action_of_tool` / `tool` 都按它走。
fn tool_actions() -> Array[KeyAction] {
  [
    KeyAction::Select,
    KeyAction::Rect,
    KeyAction::Ellipse,
    KeyAction::Arrow,
    KeyAction::Line,
    KeyAction::Pen,
    KeyAction::Highlighter,
    KeyAction::Mosaic,
    KeyAction::MosaicBrush,
    KeyAction::Number,
    KeyAction::Text,
    KeyAction::Spotlight,
    KeyAction::Measure,
    KeyAction::Bracket,
    KeyAction::Angle,
    KeyAction::SpeechBubble,
  ]
}

///|
/// 命令动作表（面板右列的顺序）。
fn command_actions() -> Array[KeyAction] {
  [
    KeyAction::Save,
    KeyAction::CopyImage,
    KeyAction::Undo,
    KeyAction::Redo,
    KeyAction::CopyColor,
    KeyAction::Pin,
    KeyAction::History,
    KeyAction::Settings,
    KeyAction::Split,
    KeyAction::PinManager,
    KeyAction::Record,
    KeyAction::Open,
    KeyAction::Renumber,
    KeyAction::ExitTool,
  ]
}

///|
/// 全部可绑定动作（默认表、差量写盘的遍历顺序）。
pub fn all_actions() -> Array[KeyAction] {
  let out : Array[KeyAction] = []
  for a in tool_actions() {
    out.push(a)
  }
  for a in command_actions() {
    out.push(a)
  }
  out
}

///|
/// 存档里的稳定标识（小写下划线，不随中文文案变）。
pub fn KeyAction::id(self : KeyAction) -> String {
  match self {
    Select => "select"
    Rect => "rect"
    Ellipse => "ellipse"
    Arrow => "arrow"
    Line => "line"
    Pen => "pen"
    Highlighter => "highlighter"
    Mosaic => "mosaic"
    MosaicBrush => "mosaic_brush"
    Number => "number"
    Text => "text"
    Spotlight => "spotlight"
    Measure => "measure"
    Bracket => "bracket"
    Angle => "angle"
    SpeechBubble => "speech_bubble"
    Save => "save"
    CopyImage => "copy_image"
    Undo => "undo"
    Redo => "redo"
    CopyColor => "copy_color"
    Pin => "pin"
    History => "history"
    Settings => "settings"
    Split => "split"
    PinManager => "pin_manager"
    Record => "record"
    Open => "open"
    Renumber => "renumber"
    ExitTool => "exit_tool"
  }
}

///|
/// 反查标识。未知返回 `None`（设置文件里写错动作名不该让工具起不来）。
pub fn action_from_id(s : String) -> KeyAction? {
  for a in all_actions() {
    if a.id() == s {
      return Some(a)
    }
  }
  None
}

///|
/// 面板上的短名。工具直接用 `Tool::label()`，命令单独起中文。
pub fn KeyAction::label(self : KeyAction) -> String {
  match self {
    Save => "保存"
    CopyImage => "复制图片"
    Undo => "撤销"
    Redo => "重做"
    CopyColor => "复制色值"
    Pin => "贴图"
    History => "截图历史"
    Settings => "设置面板"
    Split => "分割/拼合"
    PinManager => "贴图管理"
    Record => "录屏起停"
    Open => "打开底图"
    Renumber => "序号清零"
    ExitTool => "回到选择"
    _ =>
      match self.tool() {
        Some(t) => t.label()
        None => self.id()
      }
  }
}

///|
/// 工具动作 → 工具。命令返回 `None`。
pub fn KeyAction::tool(self : KeyAction) -> Tool? {
  match self {
    Select => Some(Tool::Select)
    Rect => Some(Tool::Rect)
    Ellipse => Some(Tool::Ellipse)
    Arrow => Some(Tool::Arrow)
    Line => Some(Tool::Line)
    Pen => Some(Tool::Pen)
    Highlighter => Some(Tool::Highlighter)
    Mosaic => Some(Tool::Mosaic)
    MosaicBrush => Some(Tool::MosaicBrush)
    Number => Some(Tool::Number)
    Text => Some(Tool::Text)
    Spotlight => Some(Tool::Spotlight)
    Measure => Some(Tool::Measure)
    Bracket => Some(Tool::Bracket)
    Angle => Some(Tool::Angle)
    SpeechBubble => Some(Tool::SpeechBubble)
    _ => None
  }
}

///|
/// 工具 → 动作（建默认表用；与 `tool` 互逆）。
fn action_of_tool(t : Tool) -> KeyAction {
  match t {
    Tool::Select => KeyAction::Select
    Tool::Rect => KeyAction::Rect
    Tool::Ellipse => KeyAction::Ellipse
    Tool::Arrow => KeyAction::Arrow
    Tool::Line => KeyAction::Line
    Tool::Pen => KeyAction::Pen
    Tool::Highlighter => KeyAction::Highlighter
    Tool::Mosaic => KeyAction::Mosaic
    Tool::MosaicBrush => KeyAction::MosaicBrush
    Tool::Number => KeyAction::Number
    Tool::Text => KeyAction::Text
    Tool::Spotlight => KeyAction::Spotlight
    Tool::Measure => KeyAction::Measure
    Tool::Bracket => KeyAction::Bracket
    Tool::Angle => KeyAction::Angle
    Tool::SpeechBubble => KeyAction::SpeechBubble
  }
}

///|
/// 默认键位（规范 chord）。**`Pin` 是 `shift+p` 而不是 `p`**：裸 `p` 原本被
/// 贴图分支抢走，`Tool::Pen` 的 `p` 实际按不出来；拆表时顺手把这颗死键修好
/// ——裸 `p` 给画笔，Shift+P 给贴图（旧版 Shift+P 也是贴图，肌肉记忆不丢）。
pub fn KeyAction::default_chords(self : KeyAction) -> Array[String] {
  match self {
    Save => ["enter"]
    CopyImage => ["shift+enter"]
    Undo => ["cmd+z"]
    // 重做收两种老习惯：⇧⌘Z 与 Ctrl+Y。
    Redo => ["cmd+shift+z", "cmd+y"]
    CopyColor => ["c"]
    Pin => ["shift+p"]
    History => ["i"]
    Settings => [","]
    Split => ["cmd+s"]
    PinManager => ["cmd+p"]
    Record => ["cmd+r"]
    Open => ["cmd+o"]
    Renumber => ["0"]
    ExitTool => ["space"]
    _ =>
      match self.tool() {
        Some(t) => [t.hotkey()]
        None => []
      }
  }
}

///|
/// 不允许改绑的键：它们在这份应用里有固定语义（Esc 逐层退出、方向键微调、
/// Delete 删除选中、PageUp/PageDown 调层级），改了会让这些操作直接失联。
pub fn is_reserved_key(k : String) -> Bool {
  k == "escape" ||
  k == "tab" ||
  k == "backspace" ||
  k == "delete" ||
  k == "left" ||
  k == "right" ||
  k == "up" ||
  k == "down" ||
  k == "pageup" ||
  k == "pagedown"
}

///|
/// 各端键名归一化：别名归并 + 字母小写。空串返回 `None`。
///
/// 只做"同一个键的不同叫法"，不做语义转换——`Return` 与 `Enter` 是同一颗键，
/// mac 后端报前者、其余报后者，不归一化就会建出两张表。
pub fn normalize_key(raw : String) -> String? {
  // 空格键本身是 " "，`trim` 会把它吃成空串——先单独认掉，规范名用
  // `space`（存档里写 `key.exit_tool=space`，不会被逐行解析的 trim 抹掉）。
  if raw == " " {
    return Some("space")
  }
  let s = raw.trim().to_owned()
  if s.length() == 0 {
    return None
  }
  let lower = s.to_lower()
  let key = match lower {
    "return" => "enter"
    "space" => "space"
    "spacebar" => "space"
    "esc" => "escape"
    "zero" => "0"
    "leftbracket" => "["
    "rightbracket" => "]"
    "plus" => "+"
    "minus" => "-"
    "equals" => "="
    "comma" => ","
    _ => lower
  }
  Some(key)
}

///|
/// 规范 chord：`[cmd+][shift+]<键>`。`cmd` 由调用方把 meta/ctrl 合起来传入。
fn chord_string(key : String, cmd : Bool, shift : Bool) -> String {
  let mut out = ""
  if cmd {
    out = out + "cmd+"
  }
  if shift {
    out = out + "shift+"
  }
  out + key
}

///|
/// 把一次按键事件变成规范 chord；保留键/空键返回 `None`。
pub fn chord_of(raw_key : String, cmd : Bool, shift : Bool) -> String? {
  match normalize_key(raw_key) {
    Some(k) =>
      if is_reserved_key(k) {
        None
      } else {
        Some(chord_string(k, cmd, shift))
      }
    None => None
  }
}

///|
/// 解析存档里的 chord（`cmd+shift+z` / `SHIFT+P` 都收）。顺序不限、重复的
/// 修饰键容忍；键本身走 `normalize_key`，保留键拒绝。
pub fn parse_chord(text : String) -> String? {
  let raw = text.trim().to_owned()
  if raw.length() == 0 {
    return None
  }
  let mut body = raw.to_lower()
  let mut cmd = false
  let mut shift = false
  let mut changed = true
  while changed {
    changed = false
    if body.has_prefix("cmd+") {
      cmd = true
      body = body[4:].to_owned()
      changed = true
    } else if body.has_prefix("meta+") {
      cmd = true
      body = body[5:].to_owned()
      changed = true
    } else if body.has_prefix("ctrl+") {
      cmd = true
      body = body[5:].to_owned()
      changed = true
    } else if body.has_prefix("shift+") {
      shift = true
      body = body[6:].to_owned()
      changed = true
    }
  }
  if body.length() == 0 {
    return None
  }
  chord_of(body, cmd, shift)
}

///|
/// 一张键位表。`entries` 是"chord → 动作"的有序列表，同一个动作可以有多条
/// chord（默认的重做就是两条）；同一个 chord 绑到两个动作是**冲突**，运行时
/// 见 `find`。
pub(all) struct KeyMap {
  entries : Array[(String, KeyAction)]
}

///|
/// 默认表：工具取 `Tool::hotkey()`，命令取 `default_chords()`。
pub fn KeyMap::default() -> KeyMap {
  let out : Array[(String, KeyAction)] = []
  for t in tool_all() {
    out.push((t.hotkey(), action_of_tool(t)))
  }
  for a in command_actions() {
    for c in a.default_chords() {
      out.push((c, a))
    }
  }
  KeyMap::{ entries: out, }
}

///|
fn str_in(arr : Array[String], s : String) -> Bool {
  for x in arr {
    if x == s {
      return true
    }
  }
  false
}

///|
fn action_in(arr : Array[KeyAction], a : KeyAction) -> Bool {
  for x in arr {
    if x == a {
      return true
    }
  }
  false
}

///|
/// 某个 chord 上绑了哪些动作（去重，保持表内顺序）。
pub fn KeyMap::actions_at(self : KeyMap, chord : String) -> Array[KeyAction] {
  let out : Array[KeyAction] = []
  for (c, a) in self.entries {
    if c == chord && !action_in(out, a) {
      out.push(a)
    }
  }
  out
}

///|
/// 查一个 chord 对应的动作。
///
/// 冲突（同一 chord 绑了多个动作）时**优先默认表里本来就拥有它的那个动作**，
/// 找不到才返回 `None`。理由：用户把某颗键改到已有键上时，旧功能不该在无
/// 提示的情况下被悄悄顶掉；设置面板会同时把冲突报出来，让用户自己改回去。
pub fn KeyMap::find(self : KeyMap, chord : String) -> KeyAction? {
  let hits = self.actions_at(chord)
  if hits.length() == 1 {
    return Some(hits[0])
  }
  if hits.length() == 0 {
    return None
  }
  for a in hits {
    if str_in(a.default_chords(), chord) {
      return Some(a)
    }
  }
  None
}

///|
/// 一次按键 → 动作。Shift 的回退规则见文件头：
/// - 精确 chord 先查（`shift+enter` 的"复制图片"靠它）；
/// - 不是带 cmd 的 Shift 组合、精确查不到时，再按无 Shift 查一次——旧实现
///   `tool_by_key` 同时收大小写，且"Shift+字母"在各端上报不一致，不回落的话
///   大写字母会突然失效。
pub fn KeyMap::resolve(
  self : KeyMap,
  key : String,
  cmd : Bool,
  shift : Bool,
) -> KeyAction? {
  match chord_of(key, cmd, shift) {
    Some(c) =>
      match self.find(c) {
        Some(a) => Some(a)
        None =>
          if !cmd && shift {
            match chord_of(key, false, false) {
              Some(c0) => self.find(c0)
              None => None
            }
          } else {
            None
          }
      }
    None => None
  }
}

///|
/// 改绑：删掉该动作的全部旧 chord，只留新的这一条（重做原本有两条，改绑后
/// 就只剩用户给的这一条——这是"我就要这颗键"的直白语义）。
pub fn KeyMap::rebind(
  self : KeyMap,
  action : KeyAction,
  chord : String,
) -> KeyMap {
  let out : Array[(String, KeyAction)] = []
  for (c, a) in self.entries {
    if a != action {
      out.push((c, a))
    }
  }
  out.push((chord, action))
  KeyMap::{ entries: out, }
}

///|
/// 某动作当前的全部 chord（表内顺序）。
pub fn KeyMap::chords_of(self : KeyMap, action : KeyAction) -> Array[String] {
  let out : Array[String] = []
  for (c, a) in self.entries {
    if a == action && !str_in(out, c) {
      out.push(c)
    }
  }
  out
}

///|
/// 冲突列表：`(chord, "动作1/动作2")`。面板与 `MOON_SHOT_DEMO_KEYMAP` 都用它。
pub fn KeyMap::conflicts(self : KeyMap) -> Array[(String, String)] {
  let seen : Array[String] = []
  let out : Array[(String, String)] = []
  for (c, _) in self.entries {
    if !str_in(seen, c) {
      seen.push(c)
      let acts = self.actions_at(c)
      if acts.length() > 1 {
        let mut names = ""
        for a in acts {
          if names.length() > 0 {
            names = names + "/"
          }
          names = names + a.id()
        }
        out.push((c, names))
      }
    }
  }
  out
}

///|
/// 叠加覆盖项：`(action_id, chord)`。未知动作、坏 chord、保留键都只计数忽略，
/// 不 raise——设置文件是手改的，写错一条不该让整个键表作废。
pub fn KeyMap::apply_overrides(
  self : KeyMap,
  ov : Array[(String, String)],
) -> (KeyMap, Int32) {
  let mut km = self
  let mut ignored = 0
  for (id, raw) in ov {
    match action_from_id(id) {
      Some(a) =>
        match parse_chord(raw) {
          Some(c) => km = km.rebind(a, c)
          None => ignored = ignored + 1
        }
      None => ignored = ignored + 1
    }
  }
  (km, ignored)
}

///|
fn same_chord_set(a : Array[String], b : Array[String]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for x in a {
    if !str_in(b, x) {
      return false
    }
  }
  true
}

///|
/// 与默认表的差量（写盘只写这些，默认表以后调整不会被老存档钉死）。
pub fn KeyMap::overrides(self : KeyMap) -> Array[(String, String)] {
  let def = KeyMap::default()
  let out : Array[(String, String)] = []
  for a in all_actions() {
    let cur = self.chords_of(a)
    let base = def.chords_of(a)
    if !same_chord_set(cur, base) {
      if cur.length() == 0 {
        out.push((a.id(), ""))
      } else {
        for c in cur {
          out.push((a.id(), c))
        }
      }
    }
  }
  out
}

///|
/// 全局热键 chord（`T486`）：`[cmd+][ctrl+][alt+][shift+]<键>`。
///
/// 与页内 chord 的区别：页内把 meta/ctrl 合成 `cmd`，全局键必须分得清 ⌘A 与
/// ⌃A；且**至少一个非 shift 修饰键**——只按 shift 注册等于劫持全局打字。
/// 修饰键本身（按下修饰键就会来一个 KeyDown）与 Esc 都不收。
pub fn global_chord_of(
  raw_key : String,
  cmd : Bool,
  ctrl : Bool,
  alt : Bool,
  shift : Bool,
) -> String? {
  match normalize_key(raw_key) {
    None => None
    Some(k) =>
      if k == "shift" ||
        k == "control" ||
        k == "alt" ||
        k == "meta" ||
        k == "cmd" ||
        k == "option" ||
        k == "command" ||
        k == "escape" {
        None
      } else if !(cmd || ctrl || alt) {
        None
      } else {
        let mut out = ""
        if cmd {
          out = out + "cmd+"
        }
        if ctrl {
          out = out + "ctrl+"
        }
        if alt {
          out = out + "alt+"
        }
        if shift {
          out = out + "shift+"
        }
        Some(out + k)
      }
  }
}

///|
/// 解析存档里的全局热键 chord（`T486`）：修饰键顺序/大小写不限，别名归并，
/// 输出规范序 `cmd+ctrl+alt+shift+键`。缺键或没有非 shift 修饰键返回 `None`。
pub fn parse_global_chord(text : String) -> String? {
  let raw = text.trim().to_owned()
  if raw.length() == 0 {
    return None
  }
  let mut cmd = false
  let mut ctrl = false
  let mut alt = false
  let mut shift = false
  let mut key = ""
  for part in raw.split("+") {
    let p = part.trim().to_lower()
    if p == "cmd" || p == "meta" || p == "command" {
      cmd = true
    } else if p == "ctrl" || p == "control" {
      ctrl = true
    } else if p == "alt" || p == "option" || p == "opt" {
      alt = true
    } else if p == "shift" {
      shift = true
    } else if p.length() > 0 {
      key = p.to_owned()
    }
  }
  if key.length() == 0 {
    return None
  }
  match global_chord_of(key, cmd, ctrl, alt, shift) {
    Some(c) => Some(c)
    None => None
  }
}

///|
/// 面板显示用的 chord 文案：修饰键换成符号，单字母大写，`space` 写成
/// `Space`（否则行尾只剩一片空白，看不出绑没绑）。
pub fn chord_text(chord : String) -> String {
  let mut s = chord
  let mut out = ""
  if s.has_prefix("ctrl+") {
    out = out + "⌃"
    s = s[5:].to_owned()
  }
  if s.has_prefix("alt+") {
    out = out + "⌥"
    s = s[4:].to_owned()
  }
  if s.has_prefix("cmd+") {
    out = out + "⌘"
    s = s[4:].to_owned()
  }
  if s.has_prefix("shift+") {
    out = out + "⇧"
    s = s[6:].to_owned()
  }
  if s == " " || s == "space" {
    out = out + "Space"
  } else if s == "enter" {
    out = out + "Enter"
  } else if s.length() == 1 {
    out = out + s.to_upper()
  } else {
    out = out + s
  }
  out
}

///|
/// 一组 chord 的显示文案（重做会显示成 `⇧⌘Z / ⌘Y`）。
pub fn chords_text(chords : Array[String]) -> String {
  let mut out = ""
  for c in chords {
    if out.length() > 0 {
      out = out + " / "
    }
    out = out + chord_text(c)
  }
  out
}

///|
/// 设置面板的快捷键页布局：两列（左工具、右命令），每行 28pt，返回
/// `(x, y, w, h, action)`。画与判共用这一份坐标。
pub fn keymap_layout(
  vw : Double,
  vh : Double,
) -> Array[(Double, Double, Double, Double, KeyAction)] {
  let tools = tool_actions()
  let cmds = command_actions()
  let rows = maxi(tools.length(), cmds.length())
  let row_h = 28.0
  let gap = 16.0
  let card_w = clampf(vw - 96.0, 460.0, 760.0)
  let col_w = (card_w - gap) / 2.0
  let card_h = rows.to_double() * row_h + 20.0
  let x0 = (vw - card_w) / 2.0
  let y0 = (vh - card_h) / 2.0
  let out : Array[(Double, Double, Double, Double, KeyAction)] = []
  let mut i = 0
  while i < rows {
    if i < tools.length() {
      out.push(
        (
          x0 + 10.0,
          y0 + 10.0 + i.to_double() * row_h,
          col_w - 20.0,
          row_h,
          tools[i],
        ),
      )
    }
    if i < cmds.length() {
      out.push(
        (
          x0 + col_w + gap,
          y0 + 10.0 + i.to_double() * row_h,
          col_w - 10.0,
          row_h,
          cmds[i],
        ),
      )
    }
    i = i + 1
  }
  out
}

///|
/// 命中快捷键页的哪一行；`None` = 页外（调用方据此关页）。
pub fn keymap_hit(
  vw : Double,
  vh : Double,
  x : Double,
  y : Double,
) -> KeyAction? {
  let cells = keymap_layout(vw, vh)
  for (cx, cy, cw, ch, a) in cells {
    if x >= cx && x < cx + cw && y >= cy && y < cy + ch {
      return Some(a)
    }
  }
  None
}
