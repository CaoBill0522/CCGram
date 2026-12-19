# CCGram TestFlight 审核资料

对应 App Store Connect → 你的 App → TestFlight → 「测试信息」和「Beta 版 App 审核信息」。
英文部分直接复制粘贴；`【】` 里的内容换成你自己的。

---

## 0. 审核员怎么登录

登录页输入审核专用号码 **+1 202 555 0199**，验证码 **13579**，进入 App 自带的演示账号（示例聊天、群、频道、通话），不连 Telegram。别的号码照常登录 Telegram。演示账号里「退出登录」会回到正常登录页。

---

## 1. 测试信息（Test Information）

**Beta App Description（测试说明，测试员会看到）**

```
CCGram is a third-party Telegram client for iPhone with a clean, familiar layout. Chat, call, share photos and files, join groups and channels and open Mini Apps with your existing Telegram account.

Extras include themes and app icons, keyword highlighting, a Declutter page to hide features you never use, on-device voice-to-text, and optional AI replies through an AI service you set up yourself.

CCGram is not an official Telegram app and is not affiliated with Telegram.
```

**Feedback Email（反馈邮箱）**：`【你的邮箱】`

**Marketing URL**：可以不填。

**Privacy Policy URL（隐私政策网址，外部测试必填）**：`【隐私政策的公开网址】`
草稿在同目录 [privacy-policy.md](privacy-policy.md)，需要放到任何能公开访问的网页上（GitHub Pages、Notion 公开页面、你自己的服务器都行）。

---

## 2. Beta 版 App 审核信息（Beta App Review Information）

**联系人**：名、姓、电话、邮箱填你自己的。

**Sign-in required（需要登录）**：勾选。

- Username：`+12025550199`
- Password：`13579`

（号码选的是美国专门留给影视作品用的 555-01xx 段，不会是任何人的真号码。）

**Review Notes（审核备注）**

```
CCGram is an unofficial third-party Telegram client built on Telegram's open API and TDLib (https://core.telegram.org/api), using the developer's own api_id. It is not affiliated with Telegram; the app says so at the bottom of Me → Settings.

HOW TO SIGN IN
Telegram signs in with a phone number and a one-time code. For review, enter the phone number +1 202 555 0199 (country United States/Canada, +1) and the code 13579 on the sign-in screen. This opens a built-in demo account with sample chats, groups, channels and calls, so every screen can be reviewed without a real Telegram account. Nothing is sent to Telegram in the demo account. Signing out (Me → Settings → Log Out) returns to the normal sign-in screen. Real phone numbers sign in to Telegram as usual.

WHERE THINGS ARE
- Delete account: Me → Settings → Account & Security → Delete Account. This deletes the Telegram account and its data on Telegram's servers.
- Report: in groups and channels, long-press a message → Report; for any chat or person, open its profile → Report.
- Block: a person's profile → Block; blocked users are listed in Me → Settings → Privacy.
- Third-party client notice: bottom of Me → Settings.

USER-GENERATED CONTENT
All content comes from Telegram. Users can report messages, chats and users to Telegram's moderators, block users, and mute or leave chats. Sensitive media is blurred as Telegram marks it.

AI (OPTIONAL)
AI features are off until the user enters their own AI service address and key in Me → CCGram Features → AI. Before anything is sent, a consent screen says which chat content goes to that service. AI is never offered in secret chats. CCGram has no server of its own and does not store or forward this content.

PAYMENTS
Payments are Telegram Bot Payments for physical goods and services, paid by card through the bot's own payment provider. Telegram Stars and Telegram Premium cannot be bought in the app.

MINI APPS
Mini Apps are web pages provided by Telegram bots and shown in a web view.

PERMISSIONS
Camera and microphone: calls, video and voice messages. Photos: choosing and saving media. Location: sending a location in a chat. Speech recognition: turning voice messages into text. Face ID: only when a Mini App asks for confirmation.

BACKGROUND MODES
voip: incoming Telegram calls shown with CallKit. audio: keeping calls and voice-message playback going in the background.

Thank you for reviewing CCGram.
```

---

## 3. 每次上传新版本时填的「测试内容」（What to Test）

```
Please try:
- Signing in, the chat list and sending messages, photos, voice and video messages.
- Voice and video calls, including group voice chats.
- Me → CCGram Features: themes and icons, Declutter (turn off stories, gifts, effects and more), keywords, voice-to-text.
- Settings: notifications, privacy, chat folders, storage.

Please report crashes, anything that looks wrong, and features you miss from other Telegram apps.
```

中文测试员也可以看这段：

```
请重点试试：登录、聊天列表、发消息/图片/语音/视频消息；语音和视频通话、群语音聊天；「我 → CCGram 特性」里的主题与图标、CCGram 净化、关键词、语音转文字；设置里的通知、隐私、聊天文件夹、存储空间。

遇到闪退、显示不对、或者想要的功能，都欢迎反馈。
```

---

## 4. 上传时会问到的问题

**加密（Export Compliance）**：Info.plist 里声明加密属于豁免范围（`ITSAppUsesNonExemptEncryption = false`），和官方 Telegram、Signal 的 iOS 版写法一样，所以上传时不会再问加密的问题，也不需要上传加密文件。

- App 里确实有加密（TDLib 的 MTProto、私密聊天、通话），但用的都是 AES、RSA、Diffie-Hellman、SHA-2 这类公开标准算法，属于面向大众的通讯软件。
- 这是一项合规声明。严格按美国出口规定，这类软件每年要向美国商务部（BIS）报一次自我分类报告；只是自己用 TestFlight 的话，实际影响很小。
- 不要改回 `true`：改成 `true` 就必须在 App Store Connect 的「App 加密文稿」里上传文件、拿到代码，再写进 `ITSEncryptionExportComplianceCode`，否则上传会报「Invalid Export Compliance Code」。

**内容分级（Age Rating）**：TestFlight 不强制，但正式上架时要填。因为可以看到用户发的任意内容，「无限制网页访问 / 用户生成内容」相关的项要如实选，分级大概率是 17+。

---

## 5. 提交清单

- [ ] 隐私政策放到公开网址
- [ ] 版本号：现在是 0.1.0 (1)，每次上传 build 号要加 1
- [ ] `flutter build ipa --release` 打包，用 Xcode Organizer 或 Transporter 上传
- [ ] 先加自己为「内部测试员」装上试一遍（内部测试不用审核）
- [ ] 再建「外部测试」群组，填好上面的资料，提交审核
