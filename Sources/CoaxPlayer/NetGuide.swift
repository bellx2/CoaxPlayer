import Foundation

/// J:COM の番組表（tvguide.myjcom.jp）から地上波の番組表を取る。公開の API ではなく、番組表のページが使うもの。
/// 局は「2_<サービス ID>_<ネットワーク ID>」で指し、地域によらず同じ。1 回の要求で、局と日の組をまとめて取れる
enum NetGuide {
    /// 今日から何日分を取るか（9 日先まで載っている）
    static let days = 9

    /// 局ごと（物理チャンネル）の番組。サービス ID かネットワーク ID が分からない局は取らない
    static func fetch(_ channels: [Channel]) async throws -> [String: [GuideEvent]] {
        let targets = channels.compactMap { channel -> (String, String, Int)? in
            guard let service = channel.serviceID, let network = channel.networkID else { return nil }
            return (channel.channel, "2_\(service)_\(network)", service)
        }
        guard !targets.isEmpty else { return [:] }
        // 日の境目の番組は前後の日の両方に入るので、番組 ID でまとめる
        var result: [String: [String: GuideEvent]] = [:]
        // 1 日ずつ、すべての局をまとめて取る
        for offset in 0..<days {
            let day = dayString(Date().addingTimeInterval(TimeInterval(offset) * 86_400))
            let ids = targets.map { "\($0.1)_\(day)" }
            var components = URLComponents(string: "https://tvguide.myjcom.jp/api/getEpgInfo/")!
            components.queryItems = [URLQueryItem(name: "channels", value: ids.joined(separator: ","))]
            let (data, response) = try await URLSession.shared.data(from: components.url!)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let decoded = try JSONDecoder().decode([String: [Program]].self, from: data)
            for (channel, site, service) in targets {
                for event in (decoded["\(site)_\(day)"] ?? []).compactMap({ $0.event(service: service) }) {
                    result[channel, default: [:]][event.id] = event
                }
            }
        }
        return result.mapValues { Array($0.values) }
    }

    /// API の 1 番組。使う項目だけ
    private struct Program: Decodable {
        let eventId: String
        let title: String
        let commentary: String?
        /// 日本時間の 20261211003500 の形
        let programStart: Int
        let programEnd: Int

        func event(service: Int) -> GuideEvent? {
            guard let id = Int(eventId), let start = NetGuide.parseTime(programStart),
                  let end = NetGuide.parseTime(programEnd) else { return nil }
            return GuideEvent(service: service, eventID: id, start: start, duration: Int(end.timeIntervalSince(start)),
                              title: title, text: commentary ?? "", items: [])
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = ProgramGuide.tokyo
        f.dateFormat = "yyyyMMddHHmmss"
        return f
    }()

    private static func parseTime(_ value: Int) -> Date? { timeFormatter.date(from: String(value)) }

    private static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = ProgramGuide.tokyo
        f.dateFormat = "yyyyMMdd"
        return f.string(from: date)
    }
}
