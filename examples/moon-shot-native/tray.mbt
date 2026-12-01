///|
/// 托盘常驻（`T443`）：菜单项与"点了做什么"。
///
/// **不新增 ABI**：`PlatformServices::set_tray_icon` / `set_tray_menu` 是
/// `T86⑥` 就有的平台能力，mac 走 `NSStatusItem`、Windows 走
/// `Shell_NotifyIconW`；Linux GTK4 半是显式缺席（没有 StatusNotifierItem
/// API，返回 -1），这里如实报、不假装。
///
/// 本文件只放**纯逻辑**：索引与动作的对应、标签、菜单布局。真装托盘、真点
/// 菜单在 `main.mbt`；判据在 `tray_wbtest.mbt`。
///
/// 为什么索引要单独算：mac/Windows 的托盘菜单里**分隔符也占一个下标**
/// （`NSMenu.itemArray` / `MENUITEMINFO` 都是一项一行），所以"点第 N 项"
/// 的 N 与"第几个动作"不是一回事。把这件事收进 `tray_menu_index`，真机
/// 下标（`T91⑥` 的 `click_tray_item` 那一半）才能和动作表对上。

///|
#derive(Debug, Eq)
pub(all) enum TrayAction {
  /// 叫回覆盖层并重抓一帧（与热键同一个 `recapture()`）。
  Capture
  /// 叫回覆盖层并打开设置面板（与 `,` 同一个面板）。
  Settings
  /// 退出进程（托盘是唯一入口时必须有它，否则藏窗之后没路退出）。
  Quit
}

///|
/// 菜单里动作的排列顺序（分隔符另插，不在这里）。
pub fn tray_order() -> Array[TrayAction] {
  [Capture, Settings, Quit]
}

///|
/// 动作在**原生菜单**里的下标：0 截取 / 1 设置 / 2 分隔符 / 3 退出。
/// 分隔符占位是刻意的——见文件头注。
pub fn tray_menu_index(action : TrayAction) -> Int32 {
  match action {
    Capture => 0
    Settings => 1
    Quit => 3
  }
}

///|
/// 原生菜单下标 → 动作。分隔符（2）、越界、负数都是 `None`（点了不做事）。
pub fn tray_action_of(index : Int32) -> TrayAction? {
  if index == 0 {
    Some(Capture)
  } else if index == 1 {
    Some(Settings)
  } else if index == 3 {
    Some(Quit)
  } else {
    None
  }
}

///|
/// 取证开关 `MOON_SHOT_TRAY_CLICK=<名>` 的解析：只认 `name()` 的三种拼写，
/// 其余（含空串）一律 `None`——写错动作名要打在读数里，不能静默点成别的。
pub fn tray_action_of_name(name : String) -> TrayAction? {
  if name == "capture" {
    Some(Capture)
  } else if name == "settings" {
    Some(Settings)
  } else if name == "quit" {
    Some(Quit)
  } else {
    None
  }
}

///|
/// 机器可读的动作名（取证行 `TRAY_ACTION <名>` 用它，中文标签只给人看）。
pub fn TrayAction::name(self : TrayAction) -> String {
  match self {
    Capture => "capture"
    Settings => "settings"
    Quit => "quit"
  }
}

///|
/// 菜单标签。不带快捷键提示：热键是 mac 独有的（C 半写死 Carbon），放到
/// Windows 的托盘菜单里就是假信息。
pub fn tray_label(action : TrayAction) -> String {
  match action {
    Capture => "截取"
    Settings => "设置"
    Quit => "退出"
  }
}

///|
/// 托盘菜单顶层项数（含分隔符）：与 `NSMenu.itemArray` 的长度同一口径，
/// 真机读数 `native_tray_probe` 的第 4 段拿它比对。
pub fn tray_item_count() -> Int32 {
  4
}

///|
/// 托盘要不要装：`MOON_SHOT_TRAY`（常驻）或两个取证开关任一存在即装。
/// 值本身不参与判断——`MOON_SHOT_TRAY=0` 也算"设了"，与仓内其它取证开关
/// 的口径一致（存在即开）。
pub fn tray_enabled(tray : String?, demo : String?, click : String?) -> Bool {
  tray is Some(_) || demo is Some(_) || click is Some(_)
}

///|
/// "常驻"与"脚本跑"的分界：取证/CI 的那几条链（自动保存、快照、冒烟、
/// 贴图、热键探针、托盘点击探针）跑完必须退出，否则 `moon run` 永远不返回；
/// 只有真·常驻（`MOON_SHOT_TRAY` 且没有这些开关）才在保存/Esc 之后藏窗待命。
pub fn tray_resident(tray : String?, scripted : Bool) -> Bool {
  tray is Some(_) && !scripted
}
