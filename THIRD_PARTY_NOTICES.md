# 轻叙使用的第三方组件

轻叙自身采用 [MIT 许可证](LICENSE)。第三方代码、字体和原生库沿用各自的许可。再分发安装包或便携版时，请保留 Flutter 生成的 `NOTICES.Z` 和下列随包声明。

| 平台 | Flutter 声明 | 补充声明 |
| --- | --- | --- |
| Android APK | `assets/flutter_assets/NOTICES.Z` | `assets/` 下的 [通用声明](docs/third-party/common/Qingxu-Notices.txt) 和 [Android 声明](docs/third-party/android/Qingxu-Android-Notices.txt) |
| Windows | `data/flutter_assets/NOTICES.Z` | `data/third-party/` 下的 [通用声明](docs/third-party/common/Qingxu-Notices.txt) 和 [Windows 声明](docs/third-party/windows/Qingxu-Windows-Notices.txt) |

APK 可用 ZIP 工具打开。`NOTICES.Z` 使用 gzip 压缩，解压后可按包名查找 Flutter 引擎、Dart、插件和传递依赖的版权及许可证原文。Flutter 收集的条目也可能涵盖其他平台或开发工具。

## Flutter 和 Dart

[Flutter](https://github.com/flutter/flutter) 和 SDK 内的 `flutter_localizations` 使用 BSD-3-Clause。以下为 [pubspec.yaml](pubspec.yaml) 声明的其他直接运行依赖。具体版本与传递依赖见 [pubspec.lock](pubspec.lock)。

| 许可 | 组件 |
| --- | --- |
| MIT | [archive](https://pub.dev/packages/archive)、[file_picker](https://pub.dev/packages/file_picker)、[flutter_widget_from_html_core](https://pub.dev/packages/flutter_widget_from_html_core)、[html](https://pub.dev/packages/html)、[sqlite3](https://pub.dev/packages/sqlite3)、[xml](https://pub.dev/packages/xml) |
| BSD-3-Clause | [crypto](https://pub.dev/packages/crypto)、[flutter_markdown_plus](https://pub.dev/packages/flutter_markdown_plus)、[flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage)、[markdown](https://pub.dev/packages/markdown)、[package_info_plus](https://pub.dev/packages/package_info_plus)、[path_provider](https://pub.dev/packages/path_provider)、[pub_semver](https://pub.dev/packages/pub_semver)、[shared_preferences](https://pub.dev/packages/shared_preferences)、[url_launcher](https://pub.dev/packages/url_launcher) |
| Apache-2.0 | [cryptography](https://pub.dev/packages/cryptography)、[flutter_inappwebview](https://pub.dev/packages/flutter_inappwebview) |

[通用声明](docs/third-party/common/Qingxu-Notices.txt) 收录了 archive 4.8.0 的 `LICENSE-other.md`，涵盖其压缩算法等衍生代码。Google 的 Material Icons 字体取自 Flutter SDK，随 SDK 附 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 条款。发布构建可能只保留应用使用的图标。[SQLite](https://sqlite.org/copyright.html) 原生库属于公有领域，Dart 绑定另按 MIT 许可。

## 平台组件

- **Android** 使用 AndroidX、Kotlin、kotlinx.coroutines、Tink Android、ReLinker 等组件。[Android 声明](docs/third-party/android/Qingxu-Android-Notices.txt) 包含 Apache-2.0 条款和 DataStore 所附的 Protocol Buffers 许可。部分 AndroidX 库还在 APK 的 `META-INF/androidx/` 下保留声明。
- **Windows** 的 [flutter_inappwebview_windows](https://pub.dev/packages/flutter_inappwebview_windows) 使用 Microsoft.Web.WebView2 1.0.3650.58、Microsoft.Windows.ImplementationLibrary 1.0.250325.1、Microsoft.Windows.CppWinRT 2.0.250303.1 和 nlohmann.json 3.12.0。[Windows 声明](docs/third-party/windows/Qingxu-Windows-Notices.txt) 收录这些 NuGet 包的许可和附加通知。应用随附 WebView2Loader.dll，系统上的 WebView2 运行时遵循微软另行提供的条款。

## 更新与核对

升级依赖后，对照锁文件、Android 的 `:app:dependencies --configuration releaseRuntimeClasspath` 输出和 Windows 插件的 CMake 配置复核上述清单。检查依赖包中 Flutter 未自动收录的附加通知，并核对两个平台实际构建产物中的声明文件。
