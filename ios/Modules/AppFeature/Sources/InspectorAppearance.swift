import os
import SwiftUI
import UIKit

/// iPadOS 27: the split view behind a tab's `.inspector` never tells the controller of its content
/// column that it appeared — UIKit then takes the tab's navigation stack for off screen, and
/// UISearchController refuses a tap into its field (the search tab after the clear button, Saved's
/// search always; `_searchBarShouldFinalizeBecomingFirstResponder` wants an appeared controller).
/// This probe (iPadOS 27, wide windows) sits in the stack's content as a child controller. UIKit tells
/// a child that it appeared only once its parents have: a second and a half in a window and still not
/// told (iPadOS 26 tells it late after a tab switch, iPadOS 27 never), the probe forwards the missing
/// appearance from the split view down, with the container API meant for that.
struct InspectorAppearanceProbe: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ controller: Probe, context: Context) {}

    final class Probe: UIViewController {
        private static let log = Logger(subsystem: "info.meridi.app", category: "inspector")
        private var hasAppeared = false
        private var pending: Task<Void, Never>?

        override func loadView() {
            let view = WindowView()
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            view.onWindow = { [weak self] inWindow in self?.windowChanged(inWindow) }
            self.view = view
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            hasAppeared = true
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            hasAppeared = false
        }

        private func windowChanged(_ inWindow: Bool) {
            pending?.cancel()
            guard inWindow else { return }
            pending = Task { [weak self] in
                // iPadOS 26 sends a late one (up to a second after a tab switch): wait past it
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled, let self, !self.hasAppeared, self.view.window != nil else { return }
                self.forwardAppearance()
            }
        }

        /// The ancestor that is a split view's column gets the `viewWillAppear` / `viewDidAppear` its
        /// split view never sent; UIKit passes them on down to this probe.
        private func forwardAppearance() {
            var column: UIViewController = self
            while let parent = column.parent {
                if parent is UISplitViewController {
                    column.beginAppearanceTransition(true, animated: false)
                    column.endAppearanceTransition()
                    Self.log.notice("forwarded the appearance its split view never sent to \(String(describing: type(of: column)), privacy: .public)")
                    return
                }
                column = parent
            }
        }
    }

    private final class WindowView: UIView {
        var onWindow: ((Bool) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindow?(window != nil)
        }
    }
}
