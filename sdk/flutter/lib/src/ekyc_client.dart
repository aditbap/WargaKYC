import 'ekyc_platform_interface.dart';
import 'ekyc_types.dart';

/// Public entry point for launching native eKYC capture from Flutter.
final class EkycSdk {
  const EkycSdk._();

  /// Launch the native Android (`EkycVerificationActivity`) or iOS
  /// (`EkycVerificationViewController`) verification flow.
  static Future<EkycResult> startVerification(EkycConfig config) {
    config.validate();
    return EkycSdkPlatform.instance.startVerification(config);
  }
}
