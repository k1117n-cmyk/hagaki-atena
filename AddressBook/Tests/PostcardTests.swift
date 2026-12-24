import CoreText
import PDFKit

extension Test {
    @MainActor static func proof(_ url: URL, folder: URL) throws {
        let store = try Store(url: url)
        let entries = try store.appendCSV([first,second,third])
        let renderer = try Postcard(resources: URL(fileURLWithPath:"../Prototype/Fonts"))
        try companyPrefixProof(renderer, folder: folder)
        try organizationBottomProof(renderer, folder: folder)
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
        long.kind = .personal
        long.names = [Name(surname: "見本団体", title: "御中")]
        long.address = String(repeating:"試験町",count:8)
        long.building = "見本ビル１２３－４５６"
        var layoutPages = [try renderer.render(long,Sender(),Adjustment())]
        func fixture(_ address: String,_ building: String = "",_ from: Sender = Sender()) throws {
            var entry = long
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
        var joint = Sender(enabled: true, postal: "0123456", address: "架空県見本市",
                           surname: "試験", given: "太郎", secondSurname: "架空", secondGiven: "花子")
        let withSecondSurname = try renderer.render(long, joint, Adjustment())
        joint.secondSurname = ""
        let withoutSecondSurname = try renderer.render(long, joint, Adjustment())
        try check("連名では登録した2人目の姓を印字しない", withSecondSurname.paths == withoutSecondSurname.paths)

        joint.nameSelection = .second
        let sharedSurname = try renderer.render(long, joint, Adjustment())
        joint.secondSurname = "架空"
        let individual = try renderer.render(long, joint, Adjustment())
        let expected = Sender(enabled: true, postal: joint.postal, address: joint.address, surname: "架空", given: "花子")
        try check("2人目のみで本人の姓と名を印字", try renderer.render(long, expected, Adjustment()).paths == individual.paths)
        var inherited = expected
        inherited.surname = joint.surname
        try check("2人目のみで姓が空欄なら1人目の姓を使用",
                  try renderer.render(long, inherited, Adjustment()).paths == sharedSurname.paths)

        joint.nameSelection = .all
        joint.address = String(repeating: "架", count: 38)
        joint.building = String(repeating: "空", count: 10)
        let expanded = try renderer.render(entries[2], joint, Adjustment())
        let senderText = expanded.paths.dropFirst(14).filter { $0.boundingBoxOfPath.maxX <= 32 * pointsPerMM }
        let expandedBounds = Sample(paths: senderText).bounds
        let addressBottom = Sample(paths: Array(senderText.prefix(48))).bounds.minY
        let namesBottom = Sample(paths: Array(senderText.dropFirst(48))).bounds.minY
        try check("長い差出人の住所・建物名を欠けずに印字", senderText.count == 54)
        try check("差出人領域を上へ広げ、郵便番号枠を避けて下揃え",
                  expandedBounds.maxY > page.height - senderTopMM * pointsPerMM &&
                  expandedBounds.maxY <= page.height - senderExpandedTopMM * pointsPerMM + 0.000001 &&
                  abs(addressBottom - namesBottom) < 0.01 * pointsPerMM &&
                  abs(addressBottom - (page.height - senderBottomMM * pointsPerMM)) < 0.01 * pointsPerMM)
        print("差出人輪郭の実測上端・下端(mm)", (page.height - expandedBounds.maxY) / pointsPerMM,
              (page.height - expandedBounds.minY) / pointsPerMM)
        try savePDF([withSecondSurname, individual, expanded], to: folder.appendingPathComponent("sender.pdf"))
        let senderProof = PDFDocument(url: folder.appendingPathComponent("sender.pdf"))
        try check("差出人確認PDF 3ページ・100×148mm", senderProof?.pageCount == 3 &&
                  (0..<3).allSatisfy { index in
                      guard let box = senderProof?.page(at: index)?.bounds(for: .mediaBox) else { return false }
                      return abs(box.width / pointsPerMM - 100) < 0.01 && abs(box.height / pointsPerMM - 148) < 0.01
                  })

        var singleColumn = sender
        singleColumn.address = String(repeating: "架", count: 13) + "7"
        singleColumn.building = ""
        let standardColumns = try addressColumns(singleColumn.address, label: "差出人の住所", brush: renderer.brush,
                                                  size: 3.6, top: senderTopMM * pointsPerMM,
                                                  bottom: senderBottomMM * pointsPerMM, indent: 0)
        try check("標準の高さと字送りでは番地の末尾1字が次列", standardColumns?.map(\.count) == [13, 1])
        let lastCharacterPage = try renderer.render(entries[2], singleColumn, Adjustment())
        let lastCharacterText = lastCharacterPage.paths.dropFirst(14).filter { $0.boundingBoxOfPath.maxX <= 32 * pointsPerMM }
        let addressPaths = Array(lastCharacterText.prefix(14))
        let addressBounds = Sample(paths: addressPaths).bounds
        let nameBounds = Sample(paths: Array(lastCharacterText.dropFirst(14))).bounds
        let addressTopMM = (page.height - addressBounds.maxY) / pointsPerMM
        let addressBottomMM = (page.height - addressBounds.minY) / pointsPerMM
        let addressXs = addressPaths.map { $0.boundingBoxOfPath.midX }
        try check("差出人住所の末尾を同じ列に保ち、上側の余白を使用",
                  lastCharacterText.count == 14 + 4 &&
                  addressXs.max()! - addressXs.min()! < 0.2 * pointsPerMM &&
                  addressTopMM >= senderExpandedTopMM && addressTopMM < senderTopMM &&
                  abs(addressBottomMM - senderBottomMM) < 0.01 &&
                  abs(addressBounds.minY - nameBounds.minY) < 0.01 * pointsPerMM)
        let addressAdvance = (addressPaths[0].boundingBoxOfPath.midY - addressPaths[1].boundingBoxOfPath.midY) / pointsPerMM
        try check("上方へ広げて住所だけを0.1mm縮小", abs(addressAdvance - 3.5) < 0.01)
        print("末尾1字の住所輪郭 上端・下端・字送り(mm)", addressTopMM, addressBottomMM, addressAdvance)
        try savePDF([lastCharacterPage], to: folder.appendingPathComponent("sender-last-character.pdf"))

        long.address = String(repeating:"試",count:150)
        do {
            _ = try renderer.render(long,Sender(),Adjustment())
            throw BookError("長文を受理")
        } catch let e as BookError where e.message.contains(long.label) && e.message.contains("住所") {
            print("PASS 長文拒否・対象表示")
        }
    }

    static func companyPrefixProof(_ renderer: Postcard, folder: URL) throws {
        let size: CGFloat = 11
        let em = size * pointsPerMM
        let brush = try font(at: renderer.brush, size: em)
        let companion = try font(at: renderer.brush.deletingLastPathComponent()
            .appendingPathComponent("NotoSerifJP.ttf"), size: em)
        let ordinary = [Person(surname: "見本", givenName: "", honorific: "御中")]
        guard let ordinaryColumn = try nameColumns(ordinary, fontURL: renderer.brush, size: size,
                                                  recipient: true, wrap: false)?.first else {
            throw BookError("比較用の宛名が収まらない")
        }
        for prefix in ["（公社）", "(公社)"] {
            let companyName = prefix + "見本"
            let rows = try organizationRows(company: companyName, department: "", role: "",
                                           surname: "", given: "", honorific: nil)
            let columns = try nameColumns(rows, fontURL: renderer.brush, size: size, recipient: true, wrap: false)
            let horizontal = try (try? outline(prefix, font: brush, vertical: false))
                ?? outline(prefix, font: companion, vertical: false)
            let scale = min(1, 16 * pointsPerMM / horizontal.boundingBoxOfPath.width)
            var shrink = CGAffineTransform(scaleX: scale, y: scale)
            let expected = centered(horizontal.copy(using: &shrink)!, x: 0, y: 35 * pointsPerMM + em / 2)
            try check("\(prefix) は括弧を含めて左から右へ横一列", columns?.count == 1 &&
                      columns?.first?.first == expected)
            let suffix = columns?.first?.dropFirst() ?? []
            try check("\(prefix) の後ろに団体名と御中を縦書き", suffix.count == ordinaryColumn.count &&
                      zip(suffix, ordinaryColumn).allSatisfy { actual, ordinary in
                          let a = actual.boundingBoxOfPath
                          let b = ordinary.boundingBoxOfPath.offsetBy(dx: 0, dy: 5 * pointsPerMM - em)
                          return abs(a.minX - b.minX) < 0.0001 && abs(a.maxX - b.maxX) < 0.0001 &&
                              abs(a.minY - b.minY) < 0.0001 && abs(a.maxY - b.maxY) < 0.0001
                      })
            let person = [Person(surname: companyName, givenName: "")]
            let personalColumns = try nameColumns(person, fontURL: renderer.brush, size: size,
                                                  recipient: true, wrap: false)
            try check("\(prefix) は個人宛の姓では通常の縦書き", personalColumns?.first?.count == companyName.count)
        }

        var example = third
        example.company = "（公社）架空県みどり推進協会"
        let sample = try renderer.render(example.validated(), Sender(), Adjustment())
        let url = folder.appendingPathComponent("company-prefix.pdf")
        try savePDF([sample], to: url)
        let pdf = PDFDocument(url: url)
        let box = pdf?.page(at: 0)?.bounds(for: .mediaBox) ?? .zero
        try check("公社の確認PDFは1ページ・100×148mm", pdf?.pageCount == 1 &&
                  abs(box.width / pointsPerMM - 100) < 0.01 && abs(box.height / pointsPerMM - 148) < 0.01)
    }

    static func organizationBottomProof(_ renderer: Postcard, folder: URL) throws {
        var recipient = third
        recipient.address = "架空県見本市相生町五丁目二十七番地先"
        recipient.building = "試験総合会館中央管理事務室受付窓口"
        let company = "架空県広域環境整備事業推進協会"
        var samples = [Sample]()
        for prefix in ["（公社）", ""] {
            recipient.company = prefix + company
            for adjustment in [Adjustment(), Adjustment(y: 50)] {
                let sample = try renderer.render(recipient.validated(), Sender(), adjustment)
                let addressEnd = 7 + recipient.address.count
                let buildingEnd = addressEnd + recipient.building.count
                try check("組織宛の住所・建物名・団体名・御中を全て印字",
                          sample.paths.count == buildingEnd + (prefix.isEmpty ? 0 : 1) + company.count + "御中".count)
                let address = sample.paths[7..<addressEnd]
                let building = sample.paths[addressEnd..<buildingEnd]
                let name = sample.paths.dropFirst(buildingEnd)
                let limit = page.height - 120 * pointsPerMM
                try check("下補正\(adjustment.y / 10)mmでも組織宛の住所・建物名と団体名・御中はy=120mm以内",
                          [address, building, name].allSatisfy { paths in
                              paths.allSatisfy { $0.boundingBoxOfPath.minY >= limit - 0.000001 }
                          })
                print("組織宛の実測下端(mm)", [address, building, name].map { paths in
                    (page.height - Sample(paths: Array(paths)).bounds.minY) / pointsPerMM
                })
                samples.append(sample)
            }
        }
        try savePDF(samples, to: folder.appendingPathComponent("organization-bottom.pdf"))
    }
}
