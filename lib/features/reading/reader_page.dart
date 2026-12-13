import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'reading_controller.dart';
import 'reading_models.dart';

typedef ReadingWebViewBuilder =
    Widget Function(
      BuildContext context,
      Uri readerUri,
      Future<Uint8List> Function() createBootstrapBody,
      VoidCallback onRequestClose,
    );

class ReaderPage extends StatelessWidget {
  const ReaderPage({
    super.key,
    required this.controller,
    required this.book,
    this.webViewBuilder,
  });

  final ReadingController controller;
  final ReadingBook book;
  final ReadingWebViewBuilder? webViewBuilder;

  static Uri annotationsOverviewUriFor(Uri readerUri) =>
      readerUri.resolve('${readerUri.path}/annotations');

  @override
  Widget build(BuildContext context) {
    final uri = controller.readerUri(book.id);
    return Scaffold(
      body: (webViewBuilder ?? _buildProductionWebView)(
        context,
        uri,
        controller.createWebViewBootstrapBody,
        () => Navigator.of(context).maybePop(),
      ),
    );
  }

  Widget _buildProductionWebView(
    BuildContext context,
    Uri readerUri,
    Future<Uint8List> Function() createBootstrapBody,
    VoidCallback onRequestClose,
  ) => _FoliateWebView(
    readerUri: readerUri,
    createBootstrapBody: createBootstrapBody,
    onRequestClose: onRequestClose,
  );
}

class _FoliateWebView extends StatefulWidget {
  const _FoliateWebView({
    required this.readerUri,
    required this.createBootstrapBody,
    required this.onRequestClose,
  });

  final Uri readerUri;
  final Future<Uint8List> Function() createBootstrapBody;
  final VoidCallback onRequestClose;

  @override
  State<_FoliateWebView> createState() => _FoliateWebViewState();
}

class _FoliateWebViewState extends State<_FoliateWebView> {
  late final WebViewController _webViewController;
  bool _loading = true;
  bool _failed = false;
  bool _awaitingBootstrap = false;
  bool _bootstrapFailed = false;
  int? _bootstrapStatusCode;
  bool _renewalUsed = false;
  bool _renewalInFlight = false;
  Timer? _loadTimeout;

  Uri get _readingOrigin =>
      widget.readerUri.replace(path: '', query: '', fragment: '');
  Uri get _bootstrapUri => _readingOrigin.resolve('/api/app/bootstrap');
  Uri get _annotationsOverviewUri =>
      ReaderPage.annotationsOverviewUriFor(widget.readerUri);

  @override
  void initState() {
    super.initState();
    _webViewController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _onNavigationRequest,
          onPageFinished: _onPageFinished,
          onHttpError: _onHttpError,
          onWebResourceError: _onWebResourceError,
        ),
      );
    unawaited(_bootstrapAndOpenReader());
  }

  Future<void> _bootstrapAndOpenReader({bool retry = false}) async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _failed = false;
      _bootstrapFailed = false;
      _bootstrapStatusCode = null;
      _awaitingBootstrap = true;
      if (retry) {
        _renewalUsed = false;
        _renewalInFlight = false;
      }
    });
    _loadTimeout?.cancel();
    _loadTimeout = Timer(const Duration(seconds: 60), _showFailure);
    try {
      final body = await widget.createBootstrapBody();
      if (!mounted) return;
      await _webViewController.loadRequest(
        _bootstrapUri,
        method: LoadRequestMethod.post,
        // Android WebView fixes the POST content type; the endpoint accepts this
        // form body and sets the existing Secure, HttpOnly human session cookie.
        body: body,
      );
    } on Exception {
      _showFailure();
    }
  }

  NavigationDecision _onNavigationRequest(NavigationRequest request) {
    if (!request.isMainFrame) return NavigationDecision.navigate;
    final uri = Uri.tryParse(request.url);
    if (uri == null || uri.origin != widget.readerUri.origin) {
      return NavigationDecision.prevent;
    }
    if (uri.path == '/login') {
      _handleSessionExpiry();
      return NavigationDecision.prevent;
    }
    if (uri.path == '/library') {
      widget.onRequestClose();
      return NavigationDecision.prevent;
    }
    if (uri.path == _bootstrapUri.path ||
        uri.path == widget.readerUri.path ||
        uri.path == _annotationsOverviewUri.path) {
      return NavigationDecision.navigate;
    }
    return NavigationDecision.prevent;
  }

  void _onPageFinished(String url) {
    if (!mounted) return;
    final uri = Uri.tryParse(url);
    if (uri?.origin == widget.readerUri.origin &&
        uri?.path == _bootstrapUri.path &&
        _awaitingBootstrap) {
      _awaitingBootstrap = false;
      if (_bootstrapFailed) {
        if (_bootstrapStatusCode == 401 && !_renewalUsed) {
          _handleSessionExpiry();
        } else {
          _showFailure();
        }
        return;
      }
      unawaited(_openReader());
      return;
    }
    if (uri?.origin == widget.readerUri.origin &&
        (uri?.path == widget.readerUri.path ||
            uri?.path == _annotationsOverviewUri.path)) {
      _loadTimeout?.cancel();
      _renewalInFlight = false;
      setState(() => _loading = false);
      if (uri?.path == widget.readerUri.path) {
        unawaited(_applyPortraitReadingMargins());
      }
    }
  }

  Future<void> _applyPortraitReadingMargins() async {
    try {
      await _webViewController.runJavaScript('''
        (() => {
          const host = document.querySelector('.reading-house-foliate-view');
          if (!host || host.dataset.xiaxiaPortraitMargins === 'ready') return;
          host.dataset.xiaxiaPortraitMargins = 'ready';
          const addPortraitMargins = (doc) => {
            if (!doc?.head || doc.getElementById('xiaxia-phone-portrait-margins')) return;
            const style = doc.createElement('style');
            style.id = 'xiaxia-phone-portrait-margins';
            style.textContent = '@media (max-width: 620px) and (orientation: portrait) { body { padding-left: .65rem !important; padding-right: .65rem !important; } }';
            doc.head.appendChild(style);
          };
          const view = host;
          view.addEventListener('load', (event) => addPortraitMargins(event.detail?.doc));
          for (const content of view.renderer?.getContents?.() || []) addPortraitMargins(content.doc);
        })();
      ''');
    } on Exception {
      // The Reader still works with its native margins if the optional override fails.
    }
  }

  Future<void> _openReader() async {
    try {
      await _webViewController.loadRequest(widget.readerUri);
    } on Exception {
      _showFailure();
    }
  }

  void _onHttpError(HttpResponseError error) {
    final statusCode = error.response?.statusCode;
    final requestUri = error.request?.uri;
    if (statusCode == 401 && requestUri?.origin == widget.readerUri.origin) {
      if (requestUri?.path == _bootstrapUri.path) {
        _bootstrapFailed = true;
        _bootstrapStatusCode = statusCode;
        return;
      }
      _handleSessionExpiry();
      return;
    }
    if (requestUri?.origin == widget.readerUri.origin &&
        requestUri?.path == _bootstrapUri.path &&
        statusCode != null &&
        statusCode >= 400) {
      _bootstrapFailed = true;
      _bootstrapStatusCode = statusCode;
      return;
    }
    if (statusCode != null &&
        statusCode >= 400 &&
        requestUri?.origin == widget.readerUri.origin &&
        requestUri?.path == widget.readerUri.path) {
      _showFailure();
    }
  }

  void _onWebResourceError(WebResourceError error) {
    if (error.isForMainFrame == true &&
        !error.url.toString().contains('/login')) {
      _showFailure();
    }
  }

  void _handleSessionExpiry() {
    if (!mounted || _renewalInFlight) return;
    if (_renewalUsed) {
      _showFailure();
      return;
    }
    _renewalUsed = true;
    _renewalInFlight = true;
    unawaited(_bootstrapAndOpenReader());
  }

  void _showFailure() {
    if (!mounted) return;
    _loadTimeout?.cancel();
    setState(() {
      _loading = false;
      _failed = true;
      _awaitingBootstrap = false;
      _renewalInFlight = false;
    });
  }

  @override
  void dispose() {
    _loadTimeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: WebViewWidget(controller: _webViewController)),
      if (_loading && !_failed)
        const Positioned.fill(
          child: ColoredBox(
            color: Color(0xFFF3ECDF),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('正在打开书页…'),
                ],
              ),
            ),
          ),
        ),
      if (_failed)
        Positioned.fill(
          child: ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('阅读暂时中断，请检查网络后重试。'),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => _bootstrapAndOpenReader(retry: true),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
