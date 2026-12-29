import React, { useState } from "react";
import {
  Button,
  SafeAreaView,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from "react-native";
import {
  createExampleVerificationController,
  type EkycLocale,
  type EkycWorkflow,
} from "@ekyc/react-native-sdk";

const controller = createExampleVerificationController();

export default function App(): React.JSX.Element {
  const [apiBaseUrl, setApiBaseUrl] = useState("http://localhost:8080");
  const [sessionId, setSessionId] = useState("");
  const [sessionToken, setSessionToken] = useState("");
  const [workflow, setWorkflow] = useState<EkycWorkflow>("ktp_selfie");
  const [locale, setLocale] = useState<EkycLocale>("id-ID");
  const [playProjectNumber, setPlayProjectNumber] = useState("");
  const [appAttestTeamId, setAppAttestTeamId] = useState("");
  const [resultText, setResultText] = useState("");

  async function onStart(): Promise<void> {
    try {
      const summary = await controller.run({
        apiBaseUrl,
        sessionId,
        sessionToken,
        workflow,
        locale,
        playIntegrityCloudProjectNumber: playProjectNumber.trim()
          ? Number(playProjectNumber.trim())
          : undefined,
        appAttestTeamId: appAttestTeamId.trim() || undefined,
      });
      setResultText(summary);
    } catch (err) {
      setResultText(`Error: ${err instanceof Error ? err.message : String(err)}`);
    }
  }

  return (
    <SafeAreaView style={styles.root}>
      <ScrollView contentContainerStyle={styles.container}>
        <Text style={styles.title}>eKYC React Native Demo</Text>
        <TextInput
          style={styles.input}
          placeholder="API Base URL"
          value={apiBaseUrl}
          onChangeText={setApiBaseUrl}
        />
        <TextInput
          style={styles.input}
          placeholder="Session ID (ses_...)"
          value={sessionId}
          onChangeText={setSessionId}
        />
        <TextInput
          style={styles.input}
          placeholder="Session Token"
          secureTextEntry
          value={sessionToken}
          onChangeText={setSessionToken}
        />
        <View style={styles.row}>
          {(["ktp_selfie", "ktp_only", "selfie_only"] as EkycWorkflow[]).map(
            (wf) => (
              <Button
                key={wf}
                title={wf}
                color={workflow === wf ? "#2563eb" : "#64748b"}
                onPress={() => setWorkflow(wf)}
              />
            ),
          )}
        </View>
        <View style={styles.row}>
          {(["id-ID", "en-US"] as EkycLocale[]).map((loc) => (
            <Button
              key={loc}
              title={loc}
              color={locale === loc ? "#2563eb" : "#64748b"}
              onPress={() => setLocale(loc)}
            />
          ))}
        </View>
        <TextInput
          style={styles.input}
          placeholder="Play Integrity Cloud Project Number (Android, optional)"
          keyboardType="numeric"
          value={playProjectNumber}
          onChangeText={setPlayProjectNumber}
        />
        <TextInput
          style={styles.input}
          placeholder="Apple Team ID (iOS, optional)"
          value={appAttestTeamId}
          onChangeText={setAppAttestTeamId}
        />
        <Button title="Start eKYC Verification" onPress={onStart} />
        {resultText ? <Text style={styles.result}>{resultText}</Text> : null}
      </ScrollView>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: "#ffffff" },
  container: { padding: 20, gap: 12 },
  title: { fontSize: 20, fontWeight: "700", marginBottom: 4 },
  input: {
    borderWidth: 1,
    borderColor: "#cbd5e1",
    borderRadius: 8,
    paddingHorizontal: 12,
    paddingVertical: 10,
  },
  row: { flexDirection: "row", flexWrap: "wrap", gap: 8 },
  result: { marginTop: 12, fontSize: 14 },
});
