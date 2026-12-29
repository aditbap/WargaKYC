import type {
  EkycConfig,
  EkycLocale,
  EkycWorkflow,
  NativeVerificationPayload,
} from "./types.js";

const VALID_WORKFLOWS = new Set<EkycWorkflow>([
  "ktp_selfie",
  "ktp_only",
  "selfie_only",
  "passport_selfie",
]);

const VALID_LOCALES = new Set<EkycLocale>(["id-ID", "en-US"]);

export function validateAndNormalizeConfig(
  config: EkycConfig,
): NativeVerificationPayload {
  const apiBaseUrl = config.apiBaseUrl.trim().replace(/\/+$/, "");
  const sessionId = config.sessionId.trim();
  const sessionToken = config.sessionToken.trim();
  const workflow: EkycWorkflow = config.workflow ?? "ktp_selfie";
  const locale: EkycLocale = config.locale ?? "id-ID";
  const appAttestEnvironment = config.appAttestEnvironment ?? "production";

  if (!apiBaseUrl) {
    throw new Error("apiBaseUrl is required");
  }
  if (!sessionId) {
    throw new Error("sessionId is required");
  }
  if (!sessionToken) {
    throw new Error("sessionToken is required");
  }
  if (!VALID_WORKFLOWS.has(workflow)) {
    throw new Error(`Invalid workflow: ${String(workflow)}`);
  }
  if (!VALID_LOCALES.has(locale)) {
    throw new Error(`Invalid locale: ${String(locale)}`);
  }

  const payload: NativeVerificationPayload = {
    apiBaseUrl,
    sessionId,
    sessionToken,
    workflow,
    locale,
    appAttestEnvironment,
  };
  if (
    typeof config.playIntegrityCloudProjectNumber === "number" &&
    Number.isFinite(config.playIntegrityCloudProjectNumber) &&
    config.playIntegrityCloudProjectNumber > 0
  ) {
    payload.playIntegrityCloudProjectNumber = Math.trunc(
      config.playIntegrityCloudProjectNumber,
    );
  }
  const teamId = config.appAttestTeamId?.trim();
  if (teamId) {
    payload.appAttestTeamId = teamId;
  }
  return payload;
}

export function redactConfigForLog(config: EkycConfig): Record<string, unknown> {
  return {
    apiBaseUrl: config.apiBaseUrl.trim().replace(/\/+$/, ""),
    sessionId: config.sessionId.trim(),
    sessionToken: "[REDACTED]",
    workflow: config.workflow ?? "ktp_selfie",
    locale: config.locale ?? "id-ID",
    appAttestEnvironment: config.appAttestEnvironment ?? "production",
  };
}
