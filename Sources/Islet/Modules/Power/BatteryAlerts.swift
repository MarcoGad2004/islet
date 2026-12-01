import Foundation

/// The battery alerts that can be turned off in Settings > Battery (2.0). Both are on unless turned off.
enum BatteryAlerts {
    /// The Mac's own battery at 20% and 10% (with Turn On Low Power at 20%).
    static let lowKey = "lowBatteryAlert"
    /// AirPods, mice, keyboards and other Bluetooth accessories at 20% and 10%.
    static let accessoriesKey = "accessoryBatteryAlerts"

    static var lowOn: Bool { UserDefaults.standard.object(forKey: lowKey) as? Bool ?? true }
    static var accessoriesOn: Bool { UserDefaults.standard.object(forKey: accessoriesKey) as? Bool ?? true }
}
