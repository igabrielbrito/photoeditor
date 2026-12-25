// Declarações mínimas dos modificadores do SwiftUI (ver SwiftUI.swift).
import AppKit

public struct _Modified: _Leaf { public init() {} }

public protocol _Style {}
public struct _ButtonStyles: PrimitiveButtonStyle {}
public protocol PrimitiveButtonStyle {}
public protocol ButtonStyle { associatedtype Body: View; typealias Configuration = ButtonStyleConfiguration; @MainActor @ViewBuilder func makeBody(configuration: Configuration) -> Body }
public struct ButtonStyleConfiguration { public struct Label: _Leaf {}; public var label: Label { Label() }; public var isPressed: Bool { false }; public var role: ButtonRole? { nil } }
public struct DefaultButtonStyle: PrimitiveButtonStyle {}
public struct PlainButtonStyle: PrimitiveButtonStyle {}
public struct BorderedButtonStyle: PrimitiveButtonStyle {}
public struct BorderedProminentButtonStyle: PrimitiveButtonStyle {}
public struct BorderlessButtonStyle: PrimitiveButtonStyle {}
public struct LinkButtonStyle: PrimitiveButtonStyle {}
public struct GlassButtonStyle: PrimitiveButtonStyle {}
public struct GlassProminentButtonStyle: PrimitiveButtonStyle {}
extension PrimitiveButtonStyle where Self == DefaultButtonStyle { public static var automatic: DefaultButtonStyle { none() } }
extension PrimitiveButtonStyle where Self == PlainButtonStyle { public static var plain: PlainButtonStyle { none() } }
extension PrimitiveButtonStyle where Self == BorderedButtonStyle { public static var bordered: BorderedButtonStyle { none() } }
extension PrimitiveButtonStyle where Self == BorderedProminentButtonStyle { public static var borderedProminent: BorderedProminentButtonStyle { none() } }
extension PrimitiveButtonStyle where Self == BorderlessButtonStyle { public static var borderless: BorderlessButtonStyle { none() } }
extension PrimitiveButtonStyle where Self == LinkButtonStyle { public static var link: LinkButtonStyle { none() } }
extension PrimitiveButtonStyle where Self == GlassButtonStyle { public static var glass: GlassButtonStyle { none() }; public static func glass(_ glass: Glass) -> GlassButtonStyle { none() } }
extension PrimitiveButtonStyle where Self == GlassProminentButtonStyle { public static var glassProminent: GlassProminentButtonStyle { none() } }
public struct ButtonBorderShape: Equatable, Sendable { public static let automatic = ButtonBorderShape(), capsule = ButtonBorderShape(), circle = ButtonBorderShape(), roundedRectangle = ButtonBorderShape(); public static func roundedRectangle(radius: CGFloat) -> ButtonBorderShape { none() } }
public enum ControlSize: CaseIterable, Hashable, Sendable { case mini, small, regular, large, extraLarge }

public protocol PickerStyle {}
public struct _Segmented: PickerStyle {}; public struct _MenuPicker: PickerStyle {}; public struct _Inline: PickerStyle {}; public struct _Radio: PickerStyle {}; public struct _AutoPicker: PickerStyle {}; public struct _Palette: PickerStyle {}
extension PickerStyle where Self == _Segmented { public static var segmented: _Segmented { none() } }
extension PickerStyle where Self == _MenuPicker { public static var menu: _MenuPicker { none() } }
extension PickerStyle where Self == _Inline { public static var inline: _Inline { none() } }
extension PickerStyle where Self == _Radio { public static var radioGroup: _Radio { none() } }
extension PickerStyle where Self == _AutoPicker { public static var automatic: _AutoPicker { none() } }
extension PickerStyle where Self == _Palette { public static var palette: _Palette { none() } }

public protocol LabelStyle {}
public struct _IconOnly: LabelStyle {}; public struct _TitleOnly: LabelStyle {}; public struct _TitleAndIcon: LabelStyle {}; public struct _AutoLabel: LabelStyle {}
extension LabelStyle where Self == _IconOnly { public static var iconOnly: _IconOnly { none() } }
extension LabelStyle where Self == _TitleOnly { public static var titleOnly: _TitleOnly { none() } }
extension LabelStyle where Self == _TitleAndIcon { public static var titleAndIcon: _TitleAndIcon { none() } }
extension LabelStyle where Self == _AutoLabel { public static var automatic: _AutoLabel { none() } }

public protocol FormStyle {}
public struct _Grouped: FormStyle {}; public struct _Columns: FormStyle {}
extension FormStyle where Self == _Grouped { public static var grouped: _Grouped { none() } }
extension FormStyle where Self == _Columns { public static var columns: _Columns { none() } }
public protocol ListStyle {}
public struct _SidebarList: ListStyle {}; public struct _InsetList: ListStyle {}; public struct _PlainList: ListStyle {}
extension ListStyle where Self == _SidebarList { public static var sidebar: _SidebarList { none() } }
extension ListStyle where Self == _InsetList { public static var inset: _InsetList { none() } }
extension ListStyle where Self == _PlainList { public static var plain: _PlainList { none() } }
public protocol ToggleStyle {}
public struct _Switch: ToggleStyle {}; public struct _Checkbox: ToggleStyle {}; public struct _ToggleButton: ToggleStyle {}
extension ToggleStyle where Self == _Switch { public static var `switch`: _Switch { none() } }
extension ToggleStyle where Self == _Checkbox { public static var checkbox: _Checkbox { none() } }
extension ToggleStyle where Self == _ToggleButton { public static var button: _ToggleButton { none() } }
public protocol ProgressViewStyle {}
public struct _Linear: ProgressViewStyle {}; public struct _Circular: ProgressViewStyle {}
extension ProgressViewStyle where Self == _Linear { public static var linear: _Linear { none() } }
extension ProgressViewStyle where Self == _Circular { public static var circular: _Circular { none() } }
public protocol MenuStyle {}
public struct _BorderlessMenu: MenuStyle {}; public struct _ButtonMenu: MenuStyle {}
extension MenuStyle where Self == _BorderlessMenu { public static var borderlessButton: _BorderlessMenu { none() } }
extension MenuStyle where Self == _ButtonMenu { public static var button: _ButtonMenu { none() } }
public protocol TextFieldStyle {}
public struct _Rounded: TextFieldStyle {}; public struct _PlainField: TextFieldStyle {}
extension TextFieldStyle where Self == _Rounded { public static var roundedBorder: _Rounded { none() } }
extension TextFieldStyle where Self == _PlainField { public static var plain: _PlainField { none() } }
public protocol TabViewStyle {}
public struct _GroupedTabs: TabViewStyle {}
extension TabViewStyle where Self == _GroupedTabs { public static var grouped: _GroupedTabs { none() } }
public protocol TextSelectability {}
public struct _TextSelection: TextSelectability {}
extension TextSelectability where Self == _TextSelection { public static var enabled: _TextSelection { none() } }
public struct _TextSelectionOff: TextSelectability {}
extension TextSelectability where Self == _TextSelectionOff { public static var disabled: _TextSelectionOff { none() } }

public enum Visibility: Hashable, Sendable { case automatic, visible, hidden }
public struct SafeAreaRegions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let all = SafeAreaRegions(rawValue: 7), container = SafeAreaRegions(rawValue: 1) }
public struct SearchFieldPlacement: Sendable { public static let automatic = SearchFieldPlacement(), toolbar = SearchFieldPlacement(), sidebar = SearchFieldPlacement() }
public struct ContentMarginPlacement: Sendable { public static let automatic = ContentMarginPlacement(), scrollContent = ContentMarginPlacement(), scrollIndicators = ContentMarginPlacement() }
public struct ContentShapeKinds: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let interaction = ContentShapeKinds(rawValue: 1), hoverEffect = ContentShapeKinds(rawValue: 2) }
public struct MatchedGeometryProperties: OptionSet, Sendable { public let rawValue: UInt32; public init(rawValue: UInt32) { self.rawValue = rawValue }; public static let position = MatchedGeometryProperties(rawValue: 1), size = MatchedGeometryProperties(rawValue: 2), frame = MatchedGeometryProperties(rawValue: 3) }
public enum PresentationSizing_ { case form }
public enum PopoverAttachmentAnchor { case rect(_Anchor), point(UnitPoint); public enum _Anchor { case bounds, rect(CGRect) } }
public struct PresentationAdaptation: Sendable { public static let popover = PresentationAdaptation() }
public enum BlendMode: Sendable { case normal, multiply, screen, overlay, plusLighter, plusDarker, softLight, destinationOut }
public struct SensoryFeedback: Equatable, Sendable { public static let alignment = SensoryFeedback(), levelChange = SensoryFeedback(), selection = SensoryFeedback(), success = SensoryFeedback() }

extension View {
    // Medidas e lugar
    public func padding(_ edges: Edge.Set = .all, _ length: CGFloat? = nil) -> some View { _Modified() }
    public func padding(_ length: CGFloat) -> some View { _Modified() }
    public func padding(_ insets: EdgeInsets) -> some View { _Modified() }
    public func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> some View { _Modified() }
    public func frame(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil, alignment: Alignment = .center) -> some View { _Modified() }
    public func containerRelativeFrame(_ axes: Axis.Set, alignment: Alignment = .center) -> some View { _Modified() }
    public func fixedSize() -> some View { _Modified() }
    public func fixedSize(horizontal: Bool, vertical: Bool) -> some View { _Modified() }
    public func layoutPriority(_ value: Double) -> some View { _Modified() }
    public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some View { _Modified() }
    public func offset(_ offset: CGSize) -> some View { _Modified() }
    public func position(x: CGFloat = 0, y: CGFloat = 0) -> some View { _Modified() }
    public func position(_ position: CGPoint) -> some View { _Modified() }
    public func aspectRatio(_ ratio: CGFloat? = nil, contentMode: ContentMode) -> some View { _Modified() }
    public func scaledToFit() -> some View { _Modified() }
    public func scaledToFill() -> some View { _Modified() }
    public func alignmentGuide(_ g: HorizontalAlignment, computeValue: @escaping (ViewDimensions) -> CGFloat) -> some View { _Modified() }
    public func alignmentGuide(_ g: VerticalAlignment, computeValue: @escaping (ViewDimensions) -> CGFloat) -> some View { _Modified() }
    public func zIndex(_ value: Double) -> some View { _Modified() }
    public func ignoresSafeArea(_ regions: SafeAreaRegions = .all, edges: Edge.Set = .all) -> some View { _Modified() }
    public func safeAreaPadding(_ edges: Edge.Set = .all, _ length: CGFloat? = nil) -> some View { _Modified() }
    public func safeAreaInset<V: View>(edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some View { _Modified() }
    public func safeAreaBar<V: View>(edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some View { _Modified() }
    public func contentMargins(_ edges: Edge.Set = .all, _ length: CGFloat?, for placement: ContentMarginPlacement = .automatic) -> some View { _Modified() }
    public func gridCellColumns(_ count: Int) -> some View { _Modified() }
    public func gridColumnAlignment(_ guide: HorizontalAlignment) -> some View { _Modified() }
    public func gridCellUnsizedAxes(_ axes: Axis.Set) -> some View { _Modified() }
    public func listRowInsets(_ insets: EdgeInsets?) -> some View { _Modified() }
    public func listRowBackground<V: View>(_ view: V?) -> some View { _Modified() }
    public func listRowSeparator(_ visibility: Visibility, edges: VerticalEdge.Set = .all) -> some View { _Modified() }

    // Aparência
    public func font(_ font: Font?) -> some View { _Modified() }
    public func fontWeight(_ weight: Font.Weight?) -> some View { _Modified() }
    public func fontDesign(_ design: Font.Design?) -> some View { _Modified() }
    public func bold(_ on: Bool = true) -> some View { _Modified() }
    public func italic(_ on: Bool = true) -> some View { _Modified() }
    public func monospacedDigit() -> some View { _Modified() }
    public func imageScale(_ scale: Image.Scale) -> some View { _Modified() }
    public func symbolRenderingMode(_ mode: SymbolRenderingMode?) -> some View { _Modified() }
    public func symbolVariant(_ variant: SymbolVariants) -> some View { _Modified() }
    public func symbolEffect(_ effect: _IndefiniteSymbolEffect, options: SymbolEffectOptions = .default, isActive: Bool = true) -> some View { _Modified() }
    public func symbolEffect<U: Equatable>(_ effect: _DiscreteSymbolEffect, options: SymbolEffectOptions = .default, value: U) -> some View { _Modified() }
    public func foregroundStyle<S: ShapeStyle>(_ style: S) -> some View { _Modified() }
    public func foregroundStyle<A: ShapeStyle, B: ShapeStyle>(_ primary: A, _ secondary: B) -> some View { _Modified() }
    public func foregroundStyle<A: ShapeStyle, B: ShapeStyle, C: ShapeStyle>(_ primary: A, _ secondary: B, _ tertiary: C) -> some View { _Modified() }
    public func tint(_ color: Color?) -> some View { _Modified() }
    public func tint<S: ShapeStyle>(_ style: S) -> some View { _Modified() }
    public func background<S: ShapeStyle>(_ style: S, ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View { _Modified() }
    public func background<S: ShapeStyle, T: Shape>(_ style: S, in shape: T, fillStyle: FillStyle = FillStyle()) -> some View { _Modified() }
    public func background<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { _Modified() }
    public func overlay<S: ShapeStyle, T: Shape>(_ style: S, in shape: T, fillStyle: FillStyle = FillStyle()) -> some View { _Modified() }
    public func overlay<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { _Modified() }
    @_disfavoredOverload public func overlay<V: View>(_ overlay: V, alignment: Alignment = .center) -> some View { _Modified() }
    @_disfavoredOverload public func background<V: View>(_ background: V, alignment: Alignment = .center) -> some View { _Modified() }
    public func overlay<S: ShapeStyle>(_ style: S, ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View { _Modified() }
    public func border<S: ShapeStyle>(_ content: S, width: CGFloat = 1) -> some View { _Modified() }
    public func clipShape<S: Shape>(_ shape: S, style: FillStyle = FillStyle()) -> some View { _Modified() }
    public func clipped(antialiased: Bool = false) -> some View { _Modified() }
    public func cornerRadius(_ r: CGFloat) -> some View { _Modified() }
    public func mask<V: View>(alignment: Alignment = .center, @ViewBuilder _ mask: () -> V) -> some View { _Modified() }
    public func mask<V: View>(_ mask: V) -> some View { _Modified() }
    public func shadow(color: Color = Color(.sRGBLinear, white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some View { _Modified() }
    public func opacity(_ opacity: Double) -> some View { _Modified() }
    public func blur(radius: CGFloat, opaque: Bool = false) -> some View { _Modified() }
    public func blendMode(_ mode: BlendMode) -> some View { _Modified() }
    public func saturation(_ amount: Double) -> some View { _Modified() }
    public func grayscale(_ amount: Double) -> some View { _Modified() }
    public func brightness(_ amount: Double) -> some View { _Modified() }
    public func contrast(_ amount: Double) -> some View { _Modified() }
    public func compositingGroup() -> some View { _Modified() }
    public func drawingGroup(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear) -> some View { _Modified() }
    public func scaleEffect(_ s: CGFloat, anchor: UnitPoint = .center) -> some View { _Modified() }
    public func scaleEffect(_ scale: CGSize, anchor: UnitPoint = .center) -> some View { _Modified() }
    public func scaleEffect(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> some View { _Modified() }
    public func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> some View { _Modified() }
    public func rotation3DEffect(_ angle: Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat), anchor: UnitPoint = .center) -> some View { _Modified() }
    public func hidden() -> some View { _Modified() }
    public func preferredColorScheme(_ scheme: ColorScheme?) -> some View { _Modified() }
    public func glassEffect<S: Shape>(_ glass: Glass = .regular, in shape: S) -> some View { _Modified() }
    public func glassEffect(_ glass: Glass = .regular) -> some View { _Modified() }
    public func glassEffectID<H: Hashable & Sendable>(_ id: H?, in namespace: Namespace.ID) -> some View { _Modified() }
    public func glassEffectTransition(_ transition: GlassEffectTransition) -> some View { _Modified() }
    public func glassEffectUnion<H: Hashable & Sendable>(id: H?, namespace: Namespace.ID) -> some View { _Modified() }
    public func backgroundExtensionEffect() -> some View { _Modified() }
    public func matchedGeometryEffect<ID: Hashable>(id: ID, in namespace: Namespace.ID, properties: MatchedGeometryProperties = .frame, anchor: UnitPoint = .center, isSource: Bool = true) -> some View { _Modified() }

    // Texto
    public func lineLimit(_ number: Int?) -> some View { _Modified() }
    public func lineLimit(_ limit: Int, reservesSpace: Bool) -> some View { _Modified() }
    public func lineLimit(_ limit: ClosedRange<Int>) -> some View { _Modified() }
    public func lineSpacing(_ spacing: CGFloat) -> some View { _Modified() }
    public func multilineTextAlignment(_ alignment: TextAlignment) -> some View { _Modified() }
    public func truncationMode(_ mode: Text.TruncationMode) -> some View { _Modified() }
    public func minimumScaleFactor(_ factor: CGFloat) -> some View { _Modified() }
    public func allowsTightening(_ flag: Bool) -> some View { _Modified() }
    public func textCase(_ textCase: Text.Case?) -> some View { _Modified() }
    public func textSelection<S: TextSelectability>(_ selectability: S) -> some View { _Modified() }
    public func contentTransition(_ transition: ContentTransition) -> some View { _Modified() }

    // Controles
    public func buttonStyle<S: PrimitiveButtonStyle>(_ style: S) -> some View { _Modified() }
    public func buttonStyle<S: ButtonStyle>(_ style: S) -> some View { _Modified() }
    public func buttonBorderShape(_ shape: ButtonBorderShape) -> some View { _Modified() }
    public func buttonRepeatBehavior(_ behavior: ButtonRepeatBehavior) -> some View { _Modified() }
    public func controlSize(_ size: ControlSize) -> some View { _Modified() }
    public func pickerStyle<S: PickerStyle>(_ style: S) -> some View { _Modified() }
    public func labelStyle<S: LabelStyle>(_ style: S) -> some View { _Modified() }
    public func labelsHidden() -> some View { _Modified() }
    public func labelsVisibility(_ visibility: Visibility) -> some View { _Modified() }
    public func formStyle<S: FormStyle>(_ style: S) -> some View { _Modified() }
    public func listStyle<S: ListStyle>(_ style: S) -> some View { _Modified() }
    public func toggleStyle<S: ToggleStyle>(_ style: S) -> some View { _Modified() }
    public func progressViewStyle<S: ProgressViewStyle>(_ style: S) -> some View { _Modified() }
    public func menuStyle<S: MenuStyle>(_ style: S) -> some View { _Modified() }
    public func menuIndicator(_ visibility: Visibility) -> some View { _Modified() }
    public func menuOrder(_ order: MenuOrder) -> some View { _Modified() }
    public func textFieldStyle<S: TextFieldStyle>(_ style: S) -> some View { _Modified() }
    public func tabViewStyle<S: TabViewStyle>(_ style: S) -> some View { _Modified() }
    public func disabled(_ disabled: Bool) -> some View { _Modified() }
    public func selectionDisabled(_ disabled: Bool = true) -> some View { _Modified() }
    public func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View { _Modified() }
    public func keyboardShortcut(_ shortcut: KeyboardShortcut) -> some View { _Modified() }
    public func keyboardShortcut(_ shortcut: KeyboardShortcut?) -> some View { _Modified() }
    public func help(_ key: LocalizedStringKey) -> some View { _Modified() }
    @_disfavoredOverload public func help<S: StringProtocol>(_ text: S) -> some View { _Modified() }
    public func help(_ text: Text) -> some View { _Modified() }
    public func tag<V: Hashable>(_ tag: V, includeOptional: Bool = true) -> some View { _Modified() }
    public func badge(_ count: Int) -> some View { _Modified() }
    public func badge(_ label: Text?) -> some View { _Modified() }
    public func badge(_ key: LocalizedStringKey?) -> some View { _Modified() }
    @_disfavoredOverload public func badge<S: StringProtocol>(_ label: S?) -> some View { _Modified() }
    public func contextMenu<M: View>(@ViewBuilder menuItems: () -> M) -> some View { _Modified() }
    public func onSubmit(_ action: @escaping () -> Void) -> some View { _Modified() }
    public func searchable(text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey) -> some View { _Modified() }
    public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey) -> some View { _Modified() }
    @_disfavoredOverload public func searchable<S: StringProtocol>(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: S) -> some View { _Modified() }

    // Rolagem
    public func scrollDisabled(_ disabled: Bool) -> some View { _Modified() }
    public func scrollIndicators(_ visibility: ScrollIndicatorVisibility, axes: Axis.Set = [.vertical, .horizontal]) -> some View { _Modified() }
    public func scrollBounceBehavior(_ behavior: ScrollBounceBehavior, axes: Axis.Set = [.vertical]) -> some View { _Modified() }
    public func scrollContentBackground(_ visibility: Visibility) -> some View { _Modified() }
    public func scrollClipDisabled(_ disabled: Bool = true) -> some View { _Modified() }
    public func scrollEdgeEffectStyle(_ style: ScrollEdgeEffectStyle?, for edges: Edge.Set) -> some View { _Modified() }
    public func scrollEdgeEffectHidden(_ hidden: Bool = true, for edges: Edge.Set = .all) -> some View { _Modified() }
    public func scrollPosition(_ position: Binding<ScrollPosition>, anchor: UnitPoint? = nil) -> some View { _Modified() }
    public func scrollPosition(id: Binding<(some Hashable)?>, anchor: UnitPoint? = nil) -> some View { _Modified() }
    public func scrollTargetLayout(isEnabled: Bool = true) -> some View { _Modified() }
    public func scrollTargetBehavior(_ behavior: some ScrollTargetBehavior) -> some View { _Modified() }
    public func defaultScrollAnchor(_ anchor: UnitPoint?) -> some View { _Modified() }
    public func onScrollGeometryChange<T: Equatable>(for type: T.Type, of transform: @escaping (ScrollGeometry) -> T, action: @escaping (T, T) -> Void) -> some View { _Modified() }
    public func onScrollPhaseChange(_ action: @escaping (ScrollPhase, ScrollPhase) -> Void) -> some View { _Modified() }
    public func onScrollVisibilityChange(threshold: Double = 0.5, _ action: @escaping (Bool) -> Void) -> some View { _Modified() }

    // Eventos
    public func onAppear(perform action: (() -> Void)? = nil) -> some View { _Modified() }
    public func onDisappear(perform action: (() -> Void)? = nil) -> some View { _Modified() }
    public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping (V, V) -> Void) -> some View { _Modified() }
    public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping () -> Void) -> some View { _Modified() }
    public func coordinateSpace(_ name: NamedCoordinateSpace) -> some View { _Modified() }
    public func onGeometryChange<T: Equatable & Sendable>(for type: T.Type, of transform: @escaping @Sendable (GeometryProxy) -> T, action: @escaping (T) -> Void) -> some View { _Modified() }
    public func onReceive<T>(_ publisher: T, perform action: @escaping (Any) -> Void) -> some View { _Modified() }
    public func task(priority: TaskPriority = .userInitiated, _ action: @escaping @MainActor @Sendable () async -> Void) -> some View { _Modified() }
    public func task<T: Equatable>(id value: T, priority: TaskPriority = .userInitiated, _ action: @escaping @MainActor @Sendable () async -> Void) -> some View { _Modified() }
    public func onTapGesture(count: Int = 1, perform action: @escaping () -> Void) -> some View { _Modified() }
    public func onTapGesture(count: Int = 1, coordinateSpace: some CoordinateSpaceProtocol = .local, perform action: @escaping (CGPoint) -> Void) -> some View { _Modified() }
    public func onHover(perform action: @escaping (Bool) -> Void) -> some View { _Modified() }
    public func onContinuousHover(coordinateSpace: some CoordinateSpaceProtocol = .local, perform action: @escaping (HoverPhase) -> Void) -> some View { _Modified() }
    public func onKeyPress(_ key: KeyEquivalent, action: @escaping () -> KeyPress.Result) -> some View { _Modified() }
    public func onKeyPress(_ key: KeyEquivalent, phases: KeyPress.Phases, action: @escaping (KeyPress) -> KeyPress.Result) -> some View { _Modified() }
    public func onKeyPress(phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View { _Modified() }
    public func onKeyPress(keys: Set<KeyEquivalent>, phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View { _Modified() }
    public func onCommand(_ selector: Selector, perform action: (() -> Void)?) -> some View { _Modified() }
    public func onExitCommand(perform action: (() -> Void)?) -> some View { _Modified() }
    public func onMoveCommand(perform action: ((MoveCommandDirection) -> Void)?) -> some View { _Modified() }
    public func onDrop(of types: [UTType], isTargeted: Binding<Bool>?, perform action: @escaping ([Any]) -> Bool) -> some View { _Modified() }
    public func dropDestination<T>(for type: T.Type = T.self, action: @escaping ([T], CGPoint) -> Bool, isTargeted: @escaping (Bool) -> Void = { _ in }) -> some View { _Modified() }
    public func gesture<G: Gesture>(_ gesture: G) -> some View { _Modified() }
    public func gesture<G: Gesture>(_ gesture: G, isEnabled: Bool) -> some View { _Modified() }
    public func simultaneousGesture<G: Gesture>(_ gesture: G) -> some View { _Modified() }
    public func highPriorityGesture<G: Gesture>(_ gesture: G) -> some View { _Modified() }
    public func allowsHitTesting(_ enabled: Bool) -> some View { _Modified() }
    public func contentShape<S: Shape>(_ shape: S, eoFill: Bool = false) -> some View { _Modified() }
    public func contentShape<S: Shape>(_ kind: ContentShapeKinds, _ shape: S, eoFill: Bool = false) -> some View { _Modified() }
    public func pointerStyle(_ style: PointerStyle?) -> some View { _Modified() }
    public func focusable(_ isFocusable: Bool = true) -> some View { _Modified() }
    public func focused(_ condition: FocusState<Bool>.Binding) -> some View { _Modified() }
    public func focused<V: Hashable>(_ binding: FocusState<V>.Binding, equals value: V) -> some View { _Modified() }
    public func focusEffectDisabled(_ disabled: Bool = true) -> some View { _Modified() }
    public func focusedSceneValue<T>(_ keyPath: WritableKeyPath<FocusedValues, T?>, _ value: T) -> some View { _Modified() }
    public func focusedSceneValue<T>(_ keyPath: WritableKeyPath<FocusedValues, T?>, _ value: T?) -> some View { _Modified() }
    public func focusedValue<T>(_ keyPath: WritableKeyPath<FocusedValues, T?>, _ value: T) -> some View { _Modified() }
    public func sensoryFeedback<T: Equatable>(_ feedback: SensoryFeedback, trigger: T) -> some View { _Modified() }

    // Animação
    public func animation<V: Equatable>(_ animation: Animation?, value: V) -> some View { _Modified() }
    public func transition(_ t: AnyTransition) -> some View { _Modified() }
    public func transaction(_ transform: @escaping (inout Transaction) -> Void) -> some View { _Modified() }
    public func geometryGroup() -> some View { _Modified() }
    public func phaseAnimator<P: Equatable, C: View>(_ phases: some Sequence<P>, @ViewBuilder content: @escaping (_Modified, P) -> C, animation: @escaping (P) -> Animation? = { _ in .default }) -> some View { _Modified() }

    // Ambiente
    public func environment<V>(_ keyPath: WritableKeyPath<EnvironmentValues, V>, _ value: V) -> some View { _Modified() }
    public func environment<T: AnyObject & Observable>(_ object: T?) -> some View { _Modified() }
    public func id<ID: Hashable>(_ id: ID) -> some View { _Modified() }
    public func modifier<T: ViewModifier>(_ modifier: T) -> some View { _Modified() }

    // Janelas e folhas
    public func sheet<C: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> C) -> some View { _Modified() }
    public func sheet<Item: Identifiable, C: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> C) -> some View { _Modified() }
    public func popover<C: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge? = nil, @ViewBuilder content: @escaping () -> C) -> some View { _Modified() }
    public func popover<Item: Identifiable, C: View>(item: Binding<Item?>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge? = nil, @ViewBuilder content: @escaping (Item) -> C) -> some View { _Modified() }
    public func alert<A: View, M: View>(_ key: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { _Modified() }
    public func alert<A: View>(_ key: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A) -> some View { _Modified() }
    @_disfavoredOverload public func alert<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { _Modified() }
    @_disfavoredOverload public func alert<S: StringProtocol, A: View, M: View, T>(_ title: S, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View { _Modified() }
    public func alert<A: View, M: View, T>(_ key: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View { _Modified() }
    public func confirmationDialog<A: View, M: View>(_ key: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { _Modified() }
    @_disfavoredOverload public func confirmationDialog<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View { _Modified() }
    public func confirmationDialog<A: View, M: View, T>(_ key: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View { _Modified() }
    @_disfavoredOverload public func confirmationDialog<S: StringProtocol, A: View, M: View, T>(_ title: S, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: T?, @ViewBuilder actions: (T) -> A, @ViewBuilder message: (T) -> M) -> some View { _Modified() }
    public func dialogIcon(_ icon: Image?) -> some View { _Modified() }
    public func dialogSuppressionToggle(_ key: LocalizedStringKey, isSuppressed: Binding<Bool>) -> some View { _Modified() }
    public func interactiveDismissDisabled(_ on: Bool = true) -> some View { _Modified() }
    public func presentationCompactAdaptation(_ a: PresentationAdaptation) -> some View { _Modified() }
    public func navigationTitle(_ key: LocalizedStringKey) -> some View { _Modified() }
    @_disfavoredOverload public func navigationTitle<S: StringProtocol>(_ title: S) -> some View { _Modified() }
    public func navigationTitle(_ title: Text) -> some View { _Modified() }
    public func navigationSubtitle(_ key: LocalizedStringKey) -> some View { _Modified() }
    @_disfavoredOverload public func navigationSubtitle<S: StringProtocol>(_ subtitle: S) -> some View { _Modified() }
    public func navigationDestination<D: Hashable, C: View>(for data: D.Type, @ViewBuilder destination: @escaping (D) -> C) -> some View { _Modified() }
    public func navigationSplitViewColumnWidth(min: CGFloat? = nil, ideal: CGFloat, max: CGFloat? = nil) -> some View { _Modified() }
    public func navigationSplitViewColumnWidth(_ width: CGFloat) -> some View { _Modified() }
    public func toolbar<C: View>(@ViewBuilder content: () -> C) -> some View { _Modified() }
    public func toolbar<C: ToolbarContent>(@ToolbarContentBuilder content: () -> C) -> some View { _Modified() }
    public func toolbar(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View { _Modified() }
    public func toolbar(removing item: ToolbarDefaultItemKind?) -> some View { _Modified() }
    public func toolbarBackgroundVisibility(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View { _Modified() }
    public func containerBackground<S: ShapeStyle>(_ style: S, for container: ContainerBackgroundPlacement) -> some View { _Modified() }
    public func windowDismissBehavior(_ b: WindowInteractionBehavior) -> some View { _Modified() }

    // Acessibilidade
    public func accessibilityHidden(_ hidden: Bool) -> some View { _Modified() }
    public func accessibilityLabel(_ key: LocalizedStringKey) -> some View { _Modified() }
    @_disfavoredOverload public func accessibilityLabel<S: StringProtocol>(_ label: S) -> some View { _Modified() }
    public func accessibilityLabel(_ label: Text) -> some View { _Modified() }
    public func accessibilityValue(_ key: LocalizedStringKey) -> some View { _Modified() }
    @_disfavoredOverload public func accessibilityValue<S: StringProtocol>(_ value: S) -> some View { _Modified() }
    public func accessibilityValue(_ value: Text) -> some View { _Modified() }
    public func accessibilityHint(_ key: LocalizedStringKey) -> some View { _Modified() }
    @_disfavoredOverload public func accessibilityHint<S: StringProtocol>(_ hint: S) -> some View { _Modified() }
    public func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> some View { _Modified() }
    public func accessibilityAddTraits(_ traits: AccessibilityTraits) -> some View { _Modified() }
    public func accessibilityRemoveTraits(_ traits: AccessibilityTraits) -> some View { _Modified() }
    public func accessibilityIdentifier(_ id: String) -> some View { _Modified() }
    public func accessibilityAction(_ kind: AccessibilityActionKind = .default, _ handler: @escaping () -> Void) -> some View { _Modified() }
    public func accessibilityAction(named name: LocalizedStringKey, _ handler: @escaping () -> Void) -> some View { _Modified() }
    @_disfavoredOverload public func accessibilityAction<S: StringProtocol>(named name: S, _ handler: @escaping () -> Void) -> some View { _Modified() }
    public func accessibilityAction(named name: Text, _ handler: @escaping () -> Void) -> some View { _Modified() }
    public func accessibilityActions<C: View>(@ViewBuilder _ content: () -> C) -> some View { _Modified() }
    public func accessibilityAdjustableAction(_ handler: @escaping (AccessibilityAdjustmentDirection) -> Void) -> some View { _Modified() }
    public func accessibilityRepresentation<V: View>(@ViewBuilder representation: () -> V) -> some View { _Modified() }
    public func accessibilitySortPriority(_ p: Double) -> some View { _Modified() }
}
public struct ButtonRepeatBehavior: Sendable { public static let enabled = ButtonRepeatBehavior() }
public struct MenuOrder: Sendable { public static let fixed = MenuOrder() }
public enum MoveCommandDirection: Sendable { case up, down, left, right }
public struct ToolbarPlacement: Sendable { public static let windowToolbar = ToolbarPlacement(), automatic = ToolbarPlacement() }
public struct ToolbarDefaultItemKind: Sendable { public static let sidebarToggle = ToolbarDefaultItemKind(), title = ToolbarDefaultItemKind() }
public struct ContainerBackgroundPlacement: Sendable { public static let window = ContainerBackgroundPlacement() }
public struct WindowInteractionBehavior: Sendable { public static let disabled = WindowInteractionBehavior(), automatic = WindowInteractionBehavior() }

extension View where Self: Equatable { public func equatable() -> some View { _Modified() } }
extension ViewModifier {}

// MARK: - Barra de ferramentas

@MainActor @preconcurrency public protocol ToolbarContent { associatedtype Body: ToolbarContent; @ToolbarContentBuilder var body: Body { get } }
extension Never: ToolbarContent {}
public struct _Toolbar: ToolbarContent { public var body: Never { return fatalError() } }
extension Optional: ToolbarContent where Wrapped: ToolbarContent { public var body: Never { return fatalError() } }
public struct _EitherToolbar<A, B>: ToolbarContent { public var body: Never { return fatalError() } }
@resultBuilder public enum ToolbarContentBuilder {
    public static func buildExpression<C: ToolbarContent>(_ c: C) -> C { c }
    public static func buildBlock<each C: ToolbarContent>(_ c: repeat each C) -> _Toolbar { _Toolbar() }
    public static func buildIf<C: ToolbarContent>(_ c: C?) -> C? { c }
    public static func buildEither<A: ToolbarContent, B: ToolbarContent>(first: A) -> _EitherToolbar<A, B> { none() }
    public static func buildEither<A: ToolbarContent, B: ToolbarContent>(second: B) -> _EitherToolbar<A, B> { none() }
}
public struct ToolbarItemPlacement: Sendable { public static let automatic = ToolbarItemPlacement(), principal = ToolbarItemPlacement(), navigation = ToolbarItemPlacement(), primaryAction = ToolbarItemPlacement(), secondaryAction = ToolbarItemPlacement(), status = ToolbarItemPlacement(), confirmationAction = ToolbarItemPlacement(), cancellationAction = ToolbarItemPlacement(), destructiveAction = ToolbarItemPlacement() }
public struct ToolbarItem<Content: View>: ToolbarContent { public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {}; public var body: Never { return fatalError() } }
public struct ToolbarItemGroup<Content: View>: ToolbarContent { public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {}; public var body: Never { return fatalError() } }
public struct SpacerSizing: Sendable { public static let fixed = SpacerSizing(), flexible = SpacerSizing() }
public struct ToolbarSpacer: ToolbarContent { public init(_ sizing: SpacerSizing = .flexible, placement: ToolbarItemPlacement = .automatic) {}; public var body: Never { return fatalError() } }
extension ToolbarContent {
    public func sharedBackgroundVisibility(_ v: Visibility) -> some ToolbarContent { _Toolbar() }
    public func hidden(_ on: Bool = true) -> some ToolbarContent { _Toolbar() }
}

// MARK: - App, janelas e menus

@MainActor @preconcurrency public protocol App { associatedtype Body: Scene; @SceneBuilder var body: Body { get }; init() }
extension App { public static func main() {} }
@MainActor @preconcurrency public protocol Scene { associatedtype Body: Scene; @SceneBuilder var body: Body { get } }
extension Never: Scene {}
public struct _Scene: Scene { public var body: Never { return fatalError() } }
@resultBuilder public enum SceneBuilder { public static func buildExpression<C: Scene>(_ c: C) -> C { c }; public static func buildBlock<each C: Scene>(_ c: repeat each C) -> _Scene { _Scene() } }
public struct Window<Content: View>: Scene {
    public init(_ key: LocalizedStringKey, id: String, @ViewBuilder content: () -> Content) {}
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, id: String, @ViewBuilder content: () -> Content) {}
    public var body: Never { return fatalError() }
}
public struct WindowGroup<Content>: Scene {
    public init<D: Codable & Hashable, C: View>(_ key: LocalizedStringKey, id: String, for type: D.Type, @ViewBuilder content: @escaping (Binding<D?>) -> C) where Content == PresentedWindowContent<D, C> {}
    public init(_ key: LocalizedStringKey, id: String, @ViewBuilder content: () -> Content) where Content: View {}
    public var body: Never { return fatalError() }
}
public struct PresentedWindowContent<D, C>: _Leaf {}
public struct Settings<Content: View>: Scene { public init(@ViewBuilder content: () -> Content) {}; public var body: Never { return fatalError() } }
public struct MenuBarExtra<Label: View, Content: View>: Scene {
    public init(isInserted: Binding<Bool>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {}
    public var body: Never { return fatalError() }
}
public struct WindowResizability: Sendable { public static let contentSize = WindowResizability(), contentMinSize = WindowResizability(), automatic = WindowResizability() }
public struct SceneRestorationBehavior: Sendable { public static let disabled = SceneRestorationBehavior(), automatic = SceneRestorationBehavior() }
public protocol MenuBarExtraStyle {}
public struct _MenuExtra: MenuBarExtraStyle {}; public struct _WindowExtra: MenuBarExtraStyle {}
extension MenuBarExtraStyle where Self == _MenuExtra { public static var menu: _MenuExtra { none() } }
extension MenuBarExtraStyle where Self == _WindowExtra { public static var window: _WindowExtra { none() } }
extension Scene {
    public func defaultSize(width: CGFloat, height: CGFloat) -> some Scene { _Scene() }
    public func defaultPosition(_ position: UnitPoint) -> some Scene { _Scene() }
    public func windowResizability(_ r: WindowResizability) -> some Scene { _Scene() }
    public func restorationBehavior(_ b: SceneRestorationBehavior) -> some Scene { _Scene() }
    public func commands<C: Commands>(@CommandsBuilder content: () -> C) -> some Scene { _Scene() }
    public func menuBarExtraStyle<S: MenuBarExtraStyle>(_ style: S) -> some Scene { _Scene() }
    public func handlesExternalEvents(matching: Set<String>) -> some Scene { _Scene() }
    public func windowStyle(_ s: _WindowStyle) -> some Scene { _Scene() }
}
public struct _WindowStyle: Sendable { public static let hiddenTitleBar = _WindowStyle(), automatic = _WindowStyle() }
@MainActor @preconcurrency public protocol Commands { associatedtype Body: Commands; @CommandsBuilder var body: Body { get } }
extension Never: Commands {}
public struct _Commands: Commands { public var body: Never { return fatalError() } }
@resultBuilder public enum CommandsBuilder { public static func buildExpression<C: Commands>(_ c: C) -> C { c }; public static func buildBlock<each C: Commands>(_ c: repeat each C) -> _Commands { _Commands() }; public static func buildIf<C: Commands>(_ c: C?) -> C? { c } }
extension Optional: Commands where Wrapped: Commands { public var body: Never { return fatalError() } }
public struct CommandGroupPlacement: Sendable { public static let newItem = CommandGroupPlacement(), undoRedo = CommandGroupPlacement(), pasteboard = CommandGroupPlacement(), textEditing = CommandGroupPlacement(), help = CommandGroupPlacement(), appInfo = CommandGroupPlacement(), appSettings = CommandGroupPlacement(), sidebar = CommandGroupPlacement(), toolbar = CommandGroupPlacement(), saveItem = CommandGroupPlacement(), printItem = CommandGroupPlacement(), importExport = CommandGroupPlacement(), windowList = CommandGroupPlacement(), windowArrangement = CommandGroupPlacement() }
public struct CommandGroup<Content: View>: Commands { public init(after: CommandGroupPlacement, @ViewBuilder addition: () -> Content) {}; public init(before: CommandGroupPlacement, @ViewBuilder addition: () -> Content) {}; public init(replacing: CommandGroupPlacement, @ViewBuilder addition: () -> Content) {}; public var body: Never { return fatalError() } }
public struct CommandMenu<Content: View>: Commands { public init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Content) {}; public var body: Never { return fatalError() } }
public struct SidebarCommands: Commands { public init() {}; public var body: Never { return fatalError() } }
@propertyWrapper public struct NSApplicationDelegateAdaptor<D: NSObject & NSApplicationDelegate> { public init(_ type: D.Type = D.self) {}; public var wrappedValue: D { none() } }

// MARK: - AppKit dentro do SwiftUI

@MainActor @preconcurrency public protocol NSViewRepresentable: View where Body == Never {
    associatedtype NSViewType: NSView
    associatedtype Coordinator = Void
    typealias Context = NSViewRepresentableContext<Self>
    func makeNSView(context: Context) -> NSViewType
    func updateNSView(_ nsView: NSViewType, context: Context)
    func makeCoordinator() -> Coordinator
    static func dismantleNSView(_ nsView: NSViewType, coordinator: Coordinator)
}
extension NSViewRepresentable { public var body: Never { return fatalError() }; public static func dismantleNSView(_ nsView: NSViewType, coordinator: Coordinator) {} }
extension NSViewRepresentable where Coordinator == Void { public func makeCoordinator() {} }
@MainActor public struct NSViewRepresentableContext<V: NSViewRepresentable> { public var coordinator: V.Coordinator { none() }; public var environment: EnvironmentValues { EnvironmentValues() } }
public struct NSHostingSizingOptions: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue } }
open class NSHostingView<Content: View>: NSView { public var sizingOptions: NSHostingSizingOptions = []; public required init(rootView: Content) { super.init(frame: .zero) }; public required init?(coder: NSCoder) { super.init(coder: coder) }; public var rootView: Content { get { none() } set {} } }
open class NSHostingController<Content: View>: NSViewController { public init(rootView: Content) { super.init() } }
@MainActor public final class ImageRenderer<Content: View> {
    public init(content: Content) {}
    public var scale: CGFloat = 1
    public var proposedSize = ProposedViewSize(width: nil, height: nil)
    public var isOpaque = false
    public var nsImage: NSImage? { nil }
    public var cgImage: CGImage? { nil }
    public func render(rasterizationScale: CGFloat = 1, renderer: (CGSize, (CGContext) -> Void) -> Void) {}
}
public struct ProposedViewSize: Equatable, Sendable { public init(width: CGFloat?, height: CGFloat?) {}; public init(_ size: CGSize) {}; public var width: CGFloat?, height: CGFloat? }
public protocol LayoutValueKey { associatedtype Value; static var defaultValue: Value { get } }
public struct LayoutSubviews: RandomAccessCollection { public var startIndex: Int { 0 }; public var endIndex: Int { 0 }; public subscript(i: Int) -> LayoutSubview { none() } }
public struct LayoutSubview { public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { .zero }; public func place(at: CGPoint, anchor: UnitPoint = .topLeading, proposal: ProposedViewSize) {}; public subscript<K: LayoutValueKey>(key: K.Type) -> K.Value { none() } }
@MainActor @preconcurrency public protocol Layout { typealias Subviews = LayoutSubviews; associatedtype Cache = Void; func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize; func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) }
extension Layout { public func callAsFunction<V: View>(@ViewBuilder _ content: () -> V) -> some View { _Modified() } }
extension Layout where Cache == Void { public func makeCache(subviews: Subviews) {} }

extension AttributedString {
    public struct MarkdownParsingOptions: Sendable { public enum InterpretedSyntax: Sendable { case full, inlineOnly, inlineOnlyPreservingWhitespace }; public init(interpretedSyntax: InterpretedSyntax = .full) {} }
    public init(markdown: String, options: MarkdownParsingOptions = .init()) throws { self.init(markdown) }
}
