// lib/screens/home_screen.dart
//
// Root shell of the app — hosts the bottom navigation bar and owns the
// two primary screens ([SwiperScreen] and [SearchScreen]).
//
// Architecture note — IndexedStack vs Navigator:
//   We use [IndexedStack] rather than a nested [Navigator] so both screens
//   stay alive and retain their full state (loaded movie batches, scroll
//   positions, search queries, library index) even when the user switches
//   tabs. This trades a small amount of memory for a significantly smoother
//   tab-switch experience — no re-fetching, no blank flash, no lost input.
//
// Settings navigation:
//   Settings is pushed as a full-screen route (not a tab) via the AppBar
//   action icon. This keeps the bottom navigation clean and matches the
//   convention that settings is a "destination you visit" rather than a
//   primary content area.

import 'package:flutter/material.dart';
import 'swiper_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

/// Top-level shell widget that provides the app bar, bottom navigation bar,
/// and hosts [SwiperScreen] (Discover tab) and [SearchScreen] (Search tab).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// Index of the currently visible tab (0 = Discover, 1 = Search).
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF141414),
      appBar: AppBar(
        title: const Text('Swipearr'),
        actions: [
          // Settings is a full-screen push, not a tab, so it lives in the
          // AppBar action area rather than the bottom navigation bar.
          IconButton(
            icon: const Icon(Icons.settings_rounded),
            tooltip: 'Settings',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      // IndexedStack keeps both screens alive and preserves their state
      // (loaded movies, scroll position, search query) across tab switches.
      body: IndexedStack(
        index: _tab,
        children: const [SwiperScreen(), SearchScreen()],
      ),
      bottomNavigationBar: Container(
        // Hairline top border separates the nav bar from the content area.
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0xFF2A2A2A), width: 0.5)),
        ),
        child: BottomNavigationBar(
          currentIndex: _tab,
          onTap: (i) => setState(() => _tab = i),
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.movie_filter_rounded),
              label: 'Discover',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.search_rounded),
              label: 'Search',
            ),
          ],
        ),
      ),
    );
  }
}
