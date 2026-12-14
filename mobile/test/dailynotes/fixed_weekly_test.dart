import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/fixed_weekly.dart';

void main() {
  final monday = DateTime(2026, 12, 28, 15);

  test('missed dates exclude today and repeated reads do not accumulate', () {
    expect(missedWeeklyDates(monday, DateTime(2026, 12, 27)), 0);
    expect(missedWeeklyDates(monday, DateTime(2026, 12, 28, 23)), 0);
    expect(missedWeeklyDates(monday, DateTime(2026, 12, 29)), 1);
    expect(missedWeeklyDates(monday, DateTime(2027, 1, 4, 23)), 1);
    expect(missedWeeklyDates(monday, DateTime(2027, 1, 5)), 2);
    expect(missedWeeklyDates(monday, DateTime(2027, 1, 5, 22)), 2);
  });

  test('late Tuesday and late Monday both advance to the next Monday', () {
    for (final day in [4, 5]) {
      final completed = DateTime(2027, 1, day);
      expect(nextWeeklyAfterCatchUp(monday, completed), DateTime(2027, 1, 11));
    }
  });

  test('leap day and month boundary preserve the scheduled weekday', () {
    final due = DateTime.utc(2024, 2, 22);
    final completed = DateTime.utc(2024, 3, 1);
    expect(missedWeeklyDates(due, completed), 2);
    expect(nextWeeklyAfterCatchUp(due, completed), DateTime.utc(2024, 3, 7));
  });

  test('the catch-up helper does not define early or on-time completion', () {
    for (final day in [27, 28]) {
      expect(
        () => nextWeeklyAfterCatchUp(monday, DateTime(2026, 12, day, 23)),
        throwsArgumentError,
      );
    }
  });
}
