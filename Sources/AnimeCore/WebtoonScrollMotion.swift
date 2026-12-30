import Foundation

/// Where a zoomed page comes to rest at its normal size.
public enum WebtoonZoom {
    /// The top of the screen once zoomed out, with the middle of what shows now
    /// kept in the middle, within a strip `height` high. All in page points.
    public static func restingTop(top: Double, viewport: Double, scale: Double, height: Double) -> Double {
        let middle = top + viewport / max(1, scale) / 2
        return max(0, min(middle - viewport / 2, height - viewport))
    }
}

/// Keeps fractional motion when a scroll view rounds its position to pixels.
public struct WebtoonScrollMotion {
    private var previousTime: Double?
    private var target: Double?
    public init() {}
    public mutating func reset() { previousTime = nil; target = nil }
    public mutating func next(timestamp: Double, offset: Double, speed: Double, maximum: Double) -> Double {
        let elapsed = previousTime.map { min(0.25, max(0, timestamp - $0)) } ?? 0
        previousTime = timestamp
        if target == nil || abs((target ?? offset) - offset) > 1 { target = offset }
        let next = min(maximum, max(0, (target ?? offset) + elapsed * speed))
        target = next
        return next
    }
}
