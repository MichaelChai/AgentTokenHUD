import AgentTokenCore
import AppIntents
import AppKit
import Foundation

@main
enum AgentTokenHUDMain {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--snapshot") {
            runCLISnapshot(asJSON: args.contains("--json"))
            return
        }

        MainActor.assumeIsolated {
            let store = UsageStore()
            // Register @Dependency at the earliest point on every launch (including headless App Intent runs).
            AppDependencyManager.shared.add(dependency: store)

            let app = NSApplication.shared
            let delegate = AppDelegate(store: store)
            app.delegate = delegate
            app.run()
        }
    }

    /// Headless diagnostic mode (`AgentTokenHUD --snapshot [--json]`) to inspect parsed local logs from terminal.
    private static func runCLISnapshot(asJSON: Bool) {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let engine = MonitorEngine(settings: .load())
            let snap = await engine.refreshNow(waitForAsyncQuotas: true)
            if asJSON {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                if let data = try? encoder.encode(snap), let text = String(data: data, encoding: .utf8) {
                    print(text)
                }
            } else {
                print("=== AgentTokenHUD Local Snapshot (\(snap.generatedAt)) ===")
                print("Today Total: \(TokenFormatter.compactTokens(snap.totalTodayTokens.totalTokens)) (\(TokenFormatter.costUSD(snap.totalTodayCostUSD))) | Month Total: \(TokenFormatter.compactTokens(snap.totalMonthTokens.totalTokens))")
                for a in snap.agents {
                    print("\n[\(a.descriptor.displayName)] detected=\(a.isDetected) plan=\(a.planLabel ?? "-") sessions=\(a.sessions.count) today=\(TokenFormatter.compactTokens(a.todayTokens.totalTokens))")
                    for q in a.quotas {
                        let pct = q.remainingPercent.map { "rem=\(TokenFormatter.percent($0))" } ?? "tokens=\(TokenFormatter.compactTokens(q.localTokensInWindow))"
                        let reset = q.resetsAt.map { " reset=\(TokenFormatter.countdown(to: $0))" } ?? ""
                        print("  - \(q.displayTitle) [\(q.source.badgeText)]: \(pct)\(reset)")
                    }
                    for s in a.sessions.prefix(3) {
                        let speed = s.displayTokensPerSec.map { " @ \(TokenFormatter.speed($0))" } ?? ""
                        let reas = s.tokens.reasoning.map { " (reasoning: \(TokenFormatter.compactTokens($0)))" } ?? ""
                        print("  * \(s.title) | \(s.modelName) | \(TokenFormatter.compactTokens(s.tokens.totalTokens))\(reas)\(speed)")
                    }
                }
            }
            sem.signal()
        }
        sem.wait()
    }
}
