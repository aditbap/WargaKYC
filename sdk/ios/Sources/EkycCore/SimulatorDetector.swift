import Foundation

/// Snapshot of iOS runtime & camera properties used for simulator, jailbreak,
/// instrumentation, and virtual-camera risk signals (untrusted client hints;
/// server-side Apple App Attest remains authoritative).
public struct IOSEnvironmentSnapshot: Sendable, Equatable {
    public let isSimulatorTarget: Bool
    public let simulatorEnvVarsPresent: Bool
    public let modelIdentifier: String
    public let hardwareMachine: String
    public let osVersion: String
    public let cameraLabels: [String]
    public let jailbreakPathsPresent: Bool
    public let canWriteOutsideSandbox: Bool
    public let injectedDylibs: [String]

    public init(
        isSimulatorTarget: Bool = false,
        simulatorEnvVarsPresent: Bool = false,
        modelIdentifier: String = "",
        hardwareMachine: String = "",
        osVersion: String = "ios",
        cameraLabels: [String] = [],
        jailbreakPathsPresent: Bool = false,
        canWriteOutsideSandbox: Bool = false,
        injectedDylibs: [String] = []
    ) {
        self.isSimulatorTarget = isSimulatorTarget
        self.simulatorEnvVarsPresent = simulatorEnvVarsPresent
        self.modelIdentifier = modelIdentifier
        self.hardwareMachine = hardwareMachine
        self.osVersion = osVersion
        self.cameraLabels = cameraLabels
        self.jailbreakPathsPresent = jailbreakPathsPresent
        self.canWriteOutsideSandbox = canWriteOutsideSandbox
        self.injectedDylibs = injectedDylibs
    }
}

/// Pure-Swift detector emitting `env_flags` matched by `crates/ekyc-face/src/injection.rs`.
public enum SimulatorDetector {
    public static let sdkVersion = "0.1.0"

    private static let virtualCameraKeywords = [
        "obs",
        "virtual",
        "manycam",
        "snap camera",
        "droidcam",
        "iriun",
        "epoccam",
        "camtwist",
        "splitcam",
        "xsplit",
        "youcam",
        "mmhmm",
        "loom",
        "v4l2loopback",
    ]

    private static let hookDylibKeywords = [
        "mobilesubstrate",
        "substrate",
        "libhooker",
        "substitute",
        "cynject",
        "cycript",
        "sslkillswitch",
    ]

    public static func isVirtualCameraLabel(_ label: String) -> Bool {
        let lower = label.lowercased()
        return virtualCameraKeywords.contains { lower.contains($0) }
    }

    public static func isSimulator(_ env: IOSEnvironmentSnapshot) -> Bool {
        if env.isSimulatorTarget || env.simulatorEnvVarsPresent {
            return true
        }
        let machine = env.hardwareMachine.lowercased()
        if machine == "x86_64" || machine == "i386" {
            return true
        }
        if env.modelIdentifier.lowercased().contains("simulator") {
            return true
        }
        return false
    }

    public static func detectEnvFlags(
        _ env: IOSEnvironmentSnapshot,
        extraEnvFlags: [String] = []
    ) -> [String] {
        var flags = [String]()
        func push(_ flag: String) {
            let clean = flag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !clean.isEmpty && !flags.contains(clean) {
                flags.append(clean)
            }
        }

        if isSimulator(env) {
            push("emulator")
        }
        if env.cameraLabels.contains(where: { isVirtualCameraLabel($0) }) {
            push("virtual_camera_suspected")
        }
        if env.jailbreakPathsPresent || env.canWriteOutsideSandbox {
            push("rooted")
        }
        for dylib in env.injectedDylibs {
            let lower = dylib.lowercased()
            if lower.contains("frida") {
                push("frida")
            } else if hookDylibKeywords.contains(where: { lower.contains($0) }) {
                push("hook_detected")
            }
        }
        for extra in extraEnvFlags {
            push(extra)
        }
        return flags
    }

    public static func buildCaptureSignals(
        env: IOSEnvironmentSnapshot,
        camera: CameraSignals? = nil,
        attestationToken: String? = nil,
        extraEnvFlags: [String] = []
    ) -> CaptureSignals {
        let resolvedCamera: CameraSignals?
        if let camera {
            resolvedCamera = camera
        } else if let first = env.cameraLabels.first {
            resolvedCamera = CameraSignals(label: first)
        } else {
            resolvedCamera = nil
        }

        var extra = extraEnvFlags
        if let label = resolvedCamera?.label, isVirtualCameraLabel(label) {
            extra.append("virtual_camera_suspected")
        }

        let flags = detectEnvFlags(env, extraEnvFlags: extra)
        let attestation: AttestationSignals
        if let token = attestationToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            attestation = AttestationSignals(type: "app_attest", token: token)
        } else {
            attestation = AttestationSignals(type: "none")
        }

        return CaptureSignals(
            channel: "ios_native",
            sdkVersion: sdkVersion,
            device: DeviceSignals(
                model: env.modelIdentifier.isEmpty ? nil : env.modelIdentifier,
                os: env.osVersion.isEmpty ? "ios" : env.osVersion
            ),
            camera: resolvedCamera,
            attestation: attestation,
            envFlags: flags
        )
    }
}
