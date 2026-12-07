import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

const String kSiteUrl = 'https://vivaahmarriage.com/';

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
        ),
      )
      ..loadRequest(Uri.parse(kSiteUrl));

    // FIX 1: enable <input type="file"> (image upload) inside the WebView.
    // Without this handler Android WebView silently ignores the click.
    final platform = _controller.platform;
    if (platform is AndroidWebViewController) {
      platform.setOnShowFileSelector(_onShowFileSelector);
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
