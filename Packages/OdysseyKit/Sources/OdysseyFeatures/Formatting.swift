import Foundation
import OdysseyCore

/// Typography of numbers: thin spaces for grouping, caps units, no locale surprises.
public enum Fmt {
    static let thinSpace = "\u{2009}"
    static let auLy = 1.581_25e-5
    static let kmLy = 1 / 9.460_730_472_580_8e12

    /// 1344 → "1 344".
    public static func grouped(_ n: Int) -> String {
        let digits = String(abs(n))
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { out += thinSpace }
            out.append(ch)
        }
        return n < 0 ? "−" + out : out
    }

    /// Distance from Earth: km for the Moon, AU inside the heliosphere, then LY / MLY / GLY.
    public static func distance(_ ly: Double) -> String {
        guard ly.isFinite, ly > 0 else { return "—" }
        if ly < 1e-6 { return "\(grouped(Int((ly / kmLy).rounded()))) KM" }
        if ly < 0.05 {
            let au = ly / auLy
            return au < 10 ? String(format: "%.2f AU", au) : "\(grouped(Int(au.rounded()))) AU"
        }
        if ly < 10 { return String(format: "%.2f LY", ly) }
        if ly < 100 { return String(format: "%.1f LY", ly) }
        if ly < 1e6 { return "\(grouped(Int(ly.rounded()))) LY" }
        if ly < 1e9 { return String(format: ly < 1e7 ? "%.2f MLY" : "%.0f MLY", ly / 1e6) }
        return String(format: "%.1f GLY", ly / 1e9)
    }

    /// "4H 05M", "25M", "0M".
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.down)) / 60
        let h = total / 60, m = total % 60
        return h > 0 ? "\(grouped(h))H \(String(format: "%02d", m))M" : "\(m)M"
    }

    /// "03:12:40" (hours grow past two digits on long journeys).
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds).rounded(.down))
        return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }

    /// "2026.12.01" in the user's calendar day.
    public static func date(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d.%02d.%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func roman(_ slot: Int) -> String {
        switch slot {
        case 0: "I"
        case 1: "II"
        case 2: "III"
        default: String(slot + 1)
        }
    }

    public static func tierWord(_ t: Tier) -> String {
        switch t {
        case .sprint: "SPRINT"
        case .expedition: "EXPEDITION"
        case .odyssey: "ODYSSEY"
        }
    }

    public static func outcomeWord(_ o: JourneyOutcome) -> String {
        switch o {
        case .completed: "ARRIVED"
        case .docked: "DOCKED"
        case .returned: "RETURNED"
        }
    }
}
