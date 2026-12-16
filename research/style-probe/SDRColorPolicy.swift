import AVFoundation
import CoreVideo
import CoreGraphics

/// Probe policies only. A drawing color space and the buffer/movie tags form one contract.
/// Do not select the drawing space by its display name alone.
enum SDRColorPolicy: String, CaseIterable {
    case legacyITU709
    case matched709
    case taggedSRGB
    case mismatchedSRGB709

    enum Failure: Error { case unavailableColorSpace }

    var cvTransfer: CFString {
        self == .taggedSRGB ? kCVImageBufferTransferFunction_sRGB : kCVImageBufferTransferFunction_ITU_R_709_2
    }

    var avTransfer: String {
        // AVVideoTransferFunction_IEC_sRGB starts at iOS 18. Probe it only there.
        if self == .taggedSRGB, #available(iOS 18.0, *) { return AVVideoTransferFunction_IEC_sRGB }
        return AVVideoTransferFunction_ITU_R_709_2
    }

    var attachments: [String: Any] {
        [kCVImageBufferColorPrimariesKey as String: kCVImageBufferColorPrimaries_ITU_R_709_2,
         kCVImageBufferTransferFunctionKey as String: cvTransfer,
         kCVImageBufferYCbCrMatrixKey as String: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
    }

    var videoProperties: [String: Any] {
        [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
         AVVideoTransferFunctionKey: avTransfer,
         AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    }

    func drawingSpace() throws -> CGColorSpace {
        switch self {
        case .legacyITU709:
            guard let space = CGColorSpace(name: CGColorSpace.itur_709) else { throw Failure.unavailableColorSpace }
            return space
        case .matched709:
            guard let space = CVImageBufferCreateColorSpaceFromAttachments(attachments as CFDictionary)?.takeRetainedValue() else {
                throw Failure.unavailableColorSpace
            }
            return space
        case .taggedSRGB, .mismatchedSRGB709:
            guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure.unavailableColorSpace }
            return space
        }
    }

    func attach(to buffer: CVPixelBuffer) {
        for (key, value) in attachments {
            CVBufferSetAttachment(buffer, key as CFString, value as CFTypeRef, .shouldPropagate)
        }
    }
}
