import AVFoundation
import CryptoKit
import VideoToolbox

/// How a file's picture is stored, so copies Director makes keep its range of light.
struct Tone: Hashable, Sendable {
    /// The transfer function of HDR footage. Nil for ordinary footage.
    var hdr: String?
    static func of(_ t: AVAssetTrack) async -> Tone {
        guard let f = try? await t.load(.formatDescriptions).first, let x = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String else { return Tone() }
        return Tone(hdr: x == AVVideoTransferFunction_ITU_R_2100_HLG || x == AVVideoTransferFunction_SMPTE_ST_2084_PQ ? x : nil)
    }
    /// Reads 8 or 10 bits a colour, whichever the footage has.
    var pixels: OSType { hdr == nil ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange }
    /// Settings for a high-quality copy.
    func copy(_ w: Int, _ h: Int, quality: Double = 0.85) -> [String: Any] {
        var c: [String: Any] = [AVVideoQualityKey: quality], o: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h]
        if let hdr {
            c[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
            o[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: hdr, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
        }
        o[AVVideoCompressionPropertiesKey] = c; return o
    }
}
