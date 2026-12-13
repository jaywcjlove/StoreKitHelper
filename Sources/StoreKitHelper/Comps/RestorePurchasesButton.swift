//
//  RestorePurchasesButton.swift
//  StoreKitHelper
//
//  Created by wong on 12/29/25.
//


import SwiftUI

// MARK: 恢复购买
/// 恢复购买
struct RestorePurchasesButton: View {
    @Environment(\.locale) var locale
    @Environment(\.popupDismissHandle) private var popupDismissHandle
    @EnvironmentObject var store: StoreContext
    @Binding var restoringPurchase: Bool
    var body: some View {
        let noPurchaseTitle = StoreKitHelperL18n.localized(key: "no_purchase_available", locale: locale)
        Button(action: {
            Task {
                restoringPurchase = true
                await store.restorePurchases()
                restoringPurchase = false
                if store.purchasedProductIDs.count > 0 {
                    popupDismissHandle?()
                } else if let error = store.storeError {
                    guard error != .userCancelled else { return }
                    NotifyAlert.alert(title: error.description(locale: locale), message: "", locale: locale)
                } else {
                    NotifyAlert.alert(title: noPurchaseTitle, message: "", locale: locale)
                }
            }
        }, label: {
            HStack(spacing: 1) {
                if restoringPurchase {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
#if os(macOS)
                        .font(.system(size: 12))
#endif
                }
                Text("restore_purchases", bundle: .module)
            }
        })
        #if os(macOS)
        .buttonStyle(.link)
        #endif
        .disabled(restoringPurchase)
        .environment(\.locale, locale)
    }
}
