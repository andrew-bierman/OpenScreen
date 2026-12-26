import SwiftUI
import UIKit

struct TVApprovalPresenter: UIViewControllerRepresentable {
    let request: PendingApproval?
    let onAllow: (UUID) -> Void
    let onDecline: (UUID) -> Void

    func makeUIViewController(context: Context) -> HostController { HostController() }

    func updateUIViewController(_ controller: HostController, context: Context) {
        controller.update(request: request, onAllow: onAllow, onDecline: onDecline)
    }

    static func dismantleUIViewController(_ controller: HostController, coordinator: ()) {
        controller.stop()
    }

    @MainActor
    final class HostController: UIViewController {
        private var request: PendingApproval?
        private var onAllow: ((UUID) -> Void)?
        private var onDecline: ((UUID) -> Void)?
        private var alert: UIAlertController?
        private var presentedRequestID: UUID?
        private var transitioning = false
        private var stopped = false
        private var retry: Task<Void, Never>?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            reconcile()
        }

        func update(request: PendingApproval?, onAllow: @escaping (UUID) -> Void,
                    onDecline: @escaping (UUID) -> Void) {
            self.request = request
            self.onAllow = onAllow
            self.onDecline = onDecline
            reconcile()
        }

        func stop() {
            stopped = true
            retry?.cancel()
            request = nil
            onAllow = nil
            onDecline = nil
            alert?.dismiss(animated: false)
            alert = nil
            presentedRequestID = nil
        }

        private func reconcile() {
            guard !stopped, viewIfLoaded?.window != nil, !transitioning else { return }
            if let alert {
                guard presentedRequestID != request?.id else { return }
                dismiss(alert)
                return
            }
            guard let request else { return }
            // UIKit refuses a second presentation without calling its completion, so wait for the first to go.
            guard view.window?.rootViewController?.presentedViewController == nil else {
                retry?.cancel()
                retry = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    self?.reconcile()
                }
                return
            }
            let alert = UIAlertController(title: "Allow this phone?",
                message: "Allow \(request.name) to control playback on this TV? Only approve a request you just started.",
                preferredStyle: .alert)
            let decline = UIAlertAction(title: "Decline", style: .cancel) { [weak self] _ in
                self?.decide(requestID: request.id, allow: false)
            }
            let allow = UIAlertAction(title: "Allow", style: .default) { [weak self] _ in
                self?.decide(requestID: request.id, allow: true)
            }
            alert.addAction(decline)
            alert.addAction(allow)
            // SwiftUI's tvOS alert does not expose the preferred initial action.
            alert.preferredAction = decline
            self.alert = alert
            presentedRequestID = request.id
            transitioning = true
            present(alert, animated: true) { [weak self] in
                guard let self else { return }
                self.transitioning = false
                self.reconcile()
            }
        }

        private func decide(requestID: UUID, allow: Bool) {
            guard !stopped, request?.id == requestID, presentedRequestID == requestID else { return }
            request = nil
            if allow { onAllow?(requestID) } else { onDecline?(requestID) }
            reconcile()
        }

        private func dismiss(_ alert: UIAlertController) {
            transitioning = true
            let completed = { [weak self, weak alert] in
                guard let self, self.alert === alert else { return }
                self.alert = nil
                self.presentedRequestID = nil
                self.transitioning = false
                self.reconcile()
            }
            if alert.isBeingDismissed, let coordinator = alert.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in completed() }
            } else if alert.presentingViewController == nil {
                completed()
            } else {
                alert.dismiss(animated: true, completion: completed)
            }
        }
    }
}
