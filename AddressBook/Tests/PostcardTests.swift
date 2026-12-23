import PDFKit

extension Test {
    @MainActor static func proof(_ url: URL, folder: URL) throws {
        let store = try Store(url: url)
        let entries = try store.appendCSV([first,second,third])
        let renderer = try Postcard(resources: URL(fileURLWithPath:"../Prototype/Fonts"))
        let sender = Sender(enabled:true,postal:"9876543",address:"見本市1-2",building:"桜101",surname:"試験",given:"太郎")
        for i in 0..<14 {
            let inside = frames[i].inner.insetBy(dx:0.8*pointsPerMM,dy:0.8*pointsPerMM)
            try check("枠\(i+1) 全数字の余白",renderer.digits[i/7].allSatisfy {
                $0.boundingBoxOfPath.width <= inside.width && $0.boundingBoxOfPath.height <= inside.height
            })
        }
        for senderDigits in [false, true] {
            var minimum = CGFloat.infinity
            for n in 0...9 {
                let paths = try renderer.postal(String(repeating:String(n),count:7),sender:senderDigits)
                for (i,path) in paths.enumerated() {
                    let box = frames[i + (senderDigits ? 7 : 0)].inner
                    let glyph = path.boundingBoxOfPath
                    let dx = (glyph.midX - box.midX) / pointsPerMM
                    let dy = (glyph.midY - box.midY) / pointsPerMM
                    guard abs(dx) < 0.0001, abs(dy) < 0.0001 else {
                        throw BookError("郵便番号が枠の中心にありません。")
                    }
                    minimum = min(minimum, glyph.minX-box.minX, box.maxX-glyph.maxX,
                                  glyph.minY-box.minY, box.maxY-glyph.maxY)
                }
            }
            print("最小余白mm",senderDigits ? "差出人" : "宛先",minimum / pointsPerMM)
            try check(senderDigits ? "差出人7枠の全数字が中央で余白0.8mm以上" : "宛先7枠の全数字が中央で余白0.8mm以上",minimum >= 0.8 * pointsPerMM)
        }
        let shift = Adjustment(key:"架空A",x:12,y:-8)
        try store.saveAdjustment(shift)
        try check("別条件の初期値",try store.adjustment(for:"架空B") == Adjustment(key:"架空B"))
        try store.saveAdjustment(Adjustment(key:"架空B",x:-50,y:50))
        try check("条件別復元",try Store(url:url).adjustment(for:shift.key) == shift)
        do {
            try store.saveAdjustment(Adjustment(x:51))
            throw BookError("範囲外を受理")
        } catch let error as BookError where error.message.contains("補正範囲") {}
        try check("範囲外で保存値不変",try Store(url:url).adjustment() == Adjustment(key:"架空B",x:-50,y:50))
        let book = BookModel(url:url)
        book.setChecked([entries[2],entries[0]],true)
        book.query = "架空商事"
        try check("非表示も登録順",book.hiddenCount == 2 && book.printTargets == [entries[0],entries[2]])
        let originals = try entries.map { try renderer.render($0,sender,Adjustment()) }
        let calibration = Adjustment(key:"架空はがき条件",x:6,y:0)
        try store.saveAdjustment(calibration)
        let reopened = try Store(url:url)
        try check("右0.6mmは選択した印刷条件のみ",try reopened.adjustment() == calibration &&
                  reopened.adjustment(for:shift.key) == shift &&
                  reopened.adjustment(for:"未登録条件") == Adjustment(key:"未登録条件"))
        let calibrated = try entries.map { try renderer.render($0,sender,reopened.adjustment()) }
        for (a,b) in zip(originals,calibrated) {
            try check("全輪郭が右0.6mmのみ移動",a.paths.count == b.paths.count && zip(a.paths,b.paths).allSatisfy {
                let u = $0.boundingBoxOfPath, v = $1.boundingBoxOfPath
                return abs((v.midX-u.midX)/pointsPerMM-0.6)<0.0001 && abs(v.midY-u.midY)<0.0001
            })
        }
        try savePDF(calibrated,to:folder.appendingPathComponent("calibrated.pdf"))
        let corrected = try entries.map { try renderer.render($0,sender,shift) }
        for (a,b) in zip(originals,corrected) {
            try check("全輪郭の位置補正",a.paths.count == b.paths.count && zip(a.paths,b.paths).allSatisfy {
                let u = $0.boundingBoxOfPath, v = $1.boundingBoxOfPath
                return abs((v.midX-u.midX)/pointsPerMM-1.2)<0.0001 && abs((v.midY-u.midY)/pointsPerMM-0.8)<0.0001
            })
        }
        let proofs = try [DeveloperPage.marks,.address].map { try $0.render(renderer,Adjustment()) }
        try savePDF(proofs,to:folder.appendingPathComponent("developer.pdf"))
        try check("開発者用未測定拒否",!DeveloperPage.isMeasured("unknown"))
        let plain = folder.appendingPathComponent("proof.pdf")
        try savePDF(originals,to:plain)
        try savePDF(corrected,to:folder.appendingPathComponent("shifted.pdf"))
        let originalData = try Data(contentsOf:plain)
        do {
            try savePDF([],to:plain)
            throw BookError("空ページの保存を受理")
        } catch let error as BookError where error.message.contains("PDF") {}
        try check("失敗で既存PDF保持",try Data(contentsOf:plain) == originalData)
        // A regular file cannot be the parent directory, even with elevated privileges.
        do {
            try savePDF(originals,to:plain.appendingPathComponent("invalid.pdf"))
            throw BookError("書き込み不能な保存先を受理")
        } catch let error as CocoaError {
            print("書き込みエラー",error.code.rawValue)
        }
        try check("書き込み失敗で既存PDF保持",try Data(contentsOf:plain) == originalData)
        try check("PDF保存では記録なし",try store.loadHistory().isEmpty)
        for name in ["proof","shifted"] {
            guard let pdf = PDFDocument(url:folder.appendingPathComponent(name+".pdf")),pdf.pageCount == 3 else { throw BookError("ページ数") }
            for i in 0..<3 {
                let box = pdf.page(at:i)!.bounds(for:.mediaBox)
                print(name,i+1,box.width/pointsPerMM,box.height/pointsPerMM,"mm")
                try check("PDF実寸",abs(box.width/pointsPerMM-100)<0.01 && abs(box.height/pointsPerMM-148)<0.01)
            }
        }
        var long = entries[2]
        long.address = String(repeating:"試験町",count:8)
        long.building = "見本ビル１２３－４５６"
        var layoutPages = [try renderer.render(long,Sender(),Adjustment())]
        func fixture(_ address: String,_ building: String = "",_ from: Sender = Sender()) throws {
            var entry = entries[2]
            entry.address = address
            entry.building = building
            layoutPages.append(try renderer.render(entry,from,Adjustment()))
        }
        func ones(_ count: Int) -> String { String(repeating:"1",count:count) }
        try fixture(ones(24),ones(18))
        try fixture(ones(90),ones(27))
        for mark in ["、","。","）"] { try fixture(ones(21)+mark+"1") }
        try fixture(ones(20)+"（1")
        try fixture(ones(18)+"町12-34")
        try fixture("1","",Sender(enabled:true,postal:"0123456",address:"111",building:"222",surname:"試験"))
        try fixture("1",ones(20))
        try savePDF(layoutPages,to:folder.appendingPathComponent("layout.pdf"))
        try check("住所折返し・建物・差出人オフ",layoutPages[0].paths.count == 7+24+11+4+2)
        long.address = String(repeating:"試",count:150)
        do {
            _ = try renderer.render(long,Sender(),Adjustment())
            throw BookError("長文を受理")
        } catch let e as BookError where e.message.contains(long.label) && e.message.contains("住所") {
            print("PASS 長文拒否・対象表示")
        }
    }
}
