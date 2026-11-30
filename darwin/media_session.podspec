#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint media_session.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'media_session'
  s.version          = '0.0.1'
  s.summary          = 'Modern cross-platform media session, system playback controls, and audio focus plugin.'
  s.description      = <<-DESC
Modern cross-platform media session plugin for Flutter supporting system playback controls, OS notifications, MPRIS2, SMTC, and audio focus management.
                       DESC
  s.homepage         = 'https://media_session.chomusuke.dev'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'chomusuke' => 'https://github.com/chomusuke-mk' }
  s.source           = { :path => '.' }
  s.source_files = 'media_session/Sources/media_session/**/*'

  # Set the deployment targets for both iOS and macOS.
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'

  # Define the platform-specific dependencies.
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.frameworks = 'MediaPlayer', 'AVFoundation'
  s.osx.frameworks = 'MediaPlayer'

  # Flutter.framework does not contain a i386 slice, which is specific to iOS.
  s.ios.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.osx.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }

  s.swift_version = '5.9'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'media_session_privacy' => ['media_session/Sources/media_session/PrivacyInfo.xcprivacy']}
end
