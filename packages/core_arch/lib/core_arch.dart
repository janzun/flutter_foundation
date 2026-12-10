// Events
export 'events/event_bus.dart';

// Extensions
export 'extensions/date_extension.dart';
export 'extensions/num_extension.dart';
export 'extensions/string_extension.dart';

// MVVM
export 'mvvm/base_view_model.dart';
export 'mvvm/result.dart';
export 'mvvm/view_state.dart';

// Network & Repository
export 'network/api_response.dart';
export 'network/base_repository.dart';
export 'network/dio_client.dart';
export 'network/file_downloader.dart'
    if (dart.library.js_interop) 'network/file_downloader_stub.dart';
export 'network/network_connectivity.dart';
export 'network/r2_uploader.dart';

// Responsive
export 'responsive/adaptive_scaffold.dart';
export 'responsive/content_max_width.dart';
export 'responsive/responsive_context.dart';
export 'responsive/responsive_layout.dart';
export 'responsive/screen_type.dart';

// Storage
export 'storage/backup_util.dart'
    if (dart.library.js_interop) 'storage/backup_util_stub.dart';
export 'storage/file_util.dart'
    if (dart.library.js_interop) 'storage/file_util_stub.dart';
export 'storage/path_util.dart'
    if (dart.library.js_interop) 'storage/path_util_stub.dart';
export 'storage/sp_util.dart';

// Theme Tokens
export 'theme/app_color_tokens.dart';

// Transitions (Page-level)
export 'transitions/app_transitions.dart';

// Utils
export 'utils/dialog_util.dart';
export 'utils/logger.dart';
export 'utils/rate_app_util.dart';
export 'utils/toast_util.dart';

// Widgets & UI-level Animations
export 'widgets/animations/bouncing_tap.dart';
export 'widgets/animations/fade_slide_transition.dart';
export 'widgets/app_scroll_behavior.dart';
export 'widgets/debounce_button.dart';
export 'widgets/hide_keyboard_tap.dart';
export 'widgets/state_load_widget.dart';
