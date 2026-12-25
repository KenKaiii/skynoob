import CoreGraphics
import Foundation
import ImageIO

/// What the pages looked at during one request showed, read on this Mac, so that a page it has left is not gone with its picture.
/// It belongs to that request, goes to the writer alone and is never saved.
@MainActor final class Glances {
    /// Takes the picture that is read. The one the model is sent is too coarse for small print: from it one number in four at 13 points came out wrong.
    typealias Taker = @Sendable (Shot) async -> (CGImage, CGRect)?
    typealias Reader = @Sendable (CGImage, CGRect) async -> [SeenLine]
    struct Look {
        let id = UUID()
        let step: Int
        var picture: (CGImage, CGRect)?
        var lines: [SeenLine]?
        init(step: Int) { self.step = step }
    }
    /// Looks not taken up yet, oldest first. The newest is the page on show and stays here.
    private(set) var looks = [Look]()
    private var last: [SeenLine]?, reading = false
    private(set) var pages = [String]()
    private static let most = 12, each = 600

    nonisolated static let sent: Taker = { shot in
        guard let source = CGImageSourceCreateWithData(shot.jpeg as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil).map { ($0, shot.bounds) }
    }
    nonisolated static let careful: Reader = { await Eyes.recognise($0, in: $1, careful: true) ?? [] }

    /// `holds`: whether that page is still on show once its picture has been taken; a picture that came too late is of the next one.
    func look(_ shot: Shot, step: Int, take: @escaping Taker, read: @escaping Reader, holds: @escaping @MainActor () -> Bool) {
        if looks.last?.step == step { looks.removeLast() }
        let look = Look(step: step)
        looks.append(look)
        settle()
        Task {
            let picture = await take(shot)
            guard let index = looks.firstIndex(where: { $0.id == look.id }) else { return }
            guard let picture, holds() else { looks.remove(at: index); return settle() }
            looks[index].picture = picture
            readAll(read)
        }
        readAll(read)
    }
    /// A one-step request has nothing to look back on, so nothing is read before the look after the first step. One page at a time:
    /// it is background work beside the next question.
    private func readAll(_ read: @escaping Reader) {
        guard !reading, looks.contains(where: { $0.step > 0 }), let index = looks.firstIndex(where: { $0.picture != nil }),
              let (picture, area) = looks[index].picture else { return }
        let id = looks[index].id
        reading = true; looks[index].picture = nil
        Task {
            let lines = await read(picture, area)
            reading = false
            if let index = looks.firstIndex(where: { $0.id == id }) { looks[index].lines = lines; settle() }
            readAll(read)
        }
    }
    private func settle() {
        while looks.count > 1, let lines = looks[0].lines {
            // What stands in the same place on the page before (a menu bar, a side list) is not what this page is about.
            guard let near = last ?? looks[1].lines else { return }
            let stayed = LocalSeek.fixed(lines, since: near), all = last == nil && stayed.count(where: { $0 }) * 5 >= lines.count * 4
            let shown = all ? lines : zip(lines, stayed).filter { !$0.1 }.map(\.0)
            last = lines
            let step = looks.removeFirst().step
            let text = LocalSeek.rows(shown).map(\.text).joined(separator: " · ").clipped(Self.each)
            guard !text.isEmpty, !pages.contains(where: { $0.hasSuffix(": " + text) }) else { continue }
            pages.append((step == 0 ? "at the start: " : "after step \(step): ") + text)
            if pages.count > Self.most { pages.removeFirst() }
        }
    }
}
