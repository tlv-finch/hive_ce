// W2/F1: writeFrames waits for each request's success, not for the transaction to
// complete. A transaction that fails at commit (quota exceeded, I/O error) aborts
// after put() reported success: memory shows the value, storage never gets it.
// The abort is provoked here from the success event; swarm/web/hive_web/pages/quota.dart
// with cdp.mjs beside it (quota 5 MB) gets the same from Chrome itself: 40 puts of
// 400 kB complete, 12 are there after a reopen. Gone in 2.26.4.
// Run with: dart test -p chrome --run-skipped (CHROME_EXECUTABLE if elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('a put that did not reach storage throws', () async {
    final hive = HiveImpl();
    final name = fresh();
    var box = await hive.openBox<dynamic>(name);
    await box.put('a', 'old');
    globalContext.callMethod(
        'eval'.toJS,
        '''
      window.realPut = IDBObjectStore.prototype.put;
      IDBObjectStore.prototype.put = function (...args) {
        const request = window.realPut.apply(this, args);
        request.addEventListener('success', () => this.transaction.abort());
        return request;
      };'''
            .toJS);
    var reported = true;
    try {
      await box.put('a', 'new');
    } catch (_) {
      reported = false;
    } finally {
      globalContext.callMethod(
          'eval'.toJS, 'IDBObjectStore.prototype.put = window.realPut;'.toJS);
    }
    final memory = box.get('a');
    await box.close();
    box = await hive.openBox<dynamic>(name);
    expect(reported && box.get('a') != 'new', isFalse,
        reason: 'put completed and memory held $memory, '
            'but storage has ${box.get('a')}');
  });
}
