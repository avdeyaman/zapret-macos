import SwiftUI

final class Lifecycle: NSObject, NSApplicationDelegate {
    static let sharedEngine = Engine()
    private var engine: Engine { Self.sharedEngine }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Updates.shared.schedule()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard engine.active else { return .terminateNow }
        engine.stop()
        guard engine.stopping else { return .terminateCancel }
        engine.onStopped = { sender.reply(toApplicationShouldTerminate: true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let engine = self?.engine, engine.onStopped != nil else { return }
            engine.onStopped = nil
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct Zapret: App {
    @NSApplicationDelegateAdaptor(Lifecycle.self) var lifecycle

    @ObservedObject private var engine = Lifecycle.sharedEngine

    // A non-template image keeps the green fill in both menu bar appearances.
    private static let connectedIcon: NSImage = {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSColor.systemGreen.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            let bolt = NSBezierPath()
            bolt.move(to: NSPoint(x: 10.7, y: 15.5))
            for (x, y) in [(4.8, 8.0), (8.5, 8.0), (7.4, 2.5), (13.2, 10.0), (9.5, 10.0)] {
                bolt.line(to: NSPoint(x: x, y: y))
            }
            bolt.close()
            NSColor.white.setFill()
            bolt.fill()
            return true
        }
        icon.isTemplate = false
        return icon
    }()

    var body: some Scene {
        MenuBarExtra {
            ZapretMenu(engine: engine)
        } label: {
            if engine.ready {
                Image(nsImage: Self.connectedIcon).renderingMode(.original)
                    .accessibilityLabel("Zapret включён")
            } else {
                Image(systemName: "bolt.circle").accessibilityLabel("Zapret выключен")
            }
        }.menuBarExtraStyle(.window)
    }
}

struct ZapretMenu: View {
    @ObservedObject var engine: Engine
    @ObservedObject var updates = Updates.shared
    @AppStorage(Updates.key) var automatic = true
    @AppStorage("packetProfile") var profile = "general-fake-tls-auto"
    @AppStorage("blockQUIC") var block = true

    private var status: String {
        if engine.installing { return "Настройка службы…" }
        if engine.stopping { return "Отключение…" }
        if engine.active && !engine.ready { return "Подключение…" }
        return "Zapret"
    }

    private var locked: Bool { engine.active || engine.installing }

    private var connection: Binding<Bool> {
        Binding(get: { engine.active && !engine.stopping }, set: { enabled in
            if enabled { engine.start(profile, block: block) }
            else { engine.stop() }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Keep the panel height stable while the menu bar window is open.
            ZStack {
                switchRow(status, isOn: connection, shortcut: true)
                    .font(.headline)
                    .disabled(engine.installing || engine.stopping)
                if let message = engine.error, !locked {
                    Button("Ошибка…") { showError(message) }
                        .buttonStyle(.link)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 3)
            separator
            Menu {
                Picker("Профиль", selection: $profile) {
                    ForEach(updates.profiles, id: \.self) { Text(Engine.title($0)).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text("Профиль · " + Engine.title(profile))
            }
            .menuRow()
            .disabled(locked)
            .help(locked ? "Для смены профиля выключите Zapret." : "Выбрать профиль")
            .onChange(of: profile) { _ in engine.error = nil }
            VStack(alignment: .leading, spacing: 3) {
                switchRow("Блокировать QUIC", isOn: $block).disabled(locked)
                Text("Отключает QUIC на порту 443, чтобы браузер мог перейти на TCP.").secondaryLabel()
            }
            .help(locked ? "Для смены настроек выключите Zapret." : "Блокировка QUIC")
            .padding(.horizontal, 8)
            .padding(.top, 6)
            separator
            VStack(alignment: .leading, spacing: 3) {
                switchRow("Автообновление", isOn: $automatic)
                    .onChange(of: automatic) { enabled in
                        if enabled { updates.check(manual: false) }
                    }
                Text(automatic ? "Проверка Flowseal раз в 6 часов." : "Обновления проверяются вручную.").secondaryLabel()
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            updatesMenu
            serviceMenu
            separator
            Button { NSApp.terminate(nil) } label: {
                HStack {
                    Text("Выйти из Zapret")
                    Spacer()
                    Text("⌘Q").foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q")
            .modifier(RowBackground())
        }
        .padding(6)
        .frame(width: 307)
        .fixedSize(horizontal: false, vertical: true)
        .background(MenuCorners())
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>, shortcut: Bool = false) -> some View {
        Toggle(title, isOn: isOn)
            .toggleStyle(ControlCenterSwitch(shortcut: shortcut))
    }

    private var separator: some View {
        Divider().padding(.horizontal, 8).padding(.vertical, 9)
    }

    private var updatesMenu: some View {
        Menu("Обновления стратегий") {
            Button(updates.busy ? "Проверка…" : "Проверить обновления") {
                updates.check(manual: true)
            }.disabled(updates.busy)
            if let date = updates.history.checked {
                Text("Проверено " + date.formatted(date: .abbreviated, time: .shortened))
            }
            if let message = updates.message { Text(message) }
            let catalog = updates.history.current
            Text(catalog.revision.isEmpty ? "Встроенные профили" : "Flowseal · " + String(catalog.revision.prefix(8)))
            if !catalog.skipped.isEmpty {
                Menu("Несовместимые · \(catalog.skipped.count)") {
                    ForEach(catalog.skipped, id: \.self) { Text(Engine.title($0)) }
                }
            }
            if updates.history.previous != nil || !catalog.revision.isEmpty {
                Divider()
                if updates.history.previous != nil {
                    Button("Вернуть предыдущую версию") { updates.rollback() }
                        .disabled(locked || updates.busy)
                }
                Button("Вернуть встроенные профили") { updates.rollback(builtIn: true) }
                    .disabled(locked || updates.busy)
            }
        }.menuRow()
    }

    private var serviceMenu: some View {
        Menu("Служба Zapret") {
            if engine.installed {
                Button("Переустановить…") { engine.configure() }
            } else {
                Button("Установить…") { engine.configure() }
            }
            if Setup.present {
                Button("Удалить службу…") { engine.configure(remove: true) }
            }
        }.menuRow().disabled(locked)
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Ошибка Zapret"
        alert.informativeText = message
        alert.addButton(withTitle: "Закрыть")
        alert.addButton(withTitle: "Скопировать")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(message, forType: .string)
        }
    }
}

private struct RowBackground: ViewModifier {
    @State private var hovering = false
    @Environment(\.isEnabled) var enabled

    func body(content: Content) -> some View {
        content.padding(.horizontal, 6).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 5)
                .fill(hovering && enabled ? Color.primary.opacity(0.09) : .clear))
            .onHover { hovering = $0 }
    }
}

private extension View {
    func secondaryLabel() -> some View {
        font(.subheadline).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    func menuRow() -> some View {
        menuStyle(.borderlessButton).menuIndicator(.visible)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(RowBackground())
    }
}

private struct ControlCenterSwitch: ToggleStyle {
    let shortcut: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                configuration.label
                Spacer(minLength: 0)
                Capsule()
                    .fill(configuration.isOn ? Color(red: 0.06, green: 0.49, blue: 1) : Color.primary.opacity(0.21))
                    .frame(width: 54, height: 24)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Capsule().fill(.white)
                            .frame(width: 32, height: 20)
                            .shadow(color: .black.opacity(0.1), radius: 1, y: 1)
                            .padding(2)
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut ? KeyboardShortcut("t") : nil)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

private struct MenuCorners: NSViewRepresentable {
    final class Anchor: NSView {
        private var radiusObserver: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            radiusObserver = nil
            applyCorners()
            radiusObserver = window?.contentView?.layer?.observe(\.cornerRadius, options: [.new]) { [weak self] _, change in
                guard change.newValue != 15 else { return }
                DispatchQueue.main.async { self?.applyCorners() }
            }
        }

        override func layout() {
            super.layout()
            applyCorners()
        }

        func applyCorners() {
            guard let window, let content = window.contentView else { return }
            if content.layer?.cornerRadius == 15, content.layer?.masksToBounds == true,
               !window.isOpaque, window.backgroundColor == .clear { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            content.wantsLayer = true
            content.layer?.cornerRadius = 15
            content.layer?.cornerCurve = .continuous
            content.layer?.masksToBounds = true
            window.invalidateShadow()
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ nsView: Anchor, context: Context) { nsView.applyCorners() }
}
