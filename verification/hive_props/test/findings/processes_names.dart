/// Flutter's IsolateNameServer, as a map.
library;

import 'dart:isolate';

import 'package:hive_ce/hive_ce.dart';

class Names extends IsolateNameServer {
  final _ports = <String, SendPort>{};
  @override
  dynamic lookupPortByName(String name) => _ports[name];
  @override
  bool registerPortWithName(dynamic port, String name) {
    if (_ports.containsKey(name)) return false;
    _ports[name] = port as SendPort;
    return true;
  }

  @override
  bool removePortNameMapping(String name) => _ports.remove(name) != null;
}
