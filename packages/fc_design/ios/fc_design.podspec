Pod::Spec.new do |s|
  s.name             = 'fc_design'
  s.version          = '2.0.0'
  s.summary          = 'Native chrome of FlutterClaw: Liquid Glass on iOS.'
  s.homepage         = 'https://github.com/flutterclaw/flutterclaw'
  s.license          = { :type => 'MIT', :file => '../../../LICENSE' }
  s.author           = 'FlutterClaw contributors'
  s.source           = { :path => '.' }
  s.source_files     = 'fc_design/Sources/fc_design/**/*.swift'
  s.resource_bundles = { 'fc_design_privacy' => ['fc_design/Sources/fc_design/PrivacyInfo.xcprivacy'] }
  s.dependency 'Flutter'
  s.platform         = :ios, '15.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version    = '5.0'
end
