import CoreGraphics
import Foundation
import zlib

// Encode one PNG from small, top-to-bottom layout fragments.
// Each chunk continues the same zlib stream. No full-height bitmap is allocated.
actor LongImage {
  enum Failure: Error { case encoding }
  private var stream = z_stream()
  private var output = Data([137, 80, 78, 71, 13, 10, 26, 10])
  private let scale: Int
  private let height: Int
  private var written = 0
  private var pending = Data()

  init(height: Int) {
    self.height = height
    scale = height <= 8000 ? 2 : 1
  }

  deinit { deflateEnd(&stream) }

  private func chunk(_ name: String, _ data: Data) {
    func integer(_ value: Int) {
      withUnsafeBytes(of: UInt32(value).bigEndian) { output.append(contentsOf: $0) }
    }
    integer(data.count)
    let start = output.count
    output.append(contentsOf: name.utf8)
    output.append(data)
    let crc = output.withUnsafeBytes { bytes in
      crc32(0, bytes.bindMemory(to: Bytef.self).baseAddress! + start, uInt(data.count + 4))
    }
    integer(Int(crc))
  }

  private let painter = PagePainter()

  func append(_ page: String) throws -> Int {
    try autoreleasepool {
      var bitmap: CGContext?
      let rows = try painter.paint(page, isPDF: false) { rows in
        let context = try self.canvas(rows: rows)
        context.translateBy(x: 0, y: CGFloat(rows))
        bitmap = context
        return context
      }
      guard let bitmap else { throw Failure.encoding }
      try encode(bitmap, rows: rows)
      return written
    }
  }

  private func canvas(rows: Int) throws -> CGContext {
    let width = 800 * scale
    if written == 0 {
      guard deflateInit_(&stream, 4, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
      else { throw Failure.encoding }
      var header = Data()
      for value in [width, height * scale] {
        withUnsafeBytes(of: UInt32(value).bigEndian) { header.append(contentsOf: $0) }
      }
      header.append(contentsOf: [8, 6, 0, 0, 0])  // RGBA, 8 bits per channel
      chunk("IHDR", header)
    }
    let stride = width * 4
    guard
      let canvas = CGContext(
        data: nil, width: width, height: rows * scale,
        bitsPerComponent: 8, bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw Failure.encoding }
    canvas.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    canvas.setFillColor(gray: 1, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: 800, height: rows))
    return canvas
  }

  private func encode(_ canvas: CGContext, rows: Int) throws {
    guard let pixels = canvas.data else { throw Failure.encoding }
    let stride = canvas.bytesPerRow
    defer { withExtendedLifetime(canvas) {} }

    let tile = ImageStrips.rows(width: canvas.width)
    let capacity = tile * (stride + 1)
    var start = 0
    while start < rows * scale {
      try Task.checkCancellation()
      let count = min((capacity - pending.count) / (stride + 1), rows * scale - start)
      let offset = pending.count
      pending.count += count * (stride + 1)
      pending.withUnsafeMutableBytes { bytes in
        for y in 0..<count {
          // PNG filter byte 0 precedes each scanline.
          memcpy(
            bytes.baseAddress! + offset + y * (stride + 1) + 1,
            pixels + (start + y) * stride, stride)
        }
      }
      start += count
      let last = written + rows == height && start == rows * scale
      if last || pending.count == capacity { try flush(last: last) }
    }
    written += rows
  }

  // One standard PNG stream. Each IDAT ends on a whole scanline and
  // resets the deflate dictionary so previews can jump to any strip.
  private func flush(last: Bool) throws {
    let capacity = Int(deflateBound(&stream, uLong(pending.count))) + 64
    var block = Data(count: capacity)
    let status = pending.withUnsafeMutableBytes { bytes in
      stream.next_in = bytes.bindMemory(to: Bytef.self).baseAddress
      stream.avail_in = uInt(bytes.count)
      defer { stream.next_in = nil }
      return block.withUnsafeMutableBytes { dest in
        stream.next_out = dest.bindMemory(to: Bytef.self).baseAddress
        stream.avail_out = uInt(capacity)
        defer { stream.next_out = nil }
        return deflate(&stream, last ? Z_FINISH : Z_FULL_FLUSH)
      }
    }
    guard status == (last ? Z_STREAM_END : Z_OK), stream.avail_in == 0, stream.avail_out > 0
    else { throw Failure.encoding }
    pending.removeAll(keepingCapacity: true)
    block.count -= Int(stream.avail_out)
    chunk("IDAT", block)
    if last { chunk("IEND", Data()) }
  }

  func result() throws -> Data {
    try Task.checkCancellation()
    guard written == height else { throw Failure.encoding }
    return output
  }
}

// Only for the in-memory PNG produced above, never for opening arbitrary files.
// Keep byte ranges, not copies of the compressed data or offscreen bitmaps.
struct ImageStrips {
  private let bytes: Data
  private let chunks: [Range<Int>]
  let width, height: Int
  let rowsPerStrip: Int
  static func rows(width: Int) -> Int { 512 * 800 / width }

  init?(_ bytes: Data) {
    guard bytes.count >= 45 else { return nil }
    func integer(_ offset: Int) -> Int {
      bytes.withUnsafeBytes {
        Int(UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
      }
    }
    width = integer(16)
    height = integer(20)
    guard width == 800 || width == 1600, (1...250_000).contains(height) else { return nil }
    rowsPerStrip = Self.rows(width: width)
    var offset = 33  // signature and IHDR
    var ranges = [Range<Int>]()
    while offset <= bytes.count - 12, integer(offset + 4) == 0x4944_4154 {  // IDAT
      let length = integer(offset)
      guard length > 0, length <= bytes.count - offset - 12 else { return nil }
      ranges.append((offset + 8)..<(offset + 8 + length))
      offset += length + 12
    }
    guard ranges.count == (height + rowsPerStrip - 1) / rowsPerStrip,
      offset + 12 == bytes.count, integer(offset + 4) == 0x4945_4e44
    else { return nil }
    chunks = ranges
    self.bytes = bytes
  }

  func image(_ index: Int) -> CGImage? {
    guard chunks.indices.contains(index) else { return nil }
    let range = chunks[index]
    let stride = 4 * width
    let rows = min(rowsPerStrip, height - rowsPerStrip * index)
    let length = rows * (stride + 1)
    var pixels = Data(count: length)
    var stream = z_stream()
    // Only the first IDAT starts with a zlib header. Later ones start with raw deflate.
    guard
      inflateInit2_(
        &stream, index == 0 ? MAX_WBITS : -MAX_WBITS, ZLIB_VERSION,
        Int32(MemoryLayout<z_stream>.size)) == Z_OK
    else { return nil }
    defer { inflateEnd(&stream) }
    let decoded = pixels.withUnsafeMutableBytes { data in
      let status = bytes.withUnsafeBytes { source in
        let start = source.bindMemory(to: Bytef.self).baseAddress! + range.lowerBound
        stream.next_in = UnsafeMutablePointer(mutating: start)
        stream.avail_in = uInt(range.count)
        stream.next_out = data.bindMemory(to: Bytef.self).baseAddress
        stream.avail_out = uInt(length)
        defer {
          stream.next_in = nil
          stream.next_out = nil
        }
        return inflate(&stream, Z_NO_FLUSH)
      }
      guard status == Z_OK || status == Z_STREAM_END, stream.avail_out == 0 else { return false }
      for row in 0..<rows {
        let dest = data.baseAddress! + row * stride
        memmove(dest, dest + row + 1, stride)
      }
      return true
    }
    guard decoded, let provider = CGDataProvider(data: pixels as CFData) else { return nil }
    return CGImage(
      width: width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
  }
}
