# examples：无头十个，真窗口示例

这里的目录按"事件从哪来"分成两类，而不是按功能分——同一个 Demo（hello /
counter / form / todo / file-manager / gallery 经典六份，2026-10-15 `T88` 起 +
settings-center / markdown-editor / data-admin 三份 DX 示例）在无头入口里各
有一份，MoonBit 侧的 Demo 逻辑共用，一行不差。gallery 是组件画册：左栏组件
清单、右栏示例代码加真控件，0.1 的全部控件各一页（Demo 本体在
`packages/moonui/gallery.mbt`；三份 DX 示例的本体住库 `demo_dx.mbt`，验证
各自的地基：设置中心验持久化闭环、编辑器验落盘读档、后台在 1000 行合成数据
复验虚拟化）。（2026-10-16 曾有 playground 双档示例——DSL 构树描述 + 参数
面板，同日 owner 裁决删除。）

2026-10-16 起第十个无头包是 `examples/lunamusic`——一比一复刻常见音乐客户端桌面端的
**应用本体库包**（DESIGN.md 见该目录）：AudioEngine trait 注入（测试用
MockAudioEngine，wasm 可跑全套状态机）、VirtualList 表格、播放条、抽屉；
真音频（AVAudioPlayer）与目录扫描住在 `examples/lunamusic-native` 壳的
~40 行适配里——设计、行为表与分期判据都在 `examples/lunamusic/DESIGN.md`。

## 两类入口

| 目录 | 事件来源 | 平台 | 怎么跑 |
| --- | --- | --- | --- |
| `examples/` 下这十个 | MockBackend 的注入队列 | 任何平台（含 wasm） | `moon run examples/counter` |
| `examples/gallery-native` | 真控件的原生回调（AppKit / Win32 直写） | macOS 与 Windows 同一份 | `moon run examples/gallery-native`（要真人关窗口才退出） |
| `examples/counter-native` / `form-native` / `todo-native` | 真控件的原生回调（响应式绑定照常工作）；`todo-native` 是 OpenTodo 网页演示（demo.open-todo.app）的像素级复刻件（`T409`） | macOS / Windows / Linux 同一份 | `moon run examples/counter-native`（要真人关窗口才退出） |
| `examples/ui-kit-native` | 自绘控件套件的真窗口画册（按钮/勾选/开关/单选/分段/页签/进度/角标/输入/滑块/卡片/提示条/步骤条/面包屑/分页/评分/骨架屏/轻提示），每组交互接上了旁边的读数 | macOS / Windows / Linux 同一份 | `moon run examples/ui-kit-native`（要真人关窗口才退出） |
| `examples/tetris-native` | 整窗一块自绘面 + 16ms 定时心跳，一帧一份 DrawList；键盘操作、右上角实时 FPS | macOS / Windows / Linux 同一份 | `moon run examples/tetris-native`；设 `TETRIS_BENCH_MS=5000` 跑满 5 秒自动打印帧率统计并退出 |
| `examples/tachometer-native` | 跑车油门仪表盘：整窗一块自绘面画 270° 表盘（刻度 / 红区 / 进度弧 / 指针 / 中央读数），默认静止在 0；按住「油门」踏板（或 ↑/W）才加速，指针 16ms 一拍追随，松手自然回落（无刹车）；引擎轰鸣是运行时合成的 2 秒可无缝循环 PCM（落系统临时目录，走 `moonui_native_audio_*` 的 `load → play → prime`），仓库不带素材文件；音频没接的后端静默降级，表盘照常 | macOS / Windows / Linux 同一份 | `moon run examples/tachometer-native`（要真人关窗口才退出） |
| `examples/battlecity-native` | 坦克大战（Battle City / Tank 1990）完整复刻：整窗一块自绘面 + 16ms 定拍；方向键移动、空格开火、Enter 开始/重开、P/Esc 暂停；砖/钢/水/树/冰地形、老鹰基地、四种敌型、六种道具、20 辆/关；**双方坦克速度是 70%**（玩家 2→1.4px/帧，亚像素累积不丢步）；**素材颜色按原版 NES 2C02 调色板对齐**——地形/坦克/老鹰/子弹/道具一律用 `Battle City (J)` 反汇编 `SpritePalette`/`LevelPalette` 的 PPU 索引映到 2C02→RGB 的实际显示色（玩家=金 $27、火力坦克=绿 $1B、普通/快速/装甲=银 $10、砖=红 $16、钢=银 $10、水=蓝 $12、树=绿 $29、冰=白 $20，不再是手调近似值；HUD 面板是本示例自己的现代 UI，非原版素材）；**音效/配乐按原版 NES 数据重制**——从 `Battle City (J)` 反汇编的声音数据表（`Sound_Battle1/2/3`、`Sound_GameOver1/2/3`、`Sound_Shoot` 等）按引擎字节码解码出真实音符（音高用原版 APU 频率 `1789773/(16×(period+1))`、时值按 60fps 帧），合成 12 条 NES 风格（方波/三角/噪声）16-bit WAV：移动/射击/碎砖/爆炸/装甲掉血/暂停/继续/每关入场（三通道号角）/游戏失败（三通道下行）/道具出现/吃到道具/基地爆炸；走后端新 ABI `moonui_native_sfx_play` 内存 WAV 重叠播放（mac 真实现；Windows/Linux 静默可玩） | macOS / Windows / Linux 同一份 | `moon run examples/battlecity-native`；设 `BC_BENCH_MS=5000` 自动开局跑统计并退出 |
| `examples/moon-shot-native` | 截图工具（原 `snow-shot-native`，`T432` 改名）：抓屏 ABI（`moonui_native_screen_capture`，三端各一份原生实现）+ 覆盖窗铺底（`T435` 起真无边框整屏窗：`window_set_frameless` + 负坐标摆位，菜单栏与 Dock 也盖住、内容与屏幕 1:1 对齐）+ 文件名带本地时间戳（`MoonShot_YYYY-MM-DD_HH-MM-SS.png`） + 拖拽框选 + 八向手柄/平移 + 九种标注工具（矩形/椭圆/箭头/直线/画笔/高亮/马赛克/序号/文字，撤销重做；马赛克走新 ABI `canvas_read_region` 按块平均；文字走画布 IME 代理 `window_ime_*`，支持输入法组合）+ 放大镜取色 + **标注烧入**存 PNG（画布重放 → 裁剪 → 导出，两条画布 ABI：`canvas_draw_image_upright` / `canvas_export_png`）；几何/标注/烧入都有判据（`geom.mbt` / `annot.mbt` / `bake.mbt`，44 条进 CI，其中 12 条是像素级真画布）；对齐 snow-shot 的分期台账在该目录 `TODO.md`（每项带 checkbox） | macOS / Windows / Linux-Wayland（Linux 只做 Wayland，X11 诚实缺席） | `moon run examples/moon-shot-native`。无人值守取证：`MOON_SHOT_SMOKE_MS=<ms>` 打印抓屏读数后退出（`MOON_SHOT_DUMP=<路径>` 导出整屏 PNG）、`MOON_SHOT_AUTOSAVE_MS=<ms>` 到点走完整保存链路、`MOON_SHOT_DEMO_REGION=1` 启动摆一个居中选区（截手柄/暗化层取证）、`MOON_SHOT_DEMO_CURSOR=x,y` 钉住光标位置（截放大镜取证）、`MOON_SHOT_DEMO_ANNOT=1` 塞九条演示标注（八种工具各一条 + 序号两个）、`MOON_SHOT_DEMO_TEXT=1` 用真 `NSTextView` 路径演一遍「组合 → 上屏 → 落章」（给 `edit` 则停在组合中，配合 `SNAP_DIR` 拍编辑态）、`MOON_SHOT_SNAP_DIR=<目录>` 把窗口离屏重绘成 PNG（锁屏也能取证）、`MOON_SHOT_NO_BAKE=1` 强制走"藏窗重抓"老路（A/B 对照）、`MOON_SHOT_FORCE_NO_CAPTURE=1` 强制走"抓屏失败"态（核那张说明卡） |
| `examples/lunamusic-native` | 真音频 + 真目录扫描 + 真窗口 | macOS 已接（AVAudioPlayer）；Windows 是 FP4 的档（音频 ABI 恒返 -3） | `moon run examples/lunamusic-native`（要真人关窗口才退出） |

真后端入口不需要手动准备依赖：平台 C（macOS 的 `adapter_native.m` 直写
AppKit、Windows 的 `adapter_native.c` 直写 Win32）由 `prebuild-link.js` 在
首次构建时现编成 `_build/prebuild/adapter_native.o|.obj`（macOS 再打成
`libadapter_native.a` 挂链接——`T104`：配置所属包自己的测试可执行会把同一份
配置应用两次，链 `.o` 会撞重复符号，`.a` 的第二份没有未定义符号可解就整份跳过），
连同平台链接参数
挂在 `backends/native-common` 上顺 import 传进壳。`moon` 命令必须在仓库根跑
——链接参数里的路径按当前工作目录展开。（`T82`，2026-10-15 删 libui 之前，
§49 六个 Demo 曾各有一份 `-libui` 真窗口壳——2026-10-10 两侧都建好并逐份真
开过窗口，mac 那半 `T28`、Windows 那半 `T50`；那批壳随删 libui 退场，真窗口
入口只剩画册这份。）

## 第三方用户该看懂的一件事

**你的应用代码只有一份，平台壳也只剩一份。** 六个 Demo 的 UI、事件、布局全走
`@moonui.*` 的公开 API（Demo 本体在 `packages/moonui` 的 `demo.mbt`，
`examples/common` 放共用的打印工具），里面一个平台名都不出现。
`gallery-native/` 的 `main.mbt` 在 macOS 与 Windows 上逐字相同，`moon.pkg`
也是同一份（TODO `T67`），平台分叉整条链路上只剩 `prebuild-link.js` 里的
一个 if。

真窗口壳经前台门 `@moonui-app`（`new_app()` 三步糖，`T82` 后直接返回
`App[NativeBackend]`）拿后端；lunamusic 的共享装配壳（`lunamusic-shell`）自
`T253` 起连 `@native-common` 都不 import，音频与宿主能力由 native-only 的
`lunamusic-host` 注入（`AppHost[B]` + `AudioEngine`）。
`prebuild-link.js` 在构建前按宿主编译对应的平台 C adapter，把产物连同链接
参数挂到 `native-common` 上、顺 import 传进壳——于是壳不需要知道自己跑在
哪个平台上。

## 曾经"壳要按操作系统分"，现在不用了

历史的坑留在这里，免得别的项目再踩：

- `moon.pkg` 的 `link` **没有宿主 OS 维度**，只能按输出目标（native / wasm /
  js）分档；两套链接配置互斥——mac 要 `-framework Cocoa`，Windows 要 MSVC 的
  `/utf-8` + 一串 `.lib`，mac 上的 clang 会把 `/utf-8` 当文件路径读。
- 链接参数**只在可执行包里生效**，库包（`backends/*`）声明的不顺
  `moon.pkg` 传下来。
- import 的后端包本身就不同：真后端时代两排平台壳各 import 各的平台包
  （2026-10-13 单排合并是 `T67`；libui 那份后端 2026-10-15 `T82` 整体删除）。

这三条分别被 `--moonbit-unstable-prebuild`（构建前脚本能拿到
`MOON_HOST_OS`、`link_configs` 顺 import 传播）、脚本自己 spawn clang/cl 编 C、
把链接配置挂到共享库包上顺 import 下发，逐一绕开
（TODO `T59`/`T60`/`T67`）。`moon.pkg` 哪天真加了 host 维度，
`prebuild-link.js` 那个 if 也能收回去。（2026-10-13 曾经有个
`backends/libui-native` 纯挂点包，因为链接参数不能挂 libui-common——那会让
自带 native-stub 的后端测试包把 adapter 链两遍、撞重复符号；测试包也改吃
prebuild 产物之后这个障碍消失，挂点包随之删除。libui 整个后端又在
2026-10-15 随 `T82` 退场，挂点包的故事一并成为历史。）

另外注意：`-native` 这个后缀不只是命名习惯，`scripts/ci-packages.sh` 靠它把
native-only 可执行包从跨平台的 core / wasm 门禁里排除——新建真后端示例请沿用
这个后缀约定（无头示例不带后缀、三平台通用）。
