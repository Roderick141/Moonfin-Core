import '../../../preference/movie_list_preferences.dart';

/// Where a row's details go. The start of a line has its title or a text, the
/// end has columns that line up from row to row.
typedef MovieListColumns = ({
  bool year,
  List<MovieListInfo> firstEnd,
  List<MovieListInfo> secondStart,
  List<MovieListInfo> secondEnd,
});

/// How wide a detail's column is at the normal text size.
double movieListColumnWidth(MovieListInfo info) => switch (info) {
  MovieListInfo.year => 52,
  MovieListInfo.genres => 170,
  MovieListInfo.ageRating => 72,
  MovieListInfo.duration => 80,
  MovieListInfo.watched => 36,
  MovieListInfo.imdb => 84,
  MovieListInfo.tomatoes => 76,
  MovieListInfo.tomatoesAudience => 76,
  MovieListInfo.community => 64,
};

/// The room the title always keeps, and the texts under it.
const _minTitleWidth = 200.0;
const movieListMinTextWidth = 140.0;

/// Which details stay when there isn't room for all, the first ones first.
const _keepOrder = [
  MovieListInfo.imdb,
  MovieListInfo.duration,
  MovieListInfo.watched,
  MovieListInfo.tomatoes,
  MovieListInfo.ageRating,
  MovieListInfo.community,
  MovieListInfo.tomatoesAudience,
  MovieListInfo.genres,
];

/// The details that read as text, and start the second line.
const _texts = {
  MovieListInfo.year,
  MovieListInfo.genres,
  MovieListInfo.ageRating,
};

/// Fits the chosen details in a row of [width] at the normal text size.
/// [second] is null in a list that isn't extended.
///
/// What has no room beside the title moves to the second line, and is left out
/// when there is none.
MovieListColumns fitMovieListColumns({
  required double width,
  required Set<MovieListInfo> first,
  required Set<MovieListInfo>? second,
}) {
  final year = first.contains(MovieListInfo.year);
  final room = width - (year ? movieListColumnWidth(MovieListInfo.year) : 0);

  Set<MovieListInfo> fit(Set<MovieListInfo> wanted, double room) {
    final kept = <MovieListInfo>{};
    for (final info in _keepOrder) {
      if (!wanted.contains(info)) continue;
      final column = movieListColumnWidth(info);
      if (column > room) continue;
      kept.add(info);
      room -= column;
    }
    return kept;
  }

  final firstWanted = {...first}..remove(MovieListInfo.year);
  final firstEnd = fit(firstWanted, room - _minTitleWidth);
  final secondWanted = second == null
      ? const <MovieListInfo>{}
      : {...second, ...firstWanted.difference(firstEnd)};
  final secondStart = secondWanted.intersection(_texts);
  final secondEnd = fit(
    secondWanted.difference(_texts),
    room - (secondStart.isEmpty ? 0 : movieListMinTextWidth),
  );
  List<MovieListInfo> inOrder(Set<MovieListInfo> infos) => [
    for (final info in MovieListInfo.values)
      if (infos.contains(info)) info,
  ];
  return (
    year: year,
    firstEnd: inOrder(firstEnd),
    secondStart: inOrder(secondStart),
    secondEnd: inOrder(secondEnd),
  );
}
