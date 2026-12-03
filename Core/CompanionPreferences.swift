import Foundation

@MainActor
final class CompanionPreferences: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var showRoutineActionResults: Bool {
        didSet {
            defaults.set(showRoutineActionResults, forKey: Keys.showRoutineActionResults)
        }
    }

    init() {
        showRoutineActionResults = defaults.object(forKey: Keys.showRoutineActionResults) as? Bool ?? false
    }

    private enum Keys {
        static let showRoutineActionResults = "stla.showRoutineActionResults"
    }
}
