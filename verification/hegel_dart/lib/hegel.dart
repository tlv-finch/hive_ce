/// Hegel property-based testing for Dart, driving the native libhegel
/// engine through dart:ffi.
///
/// ```dart
/// await Hegel.run((tc) {
///   final xs = tc.draw(lists(integers(min: -10, max: 10)));
///   if (xs.contains(-1)) throw StateError('found -1');
/// });
/// ```
library;

export 'package:hegel/src/bindings.dart'
    show supportedLibhegelVersion, resolveLibraryPath;
export 'package:hegel/src/core.dart'
    show
        Hegel,
        PropertyBody,
        TestCase,
        Generator,
        booleans,
        integers,
        floats,
        just,
        sampledFrom,
        oneOf,
        optional,
        lists,
        maps,
        tuples2,
        tuples3,
        tuples4,
        composite,
        text,
        binary,
        reprValue,
        Rule,
        Invariant,
        StateMachine,
        SimpleStateMachine,
        StatefulOptions,
        runStateMachine,
        Pool,
        failureOrigin;
export 'package:hegel/src/errors.dart';
export 'package:hegel/src/settings.dart'
    show
        HegelSettings,
        Verbosity,
        HealthCheck,
        Phase,
        Backend,
        NondeterminismStrictness;
