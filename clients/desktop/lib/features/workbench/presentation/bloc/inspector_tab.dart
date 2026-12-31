enum InspectorTabKind {
  overview,
  review,
  terminal,
  files,
  browser;

  static InspectorTabKind? fromStorage(int? value) {
    if (value == null || value < 0 || value >= values.length) return null;
    return values[value];
  }
}
