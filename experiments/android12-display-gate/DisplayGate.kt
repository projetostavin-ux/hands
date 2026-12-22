package prototype.displaygate

/** Pure policy model; Android framework objects are intentionally not referenced. */
data class DisplayRecord(
    val displayId: Int,
    val type: Int,
    val uniqueId: String?,
    val widthPx: Int,
    val heightPx: Int,
    val state: Int,
)

data class ExplicitChoice(
    val uniqueId: String?,
    val widthPx: Int,
    val heightPx: Int,
)

data class DisplayTarget(
    val displayId: Int,
    val type: Int,
    val uniqueId: String,
    val widthPx: Int,
    val heightPx: Int,
)

data class GateResult(
    val allowed: Boolean,
    val targetRecord: DisplayRecord? = null,
    val reason: String,
)

data class SelectionResult(
    val target: DisplayTarget? = null,
    val reason: String,
)

/** Android Display.TYPE_VIRTUAL and Display.STATE_ON values (Android 12). */
object DisplayGate {
    const val TYPE_VIRTUAL = 5
    const val STATE_ON = 2

    /** Requires a caller-supplied explicit choice; there is deliberately no default display. */
    fun selectInitially(records: List<DisplayRecord>, choice: ExplicitChoice?): SelectionResult {
        if (choice == null) return SelectionResult(reason = "explicit selection required")
        val uid = choice.uniqueId?.takeIf { it.isNotBlank() }
            ?: return SelectionResult(reason = "uniqueId missing")
        if (choice.widthPx <= 0 || choice.heightPx <= 0) {
            return SelectionResult(reason = "selected dimensions invalid")
        }
        val inventoryProblem = validateInventory(records)
        if (inventoryProblem != null) return SelectionResult(reason = inventoryProblem)

        val matches = records.filter {
            it.uniqueId == uid && it.widthPx == choice.widthPx && it.heightPx == choice.heightPx
        }
        if (matches.size != 1) return SelectionResult(reason = "choice is absent or ambiguous")
        val record = matches.single()
        val problem = validateRecord(record)
        if (problem != null) return SelectionResult(reason = problem)

        return SelectionResult(
            target = DisplayTarget(record.displayId, record.type, uid, record.widthPx, record.heightPx),
            reason = "selected explicitly",
        )
    }

    /** Call with a fresh full display inventory before every operation; never resolves to id 0. */
    fun validateForOperation(target: DisplayTarget, freshRecords: List<DisplayRecord>): GateResult {
        if (target.displayId <= 0) return GateResult(false, reason = "target id must be > 0")
        if (target.type != TYPE_VIRTUAL) return GateResult(false, reason = "target is not virtual")
        if (target.uniqueId.isBlank()) return GateResult(false, reason = "target uniqueId missing")
        if (target.widthPx <= 0 || target.heightPx <= 0) {
            return GateResult(false, reason = "pinned dimensions invalid")
        }
        val inventoryProblem = validateInventory(freshRecords)
        if (inventoryProblem != null) return GateResult(false, reason = inventoryProblem)

        // Bind to the original id; do not silently follow the uniqueId to another display id.
        val byId = freshRecords.filter { it.displayId == target.displayId }
        if (byId.size != 1) return GateResult(false, reason = "selected display removed or ambiguous")
        val current = byId.single()
        val problem = validateRecord(current)
        if (problem != null) return GateResult(false, reason = problem)
        if (current.type != target.type || current.uniqueId != target.uniqueId) {
            return GateResult(false, reason = "display identity diverged")
        }
        if (current.widthPx != target.widthPx || current.heightPx != target.heightPx) {
            return GateResult(false, reason = "dimensions changed; explicit reselection required")
        }
        return GateResult(true, current, "validated")
    }

    private fun validateRecord(record: DisplayRecord): String? {
        if (record.displayId <= 0) return "display id must be > 0"
        if (record.type != TYPE_VIRTUAL) return "display is not virtual"
        if (record.uniqueId.isNullOrBlank()) return "display uniqueId missing"
        if (record.widthPx <= 0 || record.heightPx <= 0) return "display dimensions invalid"
        if (record.state != STATE_ON) return "display is not in ON state"
        return null
    }

    /** Reject corrupted/ambiguous inventories rather than guessing which record is authoritative. */
    private fun validateInventory(records: List<DisplayRecord>): String? {
        if (records.map { it.displayId }.toSet().size != records.size) return "duplicate display id"
        val ids = records.mapNotNull { it.uniqueId?.takeIf(String::isNotBlank) }
        if (ids.toSet().size != ids.size) return "duplicate uniqueId"
        return null
    }
}
