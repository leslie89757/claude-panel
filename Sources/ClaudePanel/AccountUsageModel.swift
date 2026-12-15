import Foundation
import Combine

struct AccountUsage: Decodable {
    let email: String?
    let plan: String?
    let sessionPercent: Int
    let sessionResetsAt: Double?
    let weekPercent: Int
    let weekResetsAt: Double?
    let fetchedAt: Double?
    let hasData: Bool?
    let stale: Bool?
    let error: String?
}

final class AccountUsageModel: ObservableObject {
    @Published private(set) var usage: AccountUsage?
    @Published private(set) var loading = false
    @Published private(set) var error: String?

    private let query = QueryService()
    private var timer: Timer?
    private var inFlight = false
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        refresh()
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        guard !inFlight else { return }
        inFlight = true
        if usage == nil {
            loading = true
        }
        DispatchQueue.global(qos: .utility).async {
            do {
                let response: AccountUsage = try self.query.decode(
                    AccountUsage.self,
                    operation: "refresh_account_usage"
                )
                DispatchQueue.main.async {
                    self.inFlight = false
                    self.loading = false
                    self.usage = response
                    self.error = response.error
                }
            } catch {
                DispatchQueue.main.async {
                    self.inFlight = false
                    self.loading = false
                    self.error = error.localizedDescription
                }
            }
        }
    }

    deinit {
        timer?.invalidate()
    }
}
