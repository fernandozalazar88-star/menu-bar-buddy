import SwiftUI
import AppKit
import IOKit
import Foundation

// MARK: - Model

@MainActor
final class BuddyModel: ObservableObject {
    @Published var now = Date()
    @Published var batteryPercent: Int? = nil
    @Published var batteryStatus: String = "Battery unavailable"
    @Published var batteryTimeRemainingMinutes: Int? = nil
    @Published var isCharging: Bool = false
    @Published var storageTotalBytes: UInt64? = nil
    @Published var storageFreeBytes: UInt64? = nil
    @Published var ramTotalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    @Published var ramAvailableBytes: UInt64? = nil
    @Published var uptimeSeconds: TimeInterval = ProcessInfo.processInfo.systemUptime

    private var timer: Timer?
    private var secondsSinceRefresh = 0
    /// System information (battery / storage / RAM / uptime) is re-read
    /// every 30 seconds. The clock ticks every second so the displayed
    /// time stays current between full refreshes.
    static let systemRefreshInterval = 30

    init() {
        refreshAll()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    func tick() {
        now = Date()
        secondsSinceRefresh += 1
        if secondsSinceRefresh >= Self.systemRefreshInterval {
            refreshAll()
        }
    }

    func refreshAll() {
        secondsSinceRefresh = 0
        now = Date()
        uptimeSeconds = ProcessInfo.processInfo.systemUptime
        ramTotalBytes = ProcessInfo.processInfo.physicalMemory
        readBattery()
        readStorage()
        readRAM()
    }

    // MARK: Battery via IOKit AppleSmartBattery

    private func readBattery() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else {
            batteryPercent = nil
            batteryStatus = "Battery unavailable"
            batteryTimeRemainingMinutes = nil
            isCharging = false
            return
        }
        defer { IOObjectRelease(service) }

        var properties: Unmanaged<CFMutableDictionary>?
        let result = IORegistryEntryCreateCFProperties(service, &properties, nil, 0)
        guard result == kIOReturnSuccess,
              let props = properties?.takeRetainedValue() as? [String: Any] else {
            batteryPercent = nil
            batteryStatus = "Battery unavailable"
            batteryTimeRemainingMinutes = nil
            isCharging = false
            return
        }

        func intValue(_ key: String) -> Int? {
            if let number = props[key] as? NSNumber { return number.intValue }
            if let value = props[key] as? Int { return value }
            return nil
        }
        func boolValue(_ key: String) -> Bool {
            if let value = props[key] as? Bool { return value }
            if let number = props[key] as? NSNumber { return number.boolValue }
            return false
        }

        let externalConnected = boolValue("ExternalConnected")
        let fullyCharged = boolValue("FullyCharged")
        let charging = boolValue("IsCharging")
        isCharging = charging

        if let current = intValue("CurrentCapacity") {
            let maxCapacity = intValue("MaxCapacity") ?? 100
            if maxCapacity > 0 {
                let percent = current * 100 / maxCapacity
                batteryPercent = min(100, max(0, percent))
            } else {
                batteryPercent = nil
            }
        } else {
            batteryPercent = nil
        }

        if fullyCharged {
            batteryStatus = "Fully charged"
        } else if charging {
            batteryStatus = "Charging"
        } else if externalConnected {
            batteryStatus = "Plugged in"
        } else {
            batteryStatus = "On battery"
        }

        // Time remaining: only when the system reliably provides it.
        // 65535 is Apple's "unknown / unlimited" sentinel — never show it.
        var minutes: Int? = nil
        if charging {
            if let avg = intValue("AvgTimeToFull"), avg > 0, avg < 65535 {
                minutes = avg
            }
        } else if !externalConnected {
            if let remaining = intValue("TimeRemaining"), remaining > 0, remaining < 65535 {
                minutes = remaining
            } else if let avg = intValue("AvgTimeToEmpty"), avg > 0, avg < 65535 {
                minutes = avg
            }
        }
        batteryTimeRemainingMinutes = minutes
    }

    // MARK: Storage

    private func readStorage() {
        let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        storageTotalBytes = (attrs?[.systemSize] as? NSNumber)?.uint64Value
        storageFreeBytes = (attrs?[.systemFreeSize] as? NSNumber)?.uint64Value
    }

    // MARK: RAM available via host_statistics64

    private func readRAM() {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &vmStats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPointer in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            ramAvailableBytes = nil
            return
        }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            ramAvailableBytes = nil
            return
        }
        // Available ≈ free + inactive + speculative pages.
        let availablePages = UInt64(vmStats.free_count) + UInt64(vmStats.inactive_count) + UInt64(vmStats.speculative_count)
        ramAvailableBytes = availablePages * UInt64(pageSize)
    }

    // MARK: Formatted helpers

    var batterySymbol: String {
        guard let percent = batteryPercent else { return "battery.0.slashes" }
        switch percent {
        case 90...100: return "battery.100"
        case 63..<90: return "battery.75"
        case 38..<63: return "battery.50"
        case 13..<38: return "battery.25"
        default: return "battery.0"
        }
    }

    var batteryPercentText: String {
        if let percent = batteryPercent { return "\(percent)%" }
        return "--"
    }

    var uptimeText: String {
        let total = Int(uptimeSeconds)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }

    var timeRemainingText: String? {
        guard let minutes = batteryTimeRemainingMinutes else { return nil }
        if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes)m"
    }
}

func formatBytes(_ bytes: UInt64?) -> String {
    guard let bytes = bytes else { return "--" }
    return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)
}

// MARK: - Dashboard content (shared by popover and window)

struct DashboardView: View {
    @ObservedObject var model: BuddyModel
    var showDashboardButton: Bool = true

    @Environment(\.openWindow) private var openWindow

    private var dateText: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return formatter.string(from: model.now)
    }

    private var largeTimeText: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        return formatter.string(from: model.now)
    }

    private var batteryTint: Color {
        guard let percent = model.batteryPercent else { return .gray }
        if percent >= 50 { return .green }
        if percent >= 20 { return .orange }
        return .red
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Title
            HStack(spacing: 8) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .font(.system(size: 18))
                    .foregroundStyle(.tint)
                Text("Menu Bar Buddy")
                    .font(.system(size: 17, weight: .bold))
            }

            // Large date + time
            VStack(alignment: .leading, spacing: 2) {
                Text(dateText)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text(largeTimeText)
                    .font(.system(size: 30, weight: .bold))
                    .monospacedDigit()
            }

            Divider()

            // Battery
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: model.batterySymbol)
                        .font(.system(size: 24))
                        .foregroundStyle(batteryTint)
                    Text(model.batteryPercentText)
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                    if model.isCharging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.yellow)
                    }
                    Spacer()
                    Text(model.batteryStatus)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.15))
                        .clipShape(Capsule())
                }
                if let percent = model.batteryPercent {
                    ProgressView(value: Double(percent), total: 100)
                        .tint(batteryTint)
                }
                if let remaining = model.timeRemainingText {
                    detailRow(icon: "clock", label: "Time remaining", value: remaining)
                }
            }
            .cardStyle()

            // Storage
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle(icon: "internaldrive", text: "Storage")
                detailRow(icon: nil, label: "Total", value: formatBytes(model.storageTotalBytes))
                detailRow(icon: nil, label: "Free", value: formatBytes(model.storageFreeBytes))
            }
            .cardStyle()

            // RAM + uptime
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle(icon: "memorychip", text: "Memory & Uptime")
                detailRow(icon: nil, label: "Total RAM", value: formatBytes(model.ramTotalBytes))
                detailRow(icon: nil, label: "Available", value: model.ramAvailableBytes.map { formatBytes($0) } ?? "Available unavailable")
                detailRow(icon: nil, label: "Uptime", value: model.uptimeText)
            }
            .cardStyle()

            // Buttons
            HStack(spacing: 10) {
                Button {
                    model.refreshAll()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)

                if showDashboardButton {
                    Button {
                        NSApp.setActivationPolicy(.regular)
                        NSApp.activate(ignoringOtherApps: true)
                        openWindow(id: "dashboard")
                    } label: {
                        Label("Show Dashboard", systemImage: "window.on.rectangle")
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Label("Quit", systemImage: "power")
                }
                .buttonStyle(.bordered)
                .tint(.red)
            }
        }
        .padding(16)
        .onAppear {
            model.refreshAll()
        }
    }

    private func sectionTitle(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 13, weight: .semibold))
    }

    private func detailRow(icon: String?, label: String, value: String) -> some View {
        HStack(spacing: 6) {
            if let icon = icon {
                Image(systemName: icon)
                    .foregroundStyle(.secondary)
            }
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .fontWeight(.medium)
                .monospacedDigit()
        }
        .font(.system(size: 13))
    }
}

private extension View {
    func cardStyle() -> some View {
        self
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
            )
    }
}

// MARK: - Window scene content

struct DashboardWindowView: View {
    @ObservedObject var model: BuddyModel

    var body: some View {
        DashboardView(model: model, showDashboardButton: false)
            .frame(minWidth: 380, minHeight: 540)
            .onDisappear {
                // Window closed: go back to menu-bar-only (no Dock icon).
                NSApp.setActivationPolicy(.accessory)
            }
    }
}

// MARK: - App

@main
struct MenuBarBuddyApp: App {
    @StateObject private var model = BuddyModel()
    @Environment(\.openWindow) private var openWindow
    @State private var didAutoOpenDashboard = false

    var body: some Scene {
        MenuBarExtra {
            DashboardView(model: model, showDashboardButton: true)
                .frame(width: 350)
        } label: {
            // Single compact text label: battery % + short time.
            // A wider icon+text label does not fit between the notch
            // and the system status icons on this crowded menu bar,
            // and macOS then hides the item entirely.
            Text("\(model.batteryPercentText) \(shortTimeText)")
                .monospacedDigit()
                .task {
                    // Testability: `open MenuBarBuddy.app --args --show-dashboard`
                    // opens the dashboard window directly. Normal launches
                    // (no argument) stay menu-bar-only.
                    guard !didAutoOpenDashboard,
                          ProcessInfo.processInfo.arguments.contains("--show-dashboard") else { return }
                    didAutoOpenDashboard = true
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "dashboard")
                }
        }
        .menuBarExtraStyle(.window)

        Window("Menu Bar Buddy", id: "dashboard") {
            DashboardWindowView(model: model)
        }
        .windowResizability(.contentMinSize)
    }

    private var shortTimeText: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: model.now)
    }
}
