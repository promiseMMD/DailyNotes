import 'package:flutter/foundation.dart' show internal;
import 'package:flutter/widgets.dart';
import 'package:moodiary_models/moodiary_models.dart';

/// Requested presentation only; this never changes the diary query or sort.
enum DiaryDateLayout { continuous, dateRail, monthHierarchy }

/// Scoped to one ordinary-diary filter and ordering on the home page.
class DiaryLayoutViewport extends StatefulWidget {
  const DiaryLayoutViewport({
    super.key,
    required this.layout,
    required this.child,
  });

  final DiaryDateLayout? layout;
  final Widget child;

  @override
  State<DiaryLayoutViewport> createState() => _DiaryLayoutViewportState();
}

class _DiaryLayoutViewportState extends State<DiaryLayoutViewport> {
  final _entries = <_DiaryLayoutEntryState>{};
  int _revision = 0;

  @override
  void didUpdateWidget(DiaryLayoutViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layout == widget.layout) return;
    final revision = ++_revision;

    // Read the old geometry before the day headers and date rails reflow.
    if (_entries.isEmpty) return;
    final oldPosition = _entries.first.scrollable.position;
    if (!oldPosition.hasContentDimensions || oldPosition.extentBefore == 0) {
      return;
    }
    String? id;
    var nearest = double.infinity;
    double center = 0;
    for (final entry in _entries) {
      final y = entry.center;
      if (y == null || y <= 0 || y >= oldPosition.viewportDimension) continue;
      final distance = (y - oldPosition.viewportDimension / 2).abs();
      if (distance < nearest) {
        nearest = distance;
        center = y;
        id = entry.id;
      }
    }
    if (id == null) return;

    // A lazy list may no longer have the same row mounted. Estimate once,
    // then advance by overlapping viewports until the actual ID is laid out.
    var firstFrame = true;
    int? lastDirection;
    void restore(Duration _) {
      if (!mounted || revision != _revision || _entries.isEmpty) return;
      final row = _entries.first;
      final position = row.scrollable.position;
      if (!position.hasContentDimensions ||
          position.isScrollingNotifier.value) {
        return;
      }
      final max = position.maxScrollExtent;
      final pixels = position.pixels;
      final height = position.viewportDimension;
      if (!max.isFinite || height <= 0) return;
      for (final entry in _entries) {
        if (entry.id != id) continue;
        final y = entry.center;
        if (y == null) return;
        final target = (pixels + y - center).clamp(0.0, max);
        if ((target - pixels).abs() > .5) position.jumpTo(target);
        return;
      }
      final diaries = row.widget.diaries;
      final index = diaries.indexWhere((diary) => diary.id == id);
      if (index < 0) return;
      final visible = _entries.where((entry) {
        final y = entry.center;
        return y != null && y > 0 && y < height;
      }).firstOrNull;
      if (visible == null) return;
      final direction = (index - visible.widget.index).sign;
      if (lastDirection != null && direction != lastDirection) return;
      final estimate = (max + height) * (index + .5) / diaries.length - center;
      // A single estimate can overshoot on variable-height days. Once we
      // step through adjacent viewports, never oscillate between two pages.
      final useEstimate = firstFrame && (estimate - pixels) * direction > 0;
      firstFrame = false;
      if (!useEstimate) lastDirection = direction;
      final next = useEstimate ? estimate : pixels + direction * height * .8;
      final target = next.clamp(0.0, max);
      if ((target - pixels).abs() <= .5) return;
      position.jumpTo(target);
      WidgetsBinding.instance.addPostFrameCallback(restore);
    }

    WidgetsBinding.instance.addPostFrameCallback(restore);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Track only mounted cards, excluding date headers and long-record previews.
@internal
class DiaryLayoutEntry extends StatefulWidget {
  const DiaryLayoutEntry({
    super.key,
    required this.diaries,
    required this.index,
    required this.child,
  });

  final List<Diary> diaries;
  final int index;
  final Widget child;

  @override
  State<DiaryLayoutEntry> createState() => _DiaryLayoutEntryState();
}

class _DiaryLayoutEntryState extends State<DiaryLayoutEntry> {
  late final _owner = context
      .findAncestorStateOfType<_DiaryLayoutViewportState>();
  late final scrollable = context.findAncestorStateOfType<ScrollableState>()!;

  String get id => widget.diaries[widget.index].id;

  double? get center {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final y = box
        .localToGlobal(
          box.size.center(Offset.zero),
          ancestor: scrollable.context.findRenderObject(),
        )
        .dy;
    return y.isFinite ? y : null;
  }

  @override
  void initState() {
    super.initState();
    _owner?._entries.add(this);
  }

  @override
  void dispose() {
    _owner?._entries.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
