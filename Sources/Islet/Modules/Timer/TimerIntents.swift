import AppIntents
import Foundation

/// Start Timer, for macOS Spotlight (on macOS 26 it runs actions and lets the length be typed in place), Shortcuts and
/// Siri (2.0, owner 2026-12-12). The timer shows in the notch (`TimerCenter`).
struct StartTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Timer"
    static let description = IntentDescription("Starts a timer that counts down in the notch.")
    static let openAppWhenRun = false

    @Parameter(title: "Duration", description: "How long the timer runs.", defaultUnit: .minutes,
               supportsNegativeNumbers: false)
    var duration: Measurement<UnitDuration>

    static var parameterSummary: some ParameterSummary {
        Summary("Start a \(\.$duration) timer")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let seconds = duration.converted(to: .seconds).value
        guard seconds >= 1 else { throw TimerIntentError.tooShort }
        guard seconds <= TimerDuration.longest else { throw TimerIntentError.tooLong }
        TimerCenter.shared.start(seconds)
        return .result(dialog: "Started a \(TimerDuration.spoken(seconds.rounded())) timer.")
    }
}

/// Pause or resume the timer that's going.
struct PauseTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause or Resume Timer"
    static let description = IntentDescription("Pauses the timer in the notch, or resumes it if it's paused.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        guard TimerCenter.shared.state != nil else { throw TimerIntentError.noTimer }
        TimerCenter.shared.togglePause()
        return .result()
    }
}

/// Cancel the timer (or stop its alert).
struct CancelTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Cancel Timer"
    static let description = IntentDescription("Cancels the timer in the notch, or stops it ringing.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        guard TimerCenter.shared.state != nil else { throw TimerIntentError.noTimer }
        TimerCenter.shared.cancel()
        return .result()
    }
}

enum TimerIntentError: Error, CustomLocalizedStringResourceConvertible {
    case tooShort, tooLong, noTimer

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .tooShort: "A timer needs to be at least a second long."
        case .tooLong: "A timer can be up to 24 hours long."
        case .noTimer: "There's no timer running."
        }
    }
}

/// The app's shortcuts: they show in Spotlight, Shortcuts and Siri without any setup.
struct PeninsulaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartTimerIntent(),
                    phrases: ["Start a timer in \(.applicationName)", "Start a \(.applicationName) timer",
                              "Set a timer in \(.applicationName)"],
                    shortTitle: "Start Timer", systemImageName: "timer")
        AppShortcut(intent: PauseTimerIntent(),
                    phrases: ["Pause the \(.applicationName) timer", "Resume the \(.applicationName) timer"],
                    shortTitle: "Pause Timer", systemImageName: "pause.circle")
        AppShortcut(intent: CancelTimerIntent(),
                    phrases: ["Cancel the \(.applicationName) timer", "Stop the \(.applicationName) timer"],
                    shortTitle: "Cancel Timer", systemImageName: "xmark.circle")
    }

    static let shortcutTileColor = ShortcutTileColor.orange
}
