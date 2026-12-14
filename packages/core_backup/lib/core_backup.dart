// Facade
export 'src/backup.dart';

// Models
export 'src/models/backup_config.dart';
export 'src/models/backup_manifest.dart';
export 'src/models/backup_result.dart';
export 'src/models/backup_state.dart';

// Contracts
export 'src/contracts/backup_cloud_provider.dart';
export 'src/contracts/backup_data_source.dart';

// Built-in Providers
export 'src/providers/gdrive_backup_provider.dart';
export 'src/providers/icloud_backup_provider.dart';
export 'src/providers/noop_cloud_provider.dart';

// Engine & Platform (for advanced/custom integration)
export 'src/engine/stream_archive_engine.dart';
export 'src/platform/system_backup_guard.dart';
