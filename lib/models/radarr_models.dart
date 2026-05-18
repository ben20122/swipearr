// lib/models/radarr_models.dart
//
// All data types exchanged with the Radarr v3 REST API.
//
// ┌──────────────────────────────────────────────────────────────────────────┐
// │  Type                  Source endpoint               Used in             │
// ├──────────────────────────────────────────────────────────────────────────┤
// │  LibraryStatus         (derived)                     badge overlays      │
// │  RadarrQualityProfile  GET /api/v3/qualityprofile    QualityBottomSheet  │
// │  RadarrLanguage        GET /api/v3/language          (future use)        │
// │  RadarrLibraryEntry    GET /api/v3/movie             library sync        │
// │  RadarrRelease         GET /api/v3/release           InteractiveSearch   │
// │  RadarrDiskSpace       GET /api/v3/diskspace         StorageHealthBar    │
// └──────────────────────────────────────────────────────────────────────────┘

import 'dart:math';

// ── Library status ─────────────────────────────────────────────────────────────

/// Status of a TMDB movie cross-referenced against the Radarr library.
///
/// Derived during the background library sync in [RadarrService.fetchLibraryIndex].
/// Drives the badge overlays on swipe cards ([MovieCard]) and grid tiles.
enum LibraryStatus {
  /// A media file for this movie already exists on disk in Radarr.
  downloaded,

  /// Radarr is monitoring for a release but no file has been downloaded yet.
  monitored,

  /// The movie is in Radarr but monitoring has been turned off.
  unmonitored,
}

// ── Quality profile ────────────────────────────────────────────────────────────

/// A quality profile as returned by `GET /api/v3/qualityprofile`.
///
/// Used in [QualityBottomSheet] to list live options fetched directly
/// from the user's Radarr instance instead of relying on hardcoded IDs.
class RadarrQualityProfile {
  /// Radarr's internal numeric ID for this profile (used in POST /api/v3/movie).
  final int id;

  /// Human-readable name, e.g. "Ultra-HD Bluray" or "Any".
  final String name;

  const RadarrQualityProfile({required this.id, required this.name});

  factory RadarrQualityProfile.fromJson(Map<String, dynamic> json) =>
      RadarrQualityProfile(
        id:   json['id']   as int,
        name: (json['name'] as String?) ?? 'Profile ${json['id']}',
      );

  @override
  String toString() => '$name (#$id)';
}

// ── Language ───────────────────────────────────────────────────────────────────

/// A language entry from `GET /api/v3/language`.
///
/// Radarr uses numeric IDs for languages in its internal tracking.
/// The id = 0 entry ("Unknown") is filtered out by [RadarrService.fetchLanguages].
class RadarrLanguage {
  /// Radarr's internal numeric language ID.
  final int id;

  /// Display name, e.g. "English" or "French".
  final String name;

  const RadarrLanguage({required this.id, required this.name});

  factory RadarrLanguage.fromJson(Map<String, dynamic> json) => RadarrLanguage(
        id:   json['id']   as int,
        name: (json['name'] as String?) ?? 'Unknown',
      );
}

// ── Library entry ──────────────────────────────────────────────────────────────

/// Minimal projection of a Radarr library movie, parsed from `GET /api/v3/movie`.
///
/// Only the three fields needed to derive [LibraryStatus] are extracted from
/// the large JSON payload — the rest is discarded to keep memory usage low.
/// See [RadarrService.fetchLibraryIndex] for how this is aggregated into a
/// lookup map keyed by TMDB ID.
class RadarrLibraryEntry {
  /// TMDB movie ID — the primary key used for cross-referencing with TMDB results.
  final int tmdbId;

  /// Radarr's internal numeric ID for this library movie.
  /// Needed when performing an interactive release search on an existing movie.
  final int radarrId;

  /// Whether Radarr is actively monitoring this movie for new releases.
  final bool monitored;

  /// Whether a media file is already present on disk.
  final bool hasFile;

  const RadarrLibraryEntry({
    required this.tmdbId,
    required this.radarrId,
    required this.monitored,
    required this.hasFile,
  });

  factory RadarrLibraryEntry.fromJson(Map<String, dynamic> json) =>
      RadarrLibraryEntry(
        tmdbId:    (json['tmdbId'] as int?)  ?? 0,
        radarrId:  (json['id']     as int?)  ?? 0,
        monitored: (json['monitored'] as bool?) ?? false,
        hasFile:   (json['hasFile']   as bool?) ?? false,
      );

  /// Derives a [LibraryStatus] from the movie's current Radarr state.
  LibraryStatus get status {
    if (hasFile)   return LibraryStatus.downloaded;
    if (monitored) return LibraryStatus.monitored;
    return LibraryStatus.unmonitored;
  }
}

// ── Release (interactive search) ───────────────────────────────────────────────

/// A single torrent or NZB release from Radarr's interactive search.
///
/// Source: `GET /api/v3/release?movieId={radarrId}`
///
/// The raw JSON map is preserved so it can be re-posted verbatim to
/// `POST /api/v3/release` when the user grabs a specific file — Radarr
/// expects the exact same ReleaseResource object back.
class RadarrRelease {
  /// Unique identifier for this release (used as the grab key).
  final String guid;

  /// Full release name, e.g. "Movie.Title.2023.2160p.BluRay.TrueHD.7.1-GROUP".
  /// Displayed in monospace font so codec tags are easy to scan.
  final String title;

  /// Name of the indexer that found this release (e.g. "TorrentGalaxy").
  final String indexer;

  /// Radarr's internal numeric ID for the indexer.
  final int indexerId;

  /// File size in bytes. Use [formattedSize] for display.
  final int size;

  /// Active seeders. Colour-coded in the UI: ≥10 green, 1–9 amber, 0 red.
  final int seeders;

  /// Active leechers.
  final int leechers;

  /// Human-readable quality label, e.g. "Bluray-2160p" or "WEBDL-1080p".
  final String qualityName;

  /// Whether Radarr has rejected this release based on quality profiles,
  /// custom formats, or other configured constraints.
  final bool rejected;

  /// Human-readable rejection reasons (e.g. "Unknown quality profile").
  final List<String> rejections;

  // Original JSON preserved for re-posting to POST /api/v3/release.
  final Map<String, dynamic> _raw;

  const RadarrRelease._({
    required this.guid,
    required this.title,
    required this.indexer,
    required this.indexerId,
    required this.size,
    required this.seeders,
    required this.leechers,
    required this.qualityName,
    required this.rejected,
    required this.rejections,
    required Map<String, dynamic> raw,
  }) : _raw = raw;

  factory RadarrRelease.fromJson(Map<String, dynamic> json) {
    // Quality is nested two levels deep: json['quality']['quality']['name'].
    final qualityWrapper = json['quality']          as Map<String, dynamic>?;
    final qualityInner   = qualityWrapper?['quality'] as Map<String, dynamic>?;
    final qualityName    = (qualityInner?['name'] as String?) ?? 'Unknown';

    // Rejections may be [{reason, type}, ...] objects or plain strings depending
    // on Radarr version — handle both formats safely.
    final rejectionsRaw = (json['rejections'] as List<dynamic>?) ?? [];
    final rejections = rejectionsRaw.map<String>((r) {
      if (r is String) return r;
      if (r is Map)    return (r['reason'] as String?) ?? r.toString();
      return r.toString();
    }).toList();

    return RadarrRelease._(
      guid:        (json['guid']      as String?) ?? '',
      title:       (json['title']     as String?) ?? 'Unknown',
      indexer:     (json['indexer']   as String?) ?? 'Unknown',
      indexerId:   (json['indexerId'] as int?)    ?? 0,
      size:        (json['size']      as int?)    ?? 0,
      seeders:     (json['seeders']   as int?)    ?? 0,
      leechers:    (json['leechers']  as int?)    ?? 0,
      qualityName: qualityName,
      rejected:    (json['rejected']  as bool?)   ?? false,
      rejections:  List<String>.from(rejections),
      raw:         Map<String, dynamic>.from(json),
    );
  }

  /// Returns the original JSON map for re-posting to `POST /api/v3/release`.
  Map<String, dynamic> toJson() => _raw;

  /// Formats [size] (bytes) into a human-readable string, e.g. "4.5 GB".
  String get formattedSize => RadarrDiskSpace.formatBytes(size);
}

// ── Disk space ─────────────────────────────────────────────────────────────────

/// Disk space data for a single drive, from `GET /api/v3/diskspace`.
///
/// Radarr returns one entry per logical mount point / drive letter.
/// [StorageHealthBar] aggregates all entries into a single capacity indicator.
class RadarrDiskSpace {
  /// Mount point or drive letter, e.g. "/mnt/storage" or "D:\\".
  final String path;

  /// Radarr's optional display label for this drive.
  final String label;

  /// Available free space in bytes.
  final int freeSpace;

  /// Total drive capacity in bytes.
  final int totalSpace;

  const RadarrDiskSpace({
    required this.path,
    required this.label,
    required this.freeSpace,
    required this.totalSpace,
  });

  factory RadarrDiskSpace.fromJson(Map<String, dynamic> json) => RadarrDiskSpace(
        path:       (json['path']       as String?) ?? '',
        label:      (json['label']      as String?) ?? '',
        freeSpace:  (json['freeSpace']  as int?)    ?? 0,
        totalSpace: (json['totalSpace'] as int?)    ?? 0,
      );

  /// Fraction of total capacity currently used (0.0 = empty, 1.0 = full).
  double get usedFraction =>
      totalSpace > 0 ? (totalSpace - freeSpace) / totalSpace : 0.0;

  /// Converts a raw byte count to a human-readable string.
  ///
  /// Examples:
  ///   512            → "512 B"
  ///   1536           → "1.5 KB"
  ///   5_637_144_576  → "5.2 GB"
  ///   4_398_046_511_104 → "4.0 TB"
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
    // Clamp to avoid index out-of-range for absurdly large values.
    final i = min((log(bytes) / log(1024)).floor(), units.length - 1);
    final value = bytes / pow(1024, i);
    // Show one decimal place for MB and above; whole numbers for B and KB.
    return '${value.toStringAsFixed(i >= 2 ? 1 : 0)} ${units[i]}';
  }
}
