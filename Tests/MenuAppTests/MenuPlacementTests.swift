import AppKit
import Testing
@testable import MenuApp

@MainActor @Test func detachedMenuUsesCurrentButtonInScreenCoordinates() {
    for screen in [
        CGRect(x: 0, y: 0, width: 1920, height: 1080),
        CGRect(x: 210, y: -956, width: 1470, height: 956),
        CGRect(x: -1600, y: 180, width: 1600, height: 900),
    ] {
        let button = CGRect(x: screen.minX + 900, y: screen.maxY - 30, width: 34, height: 30)
        for delta: CGFloat in [104, -360] {
            var panel = CGRect(x: button.minX + delta, y: button.minY - 152, width: 252, height: 150)
            let origin = MenuPlacement.correction(panel: panel, button: button, screen: screen)
            #expect(origin == CGPoint(x: button.minX, y: panel.minY))
            panel.origin.x = button.minX
            #expect(MenuPlacement.correction(panel: panel, button: button, screen: screen) == nil)
        }
    }
}

@MainActor @Test func menuPreservesSystemPlacementAndIgnoresUnrelatedFrames() {
    let screen = CGRect(x: 210, y: -956, width: 1470, height: 956)
    let button = CGRect(x: 1620, y: -33, width: 34, height: 33)
    var panel = CGRect(x: 1300, y: -185, width: 380, height: 150)
    #expect(MenuPlacement.correction(panel: panel, button: button, screen: screen) == nil)
    panel.origin.x = 900
    #expect(MenuPlacement.correction(panel: panel, button: button, screen: screen)?.x == 1274)
    panel.origin.y -= 100
    #expect(MenuPlacement.correction(panel: panel, button: button, screen: screen) == nil)
    panel.origin.y = 898
    #expect(MenuPlacement.correction(panel: panel, button: button, screen: screen) == nil)
    #expect(MenuPlacement.correction(panel: .zero, button: button, screen: screen) == nil)
}
