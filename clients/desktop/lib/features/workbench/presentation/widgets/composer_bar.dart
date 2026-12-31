import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../app/di/injection.dart';
import '../../../../core/platform/macos_bridge.dart';
import '../../../../core/theme/ruyi_theme.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/ui_feedback.dart';
import '../../../host_connection/presentation/bloc/host_bloc.dart';
import '../../../host_connection/presentation/bloc/host_event.dart';
import '../../domain/entities/workbench_entities.dart';
import '../../domain/repositories/workbench_repository.dart';
import '../bloc/workbench_bloc.dart';
import '../bloc/workbench_event.dart';
import '../bloc/workbench_state.dart';
import 'icon_rail.dart';

class ComposerBar extends StatefulWidget {
  const ComposerBar({
    super.key,
    required this.promptController,
    required this.delivery,
    required this.onDeliveryChanged,
    required this.onSubmit,
    this.onSubmitWithAttachments,
    this.focusNode,
    this.floatingLeftRailInset = 0,
  });

  final TextEditingController promptController;
  final String delivery;
  final ValueChanged<String> onDeliveryChanged;
  final VoidCallback onSubmit;

  /// Called instead of [onSubmit] when the composer holds multimodal
  /// attachments so the caller can submit a real attachment payload.
  final ValueChanged<List<WorkbenchAttachment>>? onSubmitWithAttachments;
  final FocusNode? focusNode;
  final double floatingLeftRailInset;

  static String formatCompactTokens(int tokens) {
    if (tokens >= 1000000) {
      return '${(tokens / 1000000).toStringAsFixed(1)}M';
    }
    if (tokens >= 1000) {
      return '${(tokens / 1000).toStringAsFixed(1)}K';
    }
    return '$tokens';
  }

  @override
  State<ComposerBar> createState() => _ComposerBarState();
}

class _PendingAttachment {
  const _PendingAttachment({
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    this.dataBase64,
    this.path,
  });

  final String name;
  final String mimeType;
  final int sizeBytes;
  final String? dataBase64;
  final String? path;

  WorkbenchAttachment toWorkbenchAttachment() => WorkbenchAttachment(
        name: name,
        mimeType: mimeType,
        sizeBytes: sizeBytes,
        dataBase64: dataBase64,
        path: path,
      );
}

class _ComposerBarState extends State<ComposerBar> {
  final FocusNode _internalFocus = FocusNode();
  FocusNode get _focusNode => widget.focusNode ?? _internalFocus;
  TextEditingController get _ctrl => widget.promptController;

  bool _programmaticText = false;
  String? _lastSessionId;
  final List<_PendingAttachment> _attachments = <_PendingAttachment>[];
  List<WorkspaceFileEntity> _fileSuggestions = const <WorkspaceFileEntity>[];
  Timer? _fileSearchTimer;
  bool _fileSearchLoading = false;
  int _suggestionIndex = 0;
  String? _fileQuery;
  bool _slashDismissed = false;
  int _historyIdx = -1;
  int _restoredNonce = 0;
  int _lastDraftAppendNonce = 0;
  bool _requestedSkills = false;

  bool _hasFocus = false;

  void _onFocusChanged() {
    final focused = _focusNode.hasFocus;
    if (focused != _hasFocus && mounted) {
      setState(() => _hasFocus = focused);
    }
  }

  StreamSubscription<Map<String, dynamic>>? _nativeSub;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onTextChanged);
    _focusNode.addListener(_onFocusChanged);
    _hasFocus = _focusNode.hasFocus;
    _nativeSub = MacosBridge.nativeEvents.listen((ev) {
      if (ev['method'] == 'fileDropped') {
        _handleFileDrop(ev);
      }
    });
  }

  @override
  void dispose() {
    _nativeSub?.cancel();
    _ctrl.removeListener(_onTextChanged);
    _focusNode.removeListener(_onFocusChanged);
    _fileSearchTimer?.cancel();
    _internalFocus.dispose();
    super.dispose();
  }

  void _setText(String value, {int? caret}) {
    _programmaticText = true;
    _ctrl.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: caret ?? value.length),
    );
    _programmaticText = false;
  }

  void _onTextChanged() {
    if (_programmaticText) return;
    _slashDismissed = false;
    final text = _ctrl.text;
    final wb = context.read<WorkbenchBloc>();
    final sid = wb.state.activeSessionId;
    if (sid != null) {
      wb.add(WorkbenchDraftChanged(sid, text));
    }
    _updateSuggestions(text);
    if (mounted) setState(() {});
  }

  void _updateSuggestions(String text) {
    final atMatch = RegExp(r'(?:^|\s)@([^\s@]*)$').firstMatch(text);
    if (atMatch != null) {
      final query = atMatch.group(1) ?? '';
      if (query != _fileQuery) {
        _fileQuery = query;
        _searchFiles(query);
      }
      _suggestionIndex = 0;
      return;
    }
    if (_fileQuery != null) {
      _fileQuery = null;
      _fileSuggestions = const <WorkspaceFileEntity>[];
      _fileSearchTimer?.cancel();
      _fileSearchLoading = false;
    }
    _suggestionIndex = 0;
  }

  void _searchFiles(String query) {
    _fileSearchTimer?.cancel();
    if (!sl.isRegistered<WorkbenchRepository>()) return;
    setState(() => _fileSearchLoading = true);
    _fileSearchTimer = Timer(const Duration(milliseconds: 120), () async {
      try {
        final root = context
            .read<WorkbenchBloc>()
            .state
            .activeWorkspaceRoot(context.read<HostBloc>().state.workspaceRoot);
        final files = await sl<WorkbenchRepository>().listWorkspaceFiles(
          root: root.isEmpty ? null : root,
          query: query,
          limit: 12,
        );
        if (!mounted || _fileQuery != query) return;
        setState(() {
          _fileSuggestions = files;
          _fileSearchLoading = false;
          _suggestionIndex = 0;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _fileSuggestions = const <WorkspaceFileEntity>[];
          _fileSearchLoading = false;
        });
      }
    });
  }

  bool get _slashSuggestionActive {
    if (_slashDismissed) return false;
    final t = _ctrl.text;
    if (!t.startsWith('/') || t.contains('\n') || t.contains(' ')) return false;
    return t.length <= 32;
  }

  void _ensureSkillsLoaded(bool loaded) {
    if (loaded || _requestedSkills) return;
    _requestedSkills = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<WorkbenchBloc>().add(const WorkbenchSkillsRequested());
    });
  }

  bool get _fileSuggestionActive => _fileQuery != null;

  List<_SuggestionItem> _slashItems(WorkbenchState state) {
    final trCtx = context;
    final raw = _ctrl.text;
    final q = raw.substring(1).toLowerCase();
    final items = <_SuggestionItem>[
      _SuggestionItem(
        insert: '/plan',
        label: '/plan',
        description: tr(trCtx, en: 'Switch preset to plan mode', zh: '切换到计划模式'),
        icon: RuyiIcons.checklist,
        submitNow: true,
      ),
      _SuggestionItem(
        insert: '/build',
        label: '/build',
        description: tr(trCtx, en: 'Switch preset to build mode', zh: '切换到构建模式'),
        icon: RuyiIcons.tool,
        submitNow: true,
      ),
      _SuggestionItem(
        insert: '/compact',
        label: '/compact',
        description: tr(trCtx, en: 'Compact conversation context', zh: '压缩会话上下文'),
        icon: RuyiIcons.collapseAlt,
        submitNow: true,
      ),
      _SuggestionItem(
        insert: '/dry-run',
        label: '/dry-run',
        description: tr(trCtx, en: 'Create a dry-run session', zh: '创建预演会话'),
        icon: RuyiIcons.test,
        submitNow: true,
      ),
      _SuggestionItem(
        insert: '/replay',
        label: '/replay',
        description: tr(trCtx, en: 'Create a replay session', zh: '创建回放会话'),
        icon: RuyiIcons.retry,
        submitNow: true,
      ),
      _SuggestionItem(
        insert: '/new',
        label: '/new',
        description: tr(trCtx, en: 'Create a new session', zh: '新建会话'),
        icon: RuyiIcons.add,
        submitNow: true,
      ),
      for (final sk in state.skills)
        if (sk.enabled)
          _SuggestionItem(
            insert: '/${sk.name} ',
            label: '/${sk.name}',
            description: sk.description.isNotEmpty
                ? sk.description
                : tr(trCtx, en: 'Skill', zh: '技能'),
            icon: RuyiIcons.sparkles,
            submitNow: false,
          ),
    ];
    if (q.isEmpty) return items;
    return items
        .where((it) =>
            it.label.toLowerCase().contains(q) ||
            it.description.toLowerCase().contains(q))
        .toList(growable: false);
  }

  void _applySuggestion(_SuggestionItem item, {bool submit = true}) {
    if (item.submitNow && submit) {
      _setText(item.insert);
      widget.onSubmit();
    } else {
      _setText(item.insert);
      _focusNode.requestFocus();
    }
    if (mounted) setState(() {});
  }

  void _applyFileSuggestion(WorkspaceFileEntity file) {
    final text = _ctrl.text;
    final match = RegExp(r'(?:^|\s)@([^\s@]*)$').firstMatch(text);
    if (match == null) return;
    final start = match.start + (text.substring(match.start).startsWith('@') ? 0 : 1);
    final replaced = '${text.substring(0, start)}@${file.path} ';
    _setText(replaced);
    _fileQuery = null;
    _fileSuggestions = const <WorkspaceFileEntity>[];
    if (mounted) setState(() {});
    _focusNode.requestFocus();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // Let the active IME own Enter/Esc/arrows while composing (e.g. pinyin
    // candidate selection); otherwise Enter would send a half-typed prompt.
    final composing = _ctrl.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final meta = HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed;

    // Cmd/Ctrl+V on an image clipboard attaches it as a multimodal attachment.
    // When the clipboard holds no image, fall back to pasting clipboard text
    // (the TextField's default Cmd/Ctrl+V is suppressed because this handler
    // already consumed the key).
    if (meta && !shift && key == LogicalKeyboardKey.keyV) {
      _handlePaste();
      return KeyEventResult.handled;
    }

    final wb = context.read<WorkbenchBloc>();
    final state = wb.state;
    final slashItems = _slashSuggestionActive ? _slashItems(state) : const <_SuggestionItem>[];
    final showingSuggestions = slashItems.isNotEmpty || _fileSuggestionActive;

    if (showingSuggestions) {
      final count = slashItems.isNotEmpty ? slashItems.length : _fileSuggestions.length;
      if (key == LogicalKeyboardKey.arrowDown && count > 0) {
        setState(() => _suggestionIndex = (_suggestionIndex + 1) % count);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp && count > 0) {
        setState(() => _suggestionIndex = (_suggestionIndex - 1 + count) % count);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape) {
        _fileSearchTimer?.cancel();
        setState(() {
          _slashDismissed = true;
          _fileQuery = null;
          _fileSuggestions = const <WorkspaceFileEntity>[];
          _fileSearchLoading = false;
        });
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.tab && !shift && !meta && count > 0) {
        if (slashItems.isNotEmpty) {
          _applySuggestion(
            slashItems[_suggestionIndex.clamp(0, slashItems.length - 1)],
            submit: false,
          );
        } else {
          _applyFileSuggestion(
            _fileSuggestions[_suggestionIndex.clamp(0, _fileSuggestions.length - 1)],
          );
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.enter && !shift && !meta && count > 0) {
        if (slashItems.isNotEmpty) {
          _applySuggestion(slashItems[_suggestionIndex.clamp(0, slashItems.length - 1)]);
        } else {
          _applyFileSuggestion(
            _fileSuggestions[_suggestionIndex.clamp(0, _fileSuggestions.length - 1)],
          );
        }
        return KeyEventResult.handled;
      }
    }

    if (key == LogicalKeyboardKey.enter && !shift && !meta) {
      _submitWithAttachments();
      return KeyEventResult.handled;
    }

    if ((key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) &&
        !shift &&
        !meta) {
      final sid = state.activeSessionId;
      final history = sid == null
          ? const <String>[]
          : (state.inputHistory[sid] ?? const <String>[]);
      if (history.isEmpty) return KeyEventResult.ignored;
      final sel = _ctrl.selection;
      final text = _ctrl.text;
      final collapsed = sel.isCollapsed;
      final atEdge = key == LogicalKeyboardKey.arrowUp
          ? sel.baseOffset <= 0
          : sel.baseOffset >= text.length;
      if (!collapsed || !atEdge) return KeyEventResult.ignored;
      if (key == LogicalKeyboardKey.arrowUp) {
        if (_historyIdx < 0) {
          _historyIdx = history.length - 1;
        } else {
          _historyIdx = (_historyIdx - 1).clamp(0, history.length - 1);
        }
        _setText(history[_historyIdx]);
      } else {
        if (_historyIdx < 0) return KeyEventResult.ignored;
        _historyIdx += 1;
        if (_historyIdx >= history.length) {
          _historyIdx = -1;
          _setText('');
        } else {
          _setText(history[_historyIdx]);
        }
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  static String _guessMime(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.json')) return 'application/json';
    if (lower.endsWith('.md') || lower.endsWith('.txt') || lower.endsWith('.log') ||
        lower.endsWith('.dart') || lower.endsWith('.go') || lower.endsWith('.ts') ||
        lower.endsWith('.py') || lower.endsWith('.yaml') || lower.endsWith('.yml')) {
      return 'text/plain';
    }
    return 'text/plain';
  }

  // Mirrors the host attachment policy (extensions.ValidateAttachment):
  // 10 MiB per attachment and text/* + a small allowlist of exact MIME types.
  static const int _maxAttachmentBytes = 10 * 1024 * 1024;
  static const Set<String> _exactAllowedMimes = <String>{
    'application/json',
    'application/pdf',
    'image/png',
    'image/jpeg',
    'image/webp',
  };

  static bool _isSupportedMime(String mime) {
    final normalized = mime.toLowerCase().split(';').first.trim();
    return normalized.startsWith('text/') || _exactAllowedMimes.contains(normalized);
  }

  void _showAttachmentRejected(String name, String reason) {
    if (!mounted) return;
    RuyiToast.show(
      context,
      tr(
        context,
        en: 'Attachment "$name" skipped: $reason',
        zh: '附件“$name”已跳过：$reason',
      ),
      kind: RuyiToastKind.error,
    );
  }

  /// Reads a local path into a pending attachment (base64 payload + preview).
  Future<_PendingAttachment?> _attachmentFromPath(String path) async {
    try {
      final file = File(path);
      final name = p.basename(path);
      final mime = _guessMime(name);
      if (!_isSupportedMime(mime)) {
        _showAttachmentRejected(
          name,
          mounted
              ? tr(context, en: 'unsupported type $mime', zh: '不支持的文件类型 $mime')
              : 'unsupported type $mime',
        );
        return null;
      }
      final length = await file.length();
      if (length > _maxAttachmentBytes) {
        _showAttachmentRejected(
          name,
          mounted
              ? tr(context, en: 'exceeds 10 MB limit', zh: '超过 10 MB 上限')
              : 'exceeds 10 MB limit',
        );
        return null;
      }
      final bytes = await file.readAsBytes();
      return _PendingAttachment(
        name: name,
        mimeType: mime,
        sizeBytes: bytes.length,
        dataBase64: base64Encode(bytes),
        path: path,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _addAttachmentPaths(List<String> paths) async {
    final added = <_PendingAttachment>[];
    for (final path in paths) {
      if (path.isEmpty) continue;
      if (_attachments.any((a) => a.path == path)) continue;
      final att = await _attachmentFromPath(path);
      if (att != null) added.add(att);
    }
    if (added.isEmpty || !mounted) return;
    setState(() => _attachments.addAll(added));
  }

  Future<void> _pickAttachments() async {
    try {
      final files = await openFiles();
      if (files.isEmpty || !mounted) return;
      await _addAttachmentPaths(
        files.map((f) => f.path).where((p) => p.isNotEmpty).toList(),
      );
    } catch (_) {
      if (!mounted) return;
      RuyiToast.show(
        context,
        tr(context, en: 'Unable to open file picker', zh: '无法打开文件选择器'),
        kind: RuyiToastKind.error,
      );
    }
  }

  /// Handles Cmd/Ctrl+V: attaches a clipboard image when present, otherwise
  /// inserts clipboard text at the current selection.
  Future<void> _handlePaste() async {
    final attached = await _pasteClipboardImage();
    if (attached) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text;
      if (text == null || text.isEmpty) return;
      final current = _ctrl.text;
      final sel = _ctrl.selection;
      final start = sel.isValid ? sel.start : current.length;
      final end = sel.isValid ? sel.end : current.length;
      final next = current.replaceRange(start, end, text);
      _setText(next, caret: start + text.length);
    } catch (_) {
      // Clipboard access can fail in headless/test contexts; ignore.
    }
  }

  /// Paste an image from the system clipboard as an attachment. Returns true
  /// when an image was attached (so the caller does not fall back to text).
  Future<bool> _pasteClipboardImage() async {
    final img = await MacosBridge.readClipboardImage();
    if (img == null) return false;
    final data = img['dataBase64'] ?? '';
    if (data.isEmpty) return false;
    final mime = img['mimeType'] ?? 'image/png';
    final name = img['name'] ?? 'clipboard.png';
    if (!_isSupportedMime(mime)) {
      _showAttachmentRejected(
        name,
        mounted
            ? tr(context, en: 'unsupported type $mime', zh: '不支持的文件类型 $mime')
            : 'unsupported type $mime',
      );
      return false;
    }
    late final int size;
    try {
      size = base64Decode(data).length;
    } catch (_) {
      return false;
    }
    if (size > _maxAttachmentBytes) {
      _showAttachmentRejected(
        name,
        mounted
            ? tr(context, en: 'exceeds 10 MB limit', zh: '超过 10 MB 上限')
            : 'exceeds 10 MB limit',
      );
      return false;
    }
    if (!mounted) return true;
    setState(() => _attachments.add(_PendingAttachment(
          name: name,
          mimeType: mime,
          sizeBytes: size,
          dataBase64: data,
        )));
    return true;
  }

  Future<void> _handleFileDrop(Map<String, dynamic> event) async {
    final raw = event['paths'];
    if (raw is! List) return;
    await _addAttachmentPaths(raw.map((e) => '$e').where((e) => e.isNotEmpty).toList());
  }

  Widget _attachmentThumb(_PendingAttachment att, RuyiPalette palette) {
    final isImage = att.mimeType.startsWith('image/') && att.dataBase64 != null;
    if (isImage) {
      try {
        final bytes = base64Decode(att.dataBase64!);
        return ClipRRect(
          borderRadius: BorderRadius.circular(RuyiRadius.xs),
          child: Image.memory(bytes, width: 18, height: 18, fit: BoxFit.cover),
        );
      } catch (_) {
        // Fall through to the generic attachment icon.
      }
    }
    return HugeIcon(
      icon: RuyiIcons.attachment,
      size: 13,
      color: palette.textSecondary,
    );
  }

  void _submitWithAttachments() {
    if (_attachments.isNotEmpty) {
      final pending = List<_PendingAttachment>.from(_attachments);
      final attachments = pending
          .map((a) => a.toWorkbenchAttachment())
          .toList(growable: false);
      final handler = widget.onSubmitWithAttachments;
      setState(() => _attachments.clear());
      _historyIdx = -1;
      if (handler != null) {
        handler(attachments);
        return;
      }
      // Fallback for hosts not wired for attachments: degrade to @path refs.
      final refs = pending.map((a) => a.path).whereType<String>().map((a) => '@$a').join('\n');
      final base = _ctrl.text.trimRight();
      if (refs.isNotEmpty) _setText(base.isEmpty ? refs : '$base\n\n$refs');
    }
    _historyIdx = -1;
    widget.onSubmit();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    return BlocConsumer<WorkbenchBloc, WorkbenchState>(
      buildWhen: (pState, nState) =>
          pState.connected != nState.connected ||
          pState.activeSessionId != nState.activeSessionId ||
          pState.session.turnRunning != nState.session.turnRunning ||
          pState.session.turn != nState.session.turn ||
          pState.session.step != nState.session.step ||
          pState.session.preset != nState.session.preset ||
          pState.session.approvalPolicy != nState.session.approvalPolicy ||
          pState.thinkingLevel != nState.thinkingLevel ||
          pState.models != nState.models ||
          pState.providers != nState.providers ||
          pState.session.activeModel != nState.session.activeModel ||
          pState.session.metrics != nState.session.metrics ||
          pState.skills != nState.skills ||
          pState.gitStatus != nState.gitStatus ||
          pState.failedPromptNonce != nState.failedPromptNonce ||
          pState.lastFailedPrompt != nState.lastFailedPrompt ||
          pState.kernelAvailable != nState.kernelAvailable,
      listenWhen: (pState, nState) =>
          pState.activeSessionId != nState.activeSessionId ||
          pState.failedPromptNonce != nState.failedPromptNonce ||
          pState.lastFailedPrompt != nState.lastFailedPrompt ||
          pState.draftAppendNonce != nState.draftAppendNonce,
      listener: (context, state) {
        final sid = state.activeSessionId;
        if (sid != _lastSessionId) {
          final old = _lastSessionId;
          if (old != null) {
            context.read<WorkbenchBloc>().add(WorkbenchDraftChanged(old, _ctrl.text));
          }
          _lastSessionId = sid;
          _lastDraftAppendNonce = state.draftAppendNonce;
          final draft = sid == null ? '' : (state.drafts[sid] ?? '');
          _setText(draft);
          _fileQuery = null;
          _fileSuggestions = const <WorkspaceFileEntity>[];
          _historyIdx = -1;
          if (mounted) setState(() {});
        }
        if (sid != null && state.draftAppendNonce != _lastDraftAppendNonce) {
          _lastDraftAppendNonce = state.draftAppendNonce;
          _setText(state.drafts[sid] ?? '');
          _focusNode.requestFocus();
        }
      },
      builder: (context, state) {
        final hostState = context.watch<HostBloc>().state;
        SessionEntity? activeSession;
        for (final s in state.sessions) {
          if (s.sessionId == state.activeSessionId) {
            activeSession = s;
            break;
          }
        }
        final workspaceRoot = activeSession != null && activeSession.workspaceRoots.isNotEmpty
            ? activeSession.workspaceRoots.first
            : hostState.workspaceRoot;
        final wsName = p.basename(workspaceRoot).isEmpty
            ? workspaceRoot
            : p.basename(workspaceRoot);

        // Restore failed prompt draft (must be synchronous with build listener).
        if (state.lastFailedPrompt != null && state.failedPromptNonce > 0) {
          final pending = state.lastFailedPrompt!;
          final nonce = state.failedPromptNonce;
          if (_restoredNonce != nonce) {
            _restoredNonce = nonce;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              _setText(pending);
              if (state.lastFailedAttachments.isNotEmpty) {
                setState(() {
                  _attachments
                    ..clear()
                    ..addAll(state.lastFailedAttachments.map((a) => _PendingAttachment(
                          name: a.name,
                          mimeType: a.mimeType,
                          sizeBytes: a.sizeBytes,
                          dataBase64: a.dataBase64,
                          path: a.path,
                        )));
                });
              }
              RuyiToast.show(
                context,
                tr(context, en: 'Send failed — draft restored', zh: '发送失败，已恢复输入草稿'),
                kind: RuyiToastKind.error,
              );
            });
          }
        }

        ModelEntity? currentModel;
        for (final m in state.models) {
          if (m.id == state.session.activeModel) {
            currentModel = m;
            break;
          }
        }
        final contextLimit = (currentModel != null && currentModel.contextLimit > 0)
            ? currentModel.contextLimit
            : 128000;
        final metrics = state.session.metrics;
        final contextTokens = (metrics?.contextTokens ?? 0) > 0
            ? metrics!.contextTokens
            : (metrics?.inputTokens ?? 0);
        final usageRatio = (contextTokens / contextLimit).clamp(0.0, 1.0);
        final usagePct = (usageRatio * 100).round();
        final turnsCount = (metrics?.turns ?? 0) > state.session.turn
            ? metrics!.turns
            : state.session.turn;
        final stepsCount = (metrics?.steps ?? 0) > state.session.step
            ? metrics!.steps
            : state.session.step;
        final tpsValue = metrics?.tps ?? 0.0;
        final tpsText = tpsValue > 0
            ? '${tpsValue >= 100 ? tpsValue.round() : tpsValue.toStringAsFixed(1)} tok/s'
            : '-- tok/s';
        final totalTokensText = '${ComposerBar.formatCompactTokens(metrics?.totalTokens ?? 0)} tok';
        final cacheHitPct = ((metrics?.cacheHitRate ?? 0.0) * 100).round();
        final cacheReported = metrics?.cacheReported ?? true;

        if (_slashSuggestionActive) _ensureSkillsLoaded(state.skillsLoaded);
        final slashItems = _slashSuggestionActive ? _slashItems(state) : const <_SuggestionItem>[];
        final canSend = state.activeSessionId != null &&
            state.connected &&
            state.kernelAvailable;
        final sendBlockedReason = !state.connected
            ? tr(context, en: 'Host is not connected', zh: '宿主未连接')
            : !state.kernelAvailable
                ? l10n.kernelMissingTitle
                : state.activeSessionId == null
                    ? l10n.selectOrCreateSession
                    : l10n.sendShortcut;

        return LayoutBuilder(
          builder: (context, composerConstraints) {
            const baseLeft = 20.0;
            const baseRight = 20.0;
            final leftPad = floatingLeftRailPadding(
              availableWidth: composerConstraints.maxWidth,
              baseLeft: baseLeft,
              baseRight: baseRight,
              floatingLeftRailInset: widget.floatingLeftRailInset,
            );
            return Container(
              key: const ValueKey('composer_inner_padding'),
              color: palette.bgCanvas,
              padding: EdgeInsets.fromLTRB(leftPad, 4, baseRight, 6),
              child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!state.kernelAvailable && state.connected)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: palette.warningBg,
                          borderRadius: BorderRadius.circular(RuyiRadius.md),
                          border: Border.all(color: palette.warningBorder),
                        ),
                        child: Row(
                          children: [
                            HugeIcon(icon: RuyiIcons.warning, size: 14, color: palette.warning),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${l10n.kernelMissingTitle} — ${l10n.kernelMissingBody}',
                                style: RuyiTextStyles.caption.copyWith( color: palette.textPrimary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (slashItems.isNotEmpty)
                    _SuggestionPanel(
                      items: slashItems
                          .map((it) => (icon: it.icon, label: it.label, description: it.description))
                          .toList(growable: false),
                      selectedIndex: _suggestionIndex,
                      onHover: (i) => setState(() => _suggestionIndex = i),
                      onTap: (i) => _applySuggestion(slashItems[i]),
                    ),
                  if (_fileSuggestionActive)
                    _SuggestionPanel(
                      items: _fileSuggestions
                          .map((f) => (
                                icon: RuyiIcons.file,
                                label: f.path,
                                description: f.name,
                              ))
                          .toList(growable: false),
                      selectedIndex: _suggestionIndex,
                      loading: _fileSearchLoading,
                      emptyLabel: tr(context, en: 'No matching workspace files', zh: '没有匹配的工作区文件'),
                      onHover: (i) => setState(() => _suggestionIndex = i),
                      onTap: (i) => _applyFileSuggestion(_fileSuggestions[i]),
                    ),
                  AnimatedContainer(
                    duration: RuyiMotion.effective(context, RuyiMotion.instant),
                    curve: RuyiMotion.curve,
                    decoration: BoxDecoration(
                      color: palette.bgCanvas,
                      borderRadius: BorderRadius.circular(RuyiRadius.xl),
                      border: Border.all(
                        color: _hasFocus
                            ? palette.accent.withValues(alpha: 0.6)
                            : palette.borderStrong.withValues(alpha: 0.7),
                        width: _hasFocus ? 1.2 : 1.0,
                      ),
                      boxShadow: _hasFocus
                          ? [
                              ...context.tokens.elevationMid,
                              BoxShadow(
                                color: palette.accent.withValues(alpha: 0.10),
                                blurRadius: 10,
                                spreadRadius: 1,
                              ),
                            ]
                          : context.tokens.elevationLow,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_attachments.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final att in _attachments)
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      backgroundColor: palette.bgSubtle,
                                      side: BorderSide(color: palette.borderHairline),
                                      avatar: _attachmentThumb(att, palette),
                                      label: Text(
                                        att.name,
                                        style: RuyiTextStyles.caption.copyWith(
                                          color: palette.textPrimary,
                                        ),
                                      ),
                                      onDeleted: () => setState(() => _attachments.remove(att)),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                          child: Focus(
                            onKeyEvent: _handleKey,
                            child: TextField(
                              controller: _ctrl,
                              focusNode: _focusNode,
                              minLines: 2,
                              maxLines: 6,
                              style: RuyiTextStyles.body.copyWith(
                                
                                height: 1.45,
                                color: palette.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: l10n.composerHint,
                                hintStyle: RuyiTextStyles.body.copyWith(
                                  
                                  color: palette.textMuted,
                                ),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                          child: Material(
                            color: Colors.transparent,
                            child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    Wrap(
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      spacing: 4,
                                      runSpacing: 4,
                                      children: [
                                        _ComposerPopoverMenu(
                                          tooltip: l10n.quickActions,
                                          enabled: state.connected && state.kernelAvailable,
                                          width: 224,
                                          alignRight: false,
                                          isIconTrigger: true,
                                          items: [
                                            _PopoverItem(
                                              value: 'real',
                                              icon: RuyiIcons.fast,
                                              label: l10n.newRealSession,
                                            ),
                                            _PopoverItem(
                                              value: 'dry-run',
                                              icon: RuyiIcons.test,
                                              label: l10n.newDryRunSession,
                                            ),
                                            _PopoverItem(
                                              value: 'replay',
                                              icon: RuyiIcons.retry,
                                              label: tr(
                                                context,
                                                en: 'New Replay Session',
                                                zh: '新建回放会话',
                                              ),
                                            ),
                                            const _PopoverDivider(),
                                            _PopoverItem(
                                              value: 'attach',
                                              icon: RuyiIcons.attachment,
                                              label: tr(
                                                context,
                                                en: 'Attach files…',
                                                zh: '添加附件…',
                                              ),
                                            ),
                                            _PopoverItem(
                                              value: 'open_ws',
                                              icon: RuyiIcons.folderAdd,
                                              label: l10n.openWorkspace,
                                            ),
                                          ],
                                          onSelected: (act) async {
                                            final wb = context.read<WorkbenchBloc>();
                                            if (act == 'attach') {
                                              await _pickAttachments();
                                            } else if (act == 'open_ws') {
                                              final picked = await MacosBridge.pickDirectory(
                                                initialPath: workspaceRoot,
                                              );
                                              if (picked != null &&
                                                  picked.isNotEmpty &&
                                                  context.mounted) {
                                                context
                                                    .read<HostBloc>()
                                                    .add(HostWorkspacePicked(picked));
                                              }
                                            } else {
                                              wb.add(
                                                WorkbenchCreateSessionRequested(
                                                  workspaceRoot: workspaceRoot,
                                                  mode: act,
                                                ),
                                              );
                                            }
                                          },
                                          triggerBuilder: (open) => SizedBox(
                                            width: 28,
                                            height: 28,
                                            child: Center(
                                              child: HugeIcon(
                                                icon: RuyiIcons.addCircle,
                                                size: 18,
                                                color: open
                                                    ? palette.textPrimary
                                                    : palette.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        _ComposerPopoverMenu(
                                          tooltip: l10n.presetAndPolicy,
                                          enabled: state.activeSessionId != null,
                                          width: 232,
                                          alignRight: false,
                                          items: [
                                            _PopoverHeader(
                                              tr(context, en: 'Mode', zh: '模式'),
                                            ),
                                            _PopoverItem(
                                              value: 'preset:build',
                                              icon: RuyiIcons.tool,
                                              label: tr(context, en: 'Build', zh: '构建'),
                                              subtitle: tr(
                                                context,
                                                en: 'Edit files and run tools',
                                                zh: '编辑文件并执行工具',
                                              ),
                                              selected: state.session.preset != 'plan',
                                            ),
                                            _PopoverItem(
                                              value: 'preset:plan',
                                              icon: RuyiIcons.checklist,
                                              label: tr(context, en: 'Plan', zh: '规划'),
                                              subtitle: tr(
                                                context,
                                                en: 'Read-only planning mode',
                                                zh: '只读分析与规划方案',
                                              ),
                                              selected: state.session.preset == 'plan',
                                            ),
                                            const _PopoverDivider(),
                                            _PopoverHeader(
                                              tr(context, en: 'Approval', zh: '审批策略'),
                                            ),
                                            _PopoverItem(
                                              value: 'approval:ask',
                                              icon: RuyiIcons.shield,
                                              label: tr(context, en: 'Ask', zh: '需确认'),
                                              subtitle: tr(
                                                context,
                                                en: 'Confirm before sensitive ops',
                                                zh: '敏感操作前先询问确认',
                                              ),
                                              selected: state.session.approvalPolicy != 'never',
                                            ),
                                            _PopoverItem(
                                              value: 'approval:never',
                                              icon: RuyiIcons.fast,
                                              label: tr(
                                                context,
                                                en: 'Never ask (deny)',
                                                zh: '自动拒绝',
                                              ),
                                              subtitle: tr(
                                                context,
                                                en: 'Approval-required actions are rejected without prompting',
                                                zh: '需审批的操作会直接拒绝，不弹窗',
                                              ),
                                              selected: state.session.approvalPolicy == 'never',
                                            ),
                                          ],
                                          onSelected: (val) {
                                            final wb = context.read<WorkbenchBloc>();
                                            if (val == 'preset:build') {
                                              wb.add(const WorkbenchPresetChanged('build'));
                                            } else if (val == 'preset:plan') {
                                              wb.add(const WorkbenchPresetChanged('plan'));
                                            } else if (val == 'approval:ask') {
                                              wb.add(
                                                const WorkbenchApprovalPolicyChanged('ask'),
                                              );
                                            } else if (val == 'approval:never') {
                                              wb.add(
                                                const WorkbenchApprovalPolicyChanged('never'),
                                              );
                                            }
                                          },
                                          triggerBuilder: (open) => ConstrainedBox(
                                            constraints: const BoxConstraints(maxWidth: 200),
                                            child: Padding(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 4,
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  HugeIcon(
                                                    icon: RuyiIcons.shield,
                                                    size: 13,
                                                    color: palette.textSecondary,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Flexible(
                                                    child: Text(
                                                      '${state.session.preset == 'plan' ? tr(context, en: 'Plan', zh: '规划') : tr(context, en: 'Build', zh: '构建')} · ${state.session.approvalPolicy == 'never' ? tr(context, en: 'Deny', zh: '自动拒绝') : tr(context, en: 'Ask', zh: '需确认')}',
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: RuyiTextStyles.label.copyWith(
                                                        
                                                        color: palette.textSecondary,
                                                        fontWeight: FontWeight.w500,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 2),
                                                  HugeIcon(
                                                    icon: open
                                                        ? RuyiIcons.chevronUp
                                                        : RuyiIcons.chevronDown,
                                                    size: 14,
                                                    color: palette.textMuted,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        _ComposerPopoverMenu(
                                          tooltip: l10n.promptDelivery,
                                          width: 224,
                                          alignRight: false,
                                          items: [
                                            _PopoverHeader(
                                              tr(context, en: 'Delivery', zh: '发送方式'),
                                            ),
                                            _PopoverItem(
                                              value: 'steer',
                                              icon: RuyiIcons.fast,
                                              label: tr(context, en: 'Steer', zh: '即时插入'),
                                              subtitle: tr(
                                                context,
                                                en: 'Interrupt and guide now',
                                                zh: '立即插入当前运行轮次',
                                              ),
                                              selected: widget.delivery == 'steer',
                                            ),
                                            _PopoverItem(
                                              value: 'queue',
                                              icon: RuyiIcons.timer,
                                              label: tr(context, en: 'Queue', zh: '排队'),
                                              subtitle: tr(
                                                context,
                                                en: 'Wait for current turn to finish',
                                                zh: '等当前轮次完成后发送',
                                              ),
                                              selected: widget.delivery == 'queue',
                                            ),
                                          ],
                                          onSelected: widget.onDeliveryChanged,
                                          triggerBuilder: (open) => Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 4,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                HugeIcon(
                                                  icon: widget.delivery == 'queue'
                                                      ? RuyiIcons.timer
                                                      : RuyiIcons.fast,
                                                  size: 13,
                                                  color: palette.textSecondary,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  widget.delivery == 'queue'
                                                      ? tr(context, en: 'Queue', zh: '排队')
                                                      : tr(context, en: 'Steer', zh: '即时插入'),
                                                  style: RuyiTextStyles.label.copyWith(
                                                    
                                                    color: palette.textSecondary,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                                const SizedBox(width: 2),
                                                HugeIcon(
                                                  icon: open
                                                      ? RuyiIcons.chevronUp
                                                      : RuyiIcons.chevronDown,
                                                  size: 14,
                                                  color: palette.textMuted,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (state.models.isNotEmpty)
                                          Flexible(
                                            child: _ModelPickerButton(
                                              models: state.models,
                                              providers: state.providers,
                                              activeModelId: state.session.activeModel.isNotEmpty
                                                  ? state.session.activeModel
                                                  : (state.models.where((e) => e.configured).firstOrNull?.id ??
                                                      state.models.first.id),
                                              tooltip: l10n.selectModel,
                                              onSelected: (val) => context
                                                  .read<WorkbenchBloc>()
                                                  .add(WorkbenchModelChanged(val)),
                                            ),
                                          )
                                        else if (state.session.activeModel.isNotEmpty)
                                          Flexible(
                                            child: ConstrainedBox(
                                              constraints: const BoxConstraints(maxWidth: 160),
                                              child: Padding(
                                                padding: const EdgeInsets.only(right: 4),
                                                child: Text(
                                                  state.session.activeModel,
                                                  overflow: TextOverflow.ellipsis,
                                                  maxLines: 1,
                                                  style: RuyiTextStyles.caption.copyWith(
                                                    
                                                    color: palette.textMuted,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        _ComposerPopoverMenu(
                                          tooltip: tr(
                                            context,
                                            en: 'Reasoning effort',
                                            zh: '推理强度',
                                          ),
                                          enabled: state.activeSessionId != null,
                                          width: 196,
                                          alignRight: true,
                                          items: [
                                            _PopoverHeader(
                                              tr(context, en: 'Reasoning effort', zh: '推理强度'),
                                            ),
                                            for (final opt in [
                                              (
                                                'auto',
                                                tr(context, en: 'Auto', zh: '自动'),
                                                tr(context, en: 'Model default', zh: '按模型默认'),
                                              ),
                                              (
                                                'off',
                                                tr(context, en: 'Off', zh: '关闭'),
                                                tr(context, en: 'Fastest reply', zh: '最快响应'),
                                              ),
                                              (
                                                'low',
                                                tr(context, en: 'Low', zh: '低'),
                                                tr(context, en: 'Light thinking', zh: '轻量思考'),
                                              ),
                                              (
                                                'medium',
                                                tr(context, en: 'Medium', zh: '中'),
                                                tr(context, en: 'Balanced depth', zh: '均衡推理'),
                                              ),
                                              (
                                                'high',
                                                tr(context, en: 'High', zh: '高'),
                                                tr(context, en: 'Deep reasoning', zh: '深度思考'),
                                              ),
                                              (
                                                'max',
                                                tr(context, en: 'Max', zh: '最高'),
                                                tr(context, en: 'Maximum budget', zh: '最大预算'),
                                              ),
                                            ])
                                              _PopoverItem(
                                                value: opt.$1,
                                                label: opt.$2,
                                                subtitle: opt.$3,
                                                selected: state.thinkingLevel == opt.$1,
                                              ),
                                          ],
                                          onSelected: (val) => context
                                              .read<WorkbenchBloc>()
                                              .add(WorkbenchThinkingLevelChanged(val)),
                                          triggerBuilder: (open) => Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 4,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                HugeIcon(
                                                  icon: RuyiIcons.reasoning,
                                                  size: 13,
                                                  color: palette.accent,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  switch (state.thinkingLevel) {
                                                    'off' => tr(context, en: 'Off', zh: '关闭'),
                                                    'low' => tr(context, en: 'Low', zh: '低'),
                                                    'medium' => tr(context, en: 'Medium', zh: '中'),
                                                    'high' => tr(context, en: 'High', zh: '高'),
                                                    'max' => tr(context, en: 'Max', zh: '最高'),
                                                    _ => tr(context, en: 'Auto', zh: '自动'),
                                                  },
                                                  style: RuyiTextStyles.label.copyWith(
                                                    
                                                    color: palette.accent,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                                const SizedBox(width: 2),
                                                HugeIcon(
                                                  icon: open
                                                      ? RuyiIcons.chevronUp
                                                      : RuyiIcons.chevronDown,
                                                  size: 14,
                                                  color: palette.accent.withValues(alpha: 0.7),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              if (state.session.turnRunning) ...[
                                Semantics(
                                  button: true,
                                  label: l10n.stopTurn,
                                  child: Tooltip(
                                    message: l10n.stopTurn,
                                    child: InkWell(
                                      onTap: () => context
                                          .read<WorkbenchBloc>()
                                          .add(const WorkbenchInterruptRequested()),
                                      borderRadius: BorderRadius.circular(RuyiRadius.md),
                                      child: Container(
                                        width: 32,
                                        height: 32,
                                        decoration: BoxDecoration(
                                          color: palette.error,
                                          borderRadius: BorderRadius.circular(RuyiRadius.md),
                                          boxShadow: context.tokens.elevationLow,
                                        ),
                                        child: Center(
                                          child: HugeIcon(
                                            icon: RuyiIcons.stop,
                                            size: 15,
                                            color: Theme.of(context).colorScheme.onError,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Semantics(
                                button: true,
                                enabled: canSend,
                                label: sendBlockedReason,
                                child: Tooltip(
                                  message: sendBlockedReason,
                                  child: InkWell(
                                    onTap: canSend ? _submitWithAttachments : null,
                                    borderRadius: BorderRadius.circular(RuyiRadius.md),
                                    child: AnimatedContainer(
                                      duration: RuyiMotion.effective(context, RuyiMotion.instant),
                                      curve: RuyiMotion.curve,
                                      width: 32,
                                      height: 32,
                                      decoration: BoxDecoration(
                                        color: canSend ? palette.accent : palette.bgSubtle,
                                        borderRadius: BorderRadius.circular(RuyiRadius.md),
                                        border: canSend
                                            ? null
                                            : Border.all(color: palette.borderHairline),
                                        boxShadow: canSend ? context.tokens.elevationLow : null,
                                      ),
                                      child: Center(
                                        child: HugeIcon(
                                          icon: RuyiIcons.arrowUp,
                                          size: 17,
                                          color: canSend
                                              ? Theme.of(context).colorScheme.onPrimary
                                              : palette.textMuted,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                    child: SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              HugeIcon(
                                icon: hostState.endpoint?.managed == false
                                    ? RuyiIcons.cloud
                                    : RuyiIcons.desktop,
                                size: 12,
                                color: palette.textMuted,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                hostState.isConnected
                                    ? (hostState.endpoint?.managed == false
                                        ? l10n.remoteLabel
                                        : l10n.localLabel)
                                    : l10n.offlineLabel,
                                style: RuyiTextStyles.caption.copyWith(
                                  
                                  color: palette.textSecondary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 160),
                                child: InkWell(
                                  onTap: () async {
                                    final picked = await MacosBridge.pickDirectory(
                                      initialPath: workspaceRoot,
                                    );
                                    if (picked != null && picked.isNotEmpty && context.mounted) {
                                      context.read<HostBloc>().add(HostWorkspacePicked(picked));
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(RuyiRadius.xs),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      HugeIcon(
                                        icon: RuyiIcons.folder,
                                        size: 12,
                                        color: palette.textMuted,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          wsName,
                                          overflow: TextOverflow.ellipsis,
                                          maxLines: 1,
                                          style: RuyiTextStyles.caption.copyWith(
                                            
                                            color: palette.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (state.gitStatus != null &&
                                  state.gitStatus!.isRepo &&
                                  state.gitStatus!.branch.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    HugeIcon(
                                      icon: RuyiIcons.gitBranch,
                                      size: 11.5,
                                      color: state.gitStatus!.dirty
                                          ? palette.warning
                                          : palette.textMuted,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      state.gitStatus!.branch,
                                      style: RuyiTextStyles.caption.copyWith(
                                        
                                        fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                        color: state.gitStatus!.dirty
                                            ? palette.warning
                                            : palette.textSecondary,
                                      ),
                                    ),
                                    if (state.gitStatus!.dirty) ...[
                                      const SizedBox(width: 4),
                                      Container(
                                        width: 4.5,
                                        height: 4.5,
                                        decoration: BoxDecoration(
                                          color: palette.warning,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 2.5),
                                      Text(
                                        '${state.gitStatus!.changedCount}',
                                        style: RuyiTextStyles.micro.copyWith(
                                          
                                          fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: const [FontFeature.tabularFigures()],
                                          color: palette.warning,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ],
                          ),
                          if (state.activeSessionId != null && (turnsCount > 0 || stepsCount > 0))
                            Tooltip(
                              message: metrics == null
                                  ? tr(
                                      context,
                                      en: 'Context window limit: ${ComposerBar.formatCompactTokens(contextLimit)} tok',
                                      zh: '上下文窗口上限：${ComposerBar.formatCompactTokens(contextLimit)} tok',
                                    )
                                  : tr(
                                      context,
                                      en: 'Turns: $turnsCount · Steps: $stepsCount · $tpsText\nIn: ${metrics.inputTokens} · Out: ${metrics.outputTokens} · Cache: ${metrics.cacheReadTokens} (${metrics.cacheReported ? '$cacheHitPct%' : 'n/a'})\nContext: $contextTokens / $contextLimit ($usagePct%) · Cost: \$${metrics.totalCostUsd.toStringAsFixed(4)}',
                                      zh: '轮次：$turnsCount · 步数：$stepsCount · $tpsText\n输入：${metrics.inputTokens} · 输出：${metrics.outputTokens} · 缓存命中：${metrics.cacheReadTokens} (${metrics.cacheReported ? '$cacheHitPct%' : '未上报'})\n上下文：$contextTokens / $contextLimit ($usagePct%) · 费用：\$${metrics.totalCostUsd.toStringAsFixed(4)}',
                                    ),
                              child: Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 12,
                                runSpacing: 4,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      HugeIcon(
                                        icon: RuyiIcons.speed,
                                        size: 12.5,
                                        color: palette.textMuted,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          tpsText,
                                          overflow: TextOverflow.ellipsis,
                                          maxLines: 1,
                                          style: RuyiTextStyles.caption.copyWith(
                                            
                                            fontFeatures: const [FontFeature.tabularFigures()],
                                            color: palette.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      HugeIcon(
                                        icon: RuyiIcons.database,
                                        size: 12.5,
                                        color: palette.textMuted,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          cacheReported
                                              ? l10n.tokensAndCache(totalTokensText, cacheHitPct)
                                              : tr(
                                                  context,
                                                  en: '$totalTokensText · Cache n/a',
                                                  zh: '$totalTokensText · 缓存未上报',
                                                ),
                                          overflow: TextOverflow.ellipsis,
                                          maxLines: 1,
                                          style: RuyiTextStyles.caption.copyWith(
                                            
                                            fontFeatures: const [FontFeature.tabularFigures()],
                                            color: palette.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  _ContextWindowButton(
                                    usageRatio: usageRatio,
                                    usagePct: usagePct,
                                    contextTokens: contextTokens,
                                    contextLimit: contextLimit,
                                    inputTokens: metrics?.inputTokens ?? 0,
                                    outputTokens: metrics?.outputTokens ?? 0,
                                    cacheReadTokens: metrics?.cacheReadTokens ?? 0,
                                    cacheHitPct: cacheHitPct,
                                    cacheReported: cacheReported,
                                    totalCostUsd: metrics?.totalCostUsd ?? 0,
                                    enabledSkillsCount:
                                        state.skills.where((s) => s.enabled).length,
                                    canCompact: state.activeSessionId != null &&
                                        !state.session.turnRunning &&
                                        state.connected,
                                    onCompact: () => context
                                        .read<WorkbenchBloc>()
                                        .add(const WorkbenchCompactRequested()),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
            );
          },
        );
      },
    );
  }
}

class _SuggestionItem {
  const _SuggestionItem({
    required this.insert,
    required this.label,
    required this.description,
    required this.icon,
    required this.submitNow,
  });

  final String insert;
  final String label;
  final String description;
  final List<List<dynamic>> icon;
  final bool submitNow;
}

class _SuggestionPanel extends StatelessWidget {
  const _SuggestionPanel({
    required this.items,
    required this.selectedIndex,
    required this.onTap,
    this.onHover,
    this.loading = false,
    this.emptyLabel,
  });

  final List<({List<List<dynamic>> icon, String label, String description})> items;
  final int selectedIndex;
  final ValueChanged<int> onTap;
  final ValueChanged<int>? onHover;
  final bool loading;
  final String? emptyLabel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 6),
      constraints: const BoxConstraints(maxHeight: 220),
      decoration: BoxDecoration(
        color: palette.bgCanvas,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        border: Border.all(color: palette.borderHairline),
        boxShadow: context.tokens.elevationMid,
      ),
      clipBehavior: Clip.antiAlias,
      child: loading && items.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(8),
              child: SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              ),
            )
          : items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    emptyLabel ?? '',
                    style: RuyiTextStyles.label.copyWith( color: palette.textMuted),
                  ),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final selected = index == selectedIndex;
                    return InkWell(
                      onTap: () => onTap(index),
                      onHover: (_) => onHover?.call(index),
                      borderRadius: BorderRadius.circular(RuyiRadius.sm),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: selected ? palette.bgSubtle : Colors.transparent,
                          borderRadius: BorderRadius.circular(RuyiRadius.sm),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Row(
                          children: [
                            HugeIcon(icon: item.icon, size: 14, color: palette.textSecondary),
                            const SizedBox(width: 8),
                            Text(
                              item.label,
                              style: RuyiTextStyles.mono.copyWith(
                                
                                fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                                color: palette.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                item.description,
                                overflow: TextOverflow.ellipsis,
                                style: RuyiTextStyles.caption.copyWith( color: palette.textMuted),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

sealed class _PopoverEntry {
  const _PopoverEntry();
}

class _PopoverHeader extends _PopoverEntry {
  const _PopoverHeader(this.label);

  final String label;
}

class _PopoverDivider extends _PopoverEntry {
  const _PopoverDivider();
}

class _PopoverItem extends _PopoverEntry {
  const _PopoverItem({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.selected = false,
  });

  final String value;
  final String label;
  final String? subtitle;
  final List<List<dynamic>>? icon;
  final bool selected;
}

class _ComposerPopoverMenu extends StatefulWidget {
  const _ComposerPopoverMenu({
    required this.tooltip,
    required this.items,
    required this.onSelected,
    required this.triggerBuilder,
    this.width = 220,
    this.alignRight = false,
    this.enabled = true,
    this.isIconTrigger = false,
  });

  final String tooltip;
  final List<_PopoverEntry> items;
  final ValueChanged<String> onSelected;
  final Widget Function(bool open) triggerBuilder;
  final double width;
  final bool alignRight;
  final bool enabled;
  final bool isIconTrigger;

  @override
  State<_ComposerPopoverMenu> createState() => _ComposerPopoverMenuState();
}

class _ComposerPopoverMenuState extends State<_ComposerPopoverMenu> {
  final LayerLink _link = LayerLink();
  final OverlayPortalController _portal = OverlayPortalController();
  bool _open = false;

  void _toggle() {
    if (!widget.enabled) return;
    if (_open) {
      _close();
    } else {
      setState(() => _open = true);
      _portal.show();
    }
  }

  void _close() {
    if (!_open) return;
    setState(() => _open = false);
    _portal.hide();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final radius = BorderRadius.circular(widget.isIconTrigger ? 14 : 6);
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (_) => Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _close,
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: widget.alignRight
                  ? Alignment.topRight
                  : Alignment.topLeft,
              followerAnchor: widget.alignRight
                  ? Alignment.bottomRight
                  : Alignment.bottomLeft,
              offset: const Offset(0, -8),
              child: Material(
                color: palette.bgCanvas,
                elevation: 0,
                borderRadius: BorderRadius.circular(RuyiRadius.lg),
                child: Container(
                  width: widget.width,
                  decoration: BoxDecoration(
                    color: palette.bgCanvas,
                    borderRadius: BorderRadius.circular(RuyiRadius.lg),
                    border: Border.all(color: palette.borderHairline),
                    boxShadow: context.tokens.elevationHigh,
                  ),
                  clipBehavior: Clip.antiAlias,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final entry in widget.items)
                        switch (entry) {
                          _PopoverHeader(:final label) => Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                              child: Text(
                                label,
                                style: RuyiTextStyles.micro.copyWith(
                                  
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.3,
                                  color: palette.textMuted,
                                ),
                              ),
                            ),
                          _PopoverDivider() => Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              child: Divider(
                                height: 1,
                                color: palette.borderHairline.withValues(alpha: 0.7),
                              ),
                            ),
                          final _PopoverItem item => _PopoverMenuRow(
                              item: item,
                              onTap: () {
                                _close();
                                widget.onSelected(item.value);
                              },
                            ),
                        },
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        child: Tooltip(
          message: widget.tooltip,
          child: Opacity(
            opacity: widget.enabled ? 1.0 : 0.5,
            child: Material(
              color: _open ? palette.bgSubtle : Colors.transparent,
              borderRadius: radius,
              child: InkWell(
                onTap: widget.enabled ? _toggle : null,
                borderRadius: radius,
                hoverColor: palette.bgHover,
                child: widget.triggerBuilder(_open),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PopoverMenuRow extends StatelessWidget {
  const _PopoverMenuRow({required this.item, required this.onTap});

  final _PopoverItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          hoverColor: palette.bgHover.withValues(alpha: 0.8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6.5),
            child: Row(
              children: [
                if (item.icon != null) ...[
                  HugeIcon(
                    icon: item.icon!,
                    size: 14.5,
                    color: item.selected
                        ? palette.accent
                        : palette.textSecondary,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.bodySmall.copyWith(
                          
                          fontWeight:
                              item.selected ? FontWeight.w600 : FontWeight.w500,
                          color: palette.textPrimary,
                        ),
                      ),
                      if (item.subtitle != null) ...[
                        const SizedBox(height: 1),
                        Text(
                          item.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RuyiTextStyles.caption.copyWith(
                            
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 15,
                  child: item.selected
                      ? HugeIcon(
                          icon: RuyiIcons.check,
                          size: 14.5,
                          color: palette.accent,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModelPickerButton extends StatefulWidget {
  const _ModelPickerButton({
    required this.models,
    this.providers = const [],
    required this.activeModelId,
    required this.tooltip,
    required this.onSelected,
  });

  final List<ModelEntity> models;
  final List<ProviderEntity> providers;
  final String activeModelId;
  final String tooltip;
  final ValueChanged<String> onSelected;

  @override
  State<_ModelPickerButton> createState() => _ModelPickerButtonState();
}

class _ModelPickerButtonState extends State<_ModelPickerButton> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  bool _open = false;

  void _toggle() {
    setState(() => _open = !_open);
    if (_open) {
      _portal.show();
    } else {
      _portal.hide();
    }
  }

  void _close() {
    if (!_open) return;
    setState(() => _open = false);
    _portal.hide();
  }

  ModelEntity? get _activeModel {
    for (final m in widget.models) {
      if (m.id == widget.activeModelId) return m;
    }
    return null;
  }

  String _providerLabel(String providerId) {
    for (final p in widget.providers) {
      if (p.id == providerId && p.name.trim().isNotEmpty) {
        return p.name.trim();
      }
    }
    return switch (providerId) {
      'deepseek' => 'DeepSeek',
      'magpie' => 'Magpie',
      'anthropic' => 'Anthropic',
      _ => providerId.toUpperCase(),
    };
  }

  static String _formatCtx(int limit) {
    if (limit <= 0) return '';
    if (limit >= 1000000) {
      return '${(limit / 1000000).toStringAsFixed(limit % 1000000 == 0 ? 0 : 1)}M';
    }
    if (limit >= 1000) {
      return '${(limit / 1000).round()}K';
    }
    return '$limit';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = _activeModel;
    final activeLabel = active != null
        ? (active.id.contains('/') ? active.id.split('/').last : active.id)
        : (widget.activeModelId.contains('/')
            ? widget.activeModelId.split('/').last
            : widget.activeModelId);

    // Only expose models whose provider is configured in the picker list.
    final configuredModels = widget.models.where((m) => m.configured).toList(growable: false);
    final grouped = <String, List<ModelEntity>>{};
    for (final m in configuredModels) {
      final key = m.providerId.isEmpty ? 'other' : m.providerId;
      grouped.putIfAbsent(key, () => <ModelEntity>[]).add(m);
    }

    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (overlayCtx) {
          return Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _close,
                ),
              ),
              CompositedTransformFollower(
                link: _link,
                showWhenUnlinked: false,
                targetAnchor: Alignment.topRight,
                followerAnchor: Alignment.bottomRight,
                offset: const Offset(0, -8),
                child: Material(
                  color: palette.bgCanvas,
                  elevation: 0,
                  borderRadius: BorderRadius.circular(RuyiRadius.lg),
                  child: Container(
                    width: 300,
                    constraints: const BoxConstraints(maxHeight: 340),
                    decoration: BoxDecoration(
                      color: palette.bgCanvas,
                      borderRadius: BorderRadius.circular(RuyiRadius.lg),
                      border: Border.all(color: palette.borderHairline),
                      boxShadow: context.tokens.elevationHigh,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: grouped.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                              child: Text(
                                tr(
                                  context,
                                  en: 'No configured models. Add a provider key in Settings.',
                                  zh: '暂无已配置密钥的模型，请先在设置中配置模型密钥。',
                                ),
                                textAlign: TextAlign.center,
                                style: RuyiTextStyles.label.copyWith(
                                  
                                  height: 1.4,
                                  color: palette.textMuted,
                                ),
                              ),
                            )
                          : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final entry in grouped.entries) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                              child: Row(
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: entry.value.any((m) => m.configured)
                                          ? palette.success
                                          : palette.warning,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _providerLabel(entry.key),
                                    style: RuyiTextStyles.micro.copyWith(
                                      
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.3,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${entry.value.length}',
                                    style: RuyiTextStyles.micro.copyWith(
                                      fontFamily: RuyiTextStyles.monoFamily,
                                      fontFamilyFallback: RuyiTextStyles.monoFallback,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                      color: palette.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            for (final m in entry.value)
                              _ModelOptionRow(
                                model: m,
                                selected: m.id == widget.activeModelId,
                                ctxLabel: _formatCtx(m.contextLimit),
                                onTap: () {
                                  _close();
                                  widget.onSelected(m.id);
                                },
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
        child: Tooltip(
          message: widget.tooltip,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Material(
              color: _open ? palette.bgSubtle : Colors.transparent,
              borderRadius: BorderRadius.circular(RuyiRadius.sm),
              child: InkWell(
                onTap: _toggle,
                borderRadius: BorderRadius.circular(RuyiRadius.sm),
                hoverColor: palette.bgHover,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          activeLabel,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: RuyiTextStyles.caption.copyWith(
                            
                            color: palette.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      HugeIcon(
                        icon: _open
                            ? RuyiIcons.chevronUp
                            : RuyiIcons.chevronDown,
                        size: 14,
                        color: palette.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModelOptionRow extends StatelessWidget {
  const _ModelOptionRow({
    required this.model,
    required this.selected,
    required this.ctxLabel,
    required this.onTap,
  });

  final ModelEntity model;
  final bool selected;
  final String ctxLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final primaryLabel = model.name.isNotEmpty ? model.name : model.modelId;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: Material(
        color: selected ? palette.bgSubtle : Colors.transparent,
        borderRadius: BorderRadius.circular(RuyiRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(RuyiRadius.md),
          hoverColor: palette.bgHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        primaryLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RuyiTextStyles.bodySmall.copyWith(
                          
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              model.modelId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: RuyiTextStyles.micro.copyWith(
                                
                                fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                                color: palette.textMuted,
                              ),
                            ),
                          ),
                          if (ctxLabel.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 0.5,
                              ),
                              decoration: BoxDecoration(
                                color: palette.bgHover,
                                borderRadius: BorderRadius.circular(RuyiRadius.xs),
                                border: Border.all(
                                  color: palette.borderHairline,
                                ),
                              ),
                              child: Text(
                                ctxLabel,
                                style: RuyiTextStyles.micro.copyWith(
                                  fontFamily: RuyiTextStyles.monoFamily,
                                  fontFamilyFallback: RuyiTextStyles.monoFallback,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                          ],
                          if (model.reasoning) ...[
                            const SizedBox(width: 4),
                            HugeIcon(
                              icon: RuyiIcons.reasoning,
                              size: 12.5,
                              color: palette.textMuted,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 16,
                  child: selected
                      ? HugeIcon(icon: RuyiIcons.check, size: 15, color: palette.accent)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ContextWindowButton extends StatefulWidget {
  const _ContextWindowButton({
    required this.usageRatio,
    required this.usagePct,
    required this.contextTokens,
    required this.contextLimit,
    required this.inputTokens,
    required this.outputTokens,
    required this.cacheReadTokens,
    required this.cacheHitPct,
    required this.cacheReported,
    required this.totalCostUsd,
    required this.enabledSkillsCount,
    required this.canCompact,
    required this.onCompact,
  });

  final double usageRatio;
  final int usagePct;
  final int contextTokens;
  final int contextLimit;
  final int inputTokens;
  final int outputTokens;
  final int cacheReadTokens;
  final int cacheHitPct;
  final bool cacheReported;
  final double totalCostUsd;
  final int enabledSkillsCount;
  final bool canCompact;
  final VoidCallback onCompact;

  @override
  State<_ContextWindowButton> createState() => _ContextWindowButtonState();
}

class _ContextWindowButtonState extends State<_ContextWindowButton> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  bool _open = false;

  void _toggle() {
    setState(() => _open = !_open);
    if (_open) {
      _portal.show();
    } else {
      _portal.hide();
    }
  }

  void _close() {
    if (!_open) return;
    setState(() => _open = false);
    _portal.hide();
  }

  Widget _statRow(
    BuildContext context, {
    required Color dotColor,
    required String label,
    required String value,
  }) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.5),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: RuyiTextStyles.label.copyWith(
                
                color: palette.textSecondary,
              ),
            ),
          ),
          Text(
            value,
            style: RuyiTextStyles.caption.copyWith(
              
              fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final l10n = context.l10n;
    final ringColor = widget.usageRatio > 0.75 ? palette.warning : palette.accent;
    final cachedShare = widget.inputTokens > 0
        ? (widget.cacheReadTokens / widget.inputTokens).clamp(0.0, 1.0)
        : 0.0;
    final cachedBarRatio = widget.usageRatio * cachedShare;
    final uncachedBarRatio = (widget.usageRatio - cachedBarRatio).clamp(0.0, 1.0);

    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (_) => Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _close,
              ),
            ),
            CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: Alignment.topRight,
              followerAnchor: Alignment.bottomRight,
              offset: const Offset(0, -10),
              child: Material(
                color: palette.bgCanvas,
                elevation: 0,
                borderRadius: BorderRadius.circular(RuyiRadius.lg),
                child: Container(
                  width: 288,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.bgCanvas,
                    borderRadius: BorderRadius.circular(RuyiRadius.lg),
                    border: Border.all(color: palette.borderHairline),
                    boxShadow: context.tokens.elevationHigh,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Text(
                            tr(context, en: 'Context window', zh: '上下文窗口'),
                            style: RuyiTextStyles.body.copyWith(
                              
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '${widget.usagePct}%',
                            style: RuyiTextStyles.bodySmall.copyWith(
                              
                              fontWeight: FontWeight.w600,
                              fontFamily: RuyiTextStyles.monoFamily, fontFamilyFallback: RuyiTextStyles.monoFallback,
                              fontFeatures: const [FontFeature.tabularFigures()],
                              color: ringColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        tr(
                          context,
                          en: 'Shows current context usage. Compacting summarizes earlier messages to free space.',
                          zh: '展示当前会话的上下文占用情况；压缩会摘要早期内容以释放窗口空间。',
                        ),
                        style: RuyiTextStyles.caption.copyWith(
                          
                          height: 1.4,
                          color: palette.textMuted,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(RuyiRadius.pill),
                        child: Container(
                          height: 6,
                          color: palette.bgSubtle,
                          child: LayoutBuilder(
                            builder: (_, constraints) {
                              final totalW = constraints.maxWidth;
                              final cachedW = (totalW * cachedBarRatio).clamp(0.0, totalW);
                              final uncachedW =
                                  (totalW * uncachedBarRatio).clamp(0.0, totalW - cachedW);
                              return Row(
                                children: [
                                  if (cachedW > 0)
                                    Container(
                                      width: cachedW,
                                      color: palette.accent,
                                    ),
                                  if (uncachedW > 0)
                                    Container(
                                      width: uncachedW,
                                      color: palette.accent.withValues(alpha: 0.4),
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _statRow(
                        context,
                        dotColor: palette.accent,
                        label: tr(context, en: 'Current context', zh: '当前上下文'),
                        value:
                            '${ComposerBar.formatCompactTokens(widget.contextTokens)} / ${ComposerBar.formatCompactTokens(widget.contextLimit)}',
                      ),
                      _statRow(
                        context,
                        dotColor: palette.accent.withValues(alpha: 0.55),
                        label: tr(context, en: 'Cache hit', zh: '缓存命中'),
                        value: widget.cacheReported
                            ? '${ComposerBar.formatCompactTokens(widget.cacheReadTokens)} (${widget.cacheHitPct}%)'
                            : tr(context, en: 'not reported', zh: '未上报'),
                      ),
                      _statRow(
                        context,
                        dotColor: palette.borderStrong,
                        label: tr(context, en: 'Input / Output', zh: '输入 / 输出'),
                        value:
                            '${ComposerBar.formatCompactTokens(widget.inputTokens)} / ${ComposerBar.formatCompactTokens(widget.outputTokens)}',
                      ),
                      if (widget.enabledSkillsCount > 0)
                        _statRow(
                          context,
                          dotColor: palette.blue,
                          label: tr(context, en: 'Enabled skills', zh: '已启用技能'),
                          value: '${widget.enabledSkillsCount}',
                        ),
                      if (widget.totalCostUsd > 0)
                        _statRow(
                          context,
                          dotColor: palette.textMuted,
                          label: tr(context, en: 'Est. cost', zh: '预估费用'),
                          value: '\$${widget.totalCostUsd.toStringAsFixed(4)}',
                        ),
                      const SizedBox(height: 12),
                      FilledButton.tonalIcon(
                        style: ruyiTonalButtonStyle(palette).copyWith(
                          minimumSize: const WidgetStatePropertyAll(Size(double.infinity, 34)),
                        ),
                        onPressed: widget.canCompact
                            ? () {
                                _close();
                                widget.onCompact();
                              }
                            : null,
                        icon: const HugeIcon(icon: RuyiIcons.collapse, size: 15),
                        label: Text(l10n.compactContext),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        child: Material(
          color: _open ? palette.bgSubtle : Colors.transparent,
          borderRadius: BorderRadius.circular(RuyiRadius.sm),
          child: InkWell(
            onTap: _toggle,
            borderRadius: BorderRadius.circular(RuyiRadius.sm),
            hoverColor: palette.bgHover,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      value: widget.usageRatio,
                      strokeWidth: 2,
                      backgroundColor: palette.bgSubtle,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        widget.usageRatio > 0.75
                            ? palette.warning
                            : palette.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    tr(
                      context,
                      en: 'Context ${widget.usagePct}%',
                      zh: '上下文 ${widget.usagePct}%',
                    ),
                    style: RuyiTextStyles.caption.copyWith(
                      
                      color: palette.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
