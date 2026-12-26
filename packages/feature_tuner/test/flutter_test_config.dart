import 'dart:async';

import 'package:core_ui/testing.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every test draws in the app's own faces, or a layout that fits here might not on a phone.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await loadDiapasonAssets();
  await testMain();
}
