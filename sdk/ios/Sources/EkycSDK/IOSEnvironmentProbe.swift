#if os(iOS)
import AVFoundation
import EkycCore
import Foundation
import MachO
import UIKit

/// Collects untrusted iOS simulator, camera, jailbreak, and instrumentation signals
/// into an `IOSEnvironmentSnapshot` consumed by `SimulatorDetector`.
public enum IOSEnvironmentProbe {
    private static let jailbreakPaths = [
        "/Applications/Cydia.app",
        "/Library/MobileSubstrate/MobileSubstrate.dylib",
        "/bin/bash",
        "/usr/sbin/sshd",
        "/etc/apt",
        "/private/var/lib/apt/",
    ]

    public static func capture() -> IOSEnvironmentSnapshot {
        #if targetEnvironment(simulator)
        let isSim = true
        #else
        let isSim = false
        #endif

        let env = ProcessInfo.processInfo.environment
        let simEnv = env["SIMULATOR_DEVICE_NAME"] != nil || env["SIMULATOR_MODEL_IDENTIFIER"] != nil

        var sysinfo = utsname()
        uname(&sysinfo)
        let machine = withUnsafePointer(to: &sysinfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }

        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTrueDepthCamera],
            mediaType: .video,
            position: .unspecified
        )
        let cameraLabels = discovery.devices.map { $0.localizedName }

        let jbPresent = jailbreakPaths.contains { FileManager.default.fileExists(atPath: $0) }
        let canWriteOutside = canWriteToPrivatePath()
        let dylibs = loadedSuspiciousDylibs()

        return IOSEnvironmentSnapshot(
            isSimulatorTarget: isSim,
            simulatorEnvVarsPresent: simEnv,
            modelIdentifier: UIDevice.current.model,
            hardwareMachine: machine,
            osVersion: "ios \(UIDevice.current.systemVersion)",
            cameraLabels: cameraLabels,
            jailbreakPathsPresent: jbPresent,
            canWriteOutsideSandbox: canWriteOutside,
            injectedDylibs: dylibs
        )
    }

    private static func canWriteToPrivatePath() -> Bool {
        let probePath = "/private/ekyc_sandbox_probe_\(UUID().uuidString)"
        do {
            try "probe".write(toFile: probePath, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(atPath: probePath)
            return true
        } catch {
            return false
        }
    }

    private static func loadedSuspiciousDylibs() -> [String] {
        var hits = [String]()
        let count = _dyld_image_count()
        for idx in 0..<count {
            guard let cName = _dyld_get_image_name(idx) else { continue }
            let name = String(cString: cName)
            let lower = name.lowercased()
            if lower.contains("frida") || lower.contains("substrate") || lower.contains("libhooker") {
                hits.append(name)
            }
        }
        return hits
    }
}
#endif
