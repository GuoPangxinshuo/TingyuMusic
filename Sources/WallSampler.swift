import Foundation
import CoreGraphics

// Resample only the displayed position. WallMotion owns the accumulated
// deltas, native momentum and the final landing point.
struct WallSampler {
    private struct Point {
        let center: CGPoint
        let time: TimeInterval
    }

    // One 60 Hz input period covers the slowest regular trackpad stream.
    // Keep this in seconds, even when the low-power display runs at 30 Hz.
    private static let delay: TimeInterval = 1.0 / 60.0
    private var history = [Point]()
    private var lastTick: TimeInterval?
    private(set) var active = false

    mutating func reset() {
        history.removeAll(keepingCapacity: true)
        lastTick = nil
        active = false
    }

    mutating func push(_ center: CGPoint, at time: TimeInterval, plan: WallPlan) {
        guard center.x.isFinite, center.y.isFinite, time.isFinite else {
            reset()
            return
        }

        // Coalesced deltas have already been summed into center. Retain the
        // last position at a given timestamp, never a zero-length segment.
        if history.last?.time == time { history.removeLast() }
        if let previous = history.last {
            let dt = time - previous.time
            if dt < 0 || dt > 3 * Self.delay {
                reset()
            } else if history.count >= 2 {
                let a = plan.difference(previous.center, history[history.count - 2].center)
                let b = plan.difference(center, previous.center)
                // A real reversal cancels any pending forward travel.
                if a.x * b.x + a.y * b.y < 0 { reset() }
            }
        }
        // Bound work even if the input queue drains in one burst.
        if history.count == 8 { history.removeFirst() }
        history.append(Point(center: center, time: time))
        active = true
    }

    mutating func sample(at time: TimeInterval, plan: WallPlan) -> CGPoint? {
        guard active, let latest = history.last else { return nil }
        if !time.isFinite || time < (lastTick ?? time) || latest.time > time + Self.delay {
            reset()
            return latest.center
        }
        lastTick = time
        let target = time - Self.delay
        // Never extrapolate. On first contact, after a stalled frame or
        // once caught up, publish the exact input and stop requesting ticks.
        // A sub-microsecond rounding error must not buy another frame.
        guard history.count > 1, latest.time - target > 0.000_000_1 else {
            active = false
            return latest.center
        }

        var next = latest
        for point in history.dropLast().reversed() {
            if point.time <= target {
                let fraction = CGFloat((target - point.time) / (next.time - point.time))
                let d = plan.difference(next.center, point.center)
                return plan.normalized(CGPoint(x: point.center.x + d.x * fraction,
                                               y: point.center.y + d.y * fraction))
            }
            next = point
        }
        return next.center
    }
}
