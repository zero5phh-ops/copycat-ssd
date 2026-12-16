// Checks LineParser, and joining LINE exports. Run:
//   swiftc -O -o /tmp/linecheck Shared/*.swift CopyCatSSD/WhatsAppMerge.swift tools/check_line.swift -parse-as-library && /tmp/linecheck
import Foundation

struct Rng: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; var x = s; x ^= x >> 33; x = x &* 0xff51afd7ed558ccd; return x ^ (x >> 33) } }
struct Truth: Equatable { let date: Date; let who: String?; let text: String }

@main struct Check {
    static var failed = 0
    static func expect(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAIL", what) } }
    static func fmt(_ f: String, _ d: Date, _ loc: String = "en_US_POSIX") -> String {
        let x = DateFormatter(); x.locale = Locale(identifier: loc); x.amSymbol = "午前"; x.pmSymbol = "午後"; x.dateFormat = f; return x.string(from: d)
    }
    static func at(_ s: String) -> Date { let x = DateFormatter(); x.locale = Locale(identifier: "en_US_POSIX"); x.dateFormat = "yyyy-MM-dd HH:mm"; return x.date(from: s)! }

    static let styles = ["yyyy/MM/dd EEE", "yyyy/MM/dd(ja)", "yyyy.MM.dd EEEE", "EEE, MM/dd/yyyy", "EEE, dd/MM/yyyy"]
    static func export(_ t: ArraySlice<Truth>, _ style: Int, saved: Date) -> String {
        let nl = style % 2 == 1 ? "\r\n" : "\n"
        var out = (style == 1 ? "\u{FEFF}[LINE] Aliceとのトーク履歴" : "[LINE] Chat history with Alice") + nl + "Saved on: \(fmt("yyyy/MM/dd, HH:mm", saved))" + nl
        var last = ""
        for m in t {
            let day = style == 1 ? fmt("yyyy/MM/dd", m.date) + "(" + fmt("EEEEE", m.date, "ja_JP") + ")" : fmt(styles[style], m.date)
            if day != last { out += nl + day + nl; last = day }
            let body = m.text.contains("\n") ? "\"" + m.text.replacingOccurrences(of: "\n", with: nl) + "\"" : m.text
            let time = fmt(style == 1 ? "ahh:mm" : "HH:mm", m.date)
            out += m.who == nil ? (style == 1 ? "\(time)\t\(body)\(nl)" : "\(time)\t\t\(body)\(nl)") : "\(time)\t\(m.who!)\t\(body)\(nl)"
        }
        return out
    }
    static func plain(_ m: [WAMessage]) -> [String] { m.map { "\($0.date?.timeIntervalSince1970 ?? -1)|\($0.sender ?? "-")|\($0.text)" } }
    static func plain(_ t: ArraySlice<Truth>) -> [String] { t.map { "\($0.date.timeIntervalSince1970)|\($0.who ?? "-")|\($0.text)" } }

    static func main() {
        let ja = "[LINE] Bとのトーク履歴\r\n保存日時：2021/04/30 午後1:16\r\n\r\n2021/1/1(金)\r\n午前11:24\tA\t[動画]\r\n午後12:03\tA\tあいうえお\r\n午前12:30\tBがメッセージの送信を取り消しました\r\n午後05:38\tB\t\"かこくけこ\r\nさしすせそ\"\r\n午後08:55\tB\t\"Zoom\r\nhttps://x.test\r\n\r\nID: 0\r\n\r\n\r\n\"\r\n\r\n2021/01/02(土)\r\n午後08:35\tA\t☎ 通話をキャンセルしました\r\n"
        let j = LineParser.parse(ja)
        expect(LineParser.isExport(ja) && LineParser.chatName(ja) == "B", "ja name")
        expect(j.count == 6 && j[0].date == at("2021-01-01 11:24") && j[1].date == at("2021-01-01 12:03") && j[2].sender == nil && j[2].date == at("2021-01-01 00:30")
               && j[3].text == "かこくけこ\nさしすせそ" && j[4].text == "Zoom\nhttps://x.test\n\nID: 0" && j[5].date == at("2021-01-02 20:35") && j[5].text.hasPrefix("☎"), "ja sample")

        // A date inside a quoted message is text; a lone quote mark must not swallow the next day.
        let q = LineParser.parse("[LINE] Chat history with X\nSaved on: 2026/03/08, 22:10\n\n2026/01/25 Sun\n07:53\tX\t\"hello\n07:54\tX\t\"plan:\n2026/02/01\nok\"\n07:55\tX\t\"quoted\"\n\n2026/01/26 Mon\n24:05\tX\tnext\tday\n")
        expect(q.count == 4 && q[0].text == "\"hello" && q[1].text == "plan:\n2026/02/01\nok" && q[2].text == "\"quoted\"" && q[3].date == at("2026-01-26 00:05") && q[3].text == "next\tday", "quotes")
        let q2 = LineParser.parse("[LINE] Chat history with X\nSaved on: x\n\n2026/01/25 Sun\n07:53\tX\t\"hello\n\n2026/01/26 Mon\n07:00\tX\tyo\n")
        expect(q2.count == 2 && q2[0].text == "\"hello" && q2[1].date == at("2026-01-26 07:00"), "lone quote before a day")
        let zh = "[LINE] 與小明的聊天記錄\n儲存日期：2021/04/30 13:16\n\n2021/04/05（週一）\n下午03:07\t小明\t好\n3:08 PM\t小明\tok\n"
        let z = LineParser.parse(zh)
        expect(LineParser.chatName(zh) == "小明" && z.count == 2 && z[0].date == at("2021-04-05 15:07") && z[1].date == at("2021-04-05 15:08"), "zh")
        expect(LineParser.chatName("[LINE] 家族のトーク履歴\n") == "家族" && LineParser.chatName("[LINE] Something new X\n") == "Something new X", "names")
        // Only the weekday can tell 9 March from 3 September.
        expect(LineParser.parse("[LINE] Chat history with X\n\nSun, 09/03/2017\n10:00\tX\thi\n")[0].date == at("2017-09-03 10:00"), "weekday month first")
        expect(LineParser.parse("[LINE] Chat history with X\n\nThu, 09/03/2017\n10:00\tX\thi\n")[0].date == at("2017-03-09 10:00"), "weekday day first")
        for s in ["", "hello", "[14/12/2026, 3:18:22 PM] Mum: hi\n", "see [LINE] later"] { expect(!LineParser.isExport(s), "not LINE: \(s)") }

        let words = ["ok", "好的", "[Photo]", "[Sticker]", "where are you", "two\nlines", "a\n\nb \"c\"\nd", "x: y", "https://a.test/1?b=2", "12:30 lunch", "\"hi\""]
        for seed in 0..<2000 {
            var g = Rng(s: UInt64(seed + 1) &* 0x9E3779B97F4A7C15)
            let style = seed % styles.count, n = Int.random(in: 20...200, using: &g)
            var d = at("2026-01-02 00:00"), t: [Truth] = []
            for i in 0..<n {
                d += TimeInterval(60 * Int.random(in: 0...400, using: &g))
                let who: String? = Int.random(in: 0..<12, using: &g) == 0 ? nil : ["Alice", "Lonny", "阿九 👍"].randomElement(using: &g)!
                t.append(Truth(date: d, who: who, text: who == nil ? "Alice unsent a message." : words.randomElement(using: &g)! + (Bool.random(using: &g) ? " #\(i)" : "")))
            }
            let whole = export(t[...], style, saved: d)
            expect(plain(LineParser.parse(whole)) == plain(t[...]), "parse \(styles[style]) seed \(seed)")
            // What "share" writes for a joined chat reads back the same.
            expect(plain(LineParser.parse(LineParser.text(LineParser.parse(whole), chat: "Alice"))) == plain(t[...]), "round trip seed \(seed)")
            let a = t[0..<(n * 6 / 10)], b = t[(n * 4 / 10)..<n]
            let got = WhatsAppMerge.join([export(a, style, saved: a.last!.date), export(b, style, saved: d)], app: .line)
            expect(plain(got).sorted() == plain(t[...]).sorted(), "join seed \(seed): \(got.count) of \(n)")
            expect(zip(got, got.dropFirst()).allSatisfy { $0.date! <= $1.date! }, "order seed \(seed)")
        }

        // On disk: a text share and a file share, exported again later; nothing lost, counted as one.
        let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent("linecheck-" + UUID().uuidString)
        try! fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        let t = (0..<50).map { Truth(date: at("2026-01-02 08:00") + Double($0 * 3600), who: "Alice", text: "message \($0)") }
        let file = tmp.appendingPathComponent("[LINE] Chat with Alice.txt")
        try! Data(export(t[...], 0, saved: t[49].date).utf8).write(to: file)
        let dest = tmp.appendingPathComponent("LINE/Alice")
        let first = try! LineArchive.stage(files: [], texts: ["hi", export(t[0..<30], 0, saved: t[29].date).trimmingCharacters(in: .whitespacesAndNewlines)], in: tmp)!
        try! WhatsAppArchive.merge(first.folder, into: dest)
        let second = try! LineArchive.stage(files: [file], texts: [], in: tmp)!
        try! WhatsAppArchive.merge(second.folder, into: dest)
        let chat = WhatsAppMerge.load(dest, app: .line)!
        expect(first.name == "Alice" && second.name == "Alice" && first.messages == 30 && second.messages == 50, "stage")
        expect(chat.messages.count == 50 && chat.exports == 1, "continued export: \(chat)")
        expect((try? fm.contentsOfDirectory(atPath: dest.appendingPathComponent("Earlier exports").path).count) == 1, "older text kept")
        expect((try! LineArchive.stage(files: [], texts: ["[LINE] something else entirely"], in: tmp)) == nil, "unreadable stays a note")
        try? fm.removeItem(at: tmp)
        print(failed == 0 ? "all passed" : "\(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
