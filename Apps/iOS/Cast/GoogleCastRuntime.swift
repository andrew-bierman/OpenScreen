import GoogleCastDynamic

@MainActor
enum GoogleCastRuntime {
    private static var configured = false

    static func makeOptions() -> GCKCastOptions {
        let criteria = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
        let options = GCKCastOptions(discoveryCriteria: criteria)
        options.disableAnalyticsLogging = true
        options.startDiscoveryAfterFirstTapOnCastButton = true
        options.suspendSessionsWhenBackgrounded = true
        return options
    }

    static func configure() {
        guard !configured else { return }
        let logger = GCKLogger.sharedInstance()
        logger.loggingEnabled = false
        logger.fileLoggingEnabled = false
        logger.consoleLoggingEnabled = false
        GCKCastContext.setSharedInstanceWith(makeOptions())
        GCKCastContext.sharedInstance().useDefaultExpandedMediaControls = true
        configured = true
    }
}
