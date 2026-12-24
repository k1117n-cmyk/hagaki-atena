import Foundation

enum SenderNameSelection: String {
    case all, first, second, third
}

struct Sender: Equatable {
    var enabled = false
    var postal = ""
    var address = ""
    var building = ""
    var surname = ""
    var given = ""
    var secondSurname = ""
    var secondGiven = ""
    var thirdSurname = ""
    var thirdGiven = ""
    var nameSelection = SenderNameSelection.all

    var printedNames: [Person] {
        let first = Person(surname: surname, givenName: given)
        switch nameSelection {
        case .first:
            return [first]
        case .second:
            return [Person(surname: secondSurname.isEmpty ? surname : secondSurname, givenName: secondGiven)]
        case .third:
            return [Person(surname: thirdSurname.isEmpty ? surname : thirdSurname, givenName: thirdGiven)]
        case .all:
            var names = [first]
            if !secondGiven.isEmpty { names.append(Person(surname: "", givenName: secondGiven)) }
            if !thirdGiven.isEmpty { names.append(Person(surname: thirdSurname, givenName: thirdGiven)) }
            return names
        }
    }

    func validated() throws -> Sender {
        func clean(_ value: String, _ label: String) throws -> String {
            guard value.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil else {
                throw BookError("\(label)に改行や制御文字は使えません。")
            }
            return value.trimmingCharacters(in: CharacterSet(charactersIn: " 　"))
        }
        var s = self
        s.postal = try clean(postal, "郵便番号")
        if enabled || !s.postal.isEmpty {
            s.postal = try normalizedPostal(s.postal)
        }
        s.address = try clean(address, "住所")
        s.building = try clean(building, "建物名")
        s.surname = try clean(surname, "姓")
        s.given = try clean(given, "名")
        s.secondSurname = try clean(secondSurname, "2人目の姓")
        s.secondGiven = try clean(secondGiven, "2人目の名")
        s.thirdSurname = try clean(thirdSurname, "3人目の姓")
        s.thirdGiven = try clean(thirdGiven, "3人目の名")
        if enabled && s.address.isEmpty { throw BookError("住所を入力してください。") }
        if enabled && s.surname.isEmpty { throw BookError("1人目の姓を入力してください。") }
        if s.secondGiven.isEmpty && (!s.secondSurname.isEmpty || !s.thirdGiven.isEmpty || !s.thirdSurname.isEmpty) {
            throw BookError("2人目の名を入力してください。")
        }
        if !s.thirdSurname.isEmpty && s.thirdGiven.isEmpty {
            throw BookError("3人目の名を入力してください。")
        }
        if (nameSelection == .second && s.secondGiven.isEmpty) ||
            (nameSelection == .third && s.thirdGiven.isEmpty) {
            throw BookError("印刷する名前を選び直してください。")
        }
        return s
    }
}
