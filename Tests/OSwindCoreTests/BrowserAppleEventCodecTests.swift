import XCTest
import Carbon
@testable import OSwindCore

final class BrowserAppleEventCodecTests: XCTestCase {
    private func list(_ values: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let result = NSAppleEventDescriptor.list()
        for (index, value) in values.enumerated() { result.insert(value, at: index + 1) }
        return result
    }
    private func field(_ value: NSAppleEventDescriptor, _ keyword: AEKeyword) -> NSAppleEventDescriptor? {
        value.forKeyword(keyword)
    }
    func testGetDataUsesCoreSuiteAndAbsoluteAllSelector() throws {
        let event = try BrowserAppleEventRequest.make(pid: 7, property: .modes)
        XCTAssertEqual(event.attributeDescriptor(forKeyword: AEKeyword(keyEventClassAttr))?.typeCodeValue, 0x636f7265)
        XCTAssertEqual(event.attributeDescriptor(forKeyword: AEKeyword(keyEventIDAttr))?.typeCodeValue, 0x67657464)
        let property = try XCTUnwrap(event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)))
        XCTAssertEqual(field(property, AEKeyword(keyAEDesiredClass))?.typeCodeValue, 0x70726f70)
        XCTAssertEqual(field(property, AEKeyword(keyAEKeyData))?.typeCodeValue, 0x6d6f6465)
        let windows = try XCTUnwrap(field(property, AEKeyword(keyAEContainer)))
        XCTAssertEqual(field(windows, AEKeyword(keyAEDesiredClass))?.typeCodeValue, 0x6377696e)
        let selector = try XCTUnwrap(field(windows, AEKeyword(keyAEKeyData)))
        XCTAssertEqual(selector.descriptorType, 0x6162736f)
        XCTAssertEqual(selector.data, Data([0x20,0x6c,0x6c,0x61]))
        XCTAssertEqual(field(windows, AEKeyword(keyAEContainer))?.descriptorType, DescType(typeNull))
    }
    func testEveryRequestIsPIDAddressedAndOnlyReadsDeclaredProperties() throws {
        for property in BrowserAppleEventProperty.allCases {
            let event = try BrowserAppleEventRequest.make(pid: 7, property: property)
            let target = try XCTUnwrap(event.attributeDescriptor(forKeyword: AEKeyword(keyAddressAttr)))
            XCTAssertEqual(target.descriptorType, DescType(typeKernelProcessID));XCTAssertEqual(target.data, Data([7,0,0,0]))
            XCTAssertNil(event.paramDescriptor(forKeyword: AEKeyword(keyAEData)))
        }
        XCTAssertThrowsError(try BrowserAppleEventRequest.make(pid: 0, property: .modes))
    }
    func testNativeGoldenQDRectangleMatchesObservedCGFrame() throws {
        let value = try XCTUnwrap(NSAppleEventDescriptor(descriptorType: DescType(typeQDRectangle), data: Data([0x34,0,0x16,0,0x8a,5,0xc6,4])))
        XCTAssertEqual(try BrowserAppleEventValues.bounds(list([value])), [CGRect(x: 22, y: 52, width: 1200, height: 1366)])
    }
    func testNegativeQDCoordinatesRemainSigned() throws {
        let value = try XCTUnwrap(NSAppleEventDescriptor(descriptorType: DescType(typeQDRectangle), data: Data([0xec,0xff,0xf6,0xff,0x50,0,0x5a,0])))
        XCTAssertEqual(try BrowserAppleEventValues.bounds(list([value])), [CGRect(x: -10, y: -20, width: 100, height: 100)])
    }
    func testMalformedOrCoercedRectangleRefuses() throws {
        let short = try XCTUnwrap(NSAppleEventDescriptor(descriptorType: DescType(typeQDRectangle), data: Data([0,0])))
        XCTAssertThrowsError(try BrowserAppleEventValues.bounds(list([short])))
        XCTAssertThrowsError(try BrowserAppleEventValues.bounds(list([NSAppleEventDescriptor(string: "22,52,1222,1418")])))
    }
    func testModeValuesDoNotUsePageWordsLocalizationOrWhitespaceAliases() throws {
        let result = try BrowserAppleEventValues.modes(list([.init(string: "normal"), .init(string: "incognito"), .init(string: "privado"), .init(string: " normal")]))
        guard case .normal = result[0], case .incognito = result[1], case .unknown = result[2], case .unknown = result[3] else {return XCTFail("Only declared source-mode values accepted")}
        XCTAssertThrowsError(try BrowserAppleEventValues.modes(list([.init(int32: 1)])))
    }
    func testSourceIDsKeepExactBytesAndRejectMalformedValues() throws {
        XCTAssertEqual(try BrowserAppleEventValues.identities(list([.init(string: "511136002")])), [Data("511136002".utf8)])
        for value in ["", "0", "01", " 42", "-1", "４２", String(repeating: "1", count: 65)] {
            XCTAssertThrowsError(try BrowserAppleEventValues.identities(list([.init(string: value)])))
        }
    }
    func testVisibilityDoesNotCoerceStringsOrNumbers() throws {
        XCTAssertEqual(try BrowserAppleEventValues.visible(list([.init(boolean: true), .init(boolean: false)])), [true,false])
        XCTAssertThrowsError(try BrowserAppleEventValues.visible(list([.init(string: "true")])))
        XCTAssertThrowsError(try BrowserAppleEventValues.visible(list([.init(int32: 1)])))
        let invalid = try XCTUnwrap(NSAppleEventDescriptor(descriptorType: DescType(typeBoolean), data: Data([2])))
        XCTAssertThrowsError(try BrowserAppleEventValues.visible(list([invalid])))
    }
    func testEmptyAndOversizedListsNeverBecomeRegularMode() {
        XCTAssertThrowsError(try BrowserAppleEventValues.modes(list([])))
        XCTAssertThrowsError(try BrowserAppleEventValues.modes(list(Array(repeating: NSAppleEventDescriptor(string: "normal"), count: 65))))
    }
    func testInvalidOrLargeRequestedBudgetCannotExtendNativeDeadline() {
        XCTAssertThrowsError(try BrowserPrivacyReadBudget(seconds: .infinity, now: { 10 }).ticks())
        XCTAssertThrowsError(try BrowserPrivacyReadBudget(now: { .nan }).ticks())
        var time = 10.0
        let budget = BrowserPrivacyReadBudget(seconds: 60, now: { time })
        time = 10.6;XCTAssertThrowsError(try budget.ticks())
    }
    func testReadBudgetCancellationAndExpiryCannotBecomeUnlimitedTimeout() throws {
        var time = 10.0
        let budget = BrowserPrivacyReadBudget(now: { time }, cancelled: { false })
        XCTAssertEqual(try budget.ticks(), 30)
        time = 10.49;XCTAssertEqual(try budget.ticks(), 1)
        time = 10.5;XCTAssertThrowsError(try budget.ticks())
        XCTAssertThrowsError(try BrowserPrivacyReadBudget(now: { 10 }, cancelled: { true }).ticks())
    }
}
