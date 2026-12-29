import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../playback/playback_info_sections.dart' show videoCodecName;
import '../../util/audio_labels.dart';
import '../models/aggregated_item.dart';
import '../utils/video_range_label.dart';

/// What the list shows about the selected movie besides what its row has.
typedef MovieSummary = ({
  String? tagline,
  String? overview,
  String? director,
  DateTime? premiereDate,

  /// The file's resolution, codecs and channels, like "1080p" and "H.264".
  List<String> media,
});

/// What the movie list reads after the library itself: the summary of the
/// selected movie and the looked up ratings of the rows on screen. Both wait
/// until the selection or the scroll settles.
class MovieListDetails extends ChangeNotifier {
  MovieListDetails({required this.fetchItem, required this.fetchRatings});

  static const settle = Duration(milliseconds: 300);

  /// Each rating can cost the server a request to MDBList, which limits them.
  static const _ratingConcurrency = 3;

  final Future<Map<String, dynamic>> Function(AggregatedItem item) fetchItem;
  final Future<Map<String, double>?> Function(AggregatedItem item) fetchRatings;

  final _summaries = <String, MovieSummary>{};
  final _ratings = <String, Map<String, double>>{};
  final _ratingsInFlight = <String>{};
  List<AggregatedItem> _wanted = const [];
  Timer? _summaryTimer;
  Timer? _ratingsTimer;
  bool _disposed = false;

  static String _key(AggregatedItem item) => '${item.serverId}:${item.id}';

  /// Null until it's read.
  MovieSummary? summaryOf(AggregatedItem item) => _summaries[_key(item)];

  Map<String, double> ratingsOf(AggregatedItem item) =>
      _ratings[_key(item)] ?? const {};

  void select(AggregatedItem item) {
    _summaryTimer?.cancel();
    if (_summaries.containsKey(_key(item))) return;
    _summaryTimer = Timer(settle, () => unawaited(_readSummary(item)));
  }

  Future<void> _readSummary(AggregatedItem item) async {
    try {
      final read = AggregatedItem(
        id: item.id,
        serverId: item.serverId,
        rawData: await fetchItem(item),
      );
      // Kept under its own movie, so a late answer never shows for another.
      _summaries[_key(item)] = _summaryFrom(read);
      if (!_disposed) notifyListeners();
    } catch (e) {
      // Selecting the movie again retries.
      debugPrint('Failed to load the movie summary: $e');
    }
  }

  static MovieSummary _summaryFrom(AggregatedItem item) {
    final directors = [
      for (final person in item.people)
        if (person['Type'] == 'Director')
          if (person['Name'] case final String name when name.isNotEmpty) name,
    ];
    final video = item.videoCodec;
    final stream = item.mediaStreams
        .where((stream) => stream['Type'] == 'Video')
        .firstOrNull;
    final range = stream == null ? null : videoRangeLabel(stream);
    return (
      tagline: item.tagline,
      overview: item.overview,
      director: directors.isEmpty ? null : directors.join(', '),
      premiereDate: item.premiereDate,
      media: [
        ?item.videoResolution,
        if (range != null && range != 'SDR') range,
        if (video != null && video.isNotEmpty) videoCodecName(video),
        ?audioLabelFromProfileCodec(item.audioProfile, item.audioCodec),
        ?item.channelLayout,
      ],
    );
  }

  /// Looks up the ratings of [items], dropping rows that scrolled away before
  /// their turn came.
  void showRatingsFor(List<AggregatedItem> items) {
    _wanted = items;
    _ratingsTimer?.cancel();
    if (items.every((item) => _ratings.containsKey(_key(item)))) return;
    _ratingsTimer = Timer(settle, _pumpRatings);
  }

  void _pumpRatings() {
    if (_disposed) return;
    for (final item in _wanted) {
      if (_ratingsInFlight.length >= _ratingConcurrency) return;
      final key = _key(item);
      if (_ratings.containsKey(key) || !_ratingsInFlight.add(key)) continue;
      unawaited(_readRatings(item, key));
    }
  }

  Future<void> _readRatings(AggregatedItem item, String key) async {
    Map<String, double>? ratings;
    try {
      ratings = await fetchRatings(item);
    } catch (e) {
      debugPrint('Failed to load the movie ratings: $e');
    }
    _ratingsInFlight.remove(key);
    // A movie without an answer isn't asked for again until the library is
    // opened again, so scrolling doesn't repeat failed lookups.
    _ratings[key] = ratings ?? const {};
    if (_disposed) return;
    notifyListeners();
    _pumpRatings();
  }

  @override
  void dispose() {
    _disposed = true;
    _summaryTimer?.cancel();
    _ratingsTimer?.cancel();
    super.dispose();
  }
}
