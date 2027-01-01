import Foundation
import Observation

/// One Instagram account in Slides, with its sign-in, its posts and its planned grid.
/// Each profile keeps them in settings of its own; the first one uses the app's own settings, as before there were several.
@MainActor
@Observable
final class Profile: Identifiable {
    /// The profile that was there before others could be added.
    nonisolated static let firstID = "main"

    let id: String
    let instagram: Instagram
    let plan: GridPlan
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let suite: String?

    /// `settings` are the app's own; `projects` the ones that still exist, see `GridPlan`.
    init(id: String = UUID().uuidString, settings: UserDefaults, projects: Set<UUID> = []) {
        self.id = id
        var suite: String?
        if id != Self.firstID {
            suite = "com.yannickpulver.slides.profile.\(id)"
            #if DEBUG
                if AppModel.isTestRun { suite = "com.yannickpulver.slides.test.\(id)" }
            #endif
        }
        self.suite = suite
        defaults = suite.flatMap(UserDefaults.init(suiteName:)) ?? settings
        instagram = Instagram(defaults: defaults)
        plan = GridPlan(defaults: defaults, instagram: instagram, projects: projects)
    }

    var name: String { instagram.account.map { "@\($0.username)" } ?? "Instagram" }

    /// Signs out and forgets everything about the account. Its grid stays in Gridline.
    func erase() {
        instagram.erase()
        plan.erase()
        if let suite { defaults.removePersistentDomain(forName: suite) }
    }
}
