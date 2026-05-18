// lib/widgets/storage_health_bar.dart
//
// A compact, colour-coded horizontal bar showing Radarr NAS disk capacity.
//
// Data flow:
//   RadarrService.fetchDiskSpace()
//     → List<RadarrDiskSpace>            (one entry per mount point)
//     → StorageHealthBar(spaces: ...)    (aggregates totals, renders bar)
//
// Placement:
//   Injected below the toolbar in SwiperScreen and below the AppBar in
//   SearchScreen. Collapses to zero height when Radarr is not configured
//   or the data hasn't loaded yet, so it never displaces other UI.
//
// Colour thresholds (based on free-space percentage):
//   > 15% free  → green  (healthy)
//   5–15% free  → amber  (caution)
//   < 5%  free  → red    (critical — stop adding movies!)

import 'package:flutter/material.dart';
import '../models/radarr_models.dart';

/// Thin horizontal progress bar showing aggregated NAS disk space usage.
///
/// Pass [spaces] as the list returned by [RadarrService.fetchDiskSpace].
/// When [spaces] is null or empty the widget renders as [SizedBox.shrink]
/// (zero height / width) so layout is never disrupted.
///
/// Example:
/// ```dart
/// StorageHealthBar(spaces: _diskSpaces)
/// ```
class StorageHealthBar extends StatelessWidget {
  /// Raw disk-space list from Radarr. `null` collapses the widget entirely.
  final List<RadarrDiskSpace>? spaces;

  const StorageHealthBar({super.key, this.spaces});

  @override
  Widget build(BuildContext context) {
    // Nothing to show — Radarr not configured or data not yet loaded.
    if (spaces == null || spaces!.isEmpty) return const SizedBox.shrink();

    // ── Aggregate all drives into a single total ───────────────────────────
    // Radarr may report multiple mount points (e.g. /movies and /downloads).
    // We sum them all so the bar represents the whole NAS pool, not just one
    // drive. Users with separate pools can see the combined picture at a glance.
    int totalFree = 0;
    int totalSize = 0;
    for (final drive in spaces!) {
      totalFree += drive.freeSpace;
      totalSize += drive.totalSpace;
    }

    // Guard against a zero-size response (degenerate data from Radarr).
    if (totalSize == 0) return const SizedBox.shrink();

    // usedFraction: 0.0 = completely empty, 1.0 = completely full.
    final usedFraction  = ((totalSize - totalFree) / totalSize).clamp(0.0, 1.0);
    final freeFraction  = 1.0 - usedFraction;
    final freeLabel     = RadarrDiskSpace.formatBytes(totalFree);
    final totalLabel    = RadarrDiskSpace.formatBytes(totalSize);
    final isDark        = Theme.of(context).brightness == Brightness.dark;

    // ── Colour thresholds ─────────────────────────────────────────────────
    final Color barColor;
    if (freeFraction < 0.05) {
      barColor = const Color(0xFFD32F2F); // < 5% free  → critical red
    } else if (freeFraction < 0.15) {
      barColor = const Color(0xFFF9A825); // < 15% free → caution amber
    } else {
      barColor = const Color(0xFF43A047); // ≥ 15% free → healthy green
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Row(
        children: [
          // Small drive icon tinted with the warning colour.
          Icon(Icons.storage_rounded, size: 12, color: barColor),
          const SizedBox(width: 7),

          // The progress bar expands to fill all remaining horizontal space.
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: usedFraction,
                minHeight: 4,
                // Track colour adapts to light/dark theme.
                backgroundColor: isDark
                    ? const Color(0xFF2A2A2A)
                    : const Color(0xFFE0E0E0),
                valueColor: AlwaysStoppedAnimation<Color>(barColor),
              ),
            ),
          ),
          const SizedBox(width: 8),

          // Free space label (coloured) + total size (muted).
          Text(
            '$freeLabel free',
            style: TextStyle(
              color:      barColor,
              fontSize:   10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            ' / $totalLabel',
            style: TextStyle(
              color:    Colors.grey[600],
              fontSize: 10.5,
            ),
          ),
        ],
      ),
    );
  }
}
