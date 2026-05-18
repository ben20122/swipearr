// lib/widgets/movie_card.dart
//
// Full-bleed movie card used in both the swiper deck and the search results grid.
//
// Visual structure (bottom-up Stack layers):
//   1. Background image — poster or backdrop, loaded via CachedNetworkImage.
//      Falls back to a [_Placeholder] widget when the URL is empty or the
//      network request fails.
//   2. Gradient overlay — a three-stop fade from transparent → black across
//      the bottom 300px so text is always legible regardless of image content.
//   3. Info overlay — title, release year chip, rating chip, and optional
//      synopsis pinned to the bottom-left corner.
//   4. Library status badge (optional) — a coloured pill in the top-left
//      corner indicating whether this movie is already in Radarr.
//
// Settings integration:
//   All display toggles (show year, show rating, show synopsis, use backdrop,
//   poster quality, corner radius) are read from [SettingsService.current] on
//   each build so live changes in Settings are reflected immediately.

import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../models/movie.dart';
import '../models/app_settings.dart';
import '../models/radarr_models.dart';
import '../services/settings_service.dart';

/// Full-bleed movie card with poster/backdrop, gradient, info overlay, and
/// optional Radarr library status badge.
///
/// Used as the card widget in [flutter_card_swiper] and as a grid tile in
/// the Search screen. Reads display preferences live from [SettingsService].
///
/// Example:
/// ```dart
/// MovieCard(
///   movie: movie,
///   libraryStatus: _libraryIndex[movie.id],
/// )
/// ```
class MovieCard extends StatelessWidget {
  /// The movie to display.
  final Movie movie;

  /// When non-null, shows a coloured badge indicating the movie's status in the
  /// Radarr library (Downloaded / Monitored / Unmonitored).
  final LibraryStatus? libraryStatus;

  const MovieCard({
    super.key,
    required this.movie,
    this.libraryStatus,
  });

  @override
  Widget build(BuildContext context) {
    final s = SettingsService.current;
    return ClipRRect(
      // Corner radius comes from user settings — 0 for square, up to ~20 for rounded.
      borderRadius: BorderRadius.circular(s.cardCornerRadius.toDouble()),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _buildImage(s),
          _buildGradient(),
          _buildInfo(s),
          // Only render the badge layer when the status is known.
          if (libraryStatus != null) _buildLibraryBadge(context, libraryStatus!),
        ],
      ),
    );
  }

  // ── Image ─────────────────────────────────────────────────────────────────

  /// Loads the poster (default) or backdrop (when setting is enabled) via
  /// [CachedNetworkImage] at the user's chosen quality level.
  ///
  /// Shows a spinner placeholder while the image downloads and falls back to
  /// [_Placeholder] on error or when no URL is available.
  Widget _buildImage(AppSettings s) {
    final String url;
    // Backdrop mode: use landscape image at the same quality token.
    if (s.showBackdropOnCard && movie.backdropPath != null) {
      url = movie.backdropUrlForQuality(s.posterQuality);
    } else {
      url = movie.posterUrlForQuality(s.posterQuality);
    }

    // No image available — render the title-only placeholder immediately.
    if (url.isEmpty) return _Placeholder(title: movie.title);

    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      // Loading state: dark background with a centred spinner.
      placeholder: (_, __) => Container(
        color: const Color(0xFF2A2A2A),
        child: const Center(
          child: CircularProgressIndicator(
              color: Color(0xFFE50914), strokeWidth: 2),
        ),
      ),
      errorWidget: (_, __, ___) => _Placeholder(title: movie.title),
    );
  }

  // ── Gradient ──────────────────────────────────────────────────────────────

  /// Semi-transparent black gradient covering the bottom 300px of the card.
  ///
  /// The three-stop definition (transparent → 60% black → 97% black) creates
  /// a smooth, cinematic vignette that keeps text readable on any background
  /// image without completely obscuring the poster art.
  Widget _buildGradient() {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      height: 300,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              Colors.black.withOpacity(0.6),
              Colors.black.withOpacity(0.97),
            ],
            stops: const [0.0, 0.5, 1.0],
          ),
        ),
      ),
    );
  }

  // ── Info overlay ──────────────────────────────────────────────────────────

  /// Text overlay pinned to the bottom of the card containing the title, meta
  /// chips (year, rating), and optionally the synopsis.
  ///
  /// Each element is guarded by the corresponding settings toggle, so users
  /// can build a minimal card (title only) or a rich card (title + all meta).
  Widget _buildInfo(AppSettings s) {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Movie title — bold, up to two lines, with a subtle drop shadow
            // for legibility on bright poster regions.
            Text(
              movie.title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.bold,
                height: 1.2,
                shadows: [Shadow(blurRadius: 8, color: Colors.black54)],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 6),

            // Meta chip row — year and/or rating, conditionally rendered.
            Row(
              children: [
                if (s.showYear && movie.year != 'N/A')
                  _Chip(label: movie.year, icon: Icons.calendar_today_rounded),
                if (s.showRating && movie.ratingDisplay.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  _Chip(
                    label: movie.ratingDisplay,
                    icon: Icons.star_rounded,
                    iconColor: const Color(0xFFFFD700), // gold star
                  ),
                ],
              ],
            ),

            // Synopsis — only shown if the setting is on and text is non-empty.
            if (s.showSynopsis && movie.overview?.isNotEmpty == true) ...[
              const SizedBox(height: 10),
              Text(
                movie.overview!,
                style: TextStyle(
                    color: Colors.grey[300], fontSize: 13.5, height: 1.45),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── Library status badge ──────────────────────────────────────────────────

  /// Renders a coloured pill badge in the top-left corner of the card showing
  /// whether this movie is already in the user's Radarr library.
  ///
  /// Badge colours:
  ///   Downloaded  → green  (file present, ready to watch)
  ///   Monitored   → blue   (in Radarr, awaiting a release)
  ///   Unmonitored → grey   (in Radarr but not being tracked)
  ///
  /// The Dart 3 switch expression with destructuring returns a typed record
  /// `(icon, color, label)` in a single expression without a mutable variable.
  Widget _buildLibraryBadge(BuildContext context, LibraryStatus status) {
    final (IconData icon, Color color, String label) = switch (status) {
      LibraryStatus.downloaded   => (Icons.check_circle_rounded,    const Color(0xFF43A047), 'Downloaded'),
      LibraryStatus.monitored    => (Icons.bookmark_rounded,         const Color(0xFF1E88E5), 'Monitored'),
      LibraryStatus.unmonitored  => (Icons.bookmark_border_rounded,  const Color(0xFF757575), 'Unmonitored'),
    };

    return Positioned(
      top: 14,
      left: 14,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          // 88% opacity keeps the badge readable while not completely masking
          // the poster underneath.
          color: color.withOpacity(0.88),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.4), blurRadius: 6)],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 13),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Chip widget ───────────────────────────────────────────────────────────────

/// Small frosted-glass pill chip used for the year and rating metadata.
///
/// The semi-transparent white background with a faint border sits cleanly
/// over both dark and light poster regions without a hard shadow.
class _Chip extends StatelessWidget {
  final String label;
  final IconData icon;

  /// Icon tint colour — defaults to white-70 for year; gold for star rating.
  final Color iconColor;

  const _Chip({
    required this.label,
    required this.icon,
    this.iconColor = Colors.white70,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.15)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: iconColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}

// ── Placeholder ───────────────────────────────────────────────────────────────

/// Fallback widget rendered when no poster/backdrop image is available.
///
/// Shows a dark grey background with a film reel icon and the movie title so
/// the user can still identify the card without any artwork.
class _Placeholder extends StatelessWidget {
  final String title;
  const _Placeholder({required this.title});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF2A2A2A),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.movie_rounded, size: 72, color: Colors.grey[700]),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Colors.grey[500],
                  fontSize: 18,
                  fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}
