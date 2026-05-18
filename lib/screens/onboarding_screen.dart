// lib/screens/onboarding_screen.dart
//
// First-run setup screen shown when [SettingsService.hasCompletedOnboarding]
// returns false (i.e. the user has never saved settings).
//
// Purpose:
//   Collect the three credentials Swipearr needs to function fully:
//     1. Radarr Server URL   — required to add movies
//     2. Radarr API Key      — required to authenticate with Radarr
//     3. TMDB API Key        — required to browse & search movies
//
//   All fields are optional at this step — the user can skip with the
//   "Skip for now" link and configure them later in Settings.
//
// Flow:
//   Save → SettingsService.save() → markOnboardingDone() → HomeScreen
//   Skip → _SkipWarningDialog (confirms intent) → markOnboardingDone() → HomeScreen
//
// Security note:
//   Credentials never leave the device; they are stored in SharedPreferences
//   via SettingsService. No analytics or telemetry is sent.

import 'package:flutter/material.dart';
import '../services/settings_service.dart';
import '../models/app_settings.dart';
import 'home_screen.dart';

/// First-run credentials setup screen.
///
/// Shown exactly once, immediately after install. After saving (or skipping),
/// the user is taken to [HomeScreen] and [OnboardingScreen] is never shown again.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  // ── Form state ──────────────────────────────────────────────────────────────

  final _formKey = GlobalKey<FormState>();

  /// Text controller for the Radarr server URL field.
  final _urlCtrl = TextEditingController();

  /// Text controller for the Radarr API key field.
  final _radarrKeyCtrl = TextEditingController();

  /// Text controller for the TMDB API key field.
  final _tmdbKeyCtrl = TextEditingController();

  // ── Visibility toggles for password-style fields ────────────────────────────

  /// Whether the Radarr API key is shown as plain text (true) or dots (false).
  bool _radarrKeyVisible = false;

  /// Whether the TMDB API key is shown as plain text (true) or dots (false).
  bool _tmdbKeyVisible = false;

  /// True while the async save is in progress — disables buttons to prevent
  /// duplicate saves.
  bool _isSaving = false;

  @override
  void dispose() {
    // Always dispose TextEditingControllers to avoid memory leaks.
    _urlCtrl.dispose();
    _radarrKeyCtrl.dispose();
    _tmdbKeyCtrl.dispose();
    super.dispose();
  }

  // ── Actions ─────────────────────────────────────────────────────────────────

  /// Validates the form, persists credentials, marks onboarding complete, and
  /// navigates to [HomeScreen].
  ///
  /// Validation is intentionally lenient: the URL field is checked for an
  /// `http` prefix only when non-empty (all fields are optional).
  Future<void> _save() async {
    // We only validate fields that have content — everything is optional.
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);

    try {
      final current = SettingsService.current;
      await SettingsService.save(
        current.copyWith(
          radarrUrl:    _urlCtrl.text,
          radarrApiKey: _radarrKeyCtrl.text,
          tmdbApiKey:   _tmdbKeyCtrl.text,
        ),
      );
      // Flag so main.dart never routes here again.
      await SettingsService.markOnboardingDone();
      if (!mounted) return;
      _goHome();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e'), backgroundColor: Colors.red[800]),
      );
    } finally {
      // Re-enable the button whether the save succeeded or failed.
      if (mounted) setState(() => _isSaving = false);
    }
  }

  /// Presents a confirmation dialog and, if confirmed, marks onboarding done
  /// without saving any credentials, then navigates to [HomeScreen].
  Future<void> _skip() async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // force an explicit choice
      builder: (_) => const _SkipWarningDialog(),
    );
    if (confirmed == true && mounted) {
      await SettingsService.markOnboardingDone();
      _goHome();
    }
  }

  /// Replaces the current route with [HomeScreen].
  ///
  /// [pushReplacement] prevents the user from back-navigating to onboarding
  /// after completing or skipping it.
  void _goHome() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const HomeScreen()),
    );
  }

  // ── Build ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF141414),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 24),

                // App icon + tagline
                _buildHero(),
                const SizedBox(height: 40),

                // ── Radarr URL ──────────────────────────────────────────────
                _buildField(
                  label: 'Radarr Server URL',
                  sublabel: 'Optional — needed to add movies',
                  hint: 'https://radarr.yourdomain.com',
                  controller: _urlCtrl,
                  keyboardType: TextInputType.url,
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return null; // optional
                    if (!v.trim().startsWith('http')) {
                      return 'Must start with http:// or https://';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 18),

                // ── Radarr API Key ──────────────────────────────────────────
                _buildField(
                  label: 'Radarr API Key',
                  sublabel: 'Optional — needed to add movies',
                  hint: 'Found in Radarr → Settings → General',
                  controller: _radarrKeyCtrl,
                  obscure: !_radarrKeyVisible,
                  suffixIcon: _visibilityButton(
                    _radarrKeyVisible,
                    () => setState(() => _radarrKeyVisible = !_radarrKeyVisible),
                  ),
                ),
                const SizedBox(height: 18),

                // ── TMDB API Key ────────────────────────────────────────────
                _buildField(
                  label: 'TMDB API Key',
                  sublabel: 'Optional — needed to browse & search movies',
                  hint: 'Found at themoviedb.org → Settings → API',
                  controller: _tmdbKeyCtrl,
                  obscure: !_tmdbKeyVisible,
                  suffixIcon: _visibilityButton(
                    _tmdbKeyVisible,
                    () => setState(() => _tmdbKeyVisible = !_tmdbKeyVisible),
                  ),
                ),
                const SizedBox(height: 32),

                // ── Primary CTA ─────────────────────────────────────────────
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    // Disable while saving to prevent duplicate submissions.
                    onPressed: _isSaving ? null : _save,
                    child: _isSaving
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2.5),
                          )
                        : const Text('Save & Connect'),
                  ),
                ),
                const SizedBox(height: 14),

                // ── Skip link ────────────────────────────────────────────────
                Center(
                  child: TextButton(
                    onPressed: _isSaving ? null : _skip,
                    child: Text(
                      'Skip for now →',
                      style: TextStyle(
                        color: Colors.grey[500],
                        fontSize: 14,
                        decoration: TextDecoration.underline,
                        decorationColor: Colors.grey[500],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),

                // Privacy reassurance — credentials stay on-device.
                Center(
                  child: Text(
                    'All credentials are stored locally on this device.',
                    style: TextStyle(color: Colors.grey[700], fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Private helpers ──────────────────────────────────────────────────────────

  /// Builds the centred hero section: app icon with glow shadow + title + tagline.
  Widget _buildHero() {
    return Column(
      children: [
        Center(
          child: Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: const Color(0xFFE50914),
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFE50914).withOpacity(0.35),
                  blurRadius: 24,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: const Icon(Icons.movie_filter_rounded, size: 48, color: Colors.white),
          ),
        ),
        const SizedBox(height: 20),
        const Center(
          child: Text(
            'Swipearr',
            style: TextStyle(
                fontSize: 32, fontWeight: FontWeight.bold, color: Colors.white),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            'Connect your Radarr server and TMDB account\nto start swiping through movies.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: Colors.grey[500], height: 1.5),
          ),
        ),
      ],
    );
  }

  /// Builds a single labelled text input field with optional obscure-text toggle.
  ///
  /// The [sublabel] is rendered as a small amber badge next to the field label —
  /// used to mark fields as "Optional" without cluttering the label itself.
  Widget _buildField({
    required String label,
    required String hint,
    String sublabel = '',
    required TextEditingController controller,
    TextInputType keyboardType = TextInputType.text,
    bool obscure = false,
    Widget? suffixIcon,
    String? Function(String?)? validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Field label row — primary label on the left, optional badge on the right.
        Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                color: Color(0xFF9E9E9E),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
              ),
            ),
            if (sublabel.isNotEmpty) ...[
              const SizedBox(width: 6),
              // Amber "Optional" badge.
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.amber.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: Colors.amber.withOpacity(0.3)),
                ),
                child: Text(
                  sublabel,
                  style: const TextStyle(
                      color: Colors.amber, fontSize: 10, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 7),
        TextFormField(
          controller: controller,
          style: const TextStyle(color: Colors.white, fontSize: 15),
          keyboardType: keyboardType,
          obscureText: obscure,
          validator: validator,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Color(0xFF4A4A4A)),
            filled: true,
            fillColor: const Color(0xFF252525),
            suffixIcon: suffixIcon,
            // Variant borders for each interactive state.
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFF333333)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFE50914), width: 1.5),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Colors.red, width: 1.5),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Colors.red, width: 1.5),
            ),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          ),
        ),
      ],
    );
  }

  /// Returns an [IconButton] that toggles a password-field's visibility.
  ///
  /// The icon changes from eye (show) to eye-off (hide) based on [visible].
  IconButton _visibilityButton(bool visible, VoidCallback onPressed) {
    return IconButton(
      icon: Icon(
        visible ? Icons.visibility_off_rounded : Icons.visibility_rounded,
        color: Colors.grey,
      ),
      onPressed: onPressed,
    );
  }
}

// ── Skip warning dialog ────────────────────────────────────────────────────────

/// Confirmation dialog shown when the user taps "Skip for now".
///
/// Explicitly lists the features that will be unavailable without credentials
/// so the user makes an informed choice, then returns `true` (skip) or
/// `false` (go back) via [Navigator.pop].
class _SkipWarningDialog extends StatelessWidget {
  const _SkipWarningDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1E1E1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 26),
          SizedBox(width: 10),
          Text('Skip Setup?', style: TextStyle(color: Colors.white, fontSize: 18)),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Without API keys, the following features will be disabled:',
            style: TextStyle(color: Colors.grey[400], fontSize: 13.5, height: 1.5),
          ),
          const SizedBox(height: 12),
          _bullet(
            Icons.movie_filter_rounded,
            'Trending movie discovery (requires TMDB key)',
            Colors.redAccent,
          ),
          const SizedBox(height: 6),
          _bullet(
            Icons.search_rounded,
            'Movie search (requires TMDB key)',
            Colors.redAccent,
          ),
          const SizedBox(height: 6),
          _bullet(
            Icons.cloud_upload_rounded,
            'Adding movies to Radarr (requires both keys)',
            Colors.redAccent,
          ),
          const SizedBox(height: 16),
          // Info callout — reassures users they can configure later.
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.amber.withOpacity(0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.amber.withOpacity(0.25)),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded, color: Colors.amber, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'You can add credentials at any time via the Settings screen.',
                    style: TextStyle(color: Colors.amber[200], fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false), // go back to onboarding
          child: const Text('Go Back', style: TextStyle(color: Colors.grey)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true), // confirm skip
          child: const Text(
            'Skip Anyway',
            style: TextStyle(color: Colors.amber, fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }

  /// Renders a single icon + text bullet point for the feature list.
  Widget _bullet(IconData icon, String text, Color color) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: TextStyle(color: Colors.grey[400], fontSize: 13)),
        ),
      ],
    );
  }
}
