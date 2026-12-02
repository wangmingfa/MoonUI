///|
/// App 与事件循环（设计文档 §11、§27，开发顺序 §48 第 07/08 步：Lifecycle + App）。
///
/// 本版本 MoonBit 的 trait 不是类型、也没有 `dyn`，所以 App 对后端做**静态分发**：
/// `App[MockBackend]` 用于无头测试，真后端是 `App[NativeBackend]`（经前台门
/// `@moonui_app.new_app()` 拿）。
/// 后端因此是编译期选定的，符合 §34/§35 "每个平台预编译对应后端" 的方向；
/// 代价是同一个 App 不能同时挂两个后端，也不能在运行期换后端。
///
/// `run()` 的退出契约（headless 与真实后端的差异必须写清楚）：
/// - 真实后端的 `poll_event` 阻塞到有事件或主循环关闭，返回 `None` 只表示"循环结束"；
/// - `MockBackend` 的队列空即返回 `None`，所以 `run()` 等于"把注入的事件排空"，
///   这让 §37 的集成测试在没有任何显示环境的 CI 上也能跑完整生命周期。
/// 两种情况下 `run()` 都不忙等：一整轮既没有任务也没有事件就退出。

///|
/// 一条事件订阅。handler 允许失败（控件操作本身就会 `raise UiError`），
/// 失败从 `dispatch` 传出并结束循环——App 不做"吞掉异常继续跑"的隐藏策略（§33）。
pub(all) struct Subscription {
  id : Int32
  target : EventTarget
  /// `T57`：种类过滤器，与控件级 `Widget::on` 的 `accept` 同形。
  /// target 只认"这只控件"，过滤器再筛"哪一种事件"——`on_event` 是恒真过滤器的糖。
  accept : (Event) -> Bool
  handler : (Event) -> Unit raise UiError
}

///|
/// 排队任务（`T85①`）的取消句柄。与订阅 id（`Subscription`）是两个独立编号空间；
/// seq 从 1 起，0 永不分配，所以"没有句柄"有明确的哨兵。
#derive(Debug, Eq)
pub(all) struct TaskId {
  seq : Int32
}

///|
/// `T86⑧` 长按判据的常量，默认值记案：
/// - `LONG_PRESS_DURATION_MS = 400`——按下后保持到这个毫数且未超移动阈值才补发
///   长按。取 Android `ViewConfiguration` 的 `LONG_PRESS_TIMEOUT`（400ms）同档；
///   iOS 用 500ms，两者都在"手指没有在点、也没有在拖"的人类节奏上，400 是
///   更跟手的那档，也是各平台里常见的默认。
/// - `LONG_PRESS_MOVE_THRESHOLD = 8.0`（逻辑像素）——移动超过这个距离取消识别。
///   取触摸 slop 的惯用档（Android `TouchSlop` 一档、逻辑 8pt）：低于它仍算
///   "按住没动"，高于它就是拖动手势的开始。
///
/// 两个都是框架默认值，不做配置口——判据钉的就是这对默认下的行为。
pub const LONG_PRESS_DURATION_MS : Int32 = 400

///|
/// 见上：移动阈值（逻辑像素），超出即取消（按下点的距离，不是增量）。
pub const LONG_PRESS_MOVE_THRESHOLD : Double = 8.0

///|
/// 一条还在识别中的按住（`T86⑧`）：谁收到的 `MouseDown`、按下点在哪、
/// 时刻注入（`T84` 先例）读到的是第几毫。进程级鼠标监听只保证按下/抬起
/// 到达 MoonBit，"按了多久"由 Core 在这条账上计时，零 C。
struct PressPending {
  target : EventTarget
  start : LogicalPoint
  started : Int32
}

///|
/// 跨控件拖放的会话账（`T102` 第二十四刀，纯 Core）：载荷 + 绑定的窗口。
/// 会话从"按下后拖动"里来、到"左键抬起"为止——锚定窗口是因为命中测试
/// 要有一棵内容树可走（`Window::widget_at`），跨窗拖动不做（没有真实
/// 消费者，哪天真要拖出窗口那是平台 DnD 的账，不是这一条）。
struct DragSession {
  payload : String
  window_target : EventTarget
}

///|
/// 任务队列里的一条：句柄 + 任务本体。队列只被 UI 线程碰——跨线程投递走平台
/// 层的投递原语（后端侧），落到这条队列时已经是 UI 线程代码了（§47 风险 3 的
/// 收口：不加锁，靠"外来投递经投递原语变成 UI 线程投递"）。
struct PostedTask {
  id : TaskId
  task : () -> Unit raise UiError
}

///|
/// 定时投递的一条（`T152`）：到点才排进 `posted`，在此之前挂在 App 的定时账上。
///
/// 与 `PostedTask` 共用 `TaskId` 编号空间——撤回一条定时任务与撤回一条排队任务
/// 是同一件事（`cancel_task` 两本账都搜）。`due` 是注入时钟（`anim_clock`）上的
/// 毫秒读数，不是墙钟：Core 一行不读时钟（`T84` 先例）。
///
/// `T221`：`due = clock() + delay_ms` 是同一只截断钟上的**模 2^32 残差**，不是
/// 一个可以比大小的时刻。真后端的钟是 int64 开机毫秒截成 Int32（`T219`），跨过
/// `2^31` 那一圈读数变负，残差也跟着从正数那头绕到负数那头。所以**到期判定只准
/// 用差值**（`now - due >= 0`，见 `drain_timed`），残差之间比绝对大小没有意义：
/// `due <= now` 在"回绕前排下的正数 `due` 对上回绕后的负数 `now`"这一格永远为假，
/// 那条任务最长 24.8 天不被认为到期。差值口径的正确窗口是 `|真实差| < 2^31`
/// 毫秒，本仓所有延迟档都在窗口内。
struct TimedTask {
  id : TaskId
  due : Int32
  task : () -> Unit raise UiError
}

///|
/// `T198`：周期任务的句柄——**领一次、长期持有**，而不是每点一次火换一个新号。
///
/// 手写一条"每 N 毫秒跑一次、不需要时自己停"的链要三样东西：装闭包的盒子
/// （闭包得能引用它自己才能自续）、一个"还活着没有"的布尔、以及"停链之后不让
/// 已经在队列里的那一拍把链接回去"的判据。三样都得分**点火处**与**链尾**各判
/// 一遍，判漏一处就是两种真窗症状：同一条链挂了两条分支（帧率翻倍），或者停播
/// 之后再也点不着。
///
/// 收进这只值之后，调用方只剩"点火 / 停链"两个动作，都幂等；残影拍由 `gen`
/// 判掉——`cancel_task` 撤不掉**已经到期搬进排队账**的那一拍（`T152`：到期即搬，
/// 搬走就离开 `timed` 了），`gen` 是唯一拦得住它的东西。
pub struct Ticker {
  /// 第几轮。点火与停链各 +1：链上每一拍投递时带上自己那一轮的号，跑之前对
  /// 一下，对不上就是残影。
  mut gen : Int32
  /// 排着的那一拍的定时句柄（`post_after` 发的号）。`None` = 现在没有排着的拍：
  /// 还没点火、已经停链、或者正跑在 `task` 本体里。
  mut id : TaskId?
}

///|
pub struct App[B] {
  backend : B
  mut subs : Array[Subscription]
  windows : Array[Window[B]]
  mut posted : Array[PostedTask]
  mut next_sub_id : Int32
  mut running : Bool
  mut quit_requested : Bool
  mut finished : Bool
  mut theme : Theme
  // `T199`：应用显式指定的配色（`set_palette`）。Some 时压过 theme 解析出来的
  // 那一份——主题只表示"跟随系统/深/浅"，管不到自定义色板；两者都想要时，先
  // `set_palette` 定色板、`set_theme` 会把这块覆盖清掉（见 `set_theme` 段注）。
  mut palette_override : Palette?
  // 统一外观（跨平台）：叠在配色默认样式之上的那份底样式。字体族/字号这类
  // "全应用一个样"的选择放这里，控件沿 Theme -> 父 -> 自身层叠继承，三端
  // 原生 adapter 从 set_widget_style/font_family 通道收到同一份值（§32 的
  // 原生外观是"没设时"的兜底，不是"不许设"）。None = 没有覆盖（默认）。
  mut style_override : Style?
  // 应用级字族（`T314`）：`set_font_family` 的账，作为底样式最后一层叠上去。
  // 与 `style_override` 分开记，是因为两者是两条正交的选择——这条只回答
  // "整个应用用哪一族字"，不碰字号/颜色；两者都设时字族以这条为准。
  // None = 跟随系统默认字体（§32），三端各取自己的 UI 字体。
  mut font_family : String?
  // T84 帧钟（加法）：时刻注入——动画泵的"当前时刻"从这里来，Core 一行不读
  // 时钟（不可测）。None 默认 = 动画退化为"变更点当圈直接落"，与无动画树
  // 逐位同值；前台门注入平台的钟（native 是现成的 native_time_ms），Mock
  // 测试注入自控的参数。
  mut anim_clock : (() -> Int32)?
  // T84 帧钟开关：激活→退场的切换沿各发一次 wake(active)。前台门用它把
  // 原生后端的等待预算换成 8ms 档（激活期）/ -1（退场后）；Mock 测试注入
  // 记录器，判据"激活期等待预算改短"就是断言它。None = 没人要听。
  mut anim_wake : ((Bool) -> Unit)?
  // 当前激活的动画账条数（泵每圈收拾）。0 = 无激活动画，泵一圈只花一次
  // 比较——"无激活动画零开销退回现状"。
  mut anim_active : Int32
  // §25 菜单栏与 §26 快捷键。菜单项自带的组合在 set_menubar 时展开成镜像表，
  // 这样按键命中不用每次重扫整棵菜单树。
  mut menubar : MenuBar?
  mut menu_accel : Array[MenuAccel]
  mut shortcuts : Array[ShortcutBinding]
  mut next_shortcut_id : Int32
  // `T85①`：任务句柄计数器，与订阅 id 分开记账（`TaskId` 从 1 起，0 是哨兵）。
  mut next_task_seq : Int32
  // `T152`：定时投递账。每圈 `step` 在 `poll_event` 之前把已到期的搬进
  // `posted`，再把"最近一个到期时刻"折算成等待上限推给后端——产品默认的
  // `poll_event` 一觉睡到下一个原生事件，没有这条，定时任务只能蹭别人的
  // 事件（真窗上就是"进度条好几秒才跳一次"）。空账 = 一次比较都不花。
  mut timed : Array[TimedTask]
  // `T152`：最近一次推给后端的等待上限（毫秒；`-1` = 一觉睡到事件）。
  // 只用来**避免重复推**同一份上限，不是事实来源——真事实在后端。
  mut wait_cap_ms : Int32
  // `T86⑧`：识别中的按住（一条——单指档，第二根手指的 MouseDown 不另立账）。
  // None = 没有在识别。识别只在注入了时刻（`anim_clock`，`T84` 先例）时启动：
  // 没有时钟就推不出"按了多久"，识别整体缺席——与无激活动画零开销同一条规矩。
  mut press_pending : PressPending?
  // `T88①` 事件分发跟踪的 sink：None（默认）= 没开账，派发零分配零调用；
  // Some = 每次 dispatch 收尾把整条 `DispatchTrace` 流出。快照纪律见
  // trace.mbt 段注（派发起点快照，handler 中途换不影响本回合）。
  mut event_trace : ((DispatchTrace) -> Unit)?
  /// 悬停中的控件 target（皮肤账的悬停账）：MouseMove 目标换人时翻面。
  /// None = 不在任何控件上（空白/离开窗口）。
  mut hover : EventTarget?
  /// 焦点账（`T359` ①）：当下拿到键盘焦点的那个 target。None = 没有。
  ///
  /// 只在一个地方翻：`dispatch_round` 的派发起点。原生侧报上来的 Focus /
  /// Blur（后端 `focused_control` 那半）与 Core 自己派的那两路都从那里过，
  /// 所以账不会有两份互相打架的副本。浮层开时记下它当归还目标（
  /// `Popup.return_focus`），关时按它派回 `Focus`。
  ///
  /// 这是**皮肤/路由账**，不是原生 first responder；但两者从 `T359` ① 起不再
  /// 各走各的：`App::set_focus` 在派 `Focus` 之前会经 `Backend::focus_widget`
  /// 把原生焦点也搬过去（三端各一条 `moonui_native_focus_control`，写口与读口
  /// 成对）。搬不动时（后端没有这条通道、平台拒收）账照翻——皮肤与观察者跟
  /// Core 走，不因为某一端够不到键盘就变。
  mut focus_target : EventTarget?
  /// 拖拽改尺寸的实时重排开关（live redraw）的**全局默认**（默认开）。
  /// 窗口没显式覆盖（`Window::set_live_redraw` 的 `None`）就跟着这条；
  /// 改这条只刷没覆盖的窗（覆盖优先，见 `Window::refresh_live_default`）。
  mut live_redraw : Bool
  /// 吸附联动（`T89`）：开（默认）时，用户拖一只窗会把"贴着它"的其它窗按同样
  /// 位移一起带走；关掉就各走各的。分组不存表——每次移动按当下几何现算
  /// （见 `App::follow_move`）。
  mut dock : Bool
  /// 跨控件拖放的会话账（`T102` 第二十四刀）：Some = 会话进行中，此后的
  /// `MouseMove` / 左键 `MouseUp` 被 Core 拦截改路由（`DragOver` / `DragDrop`），
  /// 不再喂长按与悬停两条观察者账。None = 普通派发。
  mut drag : DragSession?
  /// 正在派发的事件目标（`begin_drag` 用它锚定会话窗口）：dispatch 入口
  /// 记、出口清。handler 在事件里调 `begin_drag` 时，Core 靠它找到"这次
  /// 按下属于哪扇窗"。会话外调用（post 的任务里）拿不到，begin_drag 如实
  /// 拒绝。
  mut in_flight : EventTarget?
  /// HUD 指标账（`T343`）：None = 没接时钟，采样零开销。钟由宿主注入
  /// （`set_hud_clock`），见 hud.mbt 段注。
  mut hud : HudBus?
  /// 浮层栈（`T359`）：后开压栈顶，Esc / 点外部关栈顶。浮层窗本身也进
  /// `windows`（事件/重排/present 走既有路径），这里只记"哪几只是浮层"。
  mut popups : Array[Popup[B]]
}

///|
/// 文档 §11 的 `App()`。因为后端是编译期参数，这里必须把后端实例交进来；
/// 真后端就位后（`T82` 删 libui 收敛单后端），默认形态是前台门
/// `@moonui_app.new_app()` 包好的 `App[NativeBackend]`。
///
/// 构造时顺手接上**实时直达通道**（`Backend::set_live_dispatch`）：拖拽跑在
/// 系统模态循环里（mac 的窗口跟踪循环、Win32 的 sizing 循环），`step` 被泵
/// 卡住、事件队列排不动——实时重排的 Resize 与吸附联动的 Moved 都从这条同步
/// 直达 `dispatch`，用户订阅、内容重排与邻居跟随都跟拖拽同一拍。处理器的失败
/// 由后端的 `push_resize` / `push_move` 就地吞（原生回调栈上没有传出 `UiError`
/// 的路）。
pub fn[B : Backend] App::App(backend : B) -> App[B] {
  let app = App::{
    backend,
    subs: [],
    windows: [],
    posted: [],
    next_sub_id: 0,
    running: false,
    quit_requested: false,
    finished: false,
    // §16：默认跟随系统，具体外观由 Backend 报告
    theme: System,
    // `T199`：显式配色默认没有（配色由 theme 解析出来）
    palette_override: None,
    style_override: None,
    font_family: None,
    // T84 帧钟默认没接：动画退化为变更点当圈直接落，零开销
    anim_clock: None,
    anim_wake: None,
    anim_active: 0,
    // §25/§26：菜单栏与其快捷键镜像表都在 App 侧，后端只持有安装副本
    menubar: None,
    menu_accel: [],
    shortcuts: [],
    next_shortcut_id: 0,
    next_task_seq: 1,
    timed: [],
    wait_cap_ms: -1,
    press_pending: None,
    // `T88①`：分发跟踪默认关——旧路径零开销
    event_trace: None,
    hover: None,
    // live redraw 默认开：拖拽改尺寸时内容跟着窗走（体验优先）
    live_redraw: true,
    // 吸附联动默认开：拖一只窗带走贴着它的那些（体验优先）
    dock: true,
    // `T102` 第二十四刀：拖放会话默认没有
    drag: None,
    in_flight: None,
    hud: None,
    focus_target: None,
    popups: [],
  }
  Backend::set_live_dispatch(
    backend,
    Some(fn(ev) raise UiError {
      let _ = app.dispatch(ev)
      // 派发之后立刻把标脏的窗口重排掉（`T151`）：模态循环期间 `App::step`
      // 一圈都转不动，`flush_layout` 同样跑不到——handler 里 `set_text` 改了
      // 文案，固有尺寸跟着变，帧却停在旧值上。拖音量条到 0% 再拖回来，读数
      // 的帧仍是"0%"那一档的宽，`22%` 的尾巴被裁掉（真窗上就是百分号没了）。
      //
      // 与 `Resize` 那条同一条规矩：`Window::handle_event` 在事件里就
      // `relayout()` 了，所以拖窗口改尺寸时内容从不错拍。这里把同一件事补到
      // 每一个走实时通道的事件上——`flush_layout` 只看根上的 `needs_layout`
      // 位，没人改文案时一次遍历都不花。
      let _ = app.flush_layout()
    }),
  )
  app
}

///|
/// T84 时刻注入：动画泵的"当前时刻"从这里来。Core 的动画模块一行不读时钟
/// （不可测），时刻由 pump 从平台拿到再传进插值账；Mock 测试里时刻是测试
/// 自控的参数——判据①逐帧断言的前提。不注入时动画退化为"变更点当圈直接落"。
pub fn[B] App::set_anim_clock(self : App[B], clock : () -> Int32) -> Unit {
  self.anim_clock = Some(clock)
}

///|
/// T84 帧钟开关：动画激活期各发一次 `wake(true)`、全部退场 `wake(false)`。
/// 前台门用它把原生后端的 poll_event 等待预算换成 8ms 档，让主循环每圈醒来
/// 推进插值；Mock 测试注入记录器，"激活期等待预算改短"的判据就是断言它。
pub fn[B] App::set_anim_wake(self : App[B], wake : (Bool) -> Unit) -> Unit {
  self.anim_wake = Some(wake)
}

///|
/// T84 动画泵：推进所有激活期的插值账，返回本圈是否真的推送过帧。
///
/// 零开销闸门：只读 root 的 `needs_anim` 旗标，无动画的树一次遍历都不花。
/// 帧钟开关沿激活/退场的切换沿发（上一圈的账条数 vs 这一圈收拾完的账条数）：
/// 0→n 发 `wake(true)`（前台门把预算换成 8ms 档），n→0 发 `wake(false)`
/// （恢复 -1，空闲的 GUI 不自己退出）。没帧钟时（`anim_clock` 为 None）-span
/// 当圈直接落：推精确的 to、账清零——与无动画树逐位同值。
fn[B : Backend] App::pump_animations(self : App[B]) -> Bool raise UiError {
  let had = self.anim_active > 0
  let mut pushed = false
  let mut active = 0
  for win in self.windows {
    if !win.is_closed() {
      match win.content {
        Some(root) =>
          if root.needs_anim {
            // T87③ reduced-motion 退场闸门（读口快照，不推送）：偏好开着，
            // 中间帧整体跳过——所有激活账当圈推**精确的 to**、账清零，显示值
            // 不停在中间态，与无动画树逐位同值。读口只在既有零开销闸门
            // （needs_anim）里花：无动画的树一次偏好读数都不多花。偏好开着
            // 的树记账当圈收拾（active 恒 0），激活沿从未真正立起——帧钟
            // 一次都不响；进行中的动画在这圈退场，wake(false) 沿既有切换沿
            // 发（预算恢复零开销）。偏好关 = 快照 false = 既有两条路径原样
            // （负控制：T84 既有判据块全程担任）。失败沿 UiError 传出——
            // 读口签名沿既有读口惯例，Mock/Native 的读不到都当 false，
            // 实际到不了这里。
            let (did, remain) = if Backend::get_prefers_reduced_motion(
                self.backend,
              ) {
              root.retire_anim_tree()
            } else {
              match self.anim_clock {
                Some(clock) => root.pump_anim_tree(clock())
                None => root.retire_anim_tree()
              }
            }
            if did {
              pushed = true
            }
            active = active + remain
            root.needs_anim = remain > 0
          }
        None => ()
      }
      // 窗口位移账（`set_position_animated` 记的那条）：与树账同一台泵、同一
      // 套退化规则——偏好开着/没接帧钟都当圈退场推精确落点，只是落点在窗口
      // 位置上（`MoveSpan` 段注）。零开销闸门同款：没有账一次偏好读数都不花。
      if win.move_anim is Some(_) {
        let (did, remain) = if Backend::get_prefers_reduced_motion(self.backend) {
          win.retire_move_anim()
        } else {
          match self.anim_clock {
            Some(clock) => win.pump_move_anim(clock())
            None => win.retire_move_anim()
          }
        }
        if did {
          pushed = true
        }
        active = active + remain
      }
    }
  }
  if had && active == 0 {
    self.fire_anim_wake(false)
  } else if !had && active > 0 {
    self.fire_anim_wake(true)
  }
  self.anim_active = active
  pushed
}

///|
/// T84：帧钟开关发沿。没接线（None）就是没人要听，什么都不发生。
fn[B] App::fire_anim_wake(self : App[B], active : Bool) -> Unit {
  match self.anim_wake {
    Some(w) => w(active)
    None => ()
  }
}

///|
/// 设置全局主题（§16 的 `app.set_theme(Theme::System)`）。
///
/// 变了之后已开的窗口立刻按新底样式重排：字体度量属于后端（§18），字号一改整棵树
/// 的矩形都可能跟着变，所以这条不能只改字段就返回。已关闭的窗口跳过——句柄已经
/// 归还，重排会打到失效句柄上。
///
/// `T199`：这条**会清掉 `set_palette` 定的色板**。调 `set_theme(Dark)` 的意图
/// 是"按深色来"，若色板还钉着自定义那份，这一句在视觉上会变成空操作——那不是
/// 调用方要的，也是查半天查不出来的那种空操作。要换主题又保住自定义色板，先
/// 取色板、换主题、再钉回去；不想换主题只想回主题配色，用 `clear_palette`。
pub fn[B : Backend] App::set_theme(
  self : App[B],
  t : Theme,
) -> Unit raise UiError {
  self.theme = t
  self.palette_override = None
  self.refresh_style_bases()
}

///|
/// 把当前配色下发给所有存活窗口（换底 + 重排一起做）。
/// `set_theme` / `set_palette` / `clear_palette` 三条改配色的路径共用。
fn[B : Backend] App::refresh_style_bases(self : App[B]) -> Unit raise UiError {
  let base = self.style_base()
  for w in self.windows {
    if !w.is_closed() {
      w.refresh_style_base(base)
    }
  }
}

///|
/// 显式指定一份配色（`T199`），压过主题解析出来的那一份。
///
/// 用途是"应用自带配色"：从配色档读一份（`Palette::from_json`）、或按自己的
/// 语义拼一份，然后钉上。钉住之后 `app.palette()` / `app.style_base()` /
/// 新建窗口的底样式都以它为准；系统主题变化照样会发 `ThemeChanged`，但那一路
/// 重算出来的还是这一份（幂等重排），不会把用户钉的色板冲掉。
///
/// **只管"底样式"这一层**：换色板不等于换完整个界面。控件自己写死的颜色（
/// `Style::background`、按 token 算出来的图标色）不会跟着变——要整体换肤得
/// 重建内容树（`Window::set_content`），这条不做"换肤不重建"那件事。
pub fn[B : Backend] App::set_palette(
  self : App[B],
  p : Palette,
) -> Unit raise UiError {
  self.palette_override = Some(p)
  self.refresh_style_bases()
}

///|
/// 撤掉 `set_palette` 钉的色板，回到"由主题解析"。没钉过时是一次幂等重排。
pub fn[B : Backend] App::clear_palette(self : App[B]) -> Unit raise UiError {
  self.palette_override = None
  self.refresh_style_bases()
}

///|
/// 当前钉住的配色；没有钉返回 `None`（配色由主题解析）。存档读档那条路上用
/// 它判断"这次启动要不要重新钉"。
pub fn[B] App::custom_palette(self : App[B]) -> Palette? {
  self.palette_override
}

///|
/// 用户请求的主题，可能仍是 `System`（尚未解析成配色）。
pub fn[B] App::theme(self : App[B]) -> Theme {
  self.theme
}

///|
/// 拖拽改尺寸的实时重排开关（live redraw）的**全局默认**（默认开）。
/// 窗口层没显式配置（`Window::set_live_redraw(None)`）就继承这条；
/// 窗口层 `Some(v)` 定死的不随它动。语义细节见 `Window::set_live_redraw`。
pub fn[B] App::live_redraw(self : App[B]) -> Bool {
  self.live_redraw
}

///|
/// 改全局默认，并刷给所有**没有显式覆盖**的存活窗（覆盖优先——用户在
/// Window 层定死的不许被这里的改动冲掉）。新开的窗由 `create_window`
/// 落地时就带上这条。
pub fn[B : Backend] App::set_live_redraw(
  self : App[B],
  on : Bool,
) -> Unit raise UiError {
  self.live_redraw = on
  for w in self.windows {
    if !w.is_closed() {
      w.refresh_live_default(on)
    }
  }
}

///|
/// 设置应用图标（§26）。`name` 是**不带扩展名的文件名**（stem）：mac 侧补
/// `.png`、Windows 侧补 `.ico`，调用方只写一份路径就能两边通用。相对路径按
/// 进程 CWD 解析，Windows 侧找不到时再按 **exe 所在目录**找一次（`T316`：
/// 从 exe 旁边启动、双击、快捷方式都换 CWD，仓库相对的 `assets/...` 在那种
/// 启动下读不到——而图标只是装饰，不该让应用起不来）。建议在
/// `create_window` 之前调用——之后新建的窗口才会带上它。
///
/// **macOS 会按系统图标网格补留白**：满幅的 PNG（内容贴到四边）先量 alpha
/// 包围盒、再按 Apple 的 824/1024 重排到透明画布上，主体只占画布约 80.5%。
/// 这不是美化——Dock 与 Cmd-Tab 把图标当整块画布摆，四边贴满的图会明显比
/// 邻居大一圈。已经留够白的图（主体 ≤86%）原样使用，不会被反复缩小。
pub fn[B : Backend] App::set_icon(
  self : App[B],
  name : String,
) -> Unit raise UiError {
  Backend::set_app_icon(self.backend, name)
}

///|
/// 应用显示名（`T205`）：菜单栏应用菜单的顶名、「退出 <名>」文案与菜单栏渲染名。
/// 未打包的可执行在 mac 上没有 Info.plist，渲染名退到进程名（exe 文件名，
/// 比如 `lunamusic-native.exe`）——应用在装配最早段报一个像样的名字就能盖住。
/// init 前后都可调；Windows 侧收下但无处显示（没有应用菜单那顶）。
pub fn[B : Backend] App::set_name(
  self : App[B],
  name : String,
) -> Unit raise UiError {
  Backend::set_app_name(self.backend, name)
}

///|
/// 应用图标是否出现在 Dock（mac）/ 任务栏（Windows、Linux X11）（`T466`）。
/// 截图工具、悬浮面板这类没有常驻主窗的应用把它设成 `false`，退出后不在托盘中
/// 留一个点不到图标的残影。
///
/// mac 在 `init` 之后任意时刻可调（含窗口已上屏之后，`T469` 实测往返切换
/// 生效，见 `adapter.h` 的 `moonui_native_set_dock_visible`）；Linux Wayland
/// 协议不提供跳过任务栏的请求，只有 X11 会话才会真正按这条走。
pub fn[B : Backend] App::set_dock_visible(
  self : App[B],
  on : Bool,
) -> Unit raise UiError {
  Backend::set_dock_visible(self.backend, on)
}

///|
/// 当前实际生效的外观。`System` 向 Backend 取值，Backend 也报告 `System`
/// 时按 Light 兜底——和 `Theme::resolve` 一致，避免出现无法解析的外观。
///
/// `T199`：钉了自定义色板时按**色板底色**判（亮底 Light / 暗底 Dark）——
/// 问的是"实际生效的外观"，而这时候外观已经不由主题决定了；照旧返回主题那半
/// 就是在说假话（钉一份深夜色板而 `appearance()` 说 Light）。
pub fn[B : Backend] App::appearance(self : App[B]) -> Theme raise UiError {
  match self.palette_override {
    Some(p) => if p.background.luminance() > 0.5 { Light } else { Dark }
    None =>
      match self.theme {
        Light => Light
        Dark => Dark
        System => {
          let system = Backend::system_theme(self.backend)
          if system == System {
            Light
          } else {
            system
          }
        }
      }
  }
}

///|
/// 生效配色（§16）：钉了自定义色板就是它，否则由主题解析。
pub fn[B : Backend] App::palette(self : App[B]) -> Palette raise UiError {
  match self.palette_override {
    Some(p) => p
    None => self.theme.resolve(Backend::system_theme(self.backend))
  }
}

///|
/// 样式层叠的最底层（§15/§16）：生效配色给出的默认样式。
/// 控件的解析走 `Widget::resolved_style`，顺序是 Theme -> 父容器 -> 自身。
/// 这份值是给窗口的：`create_window` 与换配色的三条路径把它存进每个窗口，
/// `relayout` 再沿树下发到后端，后端的测量与绘制都以它为准（§18）。
pub fn[B : Backend] App::style_base(self : App[B]) -> Style raise UiError {
  let base = self.palette().default_style()
  let layered = match self.style_override {
    None => base
    Some(o) => base.layer(o)
  }
  // 应用级字族（`T314`）压在 `style_override` 之上：`set_font_family` 是
  // "切换字体"这条专门意图，同一次调用里两条都设了字族时以它为准；其余
  // 字段（字号/颜色/圆角）照旧由 `style_override` 说了算。控件自己显式设
  // 的 `font_family` 仍在这之上（层叠顺序 Theme -> 祖先 -> 自身没变）。
  match self.font_family {
    None => layered
    Some(f) => layered.layer(style(font_family=Some(f)))
  }
}

///|
/// 统一外观（跨平台）：把一份样式钉成全应用的底样式——字号、圆角这类
/// "整个应用一个样"的选择放这里，一次设置，所有已开和新建窗口的整棵树都
/// 继承。**只换字体族用 `set_font_family`**（`T314`）：那条是应用层唯一
/// 该调的字族入口，还额外管住自绘面。三端原生 adapter 收到的是同一份值，
/// 不再各自取系统字体（§32 的原生外观是"没设时"的兜底，不是"不许设"）。
///
/// 与 `set_palette` 正交：色板管颜色，这条管字体族/字号/圆角等外观字段；
/// 两者都设时，`style_override` 压在配色默认样式之上。控件自己显式设的
/// 字段照旧压过这里（层叠顺序 Theme -> 父 -> 自身）。传 `None` 撤销、
/// 回到配色默认样式。已开窗口立刻重排（字体度量属于后端，§18）。
pub fn[B : Backend] App::set_style_override(
  self : App[B],
  style : Style?,
) -> Unit raise UiError {
  self.style_override = style
  self.refresh_style_bases()
}

///|
/// 切换整个应用的字体族（`T314`）。应用层只需要这一条：一个族名，所有已开
/// 和新建窗口的整棵树（原生控件与自绘面画的字）都跟着换。
///
/// `None` = **切回系统默认字体**——Windows 是系统消息字体（中文版通常是
/// Microsoft YaHei UI）、mac 是 `systemFontOfSize:`、GTK 是主题字体。不调
/// 这条时就是这个状态，所以"统一字体"不需要应用做任何事（`T313` 把三端
/// 缺省口径对齐了）；这条只负责"想换一族"的场景。
///
/// 与 `set_style_override` 正交：这条只动字族，字号/颜色/圆角不碰；两条
/// 都设了字族时以这条为准（`style_base` 里它压在上面）。控件自己显式设的
/// `font_family` 照旧压过应用级——层叠顺序不变。
///
/// 已开窗口立刻重排：字体度量属于后端（§18），换了族整棵树的矩形都可能变。
/// 传一个这台机器上不存在的族名不会报错——各平台按原生语义回落（Windows
/// 交给 `CreateFont` 自己选、GTK 交给 fontconfig、mac 拿不到就回系统字体）。
pub fn[B : Backend] App::set_font_family(
  self : App[B],
  family : String?,
) -> Unit raise UiError {
  self.font_family = family
  self.refresh_style_bases()
}

///|
/// 当前应用级字族；`None` = 跟随系统默认字体。
pub fn[B] App::font_family(self : App[B]) -> String? {
  self.font_family
}

///|
/// 取出后端的引用，用于 Backend 侧的操作与断言。
/// MoonBit 结构体是引用语义，返回的 `B` 与 App 内部持有的是同一个对象。
pub fn[B] App::backend(self : App[B]) -> B {
  self.backend
}

///|
/// App 创建并登记窗口（§11 概念图里的 "App ├ Windows"）。
/// App 只登记不销毁：窗口由 `Window::close` 显式关闭，遗留的由 `Backend::terminate` 兜底。
pub fn[B : Backend] App::create_window(
  self : App[B],
  title : String,
  size : LogicalSize,
) -> Window[B] raise UiError {
  let win = Window::Window(self.backend, title, size)
  // 新建的窗口一落地就带上当前的主题底样式（§16），否则 set_content 之后
  // 第一次 relayout 推给后端的是空样式，配色和字号都要等下一次重排才生效。
  win.refresh_style_base(self.style_base())
  // 实时重排的全局默认同一条下发纪律（live redraw）：没显式覆盖的窗跟着 App。
  win.refresh_live_default(self.live_redraw)
  self.windows.push(win)
  win
}

///|
/// 累计创建的窗口数
pub fn[B] App::window_count(self : App[B]) -> Int32 {
  self.windows.length()
}

///|
/// 仍存活的窗口数：`run()` 结束后应为 0，除非用户确实留着窗口没关。
pub fn[B] App::live_window_count(self : App[B]) -> Int32 {
  let mut n = 0
  for w in self.windows {
    if !w.is_closed() {
      n = n + 1
    }
  }
  n
}

///|
/// `T344`：是否所有窗口都已关闭。要求 `window_count > 0`——从没建过窗的
/// 应用空转时不能当成"关完了"直接退出。供 `step` 派发 Close 后短路本圈用。
fn[B] App::all_windows_closed(self : App[B]) -> Bool {
  self.window_count() > 0 && self.live_window_count() == 0
}

///|
/// 通用订阅（`T57`）：target 认"这只控件"，`accept` 再筛"哪一种事件"。
/// 与控件级 `Widget::on(accept, handler)` 同一条形状——app 级此前只有按 target
/// 收的 `on_event`，窗口显示那一圈 `refresh_focus` 推的 `Focus` 会照单全收进
/// "来什么印什么"的订阅（`T49` 在 counter-native-macos 上咬到的那枚牙）。
/// 过滤器返回 false 不算命中：handler 不调用，`dispatch` 的命中数也不加。
/// 返回订阅 id 用于 `unsubscribe`；同一 target 可以有多个订阅，按订阅顺序触发。
pub fn[B] App::on(
  self : App[B],
  target : EventTarget,
  accept : (Event) -> Bool,
  handler : (Event) -> Unit raise UiError,
) -> Int32 {
  let id = self.next_sub_id
  self.next_sub_id = id + 1
  self.subs.push(Subscription::{ id, target, accept, handler, })
  id
}

///|
/// 订阅某个控件的所有事件（恒真过滤器）：要筛种类的场合请用 `App::on`。
pub fn[B] App::on_event(
  self : App[B],
  target : EventTarget,
  handler : (Event) -> Unit raise UiError,
) -> Int32 {
  self.on(target, _ => true, handler)
}

///|
/// 退订。返回是否真的删掉了一条订阅，重复退订返回 `false`。
pub fn[B] App::unsubscribe(self : App[B], id : Int32) -> Bool {
  let kept : Array[Subscription] = []
  for s in self.subs {
    if s.id != id {
      kept.push(s)
    }
  }
  let removed = kept.length() != self.subs.length()
  self.subs = kept
  removed
}

///|
/// 当前有效订阅数：控件销毁后应回到 0，用于泄漏检查。
pub fn[B] App::subscription_count(self : App[B]) -> Int32 {
  self.subs.length()
}

///|
/// 把任务投递回 UI 线程（§27）。Worker 只能 `post`，不能直接碰 Widget。
/// 任务在下一轮循环、且在原生事件之前执行；循环结束后再 `post` 不会被执行。
/// 不返回取消句柄——要撤回的任务走下面那条 `post_task`（`T85①`）。
pub fn[B] App::post(self : App[B], task : () -> Unit raise UiError) -> Unit {
  let _ = self.post_task(task)
}

///|
/// `T85①`：带取消句柄的投递。worker 把完成结果落回 UI 线程时走的就是这条
/// ——落进来的是一条普通排队任务，撤回它不再需要区分"是谁投的"。返回的
/// `TaskId` 在任务执行前一直有效；执行过的、取消过的、或循环已结束后再取消
/// 都返回 `false`（撤回一条死任务不是错误，是幂等空操作）。
pub fn[B] App::post_task(
  self : App[B],
  task : () -> Unit raise UiError,
) -> TaskId {
  let seq = self.next_task_seq
  self.next_task_seq = seq + 1
  let id = TaskId::{ seq, }
  self.posted.push(PostedTask::{ id, task, })
  id
}

///|
/// `T152`：**定时**投递——`delay_ms` 之后才排进下一圈的 `posted`。
///
/// 为什么要单立一条：`post_task` 的语义是"下一圈"，而"下一圈"在真后端上
/// 由**下一个原生事件**决定（`poll_event` 默认一觉睡到事件）。一个靠自续
/// 任务推动的周期刷新（进度条、频谱、任何 `sleep` 语义）因此拿不到自己的
/// 节奏——它只是搭了别人的顺风车。这条把节奏还给调用方：到期时刻记进
/// `timed`，`step` 每圈把"最近一个到期时刻"折算成 `poll_event` 的等待上限，
/// 循环于是按定时账醒来，与有没有鼠标/键盘事件无关。
///
/// 契约：
/// - `delay_ms <= 0` 等价于 `post_task`（下一圈就跑）；
/// - 时刻走注入的 `anim_clock`（`T84` 先例）；**没接时钟**时无法计时，
///   任务当圈直接排进 `posted`——宁可早到不可不到，判据不会因此假绿；
/// - 返回的 `TaskId` 与 `post_task` **同一个编号空间**，`cancel_task` 两本
///   账都撤回，调用方不需要记得自己投的是哪一种；
/// - 同一条定时账里到期顺序按 `due` 升序取出（同一毫的按投递先后），所以
///   "每 500ms 一拍"的自续链不会因为排队顺序错乱而漂；
/// - `T221`：到期判定走**差值**（`now - due >= 0`），`due` 只是注入时钟上的
///   模 2^32 残差；延迟档必须落在 `|真实差| < 2^31` 毫秒（≈24.85 天）窗口内，
///   超出窗口的延迟在这只钟上无法判到期。
pub fn[B] App::post_after(
  self : App[B],
  delay_ms : Int32,
  task : () -> Unit raise UiError,
) -> TaskId {
  let seq = self.next_task_seq
  self.next_task_seq = seq + 1
  let id = TaskId::{ seq, }
  match self.anim_clock {
    Some(clock) =>
      if delay_ms > 0 {
        self.timed.push(TimedTask::{ id, due: clock() + delay_ms, task, })
      } else {
        self.posted.push(PostedTask::{ id, task, })
      }
    None => self.posted.push(PostedTask::{ id, task, })
  }
  id
}

///|
/// `T198`：造一只**还没点火**的周期句柄。一只链一只、长期持有——每点一次火
/// 造一只的话，"活着没有"这条判据就永远为假，同一条链会越点越多。
pub fn Ticker::Ticker() -> Ticker {
  { gen: 0, id: None, }
}

///|
/// 这条周期现在有没有排着的下一拍。`task` 正跑在它自己身上的那一瞬也是
/// `false`（那一拍已经跑完了，下一拍还没排）。
pub fn Ticker::running(self : Ticker) -> Bool {
  self.id is Some(_)
}

///|
/// `T198`：周期投递——点火后**先跑一拍**，之后每 `interval_ms` 一拍，直到
/// `task` 说停。
///
/// 为什么先跑一拍而不等足一个间隔：点火总是发生在某个状态变化点上（刚播起来、
/// 刚开始动画、刚摆好窗口），那一拍立刻刷一次是它本来的语义；等到 `interval_ms`
/// 之后才第一次跑，就是把"刚点播放、进度条半秒后才动"这种延迟藏进框架里。手写
/// 版为此要在点火处先 `post_task` 一发再自续，两步在这里合成一步。
///
/// 契约：
/// - **点火幂等**：这只 `Ticker` 已经活着时再点一次什么都不做，返回 `false`
///   （返回 `true` = 这次真的点着了）；
/// - `task` 的入参 `first`：本次启动后的第一拍为 `true`。要按帧间隔积分的调用方
///   在这一拍重置自己的时刻锚点，不必在外面另存一格"上次是第几轮"；
/// - `task` 返回 `true` 继续、`false` 收链。收链后 `Ticker::running` 为假，再点火
///   从头开始（`first` 重新为 `true`）；
/// - 间隔走 `post_after` 那本定时账，所以**不会被没有原生事件饿死**（`T152`）；
///   没接时钟（`anim_clock = None`）时退化成"每一圈一拍"，宁可早到不可不到；
/// - 已经到期、搬进排队账的那一拍撤不掉，由 `gen` 让它跑之前先作废（见 `Ticker`）。
pub fn[B] App::post_every(
  self : App[B],
  t : Ticker,
  interval_ms : Int32,
  task : (Bool) -> Bool raise UiError,
) -> Bool {
  if t.id is Some(_) {
    return false
  }
  t.gen = t.gen + 1
  let gen = t.gen
  // 第一拍进排队账（下一圈就跑，见段注"为什么先跑一拍"），之后每一拍进定时账。
  // 投递是同步的、中间没有回调，`gen` 不会在投完之后变——直接记账即可。
  let id = self.post_task(fn() -> Unit raise UiError {
    self.tick_every(t, gen, interval_ms, task, true)
  })
  t.id = Some(id)
  true
}

///|
/// `T345`：**帧节拍**版周期投递——给"每 N 毫秒画一帧"用，周期上限是 N 而不是
/// `N + 本拍耗时`。
///
/// `post_every` 是"干完活再等 N 毫秒"：`tick_every` 在 `task` 返回之后才
/// `post_after(interval)`，所以真周期 = 本拍耗时 + interval。做定时任务没问题
/// （两次动作之间隔 N 毫秒），但做动画/渲染就是硬上限——16ms 的拍子配上 20ms
/// 的一帧，量出来只能是 27fps，画得再快也到不了 60。
///
/// 这里改成**按绝对节拍续期**：记下本拍开始的时刻，续期时用
/// `interval - 本拍已用`，于是
///   - 本拍耗时 < N：下一拍仍在"上一拍开始 + N"点火，长期周期 = N；
///   - 本拍耗时 ≥ N：余量夹到 0，下一拍立刻接上（掉帧但不额外加时）。
///
/// 语义差别只在"本拍耗时"这一项上，其余（点火幂等、`gen` 防残影、返回 false
/// 收链、没接时钟退化成每圈一拍）与 `post_every` 完全一致——两者共用同一条
/// `tick_every`。没接 `set_anim_clock` 时算不出已用时间，退化成 `post_every`。
pub fn[B] App::post_animation(
  self : App[B],
  t : Ticker,
  interval_ms : Int32,
  task : (Bool) -> Bool raise UiError,
) -> Bool {
  if t.id is Some(_) {
    return false
  }
  t.gen = t.gen + 1
  let gen = t.gen
  let id = self.post_task(fn() -> Unit raise UiError {
    self.tick_every_span(t, gen, interval_ms, task, true, true)
  })
  t.id = Some(id)
  true
}

///|
/// `T198`：周期链的一拍——先判残影，再跑本体，最后按返回值续下一拍。
fn[B] App::tick_every(
  self : App[B],
  t : Ticker,
  gen : Int32,
  interval_ms : Int32,
  task : (Bool) -> Bool raise UiError,
  first : Bool,
) -> Unit raise UiError {
  self.tick_every_span(t, gen, interval_ms, task, first, false)
}

///|
/// 周期链一拍的本体。`steady = true` 走 `T345` 的绝对节拍（见 `post_animation`），
/// `false` 走 `T198` 的"干完再等"（见 `post_every`）。
fn[B] App::tick_every_span(
  self : App[B],
  t : Ticker,
  gen : Int32,
  interval_ms : Int32,
  task : (Bool) -> Bool raise UiError,
  first : Bool,
  steady : Bool,
) -> Unit raise UiError {
  if t.gen != gen {
    // 残影拍：投出去之后这一轮已经被停链或被新的点火顶掉。既不许跑本体
    // （"停了还在动"），也不许自己续下一拍（"停了又活了"）。
    return
  }
  // 这一拍已经轮到自己跑了，句柄先作废：`task` 里若调 `cancel_every`，账面上
  // 本来就没有"排着的下一拍"可撤（与 `Ticker::running` 的口径一致）。
  t.id = None
  // 绝对节拍要的"本拍从什么时候开始"——必须在 `task` 之前读，`task` 里就是
  // 那一帧的绘制。没接时钟时 `None`，续期退回"干完再等"。
  let started = if steady {
    match self.anim_clock {
      Some(clock) => Some(clock())
      None => None
    }
  } else {
    None
  }
  if task(first) {
    // 续链只在 `gen` 没变时有效：`task` 里停链 / 重新点火都会换号，此时这条
    // 老链必须就地断掉，否则新一轮与老一轮并行（帧率翻倍）。
    if t.gen == gen {
      let delay = match started {
        Some(s0) =>
          // 差值口径（`T221`）：钟是截断成 Int32 的，只能相减不能比大小。
          match self.anim_clock {
            Some(clock) => {
              let used = clock() - s0
              let rest = interval_ms - used
              // 超时就立刻接上，不再额外加时；`used` 为负（回绕）时同样夹到 0。
              if rest < 0 {
                0
              } else {
                rest
              }
            }
            None => interval_ms
          }
        None => interval_ms
      }
      let id = self.post_after(delay, fn() -> Unit raise UiError {
        self.tick_every_span(t, gen, interval_ms, task, false, steady)
      })
      t.id = Some(id)
    }
  }
}

///|
/// `T85①`：取消一条还在排队的任务。返回是否真的撤掉了——已经换进本圈在跑
/// 的任务撤不掉（返回 `false`），这与"撤回一条死任务"是同一个答案。
///
/// `T152`：定时账与排队账一起搜。同一个 `TaskId` 不可能同时在两本账上
/// （投递时就分了家），所以这里不需要区分"撤的是哪一种"。
pub fn[B] App::cancel_task(self : App[B], id : TaskId) -> Bool {
  let kept : Array[PostedTask] = []
  let mut removed = false
  for t in self.posted {
    if !removed && t.id == id {
      removed = true
    } else {
      kept.push(t)
    }
  }
  if removed {
    self.posted = kept
  }
  let kept_timed : Array[TimedTask] = []
  for t in self.timed {
    if !removed && t.id == id {
      removed = true
    } else {
      kept_timed.push(t)
    }
  }
  if kept_timed.length() != self.timed.length() {
    self.timed = kept_timed
  }
  removed
}

///|
/// `T198`：停一条周期。返回它此前是不是活着（"撤掉了一条"与"本来就停着"是
/// 两种不同的答案，与 `cancel_task` 同一口径）。
///
/// 撤的是**排着的那一拍**；已经到期搬进排队账的那一拍撤不掉（`T152`：到期即搬），
/// 所以这里先换号再撤号：那一拍跑到入口对不上号，直接作废，也不会自己续上。
pub fn[B] App::cancel_every(self : App[B], t : Ticker) -> Bool {
  let was = t.id is Some(_)
  t.gen = t.gen + 1
  match t.id {
    Some(id) => {
      t.id = None
      let _ = self.cancel_task(id)
    }
    None => ()
  }
  was
}

///|
pub fn[B] App::is_running(self : App[B]) -> Bool {
  self.running
}

///|
/// 请求退出循环。可以在 handler 或 post 的任务里调用，也可以在 `run()` 之前调用——
/// 那时循环一次都不跑，但 init/terminate 仍然发生。
pub fn[B] App::quit(self : App[B]) -> Unit {
  self.quit_requested = true
}

///|
/// 循环是否已收尾。用于断言"退出后没有遗留状态"。

///|
/// `T154` 判据用：Core 自己那条退出账有没有被置位。与 `is_finished` 是两个读法
/// ——后者是"循环收完了"，这条是"**为什么**收的"（Core 自己喊的，还是后端报的）。
/// 只给判据用：产品代码没有"查一下我是不是要退"的场景。
pub fn[B] App::quit_requested_now_for_testing(self : App[B]) -> Bool {
  self.quit_requested
}

///|
pub fn[B] App::is_finished(self : App[B]) -> Bool {
  self.finished
}

///|
/// 执行本轮已投递的任务，返回执行个数。
/// 先把队列换成空数组再跑，所以任务里新 post 的留到下一轮，不会在本轮尾部失控。
fn[B] App::run_posted(self : App[B]) -> Int32 raise UiError {
  let round = self.posted
  self.posted = []
  let n = round.length()
  for i = 0; i < n; i = i + 1 {
    let t = round[i].task
    t()
  }
  n
}

///|
fn[B] App::is_subscribed(self : App[B], id : Int32) -> Bool {
  let mut found = false
  for s in self.subs {
    if s.id == id {
      found = true
    }
  }
  found
}

///|
/// `T86⑧` 按下点之间的距离（逻辑像素）。平方和开根，不做增量累计——
/// 识别问的是"离开按下点多远了"，不是"一路上走了多远"。
fn press_travel(a : LogicalPoint, b : LogicalPoint) -> Double {
  let dx = b.x - a.x
  let dy = b.y - a.y
  (dx * dx + dy * dy).sqrt()
}

///|
/// `T86⑧` 识别账的喂入：派发路过这里，按下/抬起/移动三支各改一条账。
/// 这是观察者加法——路由照旧，事件本身不改写；`MenuSelect`/`ThemeChanged`
/// 两支结构性进不了这里（它们在 dispatch 的独立臂里）。只有左键启动识别：
/// 长按是左键手势，右键有自己的账（`T86①`）。
fn[B] App::long_press_track(self : App[B], ev : Event) -> Unit {
  match ev {
    MouseDown(t, button, point, _) =>
      if button == Left {
        match self.anim_clock {
          Some(clock) =>
            self.press_pending = Some(PressPending::{
              target: t,
              start: point,
              started: clock(),
            })
          None => ()
        }
      }
    MouseUp(_, button, _, _) => if button == Left { self.press_pending = None }
    MouseMove(_, point) =>
      match self.press_pending {
        Some(p) =>
          // 移动超阈取消：抬起在阈值内是"点"，拖出去是"拖"，都不补发长按
          if press_travel(p.start, point) > LONG_PRESS_MOVE_THRESHOLD {
            self.press_pending = None
          }
        None => ()
      }
    _ => ()
  }
}

///|
/// 悬停翻面的落点（皮肤账）：指针在 target 上时，target 与**祖先链上声明了
/// `hover_style` 的控件**都算悬着（CSS `:hover` 的祖先语义）——列表行的悬停
/// 底挂在 Panel 上，命中报的却常是最里面的文字 Label，只翻 target 会让行的
/// 悬停底在指到文字时亮不起来。链上谁都没声明时翻 target 自己（按钮那类的
/// 既有语义）。声明了样式的翻面后各推一次 `apply_styles`（悬停样式沿
/// resolved_style 的祖先链漏给子孙，只推自己不漏）；没声明的翻面不改任何
/// 解析值，不推。
fn[B : Backend] hover_flip(
  w : Widget[B],
  on : Bool,
  base : Style,
) -> Unit raise UiError {
  let chain : Array[Widget[B]] = []
  let mut cur : Widget[B]? = Some(w)
  while true {
    match cur {
      Some(x) => {
        chain.push(x)
        cur = x.parent
      }
      None => break
    }
  }
  let mut styled = false
  for x in chain {
    if x.hover_style is Some(_) {
      styled = true
    }
  }
  if styled {
    for x in chain {
      if x.hover_style is Some(_) {
        x.hovered = on
        x.apply_styles(base)
      }
    }
  } else {
    w.hovered = on
    w.apply_styles(base)
  }
}

///|
/// 摘掉当前的悬停面（`T266`）：翻回未悬停、补发 `MouseLeave`、清账。
///
/// 拖动会话开始时调它，是本条真正的落点：会话期间 `dispatch` 把 `MouseMove`
/// 整条拦去 `drag_over`（`T102` 第二十四刀），悬停账根本收不到移动——所以
/// 拖动中一直亮着的那一格，是**按下那一刻就已经亮着的**，不摘就跟着拖动全程
/// 亮。会话期间又不会有新事件来翻面，于是摘一次就够。
///
/// 调用方按需吞错（`begin_drag` 就吞）：悬停是装饰，翻不动也照样要把账清掉
/// ——否则下一次移动会因为账上还记着旧目标而漏发一次 `MouseEnter`。
fn[B : Backend] App::clear_hover(self : App[B]) -> Unit raise UiError {
  match self.hover {
    Some(wt) => {
      let base = self.style_base()
      for win in self.windows {
        if !win.is_closed() {
          match win.find_widget(wt) {
            Some(w) => {
              hover_flip(w, false, base)
              break
            }
            None => ()
          }
        }
      }
      let _ = self.dispatch(MouseLeave(wt))
      self.hover = None
    }
    None => ()
  }
}

///|
/// 悬停账（皮肤账）：MouseMove 的目标换人时翻面——旧目标摘 `hovered`、新
/// 目标挂上（落点见 `hover_flip`：命中控件 + 祖先链上声明了 hover_style 的
/// 都翻），两只都把生效样式重推给后端，并补发 MouseLeave/MouseEnter（观察者
/// 照旧用 `on_event`/`on_any` 收，事件的 target 仍是命中控件自己）。目标认
/// 不出（指针不在任何控件上——空白处移动/离开窗口，后端报窗口自己）= None，
/// 与"悬着别的"也构成一次换面。整树重建后旧 target 找不到就算了——标记随
/// 旧树作废，新树按下一次移动重新认领。
fn[B : Backend] App::hover_track(
  self : App[B],
  ev : Event,
) -> Unit raise UiError {
  let t = match ev {
    MouseMove(t, _) => t
    _ => return
  }
  // 拖放会话里指针是"搬运中的手"，不是"浏览中的手"（`T266`）：拖动期间不翻
  // 悬停面，并把已经亮着的那一格先摘掉。
  //
  // 为什么非摘不可：指针拖过一行就点亮一行，视觉上会同时出现三套底——被拖
  // 那行（浮着）、让位那几行（正在滑）、外加一路扫过去的悬停高亮。谁在被拖
  // 就分不出来了。拖放期间"悬停"这个概念本身也不成立：指针的作用是指示落点。
  //
  // 松手后不必补：`hover` 已是 None，下一条 MouseMove 照常重新认领。窗口
  // 重建过、旧 target 找不到时也只是摘不到那只控件，账照样清空。
  if self.drag_active() {
    self.clear_hover()
    return
  }
  // 悬的是哪只控件：沿窗口找 target。窗口自己（空白）认成 None。
  let mut hovered : Widget[B]? = None
  for win in self.windows {
    if !win.is_closed() {
      match win.find_widget(t) {
        Some(w) => {
          hovered = Some(w)
          break
        }
        None => ()
      }
    }
  }
  let new_target : EventTarget? = match hovered {
    Some(_) => Some(t)
    None => None
  }
  if self.hover == new_target {
    return
  }
  let base = self.style_base()
  // 摘旧（整树已重建时 find 不到——那只控件连同标记一起作废）
  match self.hover {
    Some(wt) => {
      for win in self.windows {
        if !win.is_closed() {
          match win.find_widget(wt) {
            Some(w) => {
              hover_flip(w, false, base)
              break
            }
            None => ()
          }
        }
      }
      let _ = self.dispatch(MouseLeave(wt))
    }
    None => ()
  }
  // 挂新
  match hovered {
    Some(w) => {
      hover_flip(w, true, base)
      let _ = self.dispatch(MouseEnter(t))
    }
    None => ()
  }
  self.hover = new_target
}

///|
/// `T86⑧` 把到期的那条识别补发成长按事件。判据是"按了 >= 400ms 且没抬起、
/// 没超移动阈值"——抬起与超阈两条取消路都在 track 里当场清账，这里只补
/// 到期那条。时刻一律从注入读（`T84` 先例：Core 一行不读时钟），没注入
/// 时识别整体缺席。返回本圈是否真的补发过（`step` 拿它算"这一轮算不算
/// 有进展"，主循环不在只剩长按可发时提前退出）。
fn[B : Backend] App::poll_long_press(self : App[B]) -> Bool raise UiError {
  match self.press_pending {
    Some(p) =>
      match self.anim_clock {
        Some(clock) => {
          let now = clock()
          if now - p.started >= LONG_PRESS_DURATION_MS {
            self.press_pending = None
            let _ = self.dispatch(LongPress(p.target))
            true
          } else {
            false
          }
        }
        None => false
      }
    None => false
  }
}

///|
/// 派发一个事件（`T292`：自动批处理）。整个派发回合包在一次 `batch` 里——
/// 一个事件回调内的多次 `Signal::set` 只触发一轮 flush，依赖的 effect 每回合
/// 只跑一次；§53.10"批处理显式收口"从「调用方记得写 `batch`」变成「框架保证
/// 有」（非事件场景，如 worker 回调、`post` 任务里，仍显式 `batch`）。直接订阅
/// （`bind_*`）的同步语义不变——它们在 `notify_subs` 里即时执行，与 flush 无关。
/// 嵌套派发（拖放会话的 DragOver / DragDrop）各自进一层 `batch`，只入队、
/// 最外层收口才 flush。
pub fn[B : Backend] App::dispatch(
  self : App[B],
  ev : Event,
) -> Int32 raise UiError {
  let mut hits = 0
  batch(fn() raise UiError { hits = self.dispatch_round(ev) })
  hits
}

///|
/// 派发一个事件，返回本次实际触发的 handler 个数（菜单项回调 + 快捷键回调 + App 订阅）。
///
/// 三段路径（§9/§10 的"Event First"）：
/// 1. `MenuSelect` 走菜单栏：菜单项 id 与句柄 id 是两个独立编号空间，因此按事件
///    变体分流，绝不进控件树，避免同一个数字命中窗口或控件；
/// 2. 其余事件路由到 Core——目标是窗口就交给 `Window::handle_event`（Resize 重排、
///    Close 释放），目标是控件就在内容树里找到它并 `fire`；`KeyDown` 额外触发命中的
///    快捷键（§26），先菜单项（`set_menubar` 自动登记的组合），后独立注册的组合；
/// 3. 最后走 `on` / `on_event` 注册的订阅，让观察者在界面状态已经更新之后收到
///    通知（`T57`：`on` 带 `target` 之外还有一层种类过滤器，没放行的不算命中）。
/// 先快照再调用：派发过程中新增的订阅本轮不触发，被退订的不再调用。
fn[B : Backend] App::dispatch_round(
  self : App[B],
  ev : Event,
) -> Int32 raise UiError {
  // 拖放会话拦截（`T102` 第二十四刀）：先于一切观察者与命中——被会话吃掉的
  // 移动 / 抬起不再喂长按、不再喂悬停、也不再按捕获路由给源控件（源控件
  // 想要"拖去哪了"就该订阅 DragOver 自己收）。DragOver / DragDrop 的派发走
  // `self.dispatch` 递归：它们的 target 是命中测试选出的收件人，不再被这一
  // 臂拦住；命中数按那次递归的返回算。右键 / 中键在会话中原样吞掉——拖放
  // 是左键手势，半路插进来的别的键不该把半途的会话弄出两条语义。
  match self.drag {
    Some(_) =>
      match ev {
        MouseMove(_, p) => return self.drag_over(p)
        MouseUp(_, button, p, _) =>
          if button == Left {
            return self.drag_drop(p)
          } else {
            return 0
          }
        MouseDown(_, _, _, _) => return 0
        _ => ()
      }
    None => ()
  }
  // `begin_drag` 的锚点：handler 在事件里调用时，这条事件属于哪扇窗就是
  // 会话的窗口。出口恢复（嵌套 dispatch 各自记账，谁进出谁还原）。
  let saved_flight = self.in_flight
  // `T359` 浮层守卫：Esc 关栈顶并吞掉事件；左键点在浮层树外则关栈顶（不吞，
  // 那一下照常落到 owner）。放在拖放拦截之后、正式路由之前——浮层优先于
  // 底层控件拿到 Esc，点外部那一下仍由 owner 的控件正常处理。
  if self.popup_input_guard(ev) {
    return 0
  }
  self.in_flight = Some(Event::target(ev))
  let target = Event::target(ev)
  // 焦点账（`T359` ①）在派发起点翻一次：原生报上来的 Focus/Blur 与 Core 自己
  // 派的那两路都经过这里，所以账只有这一处更新口。`Blur` 只清"当事人恰好是
  // 当下那个"的情形——别人被 blur 不代表焦点走了。
  match ev {
    Focus(t) => self.focus_target = Some(t)
    Blur(t) =>
      match self.focus_target {
        Some(cur) => if cur == t { self.focus_target = None }
        None => ()
      }
    _ => ()
  }
  // `T88①` 观察者加法：sink 在派发起点快照（handler 中途换 sink 不影响本
  // 回合）；没开账（None）零分配零调用——下面的路由照旧走，行为与旧账逐位
  // 同值。开着时逐格账经 `route_with_phases` 的记录口落进 accum，收尾整条
  // 流出；路由臂的判定与记账共享一次命中判定，顺序与旧账一字不差。
  let sink = self.event_trace
  let accum : DispatchTrace? = match sink {
    Some(_) =>
      Some(DispatchTrace::{
        event: ev,
        route: Missed,
        capture: [],
        direct: [],
        bubble: [],
        intercepted: false,
        subscribed: [],
      })
    None => None
  }
  let mut hits = 0
  match ev {
    MenuSelect(t) => {
      let found = match self.click_menu_item(t.id) {
        Some(_) => true
        None => false
      }
      if found {
        hits = hits + 1
      }
      match accum {
        Some(t) => t.route = MenuHit(found)
        None => ()
      }
    }
    /// 主题换底样式要走 `refresh_style_base`（换底 + 重排一起做），不能只重排：
    /// 样式层叠的起点存在窗口上（§16），起点不换，重排推给后端的还是旧配色。
    /// 只刷目标窗口——后端给每只存活窗口各发一条，一条只管一扇窗。
    /// App 强制了主题（Light/Dark）时 `style_base()` 算回同一个值，这里就只是
    /// 一次幂等的重排；事件照发，因为它报告的是**系统**主题变了，不是生效外观。
    /// `set_palette` 钉了自定义色板时同理：`style_base()` 认的是钉住那份，
    /// 系统怎么切都刷回同一个值（`T199`）。
    ThemeChanged(t, _) => {
      let base = self.style_base()
      let mut refreshed = 0
      for win in self.windows {
        if !win.is_closed() && win.target() == t {
          win.refresh_style_base(base)
          hits = hits + 1
          refreshed = refreshed + 1
        }
      }
      match accum {
        Some(t) => t.route = ThemeRefreshed(refreshed)
        None => ()
      }
    }
    _ => {
      // `T89` 吸附：用户拖动窗口时，先把贴着它的那些窗按同样位移带走。放在
      // 路由**之前**——邻居的位移要按"这只窗已经到位"之后的几何算，否则每一
      // 步都差一拍（拖动会变成越拖越散）。路由本身不改：下面那条窗口臂照旧
      // 把事件交给被拖的这只窗自己。
      match ev {
        Moved(_, p) => {
          let _ = self.follow_move(target, p)
        }
        _ => ()
      }
      // `T86⑧`：识别账先喂（观察者加法，路由不改写）。按下记账、抬起/超阈取消，
      // 事件的直派照旧走下面的窗口臂。悬停账同一条观察者规矩（皮肤账）。
      self.long_press_track(ev)
      self.hover_track(ev)
      for win in self.windows {
        if !win.is_closed() {
          // 路由比整个 EventTarget（id + generation，`T49`）：id 被新窗口或
          // 新控件拿走之后，拿着旧代 target 的事件不许再命中它们。
          if win.target() == target {
            win.handle_event(ev)
            match accum {
              Some(t) => t.route = WindowArm
              None => ()
            }
          } else {
            match win.find_widget(target) {
              // `T86⑨`：路由换成"capture → 直派 → 冒泡"的完整路径。直派那一格
              // 仍是既有账（`fire` 一字未动）；树上一格拦截口/冒泡口都没装时，
              // 两个新阶段恒空、一次调用都不发生——行为与旧账逐位同值。
              // `T88①`：账开着时树臂记 TreeArm、三段逐格账在同一次命中判定
              // 下落进 accum（Missed 是 accum 的初值——循环走完没命中就是它）。
              Some(w) => {
                match accum {
                  Some(t) => t.route = TreeArm
                  None => ()
                }
                w.route_with_phases(ev, accum)
              }
              None => ()
            }
          }
        }
      }
      // `T359` ②：owner 的几何变了就把它身上的浮层重摆一遍。放在路由**之后**
      // ——`Resize` 的 `sync_size` 与重排都在窗口臂里刚跑完，锚点控件的 frame
      // 这时才是新的；`Moved` 的原点账也已经在 `follow_move` 里落过。三条事件
      // 都是"已经发生了"的回报，不是"将要发生"，所以重摆读到的几何是事实。
      match ev {
        Moved(t, _) | Resize(t, _) => self.popups_follow(t, false)
        ScaleChanged(t, _) => self.popups_follow(t, true)
        _ => ()
      }
      match ev {
        KeyDown(_, kp) => hits = hits + self.fire_shortcut(kp)
        _ => ()
      }
    }
  }
  let round : Array[Subscription] = []
  for s in self.subs {
    if s.target == target {
      round.push(s)
    }
  }
  for s in round {
    if self.is_subscribed(s.id) {
      // `T88①`：accept 裁决共享——账开着时挡下的格子也进账（"accept 与否"
      // 的另一半），调用与命中数跟旧账一字不差（accept 每格恰好裁决一次）。
      let accepted = (s.accept)(ev)
      match accum {
        Some(t) => t.subscribed.push(TraceStop::{ owner: s.id, accepted, })
        None => ()
      }
      if accepted {
        (s.handler)(ev)
        hits = hits + 1
      }
    }
  }
  match sink {
    Some(s) =>
      match accum {
        Some(t) => s(t)
        None => ()
      }
    None => ()
  }
  self.in_flight = saved_flight
  hits
}

///|
/// 发起跨控件拖放会话（`T102` 第二十四刀）。返回是否真的开成了——已有会话
/// 在跑、或不在任何事件派发中（锚不到窗口，post 的任务里就是这一档）都
/// 如实拒绝。
///
/// 典型用法：源控件在自己的 `MouseDown`（或过阈后的首条 `MouseMove`）里调
/// 它。会话一开，Core 就接管这只按住的后续账：移动改发 `DragOver`（发给
/// 光标下的控件，载荷原样带着）、左键抬起改发 `DragDrop` 并收会话——
/// 源控件不再收到这一串移动/抬起，长按识别也当场取消（拖着走的按住不该
/// 在 400ms 时补发 LongPress）。
///
/// 跨窗拖动不做：会话锚定在"这次按下属于哪扇窗"，命中测试只走那棵树。
/// 哪天真要拖出窗口 / 跨应用，那是平台 DnD（NSDragging / OLE）的账。
pub fn[B : Backend] App::begin_drag(self : App[B], payload : String) -> Bool {
  if self.drag is Some(_) {
    return false
  }
  let t = match self.in_flight {
    Some(t) => t
    None => return false
  }
  let mut win_t : EventTarget? = None
  for win in self.windows {
    if !win.is_closed() {
      if win.target() == t || win.find_widget(t) is Some(_) {
        win_t = Some(win.target())
      }
    }
  }
  let wt = match win_t {
    Some(x) => x
    None => return false
  }
  // 拖动开始即取消长按识别（观察者账与拖放会话是两套语义，不并行）
  self.press_pending = None
  self.drag = Some(DragSession::{ payload, window_target: wt, })
  // 会话开始就摘掉悬停面（`T266`）：指针这就从"浏览"切到"搬运"，那格高亮
  // 留着只会和被拖行、让位行的高亮混在一起。逐点事件里翻不动样式也不该让
  // `begin_drag` 失败——会话本身已经建好了。
  self.clear_hover() catch {
    _ => ()
  }
  true
}

///|
/// 会话是否进行中。测试与"拖动中换光标"这类皮肤账用。
pub fn[B] App::drag_active(self : App[B]) -> Bool {
  self.drag is Some(_)
}

///|
/// 会话的窗口对象；窗口没了就地把会话收掉（挂在死窗口上的会话没有下一步）。
fn[B] App::drag_window(self : App[B], sess : DragSession) -> Window[B]? {
  for win in self.windows {
    if !win.is_closed() && win.target() == sess.window_target {
      return Some(win)
    }
  }
  self.drag = None
  None
}

///|
/// 会话中的一条移动：按坐标在会话窗口里命中，命中控件收 `DragOver`
/// （每次移动都发——消费者要的是"现在悬在哪儿"，不是"换人了"），
/// 空白处不发（没有收件人）。
fn[B : Backend] App::drag_over(
  self : App[B],
  p : LogicalPoint,
) -> Int32 raise UiError {
  let sess = match self.drag {
    Some(s) => s
    None => return 0
  }
  let win = match self.drag_window(sess) {
    Some(w) => w
    None => return 0
  }
  match win.widget_at(p) {
    Some(w) => self.dispatch(DragOver(w.target(), p, sess.payload))
    None => 0
  }
}

///|
/// 会话中的左键抬起：**先收会话再派发**——handler 里在 `DragDrop` 之后
/// 发起新会话是合法的，别让"收账"这件事排在消费之后。命中控件收
/// `DragDrop`，空白处不发（放哪儿了没人接，但会话照样结束）。
fn[B : Backend] App::drag_drop(
  self : App[B],
  p : LogicalPoint,
) -> Int32 raise UiError {
  let sess = match self.drag {
    Some(s) => s
    None => return 0
  }
  self.drag = None
  let win = match self.drag_window(sess) {
    Some(w) => w
    None => return 0
  }
  match win.widget_at(p) {
    Some(w) => self.dispatch(DragDrop(w.target(), p, sess.payload))
    None => 0
  }
}

///|
/// 推进一圈：先跑 `post` 来的任务，再取一个原生事件派发，然后把标了脏的窗口
/// 重排掉（`set_text` 只标脏——文案一变固有尺寸就变，frame 不追就截字；重排
/// 放在派发之后的同一轮，回调里改的文案下一帧就长回来，也不在原生回调栈里
/// 重入布局），最后推进动画泵（`T84`）：变更点在重排那一格记成动画起点，
/// 泵在**同一圈**起跑，之后的每一圈推一帧中间值直到落点退场。返回 `false`
/// 表示这一轮既没有任务也没有事件、没有重排、也没有帧可推。
pub fn[B : Backend] App::step(self : App[B]) -> Bool raise UiError {
  // `T152`：到期时刻先落成任务，再把"下一个到期"交给后端当这一觉的上限。
  // 顺序不能反——上限要在 `poll_event` **之前**推下去，醒晚了任务就迟了；
  // 也不能省掉"推"这一步，产品默认是一觉睡到下一个原生事件。
  let woke = self.drain_timed()
  let tasks = self.run_posted()
  // `T152`：**任务改的文案必须在睡着之前落成帧**。`set_text` 是两件事拆开的：
  // 文案当场推给原生层（`set_widget_text`），帧只标脏、等 `flush_layout` 重算。
  // 原来 `flush_layout` 排在 `poll_event` 之后，于是"新文案 + 旧帧宽"这一段就
  // 摊在睡的那一觉上：心跳把 `00:19` 写成 `00:20`，帧还是 `00:1_` 的宽度，
  // 窗口当场照旧框画一遍——owner 看到的几百毫秒没有数字就是这么来的。睡多
  // 久露多久，产品默认 `-1` 下就是"一直露到下一个人动鼠标"。
  // 先落帧再睡，睡完再落一次（派发那段改的文案等下一圈开头这行，仍在睡前）。
  let laid_early = self.flush_layout()
  // `T324`：睡之前把这一圈的重排落成像素。与 `T152` 的"文案必须在睡前落成帧"
  // 同一条纪律——当时只管字宽，现在连底色与内容一起收：不然那一觉睡多久，
  // 屏幕上就露多久白底（Win32 每只控件一条 `WM_PAINT`，而泵一条睡 8ms）。
  if laid_early {
    self.present_layout()
  }
  self.push_wait_cap()
  let result = match Backend::poll_event(self.backend) {
    Some(ev) => {
      let _ = self.dispatch(ev)
      true
    }
    None => tasks > 0 || woke
  }
  // `T344`：关窗后不能再跑这一圈的尾巴。Windows 的 WM_CLOSE 只发 Close
  // 事件、不像 Mock/mac 那样顺手置原生退出旗（`adapter_native.c` 回 0），
  // 于是内容树已经在 `Window::release` 里 close_tree 了，`drive` 却还在
  // 转——本圈末尾的 `sample_hud` 回调里 `face.repaint()` 会撞 `Destroyed`，
  // 下一圈开头 `run_posted` 的 ticker 也一样，两处都把 UiError 一路抛到
  // `moonbit_init` 变成 PanicError（owner 2026-11-22 点关闭钮复现）。
  // 所有窗口都关了 = 应用该退了：置 Core 的退出账，让 drive 下一圈停，
  // 并跳过本圈剩余的采样/动画/长按键（它们都可能碰已销毁的控件）。
  if self.all_windows_closed() {
    self.quit_requested = true
    return false
  }
  let laid = self.flush_layout()
  // `T324`：派发改过布局的同样当场收笔（例如点一下把整棵树重建了）。
  if laid {
    self.present_layout()
  }
  // `T86⑧`：按住到期的那条在这一圈补发——调度口径沿 `T84` 帧钟：主循环
  // 每圈路过一次，到期即发，不必另立定时器（零 ABI 的理由之一）。
  let pressed = self.poll_long_press()
  let animated = self.pump_animations()
  // `T343`：HUD 采样在每圈末尾，拿到的圈数就是实际渲染节拍；账为空时
  // 只是一次 match None，不读钟、不分配。
  self.sample_hud()
  // `T152`：账上还有没到期的定时任务就不许说"这一轮没进展"。这条以前不
  // 需要——产品默认的 `poll_event` 睡到有事件，`None` 根本不可达；定时投递
  // 把"睡够上限但没事件"变成了可达的退出条件，`drive` 会在差一点点到期的
  // 那一圈直接把循环收掉。有账 = 还有事要做。
  result || laid || laid_early || pressed || animated || self.timed.length() > 0
}

///|
/// `T152`：把到期的定时任务搬进排队账，返回这一圈有没有搬。
///
/// 语义是"到期即跑"，不是"精确在那一刻跑"：主循环醒来的时机由后端决定，
/// 可能早一点（别的原生事件顺手把循环叫醒）也可能晚一点（后端睡过头）。
/// 判据只钉"不会**早于**到期跑"与"上限推下去之后一定醒得过来"，不钉抖动。
/// 同一条任务不会跑两次——搬走就离开 `timed` 了。
fn[B] App::drain_timed(self : App[B]) -> Bool {
  if self.timed.length() == 0 {
    return false
  }
  let now = match self.anim_clock {
    Some(clock) => clock()
    None => return false
  }
  let due : Array[TimedTask] = []
  let kept : Array[TimedTask] = []
  for t in self.timed {
    // `T221`：差值口径。`due` 是残差（见 `TimedTask` 的注），`due <= now` 那种
    // 绝对比较在跨 `2^31` 回绕的那一侧永远为假——任务最长 24.8 天不跑。Int32
    // 补码减法正好给出真实差，`>= 0` 就是到期（含同一毫）。
    if now - t.due >= 0 {
      due.push(t)
    } else {
      kept.push(t)
    }
  }
  if due.length() == 0 {
    return false
  }
  self.timed = kept
  // 按 due 升序搬进排队账；同一毫的按投递先后（等值不前移，`timed` 本身
  // 就是投递序，用稳定插入而不是整份排序）。
  //
  // `T221`：这里的 `due > due` 是**残差 vs 残差**，不是到期判定，跨回绕那几毫秒
  // 可能排错先后。能被排错的只有"同一圈都已到期"的那几条（否则进不了 `due`
  // 这批），最坏是两条都该跑的任务换了个执行顺序，没有谁不跑——所以按本条的
  // 口径**不改**，只记在这儿，别当成漏改的第四处。
  for i = 0; i < due.length(); i = i + 1 {
    let mut j = i
    while j > 0 && due[j - 1].due > due[j].due {
      let tmp = due[j - 1]
      due[j - 1] = due[j]
      due[j] = tmp
      j = j - 1
    }
  }
  for t in due {
    self.posted.push(PostedTask::{ id: t.id, task: t.task, })
  }
  true
}

///|
/// `T152`：把"下一个到期时刻"折算成 `poll_event` 的等待上限推给后端。
///
/// 折算成**相对毫秒**再推，是因为后端的预算本来就是相对量（`pump` 拿它比
/// 墙钟 deadline）；差值为 0 时推 1——`0` 在几个后端里是"立刻返回"的边沿，
/// 推 1 更稳，且一轮差一毫不会积累（每圈都重算）。
///
/// 只在**上限变了**的时候推：没有定时账时推一次 `-1`（恢复"睡到事件"），
/// 之后每圈一次比较。`-1` 也是后端的产品默认值，所以空账从头到尾零调用。
///
/// `T152`：**已请求退出时不许睡**。`quit()` 只是置位，真正收循环要等这一圈
/// 走完；如果这一圈还去 `poll_event` 睡到下一个原生事件，退出的最后一觉就得
/// 靠用户随手动一下鼠标来叫醒——关窗、菜单退出、定时任务里自退全中这一枪。
/// 推 1 相当于"这一次只看一眼队列，不等"。
///
/// `T221`：`soonest - now` 本来就是**差值**，跨 `2^31` 回绕不受影响，这一行不动。
/// 它上面挑最小值那段（`t.due < soonest`）比的是**残差**，跨回绕那几毫秒可能挑错
/// 一边。误差两头都在延迟档尺度内：挑到更晚的那条 → 晚醒，上限就是账上最长的
/// 那一档延迟（判据「残差挑最小值跨回绕时挑错边」量的就是这一格，实际推的是
/// 3000 而非 500）；挑到已过期的那条 → `d <= 0` → 推 1 = 早醒一觉。两头都不会
/// 睡成 24.8 天，也与"宁可早到不可不到"同向，所以按本条口径**不修**，只记结论。
fn[B : Backend] App::push_wait_cap(self : App[B]) -> Unit {
  let cap = if self.quit_requested {
    1
  } else if self.posted.length() > 0 {
    // `T345`：**排队账非空也不许睡**。`posted` 是"下一圈就跑"的任务，它不占
    // `timed` 的到期时刻，所以下面那条"没定时账就 -1"会把这一圈变成"睡到下一个
    // 原生事件"。而重绘本身不产 Core 事件：`post_after(0)` 排进来的帧跳进
    // `posted`、这一觉就再也醒不来，症状是画面停在某帧、进程还在（`T345` 的
    // 帧节拍第一次跑就撞上了）。推 1 = 立刻回来跑它。
    1
  } else if self.timed.length() == 0 {
    -1
  } else {
    let now = match self.anim_clock {
      Some(clock) => clock()
      None => return ()
    }
    let mut soonest = self.timed[0].due
    for t in self.timed {
      if t.due < soonest {
        soonest = t.due
      }
    }
    let d = soonest - now
    if d <= 0 {
      1
    } else {
      d
    }
  }
  if cap != self.wait_cap_ms {
    self.wait_cap_ms = cap
    Backend::set_wait_cap(self.backend, cap)
  }
}

///|
/// 把 `set_text` 标脏的窗口重排一遍。返回这一圈有没有真的重排——`step` 拿它
/// 决定"这一轮算不算有进展"，`run` 的主循环才不会在只剩重排可做时提前退出。
fn[B : Backend] App::flush_layout(self : App[B]) -> Bool raise UiError {
  let mut did = false
  for win in self.windows {
    if !win.is_closed() {
      match win.content {
        Some(root) =>
          if root.needs_layout {
            win.relayout()
            did = true
          }
        None => ()
      }
    }
  }
  did
}

///|
/// 把每只没关的窗口**当场画完**（`T324` 帧原子化）。后端按平台决定真收笔还是
/// 空转：Win32 递归整棵树同步落笔，mac/GTK 是 no-op。
///
/// 只在真有重排的那一圈调——没脏的时候进来就是白遍历一趟整棵树（Win32 上每只
/// 控件都是一只窗口，几千次 `GetUpdateRect` 不值当）。
fn[B : Backend] App::present_layout(self : App[B]) -> Unit raise UiError {
  for win in self.windows {
    if !win.is_closed() {
      Backend::present(self.backend, win.handle())
    }
  }
}

///|
/// 事件主循环。`drive` 把 handler 的失败收进返回值而不是直接抛出，
/// 这样 `run` 的收尾（terminate）在任何路径上都会执行一次且仅一次。
fn[B : Backend] App::drive(self : App[B]) -> UiError? {
  let mut err : UiError? = None
  try {
    // `T154`：退出有两条路，缺一条就退不掉。`quit_requested` 是 Core 自己的账
    // （应用按钮/菜单项调 `App::quit`）；`Backend::quit_pending` 是**原生层**的
    // 账——mac 默认「应用」菜单的 ⌘Q 直接调 `moonui_native_quit()`，Win32 的
    // `WM_CLOSE` 兜底同理，它们不知道 Core 存在，Core 那条账永远不会动。
    //
    // 只认前者时的病征：播着音乐按 ⌘Q，定时账非空 → `step` 每圈都报"有进展"
    // → `drive` 的循环条件永远为真 → 卡死。暂停时定时账空、`step` 报"没进展"，
    // 靠 `break` 那条旁路才出得来，所以看起来是"卡一会儿又能退"。
    while !self.quit_requested && !Backend::quit_pending(self.backend) {
      if !self.step() {
        break
      }
    }
  } catch {
    e => err = Some(e)
  }
  err
}

///|
/// 事件主循环（§11）：init → 循环 → terminate。
/// `terminate` 回收遗留句柄，所以即使 handler 失败退出也不会留下悬垂对象（§47 风险 2）。
pub fn[B : Backend] App::run(self : App[B]) -> Unit raise UiError {
  if self.running {
    raise OperationFailed("事件循环已经在运行")
  }
  if self.finished {
    raise OperationFailed("App 已退出，不能再次 run")
  }
  Backend::init(self.backend)
  self.running = true
  let err = self.drive()
  self.running = false
  self.finished = true
  Backend::terminate(self.backend)
  match err {
    Some(e) => raise e
    None => ()
  }
}

///|
test "定时投递：到点才跑，到期时刻变成等待上限推给后端（T152）" {
  let b = MockBackend()
  let app = App(b)
  let now = [0]
  app.set_anim_clock(fn() { now[0] })
  let fired : Array[String] = []
  let _ = app.post_after(500, fn() { fired.push("a") })
  // 未到期：不跑，但上限已经推下去了——这正是"没有原生事件也能醒"的那一半
  let _ = app.step()
  assert_eq(fired, [])
  let (cap, log) = b.wait_caps()
  assert_eq(cap, 500)
  assert_eq(log, [500])
  // 到期那一圈跑，且空账之后上限收回 -1（循环回到"睡到事件"）
  now[0] = 500
  let _ = app.step()
  assert_eq(fired, ["a"])
  let (cap2, log2) = b.wait_caps()
  assert_eq(cap2, -1)
  assert_eq(log2, [500, -1])
  // 再往后一圈不再重复推（上限没变就不花那次调用）
  let _ = app.step()
  let (_, log3) = b.wait_caps()
  assert_eq(log3, [500, -1])
  Backend::terminate(b)
}

///|
test "定时投递：绝不早于到期跑，取消两本账都生效（T152）" {
  let b = MockBackend()
  let app = App(b)
  let now = [1000]
  app.set_anim_clock(fn() { now[0] })
  let fired : Array[String] = []
  let late = app.post_after(300, fn() { fired.push("late") })
  let _ = app.post_after(100, fn() { fired.push("soon") })
  // 提前 1ms：一条都不跑
  now[0] = 1099
  let _ = app.step()
  assert_eq(fired, [])
  // 到达 1000+100：只有先到期那条跑，后一条仍在账上
  now[0] = 1100
  let _ = app.step()
  assert_eq(fired, ["soon"])
  // 撤回还没到期的那条：跑到 1000+300 也不该出现
  assert_true(app.cancel_task(late))
  now[0] = 1300
  let _ = app.step()
  assert_eq(fired, ["soon"])
  // 撤回一条已经不存在的任务：幂等空操作
  assert_false(app.cancel_task(late))
  Backend::terminate(b)
}

///|
test "定时投递：没接时钟时当圈就排进队列，不静默丢掉（T152）" {
  let b = MockBackend()
  let app = App(b)
  let fired : Array[String] = []
  // 没 set_anim_clock：推不出"多久之后"，宁可早到不可不到
  let _ = app.post_after(500, fn() { fired.push("x") })
  let _ = app.step()
  assert_eq(fired, ["x"])
  Backend::terminate(b)
}

///|
/// `T152`：已请求退出时不睡。`quit()` 只是置位（真正收循环要等这一圈走完），
/// 这一圈若还按 `-1` 睡到下一个原生事件，退出的最后一觉就得等用户随手动一下
/// 鼠标——真窗口测试里那是 10s 的测试预算，产品默认那就是"卡住不退出"。
test "定时投递：已请求退出时把上限压到 1，最后的收尾不睡（T152）" {
  let b = MockBackend()
  let app = App(b)
  let now = [0]
  app.set_anim_clock(fn() { now[0] })
  app.quit()
  // 空账 + 无时钟也要推：退出这一条不许被时钟缺失挡回去
  let _ = app.step()
  let (cap, log) = b.wait_caps()
  assert_eq(cap, 1)
  assert_eq(log, [1])
  Backend::terminate(b)
}

///|
/// `T221`：`T219` 换掉起跑哨兵之后，这本定时账剩下的暴露面是**拿绝对时刻比大小**。
///
/// `native_time_ms` 把 int64 开机毫秒截成 Int32（`backends/native-common/ffi.mbt`），
/// 开机满 `2^31` 毫秒（≈24.85 天）那一圈读数从 `+2147483647` 跳到 `-2147483648`。
/// `due = clock() + delay_ms` 于是只是同一只钟上的**残差**——Int32 加法自己回绕：
/// `2147483640 + 20` 得 `-2147483636` 而不是 `2147483660`（残差域里没有"六十四位
/// 的将来"，超过 `2^31 - 1` 的部分从负数那头绕回来）。残差之间比大小没有意义，
/// 只有差值有：`now - due >= 0` 才叫到期。`due <= now` 的两个坏方向——
/// ①回绕前排下、`due` 还是正数的任务，在此后每一圈都"正 > 负"，**最长 24.8 天
/// 不跑**；②回绕前那几毫秒排下、`due` 已经绕成负数的任务，当场被判到期，
/// **早跑**（与"宁可早到不可不到"同向，但违反本条自己的"不早于到期"契约）。
/// 差值口径的正确窗口是 `|真实差| < 2^31` 毫秒，本仓所有延迟档（动画 300ms、
/// 长按 400ms、等待预算 8ms~500ms、定时任务秒/分级）都远在窗口内。
test "定时投递：注入钟跨 2^31 回绕点，前后排下的任务都按真实差值到期（T221）" {
  let b = MockBackend()
  let app = App(b)
  let now = [2147483640]
  app.set_anim_clock(fn() { now[0] })
  let fired : Array[String] = []
  // ① 回绕前 8 毫秒排一条 20ms：`due` 残差绕成 `-2147483636`（真实 2147483660）。
  // 这一圈真实还差 20 毫，**不许跑**。修复前红在这里——`-2147483636 <= 2147483640`
  // 为真，任务当场被当成到期，早跑 20 毫秒。
  let _ = app.post_after(20, fn() { fired.push("wrap") })
  let _ = app.step()
  assert_eq(fired, [])
  // 走到真实 2147483660（残差 -2147483636）：正好到期，两种口径这一格都给跑。
  now[0] = -2147483636
  let _ = app.step()
  assert_eq(fired, ["wrap"])
  // ② 回绕前 648 毫秒排一条 500ms：`due` 残差 `2147483500` **还是正数**，
  // 到期时刻落在回绕之后。这一圈没到期，上限按差值推 500。
  now[0] = 2147483000
  let _ = app.post_after(500, fn() { fired.push("late") })
  let _ = app.step()
  assert_eq(fired, ["wrap"])
  let (cap_early, _) = b.wait_caps()
  assert_eq(cap_early, 500)
  // 钟跨回绕点：真实 2147483650 = 残差 `-2147483646`，此刻真实已过期 150 毫秒。
  // 修复前红在这里——`2147483500 <= -2147483646` 在此后**每一圈**都为假，
  // 那条任务最长 24.8 天不被认为到期（本条挂账说的那个方向）。
  now[0] = -2147483646
  let _ = app.step()
  assert_eq(fired, ["wrap", "late"])
  Backend::terminate(b)
}

///|
/// `T221`：`push_wait_cap` 挑"最近到期"用的是**残差最小值**，跨回绕那几毫秒会
/// 挑错一边。这一格钉的是当前行为与错的方向，不是主张它正确：
/// 残差 `2147483500`（真实 500 毫秒后）与 `-2147481296`（真实 3000 毫秒后）同在场
/// 上时，负数看着"更小"，于是 cap 推成 `3000` 而不是 `500`——后果被**最长延迟档**
/// 兜住（最多晚醒一档，这里 2500 毫秒），不会睡成 24 天；另一头 `d <= 0` 推 1 是
/// 早醒一觉。两头都在延迟档尺度内，所以按 `T221` 的口径**不修**（写了注记）。
test "定时投递：残差挑最小值跨回绕时挑错边，误差被延迟档兜住（T221）" {
  let b = MockBackend()
  let app = App(b)
  let now = [2147483000]
  app.set_anim_clock(fn() { now[0] })
  let fired : Array[String] = []
  let _ = app.post_after(500, fn() { fired.push("near") })
  let _ = app.post_after(3000, fn() { fired.push("far") })
  let _ = app.step()
  assert_eq(fired, [])
  let (cap, _) = b.wait_caps()
  assert_eq(cap, 3000)
  // 走到真实 2147483500（残差还是正数 2147483500）：近的那条到期，晚醒 2500 毫秒
  // 但**照样醒**——这条是本格的底线，误差方向不影响最终到期。
  now[0] = 2147483500
  let _ = app.step()
  assert_eq(fired, ["near"])
  Backend::terminate(b)
}

///|
/// `T154`：原生侧的退出请求也要能收掉循环——**哪怕定时账一直是满的**。
///
/// 病征（owner 2026-10-29 报）：播着音乐按 ⌘Q，应用卡死不退；先暂停再马上按，
/// 卡一会儿又能退。mac 默认「应用」菜单的 ⌘Q 走 `moonui_native_quit()`，只立
/// C 侧那面旗，Core 的 `quit_requested` 一个字都不动——而 `drive` 以前只认后者。
/// 播放时 500ms 心跳让 `timed` 永远非空，`step` 每圈都报"有进展"，于是
/// `while` 条件永远为真，循环永远出不来；暂停后定时账空掉，`step` 报"没进展"，
/// 循环靠 `break` 那条旁路才结束——这就是"卡一会儿又能退"。
///
/// 判据钉的是"**不是靠没活干才退出来的**"：心跳链一直自续、`timed` 全程非空，
/// 唯一能让 `run()` 返回的就是那句 `Backend::quit_pending`。负控制：把
/// `drive` 的条件改回只认 `quit_requested`，这条循环不再退出，撞到下面那个
/// 200 拍的上限 `abort`——红得响亮，不会把整轮挂死。
test "退出：原生侧的退出请求收掉循环，不靠没活干这条旁路（T154）" {
  let b = MockBackend()
  let app = App(b)
  Backend::init(b)
  // 时钟由 `poll_event` 进门探针往前推：每圈 +500ms。Core 一行不读墙钟，
  // 没这一手第一拍就永远不到期（`drain_timed` 只看注入的钟），判据自己会
  // 变成死循环——那不是被测行为。
  let now = [0]
  app.set_anim_clock(fn() { now[0] })
  b.set_poll_probe(Some(fn() { now[0] = now[0] + 500 }))
  let win = app.create_window("退出", LogicalSize(200.0, 100.0))
  win.show()
  // 心跳链：一直自续，与 lunamusic 那 500ms 那拍同形。第 5 拍时**只有后端**
  // 知道要退出（模拟用户在原生菜单里按了 ⌘Q）——app.quit() 一次都不调。
  let ticks = [0]
  let arm : (() -> Unit raise UiError)? = {
    let mut f : (() -> Unit raise UiError)? = None
    f = Some(fn() {
      ticks[0] = ticks[0] + 1
      // 上限只是防止判据在负控制下变成死循环（负控制下这条会响），
      // 不是被测行为：产品里这里就是"退不掉"。
      if ticks[0] > 50 {
        abort(
          "原生退出请求没被认：定时账满着的时候循环出不来了",
        )
      }
      if ticks[0] == 5 {
        b.request_native_quit()
      }
      let _ = app.post_after(500, f.unwrap())
    })
    f
  }
  let _ = app.post_after(500, arm.unwrap())
  app.run()
  // 恰好在第 5 拍收的：再往后一拍都没跑（循环已退出，不是"跑完才散")
  assert_eq(ticks[0], 5)
  assert_true(app.is_finished())
  // Core 自己那条账始终没动过——退出完全是后端报上来的
  assert_false(app.quit_requested_now_for_testing())
  Backend::terminate(b)
}

///|
/// `T152`：任务改的文案必须在睡着之前落成帧。
///
/// 病征（owner 2026-10-29 报）：歌曲时间读数会出现几百毫秒的"没有数字"——
/// 时长正好一个心跳（500ms）。`set_text` 是两件事拆开的：文案当场推给原生层，
/// 帧只标脏、等 `flush_layout`。原来 `flush_layout` 排在 `poll_event` 之后，
/// 于是"新文案 + 旧帧宽"整段摊在睡的那一觉上：`00:11` 写成 `00:12`，`2` 比
/// `1` 宽，超出的部分被旧框裁掉。睡多久露多久——产品默认 `-1` 下一直露到
/// 下一个人动鼠标。
///
/// 判据钉的是**顺序**而不是像素：一圈跑完的终态两种排法完全一样，只有
/// `poll_event` **进门那一瞬**分得开。所以读数取在 mock 的进门探针里——
/// `flush_layout` 一旦挪回 `poll_event` 之后，探针读到的是旧宽（48），
/// 新宽（64）要等这一觉睡醒才出现。
test "定时投递：任务改的文案在睡着之前就落成帧（T152）" {
  let b = MockBackend()
  Backend::init(b)
  let app = App(b)
  app.set_anim_clock(fn() { 0 })
  let win = app.create_window("MoonUI", LogicalSize(800.0, 600.0))
  // mock 度量：每码元 8 宽 + 8 内边距——5 码元 → 48，7 码元 → 64。
  let lbl = Widget::label(b, "00:11")
  win.set_content(Widget::column(b, 0.0, [lbl]))
  let _ = app.step()
  assert_eq(lbl.frame().size.width, 48.0)
  // 睡前那一刻的帧宽：探针在 `poll_event` 进门时读，那正是真后端一睡几百
  // 毫秒的起点，也是"没有数字"露出来的起点。
  let at_poll : Array[Double] = []
  b.set_poll_probe(Some(fn() { at_poll.push(lbl.frame().size.width) }))
  let _ = app.post_task(fn() raise UiError { lbl.set_text("00:1122") })
  let _ = app.step()
  assert_eq(at_poll, [64.0])
  assert_eq(lbl.frame().size.width, 64.0)
  Backend::terminate(b)
  assert_eq(b.live(), 0)
}

///|
test "run 走完 init → 派发 → terminate，退出时句柄表归零" {
  let app = App(MockBackend())
  let target = EventTarget::{ id: 7, generation: 0, }
  let seen : Array[Event] = []
  let _ = app.on_event(target, fn(ev) { seen.push(ev) })
  let b = app.backend()
  Backend::init(b)
  let _ = b.create_window("MoonUI", LogicalSize(800.0, 600.0))
  assert_eq(app.subscription_count(), 1)
  assert_false(app.is_running())
  b.push_event(Click(target, Left))
  b.push_event(Close(target))
  app.run()
  assert_eq(seen, [Click(target, Left), Close(target)])
  assert_false(app.is_running())
  assert_true(app.is_finished())
  // terminate 回收了没显式销毁的窗口
  assert_eq(b.live(), 0)
}

///|
test "handler 里 quit 让循环立刻收尾，后续事件不再派发" {
  let app = App(MockBackend())
  let target = EventTarget::{ id: 1, generation: 0, }
  let b = app.backend()
  b.push_event(Click(target, Left))
  b.push_event(Change(target))
  let mut hits = 0
  let mut was_running = false
  let _ = app.on_event(target, fn(ev) {
    hits = hits + 1
    was_running = app.is_running()
    match ev {
      Click(_, _) => app.quit()
      _ => ()
    }
  })
  app.run()
  assert_eq(hits, 1)
  assert_true(was_running)
  assert_eq(b.live(), 0)
}

///|
test "run 之后不能再次 run，quit 幂等" {
  let app = App(MockBackend())
  app.quit()
  app.run()
  assert_true(app.is_finished())
  let msg = try {
    app.run()
    None
  } catch {
    e => Some(UiError::message(e))
  }
  assert_eq(msg, Some("操作失败：App 已退出，不能再次 run"))
}

///|
test "空队列的 run 不忙等，仍然完成生命周期" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let _ = b.create_window("A", LogicalSize(10.0, 10.0))
  app.run()
  assert_true(app.is_finished())
  assert_eq(b.live(), 0)
}

///|
test "step 单轮语义：先任务后事件，都空时返回 false" {
  let app = App(MockBackend())
  let target = EventTarget::{ id: 3, generation: 0, }
  let b = app.backend()
  Backend::init(b)
  let order : Array[String] = []
  let _ = app.on_event(target, fn(_) { order.push("event") })
  app.post(fn() { order.push("task") })
  b.push_event(Change(target))
  assert_true(app.step())
  assert_eq(order, ["task", "event"])
  assert_false(app.step())
}

///|
test "post 的任务按 FIFO 执行，本轮新 post 的留到下一轮" {
  let app = App(MockBackend())
  let log : Array[Int32] = []
  app.post(fn() { log.push(1) })
  app.post(fn() {
    log.push(2)
    app.post(fn() { log.push(3) })
  })
  assert_true(app.step())
  assert_eq(log, [1, 2])
  assert_true(app.step())
  assert_eq(log, [1, 2, 3])
  assert_false(app.step())
}

///|
test "事件只派发给同一 target 的订阅" {
  let app = App(MockBackend())
  let a = EventTarget::{ id: 10, generation: 0, }
  let other = EventTarget::{ id: 11, generation: 0, }
  let mut a_hits = 0
  let mut b_hits = 0
  let _ = app.on_event(a, fn(_) { a_hits = a_hits + 1 })
  let _ = app.on_event(a, fn(_) { a_hits = a_hits + 100 })
  let _ = app.on_event(other, fn(_) { b_hits = b_hits + 1 })
  assert_eq(app.dispatch(Click(a, Left)), 2)
  assert_eq(a_hits, 101)
  assert_eq(b_hits, 0)
  assert_eq(app.dispatch(Change(other)), 1)
  assert_eq(app.dispatch(Scroll(a, LogicalPoint(0.0, 0.0))), 2)
}

///|
/// `T57`：app 级订阅按种类收口——`App::on` 的过滤器在 target 命中之后先筛种类，
/// 没放行的不调用 handler、也不算进 `dispatch` 的命中数；`on_event` 是恒真
/// 过滤器的糖，来什么收什么。`T49` 咬到的那枚牙（`refresh_focus` 在窗口显示
/// 那一圈推的 `Focus` 灌进"来什么印什么"的订阅）从此可以精确收听。
test "App::on 按种类过滤，on_event 照单全收" {
  let app = App(MockBackend())
  let t = EventTarget::{ id: 3, generation: 0, }
  let clicks : Array[Event] = []
  let all : Array[Event] = []
  let _ = app.on(t, ev => ev is Click(_, _), fn(ev) { clicks.push(ev) })
  let _ = app.on_event(t, fn(ev) { all.push(ev) })
  // 同 target 的 Focus：过滤器挡下（hits 只有 on_event 那一条），订阅数组不动
  assert_eq(app.dispatch(Focus(t)), 1)
  assert_eq(clicks, [])
  assert_eq(all, [Focus(t)])
  // Click 放行：两条订阅都命中
  assert_eq(app.dispatch(Click(t, Left)), 2)
  assert_eq(clicks, [Click(t, Left)])
  assert_eq(all.length(), 2)
  // 过滤器只筛种类不筛 target：别的 target 的事件本来就进不来（`T49` 的另一半）
  assert_eq(
    app.dispatch(Click(EventTarget::{ id: 4, generation: 0, }, Left)),
    0,
  )
  assert_eq(clicks.length(), 1)
}

///|
test "unsubscribe 生效且幂等，派发中被退订的 handler 不再调用" {
  let app = App(MockBackend())
  let t = EventTarget::{ id: 5, generation: 0, }
  let mut first = 0
  let mut second = 0
  let mut second_id = 0
  let first_id = app.on_event(t, fn(_) {
    first = first + 1
    let _ = app.unsubscribe(second_id)
  })
  second_id = app.on_event(t, fn(_) { second = second + 1 })
  assert_eq(app.subscription_count(), 2)
  assert_eq(app.dispatch(Click(t, Left)), 1)
  assert_eq(first, 1)
  assert_eq(second, 0)
  assert_true(app.unsubscribe(first_id))
  assert_eq(app.subscription_count(), 0)
  assert_false(app.unsubscribe(first_id))
  assert_false(app.unsubscribe(-99))
}

///|
test "handler 失败会结束循环，但 terminate 仍然回收句柄" {
  let app = App(MockBackend())
  let target = EventTarget::{ id: 2, generation: 0, }
  let b = app.backend()
  Backend::init(b)
  let _ = b.create_window("Boom", LogicalSize(10.0, 10.0))
  b.push_event(Click(target, Left))
  b.push_event(Change(target))
  let mut seen = 0
  let _ = app.on_event(target, fn(ev) raise UiError {
    seen = seen + 1
    match ev {
      Click(_, _) => raise OperationFailed("handler 内部失败")
      _ => ()
    }
  })
  let msg = try {
    app.run()
    None
  } catch {
    e => Some(UiError::message(e))
  }
  assert_eq(msg, Some("操作失败：handler 内部失败"))
  assert_eq(seen, 1)
  assert_true(app.is_finished())
  assert_eq(b.live(), 0)
}

///|
test "App 创建窗口，Close 事件驱动关闭并退出循环" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let win = app.create_window("Main", LogicalSize(640.0, 480.0))
  win.show()
  assert_eq(app.window_count(), 1)
  assert_eq(app.live_window_count(), 1)
  // Close 由 Core 负责释放窗口与内容（§12），订阅者是观察者——
  // 在 handler 里再 win.close() 会得到 Destroyed。
  let _ = app.on_event(win.target(), fn(_) { app.quit() })
  b.push_event(Close(win.target()))
  b.push_event(Click(win.target(), Left))
  app.run()
  assert_true(win.is_closed())
  assert_eq(app.live_window_count(), 0)
  assert_eq(b.live(), 0)
}

///|
test "集成：Resize 驱动窗口尺寸，Close 退出循环（§37 第三层雏形）" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let win = b.create_window("Counter", LogicalSize(320.0, 240.0))
  let target = EventTarget::of(win)
  let mut closed = false
  let _ = app.on_event(target, fn(ev) raise UiError {
    match ev {
      Resize(_, size) => Backend::set_window_size(b, win, size)
      Close(_) => {
        closed = true
        app.quit()
      }
      _ => ()
    }
  })
  b.push_event(Resize(target, LogicalSize(100.0, 80.0)))
  b.push_event(Click(target, Left))
  b.push_event(Close(target))
  app.run()
  assert_true(closed)
  assert_eq(app.subscription_count(), 1)
  assert_eq(b.live(), 0)
}

///|
/// §9/§10 的闭环：原生事件 -> Backend 队列 -> App 路由 -> 控件 handler，
/// 以及 Resize 触发窗口重排。用 Spacer 让布局结果随宽度变化，
/// 这样"确实重排过"是可断言的，而不是恰好相等。
test "run 把原生事件路由到控件并按 Resize 重排" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let win = app.create_window("Counter", LogicalSize(200.0, 100.0))
  let label = Widget::label(b, "Ab")
  let sp = Widget::spacer(b)
  win.set_content(Widget::row(b, 0.0, [sp, label]))
  let initial_x = label.bounds().origin.x
  let log : Array[String] = []
  let _ = label.on_click(fn() { log.push("clicked") })
  let observed : Array[Int32] = []
  let _ = app.on_event(label.target(), fn(_) { observed.push(1) })
  // 界面状态必须在事件当时读：循环收尾时 terminate 会关掉后端
  let positions : Array[Double] = []
  let _ = app.on_event(win.target(), fn(_) raise UiError {
    positions.push(label.bounds().origin.x)
  })
  b.push_event(Event::Click(label.target(), MouseButton::Left))
  // 真实后端是"原生层先改尺寸、再发 Resize"
  Backend::set_window_size(b, win.handle(), LogicalSize(300.0, 100.0))
  b.push_event(Event::Resize(win.target(), LogicalSize(300.0, 100.0)))
  app.run()
  assert_eq(log, ["clicked"])
  // App 级订阅是观察者，不参与路由本身
  assert_eq(observed.length(), 1)
  // 装载时 200 宽贴在右端 176；Resize 到 300 宽后路由先重排，
  // 观察者读到的是重排后的 276
  assert_eq(initial_x, 176.0)
  assert_eq(positions, [276.0])
  assert_true(app.is_finished())
}

///|
/// Close 事件走窗口自己的释放路径：内容树整棵关闭，退出时句柄表归零（§47 风险 2）。
test "Close 事件经循环释放窗口与其内容" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let win = app.create_window("Done", LogicalSize(100.0, 50.0))
  let btn = Widget::button(b, "Ok")
  win.set_content(btn)
  assert_eq(b.live(), 2)
  b.push_event(Event::Close(win.target()))
  app.run()
  assert_true(win.is_closed())
  assert_true(btn.is_closed())
  assert_eq(b.live(), 0)
}

///|
/// §30：ScaleChanged 走与 Resize 相同的路由（窗口目标 -> `Window::handle_event`），
/// 但它不带尺寸——新的逻辑尺寸必须由 Core 回后端读，这正是"Core 不缓存窗口状态"
/// 在 HiDPI 上的收益：后端改了 DPI，Core 不需要知道是怎么改的。
test "ScaleChanged 经主循环路由到窗口并重排" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let win = app.create_window("HiDPI", LogicalSize(200.0, 100.0))
  let label = Widget::label(b, "Ab")
  let sp = Widget::spacer(b)
  win.set_content(Widget::row(b, 0.0, [sp, label]))
  assert_eq(label.bounds().origin.x, 176.0)
  MockBackend::set_window_scale(b, win.handle(), Scale::{ x: 2.0, y: 2.0, })
  Backend::set_window_size(b, win.handle(), LogicalSize(100.0, 50.0))
  b.push_event(ScaleChanged(win.target(), Scale::{ x: 2.0, y: 2.0, }))
  assert_true(app.step())
  assert_eq(label.bounds().origin.x, 76.0)
  assert_eq(win.scale(), Scale::{ x: 2.0, y: 2.0, })
}

///|
/// `T48`：系统主题变了，后端给每只存活窗口发一条 `ThemeChanged`，App 收到后
/// 给目标窗口重算 `style_base` 并下发。断言的是后端当下持有的那份样式——
/// 只改 Core 里的字段不推给后端，配色就不会真的变（§16 的下发那一步）。
test "ThemeChanged 给目标窗口换底样式并重推给后端" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  b.set_appearance(Light)
  let win = app.create_window("主题", LogicalSize(200.0, 100.0))
  let label = Widget::label(b, "Ab")
  win.set_content(Widget::column(b, 0.0, [label]))
  let h = check_nonnull(label.handle(), "叶子控件必须有原生对象")
  let light = check_nonnull(b.widget(h).style, "装载时必须已下发样式")
  // 系统切到深色：后端发现变化，给窗口发一条携带新外观的事件
  b.set_appearance(Dark)
  assert_eq(app.dispatch(ThemeChanged(win.target(), Dark)), 1)
  let dark = check_nonnull(b.widget(h).style, "换主题必须重推")
  // Label 不下发继承来的底色（`T139`，见 `Widget::apply_styles` 段注），
  // 所以这里比的是"主题算出来的那份"去掉背景之后的形状。
  assert_eq(dark, Style::{ ..app.style_base(), background: None, })
  assert_eq(dark.foreground, Some(Theme::dark_palette().text))
  assert_true(dark != light)
  // 目标不是存活窗口时不重推、也不计命中
  let stranger = EventTarget::{ id: win.target().id + 100, generation: 0, }
  assert_eq(app.dispatch(ThemeChanged(stranger, Light)), 0)
  assert_eq(check_nonnull(b.widget(h).style, ""), dark)
}

///|
/// 统一外观（跨平台）：`set_style_override` 把字族/字号钉成全应用底样式，
/// 已开窗口的整棵树立刻收到同一份值——三端原生 adapter 据此造同一种字，
/// 不再各取系统字体。mock 把最后一次下发的样式记在控件上，正好当判据。
test "set_style_override 让整棵树继承统一字族" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let win = app.create_window("统一字体", LogicalSize(200.0, 100.0))
  let label = Widget::label(b, "Ab")
  win.set_content(Widget::column(b, 0.0, [label]))
  let h = check_nonnull(label.handle(), "叶子控件必须有原生对象")
  let _ = app.set_style_override(
    Some(unified_style("Noto Sans", font_size=Some(16.0))),
  )
  let pushed = check_nonnull(
    b.widget(h).style,
    "统一外观要重推底样式",
  )
  assert_eq(pushed.font_family, Some("Noto Sans"))
  assert_eq(pushed.font_size, Some(16.0))
  // 撤销回到配色默认：字族没了
  let _ = app.set_style_override(None)
  let reverted = check_nonnull(b.widget(h).style, "撤销也要重推")
  assert_eq(reverted.font_family, None)
  assert_eq(reverted.font_size, None)
}

///|
/// `T314`：应用层切换字体只要一条 API（`set_font_family`）。
///
/// 这条只回答"整个应用用哪一族字"：整棵树从底样式继承下去，控件自己显式
/// 设的照旧压过它（层叠顺序没变）。`None` 是**切回系统默认**——不是"什么都不
/// 做"，底样式里字族必须真的归 None，三端才会各自取回自己的 UI 字体。
test "set_font_family 一条 API 管整棵树，且能切回系统默认（T314）" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let win = app.create_window("切换字体", LogicalSize(200.0, 100.0))
  let label = Widget::label(b, "Ab")
  win.set_content(Widget::column(b, 0.0, [label]))
  let h = check_nonnull(label.handle(), "叶子控件必须有原生对象")
  assert_eq(app.font_family(), None)
  let _ = app.set_font_family(Some("Noto Sans"))
  assert_eq(app.font_family(), Some("Noto Sans"))
  let pushed = check_nonnull(b.widget(h).style, "切字体要重推样式")
  assert_eq(pushed.font_family, Some("Noto Sans"))
  // 只动字族：这条 API 不碰字号（字号归 `set_style_override`）
  let _ = app.set_style_override(Some(style(font_size=Some(15.0))))
  let with_size = check_nonnull(b.widget(h).style, "改字号要重推")
  assert_eq(with_size.font_family, Some("Noto Sans"))
  assert_eq(with_size.font_size, Some(15.0))
  // 控件自己显式设的压过应用级（层叠顺序：Theme -> 祖先 -> 自身）
  let _ = label.set_style(Some(style(font_family=Some("Mock Mono"))))
  let _ = app.set_font_family(Some("Noto Sans"))
  let own = check_nonnull(b.widget(h).style, "控件自己的字族要赢")
  assert_eq(own.font_family, Some("Mock Mono"))
  // 切回系统默认：底样式里字族归 None，控件也不再有显式值
  let _ = label.set_style(None)
  let _ = app.set_font_family(None)
  assert_eq(app.font_family(), None)
  let reverted = check_nonnull(b.widget(h).style, "切回系统也要重推")
  assert_eq(reverted.font_family, None)
  // 底样式本身也归 None（"系统默认"这条事实的来源）
  assert_eq(app.style_base().font_family, None)
}

///|
/// App 强制了主题（Light/Dark）时，`ThemeChanged` 事件的底样式算回同一个值，
/// 重排是幂等的；事件照发——它报告的是**系统**主题变了，不是生效外观。
test "App 强制主题时 ThemeChanged 只做幂等重排，订阅仍收到事件" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  app.set_theme(Dark)
  let win = app.create_window("强制", LogicalSize(100.0, 50.0))
  let seen : Array[Event] = []
  let _ = app.on_event(win.target(), fn(ev) { seen.push(ev) })
  // 系统其实是浅色，但 App 强制了深色
  b.set_appearance(Light)
  // 命中数 = 1（窗口刷新）+ 1（同目标的 App 订阅）
  assert_eq(app.dispatch(ThemeChanged(win.target(), Light)), 2)
  assert_eq(seen, [ThemeChanged(win.target(), Light)])
  // 生效外观没变：app.theme 仍是 Dark
  assert_eq(app.appearance(), Dark)
}

///|
/// `T49`：句柄表会把销毁过的 id 发给下一只新控件（`free_ids` 的设计如此），
/// 只比 id 的订阅早晚会命中"同一个数字的新主人"。本条用挂账时的那轮探针复现：
/// 建一只按钮 → 订阅它的 target → `set_content` 换掉整棵内容树（旧按钮当场
/// `close_tree`、id 回收）→ 新按钮拿走同一个 id。断言三件事：id 真的复用了、
/// generation 真的变了（否则这条测试没有牙）、旧订阅从此一条都不响——
/// 新控件的事件路由与订阅匹配都比整个 `EventTarget`，id 相同、代不同，不命中。
test "句柄 id 复用不再冒充旧订阅（T49）" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let win = app.create_window("复用", LogicalSize(200.0, 100.0))
  let first = Widget::button(b, "第一只")
  win.set_content(first)
  let stale = first.target()
  let mut stale_hits = 0
  let _ = app.on_event(stale, fn(_) { stale_hits = stale_hits + 1 })
  // 先把内容树整个换成一只纯布局节点（`set_content` 当场 `close_tree`
  // 旧按钮、id 回收），再建新按钮——顺序反了新按钮会拿到全新的 id，
  // 复用根本没发生，这条测试就成了空转
  win.set_content(Widget::column(b, 0.0, []))
  assert_true(first.is_closed())
  let second = Widget::button(b, "第二只")
  win.set_content(second)
  assert_eq(second.target().id, stale.id)
  assert_true(second.target().generation != stale.generation)
  // 新控件的 Click 只响新控件自己的订阅，旧订阅一条都不许响
  let mut fresh_hits = 0
  let _ = app.on_event(second.target(), fn(_) { fresh_hits = fresh_hits + 1 })
  assert_eq(app.dispatch(Click(second.target(), Left)), 1)
  assert_eq(fresh_hits, 1)
  assert_eq(stale_hits, 0)
  // 拿着旧代 target 派发：命不中新控件（fresh_hits 不动——路由与订阅匹配
  // 都比整个 EventTarget），旧订阅自己收得到——它订的就是这个 target，
  // 这一条是"事件确实送达了"的正控制，不是漏。
  assert_eq(app.dispatch(Click(stale, Left)), 1)
  assert_eq(fresh_hits, 1)
  assert_eq(stale_hits, 1)
  assert_eq(app.subscription_count(), 2)
  Backend::terminate(b)
  assert_eq(b.live(), 0)
}

///|
/// `T85①` 判据一（Mock 模拟 worker 完成投递的落地点）：真实链路里 worker 闭包
/// 在平台线程跑完后，投递原语在主循环泵消息时把落地回调调回 UI 线程——落地
/// 动作是 `app.post(...)`，排队、下一圈执行、且排在原生事件之前（§27）。Mock
/// 是单线程的，投递的落地点就是下一次 `step` 调用：任务先跑、事件后到、FIFO
/// 保序，且 `post_task` 发出的句柄互不相同（同一批投递各有各的撤回凭据）。
test "worker 投递的任务在 UI 线程执行且排在事件前（T85①判据一）" {
  let app = App(MockBackend())
  let target = EventTarget::{ id: 21, generation: 0, }
  let b = app.backend()
  Backend::init(b)
  let order : Array[String] = []
  let _ = app.on_event(target, fn(_) { order.push("event") })
  // 模拟投递原语的落地点：worker 完成后泵消息时落地回调在 UI 线程跑，落地
  // 动作就是这三条投递（带句柄的是撤回判据要用的形状，post 是它的糖）。
  let id_a = app.post_task(fn() { order.push("task-a") })
  let id_b = app.post_task(fn() { order.push("task-b") })
  app.post(fn() { order.push("task-c") })
  assert_true(id_a != id_b)
  assert_true(id_a.seq != 0)
  b.push_event(Change(target))
  assert_true(app.step())
  assert_eq(order, ["task-a", "task-b", "task-c", "event"])
  assert_false(app.step())
}

///|
/// `T85①` 判据二负控制一（worker 投递的取消）：worker 落回来的结果是一条
/// 普通排队任务，撤回它走 `cancel_task`——执行前随时可撤、执行过的撤不掉、
/// 从未存在的句柄同样幂等。整条负控制是确定性的：没有线程时序可赌。
test "worker 投递的取消：执行前撤回，执行后撤不掉（T85①负控制）" {
  let app = App(MockBackend())
  let ran : Array[Int32] = []
  let id_first = app.post_task(fn() { ran.push(1) })
  let id_cancel = app.post_task(fn() { ran.push(2) })
  // 执行前撤回：从队列里真的撤掉，任务不跑
  assert_true(app.cancel_task(id_cancel))
  assert_true(app.step())
  assert_eq(ran, [1])
  // 已执行的与取消过的：再撤都是空操作
  assert_false(app.cancel_task(id_first))
  assert_false(app.cancel_task(id_cancel))
  // 执行前一刻撤回：撤回窗口覆盖到任务执行前一刻
  let id_late = app.post_task(fn() { ran.push(3) })
  assert_true(app.cancel_task(id_late))
  assert_false(app.step())
  // 从未分配的句柄（0 是哨兵）：撤回也是空操作
  assert_false(app.cancel_task(TaskId::{ seq: 0, }))
  assert_eq(ran, [1])
}

///|
/// `T85①` 判据二负控制二（任务里控件已销毁）：worker 落地的任务闭着一只控件的
/// 引用；控件在任务执行前销毁——`close_tree` 把后端句柄连同注销掉，任务跑的
/// 时候任何控件操作必须当场判错而不是命中尸体（句柄表 `T49`/`T57` 的 generation
/// 自动继承到任务路径）。断言：任务确实执行了、控件操作当场判错、主循环安然
/// 活下来——判错文本不钉具体措辞，钉的是"确实判错了"。
test "worker 投递的任务里控件已销毁：判错不命中尸体（T85①负控制）" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let win = app.create_window("销毁", LogicalSize(200.0, 100.0))
  let btn = Widget::button(b, "Ok")
  win.set_content(btn)
  let mut ran = false
  let mut judged = "未判错"
  let _ = app.post_task(fn() {
    ran = true
    judged = try {
      let _ = btn.target()
      "未判错"
    } catch {
      e => UiError::message(e)
    }
  })
  // 执行前销毁：close_tree 走"先销毁原生对象、再清 Core 引用"的释放语义
  btn.close_tree()
  assert_true(btn.is_closed())
  let _ = app.step()
  assert_true(ran)
  assert_true(judged != "未判错")
  // 控件的句柄没有泄漏：窗口还在（live=1），按钮那份已归零
  assert_eq(b.live(), 1)
}

///|
/// `T85②` 判据一（Mock 模拟组合序列的事件到达顺序）：真实链路里后端从原生
/// 组合源（mac 的 field editor 标记串、Win32 的 `WM_IME_*` 分流）推相位通知，
/// Mock 直接注入相位事件。断言注入顺序原样到达打在组合控件上的订阅——
/// 起始不带组合串（对齐 Win32 的 `WM_IME_STARTCOMPOSITION`），中间每条携带
/// 当下的组合串，结束不带组合串（上屏全文随既有 `Input` 走，§32）。
test "Mock 模拟组合序列的事件到达顺序（T85②判据）" {
  let app = App(MockBackend())
  let b = app.backend()
  Backend::init(b)
  let win = app.create_window("组合", LogicalSize(300.0, 120.0))
  let input = Widget::text_input(b, "")
  win.set_content(Widget::column(b, 0.0, [input]))
  let seq : Array[String] = []
  let _ = input.on(
    fn(ev) { ev is ImeStart(_) || ev is ImeCompose(_, _) || ev is ImeEnd(_) },
    fn(ev) {
      match ev {
        ImeStart(_) => seq.push("start")
        ImeCompose(_, s) => seq.push("compose:" + s)
        ImeEnd(_) => seq.push("end")
        _ => ()
      }
    },
  )
  // 模拟"在组合框里打 nihao 再上屏"的相位序列。一条 step 只派发一条事件，
  // 五条序列交给 run 排空（队列空后 run 收尾）。
  b.push_event(ImeStart(input.target()))
  b.push_event(ImeCompose(input.target(), "ni"))
  b.push_event(ImeCompose(input.target(), "niha"))
  b.push_event(ImeCompose(input.target(), "nihao"))
  b.push_event(ImeEnd(input.target()))
  app.run()
  assert_eq(seq, ["start", "compose:ni", "compose:niha", "compose:nihao", "end"])
}
