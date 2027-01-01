//
//  SettingsView.swift
//  SilverScreen
//
//  The Pro survey, feedback, support and privacy links, the anonymous-usage toggle, data credits with TMDB's logo, and the app version.
//  Opens as a sheet from Library.
//

import SwiftUI

/// What Settings needs from the composition root.
struct SettingsContext {
    let appInfo: AppInfo
    /// Hides the survey, feedback, and usage toggle for children under 13.
    let ageCheck: AgeCheck
    /// The "Share Anonymous Usage" toggle.
    let analyticsSharing: AnalyticsSharing
    let sendFeedback: @MainActor (FeedbackSubmission) -> Bool
    /// The Pro survey, shared with the Library card.
    let proSurvey: ProSurveyPrompt
    /// Settings → Import from Letterboxd.
    let letterboxdImporter: LetterboxdImporter
    /// Refreshes open library and diary screens after an import writes something.
    let didImport: @MainActor () -> Void
}

/// Pages inside the Settings sheet. Kept off `Route` so Settings never lands in tab restoration.
enum SettingsDestination: Hashable {
    case proSurvey
    case feedback
    case letterboxdImport
    case acknowledgements
}

struct SettingsView: View {
    let context: SettingsContext
    @Bindable private var analyticsSharing: AnalyticsSharing
    @Environment(\.dismiss) private var dismiss

    init(context: SettingsContext) {
        self.context = context
        self.analyticsSharing = context.analyticsSharing
    }

    var body: some View {
        NavigationStack {
            List {
                if context.proSurvey.isAvailable {
                    Section {
                        NavigationLink(value: SettingsDestination.proSurvey) {
                            LabeledContent {
                                if context.proSurvey.hasAnswered {
                                    Text("Answered")
                                }
                            } label: {
                                Label("Pro Is Coming Soon", systemImage: "sparkles")
                            }
                        }
                    } footer: {
                        Text("Pick the features you'd like to see in Silver Screen Pro.")
                    }
                }

                Section {
                    if !context.ageCheck.isRestricted {
                        NavigationLink(value: SettingsDestination.feedback) {
                            Label("Send Feedback", systemImage: "bubble.left.and.text.bubble.right")
                        }
                    }
                    Link(destination: AppLinks.support) {
                        Label("Help & Support", systemImage: "questionmark.circle")
                    }
                }

                Section("Your Data") {
                    NavigationLink(value: SettingsDestination.letterboxdImport) {
                        Label("Import from Letterboxd", systemImage: "square.and.arrow.down")
                    }
                }

                Section {
                    Link(destination: AppLinks.privacyPolicy) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                    if !context.ageCheck.isRestricted {
                        Toggle(isOn: $analyticsSharing.isEnabled) {
                            Label("Share Anonymous Usage", systemImage: "chart.bar")
                        }
                    }
                } header: {
                    Text("Privacy")
                } footer: {
                    if context.ageCheck.isRestricted {
                        Text("Your lists, ratings, and reviews stay on this device. Crash reports go to the developer without your name.")
                    } else {
                        Text("Your lists, ratings, and reviews stay on this device. Crash reports and feedback you send go to the developer without your name. Anonymous usage counts, such as \"a list was created,\" never include titles, ratings, or reviews.")
                    }
                }

                Section {
                    creditLink(String(localized: "Movies and TV"), source: "TMDB", url: AppLinks.tmdb)
                    creditLink(String(localized: "Streaming availability"), source: "JustWatch", url: AppLinks.justWatch)
                    creditLink(String(localized: "Awards"), source: "Wikidata", url: AppLinks.wikidata)
                    creditLink(String(localized: "Person pages"), source: "IMDb", url: AppLinks.imdb)
                } header: {
                    Text("Data Sources")
                } footer: {
                    VStack(alignment: .leading, spacing: DesignSpacing.sm) {
                        // Bitmaps sized for 12 pt, so the logo stays a fixed size. TMDB asks for it
                        // near the API notice and less prominent than our own branding.
                        Image("TMDBLogo")
                            .accessibilityLabel("The Movie Database (TMDB) logo")
                        Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                    }
                }

                Section {
                    NavigationLink("Acknowledgements", value: SettingsDestination.acknowledgements)
                } footer: {
                    Text("Silver Screen \(context.appInfo.versionLabel)")
                        .frame(maxWidth: .infinity)
                        .padding(.top, DesignSpacing.lg)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(for: SettingsDestination.self) { destination in
                switch destination {
                    case .proSurvey:
                        ProSurveyView(viewModel: context.proSurvey.makeViewModel(source: .settings))
                    case .feedback:
                        FeedbackView(viewModel: FeedbackViewModel(send: context.sendFeedback))
                    case .letterboxdImport:
                        LetterboxdImportView(
                            viewModel: LetterboxdImportViewModel(
                                importer: context.letterboxdImporter,
                                didImport: context.didImport
                            )
                        )
                    case .acknowledgements:
                        AcknowledgementsView()
                }
            }
        }
    }

    private func creditLink(_ title: String, source: String, url: URL) -> some View {
        Link(destination: url) {
            LabeledContent(title, value: source)
                .foregroundStyle(DesignTheme.textPrimary)
        }
        .accessibilityLabel("\(title) from \(source)")
        .accessibilityHint("Opens \(source) in your browser")
    }
}
