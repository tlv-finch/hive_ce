import 'package:hive_ce_generator/src/helper/helper.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

void main() {
  group('generateName', () {
    test('.generateName()', () {
      expect(generateAdapterName(r'_$User'), 'UserAdapter');
      expect(
        generateAdapterName(r'_$_SomeClass'),
        'SomeClassAdapter',
      );
    });
  });

  test('warns about fields that are not stored', () {
    expectGeneration(
      input: {
        ...pubspec(),
        'lib/model.dart': '''
import 'package:hive_ce/hive_ce.dart';
part 'model.g.dart';

@HiveType(typeId: 0)
class Model {
  Model(this.stored) : skipped = 0;

  @HiveField(0)
  final int stored;

  @HiveField(1)
  final int skipped;
}
''',
      },
      output: {'lib/model.g.dart': fileExists},
      logs: 'Model.skipped is annotated with @HiveField but will not be stored',
    );
  });

  test('throws if there are too many fields', () {
    expectGeneration(
      input: {
        ...pubspec(),
        'lib/model.dart': '''
import 'package:hive_ce/hive_ce.dart';
part 'model.g.dart';

@HiveType(typeId: 0)
class Model {
${[for (var i = 0; i < 256; i++) '  @HiveField($i)\n  int? f$i;'].join('\n')}
}
''',
      },
      throws: 'Model has 256 fields, but a class can only have 255.',
    );
  });
}
