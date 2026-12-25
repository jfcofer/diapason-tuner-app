// The platform channel that keeps the screen on (docs/adr/0024). Pigeon generates both ends from this
// file: `just gen-dart` runs it, and the output is not committed. Declarations only.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/keep_awake_api.g.dart',
    dartOptions: DartOptions(),
    kotlinOut: 'android/src/main/kotlin/dev/jfcofer/diapason/core_platform/KeepAwakeApi.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'dev.jfcofer.diapason.core_platform',
      // Both files are in one package, and audio_capabilities.dart's already declares it.
      includeErrorClass: false,
    ),
    dartPackageName: 'core_platform',
  ),
)
@HostApi()
abstract class KeepAwakeApi {
  /// Set `FLAG_KEEP_SCREEN_ON` on the activity's window, now and after the activity is recreated.
  void keepOn();

  /// Clear it.
  void release();
}
