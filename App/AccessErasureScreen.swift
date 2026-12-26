import SwiftUI
import EntrixyCore

struct DataDeletionServersScreen:View {var body:some View{AccessErasureScreen()}}
private struct AccessErasureSelection:Identifiable {
    let target:AccessErasureTarget
    let title:String
    var receiptID:String?=nil
    var id:String{receiptID ?? target.id}
}
struct AccessErasureScreen:View {
    @EnvironmentObject private var app:AppModel
    @State private var operations:AccessErasureOperations?
    @State private var selected:AccessErasureSelection?
    @State private var storageError=false
    var body:some View {
        List {
            Section{Text(ProductText.string("ios_erasure_intro")).font(AppTypography.footnote).foregroundStyle(Brand.secondaryInk)}
            if storageError{Text(ProductText.string("ios_erasure_storage_error")).foregroundStyle(AppPalette.destructive)}
            if operations != nil {
                Section(ProductText.string("ios_erasure_device")) {
                    ForEach(app.owners.filter{$0.credentials != nil},id:\.server){owner in
                        if let credentials=owner.credentials,let target=try? AccessErasureTarget(scope:.device,server:owner.server,localID:credentials.deviceID) {
                            Button(owner.server){selected=AccessErasureSelection(target:target,title:owner.server)}.foregroundStyle(Brand.ink).accessibilityIdentifier("access-erasure-device-"+owner.server)
                        }
                    }
                }
                Section(ProductText.string("ios_erasure_guest")) {
                    ForEach(app.guests){guest in
                        if let target=try? AccessErasureTarget(scope:.guest,server:guest.invite.server,localID:guest.id) {
                            Button {
                                selected=AccessErasureSelection(target:target,title:guest.localKeyLabel ?? guest.hostLabel ?? guest.invite.server)
                            }label:{VStack(alignment:.leading,spacing:4){Text(guest.localKeyLabel ?? guest.hostLabel ?? guest.invite.server);Text(guest.invite.server).font(AppTypography.footnote).foregroundStyle(Brand.secondaryInk)}}.foregroundStyle(Brand.ink).accessibilityIdentifier("access-erasure-guest-"+guest.id)
                        }
                    }
                }
                if let operations,!operations.receipts.isEmpty {
                    Section(ProductText.string("ios_erasure_receipts")) {
                        ForEach(operations.receipts.reversed()){receipt in
                            Button {
                                selected=AccessErasureSelection(target:receipt.target,title:receipt.target.server,receiptID:receipt.id)
                            }label:{VStack(alignment:.leading,spacing:4){Text(receipt.target.server);Text(ProductText.date(Date(timeIntervalSince1970:Double(receipt.createdAt)),timeStyle:.shortened)).font(AppTypography.footnote);Text(ProductText.string(receipt.result == nil ? "ios_erasure_unknown" : "ios_erasure_complete")).font(AppTypography.footnote).foregroundStyle(Brand.secondaryInk)}}.foregroundStyle(Brand.ink)
                        }
                    }
                }
            }
        }.scrollContentBackground(.hidden).background(Color(uiColor:.systemGroupedBackground))
            .navigationTitle(ProductText.string("ios_erasure_title")).navigationBarTitleDisplayMode(.inline)
            .task{
                if operations == nil{do{
                    #if DEBUG && targetEnvironment(simulator)
                    if let fixture=try StageErasureCapture.operations(){operations=fixture;return}
                    #endif
                    operations=try AccessErasureOperations(storage:AccessErasureVault(),transport:AccessErasureClient())
                }catch{storageError=true}}
            }
            .sheet(item:$selected){selection in
                if let operations{AccessErasureForm(selection:selection,operations:operations).environmentObject(app)}
            }
    }
}
private struct AccessErasureForm:View {
    let selection:AccessErasureSelection
    let operations:AccessErasureOperations
    @EnvironmentObject private var app:AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var receiptID:String?
    @State private var busy=false
    @FocusState private var confirming:Bool
    @State private var confirmation=""
    @State private var cascade=false
    @State private var feedback:String?
    @State private var localCleanup:Bool?
    private var receipt:AccessErasureReceipt?{operations.receipts.first{$0.id==receiptID}}
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16){
                    Text(selection.title).font(AppTypography.heading)
                    Text(selection.target.server).font(AppTypography.footnote).foregroundStyle(Brand.secondaryInk)
                    Text(ProductText.string(selection.target.scope == .device ? "ios_erasure_device_warning" : "ios_erasure_guest_warning")).fixedSize(horizontal:false,vertical:true)
                    Text(ProductText.string("ios_erasure_copies_warning")).font(AppTypography.footnote).foregroundStyle(Brand.secondaryInk).fixedSize(horizontal:false,vertical:true)
                    if let receipt {
                        Text(ProductText.string("ios_erasure_counts",receipt.preview.counts["numbers",default:0],receipt.preview.counts["devices",default:0],receipt.preview.counts["user_keys",default:0])).font(AppTypography.footnote)
                        if receipt.result != nil {
                            Text(ProductText.string("ios_erasure_complete")).foregroundStyle(Brand.ink).accessibilityIdentifier("access-erasure-status")
                            if localCleanup != true {
                                Text(ProductText.string("ios_erasure_cleanup_hint")).font(AppTypography.footnote).foregroundStyle(Brand.secondaryInk)
                                Button(ProductText.string("ios_erasure_cleanup")){finishLocal()}.buttonStyle(SecondaryActionStyle()).disabled(busy)
                            }
                        }else if receipt.sent {
                            Text(ProductText.string("ios_erasure_unknown")).foregroundStyle(Brand.secondaryInk)
                            Button(ProductText.string("ios_erasure_check")){check()}.buttonStyle(SecondaryActionStyle()).disabled(busy)
                            Button(ProductText.string("ios_erasure_retry"),role:.destructive){execute(retry:true)}.buttonStyle(SecondaryActionStyle()).disabled(busy)
                        }else{
                            Toggle(ProductText.string("ios_erasure_confirm_scope"),isOn:$cascade).tint(AppPalette.selected).accessibilityIdentifier("access-erasure-cascade")
                            AppField(ProductText.string("ios_deletion_confirmation")){
                                TextField("DELETE",text:$confirmation).keyboardType(.asciiCapable).textInputAutocapitalization(.characters).autocorrectionDisabled().serverField().focused($confirming).submitLabel(.done).onSubmit{confirming=false}
                                    .accessibilityIdentifier("access-erasure-confirmation")
                            }
                            Button(role:.destructive){execute(retry:false)}label:{ActionButtonLabel(title:ProductText.string("ios_erasure_execute"),busy:busy)}
                                .buttonStyle(PrimaryActionStyle()).disabled(busy || confirmation != "DELETE" || !cascade)
                                .accessibilityIdentifier("access-erasure-execute")
                            Button(ProductText.string("ios_erasure_preview")){Task{await load()}}.buttonStyle(SecondaryActionStyle()).disabled(busy)
                        }
                    }else if !busy {
                        Button(ProductText.string("ios_erasure_preview")){Task{await load()}}.buttonStyle(SecondaryActionStyle())
                    }
                    if busy{ProgressView()}
                    if let feedback{Text(feedback).font(AppTypography.footnote).foregroundStyle(AppPalette.destructive).fixedSize(horizontal:false,vertical:true)}
                }.padding(DesignMetrics.pageInset)
            }.scrollDismissesKeyboard(.interactively).background(Color(uiColor:.systemGroupedBackground))
                .taskSheetTitle(ProductText.string("ios_erasure_title"))
                .sheetDismissFooter(ProductText.string(receipt?.sent == true ? "btn_close" : "btn_cancel"),disabled:busy){dismiss()}
        }.interactiveDismissDisabled(busy)
            .task{if let existing=selection.receiptID{receiptID=existing}else{await load()}}
            .onDisappear{if let receipt,!receipt.sent{try? operations.discardUnsent(receipt.id)}}
    }
    private func load() async {
        guard !busy else{return};busy=true;feedback=nil;defer{busy=false}
        do{let context=try app.accessErasureAuthorization(selection.target);let prepared=try await operations.prepare(context);receiptID=prepared.id;confirmation="";cascade=false}
        catch{feedback=message(error)}
    }
    private func execute(retry:Bool){
        guard !busy,let id=receiptID else{return}
        Task{
            do{
                let context=try app.accessErasureAuthorization(selection.target)
                guard app.beginAccessErasure() else{throw AccessErasureFailure.busy}
                busy=true;feedback=nil
                defer{app.endAccessErasure();busy=false}
                _ = try await operations.execute(id,authorization:context,confirmation:retry ? "DELETE" : confirmation,cascadeConfirmed:retry || cascade)
                app.endAccessErasure();finishLocal()
            }catch{feedback=message(error)}
        }
    }
    private func check(){
        guard !busy,let id=receiptID else{return};busy=true;feedback=nil
        Task{defer{busy=false};do{_ = try await operations.check(id);finishLocal()}catch{feedback=message(error)}}
    }
    private func finishLocal(){if let receipt{localCleanup=app.finishAccessErasureLocally(receipt)}}
    private func message(_ error:Error)->String {
        if error is AccessErasureVault.Failure{return ProductText.string("ios_erasure_storage_error")}
        if case AccessErasureFailure.server(let status,let code)=error {
            if code=="erasure_unavailable" || (receiptID == nil && status==404){return ProductText.string("ios_erasure_unavailable")}
            if code=="erasure_plan_changed"{return ProductText.string("ios_erasure_changed")}
        }
        return ProductText.string("ios_erasure_unknown")
    }
}
