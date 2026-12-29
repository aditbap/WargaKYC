#if os(iOS)
import EkycCore
import EkycSDK
import SwiftUI

struct ContentView: View {
    @State private var apiBaseUrl = "http://localhost:8080"
    @State private var sessionId = ""
    @State private var sessionToken = ""
    @State private var workflow: Workflow = .ktpSelfie
    @State private var locale: EkycLocale = .idID
    @State private var teamId = ""
    @State private var showCapture = false
    @State private var resultMessage = ""

    var body: some View {
        NavigationView {
            Form {
                Section("Session") {
                    TextField("API Base URL", text: $apiBaseUrl)
                        .autocapitalization(.none)
                    TextField("Session ID (ses_...)", text: $sessionId)
                        .autocapitalization(.none)
                    SecureField("Session Token (v4.public...)", text: $sessionToken)
                    Picker("Workflow", selection: $workflow) {
                        ForEach(Workflow.allCases, id: \.self) { wf in
                            Text(wf.rawValue).tag(wf)
                        }
                    }
                    Picker("Locale", selection: $locale) {
                        ForEach(EkycLocale.allCases, id: \.self) { loc in
                            Text(loc.rawValue).tag(loc)
                        }
                    }
                    TextField("Apple Team ID (optional)", text: $teamId)
                        .autocapitalization(.allCharacters)
                }

                Section {
                    Button("Start eKYC Verification") {
                        showCapture = true
                    }
                    .disabled(sessionId.isEmpty || sessionToken.isEmpty)
                }

                if !resultMessage.isEmpty {
                    Section("Result") {
                        Text(resultMessage)
                    }
                }
            }
            .navigationTitle("eKYC iOS Demo")
            .fullScreenCover(isPresented: $showCapture) {
                EkycVerificationView(
                    config: EkycConfig(
                        apiBaseUrl: apiBaseUrl,
                        sessionId: sessionId,
                        sessionToken: sessionToken,
                        workflow: workflow,
                        locale: locale,
                        appAttestTeamId: teamId.isEmpty ? nil : teamId
                    )
                ) { outcome in
                    showCapture = false
                    switch outcome {
                    case let .submitted(id, status):
                        resultMessage = "Submitted: \(id) (\(status))"
                    case let .cancelled(id):
                        resultMessage = "Cancelled: \(id)"
                    case let .failed(msg):
                        resultMessage = "Failed: \(msg)"
                    }
                }
            }
        }
    }
}
#endif
