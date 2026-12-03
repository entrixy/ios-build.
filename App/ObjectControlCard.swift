import SwiftUI
import EntrixyCore

/// ActionCard.kt: independent trailing camera button, stream below the same
/// action row, all inside one card. No nested buttons or separate camera page.
struct ObjectControlCard<MainLabel: View>: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var automation: AutomationCoordinator
    let entry: CatalogObject
    let accessibilityText: String
    let status: String?
    let statusLevel: String
    let action: () -> Bool
    let mainLabel: () -> MainLabel
    init(automation: AutomationCoordinator, entry: CatalogObject, accessibilityText: String,
         status: String? = nil, statusLevel: String = "info", action: @escaping () -> Bool, @ViewBuilder mainLabel: @escaping () -> MainLabel) {
        _automation = ObservedObject(wrappedValue:automation)
        self.entry = entry; self.accessibilityText = accessibilityText; self.status = status; self.statusLevel = statusLevel; self.action = action; self.mainLabel = mainLabel
    }
    @State private var cameraOpen = false
    @State private var dismissedStatus: String?
    private var geo: AutomationTemplate? {
        guard let template = try? app.automationContext(.object(entry.target)).template,
              template.geoEnabled, template.geoLat != nil, template.geoLon != nil else { return nil }
        return template
    }
    private var distance: Double? { automation.readiness[entry.target]?.distanceM }
    private var automaticReady: Bool {
        guard let geo, geo.combineMode != "all" else { return false }
        return automation.readiness[entry.target]?.ready == true
    }
    private var approaching: Bool {
        guard let geo, geo.combineMode != "all", let distance else { return false }
        return distance <= Double(max((geo.radiusM ?? 30) + 250,300)) && automation.readiness[entry.target]?.matched != true
    }
    private var camera: ObjectCameraContext? { app.cameraContext(entry.target) }
    private var nearby: Bool {
        guard let context = try? app.automationContext(.object(entry.target)), context.template.geoEnabled,
              let distance = automation.readiness[entry.target]?.distanceM else { return false }
        return distance <= Double(context.template.radiusM ?? 30)
    }
    private var statusColor: Color {
        switch statusLevel {
        case "error","danger": return AppPalette.errorSurface
        case "success": return AppPalette.selectedSurface
        case "warning": return Color(red:1,green:0.86,blue:0.64)
        default: return AppPalette.secondary
        }
    }
    private var pendingCall: Bool {
        guard case let .owned(owner,object) = entry else { return false }
        return app.ownerControl.phoneRequests.contains { $0.server == owner.server && $0.objectID == object.id }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:8) {
                Button {
                    dismissedStatus = nil
                    AppSoundCenter.shared.play(.tap)
                    let accepted = action()
                    if !accepted { AppSoundCenter.shared.play(.error) }
                    if accepted, camera?.configuration.showWhen == "call" { cameraOpen = true }
                } label: { mainLabel().frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle()) }
                    .buttonStyle(CardActionStyle()).accessibilityLabel(accessibilityText)
                    .accessibilityHint(ProductText.string("ios_object_action_accessibility"))
                if camera != nil {
                    Button { withAnimation(.easeInOut(duration:0.18)) { cameraOpen.toggle() } } label: {
                        Image(systemName:"video").font(.system(size:24)).foregroundStyle(Brand.ink)
                            .frame(width:44,height:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(ProductText.string("stream_enable"))
                        .accessibilityValue(cameraOpen ? ProductText.string("btn_close") : ProductText.string("btn_open"))
                }
            }
            if let status, status != dismissedStatus {
                HStack(alignment:.center,spacing:8) {
                    Text(ProductText.systemMessage(status)).font(.caption).fixedSize(horizontal:false,vertical:true)
                        .frame(maxWidth:.infinity,alignment:.leading)
                    Button { withAnimation(.easeInOut(duration:0.18)) { dismissedStatus = status } } label: {
                        Image(systemName:"xmark").font(.system(size:12)).frame(width:28,height:28)
                    }.buttonStyle(.plain).accessibilityLabel(ProductText.string("btn_close"))
                }.padding(.leading,12).padding(.trailing,4).padding(.vertical,6)
                    .foregroundStyle(["error","danger"].contains(statusLevel) ? Color.white : AppPalette.inkOnLight)
                    .background(statusColor,in:RoundedRectangle(cornerRadius:12))
                    .accessibilityIdentifier("object-inline-status-" + entry.target.id)
                    .transition(.opacity.combined(with:.move(edge:.top)))
            }
            if cameraOpen, let camera { ObjectCameraStream(context:camera) }
        }
        .padding(14).background(automaticReady ? AppPalette.statusReady : approaching ? AppPalette.statusAmber : Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:18))
        .animation(.easeInOut(duration:0.18),value:status)
        .onChange(of:status) { _ in dismissedStatus = nil }
        .environment(\.colorScheme,automaticReady ? .dark : approaching ? .light : colorScheme)
        .onAppear { updateVisibility() }
        .onChange(of:camera) { value in if value == nil { cameraOpen = false } else { updateVisibility() } }
        .onChange(of:nearby) { _ in updateVisibility() }
        .onChange(of:pendingCall) { _ in updateVisibility() }
        .onChange(of:app.cameraActivity[entry.target]) { _ in
            if camera?.configuration.showWhen == "call" { cameraOpen = true }
        }
    }
    private func updateVisibility() {
        guard let camera else { return }
        if camera.configuration.showWhen == "always" || (camera.configuration.showWhen == "nearby" && nearby) || (camera.configuration.showWhen == "call" && pendingCall) { cameraOpen = true }
    }
}


/// Android ActionCard: the GEO pin and distance follow the source in the SAME
/// small metadata row beneath the object name, never below the whole avatar.
struct ObjectControlMetadata: View {
    @EnvironmentObject private var app:AppModel
    @ObservedObject var automation:AutomationCoordinator
    let entry:CatalogObject
    private var geo:AutomationTemplate? {
        guard let value = try? app.automationContext(.object(entry.target)).template,value.geoEnabled else { return nil }
        return value
    }
    private var distance:Double? { automation.readiness[entry.target]?.distanceM }
    private var distanceText:String? {
        guard let distance,distance.isFinite,distance >= 0 else { return nil }
        if distance < 1000 { return ProductText.string("action_dist_meters",Int(distance)) }
        if distance < 10000 { return ProductText.string("action_dist_km",distance/1000) }
        return ProductText.string("action_dist_km_int",Int(distance/1000))
    }
    private var tint:Color {
        guard let geo,geo.geoLat != nil,geo.geoLon != nil else { return AppPalette.errorSurface }
        if geo.combineMode != "all",automation.readiness[entry.target]?.ready == true { return .white }
        guard let distance else { return Brand.ink }
        let radius = Double(geo.radiusM ?? 30)
        if distance <= radius { return AppPalette.statusReady }
        if geo.combineMode != "all",distance <= max(radius+250,300) { return .black }
        return Brand.ink
    }
    var body: some View {
        HStack(alignment:.center,spacing:0) {
            ObjectSourceLabel(entry:entry)
            if geo != nil {
                HStack(spacing:4) {
                    Image(systemName:"mappin.and.ellipse").font(.system(size:12))
                    if let distanceText { Text(distanceText).font(AppTypography.caption) }
                }.foregroundStyle(tint).padding(.leading,12)
                    .accessibilityElement(children:.combine)
                    .accessibilityLabel(distanceText.map { ProductText.string("action_distance_to",$0) } ?? ProductText.string("action_distance_unknown"))
                    .accessibilityIdentifier("object-distance-" + entry.target.id)
            }
        }
        .accessibilityIdentifier("object-metadata-" + entry.target.id)
    }
}
