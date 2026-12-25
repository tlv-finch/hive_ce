/// The Hegel runtime: test cases, generators, the run loop and stateful
/// testing. One library (with parts) so they can share private state.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'package:hegel/src/bindings.dart';
import 'package:hegel/src/errors.dart';
import 'package:hegel/src/settings.dart';

part 'test_case.dart';
part 'generators.dart';
part 'runner.dart';
part 'stateful.dart';
part 'repr.dart';
