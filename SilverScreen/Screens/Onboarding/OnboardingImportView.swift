//
//  OnboardingImportView.swift
//  SilverScreen
//
//  The Settings import screen inside onboarding: Back returns to Welcome, and
//  Continue appears once the import is done and finishes onboarding.
//

import SwiftUI

struct OnboardingImportView: View {
    let viewModel: LetterboxdImportViewModel
    let canGoBack: Bool
    let isFinished: Bool
    let onBack: () -> Void
    let onContinue: () -> Void

    var body: some View {
        NavigationStack {
            LetterboxdImportView(viewModel: viewModel)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: onBack) {
                            Image(systemName: "chevron.backward")
                        }
                        .accessibilityLabel("Back")
                        .disabled(!canGoBack)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if isFinished {
                        OnboardingBottomBar(title: "Continue", action: onContinue)
                    }
                }
        }
    }
}
