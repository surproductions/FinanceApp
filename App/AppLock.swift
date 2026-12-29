import LocalAuthentication
import Observation
import SwiftUI

/// Covers the whole app, sheets included, with a window of its own.
@MainActor @Observable
final class AppLock {
    private(set) var isLocked = false
    private(set) var isChecking = false
    private(set) var message: String?
    private var window: UIWindow?
    private var started = false

    func phaseChanged(_ phase: ScenePhase, protects: Bool) {
        guard protects else {
            isLocked = false
            hide()
            return
        }
        switch phase {
        case .background:
            isLocked = true
            show()
        case .inactive:
            // Hides balances in the app switcher. The Face ID prompt also causes this phase.
            if !started { isLocked = true }
            show()
        case .active:
            if !started { isLocked = true }
            started = true
            if isLocked { show(); Task { await unlock() } } else { hide() }
        @unknown default:
            break
        }
    }

    func unlock() async {
        guard isLocked, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let context = LAContext()
        var error: NSError?
        // Falls back to the iPhone passcode, so a failed Face ID never locks the owner out.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            message = "Set a passcode on this iPhone to use the lock."
            return
        }
        do {
            if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Glidepath") {
                message = nil
                isLocked = false
                hide()
            }
        } catch {
            message = "Glidepath is locked."
        }
    }

    private func show() {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .alert + 1
        w.rootViewController = UIHostingController(rootView: LockView(lock: self))
        w.isHidden = false
        window = w
    }

    private func hide() {
        window?.isHidden = true
        window = nil
    }
}

struct LockView: View {
    let lock: AppLock

    var body: some View {
        ZStack {
            Sky(progress: 0.85).ignoresSafeArea()
            VStack(spacing: 20) {
                GlideMark().stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round)).frame(width: 96, height: 60)
                Text("Glidepath").font(.title.weight(.semibold)).fontWidth(.expanded)
                if lock.isLocked {
                    if let message = lock.message { Text(message).font(.callout) }
                    Button("Unlock") { Task { await lock.unlock() } }
                        .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).controlSize(.large)
                        .opacity(lock.isChecking ? 0 : 1)
                }
            }
            .foregroundStyle(.white)
        }
    }
}
