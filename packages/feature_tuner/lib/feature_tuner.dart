/// The tuner feature: screen, view models and tuner-only widgets.
///
/// `feature_*` packages never import each other (`AGENTS.md` §5). Anything two features need moves
/// **down** into `core_*`, never sideways.
library;

export 'src/heard.dart';
export 'src/listening_choice.dart';
export 'src/platform_providers.dart';
export 'src/stage_log.dart';
export 'src/tuner_controller.dart';
export 'src/tuner_screen.dart';
export 'src/tuner_signal.dart';
