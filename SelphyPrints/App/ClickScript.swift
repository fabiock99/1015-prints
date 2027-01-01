#if DEBUG
import AppKit
import SelphyPrinting

/// For testing by hand of the machine: SELPHY_SCRIPT holds steps such as "click 400 300; double 400 300; drag 1 2 3 4; key 36; shot /tmp/a.png".
/// Points count from the top left of the window. The events go only to this app.
enum ClickScript {
    static weak var app: AppModel?
    private static var isFront = false

    static func runIfAsked() {
        guard ProcessInfo.processInfo.environment["SELPHY_DATA_DIR"] != nil, let script = ProcessInfo.processInfo.environment["SELPHY_SCRIPT"] else { return }
        // SELPHY_PACE: milliseconds between two steps, for long series of pictures.
        let pace = ProcessInfo.processInfo.environment["SELPHY_PACE"].flatMap(Int.init) ?? 700
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            // The app only believes it is in front: nobody's typing is interrupted.
            if let event = NSEvent.otherEvent(with: .appKitDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                                              subtype: Int16(NSEvent.EventSubtype.applicationActivated.rawValue), data1: 0, data2: 0) { NSApp.sendEvent(event) }
            NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.makeKey()
            try? await Task.sleep(for: .milliseconds(300))
            for step in script.split(separator: ";") {
                await run(step.split(separator: " ").map(String.init))
                try? await Task.sleep(for: .milliseconds(pace))
            }
            print("SCRIPT DONE"); fflush(stdout)
            NSApp.terminate(nil)
        }
    }

    private static func run(_ step: [String]) async {
        let windows = NSApp.windows.filter { $0.isVisible && $0.level == .normal && !($0 is NSPanel) }.sorted { $0.frame.width > $1.frame.width }
        // After "front" the settings are meant instead of the main window.
        guard let window = isFront ? windows.dropFirst().first ?? windows.first : windows.first else { return }
        let n = step.dropFirst().compactMap(Double.init)
        func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double, clicks: Int = 1) async {
            // The point may lie in a popover: the topmost window there gets the event.
            let screen = NSPoint(x: window.frame.minX + x, y: window.frame.maxY - y)
            let target = NSApp.windows.filter { $0 !== window && $0.isVisible && $0.frame.contains(screen) && ($0.parent != nil || $0.isSheet) }.first ?? window
            let point = target.convertPoint(fromScreen: screen)
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(event, atStart: false) }
            try? await Task.sleep(for: .milliseconds(40))
        }
        switch step.first {
        case "click": await send(.leftMouseDown, n[0], n[1]); await send(.leftMouseUp, n[0], n[1])
        case "double":
            for count in 1...2 { await send(.leftMouseDown, n[0], n[1], clicks: count); await send(.leftMouseUp, n[0], n[1], clicks: count) }
        case "drag":
            await send(.leftMouseDown, n[0], n[1])
            for i in 1...10 { await send(.leftMouseDragged, n[0] + (n[2] - n[0]) * Double(i) / 10, n[1] + (n[3] - n[1]) * Double(i) / 10) }
            await send(.leftMouseUp, n[2], n[3])
        case "slider":
            // The <n>th slider of the window gets a new value, as if it were moved: slider <n> <value>
            func all(_ view: NSView) -> [NSSlider] { ((view as? NSSlider).map { [$0] } ?? []) + view.subviews.flatMap(all) }
            let sliders = window.contentView.map(all) ?? []
            print("sliders \(sliders.count)")
            if n.count == 2, sliders.indices.contains(Int(n[0])) { let slider = sliders[Int(n[0])]; slider.doubleValue = n[1]; slider.sendAction(slider.action, to: slider.target) }
        case "sweep":
            // Shadow warmth from -100 to 100 in 1.5 seconds, as if its slider were dragged: macOS holds the app in this same state
            // while the mouse is down. Made-up mouse events do not move sliders.
            await withCheckedContinuation { done in
                RunLoop.main.perform {
                    MainActor.assumeIsolated {
                        for i in 0...90 { app?.open?.tuning.move(\.shadowWarmth, to: Double(i) / 45 - 1); RunLoop.main.run(mode: .eventTracking, before: .now + 0.016) }
                    }
                    done.resume()
                }
            }
        case "key":
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                let text = n[0] == 36 ? "\r" : n[0] == 53 ? "\u{1b}" : ""
                if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: (NSApp.keyWindow ?? window).windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(n[0])) { NSApp.postEvent(event, atStart: false) }
            }
        case "type":
            // Into whatever has the keyboard; _ stands for a space, | for a new line.
            for letter in step.dropFirst().joined(separator: " ") {
                let text = letter == "_" ? " " : letter == "|" ? "\r" : String(letter)
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: NSApp.keyWindow?.windowNumber ?? window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: letter == "|" ? 36 : 0) { NSApp.postEvent(event, atStart: false) }
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        case "size":
            // May be higher than the screen: one picture then shows everything that otherwise scrolls.
            let free: @convention(block) (NSWindow, NSRect, NSScreen?) -> NSRect = { _, frame, _ in frame }
            class_replaceMethod(type(of: window), #selector(NSWindow.constrainFrameRect(_:to:)), imp_implementationWithBlock(free), "{CGRect={CGPoint=dd}{CGSize=dd}}@:{CGRect={CGPoint=dd}{CGSize=dd}}@")
            window.setFrame(NSRect(x: 60, y: 60, width: n[0], height: n[1]), display: true); try? await Task.sleep(for: .milliseconds(400))
        case "scroll":
            // scroll <x> <y> <way>: down is positive.
            let place = CGPoint(x: window.frame.minX + n[0], y: (NSScreen.screens.first?.frame.height ?? 0) - window.frame.maxY + n[1])
            if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-n[2]), wheel2: 0, wheel3: 0) {
                event.location = place
                if let event = NSEvent(cgEvent: event) { window.sendEvent(event) }
            }
        case "hover":
            // Straight to the views that follow the mouse: only a real mouse makes macOS tell them.
            func trackers(_ view: NSView) -> [NSView] { (view.trackingAreas.contains { $0.owner === view && $0.options.contains(.mouseMoved) } ? [view] : []) + view.subviews.flatMap(trackers) }
            let place = NSPoint(x: n[0], y: window.frame.height - n[1])
            for view in window.contentView.map(trackers) ?? [] where view.bounds.contains(view.convert(place, from: nil)) && "\(type(of: view))".contains("Tracker") {
                if let event = NSEvent.mouseEvent(with: .mouseMoved, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { view.mouseMoved(with: event); print("hover \(type(of: view)) \(view.convert(place, from: nil)) \(view.bounds.size)") }
            }
        case "front": isFront.toggle()
        case "wait": try? await Task.sleep(for: .seconds(n[0]))
        case "menu":
            // menu <title of the menu entry>, _ stands for a space.
            let title = step.dropFirst().joined(separator: " ").replacingOccurrences(of: "_", with: " ")
            if !(NSApp.mainMenu?.items ?? []).compactMap(\.submenu).contains(where: { $0.items.contains { $0.title == title } }) { print("menu fehlt: \(title), App-Menü: \(NSApp.mainMenu?.items.first?.submenu?.items.map(\.title) ?? [])") }
            for menu in (NSApp.mainMenu?.items ?? []).compactMap(\.submenu) {
                menu.update()
                if let index = menu.items.firstIndex(where: { $0.title == title }) { print("menu \(title) an=\(menu.items[index].isEnabled)"); menu.performActionForItem(at: index) }
            }
        case "fault": if let fault = SimulatedPrinter.Fault(rawValue: step[1]) { await app?.printer.provoke(fault) }
        case "undo": NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
        case "files":
            // As if files were dropped there from the Finder: files <x> <y> <path> ...
            let place = window.contentView.map { NSPoint(x: n[0], y: n[1] - ($0.bounds.height - $0.safeAreaRect.height)) } ?? .zero
            app?.open?.add(step.dropFirst(3).map { URL(filePath: $0) }, slot: app?.open?.slot(at: place))
            try? await Task.sleep(for: .seconds(1))
        case "popover":
            // The small window in front of the main one, drawn by the app itself: screencapture refuses these.
            let front = NSApp.windows.filter { $0 !== window && $0.isVisible && $0.frame.width > 100 }
            print("popover \(front.map { "\(type(of: $0)) \($0.frame)" })")
            if let view = front.first?.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: picture)
                try? picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: step[1]))
            }
        case "shot", "shotfront":
            // shotfront: the settings instead of the main window.
            let target = step[0] == "shot" ? window : NSApp.windows.first { $0 !== window && $0.isVisible && $0.frame.width > 100 } ?? window
            // Refused now and then, for instance while a popover closes.
            for _ in 1...4 {
                let shot = Process(); shot.executableURL = URL(filePath: "/usr/sbin/screencapture")
                shot.arguments = ["-x", "-o", "-l\(target.windowNumber)", step[1]]
                await withCheckedContinuation { done in
                    shot.terminationHandler = { _ in done.resume() }
                    do { try shot.run() } catch { shot.terminationHandler = nil; done.resume() }
                }
                print("shot \(shot.terminationStatus) aktiv=\(NSApp.isActive) key=\(window.isKeyWindow)")
                if shot.terminationStatus == 0 { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
        default: print("unbekannt: \(step)")
        }
    }
}
#endif
