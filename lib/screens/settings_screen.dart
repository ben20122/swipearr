import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/app_settings.dart';
import '../models/radarr_models.dart';
import '../services/settings_service.dart';
import '../services/radarr_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late AppSettings _s;
  bool _showRadarrKey = false;
  bool _showTmdbKey   = false;

  @override
  void initState() {
    super.initState();
    _s = SettingsService.current;
  }

  // ── Persist ──────────────────────────────────────────────────────────────

  Future<void> _update(AppSettings updated) async {
    setState(() => _s = updated);
    await SettingsService.save(updated);
  }

  // ── Dialog helpers ────────────────────────────────────────────────────────

  Future<void> _editText(
    String title,
    String current,
    Future<void> Function(String) onSave, {
    TextInputType keyboardType = TextInputType.text,
    bool obscure = false,
    String? hint,
    String? helperText,
  }) async {
    final ctrl = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _TextEditDialog(
        title: title,
        controller: ctrl,
        keyboardType: keyboardType,
        obscure: obscure,
        hint: hint,
        helperText: helperText,
      ),
    );
    if (result != null) await onSave(result);
  }

  Future<void> _editInt(
    String title,
    int current,
    Future<void> Function(int) onSave, {
    int min = 0,
    int max = 9999,
    String? hint,
    String? helperText,
  }) async {
    final ctrl = TextEditingController(text: current.toString());
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _TextEditDialog(
        title: title,
        controller: ctrl,
        keyboardType: TextInputType.number,
        hint: hint,
        helperText: helperText,
        validator: (v) {
          final n = int.tryParse(v ?? '');
          if (n == null) return 'Must be a whole number.';
          if (n < min || n > max) return 'Must be between $min and $max.';
          return null;
        },
      ),
    );
    if (result != null) {
      final n = int.tryParse(result);
      if (n != null) await onSave(n);
    }
  }

  Future<T?> _pick<T>(
    String title,
    List<({T value, String label, String? subtitle})> options,
    T current,
  ) {
    return showDialog<T>(
      context: context,
      builder: (_) =>
          _PickerDialog<T>(title: title, options: options, current: current),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 56),
        children: [
          // ── High-frequency / first-impression settings first ──────────
          _behaviourSection(),    // 1. What happens on swipe — most-changed
          _appearanceSection(),   // 2. Theme & accent — quick personalisation
          // ── Server configuration ───────────────────────────────────────
          _connectionSection(),   // 3. API keys — required for any feature
          _radarrSection(),       // 4. Root folder, availability, monitoring
          _qualityProfilesSection(), // 5. Offline fallback profiles
          // ── Discovery ─────────────────────────────────────────────────
          _discoverySection(),    // 6. Trending window, language, filters
          // ── Visual customisation ───────────────────────────────────────
          _layoutSection(),       // 7. Grid columns, stacked cards, radius
          _cardContentSection(),  // 8. Poster quality, synopsis, rating
          // ── Power-user & meta ──────────────────────────────────────────
          _advancedSection(),     // 9. Request timeout, export, reset
          _aboutSection(),        // 10. Version info
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CONNECTION
  // ══════════════════════════════════════════════════════════════════════════

  Widget _connectionSection() {
    return _Section(
      icon: Icons.link_rounded,
      title: 'Connection',
      children: [
        if (!_s.isFullyConfigured) _WarningBanner(message: _missingMsg()),
        _Tile(
          icon: Icons.dns_rounded,
          title: 'Radarr Server URL',
          subtitle: _s.radarrUrl.isEmpty ? 'Not set' : _s.radarrUrl,
          trailing:
              _s.radarrUrl.isEmpty ? const _MissingBadge() : const _SetBadge(),
          onTap: () => _editText(
            'Radarr Server URL',
            _s.radarrUrl,
            (v) => _update(_s.copyWith(radarrUrl: v)),
            keyboardType: TextInputType.url,
            hint: 'https://radarr.yourdomain.com',
            helperText:
                'Include protocol (https://), no trailing slash.',
          ),
        ),
        _divider(),
        _Tile(
          icon: Icons.key_rounded,
          title: 'Radarr API Key',
          subtitle: _maskedKey(_s.radarrApiKey, _showRadarrKey),
          trailing: _keyTrailing(_s.radarrApiKey, _showRadarrKey,
              () => setState(() => _showRadarrKey = !_showRadarrKey)),
          onTap: () => _editText(
            'Radarr API Key',
            _s.radarrApiKey,
            (v) => _update(_s.copyWith(radarrApiKey: v)),
            obscure: true,
            hint: 'Your Radarr API key',
            helperText:
                'Found in Radarr → Settings → General → Security.',
          ),
        ),
        _divider(),
        _Tile(
          icon: Icons.movie_rounded,
          title: 'TMDB API Key',
          subtitle: _maskedKey(_s.tmdbApiKey, _showTmdbKey),
          trailing: _keyTrailing(_s.tmdbApiKey, _showTmdbKey,
              () => setState(() => _showTmdbKey = !_showTmdbKey)),
          onTap: () => _editText(
            'TMDB API Key',
            _s.tmdbApiKey,
            (v) => _update(_s.copyWith(tmdbApiKey: v)),
            obscure: true,
            hint: 'Your TMDB v3 API key',
            helperText:
                'Found at themoviedb.org → Settings → API.',
          ),
        ),
      ],
    );
  }

  String _missingMsg() {
    if (!_s.hasTmdbConfig && !_s.hasRadarrConfig) {
      return 'No API keys set — browsing and adding movies are disabled.';
    }
    if (!_s.hasTmdbConfig) {
      return 'TMDB key missing — discovery and search disabled.';
    }
    return 'Radarr not configured — adding movies to your server is disabled.';
  }

  String _maskedKey(String key, bool visible) {
    if (key.isEmpty) return 'Not set';
    if (visible) return key;
    final tail = key.substring(key.length.clamp(0, 4));
    return '••••••••••••$tail';
  }

  Widget _keyTrailing(String key, bool visible, VoidCallback toggle) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (key.isEmpty) const _MissingBadge() else const _SetBadge(),
        const SizedBox(width: 6),
        GestureDetector(
          onTap: toggle,
          child: Icon(
            visible
                ? Icons.visibility_off_rounded
                : Icons.visibility_rounded,
            size: 18,
            color: Colors.grey,
          ),
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // RADARR DEFAULTS
  // ══════════════════════════════════════════════════════════════════════════

  Widget _radarrSection() {
    const avail = [
      (value: 'announced', label: 'Announced',  subtitle: 'Immediately when announced'),
      (value: 'inCinemas', label: 'In Cinemas', subtitle: 'Once the theatrical run starts'),
      (value: 'released',  label: 'Released',   subtitle: 'Physical / streaming release'),
      (value: 'preDB',     label: 'PreDB',      subtitle: 'Pre-database indexer release'),
    ];
    return _Section(
      icon: Icons.cloud_download_rounded,
      title: 'Radarr Defaults',
      children: [
        _Tile(
          icon: Icons.folder_rounded,
          title: 'Root Folder Path',
          subtitle: _s.rootFolderPath,
          onTap: () => _editText(
            'Root Folder Path',
            _s.rootFolderPath,
            (v) => _update(_s.copyWith(rootFolderPath: v)),
            hint: '/movies',
            helperText:
                'Must match an existing root folder in Radarr.',
          ),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.visibility_rounded,
          title: 'Monitor by Default',
          subtitle: 'Radarr watches for new releases of added movies.',
          value: _s.monitored,
          onChanged: (v) => _update(_s.copyWith(monitored: v)),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.search_rounded,
          title: 'Search on Add',
          subtitle: 'Trigger an immediate search after adding a movie.',
          value: _s.searchForMovie,
          onChanged: (v) => _update(_s.copyWith(searchForMovie: v)),
        ),
        _divider(),
        _Tile(
          icon: Icons.schedule_rounded,
          title: 'Minimum Availability',
          subtitle: avail
              .firstWhere((o) => o.value == _s.minimumAvailability,
                  orElse: () => avail[2])
              .label,
          onTap: () async {
            final p = await _pick(
                'Minimum Availability',
                avail
                    .map((o) =>
                        (value: o.value, label: o.label, subtitle: o.subtitle))
                    .toList(),
                _s.minimumAvailability);
            if (p != null) _update(_s.copyWith(minimumAvailability: p));
          },
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // QUALITY PROFILES
  // ══════════════════════════════════════════════════════════════════════════

  Widget _qualityProfilesSection() {
    return _Section(
      icon: Icons.tune_rounded,
      title: 'Quality Profiles',
      headerNote:
          'When Radarr is reachable, all your real profiles are fetched live '
          'and shown in the add-movie sheet. The profiles below are used as a '
          'fallback when offline.',
      children: [
        // "Preview Live Profiles" button
        if (_s.hasRadarrConfig) ...[
          _Tile(
            icon: Icons.wifi_rounded,
            iconColor: Colors.greenAccent,
            title: 'Preview Live Profiles',
            subtitle: 'Fetch and display your current Radarr quality profiles.',
            onTap: _showLiveProfilesDialog,
          ),
          _divider(),
        ],
        _profileGroup(
          'Fallback Profile 1',
          _s.qualityProfile1,
          Colors.redAccent,
          (p) => _update(_s.copyWith(qualityProfile1: p)),
        ),
        _divider(),
        _profileGroup(
          'Fallback Profile 2',
          _s.qualityProfile2,
          const Color(0xFF3A86FF),
          (p) => _update(_s.copyWith(qualityProfile2: p)),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.add_circle_outline_rounded,
          title: 'Enable Third Fallback Profile',
          subtitle: 'Show a third quality option when Radarr is offline.',
          value: _s.enableThirdProfile,
          onChanged: (v) => _update(_s.copyWith(enableThirdProfile: v)),
        ),
        if (_s.enableThirdProfile) ...[
          _divider(),
          _profileGroup(
            'Fallback Profile 3',
            _s.qualityProfile3,
            Colors.greenAccent,
            (p) => _update(_s.copyWith(qualityProfile3: p)),
          ),
        ],
      ],
    );
  }

  void _showLiveProfilesDialog() {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _LiveProfilesDialog(settings: _s),
    );
  }

  Widget _profileGroup(
    String label,
    QualityProfile profile,
    Color color,
    void Function(QualityProfile) onUpdate,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, top: 10, bottom: 2),
          child: Text(label,
              style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8)),
        ),
        _Tile(
          icon: Icons.label_rounded,
          title: 'Display Name',
          subtitle: profile.name,
          onTap: () => _editText(
            '$label Display Name',
            profile.name,
            (v) async { onUpdate(profile.copyWith(name: v)); },
            hint: 'e.g. "4K HDR"',
            helperText: 'Shown on the quality-selection sheet.',
          ),
        ),
        _Tile(
          icon: Icons.tag_rounded,
          title: 'Radarr Profile ID',
          subtitle: '#${profile.id}',
          onTap: () => _editInt(
            '$label Radarr Profile ID',
            profile.id,
            (v) async { onUpdate(profile.copyWith(id: v)); },
            min: 1,
            max: 9999,
            hint: '1',
            helperText:
                'Hover over a profile in Radarr to see its ID in the URL.',
          ),
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // DISCOVERY
  // ══════════════════════════════════════════════════════════════════════════

  Widget _discoverySection() {
    return _Section(
      icon: Icons.explore_rounded,
      title: 'Discovery',
      children: [
        _Tile(
          icon: Icons.trending_up_rounded,
          title: 'Trending Window',
          subtitle: _s.trendingWindow == 'week' ? 'This week' : 'Today',
          onTap: () async {
            final p = await _pick<String>('Trending Window', [
              (value: 'week', label: 'This Week',
                  subtitle: 'Top movies over the past 7 days'),
              (value: 'day', label: 'Today',
                  subtitle: 'Top movies in the past 24 hours'),
            ], _s.trendingWindow);
            if (p != null) _update(_s.copyWith(trendingWindow: p));
          },
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.explicit_rounded,
          title: 'Include Adult Content',
          subtitle:
              'Show adult-rated titles in trending and search (TMDB must permit it).',
          value: _s.includeAdult,
          onChanged: (v) => _update(_s.copyWith(includeAdult: v)),
        ),
        _divider(),
        // Language — dropdown picker replacing the old text field
        _Tile(
          icon: Icons.language_rounded,
          title: 'Content Language',
          subtitle: _s.languageLabel,
          onTap: _pickLanguage,
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.event_busy_rounded,
          title: 'Hide Unreleased Movies',
          subtitle:
              'Filter out movies that have no physical or digital release date yet. '
              'Prevents swiping on titles with no available torrents.',
          value: _s.hideUnreleased,
          onChanged: (v) => _update(_s.copyWith(hideUnreleased: v)),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.autorenew_rounded,
          title: 'Auto-load Next Batch',
          subtitle:
              'Automatically fetch the next page when the swiper runs out of cards. '
              'Turn off to show a manual "Load More" button instead.',
          value: _s.autoLoadNextBatch,
          onChanged: (v) => _update(_s.copyWith(autoLoadNextBatch: v)),
        ),
      ],
    );
  }

  Future<void> _pickLanguage() async {
    final presets = AppSettings.languagePresets;
    // Check if current value matches one of our presets.
    final isPreset = presets.any((p) => p.bcp47 == _s.language);

    // Build picker options from presets.
    final options = presets
        .map((p) =>
            (value: p.bcp47, label: p.label, subtitle: p.bcp47))
        .toList();

    final picked = await showDialog<String>(
      context: context,
      builder: (_) => _PickerDialog<String>(
        title: 'Content Language',
        options: options,
        current: isPreset ? _s.language : 'en-US',
        footer: 'Controls the metadata language for TMDB '
            'movie information, synopsis text, and poster locale.',
      ),
    );
    if (picked != null) _update(_s.copyWith(language: picked));
  }

  // ══════════════════════════════════════════════════════════════════════════
  // APPEARANCE
  // ══════════════════════════════════════════════════════════════════════════

  Widget _appearanceSection() {
    final currentColor = _accentColor(_s.accentColor);
    final presetName = AppSettings.accentPresets
        .firstWhere((p) => p.hex == _s.accentColor,
            orElse: () => (hex: _s.accentColor, name: 'Custom'))
        .name;

    return _Section(
      icon: Icons.palette_rounded,
      title: 'Appearance',
      children: [
        _Tile(
          icon: Icons.brightness_6_rounded,
          title: 'Theme Mode',
          subtitle: switch (_s.themeMode) {
            'light' => 'Light',
            'dark'  => 'Dark',
            _       => 'Follow system',
          },
          onTap: () async {
            final p = await _pick<String>('Theme Mode', [
              (value: 'system', label: 'Follow System',
                  subtitle: 'Matches your device setting'),
              (value: 'light', label: 'Light',
                  subtitle: 'Always use light mode'),
              (value: 'dark', label: 'Dark',
                  subtitle: 'Always use dark mode'),
            ], _s.themeMode);
            if (p != null) _update(_s.copyWith(themeMode: p));
          },
        ),
        _divider(),
        _Tile(
          icon: Icons.color_lens_rounded,
          title: 'Accent Colour',
          subtitle: presetName,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: currentColor,
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: Colors.white.withOpacity(0.25), width: 1.5),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withOpacity(0.3),
                  size: 20),
            ],
          ),
          onTap: () async {
            final picked = await showDialog<String>(
              context: context,
              builder: (_) =>
                  _ColorPickerDialog(current: _s.accentColor),
            );
            if (picked != null) _update(_s.copyWith(accentColor: picked));
          },
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // LAYOUT
  // ══════════════════════════════════════════════════════════════════════════

  Widget _layoutSection() {
    return _Section(
      icon: Icons.grid_view_rounded,
      title: 'Layout',
      children: [
        _Tile(
          icon: Icons.view_carousel_rounded,
          title: 'Default Discover View',
          subtitle:
              _s.defaultViewMode == 'swipe' ? 'Swipe cards' : 'Grid',
          onTap: () async {
            final p = await _pick<String>('Default Discover View', [
              (value: 'swipe', label: 'Swipe Cards',
                  subtitle: 'Tinder-style full-screen cards'),
              (value: 'grid', label: 'Grid',
                  subtitle: 'Browse all trending movies at once'),
            ], _s.defaultViewMode);
            if (p != null) _update(_s.copyWith(defaultViewMode: p));
          },
        ),
        _divider(),
        _Tile(
          icon: Icons.apps_rounded,
          title: 'Grid Columns',
          subtitle: '${_s.gridColumns} columns',
          onTap: () async {
            final p = await _pick<int>('Grid Columns', [
              (value: 2, label: '2 Columns',
                  subtitle: 'Large posters, great for big screens'),
              (value: 3, label: '3 Columns',
                  subtitle: 'Balanced — good default for phones'),
              (value: 4, label: '4 Columns',
                  subtitle: 'Default — compact, fits more titles'),
              (value: 5, label: '5 Columns',
                  subtitle: 'Dense — for tablets or small posters'),
              (value: 6, label: '6 Columns',
                  subtitle: 'Very dense — power-user mode'),
            ], _s.gridColumns);
            if (p != null) _update(_s.copyWith(gridColumns: p));
          },
        ),
        _divider(),
        _Tile(
          icon: Icons.layers_rounded,
          title: 'Stacked Cards Behind Top',
          subtitle:
              '${_s.stackedCards} card${_s.stackedCards == 1 ? '' : 's'} peeking behind',
          onTap: () async {
            final p = await _pick<int>('Stacked Cards', [
              (value: 1, label: '1 Card',  subtitle: 'Minimal, clean look'),
              (value: 2, label: '2 Cards', subtitle: 'Subtle depth'),
              (value: 3, label: '3 Cards', subtitle: 'Maximum stack effect'),
            ], _s.stackedCards);
            if (p != null) _update(_s.copyWith(stackedCards: p));
          },
        ),
        _divider(),
        Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.rounded_corner_rounded,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withOpacity(0.5),
                  size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Card Corner Radius',
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface,
                                fontSize: 14.5)),
                        Text('${_s.cardCornerRadius}px',
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .primary,
                                fontWeight: FontWeight.bold,
                                fontSize: 14)),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text('Applies to swipe cards and grid tiles.',
                        style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withOpacity(0.5),
                            fontSize: 12)),
                    Slider(
                      value: _s.cardCornerRadius.toDouble(),
                      min: 0,
                      max: 28,
                      divisions: 28,
                      activeColor:
                          Theme.of(context).colorScheme.primary,
                      inactiveColor: Theme.of(context).dividerColor,
                      onChanged: (v) => setState(
                          () => _s = _s.copyWith(cardCornerRadius: v.round())),
                      onChangeEnd: (v) =>
                          _update(_s.copyWith(cardCornerRadius: v.round())),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('0 (sharp)',
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withOpacity(0.4),
                                fontSize: 11)),
                        Text('28 (pill)',
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withOpacity(0.4),
                                fontSize: 11)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CARD CONTENT
  // ══════════════════════════════════════════════════════════════════════════

  Widget _cardContentSection() {
    const qualityOptions = [
      (value: 'w342',     label: 'Low (w342)',   subtitle: 'Fast load, lower detail'),
      (value: 'w500',     label: 'Medium (w500)', subtitle: 'Default — good balance'),
      (value: 'w780',     label: 'High (w780)',   subtitle: 'Sharper on large screens'),
      (value: 'original', label: 'Original',      subtitle: 'Highest quality, slowest load'),
    ];
    return _Section(
      icon: Icons.image_rounded,
      title: 'Card Content',
      children: [
        _Tile(
          icon: Icons.high_quality_rounded,
          title: 'Poster Image Quality',
          subtitle: qualityOptions
              .firstWhere((o) => o.value == _s.posterQuality,
                  orElse: () => qualityOptions[1])
              .label,
          onTap: () async {
            final p = await _pick(
                'Poster Image Quality',
                qualityOptions
                    .map((o) =>
                        (value: o.value, label: o.label, subtitle: o.subtitle))
                    .toList(),
                _s.posterQuality);
            if (p != null) _update(_s.copyWith(posterQuality: p));
          },
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.panorama_rounded,
          title: 'Show Backdrop on Swipe Cards',
          subtitle:
              'Use the wide cinematic backdrop image instead of the portrait poster '
              'on full-screen swipe cards. Falls back to poster if no backdrop is available.',
          value: _s.showBackdropOnCard,
          onChanged: (v) => _update(_s.copyWith(showBackdropOnCard: v)),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.description_rounded,
          title: 'Show Synopsis',
          subtitle: 'Display the movie overview on swipe cards.',
          value: _s.showSynopsis,
          onChanged: (v) => _update(_s.copyWith(showSynopsis: v)),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.star_rounded,
          title: 'Show Star Rating',
          subtitle: 'Display the TMDB vote average on cards.',
          value: _s.showRating,
          onChanged: (v) => _update(_s.copyWith(showRating: v)),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.calendar_today_rounded,
          title: 'Show Release Year',
          subtitle: 'Display the release year below the title.',
          value: _s.showYear,
          onChanged: (v) => _update(_s.copyWith(showYear: v)),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.grid_on_rounded,
          title: 'Show Info on Grid Tiles',
          subtitle:
              'Show title, year and rating overlay on grid tiles. '
              'Turn off for a clean bare-poster look.',
          value: _s.showGridTileInfo,
          onChanged: (v) => _update(_s.copyWith(showGridTileInfo: v)),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.swipe_rounded,
          title: 'Show Swipe Hint Bar',
          subtitle:
              '"Swipe left to skip • right to add" text at the top of the discover screen.',
          value: _s.showSwipeHint,
          onChanged: (v) => _update(_s.copyWith(showSwipeHint: v)),
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // BEHAVIOUR
  // ══════════════════════════════════════════════════════════════════════════

  Widget _behaviourSection() {
    return _Section(
      icon: Icons.touch_app_rounded,
      title: 'Behaviour',
      children: [
        _SwitchTile(
          icon: Icons.check_circle_outline_rounded,
          title: 'Confirm Before Adding',
          subtitle:
              'Show a final confirmation dialog before the POST request is sent to Radarr.',
          value: _s.confirmBeforeAdd,
          onChanged: (v) => _update(_s.copyWith(confirmBeforeAdd: v)),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.manage_search_rounded,
          title: 'Manual Release Selection',
          subtitle: 'When ON, swiping right opens an interactive search sheet '
              'showing actual torrent files with indexer names, file sizes, '
              'and seeder counts — so you pick the exact release. '
              'Requires Radarr to be configured.',
          value: _s.manualReleaseSelection,
          onChanged: (v) => _update(_s.copyWith(manualReleaseSelection: v)),
        ),
        _divider(),
        _SwitchTile(
          icon: Icons.auto_fix_high_rounded,
          title: 'Smart Auto-Grab',
          subtitle: 'Silently picks the healthiest release (≥ min seeders, '
              'sorted by seeder count) and sends it to your download client. '
              'Runs in the background — you keep swiping. '
              'Ignored when Manual Release Selection is ON.',
          value: _s.enableSmartAutoGrab,
          // Use a helper so we can show a warning dialog when disabling.
          onChanged: (v) => _onSmartAutoGrabToggle(v),
        ),
        // Seeder threshold — only shown while Smart Auto-Grab is enabled.
        if (_s.enableSmartAutoGrab) ...[
          _divider(),
          _Tile(
            icon: Icons.people_rounded,
            title: 'Minimum Seeders',
            subtitle: '${_s.smartAutoGrabMinSeeders} seeders required to grab',
            onTap: () => _editInt(
              'Minimum Seeders',
              _s.smartAutoGrabMinSeeders,
              (v) async => _update(_s.copyWith(smartAutoGrabMinSeeders: v)),
              min: 1,
              max: 200,
              hint: '5',
              helperText:
                  'Releases with fewer seeders are skipped entirely. '
                  'Raise this for healthier downloads; lower it if your '
                  'indexers consistently return sparse results.',
            ),
          ),
        ],
      ],
    );
  }

  /// Called when the Smart Auto-Grab toggle changes.
  ///
  /// Turning it ON is immediate. Turning it OFF shows a warning dialog
  /// explaining the risk of relying on Radarr's built-in auto-search before
  /// actually disabling the feature.
  void _onSmartAutoGrabToggle(bool newValue) {
    if (newValue) {
      // Enabling — apply immediately, no confirmation needed.
      _update(_s.copyWith(enableSmartAutoGrab: true));
      return;
    }
    // Disabling — ask first.
    _confirmDisableSmartGrab();
  }

  Future<void> _confirmDisableSmartGrab() async {
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: cs.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 24),
            SizedBox(width: 10),
            Text('Disable Smart Auto-Grab?', style: TextStyle(fontSize: 17)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Without Smart Auto-Grab, Radarr will use its built-in '
              'auto-search when you swipe right. This ignores seeder '
              'counts — Radarr often grabs the highest-quality file '
              'regardless of swarm health, leading to stalled downloads.',
              style: TextStyle(
                color: cs.onSurface.withOpacity(0.7),
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            // Info callout
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.amber.withOpacity(0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.amber.withOpacity(0.25)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline_rounded,
                      color: Colors.amber, size: 15),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Only disable this if you prefer to pick releases '
                      'manually via the Interactive Search sheet.',
                      style: TextStyle(
                          color: Colors.amber[200], fontSize: 12, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep Enabled',
                style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disable',
                style: TextStyle(
                    color: Colors.amber, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _update(_s.copyWith(enableSmartAutoGrab: false));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ADVANCED
  // ══════════════════════════════════════════════════════════════════════════

  Widget _advancedSection() {
    return _Section(
      icon: Icons.build_rounded,
      title: 'Advanced',
      children: [
        Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.timer_rounded,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withOpacity(0.5),
                  size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Request Timeout',
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface,
                                fontSize: 14.5)),
                        Text('${_s.requestTimeout}s',
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .primary,
                                fontWeight: FontWeight.bold,
                                fontSize: 14)),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text('Max wait time for TMDB and Radarr API calls.',
                        style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withOpacity(0.5),
                            fontSize: 12)),
                    Slider(
                      value: _s.requestTimeout.toDouble(),
                      min: 5,
                      max: 60,
                      divisions: 11,
                      activeColor:
                          Theme.of(context).colorScheme.primary,
                      inactiveColor: Theme.of(context).dividerColor,
                      onChanged: (v) => setState(
                          () => _s = _s.copyWith(requestTimeout: v.round())),
                      onChangeEnd: (v) =>
                          _update(_s.copyWith(requestTimeout: v.round())),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('5s',
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withOpacity(0.4),
                                fontSize: 11)),
                        Text('60s',
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withOpacity(0.4),
                                fontSize: 11)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _divider(),
        _Tile(
          icon: Icons.share_rounded,
          title: 'Export Settings (JSON)',
          subtitle:
              'Copy current config to clipboard — API keys are redacted.',
          onTap: () {
            Clipboard.setData(
                ClipboardData(text: SettingsService.exportJson()));
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                  content: Text('Settings JSON copied (keys redacted).')),
            );
          },
        ),
        _divider(),
        _Tile(
          icon: Icons.restore_rounded,
          iconColor: Colors.redAccent,
          title: 'Reset All Settings',
          titleColor: Colors.redAccent,
          subtitle:
              'Wipe every preference and credential. Cannot be undone.',
          onTap: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (_) => AlertDialog(
                backgroundColor:
                    Theme.of(context).colorScheme.surface,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
                title: Text('Reset Everything?',
                    style: TextStyle(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface)),
                content: Text(
                  'This deletes all settings and credentials. '
                  'The app will return to the first-launch setup screen.',
                  style: TextStyle(
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withOpacity(0.6)),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel',
                          style: TextStyle(color: Colors.grey))),
                  TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Reset',
                          style: TextStyle(
                              color: Colors.redAccent,
                              fontWeight: FontWeight.bold))),
                ],
              ),
            );
            if (ok == true && mounted) {
              await SettingsService.resetAll();
              if (mounted) {
                Navigator.of(context).popUntil((r) => r.isFirst);
              }
            }
          },
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ABOUT
  // ══════════════════════════════════════════════════════════════════════════

  Widget _aboutSection() {
    return _Section(
      icon: Icons.info_outline_rounded,
      title: 'About',
      children: [
        _InfoTile(label: 'App Version', value: '1.0.0'),
        _divider(),
        _InfoTile(label: 'Radarr API',  value: 'v3'),
        _divider(),
        _InfoTile(label: 'TMDB API',    value: 'v3'),
        _divider(),
        _Tile(
          icon: Icons.open_in_new_rounded,
          title: 'Radarr Documentation',
          subtitle: 'radarr.video',
          onTap: () {
            Clipboard.setData(
                const ClipboardData(text: 'https://radarr.video'));
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('URL copied to clipboard.')));
          },
        ),
        _divider(),
        _Tile(
          icon: Icons.open_in_new_rounded,
          title: 'TMDB API Reference',
          subtitle: 'developer.themoviedb.org',
          onTap: () {
            Clipboard.setData(const ClipboardData(
                text: 'https://developer.themoviedb.org'));
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('URL copied to clipboard.')));
          },
        ),
      ],
    );
  }

  // ── Shared helpers ────────────────────────────────────────────────────────

  Widget _divider() => Divider(
        height: 1,
        indent: 52,
        color: Theme.of(context).dividerColor,
      );

  static Color _accentColor(String hex) {
    try {
      return Color(int.parse('0xFF$hex'));
    } catch (_) {
      return const Color(0xFFE50914);
    }
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Live profiles dialog
// ══════════════════════════════════════════════════════════════════════════════

class _LiveProfilesDialog extends StatefulWidget {
  final AppSettings settings;
  const _LiveProfilesDialog({required this.settings});

  @override
  State<_LiveProfilesDialog> createState() => _LiveProfilesDialogState();
}

class _LiveProfilesDialogState extends State<_LiveProfilesDialog> {
  List<RadarrQualityProfile>? _profiles;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final radarr = RadarrService(
        baseUrl: widget.settings.radarrUrl,
        apiKey: widget.settings.radarrApiKey,
        timeout: Duration(seconds: widget.settings.requestTimeout),
      );
      final profiles = await radarr.fetchQualityProfiles();
      if (!mounted) return;
      setState(() { _profiles = profiles; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception: ', '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final colors = const [
      Color(0xFFE50914), Color(0xFF3A86FF), Color(0xFF2EC4B6),
      Color(0xFFFF9F1C), Color(0xFF8338EC), Color(0xFF06D6A0),
    ];

    Widget content;
    if (_loading) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 12),
          CircularProgressIndicator(color: cs.primary, strokeWidth: 2.5),
          const SizedBox(height: 14),
          Text('Connecting to Radarr…',
              style: TextStyle(color: cs.onSurface.withOpacity(0.6))),
          const SizedBox(height: 12),
        ],
      );
    } else if (_error != null) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_rounded, color: Colors.grey, size: 40),
          const SizedBox(height: 12),
          Text(_error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurface.withOpacity(0.6), fontSize: 13)),
        ],
      );
    } else {
      final profiles = _profiles!;
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.wifi_rounded, size: 14, color: Colors.greenAccent),
              const SizedBox(width: 6),
              Text('${profiles.length} profile${profiles.length == 1 ? '' : 's'} found',
                  style: const TextStyle(color: Colors.greenAccent, fontSize: 12.5,
                      fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 10),
          ...profiles.asMap().entries.map((e) {
            final color = colors[e.key % colors.length];
            final p = e.value;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: color.withOpacity(0.07),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: color.withOpacity(0.3)),
              ),
              child: Row(
                children: [
                  Text('#${p.id}',
                      style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(p.name,
                        style: TextStyle(color: cs.onSurface, fontSize: 14, fontWeight: FontWeight.w500)),
                  ),
                ],
              ),
            );
          }),
        ],
      );
    }

    return AlertDialog(
      backgroundColor: cs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text('Live Radarr Profiles', style: TextStyle(color: cs.onSurface, fontSize: 17)),
      content: SingleChildScrollView(child: content),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Close', style: TextStyle(color: cs.primary)),
        ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Reusable layout widgets  (all theme-aware)
// ══════════════════════════════════════════════════════════════════════════════

class _Section extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? headerNote;
  final List<Widget> children;

  const _Section({
    required this.icon,
    required this.title,
    this.headerNote,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 28, 16, 8),
          child: Row(
            children: [
              Icon(icon, size: 15, color: accent),
              const SizedBox(width: 6),
              Text(title.toUpperCase(),
                  style: TextStyle(
                      color: accent,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0)),
            ],
          ),
        ),
        if (headerNote != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(headerNote!,
                style: TextStyle(
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withOpacity(0.45),
                    fontSize: 12)),
          ),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Theme.of(context).dividerColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final Color? titleColor;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _Tile({
    required this.icon,
    this.iconColor,
    required this.title,
    this.titleColor,
    required this.subtitle,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              Icon(icon, size: 22,
                  color: iconColor ?? cs.onSurface.withOpacity(0.5)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            color: titleColor ?? cs.onSurface, fontSize: 14.5)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: TextStyle(
                            color: cs.onSurface.withOpacity(0.5), fontSize: 12.5),
                        maxLines: 2),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (trailing != null)
                trailing!
              else if (onTap != null)
                Icon(Icons.chevron_right_rounded,
                    color: cs.onSurface.withOpacity(0.3), size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwitchTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SwitchTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 22, color: cs.onSurface.withOpacity(0.5)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style:
                        TextStyle(color: cs.onSurface, fontSize: 14.5)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: TextStyle(
                        color: cs.onSurface.withOpacity(0.5),
                        fontSize: 12.5)),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  final String label;
  final String value;
  const _InfoTile({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Expanded(
              child: Text(label,
                  style:
                      TextStyle(color: cs.onSurface, fontSize: 14.5))),
          Text(value,
              style: TextStyle(
                  color: cs.onSurface.withOpacity(0.5), fontSize: 13.5)),
        ],
      ),
    );
  }
}

class _WarningBanner extends StatelessWidget {
  final String message;
  const _WarningBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.withOpacity(0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.amber.withOpacity(0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded,
              color: Colors.amber, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message,
                style: TextStyle(
                    color: Colors.amber[200],
                    fontSize: 12.5,
                    height: 1.4)),
          ),
        ],
      ),
    );
  }
}

class _MissingBadge extends StatelessWidget {
  const _MissingBadge();
  @override
  Widget build(BuildContext context) => Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.redAccent.withOpacity(0.15),
          borderRadius: BorderRadius.circular(6),
          border:
              Border.all(color: Colors.redAccent.withOpacity(0.4)),
        ),
        child: const Text('NOT SET',
            style: TextStyle(
                color: Colors.redAccent,
                fontSize: 9.5,
                fontWeight: FontWeight.w700)),
      );
}

class _SetBadge extends StatelessWidget {
  const _SetBadge();
  @override
  Widget build(BuildContext context) => Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.greenAccent.withOpacity(0.12),
          borderRadius: BorderRadius.circular(6),
          border:
              Border.all(color: Colors.greenAccent.withOpacity(0.35)),
        ),
        child: const Text('SET',
            style: TextStyle(
                color: Colors.greenAccent,
                fontSize: 9.5,
                fontWeight: FontWeight.w700)),
      );
}

// ══════════════════════════════════════════════════════════════════════════════
// Colour picker dialog
// ══════════════════════════════════════════════════════════════════════════════

class _ColorPickerDialog extends StatefulWidget {
  final String current;
  const _ColorPickerDialog({required this.current});

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late String _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.current;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      backgroundColor: cs.surface,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text('Accent Colour',
          style: TextStyle(color: cs.onSurface, fontSize: 18)),
      content: Wrap(
        spacing: 14,
        runSpacing: 14,
        alignment: WrapAlignment.center,
        children: AppSettings.accentPresets.map((preset) {
          final color = _hexToColor(preset.hex);
          final isSelected = _selected == preset.hex;
          return GestureDetector(
            onTap: () => setState(() => _selected = preset.hex),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected
                          ? Colors.white
                          : Colors.transparent,
                      width: 3,
                    ),
                    boxShadow: isSelected
                        ? [
                            BoxShadow(
                                color: color.withOpacity(0.6),
                                blurRadius: 10,
                                spreadRadius: 1)
                          ]
                        : [],
                  ),
                  child: isSelected
                      ? const Icon(Icons.check_rounded,
                          color: Colors.white, size: 22)
                      : null,
                ),
                const SizedBox(height: 5),
                Text(
                  preset.name,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: isSelected
                        ? FontWeight.w700
                        : FontWeight.normal,
                    color: isSelected
                        ? color
                        : cs.onSurface.withOpacity(0.55),
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel',
              style: TextStyle(color: Colors.grey)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _selected),
          child: Text('Apply',
              style: TextStyle(
                  color: _hexToColor(_selected),
                  fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }

  static Color _hexToColor(String hex) {
    try {
      return Color(int.parse('0xFF$hex'));
    } catch (_) {
      return const Color(0xFFE50914);
    }
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Generic text-edit dialog
// ══════════════════════════════════════════════════════════════════════════════

class _TextEditDialog extends StatefulWidget {
  final String title;
  final TextEditingController controller;
  final TextInputType keyboardType;
  final bool obscure;
  final String? hint;
  final String? helperText;
  final String? Function(String?)? validator;

  const _TextEditDialog({
    required this.title,
    required this.controller,
    this.keyboardType = TextInputType.text,
    this.obscure = false,
    this.hint,
    this.helperText,
    this.validator,
  });

  @override
  State<_TextEditDialog> createState() => _TextEditDialogState();
}

class _TextEditDialogState extends State<_TextEditDialog> {
  final _formKey = GlobalKey<FormState>();
  late bool _obscure;

  @override
  void initState() {
    super.initState();
    _obscure = widget.obscure;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      backgroundColor: cs.surface,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(widget.title,
          style: TextStyle(color: cs.onSurface, fontSize: 17)),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              controller: widget.controller,
              keyboardType: widget.keyboardType,
              obscureText: _obscure,
              autofocus: true,
              style: TextStyle(color: cs.onSurface, fontSize: 14),
              validator: widget.validator,
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle:
                    TextStyle(color: cs.onSurface.withOpacity(0.35)),
                filled: true,
                fillColor: cs.onSurface.withOpacity(0.06),
                suffixIcon: widget.obscure
                    ? IconButton(
                        icon: Icon(
                          _obscure
                              ? Icons.visibility_rounded
                              : Icons.visibility_off_rounded,
                          color: Colors.grey,
                          size: 20,
                        ),
                        onPressed: () =>
                            setState(() => _obscure = !_obscure),
                      )
                    : null,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        BorderSide(color: cs.primary, width: 1.5)),
                errorBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        const BorderSide(color: Colors.red)),
                focusedErrorBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        const BorderSide(color: Colors.red)),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 12),
              ),
            ),
            if (widget.helperText != null) ...[
              const SizedBox(height: 8),
              Text(widget.helperText!,
                  style: TextStyle(
                      color: cs.onSurface.withOpacity(0.45),
                      fontSize: 11.5)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel',
                style: TextStyle(color: Colors.grey))),
        TextButton(
          onPressed: () {
            if (widget.validator != null &&
                !_formKey.currentState!.validate()) return;
            Navigator.pop(context, widget.controller.text);
          },
          child: Text('Save',
              style: TextStyle(
                  color: cs.primary, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
// Generic picker dialog
// ══════════════════════════════════════════════════════════════════════════════

class _PickerDialog<T> extends StatefulWidget {
  final String title;
  final List<({T value, String label, String? subtitle})> options;
  final T current;
  final String? footer;

  const _PickerDialog({
    required this.title,
    required this.options,
    required this.current,
    this.footer,
  });

  @override
  State<_PickerDialog<T>> createState() => _PickerDialogState<T>();
}

class _PickerDialogState<T> extends State<_PickerDialog<T>> {
  late T _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.current;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      backgroundColor: cs.surface,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(widget.title,
          style: TextStyle(color: cs.onSurface, fontSize: 17)),
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...widget.options.map((opt) {
            final isSel = opt.value == _selected;
            return InkWell(
              onTap: () => setState(() => _selected = opt.value),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: 20, vertical: 12),
                child: Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: isSel
                                ? cs.primary
                                : cs.onSurface.withOpacity(0.35),
                            width: 2),
                        color: isSel
                            ? cs.primary
                            : Colors.transparent,
                      ),
                      child: isSel
                          ? const Icon(Icons.check_rounded,
                              size: 12, color: Colors.white)
                          : null,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Text(opt.label,
                              style: TextStyle(
                                  color: isSel
                                      ? cs.onSurface
                                      : cs.onSurface
                                          .withOpacity(0.75),
                                  fontSize: 14.5,
                                  fontWeight: isSel
                                      ? FontWeight.w600
                                      : FontWeight.normal)),
                          if (opt.subtitle != null)
                            Text(opt.subtitle!,
                                style: TextStyle(
                                    color: cs.onSurface
                                        .withOpacity(0.45),
                                    fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
          if (widget.footer != null) ...[
            const Divider(height: 1, indent: 20, endIndent: 20),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
              child: Text(widget.footer!,
                  style: TextStyle(
                      color: cs.onSurface.withOpacity(0.4),
                      fontSize: 11.5)),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel',
                style: TextStyle(color: Colors.grey))),
        TextButton(
          onPressed: () => Navigator.pop(context, _selected),
          child: Text('Apply',
              style: TextStyle(
                  color: cs.primary,
                  fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}
