import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

const String kSiteUrl = 'https://vivaahmarriage.com/';

/// JavaScript injected into every page after it loads.
///  1) Pull-to-refresh (pull down from the top of the page to reload)
///  2) Download helper for blob:/data: files (e.g. PDF made by the page)
const String kPageScripts = r'''
(function () {
  // ---------- 1) Pull to refresh ----------
  if (!window.__vivaahPtr) {
    window.__vivaahPtr = true;
    var startY = 0, pulling = false, dist = 0, TH = 110;
    var ind = document.createElement('div');
    ind.style.cssText = 'position:fixed;top:-50px;left:50%;transform:translateX(-50%);' +
      'width:40px;height:40px;border-radius:50%;background:#fff;' +
      'box-shadow:0 2px 8px rgba(0,0,0,.35);z-index:2147483647;display:flex;' +
      'align-items:center;justify-content:center;font:bold 22px sans-serif;' +
      'color:#b3262b;pointer-events:none;';
    ind.textContent = '\u21BB';
    (document.body || document.documentElement).appendChild(ind);

    function atTop(el) {
      while (el && el !== document.body && el !== document.documentElement) {
        if (el.scrollTop > 0) return false;
        el = el.parentElement;
      }
      var se = document.scrollingElement || document.documentElement;
      return (window.pageYOffset || se.scrollTop || 0) <= 0;
    }
    document.addEventListener('touchstart', function (e) {
      if (e.touches.length !== 1) { pulling = false; return; }
      startY = e.touches[0].clientY; dist = 0; pulling = atTop(e.target);
    }, { passive: true });
    document.addEventListener('touchmove', function (e) {
      if (!pulling) return;
      dist = e.touches[0].clientY - startY;
      ind.style.transition = 'none';
      if (dist <= 0) { ind.style.top = '-50px'; return; }
      ind.style.top = Math.min(dist / 2.2 - 40, 60) + 'px';
      ind.style.transform = 'translateX(-50%) rotate(' + (dist * 2) + 'deg)';
    }, { passive: true });
    document.addEventListener('touchend', function () {
      if (!pulling) return;
      pulling = false;
      ind.style.transition = 'top .2s';
      if (dist >= TH) { ind.style.top = '50px'; window.location.reload(); }
      else { ind.style.top = '-50px'; }
      dist = 0;
    }, { passive: true });
  }

  // ---------- 2) blob:/data: downloads ----------
  if (!window.__vivaahDl) {
    window.__vivaahDl = true;
    function sendFile(url, name) {
      fetch(url).then(function (r) { return r.blob(); }).then(function (b) {
        var fr = new FileReader();
        fr.onloadend = function () {
          var s = String(fr.result || '');
          var i = s.indexOf(',');
          VivaahDownload.postMessage(JSON.stringify({
            name: name || '', mime: b.type || '', data: s.substring(i + 1)
          }));
        };
        fr.readAsDataURL(b);
      }).catch(function () {});
    }
    function special(h) {
      h = String(h || '');
      return h.indexOf('blob:') === 0 || h.indexOf('data:') === 0;
    }
    var origClick = HTMLAnchorElement.prototype.click;
    HTMLAnchorElement.prototype.click = function () {
      if (special(this.href)) { sendFile(this.href, this.download); return; }
      return origClick.apply(this, arguments);
    };
    document.addEventListener('click', function (e) {
      var a = e.target && e.target.closest ? e.target.closest('a') : null;
      if (a && special(a.href)) {
        e.preventDefault(); e.stopPropagation();
        sendFile(a.href, a.download);
      }
    }, true);
    var origOpen = window.open;
    window.open = function (u) {
      if (special(u)) { sendFile(String(u), ''); return null; }
      return origOpen.apply(window, arguments);
    };
  }
})();
''';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VivaahApp());
}

class VivaahApp extends StatelessWidget {
  const VivaahApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vivaah Marriage Bureau',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.red),
      home: const WebShell(),
    );
  }
}

class WebShell extends StatefulWidget {
  const WebShell({super.key});

  @override
  State<WebShell> createState() => _WebShellState();
}

class _WebShellState extends State<WebShell> {
  late final WebViewController _controller;
  int _progress = 0;
  DateTime? _lastBackPress;

  @override
  void initState() {
    super.initState();

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onPageFinished: (_) {
            _controller.runJavaScript(kPageScripts);
          },
          // FIX 3: open map / phone / WhatsApp / mail links outside the
          // WebView (Google Maps app, dialer, WhatsApp, etc.).
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri != null && _shouldOpenExternally(uri)) {
              _openExternal(uri);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..addJavaScriptChannel(
        'VivaahDownload',
        onMessageReceived: (m) => _onDownloadMessage(m.message),
      )
      ..loadRequest(Uri.parse(kSiteUrl));

    // FIX 1: enable <input type="file"> (image upload) inside the WebView.
    // Without this handler Android WebView silently ignores the click.
    final platform = _controller.platform;
    if (platform is AndroidWebViewController) {
      platform.setOnShowFileSelector(_onShowFileSelector);
    }
  }

  bool _shouldOpenExternally(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    const webSchemes = {
      'http', 'https', 'about', 'data', 'blob', 'file', 'javascript',
    };

    // tel:, mailto:, sms:, geo:, whatsapp:, upi:, google.navigation: ...
    if (!webSchemes.contains(scheme)) return true;

    if (scheme == 'http' || scheme == 'https') {
      final host = uri.host.toLowerCase();
      final path = uri.path.toLowerCase();

      // FIX 4: direct links to documents (PDF etc.) -> browser downloads them
      const docExt = [
        '.pdf', '.doc', '.docx', '.xls', '.xlsx', '.ppt', '.pptx', '.zip',
      ];
      if (docExt.any(path.endsWith)) return true;
      if (host == 'maps.google.com' ||
          host == 'maps.app.goo.gl' ||
          host == 'maps.apple.com' ||
          host == 'wa.me' ||
          host == 'api.whatsapp.com' ||
          host.startsWith('maps.google.') ||
          ((host == 'goo.gl' || host.endsWith('.goo.gl')) &&
              path.startsWith('/maps')) ||
          (host.contains('google.') && path.startsWith('/maps'))) {
        return true;
      }
    }
    return false;
  }

  /// Receives files created inside the page (blob:/data: downloads).
  Future<void> _onDownloadMessage(String message) async {
    try {
      final m = jsonDecode(message) as Map<String, dynamic>;
      final bytes = base64Decode(m['data'] as String);
      final mime = (m['mime'] as String?) ?? '';
      var name = ((m['name'] as String?) ?? '').trim();
      if (name.isEmpty) {
        name = 'vivaah_${DateTime.now().millisecondsSinceEpoch}';
      }
      if (!name.contains('.')) {
        name += mime.contains('pdf') ? '.pdf' : '';
      }
      name = name.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_');

      final dir =
          (await getExternalStorageDirectory()) ?? await getTemporaryDirectory();
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(bytes, flush: true);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Downloaded: $name')),
        );
      }
      await OpenFilex.open(file.path, type: mime.isEmpty ? null : mime);
    } catch (e) {
      debugPrint('Download error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Download failed')),
        );
      }
    }
  }

  Future<void> _openExternal(Uri uri) async {
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (ok) return;
    } catch (e) {
      debugPrint('External launch failed: $e');
    }

    // Fallback: geo:lat,lng?q=address -> Google Maps web search link
    if (uri.scheme == 'geo') {
      final q = uri.queryParameters['q'] ?? uri.path;
      final web = Uri.https('www.google.com', '/maps/search/', {
        'api': '1',
        'query': q,
      });
      try {
        await launchUrl(web, mode: LaunchMode.externalApplication);
      } catch (e) {
        debugPrint('Maps fallback failed: $e');
      }
    }
  }

  /// Called by the WebView whenever the website opens a file chooser.
  /// Must return a list of file:// URIs (empty list = cancelled).
  Future<List<String>> _onShowFileSelector(FileSelectorParams params) async {
    try {
      final accept = params.acceptTypes;
      final imagesOnly =
          accept.isNotEmpty && accept.every((t) => t.startsWith('image/'));
      final multiple = params.mode == FileSelectorMode.openMultiple;

      final result = await FilePicker.platform.pickFiles(
        type: imagesOnly ? FileType.image : FileType.any,
        allowMultiple: multiple,
      );
      if (result == null) return [];

      return result.files
          .where((f) => f.path != null)
          .map((f) => File(f.path!).uri.toString())
          .toList();
    } catch (e) {
      debugPrint('File picker error: $e');
      return [];
    }
  }

  // FIX 2: Android back button -> go back in the website, only exit
  // when there is no more history (press twice to exit).
  Future<void> _handleBack() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
      return;
    }

    final now = DateTime.now();
    if (_lastBackPress == null ||
        now.difference(_lastBackPress!) > const Duration(seconds: 2)) {
      _lastBackPress = now;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Press back again to exit'),
            duration: Duration(seconds: 2),
          ),
        );
      return;
    }
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              if (_progress < 100)
                LinearProgressIndicator(value: _progress / 100, minHeight: 3),
              Expanded(child: WebViewWidget(controller: _controller)),
            ],
          ),
        ),
      ),
    );
  }
}
