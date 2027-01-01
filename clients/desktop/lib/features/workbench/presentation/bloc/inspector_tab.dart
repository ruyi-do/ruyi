enum InspectorTabKind {
  overview('overview'),
  review('review'),
  terminal('terminal'),
  files('files'),
  browser('browser');

  const InspectorTabKind(this.storageKey);

  final String storageKey;

  static InspectorTabKind? fromStorageKey(String? value) {
    if (value == null || value.isEmpty) return null;
    for (final kind in values) {
      if (kind.storageKey == value) return kind;
    }
    return null;
  }

  static InspectorTabKind? fromStorage(int? value) {
    if (value == null || value < 0 || value >= values.length) return null;
    return values[value];
  }
}
