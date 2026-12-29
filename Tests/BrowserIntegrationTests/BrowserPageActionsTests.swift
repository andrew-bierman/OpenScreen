import CastCore
import UIKit
import WebKit
import XCTest
@testable import OpenScreen

@MainActor
final class BrowserPageActionsTests: XCTestCase {
    func testOnlyTheAddressFieldCountsAsAddressEditing() {
        let address = UITextField()
        address.keyboardType = .URL
        XCTAssertTrue(BrowserPageView.isAddressField(address))
        XCTAssertFalse(BrowserPageView.isAddressField(UISearchTextField()))
        XCTAssertFalse(BrowserPageView.isAddressField(nil))
    }
}
