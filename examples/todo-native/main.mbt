///|
/// OpenTodo 复刻件的入口（`T409`）。
///
/// 只建应用与窗口，跑事件循环——状态与摆位在 `todo_app` / `todo_ui`，
/// 数据与日期口径在 `todo`，像素与矢量图标在 `painter`。
///
/// 跑法：`moon run examples/todo-native`（macOS / Windows / Linux 三端同一入口）。
fn main raise {
  let app = @moonui-app.new_app()
  app.set_icon("assets/logo/moonui")
  // T412：网页用 Inter（@font-face OpenTodo Inter，Latin 子集）+ 系统字回退；
  // 本端默认 SF Pro 推进宽度比 Inter 窄 ~8.7%（简报两行的宽度差、run 间 stretch
  // 缝隙都是这个）。Inter 先前测过"不动"是因为它没装（set_font_family 静默回落
  // 系统字）；已装 InterVariable 到 ~/Library/Fonts。用 Inter 后 Latin 字形对齐
  // 网页、CJK 由 NSAttributedString 自动回退系统字（与网页的 CJK 回退同源）。
  // 试过 "Inter Variable"（下载的精确字族）：推进宽度没变、但行高变了把整页布局
  // 顶移，整图 8.62→9.15 更差，回退到静态 "Inter"。
  // T414 复核：静态 "Inter" 族只有 Regular/Medium 两档，`convertFont toHaveTrait
  // :NSBoldFontMask` 对加粗段静默失败（返回原字 weight=5）；换 "Inter Variable"
  // （全字重轴，convertFont 正确给 InterVariable-Bold weight=9）后，加粗引导段
  // 宽 282 vs 参考 284（静态 278），**推进宽度改善**——但整图 8.27→8.80 更差：
  // 变量字族的 CJK 回退光栅与浏览器逐字差、全页 CJK 累加超过去掉的加粗差。
  // 结论：加粗引导窄 3 CSS 是 CJK 字形回退光栅（AppKit vs 浏览器 CoreText），
  // 不是 Inter 族选择；两族都控制不了 CJK。回退静态 "Inter"（当前最优 8.27%）。
  app.set_font_family(Some("Inter"))
  let _ = TodoApp::build(app)
  snapshot_then_quit(app)
  app.run()
}

///|
/// 离屏取证钩子（**开发用，默认不跑**）：设 `MOONUI_SHOT_DIR=/tmp/todo_shots` 时，
/// 跑几秒让布局与首帧落定，再把窗口渲成 PNG 然后退出——那是像素量尺的自动化通道
/// （`/tmp/measure.py` 拿这张图对参考截图量差分）。
///
/// **不设这个环境变量时整段不执行**：正常 `moon run` 就是一个常驻应用，关窗才退。
/// 2026-11-27 owner 报"打开几秒自己就退了"，根因就是这条钩子原先无条件跑着
/// （`T414`）。lunamusic 那条 `MOONUI_SHOT_DIR` 是同一个约定的范本。
fn snapshot_then_quit(app : @moonui.App[@native-common.NativeBackend]) -> Unit {
  match @env.get_env_var("MOONUI_SHOT_DIR") {
    None => ()
    Some(dir) => {
      let _ = app.post_after(3000, fn() -> Unit {
        let _ = @native-common.native_snapshot_all(dir)
        app.quit()
      })
    }
  }
}
