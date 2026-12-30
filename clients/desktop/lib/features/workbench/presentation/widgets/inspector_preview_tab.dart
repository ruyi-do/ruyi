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
    final hasUrl = _currentUrl != null && _currentUrl!.isNotEmpty;

    return Column(
      children: [
        Container(
          color: palette.bgSidebar.withValues(alpha: 0.65),
          padding: const EdgeInsets.fromLTRB(RuyiSpace.sm, RuyiSpace.sm, RuyiSpace.sm, RuyiSpace.sm),
          child: Row(
            children: [
              _NavIconButton(
                tooltip: tr(context, en: 'Back', zh: '后退'),
                icon: HugeIcons.strokeRoundedArrowLeft01,
                onPressed: _webViewCtrl == null ? null : () => _webViewCtrl!.goBack(),
              ),
              _NavIconButton(
                tooltip: tr(context, en: 'Forward', zh: '前进'),
                icon: HugeIcons.strokeRoundedArrowRight01,
                onPressed: _webViewCtrl == null ? null : () => _webViewCtrl!.goForward(),
              ),
              _NavIconButton(
                tooltip: tr(context, en: 'Reload', zh: '刷新'),
                icon: HugeIcons.strokeRoundedRefresh,
                loading: _loading,
                onPressed: _webViewCtrl == null ? null : () => _webViewCtrl!.reload(),
              ),
              const SizedBox(width: RuyiSpace.xs),
              Expanded(
                child: SizedBox(
                  height: 28,
                  child: TextField(
                    controller: _urlCtrl,
                    onSubmitted: _navigate,
                    style: RuyiTextStyles.mono.copyWith(color: palette.textPrimary),
                    decoration: InputDecoration(
                      hintText: tr(context, en: 'http://localhost:3000', zh: 'http://localhost:3000'),
                      hintStyle: RuyiTextStyles.mono.copyWith(color: palette.textMuted),
                      isDense: true,
                      filled: true,
                      fillColor: palette.bgCanvas,
                      prefixIcon: Padding(
                        padding: const EdgeInsets.only(left: 8, right: 4),
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedGlobe02,
                          size: 13,
                          color: hasUrl ? palette.accent : palette.textMuted,
                        ),
                      ),
                      prefixIconConstraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: RuyiRadius.radiusMd,
                        borderSide: BorderSide(
                          color: palette.borderHairline.withValues(alpha: 0.9),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: RuyiRadius.radiusMd,
                        borderSide: BorderSide(color: palette.accent, width: 1.25),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: RuyiSpace.xs),
              _NavIconButton(
                tooltip: tr(context, en: 'Open in external browser', zh: '在外部浏览器打开'),
                icon: HugeIcons.strokeRoundedLinkSquare02,
                onPressed: !hasUrl ? null : () => MacosBridge.openUrl(_currentUrl!),
              ),
            ],
          ),
        ),
        if (detected.isNotEmpty)
          Container(
            width: double.infinity,
            color: palette.bgSidebar.withValues(alpha: 0.35),
            padding: const EdgeInsets.fromLTRB(RuyiSpace.md, 0, RuyiSpace.md, RuyiSpace.sm),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final url in detected)
                  _UrlPill(
                    label: url.replaceFirst(RegExp(r'^https?://'), ''),
                    liveDot: true,
                    onTap: () => _navigate(url),
                  ),
              ],
            ),
          ),
        if (_loadError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(RuyiSpace.sm, RuyiSpace.sm, RuyiSpace.sm, 0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: RuyiSpace.sm, vertical: 6),
              decoration: BoxDecoration(
                color: palette.errorBg,
                borderRadius: RuyiRadius.radiusMd,
                border: Border.all(
                  color: palette.errorBorder.withValues(alpha: 0.65),
                ),
              ),
              child: Row(
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedAlert02,
                    size: 14,
                    color: palette.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _loadError!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: RuyiTextStyles.caption.copyWith(color: palette.error),
                    ),
                  ),
                  IconButton(
                    tooltip: tr(context, en: 'Dismiss', zh: '关闭'),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                    padding: EdgeInsets.zero,
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedCancel01,
                      size: 12,
                      color: palette.error,
                    ),
                    onPressed: () => setState(() => _loadError = null),
                  ),
                ],
              ),
            ),
          ),
        Divider(height: 1, color: palette.borderHairline.withValues(alpha: 0.7)),
        Expanded(
          child: !_platformSupported
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(RuyiSpace.xl),
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 260),
                      padding: const EdgeInsets.all(RuyiSpace.lg),
                      decoration: BoxDecoration(
                        color: palette.bgSubtle.withValues(alpha: 0.45),
                        borderRadius: RuyiRadius.radiusLg,
                        border: Border.all(
                          color: palette.borderHairline.withValues(alpha: 0.8),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedGlobe02,
                            size: 22,
                            color: palette.textMuted,
                          ),
                          const SizedBox(height: RuyiSpace.sm),
                          Text(
                            tr(
                              context,
                              en: 'Embedded WebView is available in the macOS desktop app.',
                              zh: '内嵌 WebView 预览在 macOS 桌面端可用。',
                            ),
                            textAlign: TextAlign.center,
                            style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : !hasUrl
                  ? Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(RuyiSpace.lg),
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 276),
                          padding: const EdgeInsets.all(RuyiSpace.lg),
                          decoration: BoxDecoration(
                            color: palette.bgSubtle.withValues(alpha: 0.45),
                            borderRadius: RuyiRadius.radiusLg,
                            border: Border.all(
                              color: palette.borderHairline.withValues(alpha: 0.85),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: palette.accentSoft,
                                  borderRadius: RuyiRadius.radiusMd,
                                  border: Border.all(
                                    color: palette.accent.withValues(alpha: 0.18),
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: HugeIcon(
                                  icon: HugeIcons.strokeRoundedGlobe02,
                                  size: 20,
                                  color: palette.accent,
                                ),
                              ),
                              const SizedBox(height: RuyiSpace.md),
                              Text(
                                tr(
                                  context,
                                  en: 'Preview a live app or URL',
                                  zh: '实时预览本地服务或网页',
                                ),
                                textAlign: TextAlign.center,
                                style: RuyiTextStyles.title.copyWith(
                                  color: palette.textPrimary,
                                ),
                              ),
                              const SizedBox(height: RuyiSpace.xs),
                              Text(
                                tr(
                                  context,
                                  en: 'Enter a URL above or start a dev server in the Terminal tab.',
                                  zh: '在上方输入地址，或在「终端」中启动开发服务。',
                                ),
                                textAlign: TextAlign.center,
                                style: RuyiTextStyles.caption.copyWith(color: palette.textMuted),
                              ),
                              const SizedBox(height: RuyiSpace.md),
                              Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final preset in const [
                                    'http://localhost:3000',
                                    'http://localhost:5173',
                                    'http://localhost:8080',
                                  ])
                                    _UrlPill(
                                      label: preset.replaceFirst('http://', ''),
                                      onTap: () => _navigate(preset),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : WebViewWidget(controller: _webViewCtrl!),
        ),
      ],
    );
  }
}

class _NavIconButton extends StatelessWidget {
  const _NavIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.loading = false,
  });

  final String tooltip;
  final List<List<dynamic>> icon;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final disabled = onPressed == null;
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
      padding: EdgeInsets.zero,
      icon: loading
          ? SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.6, color: palette.accent),
            )
          : HugeIcon(
              icon: icon,
              size: 13.5,
              color: disabled
                  ? palette.textMuted.withValues(alpha: 0.45)
                  : palette.textSecondary,
            ),
      onPressed: onPressed,
    );
  }
}

class _UrlPill extends StatefulWidget {
  const _UrlPill({
    required this.label,
    required this.onTap,
    this.liveDot = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool liveDot;

  @override
  State<_UrlPill> createState() => _UrlPillState();
}

class _UrlPillState extends State<_UrlPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: RuyiMotion.effective(context, RuyiMotion.instant),
          curve: RuyiMotion.curve,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: _hovered ? palette.bgHover : palette.bgCanvas,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: _hovered
                  ? palette.borderStrong
                  : palette.borderHairline.withValues(alpha: 0.9),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.liveDot) ...[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.success,
                  ),
                ),
                const SizedBox(width: 5),
              ],
              Text(
                widget.label,
                style: RuyiTextStyles.mono.copyWith(
                  color: _hovered ? palette.textPrimary : palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
