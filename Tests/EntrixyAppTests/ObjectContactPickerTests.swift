import XCTest
import ContactsUI
@testable import Entrixy

@MainActor final class ObjectContactPickerTests: XCTestCase {
    func testSinglePhoneContactReturnsItsNameAndNormalizedNumber() {
        let contact = CNMutableContact(); contact.givenName = "Тест"; contact.familyName = "Контакта"
        contact.phoneNumbers = [CNLabeledValue(label:CNLabelPhoneNumberMobile,value:CNPhoneNumber(stringValue:"+1 (202) 555-0123"))]
        var result: (String,String)?
        let coordinator = ObjectPhoneContactPicker.Coordinator({ result = ($0,$1) },cancelled:{ XCTFail("Selection was cancelled") })
        coordinator.contactPicker(CNContactPickerViewController(),didSelect:contact)
        XCTAssertEqual(result?.0,"+12025550123")
        XCTAssertTrue(result?.1.contains("Тест") == true)
        XCTAssertTrue(result?.1.contains("Контакта") == true)
    }
    func testMultipleNumbersWaitForTheSelectedPropertyAndUnnamedContactUsesNumber() {
        let contact = CNMutableContact()
        contact.phoneNumbers = [CNLabeledValue(label:CNLabelPhoneNumberMobile,value:CNPhoneNumber(stringValue:"+12025550123")),
            CNLabeledValue(label:CNLabelPhoneNumberMain,value:CNPhoneNumber(stringValue:"+1\u{00a0}(202) 555-0124"))]
        var selections: [(String,String)] = []
        let coordinator = ObjectPhoneContactPicker.Coordinator({ selections.append(($0,$1)) },cancelled:{})
        let picker = CNContactPickerViewController()
        coordinator.contactPicker(picker,didSelect:contact)
        XCTAssertTrue(selections.isEmpty)
        coordinator.selectPhone(contact.phoneNumbers[1].value,contact:contact)
        XCTAssertEqual(selections.count,1)
        XCTAssertEqual(selections.first?.0,"+12025550124")
        XCTAssertEqual(selections.first?.1,"+12025550124")
    }
    func testCancelDoesNotReturnOrOverwriteAContact() {
        var cancellations = 0
        let coordinator = ObjectPhoneContactPicker.Coordinator({ _,_ in XCTFail("Cancelled picker supplied a contact") },cancelled:{ cancellations += 1 })
        coordinator.contactPickerDidCancel(CNContactPickerViewController())
        XCTAssertEqual(cancellations,1)
    }
}
