import 'ekyc_types.dart';
import 'method_channel_ekyc.dart';

/// Platform interface allowing tests to substitute a mock implementation.
abstract class EkycSdkPlatform {
  static EkycSdkPlatform _instance = MethodChannelEkycSdk();

  static EkycSdkPlatform get instance => _instance;

  static set instance(EkycSdkPlatform platform) {
    _instance = platform;
  }

  Future<EkycResult> startVerification(EkycConfig config);
}
