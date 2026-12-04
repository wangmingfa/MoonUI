///|
/// 快捷键映射（`T465`）判据：默认表 / 归一化 / 查表 / 改绑 / 冲突 / 覆盖。
///
/// 全是纯函数，按普通 `moon test` 跑；本机注入不了按键，真按的验收入口是
/// `MOON_SHOT_DEMO_KEYMAP`（见 `main.mbt` 启动段）。

///|
test "T465 keymap: 默认表无冲突、每个动作都有键" {
  let km = KeyMap::default()
  assert_eq(km.conflicts().length(), 0)
  for a in all_actions() {
    let chords = km.chords_of(a)
    assert_true(chords.length() > 0)
    for c in chords {
      assert_eq(km.find(c), Some(a))
    }
  }
  // 16 个工具各一颗，且互不相同。
  assert_eq(tool_actions().length(), 16)
}

///|
test "T465 keymap: 键名归一化与保留键" {
  assert_eq(chord_of("Return", false, false), Some("enter"))
  assert_eq(chord_of(" ", false, false), Some("space"))
  assert_eq(chord_of("Space", false, false), Some("space"))
  assert_eq(chord_of("P", false, true), Some("shift+p"))
  assert_eq(chord_of("Z", true, false), Some("cmd+z"))
  // 保留键不允许改绑。
  assert_eq(chord_of("Escape", false, false), None)
  assert_eq(chord_of("Delete", false, false), None)
  assert_eq(chord_of("Left", false, false), None)
  assert_eq(chord_of("", false, false), None)
  assert_eq(parse_chord("SHIFT+P"), Some("shift+p"))
  assert_eq(parse_chord("Meta+Shift+Z"), Some("cmd+shift+z"))
  assert_eq(parse_chord("esc"), None)
  assert_eq(parse_chord("cmd+"), None)
}

///|
test "T465 keymap: 默认行为（含 Pin/画笔不再撞键）" {
  let km = KeyMap::default()
  // 裸 `p` 是画笔（旧版被贴图抢走，这是一次有意修正）。
  assert_eq(km.resolve("p", false, false), Some(KeyAction::Pen))
  assert_eq(km.resolve("P", false, true), Some(KeyAction::Pin))
  // Shift 回退：大写字母没命中 Shift 组合时按裸键查。
  assert_eq(km.resolve("V", false, false), Some(KeyAction::Select))
  assert_eq(km.resolve("t", false, false), Some(KeyAction::Text))
  // 命令键。
  assert_eq(km.resolve("enter", false, false), Some(KeyAction::Save))
  assert_eq(km.resolve("Return", false, false), Some(KeyAction::Save))
  assert_eq(km.resolve("z", true, false), Some(KeyAction::Undo))
  assert_eq(km.resolve("z", true, true), Some(KeyAction::Redo))
  assert_eq(km.resolve("y", true, false), Some(KeyAction::Redo))
  assert_eq(km.resolve("space", false, false), Some(KeyAction::ExitTool))
  // 保留键永远无动作。
  assert_eq(km.resolve("Escape", false, false), None)
}

///|
test "T465 keymap: 改绑删旧留新、冲突回落默认" {
  let km = KeyMap::default().rebind(KeyAction::Rect, "q")
  assert_eq(km.resolve("q", false, false), Some(KeyAction::Rect))
  // 旧键 `r` 已经不归矩形了。
  assert_eq(km.resolve("r", false, false), None)
  // 人为造冲突：把贴图改到画笔的 `p`。
  let bad = km.rebind(KeyAction::Pin, "p")
  let cs = bad.conflicts()
  assert_eq(cs.length(), 1)
  match cs[0] {
    (chord, names) => {
      assert_eq(chord, "p")
      assert_eq(names, "pen/pin")
    }
  }
  // 冲突时优先默认表本来拥有它的动作：`p` 仍是画笔。
  assert_eq(bad.find("p"), Some(KeyAction::Pen))
}

///|
test "T465 keymap: 覆盖项忽略未知动作/坏键，差量只写改动" {
  let km0 = KeyMap::default()
  assert_eq(km0.overrides().length(), 0)
  let ov : Array[(String, String)] = [
    ("rect", "q"),
    ("undo", "cmd+u"),
    ("nope", "x"),
    ("arrow", "escape"),
  ]
  let (km, ignored) = km0.apply_overrides(ov)
  assert_eq(ignored, 2)
  assert_eq(km.resolve("q", false, false), Some(KeyAction::Rect))
  assert_eq(km.resolve("u", true, false), Some(KeyAction::Undo))
  // 差量只含改过的两条，不含默认项。
  let diff = km.overrides()
  assert_eq(diff.length(), 2)
  assert_eq(diff[0], ("rect", "q"))
  assert_eq(diff[1], ("undo", "cmd+u"))
}

///|
test "T465 keymap: 面板文案与布局命中" {
  assert_eq(chord_text("cmd+z"), "⌘Z")
  assert_eq(chord_text("shift+p"), "⇧P")
  assert_eq(chord_text("cmd+shift+z"), "⌘⇧Z")
  assert_eq(chord_text("space"), "Space")
  assert_eq(chord_text("enter"), "Enter")
  assert_eq(chords_text(["cmd+shift+z", "cmd+y"]), "⌘⇧Z / ⌘Y")
  let cells = keymap_layout(1000.0, 800.0)
  // 16 个工具 + 14 个命令。
  assert_eq(cells.length(), 30)
  let (cx, cy, cw, ch, a) = cells[0]
  assert_eq(keymap_hit(1000.0, 800.0, cx + cw / 2.0, cy + ch / 2.0), Some(a))
  assert_eq(keymap_hit(1000.0, 800.0, 1.0, 1.0), None)
}

///|
test "T486 全局热键 chord：规范序，至少要一个非 shift 修饰键" {
  assert_eq(global_chord_of("4", true, false, false, true), Some("cmd+shift+4"))
  assert_eq(
    global_chord_of("4", false, true, false, true),
    Some("ctrl+shift+4"),
  )
  assert_eq(
    global_chord_of("Space", false, false, true, false),
    Some("alt+space"),
  )
  // 只有 shift / 没有修饰键 / Esc / 修饰键本身都不收。
  assert_eq(global_chord_of("4", false, false, false, true), None)
  assert_eq(global_chord_of("4", false, false, false, false), None)
  assert_eq(global_chord_of("Escape", true, false, false, false), None)
  assert_eq(global_chord_of("Shift", true, false, false, true), None)
  // 存储解析：顺序 / 别名 / 大小写都不挑。
  assert_eq(parse_global_chord("Shift+Cmd+4"), Some("cmd+shift+4"))
  assert_eq(parse_global_chord("option+control+a"), Some("ctrl+alt+a"))
  assert_eq(parse_global_chord("a"), None)
  assert_eq(parse_global_chord("cmd+"), None)
  // 显示：修饰键换符号。
  assert_eq(chord_text("ctrl+alt+cmd+shift+4"), "⌃⌥⌘⇧4")
}
