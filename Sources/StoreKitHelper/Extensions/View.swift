//
//  View.swift
//  StoreKitHelper
//
//  Created by wong on 12/29/25.
//


import SwiftUI
import StoreKit

internal extension View {
//    @ViewBuilder func glassEffectButton() -> some View {
//        if #available(macOS 26.0, iOS 26, *) {
//            self.buttonStyle(.plain)
//                .padding(.vertical, 5)
//                .glassEffect(.regular.interactive(), in: .capsule)
//        } else {
//            self
//        }
//    }
    @ViewBuilder func glassEffectButton(in shape: some Shape = .capsule, color: Color? = nil) -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            self.padding(.horizontal, 10)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .glassEffect(color != nil ? .regular.tint(color): .regular, in: shape)
        } else {
            self.tint(color)
        }
    }
    @ViewBuilder func glassButtonStyle() -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            self.buttonStyle(.plain)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder func storeKitHelperOfferCodeRedemption(store: StoreContext) -> some View {
        modifier(StoreKitHelperOfferCodeRedemptionModifier(store: store))
    }
}

/// 兑换页还盖在上面时不关付费弹窗，避免它在系统兑换页底下被收起。
/// 兑换页开始关闭时，待入账商品会同步写入已购买，并立刻、无动画地调用 `popupDismissHandle`。
/// 用户直接关掉兑换页时不显示加载。交易还没到时，只在兑换按钮上保持加载。
func shouldDismissPaywallAfterOfferCodeRedemption(
    isAwaitingUnlock: Bool,
    isRedemptionSheetPresented: Bool,
    productIDsBeforeRedemption: Set<String>,
    purchasedProductIDs: Set<String>
) -> Bool {
    guard isAwaitingUnlock, isRedemptionSheetPresented == false else {
        return false
    }
    return purchasedProductIDs.subtracting(productIDsBeforeRedemption).isEmpty == false
}

private struct StoreKitHelperOfferCodeRedemptionModifier: ViewModifier {
    @Environment(\.popupDismissHandle) private var popupDismissHandle
    @ObservedObject var store: StoreContext
    @State private var productIDsBeforeRedemption: Set<String> = []
    @State private var awaitingOfferCodeUnlock = false
    #if os(macOS)
    @State private var macOfferCodeSession = MacOfferCodeRedemptionSession()
    #endif

    func body(content: Content) -> some View {
        offerCodeChrome(content)
    }

    @ViewBuilder
    private func offerCodeChrome(_ content: Content) -> some View {
        #if os(macOS)
        if #available(macOS 15.0, *) {
            observedChrome(content)
        } else {
            content
        }
        #elseif os(iOS) || os(visionOS)
        observedChrome(content)
            .background {
                OfferCodeRedemptionAnchor(
                    isPresented: store.isShowingOfferCodeRedemption,
                    onPresentedChange: handleOfferCodeBindingChange,
                    onModernResult: handleModernOfferCodeResult,
                    onLegacyResult: { result in
                        Task { await handleLegacyOfferCodeResult(result) }
                    }
                )
                .equatable()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        #else
        content
        #endif
    }

    private func observedChrome(_ content: Content) -> some View {
        content
            .onChange(of: store.isShowingOfferCodeRedemption) { _, isPresented in
                handleOfferCodePresentationChange(isPresented)
            }
            .onChange(of: store.purchasedProductIDs) { _, _ in
                dismissPaywallIfOfferCodeUnlocked()
            }
    }

    /// macOS 每次打开只调用一次系统兑换。关闭之后先回到未展示，下一次点击才会再弹。
    private func handleMacOfferCodeResult(_ result: OfferCodeSheetResult) {
        switch store.resolveOfferCodeSheet(result) {
        case .unlock:
            finishUnlockedOfferCodeSheet()
        case .resolve:
            break
        case .idle:
            awaitingOfferCodeUnlock = false
        }
    }

    /// SwiftUI 兑换页把绑定设回 `false`。这里还不开始加载，除非成功已经记下、商品仍未入账。
    private func handleOfferCodeBindingChange(_ isPresented: Bool) {
        guard isPresented == false else { return }
        switch store.noteOfferCodeSheetDismissed(endImmediatelyIfIdle: false) {
        case .unlock:
            finishUnlockedOfferCodeSheet()
        case .resolve, .idle:
            break
        }
    }

    private func handleModernOfferCodeResult(
        _ result: Result<VerificationResult<StoreKit.Transaction>, Error>
    ) {
        switch result {
        case .failure(let error):
            _ = store.failOfferCodeSheet(error)
            awaitingOfferCodeUnlock = false
        case .success(let verification):
            rememberOfferCodeSnapshotIfNeeded()
            store.noteOfferCodeRedemptionSucceeded()
            switch store.acceptOfferCodeRedemption(verification) {
            case .dismissNow:
                finishUnlockedOfferCodeSheet()
            case .waitingForSheet:
                break
            case .rejected:
                guard store.isShowingOfferCodeRedemption == false else { return }
                awaitingOfferCodeUnlock = false
                store.endOfferCodeRedemption()
            }
        }
    }

    private func handleLegacyOfferCodeResult(_ result: Result<Void, Error>) async {
        if case .failure(let error) = result {
            _ = store.failOfferCodeSheet(error)
            awaitingOfferCodeUnlock = false
            return
        }
        rememberOfferCodeSnapshotIfNeeded()
        store.noteOfferCodeRedemptionSucceeded()
        await store.handleOfferCodeRedemption(result)
        if store.isShowingOfferCodeRedemption == false,
           dismissPaywallIfOfferCodeUnlocked() == false,
           store.isResolvingOfferCodeRedemption == false {
            store.endOfferCodeRedemption()
        }
    }

    private func handleOfferCodePresentationChange(_ isPresented: Bool) {
        if isPresented {
            productIDsBeforeRedemption = store.purchasedProductIDs
            awaitingOfferCodeUnlock = true
            #if os(macOS)
            if #available(macOS 15.0, *) {
                macOfferCodeSession.present(onResult: handleMacOfferCodeResult)
            }
            #endif
            return
        }
        #if os(macOS)
        if #available(macOS 15.0, *) {
            macOfferCodeSession.noteDismissed()
        }
        #endif
        dismissPaywallIfOfferCodeUnlocked()
    }

    private func rememberOfferCodeSnapshotIfNeeded() {
        guard awaitingOfferCodeUnlock == false else { return }
        productIDsBeforeRedemption = store.purchasedProductIDs
        awaitingOfferCodeUnlock = true
    }

    private func finishUnlockedOfferCodeSheet() {
        if dismissPaywallIfOfferCodeUnlocked() == false {
            store.endOfferCodeRedemption()
        }
    }

    @discardableResult
    private func dismissPaywallIfOfferCodeUnlocked() -> Bool {
        guard shouldDismissPaywallAfterOfferCodeRedemption(
            isAwaitingUnlock: awaitingOfferCodeUnlock,
            isRedemptionSheetPresented: store.isShowingOfferCodeRedemption,
            productIDsBeforeRedemption: productIDsBeforeRedemption,
            purchasedProductIDs: store.purchasedProductIDs
        ) else {
            return false
        }
        awaitingOfferCodeUnlock = false
        store.endOfferCodeRedemption()
        let dismiss = popupDismissHandle
        var transaction = SwiftUI.Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            dismiss?()
        }
        return true
    }
}

#if os(iOS) || os(visionOS)
/// 系统兑换修饰符不跟着付费墙的其它状态刷新。
/// 关闭时如果重建这个修饰符，下一次打开会叠出一个额外的兑换页。
private struct OfferCodeRedemptionAnchor: View, @MainActor Equatable {
    let isPresented: Bool
    let onPresentedChange: (Bool) -> Void
    let onModernResult: (Result<VerificationResult<StoreKit.Transaction>, Error>) -> Void
    let onLegacyResult: (Result<Void, Error>) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isPresented == rhs.isPresented
    }

    var body: some View {
        if #available(iOS 27.0, visionOS 27.0, *) {
            Color.clear
                .offerCodeRedemption(options: [], isPresented: presentation) { result in
                    onModernResult(result)
                }
        } else if #available(iOS 16.0, visionOS 1.0, *) {
            Color.clear
                .offerCodeRedemption(isPresented: presentation) { result in
                    onLegacyResult(result)
                }
        } else {
            Color.clear
        }
    }

    private var presentation: Binding<Bool> {
        Binding(
            get: { isPresented },
            set: { onPresentedChange($0) }
        )
    }
}
#endif
