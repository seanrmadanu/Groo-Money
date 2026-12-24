import XCTest
@testable import Tender

@MainActor
final class NovaPaidClientTests: XCTestCase {
    private func sent(_ question: String, previous: String? = nil, categories: [String] = []) throws -> [String: Any]? {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        guard let data = NovaPaidClient.body(question, previous: previous, categories: categories, now: now, timeZone: TimeZone(identifier: "UTC")!) else { return nil }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    func testOnlyTheAgreedDetailsLeaveThePhone() throws {
        let body = try XCTUnwrap(sent(" where did it all go ", categories: ["Groceries", " ", String(repeating: "x", count: 41)]))
        XCTAssertEqual(Set(body.keys), ["consent", "question", "previousQuestion", "today", "categories"])
        XCTAssertEqual(body["question"] as? String, "where did it all go")
        XCTAssertEqual(body["today"] as? String, "2026-12-23")
        XCTAssertEqual(body["categories"] as? [String], ["Groceries"])
        XCTAssertNil(try sent(" "))
        XCTAssertNil(try sent(String(repeating: "x", count: 301)))
    }
    func testServerRepliesBecomeAPlanALimitOrTheFreeAnswer() {
        func reply(_ text: String) -> NovaPaidClient.Reply { NovaPaidClient.reply(Data(text.utf8)) }
        XCTAssertEqual(reply(#"{"plan":{"topic":"chat","period":"none","compareTo":"none","show":"total","merchant":"","category":"","account":"","search":"","amount":"","reply":"Tokyo."},"remainingToday":3}"#), .plan(NovaPlan(topic: .chat, reply: "Tokyo.")))
        XCTAssertEqual(reply(#"{"unavailable":"daily_limit"}"#), .limit(monthly: false))
        XCTAssertEqual(reply(#"{"unavailable":"monthly_limit"}"#), .limit(monthly: true))
        for other in [#"{"unavailable":"resting"}"#, #"{"plan":{"topic":"transfer"}}"#, "<html>", ""] { XCTAssertEqual(reply(other), .unavailable, other) }
    }
    func testNothingIsAllowedUntilThePersonAgreesOnThisAccount() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "nova-consent-test")); defaults.removePersistentDomain(forName: "nova-consent-test")
        XCTAssertNil(NovaPaidClient.Consent.saved("a", in: defaults))
        NovaPaidClient.Consent.save(true, "a", in: defaults)
        XCTAssertEqual(NovaPaidClient.Consent.saved("a", in: defaults), true)
        XCTAssertNil(NovaPaidClient.Consent.saved("b", in: defaults))
    }
}
