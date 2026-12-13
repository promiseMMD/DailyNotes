import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/theme_style_preference.dart';
import 'package:moodiary_storage/testing.dart';

void main() {
  const key = 'dailynotes.theme-style.v1';

  test('missing choice defaults to C without writing', () {
    final storage = MemoryKVStorage();
    expect(ThemeStylePreference(storage).read(), DailyNotesStyle.c);
    expect(storage.data, isEmpty);
  });

  test('invalid values fall back to C without repairing storage', () {
    final storage = MemoryKVStorage();
    for (final invalid in <Object>['', 'E', 'a', ' B ', 1]) {
      storage.data[key] = invalid;
      expect(ThemeStylePreference(storage).read(), DailyNotesStyle.c);
      expect(storage.data, {key: invalid});
    }
  });

  test('new readers see the latest explicit choice and only its key changes', () {
    const existing = {
      'themeAccentColor': 0xFF2E59A7,
      'themeAccentMode': 1,
      'syncProvider': 'webdav',
      'syncPendingLocal': false,
    };
    final storage = MemoryKVStorage()..data.addAll(existing);
    const choices = {
      DailyNotesStyle.a: 'A',
      DailyNotesStyle.b: 'B',
      DailyNotesStyle.c: 'C',
      DailyNotesStyle.d: 'D',
    };
    for (final choice in choices.entries) {
      ThemeStylePreference(storage).save(choice.key);
      expect(ThemeStylePreference(storage).read(), choice.key);
      expect(storage.data, {...existing, key: choice.value});
    }
  });
}
