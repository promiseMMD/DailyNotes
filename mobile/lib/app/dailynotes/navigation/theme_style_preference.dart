import 'package:moodiary_storage/moodiary_storage.dart';

enum DailyNotesStyle {
  a('A'),
  b('B'),
  c('C'),
  d('D');

  const DailyNotesStyle(this.code);

  final String code;
}

/// Device-only choice. Reading a fallback never records a user selection.
final class ThemeStylePreference {
  const ThemeStylePreference(this._storage);

  static const _key = 'dailynotes.theme-style.v1';
  final IKVStorage _storage;

  DailyNotesStyle read() {
    try {
      final code = _storage.get<String>(_key);
      for (final style in DailyNotesStyle.values) {
        if (style.code == code) return style;
      }
    } on TypeError {
      // A value of the wrong type is not a valid selection.
      return DailyNotesStyle.c;
    }
    return DailyNotesStyle.c;
  }

  void save(DailyNotesStyle style) => _storage.set<String>(_key, style.code);
}
