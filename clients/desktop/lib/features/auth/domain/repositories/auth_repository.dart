abstract interface class AuthRepository {
  Future<Map<String, String>> loadEntries();
  Future<void> saveAndReload(Map<String, String> entries);
}
