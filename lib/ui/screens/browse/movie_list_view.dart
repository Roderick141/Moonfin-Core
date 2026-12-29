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
import '../../../util/date_format_util.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/focus/key_event_utils.dart';
import '../../../util/platform_detection.dart';
import '../../../util/playback_time_label.dart';
import '../../../util/safe_side_padding.dart';
import '../../mixins/focus_state_mixin.dart';
import '../../widgets/bounded_network_image.dart';
import '../../widgets/rating_display.dart';
import 'library_browse_screen.dart' show GridGeometry;
import 'movie_list_columns.dart';

/// Above the list instead of in it, so it scrolls by whole rows. Rows take the
/// room first.
const _listPadding = 8.0;
const _posterAspectRatio = 2 / 3;

/// Narrower than this, the poster and the summary share a strip under the
/// list instead of standing beside it.
const _wideBreakpoint = 840.0;

const _textSeparator = '  ·  ';

/// What a row keeps clear on both sides of its content, borders included.
const _rowInset = 12.0;

/// The part of the screen the dark panel of [LibraryLayout.wide] covers.
const _sidePanelShare = 0.305;

/// Whether [libraryId] shows as a list of titles, which only movies can.
bool usesMovieList(LibraryBrowseViewModel vm, String libraryId) =>
    vm.isMovieLibrary && _layoutOf(libraryId) != LibraryLayout.grid;

LibraryLayout _layoutOf(String libraryId) => GetIt.instance<UserPreferences>()
    .get(MovieListPreferences.layout(libraryId));

/// The dark panel behind the poster of [LibraryLayout.wide], as tall as the
/// screen so it runs under the header too. Empty for the other layouts.
class MovieListSidePanel extends StatelessWidget {
  const MovieListSidePanel({super.key, required this.libraryId});

  final String libraryId;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (_layoutOf(libraryId) != LibraryLayout.wide ||
          constraints.maxWidth < _wideBreakpoint) {
        return const SizedBox.shrink();
      }
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: _sidePanelShare,
          heightFactor: 1,
          child: ColoredBox(
            color: AppColorScheme.background.withValues(alpha: 0.75),
          ),
        ),
      );
    },
  );
}

/// A movie library as a list of titles, with the poster and the summary of
/// the selected one beside it.
///
/// Focus selects a row. A click or a tap selects it first and opens it the
/// second time, so the summary can be read without a remote too.
class MovieListView extends StatefulWidget {
  const MovieListView({
    super.key,
    required this.libraryId,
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
    required this.onOpen,
    required this.onMenu,
    required this.onUpFromFirst,
    this.onDownFromLast,
    this.onLeft,
  });

  final String libraryId;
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

  /// Reports where the rows sit, for the letter jump.
  final ValueChanged<GridGeometry> onLayout;
  final ValueChanged<AggregatedItem> onSelected;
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
  Object? _shape;

  @override
  void initState() {
    super.initState();
    _details = MovieListDetails(
      fetchItem: (item) => widget
          .clientFor(item)
          .itemsApi
          .getItem(
            item.id,
            fields: 'Overview,Taglines,People,PremiereDate,MediaStreams',
          ),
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
    _reveal(index);
    node.requestFocus();
  }

  void _jumpTo(int index) {
    final position = widget.scrollController.position;
    final top = index * _rowExtent;
    final target = top < position.pixels
        ? top
        : top + _rowExtent - position.viewportDimension;
    widget.scrollController.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  /// Where the list has to be scrolled to for row [index] to show, with the row
  /// before and after it where there's room for them.
  double _offsetShowing(int index, double from, ScrollPosition position) {
    final viewport = position.viewportDimension;
    final margin = viewport >= 3 * _rowExtent ? _rowExtent : 0.0;
    final top = index * _rowExtent - margin;
    final bottom = (index + 1) * _rowExtent + margin;
    final target = top < from
        ? top
        : bottom > from + viewport
        ? bottom - viewport
        : from;
    return target.clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  void _reveal(int index) {
    final controller = widget.scrollController;
    if (_rowExtent <= 0 || controller.positions.length != 1) return;
    final position = controller.position;
    final target = _offsetShowing(index, position.pixels, position);
    if ((target - position.pixels).abs() < 1) return;
    unawaited(
      controller.animateTo(
        target,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// Brings the selected row back once other rows or another layout moved it.
  void _keepSelectedInView(Object shape) {
    final changed = _shape != null && _shape != shape;
    _shape = shape;
    if (!changed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final controller = widget.scrollController;
      if (!mounted || controller.positions.length != 1) return;
      final index = widget.items.indexWhere(_isSelected);
      if (index < 0) return;
      final position = controller.position;
      final wholeRows = (position.pixels / _rowExtent).round() * _rowExtent;
      controller.jumpTo(_offsetShowing(index, wholeRows, position));
    });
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

  /// Null in a list that isn't extended.
  Set<MovieListInfo>? get _secondLine =>
      _prefs.get(MovieListPreferences.extended)
      ? MovieListPreferences.info(_prefs, MovieListLine.second)
      : null;

  /// The rows on screen, for the ratings the server doesn't have.
  void _requestRatings() {
    final controller = widget.scrollController;
    if (_rowExtent <= 0 || controller.positions.length != 1) return;
    final position = controller.position;
    if (!position.hasPixels || !position.hasViewportDimension) return;
    final info = {
      ...MovieListPreferences.info(_prefs, MovieListLine.first),
      ...?_secondLine,
    };
    if (!info.any((i) => i.needsLookup) || !_canLookUpRatings) return;
    final top = position.pixels;
    final first = (top / _rowExtent).floor().clamp(0, widget.items.length);
    final last = ((top + position.viewportDimension) / _rowExtent).ceil().clamp(
      first,
      widget.items.length,
    );
    _details.showRatingsFor(widget.items.sublist(first, last));
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _requestRatings();
    });
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = !widget.compact && constraints.maxWidth >= _wideBreakpoint;
        final sides = withSafeSides(
          context,
          EdgeInsets.symmetric(horizontal: widget.sidePadding),
        );
        final padding = EdgeInsets.only(
          left: sides.left,
          right: sides.right,
          bottom: widget.bottomInset + 16,
        );
        final scaler = MediaQuery.textScalerOf(context);
        // The strip never takes more than a third of a short window.
        final stripHeight = math.min(
          scaler.scale(wide ? 148 : 132),
          constraints.maxHeight / 3,
        );
        if (!wide) {
          return Padding(padding: padding, child: _narrowBody(stripHeight));
        }
        final layout = _layoutOf(widget.libraryId);
        if (layout == LibraryLayout.wide) {
          return _wideRowsBody(constraints.biggest, padding);
        }
        final size = Size(
          constraints.maxWidth - padding.horizontal,
          constraints.maxHeight - padding.bottom,
        );
        return Padding(
          padding: padding,
          child: switch (layout) {
            LibraryLayout.infoPanel => _infoPanelBody(size),
            LibraryLayout.fanart => _fanartBody(size),
            LibraryLayout.threeColumns => _threeColumnsBody(size),
            _ => _posterBody(size, stripHeight),
          },
        );
      },
    );
  }

  Widget _narrowBody(double stripHeight) => Column(
    children: [
      Expanded(child: _list()),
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

  /// [LibraryLayout.list].
  Widget _posterBody(Size size, double stripHeight) {
    final right =
        _prefs.get(MovieListPreferences.summary) == MovieListSummary.right;
    final posterWidth = math.min(
      size.width * (right ? 0.22 : 0.26),
      (right ? size.height : size.height - stripHeight - 16) *
          _posterAspectRatio,
    );
    final main = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _posterColumn(posterWidth),
        const SizedBox(width: 24),
        Expanded(child: _list()),
        if (right) ...[
          const SizedBox(width: 24),
          SizedBox(width: size.width * 0.24, child: _summary()),
        ],
      ],
    );
    if (right) return main;
    return Column(
      children: [
        Expanded(child: main),
        const SizedBox(height: 16),
        SizedBox(height: stripHeight, child: _summary(clearsButton: true)),
      ],
    );
  }

  Widget _infoPanelBody(Size size) {
    final color = AppColorScheme.onBackground;
    final director = _details.summaryOf(_selected)?.director;
    final genres = _selected.genres.take(3).join(' / ');
    final width = size.width * 0.34;
    return Column(
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _artwork(width, math.min(width * 9 / 16, size.height / 2)),
                    const SizedBox(height: 12),
                    // Keeps its line while it's read, so the text under it
                    // stays put.
                    Text(
                      director ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 18, color: color),
                    ),
                    Text(
                      genres,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: color.withValues(alpha: 0.7),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Expanded(child: _summary(heading: false)),
                  ],
                ),
              ),
              const SizedBox(width: 24),
              Expanded(child: _list()),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _factsLine(),
      ],
    );
  }

  /// [LibraryLayout.wide]. The rows reach the edge of the screen, so this one
  /// takes the [padding] itself.
  Widget _wideRowsBody(Size size, EdgeInsets padding) {
    final panelWidth = size.width * _sidePanelShare;
    final innerWidth = panelWidth - padding.left - 24;
    final posterWidth = math.min(
      innerWidth * 0.75,
      size.height * 0.55 * _posterAspectRatio,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: padding.bottom),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: panelWidth,
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: padding.left, end: 24),
              child: Column(
                children: [
                  SizedBox(
                    width: posterWidth,
                    height: posterWidth / _posterAspectRatio,
                    child: _poster(posterWidth),
                  ),
                  const SizedBox(height: 8),
                  Expanded(child: _summary(heading: false)),
                ],
              ),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                Expanded(child: _list(endPadding: padding.right)),
                const SizedBox(height: 12),
                Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: 24,
                    end: padding.right,
                  ),
                  child: _factsLine(alignment: WrapAlignment.end),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fanartBody(Size size) {
    final listWidth = size.width * 0.39;
    final artWidth = size.width - listWidth - 24;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: listWidth, child: _list()),
        const SizedBox(width: 24),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _artwork(
                artWidth,
                math.min(artWidth * 9 / 16, size.height * 0.64),
              ),
              const SizedBox(height: 12),
              Expanded(child: _summary()),
              const SizedBox(height: 8),
              _factsLine(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _threeColumnsBody(Size size) {
    final posterWidth = math.min(
      size.width * 0.26,
      size.height * 0.8 * _posterAspectRatio,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: size.width * 0.22, child: _summary()),
        const SizedBox(width: 24),
        Expanded(child: _list()),
        const SizedBox(width: 24),
        SizedBox(
          width: posterWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: posterWidth / _posterAspectRatio,
                child: _poster(posterWidth),
              ),
              const SizedBox(height: 12),
              Expanded(child: _facts()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _posterColumn(double width) => SizedBox(
    width: width,
    child: Align(
      alignment: Alignment.topCenter,
      child: AspectRatio(
        aspectRatio: _posterAspectRatio,
        child: _poster(width),
      ),
    ),
  );

  /// [endPadding] is set for rows that run to the edge of the screen, and
  /// keeps their content clear of it.
  Widget _list({double? endPadding}) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final first = MovieListPreferences.info(_prefs, MovieListLine.first);
      final second = _secondLine;
      final startInset = endPadding == null ? _rowInset : 24.0;
      final endInset = endPadding ?? _rowInset;
      final columns = widget.compact
          ? null
          : fitMovieListColumns(
              width: (constraints.maxWidth - startInset - endInset) / scale,
              first: first,
              second: second,
            );
      final stacked = {...first, ...?second};
      final secondLine = columns == null
          ? stacked.isNotEmpty
          : columns.secondStart.isNotEmpty || columns.secondEnd.isNotEmpty;
      _rowExtent = (secondLine ? 60.0 : 44.0) * scale;
      widget.onLayout((
        perLine: 1,
        lineExtent: _rowExtent,
        lineSpacing: 0,
        leadingPad: 0,
      ));
      _keepSelectedInView((
        _layoutOf(widget.libraryId),
        _prefs.get(MovieListPreferences.summary),
        _rowExtent,
      ));
      // As many whole rows as fit, so none is cut off at the bottom.
      final rows = math.max(1, constraints.maxHeight ~/ _rowExtent);
      final height = math.min(constraints.maxHeight, rows * _rowExtent);
      final list = CustomScrollView(
        controller: widget.scrollController,
        slivers: [
          SliverFixedExtentList.builder(
            itemExtent: _rowExtent,
            itemCount: widget.items.length,
            itemBuilder: (context, index) {
              final item = widget.items[index];
              return _MovieRow(
                key: ValueKey('movie-row-${item.serverId}-${item.id}'),
                item: item,
                title: widget.titleOf(item),
                stacked: stacked,
                startInset: startInset,
                endInset: endInset,
                edgeToEdge: endPadding != null,
                ratings: _details.ratingsOf(item),
                columns: columns,
                selected: _isSelected(item),
                hideWatchProgress: widget.hideWatchProgress,
                focusNode: widget.focusNodeFor(index),
                onFocused: () {
                  _select(index);
                  _reveal(index);
                },
                onKey: (event) => _onRowKey(index, event),
                onTap: () => _onRowTap(index),
                onActivate: () => widget.onOpen(item),
                onMenu: () => widget.onMenu(item),
              );
            },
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
      return Padding(
        padding: EdgeInsets.only(
          top: math.min(_listPadding, constraints.maxHeight - height),
        ),
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(height: height, child: list),
        ),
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

  /// The selected movie's wide artwork, or its poster if it has none.
  Widget _artwork(double width, double height) {
    final tag = _selected.backdropImageTags.firstOrNull;
    return SizedBox(
      width: width,
      height: height,
      child: tag == null
          ? Align(
              alignment: AlignmentDirectional.centerStart,
              child: AspectRatio(
                aspectRatio: _posterAspectRatio,
                child: _poster(height * _posterAspectRatio),
              ),
            )
          : ClipRRect(
              borderRadius: AppRadius.circular(8),
              child: BoundedNetworkImage(
                key: ValueKey('movie-artwork-${_selected.id}'),
                imageUrl: widget
                    .clientFor(_selected)
                    .imageApi
                    .getBackdropImageUrl(
                      _selected.id,
                      maxWidth: artworkRequestWidth(
                        width,
                        MediaQuery.devicePixelRatioOf(context),
                        ArtworkShape.landscape,
                      ),
                      tag: tag,
                    ),
                errorBuilder: (_, _, _) => ColoredBox(
                  color: AppColorScheme.onBackground.withValues(alpha: 0.08),
                ),
              ),
            ),
    );
  }

  Widget _facts({WrapAlignment alignment = WrapAlignment.start}) => _MovieFacts(
    item: _selected,
    summary: _details.summaryOf(_selected),
    alignment: alignment,
  );

  /// [_facts] on one line, which is there before they're read.
  Widget _factsLine({WrapAlignment alignment = WrapAlignment.start}) =>
      SizedBox(
        width: double.infinity,
        height: MediaQuery.textScalerOf(context).scale(26),
        child: _facts(alignment: alignment),
      );

  /// [clearsButton] keeps the text out from under the button that scrolls
  /// back to the top, which floats over the corner.
  Widget _summary({bool clearsButton = false, bool heading = true}) => Padding(
    padding: EdgeInsets.only(
      right: clearsButton && !PlatformDetection.isTV ? 64 : 0,
    ),
    child: _MovieSummaryPane(
      title: heading ? widget.titleOf(_selected) : null,
      summary: _details.summaryOf(_selected),
    ),
  );
}

class _MovieRow extends StatefulWidget {
  const _MovieRow({
    super.key,
    required this.item,
    required this.title,
    required this.stacked,
    required this.startInset,
    required this.endInset,
    required this.edgeToEdge,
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
  final Map<String, double> ratings;

  /// Null on a phone, which shows the [stacked] details under the title.
  final MovieListColumns? columns;
  final Set<MovieListInfo> stacked;
  final double startInset;
  final double endInset;

  /// Runs to the edge of the screen, and fills up when it's selected.
  final bool edgeToEdge;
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

  /// On the accent color, which the text and the marks have to stand out from.
  bool get _filled => widget.edgeToEdge && widget.selected && focused;

  Color get _color =>
      _filled ? AppColorScheme.onAccent : AppColorScheme.onBackground;

  Color get _mark => _filled ? _color : AppColorScheme.accent;

  Color get _muted => _color.withValues(alpha: _filled ? 0.9 : 0.7);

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
        color: _color,
      ),
    );
    final columns = widget.columns;
    // The border is part of the inset.
    final padding = EdgeInsetsDirectional.only(
      start: widget.startInset - 2,
      end: widget.endInset - 2,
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
              padding: padding,
              decoration: BoxDecoration(
                borderRadius: widget.edgeToEdge ? null : AppRadius.circular(6),
                color: _filled
                    ? AppColorScheme.accent
                    : widget.selected
                    ? focusColor.withValues(alpha: focused ? 0.32 : 0.18)
                    : hovered
                    ? AppColorScheme.onBackground.withValues(alpha: 0.08)
                    : null,
                border: Border.all(
                  width: 2,
                  color: focused && !_filled ? focusColor : Colors.transparent,
                ),
              ),
              child: columns == null ? _narrow(title) : _wide(title, columns),
            ),
          ),
        ),
      ),
    );
  }

  /// What the movie is at the start, and what to compare it by at the end.
  Widget _wide(Widget title, MovieListColumns columns) {
    final firstEnd = [for (final info in columns.firstEnd) _cell(info)];
    final secondEnd = [for (final info in columns.secondEnd) _cell(info)];
    final texts = columns.secondStart.isEmpty ? null : _texts(columns);
    return Row(
      children: [
        if (columns.year) _cell(MovieListInfo.year),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (secondEnd.isEmpty)
                title
              else
                Row(
                  children: [
                    Expanded(child: title),
                    ...firstEnd,
                  ],
                ),
              if (secondEnd.isNotEmpty)
                Row(
                  children: [
                    Expanded(child: texts ?? const SizedBox.shrink()),
                    ...secondEnd,
                  ],
                )
              else
                ?texts,
            ],
          ),
        ),
        // With nothing under them, these stand in the middle of both lines.
        if (secondEnd.isEmpty) ...firstEnd,
      ],
    );
  }

  /// The genres give way when there isn't room for all, since the others mean
  /// nothing when they're cut off.
  Widget _texts(MovieListColumns columns) {
    final style = _detailStyle.copyWith(fontSize: 13);
    final genres = columns.secondStart.contains(MovieListInfo.genres)
        ? _textOf(MovieListInfo.genres) ?? ''
        : '';
    final others = [
      for (final info in columns.secondStart)
        if (info != MovieListInfo.genres)
          if (_textOf(info) case final text? when text.isNotEmpty) text,
    ].join(_textSeparator);
    return Row(
      children: [
        Flexible(
          child: Text(
            genres,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        if (others.isNotEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.textScalerOf(context)
                  .scale(movieListMinTextWidth),
            ),
            child: Text(
              genres.isEmpty ? others : '$_textSeparator$others',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
      ],
    );
  }

  String? _textOf(MovieListInfo info) => switch (info) {
    MovieListInfo.year => widget.item.productionYear?.toString(),
    MovieListInfo.genres => widget.item.genres.take(3).join(' / '),
    MovieListInfo.ageRating => widget.item.officialRating,
    _ => null,
  };

  Widget _cell(MovieListInfo info) {
    final detail = _detail(info) ?? Text('–', style: _detailStyle);
    return SizedBox(
      width: MediaQuery.textScalerOf(context).scale(movieListColumnWidth(info)),
      child: Align(
        alignment: info == MovieListInfo.year
            ? AlignmentDirectional.centerStart
            : AlignmentDirectional.centerEnd,
        heightFactor: 1,
        // Genres are cut off, since shrinking a long list makes it unreadable.
        child: info == MovieListInfo.genres
            ? Padding(
                padding: const EdgeInsetsDirectional.only(start: 12),
                child: detail,
              )
            : FittedBox(fit: BoxFit.scaleDown, child: detail),
      ),
    );
  }

  /// Without columns to line up, a detail the movie doesn't have is left out.
  Widget _narrow(Widget title) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      title,
      if (widget.stacked.isNotEmpty)
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(20),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Row(
              spacing: 12,
              children: [for (final info in widget.stacked) ?_detail(info)],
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
      MovieListInfo.year ||
      MovieListInfo.genres ||
      MovieListInfo.ageRating => _text(_textOf(info)),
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
      : Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _detailStyle,
        );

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
        color: _mark,
        semanticLabel: l10n.watched,
      );
    }
    if (progress > 0) {
      return SizedBox.square(
        dimension: 16,
        child: CircularProgressIndicator(
          value: progress.clamp(0.0, 1.0),
          strokeWidth: 2.5,
          color: _mark,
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

/// The selected movie's release date, and its runtime, age rating and file as
/// tags.
class _MovieFacts extends StatelessWidget {
  const _MovieFacts({
    required this.item,
    required this.summary,
    required this.alignment,
  });

  final AggregatedItem item;

  /// Null while it's being read.
  final MovieSummary? summary;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final summary = this.summary;
    if (summary == null) return const SizedBox.shrink();
    final color = AppColorScheme.onBackground;
    final date = summary.premiereDate;
    final runtime = item.runtime;
    final ageRating = item.officialRating;
    return Wrap(
      alignment: alignment,
      crossAxisAlignment: WrapCrossAlignment.center,
      clipBehavior: Clip.hardEdge,
      spacing: 8,
      runSpacing: 8,
      children: [
        if (date != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 4),
            child: Text(
              formatMediumDate(
                date,
                locale: Localizations.localeOf(context).toString(),
              ),
              style: TextStyle(
                fontSize: 13,
                color: color.withValues(alpha: 0.7),
              ),
            ),
          ),
        for (final fact in [
          if (runtime != null && runtime > Duration.zero)
            formatRuntimeShort(runtime),
          if (ageRating != null && ageRating.isNotEmpty) ageRating,
          ...summary.media,
        ])
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: AppRadius.circular(3),
              border: Border.all(color: color.withValues(alpha: 0.6)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                fact,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: color.withValues(alpha: 0.9),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The selected movie's title, tagline and summary, cut to whole lines.
class _MovieSummaryPane extends StatelessWidget {
  const _MovieSummaryPane({required this.title, required this.summary});

  /// Null leaves out the tagline too.
  final String? title;

  /// Null while it's being read.
  final MovieSummary? summary;

  @override
  Widget build(BuildContext context) {
    final title = this.title;
    final color = AppColorScheme.onBackground;
    final tagline = summary?.tagline;
    final overview = summary?.overview;
    const overviewStyle = TextStyle(fontSize: 14, height: 1.4);
    return ClipRect(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          if (title != null && tagline != null && tagline.isNotEmpty)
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
                  final line = MediaQuery.textScalerOf(context)
                      .scale(overviewStyle.fontSize! * overviewStyle.height!);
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
    final extended = _prefs.get(MovieListPreferences.extended);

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
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: onSurface.withValues(alpha: 0.6)),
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
              LibraryLayout.infoPanel => l10n.movieListLayoutInfoPanel,
              LibraryLayout.wide => l10n.movieListLayoutWide,
              LibraryLayout.fanart => l10n.movieListLayoutFanart,
              LibraryLayout.threeColumns => l10n.movieListLayoutThreeColumns,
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
        ],
        if (layout != LibraryLayout.grid) ...[
          divider,
          heading(l10n.movieListFirstLine),
          ..._lineTiles(l10n, MovieListLine.first),
          divider,
          widget.checkboxTile(
            l10n.movieListExtended,
            extended,
            () => _change(
              () => _prefs.set(MovieListPreferences.extended, !extended),
            ),
          ),
          if (extended) ...[
            heading(l10n.movieListSecondLine),
            ..._lineTiles(l10n, MovieListLine.second),
          ],
          note(
            extended ? l10n.movieListFitNoteExtended : l10n.movieListFitNote,
          ),
          note(l10n.movieListLookupNote),
        ],
      ],
    );
  }

  List<Widget> _lineTiles(AppLocalizations l10n, MovieListLine line) {
    final shown = MovieListPreferences.info(_prefs, line);
    return [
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
          shown.contains(value),
          () => _change(
            () => MovieListPreferences.toggleInfo(_prefs, line, value),
          ),
        ),
    ];
  }
}
