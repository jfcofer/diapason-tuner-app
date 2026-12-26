import 'dart:async';

import 'package:core_ui/testing.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await loadDiapasonAssets();
  await testMain();
}
