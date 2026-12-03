import SwiftUI

struct ListenTogetherView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var party: ListenTogetherClient
    @EnvironmentObject private var repo: YtMusicRepository

    @State private var joinCode = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let code = party.partyCode {
                        VStack(spacing: 12) {
                            Text("Party Code: \(code)")
                                .font(.title2.bold().monospaced())
                            QRCodeView(text: JamInvite.url(code: code))
                                .frame(width: 190, height: 190)
                            Text("Status: \(party.connectionState.rawValue) · RTT \(party.roundTripMs) ms")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(BitChordColors.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                        VStack(alignment: .leading, spacing: 10) {
                            Text("Members (\(party.members.count))")
                                .font(.headline)
                            ForEach(party.members) { m in
                                HStack {
                                    Text(m.displayName)
                                    Spacer()
                                    if m.isHost {
                                        Text("Host").font(.caption).foregroundStyle(BitChordColors.accent)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        .padding()
                        .background(BitChordColors.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                        Button("Leave Party", role: .destructive) {
                            party.leaveParty()
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        VStack(spacing: 16) {
                            Button {
                                Task { await party.createParty(displayName: repo.account?.name ?? "iOS Listener") }
                            } label: {
                                Text("Start a Jam")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.borderedProminent)

                            HStack {
                                TextField("6-character code or invite URL", text: $joinCode)
                                    .textFieldStyle(.roundedBorder)
                                    .textInputAutocapitalization(.characters)
                                Button("Join") {
                                    Task { await party.joinParty(code: joinCode, displayName: repo.account?.name ?? "iOS Listener") }
                                }
                                .buttonStyle(.bordered)
                                .disabled(joinCode.trimmingCharacters(in: .whitespaces).isEmpty)
                            }

                            if let err = party.errorMessage {
                                Text(err).font(.caption).foregroundStyle(.red)
                            }
                        }
                        .padding()
                    }
                }
                .padding()
            }
            .navigationTitle("Listen Together")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
