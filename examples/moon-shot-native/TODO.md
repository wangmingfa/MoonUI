# `moon-shot-native` 长期待办

复刻 [snow-shot](https://github.com/mg-chao/snow-shot) 的 MoonUI 三端（macOS / Windows / Linux-Wayland）
截图工具。上游只支持 Windows + macOS 15+，本 example 是超集：Linux 只做 Wayland（用户已裁决，
X11 明确不做，诚实缺席）。

口径：
- `[x]` = 已落地并有判据或真跑证据；`[ ]` = 未做。
- 每项末尾标「证据」：本机 mac 能证什么、不能证什么，别把源码级核对写成真机验证。
- 框架能力（抓屏 ABI、图片剪贴板等）在 `backends/` 落地，example 本身保持纯 MoonBit
  （`scripts/check-examples-pure.sh` 禁止 `.c` / `.m` 与 `native-stub`）。

任务号：`T425`（框架侧：抓屏 ABI + 窗口层级 ABI）、`T426`（example 第一期）、
`T427`/`T428`/`T429`（手柄 / 放大镜 / 标注层）、`T430`（框架侧：正立贴图 +
导出 PNG，example：标注烧入）、`T431`（抓屏失败态的整屏说明，替掉"一片灰"）、
`T432`（人工体验的四条反馈：整屏范围 / 小键盘 Enter / 时间戳文件名 / 改名）、
`T433`（序号 + 马赛克，含新 ABI `canvas_read_region`）、
`T434`（文字工具：接画布 IME 代理 + `window_ime_*` 句柄版封装），
`T435`（窗口无边框 ABI：三端 + Core 负坐标修复；覆盖窗改真无边框整屏），
`T436`（窗口自动框选：枚举窗口 ABI + 悬停命中预填选区），
`T437`（覆盖窗不可拖动档：`window_set_movable`，免役 macOS 系统手势）。
后续条目取新号，别复用。

---

## 阶段 0：框架抓屏能力（三端 ABI）

- [x] **`moonui_native_screen_capture(x, y, w, h) -> PNG bytes` 声明**
  物理像素、原点左上、y 向下；空 bytes = 失败。声明在 `backends/native-common/adapter.h`。
  **证据**：`bash scripts/abi-symbols.sh`（264 个声明在 Windows/macOS 两份实现里全有定义）。
- [x] **MoonBit FFI 封装 `native_screen_capture`**
  `backends/native-common/ffi.mbt`，返回 `Bytes`，空表示失败。
  **证据**：`moon check --deny-warn`。
- [x] **macOS 实现：ScreenCaptureKit（macOS 14+）**
  `CGDisplayCreateImageForRect` / `CGWindowListCreateImage` 在 macOS 15 SDK 已 unavailable，
  走 `SCScreenshotManager.captureImageWithFilter:configuration:completionHandler:`；
  链接加 `-framework ScreenCaptureKit -framework ImageIO`（`prebuild-link.js`）。
  **单位陷阱（踩过四轮）**：`sourceRect` 是**点**、`width/height` 是**像素**；而
  `SCDisplay.width` 在 macOS 15 返回**点**宽、`[NSScreen mainScreen] backingScaleFactor`
  在 SCK 后台队列上读也是 1.0——scale 只能从 `CGDisplayMode` 的「像素宽 / 点宽」取。
  取错的表现是「图尺寸对、内容压进左上 1/4」。
  **证据**：本机真跑 5120×2654 PNG，目视桌面内容铺满、方向正确；`T425` 三段判据 + 两个负控制。
- [x] **Windows 实现：GetDC(NULL) + BitBlt + GDI+ PNG**
  `GdipCreateBitmapFromHBITMAP` + `GdipSaveImageToStream` + `GetHGlobalFromStream(stream, &hg)`（两参）。
  **证据边界**：本机只用 mingw `-fsyntax-only` 钉符号与签名（`abi-symbols.sh` 那一路），
  **没有真链接、没有真抓屏**；真机验要 Windows。
- [x] **Linux Wayland 实现：xdg-desktop-portal Screenshot + cairo 裁剪**
  `backends/native-linux/screen_gtk.inc`（GDBus 异步 `Response` 信号 + 等 `uri` + cairo 解码/裁剪/编码）。
  X11 下返回空 bytes（诚实缺席，不做 XGetImage）。
  **证据边界**：只有生成物与 mock 段的语法核对（`scripts/mock-gtk-check.sh` 688 项）；
  **本机 mac 编不了 GTK4，一条都没真跑**；portal 授权框与 `uri` 回读要 Linux 真机。
- [x] **ABI 棘轮基线更新**
  `node scripts/abi-coverage.js --update`：macos `real 262→264`、windows `real 256→258`、
  linux `impl 156→157`。同一批还进了 `linux stub 19→20`——`window_set_level` 是 **void**
  ABI，Linux 侧没有错误码通道，只能空体，按脚本规则计入「中性桩」，与既有的
  `moonui_native_synth_mouse_mods_set` 同类（`abi-coverage.js` 的「意图表说 absent、
  函数体却是中性桩」清单里可见，共 12 条）。
- [x] **抓屏判据（像素级）**
  `T425`：品红窗上屏 → 抓整屏 → 量品红外接框（≈480×360 像素）+ 跨左边界窄带两色并存。
  **证据**：本机真跑，`101/101` 全绿；**Windows/Linux 需要各自的真机**（判据可整段复制，
  只差"窗摆在哪、谁盖住谁"这条环境假设）。
- [x] **抓屏负控制（改语义，不是改符号）**
  ① 把 scale 退回错误算法（`CGFloat s = 1.0`）→ 外接框掉到 192×160，判据红；
  ② 只把 `sourceRect` 原点的 `/ scale` 去掉 → 整屏那段照样绿、窄带里品红变 0 格，判据红。
  **不能**拿「改成 `return moonbit_make_bytes(0, 0)`」当负控制：那是"无授权"，判据按
  SKIP 收尾，看不出红（见下面的授权边界）。
- [x] **`moonui_native_window_set_level(w, level)` 声明 + 三端实现**
  0 普通 / 1 浮动 / 2 屏保级；mac 用 `NSScreenSaverWindowLevel` + `setCollectionBehavior`，
  Windows 用 `SetWindowPos` + `HWND_TOPMOST`，Linux Wayland 诚实缺席（协议不给客户端自己置顶）。
  **证据**：mac 侧被 `T425` 判据实际用上（不置顶时窗被 IDE 盖住，量出来是一条 32 像素竖缝）。

## 阶段 1：核心截图链路

- [x] **example 骨架**
  `examples/moon-shot-native/moon.pkg`、`main.mbt`、`pkg.generated.mbti`、`TODO.md`。
  **证据**：`moon build --target native examples/moon-shot-native`（CI 三个 job 与
  `scripts/test-local.sh` 都加了这道"只连不跑"的闸）。
- [x] **覆盖窗（第一期口径，`T435` 起改真无边框，见阶段 2.6）**
  全屏尺寸 + `TitlebarStyle::Immersive` + 屏保级层级。**不是**真正的无边框窗
  （无圆角/无阴影仍走系统那一套），真无边框要另立 ABI（`widget_set_frameless` 是"摘
  编辑框自带边"，不是窗口无边框——踩过，直接 panic）。
- [x] **桌面快照铺底**
  启动即在建窗**之前**抓一张工作区全屏 PNG（窗口一旦落地会进快照），铺在自绘面下层。
  **注意**：底图用原生 `Widget::image`，不用 `DrawList::image`——后者在 mac 上按
  `T410` 契约是 y 反的，拿来铺正立桌面会倒置；改 `respectFlipped` 会让 `T410`/`T129`/
  `T190` 三条既有判据同时红，不动。
  **证据**：本机目视（菜单栏/Chrome 标签/Dock/其他应用窗全在，方向正确）。
- [x] **抓屏失败态：整屏说明卡（`T431`）**
  抓屏返回空时不再只是"底图空着 + 右上角 12pt 状态字"（人工体验时被当成"界面一片灰"）。
  现在 `paint` 开头判 `image.length() == 0` → 只画一张居中卡：标题、三行
  "从哪儿跑勾哪个 App / 系统设置路径 / 不重开不生效"、绿字退出提示、灰字
  "也可能是区域无效"；**不画**选区/手柄/工具条（没有底图时那些控件能点能拖却没有
  对象，比不显示更误导）。`Enter` 在无底图时直接忽略；终端另打一行同样的话。
  **为什么需要它**：授权按「启动它的那个 App」记（TCC responsible process），
  从终端跑就要勾终端，且改完必须完全退出该 App 再重开——这些原来是散的、没人知道。
  **取证通道**：`MOON_SHOT_FORCE_NO_CAPTURE=1`（本机有授权，不强制空图就验不到这个分支）。
  **证据**：离屏快照核到卡片与文案；`moon test` 28/28 不变；正常路径快照仍是
  "底图 + 八手柄 + 六条标注 + 工具条"。
  **踩到的两个绘制坑**：`DrawList` 不认 markdown，文案里的 `**` 会原样画出来；
  卡片高度按 206 排时脚注与灰字说明只差 4pt、叠成一坨（改 240 并重排）。
- [x] **区域选择（拖拽起止）**
  按下 → 拖动 → 抬起，选区外四块暗化、1.5px 蓝色边框、实时尺寸角标（逻辑像素），
  `Enter` 保存、`Esc` / 右键退出。小于 4pt 视为误触并提示重拖。
- [x] **区域选择：八向调整手柄 + 移动已选区域**
  松手后选区边框上出现 8 个手柄（4 角 + 4 边中点，白底蓝边 7pt），拖手柄改
  对应的边/角、拖选区内部整块平移；任一边 < 24pt 时只画 4 角（撑不下三个手柄会
  叠成一坨）。几何全在 `geom.mbt`（纯函数），10 条判据在 `geom_wbtest.mbt`。
  **三个定下来的形状**：①命中次序必须是角 → 边 → 内部 → 空白，小矩形（20×20）
  上四条边的热区会把整块盖满，先判边就永远选不中角、也永远平移不了；②调整不做
  夹取，拖过对边就翻转（夹取会让"拖过头再拖回来"粘在零宽上）；③平移用
  `clamp_inside`（保尺寸）而不是逐坐标 clamp（后者贴边会把矩形压扁）。
  **负控制（改语义，实测）**：①把角/边次序换成"边优先"→ 3 条红（小矩形角优先、
  八方位、画/判闭环）；②`clamp_inside` 改成逐坐标夹取 → 1 条红（保尺寸那条）。
  **证据**：`moon test --target native examples/moon-shot-native` 10/10；真跑截图
  （`MOON_SHOT_DEMO_REGION=1`）目视确认 8 个手柄、外圈暗化、尺寸角标都对。
- [x] **全屏截图（跳过选区一步到位）**
  没选区时 `Enter` 直接存整屏（决策在 `geom.mbt` 的 `save_target`，带判据）；
  另加双击 = 选中整屏。顶部提示条按"有没有选区"切换文案。
  **证据**：`MOON_SHOT_AUTOSAVE_MS=400` 真跑存出 5120×2654 PNG（整屏）；带
  `MOON_SHOT_DEMO_REGION=1` 时存出 2048×1061（= 1024×530 逻辑 ×2，局部）。
- [ ] **窗口自动框选（`T436`）**
  主流截图软件的第一印象：悬停（不按键）时按鼠标位置自动高亮/选中鼠标所在的
  外部应用窗口，`Enter` 一步保存。**不需要实时屏幕**——需要的是「窗口矩形列表 +
  鼠标位置」查表命中，静态快照不妨碍它（覆盖窗下面压的就是启动那张图，命中结果
  照样落回这张图的坐标系）。选中后把 `shot.rect` 预填成命中窗口矩形即可：
  保存只认 `save_target` 那个矩形，手柄/标注/烧入全链路不用动。
  分步（每步可独立验收）：
  - [ ] **框架 ABI：枚举可见窗口**——返回（矩形 / 标题 / 进程层级 / z 序）数组。
    mac 用 `CGWindowListCopyWindowInfo`（滤掉自己这只覆盖窗、`layer != 0` 的
    桌面元素与空窗）；Windows 用 `EnumWindows` + `GetWindowRect`（`IsWindowVisible`
    且非 cloaked）；Linux Wayland **诚实缺席**（合成器不向客户端暴露全局窗口
    坐标，返回错误码，不许中性桩返回 0 谎报成功——`T398` 的教训；portal 的
    窗口选择器是另一条路，不在这里做）。
  - [ ] **MoonBit 封装 + 纯函数命中**：`hit_window(x, y)` = z 序最上层的包含矩形；
    与几何一起进 `geom.mbt`，带判据（嵌套窗口取最上层、恰好压线算命中、
    空列表不命中）。
  - [ ] **example 接线**：悬停节流（约 60ms 一次）查命中 → 预填 `shot.rect`；
    已有选区 / 拖拽中 / 按住工具时**不抢**（自动框选只在没有用户手势时生效）；
    预填后仍可用八向手柄微调。
  - [ ] **判据 + 负控制 + 真机取证**：负控制改命中语义（如"压线不算"）必须红；
    真机用 `MOON_SHOT_DEMO_HOVER=x,y` 钉住悬停点、`SNAP_DIR` 拍高亮态快照。
  与下面「窗口截图」**共用同一份枚举 ABI**：先立这份，窗口截图在其上做
  "按窗口抓图"。
- [ ] **窗口截图**
  需要「枚举外部窗口 + 窗口矩形」的新 ABI（当前只有自己窗口的 `window_screen_*`；
  `T436` 先立这份枚举，本条复用它）。
  先立 ABI 条目再实现三端；mac 可用 `CGWindowListCopyWindowInfo` 或 SCK 的
  `SCContentFilter` + 窗口选择器，Windows 用 `EnumWindows`，Linux Wayland 无通用窗口
  枚举（诚实缺席，只能走 portal 的窗口选择器，那是另一条路）。
- [x] **放大镜的几何与取色换算（纯计算部分）**
  光标周围 13×13 逻辑点、每点 10pt 的方块（≈13×），中心格红框标出，下方跟 HEX；
  方块默认落光标右下 20pt、越界翻到左上、翻不过去就夹回视口（`magnifier_origin`）。
  取色换算——逻辑→物理（×scale）——下了判据。**`T430` 起不再翻行**：画布改用
  `canvas_draw_image_upright` 解，`canvas_row_for_png` 与本条那半条判据已删
  （老写法在 Windows/Linux 上读的是镜像位置的像素）。`C` 把中心色以 `#RRGGBB` 写文本剪贴板（`App::set_clipboard_text`）。
  **证据**：`moon test` 12/12（新增两条：落点翻边、行号互为翻转）；真跑冒烟读到
  `img=5120x2654 loupe=ok`（PNG 成功解进画布）。
- [x] **放大镜的绘制目视（离屏快照）**
  加了 `MOON_SHOT_SNAP_DIR=<目录>`：到点调 `moonui_native_snapshot_all` 把**本进程
  的视图树**重绘成 PNG（走 `cacheDisplayInRect:`，不需要窗口真的上屏）。这把上一轮
  "锁屏时截不到窗口"的死结解开了——锁屏下 `screencapture` 只有登录窗，而离屏快照
  照样能拍到我们的 DrawList。
  **证据**：`MOON_SHOT_DEMO_REGION=1 MOON_SHOT_DEMO_CURSOR=1200,700` 的输出里，
  放大镜 13×13 格、中心红框、`#936C4F  C 复制` 标签都在，且格子颜色与周围背景一致
  （取色链路真的读到了那些像素）。
- [ ] **`C` 复制的真机读数**
  本机没有辅助功能授权，注入不了键盘（`osascript ... key code 36` 直接 -10004），
  `C` 分支没法自动触发。代码在（`App::set_clipboard_text`），但**没有真机读数**，
  别当成验过。
- [ ] **多显示器**
  当前 `screen_work_area` 只量主屏；跨屏选区要「显示器枚举 + 各自 frame/scale」新 ABI。
  副屏原点是负数这点在 Windows 上尤其要小心。

## 阶段 2：标注工具

- [x] **标注层骨架：工具枚举 + 模型 + 工具条 + 快捷键**
  `annot.mbt`：`Tool`（选择/矩形/椭圆/箭头/直线/画笔/高亮）、`Annot`
  （包围盒 + 原始方向点 + 颜色 + 线宽）、`History`（撤销/重做）、`toolbar_layout`
  / `toolbar_hit`。键位 `V/R/E/A/L/P/H`，工具条也可点；`Esc` 先退回选择工具。
  **证据**：`moon test --target native examples/moon-shot-native` 21/21；
  离屏快照（`MOON_SHOT_SNAP_DIR`）目视：工具条 7 格（`T433` 起 9 格、`T434` 起 10 格）、当前工具高亮、顶栏文案随
  工具切换。
- [x] **矩形 / 椭圆**
  矩形 `stroke_rect`；椭圆走 `fill_polygon` 的"外圈 + 内圈"环形（一条命令、
  无接缝）。**真机踩到的坑**：环是一刀剪开摊平的带子，外圈只画到最后一格时
  3 点钟方向留一道约 `360°/segments` 的**缺口**（截图里像"椭圆没画完"）——
  末点必须回到角度 0，剪口两边重合。负控制①把它改回去，判据当场红
  （`128 != 130` / `144 != 146`）。
- [x] **箭头 / 直线**
  箭头 = 一条线 + 一个三角尖（`arrow_head`）；头长跟线宽走（`width×4`）并夹在
  `8..24`、且不超过线段的一半（短箭头不会变成一个大三角）。方向保真：`Annot`
  另存**原始**起终点（归一化包围盒会把方向丢掉，箭头会指反）——判据里专门
  断言"从 (300,300) 画到 (100,200)"这条线没有被归一化。
- [x] **画笔（自由曲线）**
  逐段 `line`；采样点按 1.5pt 去重（鼠标停住时后端持续报同一坐标，零长度段
  会让法向归一化除零）。N 个点必须发 N-1 条线，判据按条数咬"漏一段"。
- [x] **高亮（半透明笔）**
  整条带子做成**一个** `fill_polygon` + `alpha=88`（`ribbon`：顶点法向取相邻
  两段平均、斜接长度 `half/cos(半角)` 夹在 4 倍以内）。为什么不做成"每段一个
  四边形"：半透明叠两次，拐点会变深，看着像画坏了。端点不能套斜接公式
  （单条法向 `|n|=1` 会被算成 2 倍）——这条是判据第一次跑就红的地方。
  **证据**：离屏快照特写目视，带子等宽、透明度均匀、无关节。
- [x] **撤销 / 重做**
  `History` 两条栈；`⌘Z` / `Ctrl+Z` 撤销，`Shift+⌘Z` 与 `Ctrl+Y` 重做。
  语义：撤销后画新的一笔必须清空重做栈（不清的话重做会把旧标注接回来，
  顺序错乱）——负控制②把它改成"几乎不清"，判据红。
  「点一下」不记入历史（`Annot::is_meaningful`），否则撤销要按两次才退得掉一条。
- [x] **文字**（`T434`）
  `Tool::Text`：在选区内点一下落点，直接打字；Enter 确认 / Esc 取消 / 点别处也确认。
  **架构：不自绘 IME，也不盖一只原生 `TextInput`**，直接用框架已有的「画布输入法
  代理」（`T375` 的 `moonui_canvas_ime_*`）——AppKit / GTK 已经把组合、候选窗定位、
  字符插入做完了，代理只是它的薄壳；自己写 `NSTextInputClient` 等于三端各写一遍，
  而盖一只原生输入框会引入第二份文本账（控件一份、烧入再读一份）与系统边框。
  原文写的"复用 `Paragraph` 做行表 + 接 IME 组合事件"是当时没摸清框架的估计：
  `Paragraph` 管的是排版（行表、折行），行光标与 IME 是另外两件事，用不上。
  **框架侧新增一层封装**（不是新 C ABI）：`window_ime_begin/move/end/set_state/
  text/caret/marked`（`backends/native-common/canvas.mbt`）把窗口句柄解析成裸指针
  再转发现有那组——自绘面手里只有 `NativeHandle`，不该为了开一次 IME 会话去摸指针表。
  另加 `window_ime_compose/commit`（替投，只给判据与取证用，不参与产品路径）。
  编辑态由自绘面画（代理是 `alpha=0`、字色与插入点色全透明，它只负责接住输入法）：
  落点框 + 正文 + **组合串下划线** + 1.5pt 竖光标。下划线不是装饰——中文输入时
  少了它分不清"拼音还在组合"还是"已经上屏"，而这两种状态下退格的行为不一样。
  **降级**：`canvas_ime_begin` 返回非 0（Windows 的中性桩 -3 / 抢焦点失败 -4 /
  窗口无效 -1）时退回裸键编辑，只吃长度 1 的键名（ASCII），状态栏如实写"无输入法"。
  `end` 只 resign **不清文本**（adapter.h 段注），所以每次 `begin` 之后必须补一次
  `set_state("", 0)`——不补的话新会话会读到上一段文字（真会踩的坑）。
  **证据**：`moon test` **44/44**（新增 7 条：落点与成立条件、按插入点插入/退格/
  越界夹取、镜像差分、落章、裸键白名单、命令形状、**像素级烧入**）；负控制：把烧入
  的 y 当基线（+0.8 字高）→ 像素判据红（框内墨从几十个掉到个位数）。真跑两条：
  ①`MOON_SHOT_DEMO_TEXT=1` 走真 `NSTextView` 路径（`setMarkedText:` → `insertText:`）
  → 落盘图里出现红色的「你好 MoonUI」，`annots=10`；②`MOON_SHOT_DEMO_TEXT=edit`
  + 离屏快照拍到编辑态：蓝框 + 「ni hao」+ 组合下划线 + 末尾光标。
  **边界**：①本机注入不了按键（辅助功能授权），"用户按键 → 系统输入法 → 代理"这一段
  只能人验；②Windows 的 `canvas_ime_begin` 是中性桩（-3），真输入法要另做（`T90①`）；
  ③Linux 的代理是 C 侧状态镜像，真输入法只在 `T392` 的路径里走过，本机编不了 GTK4；
  ④单行、不接选区替换（代理自己管选区，本层只镜像插入点——用 `set_selection` 能接，
  但要有"编辑态可拖选"这套交互才有意义）。
- [x] **序号（圆形数字标记）**（`T433`）
  `Tool::Number`，**点一下盖一个**（不用拖）。圆 = `circle_points` 的 36 点实心多边形，
  数字用 `DrawList::text` / `canvas_draw_text` 居中；半径跟位数走（12 / 13.5 / 15pt），
  不然"12"会顶满圆、看着像画歪了。
  编号存在 `Annot.label` 上（不是"现算第几条"）：撤销中间一条会让后面全部重编号，而
  截图上的序号是要跟正文对得上的；取号规则是"已有最大编号 + 1"，不是"条数 + 1"
  ——非序号标注也占条数，画三个框之后第一个序号会变成 4。
  **证据**：`moon test` 37/37 里三条（几何与位数自适应、取号规则、命令形状 = 一条 36 点
  多边形 + 一条水平居中的文本）；真跑落盘图里序号 1/2 的数字确实居中在圆内。
  **边界**：数字用系统字体，三端字形不同；判据只在"远离字形"的半径上取样，不咬字形。
- [x] **马赛克**（`T433`）
  `Tool::Mosaic`：拖一块矩形，按块取平均色铺回去。块边长存在 `Annot.width`（默认 12
  逻辑点）。**框架侧新增一条 ABI** `moonui_canvas_read_region(canvas, x, y, w, h, block)`：
  批量读一块像素并按块平均，三端各一份（mac RGBA / Windows DIB 的 BGR 换序 / Linux
  cairo ARGB32），非预乘、a=0 不参与平均、边缘块按实际像素数平均、只能在 `end_frame`
  之后调。为什么不循环 `read_pixel`：800×600 物理区域就是 48 万次 FFI 往返，预览每帧
  都做会卡死。
  三个定下来的形状：①块色只算在 `mosaic_blocks` 一处，预览与烧入各取各的单位去画
  （两份各算一遍 = "预览看着对、存下来块错位"）；②烧入时另备一块**只有底图**的画布
  取块色（烧入画布上已叠了先画的标注，从它读会把标注也平均进去——马赛克该吃掉底下的
  东西，不是吃自己）；③块数上限 4096、超了按**倍增**放大块边长（全屏 12pt 块 4 万多块，
  每块一条绘制命令扛不住）。
  **证据**：`moon test` 里三条（网格铺满不越界、块边长倍增、块平均烧入：竖条纹每块必须
  是 0x7F7F7F —— 采样中心会得到纯黑/纯白，差 127）、`canvas-pixel-check.sh` 加
  `t_read_region`（83 项全绿）；**负控制**：块平均改成取块中心 → 138 变 200，当场红。
  **边界**：①Windows / Linux 只有 mingw 语法与 mock/sysroot 编译，没有真机；②预览每帧都要
  在 C 里把整块区域的像素平均一遍（全屏 5120×2880 约 1400 万像素），拖一个**全屏**马赛克
  时会掉帧——块数上限只限"画多少块"，不限"读多少像素"。要优化就给 ABI 加采样步长，
  或把块色缓存在标注上（会让撤销/重画的内存变重，先不做）。
- [ ] **裁剪（对已有标注图再裁）**
- [ ] **样式面板**
  颜色、粗细、字号；紧凑布局（用户偏好）。现在颜色/线宽写死在 `annot_color` /
  `annot_width`（红 3pt、高亮 16pt）。
- [x] **标注烧入保存的 PNG**（`T430`，2026-11-30）
  保存链路改成：在启动那张画布上**重放标注** → 按选区裁出来 → 导出 PNG。不再
  藏窗、不再重抓屏幕，所以锁屏 / 别的全屏应用 / 慢合成器都不影响结果，落盘的
  就是用户看到的那张。老路径保留成**回落**（画布解不出 / 导出失败时才走），
  状态栏按 `shot.baked` 分别写"含 N 条标注"与"原图：烧入失败，标注没进去"。
  **方向约定（这条是本次真正的地基）**：新增两条 ABI ——
  `moonui_canvas_draw_image_upright`（画布 y=0 = 图的第一行）与
  `moonui_canvas_export_png`（PNG 第 r 行 = 画布第 r 行）。老
  `canvas_draw_image` 的**方向是平台相关的**（mac 上下颠倒、Windows/Linux 正立），
  所以取色/烧入以前那条 flip 写法在 Windows/Linux 上本来读的是镜像位置的颜色
  ——`sample_color` 顺手改成"不翻行"，`canvas_row_for_png` 与其判据一起删掉。
  **证据**：`moon test --target native examples/moon-shot-native` **28/28**
  （含 8 条像素级：正立贴图逐格、整幅/下半/右下角三种裁剪、矩形标注烧在非原点
  选区、六种工具各画得出东西、高亮 alpha 半透明、导出子矩形的左上原点）；
  `scripts/canvas-pixel-selftest.c` 加两组（真 cairo 上跑，`canvas-pixel-check.sh`
  82 项全绿）；本机真跑 A/B：`saved(baked) 334617B annots=6` 的落盘图里六条标注
  都在、桌面方向正立，`MOON_SHOT_NO_BAKE=1` 走回落则是干净原图；取色一致性用
  "放大镜标签 `#282C30` == 烧入整屏图同点 (1200,60) 颜色"对上，而镜像行
  (1200,2593) 是 `#1D1E20`（不同 → 没有读镜像行）。
  **负控制（改语义，实测）**：①`map_xy` 的 ox/oy 互换 → 非原点那条红（第一版
  判据用 (0,0) 选区，换 0 与 0 等价、照样绿，是补了非原点用例才咬住）；
  ②mac 侧 `respectFlipped` 强行 NO → 3 条红；③mac 导出裁切 y 按左下量 → 红；
  ④cairo 导出 y 按左下量 → selftest 两条红（`期望 0000ff 实际 ff0000`）。
  **边界（没冒充的部分）**：Windows / Linux 的**真机**没跑过——那两份实现只有
  mingw `-fsyntax-only`、mock-gtk 语法与（Linux）真 cairo 编译；像素判据本身是
  跨平台的（`moon test` 三个 job 都会跑），Windows 真值要等 CI/真机。

## 阶段 2.5：人工体验的四条反馈（`T432`）

- [x] **存图要含顶部菜单栏与底部 Dock**
  根因是抓屏用 `native_screen_work_area`（去掉菜单栏/Dock 的可用区）。新增
  `moonui_native_screen_bounds`（整块屏）与 `moonui_native_screen_work_area_origin`
  （可用区在整屏里的偏移）两条 ABI。
  **不能只把窗口改成整屏**：带标题栏的窗口既上不去菜单栏、也伸不进 Dock，
  `set_size(2880)` 实测只给到 2654、内容比图小 → Image 控件等比缩小 + 两侧黑边。
  所以两手抓：**覆盖窗仍按工作区尺寸**（内容与屏幕 1:1 对齐），**整屏那张图只用于
  "没选框时原样落盘"**；有选框时从窗口那张图裁（重叠区像素相同）。
  窗口内容坐标比屏幕坐标低 `off_y`（本机 50px），选区换算、回落重抓都要加它——
  漏了会整块上移一个菜单栏。
  **已知边界（`T435` 已解）**：当时覆盖窗盖不住菜单栏与 Dock 那两条（保持原样、
  不变暗）。`T435` 落了 window frameless ABI 之后覆盖窗已是真无边框整屏窗，两条都
  盖住了——见阶段 2.6。
  **证据**：真跑 `view=5120x2654 content=5120x2654 off=0,50`（内容与图等大，不缩放）；
  整屏落盘 5120×2880，顶部裁条能看到系统菜单栏、底部能看到 Dock；选区蓝边在屏幕
  y=846，= 内容 796 + off 50，两者对齐。
- [x] **小键盘 Enter 也能保存**
  mac 的小键盘回车是另一颗键码（0x4C），`charactersIgnoringModifiers` 给的是 `\r`
  不可打印，词表里没有它 → 整颗键被丢掉。加 `MOONUI_VK_KP_ENTER → "Enter"`。
  Linux 同理：GDK 的名字是 `KP_Enter`（keyval 0xFF8D），在生成器的归一化里并进
  `Return` 那一支。Windows 的 `VK_RETURN` 本来就同一个码，不用改（也没真机验）。
  **边界**：mac 之外没有真机读数。
- [x] **文件名带本地时间戳**
  以前固定 `moonui-shot.png`，第二次保存静默覆盖。新增
  `moonui_native_local_datetime`（`YYYY-MM-DD_HH-MM-SS`，本地时区，三端 strftime /
  GDateTime），落盘改成 `MoonShot_2026-11-30_18-25-12.png`（对齐 PixPin 那种形状）。
  取不到本地时间时退回 `epoch-<秒>`：仍然唯一，只是不好读。同秒连拍会撞名——一次
  保存后 900ms 就退出，可接受。
- [x] **改名 snow-shot → moon-shot**
  目录 `examples/moon-shot-native`、窗口标题 `Moon Shot · MoonUI`、环境变量前缀
  `MOON_SHOT_*`、CI 与两份 README 全部跟上。**对上游 `mg-chao/snow-shot` 的引用
  保留原名**（那是参考项目，不是本示例）。
  `TODO.md`（仓库根）里 `T425`~`T431` 的历史条目仍写旧名——那是当时的目录与命令，
  改了会失真。

## 阶段 2.6：真无边框覆盖窗（`T435`）

- [x] **框架 ABI：`moonui_native_window_set_frameless(w, on)` + 读回四位
  `moonui_native_window_frameless(w)`**
  setter 切 `NSWindowStyleMaskBorderless`（mac）/ `WS_POPUP`（Windows）/ 
  `gtk_window_set_decorated(false)`（Linux）；getter 读回四个一位：1 无标题栏、
  2 无阴影、4 客户区铺满整窗、8 能成为 keyWindow——**最后一位是刻意补的**：
  无边框窗默认接不住键盘，不补这位，Enter 保存 / Esc 退出 / 文字工具输入法会
  全哑，而且判据以外的路径全看不出来。mac 侧 `canBecomeKeyWindow` 按
  `accepts_key` 放行（复用 `T116` 的那块）。
  **证据**：`T435` 真窗判据（见下）+ 三条负控制全红：setter 空操作 →
  `2598 != 2880`；`accepts_key` 反写 → `7 != 15`；Core 换回旧换算 →
  `0 != -50`。
- [x] **根因修复：`NativeBackend::set_window_position` 把负数夹成 0**
  `T432` 那次"把窗顶推到屏幕顶"失败的真根因不在 AppKit（AppKit 对无边框窗
  不夹），在 Core：`Scale::to_physical_point` 是命中判定的口径、把负坐标夹成 0，
  而 `set_window_position` 借用了它 → `set_position(0, -off_y)` 静默变
  `(0, 0)`，窗口上边永远差一条菜单栏。只测 C 层这条 bug 照样绿（C 收 -50 就
  落 -50），所以 `T435` 判据里专设第④段走一遍 **Core**。修法：换算不再借
  命中判定那条，负数原样落。
  **证据**：负控制三红（`0 != -50`）→ 还原修法绿（`y=-50`）；真跑
  `MOON_SHOT_DEBUG_POS` 读回 `abi=(0,-50)`。
- [x] **覆盖窗改真无边框整屏**
  窗口尺寸直接用 `screen_bounds`（不再是工作区）、位置 `(0, -off_y)`、
  `set_frameless(true)`；`png`（显示用）与 `png_full`（落盘用）从此是同一批
  像素，`off_x/off_y` 恒 `(0,0)`（字段留着：取色、回落重抓的换算点不止一处）。
  摆位仍放 `show()` **之后**——order-front 那一刻有边框窗会被夹回可见区，
  无边框窗同样晚摆更稳。
  **证据**：真跑整屏截图逐条带量化（亮像素 >120 占比）：菜单栏带（y 0..50）
  从基线 28.7% 掉到 5.7%（被暗化层压住）、Dock 带（y 2704..2880）从 25.8% 掉到
  0.7%；冒烟读数 `content=5120x2880`（不再是 2598）。
- [x] **真窗判据 `T435`（mac `native_test.mbt`，101 → 102 条）**
  四段：① 有边框时整屏请求真的被夹（宽给到、高给不到，`bits=8`——顺带证明
  getter 不是写死的 15）；② 无边框后同一请求原样落（内容 == 整屏、位置 ==
  `(0, -off_y)`）；③ 读回四位 == 15；④ 同一条"整屏摆位"走一遍 Core，负 y
  原样落。断言都在 `b.terminate()` 之后（`T425` 的纪律：不留整屏大窗挡后面
  的真窗测试）。
  **证据**：`moon test backends/native-macos` 全绿；`scripts/abi-coverage.js
  --update` 后三端 real 计数 272（mac）/ 266（win）/ 67+171（linux real+impl）。

- [x] **覆盖窗不可拖动档（`T437`）**
  **现象**：用户从屏幕左上角按住左键往中心一拖，满屏覆盖窗整只被拖走拖小、
  露出后面内容。**根因不在我们**（探针实测：窗口无任何拖动抓手、进程内合成
  事件拖不动它），在本机的两个系统级开关叠加：①`defaults read -g
  NSWindowShouldDragOnGesture` = **1**——隐藏手势「⌃⌘+窗口任意处拖动 = 抓起
  整窗」，不需要标题栏，**对无边框窗同样生效**；②macOS 15+ 的「拖窗口到边缘/
  菜单栏平铺」（本机 15.6），拖动途中被系统改大小。两个都是 WindowServer 层
  的，AppKit 侧的 `windowShouldResize` 等钩子拦不住。
  **修法（AppKit 官方契约）**：`isMovable = NO`——文档原文「其相对屏幕位置会
  **始终保留**」，且程序化 `set_position` 不受影响（覆盖窗启动摆 `(0,-off_y)`
  的路径不死）；顺带置 `fullScreenDisallowsTiling`（平铺退出位）。新 ABI
  `moonui_native_window_set_movable` + 读回 `moonui_native_window_movable`：
  mac 真实现；Win32 的 WS_POPUP（无 CAPTION/THICKFRAME）系统本就无从下手，
  记账回读；GTK/Wayland 移动归合成器、客户端无入口，恒 0（同口径，真手势
  只能真机验）。不收进 `set_frameless`：贴图窗（阶段 3）也要无边框但得可拖。
  **判据**：mac 真窗 `T437` 三段（默认读 1 / 上档读 0、恢复回 1 / 上档期间
  程序化摆位照常落地）；负控制（setter 改无条件空操作）实测红 `1 != 0`。
  **坑（铁律 #2 变体）**：改 C 之后 `moon test` 不重链——moon 不跟踪 C 改动，
  复用缓存的测试二进制，负控制连绿三轮；`_build/prebuild/*.o|.a` 与
  `_build/native/debug/test/<包>` **两样都清**才见到真红。
  **证据边界**：「⌃⌘ 拖动真的拖不动」只能在装了手势的人机验（合成事件进不了
  WindowServer）；判据钉的是档位状态与程序化路径不被误伤。
  修完请再按原手势拖一次：窗口应该纹丝不动（若还动，下一层是 frame 复位）。
  **根因修正（2026-11-30 当日，⌃⌘ 论作废）**：movable 档生效后用户仍能把覆盖窗
  从左上角拖小（角缩放、右下角锚定）。`MOONUI_WIN_LOG` 窃听器 + 运行时探针 +
  `setStyleMask:` 覆盖里打调用栈三层取证，实锤：抓屏（ScreenCaptureKit→
  ReplayKit）的 `-[RPScreenRecorder setWindowRotationLocked:]_block_invoke` 从
  dispatch 队列对 keyWindow 调 `setStyleMask |= Resizable`，"无边框 + Resizable"
  的边缘缩放热区活了；独立探针（无抓屏会话）永远复现不了。框架侧两层收口：
  `frameless_on` 档上剥 Resizable（setStyleMask 覆盖）+ `windowShouldResize`
  档上否决（判据缝 `moonui_native_window_should_resize`，判据「T437 续」四段 +
  负控制红后还原）；顺带修 `set_level` 整只替换 `collectionBehavior` 抹掉
  平铺退出位的顺序 bug（改合并）。

## 阶段 3：输出与贴图

- [x] **保存 PNG（第一期口径；`T430` 起走烧入）**
  现在默认是"画布重放标注 → 裁剪 → 导出 PNG"（见阶段 2 最后一条）；老口径
  "藏窗 180ms 后重抓"退成回落路径（`MOON_SHOT_NO_BAKE=1` 可强制走它做 A/B）。
  两者都落 `~/Desktop/moonui-shot.png`，900ms 后退出。
  **证据边界**：本机真跑过两条路（`saved(baked)` / `saved(raw)` 两行读数），但
  **文件名固定、不覆盖确认**。
- [ ] **文件名带时间戳 + 保存目录可选**
- [ ] **复制图片到剪贴板**
  需要新 ABI `moonui_native_clipboard_set_image(png, len)`：mac `NSPasteboardTypePNG`、
  Windows `CF_DIB`（PNG→DIB）、Linux GTK4 `gtk_clipboard_set_texture`。
- [ ] **贴图置顶（pin）**
  独立无边框置顶窗显示截图；拖动、缩放、关闭；多张贴图管理。层级已有
  `window_set_level`；"无边框 + 无阴影"的窗口形态 `T435` 已落
  （`window_set_frameless` + 读回四位），缺的只剩贴图窗本身的交互。
- [ ] **拖拽输出**
  把结果图拖到其他应用（`on_file_drop` 是入向；出向要新 ABI）。

## 阶段 4：进阶（上游有、本轮不做）

- [ ] **滚动长截图**
  连续抓屏 + 重叠区匹配拼接（上游用 ORB / 相位相关）。纯 MoonBit 可行性待评估。
- [ ] **离线 OCR**
  上游走 PaddleOCR / ONNX。MoonUI 无推理运行时；至少要接外部 worker 或先不做。
- [ ] **录屏 / GIF / APNG / WebP**
  需要帧捕获 + 编码器；与「抓单帧」是两套东西。
- [ ] **全局热键唤起截图**
  已有 `PlatformServices::set_global_hotkeys`（Wayland 走 GlobalShortcuts portal）。
- [ ] **托盘常驻**
  Linux 托盘是 stub/absent（`tray_probe` 等），要单独立项。
- [ ] **设置面板**
  快捷键、保存目录、默认标注样式、主题。

## 阶段 5：工程与文档

- [x] **`examples/README.md` 入口表加一行**
- [x] **`README.md` 真窗运行清单加一行**
- [x] **CI 三个 backend-link job 增加本 example 的 `moon build --target native`**
  （mac / Windows / Linux 三支都加了"只连不跑"的闸：这 example 一启动就抓整屏、
  要把桌面盖住，CI 上既没授权也没人关窗。）
- [x] **`scripts/test-local.sh` 加入本 example 的构建闸**（mac 与 Windows 两分支）
- [x] **`TODO.md` 主清单登记任务号**（`T425` 框架侧 / `T426` 本期 example）
- [x] **几何判据进三处门禁**：`moon test --target native examples/moon-shot-native`
  进 CI 三个 backend-link job 与 `scripts/test-local.sh`（mac / Windows 两分支）。
  这条是**真跑**的（纯计算、不建窗、不要授权），与旁边"只连不跑"的 build 闸不是一回事。
- [x] **可脚本化取证通道**：`MOON_SHOT_DEMO_REGION=1`（启动摆一个居中选区）、
  `MOON_SHOT_AUTOSAVE_MS=<ms>`（到点走完整保存链路）、`MOON_SHOT_SMOKE_MS`（打印
  抓屏读数后退出）、`MOON_SHOT_DUMP=<path>`（导出启动时抓到的整屏 PNG）。
  加 `AUTOSAVE` 的直接原因：mac 上注入按键要辅助功能授权（本机没有，实测
  `osascript ... key code 36` 直接 -10004 权限违例），"按 Enter 存图"没法用模拟
  键盘验，而那条路径里藏着"没选区 = 整屏"与"藏窗之后重抓"两个易错点。
- [ ] **判据下沉到 Windows / Linux 真机**：把 `T425` 整段复制到
  `backends/native-windows` 与 `native-linux` 的测试包，各自真机跑通并留读数。

---

## 已知边界（写给自己，别当成待办）

- Linux 只做 Wayland；X11 下抓屏返回空 bytes 是**裁决**，不是缺陷。
- 上游没有 Linux 版；Linux 的选区 UI、portal 授权体验只能自证，不能对齐上游。
- mac 抓屏要「屏幕录制」授权；无授权时 SCK 报错，example 会提示去系统设置开。
  **`T425` 判据在无授权机器上打印 `SKIP` 后收尾**（CI 的 mac runner 就属于这种），
  所以它不能拿"返回空 bytes"当负控制。
- `T425` 为了让窗不被挡，把窗置到**屏保级**。这个副作用很实：留着的置顶窗会盖住同进程
  后面那些真窗口测试的输入区（实测把 `T129` 的 ⌘A/⌘C/⌘V、`T102` 的键盘收键、`T354`
  的 HUD 层级全带红过）。所以判据的结论一律在 `b.terminate()` **之后**才断言。
- 本机 `moon test backends/native-macos` 的 `T129`（编辑菜单 ⌘A/⌘C/⌘V）会**偶发红**：
  已用 `git stash` 到干净 HEAD 复跑证伪——干净 HEAD 同样红，是**既有**环境 flake
  （系统剪贴板/前台应用被别人抢），与本 example 无关。
- Windows 多屏原点可能为负；`BitBlt` 源坐标照传，UI 侧换算要用虚拟桌面原点。
- **画布有两条贴图 ABI，方向不同**：`canvas_draw_image`（历史契约，mac 上下颠倒、
  Windows/Linux 正立）与 `canvas_draw_image_upright`（`T430`，三端统一正立）。
  把图当像素底用的活一律走后者；`canvas_export_png` 的契约是"PNG 第 r 行 = 画布
  第 r 行"，两边配套才能往返。`T410` / `T129` / `T190` 三条判据盯着老那条，别改。
- 本机没有辅助功能授权，**注入不了键盘/鼠标事件**：交互链路（按下→拖动→松手、
  Enter 保存）没法用模拟输入验。所以把"保存目标"抽成纯函数下判据，再用
  `MOON_SHOT_AUTOSAVE_MS` 走同一条保存函数补真机证据。真人拖拽的手感仍只能手验。
