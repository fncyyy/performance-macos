import Foundation

/// One plain sentence about how the Mac is doing.
public struct Headline: Equatable, Sendable {
    public enum Tone: Sendable { case calm, busy, strained }

    public var title: String
    public var detail: String
    public var tone: Tone

    public init(_ activity: Activity) {
        let system = activity.system
        let busiest = activity.busiest(1).first
        let largest = activity.largest(1).first

        if system.thermal >= .serious {
            title = "Your Mac is hot and slowing down"
            detail = busiest.map { "\($0.name) is working the hardest" } ?? "Heat is limiting its speed"
            tone = .strained
        } else if system.pressure > .normal {
            title = system.pressure == .critical ? "Your Mac is out of memory" : "Memory is running low"
            detail = largest.map { "\($0.name) is using the most" } ?? "Closing apps will help"
            tone = .strained
        } else if system.cpu >= 0.7 {
            if let busiest, busiest.cpu >= system.cpu / 2 {
                title = "\(busiest.name) is keeping your Mac busy"
                detail = "It's using \(Self.percent(busiest.cpu)) of the processor"
            } else {
                title = "Several apps are busy at once"
                detail = "Together they're using \(Self.percent(system.cpu)) of the processor"
            }
            tone = .busy
        } else if let busiest, busiest.identity != .kernel, busiest.cpu * Double(system.cores) >= 0.9 {
            title = "\(busiest.name) is working"
            detail = system.cpu < 0.4
                ? "Your Mac has plenty of room to spare"
                : "It's using \(Self.percent(busiest.cpu)) of the processor"
            tone = .calm
        } else {
            title = "All quiet"
            detail = "Nothing is working hard right now"
            tone = .calm
        }
    }

    public static func percent(_ share: Double) -> String {
        let value = share * 100
        if value <= 0 { return "0%" }
        if value < 0.1 { return "<0.1%" }
        return value < 9.95 ? String(format: "%.1f%%", value) : String(format: "%.0f%%", value)
    }
}
