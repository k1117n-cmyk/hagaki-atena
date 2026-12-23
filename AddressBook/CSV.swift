import Foundation

struct CSVReview: Identifiable {
    struct Row: Identifiable {
        let id: Int  // Physical line on which this record begins.
        let entry: Recipient?
        let reason: String
        var duplicate: Bool { entry != nil && !reason.isEmpty }
    }

    let id = UUID()
    let filename: String
    let rows: [Row]
    var selected: Set<Int>
    var chosen: [Recipient] { rows.compactMap { selected.contains($0.id) ? $0.entry : nil } }
}

extension Recipient {
    var csvFields: [String] {
        var fields = [kind.rawValue, postal, address, building, company, department, role]
        for i in 0..<3 {
            if names.indices.contains(i) {
                let name = names[i]
                fields += [name.surname, name.given, name.title]
            } else {
                fields += ["", "", ""]
            }
        }
        return fields + [notes]
    }
}

enum AddressCSV {
    static let header = ["宛先種別","郵便番号","住所","建物名","会社・団体名","部署名","役職",
                         "姓","名","敬称","連名2姓","連名2名","連名2敬称","連名3姓","連名3名","連名3敬称","備考"]
    private static let bom = Data([0xef, 0xbb, 0xbf])

    private static func encodeLine(_ fields: [String]) -> String {
        fields.map { text in
            guard text.utf8.contains(where: { [34,44,10,13].contains($0) }) else { return text }
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",") + "\r\n"
    }

    static func export(_ entries: [Recipient]) -> Data {
        var data = bom
        data.append(contentsOf: encodeLine(header).utf8)
        for entry in entries { data.append(contentsOf: encodeLine(entry.csvFields).utf8) }
        return data
    }

    private static func entry(_ fields: [String], legacy: Bool) throws -> Recipient {
        let count = legacy ? 16 : 17
        guard fields.count == count else {
            throw BookError("項目数が\(fields.count)です。\(count)項目必要です。")
        }
        var f = fields
        if legacy { f.insert("", at: 6) }
        guard let kind = Kind(rawValue: f[0]) else { throw BookError("宛先種別は個人または組織です。") }
        var names = [Name(surname: f[7], given: f[8], title: f[9])]
        for i in 1...2 {
            let j = 7 + 3*i
            if f[j...j+2].allSatisfy({ $0.isEmpty }) { continue }
            guard kind == .personal else { throw BookError("組織宛に連名は指定できません。") }
            guard names.count == i else { throw BookError("連名2を空欄にして連名3は登録できません。") }
            names.append(Name(surname: f[j], given: f[j+1], title: f[j+2], omitted: f[j].isEmpty))
        }
        return try Recipient(kind: kind, postal: f[1], address: f[2], building: f[3], company: f[4],
            department: f[5], role: f[6], notes: f[16], names: names).validated()
    }

    static func review(_ data: Data, filename: String, existing: [Recipient]) throws -> CSVReview {
        let bytes = data.dropFirst(data.starts(with: bom) ? bom.count : 0)
        guard String(data: bytes, encoding: .utf8) != nil else {
            throw BookError("文字コードがUTF-8ではありません。UTF-8のCSVに変換してから読み込んでください。")
        }
        var legacyHeader = header
        legacyHeader.remove(at: 6)
        var legacy: Bool?
        var rows = [CSVReview.Row]()
        var selected = Set<Int>()
        // Compare bytes: Swift String equality would also match canonically equivalent spellings.
        var seen = Dictionary(existing.map { (Data(encodeLine($0.csvFields).utf8), 0) },
                              uniquingKeysWith: { first, _ in first })
        try parse(bytes) { line, fields in
            guard let old = legacy else {
                guard fields == header || fields == legacyHeader else {
                    throw BookError("ヘッダの項目名または順序が異なります。住所録の17項目または旧16項目を使用してください。")
                }
                legacy = fields == legacyHeader
                return
            }
            do {
                let r = try entry(fields, legacy: old)
                let key = Data(encodeLine(r.csvFields).utf8)
                let reason: String
                if let prior = seen[key] {
                    reason = prior == 0 ? "住所録と重複" : "CSVの\(prior)行目と重複"
                } else {
                    reason = ""
                    seen[key] = line
                    selected.insert(line)
                }
                rows.append(.init(id: line, entry: r, reason: reason))
            } catch {
                rows.append(.init(id: line, entry: nil, reason: error.localizedDescription))
            }
        }
        guard legacy != nil else { throw BookError("CSVが空です。ヘッダが必要です。") }
        return CSVReview(filename: filename, rows: rows, selected: selected)
    }

    // Separators are single ASCII bytes. Preserve every byte of quoted multiline fields.
    private static func parse(_ bytes: Data, emit: (Int, [String]) throws -> Void) throws {
        enum State { case start, plain, quoted, closed }
        var state = State.start
        var start = 1, line = 1
        var fields = [String]()
        var field = [UInt8]()
        func finishField() {
            fields.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
            state = .start
        }
        func malformed() -> BookError {
            BookError("\(start)行目からのデータに引用符または改行の誤りがあります。読み込みを中止しました。")
        }
        var i = bytes.startIndex
        while i < bytes.endIndex {
            let byte = bytes[i]
            i += 1
            if state == .quoted {
                if byte == 34 { state = .closed }
                else {
                    if byte == 10 { line += 1 }
                    field.append(byte)
                }
                continue
            }
            switch byte {
            case 34:
                if state == .closed { field.append(34) }
                else if state != .start { throw malformed() }
                state = .quoted
            case 44: finishField()
            case 13, 10:
                if byte == 13 {
                    guard i < bytes.endIndex, bytes[i] == 10 else { throw malformed() }
                    i += 1
                }
                finishField()
                try emit(start, fields)
                fields.removeAll(keepingCapacity: true)
                line += 1
                start = line
            default:
                guard state != .closed else { throw malformed() }
                state = .plain
                field.append(byte)
            }
        }
        guard state != .quoted else { throw malformed() }
        if state != .start || !fields.isEmpty {
            finishField()
            try emit(start, fields)
        }
    }
}
