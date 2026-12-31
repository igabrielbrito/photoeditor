/// Uma parte grande de uma foto, guardada à parte. Copiar ou comparar um evento
/// de 3.000 fotos (o que as telas fazem a cada mudança) passa só pelo endereço
/// dela, sem entrar no que não mudou.
@usableFromInline
struct Boxed<Value: Equatable & Sendable>: Equatable, Sendable {
    @usableFromInline
    final class Box: Sendable {
        @usableFromInline let value: Value

        @inlinable
        init(_ value: Value) { self.value = value }
    }

    @usableFromInline let box: Box?

    @inlinable
    init(_ value: Value?) { box = value.map { Box($0) } }

    @inlinable
    var value: Value? { box?.value }

    @usableFromInline
    static func == (a: Self, b: Self) -> Bool { a.box === b.box || a.value == b.value }
}
