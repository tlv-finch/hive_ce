import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'package:hegel/src/bindings.dart';

/// How much libhegel prints (`hegel_verbosity_t`). At [verbose] and above
/// every test case's draws and notes are printed, not just the failure's.
enum Verbosity {
  normal(0),
  quiet(1),
  verbose(2),
  debug(3);

  const Verbosity(this.value);
  final int value;
}

/// A health check (`hegel_health_check_t`), for [HegelSettings.suppressHealthCheck].
enum HealthCheck {
  filterTooMuch(1),
  tooSlow(2),
  testCasesTooLarge(4),
  largeInitialTestCase(8);

  const HealthCheck(this.bit);
  final int bit;
}

/// A run phase (`hegel_phase_t`), for [HegelSettings.phases].
enum Phase {
  explicit(1),
  reuse(2),
  generate(4),
  target(8),
  shrink(16);

  const Phase(this.bit);
  final int bit;
}

/// The engine's randomness source (`hegel_backend_t`).
enum Backend {
  /// A seeded PRNG: reproducible, shrinkable.
  standard(1),

  /// Fresh entropy per draw (Antithesis's fuzzer inside Antithesis,
  /// /dev/urandom elsewhere). For Antithesis workloads only.
  urandom(2);

  const Backend(this.value);
  final int value;
}

/// What a run does when it sees nondeterministic behaviour.
enum NondeterminismStrictness {
  quiet(0),
  warn(1),
  error(2);

  const NondeterminismStrictness(this.value);
  final int value;
}

/// Settings for one property run. Every field left null keeps what the
/// active libhegel profile (and the `HEGEL_*` environment variables) set.
class HegelSettings {
  const HegelSettings({
    this.profile,
    this.testCases,
    this.seed,
    this.derandomize,
    this.database,
    this.databaseKey,
    this.verbosity,
    this.suppressHealthCheck,
    this.phases,
    this.reportMultipleFailures,
    this.stopOnFirstFailure,
    this.showStatistics,
    this.unboundedChoices,
    this.printBlob,
    this.backend,
    this.nondeterminismStrictness,
    this.replay,
    this.output,
  });

  /// Base profile (`development`, `ci`, `workload`, `base`, or one from
  /// `hegel.toml`). Null resolves libhegel's default profile.
  final String? profile;

  /// Valid test cases to run before declaring the property held.
  final int? testCases;

  /// Fixes the RNG seed, making the run deterministic.
  final int? seed;

  /// Derive the seed from the database key (the test name) when no seed is set.
  final bool? derandomize;

  /// Example database directory. `''` disables the database (nothing
  /// stored or replayed); null keeps the profile's (`.hegel/examples` by
  /// default). See also [HegelSettings.noDatabase].
  final String? database;

  /// Scopes stored examples; [Hegel.run] defaults it to the test name.
  final String? databaseKey;

  final Verbosity? verbosity;
  final List<HealthCheck>? suppressHealthCheck;
  final List<Phase>? phases;
  final bool? reportMultipleFailures;
  final bool? stopOnFirstFailure;
  final bool? showStatistics;

  /// Lift the 2^20-choice cap per test case (long stateful runs).
  final bool? unboundedChoices;

  /// Whether the failure message includes the reproduce line (default true).
  final bool? printBlob;
  final Backend? backend;
  final NondeterminismStrictness? nondeterminismStrictness;

  /// A reproduce blob from a failure report: replay it instead of exploring.
  final String? replay;

  /// Receives libhegel's output lines (notices, and every test case at
  /// verbose verbosity). Defaults to `print`.
  final void Function(String line)? output;

  /// Convenience: [database] set to `''`.
  static const String noDatabase = '';

  HegelSettings copyWith({
    String? profile,
    int? testCases,
    int? seed,
    bool? derandomize,
    String? database,
    String? databaseKey,
    Verbosity? verbosity,
    List<HealthCheck>? suppressHealthCheck,
    List<Phase>? phases,
    bool? reportMultipleFailures,
    bool? stopOnFirstFailure,
    bool? showStatistics,
    bool? unboundedChoices,
    bool? printBlob,
    Backend? backend,
    NondeterminismStrictness? nondeterminismStrictness,
    String? replay,
    void Function(String line)? output,
  }) =>
      HegelSettings(
        profile: profile ?? this.profile,
        testCases: testCases ?? this.testCases,
        seed: seed ?? this.seed,
        derandomize: derandomize ?? this.derandomize,
        database: database ?? this.database,
        databaseKey: databaseKey ?? this.databaseKey,
        verbosity: verbosity ?? this.verbosity,
        suppressHealthCheck: suppressHealthCheck ?? this.suppressHealthCheck,
        phases: phases ?? this.phases,
        reportMultipleFailures:
            reportMultipleFailures ?? this.reportMultipleFailures,
        stopOnFirstFailure: stopOnFirstFailure ?? this.stopOnFirstFailure,
        showStatistics: showStatistics ?? this.showStatistics,
        unboundedChoices: unboundedChoices ?? this.unboundedChoices,
        printBlob: printBlob ?? this.printBlob,
        backend: backend ?? this.backend,
        nondeterminismStrictness:
            nondeterminismStrictness ?? this.nondeterminismStrictness,
        replay: replay ?? this.replay,
        output: output ?? this.output,
      );

  /// Builds a native settings handle. The caller frees it.
  Handle build(Libhegel lib, Handle ctx) {
    final s = lib.settingsNew(ctx, profile);
    try {
      void c(int code, String op) => lib.check(ctx, code, op);
      if (testCases != null) {
        c(lib.setTestCases(ctx, s, testCases!), 'set_test_cases');
      }
      if (seed != null) c(lib.setSeed(ctx, s, seed!, true), 'set_seed');
      if (derandomize != null) {
        c(lib.setDerandomize(ctx, s, derandomize!), 'set_derandomize');
      }
      if (verbosity != null) {
        c(lib.setVerbosity(ctx, s, verbosity!.value), 'set_verbosity');
      }
      if (suppressHealthCheck != null) {
        c(
            lib.setSuppressHealthCheck(
                ctx, s, suppressHealthCheck!.fold(0, (m, h) => m | h.bit)),
            'set_suppress_health_check');
      }
      if (phases != null) {
        c(lib.setPhases(ctx, s, phases!.fold(0, (m, p) => m | p.bit)),
            'set_phases');
      }
      if (reportMultipleFailures != null) {
        c(lib.setReportMultipleFailures(ctx, s, reportMultipleFailures!),
            'set_report_multiple_failures');
      }
      if (stopOnFirstFailure != null) {
        c(lib.setStopOnFirstFailure(ctx, s, stopOnFirstFailure!),
            'set_stop_on_first_failure');
      }
      if (showStatistics != null) {
        c(lib.setShowStatistics(ctx, s, showStatistics!),
            'set_show_statistics');
      }
      if (unboundedChoices != null) {
        c(lib.setUnboundedChoices(ctx, s, unboundedChoices!),
            'set_unbounded_choices');
      }
      if (printBlob != null) {
        c(lib.setPrintBlob(ctx, s, printBlob!), 'set_print_blob');
      }
      if (backend != null) {
        c(lib.setBackend(ctx, s, backend!.value), 'set_backend');
      }
      if (nondeterminismStrictness != null) {
        c(
            lib.setNondeterminismStrictness(
                ctx, s, nondeterminismStrictness!.value),
            'set_nondeterminism_strictness');
      }
      using((arena) {
        if (database != null) {
          c(lib.setDatabase(ctx, s, toHegelString(arena, database!)),
              'set_database');
        }
        if (databaseKey != null) {
          c(lib.setDatabaseKey(ctx, s, toHegelString(arena, databaseKey!)),
              'set_database_key');
        }
      });
      return s;
    } catch (_) {
      lib.settingsFree(ctx, s);
      rethrow;
    }
  }
}

/// Reads back whether the settings want the reproduce line printed, and the
/// fixed seed if any.
({bool printBlob, int? seed}) readBackSettings(
    Libhegel lib, Handle ctx, Handle s) {
  return using((arena) {
    final pb = arena<Bool>();
    lib.check(ctx, lib.getPrintBlob(ctx, s, pb), 'get_print_blob');
    final seed = arena<Uint64>();
    final has = arena<Bool>();
    lib.check(ctx, lib.getSeed(ctx, s, seed, has), 'get_seed');
    return (printBlob: pb.value, seed: has.value ? seed.value : null);
  });
}
