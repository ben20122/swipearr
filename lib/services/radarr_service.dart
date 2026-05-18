// lib/services/radarr_service.dart
//
// HTTP client for all Radarr v3 REST API operations.
//
// Every public method maps 1-to-1 with a Radarr API endpoint:
//
//   fetchQualityProfiles()      GET  /api/v3/qualityprofile
//   fetchLanguages()            GET  /api/v3/language
//   fetchLibraryIndex()         GET  /api/v3/movie
//   fetchRadarrIdByTmdbId()     GET  /api/v3/movie   (filtered lookup)
//   fetchReleases()             GET  /api/v3/release
//   fetchDiskSpace()            GET  /api/v3/diskspace
//   addMovie()                  POST /api/v3/movie   (returns void)
//   addMovieGetId()             POST /api/v3/movie   (returns Radarr ID)
//   grabRelease()               POST /api/v3/release

import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/movie.dart';
import '../models/radarr_models.dart';

/// Stateless HTTP client for the Radarr v3 API.
///
/// Construct a new instance per screen (passing the current [SettingsService]
/// values) so timeout and credential changes in Settings take effect
/// immediately without requiring a hot restart.
class RadarrService {
  /// Base URL of the Radarr instance, e.g. "https://radarr.mydomain.com".
  /// Must NOT have a trailing slash — [SettingsService.save] strips it.
  final String baseUrl;

  /// Radarr API key from Settings → General → Security.
  final String apiKey;

  /// Request timeout applied to all HTTP calls.
  /// Sourced from [AppSettings.requestTimeout].
  final Duration timeout;

  const RadarrService({
    required this.baseUrl,
    required this.apiKey,
    this.timeout = const Duration(seconds: 15),
  });

  // ── Shared header helper ───────────────────────────────────────────────────

  /// Standard request headers — every Radarr endpoint requires X-Api-Key.
  Map<String, String> get _headers => {'X-Api-Key': apiKey};

  // ── Quality profiles ───────────────────────────────────────────────────────

  /// Fetches all quality profiles configured in this Radarr instance.
  ///
  /// Used by [QualityBottomSheet] to show live profiles instead of the
  /// manually configured fallback values from [AppSettings].
  ///
  /// `GET /api/v3/qualityprofile`
  Future<List<RadarrQualityProfile>> fetchQualityProfiles() async {
    final uri      = Uri.parse('$baseUrl/api/v3/qualityprofile');
    final response = await http.get(uri, headers: _headers).timeout(timeout);
    _checkStatus(response);
    final list = jsonDecode(response.body) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(RadarrQualityProfile.fromJson)
        .toList();
  }

  // ── Languages ──────────────────────────────────────────────────────────────

  /// Fetches the language list from Radarr.
  ///
  /// Filters out the id = 0 "Unknown" entry which Radarr includes as a
  /// placeholder. Retained for future use (language-aware indexer filtering).
  ///
  /// `GET /api/v3/language`
  Future<List<RadarrLanguage>> fetchLanguages() async {
    final uri      = Uri.parse('$baseUrl/api/v3/language');
    final response = await http.get(uri, headers: _headers).timeout(timeout);
    _checkStatus(response);
    final list = jsonDecode(response.body) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(RadarrLanguage.fromJson)
        .where((l) => l.id != 0) // id 0 = "Unknown", not useful to display
        .toList();
  }

  // ── Library index ──────────────────────────────────────────────────────────

  /// Returns a `Map<tmdbId, LibraryStatus>` for every movie in the Radarr library.
  ///
  /// Fetched in the background on screen init (parallel with the TMDB fetch)
  /// and again after each successful [addMovie] call.  The resulting map drives
  /// the badge overlays on swipe cards and grid tiles for O(1) lookups.
  ///
  /// Failures are caught and swallowed by callers — missing badges are
  /// preferable to blocking the UI for an optional enrichment feature.
  ///
  /// `GET /api/v3/movie`
  Future<Map<int, LibraryStatus>> fetchLibraryIndex() async {
    final uri      = Uri.parse('$baseUrl/api/v3/movie');
    final response = await http.get(uri, headers: _headers).timeout(timeout);
    _checkStatus(response);
    final list = jsonDecode(response.body) as List<dynamic>;

    // Build the lookup map. tmdbId = 0 entries are skipped (data quality guard).
    final index = <int, LibraryStatus>{};
    for (final raw in list.whereType<Map<String, dynamic>>()) {
      final entry = RadarrLibraryEntry.fromJson(raw);
      if (entry.tmdbId > 0) index[entry.tmdbId] = entry.status;
    }
    return index;
  }

  /// Finds the Radarr internal movie ID for a given TMDB movie ID.
  ///
  /// Called by [addMovieGetId] when a 400 "already exists" response indicates
  /// the movie is already in the library — we need the Radarr ID to run the
  /// interactive release search on it.
  ///
  /// Throws if the movie cannot be found in the library.
  ///
  /// `GET /api/v3/movie`
  Future<int> fetchRadarrIdByTmdbId(int tmdbId) async {
    final uri      = Uri.parse('$baseUrl/api/v3/movie');
    final response = await http.get(uri, headers: _headers).timeout(timeout);
    _checkStatus(response);
    final list = jsonDecode(response.body) as List<dynamic>;

    for (final raw in list.whereType<Map<String, dynamic>>()) {
      if ((raw['tmdbId'] as int?) == tmdbId) {
        final id = raw['id'] as int?;
        if (id != null) return id;
      }
    }
    throw Exception('Movie not found in Radarr library after add attempt.');
  }

  // ── Interactive search ─────────────────────────────────────────────────────

  /// Performs an interactive release search for a specific Radarr movie.
  ///
  /// **Important**: [radarrMovieId] is the *Radarr* internal ID (from
  /// [addMovieGetId]), NOT the TMDB ID. Results include both accepted and
  /// rejected releases — callers should sort rejected entries to the bottom.
  ///
  /// This call can take 10–60 seconds depending on how many indexers are
  /// configured, so a 120-second timeout is used regardless of [timeout].
  ///
  /// `GET /api/v3/release?movieId={radarrMovieId}`
  Future<List<RadarrRelease>> fetchReleases(int radarrMovieId) async {
    final uri = Uri.parse('$baseUrl/api/v3/release?movieId=$radarrMovieId');
    // Interactive search scans all indexers — allow extra time.
    final response = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 120));
    _checkStatus(response);
    final list = jsonDecode(response.body) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(RadarrRelease.fromJson)
        .toList();
  }

  /// Sends a specific release to the configured download client.
  ///
  /// The full [RadarrRelease] object is re-posted verbatim (via [toJson])
  /// because Radarr v3 requires the exact ReleaseResource JSON it returned
  /// from the search — it cannot resolve a release from GUID alone.
  ///
  /// Uses a dedicated 45-second timeout (longer than the global [timeout])
  /// because Radarr must relay the grab to the download client before
  /// responding, which can take several seconds on slow LAN setups.
  ///
  /// If the response times out, throws [GrabTimeoutException] instead of a
  /// generic error. The POST payload has almost certainly arrived at Radarr
  /// by then — callers should treat this as a soft success (see
  /// [GrabTimeoutException] for the rationale).
  ///
  /// `POST /api/v3/release`
  Future<void> grabRelease(RadarrRelease release) async {
    final uri = Uri.parse('$baseUrl/api/v3/release');
    try {
      final response = await http
          .post(
            uri,
            headers: {..._headers, 'Content-Type': 'application/json'},
            body: jsonEncode(release.toJson()),
          )
          // 45 s — longer than the default timeout to accommodate slow
          // download-client handshakes while still capping runaway requests.
          .timeout(const Duration(seconds: 45));

      // Radarr returns 200 for a successful grab.
      if (response.statusCode == 200 || response.statusCode == 201) return;
      _checkStatus(response);
    } on TimeoutException {
      // The TCP response timed out, but the POST payload is very likely to
      // have been received and queued by Radarr — the server processes the
      // grab synchronously before sending a reply, so a timeout at this
      // stage almost always means "accepted, but reply got lost".
      // Surface as a typed exception so the UI can show a soft green banner
      // rather than a hard red error.
      throw const GrabTimeoutException();
    }
  }

  // ── Disk space ─────────────────────────────────────────────────────────────

  /// Returns disk space information for all drives Radarr is aware of.
  ///
  /// [StorageHealthBar] aggregates total free / total size across all entries
  /// and renders a colour-coded capacity bar. Fetched on screen init and
  /// refreshed after each successful [addMovie] / [grabRelease] call.
  ///
  /// `GET /api/v3/diskspace`
  Future<List<RadarrDiskSpace>> fetchDiskSpace() async {
    final uri      = Uri.parse('$baseUrl/api/v3/diskspace');
    final response = await http.get(uri, headers: _headers).timeout(timeout);
    _checkStatus(response);
    final list = jsonDecode(response.body) as List<dynamic>;
    return list
        .whereType<Map<String, dynamic>>()
        .map(RadarrDiskSpace.fromJson)
        .toList();
  }

  // ── Smart Auto-Grab ────────────────────────────────────────────────────────

  /// Ordered list of preferred indexer name substrings (lower index = higher
  /// priority). Case-insensitive partial matching is used, so "torrentgalaxy"
  /// matches "TorrentGalaxy (API)" and similar.
  ///
  /// Indexers not found in the list are ranked last and sorted purely by
  /// seeder count among themselves. Edit this list to reflect your own setup.
  static const _indexerPriority = [
    'torrentgalaxy',
    'yts',
    'btn',        // broadcasthe.net — private, very reliable
    'ptp',        // passthepopcorn — private, curated
    'hdb',        // hdbits — private, high quality
    'blutopia',
    'beyond-hd',
    'rarbg',
    '1337x',
    'nyaa',
  ];

  /// Returns the priority rank for [indexerName] (lower = more preferred).
  ///
  /// Performs a case-insensitive substring search against [_indexerPriority].
  /// Returns `_indexerPriority.length` for unknown indexers so they sort after
  /// all named ones.
  static int _indexerRank(String indexerName) {
    final lower = indexerName.toLowerCase();
    for (int i = 0; i < _indexerPriority.length; i++) {
      if (lower.contains(_indexerPriority[i])) return i;
    }
    return _indexerPriority.length; // unrecognised — sort last
  }

  /// Adds a movie to Radarr and automatically selects and grabs the healthiest
  /// available release, all without blocking the calling thread.
  ///
  /// **Algorithm**:
  ///   A. POST /api/v3/movie (searchForMovie: false) → obtain Radarr ID.
  ///      If the movie already exists, its existing Radarr ID is used.
  ///   B. GET /api/v3/release?movieId={id} — scan all configured indexers.
  ///      Uses the built-in 120-second timeout to accommodate slow indexers.
  ///   C. **Filter**: discard releases where `rejected == true` OR
  ///      `seeders < minSeeders`. This eliminates Radarr-rejected files and
  ///      dead/dying torrents before any download is attempted.
  ///   D. **Sort**: surviving releases are sorted by seeders descending.
  ///      When two releases share the same seeder count, [_indexerPriority]
  ///      breaks the tie (preferred indexer wins).
  ///   E. **Grab**: POST /api/v3/release with the top-ranked release.
  ///   F. **No results**: if the filter leaves nothing, return
  ///      [SmartGrabOutcome.noReleases] — the movie stays in Radarr as
  ///      Monitored/Missing and Radarr will keep trying on its own schedule.
  ///
  /// Throws on step A/B errors (network, auth). Step E timeout is surfaced as
  /// [GrabTimeoutException] (likely a soft success — payload reached Radarr).
  Future<SmartGrabOutcome> smartAddAndSearch(
    Movie movie,
    int qualityProfileId, {
    String rootFolderPath      = '/movies',
    bool   monitored           = true,
    String minimumAvailability = 'released',
    int    minSeeders          = 5,
  }) async {
    // ── Step A: Add movie (silently — no Radarr auto-search) ────────────────
    // addMovieGetId handles the "already exists" 400 case by falling back to
    // a library lookup, so we always get a valid Radarr ID to search against.
    final radarrId = await addMovieGetId(
      movie, qualityProfileId,
      rootFolderPath:      rootFolderPath,
      monitored:           monitored,
      minimumAvailability: minimumAvailability,
    );

    // ── Step B: Scan all indexers for releases (up to 120 s) ────────────────
    final releases = await fetchReleases(radarrId);

    // ── Step C: Filter — must pass Radarr's own checks AND seeder threshold ─
    final healthy = releases
        .where((r) => !r.rejected && r.seeders >= minSeeders)
        .toList();

    // ── Step F: Nothing survived — leave movie as Monitored/Missing ─────────
    if (healthy.isEmpty) return const SmartGrabOutcome.noReleases();

    // ── Step D: Sort — primary: seeders ↓, tiebreaker: indexer preference ──
    healthy.sort((a, b) {
      final seederCmp = b.seeders.compareTo(a.seeders);
      if (seederCmp != 0) return seederCmp;
      return _indexerRank(a.indexer).compareTo(_indexerRank(b.indexer));
    });

    // ── Step E: Grab the top-ranked release ──────────────────────────────────
    // grabRelease may throw GrabTimeoutException — callers should treat that
    // as a soft success (see GrabTimeoutException doc-comment).
    final best = healthy.first;
    await grabRelease(best);
    return SmartGrabOutcome.success(best.title);
  }

  // ── Add movie ──────────────────────────────────────────────────────────────

  /// Adds a movie to Radarr and optionally triggers an immediate search.
  ///
  /// Used by the standard [QualityBottomSheet] flow (when manual release
  /// selection is OFF). Does NOT return the Radarr ID — use [addMovieGetId]
  /// instead when you need the ID for a follow-up interactive search.
  ///
  /// `POST /api/v3/movie`
  Future<void> addMovie(
    Movie movie,
    int qualityProfileId, {
    String rootFolderPath         = '/movies',
    bool   monitored              = true,
    bool   searchForMovie         = true,
    String minimumAvailability    = 'released',
  }) async {
    final uri      = Uri.parse('$baseUrl/api/v3/movie');
    final response = await http
        .post(
          uri,
          headers: {..._headers, 'Content-Type': 'application/json'},
          body: jsonEncode(_buildMoviePayload(
            movie, qualityProfileId,
            rootFolderPath:      rootFolderPath,
            monitored:           monitored,
            searchForMovie:      searchForMovie,
            minimumAvailability: minimumAvailability,
          )),
        )
        .timeout(timeout);

    if (response.statusCode == 201 || response.statusCode == 200) return;
    _handleAddError(response, movie.title);
  }

  /// Adds a movie to Radarr with `searchForMovie = false` and returns the
  /// Radarr internal movie ID required for a follow-up interactive search.
  ///
  /// If the movie is already in the library (HTTP 400 "already exists"),
  /// this method silently looks up and returns the existing Radarr ID so
  /// the interactive search can still be performed.
  ///
  /// `POST /api/v3/movie`
  Future<int> addMovieGetId(
    Movie movie,
    int qualityProfileId, {
    String rootFolderPath         = '/movies',
    bool   monitored              = true,
    String minimumAvailability    = 'released',
  }) async {
    final uri      = Uri.parse('$baseUrl/api/v3/movie');
    final response = await http
        .post(
          uri,
          headers: {..._headers, 'Content-Type': 'application/json'},
          body: jsonEncode(_buildMoviePayload(
            movie, qualityProfileId,
            rootFolderPath:      rootFolderPath,
            monitored:           monitored,
            searchForMovie:      false, // interactive search handles the download
            minimumAvailability: minimumAvailability,
          )),
        )
        .timeout(timeout);

    if (response.statusCode == 201 || response.statusCode == 200) {
      // Parse the Radarr-assigned internal ID from the response body.
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['id'] as int;
    }

    if (response.statusCode == 400) {
      try {
        final body = jsonDecode(response.body);
        if (body is List && body.isNotEmpty) {
          final msg = (body.first['errorMessage'] as String?) ?? '';
          if (msg.toLowerCase().contains('already')) {
            // Movie is already in the Radarr library — look up its internal ID
            // so we can still run the interactive search against it.
            return await fetchRadarrIdByTmdbId(movie.id);
          }
          if (msg.isNotEmpty) throw Exception(msg);
        }
      } on FormatException {
        // Body wasn't valid JSON; fall through to the generic error below.
      }
    }

    if (response.statusCode == 401) {
      throw Exception('Invalid Radarr API key — please check Settings.');
    }
    throw Exception('Radarr returned HTTP ${response.statusCode}.');
  }

  // ── Private helpers ────────────────────────────────────────────────────────

  /// Builds the JSON payload for `POST /api/v3/movie`.
  Map<String, dynamic> _buildMoviePayload(
    Movie movie,
    int qualityProfileId, {
    required String rootFolderPath,
    required bool   monitored,
    required bool   searchForMovie,
    required String minimumAvailability,
  }) =>
      {
        'title':               movie.title,
        'qualityProfileId':    qualityProfileId,
        'tmdbId':              movie.id,
        'monitored':           monitored,
        'rootFolderPath':      rootFolderPath,
        'minimumAvailability': minimumAvailability,
        'addOptions':          {'searchForMovie': searchForMovie},
      };

  /// Parses a failed `POST /api/v3/movie` response and throws a descriptive
  /// exception. Handles the "already exists" 400 case with a user-friendly message.
  void _handleAddError(http.Response response, String movieTitle) {
    if (response.statusCode == 401) {
      throw Exception('Invalid Radarr API key — please check Settings.');
    }
    if (response.statusCode == 400) {
      try {
        final body = jsonDecode(response.body);
        if (body is List && body.isNotEmpty) {
          final msg = (body.first['errorMessage'] as String?) ?? '';
          if (msg.toLowerCase().contains('already')) {
            throw Exception('"$movieTitle" is already in your Radarr library.');
          }
          if (msg.isNotEmpty) throw Exception(msg);
        }
      } on FormatException {/* fall through */}
      throw Exception('Radarr rejected the request. Check your server settings.');
    }
    throw Exception('Radarr returned HTTP ${response.statusCode}.');
  }

  /// Throws a descriptive exception for non-200 GET responses.
  void _checkStatus(http.Response response) {
    if (response.statusCode == 401) {
      throw Exception('Invalid Radarr API key — please check Settings.');
    }
    if (response.statusCode != 200) {
      throw Exception('Radarr returned HTTP ${response.statusCode}.');
    }
  }
}

// ── Typed exception ────────────────────────────────────────────────────────────

// ── Smart-grab outcome ─────────────────────────────────────────────────────────

/// Describes the result returned by [RadarrService.smartAddAndSearch].
class SmartGrabOutcome {
  /// Whether a release was selected and sent to the download client.
  ///
  /// `true`  → [releaseName] is set; the client should be downloading.
  /// `false` → no release passed the seeder filter; movie is Monitored/Missing.
  final bool grabbed;

  /// The full release title that was grabbed (only set when [grabbed] is true).
  final String? releaseName;

  const SmartGrabOutcome._({required this.grabbed, this.releaseName});

  /// A healthy release was found and submitted to the download client.
  const SmartGrabOutcome.success(String releaseName)
      : this._(grabbed: true, releaseName: releaseName);

  /// No release met the seeder threshold — movie added as Monitored/Missing.
  const SmartGrabOutcome.noReleases() : this._(grabbed: false);
}

// ── Grab timeout exception ──────────────────────────────────────────────────────

/// Thrown by [RadarrService.grabRelease] when the HTTP response times out.
///
/// **Why green, not red?**
/// Radarr processes a grab request synchronously on the server side before
/// sending an HTTP reply — it contacts the download client, queues the
/// torrent/NZB, and only then flushes the TCP response. A timeout at 45 s
/// therefore almost always means:
///
///   1. The POST payload reached Radarr.
///   2. Radarr dispatched the grab to your download client.
///   3. The TCP response was delayed / dropped after the work was done.
///
/// Treating this as a hard failure causes false-alarm red banners and can
/// lead users to double-grab the same release. Callers should show a soft
/// green "Sent to client (Timeout)" message instead.
class GrabTimeoutException implements Exception {
  const GrabTimeoutException();
}
