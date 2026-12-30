import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../bloc/workbench_bloc.dart';

class InspectorPreviewTab extends StatefulWidget {
  const InspectorPreviewTab({super.key});

  @override
  State<InspectorPreviewTab> createState() => _InspectorPreviewTabState();
}

class _InspectorPreviewTabState extends State<InspectorPreviewTab> {
  final TextEditingController _urlCtrl = TextEditingController();
  WebViewController? _webViewCtrl;
  String? _currentUrl;
  String? _loadError;
  bool _loading = false;
  bool _platformSupported = false;

  static final RegExp _localUrlRe = RegExp(
    r'https?://(?:localhost|127\.0\.0\.1|0\.0\.0\.0)(?::\d{2,5})(?:/[^\s"' r"'" r'<>)]*)?',
  );

  @override
  void initState() {
    super.initState();
    _platformSupported = WebViewPlatform.instance != null;
    if (_platformSupported) {
      _webViewCtrl = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageStarted: (url) {
              if (!mounted) return;
              setState(() {
                _loading = true;
                _loadError = null;
                _currentUrl = url;
                _urlCtrl.text = url;
              });
            },
            onPageFinished: (url) {
              if (!mounted) return;
              setState(() {
                _loading = false;
                _currentUrl = url;
              });
            },
            onWebResourceError: (err) {
              if (!mounted) return;
              setState(() {
                _loading = false;
                _loadError = err.description;
              });
            },
          ),
        );
    }
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  void _navigate(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      if (trimmed.contains('://')) {
        setState(() {
          _loadError = tr(
            context,
            en: 'Only http:// and https:// URLs are supported in Preview.',
            zh: '预览面板仅支持 http:// 与 https:// 地址。',
          );
        });
        return;
      }
      trimmed = trimmed.startsWith('localhost') || trimmed.startsWith('127.0.0.1')
          ? 'http://$trimmed'
          : 'https://$trimmed';
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    setState(() {
      _loadError = null;
      _currentUrl = uri.toString();
      _urlCtrl.text = uri.toString();
    });
    _webViewCtrl?.loadRequest(uri);
  }

  List<String> _detectLocalUrls(BuildContext context) {
    final output = context.select<WorkbenchBloc, String>(
      (b) => b.state.activeJobOutput?.content ?? '',
    );
    final cards = context.select<WorkbenchBloc, List<String>>(
      (b) => b.state.cards.reversed
          .take(8)
          .map((c) => c.body)
          .toList(growable: false),
    );
    final found = <String>{};
    for (final m in _localUrlRe.allMatches(output)) {
      final url = m.group(0);
      if (url != null) found.add(url.replaceAll('0.0.0.0', 'localhost'));
      if (found.length >= 4) break;
    }
    if (found.length < 4) {
      for (final body in cards) {
        for (final m in _localUrlRe.allMatches(body)) {
          final url = m.group(0);
          if (url != null) found.add(url.replaceAll('0.0.0.0', 'localhost'));
          if (found.length >= 4) break;
        }
        if (found.length >= 4) break;
      }
    }
    return found.toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final detected = _detectLocalUrls(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
          child: Row(
            children: [
              IconButton(
                tooltip: tr(context, en: 'Back', zh: '后退'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedArrowLeft01,
                  size: 14,
                  color: palette.textSecondary,
                ),
                onPressed: _webViewCtrl == null ? null : () => _webViewCtrl!.goBack(),
              ),
              IconButton(
                tooltip: tr(context, en: 'Forward', zh: '前进'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedArrowRight01,
                  size: 14,
                  color: palette.textSecondary,
                ),
                onPressed: _webViewCtrl == null ? null : () => _webViewCtrl!.goForward(),
              ),
              IconButton(
                tooltip: tr(context, en: 'Reload', zh: '刷新'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: _loading
                    ? SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.6, color: palette.accent),
                      )
                    : HugeIcon(
                        icon: HugeIcons.strokeRoundedRefresh,
                        size: 13.5,
                        color: palette.textSecondary,
                      ),
                onPressed: _webViewCtrl == null ? null : () => _webViewCtrl!.reload(),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: TextField(
                  controller: _urlCtrl,
                  onSubmitted: _navigate,
                  style: RuyiTextStyles.mono,
                  decoration: InputDecoration(
                    hintText: tr(context, en: 'http://localhost:3000', zh: 'http://localhost:3000'),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: tr(context, en: 'Open in external browser', zh: '在外部浏览器打开'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedLinkSquare02,
                  size: 13.5,
                  color: palette.textMuted,
                ),
                onPressed: (_currentUrl == null || _currentUrl!.isEmpty)
                    ? null
                    : () => MacosBridge.openUrl(_currentUrl!),
              ),
            ],
          ),
        ),
        if (detected.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final url in detected)
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      url,
                      style: RuyiTextStyles.mono,
                    ),
                    onPressed: () => _navigate(url),
                  ),
              ],
            ),
          ),
        if (_loadError != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: palette.warningBg,
            child: Text(
              _loadError!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: RuyiTextStyles.caption.copyWith(color: palette.error),
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: !_platformSupported
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      tr(
                        context,
                        en: 'Embedded WebView is available in the macOS desktop app.',
                        zh: '内嵌 WebView 预览在 macOS 桌面端可用。',
                      ),
                      textAlign: TextAlign.center,
                      style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                    ),
                  ),
                )
              : (_currentUrl == null || _currentUrl!.isEmpty)
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            HugeIcon(
                              icon: HugeIcons.strokeRoundedGlobe02,
                              size: 28,
                              color: palette.textMuted,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              tr(
                                context,
                                en: 'Preview a live app or URL',
                                zh: '实时预览本地服务或网页',
                              ),
                              style: RuyiTextStyles.section.copyWith(
                                color: palette.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              tr(
                                context,
                                en: 'Enter a URL above or start a dev server in the Terminal tab.',
                                zh: '在上方输入地址，或在「终端」中启动开发服务。',
                              ),
                              textAlign: TextAlign.center,
                              style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 6,
                              children: [
                                for (final preset in ['http://localhost:3000', 'http://localhost:5173', 'http://localhost:8080'])
                                  OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(0, 28),
                                      padding: const EdgeInsets.symmetric(horizontal: 10),
                                      side: BorderSide(color: palette.borderHairline),
                                      textStyle: RuyiTextStyles.mono,
                                    ),
                                    onPressed: () => _navigate(preset),
                                    child: Text(preset.replaceFirst('http://', '')),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    )
                  : WebViewWidget(controller: _webViewCtrl!),
        ),
      ],
    );
  }
}
