// Declarações mínimas do SwiftUI, escritas à mão para este projeto: só os nomes
// e os tipos que o app usa, sem nada por dentro. Servem para o compilador do
// Linux conferir as telas antes de o GitHub ter um Mac livre
// (`scripts/confere_tipos.sh`). Não fazem parte do app.
@_exported import AppKit
@_exported import Foundation
@_exported import Observation
@_exported import UniformTypeIdentifiers

func none<T>() -> T { fatalError() }

// MARK: - View

@MainActor @preconcurrency public protocol View {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
}

extension Never: View { public var body: Never { return fatalError() } }
extension Optional: View where Wrapped: View { public var body: Never { return fatalError() } }

@resultBuilder public enum ViewBuilder {
    public static func buildExpression<Content: View>(_ content: Content) -> Content { content }
    public static func buildBlock() -> EmptyView { EmptyView() }
    public static func buildBlock<Content: View>(_ content: Content) -> Content { content }
    public static func buildBlock<each Content: View>(_ content: repeat each Content) -> TupleView<(repeat each Content)> { none() }
    public static func buildIf<Content: View>(_ content: Content?) -> Content? { content }
    public static func buildEither<A: View, B: View>(first: A) -> _ConditionalContent<A, B> { none() }
    public static func buildEither<A: View, B: View>(second: B) -> _ConditionalContent<A, B> { none() }
    public static func buildLimitedAvailability<Content: View>(_ content: Content) -> AnyView { none() }
}

public protocol _Leaf: View where Body == Never {}
extension _Leaf { public var body: Never { return fatalError() } }

public struct EmptyView: _Leaf { public init() {} }
public struct TupleView<T>: _Leaf {}
public struct _ConditionalContent<A, B> {}
extension _ConditionalContent: View where A: View, B: View { public var body: Never { return fatalError() } }
public struct AnyView: _Leaf { public init<V: View>(_ view: V) {} }
public struct Group<Content> {}
extension Group: View where Content: View {
    public init(@ViewBuilder content: () -> Content) { fatalError() }
    public var body: Never { return fatalError() }
}

@MainActor @preconcurrency public protocol ViewModifier {
    associatedtype Body: View
    typealias Content = _ViewModifier_Content<Self>
    @ViewBuilder func body(content: Content) -> Body
}
public struct _ViewModifier_Content<M>: _Leaf {}

// MARK: - Textos

/// Os avisos ("deprecated") dizem a `scripts/textos.sh` quais textos o SwiftUI
/// procura no catálogo, e com que formato para cada valor.
public struct LocalizedStringKey: Equatable, ExpressibleByStringInterpolation, Sendable {
    public init(_ value: String) {}
    @available(*, deprecated, message: "TEXTO") public init(stringLiteral value: String) {}
    @available(*, deprecated, message: "TEXTO") public init(stringInterpolation: StringInterpolation) {}
    public struct StringInterpolation: StringInterpolationProtocol {
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) {}
        @available(*, deprecated, message: "VALOR %@") public mutating func appendInterpolation(_ string: String) {}
        @available(*, deprecated, message: "VALOR %lld") public mutating func appendInterpolation(_ int: Int) {}
        @available(*, deprecated, message: "VALOR %lld") public mutating func appendInterpolation(_ int: Int64) {}
        @available(*, deprecated, message: "VALOR %lf") public mutating func appendInterpolation(_ double: Double) {}
        @available(*, deprecated, message: "VALOR %f") public mutating func appendInterpolation(_ float: Float) {}
        @available(*, deprecated, message: "VALOR %@") public mutating func appendInterpolation(_ text: Text) {}
        @available(*, deprecated, message: "VALOR %@") public mutating func appendInterpolation(_ image: Image) {}
    }
}

public struct Text: _Leaf, Equatable {
    public init(_ key: LocalizedStringKey, tableName: String? = nil, bundle: Bundle? = nil, comment: StaticString? = nil) {}
    public init(verbatim content: String) {}
    @_disfavoredOverload public init<S: StringProtocol>(_ content: S) {}
    // Um texto entre aspas é sempre o traduzido, como no SwiftUI de verdade.
    @_disfavoredOverload public init(_ content: AttributedString) {}
    public init(_ date: Date, style: DateStyle) {}
    public init(_ image: Image) {}
    public struct DateStyle: Sendable { public static let time = DateStyle(), date = DateStyle(), relative = DateStyle(), timer = DateStyle(), offset = DateStyle() }
    public enum TruncationMode: Sendable { case head, tail, middle }
    public enum Case: Sendable { case uppercase, lowercase }
    public static func + (lhs: Text, rhs: Text) -> Text { lhs }
    public func font(_ font: Font?) -> Text { self }
    public func fontWeight(_ weight: Font.Weight?) -> Text { self }
    public func fontDesign(_ design: Font.Design?) -> Text { self }
    public func bold() -> Text { self }
    public func italic() -> Text { self }
    public func strikethrough(_ on: Bool = true) -> Text { self }
    public func monospacedDigit() -> Text { self }
    public func kerning(_ value: CGFloat) -> Text { self }
    public func tracking(_ value: CGFloat) -> Text { self }
    public func baselineOffset(_ value: CGFloat) -> Text { self }
    public func foregroundStyle<S: ShapeStyle>(_ style: S) -> Text { self }
    public func foregroundColor(_ color: Color?) -> Text { self }
}

public struct Font: Hashable, Sendable {
    public static let largeTitle = Font(), title = Font(), title2 = Font(), title3 = Font(), headline = Font(), subheadline = Font()
    public static let body = Font(), callout = Font(), footnote = Font(), caption = Font(), caption2 = Font()
    public struct Weight: Hashable, Sendable {
        public static let ultraLight = Weight(), thin = Weight(), light = Weight(), regular = Weight(), medium = Weight()
        public static let semibold = Weight(), bold = Weight(), heavy = Weight(), black = Weight()
    }
    public enum Design: Hashable, Sendable { case `default`, serif, rounded, monospaced }
    public enum TextStyle: Hashable, Sendable { case largeTitle, title, title2, title3, headline, subheadline, body, callout, footnote, caption, caption2 }
    public static func system(size: CGFloat, weight: Weight? = nil, design: Design? = nil) -> Font { Font() }
    public static func system(_ style: TextStyle, design: Design? = nil, weight: Weight? = nil) -> Font { Font() }
    public func weight(_ weight: Weight) -> Font { self }
    public func monospacedDigit() -> Font { self }
    public func monospaced() -> Font { self }
    public func bold() -> Font { self }
    public func italic() -> Font { self }
}

// MARK: - Estilos e formas

public protocol ShapeStyle: Sendable {}
public struct Color: ShapeStyle, _Leaf, Hashable, Sendable {
    public enum RGBColorSpace: Sendable { case sRGB, sRGBLinear, displayP3 }
    public init(_ space: RGBColorSpace = .sRGB, red: Double, green: Double, blue: Double, opacity: Double = 1) {}
    public init(_ space: RGBColorSpace = .sRGB, white: Double, opacity: Double = 1) {}
    public init(hue: Double, saturation: Double, brightness: Double, opacity: Double = 1) {}
    public init(nsColor: NSColor) {}
    public init(cgColor: CGColor) {}
    public init(_ name: String, bundle: Bundle? = nil) {}
    init() {}
    public static let red = Color(), orange = Color(), yellow = Color(), green = Color(), mint = Color(), teal = Color(), cyan = Color()
    public static let blue = Color(), indigo = Color(), purple = Color(), pink = Color(), brown = Color(), white = Color(), gray = Color()
    public static let black = Color(), clear = Color(), primary = Color(), secondary = Color(), accentColor = Color()
    public func opacity(_ opacity: Double) -> Color { self }
    public func mix(with other: Color, by fraction: Double) -> Color { self }
    public var gradient: AnyGradient { none() }
}
public struct AnyGradient: ShapeStyle {}
public struct TintShapeStyle: ShapeStyle { public func opacity(_ value: Double) -> some ShapeStyle { self } }
public struct FillShapeStyle: ShapeStyle {}
public struct BackgroundStyle: ShapeStyle {}
public struct SeparatorShapeStyle: ShapeStyle {}
public struct SelectionShapeStyle: ShapeStyle {}
public struct WindowBackgroundShapeStyle: ShapeStyle {}
public struct PlaceholderTextShapeStyle: ShapeStyle {}
public struct Material: ShapeStyle {}
public struct HierarchicalShapeStyle: ShapeStyle {
    public static let primary = HierarchicalShapeStyle(), secondary = HierarchicalShapeStyle(), tertiary = HierarchicalShapeStyle()
    public static let quaternary = HierarchicalShapeStyle(), quinary = HierarchicalShapeStyle()
}
public struct AnyShapeStyle: ShapeStyle { public init<S: ShapeStyle>(_ style: S) {} }
public struct OpacityStyle: ShapeStyle {}

extension ShapeStyle {
    public func opacity(_ opacity: Double) -> some ShapeStyle { OpacityStyle() }
    public var primary: some ShapeStyle { OpacityStyle() }
    public var secondary: some ShapeStyle { OpacityStyle() }
    public var tertiary: some ShapeStyle { OpacityStyle() }
    public var quaternary: some ShapeStyle { OpacityStyle() }
    public var quinary: some ShapeStyle { OpacityStyle() }
}
extension ShapeStyle where Self == Color {
    public static var red: Color { none() }
    public static var orange: Color { none() }
    public static var yellow: Color { none() }
    public static var green: Color { none() }
    public static var mint: Color { none() }
    public static var teal: Color { none() }
    public static var cyan: Color { none() }
    public static var blue: Color { none() }
    public static var indigo: Color { none() }
    public static var purple: Color { none() }
    public static var pink: Color { none() }
    public static var brown: Color { none() }
    public static var white: Color { none() }
    public static var gray: Color { none() }
    public static var black: Color { none() }
    public static var clear: Color { none() }
}
extension ShapeStyle where Self == HierarchicalShapeStyle {
    public static var primary: HierarchicalShapeStyle { none() }
    public static var secondary: HierarchicalShapeStyle { none() }
    public static var tertiary: HierarchicalShapeStyle { none() }
    public static var quaternary: HierarchicalShapeStyle { none() }
    public static var quinary: HierarchicalShapeStyle { none() }
}
extension ShapeStyle where Self == TintShapeStyle { public static var tint: TintShapeStyle { none() } }
extension ShapeStyle where Self == FillShapeStyle { public static var fill: FillShapeStyle { none() } }
extension ShapeStyle where Self == BackgroundStyle { public static var background: BackgroundStyle { none() } }
extension ShapeStyle where Self == SeparatorShapeStyle { public static var separator: SeparatorShapeStyle { none() } }
extension ShapeStyle where Self == SelectionShapeStyle { public static var selection: SelectionShapeStyle { none() } }
extension ShapeStyle where Self == WindowBackgroundShapeStyle { public static var windowBackground: WindowBackgroundShapeStyle { none() } }
extension ShapeStyle where Self == Material {
    public static var ultraThinMaterial: Material { none() }
    public static var thinMaterial: Material { none() }
    public static var regularMaterial: Material { none() }
    public static var thickMaterial: Material { none() }
    public static var bar: Material { none() }
}

public struct Gradient: ShapeStyle, Hashable {
    public struct Stop: Hashable, Sendable { public init(color: Color, location: CGFloat) {} }
    public init(colors: [Color]) {}
    public init(stops: [Stop]) {}
}
public struct LinearGradient: ShapeStyle, _Leaf {
    public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {}
    public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) {}
    public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) {}
}
public struct RadialGradient: ShapeStyle, _Leaf {
    public init(colors: [Color], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) {}
}
extension ShapeStyle where Self == LinearGradient {
    public static func linearGradient(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient { none() }
}
public struct UnitPoint: Hashable, Sendable {
    public var x: CGFloat = 0, y: CGFloat = 0
    public init(x: CGFloat, y: CGFloat) {}
    init() {}
    public static let zero = UnitPoint(), center = UnitPoint(), leading = UnitPoint(), trailing = UnitPoint(), top = UnitPoint(), bottom = UnitPoint()
    public static let topLeading = UnitPoint(), topTrailing = UnitPoint(), bottomLeading = UnitPoint(), bottomTrailing = UnitPoint()
}

public protocol Shape: Sendable, _Leaf {
    nonisolated func path(in rect: CGRect) -> Path
}
public protocol InsettableShape: Shape { associatedtype InsetShape: InsettableShape; nonisolated func inset(by amount: CGFloat) -> InsetShape }
extension Shape {
    nonisolated public func path(in rect: CGRect) -> Path { Path() }
    public func fill<S: ShapeStyle>(_ style: S = .foreground, style fill: FillStyle = FillStyle()) -> _ShapeView { none() }
    public func stroke<S: ShapeStyle>(_ style: S, lineWidth: CGFloat = 1, antialiased: Bool = true) -> _ShapeView { none() }
    public func stroke<S: ShapeStyle>(_ style: S, style stroke: StrokeStyle) -> _ShapeView { none() }
    public func stroke(style: StrokeStyle) -> some Shape { Path() }
    public func trim(from: CGFloat = 0, to: CGFloat = 1) -> some Shape { Path() }
}
extension InsettableShape {
    nonisolated public func inset(by amount: CGFloat) -> some InsettableShape { Rectangle() }
    public func strokeBorder<S: ShapeStyle>(_ style: S, lineWidth: CGFloat = 1, antialiased: Bool = true) -> _ShapeView { none() }
    public func strokeBorder<S: ShapeStyle>(_ style: S, style stroke: StrokeStyle) -> _ShapeView { none() }
}
public struct _ShapeView: _Leaf {
    public func fill<S: ShapeStyle>(_ style: S) -> _ShapeView { self }
    public func stroke<S: ShapeStyle>(_ style: S, lineWidth: CGFloat = 1) -> _ShapeView { self }
    public func strokeBorder<S: ShapeStyle>(_ style: S, lineWidth: CGFloat = 1) -> _ShapeView { self }
}
public struct ForegroundStyle: ShapeStyle {}
extension ShapeStyle where Self == ForegroundStyle { public static var foreground: ForegroundStyle { none() } }
public struct FillStyle: Sendable { public init(eoFill: Bool = false, antialiased: Bool = true) {} }
public struct StrokeStyle: Equatable, Sendable {
    public init(lineWidth: CGFloat = 1, lineCap: CGLineCap = .butt, lineJoin: CGLineJoin = .miter, miterLimit: CGFloat = 10, dash: [CGFloat] = [], dashPhase: CGFloat = 0) {}
}
public enum RoundedCornerStyle: Sendable { case circular, continuous }
public struct Rectangle: InsettableShape { public init() {} }
public struct Circle: InsettableShape { public init() {} }
public struct Ellipse: InsettableShape { public init() {} }
public struct Capsule: InsettableShape { public init(style: RoundedCornerStyle = .continuous) {} }
public struct RoundedRectangle: InsettableShape { public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) {} }
public struct ConcentricRectangle: InsettableShape { public init() {} }
public struct UnevenRoundedRectangle: InsettableShape { public init(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0, bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0, style: RoundedCornerStyle = .continuous) {} }
extension Shape where Self == Rectangle { public static var rect: Rectangle { none() } }
extension Shape where Self == Circle { public static var circle: Circle { none() } }
extension Shape where Self == Capsule {
    public static var capsule: Capsule { none() }
    public static func capsule(style: RoundedCornerStyle) -> Capsule { none() }
}
extension Shape where Self == RoundedRectangle { public static func rect(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) -> RoundedRectangle { none() } }
public struct Path: Shape, Equatable {
    public init() {}
    public init(_ callback: (inout Path) -> Void) {}
    public init(_ rect: CGRect) {}
    public init(roundedRect rect: CGRect, cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) {}
    public init(ellipseIn rect: CGRect) {}
    public mutating func move(to point: CGPoint) {}
    public mutating func addLine(to point: CGPoint) {}
    public mutating func addRect(_ rect: CGRect) {}
    public mutating func addRoundedRect(in rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .continuous) {}
    public mutating func addQuadCurve(to point: CGPoint, control: CGPoint) {}
    public mutating func addCurve(to point: CGPoint, control1: CGPoint, control2: CGPoint) {}
    public mutating func addPath(_ path: Path) {}
    public mutating func closeSubpath() {}
    public var isEmpty: Bool { true }
}

// MARK: - Medidas

public struct EdgeInsets: Equatable, Sendable { public init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) {}; public init() {}; public var top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0 }
public enum Axis: Int8, CaseIterable, Sendable {
    case horizontal, vertical
    public struct Set: OptionSet, Sendable { public let rawValue: Int8; public init(rawValue: Int8) { self.rawValue = rawValue }; public static let horizontal = Set(rawValue: 1), vertical = Set(rawValue: 2) }
}
public enum Edge: Int8, CaseIterable, Sendable {
    case top, leading, bottom, trailing
    public struct Set: OptionSet, Sendable {
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public static let top = Set(rawValue: 1), leading = Set(rawValue: 2), bottom = Set(rawValue: 4), trailing = Set(rawValue: 8)
        public static let all = Set(rawValue: 15), horizontal = Set(rawValue: 10), vertical = Set(rawValue: 5)
    }
}
public enum VerticalEdge: Int8, CaseIterable, Sendable { case top, bottom; public struct Set: OptionSet, Sendable { public let rawValue: Int8; public init(rawValue: Int8) { self.rawValue = rawValue }; public static let all = Set(rawValue: 3) } }
public enum HorizontalEdge: Int8, CaseIterable, Sendable { case leading, trailing }
public struct Alignment: Equatable, Sendable {
    public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) {}
    init() {}
    public static let center = Alignment(), leading = Alignment(), trailing = Alignment(), top = Alignment(), bottom = Alignment()
    public static let topLeading = Alignment(), topTrailing = Alignment(), bottomLeading = Alignment(), bottomTrailing = Alignment()
    public static let leadingFirstTextBaseline = Alignment(), centerFirstTextBaseline = Alignment(), trailingFirstTextBaseline = Alignment()
}
public struct ViewDimensions { public var width: CGFloat = 0, height: CGFloat = 0; public subscript(_ guide: HorizontalAlignment) -> CGFloat { 0 }; public subscript(_ guide: VerticalAlignment) -> CGFloat { 0 } }
public struct HorizontalAlignment: Equatable, Sendable { public static let leading = HorizontalAlignment(), center = HorizontalAlignment(), trailing = HorizontalAlignment() }
public struct VerticalAlignment: Equatable, Sendable { public static let top = VerticalAlignment(), center = VerticalAlignment(), bottom = VerticalAlignment(), firstTextBaseline = VerticalAlignment(), lastTextBaseline = VerticalAlignment() }
public enum TextAlignment: Hashable, Sendable { case leading, center, trailing }
public enum ContentMode: Hashable, Sendable { case fit, fill }
public struct Angle: Hashable, Sendable { public static func degrees(_ v: Double) -> Angle { Angle() }; public static func radians(_ v: Double) -> Angle { Angle() }; public static let zero = Angle() }
public protocol CoordinateSpaceProtocol {}
public struct GlobalCoordinateSpace: CoordinateSpaceProtocol {}
public struct LocalCoordinateSpace: CoordinateSpaceProtocol {}
public struct NamedCoordinateSpace: CoordinateSpaceProtocol {}
extension CoordinateSpaceProtocol where Self == GlobalCoordinateSpace { public static var global: GlobalCoordinateSpace { none() } }
extension CoordinateSpaceProtocol where Self == LocalCoordinateSpace { public static var local: LocalCoordinateSpace { none() } }
extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace { public static func named(_ name: some Hashable) -> NamedCoordinateSpace { none() }; public static var scrollView: NamedCoordinateSpace { none() } }

public struct GeometryProxy {
    public var size: CGSize { .zero }
    public var safeAreaInsets: EdgeInsets { EdgeInsets() }
    public func frame(in space: some CoordinateSpaceProtocol) -> CGRect { .zero }
}
public struct GeometryReader<Content: View>: _Leaf { public init(@ViewBuilder content: @escaping (GeometryProxy) -> Content) {} }

// MARK: - Dados

@propertyWrapper public struct State<Value> {
    public init(wrappedValue: Value) { value = wrappedValue }
    public init(initialValue: Value) { value = initialValue }
    var value: Value
    public var wrappedValue: Value { get { value } nonmutating set {} }
    public var projectedValue: Binding<Value> { none() }
}
extension State where Value: ExpressibleByNilLiteral { public init() { self.init(wrappedValue: nil) } }
@dynamicMemberLookup @propertyWrapper public struct Binding<Value> {
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {}
    public init(projectedValue: Binding<Value>) {}
    public init?(_ base: Binding<Value?>) {}
    public static func constant(_ value: Value) -> Binding<Value> { none() }
    public var wrappedValue: Value { get { none() } nonmutating set {} }
    public var projectedValue: Binding<Value> { self }
    public subscript<Subject>(dynamicMember keyPath: WritableKeyPath<Value, Subject>) -> Binding<Subject> { none() }
    public func animation(_ animation: Animation? = .default) -> Binding<Value> { self }
}
extension Binding: Sequence where Value: MutableCollection { public typealias Element = Binding<Value.Element>; public func makeIterator() -> AnyIterator<Binding<Value.Element>> { none() } }
extension Binding: Collection where Value: MutableCollection { public typealias Index = Value.Index; public var startIndex: Value.Index { none() }; public var endIndex: Value.Index { none() }; public func index(after i: Value.Index) -> Value.Index { i }; public subscript(position: Value.Index) -> Binding<Value.Element> { none() } }
extension Binding: BidirectionalCollection where Value: BidirectionalCollection, Value: MutableCollection { public func index(before i: Value.Index) -> Value.Index { i } }
extension Binding: RandomAccessCollection where Value: MutableCollection, Value: RandomAccessCollection {}
extension Binding: Identifiable where Value: Identifiable { public var id: Value.ID { none() } }

@dynamicMemberLookup @propertyWrapper public struct Bindable<Value> {
    public var wrappedValue: Value
    public var projectedValue: Bindable<Value> { self }
    @available(*, unavailable) public init(wrappedValue: Value) { fatalError() }
}
extension Bindable where Value: AnyObject, Value: Observable {
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    public init(_ value: Value) { wrappedValue = value }
    public subscript<Subject>(dynamicMember keyPath: ReferenceWritableKeyPath<Value, Subject>) -> Binding<Subject> { none() }
}
@propertyWrapper public struct Environment<Value> {
    public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {}
    public init(_ type: Value.Type) where Value: AnyObject, Value: Observable {}
    public init<T: AnyObject & Observable>(_ type: T.Type) where Value == T? {}
    public var wrappedValue: Value { none() }
}
@propertyWrapper public struct AppStorage<Value> {
    @available(*, unavailable) public init() { fatalError() }
    public var wrappedValue: Value { get { none() } nonmutating set {} }
    public var projectedValue: Binding<Value> { none() }
}
extension AppStorage {
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Bool {}
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Int {}
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Double {}
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == String {}
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value: RawRepresentable, Value.RawValue == String {}
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value: RawRepresentable, Value.RawValue == Int {}
    public init(_ key: String, store: UserDefaults? = nil) where Value == String? {}
}
@propertyWrapper public struct FocusState<Value: Hashable> {
    public init() where Value == Bool {}
    public init<T>() where Value == T?, T: Hashable {}
    public var wrappedValue: Value { get { none() } nonmutating set {} }
    public var projectedValue: Binding { none() }
    @propertyWrapper public struct Binding { public init() {}; public var wrappedValue: Value { get { none() } nonmutating set {} }; public var projectedValue: Binding { self } }
}
@propertyWrapper public struct GestureState<Value> { public init(wrappedValue: Value) {}; public var wrappedValue: Value { none() }; public var projectedValue: GestureState<Value> { self } }
@propertyWrapper public struct ScaledMetric<Value> { public init(wrappedValue: Value, relativeTo style: Font.TextStyle = .body) {}; public var wrappedValue: Value { none() } }
@propertyWrapper public struct Namespace { public init() {}; public struct ID: Hashable, Sendable {}; public var wrappedValue: ID { ID() } }
@propertyWrapper public struct FocusedValue<Value> { public init(_ keyPath: KeyPath<FocusedValues, Value?>) {}; public var wrappedValue: Value? { nil } }
public struct FocusedValues { public subscript<Key: FocusedValueKey>(key: Key.Type) -> Key.Value? { get { nil } set {} } }
public protocol FocusedValueKey { associatedtype Value }
public protocol EnvironmentKey { associatedtype Value; static var defaultValue: Value { get } }

public struct EnvironmentValues {
    public subscript<K: EnvironmentKey>(key: K.Type) -> K.Value { get { none() } set {} }
    public var dismiss: DismissAction { none() }
    public var openWindow: OpenWindowAction { none() }
    public var dismissWindow: DismissWindowAction { none() }
    public var openSettings: OpenSettingsAction { none() }
    public var openURL: OpenURLAction { none() }
    public var isEnabled: Bool { get { true } set {} }
    public var isFocused: Bool { true }
    public var appearsActive: Bool { get { true } set {} }
    public var accessibilityReduceMotion: Bool { false }
    public var accessibilityReduceTransparency: Bool { false }
    public var accessibilityDifferentiateWithoutColor: Bool { false }
    public var colorScheme: ColorScheme { get { .light } set {} }
    public var displayScale: CGFloat { get { 2 } set {} }
    public var locale: Locale { get { .current } set {} }
    public var controlSize: ControlSize { get { .regular } set {} }
    public var defaultMinListRowHeight: CGFloat { get { 0 } set {} }
    public var scenePhase: ScenePhase { get { .active } set {} }
}
public enum ScenePhase: Sendable { case background, inactive, active }
public enum ColorScheme: Hashable, CaseIterable, Sendable { case light, dark }
@MainActor public struct DismissAction { public func callAsFunction() {} }
@MainActor public struct OpenWindowAction { public func callAsFunction(id: String) {}; public func callAsFunction<D: Codable & Hashable>(id: String, value: D) {} }
@MainActor public struct DismissWindowAction { public func callAsFunction(id: String) {}; public func callAsFunction() {}; public func callAsFunction<D: Codable & Hashable>(id: String, value: D) {} }
@MainActor public struct OpenSettingsAction { public func callAsFunction() {} }
@MainActor public struct OpenURLAction { public func callAsFunction(_ url: URL) {} }

// MARK: - Animação

public struct Animation: Hashable, Sendable {
    public static let `default` = Animation(), linear = Animation(), easeIn = Animation(), easeOut = Animation(), easeInOut = Animation()
    public static let smooth = Animation(), snappy = Animation(), bouncy = Animation(), spring = Animation()
    public static func linear(duration: TimeInterval) -> Animation { Animation() }
    public static func easeIn(duration: TimeInterval) -> Animation { Animation() }
    public static func easeOut(duration: TimeInterval) -> Animation { Animation() }
    public static func easeInOut(duration: TimeInterval) -> Animation { Animation() }
    public static func smooth(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation { Animation() }
    public static func snappy(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation { Animation() }
    public static func bouncy(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation { Animation() }
    public static func spring(response: Double = 0.5, dampingFraction: Double = 0.825, blendDuration: TimeInterval = 0) -> Animation { Animation() }
    public static func spring(duration: TimeInterval = 0.5, bounce: Double = 0, blendDuration: Double = 0) -> Animation { Animation() }
    public static func interactiveSpring(response: Double = 0.15, dampingFraction: Double = 0.86, blendDuration: TimeInterval = 0.25) -> Animation { Animation() }
    public static func timingCurve(_ a: Double, _ b: Double, _ c: Double, _ d: Double, duration: TimeInterval = 0.35) -> Animation { Animation() }
    public func delay(_ delay: TimeInterval) -> Animation { self }
    public func speed(_ speed: Double) -> Animation { self }
    public func repeatForever(autoreverses: Bool = true) -> Animation { self }
    public func repeatCount(_ count: Int, autoreverses: Bool = true) -> Animation { self }
}
@discardableResult public func withAnimation<R>(_ animation: Animation? = .default, _ body: () throws -> R) rethrows -> R { try body() }
public func withAnimation<R>(_ animation: Animation? = .default, completionCriteria: AnimationCompletionCriteria = .logicallyComplete, _ body: () throws -> R, completion: @escaping () -> Void) rethrows -> R { try body() }
public struct AnimationCompletionCriteria: Sendable { public static let logicallyComplete = AnimationCompletionCriteria(), removed = AnimationCompletionCriteria() }
public struct Transaction { public init() {}; public init(animation: Animation?) {}; public var disablesAnimations = false; public var animation: Animation? }
@discardableResult public func withTransaction<R>(_ transaction: Transaction, _ body: () throws -> R) rethrows -> R { try body() }
public protocol Transition {}
public struct AnyTransition {
    public static let opacity = AnyTransition(), identity = AnyTransition(), scale = AnyTransition(), slide = AnyTransition()
    public static func move(edge: Edge) -> AnyTransition { AnyTransition() }
    public static func scale(scale: CGFloat, anchor: UnitPoint = .center) -> AnyTransition { AnyTransition() }
    public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> AnyTransition { AnyTransition() }
    public static func asymmetric(insertion: AnyTransition, removal: AnyTransition) -> AnyTransition { AnyTransition() }
    public static func push(from edge: Edge) -> AnyTransition { AnyTransition() }
    public func combined(with other: AnyTransition) -> AnyTransition { self }
    public func animation(_ animation: Animation?) -> AnyTransition { self }
}
public struct ContentTransition: Equatable, Sendable {
    public static let identity = ContentTransition(), opacity = ContentTransition(), interpolate = ContentTransition(), symbolEffect = ContentTransition()
    public static func numericText(countsDown: Bool = false) -> ContentTransition { ContentTransition() }
    public static func numericText(value: Double) -> ContentTransition { ContentTransition() }
    public static func symbolEffect(_ effect: _SymbolReplace) -> ContentTransition { ContentTransition() }
}
public struct _SymbolReplace: Sendable { public static let replace = _SymbolReplace(), automatic = _SymbolReplace(); public var downUp: _SymbolReplace { self }; public var upUp: _SymbolReplace { self }; public var magic: _SymbolReplace { self } }
public struct _IndefiniteSymbolEffect: Sendable { public static let pulse = _IndefiniteSymbolEffect(), variableColor = _IndefiniteSymbolEffect(), breathe = _IndefiniteSymbolEffect(), rotate = _IndefiniteSymbolEffect(); public var iterative: _IndefiniteSymbolEffect { self }; public var cumulative: _IndefiniteSymbolEffect { self } }
public struct _DiscreteSymbolEffect: Sendable { public static let bounce = _DiscreteSymbolEffect(), wiggle = _DiscreteSymbolEffect() }
public struct SymbolEffectOptions: Sendable { public static let `default` = SymbolEffectOptions(), repeating = SymbolEffectOptions(), nonRepeating = SymbolEffectOptions(); public static func speed(_ v: Double) -> SymbolEffectOptions { SymbolEffectOptions() } }

// MARK: - Imagens

public struct Image: _Leaf, Equatable {
    public init(systemName: String) {}
    public init(systemName: String, variableValue: Double?) {}
    public init(_ name: String, bundle: Bundle? = nil) {}
    public init(nsImage: NSImage) {}
    public init(decorative cgImage: CGImage, scale: CGFloat) {}
    public init(_ cgImage: CGImage, scale: CGFloat, label: Text) {}
    public enum Scale: Sendable { case small, medium, large }
    public enum Interpolation: Sendable { case none, low, medium, high }
    public enum ResizingMode: Sendable { case tile, stretch }
    public func resizable(capInsets: EdgeInsets = EdgeInsets(), resizingMode: ResizingMode = .stretch) -> Image { self }
    public func interpolation(_ interpolation: Interpolation) -> Image { self }
    public func symbolRenderingMode(_ mode: SymbolRenderingMode?) -> Image { self }
    public func antialiased(_ on: Bool) -> Image { self }
}
public struct SymbolRenderingMode: Sendable { public static let monochrome = SymbolRenderingMode(), hierarchical = SymbolRenderingMode(), palette = SymbolRenderingMode(), multicolor = SymbolRenderingMode() }
public struct SymbolVariants: Sendable { public static let none = SymbolVariants(), fill = SymbolVariants(), circle = SymbolVariants() }

// MARK: - Pilhas e listas

public struct HStack<Content: View>: _Leaf { public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {} }
public struct VStack<Content: View>: _Leaf { public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {} }
public struct ZStack<Content: View>: _Leaf { public init(alignment: Alignment = .center, @ViewBuilder content: () -> Content) {} }
public struct LazyVStack<Content: View>: _Leaf { public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = .init(), @ViewBuilder content: () -> Content) {} }
public struct LazyHStack<Content: View>: _Leaf { public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = .init(), @ViewBuilder content: () -> Content) {} }
public struct PinnedScrollableViews: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let sectionHeaders = PinnedScrollableViews(rawValue: 1) }
public struct GridItem: Sendable {
    public enum Size: Sendable { case fixed(CGFloat), flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity), adaptive(minimum: CGFloat, maximum: CGFloat = .infinity) }
    public init(_ size: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) {}
}
public struct LazyVGrid<Content: View>: _Leaf { public init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = .init(), @ViewBuilder content: () -> Content) {} }
public struct Grid<Content: View>: _Leaf { public init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {} }
public struct GridRow<Content: View>: _Leaf { public init(alignment: VerticalAlignment? = nil, @ViewBuilder content: () -> Content) {} }
public struct Spacer: _Leaf { public init(minLength: CGFloat? = nil) {} }
public struct Divider: _Leaf { public init() {} }
public struct ViewThatFits<Content: View>: _Leaf { public init(in axes: Axis.Set = [.horizontal, .vertical], @ViewBuilder content: () -> Content) {} }

public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content> {}
extension ForEach: View where Content: View {
    public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) where ID == Data.Element.ID, Data.Element: Identifiable { fatalError() }
    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content) { fatalError() }
    public init<C: MutableCollection & RandomAccessCollection>(_ data: Binding<C>, @ViewBuilder content: @escaping (Binding<C.Element>) -> Content) where Data == Binding<C>, C.Element: Identifiable, ID == C.Element.ID { fatalError() }
    public var body: Never { return fatalError() }
}
extension ForEach where Data == Range<Int>, ID == Int, Content: View { public init(_ data: Range<Int>, @ViewBuilder content: @escaping (Int) -> Content) { fatalError() } }

public struct ScrollView<Content: View>: _Leaf { public init(_ axes: Axis.Set = .vertical, @ViewBuilder content: () -> Content) {}; public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool, @ViewBuilder content: () -> Content) {} }
@MainActor public struct ScrollViewProxy { public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) {} }
public struct ScrollViewReader<Content: View>: _Leaf { public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Content) {} }
public struct ScrollPosition: Equatable, Sendable {
    public init(idType: (some Hashable & Sendable).Type = Never.self) {}
    public init(edge: Edge) {}
    public init(idType: (some Hashable & Sendable).Type = Never.self, edge: Edge) {}
    public init(idType: (some Hashable & Sendable).Type = Never.self, y: CGFloat) {}
    public mutating func scrollTo(edge: Edge) {}
    public mutating func scrollTo(y: CGFloat) {}
    public mutating func scrollTo(x: CGFloat) {}
    public mutating func scrollTo(point: CGPoint) {}
    public mutating func scrollTo(id: some Hashable & Sendable, anchor: UnitPoint? = nil) {}
    public var isPositionedByUser: Bool { get { false } set {} }
    public var point: CGPoint? { nil }
    public var y: CGFloat? { nil }
    public var x: CGFloat? { nil }
}
extension Never: @retroactive Identifiable { public var id: Never { fatalError() } }
public struct ScrollGeometry: Equatable, Sendable {
    public var contentOffset: CGPoint = .zero
    public var contentSize: CGSize = .zero
    public var contentInsets: EdgeInsets = EdgeInsets()
    public var containerSize: CGSize = .zero
    public var visibleRect: CGRect { .zero }
    public var bounds: CGRect { .zero }
}
public enum ScrollPhase: Equatable, Sendable { case idle, tracking, interacting, decelerating, animating; public var isScrolling: Bool { false } }
public struct ScrollPhaseChangeContext { public var geometry: ScrollGeometry { ScrollGeometry() } }
public enum ScrollIndicatorVisibility: Sendable { case automatic, visible, hidden, never }
public struct ScrollBounceBehavior: Sendable { public static let automatic = ScrollBounceBehavior(), always = ScrollBounceBehavior(), basedOnSize = ScrollBounceBehavior() }
public struct ScrollEdgeEffectStyle: Sendable { public static let automatic = ScrollEdgeEffectStyle(), hard = ScrollEdgeEffectStyle(), soft = ScrollEdgeEffectStyle() }
public protocol ScrollTargetBehavior {}
public struct ViewAlignedScrollTargetBehavior: ScrollTargetBehavior {}
extension ScrollTargetBehavior where Self == ViewAlignedScrollTargetBehavior { public static var viewAligned: ViewAlignedScrollTargetBehavior { none() } }

public struct List<SelectionValue, Content: View>: _Leaf {
    public init(selection: Binding<SelectionValue?>?, @ViewBuilder content: () -> Content) where SelectionValue: Hashable {}
    public init(selection: Binding<Set<SelectionValue>>?, @ViewBuilder content: () -> Content) where SelectionValue: Hashable {}
}
extension List where SelectionValue == Never { public init(@ViewBuilder content: () -> Content) { fatalError() } }
public struct Section<Parent, Content, Footer> {}
extension Section: View where Parent: View, Content: View, Footer: View { public var body: Never { return fatalError() } }
extension Section where Parent: View, Content: View, Footer: View { public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent, @ViewBuilder footer: () -> Footer) { fatalError() } }
extension Section where Parent: View, Content: View, Footer == EmptyView { public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent) { fatalError() } }
extension Section where Parent == EmptyView, Content: View, Footer: View { public init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) { fatalError() } }
extension Section where Parent == EmptyView, Content: View, Footer == EmptyView { public init(@ViewBuilder content: () -> Content) { fatalError() } }
extension Section where Parent == Text, Content: View, Footer == EmptyView {
    public init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Content) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) { fatalError() }
    public init(_ key: LocalizedStringKey, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) { fatalError() }
}
public struct Form<Content: View>: _Leaf { public init(@ViewBuilder content: () -> Content) {} }

// MARK: - Controles

public struct ButtonRole: Equatable, Sendable { public static let destructive = ButtonRole(), cancel = ButtonRole(), confirm = ButtonRole(), close = ButtonRole() }
public struct Button<Label: View>: _Leaf {
    public init(action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Label) {}
    public init(role: ButtonRole?, action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Label) {}
}
extension Button where Label == Text {
    public init(_ key: LocalizedStringKey, action: @escaping @MainActor () -> Void) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, action: @escaping @MainActor () -> Void) { fatalError() }
    public init(_ key: LocalizedStringKey, role: ButtonRole?, action: @escaping @MainActor () -> Void) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, role: ButtonRole?, action: @escaping @MainActor () -> Void) { fatalError() }
}
extension Button where Label == SwiftUI.Label<Text, Image> {
    public init(_ key: LocalizedStringKey, systemImage: String, action: @escaping @MainActor () -> Void) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, action: @escaping @MainActor () -> Void) { fatalError() }
    public init(_ key: LocalizedStringKey, systemImage: String, role: ButtonRole?, action: @escaping @MainActor () -> Void) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, role: ButtonRole?, action: @escaping @MainActor () -> Void) { fatalError() }
}
public struct Label<Title: View, Icon: View>: _Leaf { public init(@ViewBuilder title: () -> Title, @ViewBuilder icon: () -> Icon) {} }
extension Label where Title == Text, Icon == Image {
    public init(_ key: LocalizedStringKey, systemImage: String) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String) { fatalError() }
}
public struct Toggle<Label: View>: _Leaf { public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {} }
extension Toggle where Label == Text {
    public init(_ key: LocalizedStringKey, isOn: Binding<Bool>) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, isOn: Binding<Bool>) { fatalError() }
}
extension Toggle where Label == SwiftUI.Label<Text, Image> {
    public init(_ key: LocalizedStringKey, systemImage: String, isOn: Binding<Bool>) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, isOn: Binding<Bool>) { fatalError() }
}
public struct Picker<Label: View, SelectionValue: Hashable, Content: View>: _Leaf {
    public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {}
}
extension Picker where Label == Text {
    public init(_ key: LocalizedStringKey, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) { fatalError() }
}
extension Picker where Label == SwiftUI.Label<Text, Image> {
    public init(_ key: LocalizedStringKey, systemImage: String, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) { fatalError() }
}
public struct Slider<Label: View, ValueLabel: View>: _Leaf {}
extension Slider {
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label, @ViewBuilder minimumValueLabel: () -> ValueLabel, @ViewBuilder maximumValueLabel: () -> ValueLabel, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint { fatalError() }
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride, @ViewBuilder label: () -> Label, @ViewBuilder minimumValueLabel: () -> ValueLabel, @ViewBuilder maximumValueLabel: () -> ValueLabel, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint { fatalError() }
}
extension Slider where ValueLabel == EmptyView {
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint { fatalError() }
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride, @ViewBuilder label: () -> Label, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint { fatalError() }
}
extension Slider where Label == EmptyView, ValueLabel == EmptyView {
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint { fatalError() }
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint { fatalError() }
}
public struct Stepper<Label: View>: _Leaf {
    public init<V: Strideable>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> Label) {}
    public init(@ViewBuilder label: () -> Label, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?) {}
}
extension Stepper where Label == Text {
    public init<V: Strideable>(_ key: LocalizedStringKey, value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol, V: Strideable>(_ title: S, value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1) { fatalError() }
    public init<V: Strideable>(_ key: LocalizedStringKey, value: Binding<V>, step: V.Stride = 1) { fatalError() }
    public init(_ key: LocalizedStringKey, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?) { fatalError() }
}
public struct TextField<Label: View>: _Leaf { public init(text: Binding<String>, prompt: Text? = nil, @ViewBuilder label: () -> Label) {} }
extension TextField where Label == Text {
    public init(_ key: LocalizedStringKey, text: Binding<String>) { fatalError() }
    public init(_ key: LocalizedStringKey, text: Binding<String>, prompt: Text?) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, text: Binding<String>) { fatalError() }
    public init(_ key: LocalizedStringKey, text: Binding<String>, axis: Axis) { fatalError() }
}
public struct DatePicker<Label: View>: _Leaf {}
public struct DatePickerComponents: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let date = DatePickerComponents(rawValue: 1), hourAndMinute = DatePickerComponents(rawValue: 2) }
extension DatePicker where Label == Text { public init(_ key: LocalizedStringKey, selection: Binding<Date>, displayedComponents: DatePickerComponents = [.date, .hourAndMinute]) { fatalError() } }
public struct Menu<Label: View, Content: View>: _Leaf {
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {}
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label, primaryAction: @escaping () -> Void) {}
}
extension Menu where Label == Text {
    public init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Content) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) { fatalError() }
}
extension Menu where Label == SwiftUI.Label<Text, Image> {
    public init(_ key: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, @ViewBuilder content: () -> Content) { fatalError() }
}
public struct DisclosureGroup<Label: View, Content: View>: _Leaf {
    public init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label) {}
    public init(isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label) {}
}
extension DisclosureGroup where Label == Text {
    public init(_ key: LocalizedStringKey, @ViewBuilder content: @escaping () -> Content) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: @escaping () -> Content) { fatalError() }
    public init(_ key: LocalizedStringKey, isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) { fatalError() }
}
public struct GroupBox<Label: View, Content: View>: _Leaf { public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {} }
extension GroupBox where Label == EmptyView { public init(@ViewBuilder content: () -> Content) { fatalError() } }
public struct ControlGroup<Content: View>: _Leaf { public init(@ViewBuilder content: () -> Content) {} }
public struct LabeledContent<Label, Content> {}
extension LabeledContent: View where Label: View, Content: View { public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { fatalError() }; public var body: Never { return fatalError() } }
extension LabeledContent where Label == Text, Content: View {
    public init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Content) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) { fatalError() }
}
extension LabeledContent where Label == Text, Content == Text {
    public init<S: StringProtocol>(_ key: LocalizedStringKey, value: S) { fatalError() }
    @_disfavoredOverload public init<S1: StringProtocol, S2: StringProtocol>(_ title: S1, value: S2) { fatalError() }
}
public struct ProgressView<Label: View, CurrentValueLabel: View>: _Leaf {}
extension ProgressView where Label == EmptyView, CurrentValueLabel == EmptyView {
    public init() { fatalError() }
    public init<V: BinaryFloatingPoint>(value: V?, total: V = 1) { fatalError() }
}
extension ProgressView where CurrentValueLabel == EmptyView {
    public init(@ViewBuilder label: () -> Label) { fatalError() }
    public init(_ key: LocalizedStringKey) where Label == Text { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S) where Label == Text { fatalError() }
    public init<V: BinaryFloatingPoint>(value: V?, total: V = 1, @ViewBuilder label: () -> Label) { fatalError() }
    public init<V: BinaryFloatingPoint>(_ key: LocalizedStringKey, value: V?, total: V = 1) where Label == Text { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol, V: BinaryFloatingPoint>(_ title: S, value: V?, total: V = 1) where Label == Text { fatalError() }
}
public struct ContentUnavailableView<Label: View, Description: View, Actions: View>: _Leaf {
    public init(@ViewBuilder label: () -> Label, @ViewBuilder description: () -> Description = { EmptyView() }, @ViewBuilder actions: () -> Actions = { EmptyView() }) {}
}
extension ContentUnavailableView where Label == SwiftUI.Label<Text, Image>, Description == Text?, Actions == EmptyView {
    public init(_ key: LocalizedStringKey, systemImage: String, description: Text? = nil) { fatalError() }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, description: Text? = nil) { fatalError() }
}
public struct Link<Label: View>: _Leaf { public init(destination: URL, @ViewBuilder label: () -> Label) {} }
extension Link where Label == Text { public init(_ key: LocalizedStringKey, destination: URL) { fatalError() } }
public struct ShareLink<Label: View>: _Leaf { public init(item: URL, @ViewBuilder label: () -> Label) {} }
public struct SettingsLink<Label: View>: _Leaf { public init(@ViewBuilder label: () -> Label) {} }
extension SettingsLink where Label == SwiftUI.Label<Text, Image> { public init() { fatalError() } }
public struct Gauge<Label: View>: _Leaf { public init<V: BinaryFloatingPoint>(value: V, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label) {} }

public struct NavigationStack<Root: View>: _Leaf { public init(@ViewBuilder root: () -> Root) {}; public init<Data>(path: Binding<Data>, @ViewBuilder root: () -> Root) {} }
public struct NavigationSplitView<Sidebar: View, Content: View, Detail: View>: _Leaf {}
extension NavigationSplitView where Content == EmptyView {
    public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) { fatalError() }
    public init(columnVisibility: Binding<NavigationSplitViewVisibility>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) { fatalError() }
}
public struct NavigationSplitViewVisibility: Equatable, Sendable { public static let automatic = NavigationSplitViewVisibility(), all = NavigationSplitViewVisibility(), detailOnly = NavigationSplitViewVisibility(), doubleColumn = NavigationSplitViewVisibility() }
public struct NavigationLink<Label: View, Destination: View>: _Leaf {}
extension NavigationLink where Destination == Never { public init<P: Hashable>(value: P?, @ViewBuilder label: () -> Label) { fatalError() }; public init<P: Hashable>(_ key: LocalizedStringKey, value: P?) where Label == Text { fatalError() } }
extension NavigationLink { public init(@ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) { fatalError() } }

public protocol TabContent {}
@resultBuilder public enum TabContentBuilder { public static func buildBlock<each C: TabContent>(_ c: repeat each C) -> _Tabs { _Tabs() }; public static func buildExpression<C: TabContent>(_ c: C) -> C { c } }
public struct _Tabs: TabContent {}
public struct Tab<Value, Content: View, Label: View>: TabContent {}
extension Tab where Label == SwiftUI.Label<Text, Image> {
    public init(_ key: LocalizedStringKey, systemImage: String, value: Value, @ViewBuilder content: () -> Content) where Value: Hashable { fatalError() }
    public init(_ key: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) where Value == Never { fatalError() }
}
public struct TabView<SelectionValue: Hashable, Content>: _Leaf {
    public init<C: TabContent>(selection: Binding<SelectionValue>, @TabContentBuilder content: () -> C) where Content == C {}
}

public struct TimelineViewDefaultContext { public var date: Date { Date() } }
public struct TimelineView<Schedule: TimelineSchedule, Content: View>: _Leaf { public init(_ schedule: Schedule, @ViewBuilder content: @escaping (TimelineViewDefaultContext) -> Content) {} }
public protocol TimelineSchedule {}
public struct AnimationTimelineSchedule: TimelineSchedule {}
public struct PeriodicTimelineSchedule: TimelineSchedule {}
extension TimelineSchedule where Self == AnimationTimelineSchedule { public static var animation: AnimationTimelineSchedule { none() }; public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> AnimationTimelineSchedule { none() } }
extension TimelineSchedule where Self == PeriodicTimelineSchedule { public static func periodic(from date: Date, by interval: TimeInterval) -> PeriodicTimelineSchedule { none() } }

public struct Canvas<Symbols: View>: _Leaf {}
extension Canvas where Symbols == EmptyView { public init(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear, rendersAsynchronously: Bool = false, renderer: @escaping (inout GraphicsContext, CGSize) -> Void) { fatalError() } }
public enum ColorRenderingMode: Sendable { case nonLinear, linear, extendedLinear }
public struct GraphicsContext {
    public struct Shading {
        public static func color(_ color: Color) -> Shading { Shading() }
        public static func style<S: ShapeStyle>(_ style: S) -> Shading { Shading() }
        public static func linearGradient(_ gradient: Gradient, startPoint: CGPoint, endPoint: CGPoint) -> Shading { Shading() }
        public static var foreground: Shading { Shading() }
    }
    public struct ResolvedText { public func measure(in size: CGSize) -> CGSize { size } }
    public struct ResolvedImage { public var size: CGSize { .zero } }
    public var opacity: Double = 1
    public var environment: EnvironmentValues { EnvironmentValues() }
    public func fill(_ path: Path, with shading: Shading, style: FillStyle = FillStyle()) {}
    public func stroke(_ path: Path, with shading: Shading, lineWidth: CGFloat = 1) {}
    public func stroke(_ path: Path, with shading: Shading, style: StrokeStyle) {}
    public func resolve(_ text: Text) -> ResolvedText { ResolvedText() }
    public func resolve(_ image: Image) -> ResolvedImage { ResolvedImage() }
    public func draw(_ text: ResolvedText, at point: CGPoint, anchor: UnitPoint = .center) {}
    public func draw(_ text: Text, at point: CGPoint, anchor: UnitPoint = .center) {}
    public func draw(_ text: ResolvedText, in rect: CGRect) {}
    public func draw(_ image: ResolvedImage, in rect: CGRect) {}
    public func drawLayer(content: (inout GraphicsContext) throws -> Void) rethrows {}
    public mutating func clip(to path: Path, style: FillStyle = FillStyle(), options: ClipOptions = ClipOptions()) {}
    public mutating func translateBy(x: CGFloat, y: CGFloat) {}
    public struct ClipOptions: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public init() { rawValue = 0 }; public static let inverse = ClipOptions(rawValue: 1) }
}

// MARK: - Gestos

@MainActor @preconcurrency public protocol Gesture { associatedtype Value }
public struct _AnyGesture<Value>: Gesture {}
extension Gesture {
    public func onChanged(_ action: @escaping (Value) -> Void) -> _AnyGesture<Value> { none() }
    public func onEnded(_ action: @escaping (Value) -> Void) -> _AnyGesture<Value> { none() }
    public func updating<S>(_ state: GestureState<S>, body: @escaping (Value, inout S, inout Transaction) -> Void) -> _AnyGesture<Value> { none() }
    public func simultaneously<G: Gesture>(with other: G) -> _AnyGesture<Void> { none() }
    public func exclusively<G: Gesture>(before other: G) -> _AnyGesture<Void> { none() }
}
public struct DragGesture: Gesture {
    public struct Value: Equatable, Sendable {
        public var time = Date(), location = CGPoint.zero, startLocation = CGPoint.zero
        public var translation: CGSize { .zero }
        public var velocity: CGSize { .zero }
        public var predictedEndLocation: CGPoint { .zero }
        public var predictedEndTranslation: CGSize { .zero }
    }
    public init(minimumDistance: CGFloat = 10, coordinateSpace: some CoordinateSpaceProtocol = .local) {}
}
public struct TapGesture: Gesture { public typealias Value = Void; public init(count: Int = 1) {}; public func modifiers(_ modifiers: EventModifiers) -> TapGesture { self } }
public struct SpatialTapGesture: Gesture { public struct Value { public var location: CGPoint = .zero }; public init(count: Int = 1, coordinateSpace: some CoordinateSpaceProtocol = .local) {} }
public struct LongPressGesture: Gesture { public typealias Value = Bool; public init(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10) {} }
public struct MagnifyGesture: Gesture { public struct Value { public var magnification: CGFloat = 1; public var startAnchor: UnitPoint = .center; public var startLocation: CGPoint = .zero }; public init(minimumScaleDelta: CGFloat = 0.01) {} }
public enum HoverPhase: Equatable, Sendable { case active(CGPoint), ended }
public struct EventModifiers: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let command = EventModifiers(rawValue: 1), shift = EventModifiers(rawValue: 2), option = EventModifiers(rawValue: 4), control = EventModifiers(rawValue: 8), capsLock = EventModifiers(rawValue: 16), numericPad = EventModifiers(rawValue: 32), all = EventModifiers(rawValue: 63) }
public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
    public var character: Character
    public init(_ character: Character) { self.character = character }
    public init(extendedGraphemeClusterLiteral: Character) { character = extendedGraphemeClusterLiteral }
    public static let upArrow = KeyEquivalent("1"), downArrow = KeyEquivalent("2"), leftArrow = KeyEquivalent("3"), rightArrow = KeyEquivalent("4"), escape = KeyEquivalent("5"), delete = KeyEquivalent("6"), deleteForward = KeyEquivalent("7"), home = KeyEquivalent("8"), end = KeyEquivalent("9"), pageUp = KeyEquivalent("a"), pageDown = KeyEquivalent("b"), clear = KeyEquivalent("c"), tab = KeyEquivalent("d"), space = KeyEquivalent(" "), `return` = KeyEquivalent("e")
}
public struct KeyboardShortcut: Hashable, Sendable { public static let defaultAction = KeyboardShortcut(.return), cancelAction = KeyboardShortcut(.escape); public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) {}; public static func == (a: Self, b: Self) -> Bool { true }; public func hash(into hasher: inout Hasher) {} }
public struct KeyPress {
    public enum Result: Sendable { case handled, ignored }
    public struct Phases: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let down = Phases(rawValue: 1), `repeat` = Phases(rawValue: 2), up = Phases(rawValue: 4), all = Phases(rawValue: 7) }
    public var phase: Phases { .down }
    public var key: KeyEquivalent { "a" }
    public var characters: String { "" }
    public var modifiers: EventModifiers { [] }
}
public struct PointerStyle: Sendable { public static let `default` = PointerStyle(), columnResize = PointerStyle(), rowResize = PointerStyle(), grabIdle = PointerStyle(), grabActive = PointerStyle(), link = PointerStyle(), horizontalText = PointerStyle(), rectSelection = PointerStyle(), zoomIn = PointerStyle(), zoomOut = PointerStyle() }

// MARK: - Acessibilidade

public struct AccessibilityTraits: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let isButton = AccessibilityTraits(rawValue: 1), isHeader = AccessibilityTraits(rawValue: 2), isSelected = AccessibilityTraits(rawValue: 4), isImage = AccessibilityTraits(rawValue: 8), isStaticText = AccessibilityTraits(rawValue: 16), updatesFrequently = AccessibilityTraits(rawValue: 32), isModal = AccessibilityTraits(rawValue: 64) }
public struct AccessibilityChildBehavior: Hashable, Sendable { public static let ignore = AccessibilityChildBehavior(), contain = AccessibilityChildBehavior(), combine = AccessibilityChildBehavior() }
public enum AccessibilityAdjustmentDirection: Sendable { case increment, decrement }
public struct AccessibilityActionKind: Equatable, Sendable { public static let `default` = AccessibilityActionKind(), escape = AccessibilityActionKind() }
public struct AccessibilityNotification { public struct Announcement { public init(_ text: String) {}; public func post() {} } }

// MARK: - Vidro

public struct Glass: Equatable, Sendable {
    public static let regular = Glass(), clear = Glass(), identity = Glass()
    public func tint(_ color: Color?) -> Glass { self }
    public func interactive(_ on: Bool = true) -> Glass { self }
}
public struct GlassEffectContainer<Content: View>: _Leaf { public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {} }
public struct GlassEffectTransition: Sendable { public static let identity = GlassEffectTransition(), matchedGeometry = GlassEffectTransition(), materialize = GlassEffectTransition() }
