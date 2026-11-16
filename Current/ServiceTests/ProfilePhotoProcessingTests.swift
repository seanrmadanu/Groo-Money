import XCTest
import UIKit
@testable import Tender

@MainActor
final class ProfilePhotoProcessingTests: XCTestCase {
    func testPrepareRejectsEmptyCorruptAndOversizedInput() {
        for data in [Data(), Data("not an image".utf8), Data(repeating: 0, count: 20_000_001)] {
            XCTAssertThrowsError(try ProfilePhotoProcessing.prepare(data)) { error in
                XCTAssertTrue(error is ProfilePhotoProcessing.PhotoError)
                XCTAssertEqual(error.localizedDescription, "Choose a photo under 20 MB that can be opened on this device.")
            }
        }
    }

    func testPreparePreservesSmallImageDimensionsAndPixels() throws {
        let image = Self.image(width: 120, height: 60)
        let prepared = try ProfilePhotoProcessing.prepare(XCTUnwrap(image.pngData()))
        XCTAssertEqual(prepared.size, CGSize(width: 120, height: 60))
        XCTAssertEqual(prepared.imageOrientation, .up)
        Self.assertColor(prepared, x: 10, y: 20, red: true)
        Self.assertColor(prepared, x: 100, y: 20, red: false)
    }

    func testPrepareDownsamplesLargeImageTo2048Pixels() throws {
        let image = Self.image(width: 4096, height: 2048)
        let prepared = try ProfilePhotoProcessing.prepare(XCTUnwrap(image.pngData()))
        XCTAssertEqual(prepared.size, CGSize(width: 2048, height: 1024))
    }

    func testPrepareAppliesEncodedOrientation() throws {
        let source = Self.image(width: 120, height: 60)
        let rotated = UIImage(cgImage: try XCTUnwrap(source.cgImage), scale: 1, orientation: .right)
        let prepared = try ProfilePhotoProcessing.prepare(XCTUnwrap(rotated.jpegData(compressionQuality: 1)))
        XCTAssertEqual(prepared.imageOrientation, .up)
        XCTAssertEqual(prepared.size, CGSize(width: 60, height: 120))
        Self.assertColor(prepared, x: 30, y: 15, red: true)
        Self.assertColor(prepared, x: 30, y: 105, red: false)
    }

    func testClockwiseRotationMovesLeftHalfAboveRightHalf() {
        let rotated = ProfilePhotoProcessing.rotateClockwise(Self.image(width: 120, height: 60))
        XCTAssertEqual(rotated.size, CGSize(width: 60, height: 120))
        XCTAssertEqual(rotated.scale, 1)
        Self.assertColor(rotated, x: 30, y: 15, red: true)
        Self.assertColor(rotated, x: 30, y: 105, red: false)
    }

    func testFourRotationsRestoreImageGeometryAndColors() {
        var image = Self.image(width: 120, height: 60)
        for _ in 0..<4 { image = ProfilePhotoProcessing.rotateClockwise(image) }
        XCTAssertEqual(image.size, CGSize(width: 120, height: 60))
        Self.assertColor(image, x: 10, y: 20, red: true)
        Self.assertColor(image, x: 100, y: 20, red: false)
    }

    func testCropProducesSquare512PixelJPEGAtSelectedEdge() throws {
        let image = Self.image(width: 120, height: 60)
        for (centerX, red) in [(0.0, true), (1.0, false)] {
            let data = try ProfilePhotoProcessing.croppedData(image, crop: ProfilePhotoCrop(centerX: centerX))
            XCTAssertEqual(Array(data.prefix(2)), [0xff, 0xd8])
            let result = try XCTUnwrap(UIImage(data: data))
            XCTAssertEqual(result.size, CGSize(width: 512, height: 512))
            Self.assertColor(result, x: 256, y: 256, red: red)
        }
    }

    func testCenteredCropIncludesBothHalves() throws {
        let data = try ProfilePhotoProcessing.croppedData(Self.image(width: 120, height: 60), crop: ProfilePhotoCrop())
        let result = try XCTUnwrap(UIImage(data: data))
        Self.assertColor(result, x: 60, y: 256, red: true)
        Self.assertColor(result, x: 450, y: 256, red: false)
    }

    func testCropRejectsInvalidCoordinatesAndZoom() {
        let image = Self.image(width: 120, height: 60)
        for crop in [ProfilePhotoCrop(zoom: 0), ProfilePhotoCrop(zoom: 6), ProfilePhotoCrop(centerX: .nan), ProfilePhotoCrop(centerY: -1)] {
            XCTAssertThrowsError(try ProfilePhotoProcessing.croppedData(image, crop: crop))
        }
    }

    private static func image(width: Int, height: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            UIColor.blue.setFill(); context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        }
    }

    private static func assertColor(_ image: UIImage, x: Int, y: Int, red: Bool, file: StaticString = #filePath, line: UInt = #line) {
        guard let cg = image.cgImage else { XCTFail("Missing image pixels", file: file, line: line); return }
        var bytes = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8,
                bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height)); return true
        }
        XCTAssertTrue(drawn, file: file, line: line)
        let offset = (y * cg.width + x) * 4
        XCTAssertGreaterThan(bytes[offset + (red ? 0 : 2)], 220, file: file, line: line)
        XCTAssertLessThan(bytes[offset + (red ? 2 : 0)], 30, file: file, line: line)
    }
}
