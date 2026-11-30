# `snow-shot-native` 长期待办

复刻 [snow-shot](https://github.com/mg-chao/snow-shot) 的 MoonUI 三端（macOS / Windows / Linux-Wayland）
截图工具。上游只支持 Windows + macOS 15+，本 example 是超集：Linux 只做 Wayland（用户已裁决，
X11 明确不做，诚实缺席）。

口径：
- `[x]` = 已落地并有判据或真跑证据；`[ ]` = 未做。
- 每项末尾标「证据」：本机 mac 能证什么、不能证什么，别把源码级核对写成真机验证。
- 框架能力（抓屏 ABI、图片剪贴板等）在 `backends/` 落地，example 本身保持纯 MoonBit
  （`scripts/check-examples-pure.sh` 禁止 `.c` / `.m` 与 `native-stub`）。

任务号：`T425`（框架侧：抓屏 ABI + 窗口层级 ABI）、`T426`（example 第一期）。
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
  `examples/snow-shot-native/moon.pkg`、`main.mbt`、`pkg.generated.mbti`、`TODO.md`。
  **证据**：`moon build --target native examples/snow-shot-native`（CI 三个 job 与
  `scripts/test-local.sh` 都加了这道"只连不跑"的闸）。
- [x] **覆盖窗（第一期口径）**
  全屏尺寸 + `TitlebarStyle::Immersive` + 屏保级层级。**不是**真正的无边框窗
  （无圆角/无阴影仍走系统那一套），真无边框要另立 ABI（`widget_set_frameless` 是"摘
  编辑框自带边"，不是窗口无边框——踩过，直接 panic）。
- [x] **桌面快照铺底**
  启动即在建窗**之前**抓一张工作区全屏 PNG（窗口一旦落地会进快照），铺在自绘面下层。
  **注意**：底图用原生 `Widget::image`，不用 `DrawList::image`——后者在 mac 上按
  `T410` 契约是 y 反的，拿来铺正立桌面会倒置；改 `respectFlipped` 会让 `T410`/`T129`/
  `T190` 三条既有判据同时红，不动。
  **证据**：本机目视（菜单栏/Chrome 标签/Dock/其他应用窗全在，方向正确）。
- [x] **区域选择（拖拽起止）**
  按下 → 拖动 → 抬起，选区外四块暗化、1.5px 蓝色边框、实时尺寸角标（逻辑像素），
  `Enter` 保存、`Esc` / 右键退出。小于 4pt 视为误触并提示重拖。
- [ ] **区域选择：八向调整手柄 + 移动已选区域**
  现在只能重拖，不能拖边/拖角修，也不能整体平移。
- [ ] **全屏截图（跳过选区一步到位）**
  现在保存一定要先拖一个选区；要补"不拖直接 Enter = 整屏"。
- [ ] **窗口截图**
  需要「枚举外部窗口 + 窗口矩形」的新 ABI（当前只有自己窗口的 `window_screen_*`）。
  先立 ABI 条目再实现三端；mac 可用 `CGWindowListCopyWindowInfo` 或 SCK 的
  `SCContentFilter` + 窗口选择器，Windows 用 `EnumWindows`，Linux Wayland 无通用窗口
  枚举（诚实缺席，只能走 portal 的窗口选择器，那是另一条路）。
- [ ] **放大镜 + 取色**
  光标附近像素放大 8×、显示 HEX / RGB；取色写剪贴板文本（已有文本剪贴板）。
  像素从已抓下来的 PNG 里读，不用再调抓屏。
- [ ] **多显示器**
  当前 `screen_work_area` 只量主屏；跨屏选区要「显示器枚举 + 各自 frame/scale」新 ABI。
  副屏原点是负数这点在 Windows 上尤其要小心。

## 阶段 2：标注工具

- [ ] **矩形 / 椭圆**
- [ ] **箭头 / 直线**
- [ ] **画笔（自由曲线）**
- [ ] **文字**
  复用 `Paragraph`（`T406`/`T407`）做行表与光标；接 IME 组合事件。
- [ ] **序号（圆形数字标记）**
- [ ] **高亮（半透明笔）**
- [ ] **马赛克 / 模糊**
  马赛克用像素块平均；模糊可用盒式模糊（纯 MoonBit，参考 `canvas-common` 配方）。
- [ ] **裁剪（对已有标注图再裁）**
- [ ] **撤销 / 重做**
  标注对象列表 + 快照栈；判据要能证明「撤销一步只退一步」。
- [ ] **样式面板**
  颜色、粗细、字号；紧凑布局（用户偏好）。

## 阶段 3：输出与贴图

- [x] **保存 PNG（第一期口径）**
  保存时先 `hide()` 覆盖窗、累计 180ms 让 compositor 撤掉，再按选区物理像素重抓一次，
  落盘 `~/Desktop/moonui-shot.png`，900ms 后退出。
  **证据边界**：本机真跑过完整链路（抓屏 → 落盘 → 提示），但**文件名固定、不覆盖确认**，
  也**没有被自动判据覆盖**（判据只到 ABI 那一层）。
- [ ] **文件名带时间戳 + 保存目录可选**
- [ ] **复制图片到剪贴板**
  需要新 ABI `moonui_native_clipboard_set_image(png, len)`：mac `NSPasteboardTypePNG`、
  Windows `CF_DIB`（PNG→DIB）、Linux GTK4 `gtk_clipboard_set_texture`。
- [ ] **贴图置顶（pin）**
  独立无边框置顶窗显示截图；拖动、缩放、关闭；多张贴图管理。层级已有
  `window_set_level`，缺的是"无边框 + 无阴影"的窗口形态。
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
