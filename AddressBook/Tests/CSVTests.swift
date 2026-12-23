import Foundation
import SQLite3

extension Test {
    @MainActor static func csvTests(in folder: URL) throws {
        func makeURL(_ path: String) -> URL { folder.appendingPathComponent(path) }
        func read(_ data: Data, existing: [Recipient] = []) throws -> CSVReview {
            try AddressCSV.review(data, filename: "試験.csv", existing: existing)
        }
        func invalid(_ name: String, _ data: Data, containing hint: String) throws {
            do { _ = try read(data) }
            catch let error as BookError {
                try check(name, error.message.contains(hint))
                return
            }
            throw BookError("不正なファイルを受理 " + name)
        }
        let header = "宛先種別,郵便番号,住所,建物名,会社・団体名,部署名,役職,姓,名,敬称,連名2姓,連名2名,連名2敬称,連名3姓,連名3名,連名3敬称,備考"
        let line = "個人,０１２－３４５６,架空町,,,,,見本,花子,,,,,,,,"
        let normalized = line.replacingOccurrences(of: "０１２－３４５６", with: "0123456")
        let prefix = header + "\n"
        let bom = Data([239,187,191])
        let source = BookModel(url: makeURL("source.sqlite3"))
        var family = first
        family.notes = "最初, \"引用\"\r\n続き\n改行\r末尾 "
        for item in [family, second, third] {
            source.begin(item)
            source.save()
        }
        let restarted = BookModel(url: makeURL("source.sqlite3"))
        try check("再起動後の3件", restarted.entries.count == 3)
        restarted.query = "係長の検索結果は空"
        let file = makeURL("住所録.csv")
        restarted.exportCSV(to: nil)
        try check("書き出し取消", restarted.csvStatus.isEmpty && !FileManager.default.fileExists(atPath:file.path))
        restarted.exportCSV(to: file)
        let data = try Data(contentsOf: file)
        try check("BOM・ヘッダ・CRLF", data.starts(with: bom + Data((header + "\r\n").utf8)) &&
                  data.suffix(2) == Data([13,10]))
        try check("備考の引用符と改行", data.range(of: Data("\"最初, \"\"引用\"\"\r\n続き\n改行\r末尾 \"".utf8)) != nil)
        let target = BookModel(url: makeURL("target.sqlite3"))
        target.readCSV(from: nil)
        try check("ファイル選択取消", target.review == nil && target.csvError == nil)
        target.readCSV(from: file)
        try check("検索にかかわらず全件・複数行の開始行", target.review?.rows.map(\.id) == [2,5,6])
        target.cancelCSV()
        try check("読込確認取消", target.entries.isEmpty && target.review == nil)
        target.readCSV(from: file)
        target.confirmCSV()
        let loaded = try Store(url:makeURL("target.sqlite3")).load()
        try check("17項目・3件・順序一致", loaded == restarted.entries && loaded.allSatisfy { $0.csvFields.count == 17 })
        try check("再出力バイト一致", AddressCSV.export(loaded) == data)
        try check("既存3件は初期選択なし", try read(data,existing: loaded).selected.isEmpty)
        let noBOM = try read(Data((prefix+line).utf8))
        try check("BOMなしLF・最終改行なし・敬称なし", noBOM.chosen.count == 1 &&
                  noBOM.chosen.first?.names[0].title == "" && noBOM.chosen.first?.postal == "0123456")
        try check("ヘッダのみ", try read(Data(prefix.utf8)).rows.isEmpty)
        let oldHeader = header.replacingOccurrences(of: ",役職", with: "")
        let old = "組織,0012345,試験町,,架空商事,検証部,担当,花子,様,,,,,,,"
        let legacy = Data((oldHeader + "\n" + old).utf8)
        let oldReview = try read(legacy,existing:loaded)
        try check("旧16項目の役職補完・役職差を区別", oldReview.chosen.count == 1 &&
                  oldReview.chosen.first?.role == "" && oldReview.chosen.first?.names[0].surname == "担当")
        try check("旧16と新17の重複", try read(legacy,existing:oldReview.chosen).rows.first?.duplicate == true)
        let mixed = [line, normalized, line+"A", line+"a", line+"a ", line+"ガ", line+"ガ",
                     line.replacingOccurrences(of: "架空町",with:" 架空町 "), "不正", line]
        let review = try read(Data((prefix + mixed.joined(separator:"\n")).utf8))
        try check("先行行・郵便番号正規化・備考・大小文字・空白・Unicode表記", review.selected == [2,4,5,6,7,8,9]
                  && review.rows[1].reason.contains("2行目") && review.rows[9].duplicate)
        let multiline = prefix + line + "\"a\nb\"\n" + "誤り\n" + normalized
        try check("不正行は開始行と理由を保持", try read(Data(multiline.utf8)).rows[1].id == 4 &&
            read(Data(multiline.utf8)).rows[1].reason.contains("項目数"))
        let edited = mixed.enumerated().map { $0.element }.joined(separator: "\n")
        let importURL = makeURL("select.csv")
        try Data((prefix + edited).utf8).write(to: importURL)
        target.readCSV(from: importURL)
        target.review?.selected = [3, 5, 10]
        target.confirmCSV()
        try check("重複を再選択・不正行除外・既存末尾へ順に追加", target.entries.count == 5 &&
                  target.entries.prefix(3).elementsEqual(loaded) && target.entries.suffix(2).map(\.notes) == ["","a"])
        var invalidRows = [[String]]()
        for (i,value) in [(0,"法人"),(1,""),(1,"0123"),(2,"　"),(4,"会社"),(7,""),(10,"姓"),(12,"様"),(14,"名")] {
            var fields = normalized.components(separatedBy:",")
            fields[i] = value
            invalidRows.append(fields)
        }
        for (i,value) in [(4,""),(6,"役職"),(8,"名"),(11,"連名")] {
            var fields = third.csvFields
            fields[i] = value
            invalidRows.append(fields)
        }
        let errors = try read(Data((prefix + invalidRows.map { $0.joined(separator:",") }.joined(separator:"\n")).utf8))
        try check("個人・組織の不正13件に理由", errors.rows.count == 13 && errors.rows.allSatisfy { $0.entry == nil && !$0.reason.isEmpty })
        try invalid("空ファイル",Data(),containing:"空")
        try invalid("順序違い",Data(header.replacingOccurrences(of:"姓,名",with:"名,姓").utf8),containing:"ヘッダ")
        try invalid("無効UTF-8",Data(prefix.utf8)+Data([0xff]),containing:"UTF-8")
        try invalid("CP932日本語（日本）",Data([0x93,0xfa,0x96,0x7b]),containing:"UTF-8")
        for text in ["\"未完","値\"混入","\"閉じた\"余分","値\r不正"] {
            try invalid("構造不正 " + text.debugDescription, Data((prefix+line+"\n"+text).utf8),containing:"3行目")
        }
        try Data((prefix + line + "\n\"未完").utf8).write(to:importURL)
        target.readCSV(from: importURL)
        try check("構造不正で全体中止", target.review == nil && target.csvError != nil && target.entries.count == 5)
        var db: OpaquePointer?
        guard sqlite3_open(makeURL("target.sqlite3").path, &db) == SQLITE_OK else { throw BookError("fixture") }
        defer { sqlite3_close(db) }
        let sql = "CREATE TRIGGER abort_second BEFORE INSERT ON recipient_names WHEN NEW.recipient_id=7 BEGIN SELECT RAISE(ABORT,'test'); END;"
        try check("途中失敗を設定", sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK)
        target.readCSV(from: file)
        target.review?.selected = [2,5,6]
        target.confirmCSV()
        try check("一括保存の途中失敗で全行ロールバック・確認を維持", target.importError != nil &&
                  target.review?.chosen.count == 3 && (try Store(url:makeURL("target.sqlite3")).load()) == target.entries)
    }
}
