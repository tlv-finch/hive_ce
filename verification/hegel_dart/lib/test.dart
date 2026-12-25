/// `hegelTest`: register a Hegel property as a package:test test. Works
/// under `dart test` and `flutter test`.
library;

import 'dart:async';

import 'package:meta/meta.dart';
import 'package:test/test.dart' as pkg_test;

import 'package:hegel/hegel.dart';

export 'package:hegel/hegel.dart';

/// Declares a test named [name] that runs [body] as a Hegel property.
///
/// The test fails with the [HegelFailure] (shrunk counterexample, reproduce
/// blob) when the property fails. [name] is also the example-database key.
@isTest
void hegelTest(
  String name,
  PropertyBody body, {
  HegelSettings settings = const HegelSettings(),
  Object? timeout,
  Object? skip,
  Object? tags,
}) {
  final caller = _callerLocation(StackTrace.current);
  pkg_test.test(
    name,
    () => Hegel.run(body,
        settings: settings,
        name: name,
        sourceFile: caller.$1,
        sourceLine: caller.$2),
    timeout: timeout is pkg_test.Timeout ? timeout : null,
    skip: skip,
    tags: tags,
  );
}

/// Declares a test that runs a fresh state machine per test case.
@isTest
void hegelStatefulTest(
  String name,
  FutureOr<StateMachine> Function(TestCase tc) machineFactory, {
  HegelSettings settings = const HegelSettings(),
  StatefulOptions options = const StatefulOptions(),
  Object? timeout,
  Object? skip,
  Object? tags,
}) {
  hegelTest(
    name,
    (tc) async =>
        runStateMachine(tc, await machineFactory(tc), options: options),
    settings: settings,
    timeout: timeout,
    skip: skip,
    tags: tags,
  );
}

(String?, int?) _callerLocation(StackTrace stack) {
  final lines = stack.toString().split('\n');
  final frame = RegExp(r'\((.+?):(\d+)(?::\d+)?\)\s*$');
  for (final line in lines) {
    final m = frame.firstMatch(line);
    if (m == null) continue;
    final uri = m.group(1)!;
    if (uri.startsWith('package:hegel/') || uri.contains('/hegel_dart/lib/')) {
      continue;
    }
    return (uri, int.tryParse(m.group(2)!));
  }
  return (null, null);
}
