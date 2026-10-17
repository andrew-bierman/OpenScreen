import CastCore
import GoogleCastDynamic

enum GoogleCastMedia {
    enum ValidationError: Error { case privateSource, unsupportedFormat }

    static func information(for candidate: MediaCandidate) throws -> GCKMediaInformation {
        guard !candidate.isPrivate else { throw ValidationError.privateSource }
        guard candidate.kind == .hls || candidate.kind == .progressive else {
            throw ValidationError.unsupportedFormat
        }
        let builder = GCKMediaInformationBuilder(contentURL: candidate.url)
        builder.contentType = candidate.kind == .hls ? "application/x-mpegURL" : "video/mp4"
        builder.streamType = candidate.kind == .hls ? .unknown : .buffered
        let metadata = GCKMediaMetadata(metadataType: .generic)
        metadata.setString("OpenScreen video", forKey: kGCKMetadataKeyTitle)
        builder.metadata = metadata
        return builder.build()
    }
}
