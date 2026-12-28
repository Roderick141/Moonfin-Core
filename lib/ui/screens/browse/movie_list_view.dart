import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart' hide ImageType;

import '../../../data/models/aggregated_item.dart';
import '../../../data/repositories/mdblist_repository.dart';
import '../../../data/services/plugin_sync_service.dart';
import '../../../data/services/rating_icon_provider.dart';
import '../../../data/viewmodels/library_browse_view_model.dart';
import '../../../data/viewmodels/movie_list_details.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/movie_list_preferences.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/artwork_request_size.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/focus/key_event_utils.dart';
import '../../../util/platform_detection.dart';
import '../../../util/playback_time_label.dart';
import '../../../util/safe_side_padding.dart';
import '../../mixins/focus_state_mixin.dart';
import '../../widgets/bounded_network_image.dart';
import '../../widgets/rating_display.dart';
import 'library_browse_screen.dart' show GridGeometry;

const _listTopPadding = 8.0;
const _posterAspectRatio = 2 / 3;

/// Narrower than this, the poster and the summary share a strip under the
/// list instead of standing beside it.
const _wideBreakpoint = 840.0;

/// A row shows its details in columns while its title keeps this much room,
/// and on a second line otherwise.
const _minTitleWidth = 200.0;

/// Whether [libraryId] shows as a list of titles, which only movies can.
bool usesMovieList(LibraryBrowseViewModel vm, String libraryId) =>
    vm.isMovieLibrary &&
    GetIt.instance<UserPreferences>().get(
          MovieListPreferences.layout(libraryId),
        ) ==
        LibraryLayout.list;

/// A movie library as a list of titles, with the poster and the summary of
/// the selected one beside it.
///
/// Focus selects a row. A click or a tap selects it first and opens it the
/// second time, so the summary can be read without a remote too.
class MovieListView extends StatefulWidget {
  const MovieListView({
    super.key,
    required this.items,
    required this.loadingMore,
    required this.scrollController,
    required this.focusNodeFor,
    required this.clientFor,
    required this.titleOf,
    required this.hideWatchProgress,
    required this.compact,
    required this.sidePadding,
    required this.bottomInset,
    required this.onLayout,
    required this.onSelected,
    required this.onReveal,
    required this.onOpen,
    required this.onMenu,
    required this.onUpFromFirst,
    this.onDownFromLast,
    this.onLeft,
  });

  final List<AggregatedItem> items;
  final bool loadingMore;
  final ScrollController scrollController;
  final FocusNode Function(int index) focusNodeFor;
  final MediaServerClient Function(AggregatedItem item) clientFor;
  final String Function(AggregatedItem item) titleOf;
  final bool hideWatchProgress;
  final bool compact;
  final double sidePadding;

  /// What covers the bottom of the screen, which the summary stays clear of.
  final double bottomInset;

  /// Reports where the rows sit, for the letter jump and [onReveal].
  final ValueChanged<GridGeometry> onLayout;
  final ValueChanged<AggregatedItem> onSelected;
  final ValueChanged<int> onReveal;
  final ValueChanged<AggregatedItem> onOpen;
  final ValueChanged<AggregatedItem> onMenu;
  final VoidCallback onUpFromFirst;
  final VoidCallback? onDownFromLast;
  final VoidCallback? onLeft;

  @override
  State<MovieListView> createState() => _MovieListViewState();
}

class _MovieListViewState extends State<MovieListView> {
  final _prefs = GetIt.instance<UserPreferences>();
  late final MovieListDetails _details;
  late AggregatedItem _selected;
  double _rowExtent = 0;

  @override
  void initState() {
    super.initState();
    _details = MovieListDetails(
      fetchItem: (item) => widget
          .clientFor(item)
          .itemsApi
          .getItem(item.id, fields: 'Overview,Taglines'),
      fetchRatings: (item) => GetIt.instance<MdbListRepository>()
          .getRatingsForItem(item, resolveClient: widget.clientFor(item)),
    )..addListener(_onDetails);
    widget.scrollController.addListener(_requestRatings);
    _selected = widget.items.first;
    _announceSelection();
  }

  @override
  void didUpdateWidget(MovieListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_requestRatings);
      widget.scrollController.addListener(_requestRatings);
    }
    // The same movie again, since its watched state may have changed. A new
    // sort or filter that dropped it starts over at the top.
    final kept = widget.items.where(_isSelected).firstOrNull;
    if (kept != null && oldWidget.items.first.id == widget.items.first.id) {
      _selected = kept;
    } else {
      _selected = widget.items.first;
      _announceSelection();
    }
  }

  @override
  void dispose() {
    widget.scrollController.removeListener(_requestRatings);
    _details.dispose();
    super.dispose();
  }

  void _onDetails() {
    if (mounted) setState(() {});
  }

  bool _isSelected(AggregatedItem item) =>
      item.id == _selected.id && item.serverId == _selected.serverId;

  /// After the frame, since the backdrop belongs to widgets above this one.
  void _announceSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _details.select(_selected);
      widget.onSelected(_selected);
    });
  }

  void _select(int index) {
    if (index < 0 || index >= widget.items.length) return;
    final item = widget.items[index];
    if (_isSelected(item)) return;
    setState(() => _selected = item);
    _details.select(item);
    widget.onSelected(item);
  }

  void _onRowTap(int index) {
    final item = widget.items[index];
    if (_isSelected(item)) {
      widget.onOpen(item);
      return;
    }
    _select(index);
    // The arrow keys carry on from the row that was clicked.
    if (!PlatformDetection.useMobileUi) {
      widget.focusNodeFor(index).requestFocus();
    }
  }

  void _moveTo(int index) {
    final node = widget.focusNodeFor(index);
    _select(index);
    // A held key outruns the animated scroll. Jumping builds the row for the
    // next frame, and it takes the focus once it's there.
    if (node.context?.mounted != true) _jumpTo(index);
    widget.onReveal(index);
    node.requestFocus();
  }

  void _jumpTo(int index) {
    final position = widget.scrollController.position;
    final top = _listTopPadding + index * _rowExtent;
    final target = top < position.pixels
        ? top
        : top + _rowExtent - position.viewportDimension;
    widget.scrollController.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  KeyEventResult _onRowKey(int index, KeyEvent event) {
    if (!event.isActionable) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key.isUpKey) {
      index == 0 ? widget.onUpFromFirst() : _moveTo(index - 1);
    } else if (key.isDownKey) {
      index < widget.items.length - 1
          ? _moveTo(index + 1)
          : widget.onDownFromLast?.call();
    } else if (key.isLeftKey && widget.onLeft != null) {
      widget.onLeft!();
    } else if (!key.isRightKey) {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  bool get _canLookUpRatings =>
      _prefs.get(UserPreferences.enableAdditionalRatings) &&
      GetIt.instance<PluginSyncService>().pluginAvailable;

  /// The rows on screen, for the ratings the server doesn't have.
  void _requestRatings() {
    final controller = widget.scrollController;
    if (_rowExtent <= 0 || controller.positions.length != 1) return;
    final position = controller.position;
    if (!position.hasPixels || !position.hasViewportDimension) return;
    final info = MovieListPreferences.info(_prefs);
    if (!info.any((i) => i.needsLookup) || !_canLookUpRatings) return;
    final top = position.pixels - _listTopPadding;
    final first = (top / _rowExtent).floor().clamp(0, widget.items.length);
    final last = ((top + position.viewportDimension) / _rowExtent)
        .ceil()
        .clamp(first, widget.items.length);
    _details.showRatingsFor(widget.items.sublist(first, last));
  }

  @override
  Widget build(BuildContext context) {
    final info = MovieListPreferences.info(_prefs);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _requestRatings();
    });
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            !widget.compact && constraints.maxWidth >= _wideBreakpoint;
        final sides = withSafeSides(
          context,
          EdgeInsets.symmetric(horizontal: widget.sidePadding),
        );
        final padding = EdgeInsets.only(
          left: sides.left,
          right: sides.right,
          bottom: widget.bottomInset + 16,
        );
        final summary = _prefs.get(MovieListPreferences.summary);
        // The strip never takes more than a third of a short window.
        final stripHeight = math.min(
          MediaQuery.textScalerOf(context).scale(wide ? 148 : 132),
          constraints.maxHeight / 3,
        );

        final Widget body;
        if (!wide) {
          body = Column(
            children: [
              Expanded(child: _list(info)),
              const SizedBox(height: 12),
              SizedBox(
                height: stripHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AspectRatio(
                      aspectRatio: _posterAspectRatio,
                      child: _poster(stripHeight * _posterAspectRatio),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: _summary(clearsButton: true)),
                  ],
                ),
              ),
            ],
          );
        } else {
          final right = summary == MovieListSummary.right;
          final innerWidth = constraints.maxWidth - padding.horizontal;
          final innerHeight = constraints.maxHeight - padding.bottom;
          final posterWidth = math.min(
            innerWidth * (right ? 0.22 : 0.26),
            (right ? innerHeight : innerHeight - stripHeight - 16) *
                _posterAspectRatio,
          );
          final main = Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: posterWidth,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: AspectRatio(
                    aspectRatio: _posterAspectRatio,
                    child: _poster(posterWidth),
                  ),
                ),
              ),
              const SizedBox(width: 24),
              Expanded(child: _list(info)),
              if (right) ...[
                const SizedBox(width: 24),
                SizedBox(width: innerWidth * 0.24, child: _summary()),
              ],
            ],
          );
          body = right
              ? main
              : Column(
                  children: [
                    Expanded(child: main),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: stripHeight,
                      child: _summary(clearsButton: true),
                    ),
                  ],
                );
        }
        return Padding(padding: padding, child: body);
      },
    );
  }

  Widget _list(Set<MovieListInfo> info) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final columnsWidth = [
        for (final i in info)
          if (i != MovieListInfo.genres) _columnWidth(i) * scale,
      ].fold(0.0, (sum, width) => sum + width);
      final columns =
          !widget.compact &&
          constraints.maxWidth - columnsWidth - 24 >= _minTitleWidth;
      final secondLine = columns
          ? info.contains(MovieListInfo.genres)
          : info.isNotEmpty;
      _rowExtent = (secondLine ? 60.0 : 44.0) * scale;
      widget.onLayout((
        perLine: 1,
        lineExtent: _rowExtent,
        lineSpacing: 0,
        leadingPad: _listTopPadding,
      ));
      return CustomScrollView(
        controller: widget.scrollController,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(vertical: _listTopPadding),
            sliver: SliverFixedExtentList.builder(
              itemExtent: _rowExtent,
              itemCount: widget.items.length,
              itemBuilder: (context, index) {
                final item = widget.items[index];
                return _MovieRow(
                  key: ValueKey('movie-row-${item.serverId}-${item.id}'),
                  item: item,
                  title: widget.titleOf(item),
                  info: info,
                  ratings: _details.ratingsOf(item),
                  columns: columns,
                  selected: _isSelected(item),
                  hideWatchProgress: widget.hideWatchProgress,
                  focusNode: widget.focusNodeFor(index),
                  onFocused: () {
                    _select(index);
                    widget.onReveal(index);
                  },
                  onKey: (event) => _onRowKey(index, event),
                  onTap: () => _onRowTap(index),
                  onActivate: () => widget.onOpen(item),
                  onMenu: () => widget.onMenu(item),
                );
              },
            ),
          ),
          if (widget.loadingMore)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: CircularProgressIndicator(
                    color: AppColorScheme.accent,
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _poster(double width) {
    final tag = _selected.primaryImageTag;
    final placeholder = ColoredBox(
      color: AppColorScheme.onBackground.withValues(alpha: 0.08),
      child: Center(
        child: Icon(
          Icons.movie_outlined,
          size: width / 3,
          color: AppColorScheme.onBackground.withValues(alpha: 0.3),
        ),
      ),
    );
    return ClipRRect(
      borderRadius: AppRadius.circular(8),
      child: tag == null
          ? placeholder
          : BoundedNetworkImage(
              key: ValueKey('movie-poster-${_selected.id}'),
              imageUrl: widget
                  .clientFor(_selected)
                  .imageApi
                  .getPrimaryImageUrl(
                    _selected.id,
                    maxWidth: artworkRequestWidth(
                      width,
                      MediaQuery.devicePixelRatioOf(context),
                      ArtworkShape.poster,
                    ),
                    tag: tag,
                  ),
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }

  /// [clearsButton] keeps the text out from under the button that scrolls
  /// back to the top, which floats over the corner.
  Widget _summary({bool clearsButton = false}) => Padding(
    padding: EdgeInsets.only(
      right: clearsButton && !PlatformDetection.isTV ? 64 : 0,
    ),
    child: _MovieSummaryPane(
      title: widget.titleOf(_selected),
      summary: _details.summaryOf(_selected),
    ),
  );
}

/// How wide a detail's column is at the normal text size.
double _columnWidth(MovieListInfo info) => switch (info) {
  MovieListInfo.year => 52,
  MovieListInfo.genres => 0,
  MovieListInfo.ageRating => 72,
  MovieListInfo.duration => 80,
  MovieListInfo.watched => 36,
  MovieListInfo.imdb => 84,
  MovieListInfo.tomatoes => 76,
  MovieListInfo.tomatoesAudience => 76,
  MovieListInfo.community => 64,
};

class _MovieRow extends StatefulWidget {
  const _MovieRow({
    super.key,
    required this.item,
    required this.title,
    required this.info,
    required this.ratings,
    required this.columns,
    required this.selected,
    required this.hideWatchProgress,
    required this.focusNode,
    required this.onFocused,
    required this.onKey,
    required this.onTap,
    required this.onActivate,
    required this.onMenu,
  });

  final AggregatedItem item;
  final String title;
  final Set<MovieListInfo> info;
  final Map<String, double> ratings;
  final bool columns;
  final bool selected;
  final bool hideWatchProgress;
  final FocusNode focusNode;
  final VoidCallback onFocused;
  final KeyEventResult Function(KeyEvent event) onKey;
  final VoidCallback onTap;
  final VoidCallback onActivate;
  final VoidCallback onMenu;

  @override
  State<_MovieRow> createState() => _MovieRowState();
}

class _MovieRowState extends State<_MovieRow> with FocusStateMixin {
  final _selectKeyHandler = LongPressSelectKeyHandler();

  @override
  void dispose() {
    _selectKeyHandler.dispose();
    super.dispose();
  }

  Color get _muted => AppColorScheme.onBackground.withValues(alpha: 0.7);

  TextStyle get _detailStyle => TextStyle(fontSize: 14, color: _muted);

  @override
  Widget build(BuildContext context) {
    final title = Text(
      widget.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 16,
        fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
        color: AppColorScheme.onBackground,
      ),
    );
    return Semantics(
      selected: widget.selected,
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setHovered(true),
        onExit: (_) => setHovered(false),
        child: Focus(
          focusNode: widget.focusNode,
          onFocusChange: (hasFocus) {
            setFocused(hasFocus);
            if (hasFocus) widget.onFocused();
          },
          onKeyEvent: (_, event) {
            final result = _selectKeyHandler.handleKeyEvent(
              event,
              onTap: widget.onActivate,
              onLongPress: widget.onMenu,
            );
            return result == KeyEventResult.ignored
                ? widget.onKey(event)
                : result;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onLongPress: widget.onMenu,
            onSecondaryTap: widget.onMenu,
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 1),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                borderRadius: AppRadius.circular(6),
                color: widget.selected
                    ? focusColor.withValues(alpha: focused ? 0.32 : 0.18)
                    : hovered
                    ? AppColorScheme.onBackground.withValues(alpha: 0.08)
                    : null,
                border: Border.all(
                  width: 2,
                  color: focused ? focusColor : Colors.transparent,
                ),
              ),
              child: widget.columns ? _wide(title) : _narrow(title),
            ),
          ),
        ),
      ),
    );
  }

  Widget _wide(Widget title) => Row(
    children: [
      if (widget.info.contains(MovieListInfo.year)) _cell(MovieListInfo.year),
      Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
            if (widget.info.contains(MovieListInfo.genres))
              Text(
                widget.item.genres.join(' / '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _detailStyle.copyWith(fontSize: 13),
              ),
          ],
        ),
      ),
      for (final info in widget.info)
        if (info != MovieListInfo.year && info != MovieListInfo.genres)
          _cell(info),
    ],
  );

  Widget _cell(MovieListInfo info) => SizedBox(
    width: MediaQuery.textScalerOf(context).scale(_columnWidth(info)),
    child: Align(
      alignment: info == MovieListInfo.year
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: _detail(info) ?? Text('–', style: _detailStyle),
      ),
    ),
  );

  /// Without columns to line up, a detail the movie doesn't have is left out.
  Widget _narrow(Widget title) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      title,
      if (widget.info.isNotEmpty)
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(20),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Row(
              spacing: 12,
              children: [for (final info in widget.info) ?_detail(info)],
            ),
          ),
        ),
    ],
  );

  /// Null for a detail the movie doesn't have.
  Widget? _detail(MovieListInfo info) {
    final item = widget.item;
    final runtime = item.runtime;
    return switch (info) {
      MovieListInfo.year => _text(item.productionYear?.toString()),
      MovieListInfo.genres => _text(
        item.genres.isEmpty ? null : item.genres.take(3).join(' / '),
      ),
      MovieListInfo.ageRating => _text(item.officialRating),
      MovieListInfo.duration => _text(
        runtime == null || runtime <= Duration.zero
            ? null
            : formatRuntimeShort(runtime),
      ),
      MovieListInfo.watched => _watched(),
      MovieListInfo.imdb => _rating('imdb', widget.ratings['imdb']),
      MovieListInfo.tomatoes => _rating(
        'tomatoes',
        ratingInScale(item.criticRating?.toDouble(), 100) ??
            widget.ratings['tomatoes'],
      ),
      MovieListInfo.tomatoesAudience => _rating(
        'tomatoes_audience',
        widget.ratings['tomatoes_audience'],
      ),
      MovieListInfo.community => _rating(
        'stars',
        ratingInScale(item.communityRating, 10),
      ),
    };
  }

  Widget? _text(String? text) => text == null || text.isEmpty
      ? null
      : Text(text, maxLines: 1, style: _detailStyle);

  Widget _watched() {
    final l10n = AppLocalizations.of(context);
    final item = widget.item;
    final progress = widget.hideWatchProgress
        ? 0.0
        : (item.playedPercentage ?? 0) / 100;
    if (item.isPlayed) {
      return Icon(
        Icons.check_circle,
        size: 18,
        color: AppColorScheme.accent,
        semanticLabel: l10n.watched,
      );
    }
    if (progress > 0) {
      return SizedBox.square(
        dimension: 16,
        child: CircularProgressIndicator(
          value: progress.clamp(0.0, 1.0),
          strokeWidth: 2.5,
          color: AppColorScheme.accent,
          backgroundColor: _muted.withValues(alpha: 0.25),
          semanticsLabel: l10n.filterInProgress,
        ),
      );
    }
    return Icon(
      Icons.circle_outlined,
      size: 18,
      color: _muted.withValues(alpha: 0.4),
      semanticLabel: l10n.unwatched,
    );
  }

  Widget? _rating(String source, double? value) {
    if (value == null) return null;
    final asset = RatingIconProvider.getIconAssetPath(source, value.toInt());
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        if (asset == null)
          const Icon(Icons.star_rounded, size: 18, color: Color(0xFFFFC107))
        else
          Image.asset(
            asset,
            height: 16,
            width: 16 * RatingIconProvider.aspectRatio(asset),
            semanticLabel: RatingIconProvider.sourceDisplayName(source),
          ),
        Text(
          RatingIconProvider.formatRating(source, value),
          style: _detailStyle,
        ),
      ],
    );
  }
}

/// The selected movie's title, tagline and summary, cut to whole lines.
class _MovieSummaryPane extends StatelessWidget {
  const _MovieSummaryPane({required this.title, required this.summary});

  final String title;

  /// Null while it's being read.
  final MovieSummary? summary;

  @override
  Widget build(BuildContext context) {
    final color = AppColorScheme.onBackground;
    final tagline = summary?.tagline;
    final overview = summary?.overview;
    const overviewStyle = TextStyle(fontSize: 14, height: 1.4);
    return ClipRect(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
          if (tagline != null && tagline.isNotEmpty)
            Text(
              tagline,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontStyle: FontStyle.italic,
                color: color.withValues(alpha: 0.7),
              ),
            ),
          const SizedBox(height: 6),
          if (summary != null)
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final line = MediaQuery.textScalerOf(
                    context,
                  ).scale(overviewStyle.fontSize! * overviewStyle.height!);
                  return Text(
                    overview == null || overview.isEmpty
                        ? AppLocalizations.of(context).movieListNoSummary
                        : overview,
                    maxLines: math.max(1, constraints.maxHeight ~/ line),
                    overflow: TextOverflow.ellipsis,
                    style: overviewStyle.copyWith(
                      color: color.withValues(alpha: 0.85),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// The movie list's part of the library's Display dialog, drawn with the
/// dialog's own tiles.
class MovieListSettings extends StatefulWidget {
  const MovieListSettings({
    super.key,
    required this.libraryId,
    required this.onChanged,
    required this.radioTile,
    required this.checkboxTile,
  });

  final String libraryId;
  final VoidCallback onChanged;
  final Widget Function(String label, bool selected, VoidCallback onTap)
  radioTile;
  final Widget Function(String label, bool checked, VoidCallback onTap)
  checkboxTile;

  @override
  State<MovieListSettings> createState() => _MovieListSettingsState();
}

class _MovieListSettingsState extends State<MovieListSettings> {
  final _prefs = GetIt.instance<UserPreferences>();

  Future<void> _change(Future<void> Function() write) async {
    await write();
    if (!mounted) return;
    setState(() {});
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final onSurface = AppColorScheme.onSurface;
    final layoutPref = MovieListPreferences.layout(widget.libraryId);
    final layout = _prefs.get(layoutPref);
    final summary = _prefs.get(MovieListPreferences.summary);
    final info = MovieListPreferences.info(_prefs);

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: onSurface.withValues(alpha: 0.72),
        ),
      ),
    );
    final divider = Divider(color: onSurface.withValues(alpha: 0.12));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        divider,
        heading(l10n.layout),
        for (final value in LibraryLayout.values)
          widget.radioTile(
            switch (value) {
              LibraryLayout.grid => l10n.movieListLayoutGrid,
              LibraryLayout.list => l10n.movieListLayoutList,
            },
            layout == value,
            () => _change(() => _prefs.set(layoutPref, value)),
          ),
        if (layout == LibraryLayout.list) ...[
          divider,
          heading(l10n.movieListSummary),
          for (final value in MovieListSummary.values)
            widget.radioTile(
              switch (value) {
                MovieListSummary.bottom => l10n.movieListSummaryBottom,
                MovieListSummary.right => l10n.movieListSummaryRight,
              },
              summary == value,
              () => _change(
                () => _prefs.set(MovieListPreferences.summary, value),
              ),
            ),
          divider,
          heading(l10n.movieListInfo),
          for (final value in MovieListInfo.values)
            widget.checkboxTile(
              switch (value) {
                MovieListInfo.year => l10n.movieListYear,
                MovieListInfo.genres => l10n.genres,
                MovieListInfo.ageRating => l10n.movieListAgeRating,
                MovieListInfo.duration => l10n.runtimeLabel,
                MovieListInfo.watched => l10n.movieListWatchedStatus,
                MovieListInfo.imdb => l10n.imdb,
                MovieListInfo.tomatoes => l10n.rottenTomatoesCritics,
                MovieListInfo.tomatoesAudience => l10n.rottenTomatoesAudience,
                MovieListInfo.community => l10n.communityRating,
              },
              info.contains(value),
              () => _change(
                () => MovieListPreferences.toggleInfo(_prefs, value),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
            child: Text(
              l10n.movieListLookupNote,
              style: TextStyle(
                fontSize: 12,
                color: onSurface.withValues(alpha: 0.6),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
