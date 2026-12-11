//
//  MacOfferCodeRedemptionPresenter.swift
//  StoreKitHelper
//
//  SwiftUI 的 offerCodeRedemption 在兑换页关闭时如果跟着刷新，macOS 会再登记一个 presenter。
// 之后每次点击都会弹出两个兑换框。这里按一次打开只调用一次系统 API。

#if os(macOS)
import AppKit
import StoreKit
import SwiftUI

@available(macOS 15.0, *)
struct MacOfferCodeRedemptionPresenter: NSViewRepresentable {
    var isPresented: Bool
    var onResult: (OfferCodeSheetResult) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.update(isPresented: isPresented, host: nsView, onResult: onResult)
    }

    @MainActor
    final class Coordinator {
        private var gate = OfferCodePresentationGate()
        private var onResult: ((OfferCodeSheetResult) -> Void)?
        private weak var host: NSView?
        private var retryScheduled = false
        private var retryCount = 0

        func update(
            isPresented: Bool,
            host: NSView,
            onResult: @escaping (OfferCodeSheetResult) -> Void
        ) {
            self.host = host
            self.onResult = onResult
            attempt(isPresented: isPresented)
        }

        private func attempt(isPresented: Bool) {
            let canPresent = resolveWindow(from: host) != nil
            guard gate.poll(isPresented: isPresented, canPresentNow: canPresent) else {
                if isPresented, canPresent == false, gate.isWaitingToPresent {
                    scheduleRetry()
                }
                return
            }
            retryCount = 0
            let host = host
            Task { @MainActor in
                let result: OfferCodeSheetResult
                if let host {
                    result = await presentSystemOfferCodeSheet(from: host)
                } else {
                    result = .failed(OfferCodePresentationError())
                }
                let callback = self.onResult
                callback?(result)
                self.gate.presentationDidFinish()
            }
        }

        private func scheduleRetry() {
            guard retryScheduled == false else { return }
            retryCount += 1
            if retryCount > 8 {
                gate.abandon()
                onResult?(.failed(OfferCodePresentationError()))
                return
            }
            retryScheduled = true
            Task { @MainActor in
                self.retryScheduled = false
                guard self.gate.isWaitingToPresent else { return }
                self.attempt(isPresented: true)
            }
        }
    }
}

private struct OfferCodePresentationError: Error {}

@available(macOS 15.0, *)
@MainActor
private func presentSystemOfferCodeSheet(from host: NSView) async -> OfferCodeSheetResult {
    guard let window = resolveWindow(from: host) else {
        return .failed(OfferCodePresentationError())
    }
    if #available(macOS 27.0, *) {
        do {
            let verification = try await AppStore.presentOfferCodeRedeemSheet(from: window, options: [])
            return .transaction(verification)
        } catch {
            return .failed(error)
        }
    } else {
        guard let controller = offerCodeViewController(for: host, window: window) else {
            return .failed(OfferCodePresentationError())
        }
        do {
            try await AppStore.presentOfferCodeRedeemSheet(from: controller)
            return .successWithoutTransaction
        } catch {
            return .failed(error)
        }
    }
}

@MainActor
private func resolveWindow(from host: NSView?) -> NSWindow? {
    host?.window ?? NSApp.keyWindow ?? NSApp.mainWindow
}

@MainActor
private func offerCodeViewController(for host: NSView, window: NSWindow) -> NSViewController? {
    if let controller = window.contentViewController {
        return controller
    }
    var responder: NSResponder? = host
    while let current = responder {
        if let controller = current as? NSViewController {
            return controller
        }
        responder = current.nextResponder
    }
    return nil
}
#endif
