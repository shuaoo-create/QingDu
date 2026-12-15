import Foundation
import Vision
import CoreVideo
import CoreGraphics
import ImageIO

struct FaceReader {
    func read(_ buffer: CVPixelBuffer) -> Capture {
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        return read(VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:]),
                    width: w, height: h, luminance: { self.exposureOK(buffer, box: $0) })
    }

    func read(_ handler: VNImageRequestHandler, width: Int, height: Int,
              luminance: (CGRect) -> Bool = { _ in true }) -> Capture {
        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        request.constellation = .constellation76Points
        do {
            try handler.perform([request])
            let faces = request.results ?? []
            guard !faces.isEmpty else { return .unavailable(.absent) }
            guard faces.count == 1 else { return .unavailable(.multiple) }
            let face = faces[0], box = face.boundingBox
            guard box.width * CGFloat(width) >= 100 else { return .unavailable(.small) }
            guard abs(face.yaw?.doubleValue ?? 0) < 0.53,
                  abs(face.pitch?.doubleValue ?? 0) < 0.52 else { return .unavailable(.angle) }
            guard luminance(box) else { return .unavailable(.light) }
            guard let l = face.landmarks, l.confidence >= 0.32, face.confidence >= 0.5 else {
                return .unavailable(.occluded)
            }
            // Cropping the hair or chin alone should not invalidate a clear view of the features.
            for region in [l.leftEye, l.rightEye, l.leftEyebrow, l.rightEyebrow, l.outerLips, l.nose] {
                guard let region else { return .unavailable(.occluded) }
                for point in region.normalizedPoints {
                    let x = box.minX + point.x * box.width
                    let y = box.minY + point.y * box.height
                    guard x > 0.003, x < 0.997, y > 0.003, y < 0.997 else { return .unavailable(.angle) }
                }
            }
            func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
                (region?.normalizedPoints ?? []).map {
                    CGPoint(x: $0.x * box.width * CGFloat(width), y: $0.y * box.height * CGFloat(height))
                }
            }
            return geometry(eye1: points(l.leftEye), eye2: points(l.rightEye),
                            brow1: points(l.leftEyebrow), brow2: points(l.rightEyebrow),
                            outer: points(l.outerLips), inner: points(l.innerLips),
                            nose: points(l.nose))
        } catch {
            return .unavailable(.failed)
        }
    }

    // Vision points are in a y-up coordinate system. Rotate into the eye line, divide by eye span.
    func geometry(eye1: [CGPoint], eye2: [CGPoint], brow1: [CGPoint], brow2: [CGPoint],
                  outer: [CGPoint], inner: [CGPoint], nose: [CGPoint]) -> Capture {
        guard eye1.count >= 4, eye2.count >= 4, brow1.count >= 3, brow2.count >= 3,
              outer.count >= 8, inner.count >= 4, nose.count >= 4 else { return .unavailable(.occluded) }
        func center(_ points: [CGPoint]) -> CGPoint {
            let n = CGFloat(points.count)
            return CGPoint(x: points.map(\.x).reduce(0,+) / n, y: points.map(\.y).reduce(0,+) / n)
        }
        var a = center(eye1), b = center(eye2)
        if a.x > b.x { swap(&a, &b) }
        let dx = b.x - a.x, dy = b.y - a.y
        let square = dx*dx + dy*dy
        guard square >= 32*32 else { return .unavailable(.small) }
        guard abs(atan2(dy, dx)) < 0.40 else { return .unavailable(.angle) }
        func normalized(_ p: CGPoint) -> CGPoint {
            let x = p.x - (a.x + b.x) / 2, y = p.y - (a.y + b.y) / 2
            return CGPoint(x: (x * dx + y * dy) / square, y: (y * dx - x * dy) / square)
        }
        let lips = outer.map(normalized).sorted { $0.x < $1.x }
        let left = lips[0], right = lips[lips.count - 1]
        let mid = (left.x + right.x) / 2
        let mouth = inner.map(normalized)
        let nearest = mouth.sorted { abs($0.x - mid) < abs($1.x - mid) }
        let centerY = (nearest[0].y + nearest[1].y) / 2
        let opening = (mouth.map(\.y).max() ?? 0) - (mouth.map(\.y).min() ?? 0)
        let rise = (left.y + right.y) / 2 - centerY - 0.22 * opening
        func innerBrow(_ points: [CGPoint]) -> CGPoint {
            center(Array(points.map(normalized).sorted { abs($0.x) < abs($1.x) }.prefix(2)))
        }
        let browA = innerBrow(brow1), browB = innerBrow(brow2)
        let noseCenter = center(nose.map(normalized))
        guard abs(noseCenter.x) < 0.23, abs(mid) < 0.28, abs(left.y - right.y) < 0.23,
              centerY < noseCenter.y - 0.07 else { return .unavailable(.angle) }
        let f = Features(lift: rise, width: right.x - left.x, gap: abs(browA.x - browB.x),
                         height: (browA.y + browB.y) / 2, opening: opening, pose: -noseCenter.y)
        return f.sane ? .valid(f) : .unavailable(.occluded)
    }

    private func exposureOK(_ buffer: CVPixelBuffer, box: CGRect) -> Bool {
        guard CVPixelBufferGetPlaneCount(buffer) >= 1 else { return true }
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return false }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0), height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var clipped = 0
        for i in 0..<12 {
            for j in 0..<12 {
                let x = box.midX + box.width * (Double(i) - 5.5) / 18
                let y = (1 - box.midY) + box.height * (Double(j) - 5.5) / 18
                let index = min(height - 1, max(0, Int(y * CGFloat(height)))) * stride
                    + min(width - 1, max(0, Int(x * CGFloat(width))))
                let luma = pixels[index]
                if luma < 26 || luma > 228 { clipped += 1 }
            }
        }
        return clipped < 108
    }
}
