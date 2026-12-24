import AppKit
import PDFKit

// hagaki.jpg, 1200 dpi. records/codex-frame-scan-20261222/frames.csv, columns 7–14.
let profileID = "hagaki-20261222"
let frames = [
    PostalFrame(44.363, 49.993, 12.418, 20.334, 43.749, 50.607, 11.825, 20.906),
    PostalFrame(51.475, 57.105, 12.409, 20.304, 50.84, 57.719, 11.795, 20.875),
    PostalFrame(58.587, 64.217, 12.378, 20.273, 57.973, 64.81, 11.786, 20.866),
    PostalFrame(65.995, 71.646, 12.368, 20.284, 65.614, 72.027, 11.987, 20.665),
    PostalFrame(72.811, 78.462, 12.36, 20.255, 72.43, 78.864, 11.957, 20.636),
    PostalFrame(79.647, 85.278, 12.33, 20.247, 79.245, 85.659, 11.949, 20.606),
    PostalFrame(86.442, 92.093, 12.322, 20.239, 86.061, 92.474, 11.941, 20.598),
    PostalFrame(5.608, 9.333, 123.502, 129.767, 5.333, 9.609, 123.248, 130.042),
    PostalFrame(9.609, 13.355, 123.484, 129.75, 9.333, 13.63, 123.23, 130.025),
    PostalFrame(13.63, 17.356, 123.467, 129.733, 13.355, 17.631, 123.213, 130.029),
    PostalFrame(18.604, 22.372, 123.446, 129.732, 18.35, 22.647, 123.192, 130.007),
    PostalFrame(22.647, 26.394, 123.429, 129.715, 22.372, 26.669, 123.175, 129.99),
    PostalFrame(26.669, 30.373, 123.411, 129.698, 26.394, 30.648, 123.157, 129.973),
    PostalFrame(30.648, 34.395, 123.394, 129.681, 30.373, 34.649, 123.14, 129.956),
]

struct PostalFrame {
    let inner, exclusion: CGRect
    let outerTop: CGFloat

    init(_ l: CGFloat, _ r: CGFloat, _ t: CGFloat, _ b: CGFloat,
         _ ol: CGFloat, _ or: CGFloat, _ ot: CGFloat, _ ob: CGFloat) {
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: x * pointsPerMM, y: page.height - (y+h)*pointsPerMM,
                   width: w*pointsPerMM, height: h*pointsPerMM)
        }
        inner = rect(l,t,r-l,b-t)
        exclusion = rect(ol-1,ot-1,or-ol+2,ob-ot+2)
        outerTop = ot
    }
}

func addressColumns(_ text: String, label: String, brush: URL, size: CGFloat,
                    top: CGFloat, bottom: CGFloat, indent: CGFloat) throws -> [[CGPath]]? {
    let cells: [VerticalCell]
    do { cells = try verticalCells(text, fontURL: brush, emMM: size, address: true) }
    catch { throw BookError("\(label) \(error)") }
    var columns = [[CGPath]]()
    var start = 0
    while start < cells.count {
        let origin = top + (start == 0 ? indent : 0)
        var y = origin
        var end = start
        var paths = [CGPath?]()
        while end < cells.count {
            let cell = cells[end]
            let path = cell.positioned(x: 0, top: y)
            guard y + cell.advance <= bottom + 0.000001 else { break }
            if let box = path?.boundingBoxOfPath, box.minY < page.height-bottom || box.maxY > page.height-top { break }
            paths.append(path)
            y += cell.advance
            end += 1
        }
        if end < cells.count {
            while end > start {
                if "、。，．」』）】〉》〕］｝！？".contains(cells[end].first) ||
                    "「『（【〈《〔［｛".contains(cells[end-1].first) {
                    end -= 1
                } else if cells[end].partOfNumber && cells[end-1].partOfNumber {
                    var first = end
                    while first > start && cells[first-1].partOfNumber { first -= 1 }
                    let length = cells[first...].prefix { $0.partOfNumber }.reduce(CGFloat.zero) { $0 + $1.advance }
                    guard first > start && length <= bottom-top else { break }
                    end = first
                } else { break }
            }
        }
        guard end > start else { return nil }
        let column = paths.prefix(end-start).compactMap { $0 }
        guard !column.isEmpty else { return nil }
        columns.append(column)
        start = end
    }
    return columns
}

struct Postcard {
    let brush: URL
    let digits: [[CGPath]]
    init(resources: URL) throws {
        brush = resources.appendingPathComponent("YujiSyuku-Regular.ttf")
        let sans = resources.appendingPathComponent("NotoSansJP.ttf")
        digits = try [0,7].map { offset in
            let group = frames[offset..<(offset+7)]
            for half in stride(from: offset == 0 ? 40 : 32, through: offset == 0 ? 28 : 16, by: -1) {
                let face = try font(at: sans, size: CGFloat(half)/2)
                let paths = try (0...9).map { try outline(String($0),font: face,vertical: false) }
                if group.allSatisfy({ frame in
                    let inside = frame.inner.insetBy(dx: 0.8*pointsPerMM, dy: 0.8*pointsPerMM)
                    return paths.allSatisfy { $0.boundingBoxOfPath.width <= inside.width && $0.boundingBoxOfPath.height <= inside.height }
                }) { return paths }
            }
            throw BookError("郵便番号が実測枠に収まりません。")
        }
    }

    func postal(_ value: String, sender: Bool) throws -> [CGPath] {
        guard value.count == 7 else { throw BookError("郵便番号は7桁です。") }
        return try value.enumerated().map { i, char in
            guard let n = char.wholeNumberValue, (0...9).contains(n) else { throw BookError("郵便番号が不正です。") }
            let box = frames[i + (sender ? 7 : 0)].inner
            return centered(digits[sender ? 1 : 0][n], x: box.midX, y: page.height-box.midY)
        }
    }

    func address(_ r: Recipient, bottomMM: CGFloat) throws -> [CGPath] {
        for step in stride(from: 50, through: 35, by: -1) {
            let size = CGFloat(step)/10
            func columns(_ text: String, _ building: Bool) throws -> [[CGPath]]? {
                try addressColumns(text,label: building ? "建物名" : "住所",brush: brush,size: size,
                                   top: 32*pointsPerMM,bottom: bottomMM*pointsPerMM,indent: building ? size*3*pointsPerMM : 0)
            }
            guard let main = try columns(r.address,false), let extra = try columns(r.building,true) else { continue }
            var result = [CGPath]()
            var limit = 90.5 * pointsPerMM
            var fits = true
            for (i, paths) in (main+extra).enumerated() {
                var move = CGAffineTransform(translationX: (87.5-CGFloat(i)*(size+2))*pointsPerMM, y: 0)
                let column = paths.map { $0.copy(using: &move)! }
                let box = Sample(paths: column).bounds
                guard box.minX >= 68.5*pointsPerMM, box.maxX <= limit else { fits = false; break }
                limit = box.minX - 1.5*pointsPerMM
                result += column
            }
            if fits { return result }
        }
        throw BookError("住所・建物名が収まりません。")
    }

    func render(_ r: Recipient, _ sender: Sender, _ adjustment: Adjustment) throws -> Sample {
        do {
            let contact = r.names[0]
            let names = r.kind == .personal
                ? r.names.map { Person(surname: $0.surname, givenName: $0.given, honorific: $0.title) }
                : try organizationRows(company: r.company,department: r.department,role: r.role,
                                       surname: contact.surname,given: contact.given,honorific: contact.title)
            let bottomMM = r.kind == .company
                ? organizationRecipientBottomMM - CGFloat(max(0, adjustment.y)) / 10
                : standardRecipientBottomMM
            var text = try address(r, bottomMM: bottomMM) + recipientPaths(names, fontURL: brush, bottomMM: bottomMM)
            var numbers = try postal(r.postal,sender: false)
            if sender.enabled {
                var input = try SenderInput(address: sender.address, rows: sender.printedNames)
                input.building = sender.building
                text += try senderPaths(input,fontURL: brush)
                numbers += try postal(sender.postal,sender: true)
            }
            for path in text where frames.contains(where: { $0.exclusion.intersects(path.boundingBoxOfPath) }) {
                throw BookError("文字が郵便番号枠に重なります。")
            }
            var shift = CGAffineTransform(translationX: CGFloat(adjustment.x)*pointsPerMM/10,
                                          y: -CGFloat(adjustment.y)*pointsPerMM/10)
            let sample = Sample(paths: (numbers+text).map { $0.copy(using: &shift)! })
            guard page.contains(sample.bounds) else { throw BookError("補正後の文字が用紙からはみ出します。") }
            return sample
        } catch {
            let message = (error as? BookError)?.message ?? String(describing: error)
            throw BookError("\(r.label)　\(message)")
        }
    }
}

func savePDF(_ pages: [Sample], to url: URL) throws {
    var box = page
    let data = NSMutableData()
    guard !pages.isEmpty, let consumer = CGDataConsumer(data: data),
          let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw BookError("PDFを作成できません。") }
    for sample in pages {
        context.beginPDFPage(nil)
        sample.draw(context)
        context.endPDFPage()
    }
    context.closePDF()
    guard PDFDocument(data: data as Data)?.pageCount == pages.count else { throw BookError("PDFのページ数が一致しません。") }
    try (data as Data).write(to: url,options: .atomic)
}

enum DeveloperPage {
    case marks, address
    var title: String { self == .marks ? "中心十字・目盛り" : "架空宛名" }

    static func isMeasured(_ id: String) -> Bool {
        id == "hagaki-20261222" && frames.count == 14 &&
            frames.allSatisfy { !$0.inner.isEmpty && page.contains($0.inner) }
    }

    func render(_ renderer: Postcard, _ value: Adjustment) throws -> Sample {
        guard Self.isMeasured(profileID) else { throw BookError("未測定の用紙では試し刷りできません。") }
        if self == .address {
            let target = Recipient(postal:"0123456",address:"架空県見本市1-2",building:"桜101",
                                   names:[Name(surname:"見本",given:"太郎")])
            let sender = Sender(enabled:true,postal:"9876543",address:"見本市1-2",building:"桜101",
                                surname:"試験",given:"花子")
            return try renderer.render(target,sender,value)
        }
        let mm = pointsPerMM
        func bar(_ x: CGFloat,_ y: CGFloat,_ width: CGFloat,_ height: CGFloat) -> CGPath {
            CGPath(rect:CGRect(x:x,y:y,width:width*mm,height:height*mm),transform:nil)
        }
        var marks = frames.flatMap { frame in
            [bar(frame.inner.midX-mm,frame.inner.midY-0.05*mm,2,0.1),
             bar(frame.inner.midX-0.05*mm,frame.inner.midY-mm,0.1,2)]
        }
        marks += [bar(25*mm,50*mm,50,0.1),bar(25*mm,50*mm,0.1,50)]
        for tick in 0...50 {
            let length: CGFloat = tick % 10 == 0 ? 2 : 1
            marks += [bar((25+CGFloat(tick))*mm,50*mm,0.1,length),
                      bar(25*mm,(50+CGFloat(tick))*mm,length,0.1)]
        }
        var shift = CGAffineTransform(translationX: CGFloat(value.x)*mm/10,y: -CGFloat(value.y)*mm/10)
        return Sample(paths:marks.map { $0.copy(using:&shift)! })
    }
}
