import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:moodiary_data/moodiary_data.dart';

/// Device-local monthly milliseconds. No open interval is ever persisted.
class ForegroundUsage extends ChangeNotifier with WidgetsBindingObserver {
  ForegroundUsage(this._db, {DateTime Function()? now, int Function()? ticks})
    : _now = now ?? DateTime.now,
      _ticks = ticks ?? _monotonicClock();

  static int Function() _monotonicClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsedMilliseconds;
  }

  static const _prefix = 'usage:foreground:';
  final MoodiaryDatabase _db;
  final DateTime Function() _now;
  final int Function() _ticks;
  final _months = <DateTime, int>{};
  Future<void> _writes = Future.value();
  Timer? _timer;
  int? _start;
  late DateTime _anchor;
  bool _started = false;
  bool _disposed = false;
  bool _failed = false;
  bool _loading = false;

  Map<DateTime, int>? get months {
    if (_failed || _loading) return null;
    final result = {..._months};
    if (_start != null) _add(result, _ticks() - _start!);
    return result;
  }

  void start() {
    if (_started) return;
    _started = true;
    _loading = true;
    _writes = _load();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    didChangeAppLifecycleState(
      binding.lifecycleState ?? AppLifecycleState.detached,
    );
  }

  Future<void> _load() async {
    try {
      final rows = await _db
          .customSelect(
            "SELECT key, value FROM dn_metadata WHERE key GLOB '$_prefix*'",
          )
          .get();
      for (final row in rows) {
        final key = row.read<String>('key').substring(_prefix.length);
        final value = int.parse(row.read<String>('value'));
        final date = DateTime(int.parse(key) ~/ 100, int.parse(key) % 100);
        if ('${date.year * 100 + date.month}' != key || value <= 0) {
          throw const FormatException();
        }
        _months[date] = (_months[date] ?? 0) + value;
      }
    } catch (_) {
      _failed = true;
    } finally {
      _loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.resumed) {
      if (_start != null) return;
      _anchor = _now().toLocal();
      _start = _ticks();
      _timer = Timer.periodic(const Duration(minutes: 1), (_) => checkpoint());
    } else if (_start != null) {
      _timer?.cancel();
      checkpoint();
      _start = null;
    }
  }

  // Use elapsed time for length, local calendar boundaries for attribution.
  void _add(Map<DateTime, int> target, int remaining) {
    var cursor = _anchor;
    while (remaining > 0) {
      final month = DateTime(cursor.year, cursor.month);
      final next = DateTime(cursor.year, cursor.month + 1);
      final until = next.millisecondsSinceEpoch - cursor.millisecondsSinceEpoch;
      final part = remaining < until ? remaining : until;
      target[month] = (target[month] ?? 0) + part;
      remaining -= part;
      cursor = next;
    }
  }

  Future<void> checkpoint() {
    final start = _start;
    if (start == null || _failed) return _writes;
    final end = _ticks();
    final delta = <DateTime, int>{};
    _add(delta, end - start);
    _start = end;
    _anchor = _now().toLocal();
    if (delta.isEmpty) return _writes;
    for (final entry in delta.entries) {
      _months[entry.key] = (_months[entry.key] ?? 0) + entry.value;
    }
    return _writes = _writes.then((_) async {
      if (_failed) return;
      try {
        await _db.transaction(() async {
          for (final entry in delta.entries) {
            final month = entry.key.year * 100 + entry.key.month;
            await _db.customStatement(
              'INSERT INTO dn_metadata (key, value) VALUES (?, ?) '
              'ON CONFLICT(key) DO UPDATE SET value = dn_metadata.value + excluded.value',
              ['$_prefix$month', entry.value.toString()],
            );
          }
        });
      } catch (_) {
        _failed = true;
      }
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    if (_started) WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    checkpoint();
    _disposed = true;
    super.dispose();
  }
}
