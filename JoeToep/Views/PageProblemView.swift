// V34.1 — uitleg in een tab zonder pagina, met één knop die het oplost (zie Models/PageProblem.swift).
import SwiftUI

struct PageProblemView: View {
    let problem: PageProblem
    let act: () -> Void
    @Environment(\.joeToepTheme) private var theme

    var body: some View {
        // Past het niet (liggend, grote tekst), dan kun je scrollen.
        ViewThatFits(in: .vertical) { content; ScrollView { content }.scrollIndicators(.never) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.background)
            .accessibilityElement(children: .contain).accessibilityIdentifier("page.problem")
    }
    private var content: some View {
        VStack(spacing: 0) {
            Image(systemName: problem.symbol).font(.system(size: 34, weight: .light)).foregroundStyle(theme.secondary)
                .frame(height: 44).padding(.bottom, 14).accessibilityHidden(true)
            Text(problem.title).font(.title3.weight(.semibold)).foregroundStyle(theme.foreground).accessibilityAddTraits(.isHeader)
            Text(problem.message).font(.callout).foregroundStyle(theme.secondary).padding(.top, 6)
            Text(problem.site).font(.footnote).foregroundStyle(theme.secondary.opacity(0.8)).lineLimit(1).truncationMode(.middle).padding(.top, 10)
            Button(action: act) {
                Text(problem.action).font(.callout.weight(.semibold)).padding(.horizontal, 22).frame(height: 44)
                    .background(Capsule().fill(theme.foreground.opacity(0.1))).contentShape(Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.95)).foregroundStyle(theme.foreground).padding(.top, 22)
            .accessibilityIdentifier("page.problem.action")
        }
        .multilineTextAlignment(.center).frame(maxWidth: 340).padding(28)
    }
}
