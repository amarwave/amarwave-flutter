Pod::Spec.new do |s|
  s.name             = 'amarwave_calls'
  s.version          = '1.0.0'
  s.summary          = 'Audio and video calls with AmarWave.'
  s.homepage         = 'https://amarwave.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = 'AmarWave'
  s.source           = { :path => '.' }
  s.source_files        = 'amarwave_calls/Sources/amarwave_calls/**/*.{h,m}'
  s.public_header_files = 'amarwave_calls/Sources/amarwave_calls/include/**/*.h'
  s.frameworks       = 'AVFoundation', 'CallKit', 'PushKit', 'UIKit'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
