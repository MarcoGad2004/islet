import Foundation
import ObjectiveC

/// macOS's own charge limit (System Settings > Battery > Charge Limit), through PowerUI's `PowerUISmartChargeClient`
/// (RESEARCH.md "Charging rules", spike 2026-12-02). macOS 27 took away the SMC's charging keys (CHTE, CH0B/CH0C,
/// BCLM), so this is the one way left to hold the battery lower, and it is macOS's own: the limit Charging rules sets
/// is the one Battery settings shows.
///
/// The client must be made with `initWithClientName:`; a plain `init` has no connection to PowerUI's service and every
/// answer is 0. Reading and setting need no password or entitlement (tested on macOS 27.2.1, M4 Pro). macOS only takes
/// the limits it offers (80, 85, 90, 95 and 100; 100 means no limit). Every call is a short synchronous XPC call.
enum MacChargeLimit {
    /// The client, or nil when this Mac has no PowerUI or no such class.
    nonisolated(unsafe) private static let client: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_LAZY) != nil,
              let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type else { return nil }
        let initSel = NSSelectorFromString("initWithClientName:")
        guard cls.instancesRespond(to: initSel),
              let allocated = (cls as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else { return nil }
        // Kept for the app's life. `alloc` and `init` hand back owned objects that are never released here, which only
        // leaks the one client; balancing them by hand through `perform` would risk releasing it twice.
        return allocated.perform(initSel, with: "com.marcogad.islet" as NSString)?.takeUnretainedValue() as? NSObject
    }()

    private typealias BoolGetter = @convention(c) (AnyObject, Selector) -> Bool
    private typealias ByteWithError = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer?) -> UInt8
    private typealias WordWithError = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer?) -> UInt64
    private typealias SetByte = @convention(c) (AnyObject, Selector, UInt8, UnsafeMutableRawPointer?) -> Bool
    private typealias Action = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer?) -> Bool

    private static func method<T>(_ name: String, as type: T.Type) -> (NSObject, Selector, T)? {
        guard let client else { return nil }
        let sel = NSSelectorFromString(name)
        guard client.responds(to: sel), let imp = client.method(for: sel) else { return nil }
        return (client, sel, unsafeBitCast(imp, to: type))
    }

    /// This Mac has a charge limit macOS can keep to.
    static var isSupported: Bool {
        guard let (c, s, f) = method("isMCLSupported", as: BoolGetter.self) else { return false }
        return f(c, s)
    }

    /// The limit macOS keeps to now: 100 when the limit is off. Nil when it can't be read.
    static func current() -> Int? {
        guard let (c, s, f) = method("getMCLLimitWithError:", as: ByteWithError.self) else { return nil }
        let limit = Int(f(c, s, nil))
        guard limit > 0 else { return nil }
        if let (ec, es, enabled) = method("isMCLCurrentlyEnabled:", as: WordWithError.self), enabled(ec, es, nil) == 0 {
            return 100
        }
        return limit
    }

    /// The limits macOS offers, lowest first. Falls back to what macOS 27 offers.
    static func available() -> [Int] {
        guard let client else { return fallback }
        let sel = NSSelectorFromString("availableChargeLimitsWithError:")
        guard client.responds(to: sel),
              let list = client.perform(sel, with: nil)?.takeUnretainedValue() as? [NSNumber] else { return fallback }
        let limits = list.map(\.intValue).filter { $0 > 0 && $0 <= 100 }.sorted()
        return limits.isEmpty ? fallback : limits
    }

    static let fallback = [80, 85, 90, 95, 100]

    /// The nearest limit macOS offers to `limit`.
    static func nearest(_ limit: Int, in offered: [Int] = available()) -> Int {
        offered.min { abs($0 - limit) < abs($1 - limit) } ?? limit
    }

    /// Sets macOS's limit (one it offers; 100 turns the limit off). True when macOS took it.
    @discardableResult
    static func set(_ limit: Int) -> Bool {
        let limit = nearest(limit)
        if limit < 100, let (ec, es, enabled) = method("isMCLCurrentlyEnabled:", as: WordWithError.self),
           enabled(ec, es, nil) == 0, let (c, s, enable) = method("enableMCL:", as: Action.self) {
            _ = enable(c, s, nil)
        }
        guard let (c, s, f) = method("setMCLLimit:error:", as: SetByte.self) else { return false }
        return f(c, s, UInt8(limit), nil)
    }
}
