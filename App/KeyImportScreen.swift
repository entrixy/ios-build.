import SwiftUI
import PhotosUI
import EntrixyCore

struct KeyImportScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Binding var input: String
    var delegationManager: DelegationInbox? = nil
    @State private var scanning = false
    @State private var photo: PhotosPickerItem?
    @State private var readingPhoto = false
    @State private var importError: String?
    @State private var acceptedGuestID: String?
    private var delegation: DelegationLink? { try? DelegationLink.parse(input) }
    private var invite: GuestInvite? { try? GuestInvite.parse(input) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text(ProductText.string("ios_import_intro"))
                        .font(AppTypography.body).foregroundStyle(Brand.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(ProductText.string("ios_import_key_label")).font(AppTypography.heading).foregroundStyle(Brand.ink)
                        TextField(ProductText.string("ios_import_placeholder"), text: $input, axis: .vertical)
                            .lineLimit(3...4).padding(16).foregroundStyle(Brand.ink)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(uiColor: .separator).opacity(0.5), lineWidth: 1))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .privacySensitive().accessibilityIdentifier("inviteInput")
                        if let invite { Text(ProductText.string("ios_import_server_fmt",invite.server)).font(AppTypography.body).foregroundStyle(Brand.secondaryInk) }
                    }
                    if delegation == nil {
                    VStack(spacing: 0) {
                        Button {
                            guard let value = UIPasteboard.general.string, !value.isEmpty else {
                                importError = ProductText.string("ios_import_clipboard_empty"); return
                            }
                            accept(value)
                        } label: { ImportMethodRow(symbol: "doc.on.clipboard", title: ProductText.string("ios_import_paste")) }
                        Divider().padding(.leading, 52)
                        Button { scanning = true } label: { ImportMethodRow(symbol: "qrcode.viewfinder", title: ProductText.string("ios_import_scan")) }
                        Divider().padding(.leading, 52)
                        PhotosPicker(selection: $photo, matching: .images) {
                            ImportMethodRow(symbol: "photo", title: readingPhoto ? ProductText.string("ios_import_reading") : ProductText.string("ios_import_photo"))
                        }.disabled(readingPhoto)
                    }
                    .buttonStyle(.plain).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    }
                    if let importError { Text(ProductText.systemMessage(importError)).font(AppTypography.body).foregroundStyle(Color(uiColor: .systemRed)) }
                    if delegation != nil { DelegationImportSection(manager: delegationManager ?? model.delegationInbox, input: input) }
                    else {
                    Button {
                        Task {
                            let started = Date(), id = invite?.id
                            if await model.add(input), let id, let guest = model.guests.first(where:{ $0.id == id }),
                               let checked = guest.checkedAt,checked >= started {
                                acceptedGuestID = id; input = ""; dismiss()
                            } else if model.errorMessage == nil {
                                importError = ProductText.string(id.map { key in model.guests.contains(where:{ $0.id == key }) } == true ? "ios_key_import_pending" : "key_rejected_title")
                            }
                            else { importError = model.errorMessage; model.errorMessage = nil }
                        }
                    } label: {
                        ActionButtonLabel(title: ProductText.string("add_key_title"), busy: model.busy)
                    }
                    .buttonStyle(PrimaryActionStyle()).accessibilityIdentifier("key-import-accept")
                    .disabled(invite == nil || model.busy || readingPhoto || !model.canManageGuestAccess)
                    }
                }.padding(DesignMetrics.pageInset)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .taskSheetTitle(ProductText.string("add_key_title"))
            .onDisappear { if let id = acceptedGuestID { model.presentKeyAcceptance(id) } }
            .sheetDismissFooter(disabled: model.busy || readingPhoto) { dismiss() }
            .sheet(isPresented: $scanning) { QRScannerScreen { value in accept(value); scanning = false } }
            .onChange(of: photo) { value in
                guard let value else { return }
                readingPhoto = true
                importError = nil
                Task {
                    defer { readingPhoto = false; photo = nil }
                    do {
                        guard let bytes = try await value.loadTransferable(type: Data.self), bytes.count <= 20_000_000 else {
                            throw QRPhotoReader.Failure.noCode
                        }
                        accept(try await QRPhotoReader.read(bytes))
                    } catch { importError = ProductText.string("ios_import_photo_failure") }
                }
            }
        }.tint(Brand.ink)

    }

    private func accept(_ value: String) {
        do { input = try AccessLink.incomingText(value); importError = nil }
        catch { importError = ProductText.string("ios_import_invalid") }
    }
}

private struct ImportMethodRow: View {
    let symbol: String
    let title: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 20)).frame(width: 24).accessibilityHidden(true)
            Text(title).font(AppTypography.body)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(Brand.secondaryInk).accessibilityHidden(true)
        }
        .foregroundStyle(Brand.ink).padding(.horizontal, 16).frame(minHeight: 54).contentShape(Rectangle())
    }
}
