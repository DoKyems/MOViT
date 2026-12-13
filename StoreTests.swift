import XCTest
import StoreKitTest

final class StoreTests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier:"com.motionlab.mobile")
    func shot(_ name:String) {
        let a = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
    func status(_ step:String) {
        let labels = app.staticTexts.allElementsBoundByIndex.prefix(25).map {$0.label}
        print("STORE-QA \(step) \(labels.joined(separator:" / ").prefix(750))")
    }
    func start(_ session:SKTestSession) throws -> XCUIElement {
        app.launchArguments = ["-AppleLanguages","(ko)", "-AppleLocale","ko_KR"]
        app.launch()
        let buy = app.buttons["구매"].firstMatch
        if !buy.waitForExistence(timeout:20) {
            status("unavailable")
            shot("missing")
            print("STORE-QA \(app.debugDescription.suffix(2400))")
            throw NSError(domain:"StoreSheet",code:1)
        }
        sleep(1)
        status("start")
        shot("catalog")
        XCTAssertTrue(buy.isEnabled)
        return buy
    }
    func testPurchase() throws {
        #if targetEnvironment(simulator)
        let session = try SKTestSession(configurationFileNamed:"Tokens")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = false
        session.storefront = "KOR"
        defer { session.clearTransactions() }
        let buy = try start(session)
        buy.tap()
        sleep(6)
        shot("purchase-sheet")
        status("tap")
        let spring = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let svc = XCUIApplication(bundleIdentifier:"com.apple.StoreKitUIService")
        let needle = NSPredicate(format:"label CONTAINS 'MOViT Test' OR label CONTAINS 'In-App Purchase' OR label CONTAINS 'in-app purchase' OR label CONTAINS '앱 내 구입' OR label CONTAINS 'App 내 구입' OR label CONTAINS '환경: Xcode' OR label CONTAINS 'Environment: Xcode'")
        var shown=false
        var signIn=false
        for proc in [app,spring,svc] where proc.state != .notRunning {
            if proc.staticTexts["Sign in to Apple Account"].firstMatch.exists || proc.alerts["Sign in to Apple Account"].firstMatch.exists {
                signIn=true
                print("STORE-QA Apple account prompt appeared. No credentials entered.")
                break
            }
            if proc.descendants(matching:.any).matching(needle).firstMatch.exists {
                shown=true
                print("STORE-QA System dialog detected by title")
                break
            }
        }
        print("STORE-QA Dialog title visible: \(shown)")
        app.terminate()
        if signIn {
            throw XCTSkip("StoreKit requires an Apple sign-in here. No transaction attempted past sign-in.")
        }
        session.clearTransactions()
        session.disableDialogs = true
        let retry = try start(session)
        retry.tap()
        let confirmed = app.staticTexts["120토큰"].firstMatch.waitForExistence(timeout:15)
        status("auto-confirm")
        shot("local-transaction")
        print("STORE-QA Fixture credited: \(confirmed), StoreKit transactions: \(session.allTransactions().count)")
        XCTAssertTrue(confirmed)
        XCTAssertEqual(session.allTransactions().count,1)
        #else
        throw XCTSkip("Simulator only")
        #endif
    }
}
