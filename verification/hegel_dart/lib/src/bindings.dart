// dart:ffi bindings to the subset of libhegel's C ABI (hegel.h, libhegel
// 0.53.x) this frontend uses.
//
// The ABI convention: every fallible call takes a context first, returns a
// `hegel_result_t` (0 is OK, failures negative) and writes anything it
// produces through trailing out-parameters. [Libhegel.check] maps a result
// code to a Dart exception, reading the diagnostic off the context.
//
// Handles are opaque, so they are bound as `Pointer<Void>`.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'package:hegel/src/errors.dart';

/// The libhegel `major.minor` this binding is written against.
const String supportedLibhegelVersion = '0.53';

/// `hegel_string_t`: a length-delimited UTF-8 view.
final class HegelString extends Struct {
  external Pointer<Uint8> data;
  @Size()
  external int len;
}

/// `hegel_generate_bytes_result_t`.
final class HegelBytes extends Struct {
  external Pointer<Uint8> data;
  @Size()
  external int len;
}

typedef Handle = Pointer<Void>;
typedef OutputCallbackNative = Void Function(
    Pointer<Void>, Pointer<Uint8>, Size);

// Result codes (hegel_result_t).
const int hegelOk = 0;
const int hegelEStopTest = -1;
const int hegelEAssume = -2;
const int hegelEAlreadyComplete = -6;

// hegel_status_t
const int statusValid = 0;
const int statusInvalid = 1;
const int statusOverrun = 2;
const int statusInteresting = 3;

// hegel_run_status_t
const int runStatusPassed = 0;
const int runStatusFailed = 1;
const int runStatusError = 2;

/// `HEGEL_STATE_MACHINE_DONE` (`INT64_MIN`).
const int stateMachineDone = -9223372036854775808;

/// `UINT64_MAX` as a Dart int bit pattern: no upper bound.
const int uint64Max = -1;

/// `HEGEL_MAX_SIZE_DEFAULT` (`UINT64_MAX - 1`).
const int maxSizeDefault = -2;

String _platformLibraryName() {
  final String os;
  final String ext;
  if (Platform.isMacOS) {
    os = 'darwin';
    ext = 'dylib';
  } else if (Platform.isLinux) {
    os = 'linux';
    ext = 'so';
  } else if (Platform.isWindows) {
    os = 'windows';
    ext = 'dll';
  } else {
    throw UnsupportedError('Hegel: unsupported OS ${Platform.operatingSystem}');
  }
  final abi = Abi.current().toString();
  final arch = abi.endsWith('arm64') ? 'arm64' : 'amd64';
  return 'libhegel-$os-$arch.$ext';
}

/// Resolves the libhegel shared library: `HEGEL_LIBRARY_PATH` when set, else
/// `native/<platform library>` next to this package's `lib/`.
String resolveLibraryPath() {
  final env = Platform.environment['HEGEL_LIBRARY_PATH'];
  if (env != null && env.isNotEmpty) return env;
  final name = _platformLibraryName();
  try {
    final libUri =
        Isolate.resolvePackageUriSync(Uri.parse('package:hegel/hegel.dart'));
    if (libUri != null && libUri.scheme == 'file') {
      final packageRoot = File.fromUri(libUri).parent.parent;
      final candidate = File('${packageRoot.path}/native/$name');
      if (candidate.existsSync()) return candidate.path;
    }
  } on Object {
    // Fall through to the error below.
  }
  throw StateError('Hegel: $name not found. Run tool/fetch_libhegel.sh in the '
      'hegel_dart package, or set HEGEL_LIBRARY_PATH.');
}

/// The loaded libhegel and its function table. One per isolate.
class Libhegel {
  Libhegel._(this.path, DynamicLibrary lib)
      : _contextNew = lib.lookupFunction<Handle Function(), Handle Function()>(
            'hegel_context_new'),
        _contextFree =
            lib.lookupFunction<Int32 Function(Handle), int Function(Handle)>(
                'hegel_context_free'),
        _contextLastError = lib.lookupFunction<HegelString Function(Handle),
            HegelString Function(Handle)>('hegel_context_last_error'),
        _version = lib.lookupFunction<
            Int32 Function(Handle, Pointer<HegelString>),
            int Function(Handle, Pointer<HegelString>)>('hegel_version'),
        _settingsNew = lib.lookupFunction<
            Int32 Function(Handle, Pointer<Handle>),
            int Function(Handle, Pointer<Handle>)>('hegel_settings_new'),
        _settingsNewForProfile = lib.lookupFunction<
            Int32 Function(Handle, HegelString, Pointer<Handle>),
            int Function(Handle, HegelString,
                Pointer<Handle>)>('hegel_settings_new_for_profile'),
        _settingsFree = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_settings_free'),
        setTestCases = lib.lookupFunction<
            Int32 Function(Handle, Handle, Uint64),
            int Function(Handle, Handle, int)>('hegel_settings_set_test_cases'),
        setVerbosity = lib.lookupFunction<
            Int32 Function(Handle, Handle, Uint32),
            int Function(Handle, Handle, int)>('hegel_settings_set_verbosity'),
        setSeed = lib.lookupFunction<
            Int32 Function(Handle, Handle, Uint64, Bool),
            int Function(Handle, Handle, int, bool)>('hegel_settings_set_seed'),
        setDerandomize = lib.lookupFunction<
            Int32 Function(Handle, Handle, Bool),
            int Function(
                Handle, Handle, bool)>('hegel_settings_set_derandomize'),
        setReportMultipleFailures = lib.lookupFunction<
            Int32 Function(Handle, Handle, Bool),
            int Function(Handle, Handle,
                bool)>('hegel_settings_set_report_multiple_failures'),
        setStopOnFirstFailure = lib.lookupFunction<
            Int32 Function(Handle, Handle, Bool),
            int Function(Handle, Handle,
                bool)>('hegel_settings_set_stop_on_first_failure'),
        setShowStatistics = lib.lookupFunction<
            Int32 Function(Handle, Handle, Bool),
            int Function(
                Handle, Handle, bool)>('hegel_settings_set_show_statistics'),
        setUnboundedChoices = lib.lookupFunction<
            Int32 Function(Handle, Handle, Bool),
            int Function(
                Handle, Handle, bool)>('hegel_settings_set_unbounded_choices'),
        setPrintBlob = lib.lookupFunction<
            Int32 Function(Handle, Handle, Bool),
            int Function(
                Handle, Handle, bool)>('hegel_settings_set_print_blob'),
        setBackend = lib.lookupFunction<Int32 Function(Handle, Handle, Uint32),
            int Function(Handle, Handle, int)>('hegel_settings_set_backend'),
        setNondeterminismStrictness = lib.lookupFunction<
            Int32 Function(Handle, Handle, Uint32),
            int Function(Handle, Handle,
                int)>('hegel_settings_set_nondeterminism_strictness'),
        setPhases = lib.lookupFunction<Int32 Function(Handle, Handle, Uint32),
            int Function(Handle, Handle, int)>('hegel_settings_set_phases'),
        setSuppressHealthCheck = lib.lookupFunction<
            Int32 Function(Handle, Handle, Uint32),
            int Function(Handle, Handle,
                int)>('hegel_settings_set_suppress_health_check'),
        setDatabase = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<HegelString>),
            int Function(Handle, Handle,
                Pointer<HegelString>)>('hegel_settings_set_database'),
        setDatabaseKey = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<HegelString>),
            int Function(Handle, Handle,
                Pointer<HegelString>)>('hegel_settings_set_database_key'),
        setTestLocation = lib.lookupFunction<
            Int32 Function(
                Handle, Handle, HegelString, Uint32, HegelString, HegelString),
            int Function(Handle, Handle, HegelString, int, HegelString,
                HegelString)>('hegel_settings_set_test_location'),
        getPrintBlob = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Bool>),
            int Function(Handle, Handle,
                Pointer<Bool>)>('hegel_settings_get_print_blob'),
        getSeed = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Uint64>, Pointer<Bool>),
            int Function(Handle, Handle, Pointer<Uint64>,
                Pointer<Bool>)>('hegel_settings_get_seed'),
        runStart = lib.lookupFunction<
            Int32 Function(
                Handle,
                Handle,
                Pointer<NativeFunction<OutputCallbackNative>>,
                Pointer<Void>,
                Pointer<Handle>),
            int Function(
                Handle,
                Handle,
                Pointer<NativeFunction<OutputCallbackNative>>,
                Pointer<Void>,
                Pointer<Handle>)>('hegel_run_start'),
        runStartBlob = lib.lookupFunction<
            Int32 Function(
                Handle,
                Handle,
                HegelString,
                Pointer<NativeFunction<OutputCallbackNative>>,
                Pointer<Void>,
                Pointer<Handle>),
            int Function(
                Handle,
                Handle,
                HegelString,
                Pointer<NativeFunction<OutputCallbackNative>>,
                Pointer<Void>,
                Pointer<Handle>)>('hegel_run_start_blob'),
        nextTestCase = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Handle>),
            int Function(
                Handle, Handle, Pointer<Handle>)>('hegel_next_test_case'),
        runResult = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Handle>),
            int Function(Handle, Handle, Pointer<Handle>)>('hegel_run_result'),
        runResultFree = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_run_result_free'),
        runFree = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_run_free'),
        testCaseFree = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_test_case_free'),
        wantsOutput = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Bool>),
            int Function(
                Handle, Handle, Pointer<Bool>)>('hegel_test_case_wants_output'),
        wantsDetail = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Bool>),
            int Function(
                Handle, Handle, Pointer<Bool>)>('hegel_test_case_wants_detail'),
        testCaseClone = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Handle>),
            int Function(
                Handle, Handle, Pointer<Handle>)>('hegel_test_case_clone'),
        testCaseSetWorker = lib.lookupFunction<
            Int32 Function(Handle, Handle, Int64),
            int Function(Handle, Handle, int)>('hegel_test_case_set_worker'),
        startSpan = lib.lookupFunction<Int32 Function(Handle, Handle, Uint64),
            int Function(Handle, Handle, int)>('hegel_start_span'),
        stopSpan = lib.lookupFunction<Int32 Function(Handle, Handle, Bool),
            int Function(Handle, Handle, bool)>('hegel_stop_span'),
        _labelFromName = lib.lookupFunction<
            Int32 Function(Handle, HegelString, Pointer<Uint64>),
            int Function(
                Handle, HegelString, Pointer<Uint64>)>('hegel_label_from_name'),
        _labelCombine = lib.lookupFunction<
            Int32 Function(Handle, Pointer<Uint64>, Size, Pointer<Uint64>),
            int Function(Handle, Pointer<Uint64>, int,
                Pointer<Uint64>)>('hegel_label_combine'),
        newCollection = lib.lookupFunction<
            Int32 Function(Handle, Handle, Uint64, Uint64, Pointer<Handle>),
            int Function(Handle, Handle, int, int,
                Pointer<Handle>)>('hegel_new_collection'),
        collectionMore = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, Pointer<Bool>),
            int Function(Handle, Handle, Handle,
                Pointer<Bool>)>('hegel_collection_more'),
        collectionReject = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, Pointer<HegelString>),
            int Function(Handle, Handle, Handle,
                Pointer<HegelString>)>('hegel_collection_reject'),
        collectionFree = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_collection_free'),
        newPool = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Handle>),
            int Function(Handle, Handle, Pointer<Handle>)>('hegel_new_pool'),
        poolAdd = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, Pointer<Int64>),
            int Function(
                Handle, Handle, Handle, Pointer<Int64>)>('hegel_pool_add'),
        poolGenerate = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, Bool, Pointer<Int64>),
            int Function(Handle, Handle, Handle, bool,
                Pointer<Int64>)>('hegel_pool_generate'),
        poolFree = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_pool_free'),
        newStateMachine = lib.lookupFunction<
            Int32 Function(
                Handle, Handle, Int64, Int64, Int64, Pointer<Handle>),
            int Function(Handle, Handle, int, int, int,
                Pointer<Handle>)>('hegel_new_state_machine'),
        stateMachineAddRule = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, HegelString, Double,
                Pointer<Int64>, Size),
            int Function(Handle, Handle, Handle, HegelString, double,
                Pointer<Int64>, int)>('hegel_state_machine_add_rule'),
        stateMachineAddInvariant = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, HegelString, Bool),
            int Function(Handle, Handle, Handle, HegelString,
                bool)>('hegel_state_machine_add_invariant'),
        stateMachineStart = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, Pointer<Int64>),
            int Function(Handle, Handle, Handle,
                Pointer<Int64>)>('hegel_state_machine_start'),
        stateMachineNextGroup = lib.lookupFunction<
            Int32 Function(
                Handle, Handle, Handle, Pointer<Int64>, Pointer<Int64>),
            int Function(Handle, Handle, Handle, Pointer<Int64>,
                Pointer<Int64>)>('hegel_state_machine_next_group'),
        stateMachineNextRule = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, Int64, Pointer<Int64>),
            int Function(Handle, Handle, Handle, int,
                Pointer<Int64>)>('hegel_state_machine_next_rule'),
        stateMachineRuleRejected = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, Int64),
            int Function(Handle, Handle, Handle,
                int)>('hegel_state_machine_rule_rejected'),
        stateMachineShouldCheckInvariant = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, Int64, Pointer<Bool>),
            int Function(Handle, Handle, Handle, int,
                Pointer<Bool>)>('hegel_state_machine_should_check_invariant'),
        pauseFaults = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_pause_faults'),
        unpauseFaults = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_unpause_faults'),
        stateMachineFree = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_state_machine_free'),
        generateBoolean = lib.lookupFunction<
            Int32 Function(Handle, Handle, Double, Bool, Bool, Pointer<Bool>),
            int Function(Handle, Handle, double, bool, bool,
                Pointer<Bool>)>('hegel_generate_boolean'),
        generateInteger = lib.lookupFunction<
            Int32 Function(Handle, Handle, Int64, Int64, Pointer<Int64>),
            int Function(Handle, Handle, int, int,
                Pointer<Int64>)>('hegel_generate_integer'),
        generateFloat = lib.lookupFunction<
            Int32 Function(Handle, Handle, Uint32, Double, Double, Bool, Bool,
                Bool, Bool, Double, Pointer<Double>),
            int Function(Handle, Handle, int, double, double, bool, bool, bool,
                bool, double, Pointer<Double>)>('hegel_generate_float'),
        generateBytes = lib.lookupFunction<
            Int32 Function(Handle, Handle, Uint64, Uint64, Pointer<HegelBytes>),
            int Function(Handle, Handle, int, int,
                Pointer<HegelBytes>)>('hegel_generate_bytes'),
        generateBytesResultFree = lib.lookupFunction<
            Int32 Function(Handle, Pointer<HegelBytes>),
            int Function(Handle,
                Pointer<HegelBytes>)>('hegel_generate_bytes_result_free'),
        stringGeneratorText = lib.lookupFunction<
            Int32 Function(
                Handle,
                Uint64,
                Uint64,
                Pointer<HegelString>,
                Uint32,
                Uint32,
                Pointer<HegelString>,
                Size,
                Pointer<HegelString>,
                Size,
                HegelString,
                HegelString,
                Pointer<Handle>),
            int Function(
                Handle,
                int,
                int,
                Pointer<HegelString>,
                int,
                int,
                Pointer<HegelString>,
                int,
                Pointer<HegelString>,
                int,
                HegelString,
                HegelString,
                Pointer<Handle>)>('hegel_string_generator_text'),
        stringGeneratorFree = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_string_generator_free'),
        generateString = lib.lookupFunction<
            Int32 Function(Handle, Handle, Handle, Pointer<HegelString>),
            int Function(Handle, Handle, Handle,
                Pointer<HegelString>)>('hegel_generate_string'),
        ownedStringFree = lib.lookupFunction<
            Int32 Function(Handle, Pointer<HegelString>),
            int Function(
                Handle, Pointer<HegelString>)>('hegel_owned_string_free'),
        target = lib.lookupFunction<
            Int32 Function(Handle, Handle, Double, HegelString),
            int Function(Handle, Handle, double, HegelString)>('hegel_target'),
        event = lib.lookupFunction<Int32 Function(Handle, Handle, HegelString),
            int Function(Handle, Handle, HegelString)>('hegel_event'),
        eventValue = lib.lookupFunction<
            Int32 Function(Handle, Handle, Double, HegelString),
            int Function(
                Handle, Handle, double, HegelString)>('hegel_event_value'),
        note = lib.lookupFunction<Int32 Function(Handle, Handle, HegelString),
            int Function(Handle, Handle, HegelString)>('hegel_note'),
        markComplete = lib.lookupFunction<
            Int32 Function(Handle, Handle, Uint32, Pointer<HegelString>,
                Pointer<HegelString>, Pointer<HegelString>),
            int Function(
                Handle,
                Handle,
                int,
                Pointer<HegelString>,
                Pointer<HegelString>,
                Pointer<HegelString>)>('hegel_mark_complete'),
        runResultStatus = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Int32>),
            int Function(
                Handle, Handle, Pointer<Int32>)>('hegel_run_result_status'),
        runResultError = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Pointer<HegelString>>),
            int Function(Handle, Handle,
                Pointer<Pointer<HegelString>>)>('hegel_run_result_error'),
        runResultErrorKind = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Int32>, Pointer<Uint32>),
            int Function(Handle, Handle, Pointer<Int32>,
                Pointer<Uint32>)>('hegel_run_result_error_kind'),
        runResultFailureCount = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Size>),
            int Function(Handle, Handle,
                Pointer<Size>)>('hegel_run_result_failure_count'),
        runResultFailure = lib.lookupFunction<
            Int32 Function(Handle, Handle, Size, Pointer<Handle>),
            int Function(Handle, Handle, int,
                Pointer<Handle>)>('hegel_run_result_failure'),
        failureFree = lib.lookupFunction<Int32 Function(Handle, Handle),
            int Function(Handle, Handle)>('hegel_failure_free'),
        failureOrigin = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<HegelString>),
            int Function(
                Handle, Handle, Pointer<HegelString>)>('hegel_failure_origin'),
        failureReproductionBlob = lib.lookupFunction<
                Int32 Function(Handle, Handle, Pointer<Pointer<HegelString>>),
                int Function(Handle, Handle, Pointer<Pointer<HegelString>>)>(
            'hegel_failure_reproduction_blob'),
        failureCaveat = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Pointer<HegelString>>),
            int Function(Handle, Handle,
                Pointer<Pointer<HegelString>>)>('hegel_failure_caveat'),
        failureOutput = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Pointer<HegelString>>),
            int Function(Handle, Handle,
                Pointer<Pointer<HegelString>>)>('hegel_failure_output'),
        failureDiagnostic = lib.lookupFunction<
            Int32 Function(Handle, Handle, Pointer<Pointer<HegelString>>),
            int Function(Handle, Handle,
                Pointer<Pointer<HegelString>>)>('hegel_failure_diagnostic');

  static Libhegel? _instance;

  /// The process-wide library, loaded and version-checked on first use.
  static Libhegel get instance => _instance ??= _load();

  static Libhegel _load() {
    final path = resolveLibraryPath();
    if (!File(path).existsSync()) {
      throw HegelEngineError(
        0,
        'libhegel not found at $path. Run tool/fetch_libhegel.sh in the hegel_dart package, '
        'or set HEGEL_LIBRARY_PATH to the shared library.',
      );
    }
    final lib = Libhegel._(path, DynamicLibrary.open(path));
    final version = lib.version();
    if (!version.startsWith('$supportedLibhegelVersion.')) {
      throw HegelEngineError(
        -5,
        'libhegel at $path is version $version; this frontend binds the '
        '$supportedLibhegelVersion.x C ABI.',
      );
    }
    return lib;
  }

  /// Path the library was loaded from.
  final String path;

  final Handle Function() _contextNew;
  final int Function(Handle) _contextFree;
  final HegelString Function(Handle) _contextLastError;
  final int Function(Handle, Pointer<HegelString>) _version;
  final int Function(Handle, Pointer<Handle>) _settingsNew;
  final int Function(Handle, HegelString, Pointer<Handle>)
      _settingsNewForProfile;
  final int Function(Handle, Handle) _settingsFree;
  final int Function(Handle, Handle, int) setTestCases;
  final int Function(Handle, Handle, int) setVerbosity;
  final int Function(Handle, Handle, int, bool) setSeed;
  final int Function(Handle, Handle, bool) setDerandomize;
  final int Function(Handle, Handle, bool) setReportMultipleFailures;
  final int Function(Handle, Handle, bool) setStopOnFirstFailure;
  final int Function(Handle, Handle, bool) setShowStatistics;
  final int Function(Handle, Handle, bool) setUnboundedChoices;
  final int Function(Handle, Handle, bool) setPrintBlob;
  final int Function(Handle, Handle, int) setBackend;
  final int Function(Handle, Handle, int) setNondeterminismStrictness;
  final int Function(Handle, Handle, int) setPhases;
  final int Function(Handle, Handle, int) setSuppressHealthCheck;
  final int Function(Handle, Handle, Pointer<HegelString>) setDatabase;
  final int Function(Handle, Handle, Pointer<HegelString>) setDatabaseKey;
  final int Function(Handle, Handle, HegelString, int, HegelString, HegelString)
      setTestLocation;
  final int Function(Handle, Handle, Pointer<Bool>) getPrintBlob;
  final int Function(Handle, Handle, Pointer<Uint64>, Pointer<Bool>) getSeed;
  final int Function(
      Handle,
      Handle,
      Pointer<NativeFunction<OutputCallbackNative>>,
      Pointer<Void>,
      Pointer<Handle>) runStart;
  final int Function(
      Handle,
      Handle,
      HegelString,
      Pointer<NativeFunction<OutputCallbackNative>>,
      Pointer<Void>,
      Pointer<Handle>) runStartBlob;
  final int Function(Handle, Handle, Pointer<Handle>) nextTestCase;
  final int Function(Handle, Handle, Pointer<Handle>) runResult;
  final int Function(Handle, Handle) runResultFree;
  final int Function(Handle, Handle) runFree;
  final int Function(Handle, Handle) testCaseFree;
  final int Function(Handle, Handle, Pointer<Bool>) wantsOutput;
  final int Function(Handle, Handle, Pointer<Bool>) wantsDetail;
  final int Function(Handle, Handle, Pointer<Handle>) testCaseClone;
  final int Function(Handle, Handle, int) testCaseSetWorker;
  final int Function(Handle, Handle, int) startSpan;
  final int Function(Handle, Handle, bool) stopSpan;
  final int Function(Handle, HegelString, Pointer<Uint64>) _labelFromName;
  final int Function(Handle, Pointer<Uint64>, int, Pointer<Uint64>)
      _labelCombine;
  final int Function(Handle, Handle, int, int, Pointer<Handle>) newCollection;
  final int Function(Handle, Handle, Handle, Pointer<Bool>) collectionMore;
  final int Function(Handle, Handle, Handle, Pointer<HegelString>)
      collectionReject;
  final int Function(Handle, Handle) collectionFree;
  final int Function(Handle, Handle, Pointer<Handle>) newPool;
  final int Function(Handle, Handle, Handle, Pointer<Int64>) poolAdd;
  final int Function(Handle, Handle, Handle, bool, Pointer<Int64>) poolGenerate;
  final int Function(Handle, Handle) poolFree;
  final int Function(Handle, Handle, int, int, int, Pointer<Handle>)
      newStateMachine;
  final int Function(
          Handle, Handle, Handle, HegelString, double, Pointer<Int64>, int)
      stateMachineAddRule;
  final int Function(Handle, Handle, Handle, HegelString, bool)
      stateMachineAddInvariant;
  final int Function(Handle, Handle, Handle, Pointer<Int64>) stateMachineStart;
  final int Function(Handle, Handle, Handle, Pointer<Int64>, Pointer<Int64>)
      stateMachineNextGroup;
  final int Function(Handle, Handle, Handle, int, Pointer<Int64>)
      stateMachineNextRule;
  final int Function(Handle, Handle, Handle, int) stateMachineRuleRejected;
  final int Function(Handle, Handle, Handle, int, Pointer<Bool>)
      stateMachineShouldCheckInvariant;
  final int Function(Handle, Handle) pauseFaults;
  final int Function(Handle, Handle) unpauseFaults;
  final int Function(Handle, Handle) stateMachineFree;
  final int Function(Handle, Handle, double, bool, bool, Pointer<Bool>)
      generateBoolean;
  final int Function(Handle, Handle, int, int, Pointer<Int64>) generateInteger;
  final int Function(Handle, Handle, int, double, double, bool, bool, bool,
      bool, double, Pointer<Double>) generateFloat;
  final int Function(Handle, Handle, int, int, Pointer<HegelBytes>)
      generateBytes;
  final int Function(Handle, Pointer<HegelBytes>) generateBytesResultFree;
  final int Function(
      Handle,
      int,
      int,
      Pointer<HegelString>,
      int,
      int,
      Pointer<HegelString>,
      int,
      Pointer<HegelString>,
      int,
      HegelString,
      HegelString,
      Pointer<Handle>) stringGeneratorText;
  final int Function(Handle, Handle) stringGeneratorFree;
  final int Function(Handle, Handle, Handle, Pointer<HegelString>)
      generateString;
  final int Function(Handle, Pointer<HegelString>) ownedStringFree;
  final int Function(Handle, Handle, double, HegelString) target;
  final int Function(Handle, Handle, HegelString) event;
  final int Function(Handle, Handle, double, HegelString) eventValue;
  final int Function(Handle, Handle, HegelString) note;
  final int Function(Handle, Handle, int, Pointer<HegelString>,
      Pointer<HegelString>, Pointer<HegelString>) markComplete;
  final int Function(Handle, Handle, Pointer<Int32>) runResultStatus;
  final int Function(Handle, Handle, Pointer<Pointer<HegelString>>)
      runResultError;
  final int Function(Handle, Handle, Pointer<Int32>, Pointer<Uint32>)
      runResultErrorKind;
  final int Function(Handle, Handle, Pointer<Size>) runResultFailureCount;
  final int Function(Handle, Handle, int, Pointer<Handle>) runResultFailure;
  final int Function(Handle, Handle) failureFree;
  final int Function(Handle, Handle, Pointer<HegelString>) failureOrigin;
  final int Function(Handle, Handle, Pointer<Pointer<HegelString>>)
      failureReproductionBlob;
  final int Function(Handle, Handle, Pointer<Pointer<HegelString>>)
      failureCaveat;
  final int Function(Handle, Handle, Pointer<Pointer<HegelString>>)
      failureOutput;
  final int Function(Handle, Handle, Pointer<Pointer<HegelString>>)
      failureDiagnostic;

  Handle contextNew() => _contextNew();
  void contextFree(Handle ctx) => _contextFree(ctx);

  String lastError(Handle ctx) => readString(_contextLastError(ctx));

  /// Throws the exception for a non-OK [code]: [StopTest] and [AssumeRejected]
  /// for the protocol codes, [HegelEngineError] for everything else.
  void check(Handle ctx, int code, String op) {
    if (code == hegelOk) return;
    if (code == hegelEStopTest) throw const StopTest();
    if (code == hegelEAssume) throw const AssumeRejected();
    throw HegelEngineError(code, '$op: ${lastError(ctx)}');
  }

  String version() {
    final out = calloc<HegelString>();
    try {
      check(nullptr, _version(nullptr, out), 'hegel_version');
      return readString(out.ref);
    } finally {
      calloc.free(out);
    }
  }

  Handle settingsNew(Handle ctx, String? profile) {
    return using((arena) {
      final out = arena<Handle>();
      if (profile == null) {
        check(ctx, _settingsNew(ctx, out), 'hegel_settings_new');
      } else {
        check(
            ctx,
            _settingsNewForProfile(ctx, toHegelString(arena, profile).ref, out),
            'hegel_settings_new_for_profile');
      }
      return out.value;
    });
  }

  void settingsFree(Handle ctx, Handle s) => _settingsFree(ctx, s);

  final Map<String, int> _labelCache = {};

  /// `hegel_label_from_name`, cached per name.
  int labelFromName(String name) => _labelCache.putIfAbsent(name, () {
        return using((arena) {
          final out = arena<Uint64>();
          check(
              nullptr,
              _labelFromName(nullptr, toHegelString(arena, name).ref, out),
              'hegel_label_from_name');
          return out.value;
        });
      });

  /// `hegel_label_combine`.
  int labelCombine(List<int> labels) {
    return using((arena) {
      final buf = arena<Uint64>(labels.isEmpty ? 1 : labels.length);
      for (var i = 0; i < labels.length; i++) {
        buf[i] = labels[i];
      }
      final out = arena<Uint64>();
      check(nullptr, _labelCombine(nullptr, buf, labels.length, out),
          'hegel_label_combine');
      return out.value;
    });
  }
}

/// Copies [s] as UTF-8 into [alloc] and returns a `hegel_string_t` over it.
Pointer<HegelString> toHegelString(Allocator alloc, String s) {
  final bytes = utf8.encode(s);
  final str = alloc<HegelString>();
  final data = alloc<Uint8>(bytes.isEmpty ? 1 : bytes.length);
  data
      .asTypedList(bytes.isEmpty ? 1 : bytes.length)
      .setRange(0, bytes.length, bytes);
  str.ref
    ..data = data
    ..len = bytes.length;
  return str;
}

/// Decodes a `hegel_string_t` (borrowed; copied out).
String readString(HegelString s) {
  if (s.len == 0 || s.data == nullptr) return '';
  return utf8.decode(s.data.asTypedList(s.len), allowMalformed: true);
}

/// Decodes an optional borrowed `const hegel_string_t *` (NULL → null).
String? readOptionalString(Pointer<HegelString> p) =>
    p == nullptr ? null : readString(p.ref);
