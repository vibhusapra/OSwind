import Foundation

/// Indices refer to the unchanged source array; no OCR text or geometry is invented.
public struct OCRRegionHighlights: Equatable, Sendable {
    public let indices: [Int]
    public let matchedCount: Int
    public let inspectedCount: Int
    public let scanLimited: Bool
    public let displayLimited: Bool
    public let hasQueryTerms: Bool
    public let all: Bool
    public let cancelled: Bool

    public static let maximumInspectedRegions = 4096
    public static let maximumDrawnRegions = 256
    public static let maximumRegionUTF16 = 8192
    public static let maximumTotalUTF16 = 1_048_576
}
