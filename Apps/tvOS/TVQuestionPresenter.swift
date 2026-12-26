import SwiftUI
import UIKit

/// A question on the TV that starts on its safe answer.
struct TVQuestion: Identifiable {
    struct Answer {
        let title: String
        var isDestructive = false
        let action: () -> Void
    }

    let id: UUID
    let title: String
    let message: String
    let safe: Answer
    let other: Answer
}

/// Shows one question at a time and moves to the next when it is answered.
struct TVQuestionPresenter: UIViewControllerRepresentable {
    let question: TVQuestion?

    func makeUIViewController(context: Context) -> HostController { HostController() }

    func updateUIViewController(_ controller: HostController, context: Context) {
        controller.update(question)
    }

    static func dismantleUIViewController(_ controller: HostController, coordinator: ()) {
        controller.stop()
    }

    @MainActor
    final class HostController: UIViewController {
        private var question: TVQuestion?
        private var alert: UIAlertController?
        private var presentedID: UUID?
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

        func update(_ question: TVQuestion?) {
            self.question = question
            reconcile()
        }

        func stop() {
            stopped = true
            retry?.cancel()
            question = nil
            alert?.dismiss(animated: false)
            alert = nil
            presentedID = nil
        }

        private func reconcile() {
            guard !stopped, viewIfLoaded?.window != nil, !transitioning else { return }
            if let alert {
                guard presentedID != question?.id else { return }
                dismiss(alert)
                return
            }
            guard let question else { return }
            // UIKit refuses a second presentation without calling its completion, so wait for a closing menu to go.
            guard view.window?.rootViewController?.presentedViewController == nil else {
                retry?.cancel()
                retry = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    self?.reconcile()
                }
                return
            }
            let alert = UIAlertController(title: question.title, message: question.message, preferredStyle: .alert)
            let safe = UIAlertAction(title: question.safe.title, style: .cancel) { [weak self] _ in
                self?.answer(question.id, with: question.safe)
            }
            alert.addAction(safe)
            alert.addAction(UIAlertAction(title: question.other.title, style: question.other.isDestructive ? .destructive : .default) { [weak self] _ in
                self?.answer(question.id, with: question.other)
            })
            // SwiftUI's tvOS alert does not expose the preferred initial action.
            alert.preferredAction = safe
            self.alert = alert
            presentedID = question.id
            transitioning = true
            present(alert, animated: true) { [weak self] in
                guard let self else { return }
                self.transitioning = false
                self.reconcile()
            }
        }

        private func answer(_ id: UUID, with answer: TVQuestion.Answer) {
            guard !stopped, question?.id == id, presentedID == id else { return }
            question = nil
            answer.action()
            reconcile()
        }

        private func dismiss(_ alert: UIAlertController) {
            transitioning = true
            let completed = { [weak self, weak alert] in
                guard let self, self.alert === alert else { return }
                self.alert = nil
                self.presentedID = nil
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
