part of 'core.dart';

/// A rule of a [StateMachine]: an action the engine may choose to run.
///
/// A rule rejects itself (not the whole test case) with `tc.assume(...)`
/// or by drawing from an empty [Pool]. Rules may be async.
class Rule {
  const Rule(this.name, this.body, {this.groups = const [], this.weight = 1.0});

  final String name;
  final FutureOr<void> Function(TestCase tc) body;

  /// Concurrency groups ([StatefulOptions.maxConcurrency] > 1): rules in the
  /// same group may interleave; rules sharing no group never overlap. Rules
  /// naming no group share one implicit default group.
  final List<String> groups;

  /// Relative selection weight (finite, positive).
  final double weight;
}

/// An invariant of a [StateMachine]: checked on the initial state, at
/// sampled join points (every one with [alwaysCheck]) and on the final
/// state. Must not mutate the machine.
class Invariant {
  const Invariant(this.name, this.body,
      {this.alwaysCheck = false, this.pauseFaults = false});

  final String name;
  final FutureOr<void> Function(TestCase tc) body;
  final bool alwaysCheck;

  /// Inside Antithesis, pause fault injection while the invariant runs.
  final bool pauseFaults;
}

/// A model-based test: declare [rules] and [invariants]; the engine picks
/// rule sequences, shrinks failing ones, and does swarm testing.
abstract class StateMachine {
  List<Rule> get rules;
  List<Invariant> get invariants => const [];

  /// Called once after the last step (pass or fail is decided before it).
  /// Override to release resources the machine holds.
  FutureOr<void> teardown() {}
}

/// A [StateMachine] built from closures, for machines that don't warrant a
/// class.
class SimpleStateMachine extends StateMachine {
  SimpleStateMachine(
      {required this.rules,
      this.invariants = const [],
      FutureOr<void> Function()? teardown})
      : _teardown = teardown;
  @override
  final List<Rule> rules;
  @override
  final List<Invariant> invariants;
  final FutureOr<void> Function()? _teardown;
  @override
  FutureOr<void> teardown() => _teardown?.call();
}

/// Options for [runStateMachine].
class StatefulOptions {
  const StatefulOptions({this.stepCount = 50, this.maxConcurrency = 1});

  /// Maximum rounds per test case (with concurrency 1, completed rules).
  final int stepCount;

  /// Upper bound on concurrent workers. Workers are async tasks on this
  /// isolate: with more than one, rules from different workers interleave
  /// at their `await` points, in an order the engine explores. Concurrent
  /// rules must not rely on running in isolation.
  final int maxConcurrency;
}

/// Drives [machine] on [tc]: the engine chooses rules each round, the
/// rules run, sampled invariants are checked at each join point, and every
/// invariant runs on the initial and final states.
Future<void> runStateMachine(TestCase tc, StateMachine machine,
    {StatefulOptions options = const StatefulOptions()}) async {
  if (!tc.isRoot) {
    throw ArgumentError(
        'runStateMachine needs the root TestCase passed to the property body');
  }
  if (options.stepCount < 1) {
    throw ArgumentError('stepCount must be at least 1');
  }
  if (options.maxConcurrency < 1) {
    throw ArgumentError('maxConcurrency must be at least 1');
  }
  final rules = machine.rules;
  final invariants = machine.invariants;
  if (rules.isEmpty) {
    throw ArgumentError('A state machine needs at least one rule');
  }

  final groupNames = <String>[];
  for (final r in rules) {
    for (final g in r.groups) {
      if (!groupNames.contains(g)) groupNames.add(g);
    }
  }
  final lib = tc._lib;
  final ctx = tc._ctx;

  final sm = using((arena) {
    final out = arena<Handle>();
    tc._check(
        lib.newStateMachine(
            ctx, tc._live, 1, options.maxConcurrency, options.stepCount, out),
        'hegel_new_state_machine');
    return out.value;
  });
  tc._family.cleanups.add(() => lib.stateMachineFree(ctx, sm));

  final concurrency = using((arena) {
    for (final r in rules) {
      final ids = r.groups.isEmpty
          ? [0]
          : [for (final g in r.groups.toSet()) groupNames.indexOf(g) + 1];
      final buf = arena<Int64>(ids.length);
      for (var i = 0; i < ids.length; i++) {
        buf[i] = ids[i];
      }
      tc._check(
        lib.stateMachineAddRule(ctx, tc._handle, sm,
            toHegelString(arena, r.name).ref, r.weight, buf, ids.length),
        'hegel_state_machine_add_rule',
      );
    }
    for (final inv in invariants) {
      tc._check(
        lib.stateMachineAddInvariant(ctx, tc._handle, sm,
            toHegelString(arena, inv.name).ref, inv.alwaysCheck),
        'hegel_state_machine_add_invariant',
      );
    }
    final out = arena<Int64>();
    tc._check(lib.stateMachineStart(ctx, tc._handle, sm, out),
        'hegel_state_machine_start');
    return out.value;
  });

  try {
    tc._log('Initial invariant check.');
    for (final inv in invariants) {
      await _checkInvariant(tc, inv);
    }
    var notedLevel = 0;
    for (var round = 1;; round++) {
      final (group, level) = using((arena) {
        final g = arena<Int64>();
        final l = arena<Int64>();
        tc._check(lib.stateMachineNextGroup(ctx, tc._handle, sm, g, l),
            'hegel_state_machine_next_group');
        return (g.value, l.value);
      });
      if (group == stateMachineDone) break;
      if (options.maxConcurrency > 1 && level != notedLevel) {
        tc._log('Concurrency level: $level');
        notedLevel = level;
      }
      final groupName = group == 0 ? '<default>' : groupNames[group - 1];
      if (options.maxConcurrency > 1 || groupNames.isNotEmpty) {
        tc._log('-- Round $round: group $groupName --');
      }

      final workers = <TestCase>[];
      try {
        for (var w = 0; w < concurrency; w++) {
          final clone = tc._clone();
          workers.add(clone);
          if (concurrency > 1) {
            clone._check(lib.testCaseSetWorker(ctx, clone._handle, w),
                'hegel_test_case_set_worker');
          }
        }
        final results = await Future.wait([
          for (var w = 0; w < workers.length; w++)
            _runWorker(workers[w], w, sm, rules),
        ]);
        final failures = [
          for (var w = 0; w < results.length; w++)
            if (results[w] != null) (w, results[w]!),
        ];
        if (failures.isNotEmpty) {
          int priority(Object e) =>
              e is StopTest ? 1 : (e is AssumeRejected ? 2 : 3);
          failures.sort((a, b) {
            final p = priority(b.$2.error).compareTo(priority(a.$2.error));
            return p != 0 ? p : a.$1.compareTo(b.$1);
          });
          for (final dropped in failures.skip(1)) {
            tc._log(
                'Dropped concurrent failure from worker ${dropped.$1}: ${_describe(dropped.$2.error)}');
          }
          Error.throwWithStackTrace(
              failures.first.$2.error, failures.first.$2.stackTrace);
        }
      } finally {
        for (final w in workers) {
          w._free();
        }
      }

      for (var i = 0; i < invariants.length; i++) {
        final check = using((arena) {
          final out = arena<Bool>();
          tc._check(
              lib.stateMachineShouldCheckInvariant(ctx, tc._handle, sm, i, out),
              'hegel_state_machine_should_check_invariant');
          return out.value;
        });
        if (check) await _checkInvariant(tc, invariants[i]);
      }
    }
    tc._log('Final invariant check.');
    for (final inv in invariants) {
      await _checkInvariant(tc, inv);
    }
  } catch (_) {
    // Teardown still runs, but a teardown failure must not replace the
    // failure the run is reporting.
    try {
      await machine.teardown();
    } catch (e) {
      tc._log('Teardown also failed: ${_describe(e)}');
    }
    rethrow;
  }
  await machine.teardown();
}

class _WorkerFailure {
  _WorkerFailure(this.error, this.stackTrace);
  final Object error;
  final StackTrace stackTrace;
}

Future<_WorkerFailure?> _runWorker(
    TestCase worker, int index, Handle sm, List<Rule> rules) async {
  final lib = worker._lib;
  final ctx = worker._ctx;
  try {
    while (true) {
      final idx = using((arena) {
        final out = arena<Int64>();
        worker._check(
            lib.stateMachineNextRule(ctx, worker._handle, sm, index, out),
            'hegel_state_machine_next_rule');
        return out.value;
      });
      if (idx == stateMachineDone) return null;
      final rule = rules[idx];
      worker._log('Rule: ${rule.name}');
      var rejected = false;
      try {
        final r = rule.body(worker);
        if (r is Future) await r;
      } on AssumeRejected {
        rejected = true;
      }
      if (worker._family.stopped) throw const StopTest();
      if (rejected) {
        worker._check(
            lib.stateMachineRuleRejected(ctx, worker._handle, sm, index),
            'hegel_state_machine_rule_rejected');
        worker._log('Rule stopped early due to violated assumption.');
      }
    }
  } catch (e, st) {
    return _WorkerFailure(e, st);
  }
}

Future<void> _checkInvariant(TestCase tc, Invariant inv) async {
  final lib = tc._lib;
  if (inv.pauseFaults) {
    tc._check(lib.pauseFaults(tc._ctx, tc._handle), 'hegel_pause_faults');
  }
  try {
    final r = inv.body(tc);
    if (r is Future) await r;
  } on AssumeRejected {
    // An invariant that cannot apply to this state passes vacuously.
  } catch (_) {
    // Unpause, but report the invariant's failure rather than the unpause's.
    if (inv.pauseFaults && !tc._family.stopped) {
      lib.unpauseFaults(tc._ctx, tc._handle);
    }
    rethrow;
  }
  if (inv.pauseFaults) {
    tc._check(lib.unpauseFaults(tc._ctx, tc._handle), 'hegel_unpause_faults');
  }
}

/// An engine-managed collection of values created during a stateful test
/// (Hypothesis's bundles): rules [add] values and later draw one with
/// [reusable] or [consumed]; the engine chooses (and shrinks) which.
///
/// A Pool belongs to the test case that created it; make a new one per
/// machine.
class Pool<T> {
  Pool._(this._lib, this._ctx, this._handle);

  /// An empty pool on [tc]'s test case.
  factory Pool(TestCase tc) {
    tc._ensureOpen();
    final handle = using((arena) {
      final out = arena<Handle>();
      tc._check(tc._lib.newPool(tc._ctx, tc._handle, out), 'hegel_new_pool');
      return out.value;
    });
    final pool = Pool<T>._(tc._lib, tc._ctx, handle);
    tc._family.cleanups.add(() => tc._lib.poolFree(tc._ctx, handle));
    return pool;
  }

  final Libhegel _lib;
  final Handle _ctx;
  final Handle _handle;
  final Map<int, T> _values = {};

  /// Adds [value], drawing its id from [tc] (the calling rule's TestCase).
  void add(TestCase tc, T value) {
    tc._ensureOpen();
    final id = using((arena) {
      final out = arena<Int64>();
      tc._check(_lib.poolAdd(_ctx, tc._live, _handle, out), 'hegel_pool_add');
      return out.value;
    });
    _values[id] = value;
  }

  int get length => _values.length;
  bool get isEmpty => _values.isEmpty;

  /// The values currently in the pool, in insertion order.
  List<T> get values => List.unmodifiable(_values.values);

  /// Draws a value, leaving it in the pool. Rejects the rule when empty.
  Generator<T> reusable() => _PoolGenerator<T>(this, false);

  /// Draws and removes a value. Rejects the rule when empty.
  Generator<T> consumed() => _PoolGenerator<T>(this, true);
}

class _PoolGenerator<T> extends Generator<T> {
  _PoolGenerator(this.pool, this.consume);
  final Pool<T> pool;
  final bool consume;
  @override
  String get labelName => consume ? 'dart.pool.consumed' : 'dart.pool.reusable';
  @override
  T doDraw(TestCase tc) {
    final id = using((arena) {
      final out = arena<Int64>();
      tc._check(
          pool._lib
              .poolGenerate(pool._ctx, tc._live, pool._handle, consume, out),
          'hegel_pool_generate');
      return out.value;
    });
    if (!pool._values.containsKey(id)) {
      throw HegelEngineError(
          0, 'pool: engine selected unknown variable id $id');
    }
    final value = pool._values[id] as T;
    if (consume) pool._values.remove(id);
    return value;
  }
}
