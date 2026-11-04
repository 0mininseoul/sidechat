import SwiftUI
import AppKit

// Sidechat.app: the beta installer (beta design, 설치 순서). One window, five steps, and 제거… in the app menu.
// SIDECHAT_TEST_HOME points every file it writes at another folder, for checks that must not touch the real home.
let testHome = ProcessInfo.processInfo.environment["SIDECHAT_TEST_HOME"]
let installPaths = InstallPaths(home: testHome ?? NSHomeDirectory())
let bundledHost = Bundle.main.bundlePath + "/Contents/Library/SidechatHost.app/Contents/MacOS/SidechatHost"
let bundledExtension = (Bundle.main.resourcePath ?? "") + "/extension"
let privacyPage = URL(string: "https://sidechat.youngmin.app/privacy")!

func currentFacts() -> SupportFacts {
    var arm: Int32 = 0
    var size = MemoryLayout<Int32>.size
    sysctlbyname("hw.optional.arm64", &arm, &size, nil, 0)
    let hours = Locale.current.hourCycle
    let kakao = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.kakao.KakaoTalkMac")
        .flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String }
    return SupportFacts(bundlePath: Bundle.main.bundlePath, testMode: testHome != nil,
                        macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion, appleSilicon: arm == 1,
                        preferredLanguage: Locale.preferredLanguages.first ?? "",
                        twelveHour: hours == .oneToTwelve || hours == .zeroToEleven,
                        chromeInstalled: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil,
                        kakaoVersion: kakao)
}

enum Step: Int, CaseIterable {
    case check, usage, install, addExtension, done
    var label: String { ["1 확인", "2 사용량", "3 설치", "4 확장", "5 끝"][rawValue] }
}

@MainActor
final class InstallFlow: ObservableObject {
    @Published var step: Step = .check
    @Published var checks: [SupportCheck] = []
    @Published var results: [SupportCheck] = []
    @Published var stopped = false
    @Published var replaceChanges: [String]? = nil
    @Published var askRemove = false
    @Published var askUsage = false
    @Published var removed: [String]? = nil
    @Published var copiedAddress = false

    init() { recheck() }

    func recheck() { checks = supportChecks(currentFacts()) }

    func chooseUsage(_ consent: Bool) {
        saveUsageChoice(consent, folder: installPaths.supportFolder, today: usageDate())
        step = .install
        install(replacing: false)
    }

    var usageConsent: Bool? { UsageStore(folder: installPaths.supportFolder).read().consent }
    func changeUsage(_ consent: Bool) { saveUsageChoice(consent, folder: installPaths.supportFolder, today: usageDate()) }

    func install(replacing: Bool) {
        results = []
        stopped = false
        let desired = hostManifest(hostPath: bundledHost, origins: allowedExtensionOrigins)
        let existing = FileManager.default.contents(atPath: installPaths.chromeRegistration)
        switch registrationDecision(existing: existing, desired: desired, knownOrigins: Set(allowedExtensionOrigins)) {
        case .unchanged:
            results.append(SupportCheck(title: "Chrome 등록", detail: "이미 이 앱으로 등록돼 있어요.", level: .ok))
        case .create:
            guard register(desired) else { return }
        case .replaceOwn(let changes):
            guard replacing else { replaceChanges = changes; return }
            guard register(desired) else { return }
        case .blocked(let reason):
            results.append(SupportCheck(title: "Chrome 등록", detail: reason + " (\(installPaths.chromeRegistration))", level: .stop))
            stopped = true
            return
        }
        do {
            try installExtension(from: bundledExtension, to: installPaths.extensionFolder)
            results.append(SupportCheck(title: "확장 폴더", detail: "확장을 풀어 두었어요.", level: .ok))
        } catch {
            results.append(SupportCheck(title: "확장 폴더", detail: "확장을 풀지 못했어요. 앱을 다시 내려받아 주세요.", level: .stop))
            stopped = true
        }
    }

    func keepExisting() {
        replaceChanges = nil
        results = [SupportCheck(title: "Chrome 등록", detail: "기존 등록을 그대로 두고 멈췄어요.", level: .stop)]
        stopped = true
    }

    private func register(_ manifest: [String: Any]) -> Bool {
        do {
            try writeRegistration(manifest, to: installPaths.chromeRegistration)
            results.append(SupportCheck(title: "Chrome 등록", detail: "Chrome이 보조 프로그램을 찾을 수 있게 했어요.", level: .ok))
            return true
        } catch {
            results.append(SupportCheck(title: "Chrome 등록", detail: "등록 파일을 만들지 못했어요.", level: .stop))
            stopped = true
            return false
        }
    }

    func copyAddress() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("chrome://extensions", forType: .string)
        copiedAddress = true
    }

    func showFolder() { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: installPaths.extensionFolder)]) }

    func remove() {
        let targets = uninstallTargets(paths: installPaths, hostPath: bundledHost)
        for target in targets { try? FileManager.default.removeItem(atPath: target) }
        removed = targets
    }

    // AppKit will not quit while the sheet is attached, so the sheet goes first and the app quits on the next turn.
    func finishRemoval() {
        removed = nil
        let quit = { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) } }
        if testHome == nil { NSWorkspace.shared.recycle([Bundle.main.bundleURL]) { _, _ in quit() } }
        else { quit() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct SidechatInstallerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var flow = InstallFlow()

    var body: some Scene {
        Window("Sidechat 설치", id: "install") {
            InstallView(flow: flow).frame(width: 520, height: 440)
        }
        .windowResizability(.contentSize)
        // An installer always starts on its window; a remembered closed window would leave nothing to click.
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.presented)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("사용량 설정…") { flow.askUsage = true }
                Button("제거…") { flow.askRemove = true }
            }
        }
    }
}

struct InstallView: View {
    @ObservedObject var flow: InstallFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                ForEach(Step.allCases, id: \.self) { item in
                    Text(item.label)
                        .font(.callout.weight(item == flow.step ? .semibold : .regular))
                        .foregroundStyle(item == flow.step ? Color.primary : Color.secondary)
                }
            }
            Divider()
            Group {
                switch flow.step {
                case .check: CheckStep(flow: flow)
                case .usage: UsageStep(flow: flow)
                case .install: InstallStep(flow: flow)
                case .addExtension: ExtensionStep(flow: flow)
                case .done: DoneStep()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .alert("사용량을 보낼까요?", isPresented: $flow.askUsage) {
                Button("보내기") { flow.changeUsage(true) }
                Button("보내지 않기") { flow.changeUsage(false) }
                Button("취소", role: .cancel) {}
            } message: {
                Text(usageStatus(flow.usageConsent) + " 하루 한 번 숫자만 보내고, 대화 내용은 보내지 않아요. 보내지 않기를 고르면 아직 보내지 않은 숫자도 지워요.")
            }
        }
        .padding(24)
        .alert("Sidechat을 제거할까요?", isPresented: $flow.askRemove) {
            Button("제거", role: .destructive) { flow.remove() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("이 앱이 만든 Chrome 등록, 사용량 설정과 설치 ID, 풀어 둔 확장 폴더를 지워요.")
        }
        .sheet(isPresented: Binding(get: { flow.removed != nil }, set: { if !$0 { flow.removed = nil } })) { RemovedSheet(flow: flow) }
        .confirmationDialog("이미 있는 Sidechat 등록을 이 앱으로 바꿀까요?",
                            isPresented: Binding(get: { flow.replaceChanges != nil }, set: { if !$0 && flow.replaceChanges != nil { flow.keepExisting() } })) {
            Button("바꾸기") { flow.replaceChanges = nil; flow.install(replacing: true) }
            Button("그대로 두기", role: .cancel) { flow.keepExisting() }
        } message: {
            Text("바뀌는 것: " + (flow.replaceChanges ?? []).joined(separator: ", "))
        }
    }
}

struct CheckRow: View {
    let item: SupportCheck
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: item.level == .ok ? "checkmark.circle.fill" : item.level == .warn ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
                .foregroundStyle(item.level == .ok ? Color.green : item.level == .warn ? Color.orange : Color.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.medium))
                Text(item.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct CheckStep: View {
    @ObservedObject var flow: InstallFlow
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(flow.checks, id: \.title) { CheckRow(item: $0) }
            Spacer()
            HStack {
                if !canContinue(flow.checks) { Text("위 내용을 고친 뒤 다시 확인해 주세요.").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Button("다시 확인") { flow.recheck() }
                Button("계속") { flow.step = .usage }.keyboardShortcut(.defaultAction).disabled(!canContinue(flow.checks))
            }
        }
    }
}

struct UsageStep: View {
    @ObservedObject var flow: InstallFlow
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("사용량을 보낼까요?").font(.title3.weight(.semibold))
            Text("베타 동안 Sidechat이 실제로 쓰이는지 보려고 하루 한 번 숫자만 보내요. 보내지 않아도 모든 기능을 쓸 수 있고, 나중에 이 앱의 메뉴 Sidechat › 사용량 설정…에서 바꿀 수 있어요.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Label("보내는 것: 임의 설치 ID, 날짜, 앱 버전, 패널·방을 연 횟수, 보낸 메시지 수, 테마", systemImage: "arrow.up.circle")
                Label("보내지 않는 것: 방 이름, 상대, 미리보기, 메시지 내용, 메시지 시각", systemImage: "lock.circle")
            }
            .font(.callout)
            Link("개인정보 처리방침", destination: privacyPage).font(.callout)
            Spacer()
            HStack {
                Spacer()
                Button("보내지 않기") { flow.chooseUsage(false) }
                Button("보내기") { flow.chooseUsage(true) }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct InstallStep: View {
    @ObservedObject var flow: InstallFlow
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Chrome에 연결하고 확장을 풀어 둬요.").font(.title3.weight(.semibold))
            ForEach(flow.results, id: \.title) { CheckRow(item: $0) }
            if flow.stopped {
                Text("등록 파일은 그대로 두었어요. 해결한 뒤 이 앱을 다시 열어 주세요.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            HStack {
                Spacer()
                Button("계속") { flow.step = .addExtension }.keyboardShortcut(.defaultAction)
                    .disabled(flow.stopped || flow.results.count < 2 || flow.replaceChanges != nil)
            }
        }
    }
}

struct ExtensionStep: View {
    @ObservedObject var flow: InstallFlow
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Chrome에 확장을 넣어 주세요.").font(.title3.weight(.semibold))
            HStack {
                Text("① Chrome 주소창에 chrome://extensions 를 열어요.")
                Spacer()
                Button(flow.copiedAddress ? "복사했어요" : "주소 복사") { flow.copyAddress() }
            }
            Text("② 오른쪽 위 개발자 모드를 켜요.")
            HStack(alignment: .firstTextBaseline) {
                Text("③ '압축해제된 확장 프로그램을 로드합니다'를 누르고 이 폴더를 골라요.").fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("폴더 보기") { flow.showFolder() }
            }
            Text(installPaths.extensionFolder).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            Text("폴더 선택 창에서 ⌘⇧G를 누르고 위 경로를 붙여 넣어도 돼요. 확장은 지금 쓰는 Chrome 프로필에만 들어가요.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            HStack {
                Spacer()
                Button("계속") { flow.step = .done }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct DoneStep: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("다 됐어요.").font(.title3.weight(.semibold))
            Label("카카오톡을 켜 두고, 목록 창은 닫거나 최소화하지 마세요.", systemImage: "message")
            Label("Chrome에서 ⌘K를 누르면 Sidechat 패널이 열려요.", systemImage: "keyboard")
            Label("손쉬운 사용과 화면 기록 권한은 패널이 처음 연결될 때 안내해요.", systemImage: "hand.raised")
            Spacer()
            HStack {
                Spacer()
                Button("닫기") { NSApp.terminate(nil) }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct RemovedSheet: View {
    @ObservedObject var flow: InstallFlow
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sidechat 파일을 지웠어요.").font(.title3.weight(.semibold))
            Text("남은 두 가지는 직접 지워 주세요.")
            Label("Chrome의 chrome://extensions에서 Sidechat 확장을 삭제해요.", systemImage: "puzzlepiece.extension")
            Label("시스템 설정 › 개인정보 보호 및 보안 › 손쉬운 사용, 화면 및 시스템 오디오 녹음에서 SidechatHost를 고르고 −를 눌러요.", systemImage: "gearshape")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(testHome == nil ? "앱을 휴지통으로 옮기고 끝내기" : "끝내기") { flow.finishRemoval() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
