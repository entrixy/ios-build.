"""Small real SwiftUI UI control for local backup passphrase entry.

Uses the application's actual shared dialog/field/button source fragments.
No Entrixy identity, server, backup data or encryption is linked.
"""
import argparse
import json
from pathlib import Path
import file_provider_control as provider

APP_SOURCE = r'''import SwiftUI
import UIKit

@main struct PasswordEntryControlApp: App {
    var body: some Scene { WindowGroup { ControlForm() } }
}
@MainActor private final class FormState: ObservableObject {
    @Published var filename = "Entrixy-2026-11-30.eib"
    @Published var password = ""
    @Published var repeated = ""
}
private struct ControlForm: View {
    @StateObject private var form = FormState()
    @FocusState private var focusedPassword:String?
    private var explicitPassword:Bool { ProcessInfo.processInfo.arguments.contains("explicit-password") }
    private var ready:Bool { form.password.count >= 8 && form.password == form.repeated }
    var body: some View {
        AppDialogSurface {
            VStack(alignment:.leading,spacing:16) {
                Text("Резервная копия ключей").font(.title3.bold())
                VStack(alignment:.leading,spacing:14) {
                    Text("Забытый пароль восстановить нельзя — копия станет бесполезной").font(.footnote).foregroundStyle(Brand.secondaryInk)
                    Text("Файл зашифрован — его не страшно отправить себе на почту или в мессенджер").font(.footnote).foregroundStyle(Brand.secondaryInk)
                    AppField("Имя файла") {
                        TextField("Имя файла",text:$form.filename)
                            .padding(14).background(Color(uiColor:.tertiarySystemFill),in:RoundedRectangle(cornerRadius:12))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focusedPassword,equals:"filename").submitLabel(.done).onSubmit { focusedPassword=nil }
                    }
                    password("Пароль копии",value:$form.password)
                    password("Повторите пароль",value:$form.repeated)
                    if !form.password.isEmpty && form.password.count < 8 { Text("Не короче 8 знаков").font(.footnote).foregroundStyle(AppPalette.destructive) }
                }
            }
        } footer: {
            VStack(spacing:12) {
                EqualActionRow {
                    Button("Сохранить файл") {}.buttonStyle(PrimaryActionStyle()).accessibilityIdentifier("save")
                    Button("Поделиться копией") {}.buttonStyle(SecondaryActionStyle())
                }.disabled(!ready)
                Button("Отмена") { focusedPassword=nil }.buttonStyle(SecondaryActionStyle())
            }
        }
    }
    private func password(_ title:String,value:Binding<String>) -> some View {
        AppField(title) {
            SecureField(title,text:value).padding(14).background(Color(uiColor:.tertiarySystemFill),in:RoundedRectangle(cornerRadius:12))
                .keyboardType(.asciiCapable).textInputAutocapitalization(.never).autocorrectionDisabled()
                .textContentType(explicitPassword ? .password : nil)
                .focused($focusedPassword,equals:title).submitLabel(.done).onSubmit { focusedPassword=nil }
        }
    }
}
'''

UI_SOURCE = r'''import XCTest

final class PasswordEntryControlTests: XCTestCase {
    private var app:XCUIApplication?
    override func setUp() { super.setUp(); continueAfterFailure=false }
    override func tearDown() {
        let frame=XCTAttachment(screenshot:XCUIScreen.main.screenshot()); frame.lifetime = .keepAlways; add(frame)
        if (testRun?.failureCount ?? 0) > 0, let app { print("PASSWORD_CONTROL_FAILURE_HIERARCHY\n" + app.debugDescription) }
        app?.terminate(); super.tearDown()
    }
    private func launch(_ mode:String) -> XCUIApplication {
        let app=XCUIApplication(); self.app=app
        app.launchArguments=[mode,"-AppleLanguages","(ru)","-AppleLocale","ru_RU"]; app.launch()
        XCTAssertTrue(app.secureTextFields["Пароль копии"].waitForExistence(timeout:20)); return app
    }
    func testNilHintRecordsActualSystemHeuristic() {
        let app=launch("nil-hint"), field=app.secureTextFields["Пароль копии"]
        field.tap(); field.typeText("native-review-only")
        let length=(field.value as? String)?.count ?? -1
        let prompt=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@","Strong Password")).firstMatch.exists
        let receipt=XCTAttachment(string:"fixture=true; mode=nil; retained_length=\(length); generation_prompt=\(prompt)")
        receipt.name="password-input-baseline"; receipt.lifetime = .keepAlways; add(receipt)
        print("PASSWORD_CONTROL_BASELINE length=\(length) generation_prompt=\(prompt)")
        // Observe the real baseline, even if this independent bundle's
        // heuristic differs; do not manufacture an expected failure.
    }
    func testExplicitPasswordHintRetainsActualTypedPassphraseAcrossFieldsAndReturn() {
        let app=launch("explicit-password"), first=app.secureTextFields["Пароль копии"], repeated=app.secureTextFields["Повторите пароль"]
        let secret="native-review-only"
        first.tap(); first.typeText(secret)
        XCTAssertEqual((first.value as? String)?.count,secret.count)
        first.typeText("\n")
        XCTAssertEqual((first.value as? String)?.count,secret.count)
        XCTAssertTrue(repeated.waitForExistence(timeout:10)); repeated.tap(); repeated.typeText(secret)
        XCTAssertEqual((repeated.value as? String)?.count,secret.count)
        repeated.typeText("\n")
        XCTAssertEqual((repeated.value as? String)?.count,secret.count)
        XCTAssertEqual((first.value as? String)?.count,secret.count)
        XCTAssertTrue(app.buttons["save"].isEnabled)
        let receipt=XCTAttachment(string:"fixture=true; mode=password; first_length=18; repeated_length=18; save_enabled=true")
        receipt.name="password-input-complete"; receipt.lifetime = .keepAlways; add(receipt)
    }
}
'''

def shared_design():
    design=Path('App/DesignSystem.swift').read_text()
    pieces=[design[:design.index('struct LeadingActionLabel:')],
            design[design.index('private struct DialogContentHeight:'):design.index('/// Shared compact confirmation.')]]
    app=Path('App/EntrixyApp.swift').read_text()
    brand=app[app.index('enum Brand {'):app.index('struct BrandNavigationHeader:')]
    palette=Path('WidgetShared/StatusIndicatorPalette.swift').read_text()
    return '\n'.join(pieces+[brand,palette])

def prepare():
    provider.APP_SOURCE=APP_SOURCE; provider.UI_SOURCE=UI_SOURCE; provider.prepare()
    root=Path('.local-checks/provider-control')
    (root/'SharedDesign.swift').write_text(shared_design())
    spec=json.loads((root/'project.json').read_text())
    spec['targets']['FileProviderControl']['sources']=['ControlApp.swift','SharedDesign.swift']
    spec['targets']['FileProviderControl']['info']['properties']['CFBundleDisplayName']='Password Entry Control'
    (root/'project.json').write_text(json.dumps(spec,indent=2)+'\n')

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__); parser.add_argument('action',choices=['prepare','test']);args=parser.parse_args()
    if args.action=='prepare': prepare()
    else: provider.test('eib','password-entry')
