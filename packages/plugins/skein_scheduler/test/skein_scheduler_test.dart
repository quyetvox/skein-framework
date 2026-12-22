import 'dart:async';

import 'package:skein/skein.dart';
import 'package:skein_scheduler/skein_scheduler.dart';
import 'package:test/test.dart';

void main() {
  group('CronSchedule', () {
    test('parses 5-field UTC expressions and computes nextAfter', () {
      final every15 = CronSchedule.parse('*/15 * * * *');
      expect(
        every15.nextAfter(DateTime.utc(2026, 5, 1, 10, 7, 30)),
        equals(DateTime.utc(2026, 5, 1, 10, 15)),
      );
      expect(
        every15.nextAfter(DateTime.utc(2026, 5, 1, 10, 45)),
        equals(DateTime.utc(2026, 5, 1, 11, 0)),
      );

      final weekdayMorning = CronSchedule.parse('30 9 * * 1-5');
      // 2026-05-01 is Friday -> next weekday run at 09:30 is Monday 2026-05-04
      expect(
        weekdayMorning.nextAfter(DateTime.utc(2026, 5, 1, 10, 0)),
        equals(DateTime.utc(2026, 5, 4, 9, 30)),
      );
      expect(weekdayMorning.matches(DateTime.utc(2026, 5, 4, 9, 30)), isTrue);
      expect(weekdayMorning.matches(DateTime.utc(2026, 5, 3, 9, 30)), isFalse);
    });

    test('rejects invalid expressions and impossible dates', () {
      expect(() => CronSchedule.parse('* * *'), throwsArgumentError);
      expect(() => CronSchedule.parse('60 * * * *'), throwsArgumentError);
      expect(() => CronSchedule.parse('*/0 * * * *'), throwsArgumentError);
      expect(() => CronSchedule.parse('5-2 * * * *'), throwsArgumentError);

      final feb31 = CronSchedule.parse('0 0 31 2 *');
      expect(() => feb31.nextAfter(DateTime.utc(2026, 1, 1)), throwsStateError);
    });
  });

  group('Scheduler', () {
    test('prevents overlapping executions for the same job', () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      var runs = 0;

      final scheduler = Scheduler(autoStart: false);
      scheduler.addInterval('slow', const Duration(hours: 1), (_) async {
        runs++;
        if (!started.isCompleted) {
          started.complete();
        }
        await gate.future;
      });

      final first = scheduler.runNow('slow');
      await started.future;
      final skipped = await scheduler.runNow('slow');

      expect(skipped, isFalse);
      expect(runs, equals(1));

      gate.complete();
      expect(await first, isTrue);
      expect(await scheduler.runNow('slow'), isTrue);
      expect(runs, equals(2));
    });

    test('coordinates execution with SchedulerLock across two instances',
        () async {
      final sharedLock = InMemorySchedulerLock();
      final s1 = Scheduler(lock: sharedLock, autoStart: false);
      final s2 = Scheduler(lock: sharedLock, autoStart: false);
      final gate = Completer<void>();
      final started = Completer<void>();

      s1.addCron('report', '0 0 * * *', (_) async {
        if (!started.isCompleted) {
          started.complete();
        }
        await gate.future;
      });
      s2.addCron('report', '0 0 * * *', (_) async {});

      final first = s1.runNow('report');
      await started.future;
      final second = await s2.runNow('report');
      expect(second, isFalse);

      gate.complete();
      expect(await first, isTrue);
      expect(await s2.runNow('report'), isTrue);
    });

    test('rejects duplicate names and integrates with SkeinApp lifecycle',
        () async {
      final module = SchedulerModule();
      module.scheduler
          .addInterval('tick', const Duration(milliseconds: 25), (_) {});
      expect(
        () => module.scheduler
            .addInterval('tick', const Duration(seconds: 1), (_) {}),
        throwsArgumentError,
      );

      final app = SkeinApp()..use(module);
      await app.initialize();
      expect(module.scheduler.isRunning, isTrue);
      await app.close();
      expect(module.scheduler.isRunning, isFalse);
    });
  });
}
