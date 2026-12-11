// V29 — Alleen in de iOS-simulator: daar wacht WebKit bij elke pagina eindeloos op Apple's Schermtijd-dienst
// (die in de simulator niet draait), waardoor ook Safari blijft laden. Op echte apparaten zit deze code er niet in.
#if targetEnvironment(simulator)
import Darwin
import ObjectiveC
import WebKit

enum SimulatorWorkaround {
    static let install: Void = {
        let name = NSSelectorFromString("_installScreenTimeWebpageControllerIfNeeded")
        guard let method = class_getInstanceMethod(WKWebView.self, name) else { return }
        let block: @convention(block) (AnyObject) -> Void = { _ in }
        method_setImplementation(method, imp_implementationWithBlock(block))
        // Tweede weg: bij het opruimen van websitegegevens vraagt WebKit Schermtijd om zijn geschiedenis (hangt ook).
        _ = dlopen("/System/Library/Frameworks/ScreenTime.framework/ScreenTime", RTLD_NOW)
        if let history = NSClassFromString("STWebHistory"),
           let initializer = class_getInstanceMethod(history, NSSelectorFromString("initWithBundleIdentifier:profileIdentifier:")) {
            let none: @convention(block) (AnyObject, AnyObject?, AnyObject?) -> AnyObject? = { _, _, _ in nil }
            method_setImplementation(initializer, imp_implementationWithBlock(none))
        }
    }()
}
#endif
