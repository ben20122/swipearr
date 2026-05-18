// lib/screens/search_screen.dart
//
// The Search tab — lets users find any movie by title and add it to Radarr.
//
// ── Search flow ───────────────────────────────────────────────────────────────
//   User types → 450 ms debounce → TMDB search → results grid
//   Submitting the keyboard also fires the search immediately.
//
// ── Add-movie flows ───────────────────────────────────────────────────────────
//   manualReleaseSelection = false, enableSmartAutoGrab = true (default):
//     Tap tile → smartAddAndSearch() fires in background →
//     "Scouring indexers…" SnackBar → grab best result → success SnackBar
//
//   manualReleaseSelection = false, enableSmartAutoGrab = false:
//     Tap tile → QualityBottomSheet → user picks profile → addMovie()
//
//   manualReleaseSelection = true (overrides Smart Auto-Grab):
//     Tap tile → InteractiveReleaseSheet → silent add → indexer scan →
//     user picks a torrent → grabRelease()
//
// ── Library enrichment ────────────────────────────────────────────────────────
//   _libraryIndex is fetched once on screen init and refreshed after every
//   successful add so the search result tiles show up-to-date status dots.
//
// ── Disk space bar ────────────────────────────────────────────────────────────
//   _diskSpaces is fetched on init and refreshed after each add. The
//   StorageHealthBar widget collapses automatically when data is unavailable.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../models/movie.dart';
import '../models/radarr_models.dart';
import '../services/settings_service.dart';
import '../services/tmdb_service.dart';
import '../services/radarr_service.dart';
import '../widgets/quality_bottom_sheet.dart';
import '../widgets/interactive_release_sheet.dart';
import '../widgets/storage_health_bar.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  // ── Input controllers ──────────────────────────────────────────────────────
  final _searchCtrl = TextEditingController();
  final _focusNode  = FocusNode();

  // ── Service instances ──────────────────────────────────────────────────────
  TmdbService?   _tmdb;
  RadarrService? _radarr;

  // ── Result state ───────────────────────────────────────────────────────────
  List<Movie>              _results      = [];
  Map<int, LibraryStatus>  _libraryIndex = {};
  List<RadarrDiskSpace>?   _diskSpaces;

  bool    _isSearching = false;
  bool    _hasSearched = false;
  String? _error;

  /// Debounce timer — prevents a new API call on every individual keystroke.
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _initServices();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _focusNode.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  // ── Service setup ──────────────────────────────────────────────────────────

  /// Creates [TmdbService] and [RadarrService] instances from the current
  /// settings and fires background enrichment fetches.
  void _initServices() {
    final s = SettingsService.current;

    if (s.hasTmdbConfig) {
      _tmdb = TmdbService(
        apiKey:  s.tmdbApiKey,
        timeout: Duration(seconds: s.requestTimeout),
      );
    }

    if (s.hasRadarrConfig) {
      _radarr = RadarrService(
        baseUrl: s.radarrUrl,
        apiKey:  s.radarrApiKey,
        timeout: Duration(seconds: s.requestTimeout),
      );
      // Run both background fetches in parallel — neither blocks UI.
      _fetchLibraryIndex();
      _fetchDiskSpace();
    }
  }

  // ── Background enrichment ──────────────────────────────────────────────────

  /// Rebuilds [_libraryIndex] from the Radarr library.
  ///
  /// Called on init and after every successful add. Failures are silenced —
  /// status dots are an enhancement, not a critical feature.
  Future<void> _fetchLibraryIndex() async {
    if (_radarr == null) return;
    try {
      final index = await _radarr!.fetchLibraryIndex();
      if (!mounted) return;
      setState(() => _libraryIndex = index);
    } catch (_) {
      // Non-fatal — status dots won't appear.
    }
  }

  /// Refreshes [_diskSpaces] from GET /api/v3/diskspace.
  Future<void> _fetchDiskSpace() async {
    if (_radarr == null) return;
    try {
      final spaces = await _radarr!.fetchDiskSpace();
      if (!mounted) return;
      setState(() => _diskSpaces = spaces);
    } catch (_) {
      // Non-fatal — bar stays hidden.
    }
  }

  // ── Search ─────────────────────────────────────────────────────────────────

  /// Handles every keystroke. Debounces 450 ms before triggering a search so
  /// we don't hammer the TMDB API with every individual character typed.
  void _onQueryChanged(String value) {
    setState(() {}); // Rebuild to update the clear-button visibility.
    _debounce?.cancel();

    if (value.trim().isEmpty) {
      setState(() {
        _results     = [];
        _hasSearched = false;
        _error       = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 450), () => _search(value));
  }

  /// Fires an immediate TMDB search for [query].
  ///
  /// Also called directly when the user submits the keyboard (no debounce).
  Future<void> _search(String query) async {
    if (_tmdb == null) {
      setState(() {
        _error       = 'TMDB API key not configured.\n'
            'Go to Settings → Connection to add it.';
        _hasSearched = true;
        _isSearching = false;
      });
      return;
    }

    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _error       = null;
    });

    try {
      final s       = SettingsService.current;
      final results = await _tmdb!.searchMovies(
        query,
        includeAdult:   s.includeAdult,
        language:       s.language,
        hideUnreleased: s.hideUnreleased,
      );
      if (!mounted) return;
      setState(() {
        _results     = results;
        _isSearching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error       = e.toString().replaceAll('Exception: ', '');
        _isSearching = false;
      });
    }
  }

  // ── Add-movie routing ──────────────────────────────────────────────────────

  /// Dispatches to the appropriate add-movie flow based on settings.
  ///
  /// Priority order:
  ///   1. [manualReleaseSelection] + Radarr configured → [InteractiveReleaseSheet]
  ///   2. [enableSmartAutoGrab]    + Radarr configured → [_runSmartGrab] (fire-and-forget)
  ///   3. Fallback                                     → [QualityBottomSheet]
  void _onTileAdd(Movie movie) {
    final s = SettingsService.current;
    if (s.manualReleaseSelection && _radarr != null) {
      _showInteractiveReleaseSheet(movie);
    } else if (s.enableSmartAutoGrab && _radarr != null) {
      _runSmartGrab(movie);
    } else {
      _showQualitySheet(movie);
    }
  }

  /// Shows [QualityBottomSheet] — standard profile-picker flow.
  void _showQualitySheet(Movie movie) {
    showModalBottomSheet(
      context:           context,
      backgroundColor:   Colors.transparent,
      isScrollControlled: true,
      builder: (_) => QualityBottomSheet(
        movie:            movie,
        onQualitySelected: (profileId) => _addToRadarr(movie, profileId),
      ),
    );
  }

  /// Shows [InteractiveReleaseSheet] — full torrent-picker flow.
  void _showInteractiveReleaseSheet(Movie movie) {
    final s = SettingsService.current;
    showModalBottomSheet(
      context:           context,
      backgroundColor:   Colors.transparent,
      isScrollControlled: true,
      builder: (_) => InteractiveReleaseSheet(
        movie:            movie,
        radarr:           _radarr!,
        qualityProfileId: s.qualityProfile1.id,
        onMovieAdded: () {
          _fetchLibraryIndex();
          _fetchDiskSpace();
        },
      ),
    );
  }

  // ── Standard add ──────────────────────────────────────────────────────────

  /// Sends the add request to Radarr and refreshes enrichment data on success.
  Future<void> _addToRadarr(Movie movie, int profileId) async {
    if (_radarr == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:         Text('Radarr not configured. Go to Settings → Connection.'),
          backgroundColor: Color(0xFF7A0000),
        ),
      );
      return;
    }

    final s = SettingsService.current;
    try {
      await _radarr!.addMovie(
        movie,
        profileId,
        rootFolderPath:      s.rootFolderPath,
        monitored:           s.monitored,
        searchForMovie:      s.searchForMovie,
        minimumAvailability: s.minimumAvailability,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:         Text('"${movie.title}" added to Radarr!'),
          backgroundColor: const Color(0xFF2E7D32),
        ),
      );
      // Refresh badges and disk-space bar to reflect the newly added movie.
      _fetchLibraryIndex();
      _fetchDiskSpace();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:         Text(e.toString().replaceAll('Exception: ', '')),
          backgroundColor: Colors.red[800],
        ),
      );
    }
  }

  // ── Smart Auto-Grab ────────────────────────────────────────────────────────

  /// Fire-and-forget entry point for Smart Auto-Grab.
  ///
  /// Calling [_executeSmartGrab] without `await` returns immediately so the
  /// search screen stays responsive while the background task scans indexers
  /// and grabs the best healthy release.
  void _runSmartGrab(Movie movie) {
    if (_radarr == null) return;
    _executeSmartGrab(movie); // intentionally not awaited
  }

  /// Background implementation of Smart Auto-Grab.
  ///
  /// Steps:
  ///   1. Captures [ScaffoldMessenger] *before* the first `await` so it
  ///      remains valid across widget rebuilds.
  ///   2. Shows an immediate blue "Scouring indexers…" SnackBar with a
  ///      spinner (120 s duration so it stays alive during indexer scan).
  ///   3. Calls [RadarrService.smartAddAndSearch] in the background.
  ///   4. On [SmartGrabOutcome.grabbed]: shows green "downloading!" SnackBar.
  ///      On [SmartGrabOutcome.noReleases]: shows neutral "added to Wanted" bar.
  ///      On [GrabTimeoutException]: shows green "sent to client (Timeout)" bar.
  ///      On other errors: shows red error bar.
  ///   5. Refreshes library badges and disk-space bar on any non-error outcome.
  Future<void> _executeSmartGrab(Movie movie) async {
    final s = SettingsService.current;
    // Capture before first await — context may be stale after async gaps.
    final messenger = ScaffoldMessenger.of(context);

    // Immediate non-blocking feedback while indexers are scanned.
    final searchBar = messenger.showSnackBar(SnackBar(
      content: Row(children: [
        const SizedBox(
          width: 16, height: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text('Scouring indexers for "${_clip(movie.title)}"…')),
      ]),
      duration:        const Duration(seconds: 120),
      backgroundColor: const Color(0xFF1565C0),
    ));

    try {
      final outcome = await _radarr!.smartAddAndSearch(
        movie,
        s.qualityProfile1.id,
        rootFolderPath:      s.rootFolderPath,
        monitored:           s.monitored,
        minimumAvailability: s.minimumAvailability,
        minSeeders:          s.smartAutoGrabMinSeeders,
      );
      searchBar.close();
      if (outcome.grabbed) {
        messenger.showSnackBar(SnackBar(
          content:         Text('"${_clip(movie.title)}" downloading!'),
          backgroundColor: const Color(0xFF2E7D32),
        ));
      } else {
        messenger.showSnackBar(SnackBar(
          content: Text(
              'No healthy releases for "${_clip(movie.title)}" — added to Wanted.'),
          backgroundColor: const Color(0xFF37474F),
          duration:        const Duration(seconds: 6),
        ));
      }
      _fetchLibraryIndex();
      _fetchDiskSpace();
    } on GrabTimeoutException {
      // The HTTP POST likely reached Radarr before timing out — treat as success.
      searchBar.close();
      messenger.showSnackBar(SnackBar(
        content:         Text('"${_clip(movie.title)}" sent to client (Timeout)'),
        backgroundColor: const Color(0xFF2E7D32),
      ));
      _fetchLibraryIndex();
      _fetchDiskSpace();
    } catch (e) {
      searchBar.close();
      messenger.showSnackBar(SnackBar(
        content:         Text(e.toString().replaceAll('Exception: ', '')),
        backgroundColor: Colors.red[800],
      ));
    }
  }

  /// Truncates [s] to [max] characters, appending '…' when clipped.
  ///
  /// Keeps SnackBar titles short enough to fit on narrow phone screens.
  static String _clip(String s, [int max = 32]) =>
      s.length > max ? '${s.substring(0, max - 1)}…' : s;

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Search'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(58),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: _SearchBar(
              controller:  _searchCtrl,
              focusNode:   _focusNode,
              onChanged:   _onQueryChanged,
              onSubmitted: _search,
              onClear: () {
                _searchCtrl.clear();
                setState(() {
                  _results     = [];
                  _hasSearched = false;
                  _error       = null;
                });
                _focusNode.requestFocus();
              },
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          // Disk space bar — collapses when Radarr is not configured.
          StorageHealthBar(spaces: _diskSpaces),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  // ── Body states ────────────────────────────────────────────────────────────

  Widget _buildBody() {
    if (_isSearching) {
      return Center(
        child: CircularProgressIndicator(
            color: Theme.of(context).colorScheme.primary),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 52, color: Colors.grey[600]),
              const SizedBox(height: 14),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey[500], fontSize: 14),
              ),
            ],
          ),
        ),
      );
    }

    if (!_hasSearched) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_rounded, size: 64, color: Colors.grey[600]),
            const SizedBox(height: 14),
            Text(
              'Search any movie title',
              style: TextStyle(color: Colors.grey[500], fontSize: 15),
            ),
          ],
        ),
      );
    }

    if (_results.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sentiment_dissatisfied_rounded,
                size: 64, color: Colors.grey[600]),
            const SizedBox(height: 14),
            Text(
              'No results for "${_searchCtrl.text}"',
              style: TextStyle(color: Colors.grey[500], fontSize: 15),
            ),
          ],
        ),
      );
    }

    // ── Results grid ─────────────────────────────────────────────────────────
    final cols = SettingsService.current.gridColumns;
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount:    cols,
        childAspectRatio:  0.63,
        crossAxisSpacing:  10,
        mainAxisSpacing:   10,
      ),
      itemCount:   _results.length,
      itemBuilder: (_, index) => _SearchGridTile(
        movie:         _results[index],
        libraryStatus: _libraryIndex[_results[index].id],
        onTap:         () => _onTileAdd(_results[index]),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Search bar
// ══════════════════════════════════════════════════════════════════════════════

/// The themed text input shown in the AppBar bottom area.
///
/// Adapts fill / hint / icon colours to dark and light themes automatically.
class _SearchBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode             focusNode;
  final ValueChanged<String>  onChanged;
  final ValueChanged<String>  onSubmitted;
  final VoidCallback          onClear;

  const _SearchBar({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final cs      = Theme.of(context).colorScheme;
    final isDark  = Theme.of(context).brightness == Brightness.dark;
    final fill    = isDark ? const Color(0xFF252525) : const Color(0xFFF0F0F5);
    final hint    = isDark ? const Color(0xFF5A5A5A) : const Color(0xFFAAAAAA);
    final iconClr = isDark ? const Color(0xFF6B6B6B) : const Color(0xFFAAAAAA);

    return TextField(
      controller:       controller,
      focusNode:        focusNode,
      style:            TextStyle(color: cs.onSurface, fontSize: 15),
      textInputAction:  TextInputAction.search,
      onChanged:        onChanged,
      onSubmitted:      onSubmitted,
      decoration: InputDecoration(
        hintText:    'Search for a movie…',
        hintStyle:   TextStyle(color: hint),
        prefixIcon:  Icon(Icons.search_rounded, color: iconClr),
        suffixIcon: controller.text.isNotEmpty
            ? IconButton(
                icon:      Icon(Icons.clear_rounded, color: iconClr, size: 20),
                onPressed: onClear,
              )
            : null,
        filled:    true,
        fillColor: fill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide:   BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide:   BorderSide(color: cs.primary, width: 1.5),
        ),
        contentPadding:
            const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Search result grid tile
// ══════════════════════════════════════════════════════════════════════════════

/// A single search-result poster in the results grid.
///
/// Layout identical to the grid tile in [SwiperScreen._GridTile] — info
/// overlay respects [AppSettings.showGridTileInfo], and the library dot
/// appears when [libraryStatus] is non-null.
class _SearchGridTile extends StatelessWidget {
  final Movie           movie;
  final LibraryStatus?  libraryStatus;
  final VoidCallback    onTap;

  const _SearchGridTile({
    required this.movie,
    this.libraryStatus,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s        = SettingsService.current;
    final accent   = Theme.of(context).colorScheme.primary;
    final radius   = s.cardCornerRadius.toDouble();
    final imageUrl = movie.posterUrlForQuality(s.posterQuality);

    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // ── Poster ───────────────────────────────────────────────────
            imageUrl.isNotEmpty
                ? CachedNetworkImage(
                    imageUrl: imageUrl,
                    fit:      BoxFit.cover,
                    placeholder: (_, __) => Container(
                      color: const Color(0xFF2A2A2A),
                      child: const Center(
                        child: CircularProgressIndicator(
                            color: Color(0xFFE50914), strokeWidth: 2),
                      ),
                    ),
                    errorWidget: (_, __, ___) => _fallback(),
                  )
                : _fallback(),

            // ── Info overlay ─────────────────────────────────────────────
            if (s.showGridTileInfo) ...[
              Positioned(
                bottom: 0, left: 0, right: 0, height: 90,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin:  Alignment.topCenter,
                      end:    Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withOpacity(0.93),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 0, left: 0, right: 0,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        movie.title,
                        style: const TextStyle(
                          color:      Colors.white,
                          fontSize:   12.5,
                          fontWeight: FontWeight.w600,
                          height:     1.2,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (s.showYear && movie.year != 'N/A')
                        Text(movie.year,
                            style: const TextStyle(
                                color: Color(0xFF9E9E9E), fontSize: 11)),
                      if (s.showRating && movie.ratingDisplay.isNotEmpty)
                        Row(children: [
                          const Icon(Icons.star_rounded,
                              size: 11, color: Color(0xFFFFD700)),
                          const SizedBox(width: 2),
                          Text(movie.ratingDisplay,
                              style: const TextStyle(
                                  color: Color(0xFF9E9E9E), fontSize: 11)),
                        ]),
                    ],
                  ),
                ),
              ),
            ],

            // ── Library status dot (top-left) ─────────────────────────
            if (libraryStatus != null)
              Positioned(
                top: 6, left: 6,
                child: _LibraryDot(status: libraryStatus!),
              ),

            // ── Add badge (top-right) ─────────────────────────────────
            Positioned(
              top: 7, right: 7,
              child: Container(
                width:  26,
                height: 26,
                decoration: BoxDecoration(
                  color:  Colors.black.withOpacity(0.65),
                  shape:  BoxShape.circle,
                  border: Border.all(color: accent.withOpacity(0.6)),
                ),
                child: Icon(Icons.add_rounded, color: accent, size: 16),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fallback() => Container(
        color: const Color(0xFF2A2A2A),
        child: const Icon(Icons.movie_rounded, color: Colors.grey, size: 40),
      );
}

// ══════════════════════════════════════════════════════════════════════════════
// Library status dot — compact badge for grid tiles
// ══════════════════════════════════════════════════════════════════════════════

/// Mirrors the [_LibraryDot] in SwiperScreen — kept local so this file
/// compiles independently without cross-file private class references.
class _LibraryDot extends StatelessWidget {
  final LibraryStatus status;
  const _LibraryDot({required this.status});

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color) = switch (status) {
      LibraryStatus.downloaded  => (Icons.check_circle_rounded,   const Color(0xFF43A047)),
      LibraryStatus.monitored   => (Icons.bookmark_rounded,        const Color(0xFF1E88E5)),
      LibraryStatus.unmonitored => (Icons.bookmark_border_rounded, const Color(0xFF757575)),
    };
    return Container(
      width:  22,
      height: 22,
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.65),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, color: color, size: 14),
    );
  }
}
