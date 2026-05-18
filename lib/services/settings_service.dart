// lib/services/settings_service.dart
//
// Singleton service that owns the application's persisted settings.
//
// Architecture:
//   • All settings are stored in shared_preferences as flat key-value pairs.
//   • An in-memory AppSettings instance (_cache) is kept up to date after
//     every save() call so callers can read synchronously via SettingsService.current.
//   • A ValueNotifier<AppSettings> (notifier) is updated in lockstep with _cache.
//     The root SwipearrApp widget listens to this notifier so theme / accent
//     colour changes apply live without a hot restart.
//
// Typical usage:
//   final s = SettingsService.current;   // read
//   await SettingsService.save(s.copyWith(gridColumns: 3));  // write

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/app_settings.dart';

class SettingsService {
  // Private constructor — this class is used as a pure static namespace.
  SettingsService._();

  // ── Preference keys ────────────────────────────────────────────────────────
  // Prefixed with 'sw_' to avoid collisions with other packages / legacy keys.

  static const _kRadarrUrl         = 'radarr_url';        // legacy — no prefix
  static const _kRadarrApiKey      = 'radarr_api_key';    // legacy — no prefix
  static const _kTmdbApiKey        = 'tmdb_api_key';      // legacy — no prefix
  static const _kRootFolderPath    = 'sw_root_folder_path';
  static const _kMonitored         = 'sw_monitored';
  static const _kSearchForMovie    = 'sw_search_for_movie';
  static const _kMinAvailability   = 'sw_min_availability';
  static const _kQp1Name           = 'sw_qp1_name';
  static const _kQp1Id             = 'sw_qp1_id';
  static const _kQp2Name           = 'sw_qp2_name';
  static const _kQp2Id             = 'sw_qp2_id';
  static const _kEnableQp3         = 'sw_enable_qp3';
  static const _kQp3Name           = 'sw_qp3_name';
  static const _kQp3Id             = 'sw_qp3_id';
  static const _kTrendingWindow    = 'sw_trending_window';
  static const _kIncludeAdult      = 'sw_include_adult';
  static const _kLanguage          = 'sw_language';
  static const _kAutoLoad          = 'sw_auto_load_next_batch';
  static const _kHideUnreleased    = 'sw_hide_unreleased';
  static const _kThemeMode         = 'sw_theme_mode';
  static const _kAccentColor       = 'sw_accent_color';
  static const _kDefaultViewMode   = 'sw_default_view_mode';
  static const _kStackedCards      = 'sw_stacked_cards';
  static const _kGridColumns       = 'sw_grid_columns';
  static const _kCardCornerRadius  = 'sw_card_corner_radius';
  static const _kPosterQuality     = 'sw_poster_quality';
  static const _kShowBackdrop      = 'sw_show_backdrop_on_card';
  static const _kShowSynopsis      = 'sw_show_synopsis';
  static const _kShowRating        = 'sw_show_rating';
  static const _kShowYear          = 'sw_show_year';
  static const _kShowGridInfo      = 'sw_show_grid_tile_info';
  static const _kShowSwipeHint     = 'sw_show_swipe_hint';
  static const _kConfirmBeforeAdd  = 'sw_confirm_before_add';
  static const _kManualRelease     = 'sw_manual_release_selection';
  static const _kSmartAutoGrab    = 'sw_smart_auto_grab';
  static const _kSmartMinSeeders  = 'sw_smart_min_seeders';
  static const _kRequestTimeout    = 'sw_request_timeout';
  static const _kOnboardingDone    = 'sw_onboarding_done';

  // ── In-memory state ────────────────────────────────────────────────────────

  /// Synchronous read-only snapshot of the current settings.
  /// Updated atomically by every [save] call.
  static AppSettings _cache = const AppSettings();

  /// Broadcasts settings changes to any registered listeners.
  /// The root [SwipearrApp] widget rebuilds the MaterialApp theme when
  /// this notifier fires, applying accent colour and theme mode changes live.
  static final notifier = ValueNotifier<AppSettings>(const AppSettings());

  /// Returns the current settings without awaiting a disk read.
  static AppSettings get current => _cache;

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  /// Loads persisted settings from shared_preferences into [_cache].
  ///
  /// Must be awaited before [runApp] so the first frame renders with the
  /// correct theme and credentials (see main.dart).
  static Future<void> init() async {
    _cache = await _load();
    notifier.value = _cache;
  }

  // ── Onboarding ─────────────────────────────────────────────────────────────

  /// Returns true if the user has already seen the onboarding screen.
  static Future<bool> hasCompletedOnboarding() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_kOnboardingDone) ?? false;
  }

  /// Marks the onboarding screen as seen so it is never shown again.
  static Future<void> markOnboardingDone() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kOnboardingDone, true);
  }

  // ── Save ───────────────────────────────────────────────────────────────────

  /// Persists [s] to shared_preferences and updates the in-memory cache.
  ///
  /// All writes are issued concurrently via [Future.wait] to minimise the
  /// time the calling widget spends awaiting. The cache is updated first
  /// (synchronously) so that [current] always reflects the intended state
  /// even if the disk write is slightly delayed.
  static Future<void> save(AppSettings s) async {
    // Update in-memory state immediately so UI reads are always consistent.
    _cache = s;
    notifier.value = s;

    final p = await SharedPreferences.getInstance();
    await Future.wait([
      // Trim trailing slashes from the URL so path concatenation is consistent.
      p.setString(_kRadarrUrl,        s.radarrUrl.trim().replaceAll(RegExp(r'/+$'), '')),
      p.setString(_kRadarrApiKey,     s.radarrApiKey.trim()),
      p.setString(_kTmdbApiKey,       s.tmdbApiKey.trim()),
      p.setString(_kRootFolderPath,   s.rootFolderPath),
      p.setBool  (_kMonitored,        s.monitored),
      p.setBool  (_kSearchForMovie,   s.searchForMovie),
      p.setString(_kMinAvailability,  s.minimumAvailability),
      p.setString(_kQp1Name,          s.qualityProfile1.name),
      p.setInt   (_kQp1Id,            s.qualityProfile1.id),
      p.setString(_kQp2Name,          s.qualityProfile2.name),
      p.setInt   (_kQp2Id,            s.qualityProfile2.id),
      p.setBool  (_kEnableQp3,        s.enableThirdProfile),
      p.setString(_kQp3Name,          s.qualityProfile3.name),
      p.setInt   (_kQp3Id,            s.qualityProfile3.id),
      p.setString(_kTrendingWindow,   s.trendingWindow),
      p.setBool  (_kIncludeAdult,     s.includeAdult),
      p.setString(_kLanguage,         s.language),
      p.setBool  (_kAutoLoad,         s.autoLoadNextBatch),
      p.setBool  (_kHideUnreleased,   s.hideUnreleased),
      p.setString(_kThemeMode,        s.themeMode),
      p.setString(_kAccentColor,      s.accentColor),
      p.setString(_kDefaultViewMode,  s.defaultViewMode),
      p.setInt   (_kStackedCards,     s.stackedCards),
      p.setInt   (_kGridColumns,      s.gridColumns),
      p.setInt   (_kCardCornerRadius, s.cardCornerRadius),
      p.setString(_kPosterQuality,    s.posterQuality),
      p.setBool  (_kShowBackdrop,     s.showBackdropOnCard),
      p.setBool  (_kShowSynopsis,     s.showSynopsis),
      p.setBool  (_kShowRating,       s.showRating),
      p.setBool  (_kShowYear,         s.showYear),
      p.setBool  (_kShowGridInfo,     s.showGridTileInfo),
      p.setBool  (_kShowSwipeHint,    s.showSwipeHint),
      p.setBool  (_kConfirmBeforeAdd, s.confirmBeforeAdd),
      p.setBool  (_kManualRelease,    s.manualReleaseSelection),
      p.setBool  (_kSmartAutoGrab,   s.enableSmartAutoGrab),
      p.setInt   (_kSmartMinSeeders, s.smartAutoGrabMinSeeders),
      p.setInt   (_kRequestTimeout,   s.requestTimeout),
    ]);
  }

  // ── Reset ──────────────────────────────────────────────────────────────────

  /// Wipes all persisted preferences and resets the in-memory cache to defaults.
  ///
  /// Called by the "Reset All Settings" button in [SettingsScreen].
  /// The calling screen is responsible for navigating back to the root route.
  static Future<void> resetAll() async {
    final p = await SharedPreferences.getInstance();
    await p.clear();
    _cache = const AppSettings();
    notifier.value = _cache;
  }

  // ── Export ─────────────────────────────────────────────────────────────────

  /// Serialises the current settings to a pretty-printed JSON string.
  ///
  /// API keys are replaced with "*** redacted ***" so the output is safe to
  /// copy-paste when filing bug reports or sharing configuration.
  static String exportJson() {
    final s = _cache;
    return const JsonEncoder.withIndent('  ').convert({
      'radarrUrl':              s.radarrUrl,
      'radarrApiKey':           '*** redacted ***',
      'tmdbApiKey':             '*** redacted ***',
      'rootFolderPath':         s.rootFolderPath,
      'monitored':              s.monitored,
      'searchForMovie':         s.searchForMovie,
      'minimumAvailability':    s.minimumAvailability,
      'qualityProfile1':        {'name': s.qualityProfile1.name, 'id': s.qualityProfile1.id},
      'qualityProfile2':        {'name': s.qualityProfile2.name, 'id': s.qualityProfile2.id},
      'enableThirdProfile':     s.enableThirdProfile,
      'qualityProfile3':        {'name': s.qualityProfile3.name, 'id': s.qualityProfile3.id},
      'trendingWindow':         s.trendingWindow,
      'includeAdult':           s.includeAdult,
      'language':               s.language,
      'autoLoadNextBatch':      s.autoLoadNextBatch,
      'hideUnreleased':         s.hideUnreleased,
      'themeMode':              s.themeMode,
      'accentColor':            '#${s.accentColor}',
      'defaultViewMode':        s.defaultViewMode,
      'stackedCards':           s.stackedCards,
      'gridColumns':            s.gridColumns,
      'cardCornerRadius':       s.cardCornerRadius,
      'posterQuality':          s.posterQuality,
      'showBackdropOnCard':     s.showBackdropOnCard,
      'showSynopsis':           s.showSynopsis,
      'showRating':             s.showRating,
      'showYear':               s.showYear,
      'showGridTileInfo':       s.showGridTileInfo,
      'showSwipeHint':          s.showSwipeHint,
      'confirmBeforeAdd':       s.confirmBeforeAdd,
      'manualReleaseSelection':  s.manualReleaseSelection,
      'enableSmartAutoGrab':     s.enableSmartAutoGrab,
      'smartAutoGrabMinSeeders': s.smartAutoGrabMinSeeders,
      'requestTimeout':          s.requestTimeout,
    });
  }

  // ── Private loader ─────────────────────────────────────────────────────────

  /// Reads every persisted key from shared_preferences and constructs an
  /// [AppSettings] instance. Missing keys fall back to the field defaults
  /// defined in the [AppSettings] constructor.
  static Future<AppSettings> _load() async {
    final p = await SharedPreferences.getInstance();
    return AppSettings(
      radarrUrl:           p.getString(_kRadarrUrl)        ?? '',
      radarrApiKey:        p.getString(_kRadarrApiKey)     ?? '',
      tmdbApiKey:          p.getString(_kTmdbApiKey)       ?? '',
      rootFolderPath:      p.getString(_kRootFolderPath)   ?? '/movies',
      monitored:           p.getBool  (_kMonitored)        ?? true,
      searchForMovie:      p.getBool  (_kSearchForMovie)   ?? true,
      minimumAvailability: p.getString(_kMinAvailability)  ?? 'released',
      qualityProfile1: QualityProfile(
        name: p.getString(_kQp1Name) ?? 'Highest Quality',
        id:   p.getInt   (_kQp1Id)   ?? 1,
      ),
      qualityProfile2: QualityProfile(
        name: p.getString(_kQp2Name) ?? 'Standard Quality',
        id:   p.getInt   (_kQp2Id)   ?? 2,
      ),
      enableThirdProfile:     p.getBool  (_kEnableQp3)        ?? false,
      qualityProfile3: QualityProfile(
        name: p.getString(_kQp3Name) ?? 'Low Quality',
        id:   p.getInt   (_kQp3Id)   ?? 3,
      ),
      trendingWindow:         p.getString(_kTrendingWindow)   ?? 'week',
      includeAdult:           p.getBool  (_kIncludeAdult)     ?? false,
      language:               p.getString(_kLanguage)         ?? 'en-US',
      autoLoadNextBatch:      p.getBool  (_kAutoLoad)         ?? true,
      hideUnreleased:         p.getBool  (_kHideUnreleased)   ?? false,
      themeMode:              p.getString(_kThemeMode)        ?? 'system',
      accentColor:            p.getString(_kAccentColor)      ?? 'E50914',
      defaultViewMode:        p.getString(_kDefaultViewMode)  ?? 'swipe',
      stackedCards:           p.getInt   (_kStackedCards)     ?? 3,
      gridColumns:            p.getInt   (_kGridColumns)      ?? 4,
      cardCornerRadius:       p.getInt   (_kCardCornerRadius) ?? 20,
      posterQuality:          p.getString(_kPosterQuality)    ?? 'w500',
      showBackdropOnCard:     p.getBool  (_kShowBackdrop)     ?? false,
      showSynopsis:           p.getBool  (_kShowSynopsis)     ?? true,
      showRating:             p.getBool  (_kShowRating)       ?? true,
      showYear:               p.getBool  (_kShowYear)         ?? true,
      showGridTileInfo:       p.getBool  (_kShowGridInfo)     ?? true,
      showSwipeHint:          p.getBool  (_kShowSwipeHint)    ?? true,
      confirmBeforeAdd:       p.getBool  (_kConfirmBeforeAdd) ?? false,
      manualReleaseSelection:  p.getBool  (_kManualRelease)    ?? false,
      enableSmartAutoGrab:     p.getBool  (_kSmartAutoGrab)   ?? true,
      smartAutoGrabMinSeeders: p.getInt   (_kSmartMinSeeders) ?? 5,
      requestTimeout:          p.getInt   (_kRequestTimeout)  ?? 15,
    );
  }
}
