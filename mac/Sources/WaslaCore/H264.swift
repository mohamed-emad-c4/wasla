import Foundation
import CoreMedia

/// Turns the encoder's Annex B stream into sample buffers that AVFoundation can decode and show.
public struct H264Samples {
    private var format: CMVideoFormatDescription?
    public init() {}

    /// The NAL units between start codes.
    public static func units(_ data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var starts: [(code: Int, unit: Int)] = [], i = 0
        while i + 2 < bytes.count {
            if bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 1 {
                starts.append((i > 0 && bytes[i - 1] == 0 ? i - 1 : i, i + 3)); i += 3
            } else { i += 1 }
        }
        return starts.indices.compactMap { n in
            let end = n + 1 < starts.count ? starts[n + 1].code : bytes.count
            return end > starts[n].unit ? Data(bytes[starts[n].unit..<end]) : nil
        }
    }

    /// The config packet: SPS and PPS.
    public mutating func configure(_ data: Data) {
        let units = Self.units(data)
        guard let sps = units.first(where: { $0.first! & 0x1f == 7 }), let pps = units.first(where: { $0.first! & 0x1f == 8 }) else { return }
        var description: CMVideoFormatDescription?
        sps.withUnsafeBytes { s in
            pps.withUnsafeBytes { p in
                let sets = [s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!]
                CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: 2, parameterSetPointers: sets,
                    parameterSetSizes: [sps.count, pps.count], nalUnitHeaderLength: 4, formatDescriptionOut: &description)
            }
        }
        format = description
    }

    public func sample(_ data: Data, time: Int64) -> CMSampleBuffer? {
        guard let format else { return nil }
        var frame = Data()
        for unit in Self.units(data) where ![7, 8].contains(unit.first! & 0x1f) {
            withUnsafeBytes(of: UInt32(unit.count).bigEndian) { frame.append(contentsOf: $0) }
            frame.append(unit)
        }
        guard !frame.isEmpty else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: frame.count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: frame.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block,
            frame.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: frame.count) }) == noErr
        else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: time, timescale: 1_000_000), decodeTimeStamp: .invalid)
        var size = frame.count
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return nil }
        // Shown as it arrives: this is live video, not a film with a clock.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}
