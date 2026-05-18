// lib/main.dart
//
// Application entry point and root widget.
//
// Startup sequence:
//   1. Lock orientation to portrait-up (card swiper UX is portrait-only).
//   2. Configure the system status-bar to be transparent with light icons so
//      the dark background bleeds through cleanly.
//   3. Initialise SettingsService (loads SharedPreferences synchronously).
//   4. Check whether the user has previously completed onboarding.
//   5. Launch SwipearrApp, routing to either OnboardingScreen or HomeScreen.
//
// Theme architecture:
//   SwipearrApp wraps MaterialApp in a ValueListenableBuilder so any change to
//   AppSettings (theme mode, accent colour) triggers a full MaterialApp rebuild.
//   This makes the entire app re-theme in real time without a restart.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'models/app_settings.dart';
import 'services/settings_service.dart';
import 'screens/onboarding_screen.dart';
import 'screens/home_screen.dart';

/// App entry point.
///
/// All async setup (SharedPreferences, orientation lock, system chrome) must
/// complete before [runApp] is called, hence the `async` main and
/// `WidgetsFlutterBinding.ensureInitialized()` guard.
void main() async {
  // Required before any async plugin calls in main().
  WidgetsFlutterBinding.ensureInitialized();

  // Lock to portrait — the card swiper is designed for portrait use only.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  // Status bar: transparent background, light icons (visible on dark scaffold).
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  // Load persisted settings (Radarr URL, API keys, preferences) from disk.
  await SettingsService.init();

  // Decide the initial route: onboarding for first-run, home for returning users.
  final showOnboarding = !await SettingsService.hasCompletedOnboarding();
  runApp(SwipearrApp(showOnboarding: showOnboarding));
}

/// Root widget for Swipearr.
///
/// Listens to [SettingsService.notifier] so the [MaterialApp] is rebuilt —
/// and the active theme / accent colour updated — whenever settings change,
/// without requiring an app restart.
class SwipearrApp extends StatelessWidget {
  /// Whether to show [OnboardingScreen] instead of [HomeScreen] on first launch.
  final bool showOnboarding;

  const SwipearrApp({super.key, required this.showOnboarding});

  @override
  Widget build(BuildContext context) {
    // Rebuild MaterialApp whenever settings change so theme / accent apply live.
    return ValueListenableBuilder<AppSettings>(
      valueListenable: SettingsService.notifier,
      builder: (_, settings, __) {
        final accent = _accentColor(settings.accentColor);
        return MaterialApp(
          title: 'Swipearr',
          debugShowCheckedModeBanner: false,
          themeMode: _resolveThemeMode(settings.themeMode),
          theme:     _lightTheme(accent),
          darkTheme: _darkTheme(accent),
          // Route to onboarding on first run; home on every subsequent launch.
          home: showOnboarding ? const OnboardingScreen() : const HomeScreen(),
        );
      },
    );
  }

  // ── Helpers ──────────────────────────────────────────────────────────────

  /// Parses a six-character hex colour string (e.g. `"E50914"`) into a [Color].
  ///
  /// Falls back to the default Netflix red if the string is malformed or missing.
  static Color _accentColor(String hex) {
    try {
      return Color(int.parse('0xFF$hex'));
    } catch (_) {
      return const Color(0xFFE50914); // default red
    }
  }

  /// Maps the user's string preference (`'light'` / `'dark'` / `'system'`)
  /// to a Flutter [ThemeMode] enum value.
  static ThemeMode _resolveThemeMode(String mode) {
    switch (mode) {
      case 'light':  return ThemeMode.light;
      case 'dark':   return ThemeMode.dark;
      default:       return ThemeMode.system; // 'system' or any unrecognised value
    }
  }

  // ── Dark theme ────────────────────────────────────────────────────────────

  /// Builds the dark [ThemeData] from [ThemeData.dark] with Swipearr-specific
  /// overrides for scaffold, app bar, bottom nav, buttons, switches, and snackbars.
  ///
  /// All colour constants are hardcoded rather than derived from the seed colour
  /// so that the dark chrome looks consistent regardless of accent choice.
  static ThemeData _darkTheme(Color accent) {
    return ThemeData.dark().copyWith(
      colorScheme: ColorScheme.dark(
        primary:   accent,
        secondary: accent,
        surface:   const Color(0xFF1C1C1C),
      ),
      scaffoldBackgroundColor: const Color(0xFF141414),
      dividerColor: const Color(0xFF2A2A2A),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF141414),
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: Colors.white,
          fontSize: 22,
          fontWeight: FontWeight.bold,
          letterSpacing: -0.3,
        ),
        iconTheme: IconThemeData(color: Colors.white),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: const Color(0xFF1A1A1A),
        selectedItemColor: accent,
        unselectedItemColor: const Color(0xFF6B6B6B),
        type: BottomNavigationBarType.fixed,
        elevation: 0,
        selectedLabelStyle:   const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        unselectedLabelStyle: const TextStyle(fontSize: 11),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      switchTheme: _switchTheme(accent),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF2A2A2A),
        contentTextStyle: const TextStyle(color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  // ── Light theme ───────────────────────────────────────────────────────────

  /// Builds the light [ThemeData] mirroring the dark variant's structure but
  /// with a white scaffold and light-mode surface colours.
  static ThemeData _lightTheme(Color accent) {
    return ThemeData.light().copyWith(
      colorScheme: ColorScheme.light(
        primary:   accent,
        secondary: accent,
        surface:   Colors.white,
      ),
      scaffoldBackgroundColor: const Color(0xFFF2F2F7),
      dividerColor: const Color(0xFFE0E0E0),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: Color(0xFF1A1A1A),
          fontSize: 22,
          fontWeight: FontWeight.bold,
          letterSpacing: -0.3,
        ),
        iconTheme: IconThemeData(color: Color(0xFF1A1A1A)),
        // Prevent Material 3 from adding a tint to the app bar surface.
        surfaceTintColor: Colors.transparent,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: Colors.white,
        selectedItemColor: accent,
        unselectedItemColor: const Color(0xFF9E9E9E),
        type: BottomNavigationBarType.fixed,
        elevation: 0,
        selectedLabelStyle:   const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        unselectedLabelStyle: const TextStyle(fontSize: 11),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      switchTheme: _switchTheme(accent),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        // Keep snackbar dark even in light mode for legibility.
        backgroundColor: const Color(0xFF2A2A2A),
        contentTextStyle: const TextStyle(color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  /// Shared [SwitchThemeData] used by both light and dark themes.
  ///
  /// Uses [WidgetStateProperty.resolveWith] to tint the thumb and track with
  /// the accent colour only when the switch is in the selected (on) state.
  static SwitchThemeData _switchTheme(Color accent) => SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? accent : null,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? accent.withOpacity(0.4)
              : null,
        ),
      );
}
