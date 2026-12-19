# CCGram

用 Flutter 写的第三方 Telegram 客户端，支持 iOS 和 Android。协议层使用官方 TDLib 1.8.70。源码以 MIT 许可证开放。

## 第一次运行

1. 项目根目录要有 `config.json`（没有就把 `config.example.json` 复制一份），里面填：
   - `TG_API_ID` / `TG_API_HASH`：在 <https://my.telegram.org> 申请的值

   AI 的 Key 不放在这里：App 不内置任何 AI 服务，每个人在「我 → 设置 → AI」里填自己的。
2. 启动一个 iOS 模拟器，然后在项目目录执行：

   ```bash
   ./run.sh
   ```

`config.json` 会被打包进 App（所以用 Xcode 直接运行也能读到），同时已加入 `.gitignore`，不会被提交。

如果网络不能直连 Telegram，在登录页右上角点「代理」添加 SOCKS5 / MTProto 代理（Telegram 的连接不走系统 HTTP 代理）。模拟器里本机代理地址就是 `127.0.0.1`。

同一页里还有「内置 WARP」开关：应用内自带一条 Cloudflare WARP 线路（`native/warp`，Go 写的 WireGuard 隧道，对 Telegram 表现为本机的 SOCKS5 代理），不用自己找代理；当前线路连不上时会自动换一条，直到连上。改了 `native/warp` 之后运行 `./tool/build_warp.sh` 重新编出 iOS 和 Android 用的库，`cd native/warp && go test ./...` 跑它的测试。

## 装到自己的 iPhone

1. 用 Xcode 打开 `ios/Runner.xcworkspace`，选中 Runner → Signing & Capabilities，Team 选自己的 Apple ID，Bundle Identifier 改成一个唯一的值。也可以不在 Xcode 里选 Team，而是新建 `ios/Flutter/Signing.xcconfig`，写一行 `DEVELOPMENT_TEAM = 你的团队 ID`；这个文件不会被提交。
2. 手机连上电脑并信任，然后：

   ```bash
   ./run.sh --release
   ```

## 打包安卓（公开分发）

```bash
tool/build_android_public.sh
```

生成 `build/CCGram-<版本>-android.apk`，可以直接发给别人安装，装上就能登录：

- `config.json` 里的 Telegram 凭据会被打乱后编进代码，包里放的是空的 `config.json`，解压安装包搜不到明文。这只是增加提取难度，挡不住专门逆向的人。
- 代码里的名字会被混淆；用来还原崩溃堆栈的符号文件留在 `build/symbols/`，不要发出去。
- 脚本最后会检查安装包里确实找不到凭据，找到就删掉安装包并报错。

签名：第一次公开发布前运行一次 `tool/make_android_release_key.sh`，它会生成发布密钥 `~/ccgram-android/release.jks`，并把你输入的密码写进 `android/key.properties`（不会被提交）。之后的每个版本都必须用同一把密钥签名，手机才会把它当作更新安装，所以要备份好这个文件和密码。没有这把密钥时，脚本用本机的调试密钥签名。

## 打包 iOS（TestFlight / App Store）

```bash
tool/build_ios_public.sh
```

和安卓一样：凭据打乱后编进代码，包里放空的 `config.json`，代码名字混淆，符号文件留在 `build/symbols/`，最后检查包里搜不到凭据。

- 这台 Mac 能为 App Store 签名时（Xcode 设置的 Accounts 里登录了开发者账号），会生成 `build/CCGram-<版本>-ios.ipa`，用 Transporter 上传。
- 不能签名时只生成归档 `build/ios/archive/Runner.xcarchive`，同样检查过。用 Xcode 打开它（`open build/ios/archive/Runner.xcarchive`），在 Organizer 里点 Distribute App 上传。
- App Store Connect 不收重复的构建号（`pubspec.yaml` 里 `version` 加号后面的数字），每次上传前把它加一。

用 `./run.sh` 或 `flutter build ios` 打的包仍然带着明文 `config.json`，只适合装在自己手机上，不要上传。

## 远程推送

App 关着也能收到通知，需要三样东西都到位，缺一样就收不到：

1. **签名里有推送权限**。`ios/Runner/Runner.entitlements` 已经声明了，但要让 Xcode 生成带这项权限的描述文件：在 Xcode → Settings → Accounts 里登录付费的 Apple 开发者账号，自动签名会完成其余的事。没登录时真机打包会报 `doesn't include the Push Notifications capability`。
2. **把这个 App 的 Apple 推送凭证交给 Telegram**。在 <https://my.telegram.org> 登录，进入 API development tools 里自己的应用，在推送设置处上传。开发签名的包走 Apple 的开发环境，TestFlight 和 App Store 的包走正式环境，两套都要配。
3. **App 向 Telegram 登记设备**。这一步是自动的，状态显示在「我 → 设置 → 通知 → 远程推送」。

推送的文字不是 Telegram 发来的成品，而是一个代号加几个参数，由 iOS 到 `ios/Runner/Localizable.strings` 里查代号对应的句子。这个文件由 `python3 tool/gen_push_strings.py` 生成，要改措辞就改那个脚本。

来电推送（VoIP 推送）用的是同一份证书，不需要另外上传。iOS 规定应用每收到一次 VoIP 推送都必须在系统来电界面上报一个来电，否则会被系统结束，所以这两样是一起开关的。中国大陆地区不允许使用 CallKit，那里会自动退回到只在应用内提示。

不连真机也能看推送的样子和点击后的跳转：

```bash
flutter run --dart-define=CCGRAM_DEMO=true --dart-define=CCGRAM_DEMO_PUSH=true
```

然后把一个推送内容（JSON 文件）发给模拟器：

```bash
xcrun simctl push booted dev.ccgram.ccgram payload.json
```

## 演示模式

不登录账号、用内置的假数据浏览界面（调界面时很方便）：

```bash
flutter run --dart-define=CCGRAM_DEMO=true
```

演示模式下发出去的照片、视频、文件会显示在对话里，并模拟一段上传过程。想检查 GIF 的自动播放，可以再加一个参数指向本机的一个 mp4（只在模拟器里有效）：

```bash
flutter run --dart-define=CCGRAM_DEMO=true --dart-define=CCGRAM_DEMO_GIF=/path/to/clip.mp4
```

## 功能

- 登录：手机号 / 扫码 / 两步验证，多账号切换
- 账号管理：更换头像（带裁剪）、姓名、简介、用户名、更换手机号，显示账号所在数据中心（DC），查看和下线登录设备
- 群组和频道管理：新建群组 / 频道，修改名称、简介、头像，邀请链接（生成、分享、重置），添加和移除成员，设置和取消管理员，成员权限，退出或解散
- 隐私：手机号、在线状态、头像、简介、转发来源、通话、群组邀请的可见范围（含例外名单），黑名单，长期不登录自动注销
- 通知：私聊 / 群组 / 频道的默认提醒和消息预览，单个对话按时长静音
- 两步验证：设置、修改、关闭密码，设置恢复邮箱；密码只通过应用内安全键盘输入
- 对话列表：文件夹、归档、置顶、静音、未读与 @ 提醒、输入状态、快捷筛选（未读 / 私聊 / 群组 / 频道 / 机器人）
- 聊天：文字（支持 Markdown 输入）、图片、视频、GIF、贴纸、语音、文件、投票、位置、链接预览、回应、回复、转发、编辑、删除、置顶、内联按钮
- 打开对话时定位到第一条未读消息，往下滑动继续加载
- 相册（一起发的多张图片 / 视频）合并成一个气泡；左滑消息快速回复；置顶消息栏；消息多选后批量复制 / 转发 / 删除
- 点击 t.me 邀请链接预览并加入群组或频道
- 发送：照片 / 视频 / 文件、贴纸（最近、收藏、已安装的贴纸包）、语音消息；一次选多张照片 / 视频会作为相册发出，视频自动带封面图和时长
- 发送中的媒体和文件显示上传进度，点进度圈可以取消
- GIF 在聊天里自动静音循环播放（超过 10 MB 的点一下才下载）
- 视频贴纸（WebM / VP9，带透明）在聊天里循环播放。iOS 自己解不了这种格式，解码用的是编译进应用的 libvpx
- 群里输入 `@` 弹出成员列表，没有用户名的成员也能提及；长按发送按钮可以静默发送
- App 在前台时账号显示为在线，退到后台后恢复为离线
- 语音和视频通话：在对方的资料页或私聊右上角点通话按钮（右上角的按钮可以选语音或视频），通话中随时可以开关摄像头、切换前后摄像头。接听视频来电时摄像头默认不打开。点聊天里的通话记录可以回拨。通话界面可以收起，顶部会留一条返回通话的提示。拨出时有回铃音。来电走系统的来电界面（CallKit），应用关闭时也会响铃（靠 VoIP 推送；可以在「我 → 设置 → 通知」里关掉，关掉后来电只在应用开着时提示）。传声音用的是 Telegram 自己的通话库，所以和官方客户端互通
- 私密聊天（端到端加密，只存在这台设备上）：可以设置阅后即焚的时间，并在资料页查看加密密钥的图形和十六进制文字，用来和对方核对
- 贴纸：在贴纸面板或「我 → 表情」里按名字搜索贴纸包、按表情搜索贴纸，添加和移除贴纸包；点聊天里的贴纸或 t.me/addstickers 链接可以查看并添加整个贴纸包，长按贴纸收藏
- 搜索：全局搜索对话 / 用户名 / 消息，对话内搜索
- AI：未读摘要、对话问答、消息翻译、回复建议、频道速览（私密聊天里不提供）。不内置任何服务：在「我 → 设置 → AI」里选 OpenAI 兼容或 Claude 接口格式，填自己的接口地址和 API Key，保存后自动获取模型列表来选。也可以一键关闭，所有 AI 入口随之隐藏
- 语音转文字：用系统自带的语音识别，不需要 Premium
- 新消息通知：App 开着时由 App 自己发；被挂起或关闭后靠远程推送（需要先完成下面「远程推送」一节的配置）。点通知直接进入对应账号的对应对话
- 关键词：高亮关注的内容，折叠不想看的内容
- 外观：主题色、深色 / 纯黑、字号、气泡圆角、聊天背景、紧凑列表
- 底栏从左到右：消息、通讯录、发现（频道阅读）、我（设置）
- 联系人：底部「通讯录」页按最后上线或姓名排序，可搜索姓名 / 用户名 / 手机号；通过手机号或用户名添加联系人，长按修改备注名或删除；也可以在对方的资料页里添加 / 删除
- 个人资料页：显示注册时间（Telegram 不公开这项信息，按用户 ID 估算，可能相差几个月；陌生人刚发来消息时用 Telegram 提供的准确月份）和账号所在数据中心；私密聊天按钮在「消息」旁边
- 内容管理：频道阅读模式、媒体批量保存到相册 / 批量导出文件

## 目录结构

```
lib/
  td/        TDLib 的 FFI 封装（JSON 接口）
  core/      账号会话、数据缓存（对话 / 用户 / 文件）、设置、通知、语音转码
  ai/        AI 服务调用（OpenAI 兼容 / Claude 两种接口格式）
  ui/        界面：auth 登录、home 首页各标签、chat 聊天、settings 设置、ai AI 面板
  dev/       演示模式的假数据
packages/tdlib_native/   本地 iOS 插件：打包预编译的 TDLib 框架，并提供系统语音识别
```

视频贴纸的解码器在 `packages/tdlib_native/ios/tdlib_native/Sources/webm_sticker/`，它依赖的 libvpx 以预编译的 `Frameworks/vpx.xcframework` 形式放在同一个包里。需要重新编译 libvpx（比如升级版本）时运行 `./tool/build_libvpx.sh`，它会从官方仓库下载固定版本的源码并重新生成这个文件。

TDLib 来自 [Swiftgram/TDLibFramework](https://github.com/Swiftgram/TDLibFramework) 的预编译包，版本写在 `packages/tdlib_native/ios/tdlib_native/Package.swift` 里。

## 内部测试功能（私有模块）

`internal/` 是一个 git 子模块，指向私有仓库 [CaoBill0522/CCGram-internal](https://github.com/CaoBill0522/CCGram-internal)，里面是内部测试功能，不随本仓库开源。

没有它也能完整构建和运行：克隆本仓库后 `internal/` 是空目录，`./run.sh` 和两个打包脚本从 `lib/main.dart` 启动，得到的就是这里的源码对应的应用。

有那个仓库权限的人执行一次：

```bash
git submodule update --init
```

之后 `./run.sh` 和打包脚本会改从 `internal/src/main.dart` 启动；临时不想带它时在命令前加 `CCGRAM_PLAIN=1`。它通过 `lib/addons.dart` 里的扩展点接入应用，安卓部分由 `android/settings.gradle.kts` 在目录存在时自动加入。

## 还没做的

- 群组语音聊天和直播。
- 通话中的屏幕共享。

## 许可证

CCGram 自己的源码按 [MIT 许可证](LICENSE) 开放。仓库里随附的预编译库各按自己的许可证：TDLib（Boost Software License 1.0）、tgcalls 及其 WebRTC 分支（LGPL v3 / BSD）、libvpx（BSD 3-Clause）、wireguard-go（MIT）和 gVisor（Apache 2.0）。CCGram 不是 Telegram 的官方应用，与 Telegram 没有关联。

## 致谢

- 语音通话使用 Telegram 的通话库 [tgcalls](https://github.com/TelegramMessenger/tgcalls)（GNU Lesser General Public License v3，© The Telegram Calls Library Authors）及其 WebRTC 分支。它以独立的动态库 `CCGramCalls.framework` 的形式随应用分发，源码未经修改，取自 Telegram-iOS 仓库的提交 `24638bc`；CCGram 自己的封装在 `native/call_engine/`，重新编译用 `./tool/build_call_engine.sh`。
- 视频贴纸解码使用 [libvpx](https://github.com/webmproject/libvpx)（BSD 3-Clause License，© The WebM Project authors）。
- 注册时间估算用的「用户 ID ↔ 注册日期」对照点整理自 [Jobians/telegram-id-age](https://github.com/Jobians/telegram-id-age)（MIT License © 2025 JOBIANSTECHIE）。
