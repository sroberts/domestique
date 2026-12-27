import SwiftUI
import Testing
@testable import DomestiqueDesign

@Suite("Layout")
struct LayoutTests {
    @Test("Stat grid: five wide, three on a phone, fewer at accessibility sizes")
    func statColumns() {
        #expect(StatGrid.columns(.large, regular: true) == 5)
        #expect(StatGrid.columns(.xxxLarge, regular: false) == 3)
        #expect(StatGrid.columns(.accessibility1, regular: true) == 2)
        #expect(StatGrid.columns(.accessibility2, regular: false) == 2)
        #expect(StatGrid.columns(.accessibility3, regular: true) == 1)
        #expect(StatGrid.columns(.accessibility5, regular: false) == 1)
    }

    @Test("A slab's ink: dark on a recovery colour, the page's ink unscored")
    func slabInk() {
        for band in RecoveryBand.allCases {
            #expect(RecoveryBand.ink(on: band) == .onColor)
        }
        #expect(RecoveryBand.ink(on: nil) == .ink)
    }

    @Test("Sport words come from Format.sportLabel")
    func sportLabel() {
        #expect(SportStyle.label("virtual_ride") == "Indoor ride")
        #expect(SportStyle.label("strength") == "Strength")
        #expect(SportStyle.label("other") == "Workout")
        #expect(SportStyle.label("kayak") == "Workout")
    }
}
