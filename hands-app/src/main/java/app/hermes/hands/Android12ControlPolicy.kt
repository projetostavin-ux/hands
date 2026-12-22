package app.hermes.hands

/** Conservative runtime boundary: Android 12 gets status and explicit shutdown only. */
internal object Android12ControlPolicy {
    const val BLOCK_CODE = "android12_control_disabled"
    const val BLOCK_MESSAGE = "Remote control and screen operations are disabled on Android 12 in this experimental build."

    private val SAFE_REMOTE_ACTIONS = setOf(
        "device.status",
        "device.agent_screen.status",
        "device.client.revoke_self",
        "device.disarm",
        "device.agent_screen.stop",
    )

    fun isAndroid12(sdk: Int): Boolean = sdk == 31 || sdk == 32

    /** A non-null reason means the command must be rejected before dispatch or side effects. */
    fun remoteBlockReason(sdk: Int, action: String): String? =
        if (isAndroid12(sdk) && action !in SAFE_REMOTE_ACTIONS) BLOCK_CODE else null

    fun blocksScreenOperations(sdk: Int): Boolean = isAndroid12(sdk)
}
