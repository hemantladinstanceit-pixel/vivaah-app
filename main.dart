import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

const String kSiteUrl = 'https://www.vivaahmarriage.com/';
const Color kBrand = Color(0xFF950045);

/// Bottom tabs shown BEFORE login. Edit labels / URLs here.
class AppTab {
  const AppTab(this.label, this.icon, this.selectedIcon, this.url, this.path);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String url;
  final String path;
}

const List<AppTab> kTabs = [
  AppTab('Home', Icons.home_outlined, Icons.home, kSiteUrl, '/'),
  AppTab('Stories', Icons.favorite_border, Icons.favorite,
      'https://www.vivaahmarriage.com/success-stories', '/success-stories'),
  AppTab('E-bulletin', Icons.menu_book_outlined, Icons.menu_book,
      'https://www.vivaahmarriage.com/e-bulletin', '/e-bulletin'),
  AppTab('Contact', Icons.call_outlined, Icons.call,
      'https://www.vivaahmarriage.com/contactus', '/contactus'),
];

/// Pages that only exist after login. When the user opens one of these,
/// the app treats them as logged in and shows the bottom tab bar.
/// Add more member-only paths here if needed.
const List<String> kMemberPaths = [
  '/dashboard',
  '/likeshortlist',
  '/blurimagerequest',
];

/// JavaScript that opens the website's own Login popup / page.
/// Returns true if something was clicked.
const String kOpenLoginJs = r'''
(function () {
  function txt(e) { return (e.textContent || '').replace(/\s+/g, ' ').trim().toLowerCase(); }
  var el = document.querySelector(
    '[data-bs-target*="ogin" i],[data-target*="ogin" i],' +
    '[data-bs-target*="ignin" i],[data-target*="ignin" i],a[href*="login" i]');
  if (!el) {
    var list = document.querySelectorAll('a,button,[role="button"]');
    for (var i = 0; i < list.length; i++) {
      if (list[i].closest && list[i].closest('form,.modal')) continue;
      var t = txt(list[i]);
      if (t === 'login' || t === 'log in' || t === 'sign in' || t === 'signin') {
        el = list[i]; break;
      }
    }
  }
  if (el) { window.scrollTo(0, 0); el.click(); return true; }
  var ids = ['#loginModal', '#login-modal', '#loginpopup', '#login', '#signin'];
  for (var j = 0; j < ids.length; j++) {
    var m = document.querySelector(ids[j]);
    if (!m) continue;
    try {
      if (window.jQuery && jQuery.fn.modal) { jQuery(m).modal('show'); return true; }
      if (window.bootstrap && bootstrap.Modal) { new bootstrap.Modal(m).show(); return true; }
    } catch (e) {}
  }
  return false;
})();
''';

/// JavaScript injected into every page after it loads.
///  - app-like CSS (no tap flash, no text selection, hidden scrollbars)
///  - pull-to-refresh
///  - download helper for blob:/data: files
const String kPageScripts = r'''
(function () {
  // ---------- 0) App-like CSS ----------
  if (!document.getElementById('__vivaah_style')) {
    var st = document.createElement('style');
    st.id = '__vivaah_style';
    st.textContent =
      '*{-webkit-tap-highlight-color:transparent;-webkit-touch-callout:none}' +
      'body{-webkit-user-select:none;user-select:none}' +
      'input,textarea,[contenteditable="true"]{-webkit-user-select:text;user-select:text}' +
      '::-webkit-scrollbar{display:none}';
    (document.head || document.documentElement).appendChild(st);
  }

  // ---------- 1) Pull to refresh ----------
  if (!window.__vivaahPtr) {
    window.__vivaahPtr = true;
    var startY = 0, pulling = false, dist = 0, TH = 110;
    var ind = document.createElement('div');
    ind.style.cssText = 'position:fixed;top:-50px;left:50%;transform:translateX(-50%);' +
      'width:40px;height:40px;border-radius:50%;background:#fff;' +
      'box-shadow:0 2px 8px rgba(0,0,0,.35);z-index:2147483647;display:flex;' +
      'align-items:center;justify-content:center;font:bold 22px sans-serif;' +
      'color:#950045;pointer-events:none;';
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

  // ---------- 3) Login state detection ----------
  if (!window.__vivaahAuth) {
    window.__vivaahAuth = true;
    function norm(t) { return String(t || '').replace(/\s+/g, ' ').trim().toLowerCase(); }
    // The website shows its own bottom menu (Search / Matches / Like / Profile)
    // only for logged-in members.
    function hasMemberBar() {
      try {
        var w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null);
        var n;
        while ((n = w.nextNode())) {
          if (norm(n.nodeValue) !== 'matches') continue;
          var el = n.parentElement, depth = 0;
          while (el && depth < 8) {
            var cs = getComputedStyle(el);
            if ((cs.position === 'fixed' || cs.position === 'sticky') && el.offsetHeight > 0) {
              var t = norm(el.innerText);
              if (t.indexOf('search') > -1 && t.indexOf('like') > -1 && t.indexOf('profile') > -1) return true;
            }
            el = el.parentElement; depth++;
          }
        }
      } catch (e) {}
      return false;
    }
    var sentIn = false;
    function report() {
      if (!sentIn && hasMemberBar()) { sentIn = true; VivaahAuth.postMessage('in'); }
    }
    report();
    setTimeout(report, 1500);
    setTimeout(report, 4000);
    setInterval(report, 3000);
    document.addEventListener('click', function (e) {
      var el = e.target, depth = 0;
      while (el && depth < 4) {
        var t = norm(el.innerText || el.textContent);
        if (t === 'log out' || t === 'logout' || t === 'sign out') {
          sentIn = false; VivaahAuth.postMessage('out'); return;
        }
        el = el.parentElement; depth++;
      }
    }, true);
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
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const VivaahApp());
}

class VivaahApp extends StatelessWidget {
  const VivaahApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vivaah Marriage Bureau',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: kBrand),
      ),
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

  bool _splashVisible = true;
  bool _firstLoaded = false;
  bool _minSplashDone = false;
  bool _hasError = false;
  int _tabIndex = 0;
  bool _loggedIn = false;
  bool _pendingLogin = false;
  DateTime? _ignoreAuthUntil;

  @override
  void initState() {
    super.initState();

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onPageStarted: (_) {
            if (mounted && _hasError) setState(() => _hasError = false);
          },
          onPageFinished: (_) {
            _controller.runJavaScript(kPageScripts);
            _firstLoaded = true;
            _maybeHideSplash();
            if (_pendingLogin) {
              _pendingLogin = false;
              _controller.runJavaScript(kOpenLoginJs);
            }
          },
          onUrlChange: (change) {
            final uri = Uri.tryParse(change.url ?? '');
            if (uri == null || !mounted) return;
            var loggedIn = _loggedInForPath(uri.path);
            if (loggedIn == true && _inAuthIgnoreWindow()) loggedIn = null;
            final i = _tabIndexForPath(uri.path);
            if ((loggedIn != null && loggedIn != _loggedIn) ||
                (i != -1 && i != _tabIndex)) {
              setState(() {
                if (loggedIn != null) _loggedIn = loggedIn;
                if (i != -1) _tabIndex = i;
              });
            }
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame ?? true) {
              if (mounted) {
                setState(() {
                  _hasError = true;
                  _splashVisible = false;
                });
              }
            }
          },
          // Open map / phone / WhatsApp / social / document links outside
          // the WebView.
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
        'VivaahAuth',
        onMessageReceived: (m) => _onAuthMessage(m.message),
      )
      ..addJavaScriptChannel(
        'VivaahDownload',
        onMessageReceived: (m) => _onDownloadMessage(m.message),
      )
      ..loadRequest(Uri.parse(kSiteUrl));

    // Enable <input type="file"> (image upload) inside the WebView.
    final platform = _controller.platform;
    if (platform is AndroidWebViewController) {
      platform.setOnShowFileSelector(_onShowFileSelector);
    }

    // Splash: show at least 1.2s, hide once the first page has loaded.
    Future.delayed(const Duration(milliseconds: 1200), () {
      _minSplashDone = true;
      _maybeHideSplash();
    });
    // Safety: never keep the splash longer than 8 seconds.
    Future.delayed(const Duration(seconds: 8), () {
      if (mounted && _splashVisible) setState(() => _splashVisible = false);
    });
  }

  void _maybeHideSplash() {
    if (_firstLoaded && _minSplashDone && mounted && _splashVisible) {
      setState(() => _splashVisible = false);
    }
  }

  bool _inAuthIgnoreWindow() =>
      _ignoreAuthUntil != null && DateTime.now().isBefore(_ignoreAuthUntil!);

  /// true  = member page (logged in)
  /// false = logout page
  /// null  = any other page (keep the current state, so a logged-in user
  ///         never gets the pre-login bar back on Stories, Home, etc.)
  bool? _loggedInForPath(String rawPath) {
    final path = rawPath.toLowerCase();
    if (path.contains('logout')) return false;
    for (final p in kMemberPaths) {
      if (path.startsWith(p)) return true;
    }
    return null;
  }

  /// Messages from the page: 'in' = member menu detected, 'out' = Log Out tapped.
  void _onAuthMessage(String msg) {
    if (!mounted) return;
    if (msg == 'out') {
      _ignoreAuthUntil = DateTime.now().add(const Duration(seconds: 6));
      if (_loggedIn) setState(() => _loggedIn = false);
    } else if (msg == 'in') {
      if (_inAuthIgnoreWindow()) return;
      if (!_loggedIn) setState(() => _loggedIn = true);
    }
  }

  int _tabIndexForPath(String path) {
    if (path.isEmpty || path == '/') return 0;
    for (var i = 1; i < kTabs.length; i++) {
      if (path.startsWith(kTabs[i].path)) return i;
    }
    return -1;
  }

  void _onTabTap(int i) {
    // The last item is the Login (user icon) button.
    if (i >= kTabs.length) {
      _openLogin();
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _tabIndex = i;
      _hasError = false;
    });
    _controller.loadRequest(Uri.parse(kTabs[i].url));
  }

  Future<void> _openLogin() async {
    HapticFeedback.selectionClick();
    try {
      final res = await _controller.runJavaScriptReturningResult(kOpenLoginJs);
      if (res.toString().toLowerCase() == 'true') return;
    } catch (e) {
      debugPrint('Login open failed: $e');
    }
    // Login option not on this page -> go to the home page and try again.
    _pendingLogin = true;
    await _controller.loadRequest(Uri.parse(kSiteUrl));
  }

  Future<void> _retry() async {
    setState(() => _hasError = false);
    final url = await _controller.currentUrl();
    if (url == null || url.startsWith('data:') || url.startsWith('about:')) {
      await _controller.loadRequest(Uri.parse(kSiteUrl));
    } else {
      await _controller.reload();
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

      // Direct links to documents (PDF etc.) -> browser downloads them
      const docExt = [
        '.pdf', '.doc', '.docx', '.xls', '.xlsx', '.ppt', '.pptx', '.zip',
      ];
      if (docExt.any(path.endsWith)) return true;

      // Social media -> their own apps
      const socialHosts = [
        'facebook.com', 'instagram.com', 'youtube.com', 'youtu.be',
        'twitter.com', 'x.com', 'whatsapp.com', 't.me',
      ];
      for (final h in socialHosts) {
        if (host == h || host.endsWith('.$h')) return true;
      }

      // Maps and WhatsApp links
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

  // Android back button -> go back in the website, only exit when there is
  // no more history (press twice to exit).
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
    final keyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    final showBar =
        !_loggedIn && !keyboardOpen && !_splashVisible && !_hasError;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: kBrand,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: Colors.white,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          _handleBack();
        },
        child: Scaffold(
          backgroundColor: kBrand,
          body: SafeArea(
            bottom: !showBar,
            child: Stack(
              children: [
                Column(
                  children: [
                    SizedBox(
                      height: 3,
                      child: _progress < 100
                          ? LinearProgressIndicator(
                              value: _progress / 100,
                              minHeight: 3,
                              color: Colors.white,
                              backgroundColor: kBrand,
                            )
                          : null,
                    ),
                    Expanded(
                      child: Container(
                        color: Colors.white,
                        child: WebViewWidget(controller: _controller),
                      ),
                    ),
                  ],
                ),
                if (_hasError)
                  Positioned.fill(child: _OfflineView(onRetry: _retry)),
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !_splashVisible,
                    child: AnimatedOpacity(
                      opacity: _splashVisible ? 1 : 0,
                      duration: const Duration(milliseconds: 300),
                      child: const _SplashView(),
                    ),
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: !showBar
              ? null
              : NavigationBar(
                  selectedIndex: _tabIndex,
                  onDestinationSelected: _onTabTap,
                  backgroundColor: Colors.white,
                  indicatorColor: const Color(0x1F950045),
                  height: 64,
                  labelBehavior:
                      NavigationDestinationLabelBehavior.alwaysShow,
                  destinations: [
                    for (final t in kTabs)
                      NavigationDestination(
                        icon: Icon(t.icon),
                        selectedIcon: Icon(t.selectedIcon, color: kBrand),
                        label: t.label,
                      ),
                    const NavigationDestination(
                      icon: Icon(Icons.person_outline),
                      selectedIcon: Icon(Icons.person, color: kBrand),
                      label: 'Login',
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _SplashView extends StatelessWidget {
  const _SplashView();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('logo.png', width: 260),
            const SizedBox(height: 24),
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 3, color: kBrand),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfflineView extends StatelessWidget {
  const _OfflineView({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(32),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off_rounded, size: 72, color: kBrand),
            const SizedBox(height: 16),
            const Text(
              'No internet connection',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            const Text(
              'Please check your connection and try again.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onRetry,
              style: FilledButton.styleFrom(backgroundColor: kBrand),
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}
