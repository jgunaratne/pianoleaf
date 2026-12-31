import OSLog

extension Logger {
    /// Problems the person cannot do anything about, for whoever is debugging. The rest go to `Alerts`.
    static let app = Logger(subsystem: "com.gunaratne.pianoleaf", category: "app")
}
