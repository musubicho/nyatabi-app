import AppDiagnostics
import Foundation

enum ExchangeRateFetcher {
    struct Result {
        var rates: [String: Decimal]
        var asOf: String
    }

    enum FetchError: LocalizedError {
        case unsupportedBase(String)
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedBase(let code): String(localized: "The European Central Bank has no rate for \(code). Please enter it manually.")
            case .http: String(localized: "Couldn't get the exchange rate. Try again later or enter it manually.")
            }
        }
    }

    private struct Response: Decodable {
        var date: String
        var rates: [String: Decimal]
    }

    static func manualRate(_ text: String) -> Decimal? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: "^[0-9]+([.,][0-9]+)?$", options: .regularExpression) != nil,
              let rate = Decimal(string: value.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX")),
              !rate.isNaN, rate > 0 else { return nil }
        return rate
    }

    static func fetch(settlement: String, currencies: [String], session: URLSession = .shared) async throws -> Result {
        guard var components = URLComponents(string: "https://api.frankfurter.dev/v1/latest") else { throw URLError(.badURL) }
        components.queryItems = [
            URLQueryItem(name: "base", value: settlement),
            URLQueryItem(name: "symbols", value: currencies.joined(separator: ",")),
        ]
        guard let url = components.url else { throw URLError(.badURL) }
        let request = URLRequest(url: url, timeoutInterval: 12)
        let (data, response) = try await NetworkDiagnostics.data(for: request, session: session, operation: "exchangeRates")
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw FetchError.unsupportedBase(settlement) }
        guard status == 200 else { throw FetchError.http(status) }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let inverted = decoded.rates.compactMapValues { quote -> Decimal? in
            guard quote > 0 else { return nil }
            var value = 1 / quote
            var rounded = Decimal()
            NSDecimalRound(&rounded, &value, 8, .plain)
            return rounded
        }
        return Result(rates: inverted, asOf: decoded.date)
    }
}
