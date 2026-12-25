# 轻叙 · Qingxu

打开就聊。轻叙是面向 Android 和 Windows 的 Flutter AI 对话客户端。

## 开始聊天

1. 打开「模型设置」，填写 OpenAI 兼容的 API 基础地址（例如 `https://api.openai.com/v1`）和服务商提供的模型 ID。也可以填写完整的 `/chat/completions` 地址。
2. 填写服务商的 API Key；本地服务无需认证时可留空。Android 模拟器可用 `10.0.2.2` 访问宿主机，实体手机需要填写手机可达的地址。
3. 保存后发送第一条消息。窗口足够宽时显示历史侧栏，窄窗口从左上角菜单访问。Windows 按 `Ctrl + Enter` 发送，`Enter` 换行。

回复支持流式生成、停止、重新生成、复制和 Markdown。会话保存在本机应用目录，API 配置保存在系统安全存储。会话暂不跨设备同步；单次生成会将当前对话发给所配置的模型服务。已保存的会话可以从对话菜单删除。

如模型支持函数调用，可在设置中打开「启用工具调用」并提问「请用工具查询我这台设备现在的时间」，验证工具结果能返回给模型。

## 阅读与交互

轻叙通过系统提示词引导模型先给结论、分短段回答。普通表格最多 3 列、6 行数据，每格不超过 12 个字。模型实际输出可能超出这一建议，客户端会按可用宽度和系统字号测量，放不下时改用纵向对比。每组的标签等宽，右侧文字换行后保持对齐。

回复可以在 Markdown 之间穿插重点提醒、对比和可选问卷。问卷无需打开工具调用，选好后点击「提交选择」会发出一条可读的用户消息，保留输入框草稿。也可以只答部分题目，或直接发消息跳过问卷。复制回复会得到可读内容，图片仅显示替代文字。

## 界面预览

在 VS Code 中打开 `lib/previews/chat_preview.dart`，切到 Flutter Widget Preview 面板，搜索“轻叙”。也可以在项目根目录运行 `flutter widget-preview start`。

提供手机（390 × 844 逻辑像素）和桌面（1100 × 760 逻辑像素）两个预览。打开即可查看环湖路线表格、重点提醒、随身物品对比和可选问卷。可从手机菜单或桌面侧栏进入「新对话」。发送任意消息或点击「重新生成」，可看到长篇《环湖手记》分批变速输出，途中可随时停止。回复由本地模拟，设置和会话仅保存在预览内存中，无需填写密钥。

## 离线测试输出

在「模型设置」点击「填入离线测试地址（无需密钥）」并保存。也可以填写 https://mock.invalid/v1 和任意模型名，密钥留空。保存会替换原配置，建议在测试环境使用。该地址只在应用内模拟，不发起网络请求。发送「阅读示例」可查看表格、提示和问卷分批出现的效果，其他消息会逐字返回多段占位文字。输出期间可自行滚动阅读，也可随时停止或重新生成。

## 开发目录

```text
lib/
  main.dart                           # 组装存储、模型适配器和工具
  app/qingxu_app.dart                  # 应用名称、主题与首页
  features/chat/
    domain/                           # 会话、模型与存储接口
    application/                      # 聊天状态、生成与工具调用流程
    data/                             # OpenAI 兼容适配、本地持久化
    presentation/                     # 聊天、历史侧栏和模型设置
android/                              # Android 原生入口与构建配置
windows/                              # Windows 原生窗口与构建配置
```

## 扩展方式

- **添加模型协议**：实现 `ModelClient.complete`，消费统一的会话与工具定义，并通过 `onText` 返回增量文本。现有 HTTP、SSE 和 JSON 逻辑集中在 `OpenAiChatClient`。
- **添加搜索等工具**：实现 `ChatTool`，提供函数名、描述、参数结构与执行逻辑，在 `lib/main.dart` 注册。`ChatEngine` 根据模型给出的 ID 匹配工具结果，并继续请求最终回复。工具只执行已注册的名称；每次生成最多四轮、八次调用。新工具应按自己的参数约束校验输入，并通过传入的取消信号结束异步工作。
- **更换数据存储**：实现 `ChatStore` 即可接入数据库；当前会话文件带有格式版本号，API 配置与会话分开存放。

## 本地运行

在项目目录中使用 Flutter 稳定版（工程基于 `3.50.4` 创建）：

```powershell
flutter doctor -v
flutter pub get
flutter run -d windows
```

安卓端先启动模拟器，或连接已开启 USB 调试的手机。在 `flutter devices` 中查看设备 ID，再执行 `flutter run -d <设备ID>`。

Windows 开发需启用 Windows 开发者模式以生成插件链接，并在 Visual Studio Installer 的「使用 C++ 的桌面开发」工具中具备 CMake、Windows SDK 和 C++ ATL。Android 最低支持 Android 7.0（API 24）。

```powershell
flutter analyze
flutter test
flutter build apk --debug
flutter build windows --release
```

Android 调试安装包位于 `build/app/outputs/flutter-apk/app-debug.apk`。Windows 运行 `build/windows/x64/runner/Release/qingxu.exe`，与同目录的 DLL 和 `data/` 一起使用。

Android 工程暂用 `com.example.qingxu`，正式发布前需换成自己的应用 ID。
