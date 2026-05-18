// lib/widgets/interactive_release_sheet.dart
//
// Bottom sheet for the Manual Release Selection workflow.
//
// Shown instead of QualityBottomSheet when the user enables
// Settings → Behaviour → Manual Release Selection.
//
// ── Flow ─────────────────────────────────────────────────────────────────────
//
//   Phase 1 — addingMovie
//     POST /api/v3/movie (searchForMovie: false)
//     → Returns Radarr internal movie ID
//     → Calls onMovieAdded() so parent refreshes library index + disk bar
//
//   Phase 2 — fetchingReleases
//     GET /api/v3/release?movieId={id}
//     → Can take 10–60 s depending on number of configured indexers
//     → Sorts results: non-rejected (by seeders ↓) first, then rejected
//
//   Phase 3 — loaded
//     Scrollable ListView of release tiles
//     Tap → POST /api/v3/release (grab) → SnackBar → sheet dismisses
//
//   Error state  (any phase)
//     Shows error message + Retry button
//
// ── Key design decisions ──────────────────────────────────────────────────────
//   • The raw JSON from the GET is re-posted verbatim on grab because Radarr
//     v3 requires the full ReleaseResource object (not just the GUID).
//   • Rejected releases are shown dimmed rather than hidden so the user can
//     see WHY Radarr rejected them (helps with custom-format debugging).
//   • Indexer badge colour is deterministic from the indexer name hash so the
//     same indexer always renders the same colour across sessions.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../models/movie.dart';
import '../models/radarr_models.dart';
import '../services/radarr_service.dart';
import '../services/settings_service.dart';

/// Bottom sheet that implements Radarr's interactive release search workflow.
///
/// Handles its own two-phase API sequence (add → search) internally so the
/// calling screen stays clean. Dismiss at any point — the movie will remain
/// in Radarr (monitored but not yet downloading) if Phase 1 completed.
class InteractiveReleaseSheet extends StatefulWidget {
  /// The TMDB movie the user is trying to add.
  final Movie movie;

  /// An initialised [RadarrService] ready to make API calls.
  final RadarrService radarr;

  /// Quality profile ID used when silently adding the movie to Radarr.
  /// Defaults to the first active fallback profile from [AppSettings].
  final int qualityProfileId;

  /// Callback fired after Phase 1 succeeds (movie added to Radarr).
  /// Use this to trigger library-index and disk-space refreshes on the parent.
  final VoidCallback? onMovieAdded;

  const InteractiveReleaseSheet({
    super.key,
    required this.movie,
    required this.radarr,
    required this.qualityProfileId,
    this.onMovieAdded,
  });

  @override
  State<InteractiveReleaseSheet> createState() =>
      _InteractiveReleaseSheetState();
}

// ── Loading phase enum ────────────────────────────────────────────────────────

/// Drives what the body of the sheet renders at any given moment.
enum _Phase {
  /// Adding the movie to Radarr (POST /api/v3/movie).
  addingMovie,

  /// Scanning indexers for releases (GET /api/v3/release).
  fetchingReleases,

  /// Results are ready — show the scrollable list.
  loaded,

  /// A network or API error occurred — show error + retry.
  error,
}

// ── Sort method enum ──────────────────────────────────────────────────────────

/// Controls the sort order applied to the release list.
enum _SortMethod {
  /// Sort by seeder count descending — healthiest swarm first (default).
  seeders,

  /// Sort by file size descending — largest file first.
  sizeDesc,

  /// Sort by file size ascending — smallest file first.
  sizeAsc,
}

// ── State ─────────────────────────────────────────────────────────────────────

class _InteractiveReleaseSheetState extends State<InteractiveReleaseSheet> {
  _Phase _phase = _Phase.addingMovie;

  /// Raw release results from the API — unsorted.
  List<RadarrRelease>? _releases;

  /// Active sort order for the release list.
  _SortMethod _sortMethod = _SortMethod.seeders;

  /// Human-readable error message when [_phase] == [_Phase.error].
  String? _error;

  /// True while a grab request is in-flight (prevents double-taps).
  bool _isGrabbing = false;

  /// Drives the animated "..." suffix on the section label during loading.
  Timer? _dotTimer;
  int _dotCount = 1;

  @override
  void initState() {
    super.initState();
    _startDotAnimation();
    _startSearch();
  }

  @override
  void dispose() {
    _dotTimer?.cancel();
    super.dispose();
  }

  // ── Dot animation ──────────────────────────────────────────────────────────

  /// Fires every 500 ms to cycle the trailing dots (1 → 2 → 3 → 1 → …).
  void _startDotAnimation() {
    _dotTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      setState(() => _dotCount = (_dotCount % 3) + 1);
    });
  }

  // ── Two-phase search ───────────────────────────────────────────────────────

  /// Orchestrates the full add → search pipeline.
  ///
  /// Errors in either phase transition to [_Phase.error] with a message
  /// so the user can retry without closing the sheet.
  Future<void> _startSearch() async {
    final s = SettingsService.current;

    // ── Phase 1: Add movie to Radarr without triggering auto-search ──────────
    // We use addMovieGetId() rather than addMovie() because we need the
    // Radarr internal movie ID for the release search in Phase 2.
    int radarrId;
    try {
      radarrId = await widget.radarr.addMovieGetId(
        widget.movie,
        widget.qualityProfileId,
        rootFolderPath:      s.rootFolderPath,
        monitored:           s.monitored,
        minimumAvailability: s.minimumAvailability,
      );
      // Notify parent so it can refresh the library-status badge and disk bar.
      widget.onMovieAdded?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = e.toString().replaceAll('Exception: ', '');
      });
      return;
    }

    // ── Phase 2: Scan all configured indexers for release files ──────────────
    if (!mounted) return;
    setState(() => _phase = _Phase.fetchingReleases);

    try {
      final raw = await widget.radarr.fetchReleases(radarrId);
      if (!mounted) return;

      // Store the raw list — sort order is applied dynamically via
      // _sortedReleases so the user can switch without re-fetching.
      setState(() {
        _releases = raw;
        _phase    = _Phase.loaded;
      });
      _dotTimer?.cancel();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  // ── Sort ───────────────────────────────────────────────────────────────────

  /// Returns [_releases] sorted according to [_sortMethod].
  ///
  /// Rejected releases are always pushed to the bottom regardless of sort order
  /// so the user's attention stays on the actionable results.
  List<RadarrRelease> get _sortedReleases {
    if (_releases == null) return [];
    final list = List<RadarrRelease>.from(_releases!);
    switch (_sortMethod) {
      case _SortMethod.seeders:
        list.sort((a, b) {
          if (a.rejected != b.rejected) return a.rejected ? 1 : -1;
          return b.seeders.compareTo(a.seeders);
        });
      case _SortMethod.sizeDesc:
        list.sort((a, b) {
          if (a.rejected != b.rejected) return a.rejected ? 1 : -1;
          return b.size.compareTo(a.size);
        });
      case _SortMethod.sizeAsc:
        list.sort((a, b) {
          if (a.rejected != b.rejected) return a.rejected ? 1 : -1;
          return a.size.compareTo(b.size);
        });
    }
    return list;
  }

  // ── Grab action ────────────────────────────────────────────────────────────

  /// Sends the selected release to the Radarr download client.
  ///
  /// Three outcomes:
  ///   • Clean 200/201 — green SnackBar: "Grabbing …"
  ///   • [GrabTimeoutException] — green SnackBar: "Sent to client (Timeout)"
  ///     The sheet still closes because the grab almost certainly succeeded;
  ///     see [GrabTimeoutException] for the full rationale.
  ///   • Any other error — red SnackBar, sheet stays open so the user can
  ///     try a different release.
  Future<void> _grab(RadarrRelease release) async {
    if (_isGrabbing) return;
    setState(() => _isGrabbing = true);

    try {
      await widget.radarr.grabRelease(release);
      if (!mounted) return;
      // Capture the ScaffoldMessenger BEFORE Navigator.pop so it remains valid
      // after the sheet is removed from the widget tree.
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(
          content:         Text('Grabbing "${_trimTitle(release.title)}"'),
          backgroundColor: const Color(0xFF2E7D32),
        ),
      );
    } on GrabTimeoutException {
      // 45-second timeout elapsed — payload almost certainly reached Radarr.
      // Treat as a soft success: close the sheet and show a muted green banner.
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(
        const SnackBar(
          content:         Text('Sent to client (Timeout)'),
          backgroundColor: Color(0xFF2E7D32),
        ),
      );
    } catch (e) {
      // Genuine failure (network error, 4xx/5xx, etc.) — keep the sheet open
      // so the user can choose a different release without losing context.
      if (!mounted) return;
      setState(() => _isGrabbing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:         Text(e.toString().replaceAll('Exception: ', '')),
          backgroundColor: Colors.red[800],
        ),
      );
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isDark   = Theme.of(context).brightness == Brightness.dark;
    final sheetBg  = isDark
        ? const Color(0xFF1A1A1A)
        : Theme.of(context).colorScheme.surface;
    final maxHeight = MediaQuery.of(context).size.height * 0.90;

    return Container(
      // Cap at 90 % of screen height so the list scrolls within the sheet.
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color:        sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      // Push content above the software keyboard when it appears.
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        // mainAxisSize.min lets the sheet be short during loading and tall
        // when the full release list is displayed.
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Drag handle ────────────────────────────────────────────────
          const SizedBox(height: 12),
          Center(
            child: Container(
              width: 36, height: 4,
              decoration: BoxDecoration(
                color:        Colors.grey[700],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // ── Movie header ───────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child:   _buildHeader(context),
          ),
          const SizedBox(height: 14),

          // ── Divider ────────────────────────────────────────────────────
          Divider(height: 1, color: Colors.grey[800]),
          const SizedBox(height: 10),

          // ── Section label + release count ──────────────────────────────
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Text(
                  _sectionLabel,
                  style: TextStyle(
                    color:       Colors.grey[600],
                    fontSize:    11,
                    fontWeight:  FontWeight.w700,
                    letterSpacing: 1.0,
                  ),
                ),
                const Spacer(),
                if (_phase == _Phase.loaded && _releases != null)
                  _CountBadge(
                    total:     _releases!.length,
                    available: _releases!.where((r) => !r.rejected).length,
                  ),
              ],
            ),
          ),

          // ── Sort control (loaded state only) ───────────────────────────
          // Shown directly below the section label when results are ready.
          if (_phase == _Phase.loaded) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _SortBar(
                current:  _sortMethod,
                onSelect: (m) => setState(() => _sortMethod = m),
              ),
            ),
          ],
          const SizedBox(height: 10),

          // ── Body: loading / error / release list ───────────────────────
          // Flexible allows the release list to fill available vertical space
          // (up to maxHeight) while loading states stay compact.
          Flexible(child: _buildContent(context)),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  // ── Section label ─────────────────────────────────────────────────────────

  /// Text shown in the section header above the content area.
  String get _sectionLabel => switch (_phase) {
        _Phase.addingMovie      => 'ADDING TO RADARR…',
        _Phase.fetchingReleases => 'SCOURING INDEXERS${'.' * _dotCount}',
        _Phase.loaded           => 'AVAILABLE RELEASES',
        _Phase.error            => 'SEARCH ERROR',
      };

  // ── Content dispatcher ────────────────────────────────────────────────────

  Widget _buildContent(BuildContext context) => switch (_phase) {
        _Phase.addingMovie || _Phase.fetchingReleases => _buildLoading(context),
        _Phase.error  => _buildError(context),
        _Phase.loaded => _buildReleaseList(context),
      };

  // ── Loading state ─────────────────────────────────────────────────────────

  Widget _buildLoading(BuildContext context) {
    final cs       = Theme.of(context).colorScheme;
    final isPhase2 = _phase == _Phase.fetchingReleases;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: cs.primary, strokeWidth: 2.5),
          const SizedBox(height: 22),
          Text(
            isPhase2 ? 'Scouring indexers…' : 'Adding to Radarr…',
            style: TextStyle(
              color:      cs.onSurface,
              fontSize:   15,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (isPhase2) ...[
            const SizedBox(height: 8),
            Text(
              'This may take 10–30 seconds depending on\n'
              'how many indexers you have configured.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color:    cs.onSurface.withOpacity(0.5),
                fontSize: 12.5,
                height:   1.5,
              ),
            ),
            const SizedBox(height: 16),
            // Informational note: movie is already added even if user dismisses.
            Container(
              padding:    const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color:  Colors.blue.withOpacity(0.07),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.blue.withOpacity(0.2)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline_rounded,
                      size: 14, color: Colors.blueAccent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'The movie has been added to Radarr. '
                      'Dismiss to let Radarr monitor it automatically.',
                      style: TextStyle(
                          color:    Colors.blue[200],
                          fontSize: 11.5,
                          height:   1.4),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Error state ────────────────────────────────────────────────────────────

  Widget _buildError(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_rounded, color: Colors.grey, size: 48),
          const SizedBox(height: 14),
          Text(
            _error ?? 'An unknown error occurred.',
            textAlign: TextAlign.center,
            style: TextStyle(
                color:    cs.onSurface.withOpacity(0.6),
                fontSize: 13.5,
                height:   1.5),
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: () {
              setState(() {
                _phase    = _Phase.addingMovie;
                _error    = null;
                _releases = null;
              });
              _startDotAnimation();
              _startSearch();
            },
            icon:  const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  // ── Release list ───────────────────────────────────────────────────────────

  Widget _buildReleaseList(BuildContext context) {
    final releases = _sortedReleases;

    if (releases.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off_rounded, size: 48, color: Colors.grey[600]),
            const SizedBox(height: 14),
            Text(
              'No releases found for "${widget.movie.title}".\n'
              'Try again later or check your indexer configuration.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Colors.grey[500], fontSize: 13.5, height: 1.5),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding:     const EdgeInsets.fromLTRB(16, 0, 16, 16),
      itemCount:   releases.length,
      itemBuilder: (_, i) => _ReleaseTile(
        release:    releases[i],
        isGrabbing: _isGrabbing,
        onGrab:     () => _grab(releases[i]),
      ),
    );
  }

  // ── Movie header ───────────────────────────────────────────────────────────

  Widget _buildHeader(BuildContext context) {
    final s   = SettingsService.current;
    final cs  = Theme.of(context).colorScheme;
    final url = widget.movie.posterUrlForQuality(s.posterQuality);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Poster thumbnail
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: url.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: url,
                  width:    48,
                  height:   72,
                  fit:      BoxFit.cover,
                  errorWidget: (_, __, ___) => _posterFallback(),
                )
              : _posterFallback(),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.movie.title,
                style: TextStyle(
                  color:      cs.onSurface,
                  fontSize:   16,
                  fontWeight: FontWeight.bold,
                  height:     1.25,
                ),
                maxLines:        2,
                overflow:        TextOverflow.ellipsis,
              ),
              if (widget.movie.year != 'N/A') ...[
                const SizedBox(height: 2),
                Text(
                  widget.movie.year,
                  style: TextStyle(
                      color: cs.onSurface.withOpacity(0.45), fontSize: 12.5),
                ),
              ],
            ],
          ),
        ),
        // "INTERACTIVE" mode badge (top-right of header)
        Container(
          padding:    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color:  Colors.deepPurple.withOpacity(0.15),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.deepPurple.withOpacity(0.4)),
          ),
          child: const Text(
            'INTERACTIVE',
            style: TextStyle(
              color:       Colors.deepPurpleAccent,
              fontSize:    9,
              fontWeight:  FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ],
    );
  }

  Widget _posterFallback() => Container(
        width:  48,
        height: 72,
        color:  const Color(0xFF2A2A2A),
        child:  const Icon(Icons.movie_rounded, color: Colors.grey, size: 20),
      );

  // ── Helpers ────────────────────────────────────────────────────────────────

  /// Trims a long release title to at most 60 characters for the SnackBar.
  static String _trimTitle(String t) =>
      t.length > 60 ? '${t.substring(0, 57)}…' : t;
}

// ── Release tile ───────────────────────────────────────────────────────────────

/// A single row in the interactive release list.
///
/// Layout (top row):   [title — monospace, truncated]   [INDEXER BADGE]
/// Layout (bottom row): [SIZE] [QUALITY]       (spacer)  [↑ seeders  ↓ leechers]
///                                                          or [REJECTED: reason]
///
/// Rejected releases are shown at 40 % opacity so users can still read the
/// rejection reason, but they can't be tapped.
class _ReleaseTile extends StatelessWidget {
  final RadarrRelease release;

  /// True while a previous grab is in-flight — disables all tiles.
  final bool isGrabbing;
  final VoidCallback onGrab;

  const _ReleaseTile({
    required this.release,
    required this.isGrabbing,
    required this.onGrab,
  });

  @override
  Widget build(BuildContext context) {
    final isRejected = release.rejected;

    // Seeder health colouring: ≥10 = green, 1–9 = amber, 0 = red.
    final Color seederColor;
    if (release.seeders >= 10) {
      seederColor = const Color(0xFF43A047);
    } else if (release.seeders > 0) {
      seederColor = const Color(0xFFF9A825);
    } else {
      seederColor = const Color(0xFFD32F2F);
    }

    return Opacity(
      // Dim rejected releases so they're visually de-prioritised.
      opacity: isRejected ? 0.40 : 1.0,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            // Prevent tapping rejected releases or while another grab is running.
            onTap: (isRejected || isGrabbing) ? null : onGrab,
            borderRadius: BorderRadius.circular(11),
            child: Ink(
              decoration: BoxDecoration(
                color:        const Color(0xFF252525),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: isRejected
                      ? const Color(0xFF333333)
                      : const Color(0xFF3D3D3D),
                ),
              ),
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Row 1: release name + indexer badge ────────────────
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          release.title,
                          style: const TextStyle(
                            color:    Colors.white,
                            fontSize: 12,
                            height:   1.35,
                            // Monospace makes codec tags, resolution, and
                            // group names easier to read at a glance.
                            fontFamily: 'RobotoMono',
                            fontFamilyFallback: ['Courier New', 'monospace'],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Constrain the badge width so very long indexer names
                      // don't crowd out the release title.
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 110),
                        child: _IndexerBadge(indexer: release.indexer),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // ── Row 2: metadata + seeder/rejection info ────────────
                  Row(
                    children: [
                      _MetaChip(label: release.formattedSize),
                      const SizedBox(width: 6),
                      _MetaChip(label: release.qualityName),
                      const Spacer(),
                      if (isRejected)
                        // Show the first rejection reason inline.
                        _RejectedBadge(reason: release.rejections.firstOrNull)
                      else ...[
                        // Seeders
                        Icon(Icons.arrow_upward_rounded,
                            size: 11, color: seederColor),
                        const SizedBox(width: 2),
                        Text(
                          '${release.seeders}',
                          style: TextStyle(
                            color:      seederColor,
                            fontSize:   12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Leechers
                        Icon(Icons.arrow_downward_rounded,
                            size: 11, color: Colors.grey[600]),
                        const SizedBox(width: 2),
                        Text(
                          '${release.leechers}',
                          style: TextStyle(
                              color: Colors.grey[600], fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Indexer badge ──────────────────────────────────────────────────────────────

/// A coloured pill displaying the indexer name.
///
/// Colour is derived deterministically from the sum of the indexer string's
/// code units modulo the palette size, so the same indexer always gets the
/// same colour — no state needed.
class _IndexerBadge extends StatelessWidget {
  final String indexer;

  /// Eight distinct colours to cycle through — chosen for good contrast
  /// on both the dark tile background and each other.
  static const _palette = [
    Color(0xFF3A86FF), // blue
    Color(0xFF8338EC), // violet
    Color(0xFF2EC4B6), // teal
    Color(0xFFFF9F1C), // orange
    Color(0xFFFF006E), // pink
    Color(0xFF06D6A0), // green
    Color(0xFFFFBE0B), // yellow
    Color(0xFFFB5607), // deep-orange
  ];

  const _IndexerBadge({required this.indexer});

  Color get _color {
    // Deterministic hash: sum all char codes and wrap into palette bounds.
    final hash = indexer.codeUnits.fold(0, (acc, c) => acc + c);
    return _palette[hash % _palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final c = _color;
    return Container(
      padding:    const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color:        c.withOpacity(0.12),
        borderRadius: BorderRadius.circular(5),
        border:       Border.all(color: c.withOpacity(0.4)),
      ),
      child: Text(
        indexer,
        style: TextStyle(
            color: c, fontSize: 10, fontWeight: FontWeight.w600),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

// ── Metadata chip ──────────────────────────────────────────────────────────────

/// A small dark pill used for file size and quality labels.
class _MetaChip extends StatelessWidget {
  final String label;
  const _MetaChip({required this.label});

  @override
  Widget build(BuildContext context) => Container(
        padding:    const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color:        const Color(0xFF303030),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          label,
          style: const TextStyle(color: Color(0xFF9E9E9E), fontSize: 11),
        ),
      );
}

// ── Rejected badge ─────────────────────────────────────────────────────────────

/// A red pill that replaces the seeder/leecher counts for rejected releases.
/// Shows the first rejection reason if available.
class _RejectedBadge extends StatelessWidget {
  final String? reason;
  const _RejectedBadge({this.reason});

  @override
  Widget build(BuildContext context) {
    // Trim the reason so it doesn't overflow the tile.
    final label = reason != null
        ? 'REJECTED: ${reason!.length > 28 ? '${reason!.substring(0, 25)}…' : reason!}'
        : 'REJECTED';

    return Container(
      padding:    const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color:        Colors.red.withOpacity(0.12),
        borderRadius: BorderRadius.circular(5),
        border:       Border.all(color: Colors.red.withOpacity(0.3)),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color:      Colors.redAccent,
          fontSize:   10,
          fontWeight: FontWeight.w600,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

// ── Sort bar ───────────────────────────────────────────────────────────────────

/// A compact three-chip segmented control for choosing the release sort order.
///
/// Sits directly below the "AVAILABLE RELEASES" section label. The selected
/// chip is highlighted with the theme accent; unselected chips are muted.
class _SortBar extends StatelessWidget {
  final _SortMethod        current;
  final ValueChanged<_SortMethod> onSelect;

  const _SortBar({required this.current, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _SortChip(
          label:    '↑ Seeders',
          selected: current == _SortMethod.seeders,
          onTap:    () => onSelect(_SortMethod.seeders),
        ),
        const SizedBox(width: 6),
        _SortChip(
          label:    '⬇ Largest',
          selected: current == _SortMethod.sizeDesc,
          onTap:    () => onSelect(_SortMethod.sizeDesc),
        ),
        const SizedBox(width: 6),
        _SortChip(
          label:    '⬆ Smallest',
          selected: current == _SortMethod.sizeAsc,
          onTap:    () => onSelect(_SortMethod.sizeAsc),
        ),
      ],
    );
  }
}

/// A single selectable chip inside [_SortBar].
class _SortChip extends StatelessWidget {
  final String   label;
  final bool     selected;
  final VoidCallback onTap;

  const _SortChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding:    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color:  selected
              ? cs.primary.withOpacity(0.18)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected
                ? cs.primary.withOpacity(0.55)
                : Colors.grey.withOpacity(0.25),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color:      selected ? cs.primary : Colors.grey[500],
            fontSize:   10.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }
}

// ── Release count badge ────────────────────────────────────────────────────────

/// Shows "available/total" releases in the section header.
/// Helps the user quickly see how many non-rejected options they have.
class _CountBadge extends StatelessWidget {
  final int total;
  final int available;
  const _CountBadge({required this.total, required this.available});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding:    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color:        cs.primary.withOpacity(0.10),
        borderRadius: BorderRadius.circular(6),
        border:       Border.all(color: cs.primary.withOpacity(0.3)),
      ),
      child: Text(
        '$available / $total',
        style: TextStyle(
            color:      cs.primary,
            fontSize:   11,
            fontWeight: FontWeight.w700),
      ),
    );
  }
}
