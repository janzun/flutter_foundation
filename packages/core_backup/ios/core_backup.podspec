Pod::Spec.new do |s|
  s.name             = 'core_backup'
  s.version          = '1.0.1'
  s.summary          = 'Native system backup guard for core_backup.'
  s.description      = <<-DESC
Controls NSURLIsExcludedFromBackupKey for local app data directories on iOS.
                       DESC
  s.homepage         = 'https://github.com/janzun/flutter_foundation'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Janzun' => 'dev@janzun.com' }
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
