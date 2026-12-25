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

    var input = Data(count: (stride + 1) * rows * scale)
    input.withUnsafeMutableBytes { bytes in
      for y in 0..<(rows * scale) {
        // PNG filter byte 0 precedes each scanline.
        memcpy(bytes.baseAddress! + y * (stride + 1) + 1, pixels + y * stride, stride)
      }
    }
    written += rows
    let last = written == height
    try input.withUnsafeMutableBytes { bytes in
      stream.next_in = bytes.bindMemory(to: Bytef.self).baseAddress
      stream.avail_in = uInt(bytes.count)
      defer { stream.next_in = nil }
      repeat {
        let capacity = 65536
        var block = Data(count: capacity)
        let status = block.withUnsafeMutableBytes { dest in
          stream.next_out = dest.bindMemory(to: Bytef.self).baseAddress
          stream.avail_out = uInt(capacity)
          defer { stream.next_out = nil }
          return deflate(&stream, last ? Z_FINISH : Z_NO_FLUSH)
        }
        guard status == Z_OK || status == Z_STREAM_END else { throw Failure.encoding }
        block.count -= Int(stream.avail_out)
        if !block.isEmpty { chunk("IDAT", block) }
        if status == Z_STREAM_END { break }
      } while last || stream.avail_in > 0
    }
    if last { chunk("IEND", Data()) }
  }

  func result() throws -> Data {
    guard written == height else { throw Failure.encoding }
    return output
  }
}
