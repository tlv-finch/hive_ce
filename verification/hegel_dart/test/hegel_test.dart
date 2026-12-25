import 'dart:async';

import 'package:hegel/test.dart';
import 'package:test/test.dart';

// No example database: every run starts from scratch, so the shrink results
// below do not depend on what an earlier run stored.
const quiet = HegelSettings(database: HegelSettings.noDatabase);

Future<HegelFailure> expectFailure(PropertyBody body,
    {HegelSettings settings = quiet}) async {
  try {
    await Hegel.run(body, settings: settings.copyWith(output: (_) {}));
  } on HegelFailure catch (f) {
    return f;
  }
  fail('expected the property to fail');
}

void main() {
  test('loads libhegel 0.53', () {
    expect(Hegel.libhegelVersion, startsWith('0.53.'));
  });

  group('runner', () {
    test('a passing property passes', () async {
      var cases = 0;
      await Hegel.run((tc) {
        cases++;
        final x = tc.draw(integers(min: -1000, max: 1000));
        expect(x + 0, x);
      }, settings: quiet.copyWith(testCases: 50));
      expect(cases, greaterThanOrEqualTo(50));
    });

    test('a failing integer property shrinks to the boundary', () async {
      int? last;
      final failure = await expectFailure((tc) {
        final x = tc.draw(integers(min: 0, max: 100000), name: 'x');
        last = x;
        if (x > 100) throw StateError('x too big: $x');
      });
      expect(last, 101);
      expect(failure.counterexamples, hasLength(1));
      final c = failure.counterexamples.single;
      expect(c.output, contains('final x_1 = 101;'));
      expect(c.error, isA<StateError>());
      expect(c.origin, contains('StateError at'));
      expect(c.origin, contains('hegel_test.dart'));
      expect(c.blob, isNotEmpty);
      expect(failure.toString(), contains("HegelSettings(replay: '"));
    });

    test('a list containing a negative shrinks to [-1]', () async {
      List<int>? last;
      await expectFailure((tc) {
        final xs = tc.draw(lists(integers(min: -1000, max: 1000)));
        last = xs;
        if (xs.any((x) => x < 0)) throw StateError('negative');
      });
      expect(last, [-1]);
    });

    test('expect failures are counterexamples attributed to the expect line',
        () async {
      final failure = await expectFailure((tc) {
        final s = tc.draw(text(maxSize: 20));
        // Sizes are in code points: String.length counts UTF-16 units, so
        // a 2-code-point string such as "0\u{10000}" already has length 3.
        expect(s.runes.length, lessThan(3));
      });
      final c = failure.counterexamples.single;
      expect(c.error, isA<TestFailure>());
      expect(c.output, contains('final draw_1 = "000";'));
    });

    test('assume() rejects test cases', () async {
      var accepted = 0;
      await Hegel.run((tc) {
        final x = tc.draw(integers(min: 0, max: 100));
        tc.assume(x.isEven);
        accepted++;
        expect(x.isEven, isTrue);
      }, settings: quiet.copyWith(testCases: 30));
      expect(accepted, greaterThanOrEqualTo(30));
    });

    test('filter() keeps only matching values', () async {
      await Hegel.run((tc) {
        final x =
            tc.draw(integers(min: 0, max: 1000).filter((v) => v % 3 == 0));
        expect(x % 3, 0);
      }, settings: quiet.copyWith(testCases: 50));
    });

    test('an unsatisfiable property is a run error, not a pass', () async {
      await expectLater(
        Hegel.run((tc) {
          tc.draw(integers());
          tc.reject();
        }, settings: quiet.copyWith(output: (_) {})),
        throwsA(isA<HegelRunError>()),
      );
    });

    test('async bodies are awaited per test case', () async {
      var inFlight = 0;
      int? last;
      await expectFailure((tc) async {
        expect(inFlight, 0, reason: 'test cases must not overlap');
        inFlight++;
        try {
          final x = tc.draw(integers(min: 0, max: 1000), name: 'x');
          await Future<void>.delayed(Duration.zero);
          await Future<void>.microtask(() {});
          last = x;
          if (x >= 500) throw StateError('async failure at $x');
        } finally {
          inFlight--;
        }
      });
      expect(last, 500);
    });

    test('a TestCase used after its body finished throws instead of crashing',
        () async {
      TestCase? leaked;
      await Hegel.run((tc) {
        leaked = tc;
        tc.draw(booleans());
      }, settings: quiet.copyWith(testCases: 1));
      expect(() => leaked!.draw(booleans()), throwsStateError);
    });

    test('the same seed gives the same sequence of draws', () async {
      Future<List<int>> drawsFor(int seed) async {
        final seen = <int>[];
        await Hegel.run((tc) {
          seen.add(tc.draw(integers(min: 0, max: 1 << 30)));
        }, settings: quiet.copyWith(seed: seed, testCases: 20));
        return seen;
      }

      final a = await drawsFor(1234);
      final b = await drawsFor(1234);
      final c = await drawsFor(99);
      expect(a, b);
      expect(a, isNot(c));
    });

    test('a reproduce blob replays the shrunk failure', () async {
      final failure = await expectFailure((tc) {
        final x = tc.draw(integers(min: 0, max: 1000));
        if (x > 37) throw StateError('big');
      });
      final blob = failure.counterexamples.single.blob!;
      final replayed = <int>[];
      final again = await expectFailure((tc) {
        final x = tc.draw(integers(min: 0, max: 1000));
        replayed.add(x);
        if (x > 37) throw StateError('big');
      }, settings: quiet.copyWith(replay: blob));
      expect(replayed, everyElement(38));
      expect(again.counterexamples, hasLength(1));
    });

    test('distinct failure origins are reported separately', () async {
      final failure = await expectFailure((tc) {
        final x = tc.draw(integers(min: 0, max: 1000));
        if (x > 900) throw StateError('high');
        if (x < 10) throw ArgumentError('low');
      }, settings: quiet.copyWith(reportMultipleFailures: true));
      expect(
          failure.counterexamples.map((c) => c.origin.split(' ').first).toSet(),
          {'StateError', 'ArgumentError'});
    });
  });

  group('generators', () {
    test('produce values within their bounds', () async {
      await Hegel.run((tc) {
        final b = tc.draw(booleans());
        expect(b, isA<bool>());
        final f = tc.draw(floats(min: -1.5, max: 2.5));
        expect(f, inInclusiveRange(-1.5, 2.5));
        final s = tc.draw(sampledFrom(['a', 'b', 'c']));
        expect(['a', 'b', 'c'], contains(s));
        expect(tc.draw(just(7)), 7);
        final o = tc.draw(
            oneOf([integers(min: 0, max: 3), integers(min: 10, max: 13)]));
        expect(o <= 3 || (o >= 10 && o <= 13), isTrue);
        final l = tc.draw(lists(booleans(), minSize: 2, maxSize: 4));
        expect(l.length, inInclusiveRange(2, 4));
        final u = tc.draw(lists(integers(min: 0, max: 5), unique: true));
        expect(u.toSet().length, u.length);
        final m =
            tc.draw(maps(integers(min: 0, max: 9), booleans(), maxSize: 5));
        expect(m.length, lessThanOrEqualTo(5));
        final (x, y) = tc.draw(tuples2(
            integers(min: 0, max: 1), text(alphabet: 'ab', maxSize: 3)));
        expect(x, inInclusiveRange(0, 1));
        expect(y, matches(RegExp(r'^[ab]{0,3}$')));
        final t = tc.draw(text(minSize: 1, maxSize: 5, codec: 'ascii'));
        expect(t.runes.length, inInclusiveRange(1, 5));
        expect(t.codeUnits.every((c) => c < 128), isTrue);
        final bytes = tc.draw(binary(maxSize: 8));
        expect(bytes.length, lessThanOrEqualTo(8));
        final opt = tc.draw(optional(integers(min: 1, max: 1)));
        expect(opt == null || opt == 1, isTrue);
        final mapped = tc.draw(integers(min: 0, max: 10).map((v) => v * 2));
        expect(mapped.isEven, isTrue);
        final dependent = tc.draw(integers(min: 1, max: 5)
            .flatMap((n) => lists(just(n), minSize: n, maxSize: n)));
        expect(dependent.every((v) => v == dependent.length), isTrue);
      }, settings: quiet.copyWith(testCases: 100));
    });

    test('composite draws print as one value and shrink', () async {
      final point = composite(
          (tc) => (
                tc.draw(integers(min: 0, max: 100)),
                tc.draw(integers(min: 0, max: 100))
              ),
          name: 'point',
          describe: (p) => 'Point(${p.$1}, ${p.$2})');
      (int, int)? last;
      final failure = await expectFailure((tc) {
        final p = tc.draw(point, name: 'p');
        last = p;
        if (p.$1 + p.$2 > 10) throw StateError('too far');
      });
      expect(last!.$1 + last!.$2, 11);
      expect(failure.counterexamples.single.output,
          contains('final p_1 = Point('));
    });
  });

  group('stateful', () {
    test('finds and shrinks a planted bug in a bounded stack', () async {
      final failure = await expectFailure((tc) async {
        final trace = <String>[];
        await runStateMachine(tc, _BuggyStack(trace));
      });
      final c = failure.counterexamples.single;
      expect(c.error, isA<TestFailure>());
      // The minimal failure: three pushes, the third of which the buggy
      // stack drops.
      expect(c.output, contains('Rule: push'));
      final pushes = RegExp('Rule: push').allMatches(c.output!).length;
      expect(pushes, 3);
      expect(RegExp('Rule: pop').allMatches(c.output!).length, 0);
    });

    test(
        'pools hand rules values added earlier; assume in a rule rejects only the rule',
        () async {
      var popsFromEmpty = 0;
      await Hegel.runStateful((tc) {
        final pool = Pool<int>(tc);
        final model = <int>[];
        return SimpleStateMachine(rules: [
          Rule('add', (tc) {
            final v = tc.draw(integers(min: 0, max: 9));
            pool.add(tc, v);
            model.add(v);
          }),
          Rule('take', (tc) {
            if (pool.isEmpty) popsFromEmpty++;
            final v = tc.draw(pool.consumed());
            expect(model.remove(v), isTrue);
          }),
          Rule('peek', (tc) {
            tc.assume(model.isNotEmpty);
            expect(model, contains(tc.draw(pool.reusable())));
          }),
        ], invariants: [
          Invariant(
              'pool mirrors model', (tc) => expect(pool.length, model.length),
              alwaysCheck: true),
        ]);
      }, settings: quiet.copyWith(testCases: 50));
      expect(popsFromEmpty, greaterThan(0),
          reason: 'drawing from an empty pool should reject, not fail');
    });

    test('invariant violation is found', () async {
      final failure = await expectFailure((tc) async {
        var counter = 0;
        await runStateMachine(
          tc,
          SimpleStateMachine(rules: [
            Rule('inc', (tc) => counter++),
            Rule('dec', (tc) => counter--),
          ], invariants: [
            Invariant('bounded', (tc) {
              if (counter.abs() > 2) {
                throw StateError('counter $counter escaped');
              }
            }, alwaysCheck: true),
          ]),
        );
      });
      final out = failure.counterexamples.single.output!;
      expect(RegExp('Rule: (inc|dec)').allMatches(out).length, 3);
    });

    test('async rules with concurrent workers interleave and a race is found',
        () async {
      await expectFailure((tc) async {
        var balance = 100;
        await runStateMachine(
          tc,
          SimpleStateMachine(rules: [
            Rule('withdraw', (tc) async {
              final amount = tc.draw(integers(min: 1, max: 60));
              if (balance >= amount) {
                await Future<void>.delayed(
                    Duration.zero); // check-then-act race
                balance -= amount;
              }
            }),
          ], invariants: [
            Invariant('non-negative',
                (tc) => expect(balance, greaterThanOrEqualTo(0)),
                alwaysCheck: true),
          ]),
          options: const StatefulOptions(maxConcurrency: 3),
        );
      }, settings: quiet.copyWith(testCases: 300));
    });
  });

  group('hegelTest', () {
    hegelTest('registers a property as a test', (tc) {
      final xs = tc.draw(lists(integers(min: 0, max: 10)));
      expect(xs.every((x) => x >= 0), isTrue);
    }, settings: quiet);

    hegelStatefulTest(
      'registers a state machine as a test',
      (tc) {
        final items = <int>[];
        return SimpleStateMachine(rules: [
          Rule('add', (tc) => items.add(tc.draw(integers(min: 0, max: 3)))),
          Rule('clear', (tc) => items.clear()),
        ], invariants: [
          Invariant('small', (tc) => expect(items.length, lessThan(1000))),
        ]);
      },
      settings: quiet,
    );
  });
}

/// A stack with capacity bookkeeping that silently drops the third push.
class _BuggyStack extends StateMachine {
  _BuggyStack(this.trace);
  final List<String> trace;
  final List<int> _items = [];
  final List<int> _model = [];

  @override
  List<Rule> get rules => [
        Rule('push', (tc) {
          final v = tc.draw(integers(min: 0, max: 100), name: 'v');
          if (_items.length != 2) _items.add(v); // planted bug
          _model.add(v);
          trace.add('push $v');
        }),
        Rule('pop', (tc) {
          tc.assume(_model.isNotEmpty);
          expect(_items.removeLast(), _model.removeLast());
          trace.add('pop');
        }),
      ];

  @override
  List<Invariant> get invariants => [
        Invariant('same length', (tc) => expect(_items.length, _model.length),
            alwaysCheck: true),
      ];
}
