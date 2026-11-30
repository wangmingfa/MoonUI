///|
/// `snow-shot-native`：三端截图工具的第一期（区域选择 + 保存 PNG）。
///
/// 分工：抓屏与窗口层级是框架 ABI（`backends/native-common`），本 example
/// 保持纯 MoonBit——`examples/` 纯净门禁止 `.c` / `.m` 与 `native-stub`。
///
/// 交互：启动即抓一张全屏快照铺在覆盖窗上；拖拽选区域，`Enter` 保存到桌面，
/// `Esc` 退出。保存时先把覆盖窗藏起来、等一拍让 compositor 撤掉，再按选区
/// 物理像素重抓一次——这样落盘的是干净的原图，不会截到自己的暗化层与边框。

///|
struct Shot {
  mut ax : Double
  mut ay : Double
  mut bx : Double
  mut by : Double
  mut dragging : Bool
  mut has_region : Bool
  mut saved : Bool
  image : Bytes
  mut status : String
}

///|
fn minf(a : Double, b : Double) -> Double {
  if a < b {
    a
  } else {
    b
  }
}

///|
fn maxf(a : Double, b : Double) -> Double {
  if a > b {
    a
  } else {
    b
  }
}

///|
fn clampf(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
fn paint(dl : @moonui.DrawList, env : @moonui.PaintEnv, st : Shot) -> Unit {
  let w = env.size.width
  let h = env.size.height
  // 底图由下层原生 Image 控件铺（方向交给平台，不用 `DrawList::image`——
  // 那条在 mac 上按 T410 契约是 y 反的，拿来铺正立桌面会倒置）。
  let x0 = minf(st.ax, st.bx)
  let y0 = minf(st.ay, st.by)
  let rw = maxf(1.0, maxf(st.ax, st.bx) - x0)
  let rh = maxf(1.0, maxf(st.ay, st.by) - y0)
  if st.has_region || st.dragging {
    // 选区外压暗；选区保持透明，让下层 Image 原亮度透出来。
    let dim = 0x0B0D12
    dl.fill_rect(0.0, 0.0, w, y0, rgb=dim, alpha=150)
    dl.fill_rect(0.0, y0 + rh, w, maxf(0.0, h - y0 - rh), rgb=dim, alpha=150)
    dl.fill_rect(0.0, y0, x0, rh, rgb=dim, alpha=150)
    dl.fill_rect(x0 + rw, y0, maxf(0.0, w - x0 - rw), rh, rgb=dim, alpha=150)
    dl.stroke_rect(x0, y0, rw, rh, width=1.5, rgb=0x4C9AFF)
    let label = "\{rw.to_int()} × \{rh.to_int()}"
    let (tw, _) = env.measure_text(label, 12.0, true)
    let bx = x0 + 8.0
    let by = if y0 > 28.0 { y0 - 26.0 } else { y0 + 8.0 }
    dl.fill_rect(bx, by, tw + 14.0, 22.0, radius=5.0, rgb=0x1B2431, alpha=225)
    dl.text(label, bx + 7.0, by + 4.0, size=12.0, bold=true, rgb=0xE8F0FC)
  } else {
    dl.fill_rect(0.0, 0.0, w, h, rgb=0x0B0D12, alpha=110)
  }
  let bar_h = 40.0
  dl.fill_rect(0.0, 0.0, w, bar_h, rgb=0x11161F, alpha=235)
  dl.text(
    "Snow Shot · MoonUI    拖拽选择区域    Enter 保存    Esc 退出",
    16.0,
    12.0,
    size=13.0,
    bold=true,
    rgb=0xE8F0FC,
  )
  if st.status.length() > 0 {
    let (tw, _) = env.measure_text(st.status, 12.0, false)
    dl.text(st.status, maxf(16.0, w - tw - 16.0), 13.0, size=12.0, rgb=0x9FE6B8)
  }
  if st.saved {
    dl.fill_rect(0.0, h - 44.0, w, 44.0, rgb=0x14301F, alpha=240)
    dl.text(
      "已保存，窗口即将关闭",
      16.0,
      h - 30.0,
      size=13.0,
      bold=true,
      rgb=0x9FE6B8,
    )
  }
}

///|
fn home_dir() -> String {
  match @env.get_env_var("HOME") {
    Some(h) => h
    None =>
      match @env.get_env_var("USERPROFILE") {
        Some(h) => h
        None => ""
      }
  }
}

///|
/// 桌面路径；桌面不存在时退回系统临时目录（`write_bytes_atomic` 仍可能
/// 因权限失败，调用方 catch 后把错误写进状态栏）。
fn shot_path() -> String {
  let home = home_dir()
  if home.length() == 0 {
    return @moonui.Fs::temp_dir() + "moonui-shot.png"
  }
  let sep = if @env.get_env_var("USERPROFILE") is Some(_) &&
    @env.get_env_var("HOME") is None {
    "\\"
  } else {
    "/"
  }
  home + sep + "Desktop" + sep + "moonui-shot.png"
}

///|
fn main raise {
  let app = @moonui-app.new_app()
  let b = app.backend()
  let (pw, ph) = @native-common.native_screen_work_area()
  // 抓屏必须发生在建窗之前：窗口一旦落地（哪怕还没 show），有的平台会把它
  // 画进合成层，快照里就多出一只自己的窗。scale 用进程 DPI 算，不依赖窗口。
  let dpi = @native-common.native_system_dpi().to_double()
  let scale = if dpi < 96.0 { 1.0 } else { dpi / 96.0 }
  let lw = pw.to_double() / scale
  let lh = ph.to_double() / scale
  let png = @native-common.native_screen_capture(0, 0, pw, ph)
  let shot = Shot::{
    ax: 0.0,
    ay: 0.0,
    bx: 0.0,
    by: 0.0,
    dragging: false,
    has_region: false,
    saved: false,
    image: png,
    status: if png.length() == 0 {
      "抓屏失败：检查屏幕录制授权"
    } else {
      ""
    },
  }
  // 底图：原生 Image 控件（平台解码/方向，Retina 由控件自己处理）。
  let bg = @moonui.Widget::image(b)
  if png.length() > 0 {
    bg.set_image_bytes(png) catch {
      _ => ()
    }
  }
  bg.set_expand(true) catch {
    _ => ()
  }
  let face = @moonui.Widget::custom(
    b,
    @moonui.LogicalSize(lw, lh),
    fn(dl, env) { paint(dl, env, shot) },
    focusable=true,
  )
  face.set_expand(true) catch {
    _ => ()
  }
  let win = app.create_window("Snow Shot", @moonui.LogicalSize(lw, lh))
  win.set_title("Snow Shot")
  // 沉浸式：内容铺满、系统标题栏透明。截图覆盖窗在全屏尺寸下没有可见边框；
  // 真正的无边框窗（无阴影/无圆角）要另立 ABI，见 TODO。
  win.set_titlebar_style(@moonui.TitlebarStyle::Immersive) catch {
    _ => ()
  }
  win.set_size(@moonui.LogicalSize(lw, lh))
  win.set_position(@moonui.LogicalPoint(0.0, 0.0))
  let root = @moonui.Widget::stack(b, [bg, face])
  root.set_expand(true) catch {
    _ => ()
  }
  win.set_content(root)
  // 屏保级：压住普通窗口。Linux Wayland 缺席（compositor 决定层级），新窗
  // 通常已在栈顶，够第一期用；稳定置顶要另立 layer-surface，见 TODO。
  @native-common.native_window_set_level(win.handle(), 2) catch {
    _ => ()
  }
  let ticker = @moonui.Ticker()
  let save_now = fn() raise @moonui.UiError {
    if !shot.has_region {
      return
    }
    let x0 = minf(shot.ax, shot.bx) * scale
    let y0 = minf(shot.ay, shot.by) * scale
    let rw = maxf(1.0, maxf(shot.ax, shot.bx) - minf(shot.ax, shot.bx)) * scale
    let rh = maxf(1.0, maxf(shot.ay, shot.by) - minf(shot.ay, shot.by)) * scale
    win.hide()
    let wait_start = @native-common.native_time_ms()
    let _ = app.post_animation(ticker, 60, fn(
      _first,
    ) -> Bool raise @moonui.UiError {
      if @native-common.native_time_ms() - wait_start < 180 {
        return true
      }
      let px = clampf(x0, 0.0, pw.to_double()).to_int()
      let py = clampf(y0, 0.0, ph.to_double()).to_int()
      let pwd = clampf(rw, 1.0, pw.to_double() - px.to_double()).to_int()
      let phd = clampf(rh, 1.0, ph.to_double() - py.to_double()).to_int()
      let out = @native-common.native_screen_capture(px, py, pwd, phd)
      if out.length() == 0 {
        shot.status = "抓屏失败（授权 / 区域无效）"
      } else {
        let path = shot_path()
        @moonui.Fs::write_bytes_atomic(path, out) catch {
          _ => shot.status = "保存失败（路径不可写）"
        }
        if shot.status.length() == 0 {
          shot.status = "已保存：\{path}"
          shot.saved = true
          println("saved \{pwd}×\{phd} -> \{path}")
        }
      }
      win.show()
      face.repaint()
      let _ = app.post_animation(ticker, 900, fn(_f) {
        app.quit()
        false
      })
      false
    })
  }
  let _ = face.on_any(fn(ev) -> Unit raise @moonui.UiError {
    match ev {
      @moonui.MouseDown(_, @moonui.Left, p, _) => {
        shot.ax = p.x
        shot.ay = p.y
        shot.bx = p.x
        shot.by = p.y
        shot.dragging = true
        shot.has_region = false
        shot.saved = false
        shot.status = ""
        face.repaint()
      }
      @moonui.MouseMove(_, p) =>
        if shot.dragging {
          shot.bx = clampf(p.x, 0.0, lw)
          shot.by = clampf(p.y, 0.0, lh)
          face.repaint()
        }
      @moonui.MouseUp(_, @moonui.Left, p, _) =>
        if shot.dragging {
          shot.bx = clampf(p.x, 0.0, lw)
          shot.by = clampf(p.y, 0.0, lh)
          shot.dragging = false
          let w = maxf(shot.ax, shot.bx) - minf(shot.ax, shot.bx)
          let h = maxf(shot.ay, shot.by) - minf(shot.ay, shot.by)
          if w >= 4.0 && h >= 4.0 {
            shot.has_region = true
            let pwd = (w * scale).to_int()
            let phd = (h * scale).to_int()
            shot.status = "选区 \{pwd} × \{phd}（物理像素）"
          } else {
            shot.has_region = false
            shot.status = "选区太小，重新拖一次"
          }
          face.repaint()
        }
      @moonui.KeyDown(_, kp) => {
        let k = kp.key
        if k == "Enter" || k == "Return" {
          save_now() catch {
            _ => {
              shot.status = "保存失败"
              face.repaint()
            }
          }
        } else if k == "Escape" {
          app.quit()
        }
      }
      @moonui.MouseDown(_, @moonui.Right, _, _) => app.quit()
      _ => ()
    }
  })
  win.show()
  // 无人值守冒烟：设 `SNOW_SHOT_SMOKE_MS=<毫秒>` 后到点打印抓屏结果并退出，
  // 给"抓屏 ABI 真能出图"留一条可脚本化的判据（不会落盘、不碰鼠标）。
  let smoke_ms = match @env.get_env_var("SNOW_SHOT_SMOKE_MS") {
    Some(v) => (@string.from_str(v[:]) : Int32) catch { _ => 0 }
    None => 0
  }
  if smoke_ms > 0 {
    // `post_animation` 是**周期**，第一次立即触发；延迟要自己累计时间。
    let smoke_start = @native-common.native_time_ms()
    let _ = app.post_animation(ticker, 100, fn(_f) -> Bool {
      if @native-common.native_time_ms() - smoke_start < smoke_ms {
        return true
      }
      println(
        "SMOKE png_bytes=\{shot.image.length()} screen=\{pw}x\{ph} scale=\{scale}",
      )
      match @env.get_env_var("SNOW_SHOT_DUMP") {
        Some(path) =>
          if shot.image.length() > 0 {
            @moonui.Fs::write_bytes_atomic(path, shot.image) catch {
              _ => println("DUMP failed")
            }
            println("DUMP \{path}")
          }
        None => ()
      }
      app.quit()
      false
    })
  }
  println(
    "Snow Shot 已开窗：拖拽选区，Enter 保存，Esc 退出（\{pw}×\{ph} 物理像素）",
  )
  app.run()
}
