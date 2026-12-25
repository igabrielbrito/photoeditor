// Declarações mínimas do AppKit e dos outros frameworks que as telas usam,
// escritas à mão para este projeto (ver SwiftUI.swift).
@_exported import Dispatch
@_exported import Foundation

func none<T>() -> T { fatalError() }

// MARK: - O que o Foundation do Linux não tem

public struct Selector: Equatable, Hashable, Sendable, ExpressibleByStringLiteral { public init(_ name: String) {}; public init(stringLiteral value: String) {} }
@discardableResult public func autoreleasepool<R>(invoking body: () throws -> R) rethrows -> R { try body() }
public class UndoManager: NSObject {
    public var canUndo: Bool { false }
    public var canRedo: Bool { false }
    public func undo() {}
    public func redo() {}
    public var undoMenuItemTitle: String { "" }
    public var redoMenuItemTitle: String { "" }
}
public func CACurrentMediaTime() -> CFTimeInterval { 0 }
public typealias CFTimeInterval = Double

// MARK: - Core Graphics

public final class CGColor: @unchecked Sendable {}
public final class CGColorSpace: @unchecked Sendable { public init?(name: String) {}; public static let sRGB = "", displayP3 = "", extendedLinearDisplayP3 = "" }
public final class CGImage: @unchecked Sendable { public var width: Int { 0 }; public var height: Int { 0 }; public func cropping(to rect: CGRect) -> CGImage? { nil } }
public final class CGContext {
    public init?(_ url: CFURL, mediaBox: UnsafePointer<CGRect>?, _ info: [String: Any]?) {}
    public func beginPDFPage(_ info: [String: Any]?) {}
    public func endPDFPage() {}
    public func closePDF() {}
    public func translateBy(x: CGFloat, y: CGFloat) {}
    public func scaleBy(x: CGFloat, y: CGFloat) {}
    public func fill(_ rect: CGRect) {}
    public func setFillColor(_ color: CGColor) {}
}
public typealias CFURL = NSURL
public typealias CFString = NSString
public enum CGLineCap: Sendable { case butt, round, square }
public enum CGLineJoin: Sendable { case miter, round, bevel }
public final class CGEventSource { public enum StateID { case hidSystemState, combinedSessionState }; public init?(stateID: StateID) {} }
public enum CGEventType: Sendable { case mouseMoved, leftMouseDown, leftMouseUp, leftMouseDragged }
public enum CGMouseButton: Sendable { case left, right }
public enum CGScrollEventUnit: Sendable { case pixel, line }
public enum CGEventTapLocation: Sendable { case cghidEventTap, cgSessionEventTap }
public final class CGEvent {
    public init?(mouseEventSource: CGEventSource?, mouseType: CGEventType, mouseCursorPosition: CGPoint, mouseButton: CGMouseButton) {}
    public init?(source: CGEventSource?) {}
    public init?(scrollWheelEvent2Source source: CGEventSource?, units: CGScrollEventUnit, wheelCount: UInt32, wheel1: Int32, wheel2: Int32, wheel3: Int32) {}
    public var location: CGPoint = .zero
    public func post(tap: CGEventTapLocation) {}
}
public func CGWarpMouseCursorPosition(_ point: CGPoint) {}
public func AXIsProcessTrusted() -> Bool { true }

// MARK: - AppKit

public typealias NSRect = CGRect
public typealias NSSize = CGSize
public typealias NSPoint = CGPoint
@MainActor public var NSApp: NSApplication! { none() }

@MainActor open class NSResponder: NSObject {
    public override init() { super.init() }
    nonisolated public static let selectAll: Selector = "selectAll:"
    open var acceptsFirstResponder: Bool { false }
    open func scrollWheel(with event: NSEvent) {}
    open func keyDown(with event: NSEvent) {}
    open func mouseDown(with event: NSEvent) {}
    open func mouseDragged(with event: NSEvent) {}
    open func mouseUp(with event: NSEvent) {}
    open func mouseMoved(with event: NSEvent) {}
    open func mouseEntered(with event: NSEvent) {}
    open func mouseExited(with event: NSEvent) {}
    open var nextResponder: NSResponder?
    open var undoManager: UndoManager? { nil }
    open func tryToPerform(_ action: Selector, with object: Any?) -> Bool { false }
}
@MainActor open class NSApplication: NSResponder {
    public static var shared: NSApplication { none() }
    public var windows: [NSWindow] { [] }
    public var mainWindow: NSWindow? { nil }
    public var keyWindow: NSWindow? { nil }
    public var modalWindow: NSWindow? { nil }
    public var currentEvent: NSEvent? { nil }
    public var isActive: Bool { true }
    public var applicationIconImage: NSImage! { get { none() } set {} }
    public var appearance: NSAppearance?
    public var effectiveAppearance: NSAppearance { none() }
    public var dockTile: NSDockTile { none() }
    public weak var delegate: (any NSApplicationDelegate)?
    public func terminate(_ sender: Any?) {}
    public func activate() {}
    public func activate(ignoringOtherApps: Bool) {}
    public func hide(_ sender: Any?) {}
    public func sendEvent(_ event: NSEvent) {}
    @discardableResult public func sendAction(_ action: Selector, to target: Any?, from sender: Any?) -> Bool { true }
    public func reply(toApplicationShouldTerminate: Bool) {}
    public func setActivationPolicy(_ policy: ActivationPolicy) {}
    public enum ActivationPolicy { case regular, accessory, prohibited }
    public enum TerminateReply: Sendable { case terminateCancel, terminateNow, terminateLater }
    nonisolated public static let didBecomeActiveNotification = Notification.Name("a"), didResignActiveNotification = Notification.Name("b"), willTerminateNotification = Notification.Name("c")
}
@MainActor public final class NSDockTile { public var badgeLabel: String? }
@MainActor public protocol NSApplicationDelegate: NSObjectProtocol {
    func applicationWillFinishLaunching(_ notification: Notification)
    func applicationDidFinishLaunching(_ notification: Notification)
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply
    func applicationWillTerminate(_ notification: Notification)
}
extension NSApplicationDelegate {
    public func applicationWillFinishLaunching(_ notification: Notification) {}
    public func applicationDidFinishLaunching(_ notification: Notification) {}
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { true }
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }
    public func applicationWillTerminate(_ notification: Notification) {}
}
public struct NSUserInterfaceItemIdentifier: Hashable, Sendable { public var rawValue: String; public init(_ v: String) { rawValue = v }; public init(rawValue: String) { self.rawValue = rawValue } }
@MainActor open class NSToolbar: NSObject {
    public var visibleItems: [NSToolbarItem]? { nil }
    public var items: [NSToolbarItem] { [] }
}

@MainActor open class NSToolbarItem: NSObject {
    public struct Identifier: Hashable, RawRepresentable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
    }
    public var itemIdentifier: Identifier { Identifier("") }
    public var view: NSView?
}

@MainActor open class NSWindow: NSResponder {
    public var isVisible: Bool { true }
    public var isKeyWindow: Bool { true }
    public var isMainWindow: Bool { true }
    public var isMiniaturized: Bool { false }
    public var canBecomeMain: Bool { true }
    public var isSheet: Bool { false }
    public var frame: NSRect { .zero }
    public var minSize: NSSize = .zero
    public var contentMinSize: NSSize = .zero
    public var title = ""
    public var subtitle = ""
    public var identifier: NSUserInterfaceItemIdentifier?
    public var contentView: NSView?
    public var contentLayoutRect: NSRect { .zero }
    public var contentViewController: NSViewController?
    public var screen: NSScreen? { nil }
    public var windowNumber: Int { 0 }
    public var backingScaleFactor: CGFloat { 2 }
    public var attachedSheet: NSWindow? { nil }
    public var sheetParent: NSWindow? { nil }
    public var childWindows: [NSWindow]? { nil }
    public var toolbar: NSToolbar?
    public var inLiveResize: Bool { false }
    public class var didResizeNotification: NSNotification.Name { NSNotification.Name("NSWindowDidResizeNotification") }
    public var isOpaque = true
    public var backgroundColor: NSColor!
    public var isReleasedWhenClosed = false
    public var level: Level = .normal
    public struct Level: Sendable { public static let normal = Level(), floating = Level() }
    public var occlusionState: OcclusionState { [] }
    public struct OcclusionState: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let visible = OcclusionState(rawValue: 1) }
    public var mouseLocationOutsideOfEventStream: NSPoint { .zero }
    public func setFrame(_ frame: NSRect, display: Bool) {}
    public func setFrame(_ frame: NSRect, display: Bool, animate: Bool) {}
    public func setContentSize(_ size: NSSize) {}
    public func makeKeyAndOrderFront(_ sender: Any?) {}
    public func orderFrontRegardless() {}
    public func orderOut(_ sender: Any?) {}
    public func deminiaturize(_ sender: Any?) {}
    public func close() {}
    public func performClose(_ sender: Any?) {}
    public func center() {}
    public func endSheet(_ sheet: NSWindow) {}
    public func makeFirstResponder(_ responder: NSResponder?) -> Bool { true }
    public var firstResponder: NSResponder? { nil }
    public func convertToScreen(_ rect: NSRect) -> NSRect { rect }
    public func convertPoint(fromScreen point: NSPoint) -> NSPoint { point }
    public func displayIfNeeded() {}
    public func toggleFullScreen(_ sender: Any?) {}
    nonisolated public static let didChangeOcclusionStateNotification = Notification.Name("d"), willCloseNotification = Notification.Name("e")
}
public struct Method {}
public func class_getInstanceMethod(_ type: AnyClass?, _ name: Selector) -> Method? { nil }
public func method_exchangeImplementations(_ a: Method, _ b: Method) {}
public func NSSelectorFromString(_ name: String) -> Selector { none() }
public struct NSExceptionName: RawRepresentable, Sendable { public var rawValue: String; public init(rawValue: String) { self.rawValue = rawValue } }
public final class NSException { public var name: NSExceptionName { none() }; public var reason: String? { nil } }
public typealias objc_exception_preprocessor = (Any) -> Any
public func objc_setExceptionPreprocessor(_ fn: @escaping objc_exception_preprocessor) -> objc_exception_preprocessor { fn }
public func NSSetUncaughtExceptionHandler(_ handler: ((NSException) -> Void)?) {}
public struct Dl_info { public init() {}; public var dli_fname: UnsafePointer<CChar>! = nil, dli_sname: UnsafePointer<CChar>! = nil }
public func dladdr(_ address: UnsafeRawPointer!, _ info: UnsafeMutablePointer<Dl_info>!) -> Int32 { 0 }
public final class CFRunLoop {}
public final class CFRunLoopObserver {}
public struct CFRunLoopActivity: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let beforeTimers = CFRunLoopActivity(rawValue: 2) }
public struct CFRunLoopMode: Sendable { public static let commonModes = CFRunLoopMode() }
public func CFRunLoopObserverCreateWithHandler(_ allocator: AnyObject?, _ activities: UInt, _ repeats: Bool, _ order: Int, _ block: ((CFRunLoopObserver?, CFRunLoopActivity) -> Void)!) -> CFRunLoopObserver! { nil }
public func CFRunLoopAddObserver(_ loop: CFRunLoop!, _ observer: CFRunLoopObserver!, _ mode: CFRunLoopMode!) {}
public func CFRunLoopGetMain() -> CFRunLoop! { nil }

@MainActor open class NSView: NSResponder {
    public init(frame: NSRect) { super.init() }
    public override init() { super.init() }
    public required init?(coder: NSCoder) { super.init() }
    public var frame: NSRect = .zero
    public var bounds: NSRect = .zero
    public var visibleRect: NSRect { .zero }
    public var window: NSWindow? { nil }
    public var superview: NSView? { nil }
    public var subviews: [NSView] = []
    public var wantsLayer = false
    public var layer: CALayer?
    public var isHidden = false
    public var needsLayout = false
    public var needsUpdateConstraints = false
    public var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
    public var postsBoundsChangedNotifications = false
    public var postsFrameChangedNotifications = false
    nonisolated public static let boundsDidChangeNotification = Notification.Name("bounds")
    nonisolated public static let frameDidChangeNotification = Notification.Name("frame")
    open func setBoundsOrigin(_ origin: NSPoint) {}
    public var alphaValue: CGFloat = 1
    public var fittingSize: NSSize { .zero }
    public var intrinsicContentSize: NSSize { .zero }
    public var minimumWidth: CGFloat { 0 }
    public var constraints: [NSLayoutConstraint] { [] }
    open var isFlipped: Bool { false }
    open var mouseDownCanMoveWindow: Bool { false }
    open func hitTest(_ point: NSPoint) -> NSView? { nil }
    open func viewDidMoveToWindow() {}
    open func layout() {}
    open func updateTrackingAreas() {}
    open func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    open func makeBackingLayer() -> CALayer { CALayer() }
    public func addSubview(_ view: NSView) {}
    public func removeFromSuperview() {}
    public func addTrackingArea(_ area: NSTrackingArea) {}
    public func removeTrackingArea(_ area: NSTrackingArea) {}
    public var trackingAreas: [NSTrackingArea] { [] }
    public func convert(_ point: NSPoint, from view: NSView?) -> NSPoint { point }
    public func convert(_ point: NSPoint, to view: NSView?) -> NSPoint { point }
    public func convert(_ rect: NSRect, to view: NSView?) -> NSRect { rect }
    public func convert(_ rect: NSRect, from view: NSView?) -> NSRect { rect }
    public var enclosingScrollView: NSScrollView? { nil }
    public func bitmapImageRepForCachingDisplay(in rect: NSRect) -> NSBitmapImageRep? { nil }
    public func cacheDisplay(in rect: NSRect, to rep: NSBitmapImageRep) {}
    public func displayLink(target: Any, selector: Selector) -> CADisplayLink { CADisplayLink() }
    public func displayIfNeeded() {}
    public func layoutSubtreeIfNeeded() {}
    public func accessibilityLabel() -> String? { nil }
    public func scroll(_ point: NSPoint) {}
}
public final class NSTrackingArea { public struct Options: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let mouseMoved = Options(rawValue: 1), mouseEnteredAndExited = Options(rawValue: 2), activeInKeyWindow = Options(rawValue: 4), activeAlways = Options(rawValue: 8), inVisibleRect = Options(rawValue: 16) }; public init(rect: NSRect, options: Options, owner: Any?, userInfo: [AnyHashable: Any]? = nil) {} }
public final class NSLayoutConstraint { public enum Relation { case lessThanOrEqual, equal, greaterThanOrEqual }; public enum Attribute { case width, height }; public var constant: CGFloat = 0; public var relation: Relation { .equal }; public var firstAttribute: Attribute { .width }; public var secondItem: AnyObject? { nil }; public weak var firstItem: AnyObject? { nil }; public var isActive = true; public var priority: Priority = .required; public struct Priority: Equatable { public var rawValue: Float; public static let required = Priority(rawValue: 1000) } }
@MainActor open class NSViewController: NSResponder { public var view: NSView = none() }
@MainActor open class NSSplitViewController: NSViewController { public var splitViewItems: [NSSplitViewItem] = []; nonisolated public static let toggleSidebar: Selector = "toggleSidebar:" }
@MainActor public final class NSSplitViewItem: NSObject { public var minimumThickness: CGFloat = 0; public var maximumThickness: CGFloat = 0; public var isCollapsed = false; public var viewController: NSViewController { none() }; public var behavior: Behavior { .default }; public enum Behavior { case `default`, sidebar, contentList, inspector } }
@MainActor public protocol NSSplitViewDelegate: AnyObject {}
extension NSSplitViewController: NSSplitViewDelegate {}
@MainActor open class NSSplitView: NSView { public weak var delegate: (any NSSplitViewDelegate)?; public var arrangedSubviews: [NSView] { [] }; public var isVertical = true; public var dividerThickness: CGFloat { 1 }; public func setPosition(_ p: CGFloat, ofDividerAt i: Int) {} }
@MainActor open class NSClipView: NSView { public func scroll(to point: NSPoint) {}; public var documentVisibleRect: NSRect { .zero } }
@MainActor open class NSScrollView: NSView { public var contentView: NSClipView { get { none() } set {} }; public var documentView: NSView?; public var documentVisibleRect: NSRect { .zero }; public func reflectScrolledClipView(_ clip: NSClipView) {}; public var contentInsets: NSEdgeInsets { get { NSEdgeInsets() } set {} } }
public struct NSEdgeInsets: Sendable { public init() {}; public var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0 }
@MainActor open class NSVisualEffectView: NSView {}
public final class NSEvent: NSObject {
    public enum EventType: Sendable { case leftMouseDown, leftMouseUp, leftMouseDragged, rightMouseDown, mouseMoved, scrollWheel, keyDown, keyUp, flagsChanged, magnify, swipe, applicationDefined }
    public struct EventTypeMask: OptionSet, Sendable { public let rawValue: UInt64; public init(rawValue: UInt64) { self.rawValue = rawValue }; public static let scrollWheel = EventTypeMask(rawValue: 1), keyDown = EventTypeMask(rawValue: 2), leftMouseDown = EventTypeMask(rawValue: 4), leftMouseDragged = EventTypeMask(rawValue: 128), flagsChanged = EventTypeMask(rawValue: 8), mouseMoved = EventTypeMask(rawValue: 16), keyUp = EventTypeMask(rawValue: 32), leftMouseUp = EventTypeMask(rawValue: 64), any = EventTypeMask(rawValue: .max) }
    public struct ModifierFlags: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let command = ModifierFlags(rawValue: 1), shift = ModifierFlags(rawValue: 2), option = ModifierFlags(rawValue: 4), control = ModifierFlags(rawValue: 8), function = ModifierFlags(rawValue: 16), numericPad = ModifierFlags(rawValue: 32), capsLock = ModifierFlags(rawValue: 64), deviceIndependentFlagsMask = ModifierFlags(rawValue: 0xff) }
    public struct Phase: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let began = Phase(rawValue: 1), changed = Phase(rawValue: 2), ended = Phase(rawValue: 4), cancelled = Phase(rawValue: 8), mayBegin = Phase(rawValue: 16), stationary = Phase(rawValue: 32) }
    public enum EventSubtype: Int16, Sendable { case mouseEvent = 0, tabletPoint, tabletProximity, touch }
    public var type: EventType { .keyDown }
    public var subtype: EventSubtype { .mouseEvent }
    @MainActor public var window: NSWindow? { nil }
    public var windowNumber: Int { 0 }
    public var locationInWindow: NSPoint { .zero }
    public var modifierFlags: ModifierFlags { [] }
    @MainActor public static var modifierFlags: ModifierFlags { [] }
    @MainActor public static var mouseLocation: NSPoint { .zero }
    @MainActor public static var doubleClickInterval: TimeInterval { 0.5 }
    @MainActor public static var pressedMouseButtons: Int { 0 }
    public var characters: String? { nil }
    public var charactersIgnoringModifiers: String? { nil }
    public var keyCode: UInt16 { 0 }
    public var isARepeat: Bool { false }
    public var clickCount: Int { 1 }
    public var timestamp: TimeInterval { 0 }
    public var scrollingDeltaX: CGFloat { 0 }
    public var scrollingDeltaY: CGFloat { 0 }
    public var deltaX: CGFloat { 0 }
    public var deltaY: CGFloat { 0 }
    public var hasPreciseScrollingDeltas: Bool { true }
    public var isDirectionInvertedFromDevice: Bool { false }
    public var phase: Phase { [] }
    public var momentumPhase: Phase { [] }
    @MainActor public static func addLocalMonitorForEvents(matching mask: EventTypeMask, handler block: @escaping (NSEvent) -> NSEvent?) -> Any? { nil }
    @MainActor public static func removeMonitor(_ monitor: Any) {}
    @MainActor public static func keyEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags, timestamp: TimeInterval, windowNumber: Int, context: AnyObject?, characters: String, charactersIgnoringModifiers: String, isARepeat: Bool, keyCode: UInt16) -> NSEvent? { nil }
    @MainActor public static func mouseEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags, timestamp: TimeInterval, windowNumber: Int, context: AnyObject?, eventNumber: Int, clickCount: Int, pressure: Float) -> NSEvent? { nil }
}
public class NSImage: NSObject, @unchecked Sendable {
    public init?(contentsOf url: URL) {}
    public init(cgImage: CGImage, size: NSSize) {}
    public init(size: NSSize) {}
    public init?(named: String) {}
    public init?(systemSymbolName: String, accessibilityDescription: String?) {}
    public var size: NSSize = .zero
    public var isTemplate = false
    public var isValid: Bool { true }
    public static let applicationIconName = "NSApplicationIcon"
    @discardableResult public func setName(_ name: String?) -> Bool { true }
    public func cgImage(forProposedRect rect: UnsafeMutablePointer<NSRect>?, context: Any?, hints: [String: Any]?) -> CGImage? { nil }
}
public class NSBitmapImageRep: NSObject { public enum FileType { case png, jpeg }; public struct PropertyKey: Hashable { public static let compressionFactor = PropertyKey() }; public init(cgImage: CGImage) {}; public func representation(using type: FileType, properties: [PropertyKey: Any]) -> Data? { nil }; public var pixelsWide: Int { 0 }; public var pixelsHigh: Int { 0 } }
public final class NSColor: NSObject, @unchecked Sendable {
    public init(srgbRed: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {}
    public init(name: String?, dynamicProvider: @escaping (NSAppearance) -> NSColor) {}
    init(_: Void) {}
    public static let clear = NSColor(()), black = NSColor(()), white = NSColor(()), controlAccentColor = NSColor(()), windowBackgroundColor = NSColor(()), controlBackgroundColor = NSColor(()), labelColor = NSColor(()), secondaryLabelColor = NSColor(()), tertiaryLabelColor = NSColor(()), quaternaryLabelColor = NSColor(()), underPageBackgroundColor = NSColor(()), separatorColor = NSColor(()), textBackgroundColor = NSColor(()), systemGreen = NSColor(()), systemRed = NSColor(()), systemOrange = NSColor(()), systemBlue = NSColor(())
    public var cgColor: CGColor { none() }
    public func withAlphaComponent(_ a: CGFloat) -> NSColor { self }
}
public final class NSAppearance: NSObject, @unchecked Sendable { public struct Name: Hashable, Sendable { public static let aqua = Name(), darkAqua = Name(), accessibilityHighContrastAqua = Name() }; public init?(named: Name) {}; public func bestMatch(from names: [Name]) -> Name? { nil }; public var name: Name { .aqua } }
@MainActor public final class NSScreen: NSObject {
    public static var main: NSScreen? { nil }
    public static var screens: [NSScreen] { [] }
    public var frame: NSRect { .zero }
    public var visibleFrame: NSRect { .zero }
    public var backingScaleFactor: CGFloat { 2 }
    public var maximumFramesPerSecond: Int { 120 }
    public var maximumExtendedDynamicRangeColorComponentValue: CGFloat { 1 }
    public var maximumPotentialExtendedDynamicRangeColorComponentValue: CGFloat { 1 }
    public var localizedName: String { "" }
}
public final class NSSound: NSObject { public static func beep() {}; public init?(named: String) {}; @discardableResult public func play() -> Bool { true } }
public final class NSCursor: NSObject { public static let pointingHand = NSCursor(), arrow = NSCursor(), resizeLeftRight = NSCursor(), openHand = NSCursor(), closedHand = NSCursor(); public func push() {}; public static func pop() {}; public func set() {} }
@MainActor public final class NSHapticFeedbackManager { public enum FeedbackPattern { case generic, alignment, levelChange }; public enum PerformanceTime { case `default`, now, drawCompleted }; public static var defaultPerformer: NSHapticFeedbackPerformer { NSHapticFeedbackPerformer() } }
@MainActor public struct NSHapticFeedbackPerformer { public func perform(_ p: NSHapticFeedbackManager.FeedbackPattern, performanceTime: NSHapticFeedbackManager.PerformanceTime) {} }
public final class NSRunningApplication: NSObject, @unchecked Sendable {
    public static var current: NSRunningApplication { none() }
    public static func runningApplications(withBundleIdentifier id: String) -> [NSRunningApplication] { [] }
    public var isTerminated: Bool { false }
    public var launchDate: Date? { nil }
    public var bundleIdentifier: String? { nil }
    public var bundleURL: URL? { nil }
    public var processIdentifier: Int32 { 0 }
    public func terminate() -> Bool { true }
    public func activate() {}
}
public final class NSWorkspace: NSObject, @unchecked Sendable {
    public static let shared = NSWorkspace()
    public final class OpenConfiguration: NSObject, @unchecked Sendable { public var activates = true; public var createsNewApplicationInstance = false; public var arguments: [String] = [] }
    public var notificationCenter: NotificationCenter { .default }
    public var accessibilityDisplayShouldReduceMotion: Bool { false }
    public func urlForApplication(withBundleIdentifier: String) -> URL? { nil }
    public func urlsForApplications(withBundleIdentifier: String) -> [URL] { [] }
    public func openApplication(at url: URL, configuration: OpenConfiguration, completionHandler: (@Sendable (NSRunningApplication?, (any Error)?) -> Void)? = nil) {}
    public func open(_ urls: [URL], withApplicationAt url: URL, configuration: OpenConfiguration, completionHandler: (@Sendable (NSRunningApplication?, (any Error)?) -> Void)? = nil) {}
    @discardableResult public func open(_ url: URL) -> Bool { true }
    public func activateFileViewerSelecting(_ urls: [URL]) {}
    public func recycle(_ urls: [URL], completionHandler: (([URL: URL], (any Error)?) -> Void)? = nil) {}
    public func icon(forFile path: String) -> NSImage { none() }
    public static let didMountNotification = Notification.Name("m"), didUnmountNotification = Notification.Name("n"), didRenameVolumeNotification = Notification.Name("o"), didLaunchApplicationNotification = Notification.Name("p"), didTerminateApplicationNotification = Notification.Name("q"), applicationUserInfoKey = "k"
}
public final class NSPasteboard: NSObject { public static var general: NSPasteboard { NSPasteboard() }; public struct PasteboardType: Hashable, Sendable { public static let string = PasteboardType(), fileURL = PasteboardType() }; @discardableResult public func clearContents() -> Int { 0 }; @discardableResult public func setString(_ s: String, forType: PasteboardType) -> Bool { true }; @discardableResult public func writeObjects(_ o: [Any]) -> Bool { true } }
@MainActor public final class NSAlert: NSObject { public enum Style { case warning, informational, critical }; public var messageText = "", informativeText = ""; public var alertStyle: Style = .warning; @discardableResult public func addButton(withTitle: String) -> NSButton { none() }; public func runModal() -> NSApplication.ModalResponse { .OK }; public func beginSheetModal(for w: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil) {} }
extension NSObject { public var className: String { "" } }
extension NSApplication { public struct ModalResponse: Equatable, Sendable { public var rawValue: Int; public static let OK = ModalResponse(rawValue: 1), cancel = ModalResponse(rawValue: 0), alertFirstButtonReturn = ModalResponse(rawValue: 1000), alertSecondButtonReturn = ModalResponse(rawValue: 1001) } }
@MainActor open class NSButton: NSView { public var hasDestructiveAction = false; public var keyEquivalent = ""; public var title = "" }
@MainActor open class NSPanel: NSWindow {}
@MainActor open class NSText: NSView { public var string = ""; public var isEditable = true; public var isFieldEditor = false }
@MainActor open class NSTextView: NSText {}
@MainActor open class NSSavePanel: NSPanel { public var message: String! = ""; public var prompt: String! = ""; public var nameFieldStringValue = ""; public var allowedContentTypes: [UTType] = []; public var canCreateDirectories = true; public var directoryURL: URL?; public var url: URL? { nil }; public func runModal() -> NSApplication.ModalResponse { .OK } }
@MainActor public final class NSOpenPanel: NSSavePanel { public var canChooseDirectories = true, canChooseFiles = true, allowsMultipleSelection = false; public var urls: [URL] { [] } }

// MARK: - Quartz

open class CALayer: NSObject, @unchecked Sendable { public var backgroundColor: CGColor?; public var contentsScale: CGFloat = 1; public func render(in context: CGContext) {} }
public final class CADisplayLink: NSObject, @unchecked Sendable { public var timestamp: CFTimeInterval { 0 }; public var targetTimestamp: CFTimeInterval { 0 }; public var preferredFrameRateRange = CAFrameRateRange(minimum: 0, maximum: 0, preferred: 0); public func add(to loop: RunLoop, forMode: RunLoop.Mode) {}; public func invalidate() {} }
public struct CAFrameRateRange: Sendable { public init(minimum: Float, maximum: Float, preferred: Float) {} }

// MARK: - Tipos de arquivo

public struct UTType: Hashable, Sendable { public init?(filenameExtension: String) {}; init() {}; public static let folder = UTType(), image = UTType(), pdf = UTType(), zip = UTType(), fileURL = UTType(), jpeg = UTType(), commaSeparatedText = UTType(), plainText = UTType(); public var identifier: String { "" } }
