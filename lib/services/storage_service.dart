// lib/services/storage_service.dart
//
// Low-level key-value persistence wrapper around SharedPreferences.
//
// IMPORTANT — legacy status:
//   This file predates [SettingsService] and is largely superseded by it.
//   [SettingsService] is the canonical settings layer for all new code: it
//   supports the full [AppSettings] model, a [ValueNotifier] for reactive
//   rebuilds, JSON import/export, and onboarding state.
//
//   [StorageService] remains in the codebase as a thin compatibility shim.
//   Avoid calling it directly from screens or widgets — prefer
//   [SettingsService.current] and [SettingsService.save()] instead.
//
// Key layout (SharedPreferences):
//   'radarr_url'     → String   Radarr server base URL (trailing slash stripped)
//   'radarr_api_key' → String   Radarr API key
//   'tmdb_api_key'   → String   TMDB API key

import 'package:shared_preferences/shared_preferences.dart';

/// Thin persistence wrapper for the three core credential fields.
///
/// Prefer [SettingsService] for all new code. This class is kept for
/// backward compatibility and may be removed in a future refactor.
class StorageService {
  // ── SharedPreferences keys ──────────────────────────────────────────────────

  static const _keyRadarrUrl    = 'radarr_url';
  static const _keyRadarrApiKey = 'radarr_api_key';
  static const _keyTmdbApiKey   = 'tmdb_api_key';

  // ── Write ────────────────────────────────────────────────────────────────────

  /// Persists all three credentials atomically (as separate prefs keys).
  ///
  /// The [radarrUrl] trailing slash is stripped so URL concatenation in
  /// [RadarrService] is always of the form `"$baseUrl/api/v3/..."` without
  /// double slashes regardless of what the user typed.
  Future<void> saveSettings({
    required String radarrUrl,
    required String radarrApiKey,
    required String tmdbApiKey,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    // Strip trailing slash so URL concatenation is always consistent.
    await prefs.setString(
        _keyRadarrUrl, radarrUrl.trim().replaceAll(RegExp(r'/+$'), ''));
    await prefs.setString(_keyRadarrApiKey, radarrApiKey.trim());
    await prefs.setString(_keyTmdbApiKey,   tmdbApiKey.trim());
  }

  // ── Read ─────────────────────────────────────────────────────────────────────

  /// Returns the stored Radarr server URL, or `null` if not set.
  Future<String?> getRadarrUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyRadarrUrl);
  }

  /// Returns the stored Radarr API key, or `null` if not set.
  Future<String?> getRadarrApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyRadarrApiKey);
  }

  /// Returns the stored TMDB API key, or `null` if not set.
  Future<String?> getTmdbApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyTmdbApiKey);
  }

  // ── Compound helpers ─────────────────────────────────────────────────────────

  /// Returns `true` only when all three credentials are non-empty.
  ///
  /// Used to gate features that require both Radarr and TMDB configuration.
  Future<bool> isConfigured() async {
    final prefs = await SharedPreferences.getInstance();
    final url        = prefs.getString(_keyRadarrUrl)    ?? '';
    final radarrKey  = prefs.getString(_keyRadarrApiKey) ?? '';
    final tmdbKey    = prefs.getString(_keyTmdbApiKey)   ?? '';
    return url.isNotEmpty && radarrKey.isNotEmpty && tmdbKey.isNotEmpty;
  }

  /// Returns all three credential values as a named-field Dart record.
  ///
  /// Useful when you need all values at once — avoids three separate async
  /// calls that each obtain their own [SharedPreferences] instance.
  ///
  /// ```dart
  /// final s = await StorageService().getAllSettings();
  /// print(s.radarrUrl);
  /// ```
  Future<({String radarrUrl, String radarrApiKey, String tmdbApiKey})>
      getAllSettings() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      radarrUrl:    prefs.getString(_keyRadarrUrl)    ?? '',
      radarrApiKey: prefs.getString(_keyRadarrApiKey) ?? '',
      tmdbApiKey:   prefs.getString(_keyTmdbApiKey)   ?? '',
    );
  }
}
