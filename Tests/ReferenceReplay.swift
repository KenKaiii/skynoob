import AppKit

// Fixed positive and negative verification cases, including the observed 76-line workload.
@main struct ReferenceReplay {
    static func main() {
        let key = WindowKey(pid: 5, id: 7, bounds: CGRect(x: 0, y: 0, width: 1800, height: 1065))
        let box = CGRect(x: 1240, y: 84, width: 40, height: 40)
        let row = CGRect(x: 900, y: 234, width: 135, height: 20)
        var result = ""
        for count in [4, 12, 24, 40, 58, 76, 96] {
            let common = (0..<count).map { i in
                Block(text: "A coastal walk through the valley \(i) – 12 minutes", bounds: CGRect(x: 45 + (i%4)*340, y: 160 + (i/4)*31, width: 300, height: 23))
            }
            for linked in [false, true] {
                let name = linked ? "The winter trail 3 minutes" : "Notifications"
                let target = VisibleReference.Candidate(role: linked ? "AXLink" : "AXButton", name: name, bounds: box,
                                                        url: linked ? URL(string: "https://example.org/watch?id=123456789") : nil)
                let hit = ReferenceHit(target: target, point: target.center, window: key)
                let step = VisualStep(input: .click, point: hit.point, label: linked ? "first video" : "notifications", expected: .semantic,
                                      finishes: true, goal: linked ? "Click the first video" : "Click my notifications", referenceHit: hit)
                for i in 0..<6 {
                    let label = Block(text: name, bounds: i == 3 ? box : row, confidence: i == 2 ? 0.7 : 1)
                    let old = Sight(key: key, scale: 2, time: 1, blocks: common + (i == 1 ? [label] : []), tiles: [1], windows: [key])
                    let new = Sight(key: key, scale: 2, time: 3, blocks: common.reversed() + (i == 4 ? [] : [label]), tiles: [2], windows: [key])
                    let proved = new.proves(step, after: old, sent: i == 5 ? 3 : 2)
                    precondition(proved == (i == 0))
                    result += proved ? "1" : "0"
                }
            }
        }
        print(result)
    }
}
