///|
/// OpenTodo 复刻件的壳与状态（`T409`）。
///
/// `main.mbt` 只建窗口与跑事件循环；这一层把信号、数据与控件树接起来：
/// 侧栏切视图 → `set_dest`；勾选环点击 → `toggle`；快速添加条回车 → `add_task`。
/// 事实源是 `tasks`（`Array[Task]`），`sections_sig` 是它的派生（分组 + 版本号），
/// 增删勾都汇到 `refresh` 这一口。
///
/// 键控重建：`Section.rev` 参与 `for_list` 的键，勾一条任务只让**它所在那一组**
/// 的键变，其余组原地不动——与网页"勾选不整屏重渲"同一行为。

///|
pub(all) struct TodoApp[B] {
  b : B
  p : Palette
  /// T423：grip 拖拽——`begin_drag` 是 `App` 的方法，行内握把按下要调它。
  app : @moonui.App[B]
  mut tasks : Array[Task]
  mut dest : String
  /// 快速添加条的占位文案随视图变
  mut ph : String
  sections_sig : @moonui.Signal[Array[Section]]
  input_sig : @moonui.Signal[String]
  /// T414：侧栏可点档的快照信号（见 `SideState`）——侧栏挂在 reactive 上，
  /// 只由它读的信号触发重建，所以这几档合成一份走这里。
  side_sig : @moonui.Signal[SideState]
  mut next_id : Int32
  mut rev : Int32
  mut window : @moonui.Window[B]?
  /// Toast 卡（叠在主卡之上，需在挂窗后 `bring_to_front` 提到最上层）
  mut toast_wgt : @moonui.Widget[B]?
  /// —— T414：网页上可点的每一处的档（原先大半是死的，点了没反应）
  /// 侧栏分段控件：任务 / 笔记
  mut mode : String
  /// 顶栏演示条是否还挂着（点关闭就收掉）
  mut banner_on : Bool
  /// 侧栏「更多」展开与否
  mut more_on : Bool
  /// 侧栏分组头的「全部」链接：收 / 展
  mut all_on : Bool
  /// 卡片分组是否折叠（键 = 分组标题，'' 表示无头分组）
  mut folded : Array[String]
  /// 当前点开（悬停高亮）的一条任务 id
  mut sel_task : Int32
  /// 提醒条是否显示
  mut toast_on : Bool
  /// 快速添加条待套用的修饰：旗标点一下就把优先级带到回车录入的那条上
  mut q_prio : Int32
  mut q_due : Bool
  mut q_proj : Bool
  mut q_tag : Bool
  /// 快速添加输入框句柄（侧栏「添加任务」点它 = 聚焦过去）
  mut input_wgt : @moonui.Widget[B]?
  /// 顶栏条子句柄（关掉时要 `set_visible(false)`）
  mut banner_wgt : @moonui.Widget[B]?
  /// —— T423：卡片头「筛选 / 显示 / 排序」菜单的选中项落到这里的真实状态。
  /// 默认值与当前渲染一致（全部 / 标准 / 不排序 / 不显示已完成），选别的才变。
  mut filter : String
  mut sort : String
  mut density : String
  mut show_completed : Bool
}

///|
/// 建壳并把整棵树挂进窗口。真窗与 mock 判据共用这一份（`T340` 同一条纪律）。
pub fn[B : @moonui.Backend] TodoApp::build(
  app : @moonui.App[B],
) -> TodoApp[B] raise @moonui.UiError {
  let b = app.backend()
  let p = Palette::light()
  let todo = TodoApp::{
    b,
    p,
    app,
    tasks: demo_tasks.copy(),
    dest: "today",
    ph: "添加今天的任务…",
    sections_sig: @moonui.Signal([]),
    input_sig: @moonui.Signal(""),
    side_sig: @moonui.Signal(SideState::{
      mode: "tasks",
      more_on: false,
      all_on: true,
    }),
    next_id: 100,
    rev: 0,
    window: None,
    toast_wgt: None,
    mode: "tasks",
    banner_on: true,
    more_on: false,
    all_on: true,
    folded: [],
    sel_task: 0,
    toast_on: true,
    q_prio: 0,
    q_due: false,
    q_proj: false,
    q_tag: false,
    input_wgt: None,
    banner_wgt: None,
    filter: "",
    sort: "",
    density: "standard",
    show_completed: false,
  }
  // 整窗钉浅色：原生控件（输入框 / 下拉）不该跟随系统深色主题
  app.set_theme(@moonui.Theme::Light)
  app.set_style_override(Some(painter_base(p)))
  let window = app.create_window("OpenTodo", @moonui.LogicalSize(1000.0, 700.0))
  todo.window = Some(window)
  // T414：快捷键 ⌘P = 「整理」（按优先级重排）。`meta` 在 mac 半 = 物理 ⌘
  // （adapter_native.m:7897 的注记：bit3 meta ← Command，`ctrl` 留给物理 Ctrl）。
  let _ = app.register_shortcut(@moonui.Shortcut::meta("p"), fn(
    _,
  ) raise @moonui.UiError {
    todo.tidy()
  })
  let root = todo.build_root()
  window.set_content(root)
  window.show()
  todo.refresh()
  // Toast 卡叠在主卡之上：挂窗后把它的叶子提到窗口最上层（`raise_widget`
  // 假定"层叠 = 原生 z-order"，自绘面 / Scroll 内容在快照里会被主卡盖住）。
  match todo.toast_wgt {
    Some(t) => t.bring_to_front()
    None => ()
  }
  todo
}

///|
/// 跨平台的底样式：只铺底色与文字色，字号与字族交系统默认（`DrawList::Text`
/// 没有字族槽，设了也盖不到自绘面——两路都得是默认才自洽）。
fn painter_base(p : Palette) -> @moonui.Style {
  @moonui.style(background=Some(rgb(p.canvas)), foreground=Some(rgb(p.strong)))
}

///|
fn[B : @moonui.Backend] TodoApp::build_root(
  self : TodoApp[B],
) -> @moonui.Widget[B] raise @moonui.UiError {
  let b = self.b
  let p = self.p
  // 顶栏：T414 起「了解更多」/「帮助」/「关闭」都能点了
  let bn = banner(
    b,
    p,
    1000.0,
    fn() raise @moonui.UiError { self.show_feedback() },
    fn() raise @moonui.UiError { self.show_feedback() },
    fn() raise @moonui.UiError { self.close_banner() },
  )
  self.banner_wgt = Some(bn)
  let top = @moonui.Widget::column(b, 0.0, [bn])
  // —— 侧栏：随 `dest` / `side_sig`（T414 的可点档）重建
  let sidebar = @moonui.Widget::reactive(b, fn() raise @moonui.UiError {
    let cur = self.dest
    let st = self.side_sig.get()
    let dests = destinations(cur, self.tasks)
    sidebar(
      b,
      p,
      647.0,
      dests,
      side_groups(),
      st,
      fn(k) raise @moonui.UiError {
        self.set_dest(k)
        self.push_side()
      },
      fn(k) raise @moonui.UiError { self.set_mode(k) },
      fn() raise @moonui.UiError { self.toggle_more() },
      fn() raise @moonui.UiError { self.toggle_all() },
      fn() raise @moonui.UiError { self.focus_input() },
      fn() raise @moonui.UiError { self.show_feedback() },
      fn(k) raise @moonui.UiError { self.row_menu(k) },
    )
  })
  // —— 主卡
  let card = self.build_card()
  // T414：卡的水平描边比参考高 1 CSS（REF 顶/底 y90/y1382；MINE y88/y1380，卡高一致）。
  // 侧栏分段框是对齐的（都在 y178），不能动 body 整行；把卡自己在 body 里下移 1。
  let card2 = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::{ top: 1.0, end: 0.0, bottom: 0.0, start: 0.0, },
    @moonui.Widget::sized(b, Some(736.0), Some(647.0), card),
  )
  let body = @moonui.Widget::row(b, 0.0, [sidebar, card2]).cross_align(
    @moonui.CrossAlign::Start,
  )
  let body2 = @moonui.Widget::sized(b, Some(1000.0), Some(655.0), body)
  // —— 顶栏之下的整块留白（网页 2x 实测，逐行量得）：顶栏 36px 浅蓝，
  // y36 起一条 1px 深蓝底边线（PNG y72..73），再 8px 画布灰，卡与侧栏压在它之下
  // ——卡自带的那条 1px 顶边就是网页 y45 的整幅分隔线，所以这里不再另画一条。
  // 原先卡直接顶着顶栏、少那条深蓝边线，快照里上半屏比网页矮一截。
  //
  // 整块自绘而不是一串 spacer：1px 高的面单独摆会落在半个像素上被反走样摊成
  // 4 行，量出来比网页的线厚一倍；把深蓝线与灰底画在同一块面里就能整行对齐。
  // 见 `T411`。
  let gutter = face(b, 1000.0, 8.0, fn(dl, _env) {
    dl.fill_rect(0.0, 0.0, 1000.0, 1.0, rgb=0x375FBA)
    dl.fill_rect(0.0, 1.0, 1000.0, 7.0, rgb=p.canvas)
  })
  let shell = @moonui.Widget::column(b, 0.0, [top, gutter, body2])
  // —— Toast 叠在最上层（默认不显示）；四枚钮各自一档（T414）。
  let toast = toast(
    b,
    p,
    fn(kind : Int32) raise @moonui.UiError { self.snooze(kind) },
    fn() raise @moonui.UiError { self.snooze(3) },
  )
  // 用 Padding 把 Toast 钉到窗口右下角：作为叠放面的非弹性子项按自身尺寸摆放，
  // 内缩把卡推到 (632, 580)（网页实测：352×104，右/下各 16px 外边距）。
  let toast_pos = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::{ top: 580.0, end: 16.0, bottom: 16.0, start: 632.0, },
    toast,
  )
  self.toast_wgt = Some(toast)
  // 页面底色：网页版整块视口都是画布灰（#EEF0F2），主卡四周的留白由它铺出来。
  // 根 Panel 的底色在 mac 半铺不到没被子控件盖住的边角（快照里是透明像素），
  // 所以底色自己画一块满幅自绘面垫在最底——Stack 的层叠是子树倒序，先声明的
  // 就在最下，内容与其上的 Toast 都盖在它之上。
  let page_face = face(b, 1000.0, 700.0, fn(dl, _env) {
    dl.fill_rect(0.0, 0.0, 1000.0, 700.0, rgb=p.canvas)
  })
  let root = @moonui.Widget::stack(b, [
    page_face,
    @moonui.Widget::sized(b, Some(1000.0), Some(700.0), shell),
    toast_pos,
  ])
  let rp = @moonui.Widget::panel(b, root)
  rp.set_style(Some(@moonui.style(background=Some(rgb(p.canvas)))))
  rp
}

///|
/// 主卡：圆角 10 + 1px 边，上/右/下各 8px 外边距，内边距 32。
fn[B : @moonui.Backend] TodoApp::build_card(
  self : TodoApp[B],
) -> @moonui.Widget[B] raise @moonui.UiError {
  let b = self.b
  let p = self.p
  let w = 736.0
  // 头部（随 `dest` / `sections_sig` 重建）
  let head = @moonui.Widget::reactive(b, fn() raise @moonui.UiError {
    let hd = head_for(self.dest, self.tasks)
    let _ = self.sections_sig.get()
    card_head(
      b,
      p,
      hd,
      670.0,
      fn() raise @moonui.UiError { self.tidy() },
      fn() raise @moonui.UiError { self.filter_menu() },
      fn() raise @moonui.UiError { self.display_menu() },
      fn() raise @moonui.UiError { self.sort_menu() },
      fn() raise @moonui.UiError { self.more_menu() },
      fn() raise @moonui.UiError { self.show_feedback() },
      fn() raise @moonui.UiError { self.show_feedback() },
    )
  })
  // 快速添加条：输入框句柄留在外面挂 `bind_input` 与回车；四枚工具钮是**待套用**的
  // 修饰（T414），点一下记着、回车录入时套在新建的条目上。
  let (qa, input) = quick_add(
    b,
    p,
    670.0,
    self.ph,
    fn() raise @moonui.UiError { self.add_task() },
    fn() raise @moonui.UiError { self.pick_due() },
    fn() raise @moonui.UiError { self.pick_prio() },
    fn() raise @moonui.UiError { self.pick_project() },
    fn() raise @moonui.UiError { self.pick_label() },
  )
  self.input_wgt = Some(input)
  let _ = input.bind_input(self.input_sig)
  let _ = input.on(
    fn(ev) {
      match ev {
        @moonui.KeyDown(_, kp) =>
          @moonui.Shortcut::Shortcut("Enter").matches(kp)
        _ => false
      }
    },
    fn(_) raise @moonui.UiError { self.add_task() },
  )
  // 分组列表：键 = (分组名, 版本号)，勾一条只重建它那一组
  let list = @moonui.Widget::for_list(
    b,
    self.sections_sig,
    fn(s) { (s.title, s.rev) },
    fn(s) raise @moonui.UiError {
      section_view(
        b,
        p,
        s,
        655.0,
        fn(id) { self.task_of(id) },
        fn(id) raise @moonui.UiError { self.toggle(id) },
        fn(id) raise @moonui.UiError { self.cycle_prio(id) },
        fn(k) raise @moonui.UiError { self.toggle_fold(k) },
        fn(k) raise @moonui.UiError { self.move_all_today(k) },
        fn(k) raise @moonui.UiError { self.reschedule(k) },
        fn(id) raise @moonui.UiError { self.open_task(id) },
        fn(id) raise @moonui.UiError { self.schedule_task(id, 0) },
        fn(id) raise @moonui.UiError { self.task_menu(id) },
        self.sel_task,
        self.density,
        fn(id) { self.begin_task_drag(id) },
        fn(dragged, target) raise @moonui.UiError {
          self.drop_task(dragged, target)
        },
      )
    },
    2.0,
  )
  let list_pad = @moonui.Widget::padding(
    b,
    // T414：head 148 把 qa+scoll 顶推下 2 CSS；scoll 内容上移 2 抵消（列表保持对齐）。
    @moonui.EdgeInsets::{ top: 10.0, end: 0.0, bottom: 0.0, start: 0.0, },
    list,
  )
  // T423：卡片底「每日收尾」——挂列表末尾、随整卡滚动（参考在折下面）。复刻件没有
  // 每日收尾页，接「给你看一条消息」的回执档。
  let wrap = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::symmetric(4.0, 32.0),
    daily_wrap(b, p, 655.0, fn() raise @moonui.UiError {
      self.daily_wrap_action()
    }),
  )
  let col = @moonui.Widget::column(b, 10.0, [head, qa, list_pad, wrap])
  // —— T421：整卡滚动。参考站的滚动视口从**卡顶**起——拇指 y99 而卡顶 y92；卡头与
  // 快速添加条随列表一起滚。原先只有分组列表在卡内滚（视口顶 y603），拇指因此落在
  // 卡的中段、长度也只有参考的一半（612 对 301）。
  // 视口顶 = 卡顶 y92 + 边框 5 设备 + pad 顶 2 设备 = y99，与参考一致。内容侧顶内边距
  // 28 + 外层 pad 顶 1 = 29，与原先的顶内边距 29 相同，卡头绝对位置不动（整图 7.41 →
  // 7.16）。
  // 底 96 是**折下面的留白**：参考拇指 y99..710（长 612）反解出内容 2690 设备、
  // 视口 1282；本端内容只有 2498，差 192 设备 = 96 CSS。参考在折下面还有一段我们
  // 看不到的内容（单张静态参考图量不到），这段底留白是它的替身——只影响拇指长度与
  // 可滚行程，不影响任何可见像素。
  let content = @moonui.Widget::padding(
    b,
    @moonui.EdgeInsets::{ top: 28.0, end: 0.0, bottom: 96.0, start: 0.0, },
    col,
  )
  let scroll = @moonui.Widget::scroll(b, @moonui.Axis::Vertical, content)
  scroll.set_hover_style(None)
  // 弹性撑满剩余卡高：`sized(702, None)` 只钉宽，`set_expand(true)`（sized 是
  // layout-only，会被包成 `LayoutSpec::Expand`）让它吃 Column 的剩余主轴。
  // 702 不是笔误：参考视口 x578..1981 = 702 CSS，卡 736 CSS = 左 32 + 702 + 右 2。
  // 右边距只有 2、不是 32——中间那 32 CSS 空隙是**视口内的留白**（内容 655 CSS
  // 右缘 1888、滚动条轨道 1954..1981，都落在视口里），不是卡的右边距。见 T413。
  let scoll = @moonui.Widget::sized(b, Some(702.0), None, scroll)
  scoll.set_expand(true)
  let pad = @moonui.Widget::padding(
    b,
    // 底 32 -> 0：参考的列表一直延到卡底（末行 chip y1358..1381 与卡底 y1382 齐），
    // 32 的底内边距让滚动视口只到 y1320、把"较早"第 6 行（Write release notes，
    // 本应 y1328..1387）整个剪掉——参考可见 6 行、本端只 5 行。视口拉到底才见第 6 行。
    @moonui.EdgeInsets::{ top: 1.0, end: 0.0, bottom: 0.0, start: 32.0, },
    scoll,
  )
  let core = @moonui.Widget::panel(b, pad)
  core.set_style(
    Some(@moonui.style(background=Some(rgb(p.surface)), radius=Some(9.0))),
  )
  let m = core.margin(@moonui.EdgeInsets::{
    top: 0.0,
    end: 8.0,
    bottom: 8.0,
    start: 0.0,
  })
  boxrow(b, w, 654.0, p.surface, 10.0, p.border, m)
}

///|
/// 事实源 → 分组派生。版本号 `rev` 只在增删时 +1；勾选只让所在那组的 `rev` +1。
/// T414：`mode` 是侧栏分段控件那档——「笔记」档下任务列表整片不画（网页那栏是
/// 另一套数据，本复刻件没有笔记语料），切回「任务」原样回来。
fn[B] TodoApp::refresh(self : TodoApp[B]) -> Unit raise @moonui.UiError {
  match self.mode {
    "notes" => {
      self.sections_sig.set([])
      return
    }
    _ => ()
  }
  let secs = sections_for(self.dest, self.tasks, self.rev)
  // T423：卡片头「筛选 / 排序」的选中项落到这里的后处理——默认值不改变任何东西。
  let secs = self.apply_view(secs)
  let out : Array[Section] = []
  for s in secs {
    // 空组不画（网页也是这样：收件箱清空后整组消失）
    if s.tasks.length() > 0 {
      // T414：折叠态随 Section 走——键里带上 `rev`，折了它就整组重建。
      out.push(Section::{ ..s, folded: self.folded_of(s.title), })
    }
  }
  self.sections_sig.set(out)
}

///|
/// T423：把「筛选 / 排序」的档后处理到分组列表上。默认（全部 / 不排序）是恒等
/// 变换——与当前渲染一致，所以静态像素不受影响；选别的档才真的重排列表。
fn[B] TodoApp::apply_view(
  self : TodoApp[B],
  secs : Array[Section],
) -> Array[Section] {
  let out : Array[Section] = []
  for s in secs {
    let mut list = s.tasks
    if self.filter.length() > 0 {
      let kept : Array[Task] = []
      for t in list {
        if self.pass_filter(t) {
          kept.push(t)
        }
      }
      list = kept
    }
    if self.sort.length() > 0 {
      list = self.sort_list(list)
    }
    out.push(Section::{ ..s, count: list.length(), tasks: list, })
  }
  out
}

///|
/// 筛选档：全部 / 我的 / 共享的 / 有日期的 / 无日期的。
fn[B] TodoApp::pass_filter(self : TodoApp[B], t : Task) -> Bool {
  match self.filter {
    "mine" =>
      match t.assignee {
        Some(a) => a == "me"
        None => true
      }
    "shared" =>
      match t.assignee {
        Some(a) => a != "me"
        None => false
      }
    "dated" => t.due is Some(_)
    "undated" => t.due is None
    _ => true
  }
}

///|
/// 排序档：按优先级 / 按到期日 / 按创建时间 / 按标题（稳定插入排序）。
fn[B] TodoApp::sort_list(self : TodoApp[B], list : Array[Task]) -> Array[Task] {
  let out : Array[Task] = []
  for t in list {
    let mut pos = out.length()
    let mut i = 0
    while i < out.length() {
      if self.after(t, out[i]) {
        pos = i
        break
      }
      i = i + 1
    }
    if pos == out.length() {
      out.push(t)
    } else {
      out.push(out[out.length() - 1])
      let mut j = out.length() - 1
      while j > pos {
        out[j] = out[j - 1]
        j = j - 1
      }
      out[pos] = t
    }
  }
  out
}

///|
/// `t` 是否排在 `o` 之前（按当前排序档；相等返回 false 保持稳定）。
fn[B] TodoApp::before(self : TodoApp[B], t : Task, o : Task) -> Bool {
  match self.sort {
    "priority" => t.priority > o.priority
    "due" => {
      let tk = due_key(t)
      let ok = due_key(o)
      if tk != ok {
        tk < ok
      } else {
        let tt = time_key(t)
        let ot = time_key(o)
        tt < ot
      }
    }
    "created" => t.id < o.id
    "title" => t.title < o.title
    _ => false
  }
}

///|
/// 稳定排序的「小于」谓词。
fn[B] TodoApp::after(self : TodoApp[B], t : Task, o : Task) -> Bool {
  self.before(t, o)
}

///|
fn[B] TodoApp::task_of(self : TodoApp[B], id : Int32) -> Task {
  for t in self.tasks {
    if t.id == id {
      return t
    }
  }
  Task::{
    id,
    title: "",
    project: None,
    labels: [],
    priority: 0,
    due: None,
    at: None,
    estimate: 0,
    repeat: None,
    sub_done: 0,
    sub_total: 0,
    has_notes: false,
    via_api: false,
    assignee: None,
    section: None,
    comments: 0,
    done: false,
    order: 0,
  }
}

///|
/// 勾选切换：就地改事实源，所在组的 `rev` +1（键变 → 那一组 diff 重建）。
fn[B] TodoApp::toggle(
  self : TodoApp[B],
  id : Int32,
) -> Unit raise @moonui.UiError {
  let mut found = false
  for i in 0..<self.tasks.length() {
    if self.tasks[i].id == id {
      self.tasks[i] = Task::{
        id,
        title: self.tasks[i].title,
        project: self.tasks[i].project,
        labels: self.tasks[i].labels,
        priority: self.tasks[i].priority,
        due: self.tasks[i].due,
        at: self.tasks[i].at,
        estimate: self.tasks[i].estimate,
        repeat: self.tasks[i].repeat,
        sub_done: self.tasks[i].sub_done,
        sub_total: self.tasks[i].sub_total,
        has_notes: self.tasks[i].has_notes,
        via_api: self.tasks[i].via_api,
        assignee: self.tasks[i].assignee,
        section: self.tasks[i].section,
        comments: self.tasks[i].comments,
        done: !self.tasks[i].done,
        order: self.tasks[i].order,
      }
      found = true
      break
    }
  }
  if found {
    self.rev = self.rev + 1
    self.refresh()
  }
}

///|
/// 循环优先级：0 → 1 → 2 → 3 → 4 → 0（网页上点旗标是这一档）。
fn[B] TodoApp::cycle_prio(
  self : TodoApp[B],
  id : Int32,
) -> Unit raise @moonui.UiError {
  for i in 0..<self.tasks.length() {
    if self.tasks[i].id == id {
      let n = self.tasks[i].priority
      self.tasks[i] = {
        ..self.tasks[i],
        priority: if n >= 4 {
          0
        } else {
          n + 1
        },
      }
      break
    }
  }
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// 删除一条（操作簇的"更多"里走）。
fn[B] TodoApp::delete(
  self : TodoApp[B],
  id : Int32,
) -> Unit raise @moonui.UiError {
  let keep : Array[Task] = []
  for t in self.tasks {
    if t.id != id {
      keep.push(t)
    }
  }
  self.tasks = keep
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// T423：任务行 grip 按下——发起拖放会话（载荷 = 任务 id 字符串）。
/// 在行内 `on_bubble(MouseDown)` 里调（派发途中，`begin_drag` 的锚点账成立）。
fn[B : @moonui.Backend] TodoApp::begin_task_drag(
  self : TodoApp[B],
  id : Int32,
) -> Unit {
  let _ = self.app.begin_drag(id.to_string())
}

///|
/// T423：任务行 grip 拖拽落点——把 `dragged` 移到 `target` 前（同一分组内）。
/// 分组由到期日派生（`sections_for`），拖拽只重排**组内顺序**；落点跨组则不动
/// （跨组的到期日改写是另一档操作，见「移至项目/移至分组」菜单）。
/// 重排以 `order` 字段落账：整组重编号 0..n-1，`sort_rows` 把它当主键。
fn[B] TodoApp::drop_task(
  self : TodoApp[B],
  dragged : Int32,
  target : Int32,
) -> Unit raise @moonui.UiError {
  if dragged == target {
    return
  }
  // 当前渲染的分组（含筛选/排序后处理）里找同时含 dragged 和 target 的那组。
  let secs = self.apply_view(sections_for(self.dest, self.tasks, self.rev))
  let mut sec_tasks : Array[Task]? = None
  for s in secs {
    let mut has_d = false
    let mut has_t = false
    for t in s.tasks {
      if t.id == dragged {
        has_d = true
      }
      if t.id == target {
        has_t = true
      }
    }
    if has_d && has_t {
      sec_tasks = Some(s.tasks)
      break
    }
  }
  let list = match sec_tasks {
    Some(l) => l
    None => return
  }
  let mut di = -1
  let mut ti = -1
  for i, t in list {
    if t.id == dragged {
      di = i
    }
    if t.id == target {
      ti = i
    }
  }
  if di < 0 || ti < 0 || di == ti {
    return
  }
  // 新排列：抽走 dragged，在 target 前落位。
  let new_list : Array[Task] = []
  for i, t in list {
    if i == di {
      continue
    }
    if i == ti {
      new_list.push(list[di])
    }
    new_list.push(t)
  }
  // 整组重编号 0..n-1（`order` 是 `sort_rows` 主键 → 组内完全按手动排列）。
  for j, t in new_list {
    for k in 0..<self.tasks.length() {
      if self.tasks[k].id == t.id {
        self.tasks[k] = { ..self.tasks[k], order: j, }
        break
      }
    }
  }
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// 回车录入：文本进当前视图的"未分组"位置，日期按今天算。
fn[B] TodoApp::add_task(self : TodoApp[B]) -> Unit raise @moonui.UiError {
  let txt = self.input_sig.peek()
  if txt.length() == 0 {
    return
  }
  let id = self.next_id
  self.next_id = id + 1
  // T414：快速添加条四枚工具钮是**待套用**的修饰——回车时套在新建的条目上。
  // 旗标 → 优先级（1..4）、日历 → 无日期（网页那档是"今天"与"无"切换）、
  // 文件夹 → 默认挂到 Home 项目、标签 → 挂一枚 open 标签。
  let t = Task::{
    id,
    title: txt,
    project: if self.q_proj {
      Some("home")
    } else {
      None
    },
    labels: if self.q_tag {
      ["waiting"]
    } else {
      []
    },
    priority: self.q_prio,
    due: if self.q_due {
      None
    } else {
      Some(DEMO_TODAY)
    },
    at: None,
    estimate: 0,
    repeat: None,
    sub_done: 0,
    sub_total: 0,
    has_notes: false,
    via_api: false,
    assignee: None,
    section: None,
    comments: 0,
    done: false,
    order: 0,
  }
  self.tasks.push(t)
  self.input_sig.set("")
  // T414：加完清掉待套用的修饰（网页那档：提交后工具栏回到默认）。
  self.q_prio = 0
  self.q_due = false
  self.q_proj = false
  self.q_tag = false
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// 切视图：改 `dest`（侧栏与卡片头部的 `reactive` 各自重建）+ 占位文案 + 分组。
fn[B] TodoApp::set_dest(
  self : TodoApp[B],
  key : String,
) -> Unit raise @moonui.UiError {
  if key == self.dest {
    return
  }
  self.dest = key
  self.ph = match key {
    "today" => "添加今天的任务…"
    "inbox" => "向收件箱添加任务…"
    _ => "添加任务…"
  }
  self.refresh()
}

///|
/// 供白盒测试读的状态切片（不碰原生层，mock 后端上也能跑）。
pub fn[B] TodoApp::sections(self : TodoApp[B]) -> Array[Section] {
  self.sections_sig.peek()
}

///|
pub fn[B] TodoApp::current(self : TodoApp[B]) -> String {
  self.dest
}

///|
/// T414：把侧栏那几档打包推给 `side_sig`——侧栏挂在 reactive 上，只由它读的信号
/// 触发重建，所以"点了一下"要真的让栏子重摆，就得走这里。
fn[B] TodoApp::push_side(self : TodoApp[B]) -> Unit raise @moonui.UiError {
  self.side_sig.set(SideState::{
    mode: self.mode,
    more_on: self.more_on,
    all_on: self.all_on,
  })
}

///|
/// 弹一份真菜单：`MenuNode` 列表直接进 `show_context_menu`。`show_context_menu`
/// 的选中解析发生在同步嵌套循环里（`T86①`），`MenuItem.on` 的处理器当场跑——
/// 与菜单栏的 `MenuSelect` 回流不是一条路（`backend.mbt` 注记）。
fn[B : @moonui.Backend] TodoApp::menu_show(
  self : TodoApp[B],
  title : String,
  nodes : Array[@moonui.MenuNode],
) -> Unit raise @moonui.UiError {
  let _ = @moonui.Backend::show_context_menu(
    self.b,
    @moonui.Menu::Menu(title, nodes),
  )
}

///|
/// 一枚带处理器的菜单项（`MenuNode::Item`）。处理器捕获 `f`（外层闭包再捕获
/// `self` 与 `id`），在 `show_context_menu` 的嵌套循环里选中即跑（`T423`）。
fn menu_item(
  label : String,
  f : () -> Unit raise @moonui.UiError,
) -> @moonui.MenuNode {
  let it = @moonui.MenuItem::MenuItem(label)
  let _ = it.on(fn(_) raise @moonui.UiError { f() })
  @moonui.MenuNode::Item(it)
}

///|
/// T423：任务行「更多操作」（dots）——不再是直接删，弹真菜单。参考站
/// `/tmp/otmain.js` 的 `list.*` 动作键给的是这一档（完成 / 编辑 / 显示详情 /
/// 标签… / 移至项目… / 指派… / 移至废纸篓）。复刻件没有专注 / 计时 / 标签 /
/// 项目选择这些浮层，先把它们接到「给你看一条消息」的回执档（`show_feedback`），
/// 其余接真实状态变化：完成 → 勾选、编辑 / 显示详情 → 记当前点开的、
/// 移至废纸篓 → 删。
fn[B : @moonui.Backend] TodoApp::task_menu(
  self : TodoApp[B],
  id : Int32,
) -> Unit raise @moonui.UiError {
  let nodes : Array[@moonui.MenuNode] = [
    menu_item("添加到专注", fn() raise @moonui.UiError {
      self.show_feedback()
    }),
    menu_item("开始计时", fn() raise @moonui.UiError {
      self.show_feedback()
    }),
    menu_item("开始专注", fn() raise @moonui.UiError {
      self.show_feedback()
    }),
    @moonui.MenuNode::Separator,
    menu_item("完成", fn() raise @moonui.UiError { self.toggle(id) }),
    menu_item("编辑", fn() raise @moonui.UiError { self.open_task(id) }),
    menu_item("显示详情", fn() raise @moonui.UiError { self.open_task(id) }),
    menu_item("打开详情", fn() raise @moonui.UiError { self.open_task(id) }),
    @moonui.MenuNode::Separator,
    menu_item("标签…", fn() raise @moonui.UiError { self.show_feedback() }),
    menu_item("调整顺序…", fn() raise @moonui.UiError {
      self.show_feedback()
    }),
    menu_item("移至项目…", fn() raise @moonui.UiError {
      self.show_feedback()
    }),
    menu_item("移至分组…", fn() raise @moonui.UiError {
      self.show_feedback()
    }),
    menu_item("指派…", fn() raise @moonui.UiError { self.show_feedback() }),
    @moonui.MenuNode::Separator,
    menu_item("移至废纸篓", fn() raise @moonui.UiError { self.delete(id) }),
  ]
  self.menu_show("1 项任务", nodes)
}

///|
/// T423：侧栏收藏夹 / 项目行的行尾「⋯」——弹一份行菜单（重命名 / 在侧边栏中查找 /
/// 复制 / 删除）。复刻件没有项目 / 收藏夹编辑浮层，先把它们接「给你看一条消息」的
/// 回执档；点开菜单本身就是"有反应"。
fn[B : @moonui.Backend] TodoApp::row_menu(
  self : TodoApp[B],
  key : String,
) -> Unit raise @moonui.UiError {
  let nodes : Array[@moonui.MenuNode] = [
    menu_item("重命名", fn() raise @moonui.UiError { self.show_feedback() }),
    menu_item("在侧边栏中查找", fn() raise @moonui.UiError {
      self.show_feedback()
    }),
    @moonui.MenuNode::Separator,
    menu_item("复制", fn() raise @moonui.UiError { self.show_feedback() }),
    menu_item("删除", fn() raise @moonui.UiError { self.show_feedback() }),
  ]
  self.menu_show(key, nodes)
}

///|
/// T423：卡片头「筛选」——选中项真正落到 `filter` 档并重算列表。
/// 原先只 `popup` 弹出来、选中不生效（T414 的已知缺口）。
fn[B : @moonui.Backend] TodoApp::filter_menu(
  self : TodoApp[B],
) -> Unit raise @moonui.UiError {
  let nodes : Array[@moonui.MenuNode] = [
    menu_item("全部", fn() raise @moonui.UiError { self.set_filter("") }),
    menu_item("我的", fn() raise @moonui.UiError { self.set_filter("mine") }),
    menu_item("共享的", fn() raise @moonui.UiError {
      self.set_filter("shared")
    }),
    @moonui.MenuNode::Separator,
    menu_item("有日期的", fn() raise @moonui.UiError {
      self.set_filter("dated")
    }),
    menu_item("无日期的", fn() raise @moonui.UiError {
      self.set_filter("undated")
    }),
  ]
  self.menu_show("筛选", nodes)
}

///|
/// T423：卡片头「显示」——紧凑 / 标准 / 宽松落到 `density` 档，「显示已完成」
/// 是勾选项落到 `show_completed`。原先只弹不生效。
fn[B : @moonui.Backend] TodoApp::display_menu(
  self : TodoApp[B],
) -> Unit raise @moonui.UiError {
  let done = @moonui.MenuItem::checkbox("显示已完成")
  done.checked = self.show_completed
  let _ = done.on(fn(_) raise @moonui.UiError { self.toggle_show_completed() })
  let nodes : Array[@moonui.MenuNode] = [
    menu_item("紧凑", fn() raise @moonui.UiError {
      self.set_density("compact")
    }),
    menu_item("标准", fn() raise @moonui.UiError {
      self.set_density("standard")
    }),
    menu_item("宽松", fn() raise @moonui.UiError {
      self.set_density("spacious")
    }),
    @moonui.MenuNode::Separator,
    @moonui.MenuNode::Item(done),
  ]
  self.menu_show("显示", nodes)
}

///|
/// T423：卡片头「排序」——选中项真正落到 `sort` 档并重排列表。
/// 原先只弹不生效。
fn[B : @moonui.Backend] TodoApp::sort_menu(
  self : TodoApp[B],
) -> Unit raise @moonui.UiError {
  let nodes : Array[@moonui.MenuNode] = [
    menu_item("按优先级", fn() raise @moonui.UiError {
      self.set_sort("priority")
    }),
    menu_item("按到期日", fn() raise @moonui.UiError {
      self.set_sort("due")
    }),
    menu_item("按创建时间", fn() raise @moonui.UiError {
      self.set_sort("created")
    }),
    @moonui.MenuNode::Separator,
    menu_item("按标题", fn() raise @moonui.UiError { self.set_sort("title") }),
  ]
  self.menu_show("排序", nodes)
}

///|
/// T423：卡片头「更多」——新建任务把光标送进快速添加条，其余唤提醒条当回执。
/// 原先只弹不生效。
fn[B : @moonui.Backend] TodoApp::more_menu(
  self : TodoApp[B],
) -> Unit raise @moonui.UiError {
  let nodes : Array[@moonui.MenuNode] = [
    menu_item("新建任务", fn() raise @moonui.UiError { self.focus_input() }),
    menu_item("新建分组", fn() raise @moonui.UiError {
      self.show_feedback()
    }),
    @moonui.MenuNode::Separator,
    menu_item("导出…", fn() raise @moonui.UiError { self.show_feedback() }),
    menu_item("设置…", fn() raise @moonui.UiError { self.show_feedback() }),
  ]
  self.menu_show("更多", nodes)
}

///|
/// T414：侧栏分段控件——任务 / 笔记。笔记档下任务列表整片不画（切回原样回来）。
fn[B] TodoApp::set_mode(
  self : TodoApp[B],
  key : String,
) -> Unit raise @moonui.UiError {
  if key == self.mode {
    return
  }
  self.mode = key
  self.sel_task = 0
  self.push_side()
  self.refresh()
}

///|
/// T414：顶栏演示条的「关闭」——整条收掉。
fn[B : @moonui.Backend] TodoApp::close_banner(
  self : TodoApp[B],
) -> Unit raise @moonui.UiError {
  if !self.banner_on {
    return
  }
  self.banner_on = false
  match self.banner_wgt {
    Some(w) => {
      let _ = w.set_visible(false)
    }
    None => ()
  }
}

///|
/// T414：侧栏「更多」点开 / 收起。
fn[B] TodoApp::toggle_more(self : TodoApp[B]) -> Unit raise @moonui.UiError {
  self.more_on = !self.more_on
  self.push_side()
}

///|
/// T414：侧栏分组头右侧的「全部」——收起来看全部 / 再点展开。
fn[B] TodoApp::toggle_all(self : TodoApp[B]) -> Unit raise @moonui.UiError {
  self.all_on = !self.all_on
  self.push_side()
}

///|
/// T414：折叠 / 展开卡片里的一个分组（键 = 分组标题，'' 是无头分组）。
/// 折叠态跟着 Section 走：键里带上 `rev`，`refresh` 时整组重建。
fn[B] TodoApp::toggle_fold(
  self : TodoApp[B],
  key : String,
) -> Unit raise @moonui.UiError {
  let mut has = false
  for k in self.folded {
    if k == key {
      has = true
    }
  }
  if has {
    let keep : Array[String] = []
    for k in self.folded {
      if k != key {
        keep.push(k)
      }
    }
    self.folded = keep
  } else {
    self.folded.push(key)
  }
  self.rev = self.rev + 1
  self.refresh()
}

///|
fn[B] TodoApp::folded_of(self : TodoApp[B], key : String) -> Bool {
  for k in self.folded {
    if k == key {
      return true
    }
  }
  false
}

///|
/// T414：分组头「全部移至今天」——这一组整组挪到今天。
fn[B] TodoApp::move_all_today(
  self : TodoApp[B],
  key : String,
) -> Unit raise @moonui.UiError {
  let secs = sections_for(self.dest, self.tasks, self.rev)
  for s in secs {
    if s.title != key {
      continue
    }
    for i in 0..<self.tasks.length() {
      let t = self.tasks[i]
      let mut in_sec = false
      for x in s.tasks {
        if x.id == t.id {
          in_sec = true
        }
      }
      if in_sec && !t.done {
        self.tasks[i] = Task::{ ..t, due: Some(DEMO_TODAY), }
      }
    }
  }
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// T414：分组头「重新安排…」——这一组整组推到明天。
fn[B] TodoApp::reschedule(
  self : TodoApp[B],
  key : String,
) -> Unit raise @moonui.UiError {
  let secs = sections_for(self.dest, self.tasks, self.rev)
  for s in secs {
    if s.title != key {
      continue
    }
    for i in 0..<self.tasks.length() {
      let t = self.tasks[i]
      let mut in_sec = false
      for x in s.tasks {
        if x.id == t.id {
          in_sec = true
        }
      }
      if in_sec && !t.done {
        self.tasks[i] = Task::{ ..t, due: Some(add_days(DEMO_TODAY, 1)), }
      }
    }
  }
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// T414：卡片头部的「整理」（快捷键 ⌘P）——按优先级重排：优先级高的浮上去。
/// 与网页那档同一语义：不改事实，只改序。
fn[B] TodoApp::tidy(self : TodoApp[B]) -> Unit raise @moonui.UiError {
  let n = self.tasks.length()
  for i in 0..<n {
    let mut best = i
    for j in (i + 1)..<n {
      if self.tasks[j].priority > self.tasks[best].priority {
        best = j
      }
    }
    if best != i {
      let tmp = self.tasks[i]
      self.tasks[i] = self.tasks[best]
      self.tasks[best] = tmp
    }
  }
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// T414：侧栏「添加任务」= 网页上那一档：把光标送进快速添加条。
/// 走 `Backend::focus_widget`（原生焦点是逐窗口的，要同时给窗与控件两只句柄）。
fn[B : @moonui.Backend] TodoApp::focus_input(
  self : TodoApp[B],
) -> Unit raise @moonui.UiError {
  match (self.window, self.input_wgt) {
    (Some(win), Some(w)) =>
      match w.handle() {
        Some(h) => {
          let _ = @moonui.Backend::focus_widget(self.b, win.handle(), h)
        }
        None => ()
      }
    _ => ()
  }
}

///|
/// T414：快速添加条右侧的四枚工具钮。它们是**待套用**的修饰——点一下记着，
/// 回车录入时套在新建的条目上；再点一次取消。
fn[B] TodoApp::pick_due(self : TodoApp[B]) -> Unit raise @moonui.UiError {
  self.q_due = !self.q_due
  self.rev = self.rev + 1
  self.refresh()
}

///|
fn[B] TodoApp::pick_prio(self : TodoApp[B]) -> Unit raise @moonui.UiError {
  self.q_prio = if self.q_prio >= 4 { 0 } else { self.q_prio + 1 }
  self.rev = self.rev + 1
  self.refresh()
}

///|
fn[B] TodoApp::pick_project(self : TodoApp[B]) -> Unit raise @moonui.UiError {
  self.q_proj = !self.q_proj
  self.rev = self.rev + 1
  self.refresh()
}

///|
fn[B] TodoApp::pick_label(self : TodoApp[B]) -> Unit raise @moonui.UiError {
  self.q_tag = !self.q_tag
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// T423：卡片头「筛选」菜单选中项——落到状态并重算列表（默认「全部」）。
fn[B] TodoApp::set_filter(
  self : TodoApp[B],
  k : String,
) -> Unit raise @moonui.UiError {
  self.filter = k
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// T423：卡片头「排序」菜单选中项——落到状态并重排列表。
fn[B] TodoApp::set_sort(
  self : TodoApp[B],
  k : String,
) -> Unit raise @moonui.UiError {
  self.sort = k
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// T423：卡片头「显示」菜单的紧凑 / 标准 / 宽松——落到状态。
/// 行高那一档的渲染应用是后续件（本端静态像素口径钉在标准档），先给真实状态。
fn[B] TodoApp::set_density(
  self : TodoApp[B],
  k : String,
) -> Unit raise @moonui.UiError {
  self.density = k
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// T423：卡片头「显示」菜单的「显示已完成」勾选——落到状态。
fn[B] TodoApp::toggle_show_completed(
  self : TodoApp[B],
) -> Unit raise @moonui.UiError {
  self.show_completed = !self.show_completed
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// 读回：筛选 / 排序 / 密度 / 显示已完成（供判据与菜单勾选态用）。
pub fn[B] TodoApp::view_filter(self : TodoApp[B]) -> String {
  self.filter
}

///|
pub fn[B] TodoApp::view_sort(self : TodoApp[B]) -> String {
  self.sort
}

///|
pub fn[B] TodoApp::view_density(self : TodoApp[B]) -> String {
  self.density
}

///|
pub fn[B] TodoApp::view_show_completed(self : TodoApp[B]) -> Bool {
  self.show_completed
}

///|
/// T414：提醒条那四枚钮各自一档：延后 10 分钟 / 1 小时 / 明天 09:00 / 忽略。
/// 前三档把提醒改期后条子收掉（网页那档），忽略是直接收掉。
fn[B : @moonui.Backend] TodoApp::snooze(
  self : TodoApp[B],
  kind : Int32,
) -> Unit raise @moonui.UiError {
  self.toast_on = false
  match self.toast_wgt {
    Some(w) => {
      let _ = w.set_visible(false)
    }
    None => ()
  }
  // kind：0 = 延后 10 分钟、1 = 1 小时、2 = 明天 09:00、3 = 忽略。
  // 前三档把到期挪走（这里挪到明天，复刻件没有分钟级钟），忽略不动事实源。
  if kind < 3 {
    for i in 0..<self.tasks.length() {
      let t = self.tasks[i]
      match t.due {
        Some(_) =>
          self.tasks[i] = Task::{ ..t, due: Some(add_days(DEMO_TODAY, 1)), }
        None => ()
      }
    }
    self.rev = self.rev + 1
    self.refresh()
  }
}

///|
/// T414：把一条任务的到期挪到指定日期（行上的排期钮 / 快速添加的日历钮走这里）。
fn[B] TodoApp::schedule_task(
  self : TodoApp[B],
  id : Int32,
  day : Int32,
) -> Unit raise @moonui.UiError {
  for i in 0..<self.tasks.length() {
    if self.tasks[i].id == id {
      self.tasks[i] = Task::{
        ..self.tasks[i],
        due: Some(add_days(DEMO_TODAY, day)),
      }
    }
  }
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// T414：行上的编辑钮——网页是弹层，复刻件把这条记为「当前点开的」，
/// 让行高亮与侧栏计数跟着走（原先是 `raise Unsupported`，点上去直接报错）。
fn[B] TodoApp::open_task(
  self : TodoApp[B],
  id : Int32,
) -> Unit raise @moonui.UiError {
  self.sel_task = id
  self.rev = self.rev + 1
  self.refresh()
}

///|
/// T423：卡片底「每日收尾」——参考站是 `list.evening`/`go.dailyNote`（进每日收尾
/// 页）。复刻件没有每日收尾页，这一档把提醒条唤出来当回执（真实可见的状态变化）。
fn[B : @moonui.Backend] TodoApp::daily_wrap_action(
  self : TodoApp[B],
) -> Unit raise @moonui.UiError {
  self.show_feedback()
}

///|
/// T414：账号行 / 铃铛 / 顶栏的「了解更多」与「帮助」——复刻件没有通知中心，
/// 这一档把提醒条唤出来当回执（它本来就画在窗里，等于"给你看一条消息"）。
fn[B : @moonui.Backend] TodoApp::show_feedback(
  self : TodoApp[B],
) -> Unit raise @moonui.UiError {
  self.toast_on = true
  match self.toast_wgt {
    Some(w) => {
      let _ = w.set_visible(true)
    }
    None => ()
  }
}

///|
/// T414：读回——供判据与 UI 的自绘面用。
pub fn[B] TodoApp::mode(self : TodoApp[B]) -> String {
  self.mode
}

///|
pub fn[B] TodoApp::side(self : TodoApp[B]) -> SideState {
  self.side_sig.peek()
}

///|
pub fn[B] TodoApp::folded(self : TodoApp[B]) -> Array[String] {
  self.folded
}

///|
pub fn[B] TodoApp::sel(self : TodoApp[B]) -> Int32 {
  self.sel_task
}

///|
pub fn[B] TodoApp::banner_shown(self : TodoApp[B]) -> Bool {
  self.banner_on
}

///|
pub fn[B] TodoApp::toast_shown(self : TodoApp[B]) -> Bool {
  self.toast_on
}
