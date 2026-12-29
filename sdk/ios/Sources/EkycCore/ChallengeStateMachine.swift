import Foundation

/// Orders active liveness capture frames (`neutral` followed by each challenged step)
/// with strictly monotonic millisecond timestamps.
public final class ChallengeStateMachine {
    private let sequence: [FrameStep]
    private let clockMs: () -> Int64
    private let startMs: Int64
    private var lastTsMs: Int64 = -1
    private var frames = [CapturedSelfieFrame]()

    public init(
        steps: [ChallengeStep],
        clockMs: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000.0) }
    ) {
        self.sequence = [.neutral] + steps.map { FrameStep.from(challengeStep: $0) }
        self.clockMs = clockMs
        self.startMs = clockMs()
    }

    public var totalSteps: Int { sequence.count }
    public var currentIndex: Int { frames.count }
    public var isComplete: Bool { frames.count >= sequence.count }

    public func currentStep() -> FrameStep? {
        guard frames.count < sequence.count else { return nil }
        return sequence[frames.count]
    }

    @discardableResult
    public func recordFrame(_ jpegBytes: Data) -> CapturedSelfieFrame {
        precondition(frames.count < sequence.count, "Challenge sequence already complete")
        let step = sequence[frames.count]
        let rawElapsed = max(0, clockMs() - startMs)
        let monotonicTs = rawElapsed <= lastTsMs ? lastTsMs + 1 : rawElapsed
        lastTsMs = monotonicTs

        let item = CapturedSelfieFrame(
            bytes: jpegBytes,
            meta: FrameMetaItem(index: frames.count, tsMs: monotonicTs, step: step)
        )
        frames.append(item)
        return item
    }

    public func collectedFrames() -> [CapturedSelfieFrame] {
        frames
    }
}
