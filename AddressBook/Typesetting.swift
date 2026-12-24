import AppKit
import ApplicationServices
import CoreText
import PDFKit

let pointsPerMM = 72.0 / 25.4
let page = CGRect(x: 0, y: 0, width: 100 * pointsPerMM, height: 148 * pointsPerMM)

struct LayoutError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

let separators = Set("-－−‐‑‒–—―﹘﹣")
let longMarks = Set("ーｰ")
let spaces = Set(" 　")
func isDigit(_ character: Character) -> Bool {
    character.unicodeScalars.count == 1 && character.unicodeScalars.allSatisfy {
        (0x30...0x39).contains($0.value) || (0xFF10...0xFF19).contains($0.value)
    }
}
func separatorPositions(_ input: String) throws -> Set<Int> {
    let chars = Array(input)
    let compact = chars.indices.filter { !spaces.contains(chars[$0]) }
    var result = Set<Int>()
    for (offset, index) in compact.enumerated() {
        let char = chars[index]
        let leftDigit = offset > 0 && isDigit(chars[compact[offset - 1]])
        let rightDigit = offset + 1 < compact.count && isDigit(chars[compact[offset + 1]])
        if separators.contains(char) || (longMarks.contains(char) && leftDigit && rightDigit) {
            result.insert(index)
        }
        if leftDigit && rightDigit && !separators.contains(char) &&
            (char == "〜" || char == "～" || char.unicodeScalars.contains { $0.properties.generalCategory == .dashPunctuation }) {
            throw LayoutError("未定義の区切り: \(input)")
        }
        if leftDigit && (separators.contains(char) || longMarks.contains(char)) {
            var end = offset + 1
            while end < compact.count && (separators.contains(chars[compact[end]]) || longMarks.contains(chars[compact[end]])) {
                end += 1
            }
            if end > offset + 1 && end < compact.count && isDigit(chars[compact[end]]) {
                throw LayoutError("連続する区切り: \(input)")
            }
        }
    }
    return result
}

func font(at url: URL, size: CGFloat) throws -> CTFont {
    guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
          let descriptor = descriptors.first else { throw LayoutError("フォント読込失敗: \(url.path)") }
    let regular = CTFontDescriptorCreateCopyWithVariation(descriptor, NSNumber(value: 0x77676874), 400)
    return CTFontCreateWithFontDescriptor(regular, size, nil)
}

func outline(_ text: String, font: CTFont, vertical: Bool) throws -> CGPath {
    let attributes = [kCTFontAttributeName: font, kCTVerticalFormsAttributeName: vertical] as CFDictionary
    let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes))
    let runs = CTLineGetGlyphRuns(line) as NSArray
    let path = CGMutablePath()
    for item in runs {
        let run = item as! CTRun
        let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
        guard CTFontCopyPostScriptName(runFont) == CTFontCopyPostScriptName(font) else {
            throw LayoutError("未収録字形（代替フォント）: \(text)")
        }
        for index in 0..<CTRunGetGlyphCount(run) {
            var glyph: CGGlyph = 0
            var position = CGPoint.zero
            CTRunGetGlyphs(run, CFRange(location: index, length: 1), &glyph)
            CTRunGetPositions(run, CFRange(location: index, length: 1), &position)
            guard glyph != 0, let glyphPath = CTFontCreatePathForGlyph(runFont, glyph, nil) else {
                throw LayoutError("未収録字形: \(text)")
            }
            path.addPath(glyphPath, transform: CGAffineTransform(translationX: position.x, y: position.y))
        }
    }
    guard !path.isEmpty else { throw LayoutError("空の輪郭: \(text)") }
    return path
}

func centered(_ path: CGPath, x: CGFloat, y: CGFloat) -> CGPath {
    let bounds = path.boundingBoxOfPath
    var transform = CGAffineTransform(translationX: x - bounds.midX, y: page.height - y - bounds.midY)
    return path.copy(using: &transform)!
}

struct VerticalCell {
    var first: Character = " "
    let path: CGPath?
    let advance: CGFloat
    let usesVerticalOrigin: Bool
    let partOfNumber: Bool

    func positioned(x: CGFloat, top: CGFloat) -> CGPath? {
        guard let path else { return nil }
        if usesVerticalOrigin {
            var placement = CGAffineTransform(translationX: x, y: page.height - top)
            return path.copy(using: &placement)!
        }
        return centered(path, x: x, y: top + advance / 2)
    }
}

func verticalCells(_ text: String, fontURL: URL, emMM: CGFloat, address: Bool,
                   horizontalCompanyPrefix: Bool = false) throws -> [VerticalCell] {
    let em = emMM * pointsPerMM
    let typeface = try font(at: fontURL, size: em)
    var supplemental: CTFont?
    func textOutline(_ value: String, vertical: Bool, addressDigit: Bool = false) throws -> CGPath {
        if !addressDigit, let path = try? outline(value, font: typeface, vertical: vertical) {
            return path
        }
        // Only the bundled companion face may supply missing glyphs or address digits.
        if let supplemental {
            return try outline(value, font: supplemental, vertical: vertical)
        }
        let url = fontURL.deletingLastPathComponent().appendingPathComponent("NotoSerifJP.ttf")
        let companion = try font(at: url, size: em)
        supplemental = companion
        return try outline(value, font: companion, vertical: vertical)
    }
    let chars = Array(text)
    let separators = address ? try separatorPositions(text) : []
    var cells = [VerticalCell]()
    var index = 0
    if horizontalCompanyPrefix {
        let prefix = text.prefix("（公社）".count)
        let horizontal = try textOutline(String(prefix), vertical: false)
        let maxWidth = min(2 * em, 16 * pointsPerMM)
        let scale = min(1, maxWidth / horizontal.boundingBoxOfPath.width)
        var shrink = CGAffineTransform(scaleX: scale, y: scale)
        cells.append(VerticalCell(first: chars[0], path: horizontal.copy(using: &shrink)!, advance: em,
                                  usesVerticalOrigin: false, partOfNumber: false))
        index = prefix.count
    }
    while index < chars.count {
        let char = chars[index]
        if spaces.contains(char) {
            cells.append(VerticalCell(path: nil, advance: em, usesVerticalOrigin: false, partOfNumber: false))
            index += 1
            continue
        }
        var count = 1
        let path: CGPath
        var usesVerticalOrigin = false
        if separators.contains(index) {
            path = CGPath(rect: CGRect(x: 0, y: 0, width: em * 0.06, height: em * 0.30), transform: nil)
        } else if let base = char.unicodeScalars.first, (0xFF61...0xFF9D).contains(base.value) {
            // Convert only this drawing cell. Compose voicing marks before font selection.
            let form = String(char).decomposedStringWithCompatibilityMapping
                .precomposedStringWithCanonicalMapping
            usesVerticalOrigin = true
            path = try textOutline(form, vertical: true)
        } else if char == "ﾞ" || char == "ﾟ" {
            // Standalone marks rotate in vertical mode. Retain only their anchor.
            let anchor = try textOutline(String(char), vertical: true).boundingBoxOfPath
            let upright = try textOutline(String(char), vertical: false)
            let bounds = upright.boundingBoxOfPath
            var shift = CGAffineTransform(translationX: anchor.midX - bounds.midX,
                                          y: anchor.midY - bounds.midY)
            usesVerticalOrigin = true
            path = upright.copy(using: &shift)!
        } else if isLatin(char) {
            while index + count < chars.count && isLatin(chars[index + count]) { count += 1 }
            let word = String(chars[index..<(index + count)])
            var rotate = CGAffineTransform(rotationAngle: -.pi / 2)
            path = try textOutline(word, vertical: false).copy(using: &rotate)!
        } else {
            usesVerticalOrigin = !isDigit(char)
            path = try textOutline(String(char), vertical: usesVerticalOrigin, addressDigit: address && isDigit(char))
        }
        cells.append(VerticalCell(first: char, path: path, advance: em * CGFloat(count), usesVerticalOrigin: usesVerticalOrigin,
                                  partOfNumber: address && (isDigit(char) || separators.contains(index))))
        index += count
    }
    return cells
}

func isLatin(_ char: Character) -> Bool {
    char.unicodeScalars.count == 1 && char.unicodeScalars.allSatisfy {
        (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value) ||
        (0xFF21...0xFF3A).contains($0.value) || (0xFF41...0xFF5A).contains($0.value)
    }
}

struct Sample {
    let paths: [CGPath]
    func draw(_ context: CGContext) {
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        for path in paths { context.addPath(path); context.fillPath() }
    }
    var bounds: CGRect { paths.reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) } }
}

struct Person {
    let surname: String
    let givenName: String
    var honorific = ""
    var role = ""
    var organizationField: String?

    var hasHorizontalCompanyPrefix: Bool {
        organizationField == "会社・団体名" &&
            (surname.hasPrefix("（公社）") || surname.hasPrefix("(公社)"))
    }
}

func cleanField(_ value: String, label: String) throws -> String {
    guard value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
        throw LayoutError("\(label)に改行または制御文字を含めることはできません")
    }
    return value.trimmingCharacters(in: CharacterSet(charactersIn: " 　"))
}

func validatedNames(_ rows: [Person], label: String) throws -> [Person] {
    guard (1...3).contains(rows.count) else { throw LayoutError("\(label)は1〜3名です") }
    var names = [Person]()
    for (index, row) in rows.enumerated() {
        let surname = try cleanField(row.surname, label: label + "の姓")
        let given = try cleanField(row.givenName, label: label + "の名")
        let title = try cleanField(row.honorific, label: label + "の敬称")
        if index == 0 {
            guard !surname.isEmpty else { throw LayoutError("\(label)の姓を入力してください") }
        } else {
            if surname.isEmpty && given.isEmpty && title.isEmpty { continue }
            guard index == names.count else { throw LayoutError("\(label)は2人目から順に入力してください") }
            guard !given.isEmpty else { throw LayoutError("\(label)\(index + 1)人目の名を入力してください") }
        }
        names.append(Person(surname: surname, givenName: given, honorific: title))
    }
    return names
}

// A company or department occupies a complete column group, like a surname alone.
func organizationRows(company: String, department: String, role: String,
                      surname: String, given: String, honorific: String?) throws -> [Person] {
    let company = try cleanField(company, label: "会社・団体名")
    let department = try cleanField(department, label: "部署名")
    let role = try cleanField(role, label: "役職")
    let surname = try cleanField(surname, label: "担当者の姓")
    let given = try cleanField(given, label: "担当者の名")
    guard !company.isEmpty else { throw LayoutError("会社・団体名を入力してください") }
    guard !surname.isEmpty || (given.isEmpty && role.isEmpty) else {
        throw LayoutError("役職または名がある場合は担当者の姓を入力してください")
    }
    var rows = [Person(surname: company, givenName: "", organizationField: "会社・団体名")]
    if !department.isEmpty {
        rows.append(Person(surname: department, givenName: "", organizationField: "部署名"))
    }
    if !surname.isEmpty {
        rows.append(Person(surname: surname, givenName: given, role: role, organizationField: "担当者1人目"))
    }
    rows[rows.count - 1].honorific = try cleanField(honorific ?? (surname.isEmpty ? "御中" : "様"), label: "敬称")
    return rows
}

struct SenderInput {
    var building = ""
    let address: String
    let names: [Person]

    init(address: String, rows: [Person]) throws {
        self.address = try cleanField(address, label: "差出人の住所")
        guard !self.address.isEmpty else { throw LayoutError("差出人の住所を入力してください") }
        names = try validatedNames(rows, label: "差出人")
    }
}

let senderFrameTopMM: CGFloat = frames[7...].map { $0.outerTop }.min()!
let senderTopMM: CGFloat = 72
let senderExpandedTopMM: CGFloat = 70
let senderBottomMM = min(138, senderFrameTopMM - 3)

func senderPaths(_ sender: SenderInput, fontURL: URL) throws -> [CGPath] {
    let left = 10.5 * pointsPerMM
    let right = 31.5 * pointsPerMM
    let bottom = senderBottomMM * pointsPerMM
    let separateFields = [("住所", sender.address), ("建物名", sender.building)]

    func fit(topMM: CGFloat, fields: [(String, String)]) throws -> [CGPath]? {
        let top = topMM * pointsPerMM
        let expandedTop = senderExpandedTopMM * pointsPerMM
        for reduction in 0...14 {
            let addressTenths = max(28, 36 - reduction)
            let addressSize = CGFloat(addressTenths) / 10
            let nameSize = CGFloat(max(28, 42 - reduction)) / 10
            var columns = [[CGPath]]()
            var resultTop = top
            var fits = true
            for (field, value) in fields where !value.isEmpty {
                let label = "差出人の" + field
                guard var group = try addressColumns(value, label: label, brush: fontURL,
                    size: addressSize, top: top, bottom: bottom, indent: 0) else { fits = false; break }
                if field == "住所", group.count > 1, group.last?.count == 1 {
                    let firstSize = top == expandedTop ? addressTenths - 1 : addressTenths
                    for tenths in stride(from: firstSize, through: 28, by: -1) {
                        if let candidate = try addressColumns(value, label: label, brush: fontURL,
                            size: CGFloat(tenths) / 10, top: expandedTop, bottom: bottom, indent: 0),
                           candidate.count < group.count {
                            group = candidate
                            resultTop = expandedTop
                            break
                        }
                    }
                }
                columns += group
            }
            guard fits, let names = try nameColumns(sender.names, fontURL: fontURL, size: nameSize,
                recipient: false, wrap: true, senderTop: topMM) else { continue }

            let region = CGRect(x: left, y: page.height - bottom, width: right - left, height: bottom - resultTop)
            // Move each group as a unit to preserve the alignment of the given names.
            let addressBottom = Sample(paths: columns.flatMap { $0 }).bounds.minY
            let nameBottom = Sample(paths: names.flatMap { $0 }).bounds.minY
            var rightEdge = right
            var result = [CGPath]()
            for (index, paths) in (columns + names).enumerated() {
                let groupBottom = index < columns.count ? addressBottom : nameBottom
                let bounds = Sample(paths: paths).bounds
                guard rightEdge - bounds.width >= left else { fits = false; break }
                var placement = CGAffineTransform(translationX: rightEdge - bounds.maxX, y: region.minY - groupBottom)
                result += paths.map { $0.copy(using: &placement)! }
                rightEdge -= bounds.width + 1.5 * pointsPerMM
            }
            if fits && result.allSatisfy({ region.insetBy(dx: -0.000001, dy: -0.000001).contains($0.boundingBoxOfPath) }) {
                return result
            }
        }
        return nil
    }

    if let paths = try fit(topMM: senderTopMM, fields: separateFields) { return paths }
    if let paths = try fit(topMM: senderExpandedTopMM, fields: separateFields) { return paths }
    if !sender.building.isEmpty,
       let paths = try fit(topMM: senderExpandedTopMM, fields: [("住所・建物名", sender.address + "　" + sender.building)]) {
        return paths
    }
    throw LayoutError("差出人の住所・氏名が領域に収まりません。入力を短くしてください")
}

// All columns use PDF points. The y cursor measures down from the paper's top.
let standardRecipientBottomMM: CGFloat = 138
let organizationRecipientBottomMM: CGFloat = 120

func nameColumns(_ names: [Person], fontURL: URL, size: CGFloat, recipient: Bool,
                 wrap: Bool, senderTop: CGFloat = senderTopMM,
                 recipientBottomMM: CGFloat = standardRecipientBottomMM) throws -> [[CGPath]]? {
    let defaultTop = (recipient ? 40 : senderTop) * pointsPerMM
    let em = size * pointsPerMM
    let gap = em * (recipient ? 0.5 : 1)
    var alignedTop = defaultTop
    var columns = [[CGPath]]()
    for (index, name) in names.enumerated() {
        let horizontalCompanyPrefix = recipient && name.hasHorizontalCompanyPrefix
        let raise = horizontalCompanyPrefix ? 5 * pointsPerMM : 0
        let top = defaultTop - raise
        let bottom = recipient
            ? min(standardRecipientBottomMM * pointsPerMM - raise, recipientBottomMM * pointsPerMM)
            : senderBottomMM * pointsPerMM
        var y = name.surname.isEmpty ? alignedTop : top
        var column = [CGPath]()
        let owner = name.organizationField ?? ((recipient ? "宛名" : "差出人") + "\(index + 1)人目")
        func field(_ text: String, _ label: String, horizontalCompanyPrefix: Bool = false) throws -> [VerticalCell] {
            guard !text.isEmpty else { return [] }
            do {
                return try verticalCells(text, fontURL: fontURL, emMM: size, address: false,
                                         horizontalCompanyPrefix: horizontalCompanyPrefix)
            } catch {
                throw LayoutError("\(owner)\(label): \(error)")
            }
        }
        let role = try field(name.role, "の役職")
        let surname = try field(name.surname, name.organizationField == nil || owner == "担当者1人目" ? "の姓" : "",
                                horizontalCompanyPrefix: horizontalCompanyPrefix)
        let given = try field(name.givenName, "の名")
        let title = try field(name.honorific, "の敬称")
        let cells = role + surname + given + title
        let givenStart = role.count + surname.count
        let titleStart = givenStart + given.count
        let titleHeight = title.reduce(CGFloat.zero) { $0 + $1.advance }
        for (i, cell) in cells.enumerated() {
            let beginsGiven = i == givenStart && !given.isEmpty
            let beginsSurname = !role.isEmpty && i == role.count
            let spacing = beginsSurname ? em : (i > 0 && (beginsGiven || i == titleStart) ? gap : 0)
            // Keep the last name cell with its honorific.
            let reserve = !title.isEmpty && i == titleStart - 1 ? gap + titleHeight : 0
            var start = y + spacing
            let path = cell.positioned(x: 0, top: start)
            if start + cell.advance + reserve > bottom + 0.000001 ||
                (path?.boundingBoxOfPath.minY ?? page.height) < page.height - bottom {
                guard wrap, i != titleStart else { return nil }
                if column.isEmpty {
                    // A sender's given name can start at the top when the aligned position has no room.
                    guard !recipient, name.surname.isEmpty, i == 0, start > top else { return nil }
                } else {
                    columns.append(column)
                    column = []
                }
                start = top
            }
            if index == 0 && beginsGiven { alignedTop = start }
            guard start + cell.advance + reserve <= bottom + 0.000001 else { return nil }
            if let placed = cell.positioned(x: 0, top: start) {
                let bounds = placed.boundingBoxOfPath
                guard bounds.minY >= page.height - bottom, bounds.maxY <= page.height - top else { return nil }
                column.append(placed)
            }
            y = start + cell.advance
            if index == 0 && given.isEmpty && i == givenStart - 1 {
                alignedTop = y + gap + em <= bottom + 0.000001 ? y + gap : top
            }
        }
        if !column.isEmpty { columns.append(column) }
    }
    return columns
}

func recipientPaths(_ names: [Person], fontURL: URL, bottomMM: CGFloat) throws -> [CGPath] {
    let hasHorizontalCompanyPrefix = names.first?.hasHorizontalCompanyPrefix == true
    for wrap in [false, true] {
        for tenths in stride(from: 110, through: 45, by: -1) {
            let size = CGFloat(tenths) / 10
            guard let columns = try nameColumns(names, fontURL: fontURL, size: size,
                                                recipient: true, wrap: wrap, recipientBottomMM: bottomMM) else { continue }
            var paths = [CGPath]()
            var right = CGFloat.zero
            for column in columns {
                let bounds = Sample(paths: column).bounds
                var shift = CGAffineTransform(translationX: right - bounds.maxX, y: 0)
                paths += column.map { $0.copy(using: &shift)! }
                right -= bounds.width + 1.5 * pointsPerMM
            }
            let offset = columns.count == 1 ? 56 * pointsPerMM + Sample(paths: columns[0]).bounds.maxX
                : 49 * pointsPerMM - Sample(paths: paths).bounds.midX
            var center = CGAffineTransform(translationX: offset, y: 0)
            let result = paths.map { $0.copy(using: &center)! }
            if result.enumerated().allSatisfy({ index, path in
                let box = path.boundingBoxOfPath
                let left: CGFloat = box.maxY >= page.height - 70 * pointsPerMM ? 36.5 : 35.5
                let right: CGFloat = index == 0 && hasHorizontalCompanyPrefix ? 64.5 : 62.5
                return box.minX >= left * pointsPerMM && box.maxX <= right * pointsPerMM
            }) {
                return result
            }
        }
    }
    throw LayoutError("宛名が専用領域に収まりません")
}
