import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/database/offline_database_location.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.supportPath, this.documentsPath);

  final String supportPath;
  final String documentsPath;

  @override
  Future<String?> getApplicationSupportPath() async => supportPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => documentsPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('moonfin_offline_db');
    PathProviderPlatform.instance = _FakePathProvider(
      '${root.path}/support',
      '${root.path}/home',
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    root.deleteSync(recursive: true);
  });

  test(
    'macOS moves the database out of Documents, keeping its contents',
    () async {
      final old = File('${root.path}/home/Moonfin/DB/offline.db')
        ..createSync(recursive: true)
        ..writeAsStringSync('old');

      final file = await offlineDatabaseFile();
      expect(file.path, '${root.path}/support/Moonfin/DB/offline.db');
      expect(file.readAsStringSync(), 'old');
      expect(old.existsSync(), isTrue);
    },
  );
}
