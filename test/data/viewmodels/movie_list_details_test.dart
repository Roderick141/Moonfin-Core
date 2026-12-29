import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/viewmodels/movie_list_details.dart';

AggregatedItem _movie(int i) =>
    AggregatedItem(id: 'm$i', serverId: 's', rawData: {'Id': 'm$i'});

void main() {
  test('reads the summary of the movie the selection settles on, once', () {
    fakeAsync((async) {
      final read = <String>[];
      final details = MovieListDetails(
        fetchItem: (item) async {
          read.add(item.id);
          return {
            'Overview': 'About ${item.id}',
            'Taglines': ['Tag'],
          };
        },
        fetchRatings: (_) async => null,
      );
      details
        ..select(_movie(0))
        ..select(_movie(1))
        ..select(_movie(2));
      expect(read, isEmpty);
      async.elapse(MovieListDetails.settle);
      expect(read, ['m2']);
      final summary = details.summaryOf(_movie(2));
      expect(summary?.tagline, 'Tag');
      expect(summary?.overview, 'About m2');
      expect(summary?.director, isNull);
      expect(summary?.media, isEmpty);

      details.select(_movie(2));
      async.elapse(MovieListDetails.settle);
      expect(read, ['m2']);
      details.dispose();
    });
  });

  test('reads the director, the release date and the file', () {
    fakeAsync((async) {
      final details = MovieListDetails(
        fetchItem: (_) async => {
          'PremiereDate': '1998-03-14T00:00:00.0000000Z',
          'People': [
            {'Name': 'Actor', 'Type': 'Actor'},
            {'Name': 'One', 'Type': 'Director'},
            {'Name': 'Two', 'Type': 'Director'},
          ],
          'MediaStreams': [
            {
              'Type': 'Video',
              'Codec': 'hevc',
              'Width': 3840,
              'Height': 1600,
              'VideoRangeType': 'HDR10',
            },
            {
              'Type': 'Audio',
              'Codec': 'dts',
              'Profile': 'DTS-HD MA',
              'Channels': 8,
            },
          ],
        },
        fetchRatings: (_) async => null,
      );
      details.select(_movie(0));
      async.elapse(MovieListDetails.settle);
      final summary = details.summaryOf(_movie(0))!;
      expect(summary.director, 'One, Two');
      expect(summary.premiereDate?.year, 1998);
      expect(summary.media, ['4K', 'HDR10', 'HEVC', 'DTS-HD MA', '7.1']);
      details.dispose();
    });
  });

  test('a late summary stays with its own movie', () {
    fakeAsync((async) {
      final answers = {
        for (final id in ['m0', 'm1']) id: Completer<Map<String, dynamic>>(),
      };
      final details = MovieListDetails(
        fetchItem: (item) => answers[item.id]!.future,
        fetchRatings: (_) async => null,
      );
      details.select(_movie(0));
      async.elapse(MovieListDetails.settle);
      details.select(_movie(1));
      async.elapse(MovieListDetails.settle);
      answers['m1']!.complete({'Overview': 'one'});
      async.flushMicrotasks();
      answers['m0']!.complete({'Overview': 'zero'});
      async.flushMicrotasks();
      expect(details.summaryOf(_movie(1))?.overview, 'one');
      expect(details.summaryOf(_movie(0))?.overview, 'zero');
      details.dispose();
    });
  });

  test('a failed summary is read again on the next selection', () {
    fakeAsync((async) {
      var calls = 0;
      final details = MovieListDetails(
        fetchItem: (_) async {
          if (calls++ == 0) throw StateError('offline');
          return {'Overview': 'back'};
        },
        fetchRatings: (_) async => null,
      );
      for (var i = 0; i < 2; i++) {
        details.select(_movie(0));
        async.elapse(MovieListDetails.settle);
      }
      expect(details.summaryOf(_movie(0))?.overview, 'back');
      details.dispose();
    });
  });

  test('ratings load three at a time, for the rows still on screen', () {
    fakeAsync((async) {
      final asked = <String, Completer<Map<String, double>?>>{};
      final details = MovieListDetails(
        fetchItem: (_) async => const {},
        fetchRatings: (item) => (asked[item.id] = Completer()).future,
      );
      details.showRatingsFor([for (var i = 0; i < 6; i++) _movie(i)]);
      expect(asked, isEmpty);
      async.elapse(MovieListDetails.settle);
      expect(asked.keys, ['m0', 'm1', 'm2']);

      // Scrolled on before the rest had their turn.
      details.showRatingsFor([_movie(9)]);
      asked['m0']!.complete({'imdb': 7.8});
      async.elapse(MovieListDetails.settle);
      expect(asked.keys, ['m0', 'm1', 'm2', 'm9']);
      expect(details.ratingsOf(_movie(0)), {'imdb': 7.8});
      details.dispose();
    });
  });

  test('a movie without ratings is not asked for again', () {
    fakeAsync((async) {
      var calls = 0;
      final details = MovieListDetails(
        fetchItem: (_) async => const {},
        fetchRatings: (_) async {
          calls++;
          return null;
        },
      );
      for (var i = 0; i < 3; i++) {
        details.showRatingsFor([_movie(0)]);
        async.elapse(MovieListDetails.settle);
      }
      expect(calls, 1);
      details.dispose();
    });
  });
}
