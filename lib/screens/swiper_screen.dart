// lib/screens/swiper_screen.dart
//
// The Discover tab — the app's primary interaction surface.
//
// ── View modes ────────────────────────────────────────────────────────────────
//   Swipe mode  (default): Full-screen Tinder-style card stack.
//   Grid  mode  (toggle):  Poster grid for browsing all loaded movies at once.
//   The user can switch modes at any time via the toolbar button; both modes
//   share the same _movies list so no re-fetch is needed on switch.
//
// ── Data loading ──────────────────────────────────────────────────────────────
//   _initialize() runs two parallel tasks on first load:
//     1. _fetchCurrentBatch()   — TMDB trending movies (page 1)
//     2. _refreshLibraryIndex() — Radarr library map (badge enrichment)
//   A third async task _refreshDiskSpace() also runs at init and again after
//   every successful addMovie / grabRelease call.
//
//   Pre-loading: when the swiper is within 5 cards of the end, _preloadNextBatch()
//   fires in the background so the next page is ready instantly when needed.
//
// ── Add-movie flows ───────────────────────────────────────────────────────────
//   manualReleaseSelection = false, enableSmartAutoGrab = true (default):
//     Right swipe → smartAddAndSearch() fires in background →
//     "Scouring indexers…" SnackBar → grab best result → success SnackBar
//
//   manualReleaseSelection = false, enableSmartAutoGrab = false:
//     Right swipe → QualityBottomSheet → user picks profile → addMovie()
//
//   manualReleaseSelection = true (overrides Smart Auto-Grab):
//     Right swipe → InteractiveReleaseSheet → adds movie silently →
//     scans indexers → user picks a specific torrent → grabRelease()
//
// ── Library badges ────────────────────────────────────────────────────────────
//   _libraryIndex maps TMDB ID → LibraryStatus.
//   Passed into each MovieCard and _GridTile as the libraryStatus parameter.
//   Refreshed after every successful add so badges update without restarting.

import 'package:flutter/material.dart';
import 'package:flutter_card_swiper/flutter_card_swiper.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../models/movie.dart';
import '../models/radarr_models.dart';
import '../services/settings_service.dart';
import '../services/tmdb_service.dart';
import '../services/radarr_service.dart';
import '../widgets/movie_card.dart';
import '../widgets/quality_bottom_sheet.dart';
import '../widgets/interactive_release_sheet.dart';
import '../widgets/storage_health_bar.dart';

class SwiperScreen extends StatefulWidget {
  const SwiperScreen({super.key});

  @override
  State<SwiperScreen> createState() => _SwiperScreenState();
}

class _SwiperScreenState extends State<SwiperScreen> {
  // ── Swiper controller ──────────────────────────────────────────────────────
  /// Programmatic swipe trigger — used by the ❌ / ❤ action buttons.
  final _controller = CardSwiperController();

  // ── Service instances ──────────────────────────────────────────────────────
  // Re-created on each _initialize() call so timeout / credential changes
  // in Settings are picked up without needing a hot restart.
  TmdbService?   _tmdb;
  RadarrService? _radarr;

  // ── Movie data ─────────────────────────────────────────────────────────────
  /// Currently displayed movie list (shared between swipe and grid views).
  List<Movie> _movies = [];

  /// Pre-fetched next page — ready to swap in the moment the swiper ends,
  /// avoiding the flash of a loading spinner between pages.
  List<Movie>? _nextBatch;

  // ── Library enrichment ─────────────────────────────────────────────────────
  /// Map of TMDB movie ID → Radarr library status.
  /// Built in the background — missing entries simply mean no badge is shown.
  Map<int, LibraryStatus> _libraryIndex = {};

  // ── Disk space ─────────────────────────────────────────────────────────────
  /// Drive list from GET /api/v3/diskspace. Null until first fetch completes.
  /// Passed to [StorageHealthBar] which collapses when null.
  List<RadarrDiskSpace>? _diskSpaces;

  // ── State flags ────────────────────────────────────────────────────────────
  /// Key incremented every time the swiper card list is replaced, forcing
  /// flutter_card_swiper to rebuild from index 0 with the new list.
  int  _swiperKey       = 0;
  int  _fetchPage       = 1;
  bool _isLoading       = true;
  bool _isPreloading    = false;
  bool _isEnded         = false;
  bool _isFetchingMore  = false;
  String? _error;

  /// Tracks whether the grid or swipe view is currently active.
  late bool _isGridView;

  @override
  void initState() {
    super.initState();
    // Read default view mode from settings (user's preference persisted).
    _isGridView = SettingsService.current.defaultViewMode == 'grid';
    _initialize();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // ── Initialisation ─────────────────────────────────────────────────────────

  /// Full reset and re-fetch. Called on first load and when the user taps Retry.
  ///
  /// Runs [_fetchCurrentBatch] and [_refreshLibraryIndex] in parallel so the
  /// UI is ready as soon as possible — the library sync finishing ~100 ms later
  /// simply adds badges without a visible reload.
  Future<void> _initialize() async {
    setState(() {
      _isLoading      = true;
      _error          = null;
      _isEnded        = false;
      _isFetchingMore = false;
      _movies         = [];
      _nextBatch      = null;
      _fetchPage      = 1;
      _libraryIndex   = {};
    });

    final s = SettingsService.current;

    if (!s.hasTmdbConfig) {
      setState(() {
        _isLoading = false;
        _error     = 'TMDB API key not configured.\n'
            'Go to Settings → Connection to add it.';
      });
      return;
    }

    // Create fresh service instances so any timeout / URL change takes effect.
    _tmdb = TmdbService(
      apiKey:  s.tmdbApiKey,
      timeout: Duration(seconds: s.requestTimeout),
    );
    _radarr = s.hasRadarrConfig
        ? RadarrService(
            baseUrl: s.radarrUrl,
            apiKey:  s.radarrApiKey,
            timeout: Duration(seconds: s.requestTimeout),
          )
        : null;

    // Run TMDB fetch and Radarr library sync in parallel.
    // Neither blocks the other — if Radarr is offline, movies still load.
    await Future.wait([
      _fetchCurrentBatch(),
      _refreshLibraryIndex(),
      _refreshDiskSpace(),
    ]);
  }

  // ── TMDB fetches ───────────────────────────────────────────────────────────

  /// Fetches [_fetchPage] from the TMDB trending endpoint and populates [_movies].
  Future<void> _fetchCurrentBatch() async {
    try {
      final s      = SettingsService.current;
      final movies = await _tmdb!.fetchTrendingMovies(
        page:           _fetchPage,
        window:         s.trendingWindow,
        includeAdult:   s.includeAdult,
        language:       s.language,
        hideUnreleased: s.hideUnreleased,
      );
      if (!mounted) return;
      setState(() {
        _movies    = movies;
        _isLoading = false;
        _isEnded   = false;
        _swiperKey++;  // force CardSwiper to rebuild with the new list
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error     = e.toString().replaceAll('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  /// Silently pre-fetches the next TMDB page into [_nextBatch].
  ///
  /// Called when the swiper is within 5 cards of the end. If the pre-fetch
  /// succeeds, the transition to the next page is instant (no spinner).
  /// Failures are ignored — the inline fetch in [_onEnd] acts as fallback.
  Future<void> _preloadNextBatch() async {
    if (_isPreloading || _nextBatch != null) return;
    _isPreloading = true;
    try {
      final s = SettingsService.current;
      _nextBatch = await _tmdb!.fetchTrendingMovies(
        page:           _fetchPage + 1,
        window:         s.trendingWindow,
        includeAdult:   s.includeAdult,
        language:       s.language,
        hideUnreleased: s.hideUnreleased,
      );
    } catch (_) {
      // Failure is non-fatal — _onEnd will fetch inline instead.
    } finally {
      _isPreloading = false;
    }
  }

  /// Fetches [_fetchPage] inline (used when pre-load didn't complete in time).
  Future<void> _fetchMore() async {
    try {
      final s      = SettingsService.current;
      final movies = await _tmdb!.fetchTrendingMovies(
        page:           _fetchPage,
        window:         s.trendingWindow,
        includeAdult:   s.includeAdult,
        language:       s.language,
        hideUnreleased: s.hideUnreleased,
      );
      if (!mounted) return;
      setState(() {
        _movies         = movies;
        _isEnded        = false;
        _isFetchingMore = false;
        _swiperKey++;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isFetchingMore = false);
    }
  }

  // ── Radarr helpers ─────────────────────────────────────────────────────────

  /// Rebuilds [_libraryIndex] from the full Radarr movie library.
  ///
  /// Runs in background — failures are swallowed silently so that missing
  /// badges never block the main movie-browsing experience.
  Future<void> _refreshLibraryIndex() async {
    if (_radarr == null) return;
    try {
      final index = await _radarr!.fetchLibraryIndex();
      if (!mounted) return;
      setState(() => _libraryIndex = index);
    } catch (_) {
      // Non-fatal — badges simply won't appear.
    }
  }

  /// Refreshes [_diskSpaces] from GET /api/v3/diskspace.
  ///
  /// Called on init and after every successful add so the capacity bar
  /// reflects the latest free-space reading in near-real-time.
  Future<void> _refreshDiskSpace() async {
    if (_radarr == null) return;
    try {
      final spaces = await _radarr!.fetchDiskSpace();
      if (!mounted) return;
      setState(() => _diskSpaces = spaces);
    } catch (_) {
      // Non-fatal — bar stays hidden if data is unavailable.
    }
  }

  // ── Swipe callbacks ────────────────────────────────────────────────────────

  /// Fired by [CardSwiper] on every swipe gesture.
  ///
  /// [prevIndex]   = index of the card that just moved
  /// [currentIndex]= index of the new top card (null when deck is empty)
  /// [direction]   = left (skip) | right (add) | up | down
  bool _onSwipe(
      int prevIndex, int? currentIndex, CardSwiperDirection direction) {
    // Right swipe = user wants to add this movie.
    if (direction == CardSwiperDirection.right) {
      final movie = _movies[prevIndex];
      // Defer showing the bottom sheet to after the current frame so the
      // swipe animation completes visually before the sheet appears.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onRightSwipe(movie);
      });
    }

    // Pre-load the next page when 5 or fewer cards remain.
    if (currentIndex != null && _movies.length - currentIndex <= 5) {
      _preloadNextBatch();
    }
    return true; // returning false would cancel the swipe animation
  }

  /// Called when the card deck is exhausted.
  ///
  /// If [_nextBatch] is already ready (pre-loaded), swap it in immediately.
  /// Otherwise, either auto-fetch (if [autoLoadNextBatch] is on) or show the
  /// manual "Load More" button.
  void _onEnd() {
    if (_nextBatch != null && _nextBatch!.isNotEmpty) {
      // Pre-loaded batch is available — swap in with no loading spinner.
      _fetchPage++;
      setState(() {
        _movies    = _nextBatch!;
        _nextBatch = null;
        _isEnded   = false;
        _swiperKey++;
      });
    } else {
      _fetchPage++;
      final autoLoad = SettingsService.current.autoLoadNextBatch;
      if (autoLoad) {
        // Automatically fetch the next page in the background.
        setState(() { _isEnded = true; _isFetchingMore = true; });
        _fetchMore();
      } else {
        // Show the manual "Load More" button.
        setState(() => _isEnded = true);
      }
    }
  }

  // ── Right-swipe routing ────────────────────────────────────────────────────

  /// Dispatches a right-swipe event to the appropriate add-movie flow.
  ///
  /// Priority order:
  ///   1. [manualReleaseSelection] + Radarr configured → [InteractiveReleaseSheet]
  ///   2. [enableSmartAutoGrab]    + Radarr configured → [_runSmartGrab] (fire-and-forget)
  ///   3. Fallback                                     → [QualityBottomSheet]
  void _onRightSwipe(Movie movie) {
    final s = SettingsService.current;
    if (s.manualReleaseSelection && _radarr != null) {
      _showInteractiveReleaseSheet(movie);
    } else if (s.enableSmartAutoGrab && _radarr != null) {
      _runSmartGrab(movie);
    } else {
      _showQualitySheet(movie);
    }
  }

  /// Shows [QualityBottomSheet] — the standard profile-picker flow.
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

  /// Shows [InteractiveReleaseSheet] — the full torrent-picker flow.
  ///
  /// Passes the first fallback profile ID as the quality profile for the
  /// silent add call. The user picks the actual release file in the sheet.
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
        // After the movie is silently added, refresh both the library
        // status badges and the disk-space bar.
        onMovieAdded: () {
          _refreshLibraryIndex();
          _refreshDiskSpace();
        },
      ),
    );
  }

  // ── Standard add flow ──────────────────────────────────────────────────────

  /// Sends the add request to Radarr via the standard quality-profile path.
  /// Shows a success/error SnackBar and refreshes badges + disk space on success.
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
      // Refresh library badges and disk space bar so they reflect the new movie.
      _refreshLibraryIndex();
      _refreshDiskSpace();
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
  /// Calling [_executeSmartGrab] without `await` lets the swiper advance to
  /// the next card immediately while the background task scans indexers,
  /// picks the best healthy release, and sends it to the download client.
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
      _refreshLibraryIndex();
      _refreshDiskSpace();
    } on GrabTimeoutException {
      // The HTTP POST likely reached Radarr before timing out — treat as success.
      searchBar.close();
      messenger.showSnackBar(SnackBar(
        content:         Text('"${_clip(movie.title)}" sent to client (Timeout)'),
        backgroundColor: const Color(0xFF2E7D32),
      ));
      _refreshLibraryIndex();
      _refreshDiskSpace();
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
    return Column(
      children: [
        // ── Toolbar: swipe hint / grid toggle ─────────────────────────────
        _buildToolbar(),

        // ── Disk space bar (hidden when Radarr is not configured) ──────────
        StorageHealthBar(spaces: _diskSpaces),

        // ── Main content area ──────────────────────────────────────────────
        Expanded(child: _buildBody()),

        // ── Action buttons (swipe mode only, visible when cards are loaded) ─
        if (!_isLoading && !_isEnded && _movies.isNotEmpty &&
            _error == null && !_isGridView)
          _buildActionRow(),
      ],
    );
  }

  // ── Toolbar ────────────────────────────────────────────────────────────────

  Widget _buildToolbar() {
    final s  = SettingsService.current;
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          // Contextual hint text (left side).
          if (!_isGridView && s.showSwipeHint) ...[
            Icon(Icons.swipe_left_rounded, size: 15, color: Colors.grey[600]),
            const SizedBox(width: 5),
            Text(
              'Left to skip  •  Right to add',
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
          ] else if (_isGridView)
            Text(
              'Tap a movie to add it to Radarr',
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),

          const Spacer(),

          // View-mode toggle button (right side).
          GestureDetector(
            onTap: () => setState(() => _isGridView = !_isGridView),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color:        cs.surface,
                borderRadius: BorderRadius.circular(8),
                border:       Border.all(color: Theme.of(context).dividerColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _isGridView
                        ? Icons.view_carousel_rounded
                        : Icons.grid_view_rounded,
                    size:  16,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _isGridView ? 'Swipe' : 'Grid',
                    style: TextStyle(
                      color:      cs.primary,
                      fontSize:   12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Body dispatcher ────────────────────────────────────────────────────────

  Widget _buildBody() {
    if (_isLoading) {
      return Center(
        child: CircularProgressIndicator(
            color: Theme.of(context).colorScheme.primary),
      );
    }

    if (_error != null) {
      return _centeredState(
        icon:    Icons.cloud_off_rounded,
        message: _error!,
        action:  ElevatedButton(
          onPressed: _initialize,
          child: const Text('Retry'),
        ),
      );
    }

    if (_isEnded) {
      if (_isFetchingMore) {
        return _centeredState(
          icon:    Icons.hourglass_empty_rounded,
          message: 'Loading more movies…',
          action:  CircularProgressIndicator(
              color: Theme.of(context).colorScheme.primary),
        );
      }
      return _centeredState(
        icon:    Icons.movie_filter_rounded,
        message: "You've seen all of these!\nReady for the next batch?",
        action:  ElevatedButton.icon(
          onPressed: () {
            setState(() => _isFetchingMore = true);
            _fetchMore();
          },
          icon:  const Icon(Icons.refresh_rounded),
          label: const Text('Load More'),
        ),
      );
    }

    if (_movies.isEmpty) {
      return _centeredState(
        icon:    Icons.movie_filter_rounded,
        message: 'No trending movies found.',
        action:  ElevatedButton(
            onPressed: _initialize, child: const Text('Refresh')),
      );
    }

    return _isGridView ? _buildGrid() : _buildSwiper();
  }

  // ── Swipe view ─────────────────────────────────────────────────────────────

  Widget _buildSwiper() {
    final s = SettingsService.current;
    return CardSwiper(
      // ValueKey on _swiperKey forces a full rebuild when the movie list
      // is swapped (new page loaded), resetting the internal index to 0.
      key:                    ValueKey(_swiperKey),
      controller:             _controller,
      cardsCount:             _movies.length,
      onSwipe:                _onSwipe,
      onEnd:                  _onEnd,
      numberOfCardsDisplayed: s.stackedCards.clamp(1, 3),
      backCardOffset:         const Offset(0, 36),
      padding:                const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      cardBuilder: (_, index, __, ___) => MovieCard(
        movie:         _movies[index],
        // libraryStatus may be null if the background sync hasn't completed —
        // MovieCard omits the badge when null.
        libraryStatus: _libraryIndex[_movies[index].id],
      ),
    );
  }

  /// The ❌ skip and ❤ add buttons below the card stack.
  Widget _buildActionRow() {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, top: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _CircleButton(
            icon:  Icons.close_rounded,
            color: const Color(0xFFE53935),
            onTap: () => _controller.swipe(CardSwiperDirection.left),
          ),
          const SizedBox(width: 36),
          _CircleButton(
            icon:  Icons.favorite_rounded,
            color: cs.primary,
            onTap: () => _controller.swipe(CardSwiperDirection.right),
          ),
        ],
      ),
    );
  }

  // ── Grid view ──────────────────────────────────────────────────────────────

  Widget _buildGrid() {
    final s = SettingsService.current;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: s.gridColumns,
        childAspectRatio:  0.63,
        crossAxisSpacing:  10,
        mainAxisSpacing:   10,
      ),
      itemCount:   _movies.length,
      itemBuilder: (_, index) => _GridTile(
        movie:         _movies[index],
        libraryStatus: _libraryIndex[_movies[index].id],
        onTap:         () => _onRightSwipe(_movies[index]),
      ),
    );
  }

  // ── Shared helpers ─────────────────────────────────────────────────────────

  /// Renders a centred icon + message + action widget (used for loading,
  /// error, empty, and end-of-deck states).
  Widget _centeredState({
    required IconData icon,
    required String   message,
    required Widget   action,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 60, color: Colors.grey[600]),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey[500], fontSize: 15),
            ),
            const SizedBox(height: 20),
            action,
          ],
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Grid tile
// ══════════════════════════════════════════════════════════════════════════════

/// A single poster card in the grid view.
///
/// Mirrors the poster+overlay+badge layout of [MovieCard] but is optimised
/// for the compact grid format (no synopsis, smaller title text).
class _GridTile extends StatelessWidget {
  final Movie           movie;
  final LibraryStatus?  libraryStatus;
  final VoidCallback    onTap;

  const _GridTile({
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
            // ── Poster image ─────────────────────────────────────────────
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

            // ── Title / year / rating overlay (optional) ──────────────
            if (s.showGridTileInfo) ...[
              // Gradient scrim so text is legible over any poster colour.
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

            // ── "Add" button (top-right) ──────────────────────────────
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

/// A 22 px circular icon badge indicating the movie's Radarr library status.
///
/// Uses icons instead of text to stay legible at grid-tile scale.
/// The full pill badge variant is used on swipe cards in [MovieCard].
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

// ══════════════════════════════════════════════════════════════════════════════
// Circle action button — ❌ / ❤ below the card stack
// ══════════════════════════════════════════════════════════════════════════════

/// A circular icon button used for the programmatic skip / add actions.
class _CircleButton extends StatelessWidget {
  final IconData     icon;
  final Color        color;
  final VoidCallback onTap;

  const _CircleButton({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width:  60,
        height: 60,
        decoration: BoxDecoration(
          shape:  BoxShape.circle,
          color:  color.withOpacity(0.12),
          border: Border.all(color: color.withOpacity(0.6), width: 2),
        ),
        child: Icon(icon, color: color, size: 28),
      ),
    );
  }
}
