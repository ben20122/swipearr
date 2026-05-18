// lib/widgets/quality_bottom_sheet.dart
//
// Modal bottom sheet for selecting a Radarr quality profile before adding a
// movie to the library.
//
// Two-source profile loading:
//   On open, the sheet immediately starts a background fetch of quality
//   profiles from Radarr via GET /api/v3/qualityprofile. While loading it
//   shows a spinner. If the fetch succeeds, the live profiles are shown with
//   a green "LIVE" badge. If it fails, the manually-configured fallback
//   profiles from Settings are shown with an amber "FALLBACK" badge plus an
//   inline error callout.
//
// Usage:
//   showModalBottomSheet(
//     context: context,
//     builder: (_) => QualityBottomSheet(
//       movie: movie,
//       onQualitySelected: (profileId) async { ... },
//     ),
//   );
//
// No-Radarr fallback:
//   When Radarr is not configured, the sheet renders [_NoRadarrSheet] instead
//   — a helpful prompt telling the user where to add their credentials.
//
// Optional confirmation:
//   When [AppSettings.confirmBeforeAdd] is enabled, the user sees a short
//   confirmation dialog naming the movie and the selected quality profile
//   before the add action is fired.

import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../models/movie.dart';
import '../models/app_settings.dart';
import '../models/radarr_models.dart';
import '../services/settings_service.dart';
import '../services/radarr_service.dart';

/// Modal bottom sheet that lets the user pick a Radarr quality profile before
/// a movie is added to the library.
///
/// Fires [onQualitySelected] with the chosen profile ID after the sheet closes,
/// so the caller owns the actual Radarr add logic.
class QualityBottomSheet extends StatefulWidget {
  /// The movie being added — used in the header and confirmation dialog.
  final Movie movie;

  /// Async callback invoked with the chosen quality profile ID.
  /// The sheet closes before calling this so the caller can show progress.
  final Future<void> Function(int qualityProfileId) onQualitySelected;

  const QualityBottomSheet({
    super.key,
    required this.movie,
    required this.onQualitySelected,
  });

  @override
  State<QualityBottomSheet> createState() => _QualityBottomSheetState();
}

class _QualityBottomSheetState extends State<QualityBottomSheet> {
  // ── State ──────────────────────────────────────────────────────────────────

  /// True while the onQualitySelected callback is running — disables tiles to
  /// prevent double-taps after the sheet begins closing.
  bool _isAdding = false;

  /// Quality profiles fetched live from Radarr.
  /// `null` before the fetch completes (or if Radarr is not configured).
  List<QualityProfile>? _liveProfiles;

  /// True while the profile fetch is in progress.
  bool _loadingProfiles = true;

  /// Error message from the profile fetch, if any.
  String? _profilesError;

  /// True when [_liveProfiles] was successfully populated from Radarr —
  /// controls whether to show the "LIVE" or "FALLBACK" source badge.
  bool _usedLiveProfiles = false;

  @override
  void initState() {
    super.initState();
    // Kick off the background profile fetch immediately on open.
    _fetchProfiles();
  }

  // ── Profile loading ────────────────────────────────────────────────────────

  /// Fetches quality profiles from Radarr and populates [_liveProfiles].
  ///
  /// On success: sets [_liveProfiles] and [_usedLiveProfiles] = true.
  /// On failure: sets [_profilesError]; the sheet then falls back to the
  /// profiles manually configured in Settings ([AppSettings.activeProfiles]).
  Future<void> _fetchProfiles() async {
    final s = SettingsService.current;
    if (!s.hasRadarrConfig) {
      // No Radarr configured — nothing to fetch.
      if (mounted) setState(() => _loadingProfiles = false);
      return;
    }

    try {
      final radarr = RadarrService(
        baseUrl: s.radarrUrl,
        apiKey:  s.radarrApiKey,
        timeout: Duration(seconds: s.requestTimeout),
      );
      final dynamic_ = await radarr.fetchQualityProfiles();
      if (!mounted) return;
      setState(() {
        // Map RadarrQualityProfile → QualityProfile (lighter model used in UI).
        _liveProfiles = dynamic_
            .map((p) => QualityProfile(id: p.id, name: p.name))
            .toList();
        _usedLiveProfiles = true;
        _loadingProfiles  = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // Strip "Exception: " prefix for a cleaner inline error message.
        _profilesError  = e.toString().replaceAll('Exception: ', '');
        _loadingProfiles = false;
      });
    }
  }

  /// The profiles list to display.
  ///
  /// Prefers live profiles from Radarr; falls back to Settings-configured
  /// profiles when the live fetch hasn't succeeded yet or has failed.
  List<QualityProfile> get _effectiveProfiles =>
      _liveProfiles ?? SettingsService.current.activeProfiles;

  // ── Actions ────────────────────────────────────────────────────────────────

  /// Called when the user taps a quality profile tile.
  ///
  /// Shows a confirmation dialog when [AppSettings.confirmBeforeAdd] is on,
  /// then closes the sheet and invokes [onQualitySelected].
  Future<void> _select(int profileId) async {
    // Guard against double-tap during the brief window before the sheet closes.
    if (_isAdding || _loadingProfiles) return;
    final s = SettingsService.current;

    if (s.confirmBeforeAdd) {
      final ok = await _confirm(profileId);
      if (!ok || !mounted) return;
    }

    setState(() => _isAdding = true);
    // Close the sheet before the async add so the UI feels responsive.
    if (mounted) Navigator.pop(context);
    await widget.onQualitySelected(profileId);
  }

  /// Displays the confirmation dialog for the selected [profileId].
  ///
  /// Returns `true` if the user confirmed, `false` if they cancelled.
  Future<bool> _confirm(int profileId) async {
    // Look up the profile name to show in the dialog body.
    final profile = _effectiveProfiles.firstWhere(
      (p) => p.id == profileId,
      orElse: () => QualityProfile(name: 'Profile $profileId', id: profileId),
    );
    final accent = Theme.of(context).colorScheme.primary;
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Confirm Add',
          style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
        ),
        // Rich-text body: "Add <Movie Title> to Radarr using the <Profile> quality profile?"
        content: RichText(
          text: TextSpan(
            style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.7),
                fontSize: 14,
                height: 1.5),
            children: [
              const TextSpan(text: 'Add '),
              TextSpan(
                text: widget.movie.title,
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.bold),
              ),
              const TextSpan(text: ' to Radarr using the '),
              TextSpan(
                text: profile.name,
                style: TextStyle(color: accent, fontWeight: FontWeight.w600),
              ),
              const TextSpan(text: ' quality profile?'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Add',
                style: TextStyle(color: accent, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    return result == true;
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final s = SettingsService.current;
    final isDark  = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark
        ? const Color(0xFF1E1E1E)
        : Theme.of(context).colorScheme.surface;

    // When Radarr isn't configured, show a guidance sheet instead.
    if (!s.hasRadarrConfig) {
      return _NoRadarrSheet(movie: widget.movie);
    }

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        22,
        14,
        22,
        // Extra bottom padding when the software keyboard is visible.
        22 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Drag handle ───────────────────────────────────────────────────
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey[600],
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 18),

          // ── Movie header (poster + title + year + rating) ─────────────────
          _buildHeader(context),
          const SizedBox(height: 20),

          // ── Profile section label + source badge ──────────────────────────
          Row(
            children: [
              Text(
                'SELECT QUALITY PROFILE',
                style: TextStyle(
                  color: Colors.grey[600],
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                ),
              ),
              const Spacer(),
              // Source indicator: LIVE (green) when we fetched from Radarr,
              // FALLBACK (amber) when we fell back to Settings profiles.
              if (_usedLiveProfiles)
                _LiveBadge()
              else if (_profilesError != null)
                _FallbackBadge(error: _profilesError!),
            ],
          ),
          const SizedBox(height: 10),

          // ── Profile list / loading spinner / error callout ────────────────
          _buildProfileList(context),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  /// Renders the profile list area in one of three states:
  ///   1. Loading spinner (while [_loadingProfiles] is true).
  ///   2. Error callout + fallback tiles (when fetch failed).
  ///   3. Profile tiles (normal case).
  Widget _buildProfileList(BuildContext context) {
    if (_loadingProfiles) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            CircularProgressIndicator(
              color: Theme.of(context).colorScheme.primary,
              strokeWidth: 2.5,
            ),
            const SizedBox(height: 14),
            Text(
              'Fetching profiles from Radarr…',
              style: TextStyle(color: Colors.grey[500], fontSize: 13),
            ),
          ],
        ),
      );
    }

    // Fetch failed and no live profiles — show fallback list with error note.
    if (_profilesError != null && _liveProfiles == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Amber warning callout explaining the fallback.
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.amber.withOpacity(0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.amber.withOpacity(0.3)),
            ),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded,
                    color: Colors.amber, size: 15),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Could not reach Radarr — showing fallback profiles.\n$_profilesError',
                    style: TextStyle(color: Colors.amber[200], fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
          // Fallback profile tiles below the warning.
          ..._renderTiles(context, _effectiveProfiles),
        ],
      );
    }

    // Normal case — render tappable profile tiles.
    return Column(children: _renderTiles(context, _effectiveProfiles));
  }

  /// Maps a list of [QualityProfile] objects to a list of [_ProfileTile] widgets.
  ///
  /// Each tile is assigned a colour from a fixed palette, cycling through it
  /// for long lists. The palette provides enough visual distinction that users
  /// can quickly differentiate profiles without relying on text alone.
  List<Widget> _renderTiles(
      BuildContext context, List<QualityProfile> profiles) {
    final colors = _profileColors();
    return profiles.asMap().entries.map((entry) {
      final color   = colors[entry.key % colors.length];
      final profile = entry.value;
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _ProfileTile(
          profile: profile,
          color:   color,
          enabled: !_isAdding,
          onTap:   () => _select(profile.id),
        ),
      );
    }).toList();
  }

  /// Builds the sheet header: movie thumbnail + title + year + rating +
  /// "Add to Radarr" label pill.
  Widget _buildHeader(BuildContext context) {
    final s = SettingsService.current;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Small poster thumbnail — 72×108px (3:4.5 aspect).
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: widget.movie.posterUrlForQuality(s.posterQuality).isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: widget.movie.posterUrlForQuality(s.posterQuality),
                  width: 72,
                  height: 108,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => _posterFallback(),
                )
              : _posterFallback(),
        ),
        const SizedBox(width: 14),
        // Movie metadata column.
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.movie.title,
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    height: 1.25),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              if (widget.movie.year != 'N/A')
                Text(widget.movie.year,
                    style: TextStyle(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withOpacity(0.5),
                        fontSize: 13)),
              if (widget.movie.ratingDisplay.isNotEmpty)
                Row(
                  children: [
                    const Icon(Icons.star_rounded,
                        size: 13, color: Color(0xFFFFD700)),
                    const SizedBox(width: 3),
                    Text(
                      widget.movie.ratingDisplay,
                      style: TextStyle(
                          color: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withOpacity(0.5),
                          fontSize: 13),
                    ),
                  ],
                ),
              const SizedBox(height: 10),
              // "Add to Radarr" label — accent-coloured pill.
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                      color: Theme.of(context).colorScheme.primary.withOpacity(0.3)),
                ),
                child: Text(
                  'Add to Radarr',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Grey box placeholder for when the poster image is unavailable.
  Widget _posterFallback() => Container(
        width: 72,
        height: 108,
        color: const Color(0xFF2A2A2A),
        child: const Icon(Icons.movie_rounded, color: Colors.grey, size: 28),
      );

  /// Fixed colour palette cycled across profile tiles.
  ///
  /// Six distinct hues cover most Radarr setups (1–4 profiles is typical).
  /// For larger lists the palette wraps, so profiles 7+ repeat colours from
  /// the start — acceptable given how rarely users have >6 quality profiles.
  static List<Color> _profileColors() => const [
        Color(0xFFE50914), // red
        Color(0xFF3A86FF), // blue
        Color(0xFF2EC4B6), // teal
        Color(0xFFFF9F1C), // amber
        Color(0xFF8338EC), // purple
        Color(0xFF06D6A0), // mint
      ];
}

// ── Live / Fallback source badges ─────────────────────────────────────────────

/// Green "LIVE" badge shown when quality profiles were fetched directly from
/// Radarr rather than from the local Settings fallback.
class _LiveBadge extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.greenAccent.withOpacity(0.12),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.greenAccent.withOpacity(0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.wifi_rounded, size: 10, color: Colors.greenAccent),
            SizedBox(width: 4),
            Text('LIVE',
                style: TextStyle(
                    color: Colors.greenAccent,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      );
}

/// Amber "FALLBACK" badge shown when the live Radarr fetch failed and the
/// sheet is showing manually-configured profiles from Settings.
class _FallbackBadge extends StatelessWidget {
  /// The error message from the failed fetch — not rendered in the badge itself
  /// but stored so callers can display it in the error callout.
  final String error;

  const _FallbackBadge({required this.error});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.amber.withOpacity(0.12),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.amber.withOpacity(0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.warning_amber_rounded, size: 10, color: Colors.amber),
            SizedBox(width: 4),
            Text('FALLBACK',
                style: TextStyle(
                    color: Colors.amber,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      );
}

// ── Profile tile ───────────────────────────────────────────────────────────────

/// Tappable tile representing a single Radarr quality profile.
///
/// Uses [Material] + [InkWell] for ripple feedback, with a coloured border and
/// a faint tinted background. The profile ID is shown in the icon area so
/// advanced users can cross-reference with Radarr's settings UI.
class _ProfileTile extends StatelessWidget {
  /// The quality profile this tile represents.
  final QualityProfile profile;

  /// Accent colour for border, background tint, and icon area.
  final Color color;

  /// When false (add in progress), the tile is non-interactive.
  final bool enabled;

  /// Called when the tile is tapped.
  final VoidCallback onTap;

  const _ProfileTile({
    required this.profile,
    required this.color,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(14),
        child: Ink(
          decoration: BoxDecoration(
            color: color.withOpacity(0.07),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withOpacity(0.35), width: 1.5),
          ),
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              // Profile ID badge — coloured box showing the Radarr profile ID.
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                  child: Text(
                    '#${profile.id}',
                    style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.bold,
                        fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              // Profile name.
              Expanded(
                child: Text(
                  profile.name,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600),
                ),
              ),
              // Chevron — visual affordance for tappability.
              Icon(Icons.chevron_right_rounded,
                  color: color.withOpacity(0.7), size: 22),
            ],
          ),
        ),
      ),
    );
  }
}

// ── No Radarr configured fallback ─────────────────────────────────────────────

/// Fallback sheet shown in place of [QualityBottomSheet] when Radarr is not
/// configured in Settings.
///
/// Explains which credentials are missing and directs the user to the
/// Settings screen to fix it.
class _NoRadarrSheet extends StatelessWidget {
  /// The movie the user was trying to add — shown in the description text.
  final Movie movie;

  const _NoRadarrSheet({required this.movie});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF1E1E1E)
            : Theme.of(context).colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
          22, 14, 22, 22 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Drag handle.
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
                color: Colors.grey[600],
                borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 28),

          // Cloud-off icon — conveys disconnection at a glance.
          const Icon(Icons.cloud_off_rounded, color: Colors.grey, size: 52),
          const SizedBox(height: 14),
          Text(
            'Radarr Not Configured',
            style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontSize: 18,
                fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            'To add "${movie.title}" you need to set a Radarr server URL and API key.',
            textAlign: TextAlign.center,
            style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5),
                fontSize: 13.5,
                height: 1.5),
          ),
          const SizedBox(height: 20),

          // Amber info callout with navigation hint.
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.amber.withOpacity(0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.withOpacity(0.25)),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded,
                    color: Colors.amber, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Go to the Settings screen (gear icon, top right) → Connection.',
                    style: TextStyle(color: Colors.amber[200], fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Dismiss button.
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Dismiss',
                  style: TextStyle(color: Colors.grey, fontSize: 15)),
            ),
          ),
        ],
      ),
    );
  }
}
