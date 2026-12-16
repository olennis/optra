import AppKit

// 앱별 고정 글자 (설정 > 일반 > "앱마다 같은 글자 쓰기", 기본 꺼짐).
//
// 규칙 (단위 테스트로 고정):
// 1. 앱 글자 후보: CFBundleName 의 ASCII 첫 글자 → 이름의 나머지 글자 → 홈 로우부터의 글자 순. 숫자는 글자가 모자랄 때만.
// 2. 한 번 정한 글자는 bundleID → 글자로 저장한다 (최근에 쓴 앱 50개).
// 3. 두 앱이 같은 글자를 저장하고 있으면 먼저 배정받은 앱이 갖는다. 진 앱은 이번에만 다른 글자를 쓰고(저장하지 않음)
//    그 글자는 배지 테두리를 점선으로 그려 "평소 글자가 아님"을 알린다. 고정 글자 자체에는 따로 표시하지 않는다.
// 4. 처음 보는 앱이 여럿이면 bundleID 사전순으로 정한다.
// 5. 같은 앱의 창이 여러 개면 가장 앞 창만 앱 글자를 쓰고, 나머지는 남은 글자 중 홈 로우부터 (저장하지 않음).

struct AppLetterRecord: Codable, Equatable {
    var bundleID: String
    var letter: String
    /// 배정 순서. 작을수록 먼저 배정받았다 (충돌 때 이 앱이 글자를 갖는다).
    var assigned: Int
    /// 마지막으로 쓴 순서. 50개를 넘으면 오래 안 쓴 앱부터 지운다.
    var used: Int
}

struct HintAssignment: Equatable {
    var letters: [CGWindowID: String] = [:]
    /// 다른 앱과 겹쳐 평소 글자 대신 받은 글자 (점선 테두리)
    var changed: Set<CGWindowID> = []
    /// 갱신된 저장 목록 (배정 순서대로)
    var records: [AppLetterRecord] = []
}

enum AppLetters {
    static let capacity = 50

    /// 앱 이름에 따른 글자 후보. keys 는 홈 로우 → 윗줄 → 아랫줄 → 숫자 순의 전체 키.
    static func candidates(name: String?, keys: [String]) -> [String] {
        let letters = keys.filter { $0.first?.isLetter == true }
        let digits = keys.filter { $0.first?.isLetter != true }
        var result: [String] = []
        for scalar in (name ?? "").unicodeScalars where scalar.isASCII {
            let letter = String(scalar).uppercased()
            if letters.contains(letter), !result.contains(letter) { result.append(letter) }
        }
        result += letters.filter { !result.contains($0) }
        return result + digits
    }

    /// windows 는 화면 배치 순서(왼쪽 위 → 오른쪽 아래). rank 가 작을수록 앞에 있는 창.
    static func assign(_ windows: [WindowInfo], records: [AppLetterRecord],
                       keys: [String] = HintKey.all.map(\.label)) -> HintAssignment {
        var result = HintAssignment()
        var taken = Set<String>()
        func take(_ id: CGWindowID, from candidates: [String]) -> Bool {
            guard let letter = candidates.first(where: { !taken.contains($0) }) else { return false }
            taken.insert(letter)
            result.letters[id] = letter
            return true
        }

        // 앱마다 가장 앞 창
        var front: [String: WindowInfo] = [:]
        for window in windows {
            guard let bundleID = window.bundleID else { continue }
            if let current = front[bundleID], current.rank <= window.rank { continue }
            front[bundleID] = window
        }

        var stored = Dictionary(records.filter { keys.contains($0.letter) }.map { ($0.bundleID, $0) },
                                uniquingKeysWith: { a, b in a.assigned <= b.assigned ? a : b })
        let present = stored.filter { front[$0.key] != nil }.values.sorted { $0.assigned < $1.assigned }
        let fresh = front.keys.filter { stored[$0] == nil }.sorted()

        // 저장된 글자: 먼저 배정받은 앱부터
        var losers: [String] = []
        for record in present {
            guard let window = front[record.bundleID] else { continue }
            if taken.contains(record.letter) {
                losers.append(record.bundleID)
            } else {
                taken.insert(record.letter)
                result.letters[window.id] = record.letter
            }
        }

        // 처음 보는 앱: bundleID 사전순으로 이름 글자 → 홈 로우 → 숫자
        var nextAssigned = (records.map(\.assigned).max() ?? 0) + 1
        for bundleID in fresh {
            guard let window = front[bundleID],
                  take(window.id, from: candidates(name: window.bundleName ?? window.appName, keys: keys)),
                  let letter = result.letters[window.id] else { continue }
            stored[bundleID] = AppLetterRecord(bundleID: bundleID, letter: letter, assigned: nextAssigned, used: 0)
            nextAssigned += 1
        }

        // 글자를 빼앗긴 앱: 이번에만 다른 글자 (저장하지 않음, 점선)
        for bundleID in losers {
            guard let window = front[bundleID],
                  take(window.id, from: candidates(name: window.bundleName ?? window.appName, keys: keys)) else { continue }
            result.changed.insert(window.id)
        }

        // 나머지 창(같은 앱의 뒤쪽 창, bundleID 없는 창): 남은 글자를 홈 로우부터
        for window in windows where result.letters[window.id] == nil {
            _ = take(window.id, from: keys)
        }

        // 지금 보이는 앱을 최근에 쓴 것으로 기록하고, 오래 안 쓴 앱부터 50개를 넘는 만큼 지운다.
        let nextUsed = (records.map(\.used).max() ?? 0) + 1
        for bundleID in front.keys { stored[bundleID]?.used = nextUsed }
        let kept = stored.values.sorted { ($0.used, -$0.assigned) > ($1.used, -$1.assigned) }.prefix(capacity)
        result.records = kept.sorted { $0.assigned < $1.assigned }
        return result
    }
}

/// 저장 위치: UserDefaults 의 "appLetters" (JSON). 기능을 켰을 때 선택기를 열면서만 쓴다.
enum AppLetterStore {
    static let key = "appLetters"

    static func load(_ defaults: UserDefaults = .standard) -> [AppLetterRecord] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([AppLetterRecord].self, from: data)) ?? []
    }

    static func save(_ records: [AppLetterRecord], _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: key) }
    }
}

// MARK: - VoiceOver 카드 라벨

enum CardAccessibility {
    /// "Safari, 제목, 바로 가기 A, 데스크탑 2" 순. 제목이 비었거나 앱 이름과 같으면 빼고,
    /// 지금 데스크탑의 창이면 위치를 빼고, 글자가 없으면(검색 중) 바로 가기를 뺀다.
    static func label(appName: String, title: String, hint: String?, location: WindowInfo.Location) -> String {
        var parts = [appName]
        if !title.isEmpty, title != appName { parts.append(title) }
        if let hint { parts.append(L10n.format("Shortcut %@", hint)) }
        switch location {
        case .visible: break
        case .otherSpace(let name): parts.append(name)
        case .minimized: parts.append(L10n.text("Minimized"))
        case .hidden: parts.append(L10n.text("Hidden"))
        }
        return parts.joined(separator: ", ")
    }
}
