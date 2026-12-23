import Foundation

@main
struct Separation {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        let root = URL(fileURLWithPath: args[1])
        let actual = try Store.localURL()
        let suffix = "Library/Application Support/" + args[2] + "/addressbook.sqlite3"
        guard actual.path.hasSuffix("/" + suffix) else { throw BookError("保存先不一致") }
        // Never open the user's database. Mirror the validated relative path under mktemp.
        let db = try Store(url: root.appendingPathComponent(suffix))
        let sender = Sender(enabled:true,postal:"9876543",address:"架空県見本市",surname:"試験",given:"花子")
        let csv = try Data(contentsOf: URL(fileURLWithPath:args[3]))
        let sample = try AddressCSV.review(csv,filename:"sample.csv",existing:[]).chosen
        guard sample.count == 3 else { throw BookError("CSV件数") }
        if args[4] == "pdf" {
            let entries = try db.appendCSV(sample)
            let renderer = try Postcard(resources: URL(fileURLWithPath:args[5]))
            let pages = try entries.map { try renderer.render($0, sender, Adjustment()) }
            try savePDF(pages,to:URL(fileURLWithPath:args[6]))
            print("PASS CSV 3件 → PDF")
            return
        }
        let key = args[5]
        let adjustment = Adjustment(key:key,x:Int(args[6])!,y:1)
        var expected = sample
        expected[0].address += key
        if args[4] == "write" {
            var entries = try db.load()
            if entries.isEmpty {
                entries = try db.appendCSV(sample)
                _ = try db.setTargets([entries[1].id],checked:true)
                _ = try db.saveSender(sender)
                _ = try db.appendHistory([entries[1]],at:Date(timeIntervalSince1970:123456))
            }
            entries[0].address = expected[0].address
            _ = try db.save(entries[0])
            try db.saveAdjustment(adjustment)
        }
        let rows = try db.load()
        let history = try db.loadHistory()
        guard rows.map({$0.csvFields}) == expected.map({$0.csvFields}),
              try db.loadTargets() == [rows[1].id], try db.loadSender() == sender,
              history.count == 1, history[0].recipientID == rows[1].id,
              history[0].printedAt == Date(timeIntervalSince1970:123456),
              try db.adjustment() == adjustment else { throw BookError("分離検証失敗") }
        print("PASS",suffix,args[4],key,adjustment.x)
    }
}
