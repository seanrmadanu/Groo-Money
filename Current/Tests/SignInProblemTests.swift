import XCTest
@testable import TenderCore

final class SignInProblemTests: XCTestCase {
    func testWrongPasswordAndUnknownEmailReadTheSame() {
        let messages = Set(["INVALID_LOGIN_CREDENTIALS", "INVALID_PASSWORD", "EMAIL_NOT_FOUND"].map { SignInProblem(code: $0).message })
        XCTAssertEqual(messages.count, 1, "A different message would reveal which emails have accounts.")
        XCTAssertTrue(messages.first!.contains("password"))
        XCTAssertFalse(SignInProblem(code: "INVALID_LOGIN_CREDENTIALS").endsSession)
    }
    func testDetailAfterTheCodeIsIgnored() {
        XCTAssertEqual(SignInProblem(code: "WEAK_PASSWORD : Password should be at least 6 characters").code, "WEAK_PASSWORD")
        XCTAssertTrue(SignInProblem(code: "TOO_MANY_ATTEMPTS_TRY_LATER : Access disabled").message.contains("Wait"))
    }
    func testOnlyARefusedLoginEndsTheSession() {
        for code in ["TOKEN_EXPIRED", "INVALID_REFRESH_TOKEN", "INVALID_ID_TOKEN", "USER_NOT_FOUND", "USER_DISABLED"] { XCTAssertTrue(SignInProblem(code: code).endsSession, code) }
        for code in ["", "TOO_MANY_ATTEMPTS_TRY_LATER", "INTERNAL_ERROR", "OPERATION_NOT_ALLOWED"] { XCTAssertFalse(SignInProblem(code: code).endsSession, code) }
    }
    func testOfflineAndSlowServiceHavePlainMessages() {
        XCTAssertTrue(SignInProblem.text(for: URLError(.notConnectedToInternet)).contains("offline"))
        XCTAssertTrue(SignInProblem.text(for: URLError(.timedOut)).contains("didn’t answer"))
        XCTAssertEqual(SignInProblem.text(for: SignInProblem(code: "EMAIL_EXISTS")), SignInProblem(code: "EMAIL_EXISTS").message)
    }
}
