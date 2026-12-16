// Checks WhatsAppMerge. Run:
//   swiftc -O -o /tmp/wamerge Shared/*.swift CopyCatSSD/WhatsAppMerge.swift tools/check_whatsapp_merge.swift -parse-as-library && /tmp/wamerge
import Foundation

struct Rng: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; var x = s; x ^= x >> 33; x = x &* 0xff51afd7ed558ccd; return x ^ (x >> 33) } }
struct Truth { let date: Date; let who: String; let text: String; let photo: Bool }

@main struct Check {
    static var failed = 0
    static func expect(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAIL", what) } }

    static func fmt(_ f: String, _ d: Date) -> String {
        let x = DateFormatter(); x.locale = Locale(identifier: "en_US_POSIX"); x.dateFormat = f; return x.string(from: d)
    }
    /// One export of messages `r`, the way an iPhone or an Android phone writes it.
    static func export(_ t: [Truth], _ r: Range<Int>, android: Bool, media: Bool, shift: TimeInterval = 0, rename: Bool = false) -> String {
        var out = ""
        for (n, i) in r.enumerated() {
            let m = t[i], d = m.date.addingTimeInterval(shift)
            let who = rename && m.who == "Mum" ? "Mummy" : m.who
            let stamp = fmt("yyyy-MM-dd-HH-mm-ss", m.date)
            let body: String
            if !m.photo { body = m.text }
            else if android { body = media ? "IMG-\(i).jpg (file attached)" : "<Media omitted>" }
            else { body = media ? "\u{200E}<attached: \(String(format: "%08d", n))-PHOTO-\(stamp).jpg>" : "\u{200E}image omitted" }
            out += android ? "\(fmt("dd/MM/yyyy, HH:mm", d)) - \(who): \(body)\n" : "[\(fmt("dd/MM/yyyy, h:mm:ss a", d))] \(who): \(body)\r\n"
        }
        return out
    }
    static func plain(_ m: [WAMessage]) -> [String] {
        m.map { "\($0.date!.timeIntervalSince1970)|\($0.attachment.map(WhatsAppMerge.mediaName) ?? "")|\($0.text)" }
    }

    static func main() {
        let words = ["ok", "好的", "lol", "👍", "where are you", "on my way", "see you tomorrow at the clinic", "two\nlines"]
        for seed in 0..<3000 {
            var g = Rng(s: UInt64(seed + 1) &* 0x9E3779B97F4A7C15)
            let android = seed % 2 == 1
            var d = Date(timeIntervalSince1970: 1_767_400_000)
            var t: [Truth] = []
            // A time shift is recognised from a few longer texts both exports share, so not in a tiny chat.
            let n = Int.random(in: (seed % 5 == 4 ? 80 : 30)...200, using: &g)
            for i in 0..<n {
                d += TimeInterval(Int.random(in: 0...400, using: &g) * (Bool.random(using: &g) ? 1 : 30))
                let x = words.randomElement(using: &g)!
                t.append(Truth(date: d, who: ["Mum", "Lonny", "阿九"].randomElement(using: &g)!, text: Int.random(in: 0..<3, using: &g) == 0 ? "\(x) #\(i) message" : x,
                               photo: Int.random(in: 0..<8, using: &g) == 0))
            }
            // Three overlapping windows, each starting and ending later.
            let a = 0..<(n * 5 / 10), b = (n * 2 / 10)..<(n * 8 / 10), c = (n * 6 / 10)..<n
            let shift: TimeInterval = seed % 5 == 4 ? -3600 : 0
            var files = [export(t, a, android: android, media: true, shift: shift), export(t, b, android: android, media: true, rename: true), export(t, c, android: android, media: true)]
            if seed % 3 == 0 { files.shuffle(using: &g) }
            let whole = WhatsAppParser.parse(export(t, 0..<n, android: android, media: true))
            let got = WhatsAppMerge.join(files)
            // Within one minute Android gives no order, so compare those as sets.
            let same = android ? plain(got).sorted() == plain(whole).sorted() : plain(got) == plain(whole)
            expect(same, "windows seed \(seed): \(got.count) of \(whole.count)")
            expect(got.enumerated().allSatisfy { $0 == $1.id }, "ids \(seed)")

            // The same export again, then without media, changes nothing but keeps the photos.
            let bare = WhatsAppMerge.join([export(t, 0..<n, android: android, media: true), export(t, 0..<n, android: android, media: false)])
            expect(plain(bare) == plain(whole), "no media seed \(seed): \(bare.count) of \(whole.count)")
            let back = WhatsAppMerge.join([export(t, 0..<n, android: android, media: false), export(t, 0..<n, android: android, media: true)])
            expect(plain(back) == plain(whole), "media later seed \(seed)")

            // Messages cleared in WhatsApp stay, in place.
            let keep = t.indices.filter { $0 % 7 != 3 || $0 == n - 1 }
            let cleared = keep.map { t[$0] }
            let restored = WhatsAppMerge.join([export(t, 0..<(n - 1), android: android, media: false), export(cleared, 0..<cleared.count, android: android, media: false)])
            let bareWhole = WhatsAppParser.parse(export(t, 0..<n, android: android, media: false))
            expect(android ? plain(restored).sorted() == plain(bareWhole).sorted() : plain(restored) == plain(bareWhole), "cleared seed \(seed): \(restored.count) of \(bareWhole.count)")
        }
        let rn = WhatsAppMerge.join(["[01/02/2026, 8:00:00 AM] Mum: first\n[01/02/2026, 8:00:05 AM] Mum: second\n[01/02/2026, 8:00:09 AM] Mum: \u{200E}<attached: 00000003-PHOTO-a.jpg>\n",
                                     "[01/02/2026, 8:00:05 AM] Mummy: second\n[01/02/2026, 8:00:09 AM] Mummy: \u{200E}image omitted\n"])
        expect(rn.map(\.sender) == ["Mummy", "Mummy", "Mummy"] && rn[2].attachment != nil, "renamed contact")
        // Edited later; the shared text reads back the same.
        let e = WhatsAppMerge.join(["[01/02/2026, 8:00:00 AM] Mum: come at 5\n", "[01/02/2026, 8:00:00 AM] Mum: come at 6 \u{200E}<This message was edited>\n[01/02/2026, 9:00:00 AM] Mum: ok\n"])
        expect(e.count == 2 && e[0].text.hasPrefix("come at 6"), "edited")
        // Month first is only visible in the second file.
        let mf = WhatsAppMerge.join(["[1/2/26, 8:00:00 AM] Mum: first\n", "[1/2/26, 8:00:00 AM] Mum: first\n[1/25/26, 8:00:00 AM] Mum: second\n"])
        expect(mf.count == 2, "month first \(mf.count)")
        let gap = WhatsAppMerge.join(["[05/02/2026, 8:00:00 AM] Mum: new\n", "[20/01/2026, 8:00:00 AM] Mum: old\n"])
        expect(gap.map(\.text) == ["old", "new"], "no overlap")
        expect(plain(WhatsAppParser.parse(WhatsAppMerge.text(e))) == plain(e), "shared text")
        // Speed: 40,000 messages twice.
        var t: [Truth] = []; for i in 0..<60_000 { t.append(Truth(date: Date(timeIntervalSince1970: 1_700_000_000 + Double(i * 97)), who: "Mum", text: i % 2 == 0 ? "ok" : "message number \(i)", photo: false)) }
        let f1 = export(t, 0..<40_000, android: false, media: true), f2 = export(t, 20_000..<60_000, android: false, media: true)
        let p = Date(); _ = WhatsAppParser.parse(f1); _ = WhatsAppParser.parse(f2); let parse = Date().timeIntervalSince(p)
        let s = Date(); let big = WhatsAppMerge.join([f1, f2]); print(String(format: "60,000 messages: parse %.2fs, parse+merge %.2fs", parse, Date().timeIntervalSince(s)))
        expect(big.count == 60_000, "big \(big.count)")
        print(failed == 0 ? "all passed" : "\(failed) failed"); exit(failed == 0 ? 0 : 1)
    }
}
