import AppKit
import CoreGraphics
import ImageIO
import Vision

/// Автоматичний аналіз орієнтації фото (коли в камері був вимкнений автоповорот)
/// та точний поворот CGImage / NSImage на 90° / 180° / 270°.
enum AutoOrient {
    /// Повертає CGImage на 0, 90, 180 або 270 градусів за годинниковою стрілкою.
    static func rotate(_ cg: CGImage, clockwiseDegrees: Int) -> CGImage {
        let deg = PhotoAnnotations.normalizeRotation(clockwiseDegrees)
        guard deg != 0 else { return cg }
        let w = cg.width
        let h = cg.height
        let newW = (deg == 90 || deg == 270) ? h : w
        let newH = (deg == 90 || deg == 270) ? w : h
        let colorSpace = cg.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return cg }

        ctx.interpolationQuality = .high
        switch deg {
        case 90:
            // За годинниковою стрілкою на 90° у системі координат CGContext (Y вгору)
            ctx.translateBy(x: 0, y: CGFloat(newH))
            ctx.rotate(by: -.pi / 2)
        case 180:
            ctx.translateBy(x: CGFloat(newW), y: CGFloat(newH))
            ctx.rotate(by: .pi)
        case 270:
            ctx.translateBy(x: CGFloat(newW), y: 0)
            ctx.rotate(by: .pi / 2)
        default:
            break
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? cg
    }

    /// Повертає NSImage на 0, 90, 180 або 270 градусів за годинниковою стрілкою.
    static func rotate(_ img: NSImage, clockwiseDegrees: Int) -> NSImage {
        let deg = PhotoAnnotations.normalizeRotation(clockwiseDegrees)
        guard deg != 0 else { return img }
        var rect = CGRect(origin: .zero, size: img.size)
        guard let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return img }
        let rotated = rotate(cg, clockwiseDegrees: deg)
        let scale: CGFloat
        if img.size.width > 0 {
            scale = CGFloat(cg.width) / img.size.width
        } else {
            scale = 1
        }
        let s = max(1, scale)
        return NSImage(cgImage: rotated, size: NSSize(width: CGFloat(rotated.width) / s, height: CGFloat(rotated.height) / s))
    }

    /// Аналізує зображення й визначає потрібний додатковий поворот за годинниковою стрілкою (0, 90, 180 або 270°).
    /// Якщо камера вже записала правильну EXIF-орієнтацію, `ImageLoader.cgImage` її застосує і метод поверне 0.
    static func detectRotation(for url: URL) -> Int {
        guard !SupportedFormats.isVideo(url),
              let base = ImageLoader.cgImage(url: url, maxPixel: 640, preferEmbedded: true) else {
            return 0
        }
        return detectRotation(for: base)
    }

    static func detectRotation(for base: CGImage) -> Int {
        let angles = [0, 90, 180, 270]
        var rotatedImages: [Int: CGImage] = [0: base]
        for a in [90, 180, 270] {
            rotatedImages[a] = rotate(base, clockwiseDegrees: a)
        }

        // 1. Аналіз облич (найточніший сигнал: Vision розпізнає саме вертикально орієнтовані обличчя)
        var faceScores: [Int: Double] = [:]
        for a in angles {
            guard let img = rotatedImages[a] else { continue }
            faceScores[a] = scoreFaces(img)
        }
        if let bestFace = pickWinner(scores: faceScores, minAbsolute: 0.75, minMarginOverZero: 0.35) {
            return bestFace
        }

        // 2. Аналіз фігур людей (коли обличчя дрібне або в профіль/зі спини)
        var humanScores: [Int: Double] = [:]
        for a in angles {
            guard let img = rotatedImages[a] else { continue }
            humanScores[a] = scoreHumans(img)
        }
        if let bestHuman = pickWinner(scores: humanScores, minAbsolute: 0.75, minMarginOverZero: 0.35) {
            return bestHuman
        }

        // 3. Аналіз тексту (написи, вивіски, документи, книги)
        var textScores: [Int: Double] = [:]
        for a in angles {
            guard let img = rotatedImages[a] else { continue }
            textScores[a] = scoreText(img)
        }
        if let bestText = pickWinner(scores: textScores, minAbsolute: 3.0, minMarginOverZero: 2.0) {
            return bestText
        }

        // 4. Обережна евристика неба/освітлення (тільки якщо 0° не має переваги й контраст дуже виражений)
        var skyScores: [Int: Double] = [:]
        for a in angles {
            guard let img = rotatedImages[a] else { continue }
            skyScores[a] = scoreSkyTop(img)
        }
        if let bestSky = pickWinner(scores: skyScores, minAbsolute: 0.24, minMarginOverZero: 0.18) {
            return bestSky
        }

        return 0
    }

    private static func pickWinner(scores: [Int: Double], minAbsolute: Double, minMarginOverZero: Double) -> Int? {
        guard let best = scores.max(by: { $0.value < $1.value }) else { return nil }
        let zeroScore = scores[0] ?? 0
        if best.value < minAbsolute { return nil }
        if best.key == 0 { return 0 }
        // Якщо 0° вже має високу впевненість і близький до переможця — залишаємо 0°
        if best.value - zeroScore < minMarginOverZero { return nil }
        return best.key
    }

    private static func scoreFaces(_ cg: CGImage) -> Double {
        let req = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        do {
            try handler.perform([req])
        } catch { return 0 }
        guard let obs = req.results, !obs.isEmpty else { return 0 }
        var total = 0.0
        for face in obs {
            let conf = Double(face.confidence)
            // Перевіряємо кут нахилу голови (roll): близько до 0 рад = вертикальне обличчя
            var rollBonus = 1.0
            if let roll = face.roll?.doubleValue {
                let absRoll = abs(roll)
                if absRoll < 0.35 { rollBonus = 1.4 }
                else if absRoll > 1.0 { rollBonus = 0.25 }
            }
            // Великі обличчя мають більшу вагу, ніж випадковий шум
            let area = Double(face.boundingBox.width * face.boundingBox.height)
            let areaWeight = min(2.0, 0.7 + area * 12.0)
            total += conf * rollBonus * areaWeight
        }
        return total
    }

    private static func scoreHumans(_ cg: CGImage) -> Double {
        let req = VNDetectHumanRectanglesRequest()
        req.upperBodyOnly = true
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        do {
            try handler.perform([req])
        } catch { return 0 }
        guard let obs = req.results, !obs.isEmpty else { return 0 }
        var total = 0.0
        for h in obs where h.confidence >= 0.65 {
            let box = h.boundingBox
            // У нормальній вертикальній орієнтації фігура людини зазвичай вища або приблизно квадратна
            let aspectFactor = box.height >= box.width * 0.7 ? 1.2 : 0.5
            total += Double(h.confidence) * aspectFactor
        }
        return total
    }

    private static func scoreText(_ cg: CGImage) -> Double {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .fast
        req.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        do {
            try handler.perform([req])
        } catch { return 0 }
        guard let obs = req.results, !obs.isEmpty else { return 0 }
        var total = 0.0
        for item in obs {
            guard let top = item.topCandidates(1).first, top.confidence >= 0.5 else { continue }
            let clean = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count >= 2 else { continue }
            let box = item.boundingBox
            // Горизонтальний рядок тексту ширший за висоту
            let horizBonus = box.width > box.height ? 1.3 : 0.4
            total += Double(min(clean.count, 20)) * Double(top.confidence) * horizBonus * 0.35
        }
        return total
    }

    /// Перевіряє, чи верхня смуга зображення помітно світліша/блакитніша за нижню (типовий пейзаж небо зверху / земля знизу).
    private static func scoreSkyTop(_ cg: CGImage) -> Double {
        let sampleW = 32, sampleH = 32
        var pixels = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        // У CGContext з top-down буфером рядок 0 — це верх зображення
        func bandStats(rows: Range<Int>) -> (luma: Double, blueRatio: Double) {
            var lSum = 0.0, bSum = 0.0, count = 0.0
            for y in rows {
                for x in 0..<sampleW {
                    let i = (y * sampleW + x) * 4
                    let r = Double(pixels[i]) / 255.0
                    let g = Double(pixels[i + 1]) / 255.0
                    let b = Double(pixels[i + 2]) / 255.0
                    lSum += 0.299 * r + 0.587 * g + 0.114 * b
                    bSum += max(0, b - (r + g) * 0.5)
                    count += 1
                }
            }
            return (lSum / max(1, count), bSum / max(1, count))
        }

        let top = bandStats(rows: 0..<8)
        let bottom = bandStats(rows: 24..<32)
        let lumaDiff = top.luma - bottom.luma
        let blueBonus = max(0, top.blueRatio - bottom.blueRatio) * 1.5
        return max(0, lumaDiff + blueBonus)
    }
}
