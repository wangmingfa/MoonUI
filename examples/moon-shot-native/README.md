# Moon Shot

MoonUI 的截图工具示例：框选屏幕、标注、贴图、保存，以及一个常驻托盘的主设置页。
整份实现是纯 MoonBit（`examples/` 禁止 `.c` / `.m` 与 `native-stub`），抓屏与
窗口层级走框架 ABI，三端共用同一份代码：
macOS 走 ScreenCaptureKit，Windows 走 BitBlt + GDI+，Linux 只做 Wayland
（xdg-desktop-portal，X11 明确不做）。

> 本示例借鉴了 [snow-shot](https://github.com/mg-chao/snow-shot) 的交互与功能
> 组织（工具快捷键、贴图、历史、分割拼合等一脉相承），并额外补了 Linux-Wayland
> 一端——上游只支持 Windows 与 macOS 15+。逐项对照（**有 / 部分 / 无**三态，
> 带证据）在 [`PARITY.md`](PARITY.md)，分期台账在 [`TODO.md`](TODO.md)。

## 应用形态：一个窗口，两页

启动后先显示**主设置页**：普通窗口、Dock / 任务栏图标在，一块卡片列出
保存目录 / 默认颜色 / 默认线宽 / 主题四项设置，下面是「开始截图」。

- **开始截图**：覆盖窗铺满整屏（无边框、压住菜单栏与 Dock），拖拽框选或画
  标注；Dock 图标仍在——它跟着主窗口走，只在关掉主窗口时才摘。
- **关掉主窗口**（标题栏 ×）：只是收进托盘，Dock 图标消失，托盘图标仍在。
- **托盘右键菜单**：`截取` / `设置` / `退出`。`设置` 把主窗口重新显示出来并
  恢复 Dock 图标；**只有 `退出` 才完全结束进程**——主设置页刻意不放退出按钮。

## 抓取

| 能力 | 用法 | 状态 |
| --- | --- | --- |
| 区域框选 | 启动后拖拽；松手可拖八向手柄调整、拖选区内部平移 | 有 |
| 窗口自动框选 | 鼠标悬停到某窗口上，自动预填该窗口的矩形 | 有（mac） |
| 单窗口整窗截图 | 选区落在某窗口内时按窗口抓，不吃遮挡 | 有（mac 实跑；Windows 编译级） |
| 全屏 / 多显示器 | 光标所在屏逐屏抓；没选区时 `Enter` 存整屏 | 有 |
| 放大镜 | 光标处跟随显示放大区域，用于像素级定位 | 有 |
| 取色器 | 裸键 `C` 复制光标下颜色的 `#RRGGBB` | 有 |
| 滚动长截图 | 重叠区域匹配 + 拼接已通；**不替你驱动对方滚动**（缺滚轮注入 ABI） | 部分 |
| 屏幕录制 | 连续帧 → GIF / APNG 编码已通；无音频/摄像头，无应用内开始停止按钮 | 部分（取证用环境变量） |
| 全局热键唤起 | macOS：`⌘⌥Space` / `⌘⌥←` / `⌘⌥→` | 部分（通道通，真按键要辅助功能授权） |
| 打开已有图片再裁 | `⌘O` 挑一张图当底图，继续框选/标注/出图 | 有 |

## 标注

工具栏 16 个工具，每颗键都可用；`Space` 或 `Esc` 回到选择工具。

| 键 | 工具 | 键 | 工具 |
| --- | --- | --- | --- |
| `V` | 选择/调整 | `K` | 马赛克涂抹 |
| `R` | 矩形 | `N` | 序号 |
| `E` | 椭圆 | `T` | 文字（真 IME，支持输入法组合） |
| `A` | 箭头 | `S` | 聚光灯 |
| `L` | 直线 | `D` | 测距 |
| `P` | 画笔 | `B` | 括号 |
| `H` | 高亮 | `G` | 角度 |
| `M` | 马赛克块 | `W` | 对话气泡 |

标注的管理：

- `⌘Z` 撤销，`⇧⌘Z` / `⌘Y` 重做。
- 单击选中；Shift 拖框多选；拖动整组平移，方向键微调 1pt（Shift 10pt），
  `Delete` 删除整批。
- 对齐：`[` 左齐、`]` 右齐，Shift 时 `{` / `}` 上齐 / 下齐；`-` 水平居中、
  `=` 垂直居中（Shift 的 `_` / `+` 分别垂直 / 水平等距分布，需 3 条以上）。
- 层级：`PageUp` / `PageDown` 前后移一层，Shift 一次到顶 / 到底。
- 序号：`0` 从 1 重新编号（只动序号，不碰其他标注）。

## 输出

- `Enter` 保存 PNG：标注**烧进像素**（重放标注 → 按选区裁剪 → 导出），
  文件名带本地时间戳 `MoonShot_YYYY-MM-DD_HH-MM-SS.png`。保存目的地优先级：
  `MOON_SHOT_SAVE_DIR` > 设置文件中的保存目录 > `~/Desktop`。
- `Shift+Enter` 复制图片到剪贴板。
- `Esc`：有选中标注先回选择工具，否则回主设置页（不再直接退出进程）。
- 贴图：裸键 `P` 把当前选区钉成置顶小窗，滚轮缩放，`Esc` / 双击关闭；
  `⌘P` 打开贴图管理页（列尺寸与落点、点行提到最前、点 × 关闭）。
- 历史：裸键 `I` 打开最近 50 条保存记录，点一条换回底图继续编辑。
  历史是保存目录里的一份索引文件，索引坏了最多丢历史，图本身还在。
- 分割 / 拼合：`⌘S` 打开面板，按条数把当前图横向切开落盘，并顺手拼回一张
  校验回环。
- 录屏：`⌘R` / Ctrl+R 起停（裸 `R` 是矩形工具，故走修饰键）。录制中状态栏
  按秒计时（放大镜自动收起），停止时按当前选区裁剪，默认编码成 **MP4**
  （`MoonShot_rec_<时间戳>.mp4`）。**三端视频轨都是 H.264**：macOS 走
  VideoToolbox，Windows 走 Media Foundation，Linux 走 libavcodec 的
  `h264_vaapi`（没有 VAAPI 时回退 `libx264`；构建时没装 libavcodec 开发包
  则整条落回 MJPEG）。体积与编码速度接近 SnowShot，访达缩略图 / 空格预览 /
  ffmpeg / VLC 均已验证。设置面板"录制格式"一行可切成 GIF（`.gif`）。macOS 上覆盖窗从抓
  屏内容里排除；Windows / Linux 的帧里会有覆盖窗自己（抓屏没有"排除自窗"
  这一档）。Retina 整屏（物理宽 ≥1920）按**逻辑分辨率**落盘，文件约为原来
  的 1/4，编码也快约 4 倍（小选区保持原分辨率）。相邻两拍画面逐字节相同
  时并进上一帧时长（静态画面不重复编码），MP4 的 stts 按时长 RLE 写，
  播放时长不变。H.264 要求偶数宽高，落盘尺寸会向下取偶（至多裁掉一行/列）。
- 设置面板：`,` 开关（保存目录、默认颜色、默认线宽、主题），与主设置页同源，
  落盘到 `~/.moon-shot.conf`（`MOON_SHOT_SETTINGS` 可换路径）。

## 怎么跑

`moon` 命令必须在**仓库根**执行（链接参数按当前工作目录展开）：

```sh
moon run examples/moon-shot-native
```

**录屏建议用 release 构建**：macOS 的 H.264 编码已走 VideoToolbox 硬编，
但帧解码（PNG）与降采样仍是纯 MoonBit 计算，debug 构建整屏单帧仍有秒级
开销；release 下同代码快一个数量级：

```sh
moon run --release examples/moon-shot-native
```

macOS 首次抓屏系统会要「屏幕录制」授权，授权记在启动它的 App 上（从终端跑就
勾终端），改完要完全退出该 App 再重开。

## 无人值守取证

这些环境变量只用于测试与取证，正常使用不需要：

| 变量 | 作用 |
| --- | --- |
| `MOON_SHOT_START=capture\|main` | 强制起始页，绕过下面的探针推断 |
| `MOON_SHOT_SMOKE_MS=<ms>` | 抓一张屏打印读数后退出 |
| `MOON_SHOT_DUMP=<路径>` | 导出整屏 PNG |
| `MOON_SHOT_AUTOSAVE_MS=<ms>` | 到点走完整保存链路 |
| `MOON_SHOT_DEMO_REGION=1` | 摆一个居中选区（截手柄/暗化层） |
| `MOON_SHOT_DEMO_CURSOR=x,y` | 钉住光标位置（截放大镜） |
| `MOON_SHOT_DEMO_ANNOT=1` | 塞九条演示标注 |
| `MOON_SHOT_DEMO_TEXT=1` | 演一遍 IME「组合 → 上屏 → 落章」 |
| `MOON_SHOT_SNAP_DIR=<目录>` | 离屏重绘成 PNG（锁屏也能取证） |
| `MOON_SHOT_FORCE_NO_CAPTURE=1` | 强制「抓屏失败」态 |
| `MOON_SHOT_RECORD_OUT=<gif>` | 藏窗后连续帧写 GIF（配合 `MOON_SHOT_RECORD_FRAMES` / `MOON_SHOT_RECORD_INTERVAL`，可再加 `MOON_SHOT_RECORD_APNG`） |
| `MOON_SHOT_JPEG_OUT=<路径>` | 合成 256×256 图编码成单张 JPEG 落盘（不开窗，ffmpeg 取证） |
| `MOON_SHOT_MP4_OUT=<路径>` | 合成 8 帧编码成 MP4（MJPEG）落盘（不开窗，ffmpeg / AVFoundation 取证） |
| `MOON_SHOT_MP4_H264_OUT=<路径>` | 合成 32 帧经平台编码器（macOS VideoToolbox / Windows Media Foundation / Linux libavcodec VAAPI 或 x264）编成 H.264 MP4 落盘（不开窗，ffmpeg / AVFoundation / qlmanage 取证） |

脚本链（上面任一探针、`SNAP_DIR`、`DEMO_PIN*`、`RECORD_OUT`、`TRAY_CLICK` 等）
会跳过托盘安装并在完成后退回主页面自动退出，方便 CI；正常启动则常驻托盘。

## 平台与已知边界

- **macOS**：已验证，抓屏 / 窗口枚举 / 整窗抓 / 托盘 / Dock 图标动态显隐都在本机
  真跑；录屏 mp4 走 VideoToolbox H.264 硬编。
- **Windows**：实现齐全（BitBlt + GDI+），编译级证据之外只有本机 mingw 交叉
  编的守卫，**没有真机读数**；录屏 mp4 走 Media Foundation H.264（编码器不可用
  时回退 MJPEG）。
- **Linux**：GTK4 实现齐全，但同样只有编译级证据；录屏 mp4 走 libavcodec
  的 VAAPI H.264（无 VAAPI 时回退 x264；没装 libavcodec 开发包则 MJPEG）。
- **Linux-Wayland**：portal 抓屏可用；窗口枚举、窗口级置顶属于协议不给的能力，
  诚实缺席（悬停保持手动框选，不算坏）。
- **不做**（对照上游后明确不做的）：OCR、二维码、表格还原、翻译、文档导出、水印、
  拖拽输出到其他应用——理由都写在 [`PARITY.md`](PARITY.md) 对应行里。
