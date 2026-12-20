import SwiftUI
import OpenOrbitalCore

/// "Programs that receive the cap" on the General page (docs/DESIGN-motion-stream.md, ruling 5): the programs without a recipe
/// that the user let in, each with a button that takes it back. Not shown while there are none.
struct StreamProgramsSection: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        if !settings.streamApproved.isEmpty {
            Section {
                ForEach(settings.streamApproved) { program in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            // The name and the path are the file's: quoted, never the app's own words.
                            ReviewInk.file(.value(StreamApproval.name(ofPath: program.path))).lineLimit(1)
                            ReviewInk.file(.value(program.path)).font(.caption).lineLimit(1).truncationMode(.middle)
                            if let team = program.team {
                                Text(verbatim: tr("settings.general.stream.team", "Every version signed by developer team {team}", ["team": team]))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(verbatim: tr("settings.general.stream.since", "Allowed {date}", ["date": program.date.formatted(date: .abbreviated, time: .omitted)]))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        Spacer()
                        Button(tr("settings.general.stream.remove", "Remove")) { settings.withdrawStream(program) }.disabled(settings.isReadOnly)
                    }
                }
            } header: {
                Text(verbatim: tr("settings.general.stream.header", "Programs that receive the cap")).font(.headline).foregroundStyle(.primary)
            } footer: {
                FormNote(tr("settings.general.stream.note", "You allowed these programs to receive the cap's movement. A program you remove is disconnected, and asks again the next time."))
            }
        }
    }
}
