import Foundation
import SQLite3

func check(_ message: String, _ condition: @autoclosure () throws -> Bool) throws {
    guard try condition() else { throw BookError("FAIL " + message) }
    print("PASS", message)
}

func reject(_ message: String, _ value: Recipient) throws {
    do { _ = try value.validated() }
    catch is BookError { print("PASS", message); return }
    throw BookError("FAIL " + message)
}

@main
struct Test {
    static let first = Recipient(postal: "　０１２－３４５６ ", address: "架空県見本市1-2",
        building: "ｺｰﾎﾟｲﾞ 101", notes: "メモ, \"架空\"\n二行目", names: [
            Name(surname: "見本", given: "一郎"),
            Name(surname: "保持しない", given: "二郎", title: "先生", omitted: true),
            Name(surname: "見本", given: "三郎", title: "")])
    static let second = Recipient(kind: .company, postal: "0012345", address: "試験町",
        company: "架空商事", department: "検証部", role: "係長", names: [Name(surname: "担当", given: "花子")])
    static let third = Recipient(kind: .company, postal: "987-6543", address: "仮想町",
        company: "見本団体", names: [Name(title: "御中")])

    @MainActor static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let book = BookModel(url: url)
        try check("DBを開く", book.loadError == nil)
        let pair = Sender(enabled: true, postal: "0123456", address: "架空県　見本市", building: "見本 101",
                          surname: "試験", given: "太郎", secondGiven: "花子")
        var family = pair
        family.thirdSurname = "見本"
        family.thirdGiven = "一郎"
        switch CommandLine.arguments[2] {
        case "proof":
            try proof(url,folder:URL(fileURLWithPath:CommandLine.arguments[3]))
        case "history", "historyRead", "historyDeleted":
            try historyTests(book, url, CommandLine.arguments[2])
        case "direct", "history1", "history2":
            // Work on a separate copy of the populated version 1 fixture.
            var db: OpaquePointer?
            try check("直接移行用のDBを開く", sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
            defer { sqlite3_close(db) }
            func version() throws -> Int32 {
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }
                guard sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &statement, nil) == SQLITE_OK,
                      sqlite3_step(statement) == SQLITE_ROW else { throw BookError("版の取得に失敗") }
                return sqlite3_column_int(statement, 0)
            }
            let original = book.entries
            let phase = CommandLine.arguments[2]
            if phase != "direct" {
                let initial: Int32 = phase == "history1" ? 1 : 2
                try check("移行前の版と未選択", try version() == initial && book.checkedIDs.isEmpty && original.count >= 2)
                book.recordSubmittedPrint([original[1], original[0]], at: Date(timeIntervalSince1970: 123456))
                let after = BookModel(url: url)
                try check("初回記録で版4へ移行", try version() == 4 && after.loadError == nil && book.historyError == nil)
                try check("全宛先・チェック・差出人保持", after.entries == original && after.checkedIDs.isEmpty && after.sender == book.sender)
                try check("同時刻は登録順", after.history.map(\.recipientID) == original.prefix(2).map(\.id))
                break
            }
            try check("初回操作前は版1・宛先あり・差出人初期値・未選択",
                      try version() == 1 && original.count >= 2 && book.sender == Sender() && book.checkedIDs.isEmpty)
            let target = original[1]
            book.setChecked([target], true)
            try check("最初のチェックで版3へ直接移行", try version() == 3 && book.targetError == nil)
            let migrated = BookModel(url: url)
            try check("直接移行後に全宛先・連名・順序を保持", migrated.loadError == nil && migrated.entries == original)
            try check("直接移行後に差出人は初期オフ", migrated.sender == Sender())
            try check("直接移行後に指定した1件だけ復元", migrated.printTargets == [target])
            migrated.beginSender()
            migrated.senderDraft = family
            migrated.saveSender()
            let reopened = BookModel(url: url)
            try check("直接移行後の差出人保存と再読込", migrated.senderError == nil &&
                reopened.loadError == nil && reopened.sender == family && reopened.entries == original &&
                reopened.printTargets == [target] && (try version()) == 3)
        case "sender":
            try check("初期オフ", book.sender == Sender())
            var db: OpaquePointer?
            try check("試験DBに接続", sqlite3_open(url.path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            try check("試験DBを旧形式に戻す", sqlite3_exec(db,
                "DROP TABLE print_targets; DROP TABLE settings; PRAGMA user_version=1", nil, nil, nil) == SQLITE_OK)
            let before = try Data(contentsOf: url)
            try before.write(to: url.deletingLastPathComponent().appendingPathComponent("direct.sqlite3"))
            let old = BookModel(url: url)
            try check("旧形式で宛先保持", old.entries == book.entries && !old.entries.isEmpty && old.sender == Sender())
            old.beginSender()
            old.senderDraft = family
            old.closeSender()
            try before.write(to: url.deletingLastPathComponent().appendingPathComponent("history1.sqlite3"))
            try check("取消で旧DB変更なし", old.sender == Sender() && (try Data(contentsOf: url)) == before)
            old.beginSender()
            old.senderDraft = pair
            old.senderDraft.postal = " ０１２－３４５６　"
            old.senderDraft.address = "　架空県　見本市 "
            old.senderDraft.surname = "　試験 "
            old.senderDraft.given = " 太郎　"
            old.senderDraft.secondSurname = "　 "
            old.saveSender()
            try Data(contentsOf: url).write(to: url.deletingLastPathComponent().appendingPathComponent("history2.sqlite3"))
            try check("旧形式から移行・空白と郵便番号の正規化", old.sender == pair && !old.editingSender)
            try check("移行後も全宛先一致", try Store(url: url).load() == book.entries)
        case "two":
            try check("再起動で2人・姓省略", book.sender == pair)
            book.beginSender()
            book.senderDraft.nameSelection = .second
            book.closeSender()
            try check("名前の選択を取り消すと設定を保持", book.sender == pair)
            book.beginSender()
            book.senderDraft.nameSelection = .second
            book.saveSender()
            var selectedPair = pair
            selectedPair.nameSelection = .second
            try check("個人の選択を再起動後も保持", BookModel(url: url).sender == selectedPair)
            book.beginSender()
            book.senderDraft.nameSelection = .all
            book.saveSender()
            try check("連名に戻しても登録名を保持", book.sender == pair)

            var single = Sender(enabled: true, postal: "0012345", address: "架空町", surname: "試験")
            try check("姓のみ可", try single.validated() == single)
            single.secondSurname = "試験"
            single.secondGiven = "花子"
            try check("同姓明記可", try single.validated() == single)
            for (key, value, label): (WritableKeyPath<Sender, String>, String, String) in [
                (\.postal,"","郵便番号なし"), (\.postal,"012-345","桁不足"), (\.address,"　","住所なし"),
                (\.surname," ","主姓なし"), (\.secondGiven,"","2人目飛ばし"), (\.thirdGiven,"","3人目姓のみ"),
                (\.given,"名\n","改行"), (\.building,"建\t物","制御文字")] {
                book.beginSender()
                book.senderDraft = family
                book.senderDraft[keyPath: key] = value
                book.saveSender()
                try check(label + "拒否", book.editingSender && book.senderError != nil && book.sender == pair)
                book.closeSender()
            }
            book.beginSender()
            book.senderDraft = pair
            book.senderDraft.secondSurname = "試験"
            book.senderDraft.secondGiven = ""
            book.saveSender()
            try check("2人目姓のみ拒否・DB保持", book.senderError != nil && (try Store(url:url).loadSender()) == pair)
            book.senderDraft = family
            book.saveSender()
            try check("修正後3人保存", book.sender == family)
        case "three":
            try check("再起動で3人・異姓と順序", book.sender == family)
            let csv = url.deletingLastPathComponent().appendingPathComponent("sender.csv")
            book.exportCSV(to: csv)
            try check("CSVに差出人なし", try Data(contentsOf: csv) == AddressCSV.export(book.entries))
            try AddressCSV.export([Recipient(postal:"1234567",address:"架空市",names:[Name(surname:"取込先")])]).write(to: csv)
            let count = book.entries.count
            book.readCSV(from: csv)
            book.confirmCSV()
            try check("CSV取込後も差出人一致", book.entries.count == count + 1 && book.sender == family &&
                (try Store(url:url).loadSender()) == family)
            book.beginSender()
            book.senderDraft.enabled = false
            book.saveSender()
            try check("オフ保存", !book.sender.enabled)
        case "off":
            family.enabled = false
            try check("再起動でオフ・登録内容保持", book.sender == family)
        case "targets":
            try check("旧版2の選択は空", book.checkedIDs.isEmpty)
            let a = book.entries[0], b = book.entries[1], c = book.entries[2]
            book.selection = b.id
            book.setChecked([c], true)
            book.setChecked([a], true)
            try check("逆順選択でも登録順・行選択は独立", book.printTargets == [a,c] && book.selection == b.id)
            book.query = b.postal
            try check("Bだけ表示・非表示2件", book.filtered == [b] && book.hiddenCount == 2)
            book.setChecked(book.filtered, true)
            try check("検索結果を選択", book.printTargets == [a,b,c])
            book.setChecked(book.filtered, false)
            try check("検索結果を解除", book.printTargets == [a,c])
            let db = try Store(url:url)
            do {
                _ = try db.setTargets([b.id, -1], checked:true)
                throw NSError(domain:"unexpected success", code:1)
            } catch is BookError {
                try check("一括保存失敗で巻き戻し", try db.loadTargets() == [a.id,c.id])
            }
            try check("移行後も差出人一致", try db.loadSender() == book.sender)
            book.query = ""
            book.begin(a)
            book.draft.record.address = "架空町二丁目"
            book.save()
            try check("編集後も保持", book.entries[0].address == "架空町二丁目" && book.checkedIDs.contains(a.id))
            let csv = url.deletingLastPathComponent().appendingPathComponent("targets.csv")
            book.exportCSV(to:csv)
            try check("選択をCSVに含めない", try Data(contentsOf:csv) == AddressCSV.export(book.entries))
            try AddressCSV.export([Recipient(postal:"0045678",address:"架空町",names:[Name(surname:"追加例")])]).write(to:csv)
            let count = book.entries.count
            book.readCSV(from:csv)
            book.confirmCSV()
            try check("取込分だけ未選択で追加", book.entries.count == count+1 && book.checkedIDs == [a.id,c.id])
        case "restored":
            try check("別プロセスでA・Cのみ復元", book.printTargets == [book.entries[0],book.entries[2]])
            book.query = "該当なし"
            book.setChecked(book.entries,true)
            try check("検索0件でも全件選択", book.hiddenCount == book.entries.count && !book.checkedIDs.isEmpty)
            let removed = book.entries[0]
            book.deleting = removed
            book.confirmDelete()
            try check("削除連動", book.deleteError == nil && !book.checkedIDs.contains(removed.id) &&
                (try Store(url:url).loadTargets()) == book.checkedIDs)
            book.begin(first)
            book.save()
            try check("追加は未選択", book.checkedIDs.count == book.entries.count-1 && !book.checkedIDs.contains(book.entries.last!.id))
            book.setChecked(book.entries,false)
            try check("全件解除", book.checkedIDs.isEmpty)
        case "cleared":
            try check("別プロセスで解除を保持", book.checkedIDs.isEmpty)
        case "csv":
            try csvTests(in: url.deletingLastPathComponent())
        case "write":
            book.begin()
            try check("初期敬称", book.draft.personal[0].title == "様")
            book.draft.record.kind = .company
            try check("組織初期値", book.draft.result.names[0].title == "御中")
            book.draft.contact.surname = "担当"
            try check("担当者初期値", book.draft.result.names[0].title == "様")
            book.cancel()
            try check("追加キャンセル", !book.editing && book.entries.isEmpty)
            book.begin()
            book.save()
            try check("不正な登録は画面を維持", book.editing && book.editError != nil && book.entries.isEmpty)
            book.cancel()
            for entry in [first,second,third] {
                book.begin(entry)
                book.save()
                try check("登録 " + entry.label, !book.editing && book.selected?.label == entry.label)
            }
            book.begin(book.entries[0])
            book.draft.personal.removeLast()
            book.cancel()
            try check("編集キャンセル", book.entries[0].names.count == 3)
            book.begin(book.entries[1])
            book.draft.record.department = "試作部"
            book.save()
            try check("編集・順序維持", book.entries.map(\.id) == [1,2,3] && book.entries[1].department == "試作部")
            book.deleting = book.entries[1]
            book.deleting = nil
            try check("削除キャンセル", book.entries.count == 3)
        case "read":
            var expected = try [first,second,third].map { try $0.validated() }
            for i in expected.indices { expected[i].id = Int64(i+1) }
            expected[1].department = "試作部"
            try check("別プロセスで全項目・登録順を復元", book.entries == expected)
            try check("先頭0・半角カナ保持", book.entries[0].postal == "0123456" &&
                book.entries[0].building.utf8.elementsEqual(first.building.utf8))
            try check("連名の姓省略・明記・敬称なし", book.entries[0].names[1].surname.isEmpty &&
                book.entries[0].names[2].surname == "見本" && book.entries[0].names[2].title.isEmpty)
            for (q, ids): (String,[Int64]) in [("見本",[1,3]),("見本一",[1]),("二郎",[1]),("商事",[2]),
                ("試作",[2]),("担当花",[2]),("試験町",[2]),("101",[1]),("０１２－３４",[1]),
                ("0123",[1,2]),("該当なし",[]),("",[1,2,3])] {
                book.query = q
                try check("部分検索 " + q, book.filtered.map(\.id) == ids)
            }
            var db: OpaquePointer?
            guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw BookError("test db") }
            defer { sqlite3_close(db) }
            let sql = """
            CREATE TRIGGER fail_name BEFORE INSERT ON recipient_names WHEN NEW.position=2
            BEGIN SELECT RAISE(ABORT,'test'); END;
            """
            try check("失敗注入", sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK)
            book.begin(book.entries[0])
            book.draft.record.address = "変更中"
            book.save()
            try check("途中失敗で親・子とも復元", book.editError != nil && (try Store(url: url).load()) == expected)
            book.cancel()
            try check("失敗注入を解除", sqlite3_exec(db,"DROP TRIGGER fail_name",nil,nil,nil) == SQLITE_OK)
            book.begin(book.entries[0])
            book.draft.personal.remove(at: 1)
            book.save()
            try check("連名を削除し順序を再採番", book.entries[0].names.map(\.given) == ["一郎","三郎"])
            book.deleting = book.entries[2]
            book.confirmDelete()
            try check("削除確定", book.entries.map(\.id) == [1,2])
            book.begin(third)
            book.save()
            try check("ID再利用なし", book.entries.map(\.id) == [1,2,4])
            book.begin(book.entries[0])
            book.draft.record.kind = .company
            book.draft.record.company = "試験会社"
            book.save()
            try check("組織へ変更時に連名なし", book.entries[0].names == [Name(title:"御中")])
            book.begin(book.entries[1])
            book.draft.record.kind = .personal
            book.draft.personal = [Name(surname:"見本")]
            book.save()
            try check("個人へ変更時に組織情報なし", book.entries[1].company.isEmpty &&
                book.entries[1].department.isEmpty && book.entries[1].role.isEmpty)
            try validation()
        default:
            try check("再度起動して編集・削除を確認", book.entries.map(\.id) == [1,2,4] &&
                book.entries[0].names == [Name(title:"御中")] && book.entries[1].kind == .personal)
            let bad = url.deletingLastPathComponent().appendingPathComponent("broken.sqlite3")
            for original in [Data("broken".utf8), Data()] {
                try original.write(to: bad)
                let broken = BookModel(url: bad)
                try check("壊れたDBを上書きしない（\(original.count) bytes）",
                          broken.loadError != nil && (try Data(contentsOf: bad)) == original)
            }
        }
    }

    static func validation() throws {
        for zip in ["","　","123456","12345678","1234-567","1-234567","123a567","1234567\n"] {
            var r = first
            r.postal = zip
            try reject("郵便番号不正 " + zip.debugDescription, r)
        }
        var r = first
        r.address = "　 "
        try reject("住所空白", r)
        r = first
        r.names[0].surname = ""
        try reject("主宛名の姓なし", r)
        r = first
        r.names[1].given = " "
        try reject("連名の名なし", r)
        r = first
        r.names[2].surname = ""
        try reject("省略指定なしで姓なし", r)
        r = first
        r.names.append(Name(given:"四郎", omitted:true))
        try reject("4人目", r)
        r = first
        r.company = "架空商事"
        try reject("個人に会社名", r)
        r = first
        r.building = "棟\t名"
        try reject("制御文字", r)
        r = first
        r.names[0].title = "様\n"
        try reject("敬称に改行", r)
        r = third
        r.company = "　"
        try reject("会社名なし", r)
        r = third
        r.role = "部長"
        try reject("役職のみ", r)
        r = third
        r.names[0].given = "花子"
        try reject("担当者の名のみ", r)
        r = third
        r.names.append(Name(given:"花子", omitted:true))
        try reject("組織の連名", r)
    }
}

extension Test {
    @MainActor static func historyTests(_ book: BookModel, _ url: URL, _ phase: String) throws {
        let parser = ISO8601DateFormatter()
        let december = parser.date(from: "2026-12-25T10:00:00+09:00")!
        let january = parser.date(from: "2027-01-03T10:00:00+09:00")!
        let next = parser.date(from: "2027-12-25T10:00:00+09:00")!
        let aName = "見本 一郎　様　二郎　先生　見本 三郎"
        let bName = "架空商事　検証部　係長　担当 花子　様"
        if phase == "history" {
            let store = try Store(url: url)
            let entries = try store.appendCSV([first, second, third])
            _ = try store.setTargets([entries[0].id], checked: true)
            let migrated = BookModel(url: url)
            let a = entries[0], b = entries[1], c = entries[2]
            try check("版3のチェックから履歴を作らない", migrated.history.isEmpty && migrated.printTargets == [a])
            migrated.recordSubmittedPrint(migrated.printTargets, at: december)
            migrated.setChecked([a], false)
            migrated.setChecked([c], true)
            migrated.recordSubmittedPrint(migrated.printTargets, at: january)
            let original = migrated.history
            try check("年越しの最新順C・A", original.map(\.printedAt) == [january, december] &&
                      original.map(\.recipientID) == [c.id,a.id])
            try check("連名・敬称・姓省略・団体御中のみ", original.map(\.addressee) == ["見本団体　御中",aName])
            migrated.begin(a)
            migrated.draft.record.address = "架空県変更町"
            migrated.save()
            try check("住所変更後も履歴不変", migrated.entries[0].address == "架空県変更町" &&
                      (try store.loadHistory()) == original)
            migrated.setChecked([c], false)
            migrated.setChecked([b], true)
            migrated.recordSubmittedPrint(migrated.printTargets, at: next)
            try check("翌年はBのみ追加", migrated.history.map(\.recipientID) == [b.id,c.id,a.id])
        } else if phase == "historyRead" {
            let original = book.history
            let a = book.entries[0], b = book.entries[1]
            try check("再起動後B・C・Aの日時と印刷時宛名", original.map(\.printedAt) == [next,january,december] &&
                      original.map(\.addressee) == [bName,"見本団体　御中",aName] && book.printTargets == [b])
            var db: OpaquePointer?
            guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw BookError("試験DB") }
            defer { sqlite3_close(db) }
            func sql(_ command: String) throws {
                guard sqlite3_exec(db, command, nil, nil, nil) == SQLITE_OK else { throw BookError(command) }
            }
            try sql("CREATE TRIGGER fail_insert BEFORE INSERT ON print_history WHEN NEW.recipient_id=2 BEGIN SELECT RAISE(ABORT,'test'); END")
            book.recordSubmittedPrint([a,b])
            try check("2件目失敗で全件取消とエラー", book.historyError != nil && book.history == original &&
                      (try Store(url: url).loadHistory()) == original)
            try sql("DROP TRIGGER fail_insert")
            try sql("CREATE TRIGGER fail_delete AFTER DELETE ON print_history BEGIN SELECT RAISE(ABORT,'test'); END")
            book.deleteHistory(original[1])
            try check("削除失敗で復元とエラー", book.historyDeleteError != nil && book.history == original &&
                      (try Store(url: url).loadHistory()) == original)
            try sql("DROP TRIGGER fail_delete")
            book.historyDeleteError = nil
            book.historyError = nil
            book.deleteHistory(original[1])
            book.begin(a)
            book.draft.personal[0].surname = "改名"
            book.save()
            try check("Cだけ削除・改名後も旧名", book.history == [original[0],original[2]] &&
                      book.entries[0].names[0].surname == "改名" && book.printTargets == [b])
            book.deleting = book.entries[0]
            book.confirmDelete()
            let reopened = BookModel(url: url)
            try check("宛先削除後もBと旧名A", reopened.entries.count == 2 && reopened.history == [original[0],original[2]])
            reopened.deleteHistory(original[2])
        } else {
            let b = book.entries[0]
            try check("再起動後は履歴・チェックともBのみ", book.history.map(\.addressee) == [bName] && book.printTargets == [b])
            let csv = url.appendingPathExtension("csv")
            book.exportCSV(to: csv)
            let empty = BookModel(url: url.appendingPathExtension("copy"))
            empty.readCSV(from: csv)
            empty.confirmCSV()
            try check("17項目CSV移行は履歴なし", empty.entries.count == 2 && empty.history.isEmpty &&
                      empty.entries.allSatisfy { $0.csvFields.count == 17 })
            try AddressCSV.export([first]).write(to: csv)
            book.readCSV(from: csv)
            book.confirmCSV()
            try check("CSV追加後も既存履歴維持", book.entries.count == 3 &&
                      (try Store(url: url).loadHistory()).map(\.addressee) == [bName])
            book.recordSubmittedPrint([b], at: next.addingTimeInterval(3600))
            try check("同一宛先の11時・10時を別々に保存", book.history.map(\.printedAt) == [next.addingTimeInterval(3600),next])
            book.deleteHistory(book.history[1])
            try check("10時のみ削除して11時を維持", try Store(url: url).loadHistory().map(\.printedAt) == [next.addingTimeInterval(3600)])
        }
    }
}
