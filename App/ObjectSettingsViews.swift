import SwiftUI
import EntrixyCore

/// Product destinations keep the owning server/key in the route. An expanded
/// card is not a generic object detail page and never performs a physical action.
enum ObjectSettingsTask: Identifiable {
    case edit(ObjectReference)
    case rename(ObjectReference)
    case automation(ObjectReference)
    var target: ObjectReference { switch self { case .edit(let target), .rename(let target), .automation(let target): return target } }
    var id: String { switch self { case .edit: return "edit:" + target.id; case .rename: return "rename:" + target.id; case .automation: return "automation:" + target.id } }
}

struct CatalogAvatar: View {
    let entry: CatalogObject
    let size: CGFloat
    var body: some View {
        switch entry {
        case let .owned(owner, object): OwnerObjectAvatar(object: object, masterKey: owner.masterKey, size: size)
        case let .received(guest, object): ObjectAvatar(object: object, guestID: guest.id, size: size)
        }
    }
}

struct CatalogStatusAvatar: View {
    @EnvironmentObject private var model: AppModel
    let entry: CatalogObject
    @ObservedObject var control: OwnerControlModel
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let status = model.objectAvailability(entry)
            let open = model.objectPosition(entry) == "open"
            ZStack {
                CatalogAvatar(entry: entry, size: 56)
                if open {
                    OpenPositionCorners().stroke(Color(red:149/255,green:193/255,blue:31/255),style:StrokeStyle(lineWidth:4,lineCap:.round))
                        .accessibilityHidden(true)
                }
            }.frame(width:64,height:64)
                .overlay(alignment: .bottomTrailing) {
                    Circle().fill(color(status)).frame(width: 10, height: 10)
                        .offset(x: -8, y: -8)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(description(status) + (open ? ". " + ProductText.string("guest_socket_opened") : ""))
        }
    }
    private func color(_ status: CatalogAvailability) -> Color {
        switch status { case .ready: return AppPalette.statusReady; case .connecting: return AppPalette.statusAmber; case .neutral: return AppPalette.statusBlue; case .offline, .unknown: return AppPalette.statusOffline }
    }
    private func description(_ status: CatalogAvailability) -> String {
        switch status {
        case .ready: return ProductText.string("ios_obj_available")
        case .offline: return ProductText.string("ios_obj_unavailable")
        case .connecting: return ProductText.string("pair_connecting")
        case .neutral: return ProductText.string("ios_https_request")
        case .unknown: return ProductText.string("ios_availability_unchecked")
        }
    }
}

/// The four original Android OpenPositionCorners paths: 14pt radius, 3pt
/// shoulders, 4pt inset in a 64pt canvas around the 56pt avatar. No clipping.
private struct OpenPositionCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let m: CGFloat = 4, r: CGFloat = 14, e: CGFloat = 3
        let x = rect.minX, y = rect.minY, w = rect.maxX, h = rect.maxY
        var p = Path()
        p.move(to:CGPoint(x:x+m,y:y+m+r+e)); p.addLine(to:CGPoint(x:x+m,y:y+m+r))
        p.addQuadCurve(to:CGPoint(x:x+m+r,y:y+m),control:CGPoint(x:x+m,y:y+m))
        p.addLine(to:CGPoint(x:x+m+r+e,y:y+m))
        p.move(to:CGPoint(x:w-m-r-e,y:y+m)); p.addLine(to:CGPoint(x:w-m-r,y:y+m))
        p.addQuadCurve(to:CGPoint(x:w-m,y:y+m+r),control:CGPoint(x:w-m,y:y+m))
        p.addLine(to:CGPoint(x:w-m,y:y+m+r+e))
        p.move(to:CGPoint(x:w-m,y:h-m-r-e)); p.addLine(to:CGPoint(x:w-m,y:h-m-r))
        p.addQuadCurve(to:CGPoint(x:w-m-r,y:h-m),control:CGPoint(x:w-m,y:h-m))
        p.addLine(to:CGPoint(x:w-m-r-e,y:h-m))
        p.move(to:CGPoint(x:x+m+r+e,y:h-m)); p.addLine(to:CGPoint(x:x+m+r,y:h-m))
        p.addQuadCurve(to:CGPoint(x:x+m,y:h-m-r),control:CGPoint(x:x+m,y:h-m))
        p.addLine(to:CGPoint(x:x+m,y:h-m-r-e))
        return p
    }
}

struct ObjectSourceLabel: View {
    let entry: CatalogObject
    private var symbol: String {
        switch entry.kind { case "ble": return "wave.3.right"; case "call": return "phone"; case "webhook": return "link"; default: return "cpu" }
    }
    var body: some View {
        HStack(spacing:4) {
            Image(systemName:symbol).font(.system(size:12)).frame(width:14,alignment:.leading)
            Text(entry.sourceLabel).font(AppTypography.caption)
        }.foregroundStyle(Brand.ink)
            .accessibilityElement(children:.combine).accessibilityLabel(entry.sourceLabel)
            .accessibilityIdentifier("object-source-" + entry.target.id)
    }
}

/// Object rows need a shared drawing surface so the dragged card can cross
/// neighboring rows. UIKit List cells clip independent custom translations.
struct SettingsRows<Content:View>: View {
    let freelyReorderable: Bool
    @ViewBuilder var content: () -> Content
    var body: some View {
        if freelyReorderable {
            ScrollView {
                LazyVStack(spacing:12) { content() }
                    .padding(.horizontal,20).padding(.vertical,12)
            }
        } else { List { content() } }
    }
}

struct ObjectSettingsRows: View {
    @EnvironmentObject private var model: AppModel
    let entries: [CatalogObject]
    @State private var expanded = Set<ObjectReference>()
    @State private var task: ObjectSettingsTask?
    @State private var rowFrames: [String:CGRect] = [:]
    @GestureState private var dragging: ObjectReference?
    @State private var dragTarget: ObjectReference?
    @State private var dragTranslation: CGFloat = 0
    @State private var dragDestination: Int?

    private func dragOffset(_ target: ObjectReference) -> CGFloat {
        guard let moving = dragTarget, let source = entries.firstIndex(where:{ $0.target == moving }),
              let index = entries.firstIndex(where:{ $0.target == target }), let destination = dragDestination else { return 0 }
        if target == moving { return dragTranslation }
        let step = (rowFrames[moving.id]?.height ?? 0) + 12
        if source < index && index <= destination { return -step }
        if destination <= index && index < source { return step }
        return 0
    }

    var body: some View {
        ForEach(entries) { entry in
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName:"line.3.horizontal")
                        .font(.system(size:21)).foregroundStyle(Brand.secondaryInk)
                        .frame(width:44,height:56).contentShape(Rectangle())
                        .highPriorityGesture(reorderGesture(entry.target))
                        .accessibilityElement(children:.ignore).accessibilityAddTraits(.isButton)
                        .accessibilityLabel(ProductText.string("ios_object_reorder"))
                        .accessibilityIdentifier("object-drag-" + entry.target.id)
                        .accessibilityAction(named:ProductText.string("ios_move_up")) { move(entry.target,by:-1) }
                        .accessibilityAction(named:ProductText.string("ios_move_down")) { move(entry.target,by:1) }
                    Button { model.objectAvatarTarget = entry.target } label: {
                        CatalogAvatar(entry:entry,size:56).frame(width:56,height:56).contentShape(Rectangle())
                    }.buttonStyle(.plain).frame(width:56,height:56).contentShape(Rectangle())
                        .accessibilityLabel(ProductText.string("avatar_picker_title"))
                        .accessibilityIdentifier("object-avatar-" + entry.target.id).disabled(entry.deletionPending)
                    Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if expanded.contains(entry.target) { expanded.remove(entry.target) }
                        else { expanded.insert(entry.target) }
                    }
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.objectLabel(entry)).font(AppTypography.heading).foregroundStyle(Brand.ink)
                            ObjectSourceLabel(entry: entry)
                            if case let .owned(_, object) = entry, object.pending != nil {
                                Text(object.sent ? ProductText.string("ios_server_confirmation_pending") : ProductText.string("ios_change_not_applied"))
                                    .font(AppTypography.caption).foregroundStyle(Brand.secondaryInk)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: expanded.contains(entry.target) ? "chevron.up" : "chevron.down")
                            .font(AppTypography.caption.weight(.semibold)).foregroundStyle(Brand.secondaryInk)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityIdentifier("object-settings-" + entry.target.id)
                    .accessibilityValue(expanded.contains(entry.target) ? ProductText.string("ios_expanded") : ProductText.string("ios_collapsed"))
                }
                if expanded.contains(entry.target) {
                    Divider()
                    HStack(spacing: 10) {
                        Button { task = entry.kindTask } label: {
                            Image(systemName: entry.isOwned ? "gearshape" : "pencil").font(.system(size:21))
                        }.buttonStyle(SquareIconActionStyle())
                            .accessibilityLabel(entry.isOwned ? ProductText.string("net_ban_settings") : ProductText.string("add_object_name"))
                            .accessibilityIdentifier("object-edit-" + entry.target.id)
                        Button { task = .automation(entry.target) } label: {
                            AutomationIcon()
                        }.buttonStyle(SquareIconActionStyle()).accessibilityLabel(ProductText.string("automation_icon_desc"))
                        if entry.isOwned && entry.kind == "ble" {
                            Button { model.bleInformationTarget = entry.target } label: {
                                Image(systemName:"info.circle").font(.system(size:21))
                            }.buttonStyle(SquareIconActionStyle()).accessibilityLabel(ProductText.string("set_info"))
                                .accessibilityIdentifier("object-info-" + entry.target.id)
                        }
                        Button(role: .destructive) { model.objectRemovalTarget = entry.target } label: {
                            Image(systemName: "trash").font(.system(size:21))
                        }.buttonStyle(SquareIconActionStyle())
                            .accessibilityLabel(entry.isOwned ? ProductText.string("btn_delete") : ProductText.string("btn_dismiss"))
                            .disabled(model.ownerBusy || model.busy || entry.deletionPending)
                    }
                    if case let .owned(_, object) = entry, let message = model.ownerObjectMessages[object.id] {
                        Text(ProductText.systemMessage(message)).font(AppTypography.detail).foregroundStyle(Brand.secondaryInk)
                    }
                }
            }.padding(12)
                .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:16))
                .onGeometryChange(for:CGRect.self) { geometry in
                    geometry.frame(in:.global)
                } action: { frame in
                    // Each List cell owns its geometry callback. Preferences
                    // collected above the ForEach can be isolated by cell hosts.
                    if dragTarget == nil { rowFrames[entry.target.id] = frame }
                }
                .offset(y:dragOffset(entry.target))
                .zIndex(dragTarget == entry.target ? 1 : 0)
                .animation(dragTarget == entry.target ? nil : .easeInOut(duration:0.18),value:dragDestination)
                .listRowSeparator(.hidden)
                .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
        }
        .onChange(of:dragging) { value in
            if value == nil { dragTarget = nil; dragTranslation = 0; dragDestination = nil }
        }
        .sheet(item: $task) { task in
            switch task {
            case .edit(let target):
                if case let .owned(server, id) = target {
                    NavigationStack { OwnerObjectEditor(server: server, objectID: id) }
                        .sheetDismissFooter(disabled: model.ownerBusy) { self.task = nil }
                }
            case .rename(let target): ReceivedObjectNameScreen(target: target)
            case .automation(let target): AutomationEditor(destination: .object(target))
            }
        }
        .task {
            #if DEBUG && targetEnvironment(simulator)
            if let route = StageTwoCapture.current, [StageTwoCapture.ownerExpanded, .guestExpanded, .ownerBLEObjects].contains(route), let first = entries.first {
                expanded.insert(first.target)
            }
            #endif
        }
    }

    private func reorderGesture(_ target:ObjectReference) -> some Gesture {
        LongPressGesture(minimumDuration:0.35)
            .sequenced(before:DragGesture(minimumDistance:0,coordinateSpace:.global))
            .updating($dragging) { value,state,_ in
                if case .second(true,_) = value { state = target }
            }
            .onChanged { value in
                guard model.canManageGuestAccess, case .second(true,let drag?) = value,
                      let origin = rowFrames[target.id] else { return }
                dragTarget = target
                dragTranslation = drag.translation.height
                let center = origin.midY + drag.translation.height
                dragDestination = entries.indices.min { left,right in
                    abs((rowFrames[entries[left].target.id]?.midY ?? center) - center) <
                    abs((rowFrames[entries[right].target.id]?.midY ?? center) - center)
                }
            }
            .onEnded { value in
                defer { dragTarget = nil; dragTranslation = 0; dragDestination = nil }
                guard model.canManageGuestAccess, case .second(true,_) = value,
                      let destination = dragDestination else { return }
                var targets = model.catalogObjects().map(\.target)
                let destinationTarget = entries[destination].target
                guard let source = targets.firstIndex(of:target),
                      let to = targets.firstIndex(of:destinationTarget), source != to else { return }
                targets.remove(at:source); targets.insert(target,at:to)
                withAnimation(.easeInOut(duration:0.18)) { model.reorderObjects(targets) }
            }
    }

    private func move(_ target:ObjectReference,by offset:Int) {
        var targets = model.catalogObjects().map(\.target)
        guard let source = targets.firstIndex(of:target),targets.indices.contains(source+offset) else { return }
        targets.swapAt(source,source+offset); model.reorderObjects(targets)
    }

}

/// SettingsScreen.infoBleId: same owner-only fields and no invented readings.
struct BLEInformationDialog: View {
    @EnvironmentObject private var model: AppModel
    let target: ObjectReference
    var body: some View {
        AppDialogSurface {
            TimelineView(.periodic(from:.now,by:1)) { timeline in
                VStack(alignment:.leading,spacing:16) {
                    Text(model.catalogObject(target).map { model.objectLabel($0) } ?? ProductText.string("set_info"))
                        .font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    if let entry = model.catalogObject(target), case .owned(let owner,_) = entry,
                       model.ownerAccessIsUsable(owner.server), let info = model.bleInformation[target] {
                        KeyValueRow(title:ProductText.string("ble_info_battery"),value:"\(info.batteryPercent)%")
                        KeyValueRow(title:ProductText.string("ble_info_hw"),value:hardware(info.hardwareModel))
                        KeyValueRow(title:ProductText.string("ble_info_fw"),value:"v\(info.firmwareMajor).\(info.firmwareMinor)")
                        KeyValueRow(title:ProductText.string("ble_info_sleep"),value:info.sleepSeconds.map { $0 == 0 ? ProductText.string("ble_info_sleep_none") : ProductText.string("ble_info_sleep_fmt",Int($0)) } ?? ProductText.string("ble_info_sleep_none"))
                        KeyValueRow(title:ProductText.string("ble_info_state"),value:status(info.statusFlags))
                        Text(ProductText.string("ble_info_updated_fmt",max(0,Int(timeline.date.timeIntervalSince(info.observedAt)))))
                            .font(AppTypography.footnote).foregroundStyle(Brand.secondaryInk)
                    } else { Text(ProductText.string("ble_info_no_data")).font(AppTypography.body) }

                }
            }
        } footer: {
            Button(ProductText.string("btn_close")) { model.bleInformationTarget = nil }.buttonStyle(SquareIconActionStyle())
        }
    }
    private func hardware(_ value: UInt8) -> String {
        switch value { case 0: return "Generic / unknown"; case 1: return "ESP32-C3"; case 2: return "ESP32-S3"; case 3: return "ESP32-C6"; default: return "Custom (#\(value))" }
    }
    private func status(_ value: UInt8) -> String {
        let fields: [(UInt8,String)] = [(1,"relay"),(2,"lowbat"),(4,"clock"),(8,"tamper"),(16,"ntp")]
        let flags = fields.filter { value & $0.0 != 0 }.map { ProductText.string("ble_info_flag_" + $0.1) }
        return flags.isEmpty ? ProductText.string("ble_info_state_ok") : flags.joined(separator:", ")
    }
}

private extension CatalogObject {
    var isOwned: Bool { if case .owned = self { return true }; return false }
    var kindTask: ObjectSettingsTask { isOwned ? .edit(target) : .rename(target) }
    var deletionPending: Bool {
        if case let .owned(owner, object) = self { return object.pending != nil || object.available == false || owner.isMoving(object.id) }
        return false
    }
}

private struct ReceivedObjectNameScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let target: ObjectReference
    @State private var label = ""
    @State private var initialized = false
    @FocusState private var editing: Bool
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AppField(ProductText.string("add_object_name")) {
                        TextField(ProductText.string("add_object_name"),text:$label).autocorrectionDisabled().focused($editing).submitLabel(.done)
                            .onSubmit { editing = false }
                            .onChange(of:label) { value in
                                let normalized = String(value.replacingOccurrences(of:"\n",with:"").replacingOccurrences(of:"\r",with:"").prefix(64))
                                if normalized != value { label = normalized }
                            }
                    }
                } footer: { Text(ProductText.string("ios_obj_local_name_hint")) }
                Section {
                    Button(ProductText.string("btn_save")) { let name = label; editing = false; if model.renameReceivedObject(target,label:name) { dismiss() } }
                        .buttonStyle(PrimaryActionStyle()).actionListRow().disabled(model.busy || model.catalogObject(target) == nil)
                }
            }.taskSheetTitle(ProductText.string("ios_obj_name"),form:true)
                .sheetDismissFooter(disabled: model.busy) { dismiss() }
                .task {
                    guard !initialized else { return }; initialized = true
                    if let entry = model.catalogObject(target) { label = model.objectLabel(entry) }
                }
        }
    }
}

struct AddCatalogObjectScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var completion: ((ObjectReference?) -> Void)? = nil
    private func finish(_ target: ObjectReference?) { completion?(target); dismiss() }
    var body: some View {
        AddOwnerObjectScreen(server:model.selectedOwnerServer,completion:finish)
    }
}


struct ObjectRemovalConfirmation: View {
    @EnvironmentObject private var model: AppModel
    let target: ObjectReference
    private var received: Bool { if case .received = target { return true }; return false }
    var body: some View {
        AppConfirmationDialog(title: received ? ProductText.string("ios_obj_hide_title") : ProductText.string("confirm_delete_object_title"),
            message: message, actionTitle: received ? ProductText.string("ios_obj_hide") : ProductText.string("ios_obj_delete"), destructive: true,
            cancel: { model.objectRemovalTarget = nil }, confirm: {
                guard model.canManageGuestAccess, model.catalogObject(target) != nil else { model.objectRemovalTarget = nil; return }
                switch target {
                case let .owned(server, objectID):
                    model.objectRemovalTarget = nil
                    Task { await model.deleteOwnerObject(server: server, objectID: objectID) }
                case .received:
                    if model.hideReceivedObject(target) { model.objectRemovalTarget = nil }
                }
            })
    }
    private var message: String {
        let label = model.catalogObject(target).map { "«" + model.objectLabel($0) + "». " } ?? ""
        return label + (received ? ProductText.string("ios_obj_hide_hint") : ProductText.string("ios_obj_delete_guests_hint"))
    }
}
