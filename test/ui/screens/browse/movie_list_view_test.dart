import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/services/background_service.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/row_data_source.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/movie_list_preferences.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/browse/library_browse_screen.dart';
import 'package:moonfin/ui/screens/browse/movie_list_view.dart';
import 'package:moonfin/ui/theme/app_theme.dart';
import 'package:moonfin/ui/widgets/media_card.dart';
import 'package:moonfin/ui/widgets/overlay_sheet.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart' hide ImageType;

import '../../widgets/bottom_nav/bottom_nav_fakes.dart';

class _MockClient extends Mock implements MediaServerClient {}

class _MockClientFactory extends Mock implements MediaServerClientFactory {}

class _MockPluginSync extends Mock implements PluginSyncService {}

class _MockImageApi extends Mock implements ImageApi {}

class _FakeBackgroundService extends Fake implements BackgroundService {
  @override
  Stream<String?> get backgroundStream => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeMdbList extends Fake implements MdbListRepository {
  final asked = <String>[];

  @override
  Future<Map<String, double>?> getRatingsForItem(
    AggregatedItem item, {
    MediaServerClient? resolveClient,
    bool episodeRatingsEnabled = false,
  }) async {
    asked.add(item.id);
    return {'imdb': 7.8, 'tomatoes_audience': 82};
  }
}

var genres = ['Drama'];

const _movieCount = 60;

Key _row(int index) => ValueKey('movie-row-http://server-movie-$index');

class _LibraryItemsApi extends Fake implements ItemsApi {
  _LibraryItemsApi(this.collectionType);

  final String collectionType;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #getItem) {
      final id = invocation.positionalArguments.first as String;
      return Future.value(
        id == 'lib-1'
            ? {
                'Id': 'lib-1',
                'Name': 'Movies',
                'Type': 'CollectionFolder',
                'CollectionType': collectionType,
              }
            : {
                'Id': id,
                'Overview': 'Summary of $id',
                'Taglines': ['Tagline of $id'],
                'PremiereDate': '1998-03-14T00:00:00.0000000Z',
                'People': [
                  {'Name': 'An Actor', 'Type': 'Actor'},
                  {'Name': 'Dana Director', 'Type': 'Director'},
                ],
                'MediaStreams': [
                  {
                    'Type': 'Video',
                    'Codec': 'h264',
                    'Width': 1920,
                    'Height': 800,
                  },
                  {'Type': 'Audio', 'Codec': 'dts', 'Channels': 6},
                ],
              },
      );
    }
    final start = invocation.namedArguments[#startIndex] as int? ?? 0;
    return Future.value({
      'Items': [
        for (var i = start; i < _movieCount; i++)
          {
            'Id': 'movie-$i',
            'Name': 'Movie $i',
            'Type': 'Movie',
            'ProductionYear': 1960 + i,
            'RunTimeTicks':
                const Duration(hours: 2, minutes: 5).inMicroseconds * 10,
            'CriticRating': 91,
            'CommunityRating': 8.1,
            'OfficialRating': 'PG',
            'Genres': genres,
            'UserData': {'Played': i == 1, 'IsFavorite': false},
          },
      ],
      'TotalRecordCount': _movieCount,
    });
  }
}

void main() {
  late UserPreferences prefs;
  late _FakeMdbList mdbList;
  late _MockPluginSync plugin;

  void useLibrary(String collectionType) {
    final client = _MockClient();
    when(() => client.baseUrl).thenReturn('http://server');
    when(() => client.userId).thenReturn('user-1');
    when(() => client.serverType).thenReturn(ServerType.jellyfin);
    when(() => client.itemsApi).thenReturn(_LibraryItemsApi(collectionType));
    when(() => client.imageApi).thenReturn(_MockImageApi());
    final factory = _MockClientFactory();
    when(() => factory.clientForServerOrActive(any())).thenReturn(client);
    GetIt.instance
      ..unregister<MediaServerClientFactory>()
      ..registerSingleton<MediaServerClientFactory>(factory)
      ..registerSingleton<MediaServerClient>(client)
      ..registerSingleton<RowDataSource>(RowDataSource(client));
  }

  setUp(() async {
    prefs = (await setUpBottomNav()).prefs;
    PlatformDetection.setInterfaceLayout(InterfaceLayout.desktop);
    await prefs.set(MovieListPreferences.layout('lib-1'), LibraryLayout.list);
    mdbList = _FakeMdbList();
    plugin = _MockPluginSync();
    when(() => plugin.seerrAvailable).thenReturn(false);
    when(() => plugin.pluginAvailable).thenReturn(true);
    when(() => plugin.calendarAvailable).thenReturn(false);
    GetIt.instance
      ..unregister<PluginSyncService>()
      ..registerSingleton<PluginSyncService>(plugin)
      ..registerSingleton<MdbListRepository>(mdbList)
      ..registerSingleton<BackgroundService>(_FakeBackgroundService());
  });

  tearDown(() {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.automatic);
    tearDownBottomNav();
  });

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/library',
      routes: [
        GoRoute(
          path: '/library',
          builder: (_, _) => const LibraryBrowseScreen(libraryId: 'lib-1'),
        ),
      ],
      errorBuilder: (_, state) => Scaffold(body: Text('at ${state.uri.path}')),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: AppTheme.buildTheme(ThemeRegistry.active),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('starts on the first movie and follows the arrow keys', (
    tester,
  ) async {
    useLibrary('movies');
    await pump(tester);
    expect(find.byType(MediaCard), findsNothing);
    expect(find.text('Summary of movie-0'), findsOneWidget);

    await tester.tap(find.text('Movie 1'));
    await settle(tester);
    expect(find.text('Summary of movie-1'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    expect(primaryFocus?.debugLabel, 'grid_item:2');
    expect(find.text('Summary of movie-2'), findsOneWidget);
    expect(find.text('Tagline of movie-2'), findsOneWidget);
  });

  testWidgets('a click on the movie it starts on opens it', (tester) async {
    useLibrary('movies');
    await pump(tester);
    await tester.tap(find.text('Movie 0').first);
    await settle(tester);
    expect(find.textContaining('at /'), findsOneWidget);
  });

  testWidgets('keys past the last built row land on it', (tester) async {
    useLibrary('movies');
    await pump(tester);
    await tester.tap(find.text('Movie 1'));
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await settle(tester);
    expect(primaryFocus?.debugLabel, 'grid_item:31');
    expect(primaryFocus?.context?.mounted, isTrue);
    expect(find.text('Summary of movie-31'), findsOneWidget);
  });

  testWidgets('a second click opens the movie', (tester) async {
    useLibrary('movies');
    await pump(tester);
    await tester.tap(find.text('Movie 3'));
    await settle(tester);
    expect(find.byType(MovieListView), findsOneWidget);
    await tester.tap(find.text('Movie 3').first);
    await settle(tester);
    expect(find.textContaining('at /'), findsOneWidget);
    expect(find.byType(MovieListView).hitTestable(), findsNothing);
  });

  testWidgets('puts the summary under or beside the list', (tester) async {
    useLibrary('movies');
    await pump(tester);
    Rect summary() => tester.getRect(find.text('Summary of movie-0'));
    Rect row() => tester.getRect(find.text('Movie 2'));
    Rect list() => tester.getRect(find.byType(CustomScrollView));
    expect(summary().top, greaterThan(list().bottom));

    await prefs.set(MovieListPreferences.summary, MovieListSummary.right);
    await settle(tester);
    expect(summary().left, greaterThan(list().right));
    expect(row().left, greaterThan(200));
  });

  testWidgets('shows only the details that are turned on', (tester) async {
    useLibrary('movies');
    await pump(tester);
    expect(find.text('2h 5m'), findsWidgets);
    expect(find.text('1960'), findsOneWidget);
    expect(find.text('91%'), findsWidgets);
    expect(find.text('Drama'), findsNothing);

    await MovieListPreferences.toggleInfo(
      prefs,
      MovieListLine.first,
      MovieListInfo.duration,
    );
    await MovieListPreferences.toggleInfo(
      prefs,
      MovieListLine.first,
      MovieListInfo.genres,
    );
    await settle(tester);
    expect(find.text('2h 5m'), findsNothing);
    expect(find.text('Drama'), findsWidgets);
  });

  testWidgets('an extended list has a second line with its own details', (
    tester,
  ) async {
    useLibrary('movies');
    await pump(tester);
    final compact = tester.getSize(find.byKey(_row(2))).height;
    await prefs.set(MovieListPreferences.extended, true);
    await settle(tester);
    final row = tester.getRect(find.byKey(_row(2)));
    expect(row.height, greaterThan(compact));
    Rect inRow(String text) => tester.getRect(
      find.descendant(of: find.byKey(_row(2)), matching: find.text(text)),
    );
    expect(inRow('Drama').top, greaterThan(inRow('Movie 2').top));
    expect(inRow('Drama').left, inRow('Movie 2').left);
    expect(inRow('  ·  PG').left, greaterThanOrEqualTo(inRow('Drama').right));
    expect(inRow('91%').right, greaterThan(row.right - 30));

    await MovieListPreferences.toggleInfo(
      prefs,
      MovieListLine.second,
      MovieListInfo.genres,
    );
    await MovieListPreferences.toggleInfo(
      prefs,
      MovieListLine.second,
      MovieListInfo.community,
    );
    await settle(tester);
    expect(inRow('PG').left, inRow('Movie 2').left);
    expect(inRow('8.1').right, inRow('91%').right);
    expect(inRow('8.1').top, greaterThan(inRow('91%').top));
  });

  for (final layout in LibraryLayout.values) {
    if (layout == LibraryLayout.grid) continue;
    for (final extended in [false, true]) {
      for (final size in const [Size(1150, 647), Size(2560, 900)]) {
        testWidgets(
          '${layout.name} fits ${size.width.toInt()} wide, extended $extended',
          (tester) async {
            await prefs.set(MovieListPreferences.layout('lib-1'), layout);
            await prefs.set(MovieListPreferences.extended, extended);
            await prefs.set(
              MovieListPreferences.summary,
              MovieListSummary.right,
            );
            useLibrary('movies');
            await pump(tester, size: size);
            await settle(tester);
            expect(tester.takeException(), isNull);
            expect(find.text('Summary of movie-0'), findsOneWidget);

            final row = tester.getRect(find.byKey(_row(1)));
            Rect inRow(String text) => tester.getRect(
              find.descendant(
                of: find.byKey(_row(1)),
                matching: find.text(text),
              ),
            );
            expect(inRow('Movie 1').left, lessThan(row.left + 100));
            final facts = layout != LibraryLayout.list;
            expect(find.text('1080p'), facts ? findsOneWidget : findsNothing);
            expect(find.text('H.264'), facts ? findsOneWidget : findsNothing);
            if (layout == LibraryLayout.infoPanel) {
              expect(find.text('Dana Director'), findsOneWidget);
            }
            // The details a row has are at its end, never under the title.
            if (find.text('2h 5m').evaluate().length > 1) {
              expect(inRow('2h 5m').left, greaterThan(row.center.dx));
            }

            await tester.tap(find.text('Movie 1').first);
            await settle(tester);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            await settle(tester);
            expect(primaryFocus?.debugLabel, 'grid_item:2');
            expect(find.text('Summary of movie-2'), findsOneWidget);
          },
        );
      }
    }
  }

  testWidgets('a long list of genres leaves the age rating whole', (
    tester,
  ) async {
    await prefs.set(MovieListPreferences.extended, true);
    await prefs.set(MovieListPreferences.summary, MovieListSummary.right);
    genres = ['Science Fiction', 'Adventure', 'Documentary'];
    addTearDown(() => genres = ['Drama']);
    useLibrary('movies');
    await pump(tester, size: const Size(1150, 647));
    final rating = find.descendant(
      of: find.byKey(_row(1)),
      matching: find.text('  ·  PG'),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: rating, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      paragraph.size.width,
      greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity)),
    );
  });

  group('on a TV', () {
    setUp(() => PlatformDetection.setInterfaceLayout(InterfaceLayout.tv));

    Future<void> down(WidgetTester tester, int times) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 200));
      }
      await settle(tester);
    }

    Future<void> focusFirst(WidgetTester tester) async {
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(_row(0)),
            matching: find.text('Movie 0'),
          ),
        ),
      ).requestFocus();
      await settle(tester);
    }

    ScrollPosition position(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(MovieListView),
            matching: find.byType(Scrollable),
          ),
        )
        .position;

    /// The rows line up with the edges of the list, and [index] is one of them.
    void expectWholeRows(WidgetTester tester, int index) {
      final list = tester.getRect(
        find.descendant(
          of: find.byType(MovieListView),
          matching: find.byType(CustomScrollView),
        ),
      );
      final row = tester.getRect(find.byKey(_row(index)));
      expect(row.top, greaterThanOrEqualTo(list.top - 0.1));
      expect(row.bottom, lessThanOrEqualTo(list.bottom + 0.1));
      expect((row.top - list.top) % row.height, closeTo(0, 0.1));
      expect(list.height % row.height, closeTo(0, 0.1));
    }

    for (final layout in LibraryLayout.values) {
      if (layout == LibraryLayout.grid) continue;

      testWidgets('${layout.name} answers Left and Back like the others', (
        tester,
      ) async {
        await prefs.set(MovieListPreferences.layout('lib-1'), layout);
        useLibrary('movies');
        await pump(tester, size: const Size(1150, 647));
        await focusFirst(tester);
        while (position(tester).pixels == 0) {
          await down(tester, 1);
        }
        expect(InlineBackInterceptor.handleBack(), isTrue);
        await settle(tester);
        expect(position(tester).pixels, 0);
        expect(primaryFocus?.debugLabel, 'grid_item:0');
        expect(InlineBackInterceptor.handleBack(), isFalse);

        await down(tester, 2);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await settle(tester);
        expect(primaryFocus?.debugLabel, 'library_home_button');
      });

      testWidgets('${layout.name} keeps the selected row in view', (
        tester,
      ) async {
        await prefs.set(MovieListPreferences.layout('lib-1'), layout);
        await prefs.set(MovieListPreferences.summary, MovieListSummary.right);
        useLibrary('movies');
        await pump(tester, size: const Size(1150, 647));
        await focusFirst(tester);
        await down(tester, 25);
        expectWholeRows(tester, 25);
        // The Display dialog has the focus while these change.
        await tester.tap(find.byIcon(Icons.settings).first);
        await settle(tester);
        await prefs.set(MovieListPreferences.extended, true);
        await settle(tester);
        expectWholeRows(tester, 25);
        await prefs.set(
          MovieListPreferences.layout('lib-1'),
          layout == LibraryLayout.fanart
              ? LibraryLayout.wide
              : LibraryLayout.fanart,
        );
        await settle(tester);
        expectWholeRows(tester, 25);
        await prefs.set(MovieListPreferences.extended, false);
        await settle(tester);
        expectWholeRows(tester, 25);
        Navigator.of(tester.element(find.byType(Dialog))).pop();
        await settle(tester);
        expect(primaryFocus?.debugLabel, 'grid_item:25');
        expectWholeRows(tester, 25);
      });
    }
  });

  testWidgets('looks up scores for the rows on screen only', (tester) async {
    await prefs.set(UserPreferences.enableAdditionalRatings, true);
    useLibrary('movies');
    await pump(tester);
    for (var i = 0; i < 10; i++) {
      await settle(tester);
    }
    expect(find.text('7.8'), findsWidgets);
    expect(mdbList.asked, contains('movie-0'));
    expect(mdbList.asked, isNot(contains('movie-50')));
    expect(mdbList.asked.toSet().length, mdbList.asked.length);
  });

  testWidgets('asks for no scores with Additional Ratings off', (tester) async {
    useLibrary('movies');
    await pump(tester);
    await settle(tester);
    expect(mdbList.asked, isEmpty);
    expect(find.text('Movie 0'), findsWidgets);
  });

  testWidgets('a phone taps to select and again to open', (tester) async {
    PlatformDetection.setInterfaceLayout(InterfaceLayout.phone);
    useLibrary('movies');
    await pump(tester, size: const Size(400, 800));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Movie 2'));
    await settle(tester);
    expect(find.text('Summary of movie-2'), findsOneWidget);
    await tester.tap(find.text('Movie 2').first);
    await settle(tester);
    expect(find.byType(MovieListView).hitTestable(), findsNothing);
  });

  testWidgets('other libraries keep the grid', (tester) async {
    useLibrary('tvshows');
    await pump(tester);
    expect(find.byType(MovieListView), findsNothing);
    expect(find.byType(MediaCard), findsWidgets);
  });

  testWidgets('the Display dialog switches the layout and its details', (
    tester,
  ) async {
    await prefs.set(MovieListPreferences.layout('lib-1'), LibraryLayout.grid);
    useLibrary('movies');
    await pump(tester, size: const Size(1280, 1700));
    expect(find.byType(MovieListView), findsNothing);

    await tester.tap(find.byIcon(Icons.settings).first);
    await settle(tester);
    expect(find.text('Scroll Direction'), findsOneWidget);
    await tester.tap(find.text('List'));
    await settle(tester);
    expect(find.byType(MovieListView), findsOneWidget);
    expect(find.text('Scroll Direction'), findsNothing);

    await tester.tap(find.text('Right'));
    await settle(tester);
    expect(prefs.get(MovieListPreferences.summary), MovieListSummary.right);
    await tester.tap(find.text('Age Rating'));
    await settle(tester);
    expect(
      MovieListPreferences.info(prefs, MovieListLine.first),
      contains(MovieListInfo.ageRating),
    );
    expect(find.text('Second Line'), findsNothing);

    await tester.tap(find.text('Extended List'));
    await settle(tester);
    expect(prefs.get(MovieListPreferences.extended), isTrue);
    await tester.scrollUntilVisible(
      find.text('Second Line'),
      100,
      scrollable: find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.text('Fanart'));
    await settle(tester);
    expect(
      prefs.get(MovieListPreferences.layout('lib-1')),
      LibraryLayout.fanart,
    );
    expect(find.text('Summary Position'), findsNothing);
  });
}
