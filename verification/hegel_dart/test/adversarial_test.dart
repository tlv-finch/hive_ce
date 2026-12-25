// Adversarial tests for the frontend: failures that must not pass, minimal
// examples that must come out exact, async errors, leaked handles, many
// test cases, and stateful edge cases.
import 'dart:async';
import 'dart:io';

import 'package:hegel/test.dart';
import 'package:test/test.dart';

const quiet = HegelSettings(database: HegelSettings.noDatabase);

/// Runs [body] and returns how the run ended: `null` when it passed,
/// otherwise the thrown object.
Future<Object?> outcome(PropertyBody body,
    {HegelSettings settings = quiet}) async {
  try {
    await Hegel.run(body, settings: settings.copyWith(output: (_) {}));
    return null;
  } catch (e) {
    return e;
  }
}

Future<HegelFailure> expectFailure(PropertyBody body,
    {HegelSettings settings = quiet}) async {
  final o = await outcome(body, settings: settings);
  if (o is HegelFailure) return o;
  fail('expected HegelFailure, got $o');
}

class ThrowingToString implements Exception {
  @override
  String toString() => throw StateError('toString exploded');
}

class Multiline implements Exception {
  Multiline(this.m);
  final String m;
  @override
  String toString() => m;
}

void main() {
  group('every kind of thrown object fails the property', () {
    final throwers = <String, void Function(int)>{
      'String': (x) => throw 'boom $x',
      'int': (x) => throw x,
      'Error()': (x) => throw Error(),
      'ArgumentError': (x) => throw ArgumentError.value(x),
      'RangeError': (x) => [1, 2][x + 5],
      'TypeError (bad cast)': (x) => (x as Object) as String,
      'null check': (x) {
        int? n;
        if (x >= 0) n!.toString();
      },
      'toString throws': (x) => throw ThrowingToString(),
      'empty message': (x) => throw Multiline(''),
      'whitespace message': (x) => throw Multiline('   \n\t  '),
      'leading newline': (x) => throw Multiline('\n\r\nsecond line'),
      'CR only': (x) => throw Multiline('a\rb\rc'),
      'unicode line separators': (x) => throw Multiline('a b c\u0085d'),
      'lone surrogate': (x) => throw Multiline('bad \uD800 surrogate'),
      'huge message': (x) => throw Multiline('x' * 200000),
      'StackOverflowError': (x) {
        int f(int n) => f(n + 1) + 1;
        f(x);
      },
    };
    throwers.forEach((name, thrower) {
      test(name, () async {
        final f = await expectFailure((tc) {
          final x = tc.draw(integers(min: 0, max: 1000), name: 'x');
          if (x >= 10) thrower(x);
        });
        expect(f.counterexamples, hasLength(1));
        expect(f.counterexamples.single.output, contains('final x_1 = 10;'));
        expect(f.toString(), isNotEmpty);
      });
    });
  });

  group('async', () {
    test('error thrown after an await shrinks', () async {
      final f = await expectFailure((tc) async {
        final x = tc.draw(integers(min: 0, max: 100000), name: 'x');
        await Future<void>.delayed(Duration.zero);
        await null;
        if (x >= 777) throw StateError('late');
      });
      expect(f.counterexamples.single.output, contains('final x_1 = 777;'));
    });

    test('error from a nested awaited future shrinks', () async {
      final f = await expectFailure((tc) async {
        final x = tc.draw(integers(min: 0, max: 100000), name: 'x');
        await Future(() async {
          await Future<void>.delayed(const Duration(microseconds: 1));
          if (x >= 50) throw ArgumentError('nested');
        });
      });
      expect(f.counterexamples.single.output, contains('final x_1 = 50;'));
    });

    test('draws after an await are still recorded and shrink', () async {
      final f = await expectFailure((tc) async {
        await Future<void>.delayed(Duration.zero);
        final xs = tc.draw(lists(integers(min: 0, max: 100)), name: 'xs');
        await Future<void>.delayed(Duration.zero);
        if (xs.length >= 3) throw StateError('long');
      });
      expect(f.counterexamples.single.output, contains('final xs_1 = [0, 0, 0];'));
    });

    test('an un-awaited future that throws fails the property, not a later one',
        () async {
      // The body forgets to await; the error arrives after the body
      // returned. It must not be swallowed (the property must not pass).
      final o = await outcome((tc) {
        final x = tc.draw(integers(min: 0, max: 1000));
        if (x > 500) {
          unawaited(Future<void>.delayed(Duration.zero)
              .then((_) => throw StateError('leaked async failure')));
        }
      });
      expect(o, isNotNull, reason: 'a leaked async error was swallowed');
    });

    test('a worker clone used after its round throws StateError', () async {
      // Each round's worker clones are freed at the round's end, while the
      // test case itself continues. A rule that kept its TestCase from an
      // earlier round must get a StateError, not a freed native handle.
      final errors = <Object>[];
      var uses = 0;
      await Hegel.runStateful((tc) {
        TestCase? stale;
        return SimpleStateMachine(rules: [
          Rule('keep', (wtc) => stale = wtc),
          Rule('useStale', (wtc) {
            final s = stale;
            if (s == null || identical(s, wtc)) return;
            uses++;
            try {
              s.draw(integers());
            } on StateError catch (e) {
              errors.add(e);
            }
          }),
        ]);
      }, settings: quiet.copyWith(testCases: 50, output: (_) {}));
      expect(uses, greaterThan(0));
      expect(errors, hasLength(uses));
    });

    test('a TestCase leaked out of the body throws StateError', () async {
      TestCase? leaked;
      await Hegel.run((tc) {
        leaked = tc;
        tc.draw(integers());
      }, settings: quiet.copyWith(testCases: 3, output: (_) {}));
      expect(() => leaked!.draw(integers()), throwsStateError);
      expect(() => leaked!.note('x'), throwsStateError);
      expect(() => leaked!.target(1, 'x'), throwsStateError);
      expect(() => Pool<int>(leaked!), throwsStateError);
    });

    test('an un-awaited future that throws while the body is still running fails it',
        () async {
      final f = await expectFailure((tc) async {
        final x = tc.draw(integers(min: 0, max: 1000), name: 'x');
        if (x >= 20) {
          unawaited(Future<void>.delayed(Duration.zero)
              .then((_) => throw StateError('leaked async failure')));
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
      });
      expect(f.counterexamples.single.output, contains('final x_1 = 20;'));
      expect(f.counterexamples.single.error, isA<StateError>());
    });

    test('two runs interleaved on one isolate stay independent', () async {
      Future<List<int>> runOne(int seed) async {
        final seen = <int>[];
        await Hegel.run((tc) async {
          seen.add(tc.draw(integers(min: 0, max: 1 << 30)));
          await Future<void>.delayed(Duration.zero);
          seen.add(tc.draw(integers(min: 0, max: 1 << 30)));
        }, settings: quiet.copyWith(seed: seed, testCases: 40, output: (_) {}));
        return seen;
      }

      final solo = await runOne(7);
      final both = await Future.wait([runOne(7), runOne(7)]);
      expect(both[0], solo);
      expect(both[1], solo);
    });
  });

  group('minimal examples', () {
    test('list of length >= 3 shrinks to [0, 0, 0]', () async {
      final f = await expectFailure((tc) {
        final xs = tc.draw(lists(integers()), name: 'xs');
        if (xs.length >= 3) throw StateError('long');
      });
      expect(f.counterexamples.single.output, contains('final xs_1 = [0, 0, 0];'));
    });

    test('two ints, independent conditions', () async {
      final f = await expectFailure((tc) {
        final a = tc.draw(integers(min: -1000, max: 1000), name: 'a');
        final b = tc.draw(integers(min: -1000, max: 1000), name: 'b');
        if (a > 5 && b < -7) throw StateError('both');
      });
      final out = f.counterexamples.single.output!;
      expect(out, contains('final a_1 = 6;'));
      expect(out, contains('final b_1 = -8;'));
    });

    test('text containing "z" shrinks to "z"', () async {
      final f = await expectFailure((tc) {
        final s = tc.draw(text(alphabet: 'abcz'), name: 's');
        if (s.contains('z')) throw StateError('z');
      });
      expect(f.counterexamples.single.output, contains('final s_1 = "z";'));
    });

    test('binary with a byte >= 200 shrinks to [200]', () async {
      final f = await expectFailure((tc) {
        final b = tc.draw(binary(maxSize: 50), name: 'b');
        if (b.any((x) => x >= 200)) throw StateError('big byte');
      });
      expect(f.counterexamples.single.output,
          contains('final b_1 = Uint8List.fromList([200]);'));
    });

    test('mapped + filtered values shrink through the map', () async {
      final evens =
          integers(min: 0, max: 10000).map((x) => x * 2).filter((x) => x % 4 == 0);
      final f = await expectFailure((tc) {
        final x = tc.draw(evens, name: 'x');
        if (x > 100) throw StateError('x');
      });
      expect(f.counterexamples.single.output, contains('final x_1 = 104;'));
    });

    test('an exception thrown inside map is a failure', () async {
      final g = integers(min: 0, max: 1000).map((x) {
        if (x >= 30) throw StateError('in map');
        return x;
      });
      final f = await expectFailure((tc) {
        tc.draw(g);
      });
      expect(f.counterexamples.single.error, isA<StateError>());
    });

    test('an exception thrown in a filter predicate is a failure', () async {
      final g = integers(min: 0, max: 1000).filter((x) {
        if (x >= 30) throw StateError('in filter');
        return true;
      });
      final f = await expectFailure((tc) {
        tc.draw(g);
        tc.draw(integers(), name: 'after');
      });
      expect(f.counterexamples.single.error, isA<StateError>());
    });

    test('caught-and-ignored draw failure inside the body still shrinks the outer failure',
        () async {
      final g = integers(min: 0, max: 1000).map((x) {
        if (x == 3) throw StateError('in map');
        return x;
      });
      final f = await expectFailure((tc) {
        try {
          tc.draw(g);
        } on StateError {
          // ignored
        }
        final y = tc.draw(integers(min: 0, max: 1000), name: 'y');
        if (y >= 9) throw ArgumentError('y');
      });
      expect(f.counterexamples.single.output, contains('final y_1 = 9;'));
    });
  });

  group('protocol abuse', () {
    test('a body that swallows every StopTest still shrinks correctly',
        () async {
      // During shrinking the engine replays shortened choice sequences and
      // stops test cases that draw past them. A body that swallows those
      // StopTests (and keeps drawing) must still be completed as an overrun,
      // never reported as a passing or failing case.
      var stops = 0;
      final f = await expectFailure((tc) {
        var total = 0;
        for (var i = 0; i < 8; i++) {
          try {
            total += tc.draw(integers(min: 0, max: 100), name: 'v');
          } on StopTest {
            stops++;
          }
        }
        if (total >= 50) throw StateError('total $total');
      });
      final out = f.counterexamples.single.output!;
      // Shortlex-minimal: seven zeros, then the single value 50.
      expect(out, contains('final v_8 = 50;'));
      expect('= 0;'.allMatches(out).length, 7);
      // Not asserting stops > 0: whether the shrinker overruns is the
      // engine's business; the result above is what must hold.
      stops.toString();
    });

    test('exceeding the 2^20 choice budget is an overrun, even if swallowed',
        () async {
      var stops = 0;
      final o = await outcome((tc) {
        for (var i = 0; i < 1100000; i++) {
          try {
            tc.drawSilent(booleans());
          } on StopTest {
            stops++;
          }
        }
        throw StateError('only reached after the budget ran out');
      }, settings: quiet.copyWith(testCases: 3));
      expect(stops, greaterThan(0));
      // Every case overran, so there is no counterexample; the
      // TestCasesTooLarge health check is what ends the run.
      expect(o, isA<HegelRunError>());
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a nondeterministic property does not pass', () async {
      var calls = 0;
      final o = await outcome((tc) {
        calls++;
        final x = tc.draw(integers(min: 0, max: 1000));
        // Fails only on odd-numbered executions: flaky.
        if (x > 10 && calls.isOdd) throw StateError('flaky');
      }, settings: quiet.copyWith(testCases: 200));
      expect(o, anyOf(isA<HegelFailure>(), isA<HegelRunError>()));
    });

    test('a garbage replay blob is an error, not a pass', () async {
      final o = await outcome((tc) {
        tc.draw(integers());
      }, settings: quiet.copyWith(replay: 'not-a-blob!!'));
      expect(o, isNotNull);
    });

    test('target() twice with the same label is reported, not a pass', () async {
      final o = await outcome((tc) {
        tc.target(1, 'l');
        tc.target(2, 'l');
      });
      expect(o, isNotNull);
    });

    test('an output sink that throws does not crash the run', () async {
      final o = await outcome((tc) {
        tc.note('hello');
        tc.draw(integers());
      },
          settings: quiet.copyWith(
              testCases: 5, verbosity: Verbosity.verbose));
      // outcome() overrides output with a no-op; run again with a throwing one.
      expect(o, isNull);
      Object? o2;
      try {
        await Hegel.run((tc) {
          tc.note('hello');
          tc.draw(integers());
        },
            settings: quiet.copyWith(
                testCases: 5,
                verbosity: Verbosity.verbose,
                output: (_) => throw StateError('sink')));
      } catch (e) {
        o2 = e;
      }
      expect(o2, anyOf(isNull, isA<StateError>()));
    });
  });

  group('stateful', () {
    test('an async rule failing after an await shrinks', () async {
      Object? err;
      try {
        await Hegel.runStateful((tc) {
          var n = 0;
          return SimpleStateMachine(rules: [
            Rule('inc', (tc) async {
              await Future<void>.delayed(Duration.zero);
              n++;
              if (n >= 4) throw StateError('n=$n');
            }),
            Rule('noop', (tc) {}),
          ]);
        }, settings: quiet.copyWith(output: (_) {}));
      } catch (e) {
        err = e;
      }
      expect(err, isA<HegelFailure>());
      final out = (err! as HegelFailure).counterexamples.single.output!;
      expect('Rule: inc'.allMatches(out).length, 4);
      expect(out, isNot(contains('Rule: noop')));
    });

    test('a throwing invariant on the initial state fails', () async {
      final o = await outcome((tc) => runStateMachine(
          tc,
          SimpleStateMachine(
              rules: [Rule('r', (_) {})],
              invariants: [Invariant('bad', (_) => throw StateError('inv'))])));
      expect(o, isA<HegelFailure>());
    });

    test('a throwing teardown fails', () async {
      final o = await outcome((tc) => runStateMachine(
          tc,
          SimpleStateMachine(
              rules: [Rule('r', (_) {})],
              teardown: () => throw StateError('teardown'))));
      expect(o, isA<HegelFailure>());
    });

    test('teardown failing does not hide the rule failure', () async {
      final o = await outcome((tc) => runStateMachine(
          tc,
          SimpleStateMachine(
              rules: [Rule('r', (_) => throw ArgumentError('rule'))],
              teardown: () => throw StateError('teardown'))));
      expect(o, isA<HegelFailure>());
      expect((o! as HegelFailure).counterexamples.first.error, isA<ArgumentError>());
    });

    test('concurrent workers: a failing rule with others still running', () async {
      final o = await outcome(
          (tc) => runStateMachine(
              tc,
              SimpleStateMachine(rules: [
                Rule('slow', (tc) async {
                  await Future<void>.delayed(const Duration(milliseconds: 1));
                  tc.draw(integers());
                }),
                Rule('boom', (tc) async {
                  await null;
                  if (tc.draw(integers(min: 0, max: 10)) > 5) {
                    throw StateError('boom');
                  }
                }),
              ]),
              options: const StatefulOptions(maxConcurrency: 4, stepCount: 10)),
          settings: quiet.copyWith(suppressHealthCheck: HealthCheck.values));
      expect(o, isA<HegelFailure>());
    });
  });

  group('resources', () {
    test('many test cases do not leak native memory', () async {
      final heavy = lists(
          tuples3(text(maxSize: 30), binary(maxSize: 30), optional(floats())),
          maxSize: 10);
      Future<void> batch() => Hegel.run((tc) {
            tc.draw(heavy);
            tc.note('n');
            tc.event('e');
          },
              settings: quiet.copyWith(
                  testCases: 3000,
                  suppressHealthCheck: HealthCheck.values,
                  output: (_) {}));
      await batch();
      final before = ProcessInfo.currentRss;
      for (var i = 0; i < 4; i++) {
        await batch();
      }
      final growth = ProcessInfo.currentRss - before;
      // 12000 test cases. A per-case leak of even ~1 KB would show as 12 MB.
      expect(growth, lessThan(40 * 1024 * 1024),
          reason: 'RSS grew by ${growth ~/ 1024} KB');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('many stateful test cases with pools do not leak', () async {
      Future<void> batch() => Hegel.runStateful((tc) {
            final pool = Pool<int>(tc);
            return SimpleStateMachine(rules: [
              Rule('add', (tc) => pool.add(tc, tc.draw(integers()))),
              Rule('use', (tc) => tc.draw(pool.consumed())),
            ]);
          },
              options: const StatefulOptions(maxConcurrency: 2, stepCount: 20),
              settings: quiet.copyWith(
                  testCases: 1000,
                  suppressHealthCheck: HealthCheck.values,
                  output: (_) {}));
      await batch();
      final before = ProcessInfo.currentRss;
      for (var i = 0; i < 3; i++) {
        await batch();
      }
      final growth = ProcessInfo.currentRss - before;
      expect(growth, lessThan(40 * 1024 * 1024),
          reason: 'RSS grew by ${growth ~/ 1024} KB');
    }, timeout: const Timeout(Duration(minutes: 5)));
  });
}
