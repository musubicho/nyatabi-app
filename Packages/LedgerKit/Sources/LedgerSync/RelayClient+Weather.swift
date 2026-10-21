import Foundation
import LedgerDomain

public struct NoticeResolution: Hashable, Sendable, Decodable {
    public var resolution: String
    public var won: Bool

    public init(resolution: String, won: Bool) {
        self.resolution = resolution
        self.won = won
    }
}

extension RelayClient {
    private struct Notices: Decodable {
        var notices: [WeatherNotice]

        private struct Lossy: Decodable {
            var notice: WeatherNotice?

            init(from decoder: any Decoder) throws {
                notice = try? WeatherNotice(from: decoder)
            }
        }

        private enum CodingKeys: String, CodingKey { case notices }

        init(from decoder: any Decoder) throws {
            notices = try decoder.container(keyedBy: CodingKeys.self).decode([Lossy].self, forKey: .notices).compactMap(\.notice)
        }
    }
    private struct WeatherReminders: Decodable { var weatherReminders: Bool }

    public func proactiveNotices() async throws -> [WeatherNotice] {
        try await send("GET", "proactive/notices", as: Notices.self).value.notices
    }

    @discardableResult
    public func resolveNotice(id: String, resolution: String) async throws -> NoticeResolution {
        let body = try JSONSerialization.data(withJSONObject: ["resolution": resolution])
        return try await send("POST", "proactive/notices/\(id)/resolve", body: body, as: NoticeResolution.self).value
    }

    @discardableResult
    public func setWeatherReminders(_ enabled: Bool) async throws -> Bool {
        let body = try JSONSerialization.data(withJSONObject: ["enabled": enabled])
        return try await send("PUT", "account/weather-reminders", body: body, as: WeatherReminders.self).value.weatherReminders
    }
}
