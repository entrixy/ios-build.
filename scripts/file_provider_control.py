"""Independent UIKit/File Provider reproduction; never builds or imports Entrixy."""
import argparse
import json
from pathlib import Path
import plistlib
import subprocess
from prepare_review_simulator import prepared_device
from run_xctest import run_xctest
from test_simulator import retain_files_failure_diagnostics


WRITER_SOURCE = r'''import Foundation

enum CoordinatedBackupFileError: Error { case replacementRequired }
enum CoordinatedBackupFileWriter {
    static func write(_ data:Data,to directory:URL,filename:String,replacing:Bool) throws -> URL {
        guard directory.isFileURL, !filename.isEmpty, filename != ".", filename != "..",
              filename.utf8.count <= 240, !filename.contains("/"), !filename.contains("\\"),
              !filename.contains(":"), !filename.contains("\0") else {
            throw NSError(domain:NSCocoaErrorDomain,code:NSFileWriteInvalidFileNameError)
        }
        let scoped = directory.startAccessingSecurityScopedResource()
        let own = directory.resolvingSymlinksInPath().path.hasPrefix(URL(fileURLWithPath:NSHomeDirectory()).resolvingSymlinksInPath().path + "/")
        guard scoped || own else { throw NSError(domain:NSCocoaErrorDomain,code:NSFileWriteNoPermissionError) }
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        guard try directory.resourceValues(forKeys:[.isDirectoryKey]).isDirectory == true else {
            throw NSError(domain:NSCocoaErrorDomain,code:NSFileWriteInvalidFileNameError)
        }
        let destination = directory.appendingPathComponent(filename,isDirectory:false)
        var coordinationError:NSError?, result:Result<URL,Error>?
        let options:NSFileCoordinator.WritingOptions = replacing ? .forReplacing : []
        NSFileCoordinator().coordinate(writingItemAt:destination,options:options,error:&coordinationError) { target in
            do {
                try Task.checkCancellation()
                var isDirectory:ObjCBool = false
                let exists = FileManager.default.fileExists(atPath:target.path,isDirectory:&isDirectory)
                guard !isDirectory.boolValue else { throw NSError(domain:NSCocoaErrorDomain,code:NSFileWriteFileExistsError) }
                if exists && !replacing { throw CoordinatedBackupFileError.replacementRequired }
                if replacing {
                    try data.write(to:target,options:.atomic)
                } else {
                    // A same-directory move refuses an intervening destination;
                    // do not use atomic's implicit overwrite without consent.
                    let staging = target.deletingLastPathComponent().appendingPathComponent(".entrixy-write-" + UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at:staging) }
                    try data.write(to:staging,options:.atomic)
                    try Task.checkCancellation()
                    try FileManager.default.moveItem(at:staging,to:target)
                }
                result = .success(target)
            } catch { result = .failure(error) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw NSError(domain:NSCocoaErrorDomain,code:NSFileWriteUnknownError) }
        return try result.get()
    }
}
'''


APP_SOURCE = r'''import UIKit
import UniformTypeIdentifiers

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey:Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = ControlController()
        self.window = window; window.makeKeyAndVisible(); return true
    }
}

private final class ControlController: UIViewController, UIDocumentPickerDelegate {
    private let status = UILabel()
    private var exporting = false
    private var expected = Data()
    private var retainedSource: URL?
    private var selectedFolder: URL?
    private let launchID = UUID().uuidString
    private var folderMode:Bool { ProcessInfo.processInfo.arguments.contains("atomic-folder") }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .systemBackground
        status.text = "Ready"; status.accessibilityIdentifier = "status"
        let save = UIButton(type:.system), load = UIButton(type:.system)
        save.setTitle("Export",for:.normal); save.accessibilityIdentifier = "export"
        load.setTitle("Import",for:.normal); load.accessibilityIdentifier = "import"
        save.addTarget(self,action:#selector(exportFile),for:.touchUpInside)
        load.addTarget(self,action:#selector(importFile),for:.touchUpInside)
        let stack = UIStackView(arrangedSubviews:[save,load,status])
        stack.axis = .vertical; stack.spacing = 24; stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:24),
            stack.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-24),
            stack.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor,constant:24)])
    }
    @objc private func exportFile() {
        do {
            let arguments = ProcessInfo.processInfo.arguments
            let index = arguments.firstIndex(of:"--extension")!
            let ext = arguments[index+1]
            expected = Data(("public-control-fixture-" + UUID().uuidString).utf8)
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false)
            let file = directory.appendingPathComponent("FileProviderControl." + ext)
            try expected.write(to:file,options:.atomic)
            retainedSource = file // No source deletion at any point in the reproduction.
            exporting = true; status.text = "Selecting"
            show(folderMode ? UIDocumentPickerViewController(forOpeningContentTypes:[.folder],asCopy:false)
                            : UIDocumentPickerViewController(forExporting:[file],asCopy:true))
        } catch { status.text = "Error: " + String((error as NSError).code) }
    }
    @objc private func importFile() {
        exporting = false; status.text = "Selecting"
        show(UIDocumentPickerViewController(forOpeningContentTypes:[.data],asCopy:true))
    }
    private func show(_ picker:UIDocumentPickerViewController) {
        picker.delegate = self; picker.shouldShowFileExtensions = true
        present(picker,animated:true)
    }
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard let url = urls.first else { status.text = "No URL"; return }
        if exporting && folderMode {
            controller.dismiss(animated:true) { self.writeFolder(url,replacing:false) }
            return
        }
        defer { controller.dismiss(animated:true) }
        if exporting { status.text = "Saved"; return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let equal = try Data(contentsOf:url) == expected
            status.text = equal ? "Imported" : "Wrong bytes"
            if folderMode { record(readMatches:equal) }
        }
        catch { status.text = "Error: " + String((error as NSError).code) }
    }
    func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController) {
        status.text = "Cancelled"; controller.dismiss(animated:true)
    }
    private var receiptURL:URL { FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("control-result-" + launchID + ".json") }
    private func record(readMatches:Bool) {
        let value:[String:Any] = ["fixture":true,"launch_id":launchID,"method":"atomic-folder","bytes":expected.count,
            "directory":selectedFolder?.lastPathComponent ?? "","written":true,"read_matches":readMatches]
        if let data = try? JSONSerialization.data(withJSONObject:value,options:.sortedKeys) { try? data.write(to:receiptURL,options:.atomic) }
    }
    private func writeFolder(_ folder:URL,replacing:Bool) {
        let payload = expected, name = retainedSource!.lastPathComponent
        status.text = "Writing"
        Task { [weak self] in
            let result = await Task.detached(priority:.userInitiated) {
                Result { try CoordinatedBackupFileWriter.write(payload,to:folder,filename:name,replacing:replacing) }
            }.value
            guard let self else { return }
            switch result {
            case .success:
                selectedFolder = folder; status.text = "Saved"; record(readMatches:false)
            case .failure(CoordinatedBackupFileError.replacementRequired):
                let alert = UIAlertController(title:"Replace existing file?",message:name,preferredStyle:.alert)
                alert.addAction(UIAlertAction(title:"Отмена",style:.cancel))
                alert.addAction(UIAlertAction(title:"Заменить",style:.destructive) { _ in self.writeFolder(folder,replacing:true) })
                present(alert,animated:true)
            case .failure(let error): status.text = "Error: " + String((error as NSError).code)
            }
        }
    }
}
'''

UI_SOURCE = r'''import XCTest

final class FileProviderControlTests: XCTestCase {
    private var app: XCUIApplication?
    override func setUp() { continueAfterFailure = false }
    override func tearDown() {
        if (testRun?.failureCount ?? 0) > 0 {
            let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
            shot.lifetime = .keepAlways; add(shot)
            if let app { print("CONTROL_FAILURE_HIERARCHY\n" + app.debugDescription) }
        }
    }
    func testExportImportAndReplacementWithIndependentUIKit() {
        let app = XCUIApplication(); self.app = app
        let ext = ProcessInfo.processInfo.environment["PROBE_EXTENSION"]!
        let method = ProcessInfo.processInfo.environment["PROBE_METHOD"] ?? "direct"
        app.launchArguments = ["--extension",ext,"--method",method,"-AppleLanguages","(ru)","-AppleLocale","ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["export"].waitForExistence(timeout:20)); app.buttons["export"].tap()
        func button(_ labels:[String]) -> XCUIElement {
            app.buttons.matching(NSPredicate(format:"label IN %@",labels)).firstMatch
        }
        func localFolder() {
            let labels = ["On My iPhone","На iPhone","На\u{00a0}iPhone","На моем iPhone","На моём iPhone"]
            let cell = app.cells.matching(NSPredicate(format:"label IN %@",labels)).firstMatch
            let control = button(labels)
            if cell.exists && cell.isHittable { cell.tap() }
            else if control.exists && control.isHittable { control.tap() }
        }
        let save = button(method == "atomic-folder" ? ["Open","Открыть","Done","Готово","Select","Выбрать"] : ["Save","Сохранить"])
        XCTAssertTrue(save.waitForExistence(timeout:45))
        if !save.isEnabled {
            let browse = button(["Browse","Обзор"])
            if browse.exists && browse.isHittable { browse.tap() }
            localFolder()
        }
        let before = XCTAttachment(string:app.debugDescription)
        before.name = "control-export-destination"; before.lifetime = .keepAlways; add(before)
        guard save.waitForExistence(timeout:15) else { XCTFail("The selected local folder has no confirmation button"); return }
        XCTAssertTrue(save.isEnabled); XCTAssertTrue(save.isHittable); save.tap()
        let replace = button(["Replace","Заменить"])
        let saved = app.staticTexts.matching(NSPredicate(format:"identifier == 'status' AND label == 'Saved'")).firstMatch
        let deadline = Date().addingTimeInterval(30)
        let ready = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in saved.exists || replace.exists },object:nil)
        guard XCTWaiter.wait(for:[ready],timeout:30) == .completed else { XCTFail("Save or replacement confirmation did not appear"); return }
        if replace.exists && replace.isHittable { replace.tap() }
        XCTAssertTrue(saved.waitForExistence(timeout:max(0,deadline.timeIntervalSinceNow)),"Independent UIKit export was not acknowledged")
        app.buttons["import"].tap()
        let browse = button(["Browse","Обзор"])
        XCTAssertTrue(browse.waitForExistence(timeout:15)); browse.tap()
        let file = app.cells.matching(NSPredicate(format:"label CONTAINS %@","FileProviderControl")).firstMatch
        if !file.exists || !file.isHittable { localFolder() }
        if !file.exists || !file.isHittable {
            let downloads = app.cells.matching(NSPredicate(format:"label IN %@",["Downloads","Загрузки"])).firstMatch
            if downloads.exists && downloads.isHittable { downloads.tap() }
        }
        XCTAssertTrue(file.waitForExistence(timeout:20)); XCTAssertTrue(file.isHittable); file.tap()
        let imported = app.staticTexts.matching(NSPredicate(format:"identifier == 'status' AND label == 'Imported'")).firstMatch
        XCTAssertTrue(imported.waitForExistence(timeout:30),"Import must return exactly this launch's new bytes")
    }
}
'''


def prepare():
    root = Path('.local-checks/provider-control')
    root.mkdir(parents=True,exist_ok=False)
    (root/'ControlApp.swift').write_text(APP_SOURCE)
    (root/'ControlTests.swift').write_text(UI_SOURCE)
    (root/'CoordinatedWriter.swift').write_text(WRITER_SOURCE)
    properties = {'CFBundleDisplayName':'File Provider Control','UILaunchScreen':{},
        'UISupportedInterfaceOrientations':['UIInterfaceOrientationPortrait'],
        'LSSupportsOpeningDocumentsInPlace':True,
        'CFBundleDocumentTypes':[{'CFBundleTypeRole':'Viewer','LSHandlerRank':'Alternate',
            'LSItemContentTypes':['public.plain-text','com.entrixy.ios.backup']}],
        'UTExportedTypeDeclarations':[{'UTTypeIdentifier':'com.entrixy.ios.backup',
            'UTTypeConformsTo':['public.data'],'UTTypeTagSpecification':{'public.filename-extension':['eib']}}]}
    spec = {'name':'FileProviderControl','options':{'deploymentTarget':{'iOS':'16.0'}},
        'settings':{'base':{'SWIFT_VERSION':'5.0'}},'targets':{
            'FileProviderControl':{'type':'application','platform':'iOS','sources':['ControlApp.swift','CoordinatedWriter.swift'],
                'settings':{'base':{'PRODUCT_BUNDLE_IDENTIFIER':'com.entrixy.fileprovidercontrol'}},
                'info':{'path':'ControlInfo.plist','properties':properties}},
            'FileProviderControlUITests':{'type':'bundle.ui-testing','platform':'iOS','sources':['ControlTests.swift'],
                'settings':{'base':{'PRODUCT_BUNDLE_IDENTIFIER':'com.entrixy.fileprovidercontrol.tests',
                    'TEST_TARGET_NAME':'FileProviderControl'}},'info':{'path':'TestsInfo.plist'},
                'dependencies':[{'target':'FileProviderControl'}]}},
        'schemes':{'FileProviderControl':{'build':{'targets':{'FileProviderControl':'all'}},
            'test':{'targets':['FileProviderControlUITests']}}}}
    (root/'project.json').write_text(json.dumps(spec,indent=2)+'\n')


def test(ext,method):
    report = json.loads(Path('.local-checks/ci/prepared-device.json').read_text())
    device = prepared_device('.local-checks/ci/prepared-device.json',report['runtime'])
    products = Path('.local-checks/ProviderControlDerivedData/Build/Products')
    sources = list(products.glob('*.xctestrun'))
    if len(sources) != 1: raise RuntimeError('Expected one independent control test product')
    source = sources[0]; data = plistlib.loads(source.read_bytes())
    configurations = data.get('TestConfigurations')
    targets = ([target for configuration in configurations for target in configuration.get('TestTargets',[])]
               if configurations else [value for value in data.values() if isinstance(value,dict) and 'TestBundlePath' in value])
    ui = [target for target in targets if 'FileProviderControlUITests' in str(target.get('TestBundlePath',''))]
    if len(ui) != 1: raise RuntimeError('Expected the independent control UI target')
    ui[0].setdefault('EnvironmentVariables',{})['PROBE_EXTENSION'] = ext
    ui[0]['EnvironmentVariables']['PROBE_METHOD'] = method
    runfile = source.with_name(source.stem+'-control.xctestrun'); runfile.write_bytes(plistlib.dumps(data))
    result = Path('.local-checks/ProviderControlResults')/(ext+'.xcresult'); result.parent.mkdir(exist_ok=True)
    command = ['xcodebuild','-destination','id='+device,'-parallel-testing-enabled','NO',
        'test-without-building','-xctestrun',str(runfile),'-test-iterations','2','-resultBundlePath',str(result)]
    def finished(line):
        try:
            container = Path(subprocess.check_output(['xcrun','simctl','get_app_container',device,'com.entrixy.fileprovidercontrol','data'],text=True,timeout=15).strip())
            for receipt in (container/'Library/Caches').glob('control-result-*.json'):
                if receipt.is_file() and receipt.stat().st_size < 4096:
                    value = json.loads(receipt.read_text())
                    if value.get('fixture') is True:
                        (Path('.local-checks/ci')/receipt.name).write_text(json.dumps(value,indent=2)+'\n')
        except (OSError,subprocess.SubprocessError,ValueError): pass
        if ' failed (' in line: retain_files_failure_diagnostics(device)
    try:
        run_xctest(command,timeout=900,report_path=Path('.local-checks/ci/control-progress.json'),on_case_finished=finished)
    finally:
        if (result/'Info.plist').exists():
            output = Path('.local-checks/ci/provider-control-attachments'); output.mkdir(exist_ok=True)
            subprocess.run(['xcrun','xcresulttool','export','attachments','--path',str(result),'--output-path',str(output)],
                           check=False,timeout=90)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['prepare','test'])
    parser.add_argument('--extension',choices=['txt','eib'],default='txt')
    parser.add_argument('--method',choices=['direct','atomic-folder'],default='direct')
    args = parser.parse_args()
    if args.action == 'prepare': prepare()
    else: test(args.extension,args.method)
