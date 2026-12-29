package id.ekyc.sdk.core

/**
 * Orders active liveness capture frames (`neutral` followed by each challenged step)
 * with strictly monotonic millisecond timestamps.
 */
class ChallengeStateMachine(
    steps: List<ChallengeStep>,
    private val clockMs: () -> Long = { System.currentTimeMillis() },
) {
    private val sequence: List<FrameStep> =
        listOf(FrameStep.NEUTRAL) + steps.map { FrameStep.fromChallengeStep(it) }
    private val startMs: Long = clockMs()
    private var lastTsMs: Long = -1L
    private val frames = ArrayList<CapturedSelfieFrame>()

    val totalSteps: Int get() = sequence.size

    val currentIndex: Int get() = frames.size

    val isComplete: Boolean get() = frames.size >= sequence.size

    fun currentStep(): FrameStep? = sequence.getOrNull(frames.size)

    fun recordFrame(jpegBytes: ByteArray): CapturedSelfieFrame {
        val step = currentStep()
            ?: throw IllegalStateException("Challenge sequence already complete")
        val rawElapsed = (clockMs() - startMs).coerceAtLeast(0L)
        val monotonicTs = if (rawElapsed <= lastTsMs) lastTsMs + 1L else rawElapsed
        lastTsMs = monotonicTs

        val item = CapturedSelfieFrame(
            bytes = jpegBytes,
            meta = FrameMetaItem(
                index = frames.size,
                tsMs = monotonicTs,
                step = step,
            ),
        )
        frames.add(item)
        return item
    }

    fun collectedFrames(): List<CapturedSelfieFrame> = frames.toList()
}
