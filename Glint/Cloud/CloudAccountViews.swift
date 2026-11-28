import CoreImage.CIFilterBuiltins
import SwiftUI

/// Settings › Cloud › Devices and Account: the devices that see this library (add one with a QR code, remove one), the
/// web library, the recovery key and joining another account. There are no passwords: a Mac is the account, and
/// devices join it with one-time codes.
struct CloudAccountSections: View {
    let account: GlintCloud.Account?
    let onChange: () -> Void

    @State private var showingAddDevice = false
    @State private var showingRecoveryKey = false
    @State private var showingJoin = false
    @State private var pendingRemoval: GlintCloud.Device?
    @State private var problem: String?
    @State private var openingLibrary = false

    var body: some View {
        Section("Devices") {
            if let account {
                ForEach(account.devices) { device in
                    DeviceRow(device: device) { pendingRemoval = device }
                }
            }
            LabeledContent {
                HStack {
                    Button("Open Library") { Task { await openLibrary() } }.disabled(openingLibrary)
                    Button("Add a Device…") { showingAddDevice = true }
                }
            } label: {
                Text("Your library on other devices")
                Text("See and share your uploads on your phone or another computer. Each device is added with a one-time code.")
            }
            if let problem {
                Text(problem).foregroundStyle(.red).font(.callout)
            }
        }

        Section("Account") {
            LabeledContent {
                Button(account?.recoveryKeyCreatedAt == nil ? "Create Recovery Key…" : "Create New Key…") { showingRecoveryKey = true }
            } label: {
                Text("Recovery key")
                if let created = account?.recoveryKeyCreatedAt {
                    Text("Created \(created.formatted(date: .abbreviated, time: .omitted)). It gets your library back if you lose every device.")
                } else {
                    Text("Gets your library back if you lose every device. Glint shows it once: keep it somewhere safe.")
                }
            }
            if let account, account.passkeys > 0 {
                LabeledContent("Passkeys", value: account.passkeys == 1 ? "1 (manage in the library)" : "\(account.passkeys) (manage in the library)")
            }
            LabeledContent {
                Button("Use Another Account…") { showingJoin = true }
            } label: {
                Text("Use another account")
                Text("Join the library of another Mac with a code from it, or with a recovery key.")
            }
        }
        .sheet(isPresented: $showingAddDevice, onDismiss: onChange) { AddDeviceSheet() }
        .sheet(isPresented: $showingRecoveryKey, onDismiss: onChange) { RecoveryKeySheet(replacing: account?.recoveryKeyCreatedAt != nil) }
        .sheet(isPresented: $showingJoin, onDismiss: onChange) { JoinAccountSheet() }
        .alert("Remove this device?", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
               presenting: pendingRemoval) { device in
            Button("Remove", role: .destructive) { Task { await remove(device) } }
            Button("Cancel", role: .cancel) {}
        } message: { device in
            Text("\(device.name) is signed out of your Glint Cloud library. You can add it again with a new code.")
        }
    }

    /// The web library in the default browser, signed in with a fresh one-time code.
    private func openLibrary() async {
        openingLibrary = true
        defer { openingLibrary = false }
        do {
            NSWorkspace.shared.open(try await GlintCloud.createPairing().url)
            problem = nil
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }

    private func remove(_ device: GlintCloud.Device) async {
        do {
            try await GlintCloud.removeDevice(id: device.id)
            problem = nil
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
        onChange()
    }
}

private struct DeviceRow: View {
    let device: GlintCloud.Device
    let onRemove: () -> Void

    private var symbol: String {
        if device.isMac { return "laptopcomputer" }
        if device.name.hasPrefix("iPhone") || device.name.hasPrefix("Android") { return "iphone" }
        if device.name.hasPrefix("iPad") { return "ipad" }
        return "globe"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.name)
                    if device.current { BetaBadgeLike(text: "THIS MAC") }
                }
                HStack(spacing: 0) {
                    Text(device.isMac ? "Glint · last seen " : "Browser · last seen ")
                    Text(device.lastSeen, format: .relative(presentation: .named))
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if !device.current {
                Button("Remove", role: .destructive, action: onRemove)
            }
        }
    }
}

/// A small capsule label like the Beta badge, in gray.
private struct BetaBadgeLike: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .tracking(0.4)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .frame(height: 15)
            .background(Capsule().fill(Color.primary.opacity(0.1)))
    }
}

/// "Add a Device": a QR code for phones (the camera opens the library, signed in) and the code for another Mac.
/// It notices the new device and says so.
private struct AddDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// The account's devices when the code was made: one that isn't among them is the new one.
    @State private var known: Set<String>?
    @State private var pairing: GlintCloud.Pairing?
    @State private var problem: String?
    @State private var added: String?

    var body: some View {
        VStack(spacing: 14) {
            Text("Add a Device").font(.headline)
            if let added {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
                Text("\(added) was added.").font(.body)
                Text("It shows your library now. You can remove it in Settings › Cloud any time.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else if let pairing {
                Text("On your phone, point the camera at the code. On another Mac, open Glint › Settings › Cloud › Use Another Account and enter the code below.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if let image = Self.qrImage(pairing.url.absoluteString) {
                    Image(nsImage: image).interpolation(.none).resizable().frame(width: 180, height: 180)
                        .padding(10).background(RoundedRectangle(cornerRadius: 12).fill(.white))
                }
                Text(pairing.code).font(.system(size: 24, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, Int(pairing.expiresAt.timeIntervalSince(context.date)))
                    Text(left > 0 ? "Works once, for \(left / 60):\(String(format: "%02d", left % 60))" : "This code expired.")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                if pairing.expiresAt < Date() { Button("New Code") { Task { await makeCode() } } }
            } else if let problem {
                Text(problem).foregroundStyle(.red).multilineTextAlignment(.center)
                Button("Try Again") { Task { await makeCode() } }
            } else {
                ProgressView().controlSize(.small).frame(height: 200)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .task {
            await makeCode()
            await watchForNewDevice()
        }
    }

    private func makeCode() async {
        do {
            pairing = try await GlintCloud.createPairing()
            if known == nil { known = Set(try await GlintCloud.account()?.devices.map(\.id) ?? []) }
            problem = nil
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }

    /// Checks every few seconds whether a device joined (until the sheet closes).
    private func watchForNewDevice() async {
        while !Task.isCancelled, added == nil {
            try? await Task.sleep(for: .seconds(3))
            guard let known, let devices = try? await GlintCloud.account()?.devices else { continue }
            if let new = devices.first(where: { !known.contains($0.id) }) { added = new.name }
        }
    }

    static func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

/// Makes a recovery key and shows it, once.
private struct RecoveryKeySheet: View {
    let replacing: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var key: String?
    @State private var working = false
    @State private var problem: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recovery Key").font(.headline)
            if let key {
                Text("Keep this key somewhere safe, like a password manager. Glint can't show it again.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(key).font(.system(size: 15, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                Text("To use it: open the library and choose \"Use your recovery key\", or in Glint choose Use Another Account.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(copied ? "Copied" : "Copy Key") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(key, forType: .string)
                        copied = true
                    }
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            } else {
                Text(replacing
                     ? "A new key replaces the old one: the old key stops working."
                     : "The recovery key gets your library back if you lose every device. Anyone who has it can open your library, so keep it private.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let problem { Text(problem).foregroundStyle(.red).font(.callout) }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(replacing ? "Create New Key" : "Create Key") { Task { await create() } }
                        .keyboardShortcut(.defaultAction).disabled(working)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func create() async {
        working = true
        defer { working = false }
        do {
            key = try await GlintCloud.createRecoveryKey()
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }
}

/// This Mac joins another account with a code from one of its devices or with its recovery key.
private struct JoinAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var working = false
    @State private var problem: String?

    /// A pairing code has 8 letters and digits; a recovery key has 24.
    private var isCode: Bool { input.filter { $0.isLetter || $0.isNumber }.count <= 8 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Use Another Account").font(.headline)
            Text("On the other Mac, choose Add a Device in Settings › Cloud and enter its code here. Or enter that account's recovery key.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Code (ABCD-EFGH) or recovery key", text: $input)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
            Text("This Mac's uploads move into that account. Devices added to this Mac's current account are signed out.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem { Text(problem).foregroundStyle(.red).font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(working ? "Joining…" : "Join Account") { Task { await join() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || input.trimmingCharacters(in: .whitespaces).count < 8)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func join() async {
        working = true
        defer { working = false }
        do {
            let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            if isCode { try await GlintCloud.join(code: text) } else { try await GlintCloud.join(recoveryKey: text) }
            dismiss()
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }
}
