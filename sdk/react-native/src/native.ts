import type {
  EkycConfig,
  EkycVerificationResult,
  NativeEkycModule,
  RawNativeVerificationResult,
} from "./types.js";
import { validateAndNormalizeConfig } from "./validation.js";

export function parseNativeResult(
  raw: RawNativeVerificationResult | null | undefined,
  fallbackSessionId: string,
): EkycVerificationResult {
  if (!raw || typeof raw !== "object") {
    return {
      outcome: "failed",
      sessionId: fallbackSessionId,
      message: "Native SDK returned an empty response",
    };
  }
  const sessionId =
    typeof raw.sessionId === "string" && raw.sessionId.length > 0
      ? raw.sessionId
      : fallbackSessionId;

  switch (raw.outcome) {
    case "submitted":
      return {
        outcome: "submitted",
        sessionId,
        status:
          typeof raw.status === "string" && raw.status.length > 0
            ? raw.status
            : "submitted",
      };
    case "cancelled":
      return { outcome: "cancelled", sessionId };
    default:
      return {
        outcome: "failed",
        sessionId,
        message:
          typeof raw.message === "string" && raw.message.length > 0
            ? raw.message
            : "Verification failed",
      };
  }
}

export function resolveNativeModule(
  override?: NativeEkycModule,
): NativeEkycModule {
  if (override) {
    return override;
  }
  const globalRegistry = (
    globalThis as {
      __EKYC_NATIVE_MODULES__?: { EkycSdk?: NativeEkycModule };
    }
  ).__EKYC_NATIVE_MODULES__;
  if (globalRegistry?.EkycSdk) {
    return globalRegistry.EkycSdk;
  }
  throw new Error(
    "Native module 'EkycSdk' is not linked. Rebuild the iOS/Android app or pass a NativeEkycModule.",
  );
}

/**
 * Launch the native Android (`EkycVerificationActivity`) or iOS
 * (`EkycVerificationViewController`) verification flow.
 */
export async function startVerification(
  config: EkycConfig,
  nativeModule?: NativeEkycModule,
): Promise<EkycVerificationResult> {
  const payload = validateAndNormalizeConfig(config);
  const mod = resolveNativeModule(nativeModule);
  const raw = await mod.startVerification(payload);
  return parseNativeResult(raw, payload.sessionId);
}

export function createExampleVerificationController(
  nativeModule?: NativeEkycModule,
) {
  return {
    async run(config: EkycConfig): Promise<string> {
      const result = await startVerification(config, nativeModule);
      switch (result.outcome) {
        case "submitted":
          return `Submitted: ${result.sessionId} (${result.status})`;
        case "cancelled":
          return `Cancelled: ${result.sessionId}`;
        case "failed":
          return `Failed: ${result.message}`;
      }
    },
  };
}
