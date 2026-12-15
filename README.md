# 个人工具

macOS 菜单栏小工具。功能各自开关，选择会记住：

- **反转鼠标滚轮**。触控板和妙控鼠标保持系统「自然滚动」。逻辑来自 [mouse-scroll-flip](https://github.com/yerled/mouse-scroll-flip)（MIT，yerled），见 `THIRD_PARTY_NOTICES.md`。
- **工具面板**。连按两次 Command 键（每次都是按下再松开）打开或关闭。面板里一行一个工具。
- **屏幕取色**。在面板里点「取色器」。放大镜跟随指针，准星是当前像素，旁边是实时颜色。点击把 `#RRGGBB` 复制到剪贴板，Esc 取消。
- **本机日志**。只监听 `127.0.0.1:9473` 的 `POST /ingest/<会话号>`。日志目录是 `/Users/yuanguanglong/Documents/grok/debug-logs/`。上次开着，下次启动应用会自动开；上次关着就不会开。
- **网页工具**。和滚轮、取色、日志在同一个面板里，各占一行，没有分组。点一行会关掉面板，并用默认浏览器打开应用包里对应的本地网页：JSON 格式化、文本 Diff、二维码、时间戳、图片压缩、图片裁剪、图片涂鸦、地图对齐、SEO 结构。页面仍是原来的 HTML，不是 Swift 重写。

界面是中文。没有账号、没有遥测、日志服务不监听外网。访达和磁盘映像里的应用图标是蓝底圆角方块，中间是 3 行 4 列共 12 个彩色小方块。菜单栏状态图标是同一套格子的单色小图。工具面板里每个名称前面有各自的图标。

最低系统：**macOS 13**。二进制是 **arm64 + x86_64**。安装包是 **临时签名（ad-hoc）**，**没有 Apple 公证**。没有使用付费开发者证书。

## 安装

从 [Releases](https://github.com/yerled/personal-tools/releases) 或本分支的 GitHub Actions artifact 下载 `PersonalTools-*-macOS.dmg`（或 `.zip`）。

1. 打开磁盘映像。窗口左边是 **个人工具**，右边是 **应用程序**，背景中间有箭头和「拖到这里安装」。把应用拖到「应用程序」。说明文件还在映像里，但不会出现在这个窗口里。
2. 直接双击会被系统拒绝。在访达里按住 Control 点按应用，选择「打开」，再点一次「打开」。
3. 如果提示已损坏或来自身份不明的开发者：

   ```sh
   xattr -dr com.apple.quarantine "/Applications/个人工具.app"
   ```

   这是 Gatekeeper 在拦截未公证的下载，不是文件坏了。
4. 菜单栏出现 12 个小方格组成的图标，程序坞里没有图标。功能开着时格子是实心的，都关着时格子更轻。
5. 按提示允许 **辅助功能** 和 **屏幕录制**。也可以用菜单里的入口打开系统设置。如果之前拒绝过，macOS 不会反复弹窗，需要手动打开开关。允许辅助功能之后一般不用注销。屏幕录制有时要退出应用再打开。
6. 让 **自然滚动** 保持打开。
7. 如果单独的 Mouse Scroll Flip 还在运行，请退出。两份一起会把滚轮翻转两次。

登录时启动使用系统登录项。请把应用留在「应用程序」文件夹。

## 怎么用

| 菜单 | 作用 |
| --- | --- |
| 打开工具面板 | 和连按两次 Command 一样。 |
| 反转鼠标滚轮 | 开关滚轮反转。默认打开。 |
| 同时反转水平滚动 | 滚轮左右倾斜。默认关闭。 |
| 启用屏幕取色 | 开关取色。默认打开。点面板里的「取色器」也会重新打开它。 |
| 日志服务 | 启动或停止本机 ingest。默认关闭。 |
| 取色说明… | Command 连按和取色的规则。 |
| 登录时启动 | 登录后打开。 |
| 设置… | 同一组开关。 |

连按 Command 不会直接取色，也不会占用普通快捷键。按住 Command、Command-C、Command-Tab、Command-Shift 都不会打开面板。滚轮事件不在取色监听的范围内。只有放大镜出现时，才会吃掉这一下左键和 Esc。

读日志（应用不用在前台）：

```sh
"/Applications/个人工具.app/Contents/MacOS/PersonalTools" log list
"/Applications/个人工具.app/Contents/MacOS/PersonalTools" log show <会话号>
"/Applications/个人工具.app/Contents/MacOS/PersonalTools" log show <会话号> --hypothesis H1
"/Applications/个人工具.app/Contents/MacOS/PersonalTools" log show <会话号> --query 关键词
"/Applications/个人工具.app/Contents/MacOS/PersonalTools" log clear <会话号>
```

面板里的「复制接入说明」包含 ingest 地址、incoming 文件、正式日志路径和上面的命令。

网页页面在 `个人工具.app/Contents/Resources/WebTools/`。面板直接打开九个工具页。工具箱首页也在包里，但面板不为它单独放一行。字体和图标已经放进包里，打开页面不请求 Google Fonts 或 jsDelivr。JSON 和时间戳页保留 FeHelper 的 `NOTICE.txt`。

有些鼠标的「平滑滚动」会被系统标成连续滚动，看起来和触控板一样，因此不会被反转。关掉厂商软件里的平滑滚动后，齿格滚轮才会反转。

## 构建

在装有 Xcode 的 Mac 上：

```sh
swift test
./scripts/build-app.sh
./scripts/verify-package.sh
```

产物在 `dist/`：`个人工具.app`、`PersonalTools-<版本>-macOS.zip`、同名 `.dmg`，以及 `package-report.txt`。

GitHub Actions 工作流 `.github/workflows/build.yml` 在 `macos-26` 上跑测试、打通用二进制包，并上传 artifact。推送 `v*` 标签时，同一次构建会发布 GitHub Release。发布用的是 Actions 自带的 `GITHUB_TOKEN`，仓库里不放 Apple 证书或密钥。

这台开发环境如果是 Linux，只能跑 `PersonalToolsCore` 的单元测试，不能编译 `.app`。不要把 Linux 上的文件说成 macOS 安装包。

## 测试范围

已覆盖的纯逻辑（Linux 和 macOS 都能跑）：

- Command 两次按下/松开的时间窗口
- Command-C、Command-Tab、按住、Shift/Option/Control 不会误触发
- 连按打开或关闭工具面板，不会直接开始取色；Escape 关闭面板或放大镜
- 滚轮事件不会打断这个手势，也不会被手势监听吃掉
- Cocoa / Quartz 坐标、Retina 像素、多显示器接缝、取样矩形、放大镜位置
- 取色状态机、HEX、偏好默认值和各开关互不影响
- 本机日志的 JSON / NDJSON、半行 incoming、轮转、CORS、127.0.0.1 绑定，以及 `log list/show/clear`
- 网页工具目录：首页和 9 个页面的路径、FeHelper 说明，以及拒绝 `..` 路径
- 事件 tap 的掩码：滚轮 tap 只有滚轮；取色 tap 只有左键和 keyDown，且只在放大镜出现时吞掉左键和 Esc

macOS 工作流额外核对 `CGEventType`、修饰键掩码，以及像素缓冲的上下方向，并检查成品的架构、最低系统版本和 ad-hoc 签名。它会挂载 DMG，核对 `.DS_Store` 里的图标位置、背景图尺寸，以及说明文件的隐藏标记。

没有在真机上点过菜单、工具面板、滚轮或取色放大镜，也没有看过系统权限弹窗。面板外观、连按手感和取色衔接都还没在 Mac 桌面上验证。安装窗口的背景和 `.DS_Store` 做过文件检查，没有在访达里截到打开后的窗口。网页工具只核对了包内文件和相对路径，没有在 Mac 上用浏览器打开过。

---

# Personal Tools

Menu-bar utilities for macOS 13 or later:

- Reverse a discrete mouse wheel, leaving trackpad and Magic Mouse natural scrolling alone. Derived from [mouse-scroll-flip](https://github.com/yerled/mouse-scroll-flip) (MIT).
- Double-tap Command to open or close a tool panel. The eyedropper row opens the loupe. Click copies `#RRGGBB`. Escape cancels.
- A localhost debug ingest server on `127.0.0.1:9473`. Logs are stored in `/Users/yuanguanglong/Documents/grok/debug-logs/`. The last on/off switch is restored at launch.
- Nine web-tool rows in the same panel as the native tools, with no group headings. Each row closes the panel and opens that tool's local HTML file in the default browser. The toolbox home page is packaged and is not a panel row. The pages are the original HTML, including the FeHelper JSON and timestamp ports.

The app UI is Chinese. There is no account, telemetry, or network client. The Finder and disk-image icon is a blue rounded tile with twelve smaller colored tiles. The menu-bar status icon is a monochrome version of that grid. Each panel row has its own icon in front of the name.

The download is a universal **ad-hoc signed** binary. It is **not notarized**.

Open the disk image. The window shows 个人工具 on the left and 应用程序 on the right, with an arrow and “拖到这里安装” on the background. Drag the app onto 应用程序. The notes stay in the image and are hidden in that window. Then Control-click → Open. If Gatekeeper reports a damaged app:

```sh
xattr -dr com.apple.quarantine "/Applications/个人工具.app"
```

Grant Accessibility and Screen Recording. Leave Natural scrolling on. Quit the standalone Mouse Scroll Flip app so the wheel is not inverted twice.

Holding Command, or using Command with another key, does not open the panel. The loupe starts from the eyedropper row. Scroll events are not part of the picker tap. Escape and the selecting click are consumed only while the loupe is visible. The log command is `PersonalTools log list`.

```sh
swift test
./scripts/build-app.sh
./scripts/verify-package.sh
```

The GitHub Actions workflow builds on a macOS runner. A `v*` tag publishes a Release with the zip and dmg. No Apple credentials are stored in the repo.
