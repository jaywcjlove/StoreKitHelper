//
//  MacOfferCodeRedemptionPresenter.swift
//  StoreKitHelper
//
// 付费墙在 macOS 上通常是 SwiftUI sheet。把系统兑换页挂到这个窗口、或挂到已经有 sheet 的父窗口上，
// 关几次兑换页之后，AppKit 会把付费墙拆成一个不受绑定控制的独立窗口，SwiftUI 再弹出第二个付费墙。
// 兑换页改挂在单独的临时窗口上，付费墙的窗口始终不传给 StoreKit。

#if os(macOS)
import AppKit
import StoreKit

@MainActor
final class MacOfferCodeRedemptionSession {
    private var gate = OfferCodePresentationGate()
    private var task: Task<Void, Never>?

    func present(onResult: @escaping (OfferCodeSheetResult) -> Void) {
        guard gate.poll(isPresented: true, canPresentNow: true) else { return }
        task = Task { @MainActor in
            let result = await presentOfferCodeOnPrivateWindow()
            onResult(result)
            self.gate.presentationDidFinish()
            self.task = nil
        }
    }

    /// 绑定已经回到未展示。下一次打开才能再弹。
    func noteDismissed() {
        _ = gate.poll(isPresented: false, canPresentNow: true)
    }

    private func presentOfferCodeOnPrivateWindow() async -> OfferCodeSheetResult {
        guard #available(macOS 15.0, *) else {
            return .failed(OfferCodePresentationError())
        }
        let anchor = NSApp.keyWindow ?? NSApp.mainWindow
        let host = OfferCodePrivateSheetWindow(anchoredTo: anchor)
        defer { host.close() }
        if #available(macOS 27.0, *) {
            do {
                let verification = try await AppStore.presentOfferCodeRedeemSheet(from: host.window, options: [])
                return .transaction(verification)
            } catch {
                return .failed(error)
            }
        } else {
            do {
                try await AppStore.presentOfferCodeRedeemSheet(from: host.controller)
                return .successWithoutTransaction
            } catch {
                return .failed(error)
            }
        }
    }
}

@MainActor
private final class OfferCodePrivateSheetWindow {
    let window: NSWindow
    let controller: NSViewController

    init(anchoredTo anchor: NSWindow?) {
        let frame = anchor?.frame ?? NSRect(x: 0, y: 0, width: 420, height: 280)
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.title = ""
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.level = .modalPanel
        panel.isReleasedWhenClosed = false
        let content = NSView(frame: panel.contentLayoutRect)
        let controller = NSViewController()
        controller.view = content
        panel.contentViewController = controller
        if anchor == nil {
            panel.center()
        }
        panel.orderFrontRegardless()
        self.window = panel
        self.controller = controller
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }
}

private struct OfferCodePresentationError: Error {}
#endif
