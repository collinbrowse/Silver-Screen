//
//  AgeCheckPresenter.swift
//  SilverScreen
//
//  Connects `AgeCheck` to the system's Declared Age Range request, which SwiftUI
//  only offers through the environment of a view on screen.
//

import DeclaredAgeRange
import SwiftUI

/// Runs the age check from whichever screen is frontmost. Applied to the root and to the
/// onboarding cover, because a system sheet can't present from underneath a cover.
struct AgeCheckPresenter: ViewModifier {
    let ageCheck: AgeCheck
    /// False while something covers this view.
    let isFrontmost: Bool
    @Environment(\.requestAgeRange) private var requestAgeRange

    func body(content: Content) -> some View {
        content.task(id: isFrontmost) {
            guard isFrontmost else { return }
            let gates = AgeCheck.ageGates
            await ageCheck.run {
                switch try await requestAgeRange(ageGates: gates.0, gates.1, gates.2) {
                    case .sharing(let range):
                        .shared(lowerBound: range.lowerBound)
                    case .declinedSharing:
                        .declined
                        @unknown default:
                        .declined
                }
            }
        }
    }
}

/// Whether the system says this person must share an age range with the app. Apple keeps
/// the list of regions, so the app has none of its own.
enum AgeSignalRequirement {
    static func isRequired() async throws -> Bool {
        guard #available(iOS 26.4, *) else { return false }
        return try await AgeRangeService.shared.requiredRegulatoryFeatures.contains(.declaredAgeRangeRequired)
    }
}
