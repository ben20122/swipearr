// lib/models/app_settings.dart
//
// The canonical, immutable settings model for the entire application.
//
// Architecture:
//   • AppSettings is a pure value type — all fields are final.
//   • Changes are applied by calling copyWith(...) which returns a new instance.
//   • The live in-memory copy is held in SettingsService._cache and broadcast
//     via SettingsService.notifier (a ValueNotifier) so the MaterialApp can
//     rebuild its theme reactively.
//   • Persistence is handled exclusively by SettingsService (shared_preferences).

/// Represents the quality profile users can configure as a fallback option.
///
/// When Radarr is reachable, the real profiles are fetched live via
/// GET /api/v3/qualityprofile and these values serve only as a backup
/// for offline / unconfigured scenarios.
class QualityProfile {
  final String name;
  final int    id;

  const QualityProfile({required this.name, required this.id});

  QualityProfile copyWith({String? name, int? id}) =>
      QualityProfile(name: name ?? this.name, id: id ?? this.id);
}

/// Preset accent colours — a hex string + display name tuple.
typedef AccentPreset = ({String hex, String name});

/// Immutable snapshot of all user-configurable application settings.
///
/// Groups of settings mirror the sections in [SettingsScreen]:
///   Connection, Radarr Defaults, Quality Profiles, Discovery,
///   Appearance, Layout, Card Content, Behaviour, Advanced.
class AppSettings {
  // ── Connection ─────────────────────────────────────────────────────────────

  /// Base URL of the Radarr instance, e.g. "https://radarr.mydomain.com".
  final String radarrUrl;

  /// Radarr API key from Radarr → Settings → General → Security.
  final String radarrApiKey;

  /// TMDB v3 API key from themoviedb.org → Settings → API.
  final String tmdbApiKey;

  // ── Radarr defaults ────────────────────────────────────────────────────────

  /// Root folder Radarr will use when storing new movies (e.g. "/movies").
  final String rootFolderPath;

  /// Whether newly added movies are monitored for new releases by default.
  final bool monitored;

  /// Whether to trigger an immediate download search after adding a movie.
  /// Ignored when [manualReleaseSelection] is true (user picks the release).
  final bool searchForMovie;

  /// Minimum availability before Radarr considers a release downloadable.
  /// One of: 'announced' | 'inCinemas' | 'released' | 'preDB'.
  final String minimumAvailability;

  // ── Quality profiles (offline fallback) ───────────────────────────────────
  // When Radarr is reachable, all quality profiles are fetched live from
  // GET /api/v3/qualityprofile and shown in the add-movie sheet.
  // The values below are only used as a fallback when Radarr is offline.

  final QualityProfile qualityProfile1;
  final QualityProfile qualityProfile2;

  /// Whether a third fallback profile option is shown in Settings.
  final bool enableThirdProfile;
  final QualityProfile qualityProfile3;

  // ── Discovery ──────────────────────────────────────────────────────────────

  /// Trending time window sent to TMDB: 'week' or 'day'.
  final String trendingWindow;

  /// Whether to include adult-rated titles in TMDB results.
  final bool includeAdult;

  /// BCP-47 language tag sent to the TMDB API (e.g. 'en-US', 'fr-FR').
  /// Controls metadata language, synopsis text, and poster/backdrop locale.
  /// See [languagePresets] for supported values and [languageLabel] for display.
  final String language;

  /// Whether to automatically fetch the next TMDB page when the swiper ends.
  /// When false, a manual "Load More" button is shown instead.
  final bool autoLoadNextBatch;

  /// When true, movies with no physical/digital release date are removed from
  /// TMDB results client-side, preventing swiping on unreleased titles.
  final bool hideUnreleased;

  // ── Appearance ─────────────────────────────────────────────────────────────

  /// Theme brightness mode: 'system' | 'light' | 'dark'.
  final String themeMode;

  /// Accent colour as a 6-char hex string without '#', e.g. 'E50914'.
  /// Parsed in main.dart and applied to the MaterialApp theme.
  final String accentColor;

  // ── Layout ─────────────────────────────────────────────────────────────────

  /// Which tab opens by default: 'swipe' | 'grid'.
  final String defaultViewMode;

  /// How many stacked cards are visible behind the top card (1–3).
  final int stackedCards;

  /// Number of columns in the grid view (2–6).
  final int gridColumns;

  /// Corner radius applied to swipe cards and grid tiles in pixels (0–28).
  final int cardCornerRadius;

  // ── Card content ───────────────────────────────────────────────────────────

  /// TMDB image size token: 'w342' | 'w500' | 'w780' | 'original'.
  /// Passed to [Movie.posterUrlForQuality] and [Movie.backdropUrlForQuality].
  final String posterQuality;

  /// Whether to show the wide cinematic backdrop instead of the portrait
  /// poster on full-screen swipe cards.
  final bool showBackdropOnCard;

  /// Whether to show the synopsis on swipe cards.
  final bool showSynopsis;

  /// Whether to show the TMDB star rating on cards.
  final bool showRating;

  /// Whether to show the release year on cards.
  final bool showYear;

  /// Whether to render the title/year/rating overlay on grid tiles.
  /// Turn off for a clean bare-poster look.
  final bool showGridTileInfo;

  /// Whether to show the "Swipe left to skip · right to add" hint bar.
  final bool showSwipeHint;

  // ── Behaviour ──────────────────────────────────────────────────────────────

  /// Whether to show a confirmation dialog before sending the add request.
  final bool confirmBeforeAdd;

  /// When true, swiping right opens [InteractiveReleaseSheet] instead of
  /// [QualityBottomSheet]. The movie is added to Radarr with
  /// searchForMovie = false, then actual torrent files are shown so the
  /// user can pick a specific release.
  final bool manualReleaseSelection;

  /// When true (default), [RadarrService.smartAddAndSearch] is used for
  /// right-swipes whenever [manualReleaseSelection] is false.
  ///
  /// The algorithm (runs entirely in the background — UI is never blocked):
  ///   1. Adds the movie to Radarr with searchForMovie = false.
  ///   2. Scans all configured indexers via GET /api/v3/release.
  ///   3. Discards rejected releases and those below [smartAutoGrabMinSeeders].
  ///   4. Sorts survivors by seeders ↓, using preferred-indexer rank as tiebreaker.
  ///   5. Grabs the top result and sends it to the download client.
  ///   6. If nothing survives the filter, leaves the movie as Monitored/Missing.
  ///
  /// When false, the standard [QualityBottomSheet] is shown instead, and Radarr
  /// picks the release automatically (which may grab dead torrents).
  final bool enableSmartAutoGrab;

  /// Minimum seeder count a release must have to pass the Smart Auto-Grab filter.
  ///
  /// Releases with fewer seeders are discarded even when they match the quality
  /// profile. Default is 5 — a reasonable lower bound for a healthy swarm.
  /// Raise for guaranteed fast downloads; lower if your indexers are sparse.
  final int smartAutoGrabMinSeeders;

  // ── Advanced ───────────────────────────────────────────────────────────────

  /// Maximum wait time in seconds for TMDB and Radarr API calls.
  final int requestTimeout;

  // ── Constructor ────────────────────────────────────────────────────────────

  const AppSettings({
    this.radarrUrl                 = '',
    this.radarrApiKey              = '',
    this.tmdbApiKey                = '',
    this.rootFolderPath            = '/movies',
    this.monitored                 = true,
    this.searchForMovie            = true,
    this.minimumAvailability       = 'released',
    this.qualityProfile1           = const QualityProfile(name: 'Highest Quality', id: 1),
    this.qualityProfile2           = const QualityProfile(name: 'Standard Quality', id: 2),
    this.enableThirdProfile        = false,
    this.qualityProfile3           = const QualityProfile(name: 'Low Quality',      id: 3),
    this.trendingWindow            = 'week',
    this.includeAdult              = false,
    this.language                  = 'en-US',
    this.autoLoadNextBatch         = true,
    this.hideUnreleased            = false,
    this.themeMode                 = 'system',
    this.accentColor               = 'E50914',
    this.defaultViewMode           = 'swipe',
    this.stackedCards              = 3,
    this.gridColumns               = 4,
    this.cardCornerRadius          = 20,
    this.posterQuality             = 'w500',
    this.showBackdropOnCard        = false,
    this.showSynopsis              = true,
    this.showRating                = true,
    this.showYear                  = true,
    this.showGridTileInfo          = true,
    this.showSwipeHint             = true,
    this.confirmBeforeAdd          = false,
    this.manualReleaseSelection    = false,
    this.enableSmartAutoGrab       = true,
    this.smartAutoGrabMinSeeders   = 5,
    this.requestTimeout            = 15,
  });

  // ── Preset lists ───────────────────────────────────────────────────────────

  /// Seven accent colour presets shown in the colour-picker dialog.
  static const List<AccentPreset> accentPresets = [
    (hex: 'E50914', name: 'Crimson'),
    (hex: '3A86FF', name: 'Cobalt'),
    (hex: '8338EC', name: 'Violet'),
    (hex: '06D6A0', name: 'Emerald'),
    (hex: 'FB8500', name: 'Amber'),
    (hex: 'FF006E', name: 'Rose'),
    (hex: 'FFFFFF', name: 'White'),
  ];

  /// Eighteen common BCP-47 language presets shown in the language picker.
  ///
  /// The [bcp47] value is sent directly to the TMDB API as the `language`
  /// query parameter. The [label] is the human-readable display name.
  static const List<({String bcp47, String label})> languagePresets = [
    (bcp47: 'en-US', label: 'English (US)'),
    (bcp47: 'en-GB', label: 'English (UK)'),
    (bcp47: 'fr-FR', label: 'French'),
    (bcp47: 'de-DE', label: 'German'),
    (bcp47: 'es-ES', label: 'Spanish (Spain)'),
    (bcp47: 'es-MX', label: 'Spanish (Mexico)'),
    (bcp47: 'it-IT', label: 'Italian'),
    (bcp47: 'ja-JP', label: 'Japanese'),
    (bcp47: 'ko-KR', label: 'Korean'),
    (bcp47: 'pt-BR', label: 'Portuguese (Brazil)'),
    (bcp47: 'ru-RU', label: 'Russian'),
    (bcp47: 'zh-CN', label: 'Chinese (Simplified)'),
    (bcp47: 'zh-TW', label: 'Chinese (Traditional)'),
    (bcp47: 'nl-NL', label: 'Dutch'),
    (bcp47: 'pl-PL', label: 'Polish'),
    (bcp47: 'sv-SE', label: 'Swedish'),
    (bcp47: 'tr-TR', label: 'Turkish'),
    (bcp47: 'ar-SA', label: 'Arabic'),
  ];

  // ── Derived helpers ────────────────────────────────────────────────────────

  /// True when both Radarr URL and API key have been entered.
  bool get hasRadarrConfig => radarrUrl.isNotEmpty && radarrApiKey.isNotEmpty;

  /// True when the TMDB API key has been entered.
  bool get hasTmdbConfig   => tmdbApiKey.isNotEmpty;

  /// True when both Radarr and TMDB are configured (all features available).
  bool get isFullyConfigured => hasRadarrConfig && hasTmdbConfig;

  /// The list of fallback quality profiles to show when Radarr is offline.
  List<QualityProfile> get activeProfiles => enableThirdProfile
      ? [qualityProfile1, qualityProfile2, qualityProfile3]
      : [qualityProfile1, qualityProfile2];

  /// Human-readable label for the currently selected [language] BCP-47 tag.
  /// Falls back to the raw tag if it isn't in [languagePresets].
  String get languageLabel {
    final match = languagePresets.where((p) => p.bcp47 == language);
    return match.isNotEmpty ? match.first.label : language;
  }

  // ── copyWith ───────────────────────────────────────────────────────────────

  /// Returns a new [AppSettings] with the specified fields replaced.
  /// All other fields keep their current values.
  AppSettings copyWith({
    String?         radarrUrl,
    String?         radarrApiKey,
    String?         tmdbApiKey,
    String?         rootFolderPath,
    bool?           monitored,
    bool?           searchForMovie,
    String?         minimumAvailability,
    QualityProfile? qualityProfile1,
    QualityProfile? qualityProfile2,
    bool?           enableThirdProfile,
    QualityProfile? qualityProfile3,
    String?         trendingWindow,
    bool?           includeAdult,
    String?         language,
    bool?           autoLoadNextBatch,
    bool?           hideUnreleased,
    String?         themeMode,
    String?         accentColor,
    String?         defaultViewMode,
    int?            stackedCards,
    int?            gridColumns,
    int?            cardCornerRadius,
    String?         posterQuality,
    bool?           showBackdropOnCard,
    bool?           showSynopsis,
    bool?           showRating,
    bool?           showYear,
    bool?           showGridTileInfo,
    bool?           showSwipeHint,
    bool?           confirmBeforeAdd,
    bool?           manualReleaseSelection,
    bool?           enableSmartAutoGrab,
    int?            smartAutoGrabMinSeeders,
    int?            requestTimeout,
  }) =>
      AppSettings(
        radarrUrl:              radarrUrl              ?? this.radarrUrl,
        radarrApiKey:           radarrApiKey           ?? this.radarrApiKey,
        tmdbApiKey:             tmdbApiKey             ?? this.tmdbApiKey,
        rootFolderPath:         rootFolderPath         ?? this.rootFolderPath,
        monitored:              monitored              ?? this.monitored,
        searchForMovie:         searchForMovie         ?? this.searchForMovie,
        minimumAvailability:    minimumAvailability    ?? this.minimumAvailability,
        qualityProfile1:        qualityProfile1        ?? this.qualityProfile1,
        qualityProfile2:        qualityProfile2        ?? this.qualityProfile2,
        enableThirdProfile:     enableThirdProfile     ?? this.enableThirdProfile,
        qualityProfile3:        qualityProfile3        ?? this.qualityProfile3,
        trendingWindow:         trendingWindow         ?? this.trendingWindow,
        includeAdult:           includeAdult           ?? this.includeAdult,
        language:               language               ?? this.language,
        autoLoadNextBatch:      autoLoadNextBatch      ?? this.autoLoadNextBatch,
        hideUnreleased:         hideUnreleased         ?? this.hideUnreleased,
        themeMode:              themeMode              ?? this.themeMode,
        accentColor:            accentColor            ?? this.accentColor,
        defaultViewMode:        defaultViewMode        ?? this.defaultViewMode,
        stackedCards:           stackedCards           ?? this.stackedCards,
        gridColumns:            gridColumns            ?? this.gridColumns,
        cardCornerRadius:       cardCornerRadius       ?? this.cardCornerRadius,
        posterQuality:          posterQuality          ?? this.posterQuality,
        showBackdropOnCard:     showBackdropOnCard     ?? this.showBackdropOnCard,
        showSynopsis:           showSynopsis           ?? this.showSynopsis,
        showRating:             showRating             ?? this.showRating,
        showYear:               showYear               ?? this.showYear,
        showGridTileInfo:       showGridTileInfo       ?? this.showGridTileInfo,
        showSwipeHint:          showSwipeHint          ?? this.showSwipeHint,
        confirmBeforeAdd:       confirmBeforeAdd       ?? this.confirmBeforeAdd,
        manualReleaseSelection:  manualReleaseSelection  ?? this.manualReleaseSelection,
        enableSmartAutoGrab:     enableSmartAutoGrab     ?? this.enableSmartAutoGrab,
        smartAutoGrabMinSeeders: smartAutoGrabMinSeeders ?? this.smartAutoGrabMinSeeders,
        requestTimeout:          requestTimeout          ?? this.requestTimeout,
      );
}
