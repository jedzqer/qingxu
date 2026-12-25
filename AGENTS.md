# 轻叙 · Qingxu 开发指南

轻叙是面向 Android 和 Windows 的 Flutter 聊天客户端。界面文案使用简体中文，沿用现有 Material 主题。环境配置、平台构建和离线试用步骤见 [README.md](README.md)。

## 定位代码

在仓库根目录运行 Codegraph。首次使用执行 `codegraph init -y .`，已有索引时执行 `codegraph status`，索引过期时执行 `codegraph sync`。使用 MCP 时将 `projectPath` 设为当前仓库绝对路径。可用 `codegraph explore "ChatController ChatEngine OpenAiChatClient"` 查看生成流程，再结合源码和测试核实调用关系。索引数据库只保留在本机。

应用在 `lib/main.dart` 组装依赖。聊天功能按职责放在 `lib/features/chat/` 下。

- `domain/` 定义消息、设置、存储和模型接口。保持这一层独立于 Flutter 界面和具体网络实现。
- `application/` 中的 `ChatController` 管理会话选择、生成状态和持久化，`ChatEngine` 编排模型请求与工具调用。新工具实现 `ChatTool`，在入口注册，校验参数并响应取消信号。
- `data/` 实现协议和存储。添加模型适配器时实现 `ModelClient.complete`，通过 `onText` 按顺序发送增量，结束时返回完整回复。改动会话格式时考虑现有本地数据的兼容性。
- `presentation/` 负责布局与交互。检查 800 逻辑像素断点两侧的抽屉和侧栏，以及 Windows 的 Ctrl + Enter 发送和中文输入法组词行为。

## 聊天行为与隐私

- 保持用户的阅读位置。发送、重试和流式追加文字时都不要强制滚动到底部。切换会话时确保生成中的回复仍属于原会话。
- 复用 `MotionSwap` 的淡入淡出和缩放过渡。流式文字只对新增部分做动效，避免重播已显示的文字，尊重系统的减少动画设置。完成后保留 Markdown 渲染和复制功能。
- 普通生成被停止时保留已收到的文字。重新生成被停止或失败时恢复原回复。变更请求流程时覆盖这两种情况。
- API 配置存入系统安全存储，会话单独保存在本机。避免把密钥和真实对话写入日志、测试样例或提交。更换服务地址时保留原密钥的跨服务校验。渲染 Markdown 图片时禁止自动联网或读取本地文件。

## 版本发布

仅在用户要求发布或调整版本时更新 `pubspec.yaml`，构建号递增。将版本号和 `CHANGELOG.md` 单独提交为 `chore(release): <版本号>`，发布时在该提交上创建带注释的 `v<版本号>` 标签。提交标题和标签省略 `+构建号`。

## 验证改动

### 共享 Android 模拟器

- 需要在 Android 上运行、调试或验证时，默认复用 `Qingxu_API_35`。先用 `adb devices -l` 查找在线模拟器，再用 `adb -s <设备ID> emu avd name` 确认 AVD 名称。设备 ID 可能变化，不要写死 `emulator-5554`。
- 如果该 AVD 尚未运行，用 Android SDK 的 `emulator -avd Qingxu_API_35` 启动这一台，等对应设备在线且 `adb -s <设备ID> shell getprop sys.boot_completed` 返回 `1` 后再部署。找不到该 AVD 时说明阻塞，不另建模拟器或自动切换到真机。
- 用 `flutter run -d <设备ID>` 运行；执行 ADB 命令时显式指定 `adb -s <设备ID>`。明确要求其他设备或 Android 版本时，按该要求验证。

### 本地检查

首次开发或依赖变化后运行 `flutter pub get`。使用 `dart format` 格式化改动过的 Dart 文件。修改生成流程时补充 `test/chat_engine_test.dart`，修改聊天交互时补充 `test/chat_page_test.dart`。

```powershell
flutter analyze
flutter test
git diff --check
```

手动验证流式输出时可在模型设置中填入 `https://mock.invalid/v1`，模型名用 `mock`，密钥留空。保存会覆盖当前配置，优先使用测试环境。发送任意文字，分别在顶部和手动滚动后检查阅读位置，再验证停止与重新生成。该地址由客户端直接处理，测试无需真实服务。
