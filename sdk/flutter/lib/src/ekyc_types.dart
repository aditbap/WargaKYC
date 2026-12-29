/// Supported eKYC verification workflows matching the backend API contract.
enum EkycWorkflow {
  ktpSelfie('ktp_selfie'),
  ktpOnly('ktp_only'),
  selfieOnly('selfie_only'),
  passportSelfie('passport_selfie');

  const EkycWorkflow(this.wireName);

  final String wireName;
}

/// Supported capture UI locales.
enum EkycLocale {
  idID('id-ID'),
  enUS('en-US');

  const EkycLocale(this.tag);

  final String tag;
}

/// Configuration passed to the native Android or iOS eKYC capture activity/controller.
class EkycConfig {
  const EkycConfig({
    required this.apiBaseUrl,
    required this.sessionId,
    required this.sessionToken,
    this.workflow = EkycWorkflow.ktpSelfie,
    this.locale = EkycLocale.idID,
    this.playIntegrityCloudProjectNumber,
    this.appAttestTeamId,
    this.appAttestEnvironment = 'production',
  });

  final String apiBaseUrl;
  final String sessionId;
  final String sessionToken;
  final EkycWorkflow workflow;
  final EkycLocale locale;
  final int? playIntegrityCloudProjectNumber;
  final String? appAttestTeamId;
  final String appAttestEnvironment;

  /// Validate required fields without ever leaking [sessionToken] in error messages.
  void validate() {
    if (apiBaseUrl.trim().isEmpty) {
      throw ArgumentError.value('', 'apiBaseUrl', 'apiBaseUrl is required');
    }
    if (sessionId.trim().isEmpty) {
      throw ArgumentError.value('', 'sessionId', 'sessionId is required');
    }
    if (sessionToken.trim().isEmpty) {
      throw ArgumentError('sessionToken is required');
    }
  }

  /// Serialize into the canonical `id.ekyc/sdk` MethodChannel payload.
  Map<String, Object?> toChannelMap() {
    validate();
    return <String, Object?>{
      'apiBaseUrl': apiBaseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
      'sessionId': sessionId.trim(),
      'sessionToken': sessionToken.trim(),
      'workflow': workflow.wireName,
      'locale': locale.tag,
      if (playIntegrityCloudProjectNumber != null)
        'playIntegrityCloudProjectNumber': playIntegrityCloudProjectNumber,
      if (appAttestTeamId != null && appAttestTeamId!.trim().isNotEmpty)
        'appAttestTeamId': appAttestTeamId!.trim(),
      'appAttestEnvironment': appAttestEnvironment.trim().isEmpty
          ? 'production'
          : appAttestEnvironment.trim(),
    };
  }

  @override
  String toString() =>
      'EkycConfig(apiBaseUrl: $apiBaseUrl, sessionId: $sessionId, sessionToken: [REDACTED], workflow: ${workflow.wireName}, locale: ${locale.tag})';
}

/// Terminal result returned by `EkycSdk.startVerification`.
sealed class EkycResult {
  const EkycResult();

  /// Parse a raw map returned across the `id.ekyc/sdk` MethodChannel.
  factory EkycResult.fromChannelMap(
    Map<Object?, Object?> map, {
    required String fallbackSessionId,
  }) {
    final outcome = map['outcome']?.toString() ?? 'failed';
    final sessionId = map['sessionId']?.toString() ?? fallbackSessionId;
    switch (outcome) {
      case 'submitted':
        return EkycSubmitted(
          sessionId: sessionId,
          status: map['status']?.toString() ?? 'submitted',
        );
      case 'cancelled':
        return EkycCancelled(sessionId: sessionId);
      default:
        return EkycFailed(
          message: map['message']?.toString() ?? 'Verification failed',
        );
    }
  }
}

final class EkycSubmitted extends EkycResult {
  const EkycSubmitted({required this.sessionId, required this.status});

  final String sessionId;
  final String status;
}

final class EkycCancelled extends EkycResult {
  const EkycCancelled({required this.sessionId});

  final String sessionId;
}

final class EkycFailed extends EkycResult {
  const EkycFailed({required this.message});

  final String message;
}
