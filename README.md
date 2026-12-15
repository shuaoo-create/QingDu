# 晴度 QingDu · 1.1.1

晴度是一个中文 Mac 菜单栏工具。用 Mac 内置摄像头观察表情变化，随时记下自己的感受，回顾最近 24 小时有读数的时段。

[下载 Mac 测试版和完整源码](https://shio.pro/software/) · [反馈问题或建议](https://github.com/shuaoo-create/QingDu/issues/new) · [私下反馈](mailto:hello@shio.pro?subject=QingDu%201.1.1)

**适用环境**　Apple 芯片、macOS 14 或更高版本、内置摄像头。预编译包使用本地临时签名，尚未通过 Apple 公证，系统可能阻止打开。可以审阅源码后在本机构建。请保留系统安全设置。[了解 macOS 的应用安全提示](https://support.apple.com/zh-cn/102445)

## 试用

1. 打开晴度，点菜单栏图标，选择「开启自动检测」。如同意使用内置摄像头，请在系统提示时允许。让画面中只有自己，面向屏幕自然放松约 5 秒。
2. 50 分代表接近你的自然表情。光线、角度和说话都可能影响结果。分数只供自我观察，不能判断真实情绪或用于诊断。
3. 觉得读数和感受不一致时，可按 1–9 分自评。自评最初占 80%，在 3 分钟内逐渐降为零，也可撤销。举例来说，表情估分 81、自评 3/9，初始综合分为 36。
4. 点图表图标，选择一个本机私有报告文件夹，点击「生成最近 24 小时报告」。运行时每 5 分钟刷新。没有有效读数的时段留空。
5. 想停止采样，点「暂停检测」或退出。离开画面后停止记录，约 3 秒后关闭相机。待命时操作电脑可能重新触发检测。

## 隐私与反馈

影像在本机由 Apple Vision 处理。应用不录音、不保存或上传影像，未申请麦克风或网络访问权限。分数和自评写入本机沙盒，逐秒记录通常保留 24 小时。出报失败时可能延长到补报完成。HTML 报告在所选目录保留到手动删除。若选择云盘或共享文件夹，报告可能同步或被他人看到。

欢迎告诉我们哪一步不好用、想增加什么功能。复现问题时可以说明 macOS 版本和操作步骤。GitHub 讨论公开可见，请勿附人脸照片、私人报告、数据库、目录书签或日志中的个人信息。

## 从源码构建

安装包含 macOS SDK 和 Swift 编译器的 Xcode。在解压后的仓库根目录执行以下命令。标准测试采用合成数据，不启动摄像头。构建不会覆盖已安装的应用。

```sh
bash test.sh
bash build.sh
open build/晴度.app
```

使用 Swift 5 语言模式，目标为 arm64-apple-macos14.0。使用 AppKit、SwiftUI、AVFoundation、Vision 和 SQLite，无需第三方库。本机重新构建或换签后可能需要重新授予相机与文件夹权限。

## 代码索引

- `Sources/StatusApp.swift` 管理菜单栏、授权、唤醒与后台报告命令。
- `Camera.swift`、`FaceReader.swift`、`Presence.swift`、`Meter.swift` 负责采样、单人检测、校准、估分与自评。
- `Model.swift`、`Panel.swift`、`Theme.swift` 实现状态和界面。
- `Diary.swift` 与 `Reports.swift` 管理本地记录、统计、目录授权、报告和补报。
- `Resources/` 包含应用信息、沙盒权限和独立 HTML 报告模板。`Tools/Icon.swift` 生成应用图标。
- `Tests/` 包含评分、模拟界面、会话、统计与归档测试。如需额外图像测试，可用 `bash test.sh /path/to/portrait.jpg` 传入 [MediaPipe 测试图](https://storage.googleapis.com/mediapipe-assets/portrait.jpg)，本仓库不含照片。

### 可选的定时归档

普通使用无需安装后台任务。归档时刻按首次初始化时间确定，按东京时间显示。晴度运行和再次启动时会检查到期报告，休眠或关机期间可能延迟。需要在退出晴度后继续检查的开发者，可用 Python 3 生成可选的用户级 LaunchAgent 配置。

```sh
python3 Extras/make-agent.py "$HOME/Applications/晴度.app" > local.qingdu.daily.plist
plutil -lint local.qingdu.daily.plist
```

请将示例路径替换为自己安装的实际位置。脚本仅生成配置，不会安装或注册服务。配置在登录和每小时调用 `--report-due`，不会打开相机。该文件含个人路径，请勿上传。
