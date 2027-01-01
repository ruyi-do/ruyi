enum SessionErrorKind { timeout, host, generic }

class SessionErrorView {
  const SessionErrorView({
    required this.kind,
    required this.technicalDetail,
    this.sseError,
    this.hostError,
  });

  final SessionErrorKind kind;
  final String technicalDetail;
  final String? sseError;
  final String? hostError;

  static SessionErrorView? from({
    String? sseError,
    String? hostError,
    bool isConnected = true,
  }) {
    if (sseError == null && hostError == null) return null;
    final normalizedSse = sseError?.toLowerCase() ?? '';
    final kind = normalizedSse.contains('timeout')
        ? SessionErrorKind.timeout
        : (hostError != null || !isConnected)
            ? SessionErrorKind.host
            : SessionErrorKind.generic;
    final details = <String>[
      if (sseError != null && sseError.isNotEmpty) sseError,
      if (hostError != null && hostError.isNotEmpty) hostError,
    ];
    return SessionErrorView(
      kind: kind,
      technicalDetail: details.join('\n\n'),
      sseError: sseError,
      hostError: hostError,
    );
  }
}
