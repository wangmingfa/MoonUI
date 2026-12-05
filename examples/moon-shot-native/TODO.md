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
`T437`（覆盖窗不可拖动档：`window_set_movable`，免役 macOS 系统手势）、
`T438`（窗口截图：`window_capture_at` 按窗口整窗抓）、
`T439`（贴图置顶：`P` 钉一张无边框置顶窗，滚轮缩放 / Esc 双击关 / 级联），
`T440`（多显示器：枚举 + 光标选屏 + 逐屏抓屏 + 坐标口径统一），
`T441`（全局热键唤起重抓：接 `set_global_hotkeys`，无新 ABI），
`T442`（设置面板：逐行 key=value 存档、主题换界面色、保存目录优先序，无新 ABI），
`T443`（托盘常驻：`set_tray_icon`/`set_tray_menu` 接常驻菜单，常驻态保存只藏窗，
无新 ABI）、`T444`（滚动长截图：签名匹配 + 拼接计划 + 真拼接，零新 ABI）、
`T445`（录屏导出：GIF 编码 + APNG 容器，零新 ABI；WebP 另列）、
`T446`（图片分割 / 拼合：纵向切 n 段与首尾相接，复用切片与拼接，零新 ABI）、
`T447`（聚光灯：选区外四块压暗，预览与烧入共用同一份几何，零新 ABI）、
`T448`（测距：主线 + 两端刻度 + 中点读数，几何抽成纯函数，零新 ABI）、
`T449`（括号：长边一侧花括号折线，深度按线宽夹取，零新 ABI）、
`T450`（角度：两条射线 + 圆弧 + 角平分线上的读数，零新 ABI）、
`T451`（气泡：云朵轮廓 + 左下尾巴 + 框内正文，拖框后接文字输入，零新 ABI）、
`T452`（标注选中模型：点选 / 拖动 / 方向键微调 / 删除，零新 ABI）、
`T453`（多选 + 整组拖动 + 四向对齐 + 层级上/下移与置前/置后，零新 ABI）、
`T454`（对齐/分布补完：居中两向 + 等距分布两向，零新 ABI）、
`T455`（框选式多选：空白处拖框圈标注，零新 ABI）、
`T456`（序号清零重排：`0` 键把序号按历史顺序重编 1..n，零新 ABI）、
`T457`（截图历史：保存时追加一份索引，`I` 键开面板，点一条换回底图继续编辑，零新 ABI）、
`T458`（画笔式马赛克：`Tool::MosaicBrush`，只盖笔画扫过的格，零新 ABI）、
`T459`（文字字号档：四档 14/18/24/32pt，样式面板下排改成字号档，零新 ABI）、
`T460`（图片分割/拼合的应用内入口：`⌘S` 开面板、`+`/`-` 调段数、Enter 切完落盘
并顺手拼回一张记进历史，零新 ABI）、
`T461`（贴图窗管理页：`⌘P` 开面板列每张贴图的尺寸与落点，点行提到最前、
点 × 关闭，零新 ABI）、
`T462`（贴图编辑：贴图窗加 94pt 工具栏 + 22pt 状态行，16 个工具 + 撤销/重做/
换色/换粗细/切分/拼合/复制/保存/关闭；「移动」下点已有标注可选中/拖动/删除，
点空白拖窗，零新 ABI）、
`T478`（水印旋转：三端补 `rotate` 原语（1 条新 ABI），设置页第 7 行进水印页，
平铺旋转文字画在底图之上、标注之下，预览与烧入共用同一份布局）、
`T479`（水印颜色：色板 9 档可轮换，面板行尾带色块，设置文件写 `watermark_color`，
零新 ABI）、
`T480`（水印透明度：文字命令加 alpha（1 条新 ABI），6 档 25%~100%，
预览与烧入同一份；设置文件写 `watermark_alpha`）、
`T481`（水印字体：文字命令加 family，4 档默认/无衬线/衬线/等宽，
三端映射到本机可用的族；设置文件写 `watermark_font`，零新 ABI）、
`T482`（水印间距档位：平铺间距从 3 档扩到 6 档 100~480pt，零新 ABI）、
`T483`（水印角度档位：从 4 档扩到 8 档，含 -45°/-30° 与 90°，零新 ABI）。
后续条目取新号（下一条 `T485`；`T466` 不进 Dock/任务栏、`T467` 放大镜跟随延迟、
`T469` 主设置页 + 托盘常驻、`T470` 两窗改造、`T471` 悬停框选自有窗、`T472` 选区
过渡动画、`T473` 过渡卡顿的帧内光栅、`T474` 悬停换框闪、`T475` `T474` 判据过紧
废掉自动框选，已在主清单「真后端：Demo 覆盖」节收账，别复用这九个号）。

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
- [x] **窗口自动框选（`T436`，2026-11-30）**
  主流截图软件的第一印象：悬停（不按键）时按鼠标位置自动高亮/选中鼠标所在的
  外部应用窗口，`Enter` 一步保存。**不需要实时屏幕**——需要的是「窗口矩形列表 +
  鼠标位置」查表命中，静态快照不妨碍它（覆盖窗下面压的就是启动那张图，命中结果
  照样落回这张图的坐标系）。选中后把 `shot.rect` 预填成命中窗口矩形即可：
  保存只认 `save_target` 那个矩形，手柄/标注/烧入全链路不用动。
  分步（每步可独立验收）：
  - [x] **框架 ABI：枚举可见窗口**——返回（矩形 / 标题 / 进程层级 / z 序）数组。
    mac 用 `CGWindowListCopyWindowInfo`（滤掉自己这只覆盖窗、`layer != 0` 的
    桌面元素与空窗）；Windows 用 `EnumWindows` + `GetWindowRect`（`IsWindowVisible`
    且非 cloaked）；Linux Wayland **诚实缺席**（合成器不向客户端暴露全局窗口
    坐标，返回错误码，不许中性桩返回 0 谎报成功——`T398` 的教训；portal 的
    窗口选择器是另一条路，不在这里做）。
  - [x] **MoonBit 封装 + 纯函数命中**：`hit_window(x, y)` = z 序最上层的包含矩形；
    与几何一起进 `geom.mbt`，带判据（嵌套窗口取最上层、恰好压线算命中、
    空列表不命中）。
  - [x] **example 接线**：悬停节流（约 60ms 一次）查命中 → 预填 `shot.rect`；
    已有选区 / 拖拽中 / 按住工具时**不抢**（自动框选只在没有用户手势时生效）；
    预填后仍可用八向手柄微调。
  - [x] **判据 + 负控制 + 真机取证**：负控制改命中语义（如"压线不算"）必须红；
    真机用 `MOON_SHOT_DEMO_HOVER=x,y` 钉住悬停点、`SNAP_DIR` 拍高亮态快照。
  **证据（2026-11-30）**：`moonui_native_window_list` 进 `adapter.h` 与三端
  （mac 真实现 `CGWindowListCopyWindowInfo` 过滤 layer==0 与自身 pid、按 scale 换算
  物理像素；Windows 真实现 `EnumWindows`+`GetWindowRect`，mingw 语法过；Linux
  Wayland 按裁决**诚实缺席**返回空包，不是中性桩）。`abi-symbols.sh` 276/276、
  `abi-coverage.js` 四态计数不变（macos real 276 / windows real 270 / linux stub 21）。
  纯解析与命中 5 条判据在 `geom_wbtest.mbt`（z 序最上层、压线边界、空列表与退化
  矩形、字节包解析、截断返回空），`moon test` 49/49。本机真跑：
  `MOON_SHOT_DEMO_WINDOWS=1` 列出 20 个可见窗（含标题、物理矩形）；
  `MOON_SHOT_DEMO_HOVER=800,500` 命中 `1104,700 3132x1904` 并打印读数；
  `MOON_SHOT_DEMO_BG` + 离屏快照看到窗口选区、8 手柄、外圈暗化；
  `MOON_SHOT_AUTOSAVE_MS=900` 落盘 3132×1904 —— 与命中窗口的物理尺寸逐像素相等。
  **负控制（实测）**：`hit_window` 的 `x < x+w` 改成 `<=` → 「hit_window 边界压线」
  当场红，还原后 49/49。**边界**：Windows 只有 mingw 语法，没有真机枚举读数；
  Wayland 的预期行为是"返回空 → 悬停保持手动框选"，不是"功能坏了"。
  **新增取证开关**：`MOON_SHOT_DEMO_WINDOWS=1` 只打印可见窗口列表就退出（不开窗）；
  `MOON_SHOT_DEMO_BG=<png>` 拿磁盘上一张 PNG 当底图（锁屏/无授权时仍可核对覆盖层
  与烧入落盘）。
  与下面「窗口截图」**共用同一份枚举 ABI**：先立这份，窗口截图在其上做
  "按窗口抓图"。
- [x] **窗口截图**（`T438`，2026-12-01）
  新 ABI `moonui_native_window_capture_at(x, y) -> PNG`：物理像素屏幕坐标，
  抓"该点命中的最上层外部窗口"整窗，**不吃遮挡**。
  枚举过滤与 `window_list` 逐字同源（layer==0 / 非本进程 / 尺寸为正），否则
  "悬停框到的窗"和"这里抓到的窗"会是两只。
  mac：`CGWindowListCopyWindowInfo` 找 `kCGWindowNumber` →
  `SCContentFilter(desktopIndependentWindow:)` → `SCScreenshotManager`；
  Windows：`EnumWindows` 命中 → `PrintWindow(PW_RENDERFULLCONTENT)`，失败退
  `GetWindowDC`+`BitBlt`，编码复用抓屏那条 GDI+ PNG；Linux Wayland 诚实缺席
  （空包，生成器 `ABSENT` 表一条）。
  保存链路接在 `save_now` 最前面（⓪）：`use_window_capture(auto, from_capture,
  annot_count)` 为真才试，平台返回空包就退回 ① 的烧入。三个前提缺一不可，
  理由各是一条真跑会踩的坑（手拖矩形没有对应窗 / 换过底图没有"屏幕上那只窗" /
  标注是屏幕坐标，套进窗口图要平移，这版不做）。
  **判据**：`moon test` **55/55**（新增 `use_window_capture` 一条，钉三个前提）；
  `bash scripts/abi-symbols.sh` **278/278** 三端全有定义；`abi-coverage.js`
  mac real 278 / win real 272 / linux impl 169（`--update` 后绿，linux stub 22
  里新增的是这条的缺席桩，与 `window_list` 同形）；mingw 交叉编译 rc=0；
  `mock-gtk-check.sh` 688 项全绿。**可复现读数**：`MOON_SHOT_DEMO_WINDOWS=1`
  现在会顺手抓头部那只窗并打印
  `WINDOW_CAPTURE at=x,y bytes=N png=WxH`，配 `MOON_SHOT_WINCAP_OUT=<path>` 落盘。
  **边界（诚实）**：①本轮取证全程**锁屏**（`CGSSessionScreenIsLocked=true`），
  独立探针实测：SCK 能列出 432 只窗、按 windowNumber 也找得到 `SCWindow`，但
  `captureImageWithFilter` 的 completion **一直不来**（超时、img=nil、err=nil）
  ——与整屏抓屏同一条系统限制，所以窗口截图在本机这轮**读到 bytes=0**，走的是
  退回烧入那条。解锁后重跑同一条开关即可补上正读数（已把超时从 10s 压到 4s，
  锁屏时两次同步阻塞不再白等 20s）。②Windows 的 `PrintWindow` 只有编译级证据；
  `PW_RENDERFULLCONTENT` 在 Win7 不存在，落到 BitBlt 那条会拍进遮挡物（已知
  边界，代码注释里写明了）。③带标注 + 窗口选区目前**不**抓窗口（见三个前提）。
- [x] **放大镜的几何与取色换算（纯计算部分）**
  光标周围 13×13 逻辑点、每点 10pt 的方块（≈13×），中心格红框标出，下方跟 HEX；
  方块默认落光标右下 20pt、越界翻到左上、翻不过去就夹回视口（`magnifier_rect_origin`）。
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
- [x] **`C` 复制的真机读数**（2026-12-01）
  把取色复制抽成 `copy_color_now()`，加 `MOON_SHOT_DEMO_COPY_COLOR=x,y`
  无人值守入口（启动 300ms 后按该点取色、写文本剪贴板、打印一行再退出）。
  **证据**：`MOON_SHOT_DEMO_BG="/tmp/ms7/Moon Shot.png"
  MOON_SHOT_DEMO_COPY_COLOR=1200,700` 真跑打印
  `copied(color) #1E1E5A at 1200,700`，`pbpaste` 读回 `#1E1E5A`；对照底图
  同点的物理像素 (2400,1400) 恰好也是 `#1E1E5A`——取色→剪贴板这条链两端对上。
  **边界**：只证了"这条分支写出去的值对"，没证"用户按 C 键能到这条分支"
  （按键注入仍要辅助功能授权）。
- [x] **多显示器**（`T440`，2026-12-01）
  `screen_work_area` 只量主屏那条限制拆掉了，但**不做跨屏拼图**：几块屏缩放不同时
  （Retina 2x + 1x）"全局物理像素"这个坐标系不存在，一块窗口也只能有一个 backing
  scale。做法是**光标在哪块屏就盖哪块**，逐像素正确。
  **新 ABI（三端）**：①`moonui_native_display_list`：`[int32 count]` + 每块
  `{x, y, w, h 逻辑点, scale_pm, is_main}`（24 字节），全局逻辑坐标、主屏左上原点、
  y 向下，副屏在左/上时为负；②`moonui_native_mouse_global`：全局逻辑点光标，
  读不到返回 `INT32_MIN` 哨兵（Wayland 诚实缺席）；③
  `moonui_native_screen_capture_display(index, x, y, w, h)`：入参是该屏**自己的**
  物理像素、原点在该屏左上，mac 走 NSScreen → NSScreenNumber → SCK displayID 匹配
  （两份列表顺序不保证一致，按 ID 找），`sourceRect` 除 scale 后即屏内点坐标。
  **坐标口径统一（`T440` 修正 `T435`）**：mac 的 `apply_origin` / `pack_frame` /
  `window_screen_origin` 从"窗口当下所在屏的 visibleFrame"改成**主屏 frame 顶边
  的全局刻度**——旧口径在副屏 origin≠0 时同一组坐标会被搬走一整条菜单栏，且
  `display_list` 与 `set_position` 不是一套；整屏摆位随之从 `(0, -off_y)` 变成
  `(0, 0)`（`T435` 判据重钉，负坐标控制改用 x=-30）。`window_work_area` 的段注
  同步说明，Core `Window::center` 不受影响（读数与摆位同口径）。
  **实施例**：`pick_display`（光标命中优先 → `is_main` → 0，全空退回老路径）、
  `relocate_window_list`（窗口枚举的全局物理 px 按主屏 scale 换算，再搬到所选屏的
  局部物理 px）、`region_display_px`（选区夹进所选屏、出屏返回零）。
  `MOON_SHOT_DISPLAY=<下标>` 显式选屏（脚本入口），`MOON_SHOT_DISPLAY_LIST=1`
  打印枚举 + 光标 + 选中屏后退出。
  **证据**：mac 真跑副屏（1x，pos (2560,0)）：覆盖窗内容 2560×1440、scale 1；
  副屏抓屏与 `screencapture -D 2` 逐像素一致（3685923/3686400 非黑，早前一轮的
  读数；本轮只复跑窗口几何，没重跑像素比对）。主屏 `disp=0` 5120×2880、
  `pos=(0,0)`；副屏 `disp=1` `pos=(2560,0)`，两次 `MOON_SHOT_SMOKE_MS=900`
  的 `SMOKE` 行都在 `backends/native-macos` 104/104 同轮内复现。单测 `geom` 69/69
  （`pick_display` / `display_px_wide|high` / `region_display_px` 含负数与出屏钳位）。
  **边界**：Windows 的 `mouse_global` 走 `GetCursorPos`（虚拟屏绝对坐标，副屏在
  左时为负）本机只做了源码级核对；Linux Wayland 的显示器枚举走 GDK4 monitors，
  本机编不了 GTK4。判据可整段复制，差的是真机环境。
  **跟随光标切屏（2026-12-04 补）**：在 A 屏进入截图层后把鼠标移到 B，覆盖窗
  自动迁到 B 并重抓一帧——33ms 轮询 `native_mouse_global`，用
  `pick_display_inside`（带 24 点接缝死区）求光标所在屏，与当前屏不同就迁。只在没有选区 / 手势 / 录屏 / 面板与文字
  编辑、且底图来自抓屏（`from_capture`）时迁；悬停自动框选出来的选区
  （`auto`）**不挡**切换——鼠标离开 A 后事件就停了，最后一拍悬停到的窗口
  会永远挂成 `has_region`，不例外的话切屏条件被这一条挡死（用户复测"还是
  不行"的根因）；用户手拖的选区仍挡，避免误丢调好的框。`MOON_SHOT_DISPLAY`
  显式选屏时关掉（否则取证窗口一拍就被迁回去）。`lw/lh/pw/ph` 改为可换，
  迁移刷新 `display_index/scale/pw/ph/disp_x/disp_y`、窗口尺寸与位置、底图
  与画布、窗口列表与放大镜；成功/失败都打印 `DISPLAY_SWITCH` 读数。
  **抖动与卡顿（2026-12-04 二次补）**：防抖改靠**光标深度**（`pick_display_inside`，
  接缝两侧各留 24 点死区）而不是停留计时——正常跨屏不白等，接缝抖动又不触发。
  抓屏**先**、挪窗**后**：冻结期间用户还看着旧屏，结束才连图一起跳过去。mac
  这段用不排除窗口的 `native_screen_capture_display`（覆盖窗还在旧屏上，目标
  屏没有它，省一份窗口过滤器）。放大镜画布的整帧解码（实测 5120×2880 约
  170–200ms、2560×1440 约 40–80ms）挪出同步链：切完先把 `shot.img` 置 None、
  等光标停稳 140ms（或已落选区）再解，解码期间不再顶着"拖框"。
  悬停命中节流 60ms → 30ms（命中只是一次数组扫描；窗口列表仍是 250ms 慢节流，
  实测枚举 <10ms）。
  **边界**：一次拖选跨两块屏仍不支持（单屏覆盖的固有取舍：一只窗口只有一个
  backing scale）；迁移用独立 `switching` 防重入，Windows / Linux 走"藏窗 →
  180ms → 抓 → 亮窗"，mac 原地按显示器抓。
  **证据**：`moon check --deny-warn` + `moon test` 224/224；mac 双屏真跑
  （`CGWarpMouseCursorPosition` 在 A/B 之间来回挪）：
  `DISPLAY_SWITCH idx=1 ... cap_ms=183–200 apply_ms=13–33 total_ms=213–402`、
  `idx=0 ... cap_ms=223–234 apply_ms=10–13 total_ms=233–247`——切换总耗时从
  优化前的 315–580ms 降到 200–250ms（首切冷启动有一次 402ms），剩余几乎全是
  系统同步抓屏（SCK，185–235ms），`apply` 已压到 10–33ms。SMOKE 仍读到
  `disp=1 ... pos=(2560,0) loupe=ok`，说明延迟解码后放大镜正常回来。
  `MOON_SHOT_DISPLAY=1` 下同一读数 1.2s 后仍是 `disp=1`，证明显式选屏时跟随已关。
  **会话快照缓存（`T440` 补 ③，2026-12-04）**：对齐 Snow Shot——进截图层
  （`recapture`）时把**所有**屏幕各抓一帧存进 `caps`（下标同 `displays`；
  当前屏 mac 排除覆盖窗，其余屏用普通抓屏），跨屏只换缓存图 + 挪窗，
  **0 次抓屏**。缓存语义就是"会话开始冻结的快照"（`save` 直接烘焙
  `shot.image`，与 Snow Shot 一样不追每屏实时画面；热键重抓刷新全部）。
  启动直接进截图层（探针链）时只有当前屏有缓存，首次跨屏走一次
  `SNAPSHOT_ALL` 把其余屏补齐，之后都命中。
  **证据**（`CGEventPost` 注入鼠标移动，A/B 来回）：首切（缓存未命中）
  `SNAPSHOT_ALL n=2` + `total_ms=417`（`cap_ms=405` 一次性成本）；之后
  `cap_ms=0 apply_ms=11–18 total_ms=11–18`。入口多付约一次副屏抓屏，
  换来跨屏近即时（原每次 200–250ms）。
  **全屏遮罩（`T440` 补 ④，2026-12-04）**：进截图层后**每块屏**都压一层
  遮罩，不再只有光标那块变暗。做法是一屏一只无边框透明窗，铺
  `0x0B0D12 alpha=110`（与"还没框选"的整屏压暗同档），层级 1（浮动）压在
  覆盖窗（层级 2）下面——切屏不挪、不显隐遮罩，覆盖窗落到哪块，哪块就被
  不透明底图盖住。`snapshot_all` 抓屏前先藏遮罩、抓完恢复，避免把自家遮罩
  拍进缓存图（否则切过去是"暗上加暗"）；录制时整组藏起来（否则录进画面是
  暗的）；保存回落重抓前也藏。遮罩只在 mac 铺：Windows 的窗口枚举没有按层级
  过滤，铺满整屏的遮罩会被悬停框选误当成目标窗；Linux 的 KWin 枚举已在
  `T492` 补上层级过滤，但遮罩本身仍未在 Linux 铺。
  **证据**：`MOON_SHOT_START=main` + 注入点「开始截图」→ `MODE capture`、
  `SNAPSHOT_ALL n=2 active=0`、`MASKS on=true n=2`，随后
  `DISPLAY_SWITCH idx=1 ... cap_ms=0 total_ms=8`。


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
  （当时没有"清零重排"入口，已由 `T456` 补上。）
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
- [x] **标注选中模型：点选 / 拖动 / 方向键微调 / 删除**（`T452`，2026-12-01）
  选择工具下，点中一条已提交的标注即选中（`Shot::sel`）：拖动整体平移、方向键
  1pt（Shift 10pt）微调、Delete/Backspace 删除、Esc 取消选中；选中时画蓝色外框
  + 四角小块。**优先级**：选区手柄/内部先吃掉点击（拖边框时不会误选内部标注），
  手柄都没中才做标注命中，再没中则取消选中并开始新框选。
  命中分两档（`Annot::hit_test`）：线状（直线/箭头/测距/角度/画笔/高亮/括号）按
  **点到折线距离**判，因为它们包围盒大而笔画只占一条；面状按包围盒加容差。
  从后往前找第一条命中（后画的压在上面）。
  历史加了 `remove_at`（按下标删、前移后续条目、清空重做栈）与 `replace_at`
  （原地替换、不碰重做栈，删条数不变）。
  **判据**：`annot_wbtest.mbt` 四条（按下标删除后旧下标指向下一条、越界安全、
  替换不动条数、删除清空重做栈；面状命中按包围盒、斜线点 (90,10) 不中而
  (50,51) 中、线宽进容差、延长线外侧判出；平移同时改包围盒与 `pts`、零位移恒等、
  矩形平移尺寸不变）。
  `moon test --target native examples/moon-shot-native` 123/123。
  真跑：`MOON_SHOT_DEMO_ANNOT=1 MOON_SHOT_DEMO_SELECT=1` 离屏快照 5120×2880，
  与无选中基线逐像素比对，新增蓝色像素 3872 个、bbox (1649,992)-(2241,1334)
  （593×343），即第 2 条（矩形 0.06..0.34 × 0.12..0.40）外扩 3pt 的选中框。
  **边界**：①撤销/重做不会把"移动"退回去（`replace_at` 不进撤销栈），撤销时
  只放开选中；②拖拽/微调没有终点夹取，可以把标注推出画布；③不做事后调颜色
  线宽；④气泡正文不能在选中后改。（③ 的多选/层级缺口已由 `T453` 补上。）
- [x] **标注多选 / 整组拖动 / 对齐 / 层级**（`T453`，2026-12-01）
  把 `T452` 的 `sel : Int32?` 换成 `sel : Array[Int32]`（末尾即**主选中项**），
  `sel_start : Annot?` 换成与 `sel` 一一对应的 `sel_bases : Array[Annot]`。
  交互：Shift/⌘/Ctrl + 点击 = 加选/减选（再点已选中的那条 = 减掉）；不按修饰键
  点已选中的一条 = 保留整批并把它升为主选中项（按着组里一条拖就是整组走）。
  整组拖动把**同一个增量**（当前指针 − 按下时指针）施加到每条上，组内相对位置
  守恒；方向键/Shift+方向键 1pt/10pt 整批微调；Delete/Backspace 整批删除（**从大
  到小**删，否则先删小下标会把它后面的旧下标全推偏）。
  对齐（`align_annots`，纯函数）：`[`/`]` 左齐/右齐，Shift 时 `{`/`}` 上齐/下齐，
  一律对齐到**选中的公共包围盒**边；`-`/`=` 是水平/垂直居中（对齐到公共框中线）。
  分布（`distribute_annots`，纯函数）：Shift 的 `_`/`+` 垂直/水平等距分布，两端
  不动、中间按**中心点**等差落点（按中心而不是按边距：截图标注大小不一，按间隙
  匀分会让大块挤掉小块）；少于三条时只给状态行提示，不动历史。
  层级（`History::raise_at`/`lower_at`/`raise_to_front`/`send_to_back`）：
  PageUp/PageDown 换一层，Shift 时一次置前/置后；只作用于主选中项，下标交换后
  选中集合同步改指，连按不丢。到头返回 `None`，状态行区分"已在最上层"。
  选中框：每条描一圈蓝框，只有主选中项带四角小块。
  **判据**：`annot_wbtest.mbt` 六条（上/下移一格与到头、越界安全；置前/置后保持
  其余次序；`index_of_i32` 命中/未命中/空数组；对齐六向到公共包围盒边或中线且
  尺寸不变，少于两条/轴越界原样返回；分布两端不动、中间按中心等差且按原下标
  回写，三条以下/轴越界原样返回），`moon test --target native
  examples/moon-shot-native` 128/128。
  真跑：`MOON_SHOT_DEMO_SELECT=0 / 0,1 / 0,1,2` 三张 5120×2880 离屏快照，
  相对上一张的**新增蓝色选中像素**依次 3864 / 3712 个，bbox 分别
  (1649,992)-(2241,1334)（593×343）与 (2345,992)-(2897,1334)（553×343），
  对应第 2、3 条标注外扩 3pt——说明加选是"多一圈框"而不是替换。
  **边界**：①`-`/`=` 与 `_`/`+` 只在多选时生效，单选时这几颗键回落为无操作
  （不与任何工具快捷键冲突）；②多选下的层级只动主选中项，不做"整组置前并保序"；
  ③对齐/分布/层级同样不进撤销栈（与 `T452` 的移动一致）；④多选没有框选（拖出
  一片选中范围内的全部），只有点选 + 修饰键累加。（④ 已由 `T455` 补上。）
- [x] **框选式多选**（`T455`，2026-12-01）
  `T453` 的边界④（只有点选 + 修饰键累加）现在补上：已有选区和标注时，在空白处
  按下拖动会起一个**框选**（`Drag::Marquee`），松手把圈住的标注一次算进选中；
  Shift 按下时并进已有选中，不按则替换。预览框拖动中实时画（半透填充 + 细边）。
  判据用"包围盒**完全落在框内**"（`annots_in_rect`，纯函数），不是相交——相交式
  拖一个小框会把半屏的线都选上；空框（宽或高为 0）返回空，拖一下没动不清屏。
  没有选区或一条标注都没有时保持老语义（拖出新选区）——重画选区会让基于选区
  坐标画的标注全落到框外。
  **判据**：`annot_wbtest.mbt` 一条（完全包含才入列、压线不算、返回原下标与历史
  同序、空框为空、反向拖由 `Rect::new` 归一后结果一致），`moon test --target
  native examples/moon-shot-native` 129/129。
  真跑：`MOON_SHOT_DEMO_ANNOT=1` 与再加 `MOON_SHOT_DEMO_MARQUEE=819.2,495.36,
  1454.08,668.16` 两张 5120×2880 离屏快照逐像素比对：基线图 0 个选中蓝像素，
  框选图 13867 个，bbox (1637,990)-(2908,1337)；其中矩形标注框 6088 个像素
  bbox (1645,990)-(2246,1337)、椭圆标注框 5987 个 bbox (2340,990)-(2905,1337)，
  与两条标注包围盒外扩 3pt 的预期位置吻合；框顶边逐点取样 64/64 命中蓝色。
  **边界**：①框选只判包围盒（画笔/直线这类线状标注用它们的包围盒，不看笔画
  实际走哪）；②框选不进撤销栈；③`MOON_SHOT_DEMO_MARQUEE` 只摆预览框与选中集合，
  **验不了按下/拖动/松手那条鼠标链路**——本机没有辅助功能授权注入不了鼠标，
  该链路由 `annots_in_rect` 判据 + `Marquee` 分支代码审阅覆盖。
- [x] **图片分割 / 拼合的应用内入口**（`T460`，2026-12-01）
  `T446` 把切分与拼接算法做通了，但入口只有环境变量（`MOON_SHOT_SPLIT_OUT`），
  用户界面上按不到；上游这两个动作都是菜单项（`imageSplittingRequested` /
  `imageStitchingRequested`）。这一条把入口补进应用内：模态面板 + 段数调节 +
  一次 Enter 同时"切完落盘"和"拼回一张"。
  `image.mbt`：`SplitSession { mut open, mut n, mut parts }`（面板态、段数、上次
  切出的片段）、`split_clamp_n` 夹 2..9、`split_layout(vw,vh)` 出两行格子（绘制与
  命中同一份几何，与设置/历史面板同口径）、`split_hit` 判行、`split_row_text`
  出两行提示文案。`main.mbt`：`Shot.split` 字段；`draw_split_panel` 画模态卡片
  （scrim + `ui.panel_bg` 卡身 + accent 描边，标题「图片分割 / 拼合（Esc 关闭）」
  贴卡片上沿）；`⌘S`/`Ctrl+S` 开合面板（开时先关设置/历史）；鼠标点击第一行循环
  段数（9→2）、Esc 关；面板开着时键位整段归它（`+`/`=`/`-`/`_` 调段数、Enter 落盘、
  Esc 关），不落进工具快捷键；`split_commit` 取与保存同一份源图（有选区就
  `bake_png` 烧入、没有就整屏那张），`split_png` 切 n 段写成
  `<保存目录>/MoonShot_<时间>_split-<i>.png`，再把片段 `join_pngs` 拼回一张
  `_join.png` 并 `record_recent`（切一次顺带验回环，用户也拿到拼好那张）。
  取证开关：`MOON_SHOT_DEMO_SPLIT=<n>`（开面板定段数）、
  `MOON_SHOT_DEMO_SPLIT_COMMIT=1`（起手直接走一次落盘，与按 Enter 同一函数）。
  **判据**：`image_wbtest.mbt`「分割面板：段数夹在 2..9、格子能命中、提示分两行」，
  **139/139**。
  真跑：`MOON_SHOT_DEMO_SPLIT=3` 离屏快照（2560×1440）裁中心，卡片两行文字与标题
  清晰可读、第一行显示「切分 3 段（点击 + / - 调整）· Enter 按此段数切分」；
  `MOON_SHOT_DEMO_BG=<2560×1440 png> MOON_SHOT_DEMO_REGION=1
  MOON_SHOT_DEMO_SPLIT=4 MOON_SHOT_DEMO_SPLIT_COMMIT=1` 真跑落盘：读数为
  `SPLIT n=4 parts=4 src=1024x576`，磁盘上 4 张各 1024×144（源高 576 四等分）、
  `_join.png` 1024×576（与源同高），且 `RECENT add` 记了一条。
  **边界**：①只做纵向切（上游另有横向）；②面板没有"拼合已有文件"独立入口——
  拼合是切分的附带产物（同一批片段首尾相接通），要拼别处的图仍走
  `MOON_SHOT_SPLIT_OUT`；③底图不是 PNG 或选区落在图外时，`bake_png` 返回空，
  状态栏报「没有可切的图」并打印 `SPLIT_NO_SRC`（真跑撞到过：拿 200×300 的图配
  2560×1440 的演示选区就是这条）。
- [x] **文字字号档**（`T459`，2026-12-01）
  上游文字工具带"排版设置"，其中最影响观感的一档是**字号**；`T434` 落文字时
  字号写死 18pt（`TEXT_FONT`），用户没法让一行批注当标题。这里补字号档；其余
  排版项（对齐/换行/字重）仍缺，见 `PARITY.md` 的口径。
  `annot.mbt`：`text_fonts()` = `[14, 18, 24, 32]`、`text_font_default()` = 1
  （18pt，与 `TEXT_FONT` 同值）；`TextEdit` 多一个 `size` 字段（会话开始那一刻
  定死——编辑中再改字号会让已打的那截和后头的字两个大小），`TextEdit::new` 收
  四参，`to_annot` 把 `size` 写进 `Annot.width`（绘制与烧入本来就读
  `Annot.width`，两链不用改）。`style_layout` 下排格子数取线宽表与字号表里
  **长**的那个——文字工具下同一排画字号档，第 4 格 32pt 不能没有格子。
  `main.mbt`：`Shot.style_font` 与 `style_width` 分开存（切走再切回，线宽档不被
  字号覆盖）；`styled_font(st)` 夹下标后查表；`styled_width` 的 `Tool::Text`
  分支改读它；样式面板 `Tool::Text` 时下排画四档 "A"（按比例 0.62、上限 19px，
  **不**都夹成同一上限——24 与 32 若一样大就分不出档），高亮选中档并写
  `style_font`；`text_start` 用当前档算 IME 代理的 `font_px`/`line_px`；
  `draw_text_edit` 用 `e.size`。取证开关 `MOON_SHOT_DEMO_FONT=<0..3>`。
  **判据**：`annot_wbtest.mbt` 三条（字号表四档严格递增且默认档 = `TEXT_FONT`、
  会话把 32pt 带进 `Annot.width` 且包围盒高度按它估、下排格位覆盖字号表长度），
  **138/138**。
  真跑：`MOON_SHOT_DEMO_TOOL=t MOON_SHOT_DEMO_FONT=3` 5120×2880 离屏快照裁样式
  面板：下排四格从左到右 "A" 由小到大（14/18/24/32 等比示意），选中框落在
  **最右一格**（下标 3），颜色排与工具条高亮不受影响。
  **边界**：①本条只补字号；对齐/换行/字重/斜体见 `T463`（已补齐）；②字号档不写进设置文件（`T442` 的存/读仍只管
  颜色/线宽/主题/保存目录），重启回默认 18pt；③编辑中不能再改字号，要改就
  Esc 重开一段。
- [x] **画笔式马赛克**（`T458`，2026-12-01）
  上游 `brushFilter` 的收口：拿笔在敏感内容上涂，只盖**笔画扫过**的格，而不像
  `T433` 的矩形马赛克那样盖满一个框。`Tool::MosaicBrush`（工具条第 9 格，标签
  「涂抹」，热键 `k`），与矩形马赛克共用块算法与块色来源，差别只在"哪些格"。
  `mosaic_brush_cells(pts, radius, block, iw, ih)`（纯函数）：按全局网格切格，
  每个采样点把半径方框内的格标上，最后**按行序**输出（输出顺序即重放顺序，两条
  渲染链吃同一份数组，不用再排序）；越界采样夹回图内，空笔画/非法块长返回空表。
  `mosaic_cell_rgb(src, x, y, w, h)`：一个格一次 `canvas_read_region`（block 取
  格长边），拿块平均色。`map_points_frac` 保住双精度坐标（`map_points` 是整型，
  会把亚像素采样点吃掉）。预览与烧入两条臂同名同参，烧入仍从**只有底图**的画布
  取色。
  **判据**：`annot_wbtest.mbt` 一条（水平笔画只盖行 4..5、列 0..9，格对齐 10px
  全局网格，重复采样格数不变，越界采样不产出图外格，空/非法输入返回空）、
  `bake_wbtest.mbt` 一条（竖条纹底图：只有第 0 列块被盖，块内平均 0x6A6A6A；
  右半边原样），**135/135**。
  真跑：`MOON_SHOT_DEMO_ANNOT=1` + 纹理底图落盘 15 条标注，读出涂抹带的行：
  y=550 一行 20 个连续 24px 同色块、列起点 72/96/120…（块对齐全局网格），
  x=307 竖向连续 24 行同色（块高 24）——块状像素化肉眼可见；再对同一底图**不带
  标注**存一张，同一行 0 个 ≥12px 的平直列（底图本身是连续渐变，不存在自然
  生长出来的块），差异是涂抹带独有。
  **边界**：①没有"橡皮擦"——预览层的底图是原生 Image 控件，不在 `DrawList` 里，
  涂掉的格回不去；要做非破坏性橡皮擦得让后端把底图也画进 `DrawList`（新 ABI）。
  ②块边长固定 12pt×scale；`Annot.width` 在这里是笔刷半径（默认 14pt），不读
  样式面板的线宽档。③一格是覆盖笔刷方框，不是圆形笔尖：笔画端点会是方的。
- [x] **截图历史**（`T457`，2026-12-01）
  上游 `screenshotHistory*` 一族里最实的一块是"历史列表 + 历史再编辑"。这里不建
  数据库、不扫目录：历史就是**一份索引文件**，每存一张追加一行（上限 50），每行
  `stamp<TAB>w<TAB>h<TAB>绝对路径`。理由是只用现成的 `Fs::read_text` /
  `write_text_atomic`，零新 ABI，也不依赖目录行走（`Fs::walk` 在 example 里没注入，
  恒返回空）；索引坏掉最多丢历史，丢不了图。
  `recent.mbt`（纯策略）：`RecentEntry`、`RECENT_CAP`、`to_line` / `recent_parse`
  （坏行跳过而不是整份作废；路径里理论上还能有制表符时从第 4 段起拼回）/
  `recent_to_text`、`recent_add`（最新在最前、同路径去重、超上限从尾部裁）、
  `recent_layout`（居中卡，每行 40pt，最多 8 行，条数少时收缩）、`recent_hit`
  （画与判共用一份坐标）、`recent_row_label`（`#n stamp WxH 文件名`，只留文件名、
  过长截断带 `…`）。
  `main.mbt`：保存成功后 `record_recent` 记一条（烧入 / 窗口抓取 / 原始回退三条
  分支都调，同一张图重存不产生两条）；`I` 键开关面板（与设置面板互斥，开一个先关
  另一个）；点一行 → `read_bytes` → `load_image` 换回底图继续编辑；Esc / 点面板外
  关闭。
  **判据**：`recent_wbtest.mbt` 三条（往返含空格/中文路径与坏行宽容、插入去重与
  截断、布局/命中/行标签），**133/133**。
  真跑：`MOON_SHOT_AUTOSAVE_MS` 两次保存 → `RECENT add n=1` / `n=2`，索引文件两行、
  最新在前（`17-47-12` 在 `17-47-05` 之上）；`MOON_SHOT_DEMO_RECENT=3` 离屏快照
  2560×1440 核对面板：三行标签 `#1/#2/#3 时间 2560×1440 文件名`、标题与 scrim；
  `MOON_SHOT_DEMO_RECENT_CLICK=0` 打印 `RECENT_CLICK row=0 -> …png`，面板关闭、
  底图换成历史那张（尺寸徽标与选区随之按新图重算）。
  **边界**：①历史只记"本应用保存过的"（不扫目录、不认用户手动拷进来的图）；②上限
  50 条，超了从最老的丢起；③面板只画最近 8 条，更多时卡片脚注写总数；④索引文件
  路径可用 `MOON_SHOT_RECENT` 覆盖，默认 `~/.moon-shot-recent`。
- [x] **序号清零重排**（`T456`，2026-12-01）
  上游序号工具有"归零重排"。`next_number` 的口径是"最大值 + 1、已盖下的不重排"
  （撤销中间一条不该让后面全改号），两条口径互斥，所以重排必须**用户主动**
  触发：裸键 `0`（不占任何工具快捷键）。
  `History::renumber_from_zero`（纯函数）：只扫 `done`、按历史顺序给序号重编
  1,2,3…，其余标注一律不碰；圆心不动（由旧包围盒中心还原），包围盒与 `width`
  按新位数重算（`badge_radius`：一位 12 / 两位 13.5 / 三位 15）——换号不换半径
  会出现"11 顶满圆"或"2 缩在小弹壳里"。不碰 `undone`：那是撤掉的标注，改它
  会让一次重做冒出一个突兀的号。返回重排条数，零序号时状态行说"没有序号可重排"
  而不是静默成功。
  **判据**：`annot_wbtest.mbt` 一条（5/9 两条序号重排后变 1/2、圆心与两轴中心和
  保持、半径按位数、非序号标注的类型/坐标/编号不动、重排后 `next_number` 从
  新最大值继续为 3、零序号返回 0 且不动历史），**130/130**。
  真跑：`MOON_SHOT_DEMO_RENUMBER=0`（把两条序号改成 7 / 9 造出空洞）与
  `=1`（空洞 + 重排）两张 5120×2880 离屏快照逐像素比对——5202 个差异像素
  **全部**落在两处：状态行文字 4775 个、两个序号圆 194+233 个，圆外 0 个；
  7→1 的挖空从 30 个白像素降到 19 个、9→2 从 45 降到 39（数字形状变了，圆的
  外轮廓逐行一致）。两次同参数重跑 diff=0，排除渲染抖动。
  **边界**：①只重排序号，不重排/不改其他标注；②不进撤销栈（与 `T452`/`T453`
  的移动、对齐同一条）；③`0` 键只在设置面板关闭时生效，输入文字时不受影响。
  **顺带**：`MOON_SHOT_DEMO_RENUMBER` 演示钩子只走 `renumber_from_zero` 这条
  纯函数链，`0` 键本身的按键分发仍靠代码审阅覆盖（本机无辅助功能授权）。
- [x] **气泡**（`T451`，2026-12-01）
  `Tool::SpeechBubble`（热键 `W`，工具条第 15 格）：拖出气泡框，松手后自动进入
  文字输入，回车落章。框是**云朵轮廓**（四条边各按 2r 节距布圆心、每个圆心画
  半圈凸弧，角上是 3/4 圈），左下挂一个三角尾巴，正文在框内垂直居中。
  白底 `0xFFFFFF` + 深灰描边 `0x2F3A4A`，正文 `0x1B2431`（不跟样式面板走：
  气泡的语义是"白底黑字"，染成红字反而看不清）。
  几何抽成四个纯函数：`bubble_bump`（鼓包半径 = 0.16×短边，夹 7..16pt）、
  `bubble_outline`（闭合折线；宽或高 < 2r 时返回空——半圆圆心重叠会糊成圆饼）、
  `bubble_tail`（两基点 + 外伸尖角，尺寸随框高夹取）、
  `bubble_text_anchor`（框够高时垂直居中，不够高时贴顶 + pad）。
  **判据**：`annot_wbtest.mbt` 三条（鼓包半径两档夹取、轮廓点全在框外 2r 内、
  尾巴尖在框下方且横向在两基点之间、30pt 小框半径夹到 7、8pt 框返回空轮廓、
  正文锚点居中/贴顶两档；空气泡不成立、框太小不成立；命令形状 = 2 条
  FillPolygon + N 条关合描边 + 1 条正文，颜色逐条钉），`bake_wbtest.mbt` 一条
  （物理像素：框内是大面积白、框外仍是原底图色）。
  `moon test --target native examples/moon-shot-native` 119/119。
  真跑：`MOON_SHOT_DEMO_ANNOT=1` 落盘 14 条标注，1024×576 图里选区右上
  纯白像素 22967 个，bbox (666,13)-(972,106)，与演示坐标 `0.66..0.94 /
  0.04..0.16` 的 306×93 块吻合。
  **边界**：正文单行（无换行排版、框不会随字数长大）；尾巴位置固定左下，
  不能指向上/右；框画完不能再调大小。
- [x] **角度**（`T450`，2026-12-01）
  `Tool::Angle`（热键 `G`，工具条第 14 格）：拖两点，顶点是按下点，画一条拖拽射线
  + 一条**水平向右**的参考射线 + 中间一段圆弧 + 角平分线外侧的读数（`"53.1°"`）。
  默认紫色 `0x8E7CF0`（与测距青、括号琥珀互不混淆），线宽走档位。
  几何抽成三个纯函数：`angle_deg`（`atan2` 取绝对值夹到 0..180，朝左拖报 180 而不是
  `-180`）、`angle_label`（一位小数带 `°`，负值夹 0、超 180 夹 180）、
  `angle_geometry`（参考射线端点 = 顶点 + 射线长度沿 +x；弧半径 `min(28, 0.35×长度)`
  封顶——不封顶时长射线上能到上百 pt 把画面糊掉；弧按每 2° 一段采样，零长度返回空弧）。
  **判据**：`annot_wbtest.mbt` 两条（3-4-5 锐角 53.13°、朝上 90°、朝左 180°、朝左下
  135°、读数四种格式、参考射线恒 +x 且长度随拖动、向左拖参考射线不反向、弧半径不超 28、
  弧末点方向等于射线方向、读数在弧外、零长度空弧、<3pt 不成立；命令形状 = 2 条射线
  + 26 段弧 + 1 条读数共 29 条），`bake_wbtest.mbt` 一条（物理像素：参考射线、拖拽
  射线中点、弧上一点都是紫色，角外像素不变）。
  `moon test --target native examples/moon-shot-native` 115/115。
  真跑：`MOON_SHOT_DEMO_ANNOT=1` 落盘 13 条标注，2048×1152 图里紫色像素 3604 个，
  bbox (1516,712)-(1927,899)：水平跨度 411px（参考射线）、竖直跨度 187px，与
  演示坐标 `0.74..0.92 / 0.62..0.78` 的 26.6° 夹角一致。
  **边界**：参考射线固定水平向右（上游可拖第二条射线决定朝向）；读数始终是 0..180 的
  锐/钝角，不区分"内侧/外侧角"；不能事后调角度。
- [x] **括号**（`T449`，2026-12-01）
  `Tool::Bracket`（热键 `B`，工具条第 13 格）：包围盒高 >= 宽时在左侧画竖花括号
  （开口朝右扣住内容），否则在顶侧画横花括号（开口朝下）。形状是两段 `sin`/`cos`
  对称弧拼成的折线，每半 12 段；伸出深度 `bracket_depth = 线宽×2` 夹在 6..24pt。
  退化（两边都为 0）返回空——画出来只会是叠在同一点的一堆线段。
  **判据**：`annot_wbtest.mbt` 两条（竖/横方向选择、两端贴住包围盒角、中点
  外伸 `depth`、所有点不越过内容边界、零尺寸返回空、深度夹取、<3pt 不成立；
  命令形状 = 24 条线段且第一段起点在包围盒左上角）；
  `moon test --target native examples/moon-shot-native` 112/112。
  真跑：`MOON_SHOT_DEMO_ANNOT=1 MOON_SHOT_DEMO_TOOL=b` 落盘 12 条标注，
  2048×1070 图里琥珀色像素 x=82..612 / y=620..636（横括号），与演示坐标
  `0.04..0.30 / 0.55` 起、深度约 0.03 高一致。
  **边界**：只有单层花括号（上游还有双层/方括号），不能调开口大小；
  也不能像"选中后拉括号"那样事后调整。
- [x] **测距**（`T448`，2026-12-01）
  `Tool::Measure`（热键 `D`，工具条第 12 格）：拖两点量距离，画一条主线 + 两端
  垂直刻度 + 中点读数（`measure_label` → `"123.4 px"`）。默认青色 `0x32ADE6`
  （红黄在深浅底图上都容易混），线宽走档位，读数字号 `MEASURE_FONT=14`。
  几何抽成三个纯函数：`measure_length`（端点距离）、`measure_ticks`（两端各一条
  ±6pt 的法向短横，零长度返回空——除 0 会得到 NaN，画出来是看不见的命令）、
  `measure_label_anchor`（中点沿法向偏 14pt，返回到文本左上角，宽度由调用方按
  自己的字体度量减一半——预览与烧入字体不同，锚点吃中心会两边错位）。
  **判据**：`annot_wbtest.mbt` 两条（3-4-5 距离、读数格式化 0/12/12.34/12.36/
  负数、水平线刻度竖直且两端各 6pt、竖直线刻度水平、零长度无刻度、锚点在中点
  上方；命令形状 = 3 条线 + 1 条文本，<3pt 不成立）；`bake_wbtest.mbt` 一条
  （真画布：主线物理坐标、起点刻度、线外未染）。`moon test --target native
  examples/moon-shot-native` 110/110。
  真跑：`MOON_SHOT_DEMO_ANNOT=1 MOON_SHOT_DEMO_TOOL=d` 落盘 11 条标注，
  1024×576 图里青色像素 x=122..880、y=500..523（读数在线上方），与
  `0.12..0.86 / 0.90` 的演示坐标一致。
  **边界**：只量直线距离（无角度/面积）；读数固定 px，不换算物理单位（截图上
  没有可靠 DPI）；没有"拖动已落下的测距线"——那要选中模型。
- [x] **聚光灯**（`T447`，2026-12-01）
  `Tool::Spotlight`（热键 `S`）：在选区内拖一块"洞"，洞外整张图压暗。
  **没有用"半透明大矩形挖洞"**：`fill_polygon` 没有带洞多边形，画布也没有混合
  模式；等价做法是把"外框减洞"拆成**上/下/左/右四块**（`spotlight_bands`），
  四块互不重叠也不留缝，洞本身一格不碰。压暗浓度是常量
  `spotlight_alpha()=176`（约 69%），不跟样式面板走，线宽排对它置灰。
  预览（`draw_annot`）与烧入（`draw_baked`）用同一份 `spotlight_bands`，只是
  一个吃逻辑点一个吃物理像素——**分叉点只在取整**：烧入四舍五入到物理像素，
  截断会让洞右边/下边各少一格，压暗块与亮洞之间出现 1px 暗线。
  **判据**：`annot_wbtest.mbt` 两条（四块面积守恒 = 整块−洞、逐对求交面积为 0、
  洞内采样点零覆盖、洞外四点各被覆盖一次、洞占满整块时返回空；命令形状 =
  四条半透明黑 `FillRect` 且洞 <3pt 不成立）；`bake_wbtest.mbt` 一条
  （真画布：洞外变暗但不是纯黑、洞内上下两半原样、洞左右边界各差一格可判）。
  `moon test --target native examples/moon-shot-native` 107/107。
  **边界**：只压暗整张截图范围（不做"只压暗选区外一圈"的柔化/羽化）；洞是
  矩形，不支持椭圆/多边形洞；不支持事后再调浓度。
- [x] **裁剪（对已有标注图再裁）**（`T432`，2026-12-01）
  `⌘O` 打开一张 PNG 换底图，之后选区 / 手柄 / 标注 / 保存 / 复制全部沿用原链路
  ——换掉的是 `Shot` 里同一组字段（`image` / `full` / `img` / `iw` / `ih` /
  `scale`），**不存在第二套像素账**。没有单独的"裁剪模式"：对已有标注图再裁
  就是"打开它、框一块、Enter"。
  **换算口径（这次真正的地基）**：`Image` 控件按 `Contain` 等比铺满视口，所以
  换图之后「逻辑点 → 图像素」是 `iw / 视口宽`，不是屏幕倍率。沿用屏幕 `scale`
  会让取色/标注/烧入整块偏出画面（第一次真跑落盘了 2048×1152 整屏而不是裁块）。
  抽成纯函数 `fit_scale`，退化输入退回 1.0。
  **回落的边界**：`from_capture` 标记底图来源。换过底图之后"藏窗重抓屏幕"那条
  回落**不准走**（重抓拿到的是桌面，不是用户打开的图），直接如实报
  `保存失败（这张图没有可重抓的屏幕内容）`。
  **只认 PNG**：宽高按 IHDR 固定偏移读，非 PNG 会在门口被 `is_png` 挡住并保持
  原底图（真跑时一段 24 字节文本曾被读成 `774778414×774778414` 并"成功换图"）。
  **判据**：`moon test --target native examples/moon-shot-native` **54/54**
  （新增 `fit_scale` 与 `is_png` 两条）；
  `MOON_SHOT_DEMO_OPEN=1024×516.png MOON_SHOT_DEMO_REGION=1 MOON_SHOT_AUTOSAVE_MS=1200`
  → `saved(baked) 7017B ... `，落盘 409×230，与源图对应块**全像素逐点相同**
  （94070/94070）；带标注跑 → 12842B / 409×230，与无标注版本有 377 个采样点不同；
  连裁三轮 1024×516 → 409×230 → 163×92 → 65×36，每轮都是 `saved(baked)`；
  `MOON_SHOT_NO_BAKE=1` → `save_failed(no_recapture)`，不落盘、不重抓。
  **边界**：①「打开」走的是原生面板 + `MOON_SHOT_DEMO_OPEN` 预置，本机没有
  辅助功能授权，`⌘O` 的**键盘注入**本身没验（同 `C` 那条）；②只有 PNG，JPEG /
  WebP 要另解码；③换图不保留原标注（`History` 清空），"在已烧标注的图上继续
  加标注"需要另设前提。
- [x] **样式面板**（`T427`，2026-12-01）
  八个颜色（红/橙/黄/绿/蓝/紫/黑/白）+ 四档线宽（2/3/5/8pt），两排紧凑格子
  右对齐贴在工具条上方，选中的那格套白环；只在标注工具下出现（选择工具没有
  可画的形状，摆着反而误导）。文本工具的字号仍是 `TEXT_FONT`，马赛克/序号/
  高亮用各自固定的粗细（面板里那排线宽对它们置灰，不骗人）。
  **判据与负控制**：`annot_wbtest.mbt` 三条（每格命中自己且颜色/线宽分两排、
  面板外不命中 / 窄视口放弃绘制、默认下标 = 红的 3pt），
  `moon test --target native examples/moon-shot-native` **52/52**；
  `MOON_SHOT_DEMO_TOOL=m` 的真窗速照里能看到八格 + 白环 + 四根线宽条。
  **边界**：字号还没开放可调（面板里没有"字号"那排），因为文字工具的量宽与
  烧入都以 `TEXT_FONT` 为口径，开放字号要同时改这两处，单独立项。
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
- [x] **文件名带时间戳 + 保存目录可选**（`T432`，2026-12-01）
  文件名 `MoonShot_YYYY-MM-DD_HH-MM-SS.png`；目录取 `MOON_SHOT_SAVE_DIR`，
  没设就落 `~/Desktop`（无 HOME 时退到系统临时目录）。路径分隔符按平台
  （HOME 缺席而 USERPROFILE 在场 = Windows）。
  **证据**：真跑 `MOON_SHOT_SAVE_DIR=/tmp/ms-save` 落出
  `/tmp/ms-save/MoonShot_2026-12-01_07-57-57.png`。
  **边界**：没有图形化选目录（面板那条单独立项，见阶段 4「设置面板」）。
- [x] **复制图片到剪贴板**（`T432`，2026-12-01）
  新 ABI `moonui_native_clipboard_set_png(png, len)`，码表 0 成功 / -1 拿不到
  剪贴板 / -2 拿住了没写进去（PNG 解不开也这档）/ -3 本平台没接。
  mac `NSPasteboardTypePNG`；Windows 复用已有 WIC 解码 → `GetDIBits` 转 24bpp
  自底向上 `CF_DIB`（剪贴板没有公认的 `CF_PNG`，画图/微信/QQ 只认 DIB）；
  Linux 走 `gdk_texture_new_from_bytes` + `gdk_clipboard_set_texture`。
  键位 **Shift+Enter**：裸 Enter 仍是存盘（存盘是默认动作，不能反过来）。
  保存与复制共用 `bake_target`（同一份像素），两条路各烧一遍迟早一条带标注
  一条不带。
  **证据**：本机真跑（锁屏也成立，路径是离屏烧入）
  `copied(png) 104998B annots=9 region=true`；随后 `osascript -e 'clipboard
  info'` 读到 `«class PNGf», 104998`，把这份 PNGf 抽出来存盘是 2048×1152——
  **与真截图同形**（锁屏 + 磁盘底图那次的图就是这张，字节数与读数一致）。
  门禁：`abi-symbols.sh` 277/277 三端全有定义、`abi-coverage.js` 三列按新
  实现 `--update` 后绿（mac real 277 / win real 271 / linux impl 169）、
  mingw 交叉编译通过、`mock-gtk-check.sh` 688 项全绿、gtk4-sysroot-check 通过、
  `moon test --target native examples/moon-shot-native` 52/52。
  **边界**：mac 以外没有真机读数（Windows 的 WIC/DIB 与 Linux 的 GdkTexture
  只有编译级证据）；`MOON_SHOT_AUTOSAVE_COPY=1` 是给取证用的无人值守入口。
- [x] **贴图置顶（pin）**（`T439`，2026-12-01）
  独立无边框置顶窗显示截图；拖动、缩放、关闭；多张贴图管理。层级用既有的
  `window_set_level(1)`（mac `NSFloating`；参考图不该盖菜单栏，覆盖窗是 2）；
  无边框用 `T435` 的 `set_frameless`，拖动用 `set_drag_band(窗高)`（mac 点开
  `movableByWindowBackground`）。
  **图走原生 `Widget::image`（`Contain`），覆盖层只画边框与提示**：第一版拿
  `DrawList::image` 铺图，真跑快照整张上下颠倒——那条在 mac 上是 y 反的
  （`T410` 契约），已改成与底图同一条路。
  交互：滚轮每格 ±10%（`pin_zoom`，保比例/两轴夹/下限 32）、Esc 与双击关窗、
  连钉按 24pt 级联（`pin_cascade`）。键位 `p`/`P`，**必须排在 `tool_by_key`
  前面**（`p` 是画笔），与上游 snow-shot 同一颗键。
  **判据**：`pin_wbtest.mbt` 5 条纯计算（尺寸/落点/缩放/Contain/级联）+
  1 条形态（覆盖层不画位图），`moon test` 61/61；负控制往覆盖层塞
  `dl.image(...)` 当场红 `1 != 0`。
  **真跑（mac，解锁）**：`MOON_SHOT_DEMO_PIN=2`（配 `MOON_SHOT_SNAP_DIR`）
  打印 `PIN #1/#2 size=2560x1440 at=(0,0) bits=15 movable=1 band=2880`、
  `PIN_TOTAL 2`；`views.txt` 里贴图窗是 `NSImageView + MoonuiCustomView`，
  快照图正立。
  **边界**：①Linux GTK 的 `set_window_drag_band` 是空操作桩——贴图窗在
  Linux 上拖不动（待 Linux 真机补，与 `T437` 的 movable 同一处）；②Windows
  的拖动带只在无标题窗下被认，真机行为待验；③mac 的用户边缘缩放被 `T437`
  否决，缩放只走滚轮（程序化 `set_size`）；④层级 1 的"真的压在普通窗上"
  没有自动化读数，靠人看；⑤`MOON_SHOT_DEMO_PIN` 只证"窗开出来、形态对、
  图正立"，按键 `P` 本身仍要辅助功能授权（与其它键位同一条边界）。
- [x] **贴图窗管理页**（`T461`，2026-12-01）
  `T439` 之后贴图能钉、能拖、能滚轮缩放，但钉了几张以后**没有总览**：不知道
  哪张在哪，也没法把某张提到最前或关掉——只能一张张去点窗。上游有贴图窗
  管理页，这一条补上，**零新 ABI**（窗位置读既有 `native_window_position`，
  置顶用 `window_set_level(1)`）。
  `pin.mbt`：`PIN_ROWS_VISIBLE=8`、`pinmgr_layout(vw,vh,n)` 出每行格子（画与
  命中同一份几何，与设置/历史/分割面板同口径）、`pinmgr_hit` 判行、
  `pinmgr_is_close` 只在行右端 40pt 算「×」、`pinmgr_row_text` 出
  `#序号 · 宽×高 · @ (x, y)`。
  `main.mbt`：`Shot.pinmgr_open` / `pin_rows`；`sync_pin_rows` 逐张读真实窗
  位置；`draw_pinmgr_panel` 画模态卡片（scrim + `ui.panel_bg` + accent 描边，
  标题「贴图窗管理 · 点一行提到最前 · 点 × 关闭（Esc / ⌘P 关闭）」），空态提示
  「还没有贴图（P 钉一张）」，超 8 张提示「还有 N 张未列出（先关掉几张贴图）」；
  `⌘P`/`Ctrl+P` 开合（开时先关设置/历史/分割），点行 → `show()` +
  `set_level(1)` + 重读行、点 × → `forget_pin` + `close()`、点卡片外或 Esc 关。
  取证开关：`MOON_SHOT_DEMO_PINMGR=1`（启动即开面板）。
  **判据**：`pin_wbtest.mbt`「管理页行格与命中同源，关闭列在右端」——行高 40、
  每行中心命中自己、行外不命中、右端 40pt 内才算 ×（行内偏左不算、越界下标
  不算关闭）、20 张也最多列 8 行、行文案带序号/尺寸/落点，**140/140**。
  真跑（mac，解锁）：`MOON_SHOT_DEMO_BG=<1600×1000 png>
  MOON_SHOT_DEMO_REGION=800,450 MOON_SHOT_DEMO_PIN=3 MOON_SHOT_DEMO_PINMGR=1
  MOON_SHOT_SNAP_DIR=…` → `PINMGR open=true rows=3 live=3`，三行读数
  `#1 · 32×68 · @ (1536, 866)` / `#2 · 32×68 · @ (1584, 914)` /
  `#3 · 32×68 · @ (1632, 960)` 与 `PIN #n at=(…)` 逐字一致（面板行读的就是
  窗的实际位置，不是缓存）；离屏快照中心裁切，卡片三行、每行右侧 ×、标题一行
  全清晰可读。
  **边界**：①本机注入不了 `⌘P`，键位与鼠标那条链路靠代码审阅（与其它键位同
  一条边界），`MOON_SHOT_DEMO_PINMGR` 只证"面板画得对、行读数取自真实窗"；
  ②超过 8 张不滚动，超出部分只提示张数；③管理页只管"提到最前"和"关闭"，
  不做贴图编辑（另立 `T462`）；④Linux 上 `set_window_drag_band` 仍是空操作桩
  （本条目边界①），管理页的"提到最前"不受影响。
- [ ] **拖拽输出**
  把结果图拖到其他应用（`on_file_drop` 是入向；出向要新 ABI）。
  **阻塞**：缺出向注入 ABI（`NSDraggingSession` / `DoDragDrop` 两头都要新入口），
  不是补一段 UI 能收的。
- [x] **贴图编辑**（`T462`，2026-12-03）
  贴图窗从"只读一张 PNG"升级成迷你标注会话：图像区 + 72pt 工具栏，16 个工具
  与主窗口同一份（`tool_all()`），外加撤销/重做/换色/换粗细/复制/保存/关闭；
  默认「移动」工具拖窗（`set_drag_band(0)` 关掉系统整窗拖动，免得画一笔把窗
  拖走；按下时先问 `native_window_begin_move`，平台能接管就交给它，否则用
  `native_mouse_global` 差值 + `set_position`）。
  `pin_edit.mbt`：`PinSession`（窗/两个自绘面/画布/历史/工具状态）、
  `pin_bar_layout`+`pin_bar_hit` 同源、`pin_fit`/`pin_view_to_image` 视图↔
  图像逻辑坐标、`pin_view_annot` 缩放标注、马赛克按物理像素单独映射落位、
  `pin_text_*` 把 IME 挂在贴图窗上。标注存在**图像逻辑坐标**，保存/复制走
  `bake_png` 整图烧入；`draw_annot` 加可选 `view_k` 只缩放常量字号（主窗口
  不传，行为不变）。
  **判据**：`pin_edit_wbtest.mbt` 6 条（工具栏同源 / 坐标互逆 / 标注缩放不丢
  方向 / 马赛克落位 / 样式口径 / 档位轮换），`moon test -p
  examples/moon-shot-native` **183/183**（既有 `paint_pin`「覆盖层不画位图」
  仍绿）。
  **Linux 拖动修复（2026-12-04）**：GTK4 没有 `gtk_window_move`、Wayland 也没有
  客户端摆位，`set_position` 在 Linux 只能是空桩。新增 ABI
  `moonui_native_window_begin_move`：三端各一条，Linux 用
  `gdk_toplevel_begin_move`（X11 `_NET_WM_MOVERESIZE` / Wayland
  `xdg_toplevel.move`）把按下的这一击交给合成器接管到松手；mac / Windows 恒返
  0，Core 继续逐帧搬。按下时的设备/按钮/时间戳/坐标在 GTK 的按下信号里先记一笔
  （Core 处理事件时信号早已返回）。判据：`mock-gtk-check.sh` 688 项全绿、
  `abi-symbols.sh` 三端 293 条全有定义、`moon test` 183/183。
  **边界**：①工具栏格子最小 16pt，极窄的贴图（<260pt）文字会挤；②双击仍关窗
  （画图时误双击会关掉，与旧行为一致）；③工具/样式的当前值只在工具栏上显示，
  贴图窗没有主窗口那样的状态行；④mac/Windows 仍走逐帧搬窗（那两侧不需要交互式
  接管），Linux 的合成器拖动在 X11/Wayland 上的手感差异未逐端真机复验。
  **续做（2026-12-04）**：①「移动」工具点已有标注即选中（`pin_annot_at` 从后往前、
  文字按估算宽度 `pin_text_width` 判），拖动整条标注、方向键 1pt（Shift 10pt）微调、
  Delete/Backspace 删除；选中框 `pin_view_box` 与命中同口径。②工具栏涨到 94pt，
  底下 22pt 状态行跟主窗口同一条纪律（有选中/动作结果/默认提示三种文案），窄窗
  格宽收到 12pt 自动换单字标签。③「切分」把烧入后的图按 `s.parts` 段（`+`/`-`
  调，夹 2..9）纵向切开、每段新开一张贴图窗再关原窗；「拼合」把所有贴图烧入后
  用 `join_pngs` 拼成一张。④双击只在「移动」且无选中时关窗，Esc 先取消选择再关窗；
  「关」按钮在有标注时按两次确认（第一次只在状态行提示，画布一动就解除）。
  判据：`pin_edit_wbtest.mbt` 8 条（新增窄窗单字档/状态行不压按钮、文字可点选与
  选框同宽），`moon test` **185/185**。
  **边界**（更新）：①极窄（<260pt）工具栏收到 12pt 单字档，仍会横向压边；
  ②双击改为「移动」+无选中才关，其他工具下双击不再误关；③切分/拼合按纵向切、
  拼合以第一张宽度为准（宽度不一时裁到最窄的，不做等比缩放）；④三端真机手感
  仍只验过 macOS。
- [x] **文字排版：对齐 / 换行 / 字重 / 斜体**（`T463`，2026-12-01 记，2026-12-04 完成）
  `T459` 只补了字号档。`DrawList::text` 只有 `bold` 一个样式参，没有对齐、
  没有自动换行、没有斜体；`Annot::text` 也只存一行正文与一个字号
  （`width` 复用为字号）。补法：`Annot` 加 `mut align`/`mut wrap_w`，
  绘制端按 `measure_text` 逐行排；斜体需要后端新增 `italic` 参（`adapter.h`
  的 `moonui_canvas_draw_text` 一串要跟着加）。
  **阻塞**：斜体一项要动 ABI（三端 C 各加一条），其余三项零新 ABI 可做。
  **多行与自动换行（2026-12-04）**：Shift+Enter 在编辑会话里插 `\n`（气泡框仍
  单行）；`text_lines` 先按 `\n` 硬切、再按 `measure` 实测宽度贪心软折，预览
  （`draw_annot`）、编辑框（`draw_text_edit`）、烧入（`bake.mbt`）共用同一份，
  不会"预览两行、落盘一行"；`Annot::text` 的包围盒按最长行与行数估算，
  贴图的命中/选框也按最长行取宽。判据：`text_lines` 硬切/软折/尾空行/空串、
  多行包围盒、逐行 `Text` 命令、贴图多行选框，`moon test` **189/189**。
  **对齐与字重（2026-12-04）**：`Annot` 加 `align`（0/1/2）与 `bold`，文字工具
  的样式面板多一排「左/中/右/加粗」（整块面板上移一行，不压工具条）；对齐按
  "块宽取最长一行、每行在块内靠"，单行看起来与左对齐相同；预览、编辑框、烧入
  三处共用 `text_align_offset` 与 `a.bold`，不会"预览右对齐、落盘左对齐"。
  `TextEdit` 也带对齐/字重，编辑态与落章同貌。判据：对齐偏移、右对齐两行 x
  真不同且粗体标记进命令、会话落章保留、面板第三排多 4 格与 `kind=2` 命中，
  `moon test` **193/193**。斜体仍未做（三端 ABI，见上）。
  **斜体（2026-12-04）**：不动画布 ABI——`weight` 从"0/2"扩成位掩码（bit1 粗体、
  bit2 斜体，见 `adapter.h`），三端字体创建按位取样式（mac `NSItalicFontMask`、
  Windows `FontStyleItalic`、Linux `PANGO_STYLE_ITALIC`），老值逐位不变。
  `DrawCmd` 新开 `TextItalic` 而不是给 `Text` 加参数（与 `TextKern` 同一条：
  `replay` 是唯一穷尽匹配，改签名要动几十处测试）；`DrawList::text` 多 `italic~`，
  `Painter` 多 `text_italic`（参考器按正体画）。样式面板第三排加第 5 格「I」
  （自己就用斜体画），`Annot`/`TextEdit` 带 `italic`，预览/编辑/烧入/贴图同貌。
  判据：斜体进 `TextItalic` 命令、会话落章保留、面板第三排多 5 格与 idx 4 命中；
  `moon test` **201/201**；`mock-gtk-check.sh`（688 项）、`abi-symbols.sh`
  三端 293 符号、`gtk4-sysroot-check.sh` 均通过。
  **边界**：①对齐/字重/斜体只作用于**接下来**落下的文字，已有文字改不了对齐/字重
  （要接"选中后改样式"的链路）；②贴图窗没有样式面板，贴图里新打的字固定
  左对齐、常规字重；③气泡框仍单行，Shift+Enter 不生效。
- [x] **录屏：应用内开始/停止 + 裁剪**（`T464`，2026-12-01 记，2026-12-03 完成）
  `T445` 打通了"帧 → GIF/APNG"，但录制仍靠环境变量（`MOON_SHOT_REC_*`）。
  现已补上应用内交互：`⌘R` / Ctrl+R 起停一段 `RecSession`（`rec.mbt`）——
  裸 `R` 是矩形工具的键，走修饰键与 ⌘S/⌘P 同族（与台账原拟的裸 `R` 不同，
  以代码为准）。录制中覆盖窗留在屏上，mac 走 `capture_excludes_own` 把自己
  从抓屏内容里摘掉，状态栏按秒计时（`rec_label`）；专用 `Ticker` 链按
  `REC_INTERVAL_MS`=250ms 节拍抓整屏帧。停止时按当前选区 `region_px` 算物理
  矩形，`crop_rgba`（新增，逐行拷贝紧打包 RGBA）裁帧后 `gif_encode` 落盘到
  `rec_path()`（`MoonShot_rec_<时间戳>.gif`，保存目录同 `shot_path` 口径）。
  Esc 与离开截图层（`exit_capture`，经 `rec_stop_slot` 占位槽）都会先停录
  保存。**判据**：`rec_wbtest.mbt` 3 条（裁剪逐字节读数、夹取与坏输入、
  计时文案与会话默认值），`moon test examples/moon-shot-native` 161/161。
  **边界**：①Windows / Linux 抓屏没有"排除自窗"档，帧里会有覆盖窗自己
  （如实边界，见 `main.mbt` 录屏段注）；②帧率仍非恒定（节拍累计，同 `T445`）；
  ③GIF 有损（3-3-2），APNG 路径未接（帧裁剪后要用 `apng_rgba_png` 重打包，
  留给需要无损时）；④音频与摄像头仍缺（要新 ABI 拿 `AVCaptureDevice` /
  WASAPI），不在这条里。
  **真机反馈三修**（2026-12-03）：①GIF 发黄发绿——调色板表生成用的是量化
  **桶下界**而不是注释声称的中心值，白 (255,255,255) 查表得 (224,224,192)、
  蓝满桶只有 192，整图压暗且蓝被压最狠；`gif_palette_rgb` 改位复制中心值
  （白=255、蓝满桶=255，反查仍落回同一桶，互逆判据不变）。②录制中悬停
  自动框选跟着鼠标换框，停止时按 `shot.rect` 裁剪就落空——`want_hit` 加
  `shot.rec is None` 闸门，录制中命中与撤框都停，选区冻结在起录那一刻。
  ③按 ⌘R 停止时解码 + 裁剪 + 编码全挤在按键回调里，全屏十几帧主线程卡
  数秒（鼠标转圈）——改成 rec_ticker 一条链两段：录制抓帧 / 停止后每拍
  解码裁剪**一帧**并报进度（"编码中 i/n 帧…"），落盘后报路径；⌘R 本身
  现在只定裁剪参数就返回。**仍剩的边界**：最后一步 `gif_encode`（含逐帧
  LZW）还是一次同步算完，全屏长录制在"编码中"最后一拍仍可能有秒级停顿，
  要彻底消掉得把 LZW 也按帧切开（未做）。
  **MP4 输出（默认）+ 放大镜修复**（2026-12-03）：①起录时放大镜没收掉，
  跟着光标乱入帧里（Windows / Linux 真拍得到）——`loupe_bolt` 显隐条件加
  `shot.rec is None`，`rec_start` 里立即收。②录屏默认输出 **MP4**：新增
  `jpeg.mbt`（基线 JPEG 编码器，4:4:4、标准 Annex K 表、质量 75，纯 MoonBit
  零 ABI——H.264 超出范围与 WebP/VP8 同一条边界）+ `mp4.mbt`（MJPEG 容器
  封装，`jpeg` 样本项，ftyp/mdat/moov 手工组装）。设置面板加第 5 行
  "录制格式"（settings_cycle 返回四元组，settings 新增 `rec_format` 字段，
  默认 `mp4`，点击 mp4↔gif 轮换，`~/.moon-shot.conf` 的
  `rec_format=gif` 手改也认），落盘后缀跟随（`MoonShot_rec_<时间戳>.mp4`
  / `.gif`）。**判据**：`jpeg_wbtest.mbt` 4 条（FDCT 常数块解析真值、幅值
  类别与规范化码字、编码结构 SOI/EOI/SOF0 尺寸/四张 DHT、坏输入）+
  `mp4_wbtest.mbt` 2 条（顶层 box 遍历 / mdat 载荷逐字节 / stco-stsz 对
  账、坏输入），`moon test examples/moon-shot-native` 167/167。**边界**：
  ffmpeg / ffprobe / VLC 可解 MJPEG-in-MP4（真机 ffprobe 取证待跑一次）；
  macOS QuickTime 兼容性未知；MP4 每帧 JPEG 在逐帧拍里多一道压缩，编码
  中进度比 GIF 慢一点。
  **真机回归：录屏停止时 panic**（2026-12-03）：`jpeg_block` 的 ZRL/EOB
  码字按 `ac_codes[0xF0]`/`ac_codes[0x00]` 取——把**符号值**当 vals 下标
  用，表长 162，0xF0 越界必炸（长零游程 ≥16 后跟非零系数就进这个分支，
  真实屏幕画面必现）；EOB 的 0x00 下标不越界但取到的是符号 0x01 的码字，
  静默写坏码流。统一改 `jpeg_sym_code` 按符号值查。**为什么 wbtest 没拦住**：
  全零 AC 的块走的是"run 累计到 63 → 单个 EOB"分支，不进 ZRL 循环——判据
  的纯均匀图反而绕开了雷区。补判据 1 条：标准 ZRL/EOB 码字真值
  （亮度 EOB="1010"、ZRL="11111111001"）+ 62 连零 + 尾系数的回归块。
  `moon test examples/moon-shot-native` 168/168。
  **真机回归：MP4 解码失败——两处根因**（2026-12-03）：修完 ZRL/EOB 后
  `ffmpeg` 依旧每帧报 "huffman table decode error"（探针
  `MOON_SHOT_JPEG_OUT` 生成的独立 JPEG 同样报错，排除容器因素）。
  ①`jpeg_encode_rgba` 的块行循环写成 `by = by + 1`（应为 `+ 8`）：整帧
  多写 8 倍的块（256×256 写 8192 块而非 1024），解码器在真实 1024 个 MCU
  之后失步——python 独立熵解码器（用文件自带 DHT）正好在 2726 个 MCU
  处失败（2726 ≈ 8192/3）。②改完仍报错，独立解码器建表阶段就 `IndexError`：
  `jpeg_huff_ac_chroma.vals` 只有 160 项，而 `bits` 求和是 162——抄表漏了
  `0x73` / `0x82` 两个符号，DHT 段自述 162 个符号却只带 160 字节。
  修：补两值 + `jpeg_wbtest.mbt` 新增"四张表 bits 求和 = vals 长度"守卫
  （这类抄错 `bits` 与 `vals` 能自洽、只有解码器能发现）。**取证**（外部
  解码器，T445 纪律）：探针 256×256 →
  `ffmpeg -v error -i /tmp/moonshot_probe.jpg -f null -` **零错误退出**；
  独立解码器 `MCUs=1024/1024`；ffmpeg 解码回 rgb24 与合成源逐字节比对，
  平均绝对误差 5.44（最大 112，全部落在下 1/3 伪噪声带，符合 q75 对随机
  高频的量化预期）。`moon test examples/moon-shot-native` 170/170。
  **仍待真机复录一次**：用户重录 → `ffprobe -count_frames` +
  `ffmpeg -f null -` 全帧无错。
  **真机回归：访达无缩略图 / 空格不预览**（2026-12-03）：码流修好后
  `ffmpeg` 全帧无错，但录出的 MP4 在访达里没有缩略图、空格也不出画面。
  用 AVFoundation（访达与 Quick Look 的同一套）探针复现：`videoTracks=0`、
  `Cannot Open`（-11869 / 底层 -12430）——不是编解码边界，是 **MP4 容器
  字段不合规**，Apple 的解析器整条 trak 拒收（ffmpeg 宽容，故此前判据
  没暴露）。三处根因（用"把我们的 box 逐个嫁接进 ffmpeg 生成的可用文件"
  二分定位）：①`tkhd` version/flags 写成 0（轨道禁用态）→ 应为 `7`
  （track_enabled | in_movie | in_preview），这是"能枚举但 playable=false"
  的直接原因；②`vmhd` 多写 2 个 u16（box 22 字节，规范是 20：version/flags
  + graphicsmode + opcolor×3），这一项会让轨道直接消失；③`dinf` 里漏了
  `dref` 层、`url ` 的 version/flags 被写成两个独立 u32（多 4 字节）。
  修完后新增 `MOON_SHOT_MP4_OUT` 探针（8 帧合成 → MP4 落盘），**取证**：
  探针 MP4 → `ffmpeg -v error -i … -f null -` 零错误；AVFoundation
  `videoTracks=1, playable=true, THUMB_OK 256x256`；`qlmanage -t` 实际
  产出缩略图（访达/空格同一条链）。`mp4_wbtest.mbt` 新增结构守卫（tkhd
  标志=7、vmhd size=20 且 flags=1、dinf=36/dref=28/url=12 且 flags=1）。
  `moon test examples/moon-shot-native` 171/171。**旧文件不回溯**：修复前
  录出的 MP4 仍是坏容器，需重录。
  **真机反馈：编码慢 + 文件大**（2026-12-03，续）：4 秒录屏停止后"编码中"
  要四五十秒、文件 7–8MB。拆开看是三件事：①**跑的是 debug 构建**——
  `moon run` 默认 debug，纯 MoonBit 的 JPEG 编码在同一台机器上单帧
  （3912×2116）debug 要 **3926ms**、release 只要 **219ms**，差 18 倍，这是
  卡顿的绝对主因（README 已写明录屏用 `moon run --release`）。②编码器本身
  有平方级热路径：AC 码字按符号值线性扫 `vals`（每个非零系数最多 162 次
  比较）、DCT 每块重算 64 次 `@math.cos` 并分配 8 行数组、每块新建 3 个
  临时数组、逐系数除法、逐像素浮点 RGB→YCbCr。改成 256 项符号直查表、
  模块级余弦预表、量化倒数相乘、块内复用 DCT/zigzag 缓冲、定点整数转码
  后，debug 同图从 ~5.4s 降到 **3926ms**（约 1.4 倍，release 上叠加）。
  ③体积：整屏帧是 Retina 物理像素（8.3MP），MJPEG 每帧独立，4fps 下 4 秒
  就是十几 MB 量级。新增 `downscale_rgba2x`（2×2 盒式平均）：物理宽 ≥1920
  的整屏录屏按逻辑分辨率落盘（小选区保持原分辨率），实测同一真实帧
  4:4:4 q75 从 ~720KB 降到 ~278KB（约 2.6 倍），再叠加降采样带来的编码
  提速（约 4 倍像素量）。**判据**：`rec_wbtest` 新增 2×2 盒式平均与奇数边
  补齐、`jpeg_wbtest` 新增 AC 直查表覆盖全符号；删除已无生产调用的
  `jpeg_fdct`/`jpeg_sym_code` 两个包装。`moon test` 173/173。**边界**：
  debug 构建仍有秒级/帧（算法不是唯一瓶颈，MoonBit debug 无优化）；GIF
  路径不降采样（2026-12-04 调整：GIF 也按 `enc_ds` 落盘，见下条）；帧率仍固定 4fps。
  **体积继续优化：帧去重**（2026-12-03）：真机反馈 3 秒录屏仍有 3.4MB，
  而 SnowShot 的 14 秒 H.264（1920×1080@30fps+AAC）只有 1.2MB——MJPEG
  每帧独立，先天没有帧间压缩，只能靠"少编帧"和"降分辨率"两条路。用
  `ffmpeg -f framemd5` 查真机录屏发现 11 帧里只有 **4 帧互不相同**
  （0–4、5–7、8–9 各相同），即 7/11 是纯重复。实现：停止编码时把当前
  裁剪帧与上一帧逐字节比较（`rgba_equal`），相同则只累加上一帧时长、
  不压 JPEG。容器侧 `mp4_encode_mjpeg` 改为收 `durations : Array[Int32]`，
  stts 按相邻相同 delta 做 RLE（mdhd/mvhd/tkhd 的 duration 用求和），
  播放时长不变。**预期**：上述 11 帧样本体积从 3482KB 降到唯一帧
  合计 **约 1194KB**（-66%），且编码只做 4 帧、停止等待同步缩短。判据：
  `rec_wbtest` 增 `rgba_equal`；`mp4_wbtest` 增变长 stts RLE 用例
  （[250,500,500] → 2 条记录、duration 1250）。`moon test` 175/175。
  **仍与 H.264 有差距的边界**：连续运动画面（拖动/视频播放）没有重复帧，
  MJPEG 体积仍是 H.264 的数倍；要追平需接平台硬编（macOS VideoToolbox /
  Windows MF / Linux VAAPI），那是跨三端的新原生 ABI，超出本轮范围。
  **macOS H.264 视频轨（2026-12-03，本轮落地）**：按"先只在 macOS 做"
  实现 VideoToolbox 硬件编码，Windows / Linux 仍走 MJPEG。分工：原生侧
  `moonui_native_vt_*`（`backends/native-macos/adapter_native.m`）只负责
  建会话、逐帧同步编出 AVCC 样本与 SPS/PPS；容器仍由 MoonBit 的
  `mp4_encode_h264` 写（`avc1` 样本项 + `avcC` + `stss` + 变长 `stts`），
  复用现有去重与落盘链。参数：`RealTime`、`AllowFrameReordering=false`、
  `MaxFrameDelayCount=1`、High profile、关键帧间隔 5s、码率
  `max(800kbps, w*h*1.25)`；每帧 `EncodeFrame` 后 `CompleteFrames` +
  信号量等待，回调只保留一份样本（一进一出）。尺寸口径：宽高向下取偶
  （H.264 色度块要求），建会话失败整段落回 MJPEG。
  **取证**：新增 `MOON_SHOT_MP4_H264_OUT` 探针（32 帧合成 256×256 →
  VideoToolbox → `avc1` MP4）。`ffmpeg -v error -i … -f null -` 零错误；
  `ffprobe` 读到 `codec_name=h264 / nb_frames=32 / extradata_size=25`；
  AVFoundation `videoTracks=1, codec=avc1, playable=true, THUMB_OK 256x256`；
  `qlmanage -t` 实际产出缩略图。`mp4_wbtest` 新增 `avc1`/`avcC`/`stss`
  结构守卫与坏输入用例，`moon test` 177/177。
  **边界**：只有 macOS 有真实现；Windows/Linux 的 `moonui_native_vt_*`
  是返回 0 / 空包的桩，调用方按平台落回 MJPEG。原生编码器在同一帧上
  也吃硬件/分辨率，4fps 的录屏仍按 4fps 编码（帧率没改）。
  **编码提速四项**（2026-12-04，用户反馈 10 秒 / ~40 帧编码 4–5 秒）：
  ①`rgba_equal` 改成 `Bytes` 内建整块比较（memcmp 级），不再逐字节循环；
  ②`downscale_rgba2x` 预分配 + 下标写，去掉逐字节 `push` 的扩容与重复检查；
  ③**解码即缩放**：新增 `frame_rgba_scaled`，PNG 直接按 `1/enc_ds` 交给平台
  画布重采样，再回读目标矩形——Retina 整屏不再回读全尺寸 RGBA、也不跑纯
  MoonBit 降采样；GIF 同样吃这个 `enc_ds`（此前只有 MP4 降采样）；
  ④编码节拍改为"一拍内按 ~20ms 预算尽量多推几帧"，单帧慢时仍是一拍一帧，
  单帧快时不再被「帧数 × 50ms」卡住下限。**判据**：`rec_wbtest` 新增
  `frame_rgba_scaled` 尺寸/越界/坏输入/纯色断言，`moon test
  examples/moon-shot-native` 216/216。**边界**：解码即缩放按整数 `ds` 落
  坐标，裁剪边界最多差半像素；帧去重比较的是缩放后的帧，1px 级差异可能被
  并进上一帧（输出分辨率下本就不可见）；GIF 在 Retina 整屏也按逻辑分辨率
  落盘（小选区保持原分辨率）。
  **真机反馈：录制时画面不动 + 录制浮条**（2026-12-04）：①根因不是编码——
  抽帧核对成片，时钟与终端都在走，静止的是**盖在眼前的整屏覆盖窗**（启动
  快照 + 选区边框），录制期间它既挡视线又吃掉所有点击。改为起录即
  `win_shot.hide()`，录真桌面、鼠标照常可用；停止后自动叫回覆盖窗。②停止
  入口换成盖窗之外的通道：托盘菜单随录制状态重建，第一项在「截取」与
  「停止录制」之间切（`tray_install`，关录制时恢复）；全局热键在录制中也
  直接停止。③新增录制浮条 `win_hud`（176×34 无边框置顶窗，红点 +
  「录制中 m:ss」+ 红色「停止」，整条点击即停）：落点 `rec_hud_pos` 贴着
  选区**外侧**（下 → 上 → 右 → 左，放不下才贴顶居中），锁定选区时天然落在
  帧外；mac 抓屏再把它列进窗口排除集。④录制中不再每帧整屏重绘（只刷浮条），
  抓帧节拍不再被重绘拖慢。**判据**：`rec_wbtest` 新增 `rec_hud_pos` 四种落点
  断言，`moon test` 220/220。**边界**：①非 mac 没有窗口排除，整屏（无选区）
  录制时浮条会被拍进成片，有选区时贴外侧不受影响；②浮条首击在后台应用里只
  激活本进程、第二击才停（AppKit 后台窗的常规行为），托盘那条路不需要激活。
  **浮条两处真机修正 + 透明窗 ABI**（2026-12-04）：①圆角：mac 的无边框窗不透明、
  也没有设透明底的 ABI（`window_set_corner_radius` 在 mac 是记账空操作），画圆角
  会在四角露出窗口浅色底，看起来像"白直角上叠了个黑圆角"。先改成直角铺满救急，
  随后补了框架 ABI `moonui_native_window_set_transparent(w, on)`：mac
  `setOpaque:NO` + clearColor（内容视图无底色，四角直接透桌面）、Linux/GTK4 给
  窗口挂 CSS 把窗口底设 transparent（需要合成器）、Windows 缺席返回 -2（GDI
  双缓冲没有 per-pixel alpha，色键会把实现细节漏进 ABI）。浮条按返回值决定画
  圆角还是方角（`hud_round`）。②⌘R 失效：覆盖窗藏着之后键事件没处可去，起录时
  把键盘焦点交给浮条（`app.set_focus`），浮条窗自己接 ⌘R / Ctrl+R / Esc 即停；
  切到别的应用后本进程收不到键，走托盘或点浮条。**判据**：`moon check
  --deny-warn`、`abi-symbols.sh`（299 个声明三端全有定义）、`abi-coverage.js`
  （mac real +1 / windows absent +1 / linux impl +1，基线已更新）、
  `mock-gtk-check.sh` 688 项、`gtk4-sysroot-check.sh` 两套最低口径、
  `moon-shot-native` 220/220。
  **编码继续提速 + 帧序修复**（2026-12-04）：①停止编码的单拍预算 20ms→45ms
  （节拍 50ms），单帧 ~29ms 时一拍两帧，13 秒 / 45 帧从 2833ms 降到与解码
  下限同量级。②新增 PNG 字节级去重：录制帧 PNG 与上一张逐字节相同就不解码、
  只累加上一帧时长（静态桌面 45 帧里 41 帧相同，解码 1312ms → ~100ms；实测
  10 帧停止总计 322ms）。③修帧序：录制按时序 `push`、编码从尾部 `pop`，
  成片是**倒放**的——停止时用 `rev_frames` 翻成时间正序。**判据**：
  `rec_wbtest` 新增 `rev_frames` 偶数/奇数/空数组用例。临时耗时探针
  （`/tmp/moon-shot-encode.log` 与 `bench_*` 变量）已随本轮清理移除。
- [x] **Windows 录屏 mp4 接 Media Foundation H.264**（`T476`，2026-12-03 完成，
  编译级验证）
  `moonui_native_vt_*` 在 Windows 侧真实现：`MFTEnumEx` 找同步 H.264 编码
  MFT（NV12 输入），RGBA→NV12 后逐帧 `ProcessInput`，输出 Annex B 统一转
  4 字节长度前缀的 AVCC，并抽 SPS/PPS 与关键帧标记；`MFT` 会攒帧，所以共享
  ABI 加了 `moonui_native_vt_flush`（macOS 侧恒为空），收尾排空后再装
  `avc1` 轨。CodecAPI 关 B 帧、设 GOP=5s、RealTime/LowLatency。
  **证据**：`x86_64-w64-mingw32-gcc -Wall -Wextra` 交叉编 0 error；
  `scripts/abi-symbols.sh` 三端 292 个符号全有定义；macOS 探针回归仍
  零错误。**仍未真机验证**（没有 Windows 机器）：MFT 枚举结果、NV12 支持、
  攒帧行为都只能等真机读数。
- [x] **Linux 录屏 mp4 接 VAAPI H.264**（`T477`，2026-12-03 完成，编译级 +
  同源真跑）
  实现落在 `backends/native-linux/video_gtk.inc`：同一套 `moonui_native_vt_*`
  ABI，编码器顺序 `h264_vaapi`（硬件 VAAPI）→ `libx264`（软件回退）→ 都没有
  就返回 0 让 MoonBit 落回 MJPEG。没有直接调 libva：VAAPI 编码要自己写
  SPS/PPS、按驱动能力拼 packed header、再分叉 low-power / 普通 entrypoint，
  各家驱动行为不一致；走 libavcodec 的 `h264_vaapi` 仍是硬件 VAAPI，但把
  这些收口好了，代价是多一个可选运行期依赖。构建期用 pkg-config 探测
  libavcodec + libavutil：有就 `-DMOONUI_HAVE_AVCODEC` 并链进来，没有就编
  空桩，GTK 构建不受影响。
  **证据**：Linux adapter 带 `MOONUI_HAVE_AVCODEC` 用 ffmpeg 8.1 头 +
  `-Wall -Wextra` 编 0 error；同一份 `video_gtk.inc` 在 macOS 上用 libx264
  真跑 32 帧（256×256）→ 32 个样本 / avcC 37 字节 → 还原成 Annex B 后
  `ffmpeg -v error` 解码 0 错误；`scripts/mock-gtk-check.sh` 688 项全绿；
  `scripts/abi-symbols.sh` 三端 292 符号齐。
  **仍未真机验证**（没有 Linux 机器）：VAAPI 设备初始化（
  `av_hwdevice_ctx_create`）与 NV12 上传只在 macOS 上走了 x264 分支；
  真 Linux 若 VAAPI 不可用会自动退到 x264，两者都没有才 MJPEG。
- [x] **快捷键可配置 + 冲突检测**（`T465`，2026-12-01 记，2026-12-03 完成）
  `keymap.mbt`：`KeyAction`（16 工具 + 14 命令）→ `KeyMap`（默认表 + 设置文件
  `key.<动作>=<chord>` 覆盖）。纯函数负责键名归一化、查表、改绑、冲突扫描、
  差量写盘；`keymap_wbtest.mbt` 6 条判据覆盖默认表/归一化/改绑/冲突/覆盖/布局。
  设置面板（`T442`）加第 6 行「快捷键」，点进去是两列键位页：点一行进入捕获，
  再按新键即改绑并当场写盘；与已有键冲突/保留键只提示不改。
  主截图页的 `tool_by_key` 与命令键分支收成一次 `KeyMap::resolve` 分派；贴图窗
  创建时拷一份键表，新贴图跟随改键、已开贴图保持旧表。
  **行为修正**：贴图从裸 `p` 改到 `Shift+P`——旧版裸 `p` 被贴图抢走，画笔的
  `p` 实际按不出来。裸 `p` 现在归画笔，`Shift+P` 仍是贴图（旧肌肉记忆不丢）。
  **边界**：主设置页暂不提供快捷键页（只从截图页设置面板进）；全局热键仍是
  固定表（`T441` 的通道），不在本次范围。
  **取证**：`MOON_SHOT_DEMO_KEYMAP="rect=q;arrow=q;bogus=x"` 启动打印
  `KEYMAP actions=30 overrides=3 ignored=1 conflicts=[q:rect/arrow]`；真按键
  捕获仍要辅助功能授权，本机注入不了按键。`moon test` 200/200。

- [x] **水印：平铺旋转文字**（`T478`，2026-12-04）
  先补框架原语再谈功能：`DrawCmd::Rotate` / `Painter::rotate` / ABI
  `moonui_canvas_rotate(deg_permille)`，三端统一「绕当前原点、顺时针为正、
  受 save/restore 管」。mac 的 Metal 半没有 CTM，改成自存 2×3 仿射矩阵
  （`a,b,c,d,e,f`），所有顶点统一走 `moonui_mtl_xform`；CG 半走
  `CGContextRotateCTM` 并退出 fast path。Windows 走
  `GdipRotateWorldTransform(APPEND)`，Linux 走 `cairo_rotate`。
  `watermark.mbt`：`Watermark { enabled, text, color, alpha, angle, size, gap }`，
  档位 0/30/45/60°、18/24/32/48pt、140/200/280pt；`watermark_centers` 以输出图
  左上角为原点铺网格、奇数行错开半格、四边各多铺一格覆盖旋转字角。
  **预览 = 烧入**：两边共用 `watermark_centers`，同样
  save→translate(cx,cy)→rotate→在原点居中画→restore；有选区时预览裁进选区，
  烧入画布本来就是选区，坐标按 `scale` 换成物理像素。
  设置面板加第 7 行「水印」，页内 7 行（开关/颜色/透明度/角度/字号/间距/文字），
  文字行进入 ASCII 键盘输入（Enter/Esc 结束并写盘）；设置文件新增
  `watermark` / `watermark_text` / `watermark_color` / `watermark_alpha` /
  `watermark_font` / `watermark_angle` / `watermark_size` / `watermark_gap`
  八行。
  **判据**：`watermark_wbtest.mbt` 9 条（默认值/档位轮换/平铺覆盖与错行/
  间距下限/透明度/色板/字体/面板布局与命中/窄窗最小卡宽）+ `settings_wbtest`
  的解析写回与往返（水印字段、8 行布局、入口行不轮换）。`moon test --target
  native examples/moon-shot-native` 211/211；`mock-gtk-check.sh` 688 项、
  `canvas-pixel-check.sh` 82 条、`abi-symbols.sh` 三份 295 个声明全有定义。
  **边界**：①透明度见 `T480`；②字体见 `T481`；③颜色见 `T479`；④文字输入
  只收 ASCII，中文要 IME，不在本期；⑤没选区时保存改走烧入路径（否则水印只
  出现在预览）。

- [x] **水印颜色可选**（`T479`，2026-12-04）
  `wm_colors` 9 档（默认浅灰 + 白/黑/红/橙/黄/绿/蓝/紫），面板第 2 行轮换，
  行尾同时回显色名与 12×12 色块；`watermark_color=<下标>` 写进设置文件，
  越界由 `wm_color` 落回默认浅灰（手改坏文件不 panic）。预览与烧入都读同一份
  `wm_color`，零新 ABI。
  **判据**：`watermark_wbtest` 增加色板/名字一一对应、下标轮换与越界兜底、
  取色越界回落；`settings_wbtest` 的往返加 `watermark_color`。209/209。

- [x] **水印透明度**（`T480`，2026-12-04）
  文字命令此前没有 alpha。按既有"单开变体"的写法加一条：
  `DrawCmd::TextAlpha` / `Painter::text_alpha` / ABI
  `moonui_canvas_draw_text_alpha`（1 条新 ABI），alpha 0..255，255 与 `text`
  逐像素一致。三端实现：Metal 进顶点色（`moonui_mtl_color`）、CG 进
  `NSColor` 的 alpha、GDI+ 进 ARGB brush、cairo 进 `set_source_rgba`。
  面板第 3 行「透明度」，6 档 25% / 38% / 50% / 63% / 78% / 100%（默认 96 =
  38%），行尾显示四舍五入后的百分比；`watermark_alpha=0..255` 写进设置文件，
  越界在绘制侧收口。预览与烧入都读 `wm.alpha`。
  **判据**：`watermark_wbtest` 增加档位/百分比/轮换与越界；重放层加
  `TextAlpha` 一条（防 `replay` 漏臂静默丢字）；`settings_wbtest` 的往返加
  `watermark_alpha`。`moon test --target native examples/moon-shot-native`
  211/211；`abi-symbols.sh` 295 个声明全有定义。

- [x] **水印字体选择**（`T481`，2026-12-04）
  给 `TextAlpha` / `text_alpha` / `moonui_canvas_draw_text_alpha` 补尾参
  `family`（0 默认 / 1 无衬线 / 2 衬线 / 3 等宽，零新 ABI——符号还是那一条，
  只是多一参）。三端映射：mac `Helvetica Neue` / `Times New Roman` / `Menlo`，
  Windows `Segoe UI` / `Georgia→Times New Roman` / `Consolas→Courier New`，
  Linux `DejaVu Sans` / `DejaVu Serif` / `DejaVu Sans Mono`；取不到族就回默认，
  粗/斜仍按 weight 位掩码叠加。面板第 6 行「字体」，`watermark_font=0..3`
  写进设置文件，越界在绘制侧回默认。
  **判据**：`watermark_wbtest` 增加 4 档/名字对应/下标轮换；重放层 `TextAlpha`
  的期望串带 `f2`，证明 family 真穿到画笔；`settings_wbtest` 往返加
  `watermark_font`。`moon test --target native examples/moon-shot-native`
  211/211；GTK 真头零警告、`abi-symbols.sh` 295 个声明全有定义。

- [x] **水印间距档位扩充**（`T482`，2026-12-04）
  平铺间距从 3 档（140/200/280）扩到 6 档：100 / 140 / 200 / 280 / 360 / 480pt，
  覆盖"密到当底纹"到"疏到只留几个记号"；默认仍是 200，面板行与
  `watermark_gap` 不动，预览与烧入共用同一份 `watermark_centers`。零新 ABI。
  **判据**：`watermark_wbtest` 增加 6 档首尾值与 280→360、480→100 的轮换；
  211/211。

- [x] **水印角度档位扩充**（`T483`，2026-12-04）
  旋转原语与角度行在 `T478` 已有；这次把档位从 0/30/45/60 扩到 8 档：
  -45° / -30° / 0° / 15° / 30° / 45° / 60° / 90°。负角让文字向上斜，
  90° 给竖排记号；默认仍是 30°。面板/`watermark_angle`/预览烧入路径不动，
  零新 ABI。
  **判据**：`watermark_wbtest` 增加 8 档首尾、0→15、60→90、90→-45 与未知值
  落第一档；211/211。

- [x] **水印任意已装字体**（`T484`，2026-12-04）
  字体从固定 4 档扩到"本机任意已装字族"：
  - 新 ABI `moonui_native_font_families()`（UTF-8、`\n` 分隔），mac
    `NSFontManager.availableFontFamilies`、Windows `EnumFontFamiliesExW`
    （跳过 `@` 开头的竖排别名并逐行去重）、Linux Pango
    `pango_font_map_list_families`。
  - `DrawCmd::TextAlpha` / `Painter::text_alpha` /
    `moonui_canvas_draw_text_alpha` 再加 `family_name`（UTF-8，len=0 用档位）；
    后端起名顺序是"名字 → 档位 → 默认"，名字取不到不会让整段水印消失。
  - 水印页「字体」行不再轮换预设，而是打开模态字体选择页：4 个预设 +
    每页 8 个已装字族 + 上一页/下一页；选预设清空 `font_name`，选字族写入
    `font_name`。设置文件新增 `watermark_font_name=`（空 = 用档位）。
  - 预览与烧入共用 `st.wm.font_name` / `wm.font_name`，两条路同字体。
  **判据**：`font_picker_wbtest`（页数向上取整、末页切片、页码越界收口、
  布局居中/行距、预设/可见字族/翻页/页外命中）；`settings_wbtest` 往返带
  `watermark_font_name=Inter`；`watermark_wbtest` 默认 `font_name == ""`；
  重放层 `TextAlpha` 期望串带 `n"Inter"`。`moon test --target native
  examples/moon-shot-native` 215/215；`moon check --deny-warn` 零错；
  `abi-symbols.sh` 296 个声明三端全有定义；GTK 真头零警告、mingw
  `-fsyntax-only -Wall -Werror` rc=0。
  **边界**：枚举失败/平台缺席时只剩 4 个预设；字体页一页固定 8 行，
  已装字族很多时靠翻页；面板不搜索、不预览字形。

## 阶段 4：进阶（上游有、本轮不做）

- [x] **滚动长截图：匹配与拼接链**（`T444`，2026-12-01）
  `scroll.mbt`：逐行签名（32 列灰度 `(3r+6g+b)/10`，一行 32 个 Int，比整帧
  像素少三个数量级）→ `find_overlap` 从最大重叠往小试、命中区间必须"有结构"
  （`region_informative`：相邻行差 > `scroll_tol()=10`）→ `stitch_plan` 出落点
  （重叠接 = 上帧顶 + 上帧高 - 重叠；整帧相同算重复并跳过；无重叠直接接并计
  接缝；超 `scroll_max_height()=12000` 整帧丢弃）→ `stitch_png` 用现成的
  `canvas_draw_image_upright` / `canvas_export_png` 真拼。**零新 ABI**。
  **为什么不用 ORB / 相位相关**：截图滚动拼接只有纵向位移一维，逐行签名 + 区间
  比对够用，还能给出确定性读数（重叠几行、哪帧重复、几条接缝）；特征点法在纯
  MoonBit 里只会多出浮点不稳定面。
  **判据**：`scroll_wbtest.mbt` 6 条——签名采样列/灰度公式、坏输入、
  重叠检测真值（`Some(18)/Some(27)/Some(30)/None/None`）、拼接计划五分支、
  三帧真 PNG 逐行像素、整图回环（200×16 源图切片 → 拼回 → 逐像素 0 差）。
  `moon test --target native examples/moon-shot-native` 90/90。
  **真图取证**：`MOON_SHOT_DEMO_BG=/tmp/wincap.png MOON_SHOT_DEMO_SCROLL=4`
  （4320×1934 真窗口截图）→ `SCROLL frames=2 offsets=[0,726] total_h=1693
  matched=1 appended=0 dups=0 out=4320x1693 diff=90/7313760`：拼回的长图与源图
  前 1693 行只有 90 个像素超 3 级差（PNG 编码往返量化）。另一张 5120×2880
  桌面图 `matched=0 appended=1` 是**如实**结果——2880 行里只有 42 行有结构，
  重叠带内没有可当锚点的行，`region_informative` 按设计拒绝。
  **踩坑记录**：判据第一版用一维线性色阶 `(10+11y)%246`，在位移 92 处与自身
  对齐（周期性别名），匹配器报 92 行重叠、长图少了 67 行；改成二维
  `((y+1)*(x+7)*37)%251` 后逐位移验过（1..160 全部 14 级以上差）。
  **边界**：①**不驱动滚动**——跨应用滚轮注入 / 全局滚轮监听两个 ABI 都没有
  （`send_mouse_in_window` 只投给我们自己的控件，mac 半注释写明 NSScrollView
  不消费合成滚轮），见下一条；②拼接假设帧内容只沿 y 平移，横向滚动 / 页面
  动画 / 懒加载占位会制造接缝（如实计 `appended`，不修图）；③超 `max_h` 整帧
  丢弃，不做像素级截断（截一半的帧在图上是一条断线）。
- [ ] **滚动长截图：跨应用滚动驱动**
  缺的是"替用户滚动那只被截的应用"：需要新 ABI——向指定窗口/全局注入滚轮
  事件（mac `CGEvent` 的 wheel 能否被目标 NSScrollView 消费要真机验），或监听
  全局滚动事件、在帧间自己抓屏。与「拖拽输出」同属"出向注入"缺口，一并裁决。
- [ ] **离线 OCR**
  上游走 PaddleOCR / ONNX。MoonUI 无推理运行时；至少要接外部 worker 或先不做。
- [x] **录屏 / GIF / APNG**（`T445`，2026-12-01）
  `gif.mbt` + `apng.mbt`，两条导出链都**零新 ABI**：
  - **GIF**：3-3-2 固定调色板（8×8×4=256 色）→ 调色板下标 → GIF 口径的 LZW
    （最小码长 8、`前缀*256+字符` 的 4096×256 字典、每项带代际号，清表只换代际
    ——一张 5120×2880 的帧有 1470 万像素，逐像素清 1M 项会把 LZW 变成性能灾难）
    → `GIF89a` 封装（全局调色板、NETSCAPE2.0 无限循环、每帧 GCE 延时 + 图像
    描述符）。`gif_frame_rgba` 把 PNG 解成紧打包 RGBA（与 `canvas_read_region`
    同口径），`gif_frame_count` 按块结构数图像描述符（不裸找 `0x2C` 字节）。
  - **APNG**：不做像素编码，"装"已有的 PNG——帧 0 的 IDAT 留着，后续帧的 IDAT
    搬进 `fdAT` 加序号，补 `acTL`/`fcTL`，块 CRC 自己算。`apng_encode` 要求各帧
    IHDR 完全一致且不是调色板图，`apng_frame_count` 读 `acTL`；另加
    `apng_rgba_png`（stored deflate 的不压缩 PNG 包）把"手上只有像素"的帧
    接进同一条链。
  **判据**：`gif_wbtest.mbt` 5 条（调色板互逆、RGBA→下标、LZW 回环含 2000 字节
  跨 9→10 位边界的伪随机串与 10000 字节纯色压缩、多帧结构与坏帧跳过、6×5 下标
  图回环）；`apng_wbtest.mbt` 5 条（CRC 外部真值、三帧块序列/CRC/序号、单帧、
  裸 RGBA→PNG 逐像素回环、坏输入）。`moon test --target native
  examples/moon-shot-native` 100/100。
  **真解码器取证**（编码器自己说"对"不算数）：
  - GIF：`MOON_SHOT_GIF_OUT=/tmp/moonshot-demo.gif MOON_SHOT_GIF_FRAMES=4
    MOON_SHOT_DEMO_BG=/tmp/wincap.png` → `GIF frames=4 want=4 size=4320x1934
    bytes=403760`；ffprobe 4320×1934、`nb_read_frames=4`。
  - APNG：同一次运行顺带出 `/tmp/moonshot-demo.gif.png` →
    `APNG frames=4 want=4 size=4320x1934 bytes=133696317`；ffprobe 报
    `codec_name=apng`，`-count_frames` 得 `nb_read_frames=4`；独立 Python 复查
    9 个分块 CRC 全对（`IHDR/acTL/fcTL×4/IDAT/fdAT×3/IEND`）；ffmpeg 解第 2 帧
    与源图同一坐标像素完全相同（`e4f2fe`）。
  - 真抓屏连续帧：`MOON_SHOT_RECORD_OUT=/tmp/moonshot-record.gif
    MOON_SHOT_RECORD_FRAMES=4 MOON_SHOT_RECORD_INTERVAL=300` →
    `RECORD frames=4 captured=4 size=2560x1440 bytes=694617`；ffprobe
    `nb_frames=4`。四帧采样灰阶差 0~1——**如实说明**：抓屏期间桌面静止，
    不是节拍或编码缺陷；"画面在动"这一档还缺一次有人配合的真录屏。
  **踩坑记录**（两条都是"自比对测不出来"的）：
  ①GIF LZW 加宽时机。写成 `next_code == 1<<code_size` 时 40 万像素的图 `sips`
  还能解，`ffmpeg` 直接 `LZW decode failed`；正确值是
  `next_code == (1<<code_size)+1`（解码器每读一个码建一项，比编码器晚一格），
  改完 400×400 随机图两套解码器都是 0/160000 差异。
  ②APNG 的 CRC 少了末位取反，且 MoonBit 的 `Int` 是 **32 位有符号**、`crc >> 8`
  会把符号位铺满——两个错叠在一起，自写自读的测试照样全绿，是 `sips` 说
  "不是有效文件"才暴露。现在 CRC 全程 `Int64`，判据用外部真值
  `crc32("IEND")=0xAE426082`。
  **边界**：①没有应用内"开始/停止录屏"的交互与状态机（只有两个环境变量开关
  的无人值守路径）；②节拍是 `post_animation` 周期回调 + 时间戳累计，不保证恒定
  帧率，GIF 延时写标称值；③GIF 有损（3-3-2），要无损用同一次运行的 APNG；
  ④APNG 不做帧间增量（dispose=none / blend=source），且 `apng_rgba_png` 不压缩，
  4320×1934 四帧约 128MB。
- [ ] **录屏 / WebP**
  WebP 动画要 VP8L 无损 / VP8 有损编码器，MoonUI 里没有；判据可整段移植，
  编码器本身要重写，与"能不能出动画"不是同一档工作量。
- [x] **图片分割 / 拼合**（`T446`，2026-12-01）
  `image.mbt`：`split_bands`（高 h 切 n 段，余数从前往后分，零高段丢弃）→
  `split_png`（复用 `slice_png`，任一段失败整体返回空）→ `join_pngs`
  （首尾相接算落点，复用 `stitch_png`）。只做纵向——截图工具的现实问题都是
  纵向的，横向切分不做也不写进能力表。
  **判据**：`image_wbtest.mbt` 4 条（分段表整除/不整除/段数超高度、7 段切了
  再拼逐像素 0 差、坏输入不产出半套图、切 1 段是恒等）。
  `moon test --target native examples/moon-shot-native` **104/104**。
  **真图取证**：`MOON_SHOT_SPLIT_OUT=/tmp/msplit MOON_SHOT_SPLIT_N=3
  MOON_SHOT_DEMO_BG=/tmp/wincap.png`（4320×1934 真窗口截图）→
  `SPLIT parts=3 heights=[645,645,644] joined=4320x1934 diff=178/8354880`；
  四张落盘 PNG 的 `sips` 尺寸逐个对上、`ffmpeg` 独立解出的像素与源图按
  "每通道差 > 3" 比是 178/8354880——**这 178 个不是拼错**：源截图的 alpha 通道
  里本来就有 300 多个非 255 的像素（编码器往返），而 `stitch_png` 的画布底色
  不透明、导出后 alpha 全 255；按纯 RGB 逐像素比是 1/86133 采样差异。
  **边界**：①不缩放——宽度不一致的图照贴，超出部分被裁；②不做横向切分；
  ③没有应用内菜单入口（环境变量驱动，与录屏/滚动同一条"无人值守先通"的路子）。

- [x] **全局热键唤起截图**（`T441`，2026-12-01）
  已有 `PlatformServices::set_global_hotkeys`（Wayland 走 GlobalShortcuts portal）。
  本轮把它接进覆盖层：回调一律走 `recapture()`——藏窗 180ms、按**所选屏**
  重抓一帧（逐屏口径同 `T440`）、换底图与画布、解出新的 `iw/ih`，框选/标注/
  保存的链路一行不改。三个命令码（0/1/2）都映到同一个动作：这张表原本是媒体键
  与热键共用的播放控制码，截图这边没有"上一个/下一个"；左右键不区分。
  **没新增 ABI**：`moonui_native_hotkeys_set` / `moonui_native_hotkey_probe`
  都是现成的（`T181`）。
  **证据**：`MOON_SHOT_HOTKEY_PROBE=0,1,2 MOON_SHOT_DISPLAY=1` 真跑——
  三颗码各 `HOTKEY_PROBE fire ... rc=0` → `HOTKEY code=n` →
  `HOTKEY_RECAPTURE bytes=467694/467294/467321 img=2560x1440 disp=1`
  （三次重抓的字节数不同 = 每次都是新抓的，不是缓存的同一张），
  最后 `HOTKEY_PROBE done fired=3`。
  **边界**：①真按键（⌘⌥Space 经 Carbon 到 handler）那段验不了——本机注入不了
  键盘事件（辅助功能授权，与 `T432`/`T439` 同一条边界），探针从 handler 之后
  灌命令码；②键位不可配置，`adapter.h` 热键段写明 C 半写死、无配置 UI
  （要配置键位是新 ABI）；③Windows 空桩、Wayland 无 portal 时为"静默无热键"，
  Linux 的 portal 授权流本机（xvfb）跑不了；④热键只在**进程还活着**时有用——
  `T443` 之后可以靠托盘常驻把壳留着（热键照旧只在覆盖层开出来的进程里注册），
  但**开机自启**没有（要 login item / 自启动那一套，未立项）。
- [x] **托盘常驻**（`T443`，2026-12-01）
  `MOON_SHOT_TRAY=1` 启动时装托盘图标 + 三项菜单（截取 / 设置 / 退出；原生
  菜单里分隔符占一个下标，`tray_menu_index` 把这张表钉成判据）。菜单回调走
  同一段 `tray_action`：截取 = 热键那个 `recapture()`、设置 = 叫回覆盖层并
  开面板、退出 = `App::quit`。**零新 ABI**——`set_tray_icon` /
  `set_tray_menu` 是 `T86⑥` 的平台能力（`packages/platform-services`）。
  常驻语义：保存后 `TRAY_RESIDENT hidden`（藏窗不退出，画布留着给下一次
  框选），Esc 同一条。脚本链（自动保存 / 快照 / 冒烟 / 贴图 / 热键探针 /
  托盘点击探针）一律**不算常驻**，跑完照旧退出——`tray_resident` 的判据
  钉着这条分界，否则 `moon run` 永远不返回。
  **取证**：`MOON_SHOT_DISPLAY=1 MOON_SHOT_TRAY=1 MOON_SHOT_TRAY_CLICK=quit`
  真跑 → `TRAY icon_call=true menu_call=true built=true icon=true menu=true
  items=4 resident=false`（读的是 NSStatusBar 自己的状态）、
  `TRAY_ACTION action=quit`；`..._CLICK=capture` → `TRAY_ACTION action=capture`
  → `HOTKEY_RECAPTURE bytes=1260361 img=2560x1440 disp=1`（重抓的是新一帧）；
  `..._CLICK=settings` → 面板开；`MOON_SHOT_TRAY_SAVE_MS=1200` 常驻链 →
  `saved(fullscreen) 7232487B -> /tmp/...` 之后 `TRAY_RESIDENT hidden`。
  `tray_wbtest.mbt` 5 条纯判据（索引正反/项数/标签/安装条件/常驻分界），
  example 测试 83/83；`bash scripts/abi-symbols.sh` 281×3；
  `node scripts/abi-coverage.js` 无漂移；`moon check --deny-warn` / `moon fmt` 净。
  **边界**：①Linux 在 `T494` 用 StatusNotifierItem + dbusmenu 接上了托盘（非
  KDE/没有 watcher 时才返回 -1），不再"真的没有"；②真点击托盘图标本机验不了
  （辅助功能授权），探针从菜单项回调之后灌；③托盘菜单没有勾选态
  （`set_tray_menu` 的既有限制，整树重设才有新快照）；④`MOON_SHOT_TRAY` 只在
  启动时读一次，运行中改不了。
- [x] **主设置页 + 托盘常驻**（`T469`，2026-12-02）
  用户口径：启动给一页应用首页（所有设置项），托盘同时有图标；关掉主窗口只
  收进托盘（Dock 图标消失），托盘右键「退出」是唯一完全退出。
  **实现**：`main_window.mbt` 新增 `UiMode`（MainPage/ShotPage）+ 纯函数
  `main_window_layout` / `main_window_hit` / `start_mode` / `draw_main_window`；
  一窗两页，`set_mode` 只切窗口形态（frameless/movable/level/尺寸/位置/bg/
  Dock）再重画。`CloseAction::Hide` + Close 订阅摘 Dock 图标；主页面不放退出
  按钮，Esc/右键回主页面。托盘 `T469` 起一律装（`scripted` 除外），
  `MOON_SHOT_TRAY` 退成读数钩子。`MOON_SHOT_START=main|capture` 可显式覆盖
  启动页（探针链默认 capture）。**零新 ABI。**
  **补修（2026-12-02，用户报）**：主设置页上鼠标一移就弹出放大镜——`loupe_bolt`
  的显隐条件只看了 `cursor`/`img`，没看页别；加 `shot.mode is ShotPage` 后主页面
  不再出放大镜。判据：145/145。
  **补修②（2026-12-02，用户报）**：托盘「设置」开出的主窗被前台应用挡住——
  mac `window_show` 只 `makeKeyAndOrderFront:` 不激活进程，后台应用的窗排在
  活跃应用窗口后面。改为进程不活跃时先发 `activateIgnoringOtherApps:` 再上屏
  （`backends/native-macos/adapter_native.m`）；Windows 半不动（后台抢焦点由
  系统拦，无真机证据），GTK 半本来就是 `gtk_window_present`。
  **补修③（2026-12-02，用户报）**：截图页固定顶栏盖住系统菜单栏，改成跟着
  选区走的悬浮面板（纯函数 `hint_panel_layout`：选区外上→外下→内侧，
  没选区锚底部工具条上方；状态文案同行并入面板），geom 判据 5 条，
  moon-shot 150/150。
  **补修④（2026-12-02，用户报）**：全屏/贴底选区时面板与底部工具条重叠——
  布局补两条硬保留带（顶部 34 = 菜单栏带、底部 72 = 工具条带），"下方"与
  "内侧"都不许闯；内侧档在可用带里贴下沿（全屏选区的内侧唯一避得开系统 UI
  的落点）。geom 判据 7 条，moon-shot 152/152。
  **补修⑤（2026-12-02，用户报）**：点「开始截图」后，覆盖窗有时显示的是**另一个
  虚拟桌面**的内容（用户录屏：主设置页在 MOSS 聊天那个 Space，覆盖窗里却是终端
  那个 Space）。机制：抓屏前 `win.hide()`（`orderOut:`）藏掉 Accessory 应用的
  **最后一只可见窗**会让进程失活，macOS 切回上一个活跃应用所在的 Space，随后
  SCK 的显示器过滤器抓的就是那个 Space。修法：mac 的按显示器抓屏把**本进程自己
  的窗**从 `excludingWindows` 里排除（`[sw owningApplication] processID ==
  getpid()`，`backends/native-macos/adapter_native.m`），MoonBit 侧在
  `capture_excludes_own = native_host_platform() == 1 && display_index >= 0`
  时**不藏窗**（`recapture()` 与保存回退两处），窗留在屏上、只从抓屏内容里排除，
  进程保持活跃，抓的就是用户当下这个 Space。Windows/Linux 的抓屏没有"排除自窗"
  这一档，仍按老路藏窗再抓（这两端藏窗不会切虚拟桌面）。`moonui_native_screen_capture`
  （全局矩形那条）**故意不动**：`T425` 判据要抓自己刚上屏的窗来验像素。
  **附带行为变化**：排除的是本进程**所有**窗——贴图窗（`T439`）也在内，截图里
  不再出现自己的贴图（旧行为：贴图留在屏上会被拍进去）。主设置页点「开始截图」
  的口径不变：直接进截图模式、用户自己框选，mac 上全程不藏窗。
  **补修⑥（2026-12-02，用户报）**：主设置页也**不亮 Dock 图标**——托盘常驻的
  应用，Dock 里出现图标反而多余。进程策略从此**始终 Accessory**：启动摘掉、
  `set_mode(MainPage)` 不再翻回 Regular、托盘「设置」不再补图标（三处补图标
  的口全改）。`T466` 的"普通应用形态 = Dock 图标在"只对截图前的旧架构成立，
  T469 常驻之后两页都不占 Dock。
  **补修⑦（2026-12-02，用户报）**：进程已是 Accessory 时再调一次
  `set_dock_visible(false)`（切截图页那次），AppKit 对**同值** policy 重复调用
  仍给 Dock 发变更通知，Dock 把 tile 退场动画重放一遍——Dock 里闪出半大的
  图标（用户截图）。修在 C 侧（`backends/native-macos/adapter_native.m`）：
  `moonui_native_dock_state` 记账，状态没变不下发 `setActivationPolicy:`。
  **补修⑧（2026-12-02，用户报）**：启动时 Dock 图标先亮一下再消失——init 原来
  无条件设 Regular，应用随后调 false 才摘，中间那几帧 Dock 已把图标画出来并
  播了退场动画。修法（**按需选择，不改全局默认**）：init 改读
  `moonui_native_dock_state`，1 设 Regular（默认，另外 20 个示例应用照旧有
  Dock/菜单栏）、0 设 Accessory；`moonui_native_set_dock_visible` 在 init
  **之前**调不再报 -1，只记意图（init 一步选形态，不经过"先亮再摘"）；
  terminate 把意图复位成 1。上层入口是
  `@moonui-app.new_app(dock_visible=false)`——它在 init 前把意图送进去，
  moon-shot 用它，`main` 里 init 后那次 `set_dock_visible(false)` 已删。
  窗口在 Accessory 下照样能成 keyWindow（探针量过）。`T466` 真窗口判据同步
  改：①不表态 init → policy=0；②init 前 false → policy=1、terminate 后复位；
  ③true→false→true 往返钉"真切换仍生效"（盖住补修⑦的同值去重回归）。
  真窗口 `moon test backends/native-macos -f "*T466*"` 1/1 通过（`moon clean`
  后跑）。判据：moon-shot 152/152，`moon check --deny-warn` 净，C 语法净。
  **补修⑩（同日，真机复测翻出，`new_app` 改完之后）**：init 前定好 Accessory，
  启动时图标**照样**出现（lsappinfo 报 `type="Foreground"`）。C 侧临时探针
  （写 `/tmp/dockdbg.txt`，验完即删）定位到**两个**都会把 policy 打回 Regular
  的隐蔽路径：①`[NSApp finishLaunching]` 一次启动里被调了**两次**（
  `new_app` 的 `Backend::init` 一次、`App::run` 再一次），它按 Info.plist
  重算 policy，未打包可执行没有 `LSUIElement` 就落回 Regular；②
  `[NSApp setApplicationIconImage:]`（moon-shot 启动时装应用图标）——Accessory
  进程调它之后下次读 policy 已是 Regular。修法：`finishLaunching` 只跑一次
  （`moonui_native_finished_launching`，terminate 不清），并抽
  `moonui_native_dock_policy_restore()`，在 init、main_steps、set_app_icon 之后
  按意图复原（判据读真实 policy，同值不下发）。真机判据：`lsappinfo info`
  `type="UIElement"`（Accessory），启动过程无图标。`T466` 1/1、新状态测试
  1/1、589/589 全过。
  **证据边界**：C 探针路径是临时加的，已从工作树删除；`after finishLaunching
  policy=1` → `policy=0` 与 `set_app_icon policy=1→0` 两组读数见本机验证。
  **证据边界**：录屏帧确认了"覆盖窗与主页面不在同一 Space"；"藏最后一只窗→
  进程失活→切 Space"是推断，未插桩；bug 是间歇性的（"有的时候"），真机复跑
  待用户确认。判据：moon-shot 152/152，`moon check --deny-warn` 净，C 语法净。
  **同日补**：独立图标 `assets/logo/moonshot.{png,ico}`（`moonshot_draw.js`
  自绘），Dock/任务栏与托盘用同一枚；`logo-check.js` 有逐像素对拍。
  **订正**：`T466` 的"mac 必须建窗前调 `set_dock_visible`"被 `dt3` 实测推翻
  （Regular↔Accessory 往返三次、policy 逐次 0/1/0、窗始终可 key），注释已改。
  **判据**：`main_window_wbtest.mbt` 4 条 + `tray_wbtest.mbt` 改签名后的分界
  判据（moon-shot 自身 145/145）；`moon test packages/moonui
  examples/moon-shot-native` 582/582；
  `moon check --deny-warn` 全净；detlint 0/0；ABI 284×3。
  **证据边界**：真机目视（关窗后 Dock 图标消失、托盘「退出」才退出）待机器
  解锁空闲后补跑。
  **补修⑨（2026-12-04，用户改口径）**：Dock 图标回到"跟主窗口走"——主设置页
  可见时亮，**只有**关掉主窗口收进托盘时摘，托盘「设置」或截图页 Esc 返回时
  补回。启动改成默认 `new_app()`（`dock_visible=true`，不再在 init 前声明
  Accessory）；关窗那条 `set_dock_visible(false)` 保留，`exit_capture` 里补
  `set_dock_visible(true)`，托盘「设置」读数从 `dock=hidden` 改为
  `dock=visible`。进入截图层（覆盖窗显示、主窗仍在）不摘图标——用户口径是
  "只有关闭主界面才摘"。
- [x] **两窗改造：主设置窗 + 截图覆盖窗**（`T470`，2026-12-02）
  用户口径：截图时主界面不该消失——Snow Shot 用快捷键截图能拍到它自己的主
  界面，moon-shot 也要一样（"就当做一个其它普通应用处理"）。`T469` 的一窗两页
  架构做不到：切页把同一只窗改成整屏，主页面必然没了；而且
  `screen_capture_display` 排除本进程**全部**窗（补修⑤），就算窗留着也拍不到。
  **实现**：`main.mbt` 建两只窗——`win_main`（普通窗、标题栏、可拖、
  `CloseAction::Hide`、常驻）与 `win_shot`（无边框、level 2、整屏、启动时只建
  不显）。绘图面拆成两只：`face`（截图页 + 全部画布手势）挂覆盖窗，新增
  `main_face`（`draw_main_window`）挂主窗，事件处理器各自独立——设置页的点击
  不再需要在画布处理器开头先判页别。`set_mode` 拆成 `enter_capture()` /
  `exit_capture()`，只切显隐；`finish` / Esc / 右键 / 托盘「设置」走
  `exit_capture`，托盘「截取」与全局热键走 `enter_capture`（热键在主页面上也
  能直接开抓）。IME 代理全部改挂 `win_shot.handle()`（文字工具只在截图页）。
  **新 ABI**：`moonui_native_screen_capture_display_excluding_window(index, x,
  y, w, h, which)` —— 只把 `which` 这一只窗从 `excludingWindows` 摘掉，其余
  本进程窗（主设置窗、贴图窗）照常拍进画面。mac 按 `CGWindowID`
  （`NSWindow.windowNumber` 与 `SCWindow.windowID` 同一编号）比对；Windows /
  Linux 的抓屏没有排除档，返回空包（诚实缺席），调用方走"藏覆盖窗 → 等
  180ms → 抓 → 叫回来"的老路。老 ABI 与全局矩形那条**都不动**（`T425` 判据
  依赖后者拍自己的窗）。
  **行为变化**：①截图里现在能看到主设置窗和自己的贴图窗（用户明确要"贴图窗也
  出现在截图里"）；②`probe` / `MOON_SHOT_START` 仍可进截图层，那种启动只亮
  覆盖窗；③`MOON_SHOT_SMOKE_MS` 的读数改读覆盖窗（content / frameless /
  movable / position），老读数读的是那只唯一的窗。
  **判据**：`moon test examples/moon-shot-native` 152/152；`moon check
  --deny-warn` 净；`clang -fsyntax-only`（mac adapter）净。
  **证据边界**：真机目视（点「开始截图」后主设置窗留在屏上、且出现在抓到的
  底图里）待机器解锁空闲后补跑；Windows / Linux 的"藏覆盖窗"老路本轮未改，
  只有编译期通过。
- [x] **选区换窗没有过渡，框是瞬移的**（`T472`，2026-12-02）
  用户报：悬停自动框选从一只窗切到另一只窗时，框选框直接跳过去，要一段过渡。
  **实现**：几何全在 `geom.mbt` 的纯函数里——`ease_out_cubic`（三次缓出，
  起步快收尾慢，与系统窗口动画同手感）、`rect_lerp`（**逐边**插值；插中心 +
  插尺寸的中间帧会飘到两窗之间的空地上）、`rects_close`（0.5pt 容差，同一只窗
  每 60ms 重命中时不许反复重启过渡）、`RectAnim`（`from`/`to`/`start_ms`/
  `dur_ms` + `progress`/`at`/`done`，`dur_ms <= 0` 视为瞬间完成，不发生除零）。
  `Shot` 新增 `mut anim : RectAnim?`；`rect` 始终是**终点**——命中、保存、标注
  坐标全按它算，过渡只改绘制，所以过渡途中按下鼠标不会框住幻影位置。
  `paint` 里多算一个 `shown`（有过渡时按当前时刻插值），选区的暗化层、描边、
  尺寸角标、八个手柄、提示面板落点（`hint_panel_layout` 的 `sel`）全部读它。
  悬停分支在 `!rects_close(shot.rect, next, 0.5)` 时 `start_rect_anim(next)`
  （150ms / 15ms 一拍，专用 `@moonui.Ticker()`——`post_animation` 在同一只
  ticker 上只认一条链，共用会挤掉自动保存那条）；从"没有选区"到"有选区"直接就
  位不起过渡（起点若取零尺寸框会从屏幕左上角飞来，太远）。用户按下鼠标
  （`shot.auto = false` 那条）、光标移到没有窗口的地方、`enter_capture` 换底图，
  三处都把 `anim` 置 `None`。
  **判据**：`moon test examples/moon-shot-native` 156/156（新增 4 条：缓出端点/
  中点/越界夹取、矩形插值端点/中间帧夹在两端/归一性/外插夹取、近似相等的容差
  边界、过渡按时长走满并精确落位 + 坏时长不卡死 + 时间戳回绕）；`moon test`
  core 清单 822/822；`moon check --deny-warn` 净；`moon fmt` 净。
  **证据边界**：手感（150ms 是长是短、缓出够不够"吸住"）只能真机目视；本机
  注入不了真鼠标，`MOON_SHOT_DEMO_HOVER` 探针一次落一帧，拍不到过渡中间帧。
- [x] **选区过渡动画卡（帧内光栅太贵）**（`T473`，2026-12-02）
  用户报：`T472` 的过渡"很卡，也或者是动画的时候帧率低"。分帧量出来的原因
  不是节奏（8ms 唤醒 / 15ms 一拍本来够），是**每帧整屏重画太贵**：截图页每帧
  铺四条 alpha=150 的全屏暗化矩形，CG 的 alpha 混合在 5120×2880 上 15~17ms/帧，
  而 Chrome 一路的帧预算只有 16.7ms。
  **实现**（全在 `backends/native-macos/adapter_native.m`）：`moonui_canvas_fill_rect`
  对 `radius<=0` 的直角填充走整型 source-over 直写 CG 位图，逐位与 CG 的量化
  同口径（四舍五入 `(v*ia+127)/255`）；混合系数做成 256 项查表（`-O0` 下逐像素
  4 次整数除法是第二主因）；纯写段用 libc `memset_pattern4`（SIMD，`-O0` 下
  自写循环在 5K 全屏上要 8ms）。开关是"帧开头连续的一串直角填充"——任何
  clip/投影/平移/文字/描边等非快路径绘制都置 0 且本帧不再回来。每行记已画的
  x 区间 `[lo,hi)`，只有真正相交的一截才混合（暗化层左右两带共用行、互不
  重叠，整行脏标记会让 170 万像素走混合）。`begin_frame` 同尺寸时复用位图与
  context，只清零缓冲（原来每帧 calloc 59MB + 首触缺页 2.7ms/帧），并弹空
  gstate 栈 + 归正 CTM。
  **量**（5K 暗化层四块，预热后 40 帧均值）：快路径 1.35ms vs CG 15.3ms；
  整帧单块全屏 0.98ms vs 15.5ms；空帧 0.23ms。
  **判据**：`moon test backends/native-macos` 逐字节一致性两条（叠层集合新增
  "同一批行两段互不相交 + 随后跨两者"的用例）+ 投影/裁剪/平移自动让开一条；
  `bash scripts/test-local.sh` 除 T466 那条与本次无关的既有失败外全绿。
  **证据边界**：动画是否"顺"只能真机目视；本机帧时间靠 `native_time_ms` 在
  `moon test` 里手工计时，没有真窗口的 vsync 数据。
- [x] **`T474` 的"粘住"判据把悬停自动框选整个废掉了**（`T475`，2026-12-03）
  用户报：`ceaa2b5` 之后"鼠标移动到窗口上，根本不会自动框选对应窗口了"
  （录屏 `SnowShot_Video_2026-12-03_09-43-01.mp4`）。
  **根因**：`T474` 的第一版 `hover_stick` 只判"光标还在当前框里就保持"
  （`h.contains(x, y)` → `None`）。进入截图页时光标恰好停在终端窗上，而这只窗
  几乎铺满整屏、边框在屏外，第一拍就把选区设成它；此后光标永远落在框内，**每一只**
  内层窗候选（主设置窗、编辑器、浏览器…）都被判成"抖动"丢掉，自动框选从建立那一刻
  起就再没换过窗。判据把"光标没动"和"列表给了外层窗"混成了一个条件。
  **实现**：判据收紧成两个条件**同时**成立才保持——`h.contains(x, y) &&
  rect_encloses(cand, h, 0.5)`（新增纯函数 `rect_encloses(outer, inner, eps)`，
  与 `rects_close` 同一档 0.5pt 容差，相等也算包住）。只有"候选把当前框整个包住"
  这一种形状会被当成外层窗抖动挡掉；内层窗、光标出框、部分重叠、同一窗重复命中
  （亚像素）一律接受。状态栏文案与 60ms/250ms 节流口径不动。
  **证据**（`/tmp/flick2` 仓外取证，414 帧）：①精确 `0x4C9AFF` 像素数为 0 的帧
  占 100%——选区**边框从未画出来**；②左侧区域亮度恒 37.5——压暗层也没起来；
  画面上只剩放大镜小面的蓝框与红心；③状态栏全文只有"拖角/边调整 · 拖内部平移"，
  没有 `窗口：…`——自动框选一次都没建立过。三条互相印证：不是框画错位置，是候选
  永远被拒。
  **判据**：`geom_wbtest.mbt`「悬停只挡外层窗抖动，其余方向照收」一条覆盖 9 种形状
  （无框直接接受 / 外层窗保持 / 同一窗亚像素保持 / 内层窗接受 / 光标出框接受 /
  部分重叠接受 / 容差边界 / 不相交的两组 `rect_encloses`）；三条负控制实测变红后
  恢复——恒接受 → `outer is None` 红（928 行）、只判 `contains` → `into_inner` /
  `into_small` 红（940/943 行，正是用户报的那个回归）、只判 `rect_encloses` →
  `outward` 红（947 行）。`moon test examples/moon-shot-native` 158/158；
  core 清单 native 822/822、wasm 799/799；`moon check --deny-warn` 净；
  `moon info && moon fmt` 后 `.mbti` 只多 `rect_encloses` 一条导出。
  **证据边界**：真机目视复验待补（本机锁屏，`backends/native-macos` 那 5 条按
  `docs/build-and-environment.md:76` 仍必红）；Windows / Linux 未跑。
- [x] **悬停自动框选在重叠窗之间反复闪框**（`T474`，2026-12-03）
  用户报：录屏 `SnowShot_Video_2026-12-02_22-31-47.mp4` 第 12~15 秒，框选每
  秒闪 2~3 次。逐帧量出来不是"画错了"，是**框在两只窗之间来回换**：选区矩形
  在 `787,300..1132,747`（主设置窗"Moon Shot"）与 `74,91..1531,876`（背后
  整块终端窗）之间每 0.3~0.5s 交替，每段夹 1~2 帧过渡框。
  **根因**：光标停在主设置窗上，而这只窗压在终端窗中间——两个矩形都包含光标。
  `T471` 每 250ms 重枚举一次 `shot.windows`，`hit_window` 取 z 序列表里**第一个**
  包含点的窗；重枚举的 z 序在"设置窗 ↔ 背后终端窗"之间有抖动，命中的窗就跟着
  翻。悬停分支没有任何"粘住"保护，每翻一次就 `start_rect_anim` 重启 100ms 过渡
  （`T472`），于是每次翻转同时叠加一次过渡残影。另有一处二级缺陷：过渡进行中
  `shot.rect` 还是**旧值**，原逻辑拿 `shot.rect` 去 `rects_close`，与"动画终点"
  口径不一致，也会每 60ms 误判换窗、反复重启过渡。
  **证据**（`/tmp/flick` 仓外取证，`ffmpeg` 抽 151 帧 + C 工具）：①`cols2.c`
  按 `b>110 && b-r>38 && b-g>25` 提蓝框像素，逐帧给出上述两组矩形的交替时间线；
  ②闪烁期间终端日志没有 `MODE capture` / `MODE main` / `ESC back-to-main`，
  排除进出截图层；③`cur2.c` 用 NCC 模板匹配光标宏，光标始终在 `920,505~927,519`
  附近不动，排除鼠标移动；④静态采样 `CGWindowListCopyWindowInfo` 的 z 序是稳定
  的（上轮 `zord.m`/`ptorder.m`），所以问题在"重枚举节奏 + 取首项"的语义，不在
  系统列表本身。
  **实现**：`geom.mbt` 新增两个纯函数——`hover_stick(held, cand, x, y)`（第一版
  判据是"光标还在当前框内就返回 `None` = 不换窗"；**这条太紧，当天即被 `T475`
  改成 `contains && rect_encloses`**）与 `hover_release(held, x, y)`
  （未命中时光标仍在框内就**不**撤销选区，避免"闪一下没"）。`main.mbt` 悬停分支
  把比较口径统一成 `cur`（有过渡看 `anim.to`，否则看 `shot.rect`），只有
  `hover_stick` 放行才起过渡；状态栏文案也只在**接受**候选时更新，避免出现
  "框住设置窗、文案说终端"。
  **判据**：`geom_wbtest.mbt` 两条——`hover_stick`（当时的用例："无框直接接受 /
  在框内保持 / 出框才换"，`T475` 已整条换成九种形状的版本）、`hover_release`
  （无框放行 / 在框内不撤 / 出框撤），注释里写明负控制；两条负控制都实测变红后恢复
  （把 `hover_stick` 改成恒 `None`、把 `hover_release` 改成恒 `true`，各红 1 条）。
  `moon test examples/moon-shot-native` 158/158；core 清单
  822/822、`native-common` 48/48、其余门禁静态检查全绿；`moon check --deny-warn`
  净；`moon info && moon fmt` 后 `.mbti` 只多这两条导出。
  **证据边界**：①真机目视复验待补——取样时本机屏幕已锁（`lsappinfo` 前台是
  `loginwindow`），`moon test backends/native-macos` 有 5 条既有红（`T466`/
  `T110`/`T129`/`T210`/`T359①`），按 `docs/build-and-environment.md:76` 属锁屏
  必红那批，解锁后需重跑确认；②取证期间还量到一个 `250,137..1441,844` 的"虚拟
  框"，其来源（快路径/动画残影/自绘覆盖层）没有坐实，本次修复不依赖它；
  ③Windows / Linux 未跑。
  **后续**：这条的 `hover_stick` 判据（只判"光标在框内"）过紧，当天就把自动框选
  整个废掉了，见上一条 `T475`；现在的判据是 `contains && rect_encloses`。
- [x] **悬停框选框不到自己的主设置窗**（`T471`，2026-12-02）
  用户报：截图时鼠标移到 moon-shot 主界面，选框不切过去，别的窗口都正常。
  两个原因叠在一起：①`moonui_native_window_list` 过滤的是"本进程**全部**窗"
  （`T436` 的原意只是滤掉整屏覆盖窗，否则悬停永远命中自己），于是主设置窗
  也跟着被滤了；②`shot.windows` 只在 `main` 启动时枚举一次，那时两只窗还没
  建，之后不刷新（拖窗 / 换 Space 之后矩形也会过期）。
  **实现**：新 ABI `moonui_native_window_list_excluding_window(which)`——打包
  布局、坐标系、z 序与 `moonui_native_window_list` 逐字节相同，唯一区别是本
  进程的窗只排除 `which`（mac 按 `CGWindowID`，Windows 按 `HWND` 比对），
  句柄无效时退回全排除。老 ABI 不动（它的"只看外部窗"语义是窗口截图命中与
  取证枚举要的）。moon-shot 侧 `shot.windows` 改可变、新增 `winref_ms`，
  `refresh_windows()` 在 `enter_capture` 里查一次、悬停期间按 250ms 慢节流
  重查（与 60ms 的指针命中节流分开）；`MOON_SHOT_DEMO_HOVER` 探针自己先查
  一次（启动时列表是空的）。
  **判据**：`moon test packages/moonui examples/moon-shot-native
  backends/native-common` 589/589；`moon check --deny-warn` 净；`clang
  -fsyntax-only`（mac adapter）净；`scripts/abi-symbols.sh` 286 × 3 端；abi
  覆盖率棘轮已 `--update`（新符号一个）。
  **证据边界**：真机目视（鼠标移到主设置窗上，选框跟着贴上去）待补跑；
  Windows / Linux 只过了编译期。
- [x] **设置面板**（`T442`，2026-12-01）
  快捷键、保存目录、默认标注样式、主题。
  新文件 `settings.mbt`：`Settings`（save_dir / color / width / theme）+ 纯函数
  `parse` / `to_text` / `settings_layout` / `settings_hit` / `settings_cycle`，
  逐行 `key=value` 存档（坏值落默认、未知键忽略、值里允许再有 `=`），落点
  `MOON_SHOT_SETTINGS` 或 `~/.moon-shot.conf`——**家目录一级文件**，因为框架
  只有读写没有 `mkdir`，`~/Library/Application Support` 那条会写失败。
  UI：`,` 开/关面板（`Esc` / 点面板外也关），4 行，点一行轮换；颜色/线宽/主题
  当场写盘并生效，**保存目录那行只回显**（目录框是三端各一条 ABI，纯 MoonBit
  约束下不做）。主题只换界面色（`chrome(Theme)`：顶栏/工具条/样式面板/保存
  提示条），标注色与图上像素不动；默认深色与 `T427` 原值逐位相同，不设文件时
  外观零变化。`save_dir` 生效序：`MOON_SHOT_SAVE_DIR` > 设置文件 > `~/Desktop`
  （环境变量排最前，判据/CI 才不会被一次真跑永久改掉）。**无新 ABI。**
  **取证**：`MOON_SHOT_DEMO_SETTINGS=1` 开面板离屏快照（浅色主题真跑，面板
  白底 244,246,249、顶栏 225,230,234）；`MOON_SHOT_DEMO_SETTINGS_CLICK=<行>`
  走同一段 `settings_cycle` + `persist_settings`，真跑
  `SETTINGS row=3 color=0 width=1 theme=浅色 -> /tmp/moon-shot-test.conf`
  且文件确实写成 `theme=light`；设置里的 `save_dir=/tmp/shot-out` 真跑落盘到
  `/tmp/shot-out/MoonShot_2026-12-01_11-51-00.png`，再叠
  `MOON_SHOT_SAVE_DIR=/tmp/shot-env` 时改落 `/tmp/shot-env`（优先序生效）。
  `settings_wbtest.mbt` 9 条判据（空文本/全读/坏值/值含等号/往返/布局/
  命中/轮换/n=0），example 测试 78/78。
  **边界**：①快捷键不可配置——键位在 C 半与事件分支里写死，改成可配置要新
  ABI（键盘映射表）+ 冲突检测，本版不做；②保存目录不能在面板里改（同上，
  缺目录框 ABI），行尾回显当前值、状态栏给出设置文件路径；③面板是鼠标点行
  切换，没有键盘导航（Tab/回车），真按键本机也验不了（辅助功能授权）。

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

## T486 全局截屏快捷键（可配置，默认空）

- **需求**：全局截屏热键要能设，**默认空 = 不注册**。原来是
  `set_global_hotkeys` 的三枚固定键（⌘⌥Space / ⌘⌥← / ⌘⌥→，播放器示例的键位）：
  不可配，而且截图工具顺手劫持 ⌘⌥←/→ 不对。
- **新 ABI**：`moonui_native_hotkey_bind(fn, closure, chord, len, code)`——只装
  chord 这一枚，按下把 code 投回调，空串撤掉。返回 0 / -1 解析不出 / -2 未初始化
  / -3 被占 / -4 平台缺席。三端：mac Carbon（注册号 200，与固定三键共用事件
  handler，HIToolbox 物理键码表 60 颗），Windows / Linux 缺席 -4（Linux portal 的
  `BindShortcuts` 是"授权会话 + id"另一条交互，不硬凑）。
- **MoonBit**：`Settings.hotkey`（`hotkey=` 行，默认空）；主页第 6 行「全局截屏
  快捷键」点进捕获态（Esc 取消 / Delete 清除 / 其余组合装上，至少一个 ⌘/⌃/⌥）；
  启动按设置装，换键失败把旧键装回来（C 半装新键前先撤旧的）。
- **判据**：`keymap_wbtest`（规范序 / 别名 / 拒收 / 显示）、`settings_wbtest`
  （往返 + 默认空）、`main_window_wbtest`（6 行 + Row(5) 命中）、`moon test`
  221/221；`abi-symbols` 300 个声明三端全有定义；`abi-coverage` 基线
  mac real +1 / windows absent +1 / linux absent +1；`mock-gtk` 688 项；
  `gtk4-sysroot` 两套最低口径。
- **边界**：Windows 没有自定义全局热键（设置页如实报「本平台暂不支持」，不假装
  成功）；Linux 由 `T495` 接上 GlobalShortcuts portal（异步授权，portal 不在回
  -3）；Carbon 热键不需要辅助功能授权，但组合被占会回 -3 并在状态行提示；探针
  `MOON_SHOT_HOTKEY_PROBE` 在没配热键时临时借 ⌘⌥Space 装一枚，只在探针进程里生效。

---

## T487 重进截图层带出上一次的涂鸦

- **现象**（真机）：画了几个箭头/矩形后按 Esc 回主设置页，再点「开始截图」，
  上一次的标注又画在底图上了。
- **根因**：`enter_capture` 只切模式 + `recapture()` 重抓底图，**没有清会话
  状态**；`shot.hist` 是 `Shot` 上的长期字段，`load_image`（换底图）会重建它，
  但"重进截图层"这条路没走 `load_image`。
- **修法**：`enter_capture` 里统一清干净——历史、正在画的、选中集、框选预览、
  气泡、文字编辑、手势、选区、`saved`/`baked` 与各面板开关；工具与样式
  （用户偏好）保留。只在**进图层**清，不在 `recapture` 里清：截图层内的
  重抓（全局热键）仍按原样保留标注。
- **判据**：`moon check --deny-warn` + `moon test` 221/221；真机按
  "涂鸦 → Esc → 再开始截图" 应看到干净底图。

---

## T488 双击选区内部复制到剪贴板

- **需求**：框选完成后，双击选区内部直接把这张（含标注）复制到剪贴板。
- **判据**：框架本来就有 `@moonui.DoubleClick` 事件（mac 第二击 `clickCount==2`
  只产这条、不再产 `MouseDown`），第一版自己按时间+位移判，结果和框架的
  DoubleClick 撞车、被既有"双击选整屏"吃掉——真机看到的就是"双击变全屏框选"。
  现在直接用框架事件：`DoubleClick` 只带目标不带坐标，所以用第一击 `MouseDown`
  记下的 `down_pos` 判是否在选区 **Body**（不含手柄）；在就 `copy_now()` +
  回主设置页，不在就保持原行为（双击选整屏）。
- **不抢面板/工具条**：判定在 `DoubleClick` 分支里，命中选区 Body 才复制；
  其余位置仍是"选整屏"。
- **判据**：`moon test` 221/221；真机"框选 → 双击框内"应复制并回主页，
  "双击框外"仍是选整屏。

---

## T489 录屏帧带上鼠标指针

- **现象**（真机）：录出来的视频看不到鼠标，看的人不知道操作落在哪。
- **根因**：`moonui_native_screen_capture_display_impl` 的
  `SCStreamConfiguration` 写死 `setShowsCursor:NO`（当初写给静态截图的口径）。
- **修法**：`impl` 加一个 `show_cursor` 参数；`..._display_scaled`（录屏抓帧）
  传 1，`..._display` 与 `..._excluding_window`（静态截图）传 0——存盘图与
  放大镜取色不该多一个指针。SCK 的 `showsCursor` 在 `SCScreenshotManager`
  这条上同样生效（Apple 文档：截图配置里的 `showsCursor` 决定指针是否出现）。
- **判据**：录一段带鼠标移动的 MP4，逐帧应能看到指针；静态截图与保存的 PNG
  不应有指针。

---

## T490 GIF 录屏整屏偏色（蓝被压没）

- **现象**（真机）：GIF 与同一时刻 MP4 首帧对比，深色区域整体发黄/发橄榄。
- **定位**：按区域取样——终端深蓝灰底 MP4 是 (51,52,60)，GIF 变成
  (43,43,10)；卡片白 (233,235,240) vs (241,242,243) 反而接近。说明不是通道
  顺序，是 **3-3-2 调色板的蓝只有 4 档**（bucket 边界 0/64/128/192）：60 落
  0 档、还原成 0，整屏蓝没了。
- **修法**：调色板换 6×6×6（Web Safe 216 色，每通道 6 档最近取整
  `(v*5+127)/255`，中心值 `k*51`）。同一像素落回 (51,51,51)；单通道最大误差
  从 64 降到 25.5。216 项之外填黑不用。
- **判据**：`gif_wbtest` 钉住 216 色互逆、深蓝灰落中性档；真机重录 GIF 与
  MP4 首帧同区域取样应接近。

---

## T491 截图 / 录屏是否包含鼠标指针（两个配置项）

- **需求**：截图与录屏各一个开关，默认「截图不带指针、录屏带指针」。
- **ABI**：新增 `moonui_native_screen_capture_cursor(int on)`——进程级全局开关，
  只影响之后拍到的帧，不改已经拍到的。mac 实装（`SCStreamConfiguration` 的
  `showsCursor`，三条抓屏入口统一读这颗全局值）；Windows / Linux 的抓屏本就
  不合成指针，缺席返回 `-2`，调用方忽略。
- **设置**：`~/.moon-shot.conf` 增 `shot_cursor=off`、`rec_cursor=on`（on/off、
  1/0、true/false 都认）。默认值钉在 `Settings::default`：截图 false、录屏 true。
- **下发点**：启动按 `shot_cursor` 设一次；`recapture()` 与保存前重抓按
  `shot_cursor` 设；起录按 `rec_cursor` 设；停录切回 `shot_cursor`。
- **UI**：主设置页从 6 行扩到 8 行，新增第 7/8 行「截图包含鼠标」「录屏包含
  鼠标」，右侧 44×24 开关，整行可点。行高从 46 收到 44，默认窗高（560）正好
  放得下整页。
- **滚动**：窗口再矮就放不下整页——补主页面滚动。`main_window_layout` 接受
  `scroll_y` 并夹在 `main_window_max_scroll` 内，画与命中共用同一份坐标。
  滚轮**报的是自绘面**（`T143`：`native_mouse_target` 认出窗口时 `target` 为空，
  第二本账 `owner` 把命中的自绘面顶上来），所以 `Scroll` 订在 `main_face` 的
  `on_any` 上，而不是窗口——第一版订窗口收不到，是实测踩到的坑。
- **滚动条**：右侧 4pt 细条 + 32pt 起步的滑块；抓取区放宽到右侧 16pt，按下
  即进拖动会话（`MouseMove` 把滑块中心跟到指针、`MouseUp` 收会话），拖动
  映射与绘制共用 `main_scroll_metrics` / `main_scroll_thumb`。窗口放大到放得下
  时忽略 scroll、恢复居中，右边缘也不再拦点击。
- **判据**：`moon test` 221/221（设置往返含两字段、主页面 8 行与 Row(6)/Row(7)
  命中）；真机截一张应看不到指针、录一段应看得到，改开关后互换。

---

## T492 KWin 窗口枚举：缩放口径与层级过滤（2026-12-05）

- **现象**（真机，Plasma 6 / 125%）：悬停自动框选在空地画出一个 960×540 的框，
  贴在屏幕左上角，不对应任何可见应用窗。
- **根因①（缩放口径不同源）**：KWin 的 `frameGeometry` 是**逻辑坐标**（整屏窗
  报 1536×864），C 侧按主屏分数缩放 1.25 打包成物理像素（`moonui_kwin_pack`）。
  example 的 `sys_scale` 却取 `native_system_dpi()`，Linux 走整数
  `gdk_monitor_get_scale_factor`，125% 报 2；`relocate_window_list` 因此把每个
  候选窗按 `1.25/2` 缩成 62.5%，命中测试也只在窗口左上 62.5% 生效。
  `1536×864 × 0.625 = 960×540`，与真机截图一致。
- **根因②（层级）**：KWin 脚本只过滤 `minimized` / `desktopWindow`。Quickshell
  （`qs`）的全屏覆盖层是 `normalWindow=1`、`layer=9`、`skipTaskbar=1`、
  `onAllDesktops=1`，被当成普通窗且 z 序最上，悬停时先命中它——所以框出来的是
  壳层，不是用户看得见的应用窗。
- **修法**：① `sys_scale` 改为优先取 `display_list` 里 `is_main` 的
  `scale_pm/1000`（与窗口列表打包、抓屏同一口径），枚举缺席才退回 DPI；②
  KWin 脚本增加 `hidden` / `dock` / `normalWindow||dialog` / `skipTaskbar` /
  `layer ∈ {2,3,5}` 过滤（5 = 活动全屏窗，也是可选的应用窗）。顺带把文件头
  “frameGeometry 是物理像素”的旧实测结论改成逻辑坐标。
- **判据**：`moon check --deny-warn` 通过；`moon test examples/moon-shot-native`
  224/224；真机 `GDK_BACKEND=wayland MOON_SHOT_DEMO_WINDOWS=1` 剩 3 条真应用窗
  （Quickshell 覆盖层 / 面板 / Xwayland 桥全部消失），坐标已是物理像素
  （Konsole 226,93 → 283,116，Trae 48,35 → 60,44）。悬停应命中可见应用窗，
  选区与窗框对齐。

---

## T493 主设置窗能被悬停框选（Linux/KWin 只排除覆盖窗）（2026-12-05）

- **现象**（真机，`T492` 修完后）：其他应用的窗口悬停能框上，Moon Shot 自己的
  主设置窗框不上。
- **根因**：Linux 的 `moonui_native_window_list_excluding_window` 把 `which`
  直接 `(void)` 掉，按 `pid == 本进程` 排除**全部**自建窗；而 mac/Windows 只按
  传进来的窗口身份排除覆盖窗。主设置窗因此永远进不了候选列表。
- **修法**：C 侧从 `which`（GtkWindow）读标题，打包时只排除「同 pid 且标题等于
  覆盖窗标题」的那一只；拿不到标题才退回“本进程全排除”。覆盖窗标题
  `Moon Shot Capture`、主设置窗 `Moon Shot` 不同，所以主设置窗与贴图窗照常参与
  悬停（与 mac 的 NSWindow 身份排除对齐，`T471`）。
- **层级**：覆盖窗实测是 `layer=5`（活动全屏），KWin 脚本的层级过滤补上 5，
  否则其他应用的活动全屏窗也会被漏掉；覆盖窗本身由 pid + 标题排除。
- **判据**：`moon check --deny-warn` + `moon test examples/moon-shot-native`
  224/224；`MOON_SHOT_START=capture MOON_SHOT_DEMO_HOVER=1450,800` 应
  `HOVER miss`（覆盖窗没漏进来），`=768,412` 应命中背后真实应用窗；真机从主
  页面点「开始截图」后，悬停主设置窗所在区域应框到 `Moon Shot`。

---

## T494 Linux 托盘：StatusNotifierItem + dbusmenu（2026-12-05）

- **背景**：`T443` 边界①——GTK4 没有托盘 API，Linux 半 `tray_set_icon` /
  `tray_set_menu` 一直返回 -1，主窗口关掉后没有入口能叫回来。
- **实现**（`backends/native-linux/tray_gtk.inc`，走 adapter.h 既有 ABI，
  零新符号）：
  - session bus 上注册 `/StatusNotifierItem`（`org.kde.StatusNotifierItem`）
    与 `/MenuBar`（`com.canonical.dbusmenu`），用对象路径向
    `org.kde.StatusNotifierWatcher.RegisterStatusNotifierItem` 注册；
  - 图标读 `<stem>.png`，缩成 32×32，转成网络字节序 ARGB32 写 `IconPixmap`；
  - 菜单解析 `ffi.mbt` 的 `menu_tree` 字节包；Core id（从 0 起）偏 1 转成
    dbusmenu id（0 留给根节点），分隔符/子菜单用合成 id；`Event(clicked)`
    回原 Core id，仍走 `menu_click_semantics`；
  - `ItemIsMenu=true`：左键由桌面壳弹 dbusmenu；`probe` 读
    built / icon / menu / 顶层项数四个位。
- **判据**（真机 KDE Plasma 6 / Wayland）：`TRAY icon_call=true
  menu_call=true built=true icon=true menu=true items=4`；watcher 的
  `RegisteredStatusNotifierItems` 出现 `:1.x/StatusNotifierItem`；
  `GetLayout(0,-1,[])` 回 revision 2 + 4 个子项（截取/设置/分隔符/退出）；
  `Event(2, "clicked", ...)` → `TRAY_ACTION action=settings`。
- **边界**：非 KDE/没有 StatusNotifierWatcher 的桌面仍返回 -1；图标按
  32×32 单尺寸交给宿主缩放。

---

## T495 Linux 自定义全局热键：独立 GlobalShortcuts portal 会话（2026-12-05）

- **背景**：`T486` 只在 mac 落地；Linux `hotkey_bind` 一直按缺席表回 -4，设置页
  只能报「本平台暂不支持」。Linux 固定三键（`T308`）已走 portal，缺的是自定义
  一枚的会话与 chord 映射。
- **实现**（`backends/native-linux/hotkeys_gtk.inc`，走既有 ABI，零新符号）：
  - portal 一个会话只能 `BindShortcuts` 一次，所以自定义键另开独立会话，不与
    固定三键挤；
  - chord 按桌面转 `preferred-trigger`：KDE 用 XDG shortcuts spec（`LOGO`/
    `CTRL`/`ALT`/`SHIFT` + xkb keysym，`cmd`→LOGO/Super），GNOME 等用 GTK
    accelerator；
  - 空串关会话撤键；换键先关旧会话再开新会话（可能重新弹授权框）；
  - 解析器在生成器的 prelude 里（纯逻辑，假头构建也真跑），生成器把
    `hotkey_bind` 从 `ABSENT` 表移除，`adapter.h` / `ffi.mbt` 段注同步。
- **启动**：`scripts/run-moon-shot-linux.sh` 临时装 `moonshot.desktop` 并用
  `systemd-run --user --scope --unit=app-moonshot-<rand>` 启动，退出还原；
  `--dry-run` 只验命令与清理。从 Trae 终端直跑仍是 -3（portal 的 host app id
  规则，预期），不要用它判断实现是否装好。
- **判据**：mock 第 26 组 33 项 chord 解析；canvas 自检 `t_hotkeys` 新增自定义键
  边界（-1 / 0 / portal 缺席 -3 + 闭包配平 / probe 仍 -1）；静态闸新增 2 条；
  `moon check --deny-warn`、`moon test examples/moon-shot-native` 224/224、
  `mock-gtk` / `abi-symbols` / `gc-sections` 过。真机 KDE 在 Trae 终端（Chromium
  app scope、无 `moonshot.desktop`）跑 `MOON_SHOT_HOTKEY_PROBE=1`，portal 明确回
  `NotAllowed: An app id is required`，`hotkey_bind` 回 -3 并在 stderr 打出原因；
  真授权/真按键要从桌面菜单（app scope + `.desktop`）启动后人工点同意并按键复验。
- **边界**：portal 不在（xvfb / 无 GlobalShortcuts 桌面）→ -3；KDE 终端直跑缺
  host app id 也回 -3（先落 `.desktop` 或从菜单启动）；授权对话框的「组合被占」
  异步裁决，`hotkey_bind` 同步只回 0（已请求）；用户可在系统对话框里改键，应用侧
  仍显示原 chord；Windows 仍 -4。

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
