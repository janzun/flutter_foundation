Pod::Spec.new do |s|
  s.name             = 'core_camera'
  s.version          = '2.1.2'
  s.summary          = 'High-performance native camera plugin with ZSL capture, dual-track burst, and zero-copy vision analysis.'
  s.description      = <<-DESC
High-performance native camera plugin with Zero-Shutter-Lag capture, dual-track burst capture, native media processing, and pluggable zero-copy vision analysis.
                       DESC
  s.homepage         = 'https://example.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'CoreTeam' => 'dev@example.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.platform         = :ios, '13.0'
  s.dependency 'Flutter'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
