package com.redcloudtiming.instrumentpractice

import kotlin.math.min

/** Advances a bar on the playback thread, keeping the current beat's timing intact. */
internal class MetronomeClock(initial: Pattern, startAt: Long) {
    data class Ramp(
        val id: Int,
        val startBpm: Int,
        val targetBpm: Int,
        val stepBpm: Int,
        val barsPerStep: Int
    )

    data class Pattern(
        val session: Int,
        val bpm: Int,
        val roles: List<List<String>>,
        val style: String,
        val vibrate: Boolean,
        val ramp: Ramp?
    )

    data class Tick(val beat: Int, val subdivision: Int, val bpm: Int, val rampId: Int?, val role: String)

    var pattern = initial
    var nextAt = startAt.toDouble()
        private set

    private var beat = -1
    private var subdivision = 0
    private var beatRoles = emptyList<String>()
    private var bpm = initial.bpm
    private var ramp: Ramp? = null
    private var completedBars = 0

    fun advance(now: Long): Tick {
        if (subdivision + 1 < beatRoles.size) {
            subdivision++
            val updatedRoles = pattern.roles.getOrNull(beat)
            if (updatedRoles != null && updatedRoles.size == beatRoles.size) {
                beatRoles = updatedRoles
            }
        } else {
            beat = if (beat + 1 < pattern.roles.size) beat + 1 else 0
            subdivision = 0
            beatRoles = pattern.roles[beat]
            applyTempoAtBeat()
        }

        val delay = 60000.0 / bpm / beatRoles.size
        nextAt += delay
        if (nextAt <= now) nextAt = now + delay
        return Tick(beat + 1, subdivision, bpm, ramp?.id, beatRoles[subdivision])
    }

    private fun applyTempoAtBeat() {
        val requested = pattern.ramp
        if (requested == null) {
            ramp = null
            bpm = pattern.bpm
            return
        }
        if (beat != 0) return

        if (requested != ramp) {
            ramp = requested
            completedBars = 0
            bpm = requested.startBpm
        } else if (bpm < requested.targetBpm) {
            completedBars++
            if (completedBars >= requested.barsPerStep) {
                bpm = min(bpm + requested.stepBpm, requested.targetBpm)
                completedBars = 0
            }
        }
    }
}
