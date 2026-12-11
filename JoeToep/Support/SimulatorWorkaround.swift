// V29 — Alleen in de iOS-simulator: daar wacht WebKit bij elke pagina eindeloos op Apple's Schermtijd-dienst
// (die in de simulator niet draait), waardoor ook Safari blijft laden. Op echte apparaten zit deze code er niet in.
#if targetEnvironment(simulator)
import ObjectiveC
import WebKit

enum SimulatorWorkaround {
    static let install: Void = {
        let name = NSSelectorFromString("_installScreenTimeWebpageControllerIfNeeded")
        guard let method = class_getInstanceMethod(WKWebView.self, name) else { return }
        let block: @convention(block) (AnyObject) -> Void = { _ in }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }()
}
#endif
