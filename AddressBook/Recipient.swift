import Foundation

struct BookError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Kind: String, CaseIterable {
    case personal = "個人", company = "組織"
}

struct Name: Equatable {
    var surname = ""
    var given = ""
    var title = "様"
    var omitted = false

    var full: String { [surname, given].filter { !$0.isEmpty }.joined(separator: " ") }
}

struct Recipient: Identifiable, Equatable {
    var id: Int64 = 0
    var kind = Kind.personal
    var postal = ""
    var address = ""
    var building = ""
    var company = ""
    var department = ""
    var role = ""
    var notes = ""
    var names = [Name()]

    var label: String { kind == .company ? company : names[0].full }
    var formattedPostal: String { postal.prefix(3) + "-" + postal.dropFirst(3) }
    var destination: String {
        let contact = names[0].surname.isEmpty ? "" : names[0].full
        return ([label, department, kind == .company ? contact : "", formattedPostal, address, building])
            .filter { !$0.isEmpty }.joined(separator: "　")
    }

    func matches(_ query: String) -> Bool {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty { return true }
        let fields = [company, department, address, building, address + building, postal, formattedPostal]
            + names.flatMap { [$0.full, $0.surname + $0.given] }
        return fields.contains { $0.range(of: key, options: [.caseInsensitive, .widthInsensitive]) != nil }
    }

    func validated() throws -> Self {
        func field(_ text: String, _ label: String, required: Bool = false) throws -> String {
            guard text.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil else {
                throw BookError("\(label)に改行や制御文字は使えません。")
            }
            let clean = text.trimmingCharacters(in: .whitespaces)
            if required && clean.isEmpty { throw BookError("\(label)を入力してください。") }
            return text
        }

        var r = self
        r.postal = try normalizedPostal(field(postal, "郵便番号", required: true))
        r.address = try field(address, "住所", required: true)
        r.building = try field(building, "建物名")
        r.company = try field(company, "会社・団体名", required: kind == .company)
        r.department = try field(department, "部署名")
        r.role = try field(role, "役職")
        guard (1...3).contains(names.count), kind == .personal || names.count == 1 else {
            throw BookError("個人宛は1〜3名、組織宛の担当者は1名までです。")
        }
        if kind == .personal && ![r.company,r.department,r.role].allSatisfy({ $0.isEmpty }) {
            throw BookError("個人宛に組織の情報は登録できません。")
        }
        for i in names.indices {
            var n = names[i]
            let who = kind == .company ? "担当者" : "\(i + 1)人目"
            n.given = try field(n.given, who + "の名", required: i > 0)
            n.omitted = i > 0 && n.omitted
            let required = kind == .personal || !n.given.isEmpty || !r.role.isEmpty
            n.surname = n.omitted ? "" : try field(n.surname, who + "の姓", required: required)
            n.title = try field(n.title, who + "の敬称")
            r.names[i] = n
        }
        return r
    }
}

func normalizedPostal(_ value: String) throws -> String {
    let zip = value.trimmingCharacters(in: .whitespaces)
        .folding(options: .widthInsensitive, locale: nil)
    guard zip.range(of: "^[0-9]{3}-?[0-9]{4}$", options: .regularExpression) != nil else {
        throw BookError("郵便番号は7桁で入力してください（例 012-3456）。")
    }
    return zip.replacingOccurrences(of: "-", with: "")
}
