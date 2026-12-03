import SwiftUI
import ContactsUI
import EntrixyCore

struct WebhookConfigurationFields: View {
    @Binding var url: String
    @Binding var secret: String
    @Binding var mode: String
    @Binding var toggles: Bool
    let requestServerMode: () -> Void
    var body: some View {
        AppField(ProductText.string("add_object_webhook_url")) {
            TextField(ProductText.string("add_object_webhook_url_placeholder"), text: $url)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        AppField(ProductText.string("add_object_webhook_secret"),labelsContent:false) {
            HStack {
                TextField("", text: $secret).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel(ProductText.string("add_object_webhook_secret")).accessibilityIdentifier("webhook-signing-secret")
                ClipboardCopyButton(secret,compact:true,copyLabel:ProductText.string("btn_copy")) { Image(systemName: "doc.on.doc") }
                    .buttonStyle(SquareIconActionStyle()).accessibilityIdentifier("webhook-copy-secret").disabled(secret.isEmpty)
            }
            Text(ProductText.string("add_object_webhook_secret_hint")).font(AppTypography.footnote).foregroundStyle(Brand.secondaryInk)
        }
        VStack(alignment: .leading, spacing: 4) {
            ObjectRadioChoice(title: ProductText.string("add_object_webhook_mode_phone"), selected: mode == "phone") { mode = "phone" }
            ObjectRadioChoice(title: ProductText.string("add_object_webhook_mode_server"), selected: mode == "server") {
                if mode != "server" { requestServerMode() }
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(ProductText.string("webhook_kind_title")).font(AppTypography.detail.weight(.semibold))
            ObjectRadioChoice(title: ProductText.string("webhook_kind_pulse"), selected: !toggles) { toggles = false }
            ObjectRadioChoice(title: ProductText.string("webhook_kind_toggle"), selected: toggles) { toggles = true }
        }
    }
}

struct WebhookServerModeConfirmation: View {
    let cancel: () -> Void
    let confirm: () -> Void
    var body: some View {
        AppDialogSurface {
            VStack(alignment: .leading, spacing: 18) {
                Text(ProductText.string("webhook_server_mode_title")).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(ProductText.string("webhook_server_mode_warning"))

            }
        } footer: {
                HStack(spacing: 12) {
                    Button(ProductText.string("btn_cancel"), action: cancel).buttonStyle(SecondaryActionStyle())
                    Button(ProductText.string("btn_ok"), action: confirm).buttonStyle(PrimaryActionStyle())
                }
        }
    }
}

struct ObjectRadioChoice: View {
    let title: String
    let selected: Bool
    let select: () -> Void
    var body: some View {
        Button(action: select) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? AppPalette.selected : Brand.secondaryInk)
                Text(title).font(AppTypography.detail).frame(maxWidth: .infinity, alignment: .leading)
            }.foregroundStyle(Brand.ink).frame(minHeight: DesignMetrics.secondaryHeight).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ObjectCameraFields: View {
    @Binding var camera: ObjectCameraConfiguration
    private var video: Bool {
        let path = camera.url.lowercased().split(separator:"?").first.map(String.init) ?? ""
        return path.hasPrefix("rtsp://") || path.hasPrefix("rtmp://") || [".m3u8",".mpd",".mp4",".webm",".mkv"].contains { path.hasSuffix($0) }
    }
    var body: some View {
        Toggle(isOn: $camera.enabled) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ProductText.string("snap_title"))
                Text(ProductText.string("snap_hint")).font(AppTypography.footnote).foregroundStyle(Brand.secondaryInk)
            }
        }.tint(AppPalette.selected).accessibilityIdentifier("object-camera-enabled")
        if camera.enabled {
            AppField(ProductText.string("snap_url_label")) {
                TextField("https://cam.example.com/snap.jpg",text:$camera.url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("object-camera-url")
            }
            Text(ProductText.string(camera.url.isEmpty ? "snap_type_unknown" : video ? "snap_type_video" : "snap_type_jpeg"))
                .font(AppTypography.footnote).foregroundStyle(Brand.secondaryInk)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 8) {
                ForEach(["none", "basic", "bearer", "header"], id: \.self) { value in
                    Button { camera.authType = value } label: { Text(ProductText.string("snap_auth_" + value)).font(AppTypography.detail) }
                        .buttonStyle(SelectedOptionStyle(selected:camera.authType == value))
                        .accessibilityAddTraits(camera.authType == value ? .isSelected : [])
                }
            }
            if camera.authType == "header" {
                AppField(ProductText.string("snap_auth_header_name")) {
                    TextField("X-Api-Key",text:$camera.authHeader).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            if camera.authType != "none" {
                AppField(ProductText.string("snap_auth_"+camera.authType+"_value")) {
                    TextField("",text:$camera.authValue).textInputAutocapitalization(.never).autocorrectionDisabled().textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            if !video {
                Text(ProductText.string("snap_interval",camera.intervalSec))
                Slider(value:Binding(get:{ Double(camera.intervalSec) },set:{ camera.intervalSec=Int($0) }),in:0...30,step:1).tint(AppPalette.selected)
            }
            Text(ProductText.string("snap_show_when_title")).font(AppTypography.detail)
            ForEach(["always","call","nearby"],id:\.self) { value in
                ObjectRadioChoice(title:ProductText.string("snap_when_"+value),selected:camera.showWhen == value) { camera.showWhen=value }
                    .accessibilityIdentifier("camera-show-"+value)
            }
        }
    }
}

struct DeviceCredentialsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let credentials: DeviceConfigurationCredentials
    let server: String
    private var code: String { (try? credentials.code(server:server)) ?? "" }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    Text(ProductText.string("device_qr_body"))
                    AppField(ProductText.string("device_qr_code")) {
                        Text(code.replacingOccurrences(of:"ENTX-DEV:",with:"")).font(AppTypography.body.monospaced()).textSelection(.enabled).privacySensitive()
                    }
                    ClipboardCopyButton(code) { Label(ProductText.string("btn_copy"),systemImage:"doc.on.doc") }
                        .buttonStyle(SecondaryActionStyle())
                    Text(ProductText.string("device_qr_server_note",server)).font(AppTypography.detail).foregroundStyle(Brand.secondaryInk)
                    ShareLink(item:ProductText.string("device_code_share_fmt",code.replacingOccurrences(of:"ENTX-DEV:",with:""),server)) {
                        Label(ProductText.string("btn_share"),systemImage:"square.and.arrow.up")
                    }.buttonStyle(PrimaryActionStyle())
                }.padding(DesignMetrics.pageInset)
            }.background(Color(uiColor:.systemGroupedBackground))
                .taskSheetTitle(ProductText.string("device_qr_title"))
                .sheetDismissFooter(ProductText.string("btn_done")) { dismiss() }
        }
    }
}

struct ObjectPhoneContactPicker: UIViewControllerRepresentable {
    let selected: (String,String) -> Void
    var cancelled: () -> Void = {}
    func makeCoordinator() -> Coordinator { Coordinator(selected, cancelled: cancelled) }
    func makeUIViewController(context:Context) -> HostController {
        let picker=CNContactPickerViewController();picker.delegate=context.coordinator
        picker.displayedPropertyKeys=[CNContactPhoneNumbersKey]
        picker.predicateForEnablingContact=NSPredicate(format:"phoneNumbers.@count > 0")
        picker.predicateForSelectionOfContact=NSPredicate(format:"phoneNumbers.@count == 1")
        picker.predicateForSelectionOfProperty=NSPredicate(format:"key == %@", CNContactPhoneNumbersKey)
        return HostController(picker:picker)
    }
    func updateUIViewController(_ uiViewController:HostController,context:Context) {
        context.coordinator.selected = selected
        context.coordinator.cancelled = cancelled
    }
    /// Contacts owns its dismissal. Present it from a retained UIKit host so
    /// its automatic dismissal cannot dismiss SwiftUI's containing form.
    final class HostController: UIViewController {
        let picker: CNContactPickerViewController
        private var opened = false
        init(picker: CNContactPickerViewController) { self.picker = picker; super.init(nibName:nil,bundle:nil) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !opened else { return }; opened = true
            present(picker,animated:true)
        }
    }
    final class Coordinator:NSObject,CNContactPickerDelegate {
        var selected:(String,String)->Void
        var cancelled: () -> Void
        init(_ selected:@escaping(String,String)->Void, cancelled:@escaping()->Void) { self.selected=selected; self.cancelled=cancelled }
        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { cancelled() }
        func contactPicker(_ picker: CNContactPickerViewController,didSelect contact: CNContact) {
            guard contact.phoneNumbers.count == 1, let number = contact.phoneNumbers.first?.value else { return }
            selectPhone(number,contact:contact)
        }
        func contactPicker(_ picker:CNContactPickerViewController,didSelect contactProperty:CNContactProperty) {
            guard contactProperty.key == CNContactPhoneNumbersKey,
                  let number=contactProperty.value as? CNPhoneNumber else { return }
            selectPhone(number,contact:contactProperty.contact)
        }
        func selectPhone(_ number: CNPhoneNumber,contact: CNContact) {
            let phone = number.stringValue.filter { !$0.isWhitespace && !"-()".contains($0) }
            let name = (CNContactFormatter.string(from:contact,style:.fullName) ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            selected(phone,name.isEmpty ? phone : name)
        }

    }
}
