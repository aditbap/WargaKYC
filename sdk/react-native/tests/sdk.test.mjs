import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  createExampleVerificationController,
  parseNativeResult,
  redactConfigForLog,
  startVerification,
  validateAndNormalizeConfig,
} from "../dist/index.js";

describe("@ekyc/react-native-sdk", () => {
  it("validates, normalizes URL, applies defaults, and redacts sessionToken", () => {
    const normalized = validateAndNormalizeConfig({
      apiBaseUrl: "https://api.example.com///",
      sessionId: " ses_01TEST ",
      sessionToken: " v4.public.secret_tok ",
      playIntegrityCloudProjectNumber: 123456.9,
      appAttestTeamId: " TEAM123456 ",
    });
    assert.deepEqual(normalized, {
      apiBaseUrl: "https://api.example.com",
      sessionId: "ses_01TEST",
      sessionToken: "v4.public.secret_tok",
      workflow: "ktp_selfie",
      locale: "id-ID",
      playIntegrityCloudProjectNumber: 123456,
      appAttestTeamId: "TEAM123456",
      appAttestEnvironment: "production",
    });

    const redacted = redactConfigForLog({
      apiBaseUrl: "https://api.example.com/",
      sessionId: "ses_01TEST",
      sessionToken: "v4.public.secret_tok",
    });
    assert.equal(redacted.sessionToken, "[REDACTED]");
    assert.equal(JSON.stringify(redacted).includes("secret_tok"), false);

    assert.throws(
      () =>
        validateAndNormalizeConfig({
          apiBaseUrl: "   ",
          sessionId: "ses_1",
          sessionToken: "super-secret-value",
        }),
      (err) => {
        assert.match(err.message, /apiBaseUrl is required/);
        assert.equal(err.message.includes("super-secret-value"), false);
        return true;
      },
    );
    assert.throws(
      () =>
        validateAndNormalizeConfig({
          apiBaseUrl: "https://api.example.com",
          sessionId: "ses_1",
          sessionToken: "   ",
        }),
      /sessionToken is required/,
    );
  });

  it("handles submitted, cancelled, failed, and missing native module outcomes", async () => {
    const submitted = await startVerification(
      {
        apiBaseUrl: "https://api.example.com",
        sessionId: "ses_01",
        sessionToken: "tok",
      },
      {
        async startVerification() {
          return {
            outcome: "submitted",
            sessionId: "ses_01",
            status: "submitted",
          };
        },
      },
    );
    assert.deepEqual(submitted, {
      outcome: "submitted",
      sessionId: "ses_01",
      status: "submitted",
    });

    assert.deepEqual(
      parseNativeResult({ outcome: "cancelled" }, "ses_fallback"),
      { outcome: "cancelled", sessionId: "ses_fallback" },
    );
    assert.deepEqual(
      parseNativeResult(
        { outcome: "failed", message: "Camera denied" },
        "ses_fallback",
      ),
      {
        outcome: "failed",
        sessionId: "ses_fallback",
        message: "Camera denied",
      },
    );
    assert.deepEqual(parseNativeResult(null, "ses_fallback"), {
      outcome: "failed",
      sessionId: "ses_fallback",
      message: "Native SDK returned an empty response",
    });

    await assert.rejects(
      () =>
        startVerification({
          apiBaseUrl: "https://api.example.com",
          sessionId: "ses_01",
          sessionToken: "tok",
        }),
      /Native module 'EkycSdk' is not linked/,
    );
  });

  it("runs example controller across all workflows with expected native bridge payload", async () => {
    const seen = [];
    const mockNative = {
      async startVerification(payload) {
        seen.push(payload);
        return {
          outcome: "submitted",
          sessionId: payload.sessionId,
          status: "submitted",
        };
      },
    };
    const controller = createExampleVerificationController(mockNative);

    for (const wf of [
      "ktp_selfie",
      "ktp_only",
      "selfie_only",
      "passport_selfie",
    ]) {
      const msg = await controller.run({
        apiBaseUrl: "https://api.example.com/",
        sessionId: `ses_${wf}`,
        sessionToken: "v4.public.tok",
        workflow: wf,
        locale: wf === "passport_selfie" ? "en-US" : "id-ID",
        playIntegrityCloudProjectNumber: 999888,
        appAttestTeamId: "TEAM123456",
        appAttestEnvironment: "production",
      });
      assert.equal(msg, `Submitted: ses_${wf} (submitted)`);
    }
    assert.equal(seen.length, 4);
    assert.equal(seen[0].apiBaseUrl, "https://api.example.com");
    assert.equal(seen[3].locale, "en-US");
  });
});
