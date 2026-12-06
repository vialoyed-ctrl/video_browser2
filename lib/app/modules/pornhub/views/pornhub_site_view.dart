import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../data/sources/pornhub_source.dart';

/// User-visible navigation in the site's own browser session.
class PornHubSiteView extends StatefulWidget {
  const PornHubSiteView({
    super.key,
    required this.url,
    required this.canRetry,
  });

  final Uri url;
  final bool canRetry;

  @override
  State<PornHubSiteView> createState() => _PornHubSiteViewState();
}

class _PornHubSiteViewState extends State<PornHubSiteView> {
  late final WebViewController _browser = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setUserAgent(PornHubSource.defaultUserAgent)
    ..setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) {
          return !request.isMainFrame ||
                  PornHubSource.isAllowedPageUrl(request.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
      ),
    )
    ..loadRequest(widget.url);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.url.host),
        actions: [
          IconButton(
            tooltip: '站点首页',
            icon: const Icon(Icons.home_outlined),
            onPressed: () => _browser.loadRequest(Uri.parse(PornHubSource.baseUrl)),
          ),
          IconButton(
            tooltip: '刷新网页',
            icon: const Icon(Icons.refresh),
            onPressed: _browser.reload,
          ),
          if (widget.canRetry)
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('返回重试'),
            ),
        ],
      ),
      body: WebViewWidget(controller: _browser),
    );
  }
}
