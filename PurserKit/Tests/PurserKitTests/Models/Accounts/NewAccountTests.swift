import Foundation
import Synchronization
import Testing

@testable import PurserKit

@Suite struct NewAccountTests {
    private let today = LedgerDay("2026-12-14")!

    private final class Server: PurserBackend {
        let sent = Mutex<[APIRequest]>([])
        let refusesPrice: Bool
        init(refusesPrice: Bool = false) { self.refusesPrice = refusesPrice }

        func send(_ request: APIRequest) async throws -> APIAnswer {
            sent.withLock { $0.append(request) }
            if request.path == "/accounts" {
                var account = try Coding.decoder.decode(
                    JSONValue.self, from: SyntheticBackend.fixture("accounts")
                ).elements[0]
                account = account.with(["id": "new"])
                return .synthetic(try Coding.encoder.encode(account), status: 201)
            }
            return refusesPrice
                ? .synthetic(
                    Data(#"{"detail": "that day is in a closed period"}"#.utf8), status: 422)
                : .synthetic(Data("{}".utf8), status: 201)
        }

        func body(_ index: Int) -> JSONValue? {
            sent.withLock { sent in
                guard sent.indices.contains(index), case .json(let body) = sent[index].body else {
                    return nil
                }
                return body
            }
        }
        var paths: [String] { sent.withLock { $0.map(\.path) } }
    }

    @Test(arguments: [
        ("Main Street House", "assets.main_street_house"), ("  Car #2! ", "assets.car_2"),
        ("Élan", "assets.lan"), ("", "assets.asset"), ("日本", "assets.asset"),
        (String(repeating: "x", count: 70), "assets." + String(repeating: "x", count: 60)),
    ])
    func anAssetsPathComesFromItsName(_ name: String, _ path: String) {
        var new = NewAccount()
        new.form = .asset
        new.name = name
        #expect(new.usualPath == path)
    }

    @Test(arguments: [
        ("checking", "assets.example"), ("brokerage", "assets.example"),
        ("credit_card", "liabilities.example"), ("loan", "liabilities.example"),
    ])
    func anAccountsPathIsUnderWhatItIs(_ type: String, _ path: String) {
        var new = NewAccount()
        new.name = "Example"
        new.type = type
        #expect(new.usualPath == path)
    }

    @Test func whatCannotBeSavedSaysWhy() {
        var new = NewAccount()
        #expect(new.problem(testValues)?.field == "name")
        new.name = "  "
        #expect(new.problem(testValues)?.field == "name")
        new.name = "Everyday"
        #expect(new.problem(testValues) == nil)
        new.currency = "dollars"
        #expect(new.problem(testValues)?.field == "currency")
        new.form = .asset
        #expect(new.problem(testValues) == nil, "an asset has no currency field")
        new.price = Money("-1")
        #expect(new.problem(testValues)?.message == "Enter a price such as 450000.00.")
        #expect(new.problem(values("de_DE"))?.message == "Enter a price such as 450000,00.")
        new.price = Money("450000.00")
        new.description = String(repeating: "a", count: 501)
        #expect(new.problem(testValues)?.field == "description")
    }

    @Test func anAccountIsOneRequest() async throws {
        let server = Server()
        var new = NewAccount()
        new.name = " Everyday Checking "
        new.currency = "eur"
        let made = try await new.create(PurserClient(server), today: today)
        #expect(made.id == "new" && made.alert == nil)
        #expect(
            server.body(0)
                == [
                    "name": "Everyday Checking", "type": "checking", "currency": "EUR",
                    "path": "assets.everyday_checking",
                ])
        #expect(server.paths == ["/accounts"])
        new.path = "assets.bank.everyday"
        _ = try await new.create(PurserClient(server), today: today)
        #expect(server.body(1)?["path"] == "assets.bank.everyday")
    }

    @Test func anAssetsPriceIsMoneyPutInOnItsPurchaseDay() async throws {
        let server = Server()
        var new = NewAccount()
        new.form = .asset
        new.name = "Main house"
        new.price = Money("450000.00")
        new.purchasedOn = LedgerDay("2020-05-01")
        new.description = " 1 Example Street "
        _ = try await new.create(PurserClient(server), today: today)
        #expect(
            server.body(0)
                == [
                    "name": "Main house", "type": "property", "path": "assets.main_house",
                    "currency": "USD", "asset_kind": "house", "acquired_on": "2020-05-01",
                    "asset_description": "1 Example Street",
                ])
        #expect(server.paths == ["/accounts", "/accounts/new/value-changes"])
        #expect(
            server.body(1)
                == [
                    "as_of": "2020-05-01", "amount": "450000.00", "kind": "capital",
                    "note": "Purchase price",
                ])
        new.purchasedOn = nil
        _ = try await new.create(PurserClient(server), today: today)
        #expect(server.body(3)?["as_of"] == "2026-12-14", "today without a purchase day")
        new.price = nil
        _ = try await new.create(PurserClient(server), today: today)
        #expect(server.paths.count == 5)
    }

    @Test func aPriceThatWasRefusedStillLeavesTheAsset() async throws {
        var new = NewAccount()
        new.form = .asset
        new.name = "Main house"
        new.price = Money("1")
        let made = try await new.create(PurserClient(Server(refusesPrice: true)), today: today)
        #expect(made.id == "new")
        #expect(
            made.alert
                == "The asset was created, but its purchase price was not recorded: That day is in "
                + "a closed period. Record it from the asset's page.")
    }
}
