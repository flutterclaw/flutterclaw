Pod::Spec.new do |s|
  s.name             = 'fc_native'
  s.version          = '2.0.0'
  s.summary          = 'What FlutterClaw needs from iOS and no plugin offers.'
  s.homepage         = 'https://github.com/flutterclaw/flutterclaw'
  s.license          = { :type => 'MIT', :file => '../../../LICENSE' }
  s.author           = 'FlutterClaw contributors'
  s.source           = { :path => '.' }
  s.source_files     = 'fc_native/Sources/fc_native/**/*.swift'
  s.resource_bundles = { 'fc_native_privacy' => ['fc_native/Sources/fc_native/PrivacyInfo.xcprivacy'] }
  s.dependency 'Flutter'
  s.platform         = :ios, '15.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version    = '5.0'
end
