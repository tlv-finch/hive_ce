import 'dart:isolate';

import 'package:hive_ce/src/isolate/handler/isolated_hive_handler.dart';
import 'package:isolate_channel/isolate_channel.dart';

/// The entry point for the Hive isolate
void isolateEntryPoint(SendPort? send) {
  final connection = setupIsolate(send);
  final handler = IsolatedHiveHandler(connection);

  IsolateMethodChannel('hive', connection)
      .setMethodCallHandler(handler.handleHiveMethodCall);
  IsolateMethodChannel('box', connection)
      .setMethodCallHandler(handler.handleBoxMethodCall);
}
