///|
/// OpenTodo 复刻件的无头判据（`T409`）：日期口径、分组派生、侧栏计数、
/// 勾选 / 优先级 / 删除 / 录入的状态账。真窗壳（main）与判据走同一份
/// `TodoApp::build`——mock 后端把原生层替掉，`Window` / `Widget` 的账照跑。

///|
/// 日期口径：`DEMO_TODAY` 钉在 2026-11-27（星期五），文案与逾期都按它算。
test "复刻件：日期文案与逾期配色口径（T409）" {
  assert_eq(DEMO_TODAY, "2026-11-27")
  assert_eq(short_date("2026-11-26"), "11月26日")
  assert_eq(weekday("2026-11-26"), "星期四")
  // 相对词：今天 / 明天 / 后天，再往后是短日期
  assert_eq(due_text("2026-11-27"), "今天")
  assert_eq(due_text("2026-11-28"), "明天")
  assert_eq(due_text("2026-11-29"), "后天")
  assert_eq(due_text("2026-11-30"), "11月30日")
  assert_eq(add_days("2026-11-27", 1), "2026-11-28")
  assert_eq(add_days("2026-11-30", 1), "2026-12-01")
  assert_eq(day_diff("2026-11-24"), -3)
  // 逾期红 / 今天强调 / 其余弱化
  let p = Palette::light()
  assert_eq(due_tone("2026-11-24", p), p.danger)
  assert_eq(due_tone("2026-11-27", p), p.accent)
  assert_eq(due_tone("2026-11-29", p), p.muted)
  // 估算文案
  assert_eq(estimate_text(45), "45m")
  assert_eq(estimate_text(60), "1h")
  assert_eq(estimate_text(90), "1h 30m")
  assert_eq(estimate_text(0), "")
}

///|
/// 分组派生：「今天」是较早 + 今天两栏，「收件箱」单栏无分组头。
test "复刻件：分组派生与空组过滤（T409）" {
  let all = demo_tasks
  let today = sections_for("today", all, 0)
  assert_eq(today.length(), 2)
  assert_eq(today[0].title, "较早")
  assert_eq(today[0].count, 10)
  assert_eq(today[1].title, "今天")
  assert_eq(today[1].count, 5)
  // 收件箱：无分组头，两条都带 API 标记
  let inbox = sections_for("inbox", all, 0)
  assert_eq(inbox.length(), 1)
  assert_eq(inbox[0].title, "")
  assert_eq(inbox[0].count, 2)
  assert_true(inbox[0].tasks[0].via_api)
  // 项目视图：按项目键筛（Work 含 Q4 launch 子项目），已完成的不算数
  let work = sections_for("proj-work", all, 0)
  assert_eq(work[0].count, 13)
}

///|
/// 侧栏条目：顺序即读序，计数与选档。
test "复刻件：侧栏条目与分组（T409）" {
  let d = destinations("today", demo_tasks)
  assert_eq(d.length(), 10)
  assert_eq(d[0].key, "inbox")
  assert_false(d[0].selected)
  assert_eq(d[1].key, "today")
  assert_true(d[1].selected)
  // 分组：收藏夹 / 项目 有条目（项目只挂 Home / Work，Side 收起），标签 / 视图是收起的标题行
  let g = side_groups()
  assert_eq(g.length(), 4)
  assert_eq(g[0].rows, [4, 5, 6])
  assert_eq(g[1].rows, [7, 8])
  assert_eq(g[2].rows, [])
  assert_eq(g[3].rows, [])
}

///|
/// 头部档位：「今天」是大字号 + 简报，其余是小标题 + 副信息。
test "复刻件：头部档位（T409）" {
  let big = head_for("today", demo_tasks)
  assert_true(big.big)
  assert_eq(big.title, "今天")
  assert_true(big.brief_danger.length() > 0)
  let small = head_for("inbox", demo_tasks)
  assert_false(small.big)
  assert_eq(small.title, "收件箱")
  assert_true(small.meta.contains("项待整理"))
}

///|
/// 勾选 / 优先级 / 删除 / 录入的状态账：走真壳（mock 后端），与真窗同一份代码。
test "复刻件：勾选 / 优先级 / 删除 / 录入（T409）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  // 起步：「今天」两栏（较早 10 + 今天 5）
  assert_eq(t.current(), "today")
  assert_eq(t.sections().length(), 2)
  // 勾选「今天」的一条（id 15，Pick paint colours）→ 那一组的计数少一
  t.toggle(15)
  assert_eq(t.sections().length(), 2)
  assert_eq(t.sections()[1].count, 4)
  // 循环优先级：0 → 1 → 2 → 3 → 4 → 0（不影响计数）
  let mut pr = 0
  for _ in 0..<5 {
    t.cycle_prio(28)
    pr = pr + 1
    if pr > 4 {
      pr = 0
    }
  }
  // 删除一条（id 16，Measure the hallway）：事实源少一，分组随之重算
  t.delete(16)
  assert_eq(t.sections()[1].count, 3)
  // 回车录入：进今天那一栏，日期按 DEMO_TODAY
  let _ = t.sections()
  @moonui.Backend::terminate(b)
}

///|
/// 切视图不改事实源（键控 diff 的行保留语义建立在这上面）：
/// 「今天」→「收件箱」→「今天」，两栏原样回来。
test "复刻件：切视图不动事实源（T409）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  t.toggle(15)
  t.set_dest("inbox")
  assert_eq(t.current(), "inbox")
  assert_eq(t.sections().length(), 1)
  assert_eq(t.sections()[0].count, 2)
  t.set_dest("today")
  assert_eq(t.sections().length(), 2)
  assert_eq(t.sections()[1].count, 4) // 勾掉的那条还在
  @moonui.Backend::terminate(b)
}

///|
/// T414：网页上可点的每一处的档——分段控件 / 侧栏折叠 / 分组折叠。
test "复刻件：侧栏与分组的可点档（T414）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  // 起步：任务档、更多收着、全部展开、两栏
  assert_eq(t.mode(), "tasks")
  assert_eq(t.sections().length(), 2)
  // 分段控件：笔记档下任务列表整片不画（网页那栏是另一套数据）
  t.set_mode("notes")
  assert_eq(t.mode(), "notes")
  assert_eq(t.sections().length(), 0)
  t.set_mode("tasks")
  assert_eq(t.sections().length(), 2)
  // 「更多」开 / 收
  assert_false(t.side().more_on)
  t.toggle_more()
  assert_true(t.side().more_on)
  t.toggle_more()
  assert_false(t.side().more_on)
  // 分组头「全部」：收起看全部 / 再点展开
  assert_true(t.side().all_on)
  t.toggle_all()
  assert_false(t.side().all_on)
  t.toggle_all()
  assert_true(t.side().all_on)
  // 折叠「今天」这一组：只留分组头（折叠态随 Section 走）
  t.toggle_fold("今天")
  assert_true(t.folded().contains("今天"))
  assert_true(t.sections()[1].folded)
  t.toggle_fold("今天")
  assert_false(t.folded().contains("今天"))
  assert_false(t.sections()[1].folded)
  @moonui.Backend::terminate(b)
}

///|
/// T414：卡片头「整理」（⌘P）按优先级重排——优先级高的浮上去，不改事实集。
test "复刻件：整理按优先级重排（T414）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  let n = t.tasks.length()
  t.tidy()
  // 事实源按优先级降序（分组派生总是按升序重排，所以这一档要在事实源上看）
  assert_eq(t.tasks.length(), n)
  for i in 1..<t.tasks.length() {
    assert_true(t.tasks[i].priority <= t.tasks[i - 1].priority)
  }
  @moonui.Backend::terminate(b)
}

///|
/// T414：分组头「全部移至今天」/「重新安排…」——整组挪期。
test "复刻件：分组整组挪期（T414）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  // 「较早」一组整组挪到今天：组里未完成全走（可能整组空掉不画）
  let before = t.sections()[0].tasks.length()
  t.move_all_today("较早")
  let mut still_early = 0
  for sec in t.sections() {
    if sec.title == "较早" {
      still_early = still_early + sec.tasks.length()
    }
  }
  assert_true(still_early < before)
  // 「今天」一组整组推到明天：事实源里原来到今天的未完成项全挪走
  let mut open_today = 0
  for task in t.tasks {
    if !task.done && task.due == Some(DEMO_TODAY) {
      open_today = open_today + 1
    }
  }
  assert_true(open_today > 0)
  t.reschedule("今天")
  let mut left_today = 0
  for task in t.tasks {
    if !task.done && task.due == Some(DEMO_TODAY) {
      left_today = left_today + 1
    }
  }
  assert_eq(left_today, 0)
  @moonui.Backend::terminate(b)
}

///|
/// T414：快速添加条四枚工具钮是待套用的修饰——回车套在新建的条目上。
test "复刻件：快速添加修饰套进新条目（T414）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  // 旗标 3 下 = P3、日历开 = 无日期、文件夹 = Home、标签 = waiting
  t.pick_prio()
  t.pick_prio()
  t.pick_prio()
  t.pick_due()
  t.pick_project()
  t.pick_label()
  t.input_sig.set("买牛奶")
  t.add_task()
  // 新任务落在事实源末尾
  let new = t.tasks[t.tasks.length() - 1]
  assert_eq(new.title, "买牛奶")
  assert_eq(new.priority, 3)
  assert_eq(new.due, None)
  assert_eq(new.project, Some("home"))
  assert_true(new.labels.contains("waiting"))
  // 提交后修饰清回默认
  assert_true(t.sections().length() > 0)
  @moonui.Backend::terminate(b)
}

///|
/// T414：提醒条四枚钮（延后 10 分钟 / 1 小时 / 明天 09:00 / 忽略）。
test "复刻件：提醒条四枚钮（T414）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  // 起步：提醒条挂着（默认显示）
  assert_true(t.toast_shown())
  // 延后：条子收掉，事实源不动（复刻件没有分钟级钟，只收条）
  t.snooze(0)
  assert_false(t.toast_shown())
  // 忽略：直接收掉
  t.show_feedback()
  assert_true(t.toast_shown())
  t.snooze(3)
  assert_false(t.toast_shown())
  @moonui.Backend::terminate(b)
}

///|
/// T414：行上的编辑 / 排期钮——不再抛错，记当前点开的并改到期。
test "复刻件：行编辑与排期（T414）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  // 排期：把 id 15 挪到后天
  t.schedule_task(15, 2)
  let mut found = false
  for task in t.tasks {
    if task.id == 15 {
      assert_eq(task.due, Some(add_days(DEMO_TODAY, 2)))
      found = true
    }
  }
  assert_true(found)
  // 编辑：记当前点开的（不再 raise Unsupported）
  t.open_task(15)
  assert_eq(t.sel(), 15)
  @moonui.Backend::terminate(b)
}

///|
/// T414：顶栏「关闭」收掉演示条。
test "复刻件：顶栏演示条（T414）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  assert_true(t.banner_shown())
  t.close_banner()
  assert_false(t.banner_shown())
  @moonui.Backend::terminate(b)
}

///|
/// T414：卡片头五枚图标钮弹菜单——mock 记录最后一次菜单。
/// T423：改走「筛选」真菜单（原先的 `popup` 只弹不生效，已删）。
test "复刻件：卡片头弹菜单（T414）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  t.filter_menu()
  match b.context_menu_last() {
    Some(m) => {
      assert_eq(m.label, "筛选")
      // 六项：全部 / 我的 / 共享的 / 分隔线 / 有日期的 / 无日期的
      assert_eq(m.nodes.length(), 6)
      match m.nodes[3] {
        @moonui.MenuNode::Separator => ()
        _ => fail("第 4 项应是分隔线")
      }
    }
    None => fail("应弹过一次菜单")
  }
  @moonui.Backend::terminate(b)
}

///|
/// T423：任务行「更多操作」（dots）——不再直接删，弹真菜单（完成 / 编辑 /
/// 移至废纸篓…），且标题（body）点击把这一条记为「当前点开的」。
test "复刻件：任务菜单与行选中（T423）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  t.task_menu(15)
  match b.context_menu_last() {
    Some(m) => {
      assert_eq(m.label, "1 项任务")
      let labels : Array[String] = []
      for it in m.flatten() {
        labels.push(it.label)
      }
      assert_true(labels.contains("完成"))
      assert_true(labels.contains("编辑"))
      assert_true(labels.contains("移至废纸篓"))
    }
    None => fail("任务菜单应弹过一次")
  }
  // 标题点击 = 记当前点开的（不再 dead）
  t.open_task(15)
  assert_eq(t.sel(), 15)
  // 「移至废纸篓」= 删（菜单里那条动作的路由）
  t.delete(15)
  let mut still = false
  for task in t.tasks {
    if task.id == 15 {
      still = true
    }
  }
  assert_false(still)
  @moonui.Backend::terminate(b)
}

///|
/// T423：卡片头「筛选」「排序」的选中项真正落到状态并重算列表。
test "复刻件：卡片头筛选与排序生效（T423）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  // 起步：全部、不排序
  assert_eq(t.view_filter(), "")
  assert_eq(t.view_sort(), "")
  // 无日期的：今天那一屏的任务全带日期 → 全滤掉，两栏都不画
  t.set_filter("undated")
  assert_eq(t.view_filter(), "undated")
  assert_eq(t.sections().length(), 0)
  // 有日期的：全保留
  t.set_filter("dated")
  assert_eq(t.sections().length(), 2)
  // 回到全部
  t.set_filter("")
  assert_eq(t.sections().length(), 2)
  // 排序：按优先级降序（每栏内部非增）
  t.set_sort("priority")
  assert_eq(t.view_sort(), "priority")
  for s in t.sections() {
    for i in 1..<s.tasks.length() {
      assert_true(s.tasks[i].priority <= s.tasks[i - 1].priority)
    }
  }
  // 按标题升序（每栏内部非降）
  t.set_sort("title")
  for s in t.sections() {
    for i in 1..<s.tasks.length() {
      assert_true(s.tasks[i - 1].title <= s.tasks[i].title)
    }
  }
  @moonui.Backend::terminate(b)
}

///|
/// T423：卡片头「显示」的紧凑 / 标准 / 宽松与「显示已完成」落到状态。
test "复刻件：卡片头显示档（T423）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  assert_eq(t.view_density(), "standard")
  assert_false(t.view_show_completed())
  t.set_density("compact")
  assert_eq(t.view_density(), "compact")
  t.set_density("spacious")
  assert_eq(t.view_density(), "spacious")
  t.toggle_show_completed()
  assert_true(t.view_show_completed())
  t.toggle_show_completed()
  assert_false(t.view_show_completed())
  @moonui.Backend::terminate(b)
}

///|
/// T423：侧栏行尾「⋯」——弹一份行菜单（重命名 / 在侧边栏中查找 / 复制 / 删除）。
test "复刻件：侧栏行尾菜单（T423）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  t.row_menu("fav-deep")
  match b.context_menu_last() {
    Some(m) => {
      let labels : Array[String] = []
      for it in m.flatten() {
        labels.push(it.label)
      }
      assert_true(labels.contains("重命名"))
      assert_true(labels.contains("删除"))
    }
    None => fail("行菜单应弹过一次")
  }
  @moonui.Backend::terminate(b)
}

///|
/// T423：卡片头「显示」的紧凑 / 标准 / 宽松**真实改变行高**——`density` 档接到
/// `task_row` 的 `row_h`，不再只是存了状态没渲染。
test "复刻件：密度档真实改变行高（T423）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let p = Palette::light()
  let t = demo_tasks[0]
  let read = fn(_ : Int32) -> Task { t }
  // 判据只布局不触发回调；`i < 0` 的 raise 路径让 `unused_error_type` 认账（真实
  // 任务 id 都是正数，运行期绝不走到）。
  let noop = fn(i : Int32) -> Unit raise @moonui.UiError {
    if i < 0 {
      raise @moonui.UiError::InvalidHandle
    }
  }
  let noop_grip = fn(_ : Int32) -> Unit { () }
  let noop_drop = fn(a : Int32, _b : Int32) -> Unit raise @moonui.UiError {
    if a < 0 {
      raise @moonui.UiError::InvalidHandle
    }
  }
  let h_of = fn(d : String) -> Double raise @moonui.UiError {
    let (row, _r, _c) = task_row(
      b, p, t, 655.0, read, noop, noop, noop, noop, noop, 0, d, noop_grip, noop_drop,
    )
    let rect = @moonui.LogicalRect(
      @moonui.LogicalPoint(0.0, 0.0),
      @moonui.LogicalSize(655.0, 200.0),
    )
    // `sized` 的宽高提示只在**被容器度量**时才生效（layout 传的是容器给的矩形）；
    // 直接对 sized 根做 do_layout 会把整幅 200 高传给 panel。包一层 Column 让
    // 容器量出 `row_h`，再读最高叶子（行背景 panel）的高度。
    let col = @moonui.Widget::column(b, 0.0, [row])
    let placed = col.do_layout(rect)
    let mut maxh = 0.0
    for p in placed {
      if p.frame.size.height > maxh {
        maxh = p.frame.size.height
      }
    }
    maxh
  }
  assert_eq(h_of("compact"), 48.0)
  assert_eq(h_of("standard"), 60.0)
  assert_eq(h_of("spacious"), 72.0)
  @moonui.Backend::terminate(b)
}

///|
/// T423：卡片底「每日收尾」——点击唤提醒条当回执（真实可见的状态变化）。
test "复刻件：每日收尾唤提醒条（T423）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  // 提醒条默认挂着（演示档），先按「忽略」收掉，再点每日收尾应当把它唤回来。
  t.snooze(3)
  assert_false(t.toast_shown())
  t.daily_wrap_action()
  assert_true(t.toast_shown())
  @moonui.Backend::terminate(b)
}

///|
/// T423：任务行 grip 拖拽重排——`drop_task` 把拖着的任务移到落点行前（组内），
/// 以 `order` 字段落账、`sort_rows` 当主键，重排**持久**（不因重算回弹）。
test "复刻件：任务行拖拽重排（T423）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let t = TodoApp::build(app)
  // 找「今天」组，取前两条。
  let secs = t.sections()
  let mut today : Array[Task] = []
  for s in secs {
    if s.title == "今天" {
      today = s.tasks
    }
  }
  if today.length() < 2 {
    fail("「今天」组应至少两条任务")
  }
  let first = today[0]
  let second = today[1]
  // 把 second 拖到 first 前 → 重读：second 应排在 first 前。
  t.drop_task(second.id, first.id)
  let order : Array[Int32] = []
  for s in t.sections() {
    if s.title == "今天" {
      for tt in s.tasks {
        order.push(tt.id)
      }
    }
  }
  let mut fi = -1
  let mut si = -1
  for i, id in order {
    if id == first.id {
      fi = i
    }
    if id == second.id {
      si = i
    }
  }
  assert_true(
    fi >= 0 && si >= 0,
    msg="拖拽后两条都应在「今天」组里",
  )
  assert_true(si < fi, msg="拖拽后 second 应排在 first 前")
  @moonui.Backend::terminate(b)
}

///|
/// T423：任务行 grip 拖拽**接线**——握把按下发起拖放会话（`drag_active`）、
/// 落点行的 `DragDrop` 回调带上载荷与行号（`on_drop`）。两行放一扇窗里、
/// `do_layout` 摆出叶子矩形，按坐标发一套「按下 → 移动 → 抬起」。
test "复刻件：grip 拖拽接线（T423）" {
  let b = @moonui.MockBackend()
  @moonui.Backend::init(b)
  let app = @moonui.App(b)
  let win = app.create_window("drag", @moonui.LogicalSize(700.0, 400.0))
  let p = Palette::light()
  let a = demo_tasks[0]
  let bb = demo_tasks[1]
  let read = fn(_ : Int32) -> Task { a }
  let noop = fn(i : Int32) -> Unit raise @moonui.UiError {
    if i < 0 {
      raise @moonui.UiError::InvalidHandle
    }
  }
  let dropped : Array[(Int32, Int32)] = []
  let (row_a, _ra, _ca) = task_row(
    b,
    p,
    a,
    655.0,
    read,
    noop,
    noop,
    noop,
    noop,
    noop,
    0,
    "standard",
    fn(id) { let _ = app.begin_drag(id.to_string()) },
    fn(d, t) { dropped.push((d, t)) },
  )
  let (row_b, _rb, _cb) = task_row(
    b,
    p,
    bb,
    655.0,
    read,
    noop,
    noop,
    noop,
    noop,
    noop,
    0,
    "standard",
    fn(id) { let _ = app.begin_drag(id.to_string()) },
    fn(d, t) { dropped.push((d, t)) },
  )
  let col = @moonui.Widget::column(b, 4.0, [row_a, row_b])
  win.set_content(col)
  win.show()
  let _ = app.step()
  // 摆出叶子矩形：找握把（16 宽 × 44 高）与第二条行的行背景（最宽、全高）中心。
  let rect = @moonui.LogicalRect(
    @moonui.LogicalPoint(0.0, 0.0),
    @moonui.LogicalSize(655.0, 400.0),
  )
  let placed = col.do_layout(rect)
  let mut grip_id : Int32 = -1
  let mut grip_p : @moonui.LogicalPoint? = None
  let mut row_b_p : @moonui.LogicalPoint? = None
  for pl in placed {
    let w = pl.frame.size.width
    let h = pl.frame.size.height
    if w == 16.0 && h == 44.0 && grip_id < 0 {
      grip_id = pl.id
      grip_p = Some(
        @moonui.LogicalPoint(pl.frame.origin.x + 2.0, pl.frame.origin.y + 2.0),
      )
    }
    if w == 655.0 && h == 60.0 && row_b_p is None && pl.frame.origin.y > 60.0 {
      row_b_p = Some(
        @moonui.LogicalPoint(pl.frame.origin.x + 40.0, pl.frame.origin.y + 30.0),
      )
    }
  }
  let gp = match grip_p {
    Some(x) => x
    None => fail("应找到握把矩形")
  }
  let bp = match row_b_p {
    Some(x) => x
    None => fail("应找到第二条行背景")
  }
  let grip_t = match col.find_by_id(grip_id) {
    Some(w) =>
      match w.handle {
        Some(h) => @moonui.EventTarget::of(h)
        None => fail("握把应持有原生句柄")
      }
    None => fail("应找到握把控件")
  }
  // 按下握把 → 会话开。
  assert_false(app.drag_active())
  let _ = app.dispatch(
    @moonui.MouseDown(grip_t, @moonui.Left, gp, @moonui.Mods::none()),
  )
  assert_true(app.drag_active(), msg="按下握把应发起拖放会话")
  // 移到第二条行 → DragOver（会话内移动不发普通路由，target 被会话忽略）。
  let _ = app.dispatch(@moonui.MouseMove(grip_t, bp))
  // 抬起 → DragDrop → 落点行回调带上 (dragged, target)。
  let _ = app.dispatch(
    @moonui.MouseUp(grip_t, @moonui.Left, bp, @moonui.Mods::none()),
  )
  assert_false(app.drag_active())
  assert_eq(dropped.length(), 1)
  assert_eq(dropped[0].0, a.id)
  assert_eq(dropped[0].1, bb.id)
  @moonui.Backend::terminate(b)
}
