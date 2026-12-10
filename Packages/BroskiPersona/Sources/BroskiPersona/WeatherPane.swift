import SwiftUI

struct Forecast: Decodable, Sendable {
    struct Now: Decodable {
        let time: String
        let temperature_2m, apparent_temperature, wind_speed_10m: Double
        let relative_humidity_2m, weather_code, is_day: Int
    }
    struct Days: Decodable {
        let time: [String]
        let weather_code: [Int]
        let temperature_2m_max, temperature_2m_min: [Double]
        let precipitation_probability_max: [Int?]
    }
    let current: Now
    let daily: Days
    let timezone: String
    static func load(_ point: Point) async throws -> Forecast {
        try await Places.fetch(
            "https://api.open-meteo.com/v1/forecast",
            [
                "latitude": String(point.lat), "longitude": String(point.lon), "timezone": "auto",
                "forecast_days": "7",
                "current":
                    "temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m,is_day",
                "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max",
            ])
    }
    static func condition(_ code: Int, night: Bool = false) -> (String, String) {
        switch code {
        case 0: ("晴", night ? "moon.stars.fill" : "sun.max.fill")
        case 1, 2: ("多云", night ? "cloud.moon.fill" : "cloud.sun.fill")
        case 3: ("阴", "cloud.fill")
        case 45, 48: ("雾", "cloud.fog.fill")
        case 51...57: ("毛毛雨", "cloud.drizzle.fill")
        case 61...67, 80...82: ("雨", "cloud.rain.fill")
        case 71...77, 85, 86: ("雪", "cloud.snow.fill")
        case 95...99: ("雷暴", "cloud.bolt.rain.fill")
        default: ("未知", "questionmark.circle")
        }
    }
}

struct WeatherPane: View {
    let item: ToolWindow
    let point: Point
    let retry: Int
    private var forecast: Forecast? { item.lastForecast?.point == point ? item.lastForecast?.result : nil }
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error { Text(error).foregroundStyle(.orange) }
                if let f = forecast {
                    let n = f.current
                    let sky = Forecast.condition(n.weather_code, night: n.is_day == 0)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(point.name.isEmpty ? point.label : point.name).font(.title2.bold())
                        HStack {
                            Text("\(Int(n.temperature_2m.rounded()))°").font(
                                .system(size: 64, weight: .medium, design: .rounded))
                            Spacer()
                            Label(sky.0, systemImage: sky.1).font(.title)
                        }
                        Text(
                            "体感 \(Int(n.apparent_temperature.rounded()))°C    湿度 \(n.relative_humidity_2m)%    风速 \(n.wind_speed_10m.formatted()) km/h"
                        )
                        Text("\(n.time.replacingOccurrences(of:"T",with:" ")) · \(f.timezone)").font(.caption)
                    }.padding(22).foregroundStyle(.white)
                        .background(
                            LinearGradient(
                                colors: [
                                    n.is_day == 0 ? .indigo : Color(red: 0.09, green: 0.4, blue: 0.65),
                                    Color(red: 0.10, green: 0.20, blue: 0.37),
                                ], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 18))
                    days(f.daily)
                } else if error == nil {
                    ProgressView("正在获取天气")
                }
                Link("天气数据 · Open-Meteo", destination: URL(string: "https://open-meteo.com/")!).font(.caption)
            }.frame(maxWidth: 720).padding(20).padding(.top, PaneChrome.height - 8).frame(maxWidth: .infinity)
        }.lightScrollers(top: PaneChrome.height).task(id: retry) {
            error = nil
            if retry == 0, forecast != nil, let fetched = item.lastForecast?.fetched,
                fetched.timeIntervalSinceNow > -600
            {
                return
            }
            do {
                let result = try await Forecast.load(point)
                try Task.checkCancellation()
                item.lastForecast = (point, result, Date())
            } catch { if !Task.isCancelled { self.error = "更新失败，已有数据请以标注时间为准。\(error.localizedDescription)" } }
        }
    }
    private func days(_ d: Forecast.Days) -> some View {
        let count =
            [
                d.time.count, d.weather_code.count, d.temperature_2m_min.count, d.temperature_2m_max.count,
                d.precipitation_probability_max.count,
            ].min() ?? 0
        return VStack(spacing: 12) {
            HStack {
                Text("未来 \(count) 天").bold()
                Spacer()
                Text("降水概率       最低 / 最高 °C").font(.caption)
            }
            ForEach(0..<count, id: \.self) { i in
                let sky = Forecast.condition(d.weather_code[i])
                Divider()
                HStack {
                    Text(String(d.time[i].suffix(5)))
                    Label(sky.0, systemImage: sky.1)
                    Spacer()
                    Text(d.precipitation_probability_max[i].map { "\($0)%" } ?? "—").foregroundStyle(.secondary)
                    Text("\(Int(d.temperature_2m_min[i].rounded()))° / \(Int(d.temperature_2m_max[i].rounded()))°")
                        .frame(width: 90, alignment: .trailing)
                }.monospacedDigit()
            }
        }
    }
}
