# Verification

Property-based tests for hive_ce. The properties are in
[PROPERTIES.md](PROPERTIES.md).

- `hegel_dart/`: the `hegel` package, a Dart frontend for
  [Hegel](https://hegel.dev). Run `tool/fetch_libhegel.sh` once for the native
  engine.
- `hive_props/`: the file backend, tested with Hegel. `lib/disk.dart` journals
  every file change, so a test can crash Hive at any byte or fail any call.
- `hive_web/`: the IndexedDB backend, a page explored by
  [Bombadil](https://github.com/antithesishq/bombadil).

Needs Dart 3.4 or later.

```sh
cd hive_props && dart pub get && HEGEL_TEST_CASES=300 dart test
cd hive_web && dart pub get && BOMBADIL=/path/to/bombadil bombadil/run.sh 1m
```
