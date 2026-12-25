# hegel (Dart)

A Dart frontend for [Hegel](https://hegel.dev), Antithesis's property-based
testing library family. Like every Hegel frontend it is a thin layer over the
native engine, **libhegel**, which owns generation, shrinking, the example
database, swarm testing and stateful rule selection. This package binds
libhegel's C ABI with `dart:ffi`, written against `hegel.h` from libhegel
**0.53.7** (it refuses to load another `0.x` minor).

It works under `dart test` and `flutter test` (the VM, not web: there is no
Wasm adapter).

## Getting libhegel

The native library is not committed. Fetch the pinned release asset (needs an
authenticated `gh`):

```sh
tool/fetch_libhegel.sh            # host platform -> native/libhegel-<os>-<arch>.<ext>
tool/fetch_libhegel.sh linux-amd64
```

The script downloads `libhegel/0.53.7` from `hegeldev/hegel`, checks each file
against the sha256 published with the release and, for darwin-arm64 and
`hegel.h`, against checksums pinned in the script.

The library is resolved at first use from `HEGEL_LIBRARY_PATH` if set, else
`native/<platform library>` in this package (located through the package
config).

## Running the tests

```sh
dart pub get && dart test
```

The hive_ce properties in `../hive_props` use it as a path dependency.

## API

```dart
import 'package:hegel/hegel.dart';       // core
import 'package:hegel/test.dart';        // core + hegelTest / hegelStatefulTest
```

### Running a property

```dart
hegelTest('reversing twice is the identity', (tc) {
  final xs = tc.draw(lists(integers(min: -10, max: 10)), name: 'xs');
  expect(xs.reversed.toList().reversed.toList(), xs);
});

// Or without package:test:
await Hegel.run((tc) async {
  final x = tc.draw(integers(min: 0, max: 1000));
  await somethingAsync(x);          // bodies may be async; each is awaited
}, settings: const HegelSettings(testCases: 500), name: 'my property');
```

- `Hegel.run(body, {settings, name, sourceFile, sourceLine}) -> Future<void>`:
  completes when the property held; throws `HegelFailure` (counterexamples,
  each with `origin`, `output` — the printed draws and notes —, `diagnostic`,
  `caveat`, `blob`, and the captured `error`/`stackTrace`) when it failed, and
  `HegelRunError` (`kind`: healthCheck, unsatisfiable, flaky, …) when the run
  reached no verdict. `name` is the default database key and the Antithesis
  assertion name.
- `hegelTest(name, body, {settings, timeout, skip, tags})`,
  `hegelStatefulTest(name, machineFactory, {settings, options, …})`.
- `Hegel.runStateful(machineFactory, {settings, options, name})`.

Test cases run one at a time: the runner awaits the body before asking the
engine for the next case. A `TestCase` used after its body returned (from an
un-awaited future), or a stateful worker's `TestCase` kept past the end of its
round, throws `StateError` instead of touching freed memory.

Each body runs in its own error zone. An error from work the body started but
did not await (an un-awaited future, a timer) fails that test case, and is
shrunk like any other failure, when it surfaces while the body runs or within
one event-loop turn after it returns. Later errors go to the enclosing zone
(under package:test, they fail the test unshrunk). The runner waits that one
turn with a real `Future.delayed(Duration.zero)`, so `Hegel.run` must not be
called inside `testWidgets` or `fakeAsync` fake time: it would wait forever.

A rule, invariant or teardown that fails reports that failure. If teardown
also fails after a rule or invariant failure, the teardown error is only
noted in the output.

### TestCase

| Member | Meaning |
| --- | --- |
| `T draw<T>(Generator<T> g, {String? name})` | Draw; printed in the report as `final <name>_<n> = <value>;` |
| `T drawSilent<T>(Generator<T> g)` | Draw without printing |
| `void assume(bool c, [String? why])` / `Never reject([why])` | Discard the case (in a stateful rule: just the rule) |
| `void note(String m)` | Add a line to the case's report |
| `void target(num v, String label)` | Targeted search toward higher `v` |
| `void event(String label)` / `eventValue(label, v)` | Statistics (`showStatistics: true`) |
| `bool wantsOutput` | Whether this case's output is kept (skip costly notes when false) |

Any exception other than Hegel's own makes the case a counterexample. Its
*origin* (how distinct bugs are told apart) is the exception's type plus the
first stack frame outside `dart:`, Hegel and the test framework, so an
`expect` failure is attributed to the `expect` line.

### Generators

`booleans({p})`, `integers({min, max})` (64-bit), `floats({min, max,
allowNan, allowInfinity, excludeMin, excludeMax})`, `just(v)`,
`sampledFrom(list)`, `oneOf(generators)`, `optional(g)`, `lists(g, {minSize,
maxSize, unique, uniqueBy})`, `maps(keys, values, {minSize, maxSize})`,
`tuples2/3/4(...)` (records), `text({minSize, maxSize, alphabet, codec})`,
`binary({minSize, maxSize})`, `composite((tc) => ..., {name, describe})`, and
on any generator `.map(f)`, `.filter(pred)` (3 attempts, then the case is
rejected), `.flatMap(f)`. Subclass `Generator<T>` (`labelName`, `doDraw`,
optionally `components` and `describe`) for custom ones; draw component
values with `tc.drawSilent` so each gets a shrinking span.

`text` sizes count code points, not UTF-16 units: a string at `maxSize` can
have a larger `String.length`, and the shrinker treats `"0\u{10000}"` (two
code points, length 3) as smaller than `"000"`. Measure with `s.runes.length`.

### Settings

`HegelSettings({profile, testCases, seed, derandomize, database,
databaseKey, verbosity, suppressHealthCheck, phases, reportMultipleFailures,
stopOnFirstFailure, showStatistics, unboundedChoices, printBlob, backend,
nondeterminismStrictness, replay, output})`, with `copyWith`. Null fields keep
the libhegel profile's value (and the `HEGEL_*` environment variables, e.g.
`HEGEL_TEST_CASES`, `HEGEL_SEED`). `database: HegelSettings.noDatabase` (`''`)
turns the example database off; by default it lives in `.hegel/` under the
working directory. `replay: '<blob>'` replays a failure report's blob.
`output` receives libhegel's own lines (default `print`).

### Stateful testing

```dart
class Counter extends StateMachine {
  int value = 0;
  @override
  List<Rule> get rules => [
        Rule('inc', (tc) => value++),
        Rule('add', (tc) async => value += tc.draw(integers(min: 0, max: 3))),
      ];
  @override
  List<Invariant> get invariants => [
        Invariant('non-negative', (tc) => expect(value, greaterThanOrEqualTo(0)), alwaysCheck: true),
      ];
}

hegelStatefulTest('counter', (tc) => Counter(),
    options: const StatefulOptions(stepCount: 50, maxConcurrency: 1));
// or, inside any property body: await runStateMachine(tc, Counter(), options: ...);
```

- `Rule(name, body, {groups, weight})`, `Invariant(name, body, {alwaysCheck,
  pauseFaults})`, `StateMachine` (`rules`, `invariants`, `teardown()`),
  `SimpleStateMachine(rules:, invariants:, teardown:)`.
- `StatefulOptions({stepCount = 50, maxConcurrency = 1})`. With
  `maxConcurrency > 1`, each round runs up to that many **async workers** on
  the isolate, each with its own cloned engine stream; their rules interleave
  at `await` points. Rules in different `groups` never share a round.
- `Pool<T>(tc)` is Hypothesis's *bundle*: `pool.add(tc, v)`,
  `tc.draw(pool.reusable())`, `tc.draw(pool.consumed())`; drawing from an
  empty pool rejects the rule.
- Every invariant runs on the initial and final states; others are sampled
  by the engine at join points unless `alwaysCheck`.

## Compared with the other frontends

Implemented: the run loop (`run_start`/`run_start_blob` → `next_test_case` →
`mark_complete` → `run_result`), failure reports from `hegel_failure_output`/
`diagnostic`/`caveat`/`reproduction_blob` with the original exception kept per
origin (no replay run is needed to re-raise it), blob replay, the settings
setters (except observability and `set_from_string`), spans and labels, collections, pools, engine-owned state machines
(rule groups, weights, sampled/always invariants, pause-faults, worker clones
with `set_worker`), primitive draws for booleans, integers, floats, text,
bytes.

Not implemented: big integers (`generate_integer_big`), regex/email/URL/domain
strings and Lark grammars, dates/times/zones, UUIDs and IP addresses,
recursive generators (`hegel_new_recursion`), `repeat`, explicit examples,
the pretty printer (draws print through `hegel_note` with `reprValue`, not
`hegel_test_case_printer`), indented `hegel_test_case_block` sections for
rule bodies, observability callbacks, profile registration, and a Wasm
adapter. Stateful concurrency is async interleaving on one isolate, not
threads.

Engine rules this frontend follows (see libhegel's `docs/nondeterminism.md`):
a failure's origin is stable for a given throw site; outcome or generation
nondeterminism (timers, real I/O, unseeded randomness in the body) is
detected and handled by the engine, at the cost of confirmation replays —
keep bodies deterministic in the drawn data where you can.
