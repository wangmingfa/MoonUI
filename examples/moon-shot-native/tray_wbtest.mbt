///|
/// 托盘常驻（`T443`）判据：索引映射 / 标签 / 安装条件 / 常驻分界。

///|
test "T443 tray: 动作与原生菜单下标对齐（分隔符占位）" {
  // 0 截取 / 1 设置 / 2 分隔符 / 3 退出——反向映射必须与正向一致。
  assert_eq(tray_menu_index(Capture), 0)
  assert_eq(tray_menu_index(Settings), 1)
  assert_eq(tray_menu_index(Quit), 3)
  assert_eq(tray_action_of(0), Some(Capture))
  assert_eq(tray_action_of(1), Some(Settings))
  assert_eq(tray_action_of(3), Some(Quit))
  // 分隔符与越界：点了不做事，不是崩溃。
  assert_eq(tray_action_of(2), None)
  assert_eq(tray_action_of(-1), None)
  assert_eq(tray_action_of(4), None)
  // 正向的每一项都能被反向解回来（不丢项、不串项）。
  for a in tray_order() {
    assert_eq(tray_action_of(tray_menu_index(a)), Some(a))
  }
}

///|
test "T443 tray: 顶层项数含分隔符，且比动作数多 1" {
  assert_eq(tray_item_count(), 4)
  assert_eq(tray_item_count().to_int(), tray_order().length() + 1)
}

///|
test "T443 tray: 标签齐全且互不相同" {
  let labels = tray_order().map(tray_label)
  assert_eq(labels, ["截取", "设置", "退出"])
}

///|
test "T443 tray: 安装条件——任一开关存在即装（值不参与）" {
  assert_false(tray_enabled(None, None, None))
  assert_true(tray_enabled(Some("1"), None, None))
  // 存在即开：`0` 也算设了。
  assert_true(tray_enabled(Some("0"), None, None))
  assert_true(tray_enabled(None, Some("1"), None))
  assert_true(tray_enabled(None, None, Some("0")))
}

///|
test "T443 tray: 常驻只在真·常驻时成立，脚本链必须能退出" {
  // 真·常驻：装了托盘且没有脚本开关。
  assert_true(tray_resident(Some("1"), false))
  // 取证/CI 链：哪怕装了托盘也必须退出，否则 `moon run` 不返回。
  assert_false(tray_resident(Some("1"), true))
  // 没装托盘就不是常驻。
  assert_false(tray_resident(None, false))
}
