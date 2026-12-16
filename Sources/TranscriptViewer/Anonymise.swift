import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
import NaturalLanguage

/// Hiding who is in a still, for a transcript that goes to other people. Everything is worked out on this Mac.
enum FaceCover: String, CaseIterable, Identifiable, Hashable {
    case none = "As they are", blur = "Blur heads", shape = "People as flat shapes"
    var id: String { rawValue }
}

enum Anonymise {
    static let ci = CIContext()
    static let colours: [(CGFloat, CGFloat, CGFloat)] = [(0.77, 0.40, 0.12), (0.23, 0.36, 0.55), (0.31, 0.54, 0.31), (0.48, 0.29, 0.60)]

    static func joint(_ b: VNHumanBodyPoseObservation, _ j: VNHumanBodyPoseObservation.JointName, _ W: CGFloat, _ H: CGFloat) -> CGPoint? {
        guard let p = try? b.recognizedPoint(j), p.confidence > 0.25 else { return nil }
        return CGPoint(x: p.location.x * W, y: p.location.y * H)
    }
    /// Where a head is, from the points of the body: used for the heads that the face finder misses (turned away, looking down).
    static func head(_ b: VNHumanBodyPoseObservation, _ W: CGFloat, _ H: CGFloat) -> CGRect? {
        let pts = [VNHumanBodyPoseObservation.JointName.nose, .leftEye, .rightEye, .leftEar, .rightEar].compactMap { joint(b, $0, W, H) }
        guard !pts.isEmpty else { return nil }
        let c = CGPoint(x: pts.map { $0.x }.reduce(0, +) / CGFloat(pts.count), y: pts.map { $0.y }.reduce(0, +) / CGFloat(pts.count))
        var r: CGFloat = 0
        if let l = joint(b, .leftShoulder, W, H), let rr = joint(b, .rightShoulder, W, H) { r = hypot(l.x - rr.x, l.y - rr.y) * 0.42 }
        let spread = pts.map { hypot($0.x - c.x, $0.y - c.y) }.max() ?? 0
        r = max(r, spread * 1.9, min(W, H) * 0.03)
        return CGRect(x: c.x - r, y: c.y - r * 1.15, width: 2 * r, height: 2.3 * r)
    }

    static func cover(_ image: NSImage, _ mode: FaceCover) -> NSImage {
        guard mode != .none, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
        let out = mode == .blur ? blurHeads(cg) : shapes(cg)
        return NSImage(cgImage: out, size: image.size)
    }

    static func blurHeads(_ cg: CGImage) -> CGImage {
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        let faces = VNDetectFaceRectanglesRequest(), pose = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([faces, pose])
        var boxes: [CGRect] = (faces.results ?? []).map { f in
            let b = VNImageRectForNormalizedRect(f.boundingBox, Int(W), Int(H))
            return b.insetBy(dx: -b.width * 0.22, dy: -b.height * 0.32)
        }
        for b in pose.results ?? [] { if let h = head(b, W, H), !boxes.contains(where: { $0.intersects(h) && $0.intersection(h).width > h.width * 0.5 }) { boxes.append(h) } }
        guard !boxes.isEmpty, let g = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return cg }
        g.setFillColor(gray: 0, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: W, height: H))
        g.setFillColor(gray: 1, alpha: 1)
        for b in boxes { g.fillEllipse(in: b) }
        guard let maskCG = g.makeImage() else { return cg }
        let src = CIImage(cgImage: cg)
        let size = max(8, (boxes.map { $0.width }.max() ?? 40) / 6)
        let hidden = src.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: size]).applyingGaussianBlur(sigma: Double(size) * 0.9).cropped(to: src.extent)
        let mask = CIImage(cgImage: maskCG).applyingGaussianBlur(sigma: Double(size) * 0.25).cropped(to: src.extent)
        let res = hidden.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: src, kCIInputMaskImageKey: mask])
        return ci.createCGImage(res, from: src.extent) ?? cg
    }

    /// Each person as a flat shape in a colour of their own. Face features are drawn in where a face is found; where it is
    /// not, an arrow shows which way the head points. Lines mark the arms and legs.
    static func shapes(_ cg: CGImage) -> CGImage {
        let W = CGFloat(cg.width), H = CGFloat(cg.height), size = CGSize(width: W, height: H)
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let people = VNGeneratePersonInstanceMaskRequest(), pose = VNDetectHumanBodyPoseRequest(), faceReq = VNDetectFaceLandmarksRequest()
        try? handler.perform([people, pose, faceReq])
        let faces = faceReq.results ?? [], bodies = pose.results ?? []
        let src = CIImage(cgImage: cg)
        var result = src
        guard let obs = people.results?.first, !obs.allInstances.isEmpty else { return blurHeads(cg) }     // nobody found as a person: at least blur the heads
        var inst: [(CIImage, CGFloat)] = []
        for i in obs.allInstances {
            guard let buf = try? obs.generateScaledMaskForImage(forInstances: IndexSet(integer: i), from: handler) else { continue }
            let m = CIImage(cvPixelBuffer: buf)
            var bytes = [UInt8](repeating: 0, count: 4 * 64)
            let small = m.transformed(by: CGAffineTransform(scaleX: 64 / m.extent.width, y: 1 / m.extent.height))
            ci.render(small, toBitmap: &bytes, rowBytes: 4 * 64, bounds: CGRect(x: 0, y: 0, width: 64, height: 1), format: .RGBA8, colorSpace: nil)
            var sum = 0.0, wsum = 0.0
            for x in 0..<64 { let v = Double(bytes[4 * x]); sum += v; wsum += v * Double(x) }
            inst.append((m, sum > 0 ? CGFloat(wsum / sum) : 0))
        }
        inst.sort { $0.1 < $1.1 }
        for (k, item) in inst.enumerated() {
            let c = colours[k % colours.count]
            let fill = CIImage(color: CIColor(red: c.0, green: c.1, blue: c.2)).cropped(to: src.extent)
            let edge = CIImage(color: CIColor(red: c.0 * 0.45, green: c.1 * 0.45, blue: c.2 * 0.45)).cropped(to: src.extent)
            let wide = item.0.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: max(2.0, Double(W) / 420)]).cropped(to: src.extent)
            result = edge.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: result, kCIInputMaskImageKey: wide])
            result = fill.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: result, kCIInputMaskImageKey: item.0])
        }
        guard let base = ci.createCGImage(result, from: src.extent),
              let g = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return cg }
        g.draw(base, in: CGRect(x: 0, y: 0, width: W, height: H))
        g.setLineCap(.round); g.setLineJoin(.round)
        let ink = CGColor(red: 0.07, green: 0.07, blue: 0.07, alpha: 1), shade = CGColor(red: 0, green: 0, blue: 0, alpha: 0.38)
        for b in bodies {
            let chains: [[VNHumanBodyPoseObservation.JointName]] = [[.leftShoulder, .leftElbow, .leftWrist], [.rightShoulder, .rightElbow, .rightWrist], [.leftShoulder, .rightShoulder],
                                                                     [.leftHip, .leftKnee, .leftAnkle], [.rightHip, .rightKnee, .rightAnkle], [.leftHip, .rightHip]]
            let ls = joint(b, .leftShoulder, W, H), rs = joint(b, .rightShoulder, W, H)
            let scale = (ls != nil && rs != nil) ? max(3, hypot(ls!.x - rs!.x, ls!.y - rs!.y) / 14) : max(3, W / 320)
            g.setStrokeColor(shade); g.setLineWidth(scale)
            for ch in chains {
                let ps = ch.compactMap { joint(b, $0, W, H) }
                if ps.count == ch.count { g.beginPath(); g.move(to: ps[0]); for q in ps.dropFirst() { g.addLine(to: q) }; g.strokePath() }
            }
            for j in [VNHumanBodyPoseObservation.JointName.leftWrist, .rightWrist] {
                if let p = joint(b, j, W, H) { g.setFillColor(shade); g.fillEllipse(in: CGRect(x: p.x - scale * 1.4, y: p.y - scale * 1.4, width: scale * 2.8, height: scale * 2.8)) }
            }
            guard let nose = joint(b, .nose, W, H) else { continue }
            if faces.contains(where: { VNImageRectForNormalizedRect($0.boundingBox, Int(W), Int(H)).insetBy(dx: -10, dy: -10).contains(nose) }) { continue }
            let ears = [joint(b, .leftEar, W, H), joint(b, .rightEar, W, H)].compactMap { $0 }, eyes = [joint(b, .leftEye, W, H), joint(b, .rightEye, W, H)].compactMap { $0 }
            let back = ears.isEmpty ? eyes : ears
            guard !back.isEmpty else { continue }
            let c = CGPoint(x: back.map { $0.x }.reduce(0, +) / CGFloat(back.count), y: back.map { $0.y }.reduce(0, +) / CGFloat(back.count))
            var d = CGPoint(x: nose.x - c.x, y: nose.y - c.y); let len = max(1, hypot(d.x, d.y)); d = CGPoint(x: d.x / len, y: d.y / len)
            let L = scale * 9, tip = CGPoint(x: nose.x + d.x * L, y: nose.y + d.y * L)
            g.setStrokeColor(ink); g.setLineWidth(max(2.5, scale * 0.7))
            g.beginPath(); g.move(to: nose); g.addLine(to: tip); g.strokePath()
            let n = CGPoint(x: -d.y, y: d.x), hw = L * 0.22
            g.setFillColor(ink); g.beginPath(); g.move(to: CGPoint(x: tip.x + d.x * hw * 1.6, y: tip.y + d.y * hw * 1.6))
            g.addLine(to: CGPoint(x: tip.x + n.x * hw, y: tip.y + n.y * hw)); g.addLine(to: CGPoint(x: tip.x - n.x * hw, y: tip.y - n.y * hw)); g.closePath(); g.fillPath()
        }
        func stroke(_ r: VNFaceLandmarkRegion2D?, closed: Bool, width: CGFloat) {
            guard let r, r.pointCount > 1 else { return }
            let p = r.pointsInImage(imageSize: size)
            g.setStrokeColor(ink); g.setLineWidth(width)
            g.beginPath(); g.move(to: p[0]); for q in p.dropFirst() { g.addLine(to: q) }; if closed { g.closePath() }; g.strokePath()
        }
        for f in faces {
            guard let l = f.landmarks else { continue }
            let w = max(1.5, f.boundingBox.width * W / 45)
            stroke(l.leftEyebrow, closed: false, width: w * 1.3); stroke(l.rightEyebrow, closed: false, width: w * 1.3)
            stroke(l.leftEye, closed: true, width: w); stroke(l.rightEye, closed: true, width: w)
            stroke(l.noseCrest, closed: false, width: w); stroke(l.nose, closed: false, width: w * 0.8)
            stroke(l.outerLips, closed: true, width: w); stroke(l.innerLips, closed: true, width: w * 0.7)
            for pupil in [l.leftPupil, l.rightPupil] {
                if let pp = pupil?.pointsInImage(imageSize: size).first { g.setFillColor(ink); g.fillEllipse(in: CGRect(x: pp.x - w * 1.3, y: pp.y - w * 1.3, width: w * 2.6, height: w * 2.6)) }
            }
        }
        return g.makeImage() ?? cg
    }

    // MARK: names

    /// Names of people that the Mac's language tools find in a text. A start for the list of names to replace; it misses some and finds some that are not names.
    static func names(in text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType]); tagger.string = text
        var found: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, r in
            if tag == .personalName { let n = String(text[r]).trimmingCharacters(in: .whitespaces); if n.count >= 2, !found.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) { found.append(n) } }
            return true
        }
        return found
    }
    /// "Anna = Person 1" on each line.
    static func pairs(_ text: String) -> [(String, String)] {
        text.components(separatedBy: "\n").compactMap { l in
            let p = l.components(separatedBy: "=")
            guard p.count >= 2 else { return nil }
            let a = p[0].trimmingCharacters(in: .whitespaces), b = p.dropFirst().joined(separator: "=").trimmingCharacters(in: .whitespaces)
            return a.isEmpty || b.isEmpty ? nil : (a, b)
        }.sorted { $0.0.count > $1.0.count }
    }
    static func replace(_ s: String, _ pairs: [(String, String)]) -> String {
        var out = s
        for (a, b) in pairs {
            out = out.replacingOccurrences(of: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: a) + "(?![\\p{L}\\p{N}])", with: NSRegularExpression.escapedTemplate(for: b), options: [.regularExpression, .caseInsensitive])
        }
        return out
    }
    /// Replaces names in a line of talk and in the conduct under it, and keeps the columns: a shorter name is padded with
    /// spaces, and for a longer one the conduct rows are moved right by the same amount, so their symbols stay under the same words.
    static func replace(talk: String, rows: [TierRow], _ pairs: [(String, String)]) -> (String, [TierRow]) {
        var t = Array(talk), rs = rows.map { Array($0.text) }
        func matches(_ chars: [Character], _ a: String) -> [(Int, Int)] {       // (start, length) in characters, last first
            guard let re = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: a) + "(?![\\p{L}\\p{N}])", options: [.caseInsensitive]) else { return [] }
            let s = String(chars), ns = s as NSString
            return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed().map { m in
                let i0 = String.Index(utf16Offset: m.range.location, in: s), i1 = String.Index(utf16Offset: m.range.location + m.range.length, in: s)
                return (s.distance(from: s.startIndex, to: i0), s.distance(from: i0, to: i1))
            }
        }
        for (a, b) in pairs {
            for (start, old) in matches(t, a) {
                var new = Array(b)
                if new.count < old { new += Array(repeating: " ", count: old - new.count) }
                let d = new.count - old
                t.replaceSubrange(start..<(start + old), with: new)
                if d > 0 {
                    let at = start + old
                    for i in rs.indices where rs[i].count > at {
                        let fill: Character = (at > 0 && rs[i][at - 1] == "-" && rs[i][at] == "-") ? "-" : " "
                        rs[i].insert(contentsOf: Array(repeating: fill, count: d), at: at)
                    }
                }
            }
            // a name inside a description of conduct: same width where it can be kept
            for i in rs.indices {
                for (start, old) in matches(rs[i], a) {
                    var new = Array(b)
                    if new.count < old { new += Array(repeating: " ", count: old - new.count) }
                    var end = start + old, extra = new.count - old
                    while extra > 0, end < rs[i].count, rs[i][end] == " ", end + 1 < rs[i].count, rs[i][end + 1] == " " { end += 1; extra -= 1 }
                    rs[i].replaceSubrange(start..<end, with: new)
                }
            }
        }
        return (String(t), zip(rows, rs).map { TierRow(who: $0.0.who, text: String($0.1)) })
    }
}
