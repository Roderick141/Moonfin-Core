import 'package:jellyfin_preference/jellyfin_preference.dart';

import 'user_preferences.dart';

/// How a movie library lays its titles out.
enum LibraryLayout { grid, list }

/// Where the list layout puts the selected movie's summary. A narrow window
/// always has it at the bottom.
enum MovieListSummary { bottom, right }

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

  static final _info = Preference(
    key: 'pref_movie_list_info',
    defaultValue: 'year,duration,watched,imdb,tomatoes',
  );

  static Set<MovieListInfo> info(UserPreferences prefs) {
    final names = prefs.get(_info).split(',').toSet();
    return {
      for (final info in MovieListInfo.values)
        if (names.contains(info.name)) info,
    };
  }

  static Future<void> toggleInfo(UserPreferences prefs, MovieListInfo value) {
    final shown = info(prefs);
    if (!shown.remove(value)) shown.add(value);
    return prefs.set(_info, shown.map((info) => info.name).join(','));
  }
}
