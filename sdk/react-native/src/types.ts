export type EkycWorkflow =
  | "ktp_selfie"
  | "ktp_only"
  | "selfie_only"
  | "passport_selfie";

export type EkycLocale = "id-ID" | "en-US";

export interface EkycConfig {
  apiBaseUrl: string;
  sessionId: string;
  sessionToken: string;
  workflow?: EkycWorkflow;
  locale?: EkycLocale;
  playIntegrityCloudProjectNumber?: number;
  appAttestTeamId?: string;
  appAttestEnvironment?: "production" | "development";
}

export interface NativeVerificationPayload {
  apiBaseUrl: string;
  sessionId: string;
  sessionToken: string;
  workflow: EkycWorkflow;
  locale: EkycLocale;
  playIntegrityCloudProjectNumber?: number;
  appAttestTeamId?: string;
  appAttestEnvironment: "production" | "development";
}

export interface RawNativeVerificationResult {
  outcome?: string;
  sessionId?: string;
  status?: string;
  message?: string;
}

export type EkycVerificationResult =
  | { outcome: "submitted"; sessionId: string; status: string }
  | { outcome: "cancelled"; sessionId: string }
  | { outcome: "failed"; sessionId: string; message: string };

export interface NativeEkycModule {
  startVerification(
    payload: NativeVerificationPayload,
  ): Promise<RawNativeVerificationResult>;
}
