import XCTest
import UIKit
import Display
import ChatTextInputActionButtonsNode

// Without bubbles the send button is glass in the accent, or in the brand's burgundy when the accent is black or white.
final class SendButtonGlassColorTests: XCTestCase {
    func testNeutralAccentsTakeTheBrandColor() {
        XCTAssertEqual(bubblelessSendButtonGlassColor(accentColor: .white, dark: true).rgb, 0xba2a45)
        XCTAssertEqual(bubblelessSendButtonGlassColor(accentColor: .black, dark: false).rgb, 0x9b1c2e)
    }

    // In slow mode the countdown is a ring just inside the button's frame: the glass stands 4pt in, as master's disc
    // shrinks, so the ring shows on the page around it.
    func testTheGlassLeavesTheSlowModeRingRoom() {
        let frame = CGRect(x: 3.0, y: 3.0, width: 40.0, height: 40.0)
        XCTAssertEqual(bubblelessSendButtonGlassFrame(backgroundFrame: frame, hasSlowmodeTimer: false), frame)
        XCTAssertEqual(bubblelessSendButtonGlassFrame(backgroundFrame: frame, hasSlowmodeTimer: true), CGRect(x: 7.0, y: 7.0, width: 32.0, height: 32.0))
    }

    func testAPickedAccentIsKept() {
        let orange = UIColor(rgb: 0xff9500)
        XCTAssertEqual(bubblelessSendButtonGlassColor(accentColor: orange, dark: false).argb, orange.argb)
    }
}
