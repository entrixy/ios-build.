#if DEBUG && targetEnvironment(simulator)
import Contacts

/// Disposable simulator address book only; never compiled into a device IPA.
enum ContactPickerRegressionFixture {
    static func prepare() throws {
        guard StageTwoCapture.current == .empty,
              ProcessInfo.processInfo.arguments.contains("--contact-picker-regression") else { return }
        let store = CNContactStore()
        let predicate = CNContact.predicateForContacts(matchingName:"Entrixy Picker Regression")
        let old = try store.unifiedContacts(matching:predicate,keysToFetch:[CNContactIdentifierKey as CNKeyDescriptor])
        let request = CNSaveRequest()
        for contact in old { request.delete(contact.mutableCopy() as! CNMutableContact) }
        let single = CNMutableContact(); single.givenName = "Entrixy Picker Regression Single"
        single.phoneNumbers = [CNLabeledValue(label:CNLabelPhoneNumberMobile,value:CNPhoneNumber(stringValue:"+1 (202) 555-0123"))]
        let multiple = CNMutableContact(); multiple.givenName = "Entrixy Picker Regression Multiple"
        multiple.phoneNumbers = [CNLabeledValue(label:CNLabelPhoneNumberMobile,value:CNPhoneNumber(stringValue:"+1 (202) 555-0124")),
            CNLabeledValue(label:CNLabelPhoneNumberMain,value:CNPhoneNumber(stringValue:"+1 (202) 555-0125"))]
        request.add(single,toContainerWithIdentifier:nil); request.add(multiple,toContainerWithIdentifier:nil)
        try store.execute(request)
    }
}
#endif
