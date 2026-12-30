import XCTest

final class PickerUITests: XCTestCase {
    func testTapLocalFile() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let choose = app.buttons["Choose file for TransferMate 0.3+"]
        XCTAssertTrue(choose.waitForExistence(timeout: 15))
        choose.tap()

        // The smoke-test app is a separate local Files provider. No picker
        // callback is injected in this test. Navigate via accessibility.
        func item(_ label: String) -> XCUIElement {
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH[c] %@", label)).firstMatch
        }
        let file = item("hello")
        let folder = item("TMFixtures")
        let local = item("On My iPhone")
        let browse = item("Browse")
        for _ in 0..<9 {
            if file.waitForExistence(timeout: 1), file.isHittable { break }
            if folder.exists && folder.isHittable { folder.tap(); continue }
            if local.exists && local.isHittable { local.tap(); continue }
            if app.navigationBars.buttons["Locations"].exists {
                app.navigationBars.buttons["Locations"].tap(); continue
            }
            if browse.exists && browse.isHittable { browse.tap(); continue }
            if app.tabBars.buttons["Browse"].exists { app.tabBars.buttons["Browse"].tap() }
        }
        guard file.exists && file.isHittable else {
            print(app.debugDescription)
            return XCTFail("Local hello.txt fixture not reachable")
        }
        // Files may reposition cells as thumbnails and metadata arrive.
        // Wait for a stable hit target before making the single test tap.
        var previous = file.frame
        for _ in 0..<12 {
            Thread.sleep(forTimeInterval: 0.5)
            let current = file.frame
            if current == previous && file.isHittable { break }
            previous = current
        }
        // In icon mode the centre of a tall Files cell is on the name.
        // Target the thumbnail itself. Compact list rows use a normal tap.
        if file.frame.height > file.frame.width {
            file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        } else {
            file.tap()
        }
        let ready = app.staticTexts["Code ready"]
        let open = app.buttons["Open"].firstMatch
        if open.waitForExistence(timeout: 6) {
            guard open.isEnabled && open.isHittable else {
                print(app.debugDescription)
                return XCTFail("Open is disabled after selecting hello.txt")
            }
            open.tap()
        }
        guard ready.waitForExistence(timeout: 30) else {
            print(app.debugDescription)
            return XCTFail("Selecting hello.txt did not produce Code ready")
        }
        XCTAssertTrue(app.buttons["Copy full code"].exists)
        print("PASS system picker selected hello.txt and displayed Code ready")
    }
}
