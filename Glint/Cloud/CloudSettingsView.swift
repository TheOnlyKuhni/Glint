import SwiftUI

/// Settings › Cloud: what Glint Cloud is, this Mac's storage, asking for more of it, and deleting every upload.
struct CloudSettingsView: View {
    @State private var usage: GlintCloud.Usage?
    @State private var loadError: String?
    @State private var loading = false
    @State private var confirmingDelete = false
    @State private var deleting = false
    @State private var requestingSpace = false

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("Glint Cloud").font(.system(size: 13, weight: .semibold))
                        BetaBadge()
                    }
                    Text("Upload a capture and get a link you can paste anywhere. Use the link button on a Quick Access card or \"Upload to Glint Cloud\" in Capture History.")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }

            Section("Storage") {
                storage
                if let usage {
                    LabeledContent("Uploads are kept for", value: usage.keepDays == 1 ? "1 day" : "\(usage.keepDays) days")
                    LabeledContent("Largest upload", value: usage.uploads == 0 ? "None" : GlintCloud.bytes(usage.largestUpload))
                    LabeledContent("File size limit", value: GlintCloud.bytes(usage.maxFileSize))
                    LabeledContent {
                        Button("Request More Space…") { requestingSpace = true }
                            .disabled(Self.askedRecently(usage))
                    } label: {
                        Text("Need more space?")
                        if let asked = usage.spaceRequestedAt, Self.askedRecently(usage) {
                            Text("You asked \(asked.formatted(.relative(presentation: .named))). Your limit goes up here once it's granted.")
                        } else {
                            Text("Ask for a bigger limit for this Mac.")
                        }
                    }
                }
            }

            Section {
                LabeledContent {
                    Button("Delete All Uploads…", role: .destructive) { confirmingDelete = true }
                        .disabled(deleting || (usage?.uploads ?? 0) == 0)
                } label: {
                    Text("Delete all uploads")
                    Text("Every link you shared stops working. Your captures stay on this Mac.")
                }
                if let terms = GlintCloud.serverURL?.appending(path: "terms") {
                    LabeledContent("Terms of the beta") { Link("Open", destination: terms) }
                }
            }
        }
        .formStyle(.grouped)
        .task { await refresh() }
        .sheet(isPresented: $requestingSpace) {
            RequestSpaceSheet { Task { await refresh() } }
        }
        .alert("Delete all uploads?", isPresented: $confirmingDelete) {
            Button("Delete All", role: .destructive) { Task { await deleteAll() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All \(usage?.uploads ?? 0) links stop working for everyone who has them. This can't be undone.")
        }
    }

    @ViewBuilder private var storage: some View {
        if let usage {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(min(usage.used, usage.quota)), total: Double(max(usage.quota, 1)))
                    .tint(usage.used >= usage.quota ? .red : .accentColor)
                HStack {
                    Text("\(GlintCloud.bytes(usage.used)) of \(GlintCloud.bytes(usage.quota)) used")
                    Spacer()
                    Text(usage.uploads == 1 ? "1 upload" : "\(usage.uploads) uploads").foregroundStyle(.secondary)
                }
                if usage.used >= usage.quota {
                    Text("Storage is full. Delete uploads or wait until older ones expire.").font(.callout).foregroundStyle(.red)
                }
            }
            .padding(.vertical, 2)
        } else if let loadError {
            HStack {
                Text(loadError).foregroundStyle(.secondary)
                Spacer()
                Button("Try Again") { Task { await refresh() } }
            }
        } else if loading {
            ProgressView().controlSize(.small)
        } else {
            Text("Nothing uploaded yet. During the beta, storage per Mac is limited and uploads are deleted after 30 days.")
                .foregroundStyle(.secondary)
        }
    }

    /// One request a day (the service refuses more).
    private static func askedRecently(_ usage: GlintCloud.Usage) -> Bool {
        usage.spaceRequestedAt.map { Date().timeIntervalSince($0) < 86_400 } ?? false
    }

    private func refresh() async {
        guard GlintCloud.isAvailable else { return }
        loading = true
        defer { loading = false }
        do {
            usage = try await GlintCloud.usage()
            loadError = nil
        } catch {
            loadError = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }

    private func deleteAll() async {
        deleting = true
        defer { deleting = false }
        do {
            try await CloudShare.shared.deleteAll()
        } catch {
            loadError = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
        await refresh()
    }
}

/// "Request More Space": an optional note, then the request goes to the Glint Cloud owner.
private struct RequestSpaceSheet: View {
    let onSent: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Request More Space").font(.headline)
            Text("Tell us what you use Glint Cloud for, if you like. Requests are read by a person; if yours is granted, the bigger limit shows in Settings › Cloud.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("What do you share with Glint Cloud? (optional)", text: $message, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.roundedBorder)
            if let error {
                Text(error).foregroundStyle(.red).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(sending ? "Sending…" : "Send Request") { Task { await send() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(sending)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func send() async {
        sending = true
        defer { sending = false }
        do {
            try await GlintCloud.requestSpace(message: message.trimmingCharacters(in: .whitespacesAndNewlines))
            onSent()
            dismiss()
        } catch {
            self.error = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud. Please try again."
        }
    }
}

/// The small "Beta" capsule next to Glint Cloud's name.
struct BetaBadge: View {
    var body: some View {
        Text("BETA")
            .font(.system(size: 9, weight: .bold))
            .tracking(0.4)
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(height: 15)
            .background(Capsule().fill(Color(hex: 0x3A8FE3)))
    }
}
