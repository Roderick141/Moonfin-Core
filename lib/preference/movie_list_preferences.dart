import 'package:jellyfin_preference/jellyfin_preference.dart';

import 'user_preferences.dart';

/// How a movie library lays its titles out. All but the grid are lists, which
/// differ in what stands around the rows.
enum LibraryLayout {
  grid,

  /// The poster beside the list, and the summary where [MovieListSummary] says.
  list,

  /// Wide artwork, the director, the genres and the summary beside the list.
  infoPanel,

  /// Rows out to the edge of the screen, beside a dark panel with the poster.
  wide,

  /// A narrow list beside large artwork.
  fanart,

  /// The summary, the list and a large poster.
  threeColumns,
}

/// Where [LibraryLayout.list] puts the selected movie's summary. A narrow
/// window always has it at the bottom.
enum MovieListSummary { bottom, right }

/// The lines of a list row. The second is only there in an extended list.
enum MovieListLine { first, second }

/// What a list row can show beside the title, in the order it's drawn.
enum MovieListInfo {
  year,
  genres,
  ageRating,
  duration,
  watched,
  imdb,
  tomatoes,
  tomatoesAudience,
  community;

  /// The ratings the server doesn't have, which are looked up on MDBList.
  bool get needsLookup => this == imdb || this == tomatoesAudience;
}

/// The settings of the movie list. They stay on the device.
abstract final class MovieListPreferences {
  static EnumPreference<LibraryLayout> layout(String libraryId) =>
      EnumPreference(
        key: 'library_layout_$libraryId',
        defaultValue: LibraryLayout.grid,
        values: LibraryLayout.values,
      );

  static final summary = EnumPreference(
    key: 'pref_movie_list_summary',
    defaultValue: MovieListSummary.bottom,
    values: MovieListSummary.values,
  );

  /// Whether rows have a second line.
  static final extended = Preference(
    key: 'pref_movie_list_extended',
    defaultValue: false,
  );

  static final _firstLine = Preference(
    key: 'pref_movie_list_info',
    defaultValue: 'year,duration,watched,imdb,tomatoes',
  );

  static final _secondLine = Preference(
    key: 'pref_movie_list_second_line',
    defaultValue: 'genres,ageRating',
  );

  static Preference<String> _line(MovieListLine line) => switch (line) {
    MovieListLine.first => _firstLine,
    MovieListLine.second => _secondLine,
  };

  /// What is turned on for [line], also for a second line that isn't shown.
  static Set<MovieListInfo> info(UserPreferences prefs, MovieListLine line) {
    final names = prefs.get(_line(line)).split(',').toSet();
    return {
      for (final info in MovieListInfo.values)
        if (names.contains(info.name)) info,
    };
  }

  static Future<void> toggleInfo(
    UserPreferences prefs,
    MovieListLine line,
    MovieListInfo value,
  ) {
    final shown = info(prefs, line);
    if (!shown.remove(value)) shown.add(value);
    return prefs.set(_line(line), shown.map((info) => info.name).join(','));
  }
}
