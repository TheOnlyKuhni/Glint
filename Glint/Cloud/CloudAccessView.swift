import SwiftUI

/// "Who Can See…" for one upload, in its own small window (so it also works from the History overlay): anyone with
/// the link, only me, people with a password, or invited people (invite links that each work in one browser).
enum CloudAccessWindow {
    private static var windows: [String: NSWindow] = [:]

    static func show(uploadID: String, name: String) {
        if let window = windows[uploadID] {
            window.makeKeyAndOrderFront(nil)
            NSApp.bringToFront()
            return
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 440, height: 360), styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "Who Can See \(name)"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CloudAccessView(uploadID: uploadID) { window.close() })
        window.center()
        windows[uploadID] = window
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated {
                windows[uploadID] = nil
                CloudShare.shared.accessChanged()
            }
        }
        NSApp.bringToFront()
        window.makeKeyAndOrderFront(nil)
    }
}

private struct CloudAccessView: View {
    let uploadID: String
    let close: () -> Void

    @State private var access: GlintCloud.Access?
    @State private var choice: CloudVisibility = .everyone
    @State private var password = ""
    @State private var problem: String?
    @State private var saving = false
    @State private var inviteLabel = ""
    @State private var newInvite: URL?
    @State private var copied = false

    private var changed: Bool {
        guard let access else { return false }
        return choice != access.visibility || (choice == .password && !password.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if access == nil, problem == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Picker("Who can see it", selection: $choice) {
                    ForEach(CloudVisibility.allCases) { option in
                        Label(option.title, systemImage: option.symbol).tag(option)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                Text(explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                if choice == .password {
                    SecureField(access?.hasPassword == true ? "New password (leave empty to keep it)" : "Password (at least 4 characters)",
                                text: $password)
                        .textFieldStyle(.roundedBorder)
                }
                if choice == .invite, access?.visibility == .invite { invites }
                if choice == .invite, access?.visibility != .invite {
                    Text("Save, then make an invite link for each person.").font(.callout)
                }
                if let problem { Text(problem).foregroundStyle(.red).font(.callout).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Done", action: close).keyboardShortcut(changed ? .cancelAction : .defaultAction)
                if changed {
                    Button(saving ? "Saving…" : "Save") { Task { await save() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(saving || (choice == .password && access?.hasPassword != true && password.count < 4))
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .frame(minHeight: 340)
        .task { await load() }
    }

    private var explanation: String {
        switch choice {
        case .everyone: "Anyone who has the link can see it. Link previews in chats show it too."
        case .onlyMe: "Only you: on your Macs with Glint and in your library's browsers. Others see \"This file is private\"."
        case .password: "Others type the password once, then their browser remembers it for 30 days. A new password signs them out."
        case .invite: "Each invite link works in the first browser that opens it. Revoke one to take that person's access away."
        }
    }

    @ViewBuilder private var invites: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(access?.invites ?? []) { invite in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(invite.label.isEmpty ? "Invite" : invite.label)
                        Group {
                            if let claimedAt = invite.claimedAt {
                                Text("Opened \(claimedAt.formatted(date: .abbreviated, time: .shortened)) in \(invite.claimedBy ?? "a browser")")
                            } else {
                                Text("Not opened yet")
                            }
                        }
                        .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Revoke", role: .destructive) { Task { await revoke(invite) } }
                }
            }
            HStack {
                TextField("Who is it for? (optional)", text: $inviteLabel).textFieldStyle(.roundedBorder)
                Button("New Invite Link") { Task { await invite() } }
            }
            if let newInvite {
                HStack {
                    Text(newInvite.absoluteString).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Text(copied ? "Copied" : "").font(.callout).foregroundStyle(.secondary)
                }
                Text("Send this link to one person. Glint can't show it again.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    private func load() async {
        do {
            let loaded = try await GlintCloud.access(uploadID: uploadID)
            access = loaded
            choice = loaded.visibility
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            access = try await GlintCloud.setAccess(uploadID: uploadID, visibility: choice, password: choice == .password ? password : nil)
            password = ""
            problem = nil
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }

    /// Makes an invite link and copies it.
    private func invite() async {
        do {
            let url = try await GlintCloud.createInvite(uploadID: uploadID, label: inviteLabel.trimmingCharacters(in: .whitespaces))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
            newInvite = url
            copied = true
            inviteLabel = ""
            access = try await GlintCloud.access(uploadID: uploadID)
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }

    private func revoke(_ invite: GlintCloud.Invite) async {
        do {
            try await GlintCloud.revokeInvite(uploadID: uploadID, inviteID: invite.id)
            access = try await GlintCloud.access(uploadID: uploadID)
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }
}
