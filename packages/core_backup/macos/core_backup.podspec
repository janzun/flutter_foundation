Pod::Spec.new do |s|
  s.name             = 'core_backup'
  s.version          = '1.0.0'
  s.summary          = 'Native system backup guard for core_backup.'
  s.description      = <<-DESC
Controls NSURLIsExcludedFromBackupKey for local app data directories on macOS.
                       DESC
  s.homepage         = 'https://github.com/janzun/flutter_foundation'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Janzun' => 'dev@janzun.com' }
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.dependency 'FlutterMacOS'
  s.platform = :osx, '10.15'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
