import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/movie.dart';

class TmdbService {
  static const _base = 'https://api.themoviedb.org/3';

  final String apiKey;
  final Duration timeout;

  const TmdbService({
    required this.apiKey,
    this.timeout = const Duration(seconds: 15),
  });

  Future<List<Movie>> fetchTrendingMovies({
    int page = 1,
    String window = 'week',
    bool includeAdult = false,
    String language = 'en-US',
    bool hideUnreleased = false,
  }) async {
    final uri = Uri.parse(
      '$_base/trending/movie/$window'
      '?api_key=$apiKey'
      '&page=$page'
      '&language=$language'
      '&include_adult=$includeAdult',
    );
    final movies = await _fetchList(uri);
    if (!hideUnreleased) return movies;
    return _filterReleased(movies);
  }

  Future<List<Movie>> searchMovies(
    String query, {
    int page = 1,
    bool includeAdult = false,
    String language = 'en-US',
    bool hideUnreleased = false,
  }) async {
    if (query.trim().isEmpty) return [];
    final uri = Uri.parse(
      '$_base/search/movie'
      '?api_key=$apiKey'
      '&query=${Uri.encodeQueryComponent(query)}'
      '&page=$page'
      '&language=$language'
      '&include_adult=$includeAdult',
    );
    final movies = await _fetchList(uri);
    if (!hideUnreleased) return movies;
    return _filterReleased(movies);
  }

  // ── Private helpers ───────────────────────────────────────────────────────

  Future<List<Movie>> _fetchList(Uri uri) async {
    final response = await http.get(uri).timeout(timeout);

    if (response.statusCode == 401) {
      throw Exception('Invalid TMDB API key — please check Settings.');
    }
    if (response.statusCode != 200) {
      throw Exception('TMDB error ${response.statusCode}.');
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final results = data['results'] as List<dynamic>? ?? [];
    return results.whereType<Map<String, dynamic>>().map(Movie.fromJson).toList();
  }

  /// Keeps only movies whose release date is today or in the past.
  static List<Movie> _filterReleased(List<Movie> movies) {
    final now = DateTime.now();
    return movies.where((m) {
      final rd = m.releaseDate;
      if (rd == null || rd.isEmpty) return false;
      try {
        final released = DateTime.parse(rd);
        return !released.isAfter(DateTime(now.year, now.month, now.day));
      } catch (_) {
        return false;
      }
    }).toList();
  }
}
