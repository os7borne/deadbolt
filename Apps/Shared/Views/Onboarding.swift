import DeadboltCore
import SwiftUI

/// First run. Three ways in share one ending:
/// - new: welcome → master password → Recovery Kit → check 3 words → Face ID → AutoFill / Mac setup → you're set
/// - link ("I already use Deadbolt"): unlock (UnlockView) → Face ID → AutoFill / Mac setup → you're set
/// - restore: restore sheet → Face ID → AutoFill / Mac setup → you're set
/// Plan and designs: .agents/plans/14-first-run-onboarding.md
struct OnboardingView: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @State private var step = Step.welcome
    @State private var password = ""
    @State private var confirm = ""
    @State private var showPassword = false
    @State private var recovery: RecoveryKey?
    @State private var error: String?
    @State private var restoring = false
    @State private var restored = false
    @State private var joining = false
    @State private var removedNotice = Prefs.removedNotice
    @State private var pdf: URL?
    // check step
    @State private var askIndices: [Int] = []
    @State private var typed = ["", "", ""]
    @State private var wrongTries = 0
    // system step / summary
    @State private var autofillOn = false
    @State private var autofillDeclined = false
    #if os(macOS)
    @State private var atLogin = SystemSetup.opensAtLogin
    #endif
    @State private var addingLogin = false

    enum Step: Int { case welcome = 0, password, words, check, biometrics, system, done }

    private var linked: Bool { Prefs.joinedByLink }
    /// The steps this person will actually see, in order (the welcome and the summary aren't counted).
    private var path: [Step] {
        if linked || restored { return [.biometrics, .system] }
        return [.password, .words, .check, .biometrics, .system]
    }
    private var position: Int? { path.firstIndex(of: step).map { $0 + 1 } }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                #if os(macOS)
                if step != .welcome { rail }
                #endif
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        #if os(iOS)
                        if let position { progress(position).padding(.bottom, 14) }
                        #endif
                        content.frame(maxHeight: .infinity)
                    }
                    .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 32)
                    .frame(maxWidth: columnWidth, minHeight: geo.size.height, alignment: .top)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(DB.ground)
        .foregroundStyle(DB.text)
        .animation(.snappy, value: step)
        .sheet(isPresented: $addingLogin, onDismiss: { finish() }) {
            #if os(macOS)
            MacEditSheet(original: nil)
            #else
            EditLoginView(original: nil)
            #endif
        }
        // Resuming an interrupted setup (vault exists and is unlocked): go straight to the words.
        .task {
            guard session.state == .unlocked, step.rawValue < Step.words.rawValue else { return }
            step = linked ? .biometrics : .words // a linked device already has its Recovery Kit elsewhere
        }
        .onChange(of: scenePhase) { _, p in if p == .active { Task { await refreshSystem() } } }
    }

    private var columnWidth: CGFloat {
        #if os(macOS)
        return step == .welcome ? 520 : 480
        #else
        return 520
        #endif
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome: welcome
        case .password: passwordStep
        case .words: wordsStep
        case .check: checkStep
        case .biometrics: biometricsStep
        case .system: systemStep
        case .done: doneStep
        }
    }

    // MARK: progress

    private func progress(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(1...path.count, id: \.self) { i in
                    Capsule().fill(i <= n ? DB.brass : DB.lineStrong).frame(height: 4)
                }
            }
            Text("Step \(n) of \(path.count)").font(.db(13)).foregroundStyle(DB.text3)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Step \(n) of \(path.count)")
    }

    #if os(macOS)
    private var rail: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(path.enumerated()), id: \.offset) { i, s in
                let state = railState(s)
                HStack(spacing: 12) {
                    ZStack {
                        Circle().stroke(state == .now ? DB.brass : (state == .done ? DB.good : DB.lineStrong), lineWidth: 1.5)
                            .background(Circle().fill(state == .now ? DB.brass : .clear))
                        if state == .done { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(DB.good) }
                        else { Text("\(i + 1)").font(.db(12, .semibold)).foregroundStyle(state == .now ? DB.onBrass : DB.text3) }
                    }
                    .frame(width: 24, height: 24)
                    Text(railTitle(s)).font(.db(15, state == .now ? .semibold : .regular))
                        .foregroundStyle(state == .later ? DB.text3 : (state == .now ? DB.text : DB.text2))
                }
                .frame(height: 44)
            }
            Spacer()
            Text("Encrypted on this Mac. No account, no server copy.").font(.db(12.5)).foregroundStyle(DB.text3)
        }
        .padding(.horizontal, 22).padding(.top, 64).padding(.bottom, 24)
        .frame(width: 240).frame(maxHeight: .infinity, alignment: .top)
        .background(Color(hex: 0x0F1014))
        .overlay(alignment: .trailing) { Rectangle().fill(DB.line).frame(width: 1) }
        .accessibilityElement(children: .contain).accessibilityLabel("Setup steps")
    }

    private enum RailState { case done, now, later }
    private func railState(_ s: Step) -> RailState {
        if step == .done { return .done }
        guard let cur = path.firstIndex(of: step), let i = path.firstIndex(of: s) else { return .later }
        return i < cur ? .done : (i == cur ? .now : .later)
    }
    private func railTitle(_ s: Step) -> String {
        switch s {
        case .password: "Master password"
        case .words: "Recovery Kit"
        case .check: "Check your copy"
        case .biometrics: KeychainKey.biometryName
        default: "Mac setup"
        }
    }
    #endif

    // MARK: welcome

    private var welcome: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)
            DeadboltMark(size: 96)
            Text("Deadbolt").font(.db(34, .bold)).padding(.top, 16)
            Text("Your passwords and passkeys, kept on your own devices.")
                .font(.db(16)).foregroundStyle(DB.text2).multilineTextAlignment(.center).frame(maxWidth: 300).padding(.top, 8)
            VStack(alignment: .leading, spacing: 18) {
                promise("lock", "Encrypted before it’s saved", "Only your devices can read it. No server holds a copy.")
                promise("person.crop.circle.badge.xmark", "No account to make", "No email, no sign-up, nothing to verify.")
                promise("clock", "About 3 minutes", "A master password, 24 recovery words, then \(KeychainKey.biometryName).")
            }
            .padding(.top, 28).frame(maxWidth: 360)
            Spacer(minLength: 24)
            if let removedNotice {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill").foregroundStyle(DB.brass)
                    Text(removedNotice).font(.db(13)).foregroundStyle(DB.text2)
                    Spacer(minLength: 0)
                    Button { Prefs.removedNotice = nil; self.removedNotice = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(DB.text3).accessibilityLabel("Dismiss")
                }
                .padding(14).background(DB.brassWash, in: RoundedRectangle(cornerRadius: 14)).padding(.bottom, 12)
            }
            Button("Create my vault") { step = .password }.buttonStyle(PrimaryButtonStyle())
            Text("ALREADY HAVE A VAULT?").font(.db(13, .semibold)).tracking(0.8).foregroundStyle(DB.text3).padding(.top, 18).padding(.bottom, 8)
            Button("I use Deadbolt on another device") { joining = true }.buttonStyle(SecondaryButtonStyle())
            Button("Restore from a backup file") { restoring = true }
                .buttonStyle(.plain).font(.db(15)).foregroundStyle(DB.text2).frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $restoring) {
            RestoreView(onRestored: { restored = true; Prefs.recoveryChecked = true; step = .biometrics })
        }
        .sheet(isPresented: $joining) { JoinView() }
    }

    private func promise(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(DB.brass)
                .frame(width: 40, height: 40).background(DB.brassWash, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.db(15.5, .semibold))
                Text(detail).font(.db(14)).foregroundStyle(DB.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: master password

    private var passwordStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { step = .welcome } label: { Label("Back", systemImage: "chevron.left").font(.db(15)) }
                .buttonStyle(.plain).foregroundStyle(DB.text2).frame(minHeight: 44, alignment: .leading)
            Text("Choose a master password").font(.db(28, .bold))
            Text("You’ll type it when \(KeychainKey.biometryName) isn’t available, and when you set up a new device. We can’t reset it, but your Recovery Kit (next) can.")
                .font(.db(15)).foregroundStyle(DB.text2).lineSpacing(2)
            HStack(spacing: 6) {
                Group {
                    if showPassword { TextField("Master password", text: $password) }
                    else { SecureField("Master password", text: $password).textContentType(.newPassword) }
                }
                Button { showPassword.toggle() } label: { Image(systemName: showPassword ? "eye.slash" : "eye").frame(width: 44, height: 44) }
                    .buttonStyle(.plain).foregroundStyle(DB.text2).accessibilityLabel(showPassword ? "Hide password" : "Show password")
            }
            .fieldStyle()
            if let s = PasswordStrength.describe(password) {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        ForEach(0..<3, id: \.self) { i in
                            Capsule().fill(i <= s.level ? PasswordStrength.color(s.level) : DB.lineStrong).frame(height: 4)
                        }
                    }
                    Text(s.text).font(.db(13, .semibold)).foregroundStyle(PasswordStrength.color(s.level))
                }
                .padding(.horizontal, 4).accessibilityElement(children: .ignore).accessibilityLabel("Strength: \(s.text)")
            }
            HStack(spacing: 6) {
                Group {
                    if showPassword { TextField("Type it again", text: $confirm) }
                    else { SecureField("Type it again", text: $confirm).textContentType(.newPassword) }
                }
                if !confirm.isEmpty && confirm == password {
                    Image(systemName: "checkmark").foregroundStyle(DB.good).frame(width: 44, height: 44).accessibilityLabel("Matches")
                }
            }
            .fieldStyle()
            Button {
                let p = PasswordGenerator.passphrase()
                password = p; confirm = p; showPassword = true
                Clipboard.copySecret(p)
                session.show("Passphrase suggested", "Shown above and copied for 60 s — write it down")
            } label: { Label("Suggest a passphrase", systemImage: "wand.and.stars") }
                .buttonStyle(.plain).font(.db(15, .semibold)).foregroundStyle(DB.brass).frame(minHeight: 44)
            if !password.isEmpty { Text(passwordHint).font(.db(13)).foregroundStyle(passwordOK ? DB.good : DB.text3) }
            if let error { Text(error).font(.db(14)).foregroundStyle(DB.danger) }
            Spacer(minLength: 12)
            Button {
                Task { await createVault() }
            } label: {
                if session.busy { ProgressView().tint(DB.onBrass) } else { Text("Create vault") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!passwordOK || session.busy)
            .opacity(passwordOK ? 1 : 0.5)
            Text("Takes a few seconds. Deadbolt makes your password slow to guess on purpose.")
                .font(.db(13)).foregroundStyle(DB.text3).frame(maxWidth: .infinity)
        }
    }

    // MARK: recovery words

    private var recoveryWords: [String] {
        recovery?.words ?? session.vault.recoveryPhrase?.split(separator: " ").map(String.init) ?? []
    }

    private var wordsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save your Recovery Kit").font(.db(28, .bold))
            Text("These 24 words open your vault if every device is lost. Nobody else has them, including us. Write them down and keep them away from your devices.")
                .font(.db(15)).foregroundStyle(DB.text2).lineSpacing(2)
            if !recoveryWords.isEmpty { RecoveryWordsGrid(words: recoveryWords) }
            Label("Keep them on paper. Don’t screenshot them or paste them into a notes app.", systemImage: "exclamationmark.triangle")
                .font(.db(13.5)).foregroundStyle(DB.text2)
            Spacer(minLength: 12)
            if let pdf {
                #if os(iOS)
                ShareLink(item: pdf) { Label("Print or save as PDF", systemImage: "printer") }.buttonStyle(SecondaryButtonStyle())
                #else
                Button { NSWorkspace.shared.open(pdf) } label: { Label("Open PDF to print", systemImage: "printer") }.buttonStyle(SecondaryButtonStyle())
                #endif
            }
            Button("I’ve written them down") { startCheck() }.buttonStyle(PrimaryButtonStyle())
            Text("You can see them again any time in Settings › Recovery Kit.")
                .font(.db(13)).foregroundStyle(DB.text3).frame(maxWidth: .infinity)
        }
        .task { if pdf == nil, let phrase = session.vault.recoveryPhrase { pdf = try? RecoveryKitPDF.make(phrase: phrase) } }
        .onDisappear { removePDF() } // don't leave the words lying around
    }

    // MARK: check your copy

    private var checkStep: some View {
        let words = recoveryWords
        return VStack(alignment: .leading, spacing: 14) {
            Text("Check your copy").font(.db(28, .bold))
            Text("Type three words from the paper you just wrote, so you know it’s readable before you need it.")
                .font(.db(15)).foregroundStyle(DB.text2).lineSpacing(2)
            ForEach(Array(askIndices.enumerated()), id: \.offset) { slot, idx in
                let ok = idx < words.count && RecoveryCheck.matches(typed[slot], expected: words[idx])
                VStack(alignment: .leading, spacing: 6) {
                    Text("Word \(idx + 1)").font(.db(13)).foregroundStyle(DB.text3).padding(.leading, 4)
                    HStack {
                        TextField("Word \(idx + 1)", text: $typed[slot]).onSubmit { checkWords() }
                        if ok { Image(systemName: "checkmark").foregroundStyle(DB.good).accessibilityLabel("Correct") }
                    }
                    .fieldStyle()
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(ok ? DB.good.opacity(0.6) : .clear))
                    if !typed[slot].isEmpty && !RecoveryCheck.isPrefix(typed[slot]) {
                        Text("That isn’t one of the recovery words.").font(.db(13)).foregroundStyle(DB.danger).padding(.leading, 4)
                    }
                }
            }
            if let error { Text(error).font(.db(14)).foregroundStyle(DB.danger) }
            Button("Show the words again") { typed = ["", "", ""]; error = nil; step = .words }
                .buttonStyle(.plain).font(.db(15, .semibold)).foregroundStyle(DB.brass).frame(minHeight: 44)
            Spacer(minLength: 12)
            Button("Check") { checkWords() }.buttonStyle(PrimaryButtonStyle())
                .disabled(typed.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty })
                .opacity(typed.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty } ? 0.5 : 1)
            Button("Skip for now") { Prefs.recoveryChecked = false; step = .biometrics }
                .buttonStyle(.plain).font(.db(15)).foregroundStyle(DB.text2).frame(maxWidth: .infinity, minHeight: 44)
            Text("If you skip, Settings › Recovery Kit keeps a reminder until you’ve checked.")
                .font(.db(13)).foregroundStyle(DB.text3).frame(maxWidth: .infinity)
        }
        #if os(iOS)
        .textInputAutocapitalization(.never)
        #endif
        .autocorrectionDisabled()
    }

    private func startCheck() {
        removePDF()
        typed = ["", "", ""]; error = nil; wrongTries = 0
        askIndices = RecoveryCheck.indices(count: max(5, recoveryWords.count))
        step = .check
    }

    private func checkWords() {
        let words = recoveryWords
        guard askIndices.count == 3, words.count >= 5 else { return }
        let allRight = zip(askIndices, typed).allSatisfy { $0 < words.count && RecoveryCheck.matches($1, expected: words[$0]) }
        if allRight {
            Prefs.recoveryChecked = true
            Haptics.success()
            typed = ["", "", ""]
            step = .biometrics
        } else {
            wrongTries += 1
            Haptics.error()
            error = wrongTries >= 3 ? "Still not matching. Look at the words again, or check that you copied them in order."
                                     : "One or more words don’t match your Recovery Kit. Check your paper copy."
        }
    }

    private func removePDF() {
        if let pdf { try? FileManager.default.removeItem(at: pdf) }
        pdf = nil
    }

    // MARK: Face ID / Touch ID

    private var biometricsStep: some View {
        let days = Int(LockPolicy.passwordReprompt / 86_400)
        return VStack(spacing: 16) {
            Spacer()
            Image(systemName: KeychainKey.biometryName == "Touch ID" ? "touchid" : "faceid")
                .font(.system(size: 54, weight: .light)).foregroundStyle(DB.brass)
            Text("Unlock with \(KeychainKey.biometryName)?").font(.db(26, .bold))
            Text("Quicker than typing. Deadbolt still asks for your master password every \(days) days and after a restart.")
                .font(.db(15)).foregroundStyle(DB.text2).multilineTextAlignment(.center).frame(maxWidth: 320)
            Spacer()
            if !KeychainKey.biometryAvailable {
                Text("\(KeychainKey.biometryName) isn’t set up on this device. You can turn it on later in Settings.")
                    .font(.db(13)).foregroundStyle(DB.text3).multilineTextAlignment(.center)
            }
            Button("Use \(KeychainKey.biometryName)") {
                Task {
                    // A real check: this is when the system asks for permission to use Face ID.
                    guard await KeychainKey.confirmOwner(reason: "Turn on \(KeychainKey.biometryName) for Deadbolt") else {
                        session.show("\(KeychainKey.biometryName) wasn’t turned on", "You can do it later in Settings", style: .error)
                        return
                    }
                    do { try session.setBiometrics(true); session.show("\(KeychainKey.biometryName) is on") }
                    catch { session.show("Couldn’t turn on \(KeychainKey.biometryName)", error.friendly, style: .error) }
                    step = .system
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!KeychainKey.biometryAvailable)
            Button("Not now") { step = .system }.buttonStyle(SecondaryButtonStyle())
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: AutoFill (iPhone) / Mac setup

    private func refreshSystem() async {
        autofillOn = await SystemSetup.autofillEnabled()
        #if os(macOS)
        atLogin = SystemSetup.opensAtLogin
        #endif
    }

    #if os(iOS)
    private var systemStep: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "key.viewfinder").font(.system(size: 54, weight: .light)).foregroundStyle(DB.brass)
            Text("Turn on AutoFill").font(.db(26, .bold))
            Text("So Deadbolt can fill passwords and passkeys in Safari and apps, and offer to save new ones.")
                .font(.db(15)).foregroundStyle(DB.text2).multilineTextAlignment(.center).frame(maxWidth: 320)
            if autofillOn {
                Label("AutoFill is on", systemImage: "checkmark.circle.fill").font(.db(15, .semibold)).foregroundStyle(DB.good)
            } else if autofillDeclined {
                VStack(alignment: .leading, spacing: 12) {
                    Label("AutoFill is still off", systemImage: "exclamationmark.circle").font(.db(14, .semibold)).foregroundStyle(DB.danger)
                    settingsLine("1", "Open **Settings › General › AutoFill & Passwords**")
                    settingsLine("2", "Turn on **AutoFill Passwords and Passkeys**")
                    settingsLine("3", "Under **AutoFill From**, tick Deadbolt")
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(DB.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(DB.line))
                Text("This screen updates by itself when you come back.").font(.db(13)).foregroundStyle(DB.text3)
            }
            Spacer()
            if autofillOn {
                Button("Continue") { step = .done }.buttonStyle(PrimaryButtonStyle())
            } else {
                if autofillDeclined {
                    Button("Open Settings") { SystemSetup.openAutofillSettings() }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Button("Turn on AutoFill") {
                        Task {
                            autofillOn = await SystemSetup.requestAutofill()
                            if autofillOn { session.show("AutoFill is on") } else { autofillDeclined = true }
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                Button("Later — it’s in Settings › AutoFill") { step = .done }
                    .buttonStyle(.plain).font(.db(15)).foregroundStyle(DB.text2).frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .task { await refreshSystem() }
    }

    private func settingsLine(_ n: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(n).font(.db(14, .semibold)).foregroundStyle(DB.brass).frame(width: 16)
            Text(text).font(.db(14)).foregroundStyle(DB.text2)
        }
    }
    #else
    private var systemStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Make Deadbolt easy to reach").font(.db(28, .bold))
            Text("Two switches, both optional. You can change them later in Settings.")
                .font(.db(15)).foregroundStyle(DB.text2)
            Card {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Open at login").font(.db(15.5, .semibold))
                        Text("Deadbolt lives in the menu bar. Starting it at login keeps your vault one click away.")
                            .font(.db(14)).foregroundStyle(DB.text2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Toggle("Open at login", isOn: Binding(get: { atLogin }, set: { on in
                        do { try SystemSetup.setOpensAtLogin(on); atLogin = on }
                        catch { session.show("Couldn’t change that", error.friendly, style: .error); atLogin = SystemSetup.opensAtLogin }
                    }))
                    .labelsHidden().toggleStyle(.switch)
                }
                .padding(16)
            }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("AutoFill in Safari and apps").font(.db(15.5, .semibold))
                        Spacer()
                        Text(autofillOn ? "On" : "Off").font(.db(13.5, .semibold)).foregroundStyle(autofillOn ? DB.good : DB.danger)
                    }
                    Text("macOS fills passwords and passkeys from Deadbolt once you tick it in System Settings.")
                        .font(.db(14)).foregroundStyle(DB.text2).fixedSize(horizontal: false, vertical: true)
                    if !autofillOn {
                        Text("General › AutoFill & Passwords, then tick Deadbolt.").font(.db(13)).foregroundStyle(DB.text2)
                        Button("Open System Settings") { SystemSetup.openAutofillSettings() }.buttonStyle(SecondaryButtonStyle(height: 44))
                            .frame(maxWidth: 220, alignment: .leading)
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("The “Off” turns into “On” by itself when you come back from System Settings.")
                .font(.db(13)).foregroundStyle(DB.text3)
            Spacer(minLength: 12)
            HStack(spacing: 12) {
                Button("Do this later") { step = .done }.buttonStyle(SecondaryButtonStyle()).frame(maxWidth: 160)
                Button("Finish") { step = .done }.buttonStyle(PrimaryButtonStyle())
            }
        }
        .task { await refreshSystem() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshSystem() }
        }
    }
    #endif

    // MARK: you're set

    private enum SummaryRow: Hashable { case password, recovery, biometrics, autofill, login }

    private var doneStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer(minLength: 12)
            VStack(spacing: 10) {
                Image(systemName: "checkmark").font(.system(size: 28, weight: .semibold)).foregroundStyle(DB.brass)
                    .frame(width: 64, height: 64).background(DB.brassWash, in: Circle())
                Text("You’re set").font(.db(30, .bold))
                Text(restored ? "\(session.vault.logins.count) logins came back. Your vault is encrypted and on this device."
                              : "Your vault is encrypted and on this device.")
                    .font(.db(15)).foregroundStyle(DB.text2).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            Card {
                if !linked && !restored {
                    summaryRow("Master password", "Set", ok: true); CardDivider()
                }
                summaryRow("Recovery Kit", linked ? "Kept with your other device" : (Prefs.recoveryChecked ? "Checked" : "Not checked yet"),
                           ok: linked || Prefs.recoveryChecked, fix: (!linked && !restored && !Prefs.recoveryChecked) ? { startCheck() } : nil)
                CardDivider()
                summaryRow(KeychainKey.biometryName, session.biometricsEnabled ? "On" : "Off", ok: session.biometricsEnabled, fix: nil)
                CardDivider()
                summaryRow("AutoFill", autofillOn ? "On" : "Off — turn on", ok: autofillOn, fix: { step = .system })
            }
            Spacer(minLength: 12)
            Button("Add my first login") { addingLogin = true }.buttonStyle(PrimaryButtonStyle())
            Button("Go to my vault") { finish() }
                .buttonStyle(.plain).font(.db(15)).foregroundStyle(DB.text2).frame(maxWidth: .infinity, minHeight: 44)
            Text("To bring passwords over, use Settings › Import. To add another device, use Devices.")
                .font(.db(13)).foregroundStyle(DB.text3).frame(maxWidth: .infinity)
        }
        .task { await refreshSystem() }
    }

    private func summaryRow(_ title: String, _ value: String, ok: Bool, fix: (() -> Void)? = nil) -> some View {
        let row = HStack(spacing: 12) {
            Image(systemName: ok ? "checkmark" : "exclamationmark.circle").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ok ? DB.good : DB.brass).frame(width: 22)
            Text(title).font(.db(15))
            Spacer()
            Text(value).font(.db(13.5, ok ? .regular : .semibold)).foregroundStyle(ok ? DB.text3 : DB.brass)
        }
        .padding(.horizontal, 16).frame(minHeight: 48)
        return Group {
            if let fix, !ok { Button(action: fix) { row }.buttonStyle(.plain).contentShape(Rectangle()) } else { row }
        }
    }

    // MARK: logic

    private var passwordOK: Bool { password.count >= 10 && password == confirm }
    private var passwordHint: String {
        if password.count < 10 { return "At least 10 characters (\(password.count) so far)" }
        if password != confirm { return confirm.isEmpty ? "Now type it again" : "The two don’t match yet" }
        return "Looks good"
    }

    private func createVault() async {
        error = nil
        do {
            recovery = try await session.create(password: password)
            password = ""; confirm = ""; showPassword = false
            Prefs.recoveryChecked = false
            session.show("Vault created", "Encrypted on this device")
            step = .words
        } catch {
            self.error = error.friendly
            Haptics.error()
        }
    }

    private func finish() {
        Prefs.joinedByLink = false
        session.onboardingFinished = true
    }
}

struct RecoveryWordsGrid: View {
    let words: [String]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(i + 1)").font(.dbMono(11)).foregroundStyle(DB.text3).frame(width: 18, alignment: .trailing)
                    Text(w).font(.dbMono(14)).foregroundStyle(DB.text)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8).frame(height: 30)
                .background(Color(hex: 0x1B1D23), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(14)
        .background(DB.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(DB.line))
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func fieldStyle() -> some View {
        self.font(.db(16)).foregroundStyle(DB.text)
            .padding(.horizontal, 16).frame(height: 52)
            .background(DB.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(DB.lineStrong))
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
            .textFieldStyle(.plain)
    }
}
