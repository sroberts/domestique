import Testing
@testable import BandKit

@Test func serviceUUIDs() {
    #expect(Gen.four.serviceUUID == "61080001-8d6d-82b8-614a-1c8cb0f8dcc6")
    #expect(Gen.five.serviceUUID == "fd4b0001-cce1-4033-93ce-002d5875f58a")
    #expect(Gen.four.commandUUID == "61080002-8d6d-82b8-614a-1c8cb0f8dcc6")
    #expect(Gen.four.responseUUID == "61080003-8d6d-82b8-614a-1c8cb0f8dcc6")
    #expect(Gen.five.eventsUUID == "fd4b0004-cce1-4033-93ce-002d5875f58a")
    #expect(Gen.five.dataUUID == "fd4b0005-cce1-4033-93ce-002d5875f58a")
}

@Test func genFromServiceUUID() {
    #expect(Gen(serviceUUID: "61080001-8D6D-82B8-614A-1C8CB0F8DCC6") == .four)
    #expect(Gen(serviceUUID: "fd4b0001-cce1-4033-93ce-002d5875f58a") == .five)
    #expect(Gen(serviceUUID: "fd4b0002-cce1-4033-93ce-002d5875f58a") == nil)
    #expect(Gen(serviceUUID: "180D") == nil)
}
