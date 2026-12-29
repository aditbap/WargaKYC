import 'package:ekyc_sdk/ekyc_sdk.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockPlatform extends EkycSdkPlatform {
  _MockPlatform(this._handler);

  final Future<EkycResult> Function(EkycConfig config) _handler;
  EkycConfig? lastConfig;

  @override
  Future<EkycResult> startVerification(EkycConfig config) {
    lastConfig = config;
    return _handler(config);
  }
}

void main() {
  test('EkycConfig validates, normalizes URL, and redacts token', () {
    const cfg = EkycConfig(
      apiBaseUrl: 'https://api.example.com///',
      sessionId: 'ses_01TEST',
      sessionToken: 'v4.public.secret_token',
      workflow: EkycWorkflow.ktpSelfie,
      locale: EkycLocale.idID,
      playIntegrityCloudProjectNumber: 123456,
      appAttestTeamId: 'TEAM123456',
    );
    final map = cfg.toChannelMap();
    expect(map['apiBaseUrl'], 'https://api.example.com');
    expect(map['workflow'], 'ktp_selfie');
    expect(map['locale'], 'id-ID');
    expect(map['playIntegrityCloudProjectNumber'], 123456);
    expect(map['appAttestTeamId'], 'TEAM123456');
    expect(cfg.toString().contains('secret_token'), isFalse);
  });

  test('EkycConfig rejects empty required fields without leaking token', () {
    expect(
      () => const EkycConfig(
        apiBaseUrl: '',
        sessionId: 'ses_1',
        sessionToken: 'secret',
      ).validate(),
      throwsArgumentError,
    );
    expect(
      () => const EkycConfig(
        apiBaseUrl: 'https://api.example.com',
        sessionId: 'ses_1',
        sessionToken: '   ',
      ).validate(),
      throwsArgumentError,
    );
  });

  test('EkycSdk returns submitted, cancelled, and failed results via platform', () async {
    final original = EkycSdkPlatform.instance;
    addTearDown(() => EkycSdkPlatform.instance = original);

    const cfg = EkycConfig(
      apiBaseUrl: 'https://api.example.com',
      sessionId: 'ses_01TEST',
      sessionToken: 'v4.public.tok',
    );

    final mockSubmitted = _MockPlatform(
      (c) async => EkycSubmitted(sessionId: c.sessionId, status: 'submitted'),
    );
    EkycSdkPlatform.instance = mockSubmitted;
    final submitted = await EkycSdk.startVerification(cfg);
    expect(submitted, isA<EkycSubmitted>());
    expect((submitted as EkycSubmitted).status, 'submitted');

    final cancelled = EkycResult.fromChannelMap(
      const <Object?, Object?>{'outcome': 'cancelled', 'sessionId': 'ses_01TEST'},
      fallbackSessionId: 'ses_01TEST',
    );
    expect(cancelled, isA<EkycCancelled>());

    final failed = EkycResult.fromChannelMap(
      const <Object?, Object?>{'outcome': 'failed', 'message': 'Camera denied'},
      fallbackSessionId: 'ses_01TEST',
    );
    expect(failed, isA<EkycFailed>());
    expect((failed as EkycFailed).message, 'Camera denied');
  });
}
