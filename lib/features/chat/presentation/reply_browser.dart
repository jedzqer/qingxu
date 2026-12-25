import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../domain/web_search.dart';
import 'chat_clipboard.dart';

Future<void> openReplyLink(
  BuildContext context,
  String href, {
  required bool inApp,
}) async {
  final uri = parseWebLink(href);
  if (uri == null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('仅支持打开公开的 HTTP 或 HTTPS 网页。')),
      );
    return;
  }
  if (inApp) {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => _BrowserPage(initial: uri)));
    return;
  }
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  } on Exception {
    // Missing platform support and a disabled browser share the same recovery.
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: const Text('无法打开系统浏览器。'),
        action: SnackBarAction(
          label: '复制链接',
          onPressed: () {
            if (context.mounted) copyChatText(context, href, '已复制链接');
          },
        ),
      ),
    );
}

class _BrowserPage extends StatefulWidget {
  const _BrowserPage({required this.initial});
  final Uri initial;

  @override
  State<_BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<_BrowserPage> {
  late Uri _uri = widget.initial;
  WebViewEnvironment? _environment;
  InAppWebViewController? _controller;
  Widget? _webView;
  String? _error;
  int _progress = 0;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      if (kIsWeb || InAppWebViewPlatform.instance == null) {
        throw UnsupportedError('WebView');
      }
      // URLs can contain private search terms. Avoid plugin request logs.
      PlatformInAppWebViewController.debugLoggingSettings.enabled = false;
      if (defaultTargetPlatform == TargetPlatform.windows) {
        if (await WebViewEnvironment.getAvailableVersion() == null) {
          throw UnsupportedError('WebView2');
        }
        final directory = await getApplicationSupportDirectory();
        final environment = await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(
            userDataFolder: directory.uri.resolve('WebView2').toFilePath(),
          ),
        );
        if (!mounted) {
          await environment.dispose();
          return;
        }
        _environment = environment;
      } else if (defaultTargetPlatform != TargetPlatform.android ||
          await InAppWebViewController.getCurrentWebViewPackage() == null) {
        throw UnsupportedError('WebView');
      }
      if (mounted) setState(() => _webView = _createWebView());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = defaultTargetPlatform == TargetPlatform.windows
            ? '内置浏览器不可用，请检查 Microsoft Edge WebView2 运行时。'
            : '内置浏览器不可用，请检查系统 WebView。';
      });
    }
  }

  InAppWebView _createWebView() => InAppWebView(
    webViewEnvironment: _environment,
    initialUrlRequest: URLRequest(url: WebUri.uri(_uri)),
    initialSettings: InAppWebViewSettings(
      useShouldOverrideUrlLoading: true,
      allowFileAccess: false,
      allowContentAccess: false,
      allowFileAccessFromFileURLs: false,
      allowUniversalAccessFromFileURLs: false,
      mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
      geolocationEnabled: false,
      thirdPartyCookiesEnabled: false,
      javaScriptBridgeEnabled: false,
      javaScriptCanOpenWindowsAutomatically: false,
      disableDefaultErrorPage: true,
    ),
    onWebViewCreated: (controller) => _controller = controller,
    onPermissionRequest: (_, request) async => PermissionResponse(
      resources: request.resources,
      action: PermissionResponseAction.DENY,
    ),
    onShowFileChooser: (_, _) => ShowFileChooserResponse(handledByClient: true),
    onLaunchingExternalUriScheme: (_, _) =>
        LaunchingExternalUriSchemeResponse(cancel: true),
    onDownloadStarting: (_, _) => DownloadStartResponse(
      action: DownloadStartResponseAction.CANCEL,
      handled: true,
    ),
    shouldOverrideUrlLoading: (_, action) async =>
        parseWebLink(action.request.url?.toString() ?? '') == null
        ? NavigationActionPolicy.CANCEL
        : NavigationActionPolicy.ALLOW,
    onLoadStart: (_, url) => _updateUrl(url),
    onUpdateVisitedHistory: (_, url, _) => _updateUrl(url),
    onProgressChanged: (_, progress) {
      if (mounted) setState(() => _progress = progress);
    },
    onReceivedError: (_, request, error) {
      if (mounted &&
          request.isForMainFrame == true &&
          error.type != WebResourceErrorType.CANCELLED) {
        setState(() => _error = '未能加载网页，请检查网络后重试。');
      }
    },
  );

  void _updateUrl(WebUri? url) {
    if (!mounted || url == null) return;
    final next = parseWebLink(url.toString());
    if (next != null) setState(() => _uri = next);
  }

  Future<void> _back() async {
    final controller = _controller;
    try {
      if (controller != null && await controller.canGoBack()) {
        if (!mounted) return;
        setState(() => _error = null);
        await controller.goBack();
        return;
      }
    } on Exception {
      // If the platform lost its renderer, the user can still leave the page.
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  void _external() => openReplyLink(context, _uri.toString(), inApp: false);

  @override
  void dispose() {
    unawaited(_environment?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _back),
          titleSpacing: 0,
          title: Tooltip(
            message: _uri.toString(),
            child: Text(
              _uri.host,
              style: Theme.of(context).textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          actions: [
            IconButton(
              tooltip: '复制网页链接',
              icon: const Icon(Icons.content_copy_rounded),
              onPressed: () => copyChatText(context, _uri.toString(), '已复制链接'),
            ),
            IconButton(
              tooltip: '用系统浏览器打开',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: _external,
            ),
            CloseButton(onPressed: () => Navigator.of(context).pop()),
          ],
        ),
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_webView != null)
                Offstage(offstage: _error != null, child: _webView),
              if (_error case final message?)
                Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Text(message, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _external,
                          icon: const Icon(Icons.open_in_new_rounded),
                          label: const Text('用系统浏览器打开'),
                        ),
                        if (_controller != null)
                          TextButton(
                            onPressed: () {
                              setState(() => _error = null);
                              _controller!.reload();
                            },
                            child: const Text('重新加载'),
                          ),
                      ],
                    ),
                  ),
                )
              else if (_progress < 100)
                Align(
                  alignment: Alignment.topCenter,
                  child: LinearProgressIndicator(
                    value: _progress == 0 ? null : _progress / 100,
                    semanticsLabel: '正在加载网页',
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
