// lib/models/movie.dart
//
// Core domain model representing a single movie returned by the TMDB API.
//
// TMDB returns large JSON payloads; this model cherry-picks the fields that
// Swipearr actually renders (title, poster, backdrop, overview, release date,
// vote average, genre IDs). Everything else is ignored at the parse boundary.
//
// Key design decisions:
//   • All fields except [id] and [title] are nullable — TMDB often omits them
//     for lesser-known titles (no poster, no overview, etc.).
//   • Image URLs are not stored directly; TMDB returns a path token (e.g.
//     "/abc123.jpg") that must be prefixed with a CDN base URL *and* a size
//     token. The [posterUrlForQuality] / [backdropUrlForQuality] methods handle
//     this so callers never have to build URLs themselves.
//   • The model is `const`-constructable and immutable — safe to pass around
//     without defensive copies.

/// Immutable value object representing one TMDB movie.
///
/// Construct via [Movie.fromJson] when parsing API responses.
class Movie {
  /// TMDB movie identifier — used as the stable key for library look-ups,
  /// deduplication, and as the `tmdbId` field when adding to Radarr.
  final int id;

  /// Localised title. Falls back to [original_title] when [title] is absent,
  /// and to `'Unknown'` when neither field is present in the JSON.
  final String title;

  /// TMDB path token for the portrait poster image (e.g. `"/abc123.jpg"`).
  /// `null` when TMDB hasn't indexed a poster for this title.
  final String? posterPath;

  /// TMDB path token for the landscape backdrop image.
  /// `null` for many older or low-profile titles.
  final String? backdropPath;

  /// Plot synopsis. Can be an empty string for unreleased movies.
  final String? overview;

  /// ISO-8601 date string in `"YYYY-MM-DD"` format (or just `"YYYY"`).
  /// Used only for extracting the four-digit release year.
  final String? releaseDate;

  /// TMDB audience score on a 0–10 scale.
  /// `null` means no votes have been cast yet.
  final double? voteAverage;

  /// List of TMDB genre IDs (e.g. `[28, 12]` = Action, Adventure).
  /// Currently stored for future genre-filtering features; not rendered yet.
  final List<int> genreIds;

  const Movie({
    required this.id,
    required this.title,
    this.posterPath,
    this.backdropPath,
    this.overview,
    this.releaseDate,
    this.voteAverage,
    this.genreIds = const [],
  });

  /// Parses a TMDB movie object from its raw JSON representation.
  ///
  /// Handles the common edge case where [title] is an empty string by
  /// falling back to [original_title] and then to `'Unknown'`.
  factory Movie.fromJson(Map<String, dynamic> json) {
    return Movie(
      id: json['id'] as int,
      // Prefer localised title; fall back to original title; last resort 'Unknown'.
      title: (json['title'] as String?)?.isNotEmpty == true
          ? json['title'] as String
          : (json['original_title'] as String?) ?? 'Unknown',
      posterPath:   json['poster_path']   as String?,
      backdropPath: json['backdrop_path'] as String?,
      overview:     json['overview']      as String?,
      releaseDate:  json['release_date']  as String?,
      // TMDB returns vote_average as a number; coerce to double defensively.
      voteAverage: (json['vote_average'] as num?)?.toDouble(),
      // genre_ids may be absent entirely on some endpoints (e.g. movie detail).
      genreIds: (json['genre_ids'] as List<dynamic>?)
              ?.map((e) => e as int)
              .toList() ??
          [],
    );
  }

  // ── Computed helpers ────────────────────────────────────────────────────────

  /// Four-digit release year extracted from [releaseDate].
  ///
  /// Returns `'N/A'` when the date is absent or malformed (fewer than 4 chars).
  String get year {
    if (releaseDate == null || releaseDate!.length < 4) return 'N/A';
    return releaseDate!.substring(0, 4);
  }

  /// Formatted rating string (one decimal place), e.g. `"8.4"`.
  ///
  /// Returns an empty string when [voteAverage] is absent or zero, so callers
  /// can test `.isNotEmpty` rather than doing a null check themselves.
  String get ratingDisplay => voteAverage != null && voteAverage! > 0
      ? voteAverage!.toStringAsFixed(1)
      : '';

  // ── Image URLs with configurable quality ────────────────────────────────────

  /// Builds a full TMDB image URL for the poster at the given [quality] size.
  ///
  /// [quality] is a TMDB size token: `'w342'`, `'w500'`, `'w780'`,
  /// `'original'`, etc. Larger tokens → better quality but slower loads.
  ///
  /// Returns an empty string when [posterPath] is null so callers can
  /// cheaply test `url.isEmpty` before constructing a [CachedNetworkImage].
  String posterUrlForQuality(String quality) => posterPath != null
      ? 'https://image.tmdb.org/t/p/$quality$posterPath'
      : '';

  /// Builds a full TMDB image URL for the backdrop at the given [quality] size.
  ///
  /// Same contract as [posterUrlForQuality] — returns `''` when null.
  String backdropUrlForQuality(String quality) => backdropPath != null
      ? 'https://image.tmdb.org/t/p/$quality$backdropPath'
      : '';

  /// Convenience poster URL at `w500` resolution — a good default for cards
  /// and thumbnails where high resolution isn't required.
  String get posterUrl => posterUrlForQuality('w500');
}
