import XCTest
import StoreKitTest
import StoreKit
import UIKit
import WebKit

final class StoreTests: XCTestCase {
    @MainActor private func lookup(_ view:UIView) -> WKWebView? {
        if let web = view as? WKWebView {return web}
        for child in view.subviews {
            if let web = lookup(child) {return web}
        }
        return nil
    }
    @MainActor private func findWeb() -> WKWebView? {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for w in scene.windows {
                if let web=lookup(w) {return web}
            }
        }
        return nil
    }
    @MainActor private func until(_ web:WKWebView, _ code:String, _ title:String) async throws {
        for _ in 0..<125 {
            if let ready = try? await web.evaluateJavaScript(code) as? Bool, ready {
                print("STORE-QA \(title)")
                return
            }
            try await Task.sleep(nanoseconds: 160_000_000)
        }
        let state = try? await web.evaluateJavaScript("document.body.innerText.slice(0,450)")
        print("STORE-QA timeout \(title) \(state as? String ?? "")")
        throw NSError(domain: "Simulator \(title)", code:9)
    }
    @MainActor func testLocalAppleCheckout() async throws {
        #if targetEnvironment(simulator)
        let config = try XCTUnwrap(Bundle.main.url(forResource:"Tokens", withExtension:"storekit"))
        let session = try SKTestSession(contentsOf:config)
        session.resetToDefaultState()
        session.clearTransactions()
        session.storefront="KOR"
        session.disableDialogs = true
        defer { session.clearTransactions() }
        let ids = [100,300,600,1500,3500,7500].map{"com.motionlab.mobile.tokens.\($0)"}
        var list=[Product]()
        for _ in 0..<4 {
            list = try await Product.products(for:ids)
            if list.count==6 && list.allSatisfy({$0.displayName.hasPrefix("MOViT Test")}) {break}
            try await Task.sleep(nanoseconds:800_000_000)
        }
        guard list.count == 6, list.allSatisfy({$0.displayName.hasPrefix("MOViT Test")}) else {
            print("STORE-QA No local test catalog. Received \(list.count) products. No transaction requested.")
            throw XCTSkip("Not using the isolated local StoreKit file")
        }
        print("STORE-QA Local catalog confirmed. Six test products.")
        var view:WKWebView?
        for _ in 0..<70 {
            if let found=findWeb() {view=found;break}
            try await Task.sleep(nanoseconds:120_000_000)
        }
        let web=try XCTUnwrap(view)
        try await until(web,"typeof window.qaStart === 'function'","app fixture ready")
        _ = try await web.evaluateJavaScript("window.qaStart();true")
        try await until(web,"document.querySelectorAll('[data-product]:enabled').length===6","all six controls available")
        _ = try await web.evaluateJavaScript("document.querySelector('[data-product=pack100]').click();true")
        try await until(web,"document.querySelector('[data-token-balance]')?.innerText.includes('120')===true && window.qaDelivered===1","simulated balance updated")
        print("STORE-QA Configured StoreKit local transaction count \(session.allTransactions().count)")
        XCTAssertEqual(session.allTransactions().count,1)
        var pending = 0
        for await _ in StoreKit.Transaction.unfinished { pending += 1 }
        XCTAssertEqual(pending,0)
        print("STORE-QA Unfinished transactions: \(pending)")
        session.disableDialogs=false
        _ = try await web.evaluateJavaScript("document.querySelector('[data-product=pack300]').click();true")
        try await Task.sleep(nanoseconds: 3_500_000_000)
        let folder = FileManager.default.urls(for:.documentDirectory, in:.userDomainMask)[0]
        try Data().write(to:folder.appendingPathComponent("movit-sheet-ready"))
        print("STORE-QA Waiting for simulator screenshot of second, unconfirmed order")
        try await Task.sleep(nanoseconds: 7_000_000_000)
        XCTAssertEqual(session.allTransactions().count,1)
        #else
        throw XCTSkip("Simulator only")
        #endif
    }
}
