Pod::Spec.new do |s|
  s.name           = 'EkycReactNativeSdk'
  s.version        = '0.1.0'
  s.summary        = 'React Native wrapper for the native eKYC iOS SDK.'
  s.license        = { :type => 'Apache-2.0' }
  s.source         = { :path => '.' }
  s.source_files   = 'ios/**/*.{h,m,swift}'
  s.dependency     'React-Core'
  s.dependency     'EkycSDK'
  s.platform       = :ios, '15.0'
  s.swift_version  = '5.10'
end
