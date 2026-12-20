import Testing
@testable import Agent

struct HostedControlTests {
    typealias Part = HostedControl.Part
    typealias Click = HostedControl.Click

    @Test func buttonsAndEditableFieldsUseTheirOwnActions() {
        let button = [Part(role: "AXStaticText"), Part(role: "AXButton", actions: ["AXPress"])]
        #expect(Click.resolve(button, right: false, count: 1) == .action(1, "AXPress"))
        #expect(Click.resolve(button, right: true, count: 1) == nil)
        #expect(Click.resolve([Part(role: "AXTextField", editable: true)], right: false, count: 1) == .focus(0))
    }

    @Test func oneClickSelectsARowButTwoOpenTheItem() {
        let row = [Part(role: "AXStaticText"), Part(role: "AXCell", actions: ["AXOpen"]), Part(role: "AXRow"), Part(role: "AXOutline")]
        #expect(Click.resolve(row, right: false, count: 1) == .select(2))
        #expect(Click.resolve(row, right: false, count: 2) == .action(1, "AXOpen"))
        #expect(Click.resolve(row, right: true, count: 1) == nil)
    }

    @Test func columnsAndSectionedIconViewsSelectTheWholeItem() {
        let list = Part(role: "AXList", selectsChildren: true)
        let column = [Part(role: "AXTextField", actions: ["AXOpen"]), Part(role: "AXGroup"), list]
        let icons = [Part(role: "AXImage", actions: ["AXOpen", "AXShowMenu"]), Part(role: "AXGroup"), Part(role: "AXList"), list]
        #expect(Click.resolve(column, right: false, count: 1) == .selectChild(1, in: 2))
        #expect(Click.resolve(icons, right: false, count: 1) == .selectChild(1, in: 3))
        #expect(Click.resolve(icons, right: false, count: 2) == .action(0, "AXOpen"))
        #expect(Click.resolve(icons, right: true, count: 1) == .action(0, "AXShowMenu"))
        #expect(Click.resolve([Part(role: "AXList"), list], right: false, count: 1) == nil)
    }
}
