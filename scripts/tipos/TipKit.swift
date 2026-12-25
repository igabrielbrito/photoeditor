// Declarações mínimas do TipKit (ver SwiftUI.swift).
@_exported import SwiftUI

func none<T>() -> T { fatalError() }

public protocol Tip: Identifiable, Sendable {
    var title: Text { get }
    var message: Text? { get }
    var image: Image? { get }
    var options: [any TipOption] { get }
    var actions: [Tips.Action] { get }
    var rules: [Tips.Rule] { get }
}
public protocol TipOption {}
extension Tip {
    public var id: String { "" }
    public var message: Text? { nil }
    public var image: Image? { nil }
    public var options: [any TipOption] { [] }
    public var actions: [Tips.Action] { [] }
    public var rules: [Tips.Rule] { [] }
    public func invalidate(reason: Tips.InvalidationReason) {}
}
public enum Tips {
    public struct Action: Identifiable, Sendable { public var id: String { "" } }
    public struct Rule: Sendable {}
    public enum InvalidationReason: Sendable { case actionPerformed, displayCountExceeded, tipClosed }
    public struct MaxDisplayCount: TipOption { public init(_ n: Int) {} }
    public struct IgnoresDisplayFrequency: TipOption { public init(_ on: Bool) {} }
    public struct ConfigurationOption: Sendable {
        public static func displayFrequency(_ f: DisplayFrequency) -> ConfigurationOption { none() }
        public static func datastoreLocation(_ d: DatastoreLocation) -> ConfigurationOption { none() }
        public struct DisplayFrequency: Sendable { public static let immediate = DisplayFrequency(), daily = DisplayFrequency(), hourly = DisplayFrequency(), weekly = DisplayFrequency() }
        public struct DatastoreLocation: Sendable { public static let applicationDefault = DatastoreLocation(); public static func url(_ u: URL) -> DatastoreLocation { DatastoreLocation() } }
    }
    public static func configure(_ options: [ConfigurationOption] = []) throws {}
    public static func showAllTipsForTesting() {}
    public static func hideAllTipsForTesting() {}
}
public struct TipView<Content: Tip>: _Leaf { public init(_ tip: Content?, arrowEdge: Edge? = nil) {} }
extension View {
    public func popoverTip<Content: Tip>(_ tip: Content?, arrowEdge: Edge = .top) -> some View { _Modified() }
    public func tipBackground<S: ShapeStyle>(_ style: S) -> some View { _Modified() }
}
