import AppKit
import SwiftUI

/// A Bluetooth accessory's battery running low (2.0): the AirPods case card's size and layout, with the device's
/// symbol, its charge in red and "Low Battery" under it.
struct AccessoryAlertView: View {
    let store: IslandStore
    let alert: AccessoryAlert

    var body: some View {
        let nh = store.geometry?.height ?? 34
        VStack(spacing: 0) {
            Text(alert.name)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.isletSecondary)
                .lineLimit(1).padding(.horizontal, 20)
                .padding(.top, 8)
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(Color.isletText).frame(height: 44)
                Text("\(alert.percent)%").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(Color.isletRedText)
                Text("Low Battery").font(.system(size: 11)).foregroundStyle(Color.isletTertiary)
            }
            .padding(.top, 6)
        }
        .frame(width: CGFloat(IslandLayout.earbudsCardWidth), height: CGFloat(IslandLayout.earbudsCardHeight), alignment: .top)
        .padding(.top, nh)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(alert.name) battery low, \(alert.percent) percent")
    }

    /// The device's symbol, or a generic one if this macOS lacks it.
    private var symbol: String {
        NSImage(systemSymbolName: alert.symbol, accessibilityDescription: nil) != nil ? alert.symbol : "battery.25percent"
    }
}
