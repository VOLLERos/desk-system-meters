import AppKit
import SwiftUI

final class App: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = Model()
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    let pop = NSPopover()
    private var window: NSWindow?
    private var active: Meter?
    private var localMonitor: Any?
    private var outsideMonitor: Any?
    private var cells = [(Meter,NSRect)]()
    private var imageWidth: CGFloat = 0
    private var cadence = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        item.autosaveName = "system-instruments"
        if let button = item.button {
            button.target = self; button.action = #selector(clicked(_:))
            button.sendAction(on:[.leftMouseUp,.rightMouseUp])
            button.setAccessibilityLabel("系统仪表")
        }
        // The system hosts the status item in another process. Let its forwarded
        // button action decide whether this click closes or switches the meter.
        pop.behavior = .applicationDefined
        pop.delegate = self
        pop.animates = false
        model.changed = { [weak self] in self?.refresh() }
        let firstLaunch = model.shouldShowSettingsOnLaunch()
        refresh()
        if firstLaunch { showSettings() }
    }

    func applicationWillTerminate(_ note: Notification) { stopMonitoring(); model.save(wait:true) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    private func refresh() {
        if cadence != model.options.seconds {
            cadence = model.options.seconds
            model.start()
        }
        let visible = model.options.order.filter { !model.options.hidden.contains($0) }
        var readings = visible.map { m -> (Meter,String,String) in
            if m == .network, let s = model.sample {
                let t = model.network(s)
                return (m,"↑" + model.speed(t?.sendRate,net:true,compact:true),
                          "↓" + model.speed(t?.receiveRate,net:true,compact:true))
            }
            let label = m == .sensors && model.options.sensorReadout == .fan ? "RPM" : m.label
            return (m,label,model.value(m,model.sample))
        }
        if readings.isEmpty { readings = [(.cpu,"设置","仪表")] }
        if let target = model.alertMeter(in: visible), let index = readings.firstIndex(where: { $0.0 == target }) {
            readings[index].1 = "▲" + readings[index].1
        }
        let small = NSFont.monospacedDigitSystemFont(ofSize:8,weight:.medium)
        let large = NSFont.monospacedDigitSystemFont(ofSize:10,weight:.semibold)
        var frames = [(Meter,NSRect)](), x: CGFloat = 0
        let alertCell = visible.contains(.cpu) ? Meter.cpu : visible.first
        for (metric, _, _) in readings {
            // Size the slot for the format, including its possible alert marker,
            // before the first sample. Both drawing and hit-testing use these cells.
            var label = metric.label
            let widest: String
            switch metric {
            case .network:
                label = "↑1000M"
                widest = "↓1000M"
            case .sensors where model.options.sensorReadout == .fan:
                label = "RPM"
                widest = "20000"
            case .sensors: widest = model.options.fahrenheit ? "257°F" : "125°C"
            case .clock: widest = "23:59"
            default: widest = "100%"
            }
            if metric == alertCell { label = "▲" + label }
            let textWidth = max((label as NSString).size(withAttributes:[.font:small]).width,
                                (widest as NSString).size(withAttributes:[.font:large]).width)
            let width = max(25,ceil(textWidth) + 6)
            frames.append((metric,NSRect(x:x,y:0,width:width,height:22))); x += width
        }
        // Trim the outer half-gap of the first and last cell so the group sits
        // the same distance from its neighbours as other status items (~17 pt ink gap).
        let trim: CGFloat = 3
        frames = frames.map { ($0.0,$0.1.offsetBy(dx:-trim,dy:0)) }
        let width = x - trim*2
        cells = frames; imageWidth = width
        let image = NSImage(size:NSSize(width:width,height:22),flipped:false) { _ in
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
            for (index, cell) in frames.enumerated() {
                for (text,font,y) in [(readings[index].1,small,10.0),(readings[index].2,large,0.0)] {
                    (text as NSString).draw(in:NSRect(x:cell.1.minX,y:y,width:cell.1.width,height:12),
                                            withAttributes:[.font:font,.foregroundColor:NSColor.black,.paragraphStyle:paragraph])
                }
            }
            return true
        }
        image.isTemplate = true
        if item.length != width { item.length = width }
        item.button?.image = image
        item.button?.toolTip = readings.map { $0.0.title + " " + $0.2 }.joined(separator:" · ")
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showSettings(); return
        }
        guard !model.options.order.allSatisfy({ model.options.hidden.contains($0) }) else { showSettings(); return }
        // MenuBarAgent can forward a synthetic event at the button midpoint on macOS 27.
        // Resolve the physical click within the grouped readouts using the displayed frame.
        let pointer = NSEvent.mouseLocation
        let frame = sender.window?.convertToScreen(sender.convert(sender.bounds,to:nil))
        let localX = frame.flatMap { r in
            r.insetBy(dx:-2,dy:-3).contains(pointer) ? pointer.x - r.minX : nil
        } ?? NSApp.currentEvent.map { sender.convert($0.locationInWindow,from:nil).x } ?? sender.bounds.midX
        let offset = (sender.bounds.width - imageWidth)/2
        let meter = cells.first { localX-offset <= $0.1.maxX }?.0 ?? cells.last?.0 ?? .cpu
        if pop.isShown && active == meter { pop.close(); return }
        showPanel(meter)
    }

    func showPanel(_ meter: Meter) {
        guard let button = item.button else { return }
        // Re-anchor before changing size: a growing popover can otherwise cover
        // the next meter's hit area while still attached to the previous cell.
        if pop.isShown {
            guard active != meter else { return }
            pop.close()
        }
        let controller = NSHostingController(rootView:MeterPanel(model:model,meter:meter,
            select:{ [weak self] m in self?.showPanel(m) },settings:{ [weak self] in self?.showSettings() }))
        active = meter
        pop.contentViewController = controller
        pop.contentSize = controller.view.fittingSize
        let offset = (button.bounds.width - imageWidth)/2
        let cell = cells.first { $0.0 == meter }?.1.offsetBy(dx:offset,dy:0) ?? button.bounds
        pop.show(relativeTo:cell,of:button,preferredEdge:.minY)
        pop.contentViewController?.view.window?.makeKey()
    }

    func popoverDidShow(_ notification: Notification) {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
            self?.dismissOnOutsideClick(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [clicks, .keyDown]) { [weak self] event in
            if event.type == .keyDown {
                if event.keyCode == 53, self?.pop.isShown == true {
                    self?.pop.close()
                    return nil
                }
            } else {
                self?.dismissOnOutsideClick(event)
            }
            return event
        }
    }

    private func dismissOnOutsideClick(_ event: NSEvent) {
        guard let button = item.button, let window = button.window else { return }
        let point = NSEvent.mouseLocation
        let bar = window.convertToScreen(button.convert(button.bounds, to: nil))
        if bar.contains(point) { return }
        if let panel = pop.contentViewController?.view.window,
           event.window === panel || panel.frame.contains(point) { return }
        pop.close()
    }

    func popoverDidClose(_ notification: Notification) {
        stopMonitoring()
        active = nil
    }

    private func stopMonitoring() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor); self.outsideMonitor = nil }
    }

    private func showSettings() {
        pop.close()
        if window == nil {
            let view = SettingsView(model:model,openPanel:{ [weak self] m in self?.showPanel(m) })
            let w = NSWindow(contentViewController:NSHostingController(rootView:view))
            w.title = "系统仪表"; w.styleMask = [.titled,.closable,.miniaturizable]
            w.setContentSize(NSSize(width:818,height:628))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps:true)
        window?.makeKeyAndOrderFront(nil)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--sample" {
    guard args.count == 3, let n = Int(args[1]), (1...3600).contains(n),
          let seconds = Double(args[2]), (0.1...60).contains(seconds) else {
        fputs("usage: --sample COUNT INTERVAL_SECONDS\n",stderr); exit(2)
    }
    let reader = Sampler(), encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    for i in 0..<n {
        if i > 0 { Thread.sleep(forTimeInterval:seconds) }
        let sample = reader.read()
        let data = try encoder.encode(sample)
        FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
    }
} else {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.run()
}
