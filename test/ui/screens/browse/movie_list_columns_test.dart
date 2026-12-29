import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/preference/movie_list_preferences.dart';
import 'package:moonfin/ui/screens/browse/movie_list_columns.dart';

const _usual = {
  MovieListInfo.year,
  MovieListInfo.duration,
  MovieListInfo.watched,
  MovieListInfo.imdb,
  MovieListInfo.tomatoes,
};

void main() {
  test('a roomy row shows every detail in its own order', () {
    final columns = fitMovieListColumns(
      width: 700,
      first: _usual,
      second: null,
    );
    expect(columns.year, isTrue);
    expect(columns.firstEnd, [
      MovieListInfo.duration,
      MovieListInfo.watched,
      MovieListInfo.imdb,
      MovieListInfo.tomatoes,
    ]);
    expect(columns.secondStart, isEmpty);
    expect(columns.secondEnd, isEmpty);
  });

  test('without a second line, what has no room is left out', () {
    final columns = fitMovieListColumns(
      width: 460,
      first: _usual,
      second: null,
    );
    expect(columns.firstEnd, [
      MovieListInfo.duration,
      MovieListInfo.watched,
      MovieListInfo.imdb,
    ]);
    expect(columns.secondEnd, isEmpty);
  });

  test('with a second line, it moves there', () {
    final columns = fitMovieListColumns(
      width: 460,
      first: {..._usual, MovieListInfo.genres},
      second: {MovieListInfo.ageRating},
    );
    expect(columns.secondStart, [
      MovieListInfo.genres,
      MovieListInfo.ageRating,
    ]);
    expect(columns.secondEnd, [MovieListInfo.tomatoes]);
  });

  test('each line shows what was picked for it', () {
    final columns = fitMovieListColumns(
      width: 700,
      first: {MovieListInfo.imdb},
      second: {MovieListInfo.year, MovieListInfo.duration},
    );
    expect(columns.year, isFalse);
    expect(columns.firstEnd, [MovieListInfo.imdb]);
    expect(columns.secondStart, [MovieListInfo.year]);
    expect(columns.secondEnd, [MovieListInfo.duration]);
  });
}
