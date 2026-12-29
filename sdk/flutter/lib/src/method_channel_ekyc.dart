import 'package:flutter/services.dart';

import 'ekyc_platform_interface.dart';
import 'ekyc_types.dart';

/// Default [EkycSdkPlatform] backed by the `id.ekyc/sdk` Flutter MethodChannel.
class MethodChannelEkycSdk extends EkycSdkPlatform {
  MethodChannelEkycSdk([MethodChannel? channel])
      : _channel = channel ?? const MethodChannel('id.ekyc/sdk');

  final MethodChannel _channel;

  @override
  Future<EkycResult> startVerification(EkycConfig config) async {
    final payload = config.toChannelMap();
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'startVerification',
      payload,
    );
    if (raw == null) {
      return const EkycFailed(message: 'Native SDK returned an empty response');
    }
    return EkycResult.fromChannelMap(
      raw,
      fallbackSessionId: config.sessionId.trim(),
    );
  }
}
